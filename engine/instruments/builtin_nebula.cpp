#include "engine/instruments/builtin_nebula.hpp"

#include <cstring>

#include "engine/core/audio_file.hpp"

namespace hibiki {

static const std::string kNebulaName = BuiltinNebula::kName;
static const std::string kNebulaPath = BuiltinNebula::kPath;

struct NebulaDspState;

struct NebulaMidiEvent {
  int sample_offset = 0;
  int pitch = 60;
  float velocity = 0.0f;
  bool is_note_on = false;
  float pan = 0.0f;
};

NebulaDspState* d_nebula_create();
void d_nebula_destroy(NebulaDspState* state);
void d_nebula_reset(NebulaDspState* state);
double d_nebula_get_default_value(int id);
void d_nebula_set_parameter(NebulaDspState* state, uint32_t id, float value);
float d_nebula_get_parameter(const NebulaDspState* state, uint32_t id);
bool d_nebula_load_sample(NebulaDspState* state, const float* interleaved,
                          int num_frames, int channels, double sample_rate);
int d_nebula_get_active_grain_count(const NebulaDspState* state);
void d_nebula_process(NebulaDspState* state, const float* in_l,
                      const float* in_r, const float* sc_l, const float* sc_r,
                      float* out_l, float* out_r, int num_samples,
                      double sample_rate, const NebulaMidiEvent* events,
                      int num_events);

struct BuiltinNebula::Impl {
  NebulaDspState* state = nullptr;
  double sample_rate = 48000.0;
  int current_program = 0;
  std::string sample_path;

