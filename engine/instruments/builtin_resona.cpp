#include "engine/instruments/builtin_resona.hpp"

#include <cstring>
#include <vector>

namespace hibiki {

static const std::string kResonaName = BuiltinResona::kName;
static const std::string kResonaPath = BuiltinResona::kPath;

struct ResonaDspState;

struct ResonaMidiEvent {
  int sample_offset = 0;
  int pitch = 60;
  float velocity = 0.0f;
  bool is_note_on = false;
  float pan = 0.0f;
};

ResonaDspState* d_resona_create();
void d_resona_destroy(ResonaDspState* state);
void d_resona_reset(ResonaDspState* state);
double d_resona_get_default_value(int id);
void d_resona_set_parameter(ResonaDspState* state, uint32_t id, float value);
float d_resona_get_parameter(const ResonaDspState* state, uint32_t id);
void d_resona_process(ResonaDspState* state, float* out_l, float* out_r,
                      int num_samples, double sample_rate,
                      const ResonaMidiEvent* events, int num_events);

struct BuiltinResona::Impl {
  ResonaDspState* state = nullptr;
  double sample_rate = 44100.0;
  int current_program = 0;

  Impl() : state(d_resona_create()) {}
  ~Impl() { d_resona_destroy(state); }
};

BuiltinResona::BuiltinResona() : impl_(std::make_unique<Impl>()) {}
BuiltinResona::~BuiltinResona() = default;

bool BuiltinResona::load(const std::string& /*path*/, int /*plugin_index*/,
                         double sample_rate) {
  impl_->sample_rate = sample_rate > 0.0 ? sample_rate : 44100.0;
  d_resona_reset(impl_->state);
  return true;
}

void BuiltinResona::process(float** /*inputs*/, float** outputs,
                            int num_samples, const HostProcessContext& context,
                            const std::vector<MidiNoteEvent>& events,
                            float** /*sidechain*/) {
  if (!outputs || !outputs[0] || !outputs[1] || num_samples <= 0) return;
  double sr =
      context.sampleRate > 0.0 ? context.sampleRate : impl_->sample_rate;
  std::vector<ResonaMidiEvent> d_events;
  d_events.reserve(events.size());
  for (const auto& ev : events) {
    ResonaMidiEvent dev;
    dev.sample_offset = ev.sampleOffset;
    dev.pitch = ev.pitch;
    dev.velocity = ev.velocity;
    dev.is_note_on = ev.isNoteOn;
    dev.pan = ev.pan;
    d_events.push_back(dev);
  }
  d_resona_process(impl_->state, outputs[0], outputs[1], num_samples, sr,
                   d_events.empty() ? nullptr : d_events.data(),
                   static_cast<int>(d_events.size()));
}

int BuiltinResona::getParameterCount() const { return kTotalParams; }

bool BuiltinResona::getParameterInfo(int index, VstParamInfo& info) const {
  if (index < 0 || index >= kTotalParams) return false;
  static const char* kParamNames[kTotalParams] = {
      "Resonator Mode", "Exciter Type",   "Exciter Level", "Exciter Hardness",
      "Exciter Time",   "Damping",        "Brightness",    "Decay",
      "Release",        "Modal Material", "Inharmonicity", "Modal Spread",
      "Stereo Width",   "Tune (Cents)",   "Master Volume", "Enable",
  };
  info.id = static_cast<uint32_t>(index);
  info.name = kParamNames[index];
  info.defaultValue = d_resona_get_default_value(index);
  return true;
}

void BuiltinResona::setParameterValue(uint32_t id, double value) {
  d_resona_set_parameter(impl_->state, id, static_cast<float>(value));
}

double BuiltinResona::getParameterValue(uint32_t id) const {
  return d_resona_get_parameter(impl_->state, id);
}

const std::string& BuiltinResona::getName() const { return kResonaName; }
const std::string& BuiltinResona::getPath() const { return kResonaPath; }
int BuiltinResona::getPluginIndex() const { return 0; }
bool BuiltinResona::isInstrument() const { return true; }

bool BuiltinResona::getState(std::vector<uint8_t>& state) const {
  state.clear();
  auto appendBytes = [&](const void* ptr, size_t n) {
    const auto* b = static_cast<const uint8_t*>(ptr);
    state.insert(state.end(), b, b + n);
  };
  const char magic[4] = {'R', 'S', 'N', 'A'};
  uint32_t version = 1;
  uint32_t param_count = kTotalParams;
  appendBytes(magic, 4);
  appendBytes(&version, sizeof(version));
  appendBytes(&param_count, sizeof(param_count));
  for (uint32_t i = 0; i < kTotalParams; ++i) {
    float v = d_resona_get_parameter(impl_->state, i);
    appendBytes(&v, sizeof(v));
  }
  return true;
}

bool BuiltinResona::setState(const std::vector<uint8_t>& state) {
  size_t off = 0;
  auto readBytes = [&](void* dst, size_t n) -> bool {
    if (off + n > state.size()) return false;
    std::memcpy(dst, state.data() + off, n);
    off += n;
    return true;
  };
  char magic[4] = {};
  uint32_t version = 0;
  uint32_t param_count = 0;
  if (!readBytes(magic, 4) || std::memcmp(magic, "RSNA", 4) != 0) return false;
  if (!readBytes(&version, sizeof(version)) || version != 1) return false;
  if (!readBytes(&param_count, sizeof(param_count)) ||
      param_count != kTotalParams) {
    return false;
  }
  std::vector<float> vals(param_count);
  if (!readBytes(vals.data(), param_count * sizeof(float))) return false;
  for (uint32_t i = 0; i < param_count; ++i) {
    d_resona_set_parameter(impl_->state, i, vals[i]);
  }
  return true;
}

int BuiltinResona::getProgramCount() const { return 6; }

std::string BuiltinResona::getProgramName(int index) const {
  static const char* kPresetNames[6] = {
      "Acoustic Pluck", "Concert Marimba", "Tubular Bell",
      "Bowed Cello",    "Metallic Plate",  "Muted Nylon",
  };
  if (index < 0 || index >= 6) return "";
  return kPresetNames[index];
}

int BuiltinResona::getCurrentProgram() const { return impl_->current_program; }

bool BuiltinResona::setProgram(int index) {
  if (index < 0 || index >= 6) return false;
  static const double kPresets[6][kTotalParams] = {
      // 0: Acoustic Pluck
      {0.0, 1.0 / 3.0, 0.88, 0.55, 0.18, 0.25, 0.75, 0.68, 0.35, 0.0, 0.02,
       0.50, 0.45, 0.50, 0.82, 1.0},
      // 1: Concert Marimba
      {1.0, 0.0, 0.90, 0.42, 0.15, 0.35, 0.68, 0.62, 0.30, 1.0 / 3.0, 0.05,
       0.48, 0.55, 0.50, 0.84, 1.0},
      // 2: Tubular Bell
      {1.0, 0.0, 0.92, 0.85, 0.10, 0.12, 0.88, 0.88, 0.65, 2.0 / 3.0, 0.22,
       0.55, 0.70, 0.50, 0.80, 1.0},
      // 3: Bowed Cello
      {0.0, 1.0, 0.85, 0.45, 0.65, 0.28, 0.62, 0.75, 0.45, 0.0, 0.0, 0.50, 0.50,
       0.50, 0.82, 1.0},
      // 4: Metallic Plate
      {1.0, 2.0 / 3.0, 0.88, 0.78, 0.22, 0.18, 0.82, 0.80, 0.55, 1.0, 0.35,
       0.65, 0.80, 0.50, 0.80, 1.0},
      // 5: Muted Nylon
      {0.0, 0.0, 0.85, 0.25, 0.20, 0.55, 0.42, 0.48, 0.22, 0.0, 0.0, 0.45, 0.35,
       0.50, 0.85, 1.0},
  };
  impl_->current_program = index;
  for (int i = 0; i < kTotalParams; ++i) {
    setParameterValue(static_cast<uint32_t>(i), kPresets[index][i]);
  }
  return true;
}

}  // namespace hibiki
