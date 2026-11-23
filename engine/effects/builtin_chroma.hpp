#pragma once

#include <memory>
#include <string>
#include <vector>

#include "engine/plugin/iplugin.hpp"

namespace hibiki {

struct ChromaDspState;

ChromaDspState* d_chroma_create();
void d_chroma_destroy(ChromaDspState* state);
void d_chroma_reset(ChromaDspState* state);
void d_chroma_set_parameter(ChromaDspState* state, uint32_t id, double value);
double d_chroma_get_parameter(const ChromaDspState* state, uint32_t id);
void d_chroma_process(ChromaDspState* state, const float* in_l,
                      const float* in_r, float* out_l, float* out_r,
                      int num_samples, double sample_rate);
float d_chroma_get_detected_hz(const ChromaDspState* state);
int d_chroma_get_midi_note(const ChromaDspState* state);
float d_chroma_get_cents_offset(const ChromaDspState* state);
float d_chroma_get_confidence(const ChromaDspState* state);

// YIN chromatic pitch detector / tuner ("Chroma", builtin://chroma).
class BuiltinChroma : public IPlugin {
 public:
  static constexpr const char* kPath = "builtin://chroma";
  static constexpr const char* kName = "Chroma";

  enum ParamId {
    PARAM_REF_A4 = 0,
    PARAM_ENABLE = 1,
    kTotalParams = 2,
  };

  BuiltinChroma();
  ~BuiltinChroma() override;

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

  float getDetectedHz() const;
  int getMidiNote() const;
  float getCentsOffset() const;
  float getConfidence() const;

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

}  // namespace hibiki
