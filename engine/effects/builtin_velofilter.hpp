#pragma once

#include <memory>
#include <string>
#include <vector>

#include "engine/plugin/iplugin.hpp"

namespace hibiki {

struct VeloFilterDspState;

VeloFilterDspState* d_velofilter_create();
void d_velofilter_destroy(VeloFilterDspState* state);
void d_velofilter_reset(VeloFilterDspState* state);
void d_velofilter_set_parameter(VeloFilterDspState* state, uint32_t id,
                                double value);
double d_velofilter_get_parameter(const VeloFilterDspState* state, uint32_t id);
void d_velofilter_process(VeloFilterDspState* state, const float* in_l,
                          const float* in_r, float* out_l, float* out_r,
                          int num_samples, double sample_rate, double tempo,
                          const float* sc_l, const float* sc_r);
float d_velofilter_norm_to_cutoff(double norm);
double d_velofilter_cutoff_to_norm(float hz);
float d_velofilter_get_env_level(const VeloFilterDspState* state);

// Creative Zero-Delay-Feedback (ZDF) Auto Filter ("VeloFilter",
// builtin://velofilter) with 12/24 dB LP/HP/BP, Notch, Comb, Morph modes,
// analog input drive, tempo-synced stereo LFO, and sidechain Envelope Follower.
class BuiltinVeloFilter : public IPlugin {
 public:
  static constexpr const char* kPath = "builtin://velofilter";
  static constexpr const char* kName = "VeloFilter";

  enum ParamId {
    PARAM_MODE = 0,
    PARAM_CUTOFF = 1,
    PARAM_RESONANCE = 2,
    PARAM_DRIVE = 3,
    PARAM_MORPH = 4,
    PARAM_LFO_RATE = 5,
    PARAM_LFO_SYNC = 6,
    PARAM_LFO_AMOUNT = 7,
    PARAM_LFO_PHASE = 8,
    PARAM_ENV_AMOUNT = 9,
    PARAM_ENV_ATTACK = 10,
    PARAM_ENV_RELEASE = 11,
    PARAM_ENV_RES_AMT = 12,
    PARAM_DRY_WET = 13,
    PARAM_ENABLE = 14,
    kTotalParams = 15,
  };

  enum FilterMode {
    MODE_LP12 = 0,
    MODE_LP24 = 1,
    MODE_HP12 = 2,
    MODE_HP24 = 3,
    MODE_BP12 = 4,
    MODE_BP24 = 5,
    MODE_NOTCH = 6,
    MODE_COMB = 7,
    MODE_MORPH = 8,
  };

  BuiltinVeloFilter();
  ~BuiltinVeloFilter() override;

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

  float getEnvLevel() const;

  static double modeToNorm(FilterMode m) {
    return static_cast<double>(m) / 8.0;
  }
  static float normToCutoff(double norm) {
    return d_velofilter_norm_to_cutoff(norm);
  }
  static double cutoffToNorm(float hz) {
    return d_velofilter_cutoff_to_norm(hz);
  }

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

}  // namespace hibiki
