#include "engine/effects/builtin_chroma.hpp"

namespace hibiki {

static const std::string kChromaName = BuiltinChroma::kName;
static const std::string kChromaPath = BuiltinChroma::kPath;

struct BuiltinChroma::Impl {
  ChromaDspState* state = nullptr;
  Impl() : state(d_chroma_create()) {}
  ~Impl() { d_chroma_destroy(state); }
};

BuiltinChroma::BuiltinChroma() : impl_(std::make_unique<Impl>()) {}
BuiltinChroma::~BuiltinChroma() = default;

bool BuiltinChroma::load(const std::string& /*path*/, int /*plugin_index*/,
                         double /*sample_rate*/) {
  d_chroma_reset(impl_->state);
  return true;
}

void BuiltinChroma::process(float** inputs, float** outputs, int num_samples,
                            const HostProcessContext& context,
                            const std::vector<MidiNoteEvent>& /*events*/,
                            float** /*sidechain*/) {
  const float* in_l = inputs ? inputs[0] : nullptr;
  const float* in_r = inputs ? inputs[1] : nullptr;
  d_chroma_process(impl_->state, in_l, in_r, outputs[0], outputs[1],
                   num_samples, context.sampleRate);
}

int BuiltinChroma::getParameterCount() const { return kTotalParams; }

bool BuiltinChroma::getParameterInfo(int index, VstParamInfo& info) const {
  if (index < 0 || index >= kTotalParams) return false;
  static const char* kNames[kTotalParams] = {"Ref A4", "Enable"};
  static const double kDefaults[kTotalParams] = {0.5, 1.0};
  info.id = static_cast<uint32_t>(index);
  info.name = kNames[index];
  info.defaultValue = kDefaults[index];
  return true;
}

void BuiltinChroma::setParameterValue(uint32_t id, double value) {
  d_chroma_set_parameter(impl_->state, id, value);
}

double BuiltinChroma::getParameterValue(uint32_t id) const {
  return d_chroma_get_parameter(impl_->state, id);
}

const std::string& BuiltinChroma::getName() const { return kChromaName; }
const std::string& BuiltinChroma::getPath() const { return kChromaPath; }
int BuiltinChroma::getPluginIndex() const { return 0; }
bool BuiltinChroma::isInstrument() const { return false; }

float BuiltinChroma::getDetectedHz() const {
  return d_chroma_get_detected_hz(impl_->state);
}

int BuiltinChroma::getMidiNote() const {
  return d_chroma_get_midi_note(impl_->state);
}

float BuiltinChroma::getCentsOffset() const {
  return d_chroma_get_cents_offset(impl_->state);
}

float BuiltinChroma::getConfidence() const {
  return d_chroma_get_confidence(impl_->state);
}

}  // namespace hibiki
