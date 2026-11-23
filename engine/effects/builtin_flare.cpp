#include "engine/effects/builtin_flare.hpp"

namespace hibiki {

static const std::string kFlareName = BuiltinFlare::kName;
static const std::string kFlarePath = BuiltinFlare::kPath;

struct BuiltinFlare::Impl {
  FlareDspState* state = nullptr;
  Impl() : state(d_flare_create()) {}
  ~Impl() { d_flare_destroy(state); }
};

BuiltinFlare::BuiltinFlare() : impl_(std::make_unique<Impl>()) {}
BuiltinFlare::~BuiltinFlare() = default;

bool BuiltinFlare::load(const std::string& /*path*/, int /*plugin_index*/,
                        double /*sample_rate*/) {
  d_flare_reset(impl_->state);
  return true;
}

void BuiltinFlare::process(float** inputs, float** outputs, int num_samples,
                           const HostProcessContext& context,
                           const std::vector<MidiNoteEvent>& /*events*/,
                           float** /*sidechain*/) {
  const float* in_l = inputs ? inputs[0] : nullptr;
  const float* in_r = inputs ? inputs[1] : nullptr;
  d_flare_process(impl_->state, in_l, in_r, outputs[0], outputs[1], num_samples,
                  context.sampleRate);
}

int BuiltinFlare::getParameterCount() const { return kTotalParams; }

bool BuiltinFlare::getParameterInfo(int index, VstParamInfo& info) const {
  if (index < 0 || index >= kTotalParams) return false;
  static const char* kNames[kTotalParams] = {
      "Routing",     "Oversample", "Stage1 Curve", "Stage1 Drive",
      "Stage1 Bias", "Stage1 Mix", "Stage2 Curve", "Stage2 Drive",
      "Stage2 Bias", "Stage2 Mix", "Stage3 Curve", "Stage3 Drive",
      "Stage3 Bias", "Stage3 Mix", "Xover Low",    "Xover High",
      "Feedback",    "FB Freq",    "FB Res",       "Output Gain",
      "Dry/Wet",     "Enable",
  };
  static const double kDefaults[kTotalParams] = {
      0.0,  0.0, 0.0, 0.35, 0.5, 1.0, 0.0, 0.25, 0.5, 0.5, 0.0,
      0.25, 0.5, 0.5, 0.35, 0.5, 0.0, 0.5, 0.2,  0.5, 1.0, 1.0,
  };
  info.id = static_cast<uint32_t>(index);
  info.name = kNames[index];
  info.defaultValue = kDefaults[index];
  return true;
}

void BuiltinFlare::setParameterValue(uint32_t id, double value) {
  d_flare_set_parameter(impl_->state, id, value);
}

double BuiltinFlare::getParameterValue(uint32_t id) const {
  return d_flare_get_parameter(impl_->state, id);
}

const std::string& BuiltinFlare::getName() const { return kFlareName; }
const std::string& BuiltinFlare::getPath() const { return kFlarePath; }
int BuiltinFlare::getPluginIndex() const { return 0; }
bool BuiltinFlare::isInstrument() const { return false; }

int BuiltinFlare::getLatencySamples() const {
  return d_flare_get_latency_samples(impl_->state);
}

}  // namespace hibiki
