#pragma once

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

#include "engine/plugin/iplugin.hpp"

namespace hibiki {

/// Physical Modeling Synthesizer (Ableton Collision/Tension & FL Sakura
/// inspired).
/// Pluggable exciter (Mallet / Pick / Noise Burst / Bow) driving either a
/// Karplus-Strong waveguide string (fractional-delay Thiran allpass tuning) or
/// an inharmonic 16-mode modal resonator bank.
class BuiltinResona : public IPlugin {
 public:
  static constexpr int kMaxVoices = 8;
  static constexpr int kNumModes = 16;
  static constexpr int kTotalParams = 16;
  static constexpr const char* kPath = "builtin://resona";
  static constexpr const char* kName = "Resona";

  enum ResonatorMode {
    RESONATOR_STRING = 0,
    RESONATOR_MODAL = 1,
  };

  enum ExciterType {
    EXCITER_MALLET = 0,
    EXCITER_PICK = 1,
    EXCITER_NOISE_BURST = 2,
    EXCITER_BOW = 3,
  };

  enum ModalMaterial {
    MATERIAL_HARMONIC = 0,
    MATERIAL_MARIMBA = 1,
    MATERIAL_BELL = 2,
    MATERIAL_PLATE = 3,
  };

  enum ParamId {
    P_RESONATOR_MODE = 0,
    P_EXCITER_TYPE = 1,
    P_EXCITER_LEVEL = 2,
    P_EXCITER_HARDNESS = 3,
    P_EXCITER_TIME = 4,
    P_DAMPING = 5,
    P_BRIGHTNESS = 6,
    P_DECAY = 7,
    P_RELEASE = 8,
    P_MATERIAL = 9,
    P_INHARMONICITY = 10,
    P_SPREAD = 11,
    P_STEREO_WIDTH = 12,
    P_TUNE_CENTS = 13,
    P_VOLUME = 14,
    P_ENABLE = 15,
  };

  BuiltinResona();
  ~BuiltinResona() override;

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

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

}  // namespace hibiki
