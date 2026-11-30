#pragma once

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

#include "engine/plugin/iplugin.hpp"

namespace hibiki {

/// Granular Texture Synthesizer (Ableton Granulator III / FL Granulizer
/// inspired). Supports Classic, Loop, and Cloud modes with up to 64
/// simultaneous @nogc grains per voice, Hann/Tukey/Triangle/Percussive window
/// shapes, stereo pan spread, arbitrary sample loading, built-in default
/// harmonic texture buffer, and Live Capture from sidechain/input audio.
class BuiltinNebula : public IPlugin {
 public:
  static constexpr int kMaxVoices = 4;
  static constexpr int kMaxGrainsPerVoice = 64;
  static constexpr int kTotalParams = 19;
  static constexpr const char* kPath = "builtin://nebula";
  static constexpr const char* kName = "Nebula";

  enum Mode {
    MODE_CLASSIC = 0,
    MODE_LOOP = 1,
    MODE_CLOUD = 2,
  };

  enum WindowShape {
    WIN_HANN = 0,
    WIN_TUKEY = 1,
    WIN_TRIANGLE = 2,
    WIN_PERCUSSIVE = 3,
  };

  enum ParamId {
    P_MODE = 0,
    P_POSITION = 1,
    P_SPRAY = 2,
    P_GRAIN_SIZE = 3,
    P_DENSITY = 4,
    P_PITCH = 5,
    P_PITCH_RAND = 6,
    P_WINDOW = 7,
    P_PAN_SPREAD = 8,
    P_LIVE_CAPTURE = 9,
    P_AMP_A = 10,
    P_AMP_D = 11,
    P_AMP_S = 12,
    P_AMP_R = 13,
    P_FILT_CUT = 14,
    P_FILT_RES = 15,
    P_ROOT_NOTE = 16,
    P_VOLUME = 17,
    P_ENABLE = 18,
  };

  BuiltinNebula();
  ~BuiltinNebula() override;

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

  /// Loads a WAV file into Nebula's sample buffer and selects it as source.
  bool loadSample(const std::string& wav_path);

  /// Loads an arbitrary interleaved float buffer (1 or 2 channels) into
  /// Nebula's sample buffer and selects it as source.
  bool loadSampleBuffer(const float* interleaved, int num_frames, int channels,
                        double sample_rate);

  /// Returns the current number of active grains across all voices.
  int getActiveGrainCount() const;

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

}  // namespace hibiki
