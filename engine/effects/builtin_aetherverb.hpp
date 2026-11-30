#pragma once

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

#include "engine/plugin/iplugin.hpp"

namespace hibiki {

struct AetherVerbDspState;

AetherVerbDspState* d_aetherverb_create(double sample_rate);
void d_aetherverb_destroy(AetherVerbDspState* state);
void d_aetherverb_reset(AetherVerbDspState* state);
void d_aetherverb_set_parameter(AetherVerbDspState* state, uint32_t id,
                                double value);
double d_aetherverb_get_parameter(const AetherVerbDspState* state, uint32_t id);
void d_aetherverb_load_ir(AetherVerbDspState* state, const float* ir_l,
                          const float* ir_r, int num_samples);
void d_aetherverb_process(AetherVerbDspState* state, const float* in_l,
                          const float* in_r, float* out_l, float* out_r,
                          int num_samples, double sample_rate, double tempo);

// Hybrid Convolution + Modulated 8-Channel FDN Shimmer Reverb ("AetherVerb",
// builtin://aetherverb) with Serial/Parallel/Algo-Only/Conv-Only routing,
// +12/-12 st Shimmer, Freeze infinite sustain, tempo-synced Pre-Delay, and
// dry-signal ducking.
class BuiltinAetherVerb : public IPlugin {
 public:
  static constexpr const char* kPath = "builtin://aetherverb";
  static constexpr const char* kName = "AetherVerb";

  enum ParamId {
    PARAM_MODE = 0,
    PARAM_BLEND = 1,
    PARAM_DECAY = 2,
    PARAM_DAMPING = 3,
    PARAM_SHIMMER = 4,
    PARAM_SHIMMER_PITCH = 5,
    PARAM_FREEZE = 6,
    PARAM_PRE_DELAY = 7,
    PARAM_PRE_DELAY_SYNC = 8,
    PARAM_MOD_DEPTH = 9,
    PARAM_DUCKING = 10,
    PARAM_MIX = 11,
    PARAM_ENABLE = 12,
    kTotalParams = 13,
  };

  enum RoutingMode {
    MODE_SERIAL = 0,
    MODE_PARALLEL = 1,
    MODE_ALGO_ONLY = 2,
    MODE_CONV_ONLY = 3,
  };

  BuiltinAetherVerb();
  ~BuiltinAetherVerb() override;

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

  int getProgramCount() const override;
  std::string getProgramName(int index) const override;
  bool setProgram(int index) override;
  int getCurrentProgram() const override;

  void loadIRSamples(const float* ir_l, const float* ir_r, int num_samples);

  static double modeToNorm(RoutingMode m) {
    return static_cast<double>(m) / 3.0;
  }

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

}  // namespace hibiki
