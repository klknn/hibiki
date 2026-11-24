#include "engine/instruments/builtin_kizami.hpp"

#include <cstring>

#include "engine/core/audio_file.hpp"

namespace hibiki {

static const std::string kKizamiName = BuiltinKizami::kName;
static const std::string kKizamiPath = BuiltinKizami::kPath;

struct KizamiDspState;

struct KizamiMidiEvent {
  int sample_offset = 0;
  int pitch = 36;
  float velocity = 0.0f;
  bool is_note_on = false;
  float pan = 0.0f;
};

struct KizamiSlice {
  int start_sample = 0;
  int end_sample = 0;
  float pitch_semitones = 0.0f;
  float pan = 0.0f;
  float lp_cutoff_hz = 20000.0f;
  float hp_cutoff_hz = 20.0f;
  bool reverse = false;
  float gain = 1.0f;
  int choke_group = 0;
};

struct KizamiZoneParams {
  int low_note = 0;
  int high_note = 127;
  int root_note = 60;
  int low_vel = 0;
  int high_vel = 127;
  int vel_xfade_low = 0;
  int vel_xfade_high = 0;
  int rr_group = 0;
  int rr_index = 0;
  bool loop_enabled = false;
  int loop_start = 0;
  int loop_end = 0;
  int loop_xfade_samples = 0;
  float gain = 1.0f;
  float pan = 0.0f;
  float tune_semitones = 0.0f;
  float lp_cutoff_hz = 20000.0f;
  float hp_cutoff_hz = 20.0f;
  int warp_mode = 0;
  double original_bpm = 120.0;
};

KizamiDspState* d_kizami_create();
void d_kizami_destroy(KizamiDspState* state);
void d_kizami_reset(KizamiDspState* state);
double d_kizami_get_default_value(int id);
void d_kizami_set_parameter(KizamiDspState* state, uint32_t id, float value);
float d_kizami_get_parameter(const KizamiDspState* state, uint32_t id);
bool d_kizami_load_sample(KizamiDspState* state, const float* interleaved,
                          int num_frames, int channels, double sample_rate);
int d_kizami_detect_transients(KizamiDspState* state);
int d_kizami_get_slice_count(const KizamiDspState* state);
bool d_kizami_get_slice(const KizamiDspState* state, int index,
                        KizamiSlice* out_slice);
bool d_kizami_set_slice(KizamiDspState* state, int index,
                        const KizamiSlice* slice);
int d_kizami_get_sample_length(const KizamiDspState* state);
double d_kizami_get_sample_rate_file(const KizamiDspState* state);
void d_kizami_clear_zones(KizamiDspState* state);
int d_kizami_add_zone(KizamiDspState* state, const KizamiZoneParams* cfg,
                      const float* interleaved, int num_frames, int channels,
                      double sample_rate);
int d_kizami_get_zone_count(const KizamiDspState* state);
bool d_kizami_get_zone_config(const KizamiDspState* state, int index,
                              KizamiZoneParams* out_cfg);
void d_kizami_process(KizamiDspState* state, float* out_l, float* out_r,
                      int num_samples, double sample_rate, double tempo,
                      const KizamiMidiEvent* events, int num_events);

struct BuiltinKizami::Impl {
  KizamiDspState* state = nullptr;
  double sample_rate = 48000.0;
  std::string sample_path;

