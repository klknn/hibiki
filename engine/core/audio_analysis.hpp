#pragma once

#include <cstddef>

namespace hibiki {

struct OnsetEventPod {
  size_t sample_pos;
  double time_sec;
  double strength;
};

struct TempoDetectResultPod {
  double bpm;
  double confidence;
  double first_beat_sec;
};

struct AnalysisWarpMarkerPod {
  double sample_pos;
  double beat_pos;
};

struct ExtractedMidiNotePod {
  double start_sec;
  double duration_sec;
  int pitch;
  int velocity;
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

size_t d_extract_drums_to_midi(const float* src_interleaved, size_t src_frames,
                               int num_channels, double sample_rate,
                               double sensitivity,
                               ExtractedMidiNotePod* out_notes, size_t max_out);

size_t d_extract_melody_to_midi(const float* src_interleaved, size_t src_frames,
                                int num_channels, double sample_rate,
                                double min_note_sec,
                                ExtractedMidiNotePod* out_notes,
                                size_t max_out);

void d_compute_spectrogram_summary(const float* src_interleaved,
                                   size_t src_frames, int num_channels,
                                   double sample_rate, float* out_grid,
                                   int num_cols, int num_bins);
}

}  // namespace hibiki
