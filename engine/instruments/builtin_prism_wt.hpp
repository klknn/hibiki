#pragma once

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

#include "engine/plugin/iplugin.hpp"

namespace hibiki {

/// Dual Morphing Wavetable Synthesizer (Ableton Wavetable / FL FLEX inspired).
/// Features 2 mipmapped band-limited wavetable oscillators (Basic, Analog,
/// Digital, Vocal, FM banks + custom .wav import), real-time Warp modes
/// (Sync, Fold, Bend, PWM, FM), Sub Oscillator, Noise, up to 8-voice Unison
/// (Classic, Shimmer, Noise, Phase-Spread), dual ZDF filters
/// (Serial/Parallel/Split), 3 ADSR envelopes, 2 per-voice LFOs, and an 8-slot
/// modulation matrix.
class BuiltinPrismWT : public IPlugin {
 public:
  static constexpr int kMaxVoices = 8;
  static constexpr int kMaxUnison = 8;
  static constexpr int kNumModSlots = 8;
  static constexpr int kTotalParams = 80;
  static constexpr const char* kPath = "builtin://prism_wt";
  static constexpr const char* kName = "PrismWT";

  enum Bank {
    BANK_BASIC = 0,
    BANK_ANALOG = 1,
    BANK_DIGITAL = 2,
    BANK_VOCAL = 3,
    BANK_FM = 4,
    BANK_CUSTOM = 5,
  };

  enum WarpMode {
    WARP_NONE = 0,
    WARP_SYNC = 1,
    WARP_FOLD = 2,
    WARP_BEND = 3,
    WARP_PWM = 4,
    WARP_FM = 5,
  };

  enum UnisonMode {
    UNISON_CLASSIC = 0,
    UNISON_SHIMMER = 1,
    UNISON_NOISE = 2,
    UNISON_PHASE_SPREAD = 3,
  };

  enum FilterType {
    FILT_LP12 = 0,
    FILT_LP24 = 1,
    FILT_HP12 = 2,
    FILT_BP12 = 3,
    FILT_NOTCH = 4,
  };

  enum FilterRouting {
    ROUTE_SERIAL = 0,
    ROUTE_PARALLEL = 1,
    ROUTE_SPLIT = 2,
  };

  enum ModSource {
    MOD_SRC_NONE = 0,
    MOD_SRC_ENV1 = 1,
    MOD_SRC_ENV2 = 2,
    MOD_SRC_ENV3 = 3,
    MOD_SRC_LFO1 = 4,
    MOD_SRC_LFO2 = 5,
    MOD_SRC_VELOCITY = 6,
    MOD_SRC_KEYTRACK = 7,
  };

  enum ModDest {
    MOD_DST_NONE = 0,
    MOD_DST_OSCA_POS = 1,
    MOD_DST_OSCA_WARP = 2,
    MOD_DST_OSCA_PITCH = 3,
    MOD_DST_OSCB_POS = 4,
    MOD_DST_OSCB_WARP = 5,
    MOD_DST_OSCB_PITCH = 6,
    MOD_DST_FILT1_CUT = 7,
    MOD_DST_FILT1_RES = 8,
    MOD_DST_FILT2_CUT = 9,
    MOD_DST_FILT2_RES = 10,
    MOD_DST_AMP_LEVEL = 11,
    MOD_DST_PAN = 12,
  };

  enum ParamId {
    // Osc A (0..8)
    P_OSCA_BANK = 0,
    P_OSCA_POS = 1,
    P_OSCA_WARP_MODE = 2,
    P_OSCA_WARP_AMT = 3,
    P_OSCA_OCT = 4,
    P_OSCA_SEMI = 5,
    P_OSCA_FINE = 6,
    P_OSCA_LEVEL = 7,
    P_OSCA_PAN = 8,

    // Osc B (9..17)
    P_OSCB_BANK = 9,
    P_OSCB_POS = 10,
    P_OSCB_WARP_MODE = 11,
    P_OSCB_WARP_AMT = 12,
    P_OSCB_OCT = 13,
    P_OSCB_SEMI = 14,
    P_OSCB_FINE = 15,
    P_OSCB_LEVEL = 16,
    P_OSCB_PAN = 17,

