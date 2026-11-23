#pragma once

#include <cstddef>
#include <cstdint>

namespace hibiki {

struct AudioRingBuffer;
struct RtControlQueue;

/// Event kinds transported over the wait-free SPSC real-time control queue
/// from IPC/UI threads to the real-time audio callback.
enum class RtControlEventType : uint32_t {
  PARAM_UPDATE = 0,
  TRACK_GAIN_PAN = 1,
  TRACK_EQ_SEP = 2,
  TRANSPORT_CMD = 3,
  LIVE_MIDI_NOTE = 4,
  PANIC = 5,
  PLUGIN_BYPASS_MIX = 6,
};

/// Transport sub-actions for `RtControlEventType::TRANSPORT_CMD`.
enum class RtTransportAction : uint32_t {
  PLAY = 0,
  STOP = 1,
  SEEK = 2,
  SET_BPM = 3,
  SET_LOOP = 4,
  SET_MASTER_VOL = 5,
  SET_MASTER_PITCH = 6,
};

/// Fixed-size POD message for wait-free SPSC control queue.
struct RtControlEvent {
  RtControlEventType type = RtControlEventType::PARAM_UPDATE;
  int32_t trackIndex = 0;
  int32_t pluginIndex = 0;
  uint32_t paramId = 0;
  double value0 = 0.0;
  float value1 = 0.0f;
  float value2 = 0.0f;
};

extern "C" {
AudioRingBuffer* d_ring_buffer_create(size_t capacity);
void d_ring_buffer_destroy(AudioRingBuffer* rb);
size_t d_ring_buffer_available_read(const AudioRingBuffer* rb);
size_t d_ring_buffer_available_write(const AudioRingBuffer* rb);
size_t d_ring_buffer_write(AudioRingBuffer* rb, const float* data,
                           size_t count);
size_t d_ring_buffer_read(AudioRingBuffer* rb, float* out_data, size_t count);
bool d_ring_buffer_read_stereo(AudioRingBuffer* rb, float* out_l, float* out_r,
                               size_t num_frames);

RtControlQueue* d_control_queue_create(size_t capacity);
void d_control_queue_destroy(RtControlQueue* q);
size_t d_control_queue_available_read(const RtControlQueue* q);
size_t d_control_queue_available_write(const RtControlQueue* q);
bool d_control_queue_push(RtControlQueue* q, const RtControlEvent* ev);
bool d_control_queue_pop(RtControlQueue* q, RtControlEvent* out_ev);
size_t d_control_queue_pop_batch(RtControlQueue* q, RtControlEvent* out_buf,
                                 size_t max_events);
void d_control_queue_clear(RtControlQueue* q);
}

/// RAII wrapper around the @nogc D SPSC audio ring buffer.
class AudioRingBufferHandle {
 public:
  explicit AudioRingBufferHandle(size_t capacity)
      : rb_(d_ring_buffer_create(capacity)) {}
  ~AudioRingBufferHandle() { d_ring_buffer_destroy(rb_); }

  AudioRingBufferHandle(const AudioRingBufferHandle&) = delete;
  AudioRingBufferHandle& operator=(const AudioRingBufferHandle&) = delete;

  size_t availableRead() const { return d_ring_buffer_available_read(rb_); }
  size_t availableWrite() const { return d_ring_buffer_available_write(rb_); }
  size_t write(const float* data, size_t count) {
    return d_ring_buffer_write(rb_, data, count);
  }
  size_t read(float* out_data, size_t count) {
    return d_ring_buffer_read(rb_, out_data, count);
  }
  bool readStereo(float* out_l, float* out_r, size_t num_frames) {
    return d_ring_buffer_read_stereo(rb_, out_l, out_r, num_frames);
  }

 private:
  AudioRingBuffer* rb_ = nullptr;
};

/// RAII wrapper around the @nogc -betterC D wait-free SPSC control queue.
class RtControlQueueHandle {
 public:
  explicit RtControlQueueHandle(size_t capacity = 4096)
      : q_(d_control_queue_create(capacity)) {}
  ~RtControlQueueHandle() { d_control_queue_destroy(q_); }

  RtControlQueueHandle(const RtControlQueueHandle&) = delete;
  RtControlQueueHandle& operator=(const RtControlQueueHandle&) = delete;

  size_t availableRead() const { return d_control_queue_available_read(q_); }
  size_t availableWrite() const { return d_control_queue_available_write(q_); }

  bool push(const RtControlEvent& ev) { return d_control_queue_push(q_, &ev); }
  bool pop(RtControlEvent& out_ev) { return d_control_queue_pop(q_, &out_ev); }
  size_t popBatch(RtControlEvent* out_buf, size_t max_events) {
    return d_control_queue_pop_batch(q_, out_buf, max_events);
  }
  void clear() { d_control_queue_clear(q_); }

  /// Convenience helper: enqueue a real-time plugin parameter change.
  bool pushParamUpdate(int track_idx, int plugin_idx, uint32_t param_id,
                       double norm_val) {
    RtControlEvent ev{};
    ev.type = RtControlEventType::PARAM_UPDATE;
    ev.trackIndex = track_idx;
    ev.pluginIndex = plugin_idx;
    ev.paramId = param_id;
    ev.value0 = norm_val;
    return push(ev);
  }

  /// Convenience helper: enqueue a live MIDI NoteOn/NoteOff event.
  bool pushLiveMidiNote(int track_idx, uint8_t channel, uint8_t pitch,
                        float velocity, bool is_note_on, float pan = 0.0f) {
    RtControlEvent ev{};
    ev.type = RtControlEventType::LIVE_MIDI_NOTE;
    ev.trackIndex = track_idx;
    ev.paramId = (is_note_on ? (1u << 16) : 0u) |
                 (static_cast<uint32_t>(channel) << 8) |
                 static_cast<uint32_t>(pitch);
    ev.value1 = velocity;
    ev.value2 = pan;
    return push(ev);
  }

  /// Convenience helper: enqueue a transport command.
  bool pushTransportCmd(RtTransportAction action, double val0 = 0.0,
                        float val1 = 0.0f, float val2 = 0.0f) {
    RtControlEvent ev{};
    ev.type = RtControlEventType::TRANSPORT_CMD;
    ev.paramId = static_cast<uint32_t>(action);
    ev.value0 = val0;
    ev.value1 = val1;
    ev.value2 = val2;
    return push(ev);
  }

  RtControlQueue* raw() const { return q_; }

 private:
  RtControlQueue* q_ = nullptr;
};

}  // namespace hibiki
