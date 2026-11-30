#include "engine/effects/builtin_flare.hpp"

namespace hibiki {

static const std::string kFlareName = BuiltinFlare::kName;
static const std::string kFlarePath = BuiltinFlare::kPath;

struct BuiltinFlare::Impl {
  FlareDspState* state = nullptr;
  int current_program = 0;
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

int BuiltinFlare::getProgramCount() const { return 6; }

std::string BuiltinFlare::getProgramName(int index) const {
  static const char* kPresetNames[6] = {
      "Warm Tube Bus", "Tape Saturation",  "Parallel Crunch",
      "3-Band Master", "Mid-Side Exciter", "Wavefold Lead",
  };
  if (index < 0 || index >= 6) return "";
  return kPresetNames[index];
}

int BuiltinFlare::getCurrentProgram() const { return impl_->current_program; }

bool BuiltinFlare::setProgram(int index) {
  if (index < 0 || index >= 6) return false;
  static const double kPresets[6][kTotalParams] = {
      // 0: Warm Tube Bus (Single, 2x OS, Tube Bias)
      {0.0,  0.5, 1.0 / 6.0, 0.35, 0.56, 1.0, 0.0, 0.20, 0.5,  0.0,  0.0,
       0.20, 0.5, 0.0,       0.35, 0.50, 0.0, 0.5, 0.2,  0.50, 0.75, 1.0},
      // 1: Tape Saturation (Serial, 2x OS, Tape + Soft Clip)
      {0.2,  0.5, 2.0 / 6.0, 0.48, 0.52, 1.0, 0.0, 0.30, 0.5,  0.60, 0.0,
       0.20, 0.5, 0.0,       0.35, 0.50, 0.0, 0.5, 0.2,  0.48, 0.85, 1.0},
      // 2: Parallel Crunch (Parallel, 2x OS, Hard Clip + Diode)
      {0.4,  0.5, 3.0 / 6.0, 0.65, 0.50, 0.80, 1.0, 0.55, 0.55, 0.70, 0.0,
       0.25, 0.5, 0.40,      0.35, 0.50, 0.0,  0.5, 0.2,  0.46, 0.65, 1.0},
      // 3: 3-Band Master (Multiband, 4x OS, Tape / Tube / Soft)
      {0.6,  1.0,  2.0 / 6.0, 0.30, 0.50, 0.75, 1.0 / 6.0, 0.40,
       0.54, 0.80, 0.0,       0.45, 0.50, 0.70, 0.30,      0.62,
       0.0,  0.5,  0.2,       0.50, 0.80, 1.0},
      // 4: Mid-Side Exciter (M-S, 2x OS, Tube Mid + Diode Side)
      {0.8,  0.5, 1.0 / 6.0, 0.32, 0.52, 0.80, 1.0, 0.52, 0.58, 0.85, 0.0,
       0.20, 0.5, 0.50,      0.35, 0.50, 0.0,  0.5, 0.2,  0.50, 0.75, 1.0},
      // 5: Wavefold Lead (Serial, 4x OS, Wavefold + Hard Clip)
      {0.2,  1.0, 4.0 / 6.0, 0.72, 0.55, 1.0, 3.0 / 6.0, 0.50, 0.50, 0.65, 0.0,
       0.20, 0.5, 0.0,       0.35, 0.50, 0.0, 0.5,       0.2,  0.45, 0.90, 1.0},
  };
  impl_->current_program = index;
  for (int i = 0; i < kTotalParams; ++i) {
    setParameterValue(static_cast<uint32_t>(i), kPresets[index][i]);
  }
  return true;
}

}  // namespace hibiki
