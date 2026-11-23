#pragma once

#include <cmath>
#include <cstddef>
#include <cstdint>

namespace hibiki {

struct TempoSequence;

/// Strong compile-time musical time types (mirroring
/// engine/core/tempo_sequence.d).
struct BeatDuration {
  double value = 0.0;
  constexpr explicit BeatDuration(double v = 0.0) : value(v) {}
  constexpr BeatDuration operator+(BeatDuration o) const {
    return BeatDuration(value + o.value);
  }
  constexpr BeatDuration operator-(BeatDuration o) const {
    return BeatDuration(value - o.value);
  }
  constexpr BeatDuration operator*(double s) const {
    return BeatDuration(value * s);
  }
  constexpr bool operator==(BeatDuration o) const { return value == o.value; }
  constexpr bool operator<(BeatDuration o) const { return value < o.value; }
};

struct BeatPos {
  double value = 0.0;
  constexpr explicit BeatPos(double v = 0.0) : value(v) {}
  constexpr BeatPos operator+(BeatDuration d) const {
    return BeatPos(value + d.value);
  }
  constexpr BeatPos operator-(BeatDuration d) const {
    return BeatPos(value - d.value);
  }
  constexpr BeatDuration operator-(BeatPos o) const {
    return BeatDuration(value - o.value);
  }
  constexpr bool operator==(BeatPos o) const { return value == o.value; }
  constexpr bool operator<(BeatPos o) const { return value < o.value; }
  constexpr bool operator<=(BeatPos o) const { return value <= o.value; }
  constexpr bool operator>(BeatPos o) const { return value > o.value; }
  constexpr bool operator>=(BeatPos o) const { return value >= o.value; }
};

struct SamplePos {
  double value = 0.0;
  constexpr explicit SamplePos(double v = 0.0) : value(v) {}
  int64_t rounded() const { return static_cast<int64_t>(std::llround(value)); }
  constexpr SamplePos operator+(SamplePos o) const {
    return SamplePos(value + o.value);
  }
  constexpr SamplePos operator-(SamplePos o) const {
    return SamplePos(value - o.value);
  }
  constexpr bool operator==(SamplePos o) const { return value == o.value; }
  constexpr bool operator<(SamplePos o) const { return value < o.value; }
};

struct Seconds {
  double value = 0.0;
  constexpr explicit Seconds(double v = 0.0) : value(v) {}
  constexpr Seconds operator+(Seconds o) const {
    return Seconds(value + o.value);
  }
  constexpr Seconds operator-(Seconds o) const {
    return Seconds(value - o.value);
  }
  constexpr bool operator==(Seconds o) const { return value == o.value; }
  constexpr bool operator<(Seconds o) const { return value < o.value; }
};

struct TempoEventData {
  BeatPos beat;
  double bpm = 120.0;
  bool is_ramp = false;
};

struct TimeSigEventData {
  BeatPos beat;
  int num = 4;
  int denom = 4;
};

struct BarBeatPos {
  int bar = 1;
  double beat_in_bar = 0.0;
  int num = 4;
  int denom = 4;
};

extern "C" {
TempoSequence* d_tempo_seq_create(double default_bpm, int num, int denom);
void d_tempo_seq_destroy(TempoSequence* seq);
void d_tempo_seq_reset(TempoSequence* seq, double default_bpm, int num,
                       int denom);
void d_tempo_seq_clear_tempo(TempoSequence* seq);
void d_tempo_seq_clear_time_sig(TempoSequence* seq);
bool d_tempo_seq_add_tempo(TempoSequence* seq, double beat, double bpm,
                           bool is_ramp);
bool d_tempo_seq_add_time_sig(TempoSequence* seq, double beat, int num,
                              int denom);
size_t d_tempo_seq_tempo_count(const TempoSequence* seq);
bool d_tempo_seq_get_tempo(const TempoSequence* seq, size_t idx,
                           double* out_beat, double* out_bpm,
                           bool* out_is_ramp);
size_t d_tempo_seq_time_sig_count(const TempoSequence* seq);
bool d_tempo_seq_get_time_sig(const TempoSequence* seq, size_t idx,
                              double* out_beat, int* out_num, int* out_denom);
double d_tempo_seq_bpm_at_beat(const TempoSequence* seq, double beat);
double d_tempo_seq_beat_to_sec(const TempoSequence* seq, double beat);
double d_tempo_seq_sec_to_beat(const TempoSequence* seq, double sec);
double d_tempo_seq_beat_to_sample(const TempoSequence* seq, double beat,
                                  double sample_rate);
double d_tempo_seq_sample_to_beat(const TempoSequence* seq, double sample,
                                  double sample_rate);
void d_tempo_seq_beat_to_bar_beat(const TempoSequence* seq, double beat,
                                  int* out_bar, double* out_beat_in_bar,
                                  int* out_num, int* out_denom);
double d_tempo_seq_bar_beat_to_beat(const TempoSequence* seq, int bar,
                                    double beat_in_bar);
}

/// RAII wrapper around the @nogc -betterC D TempoSequence.
class TempoSequenceHandle {
 public:
  explicit TempoSequenceHandle(double default_bpm = 120.0, int num = 4,
                               int denom = 4)
      : seq_(d_tempo_seq_create(default_bpm, num, denom)) {}
  ~TempoSequenceHandle() { d_tempo_seq_destroy(seq_); }

