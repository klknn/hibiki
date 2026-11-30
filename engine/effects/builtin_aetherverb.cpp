#include "engine/effects/builtin_aetherverb.hpp"

namespace hibiki {

static const std::string kAetherVerbName = BuiltinAetherVerb::kName;
static const std::string kAetherVerbPath = BuiltinAetherVerb::kPath;

struct BuiltinAetherVerb::Impl {
  AetherVerbDspState* state = nullptr;
  double sample_rate = 44100.0;
  int current_program = 0;

  explicit Impl(double sr = 44100.0)
      : state(d_aetherverb_create(sr)), sample_rate(sr) {}
  ~Impl() { d_aetherverb_destroy(state); }
};

BuiltinAetherVerb::BuiltinAetherVerb() : impl_(std::make_unique<Impl>()) {}
BuiltinAetherVerb::~BuiltinAetherVerb() = default;

bool BuiltinAetherVerb::load(const std::string& /*path*/, int /*plugin_index*/,
                             double sample_rate) {
  impl_->sample_rate = sample_rate > 0.0 ? sample_rate : 44100.0;
  d_aetherverb_destroy(impl_->state);
  impl_->state = d_aetherverb_create(impl_->sample_rate);
  return true;
}

void BuiltinAetherVerb::process(float** inputs, float** outputs,
                                int num_samples,
                                const HostProcessContext& context,
                                const std::vector<MidiNoteEvent>& /*events*/,
                                float** /*sidechain*/) {
  const float* in_l = (inputs && inputs[0]) ? inputs[0] : nullptr;
  const float* in_r = (inputs && inputs[1]) ? inputs[1] : nullptr;
  double sr =
      context.sampleRate > 0.0 ? context.sampleRate : impl_->sample_rate;
  d_aetherverb_process(impl_->state, in_l, in_r, outputs[0], outputs[1],
                       num_samples, sr, context.tempo);
}

int BuiltinAetherVerb::getParameterCount() const { return kTotalParams; }

bool BuiltinAetherVerb::getParameterInfo(int index, VstParamInfo& info) const {
  if (index < 0 || index >= kTotalParams) return false;
  static const char* kNames[kTotalParams] = {
      "Mode",          "Blend",  "Decay",     "Damping", "Shimmer",
      "Shimmer Pitch", "Freeze", "Pre-Delay", "PD Sync", "Mod Depth",
      "Ducking",       "Mix",    "Enable",
  };
  static const double kDefaults[kTotalParams] = {
      0.0, 0.5, 0.7, 0.3, 0.0, 1.0, 0.0, 0.05, 0.0, 0.25, 0.0, 0.4, 1.0,
  };
  info.id = static_cast<uint32_t>(index);
  info.name = kNames[index];
  info.defaultValue = kDefaults[index];
  return true;
}

void BuiltinAetherVerb::setParameterValue(uint32_t id, double value) {
  d_aetherverb_set_parameter(impl_->state, id, value);
}

double BuiltinAetherVerb::getParameterValue(uint32_t id) const {
  return d_aetherverb_get_parameter(impl_->state, id);
}

const std::string& BuiltinAetherVerb::getName() const {
  return kAetherVerbName;
}
const std::string& BuiltinAetherVerb::getPath() const {
  return kAetherVerbPath;
}
int BuiltinAetherVerb::getPluginIndex() const { return 0; }
bool BuiltinAetherVerb::isInstrument() const { return false; }

void BuiltinAetherVerb::loadIRSamples(const float* ir_l, const float* ir_r,
                                      int num_samples) {
  d_aetherverb_load_ir(impl_->state, ir_l, ir_r, num_samples);
}

int BuiltinAetherVerb::getProgramCount() const { return 6; }

std::string BuiltinAetherVerb::getProgramName(int index) const {
  static const char* kPresetNames[6] = {
      "Concert Hall",      "Angel Shimmer", "Sub Shimmer Drone",
      "Small Studio Room", "Frozen Nebula", "Ducked Vocal Plate",
  };
  if (index < 0 || index >= 6) return "";
  return kPresetNames[index];
}

int BuiltinAetherVerb::getCurrentProgram() const {
  return impl_->current_program;
}

bool BuiltinAetherVerb::setProgram(int index) {
  if (index < 0 || index >= 6) return false;
  static const double kPresets[6][kTotalParams] = {
      // 0: Concert Hall (Serial, rich FDN+IR blend)
      {0.0, 0.55, 0.78, 0.35, 0.0, 1.0, 0.0, 0.12, 0.0, 0.25, 0.0, 0.42, 1.0},
      // 1: Angel Shimmer (Parallel, +12 st shimmer)
      {1.0 / 3.0, 0.70, 0.86, 0.22, 0.65, 1.0, 0.0, 0.15, 0.0, 0.40, 0.10, 0.50,
       1.0},
      // 2: Sub Shimmer Drone (Algo Only, -12 st shimmer)
      {2.0 / 3.0, 0.85, 0.90, 0.45, 0.55, 0.0, 0.0, 0.10, 0.0, 0.35, 0.0, 0.55,
       1.0},
      // 3: Small Studio Room (Conv Only, tight decay)
      {1.0, 0.20, 0.35, 0.40, 0.0, 1.0, 0.0, 0.04, 0.0, 0.10, 0.0, 0.30, 1.0},
      // 4: Frozen Nebula (Serial, Freeze engaged + shimmer)
      {0.0, 0.65, 0.95, 0.20, 0.40, 1.0, 1.0, 0.08, 0.0, 0.50, 0.0, 0.60, 1.0},
      // 5: Ducked Vocal Plate (Parallel, synced pre-delay + ducking)
      {1.0 / 3.0, 0.60, 0.68, 0.28, 0.15, 1.0, 0.0, 0.35, 1.0, 0.22, 0.55, 0.45,
       1.0},
  };
  impl_->current_program = index;
  for (int i = 0; i < kTotalParams; ++i) {
    setParameterValue(static_cast<uint32_t>(i), kPresets[index][i]);
  }
  return true;
}

}  // namespace hibiki
