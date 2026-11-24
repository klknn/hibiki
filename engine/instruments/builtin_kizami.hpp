#pragma once

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

#include "engine/core/time_stretch.hpp"
#include "engine/plugin/iplugin.hpp"

namespace hibiki {

/// Per-slice configuration for Kizami Slice Mode.
struct KizamiSliceInfo {
  int start_sample = 0;
  int end_sample = 0;
  float pitch_semitones = 0.0f;
  float pan = 0.0f;
  float lp_cutoff_hz = 20000.0f;
  float hp_cutoff_hz = 20.0f;
  bool reverse = false;
  float gain = 1.0f;
  int choke_group = 0;  // 0 = none, 1..8 = choke group
};

/// Multi-zone sample mapping configuration for Kizami Multi-Zone Mode.
struct KizamiZoneConfig {
  int low_note = 0;
  int high_note = 127;
  int root_note = 60;
  int low_vel = 0;
  int high_vel = 127;
  int vel_xfade_low = 0;
  int vel_xfade_high = 0;
  int rr_group = 0;  // 0 = none, 1..16 = round-robin group
  int rr_index = 0;  // 0-based index within rr_group
  bool loop_enabled = false;
  int loop_start = 0;
  int loop_end = 0;
  int loop_xfade_samples = 0;
  float gain = 1.0f;
  float pan = 0.0f;
  float tune_semitones = 0.0f;
  float lp_cutoff_hz = 20000.0f;
  float hp_cutoff_hz = 20.0f;
  WarpModeCode warp_mode = WarpModeCode::OFF;
  double original_bpm = 120.0;
};

/// Tempo-aligned MIDI note event exported from detected slices.
struct KizamiExportedMidiEvent {
  int sample_offset = 0;
  double beat_position = 0.0;
  double duration_beats = 0.25;
  int pitch = 36;
  float velocity = 1.0f;
};

/// Kizami — Pro Transient Auto-Slicer & Multi-Zone Sampler
/// (FL Slicex / DirectWave & Ableton Simpler / Sampler inspired).
///
/// Slice Mode: spectral-flux + energy-onset transient detection mapping slices
/// starting at C2 (MIDI 36) with per-slice pitch, pan, LP/HP filter, reverse,
/// gain, choke groups, and Export Slices to MIDI Pattern.
///
/// Multi-Zone Mode: up to 64 zones with key-ranges, velocity-layer splits with
/// optional crossfade, round-robin group cycling, loop points with crossfade,
/// and non-destructive tempo-sync via Phase 4 TimeStretcher.
class BuiltinKizami : public IPlugin {
 public:
  static constexpr int kMaxVoices = 16;
  static constexpr int kMaxSlices = 64;
  static constexpr int kMaxZones = 64;
  static constexpr int kBaseSliceNote = 36;  // C2
  static constexpr int kTotalParams = 32;
  static constexpr const char* kPath = "builtin://kizami";
  static constexpr const char* kName = "Kizami";

  enum Mode {
    MODE_SLICE = 0,
    MODE_MULTI_ZONE = 1,
  };

  enum ParamId {
    P_MODE = 0,
    P_SENSITIVITY = 1,
    P_MIN_SLICE_MS = 2,
    P_WARP_MODE = 3,
    P_ORIG_BPM = 4,
    P_AMP_A = 5,
    P_AMP_D = 6,
    P_AMP_S = 7,
    P_AMP_R = 8,
    P_FILT_CUT = 9,
    P_FILT_RES = 10,
    P_PITCH = 11,
    P_VOLUME = 12,
    P_ENABLE = 13,
    P_SEL_SLICE = 14,
    P_SLICE_START = 15,
    P_SLICE_END = 16,
    P_SLICE_PITCH = 17,
    P_SLICE_PAN = 18,
    P_SLICE_LP = 19,
    P_SLICE_HP = 20,
    P_SLICE_REV = 21,
    P_SLICE_GAIN = 22,
    P_SLICE_CHOKE = 23,
    P_MARKER_0 = 24,
    P_MARKER_1 = 25,
    P_MARKER_2 = 26,
    P_MARKER_3 = 27,
    P_MARKER_4 = 28,
    P_MARKER_5 = 29,
    P_MARKER_6 = 30,
    P_MARKER_7 = 31,
  };

  BuiltinKizami();
  ~BuiltinKizami() override;

  bool load(const std::string& path, int plugin_index = 0,
            double sample_rate = 48000.0) override;
  void showEditor() override {}
  void stopEditor() override {}
  void process(float** inputs, float** outputs, int num_samples,
               const HostProcessContext& context,
               const std::vector<MidiNoteEvent>& events,
               float** sidechain = nullptr) override;

  int getParameterCount() const override;
  bool getParameterInfo(int index, VstParamInfo& info) const override;
  void setParameterValue(uint32_t id, double value) override;
  double getParameterValue(uint32_t id) const override;
  const std::string& getName() const override;
  const std::string& getPath() const override;
  int getPluginIndex() const override;
  bool isInstrument() const override;

  bool getState(std::vector<uint8_t>& state) const override;
  bool setState(const std::vector<uint8_t>& state) override;

  // --- Sample & Slice Mode API ---

  /// Loads a WAV file into the slicer sample buffer and runs transient
  /// detection.
  bool loadSample(const std::string& wav_path);

  /// Loads an interleaved float buffer (1 or 2 channels) and runs transient
  /// detection.
  bool loadSampleBuffer(const float* interleaved, int num_frames, int channels,
                        double sample_rate);

  /// Re-runs spectral-flux / energy-onset transient detection with current
  /// sensitivity & min-slice-interval parameters. Returns detected slice count.
  int detectTransients();

  int getSliceCount() const;
  bool getSlice(int index, KizamiSliceInfo& out) const;
  bool setSlice(int index, const KizamiSliceInfo& info);
  int getSampleLengthFrames() const;
  double getSampleRateFile() const;

  /// Generates a tempo-aligned MIDI note sequence corresponding to the detected
  /// slice positions (for "Export Slices to MIDI Pattern" workflows).
  std::vector<KizamiExportedMidiEvent> exportSlicesToMidiEvents(
      double bpm = 120.0) const;

  // --- Multi-Zone Mode API ---

  void clearZones();
  /// Adds a zone with its own interleaved float sample buffer (1 or 2
  /// channels). Returns the zone index [0..kMaxZones-1], or -1 on error.
  int addZone(const KizamiZoneConfig& config, const float* interleaved,
              int num_frames, int channels, double sample_rate);
  int getZoneCount() const;
  bool getZoneConfig(int index, KizamiZoneConfig& out) const;

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

}  // namespace hibiki
