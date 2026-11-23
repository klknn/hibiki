#pragma once

#include <memory>
#include <string>
#include <vector>

#include "engine/plugin/iplugin.hpp"

namespace hibiki {

struct TrimDspState;

TrimDspState* d_trim_create();
void d_trim_destroy(TrimDspState* state);
void d_trim_reset(TrimDspState* state);
void d_trim_set_parameter(TrimDspState* state, uint32_t id, double value);
double d_trim_get_parameter(const TrimDspState* state, uint32_t id);
void d_trim_process(TrimDspState* state, const float* in_l, const float* in_r,
                    float* out_l, float* out_r, int num_samples,
                    double sample_rate);

// Utility processor ("Trim", builtin://trim): Gain (±36 dB), L/R phase invert,
// Channel mode (Stereo/L/R/Swap), Width (0-400%), Bass Mono crossover, DC HPF.
class BuiltinTrim : public IPlugin {
 public:
  static constexpr const char* kPath = "builtin://trim";
  static constexpr const char* kName = "Trim";

  enum ParamId {
    PARAM_GAIN = 0,
    PARAM_INVERT_L = 1,
    PARAM_INVERT_R = 2,
    PARAM_CHANNEL_MODE = 3,
    PARAM_WIDTH = 4,
    PARAM_BASS_MONO_ON = 5,
    PARAM_BASS_MONO_FREQ = 6,
    PARAM_DC_FILTER = 7,
    PARAM_ENABLE = 8,
    kTotalParams = 9,
  };

  enum ChannelMode {
    CH_STEREO = 0,
    CH_LEFT = 1,
    CH_RIGHT = 2,
    CH_SWAP = 3,
  };

  BuiltinTrim();
  ~BuiltinTrim() override;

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

  static double gainDbToNorm(float db) {
    return static_cast<double>((db + 36.0f) / 72.0f);
  }
  static double channelModeToNorm(ChannelMode m) {
    return static_cast<double>(m) / 3.0;
  }
  static double widthPercentToNorm(float pct) {
    return static_cast<double>(pct / 400.0f);
  }

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

}  // namespace hibiki
