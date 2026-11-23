#pragma once

#include <atomic>
#include <memory>
#include <string>
#include <vector>

#include "engine/core/fft.hpp"
#include "engine/plugin/iplugin.hpp"

namespace hibiki {

struct SpectraDspState;

SpectraDspState* d_spectra_create();
void d_spectra_destroy(SpectraDspState* state);
void d_spectra_reset(SpectraDspState* state);
void d_spectra_set_parameter(SpectraDspState* state, uint32_t id, double value);
double d_spectra_get_parameter(const SpectraDspState* state, uint32_t id);
void d_spectra_process(SpectraDspState* state, const float* in_l,
                       const float* in_r, float* out_l, float* out_r,
                       int num_samples, double sample_rate);
float d_spectra_get_momentary_lufs(const SpectraDspState* state);
float d_spectra_get_short_term_lufs(const SpectraDspState* state);
float d_spectra_get_integrated_lufs(const SpectraDspState* state);
float d_spectra_get_true_peak_db(const SpectraDspState* state);

// Real-time lock-free FFT spectrum analyzer + EBU R128 LUFS & True-Peak meter
// ("Spectra", builtin://spectra).
class BuiltinSpectra : public IPlugin {
 public:
  static constexpr const char* kPath = "builtin://spectra";
  static constexpr const char* kName = "Spectra";
  static constexpr int kSpectrumBins = 64;

  enum ParamId {
    PARAM_FREEZE = 0,
    PARAM_RESET = 1,
    PARAM_ENABLE = 2,
    kTotalParams = 3,
  };

  struct SpectrumData {
    float bins_db[kSpectrumBins] = {};
  };

  BuiltinSpectra();
  ~BuiltinSpectra() override;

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

  float getMomentaryLufs() const;
  float getShortTermLufs() const;
  float getIntegratedLufs() const;
  float getTruePeakDb() const;
  SpectrumData getSpectrumData() const;

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;

  static constexpr int kFftSize = SpectrumAnalyzer::kFftSize;
  SpectrumAnalyzer spectrum_analyzer_;
  float ring_[kFftSize] = {};
  int spectrum_sample_count_ = 0;
  std::atomic<float> spectrum_db_[kSpectrumBins];
};

}  // namespace hibiki
