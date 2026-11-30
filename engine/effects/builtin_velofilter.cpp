#include "engine/effects/builtin_velofilter.hpp"

namespace hibiki {

static const std::string kVeloFilterName = BuiltinVeloFilter::kName;
static const std::string kVeloFilterPath = BuiltinVeloFilter::kPath;

struct BuiltinVeloFilter::Impl {
  VeloFilterDspState* state = nullptr;
  Impl() : state(d_velofilter_create()) {}
  ~Impl() { d_velofilter_destroy(state); }
};

BuiltinVeloFilter::BuiltinVeloFilter() : impl_(std::make_unique<Impl>()) {}
BuiltinVeloFilter::~BuiltinVeloFilter() = default;

bool BuiltinVeloFilter::load(const std::string& /*path*/, int /*plugin_index*/,
                             double /*sample_rate*/) {
  d_velofilter_reset(impl_->state);
  return true;
}

void BuiltinVeloFilter::process(float** inputs, float** outputs,
                                int num_samples,
                                const HostProcessContext& context,
                                const std::vector<MidiNoteEvent>& /*events*/,
                                float** sidechain) {
  const float* in_l = inputs ? inputs[0] : nullptr;
  const float* in_r = inputs ? inputs[1] : nullptr;
  const float* sc_l = (sidechain && sidechain[0]) ? sidechain[0] : nullptr;
  const float* sc_r = (sidechain && sidechain[1]) ? sidechain[1] : nullptr;
  d_velofilter_process(impl_->state, in_l, in_r, outputs[0], outputs[1],
                       num_samples, context.sampleRate, context.tempo, sc_l,
                       sc_r);
}

int BuiltinVeloFilter::getParameterCount() const { return kTotalParams; }

bool BuiltinVeloFilter::getParameterInfo(int index, VstParamInfo& info) const {
  if (index < 0 || index >= kTotalParams) return false;
  static const char* kNames[kTotalParams] = {
      "Mode",       "Cutoff",      "Resonance",   "Drive",     "Morph",
      "LFO Rate",   "LFO Sync",    "LFO Amount",  "LFO Phase", "Env Amount",
      "Env Attack", "Env Release", "Env Res Amt", "Dry/Wet",   "Enable",
  };
  static const double kDefaults[kTotalParams] = {
      0.0, 0.75, 0.15, 0.0, 0.0, 0.25, 0.0, 0.5,
      0.0, 0.5,  0.1,  0.3, 0.0, 1.0,  1.0,
  };
  info.id = static_cast<uint32_t>(index);
  info.name = kNames[index];
  info.defaultValue = kDefaults[index];
  return true;
}

void BuiltinVeloFilter::setParameterValue(uint32_t id, double value) {
  d_velofilter_set_parameter(impl_->state, id, value);
}

double BuiltinVeloFilter::getParameterValue(uint32_t id) const {
  return d_velofilter_get_parameter(impl_->state, id);
}

const std::string& BuiltinVeloFilter::getName() const {
  return kVeloFilterName;
}
const std::string& BuiltinVeloFilter::getPath() const {
  return kVeloFilterPath;
}
int BuiltinVeloFilter::getPluginIndex() const { return 0; }
bool BuiltinVeloFilter::isInstrument() const { return false; }

float BuiltinVeloFilter::getEnvLevel() const {
  return d_velofilter_get_env_level(impl_->state);
}

}  // namespace hibiki
