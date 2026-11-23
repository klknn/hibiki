#include "engine/effects/builtin_spectra.hpp"

namespace hibiki {

static const std::string kSpectraName = BuiltinSpectra::kName;
static const std::string kSpectraPath = BuiltinSpectra::kPath;

struct BuiltinSpectra::Impl {
  SpectraDspState* state = nullptr;
  double sample_rate = 44100.0;
  Impl() : state(d_spectra_create()) {}
  ~Impl() { d_spectra_destroy(state); }
};

BuiltinSpectra::BuiltinSpectra() : impl_(std::make_unique<Impl>()) {
  spectrum_analyzer_.init(kSpectrumBins, 44100.0f);
  for (int i = 0; i < kSpectrumBins; ++i) {
    spectrum_db_[i].store(-100.0f, std::memory_order_relaxed);
  }
}

BuiltinSpectra::~BuiltinSpectra() = default;

bool BuiltinSpectra::load(const std::string& /*path*/, int /*plugin_index*/,
                          double sample_rate) {
  impl_->sample_rate = sample_rate;
  d_spectra_reset(impl_->state);
  spectrum_analyzer_.init(kSpectrumBins, static_cast<float>(sample_rate));
  spectrum_sample_count_ = 0;
  for (int i = 0; i < kSpectrumBins; ++i) {
    spectrum_db_[i].store(-100.0f, std::memory_order_relaxed);
  }
  return true;
}

void BuiltinSpectra::process(float** inputs, float** outputs, int num_samples,
                             const HostProcessContext& context,
                             const std::vector<MidiNoteEvent>& /*events*/,
                             float** /*sidechain*/) {
  if (context.sampleRate > 0.0 && impl_->sample_rate != context.sampleRate) {
    impl_->sample_rate = context.sampleRate;
    spectrum_analyzer_.init(kSpectrumBins,
                            static_cast<float>(context.sampleRate));
  }
  const float* in_l = inputs ? inputs[0] : nullptr;
  const float* in_r = inputs ? inputs[1] : nullptr;
  d_spectra_process(impl_->state, in_l, in_r, outputs[0], outputs[1],
                    num_samples, impl_->sample_rate);

  if (d_spectra_get_parameter(impl_->state, PARAM_FREEZE) < 0.5 &&
      d_spectra_get_parameter(impl_->state, PARAM_ENABLE) >= 0.5) {
    spectrum_analyzer_.accumulateToRing(outputs[0], outputs[1], num_samples,
                                        ring_);
    spectrum_analyzer_.advanceRingPos(num_samples);
    spectrum_sample_count_ += num_samples;
    if (spectrum_sample_count_ >= kFftSize) {
      spectrum_analyzer_.computeSpectrum(ring_, spectrum_db_);
      spectrum_sample_count_ = 0;
    }
  }
}

int BuiltinSpectra::getParameterCount() const { return kTotalParams; }

bool BuiltinSpectra::getParameterInfo(int index, VstParamInfo& info) const {
  if (index < 0 || index >= kTotalParams) return false;
  static const char* kNames[kTotalParams] = {"Freeze", "Reset", "Enable"};
  static const double kDefaults[kTotalParams] = {0.0, 0.0, 1.0};
  info.id = static_cast<uint32_t>(index);
  info.name = kNames[index];
  info.defaultValue = kDefaults[index];
  return true;
}

void BuiltinSpectra::setParameterValue(uint32_t id, double value) {
  d_spectra_set_parameter(impl_->state, id, value);
}

double BuiltinSpectra::getParameterValue(uint32_t id) const {
  return d_spectra_get_parameter(impl_->state, id);
}

const std::string& BuiltinSpectra::getName() const { return kSpectraName; }
const std::string& BuiltinSpectra::getPath() const { return kSpectraPath; }
int BuiltinSpectra::getPluginIndex() const { return 0; }
bool BuiltinSpectra::isInstrument() const { return false; }

float BuiltinSpectra::getMomentaryLufs() const {
  return d_spectra_get_momentary_lufs(impl_->state);
}

float BuiltinSpectra::getShortTermLufs() const {
  return d_spectra_get_short_term_lufs(impl_->state);
}

float BuiltinSpectra::getIntegratedLufs() const {
  return d_spectra_get_integrated_lufs(impl_->state);
}

float BuiltinSpectra::getTruePeakDb() const {
  return d_spectra_get_true_peak_db(impl_->state);
}

BuiltinSpectra::SpectrumData BuiltinSpectra::getSpectrumData() const {
  SpectrumData d;
  for (int i = 0; i < kSpectrumBins; ++i) {
    d.bins_db[i] = spectrum_db_[i].load(std::memory_order_relaxed);
  }
  return d;
}

}  // namespace hibiki