  Impl() : state(d_kizami_create()) {}
  ~Impl() { d_kizami_destroy(state); }
};

BuiltinKizami::BuiltinKizami() : impl_(std::make_unique<Impl>()) {}
BuiltinKizami::~BuiltinKizami() = default;

bool BuiltinKizami::load(const std::string& /*path*/, int /*plugin_index*/,
                         double sample_rate) {
  impl_->sample_rate = sample_rate > 0.0 ? sample_rate : 48000.0;
  d_kizami_reset(impl_->state);
  return true;
}

void BuiltinKizami::process(float** /*inputs*/, float** outputs,
                            int num_samples, const HostProcessContext& context,
                            const std::vector<MidiNoteEvent>& events,
                            float** /*sidechain*/) {
  double sr =
      context.sampleRate > 0.0 ? context.sampleRate : impl_->sample_rate;
  double bpm = context.tempo > 1.0 ? context.tempo : 120.0;

  std::vector<KizamiMidiEvent> d_events;
  d_events.reserve(events.size());
  for (const auto& ev : events) {
    KizamiMidiEvent dev;
    dev.sample_offset = ev.sampleOffset;
    dev.pitch = ev.pitch;
    dev.velocity = ev.velocity;
    dev.is_note_on = ev.isNoteOn;
    dev.pan = ev.pan;
    d_events.push_back(dev);
  }
  d_kizami_process(impl_->state, outputs[0], outputs[1], num_samples, sr, bpm,
                   d_events.empty() ? nullptr : d_events.data(),
                   static_cast<int>(d_events.size()));
}

int BuiltinKizami::getParameterCount() const { return kTotalParams; }

bool BuiltinKizami::getParameterInfo(int index, VstParamInfo& info) const {
  if (index < 0 || index >= kTotalParams) return false;
  static const char* kParamNames[kTotalParams] = {
      "Mode",        "Sensitivity", "Min Slice ms", "Warp Mode",
      "Orig BPM",    "Amp Attack",  "Amp Decay",    "Amp Sustain",
      "Amp Release", "Filter Cut",  "Filter Res",   "Global Pitch",
      "Volume",      "Enable",      "Sel Slice",    "Slice Start",
      "Slice End",   "Slice Pitch", "Slice Pan",    "Slice LP",
      "Slice HP",    "Slice Rev",   "Slice Gain",   "Slice Choke",
      "Marker 1",    "Marker 2",    "Marker 3",     "Marker 4",
      "Marker 5",    "Marker 6",    "Marker 7",     "Marker 8",
  };
  info.id = static_cast<uint32_t>(index);
  info.name = kParamNames[index];
  info.defaultValue = d_kizami_get_default_value(index);
  return true;
}

void BuiltinKizami::setParameterValue(uint32_t id, double value) {
  d_kizami_set_parameter(impl_->state, id, static_cast<float>(value));
}

double BuiltinKizami::getParameterValue(uint32_t id) const {
  return d_kizami_get_parameter(impl_->state, id);
}

const std::string& BuiltinKizami::getName() const { return kKizamiName; }
const std::string& BuiltinKizami::getPath() const { return kKizamiPath; }
int BuiltinKizami::getPluginIndex() const { return 0; }
bool BuiltinKizami::isInstrument() const { return true; }

bool BuiltinKizami::getState(std::vector<uint8_t>& state) const {
  state.clear();
  auto appendBytes = [&](const void* ptr, size_t n) {
    const auto* b = static_cast<const uint8_t*>(ptr);
    state.insert(state.end(), b, b + n);
  };
  const char magic[4] = {'K', 'Z', 'M', 'I'};
  uint32_t version = 1;
  uint32_t paramCount = kTotalParams;
  appendBytes(magic, 4);
  appendBytes(&version, sizeof(version));
  appendBytes(&paramCount, sizeof(paramCount));
  for (uint32_t i = 0; i < kTotalParams; ++i) {
    float v = d_kizami_get_parameter(impl_->state, i);
    appendBytes(&v, sizeof(v));
  }
  uint32_t pathLen = static_cast<uint32_t>(impl_->sample_path.size());
  appendBytes(&pathLen, sizeof(pathLen));
  if (pathLen > 0) {
    appendBytes(impl_->sample_path.data(), pathLen);
  }
  uint32_t sliceCount = static_cast<uint32_t>(getSliceCount());
  appendBytes(&sliceCount, sizeof(sliceCount));
  for (uint32_t i = 0; i < sliceCount; ++i) {
    KizamiSlice raw;
    d_kizami_get_slice(impl_->state, static_cast<int>(i), &raw);
    appendBytes(&raw.start_sample, sizeof(raw.start_sample));
    appendBytes(&raw.end_sample, sizeof(raw.end_sample));
    appendBytes(&raw.pitch_semitones, sizeof(raw.pitch_semitones));
    appendBytes(&raw.pan, sizeof(raw.pan));
    appendBytes(&raw.lp_cutoff_hz, sizeof(raw.lp_cutoff_hz));
    appendBytes(&raw.hp_cutoff_hz, sizeof(raw.hp_cutoff_hz));
    uint8_t rev = raw.reverse ? 1 : 0;
    appendBytes(&rev, sizeof(rev));
    appendBytes(&raw.gain, sizeof(raw.gain));
    appendBytes(&raw.choke_group, sizeof(raw.choke_group));
  }
  return true;
}

bool BuiltinKizami::setState(const std::vector<uint8_t>& state) {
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
  if (!readBytes(magic, 4) || std::memcmp(magic, "KZMI", 4) != 0) return false;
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

  uint32_t sliceCount = 0;
  if (!readBytes(&sliceCount, sizeof(sliceCount)) ||
      sliceCount > static_cast<uint32_t>(kMaxSlices)) {
    return false;
  }
  std::vector<KizamiSlice> slices(sliceCount);
  for (uint32_t i = 0; i < sliceCount; ++i) {
    auto& raw = slices[i];
    if (!readBytes(&raw.start_sample, sizeof(raw.start_sample))) return false;
    if (!readBytes(&raw.end_sample, sizeof(raw.end_sample))) return false;
    if (!readBytes(&raw.pitch_semitones, sizeof(raw.pitch_semitones)))
      return false;
    if (!readBytes(&raw.pan, sizeof(raw.pan))) return false;
    if (!readBytes(&raw.lp_cutoff_hz, sizeof(raw.lp_cutoff_hz))) return false;
    if (!readBytes(&raw.hp_cutoff_hz, sizeof(raw.hp_cutoff_hz))) return false;
    uint8_t rev = 0;
    if (!readBytes(&rev, sizeof(rev))) return false;
    raw.reverse = rev != 0;
    if (!readBytes(&raw.gain, sizeof(raw.gain))) return false;
    if (!readBytes(&raw.choke_group, sizeof(raw.choke_group))) return false;
  }

  if (!path.empty()) {
    loadSample(path);
  }
  // Apply global parameters (avoid re-triggering transient detection over saved
  // slices by restoring slices afterward)
  for (uint32_t i = 0; i < paramCount; ++i) {
    d_kizami_set_parameter(impl_->state, i, vals[i]);
  }
  for (uint32_t i = 0; i < sliceCount; ++i) {
    d_kizami_set_slice(impl_->state, static_cast<int>(i), &slices[i]);
  }
  return true;
}

bool BuiltinKizami::loadSample(const std::string& wav_path) {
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

bool BuiltinKizami::loadSampleBuffer(const float* interleaved, int num_frames,
                                     int channels, double sample_rate) {
  return d_kizami_load_sample(impl_->state, interleaved, num_frames, channels,
                              sample_rate);
}

int BuiltinKizami::detectTransients() {
  return d_kizami_detect_transients(impl_->state);
}

int BuiltinKizami::getSliceCount() const {
  return d_kizami_get_slice_count(impl_->state);
}

bool BuiltinKizami::getSlice(int index, KizamiSliceInfo& out) const {
  KizamiSlice raw;
  if (!d_kizami_get_slice(impl_->state, index, &raw)) return false;
  out.start_sample = raw.start_sample;
  out.end_sample = raw.end_sample;
  out.pitch_semitones = raw.pitch_semitones;
  out.pan = raw.pan;
  out.lp_cutoff_hz = raw.lp_cutoff_hz;
  out.hp_cutoff_hz = raw.hp_cutoff_hz;
  out.reverse = raw.reverse;
  out.gain = raw.gain;
  out.choke_group = raw.choke_group;
  return true;
}

bool BuiltinKizami::setSlice(int index, const KizamiSliceInfo& info) {
  KizamiSlice raw;
  raw.start_sample = info.start_sample;
  raw.end_sample = info.end_sample;
  raw.pitch_semitones = info.pitch_semitones;
  raw.pan = info.pan;
  raw.lp_cutoff_hz = info.lp_cutoff_hz;
  raw.hp_cutoff_hz = info.hp_cutoff_hz;
  raw.reverse = info.reverse;
  raw.gain = info.gain;
  raw.choke_group = info.choke_group;
  return d_kizami_set_slice(impl_->state, index, &raw);
}

int BuiltinKizami::getSampleLengthFrames() const {
  return d_kizami_get_sample_length(impl_->state);
}

double BuiltinKizami::getSampleRateFile() const {
  return d_kizami_get_sample_rate_file(impl_->state);
}

std::vector<KizamiExportedMidiEvent> BuiltinKizami::exportSlicesToMidiEvents(
    double bpm) const {
  std::vector<KizamiExportedMidiEvent> out;
  const int count = getSliceCount();
  const double sr = getSampleRateFile();
  const double safe_sr = sr > 1000.0 ? sr : 48000.0;
  const double safe_bpm = bpm > 1.0 ? bpm : 120.0;
  const double beats_per_sample = (safe_bpm / 60.0) / safe_sr;

  out.reserve(static_cast<size_t>(count));
  for (int i = 0; i < count; ++i) {
    KizamiSliceInfo info;
    if (!getSlice(i, info)) continue;
    KizamiExportedMidiEvent ev;
    ev.sample_offset = info.start_sample;
    ev.beat_position =
        static_cast<double>(info.start_sample) * beats_per_sample;
    int len = info.end_sample > info.start_sample
                  ? (info.end_sample - info.start_sample)
                  : 1;
    ev.duration_beats = static_cast<double>(len) * beats_per_sample;
    ev.pitch = kBaseSliceNote + i;
    ev.velocity = 1.0f;
    out.push_back(ev);
  }
  return out;
}

void BuiltinKizami::clearZones() { d_kizami_clear_zones(impl_->state); }

int BuiltinKizami::addZone(const KizamiZoneConfig& config,
                           const float* interleaved, int num_frames,
                           int channels, double sample_rate) {
  KizamiZoneParams p;
  p.low_note = config.low_note;
  p.high_note = config.high_note;
  p.root_note = config.root_note;
  p.low_vel = config.low_vel;
  p.high_vel = config.high_vel;
  p.vel_xfade_low = config.vel_xfade_low;
  p.vel_xfade_high = config.vel_xfade_high;
  p.rr_group = config.rr_group;
  p.rr_index = config.rr_index;
  p.loop_enabled = config.loop_enabled;
  p.loop_start = config.loop_start;
  p.loop_end = config.loop_end;
  p.loop_xfade_samples = config.loop_xfade_samples;
  p.gain = config.gain;
  p.pan = config.pan;
  p.tune_semitones = config.tune_semitones;
  p.lp_cutoff_hz = config.lp_cutoff_hz;
  p.hp_cutoff_hz = config.hp_cutoff_hz;
  p.warp_mode = static_cast<int>(config.warp_mode);
  p.original_bpm = config.original_bpm;
  return d_kizami_add_zone(impl_->state, &p, interleaved, num_frames, channels,
                           sample_rate);
}

int BuiltinKizami::getZoneCount() const {
  return d_kizami_get_zone_count(impl_->state);
}

bool BuiltinKizami::getZoneConfig(int index, KizamiZoneConfig& out) const {
  KizamiZoneParams p;
  if (!d_kizami_get_zone_config(impl_->state, index, &p)) return false;
  out.low_note = p.low_note;
  out.high_note = p.high_note;
  out.root_note = p.root_note;
  out.low_vel = p.low_vel;
  out.high_vel = p.high_vel;
  out.vel_xfade_low = p.vel_xfade_low;
  out.vel_xfade_high = p.vel_xfade_high;
  out.rr_group = p.rr_group;
  out.rr_index = p.rr_index;
  out.loop_enabled = p.loop_enabled;
  out.loop_start = p.loop_start;
  out.loop_end = p.loop_end;
  out.loop_xfade_samples = p.loop_xfade_samples;
  out.gain = p.gain;
  out.pan = p.pan;
  out.tune_semitones = p.tune_semitones;
  out.lp_cutoff_hz = p.lp_cutoff_hz;
  out.hp_cutoff_hz = p.hp_cutoff_hz;
  out.warp_mode = static_cast<WarpModeCode>(p.warp_mode);
  out.original_bpm = p.original_bpm;
  return true;
}

}  // namespace hibiki
