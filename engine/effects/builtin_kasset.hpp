#pragma once

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

#include "engine/plugin/iplugin.hpp"

namespace hibiki {

struct KassetDspState;

KassetDspState* d_kasset_create(double sample_rate);
void d_kasset_destroy(KassetDspState* state);
void d_kasset_reset(KassetDspState* state);
void d_kasset_set_parameter(KassetDspState* state, uint32_t id, double value);
double d_kasset_get_parameter(const KassetDspState* state, uint32_t id);
float d_kasset_norm_to_division_beats(double norm);
void d_kasset_process(KassetDspState* state, const float* in_l,
                      const float* in_r, float* out_l, float* out_r,
                      int num_samples, double sample_rate, double tempo);

// Analog Tape & BBD Echo ("Kasset", builtin://kasset) with Dual/Ping-Pong/M-S
// tempo-synced delay, tape saturation, wow & flutter modulation, feedback
// diffusion network, resonant HP/LP filters, and ducking.
class BuiltinKasset : public IPlugin {
 public:
  static constexpr const char* kPath = "builtin://kasset";
  static constexpr const char* kName = "Kasset";

  enum ParamId {
    PARAM_MODE = 0,
    PARAM_SYNC = 1,
    PARAM_TIME_L = 2,
    PARAM_TIME_R = 3,
    PARAM_FEEDBACK = 4,
    PARAM_SATURATION = 5,
    PARAM_WOW = 6,
    PARAM_FLUTTER = 7,
    PARAM_DIFFUSION = 8,
    PARAM_HP_FREQ = 9,
    PARAM_LP_FREQ = 10,
    PARAM_FILTER_RES = 11,
    PARAM_DUCKING = 12,
    PARAM_MIX = 13,
    PARAM_ENABLE = 14,
    kTotalParams = 15,
  };

  enum StereoMode {
    MODE_STEREO = 0,
    MODE_PING_PONG = 1,
    MODE_MID_SIDE = 2,
  };

  BuiltinKasset();
  ~BuiltinKasset() override;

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

  static double modeToNorm(StereoMode m) {
    return static_cast<double>(m) / 2.0;
  }
  static float normToDivisionBeats(double norm) {
    return d_kasset_norm_to_division_beats(norm);
  }

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

}  // namespace hibiki
