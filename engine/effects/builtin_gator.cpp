#include "engine/effects/builtin_gator.hpp"

namespace hibiki {

static const std::string kGatorName = BuiltinGator::kName;
static const std::string kGatorPath = BuiltinGator::kPath;

struct BuiltinGator::Impl {
  GatorDspState* state = nullptr;
  double sample_rate = 44100.0;
  Impl() : state(d_gator_create()) {}
  ~Impl() { d_gator_destroy(state); }
};

BuiltinGator::BuiltinGator() : impl_(std::make_unique<Impl>()) {}
BuiltinGator::~BuiltinGator() = default;

bool BuiltinGator::load(const std::string& /*path*/, int /*plugin_index*/,
                        double sample_rate) {
  impl_->sample_rate = sample_rate;
  d_gator_reset(impl_->state);
  return true;
}

void BuiltinGator::process(float** inputs, float** outputs, int num_samples,
                           const HostProcessContext& context,
                           const std::vector<MidiNoteEvent>& /*events*/,
                           float** sidechain) {
  if (context.sampleRate > 0.0) {
    impl_->sample_rate = context.sampleRate;
  }
  const float* in_l = inputs ? inputs[0] : nullptr;
  const float* in_r = inputs ? inputs[1] : nullptr;
  const float* sc_l = (sidechain && sidechain[0]) ? sidechain[0] : nullptr;
  const float* sc_r = (sidechain && sidechain[1]) ? sidechain[1] : nullptr;
  d_gator_process(impl_->state, in_l, in_r, outputs[0], outputs[1], num_samples,
                  impl_->sample_rate, sc_l, sc_r);
}

int BuiltinGator::getParameterCount() const { return kTotalParams; }

bool BuiltinGator::getParameterInfo(int index, VstParamInfo& info) const {
  if (index < 0 || index >= kTotalParams) return false;
  static const char* kNames[kTotalParams] = {
      "Threshold", "Return",    "Ratio", "Floor",  "Attack", "Hold",
      "Release",   "Lookahead", "Flip",  "SC HPF", "SC LPF", "Enable",
  };
  static const double kDefaults[kTotalParams] = {
      0.625, 0.25, 1.0, 0.0, 0.1, 0.1, 0.25, 0.0, 0.0, 0.0, 1.0, 1.0,
  };
  info.id = static_cast<uint32_t>(index);
  info.name = kNames[index];
  info.defaultValue = kDefaults[index];
  return true;
}

void BuiltinGator::setParameterValue(uint32_t id, double value) {
  d_gator_set_parameter(impl_->state, id, value);
}

double BuiltinGator::getParameterValue(uint32_t id) const {
  return d_gator_get_parameter(impl_->state, id);
}

const std::string& BuiltinGator::getName() const { return kGatorName; }
const std::string& BuiltinGator::getPath() const { return kGatorPath; }
int BuiltinGator::getPluginIndex() const { return 0; }
bool BuiltinGator::isInstrument() const { return false; }

int BuiltinGator::getLatencySamples() const {
  return d_gator_get_latency_samples(impl_->state, impl_->sample_rate);
}

float BuiltinGator::getGainReductionDb() const {
  return d_gator_get_gain_reduction_db(impl_->state);
}

bool BuiltinGator::isGateOpen() const {
  return d_gator_is_gate_open(impl_->state);
}

}  // namespace hibiki
