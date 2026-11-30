#pragma once

#include <memory>
#include <string>
#include <vector>

#include "engine/plugin/iplugin.hpp"

namespace hibiki {

struct FlareDspState;

FlareDspState* d_flare_create();
void d_flare_destroy(FlareDspState* state);
void d_flare_reset(FlareDspState* state);
void d_flare_set_parameter(FlareDspState* state, uint32_t id, double value);
double d_flare_get_parameter(const FlareDspState* state, uint32_t id);
int d_flare_get_latency_samples(const FlareDspState* state);
void d_flare_process(FlareDspState* state, const float* in_l, const float* in_r,
                     float* out_l, float* out_r, int num_samples,
                     double sample_rate);

// Multi-stage oversampled saturator/waveshaper ("Flare", builtin://flare).
// 3 independent saturation stages, 7 transfer curves, 6 routing topologies,
// and 1x / 2x / 4x polyphase FIR oversampling with exact latency reporting.
class BuiltinFlare : public IPlugin {
 public:
  static constexpr const char* kPath = "builtin://flare";
  static constexpr const char* kName = "Flare";

  enum ParamId {
    PARAM_ROUTING = 0,
    PARAM_OVERSAMPLE = 1,
    PARAM_STAGE1_TYPE = 2,
    PARAM_STAGE1_DRIVE = 3,
    PARAM_STAGE1_BIAS = 4,
    PARAM_STAGE1_MIX = 5,
    PARAM_STAGE2_TYPE = 6,
    PARAM_STAGE2_DRIVE = 7,
    PARAM_STAGE2_BIAS = 8,
    PARAM_STAGE2_MIX = 9,
    PARAM_STAGE3_TYPE = 10,
    PARAM_STAGE3_DRIVE = 11,
    PARAM_STAGE3_BIAS = 12,
    PARAM_STAGE3_MIX = 13,
    PARAM_XOVER_LOW = 14,
    PARAM_XOVER_HIGH = 15,
    PARAM_FEEDBACK = 16,
    PARAM_FB_FREQ = 17,
    PARAM_FB_RES = 18,
    PARAM_OUTPUT_GAIN = 19,
    PARAM_DRY_WET = 20,
    PARAM_ENABLE = 21,
    kTotalParams = 22,
  };

  enum RoutingMode {
    ROUTING_SINGLE = 0,
    ROUTING_SERIAL = 1,
    ROUTING_PARALLEL = 2,
    ROUTING_MULTIBAND = 3,
    ROUTING_MID_SIDE = 4,
    ROUTING_FEEDBACK = 5,
  };

  enum CurveType {
    CURVE_SOFT_CLIP = 0,
    CURVE_TUBE_BIAS = 1,
    CURVE_TAPE = 2,
    CURVE_HARD_CLIP = 3,
    CURVE_WAVEFOLD = 4,
    CURVE_BIT_RECTIFY = 5,
    CURVE_DIODE = 6,
  };

  BuiltinFlare();
  ~BuiltinFlare() override;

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

  int getProgramCount() const override;
  std::string getProgramName(int index) const override;
  bool setProgram(int index) override;
  int getCurrentProgram() const override;

  static double routingToNorm(RoutingMode mode) {
    return static_cast<double>(mode) / 5.0;
  }
  static double curveToNorm(CurveType curve) {
    return static_cast<double>(curve) / 6.0;
  }
  static double oversampleToNorm(int factor) {
    if (factor >= 4) return 1.0;
    if (factor >= 2) return 0.5;
    return 0.0;
  }

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

}  // namespace hibiki
