#pragma once

#include <cstddef>
#include <cstdint>

namespace hibiki {

struct TimeStretcher;

enum class WarpModeCode : int32_t {
  OFF = 0,
  RESAMPLE = 1,
  BEATS_TRANSIENT = 2,
  TONAL_STRETCH = 3,
  COMPLEX = 4,
};

struct WarpMarkerPod {
  double sample_pos = 0.0;
  double beat_pos = 0.0;
};

extern "C" {
TimeStretcher* d_time_stretcher_create();
void d_time_stretcher_destroy(TimeStretcher* ts);
void d_time_stretcher_reset(TimeStretcher* ts);
double d_map_beat_to_source_sample(double beat, double original_bpm,
                                   double sample_rate,
                                   const WarpMarkerPod* markers,
                                   size_t marker_count);
void d_render_warped_audio_clip_block(
    TimeStretcher* ts, const float* src_interleaved, int src_frames,
    int num_channels, bool is_loop, double start_beat, double project_bpm,
    double sample_rate, int warp_mode, double original_bpm,
    float pitch_semitones, const WarpMarkerPod* markers, size_t marker_count,
    double* out_l, double* out_r, int out_frames);
}

class TimeStretcherHandle {
 public:
  TimeStretcherHandle() : ts_(d_time_stretcher_create()) {}
  ~TimeStretcherHandle() { d_time_stretcher_destroy(ts_); }

  TimeStretcherHandle(const TimeStretcherHandle&) = delete;
  TimeStretcherHandle& operator=(const TimeStretcherHandle&) = delete;

  void reset() { d_time_stretcher_reset(ts_); }

  void renderBlock(const float* src_interleaved, int src_frames,
                   int num_channels, bool is_loop, double start_beat,
                   double project_bpm, double sample_rate, WarpModeCode mode,
                   double original_bpm, float pitch_semitones,
                   const WarpMarkerPod* markers, size_t marker_count,
                   double* out_l, double* out_r, int out_frames) {
    d_render_warped_audio_clip_block(
        ts_, src_interleaved, src_frames, num_channels, is_loop, start_beat,
        project_bpm, sample_rate, static_cast<int>(mode), original_bpm,
        pitch_semitones, markers, marker_count, out_l, out_r, out_frames);
  }

  TimeStretcher* raw() const { return ts_; }

 private:
  TimeStretcher* ts_ = nullptr;
};

}  // namespace hibiki
