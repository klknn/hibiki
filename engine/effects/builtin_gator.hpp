#pragma once

#include <memory>
#include <string>
#include <vector>

#include "engine/plugin/iplugin.hpp"

namespace hibiki {

struct GatorDspState;

GatorDspState* d_gator_create();
void d_gator_destroy(GatorDspState* state);
void d_gator_reset(GatorDspState* state);
void d_gator_set_parameter(GatorDspState* state, uint32_t id, double value);
double d_gator_get_parameter(const GatorDspState* state, uint32_t id);
int d_gator_get_latency_samples(const GatorDspState* state, double sample_rate);
float d_gator_get_gain_reduction_db(const GatorDspState* state);
bool d_gator_is_gate_open(const GatorDspState* state);
void d_gator_process(GatorDspState* state, const float* in_l, const float* in_r,
                     float* out_l, float* out_r, int num_samples,
                     double sample_rate, const float* sc_l, const float* sc_r);

// Noise Gate / Expander ("Gator", builtin://gator) with hysteresis (Return),
// ratio/floor, attack/hold/release, PDC-reported lookahead, flip ducking mode,
// and sidechain HPF/LPF filter.
class BuiltinGator : public IPlugin {
 public:
  static constexpr const char* kPath = "builtin://gator";
  static constexpr const char* kName = "Gator";

  enum ParamId {
    PARAM_THRESHOLD = 0,
    PARAM_RETURN = 1,
    PARAM_RATIO = 2,
    PARAM_FLOOR = 3,
    PARAM_ATTACK = 4,
    PARAM_HOLD = 5,
    PARAM_RELEASE = 6,
    PARAM_LOOKAHEAD = 7,
    PARAM_FLIP = 8,
    PARAM_SC_HPF = 9,
    PARAM_SC_LPF = 10,
    PARAM_ENABLE = 11,
    kTotalParams = 12,
  };

  BuiltinGator();
  ~BuiltinGator() override;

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
  int getLatencySamples() const override;

  float getGainReductionDb() const;
  bool isGateOpen() const;

  static double thresholdDbToNorm(float db) {
    return static_cast<double>((db + 80.0f) / 80.0f);
  }
  static double returnDbToNorm(float db) {
    return static_cast<double>(db / 24.0f);
  }
  static double floorDbToNorm(float db) {
    return static_cast<double>((db + 80.0f) / 80.0f);
  }
  static double lookaheadMsToNorm(float ms) {
    return static_cast<double>(ms / 10.0f);
  }

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

}  // namespace hibiki
