#pragma once

#include <atomic>
#include <chrono>
#include <cstddef>
#include <cstdint>
#include <string>
#include <thread>

namespace hibiki {

struct DiskAudioStream;

extern "C" {
DiskAudioStream* d_disk_stream_create();
void d_disk_stream_destroy(DiskAudioStream* s);
bool d_disk_stream_open(DiskAudioStream* s, const char* path,
                        double lookahead_sec, bool force_streaming);
void d_disk_stream_close(DiskAudioStream* s);
bool d_disk_stream_is_ram_resident(const DiskAudioStream* s);
int d_disk_stream_sample_rate(const DiskAudioStream* s);
int d_disk_stream_channels(const DiskAudioStream* s);
int64_t d_disk_stream_total_frames(const DiskAudioStream* s);
void d_disk_stream_set_loop(DiskAudioStream* s, bool enabled,
                            int64_t start_frame, int64_t end_frame);
size_t d_disk_stream_request_seek(DiskAudioStream* s, int64_t target_frame);
size_t d_disk_stream_completed_seek_gen(const DiskAudioStream* s);
size_t d_disk_stream_pump_io(DiskAudioStream* s, size_t max_frames);
bool d_disk_stream_read_stereo(DiskAudioStream* s, float* out_l, float* out_r,
                               size_t num_frames);
size_t d_disk_stream_available_frames(const DiskAudioStream* s);
size_t d_disk_stream_underrun_count(const DiskAudioStream* s);
}

/// RAII wrapper managing a @nogc D `DiskAudioStream` and its dedicated
/// low-priority background I/O thread for streaming clips >= 4 MB.
class DiskStreamerHandle {
 public:
  DiskStreamerHandle() : stream_(d_disk_stream_create()) {}
  ~DiskStreamerHandle() {
    close();
    d_disk_stream_destroy(stream_);
  }

  DiskStreamerHandle(const DiskStreamerHandle&) = delete;
  DiskStreamerHandle& operator=(const DiskStreamerHandle&) = delete;

  bool open(const std::string& path, double lookahead_sec = 3.0,
            bool force_streaming = false) {
    close();
    if (!d_disk_stream_open(stream_, path.c_str(), lookahead_sec,
                            force_streaming)) {
      return false;
    }
    if (!isRamResident()) {
      // Prefetch initial lookahead synchronously before starting playback
      // so the very first RT audio callback never underflows.
      const size_t prefetch_frames =
          static_cast<size_t>(sampleRate() * lookahead_sec * 0.5);
      d_disk_stream_pump_io(stream_,
                            prefetch_frames > 8192 ? prefetch_frames : 8192);
      stop_io_.store(false, std::memory_order_release);
      io_thread_ = std::thread([this]() { ioLoop(); });
    }
    return true;
  }

  void close() {
    stop_io_.store(true, std::memory_order_release);
    if (io_thread_.joinable()) {
      io_thread_.join();
    }
    if (stream_) {
      d_disk_stream_close(stream_);
    }
  }

  bool isRamResident() const { return d_disk_stream_is_ram_resident(stream_); }
  int sampleRate() const { return d_disk_stream_sample_rate(stream_); }
  int channels() const { return d_disk_stream_channels(stream_); }
  int64_t totalFrames() const { return d_disk_stream_total_frames(stream_); }
  size_t availableFrames() const {
    return d_disk_stream_available_frames(stream_);
  }
  size_t underrunCount() const { return d_disk_stream_underrun_count(stream_); }

  void setLoop(bool enabled, int64_t start_frame, int64_t end_frame) {
    d_disk_stream_set_loop(stream_, enabled, start_frame, end_frame);
  }

  /// Non-blocking seek request (safe to call from transport/RT thread).
  size_t requestSeekAsync(int64_t target_frame) {
    return d_disk_stream_request_seek(stream_, target_frame);
  }

  /// Synchronous seek + prefetch (call from non-RT transport jump handler).
  void seekAndPrefetch(int64_t target_frame, size_t min_ready_frames = 4096) {
    const size_t gen = d_disk_stream_request_seek(stream_, target_frame);
    if (isRamResident()) return;
    while (d_disk_stream_completed_seek_gen(stream_) < gen &&
           !stop_io_.load(std::memory_order_acquire)) {
      std::this_thread::sleep_for(std::chrono::microseconds(200));
    }
    while (availableFrames() < min_ready_frames &&
           !stop_io_.load(std::memory_order_acquire)) {
      std::this_thread::sleep_for(std::chrono::microseconds(200));
    }
  }

  /// Real-time audio callback read (lock-free, @nogc, zero file I/O).
  bool readStereo(float* out_l, float* out_r, size_t num_frames) {
    return d_disk_stream_read_stereo(stream_, out_l, out_r, num_frames);
  }

 private:
  void ioLoop() {
    while (!stop_io_.load(std::memory_order_acquire)) {
      const size_t pumped = d_disk_stream_pump_io(stream_, 8192);
      if (pumped == 0) {
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
      }
    }
  }

  DiskAudioStream* stream_ = nullptr;
  std::atomic<bool> stop_io_{true};
  std::thread io_thread_;
};

}  // namespace hibiki
