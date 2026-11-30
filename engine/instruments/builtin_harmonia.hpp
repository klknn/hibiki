#pragma once

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

#include "engine/plugin/iplugin.hpp"

namespace hibiki {

/// Additive & Resynthesis Synthesizer (FL Harmor / Morphine & Ableton Operator
/// inspired).
/// Features a 128-partial harmonic oscillator bank with spectral filter
/// (cutoff, resonance, width, slope), Prism (inharmonic partial frequency
/// shift), Harmonizer (even/odd & octave partial boost), Blur (per-partial
/// amplitude attack/release smearing), and offline FFT sample-to-additive
/// partial extraction.
class BuiltinHarmonia : public IPlugin {
 public:
  static constexpr int kMaxVoices = 8;
  static constexpr int kNumPartials = 128;
  static constexpr int kTotalParams = 18;
  static constexpr const char* kPath = "builtin://harmonia";
  static constexpr const char* kName = "Harmonia";

  enum ParamId {
    P_FILTER_CUTOFF = 0,
    P_FILTER_RES = 1,
    P_FILTER_WIDTH = 2,
    P_FILTER_SLOPE = 3,
    P_PRISM = 4,
    P_HARM_MIX = 5,
    P_HARM_EVEN_ODD = 6,
    P_HARM_OCTAVE = 7,
    P_BLUR_ATTACK = 8,
    P_BLUR_RELEASE = 9,
    P_SPECTRAL_TILT = 10,
    P_ENV_ATTACK = 11,
    P_ENV_DECAY = 12,
    P_ENV_SUSTAIN = 13,
    P_ENV_RELEASE = 14,
    P_STEREO_SPREAD = 15,
    P_VOLUME = 16,
    P_ENABLE = 17,
  };

  BuiltinHarmonia();
  ~BuiltinHarmonia() override;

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

  /// Offline FFT analysis extracting 128 harmonic partial amplitudes from a
  /// mono audio buffer. If `fundamental_hz <= 0.0`, automatically detects the
  /// strongest fundamental peak in [40 Hz, 2000 Hz].
  bool analyzeSampleToPartials(const float* samples, int num_samples,
                               double sample_rate, double fundamental_hz = 0.0);

  /// Directly sets custom partial amplitudes (length <= kNumPartials).
  void setPartialAmplitudes(const float* amplitudes, int count);

  /// Reads back the current 128 partial amplitudes.
  std::vector<float> getPartialAmplitudes() const;

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

}  // namespace hibiki