  Impl() : state(d_nebula_create()) {}
  ~Impl() { d_nebula_destroy(state); }
};

BuiltinNebula::BuiltinNebula() : impl_(std::make_unique<Impl>()) {}
BuiltinNebula::~BuiltinNebula() = default;

bool BuiltinNebula::load(const std::string& /*path*/, int /*plugin_index*/,
                         double sample_rate) {
  impl_->sample_rate = sample_rate > 0.0 ? sample_rate : 48000.0;
  d_nebula_reset(impl_->state);
  return true;
}

void BuiltinNebula::process(float** inputs, float** outputs, int num_samples,
                            const HostProcessContext& context,
                            const std::vector<MidiNoteEvent>& events,
                            float** sidechain) {
  double sr =
      context.sampleRate > 0.0 ? context.sampleRate : impl_->sample_rate;
  const float* in_l = (inputs && inputs[0]) ? inputs[0] : nullptr;
  const float* in_r = (inputs && inputs[1]) ? inputs[1] : nullptr;
  const float* sc_l = (sidechain && sidechain[0]) ? sidechain[0] : nullptr;
  const float* sc_r = (sidechain && sidechain[1]) ? sidechain[1] : nullptr;

  std::vector<NebulaMidiEvent> d_events;
  d_events.reserve(events.size());
  for (const auto& ev : events) {
    NebulaMidiEvent dev;
    dev.sample_offset = ev.sampleOffset;
    dev.pitch = ev.pitch;
    dev.velocity = ev.velocity;
    dev.is_note_on = ev.isNoteOn;
    dev.pan = ev.pan;
    d_events.push_back(dev);
  }
  d_nebula_process(impl_->state, in_l, in_r, sc_l, sc_r, outputs[0], outputs[1],
                   num_samples, sr,
                   d_events.empty() ? nullptr : d_events.data(),
                   static_cast<int>(d_events.size()));
}

int BuiltinNebula::getParameterCount() const { return kTotalParams; }

bool BuiltinNebula::getParameterInfo(int index, VstParamInfo& info) const {
  if (index < 0 || index >= kTotalParams) return false;
  static const char* kParamNames[kTotalParams] = {
      "Mode",        "File Position", "Spray",        "Grain Size",
      "Density",     "Pitch",         "Random Pitch", "Window Shape",
      "Pan Spread",  "Live Capture",  "Amp Attack",   "Amp Decay",
      "Amp Sustain", "Amp Release",   "Filter Cut",   "Filter Res",
      "Root Note",   "Master Volume", "Enable",
  };
  info.id = static_cast<uint32_t>(index);
  info.name = kParamNames[index];
  info.defaultValue = d_nebula_get_default_value(index);
  return true;
}

void BuiltinNebula::setParameterValue(uint32_t id, double value) {
  d_nebula_set_parameter(impl_->state, id, static_cast<float>(value));
}

double BuiltinNebula::getParameterValue(uint32_t id) const {
  return d_nebula_get_parameter(impl_->state, id);
}

const std::string& BuiltinNebula::getName() const { return kNebulaName; }
const std::string& BuiltinNebula::getPath() const { return kNebulaPath; }
int BuiltinNebula::getPluginIndex() const { return 0; }
bool BuiltinNebula::isInstrument() const { return true; }

bool BuiltinNebula::getState(std::vector<uint8_t>& state) const {
  state.clear();
  auto appendBytes = [&](const void* ptr, size_t n) {
    const auto* b = static_cast<const uint8_t*>(ptr);
    state.insert(state.end(), b, b + n);
  };
  const char magic[4] = {'N', 'B', 'L', 'A'};
  uint32_t version = 1;
  uint32_t paramCount = kTotalParams;
  appendBytes(magic, 4);
  appendBytes(&version, sizeof(version));
  appendBytes(&paramCount, sizeof(paramCount));
  for (uint32_t i = 0; i < kTotalParams; ++i) {
    float v = d_nebula_get_parameter(impl_->state, i);
    appendBytes(&v, sizeof(v));
  }
  uint32_t pathLen = static_cast<uint32_t>(impl_->sample_path.size());
  appendBytes(&pathLen, sizeof(pathLen));
  if (pathLen > 0) {
    appendBytes(impl_->sample_path.data(), pathLen);
  }
  return true;
}

bool BuiltinNebula::setState(const std::vector<uint8_t>& state) {
  size_t off = 0;
  auto readBytes = [&](void* dst, size_t n) -> bool {
    if (off + n > state.size()) return false;
    std::memcpy(dst, state.data() + off, n);
    off += n;
    return true;
  };
  char magic[4] = {};
  uint32_t version = 0;
  uint32_t paramCount = 0;
  if (!readBytes(magic, 4) || std::memcmp(magic, "NBLA", 4) != 0) return false;
  if (!readBytes(&version, sizeof(version)) || version != 1) return false;
  if (!readBytes(&paramCount, sizeof(paramCount)) ||
      paramCount != kTotalParams) {
    return false;
  }
  std::vector<float> vals(paramCount);
  if (!readBytes(vals.data(), paramCount * sizeof(float))) return false;

  uint32_t pathLen = 0;
  if (!readBytes(&pathLen, sizeof(pathLen)) || pathLen > 4096u) return false;
  std::string path;
  if (pathLen > 0) {
    path.resize(pathLen);
    if (!readBytes(path.data(), pathLen)) return false;
  }
  for (uint32_t i = 0; i < paramCount; ++i) {
    d_nebula_set_parameter(impl_->state, i, vals[i]);
  }
  if (!path.empty()) {
    loadSample(path);
  }
  return true;
}

bool BuiltinNebula::loadSample(const std::string& wav_path) {
  std::vector<float> data;
  int channels = 0;
  double dur = 0.0;
  if (!LoadWav(wav_path, data, channels, dur).ok() || data.empty() ||
      channels <= 0) {
    return false;
  }
  int num_frames = static_cast<int>(data.size()) / channels;
  double file_sr =
      (dur > 0.0) ? (static_cast<double>(num_frames) / dur) : 48000.0;
  if (!loadSampleBuffer(data.data(), num_frames, channels, file_sr)) {
    return false;
  }
  impl_->sample_path = wav_path;
  return true;
}

bool BuiltinNebula::loadSampleBuffer(const float* interleaved, int num_frames,
                                     int channels, double sample_rate) {
  return d_nebula_load_sample(impl_->state, interleaved, num_frames, channels,
                              sample_rate);
}

int BuiltinNebula::getActiveGrainCount() const {
  return d_nebula_get_active_grain_count(impl_->state);
}

int BuiltinNebula::getProgramCount() const { return 6; }

std::string BuiltinNebula::getProgramName(int index) const {
  static const char* kPresetNames[6] = {
      "Shimmer Cloud", "Frozen Pad",  "Percussive Grains",
      "Vinyl Texture", "Octave Mist", "Looping Drone",
  };
  if (index < 0 || index >= 6) return "";
  return kPresetNames[index];
}

int BuiltinNebula::getCurrentProgram() const { return impl_->current_program; }

bool BuiltinNebula::setProgram(int index) {
  if (index < 0 || index >= 6) return false;
  static const double kPresets[6][kTotalParams] = {
      // 0: Shimmer Cloud
      {1.0, 0.30, 0.35, 0.45, 0.65, 0.50, 0.12, 0.0, 0.80, 0.0, 0.08, 0.30,
       0.85, 0.50, 0.85, 0.15, 0.47, 0.82, 1.0},
      // 1: Frozen Pad
      {0.5, 0.45, 0.08, 0.65, 0.55, 0.50, 0.04, 1.0 / 3.0, 0.65, 0.0, 0.12,
       0.30, 0.90, 0.60, 0.72, 0.12, 0.47, 0.80, 1.0},
      // 2: Percussive Grains
      {0.0, 0.20, 0.18, 0.15, 0.75, 0.50, 0.08, 1.0, 0.60, 0.0, 0.005, 0.25,
       0.65, 0.20, 0.90, 0.20, 0.47, 0.85, 1.0},
      // 3: Vinyl Texture
      {1.0, 0.55, 0.45, 0.28, 0.50, 0.48, 0.18, 2.0 / 3.0, 0.55, 0.0, 0.06,
       0.30, 0.80, 0.35, 0.58, 0.22, 0.47, 0.82, 1.0},
      // 4: Octave Mist
      {1.0, 0.35, 0.28, 0.50, 0.70, 0.75, 0.05, 0.0, 0.90, 0.0, 0.10, 0.25,
       0.85, 0.55, 0.82, 0.18, 0.47, 0.80, 1.0},
      // 5: Looping Drone
      {0.5, 0.25, 0.12, 0.75, 0.60, 0.25, 0.02, 1.0 / 3.0, 0.70, 0.0, 0.10,
       0.30, 0.92, 0.50, 0.62, 0.25, 0.47, 0.84, 1.0},
  };
  impl_->current_program = index;
  for (int i = 0; i < kTotalParams; ++i) {
    setParameterValue(static_cast<uint32_t>(i), kPresets[index][i]);
  }
  return true;
}

}  // namespace hibiki
