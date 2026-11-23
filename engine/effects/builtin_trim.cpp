#include "engine/effects/builtin_trim.hpp"

namespace hibiki {

static const std::string kTrimName = BuiltinTrim::kName;
static const std::string kTrimPath = BuiltinTrim::kPath;

struct BuiltinTrim::Impl {
  TrimDspState* state = nullptr;
  Impl() : state(d_trim_create()) {}
  ~Impl() { d_trim_destroy(state); }
};

BuiltinTrim::BuiltinTrim() : impl_(std::make_unique<Impl>()) {}
BuiltinTrim::~BuiltinTrim() = default;

bool BuiltinTrim::load(const std::string& /*path*/, int /*plugin_index*/,
                       double /*sample_rate*/) {
  d_trim_reset(impl_->state);
  return true;
}

void BuiltinTrim::process(float** inputs, float** outputs, int num_samples,
                          const HostProcessContext& context,
                          const std::vector<MidiNoteEvent>& /*events*/,
                          float** /*sidechain*/) {
  const float* in_l = inputs ? inputs[0] : nullptr;
  const float* in_r = inputs ? inputs[1] : nullptr;
  d_trim_process(impl_->state, in_l, in_r, outputs[0], outputs[1], num_samples,
                 context.sampleRate);
}

int BuiltinTrim::getParameterCount() const { return kTotalParams; }

bool BuiltinTrim::getParameterInfo(int index, VstParamInfo& info) const {
  if (index < 0 || index >= kTotalParams) return false;
  static const char* kNames[kTotalParams] = {
      "Gain",      "Invert L",  "Invert R",  "Channel Mode", "Width",
      "Bass Mono", "Bass Freq", "DC Filter", "Enable",
  };
  static const double kDefaults[kTotalParams] = {
      0.5, 0.0, 0.0, 0.0, 0.25, 0.0, 0.5, 0.0, 1.0,
  };
  info.id = static_cast<uint32_t>(index);
  info.name = kNames[index];
  info.defaultValue = kDefaults[index];
  return true;
}

void BuiltinTrim::setParameterValue(uint32_t id, double value) {
  d_trim_set_parameter(impl_->state, id, value);
}

double BuiltinTrim::getParameterValue(uint32_t id) const {
  return d_trim_get_parameter(impl_->state, id);
}

const std::string& BuiltinTrim::getName() const { return kTrimName; }
const std::string& BuiltinTrim::getPath() const { return kTrimPath; }
int BuiltinTrim::getPluginIndex() const { return 0; }
bool BuiltinTrim::isInstrument() const { return false; }

}  // namespace hibiki