  TempoSequenceHandle(const TempoSequenceHandle&) = delete;
  TempoSequenceHandle& operator=(const TempoSequenceHandle&) = delete;

  void reset(double default_bpm = 120.0, int num = 4, int denom = 4) {
    d_tempo_seq_reset(seq_, default_bpm, num, denom);
  }
  void clearTempoEvents() { d_tempo_seq_clear_tempo(seq_); }
  void clearTimeSigEvents() { d_tempo_seq_clear_time_sig(seq_); }

  bool addTempoEvent(BeatPos beat, double bpm, bool is_ramp = false) {
    return d_tempo_seq_add_tempo(seq_, beat.value, bpm, is_ramp);
  }
  bool addTimeSigEvent(BeatPos beat, int num, int denom) {
    return d_tempo_seq_add_time_sig(seq_, beat.value, num, denom);
  }

  size_t tempoCount() const { return d_tempo_seq_tempo_count(seq_); }
  bool getTempoEvent(size_t idx, TempoEventData& out) const {
    return d_tempo_seq_get_tempo(seq_, idx, &out.beat.value, &out.bpm,
                                 &out.is_ramp);
  }

  size_t timeSigCount() const { return d_tempo_seq_time_sig_count(seq_); }
  bool getTimeSigEvent(size_t idx, TimeSigEventData& out) const {
    return d_tempo_seq_get_time_sig(seq_, idx, &out.beat.value, &out.num,
                                    &out.denom);
  }

  double bpmAtBeat(BeatPos b) const {
    return d_tempo_seq_bpm_at_beat(seq_, b.value);
  }
  Seconds beatToSeconds(BeatPos b) const {
    return Seconds(d_tempo_seq_beat_to_sec(seq_, b.value));
  }
  BeatPos secondsToBeat(Seconds s) const {
    return BeatPos(d_tempo_seq_sec_to_beat(seq_, s.value));
  }
  SamplePos beatToSample(BeatPos b, double sample_rate) const {
    return SamplePos(d_tempo_seq_beat_to_sample(seq_, b.value, sample_rate));
  }
  BeatPos sampleToBeat(SamplePos s, double sample_rate) const {
    return BeatPos(d_tempo_seq_sample_to_beat(seq_, s.value, sample_rate));
  }
  BarBeatPos beatToBarBeat(BeatPos b) const {
    BarBeatPos bb;
    d_tempo_seq_beat_to_bar_beat(seq_, b.value, &bb.bar, &bb.beat_in_bar,
                                 &bb.num, &bb.denom);
    return bb;
  }
  BeatPos barBeatToBeat(int bar, double beat_in_bar) const {
    return BeatPos(d_tempo_seq_bar_beat_to_beat(seq_, bar, beat_in_bar));
  }

  TempoSequence* raw() const { return seq_; }

 private:
  TempoSequence* seq_ = nullptr;
};

}  // namespace hibiki
