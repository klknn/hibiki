#pragma once

#include <cstddef>

namespace hibiki {

struct OnsetEventPod {
  size_t sample_pos = 0;
  double time_sec = 0.0;
  double strength = 0.0;
};

struct TempoDetectResultPod {
  double bpm = 120.0;
  double confidence = 0.0;
  double first_beat_sec = 0.0;
};

struct AnalysisWarpMarkerPod {
  double sample_pos = 0.0;
  double beat_pos = 0.0;
};

extern "C" {
size_t d_detect_audio_onsets(const float* src_interleaved, size_t src_frames,
                             int num_channels, double sample_rate,
                             double sensitivity, double min_ioi_sec,
                             OnsetEventPod* out_events, size_t max_out);

TempoDetectResultPod d_detect_audio_tempo_bpm(const float* src_interleaved,
                                              size_t src_frames,
                                              int num_channels,
                                              double sample_rate,
                                              double min_bpm, double max_bpm);

size_t d_build_auto_warp_markers(const float* src_interleaved,
                                 size_t src_frames, int num_channels,
                                 double sample_rate, double detected_bpm,
                                 double first_beat_sec, double beats_per_marker,
                                 bool snap_to_onsets,
                                 AnalysisWarpMarkerPod* out_markers,
                                 size_t max_out);
}

}  // namespace hibiki
