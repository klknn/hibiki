#include "engine/effects/builtin_kasset.hpp"

namespace hibiki {

static const std::string kKassetName = BuiltinKasset::kName;
static const std::string kKassetPath = BuiltinKasset::kPath;

struct BuiltinKasset::Impl {
  KassetDspState* state = nullptr;
  double sample_rate = 44100.0;
  int current_program = 0;

  explicit Impl(double sr = 44100.0)
      : state(d_kasset_create(sr)), sample_rate(sr) {}
  ~Impl() { d_kasset_destroy(state); }
};

BuiltinKasset::BuiltinKasset() : impl_(std::make_unique<Impl>()) {}
BuiltinKasset::~BuiltinKasset() = default;

bool BuiltinKasset::load(const std::string& /*path*/, int /*plugin_index*/,
                         double sample_rate) {
  impl_->sample_rate = sample_rate > 0.0 ? sample_rate : 44100.0;
  d_kasset_reset(impl_->state);
  return true;
}

void BuiltinKasset::process(float** inputs, float** outputs, int num_samples,
                            const HostProcessContext& context,
                            const std::vector<MidiNoteEvent>& /*events*/,
                            float** /*sidechain*/) {
  const float* in_l = (inputs && inputs[0]) ? inputs[0] : nullptr;
  const float* in_r = (inputs && inputs[1]) ? inputs[1] : nullptr;
  double sr =
      context.sampleRate > 0.0 ? context.sampleRate : impl_->sample_rate;
  d_kasset_process(impl_->state, in_l, in_r, outputs[0], outputs[1],
                   num_samples, sr, context.tempo);
}

int BuiltinKasset::getParameterCount() const { return kTotalParams; }

bool BuiltinKasset::getParameterInfo(int index, VstParamInfo& info) const {
  if (index < 0 || index >= kTotalParams) return false;
  static const char* kNames[kTotalParams] = {
      "Mode",     "Sync",       "Time L",  "Time R",    "Feedback",
      "Tape Sat", "Wow",        "Flutter", "Diffusion", "HP Freq",
      "LP Freq",  "Filter Res", "Ducking", "Mix",       "Enable",
  };
  static const double kDefaults[kTotalParams] = {
      0.0, 1.0,  10.0 / 15.0, 10.0 / 15.0, 0.45, 0.3,  0.2, 0.15,
      0.2, 0.15, 0.75,        0.1,         0.0,  0.35, 1.0,
  };
  info.id = static_cast<uint32_t>(index);
  info.name = kNames[index];
  info.defaultValue = kDefaults[index];
  return true;
}

void BuiltinKasset::setParameterValue(uint32_t id, double value) {
  d_kasset_set_parameter(impl_->state, id, value);
}

double BuiltinKasset::getParameterValue(uint32_t id) const {
  return d_kasset_get_parameter(impl_->state, id);
}

const std::string& BuiltinKasset::getName() const { return kKassetName; }
const std::string& BuiltinKasset::getPath() const { return kKassetPath; }
int BuiltinKasset::getPluginIndex() const { return 0; }
bool BuiltinKasset::isInstrument() const { return false; }

int BuiltinKasset::getProgramCount() const { return 6; }

std::string BuiltinKasset::getProgramName(int index) const {
  static const char* kPresetNames[6] = {
      "Warm Tape Echo",  "Ping-Pong 1/8D",    "Lo-Fi Wobble",
      "Dub Space Delay", "Mid-Side Slapback", "Diffused Cloud",
  };
  if (index < 0 || index >= 6) return "";
  return kPresetNames[index];
}

int BuiltinKasset::getCurrentProgram() const { return impl_->current_program; }

bool BuiltinKasset::setProgram(int index) {
  if (index < 0 || index >= 6) return false;
  static const double kPresets[6][kTotalParams] = {
      // 0: Warm Tape Echo (Stereo 1/4)
      {0.0, 1.0, 10.0 / 15.0, 10.0 / 15.0, 0.45, 0.35, 0.22, 0.15, 0.18, 0.15,
       0.72, 0.12, 0.0, 0.38, 1.0},
      // 1: Ping-Pong 1/8D (Ping-Pong 1/8D + 1/4)
      {0.5, 1.0, 9.0 / 15.0, 10.0 / 15.0, 0.55, 0.28, 0.18, 0.12, 0.25, 0.20,
       0.78, 0.15, 0.20, 0.42, 1.0},
      // 2: Lo-Fi Wobble (Stereo, heavy wow/flutter & saturation)
      {0.0, 0.0, 0.32, 0.38, 0.50, 0.72, 0.75, 0.65, 0.30, 0.30, 0.48, 0.25,
       0.0, 0.50, 1.0},
      // 3: Dub Space Delay (Ping-Pong, high feedback + resonant bandpass)
      {0.5, 1.0, 10.0 / 15.0, 12.0 / 15.0, 0.76, 0.58, 0.35, 0.25, 0.45, 0.32,
       0.58, 0.52, 0.35, 0.48, 1.0},
      // 4: Mid-Side Slapback (M-S, short unsynced slap)
      {1.0, 0.0, 0.14, 0.22, 0.25, 0.40, 0.15, 0.10, 0.10, 0.18, 0.80, 0.10,
       0.0, 0.35, 1.0},
      // 5: Diffused Cloud (Stereo, high diffusion + ducking)
      {0.0, 1.0, 7.0 / 15.0, 9.0 / 15.0, 0.68, 0.30, 0.28, 0.20, 0.85, 0.22,
       0.68, 0.18, 0.40, 0.52, 1.0},
  };
  impl_->current_program = index;
  for (int i = 0; i < kTotalParams; ++i) {
    setParameterValue(static_cast<uint32_t>(i), kPresets[index][i]);
  }
  return true;
}

}  // namespace hibiki