    // Sub & Noise (18..22)
    P_SUB_WAVE = 18,
    P_SUB_OCT = 19,
    P_SUB_LEVEL = 20,
    P_NOISE_TYPE = 21,
    P_NOISE_LEVEL = 22,

    // Unison (23..26)
    P_UNISON_VOICES = 23,
    P_UNISON_MODE = 24,
    P_UNISON_DETUNE = 25,
    P_UNISON_SPREAD = 26,

    // Dual ZDF Filters (27..35)
    P_FILT1_TYPE = 27,
    P_FILT1_CUT = 28,
    P_FILT1_RES = 29,
    P_FILT1_DRIVE = 30,
    P_FILT2_TYPE = 31,
    P_FILT2_CUT = 32,
    P_FILT2_RES = 33,
    P_FILT2_DRIVE = 34,
    P_FILT_ROUTING = 35,

    // 3 ADSR Envelopes (36..47)
    P_ENV1_A = 36,
    P_ENV1_D = 37,
    P_ENV1_S = 38,
    P_ENV1_R = 39,
    P_ENV2_A = 40,
    P_ENV2_D = 41,
    P_ENV2_S = 42,
    P_ENV2_R = 43,
    P_ENV3_A = 44,
    P_ENV3_D = 45,
    P_ENV3_S = 46,
    P_ENV3_R = 47,

    // 2 Per-Voice LFOs (48..53)
    P_LFO1_SHAPE = 48,
    P_LFO1_RATE = 49,
    P_LFO1_RETRIG = 50,
    P_LFO2_SHAPE = 51,
    P_LFO2_RATE = 52,
    P_LFO2_RETRIG = 53,

    // 8-Slot Modulation Matrix (54..77): 3 params per slot (Src, Dst, Amt)
    P_MOD0_SRC = 54,
    P_MOD0_DST = 55,
    P_MOD0_AMT = 56,
    P_MOD1_SRC = 57,
    P_MOD1_DST = 58,
    P_MOD1_AMT = 59,
    P_MOD2_SRC = 60,
    P_MOD2_DST = 61,
    P_MOD2_AMT = 62,
    P_MOD3_SRC = 63,
    P_MOD3_DST = 64,
    P_MOD3_AMT = 65,
    P_MOD4_SRC = 66,
    P_MOD4_DST = 67,
    P_MOD4_AMT = 68,
    P_MOD5_SRC = 69,
    P_MOD5_DST = 70,
    P_MOD5_AMT = 71,
    P_MOD6_SRC = 72,
    P_MOD6_DST = 73,
    P_MOD6_AMT = 74,
    P_MOD7_SRC = 75,
    P_MOD7_DST = 76,
    P_MOD7_AMT = 77,

    // Master (78..79)
    P_VOLUME = 78,
    P_ENABLE = 79,
  };

  BuiltinPrismWT();
  ~BuiltinPrismWT() override;

  bool load(const std::string& path, int plugin_index = 0,
            double sample_rate = 44100.0) override;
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

  int getProgramCount() const override;
  std::string getProgramName(int index) const override;
  bool setProgram(int index) override;
  int getCurrentProgram() const override;

  /// Imports a custom wavetable from a `.wav` file for Osc A (0) or Osc B (1)
  /// and automatically switches that oscillator to BANK_CUSTOM.
  bool loadWavetableFromWav(int osc_index, const std::string& wav_path,
                            int frame_size = 2048);

  /// Imports raw float wavetable samples (mono frames concatenated, each of
  /// `frame_size` samples) for Osc A (0) or Osc B (1) and builds band-limited
  /// mipmaps.
  bool loadWavetableSamples(int osc_index, const float* samples,
                            int num_samples, int frame_size = 2048);

  /// Convenience helper to configure one of the 8 modulation matrix slots.
  void setModSlot(int slot, ModSource src, ModDest dst, float amount);

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

}  // namespace hibiki
