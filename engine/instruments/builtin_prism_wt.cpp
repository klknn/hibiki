#include "engine/instruments/builtin_prism_wt.hpp"

#include <algorithm>
#include <cstring>

#include "engine/core/audio_file.hpp"

namespace hibiki {

static const std::string kPrismWtName = BuiltinPrismWT::kName;
static const std::string kPrismWtPath = BuiltinPrismWT::kPath;

struct PrismWtDspState;

struct PrismWtMidiEvent {
  int sample_offset = 0;
  int pitch = 60;
  float velocity = 0.0f;
  bool is_note_on = false;
  float pan = 0.0f;
};

PrismWtDspState* d_prism_wt_create();
void d_prism_wt_destroy(PrismWtDspState* state);
void d_prism_wt_reset(PrismWtDspState* state);
double d_prism_wt_get_default_value(int id);
void d_prism_wt_set_parameter(PrismWtDspState* state, uint32_t id, float value);
float d_prism_wt_get_parameter(const PrismWtDspState* state, uint32_t id);
bool d_prism_wt_load_custom_table(PrismWtDspState* state, int osc_index,
                                  const float* samples, int num_samples,
                                  int frame_size);
void d_prism_wt_set_pitch_bend(PrismWtDspState* state, float semis);
void d_prism_wt_process(PrismWtDspState* state, float* out_l, float* out_r,
                        int num_samples, double sample_rate,
                        const PrismWtMidiEvent* events, int num_events);

struct BuiltinPrismWT::Impl {
  PrismWtDspState* state = nullptr;
  double sample_rate = 44100.0;
  int current_program = 0;
  std::vector<float> custom_samples[2];
  int custom_frame_size[2] = {2048, 2048};

  Impl() : state(d_prism_wt_create()) {}
  ~Impl() { d_prism_wt_destroy(state); }
};

BuiltinPrismWT::BuiltinPrismWT() : impl_(std::make_unique<Impl>()) {}
BuiltinPrismWT::~BuiltinPrismWT() = default;

bool BuiltinPrismWT::load(const std::string& /*path*/, int /*plugin_index*/,
                          double sample_rate) {
  impl_->sample_rate = sample_rate > 0.0 ? sample_rate : 44100.0;
  d_prism_wt_reset(impl_->state);
  return true;
}

void BuiltinPrismWT::process(float** /*inputs*/, float** outputs,
                             int num_samples, const HostProcessContext& context,
                             const std::vector<MidiNoteEvent>& events,
                             float** /*sidechain*/) {
  double sr =
      context.sampleRate > 0.0 ? context.sampleRate : impl_->sample_rate;
  std::vector<PrismWtMidiEvent> d_events;
  d_events.reserve(events.size());
  for (const auto& ev : events) {
    if (ev.kind == MidiEventKind::PITCH_BEND) {
      d_prism_wt_set_pitch_bend(impl_->state, ev.pitchBend * 12.0f);
      continue;
    }
    if (ev.kind != MidiEventKind::NOTE) continue;
    PrismWtMidiEvent dev;
    dev.sample_offset = ev.sampleOffset;
    dev.pitch = ev.pitch;
    dev.velocity = ev.velocity;
    dev.is_note_on = ev.isNoteOn;
    dev.pan = ev.pan;
    d_events.push_back(dev);
  }
  d_prism_wt_process(impl_->state, outputs[0], outputs[1], num_samples, sr,
                     d_events.empty() ? nullptr : d_events.data(),
                     static_cast<int>(d_events.size()));
}

int BuiltinPrismWT::getParameterCount() const { return kTotalParams; }

bool BuiltinPrismWT::getParameterInfo(int index, VstParamInfo& info) const {
  if (index < 0 || index >= kTotalParams) return false;
  static const char* kParamNames[kTotalParams] = {
      "OscA Bank",     "OscA Position", "OscA Warp Mode", "OscA Warp Amt",
      "OscA Octave",   "OscA Semi",     "OscA Fine",      "OscA Level",
      "OscA Pan",      "OscB Bank",     "OscB Position",  "OscB Warp Mode",
      "OscB Warp Amt", "OscB Octave",   "OscB Semi",      "OscB Fine",
      "OscB Level",    "OscB Pan",      "Sub Wave",       "Sub Octave",
      "Sub Level",     "Noise Type",    "Noise Level",    "Unison Voices",
      "Unison Mode",   "Unison Detune", "Unison Spread",  "Filter 1 Type",
      "Filter 1 Cut",  "Filter 1 Res",  "Filter 1 Drive", "Filter 2 Type",
      "Filter 2 Cut",  "Filter 2 Res",  "Filter 2 Drive", "Filter Routing",
      "Env 1 Attack",  "Env 1 Decay",   "Env 1 Sustain",  "Env 1 Release",
      "Env 2 Attack",  "Env 2 Decay",   "Env 2 Sustain",  "Env 2 Release",
      "Env 3 Attack",  "Env 3 Decay",   "Env 3 Sustain",  "Env 3 Release",
      "LFO 1 Shape",   "LFO 1 Rate",    "LFO 1 Retrig",   "LFO 2 Shape",
      "LFO 2 Rate",    "LFO 2 Retrig",  "Mod 1 Src",      "Mod 1 Dst",
      "Mod 1 Amt",     "Mod 2 Src",     "Mod 2 Dst",      "Mod 2 Amt",
      "Mod 3 Src",     "Mod 3 Dst",     "Mod 3 Amt",      "Mod 4 Src",
      "Mod 4 Dst",     "Mod 4 Amt",     "Mod 5 Src",      "Mod 5 Dst",
      "Mod 5 Amt",     "Mod 6 Src",     "Mod 6 Dst",      "Mod 6 Amt",
      "Mod 7 Src",     "Mod 7 Dst",     "Mod 7 Amt",      "Mod 8 Src",
      "Mod 8 Dst",     "Mod 8 Amt",     "Master Volume",  "Enable",
  };
  info.id = static_cast<uint32_t>(index);
  info.name = kParamNames[index];
  info.defaultValue = d_prism_wt_get_default_value(index);
  return true;
}

void BuiltinPrismWT::setParameterValue(uint32_t id, double value) {
  d_prism_wt_set_parameter(impl_->state, id, static_cast<float>(value));
}

double BuiltinPrismWT::getParameterValue(uint32_t id) const {
  return d_prism_wt_get_parameter(impl_->state, id);
}

const std::string& BuiltinPrismWT::getName() const { return kPrismWtName; }
const std::string& BuiltinPrismWT::getPath() const { return kPrismWtPath; }
int BuiltinPrismWT::getPluginIndex() const { return 0; }
bool BuiltinPrismWT::isInstrument() const { return true; }

bool BuiltinPrismWT::getState(std::vector<uint8_t>& state) const {
  state.clear();
  auto appendBytes = [&](const void* ptr, size_t n) {
    const auto* b = static_cast<const uint8_t*>(ptr);
    state.insert(state.end(), b, b + n);
  };
  const char magic[4] = {'P', 'R', 'S', 'M'};
  uint32_t version = 1;
  uint32_t paramCount = kTotalParams;
  appendBytes(magic, 4);
  appendBytes(&version, sizeof(version));
  appendBytes(&paramCount, sizeof(paramCount));
  for (uint32_t i = 0; i < kTotalParams; ++i) {
    float v = d_prism_wt_get_parameter(impl_->state, i);
    appendBytes(&v, sizeof(v));
  }
  for (int osc = 0; osc < 2; ++osc) {
    uint32_t count = static_cast<uint32_t>(impl_->custom_samples[osc].size());
    uint32_t fsize = static_cast<uint32_t>(impl_->custom_frame_size[osc]);
    appendBytes(&count, sizeof(count));
    appendBytes(&fsize, sizeof(fsize));
    if (count > 0) {
      appendBytes(impl_->custom_samples[osc].data(), count * sizeof(float));
    }
  }
  return true;
}

bool BuiltinPrismWT::setState(const std::vector<uint8_t>& state) {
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
  if (!readBytes(magic, 4) || std::memcmp(magic, "PRSM", 4) != 0) return false;
  if (!readBytes(&version, sizeof(version)) || version != 1) return false;
  if (!readBytes(&paramCount, sizeof(paramCount)) ||
      paramCount != kTotalParams) {
    return false;
  }
  std::vector<float> vals(paramCount);
  if (!readBytes(vals.data(), paramCount * sizeof(float))) return false;

  for (int osc = 0; osc < 2; ++osc) {
    uint32_t count = 0;
    uint32_t fsize = 2048;
    if (!readBytes(&count, sizeof(count)) ||
        !readBytes(&fsize, sizeof(fsize))) {
      return false;
    }
    if (count > 0) {
      if (count > 256u * 2048u || fsize == 0) return false;
      std::vector<float> tbl(count);
      if (!readBytes(tbl.data(), count * sizeof(float))) return false;
      loadWavetableSamples(osc, tbl.data(), static_cast<int>(count),
                           static_cast<int>(fsize));
    }
  }
  for (uint32_t i = 0; i < paramCount; ++i) {
    d_prism_wt_set_parameter(impl_->state, i, vals[i]);
  }
  return true;
}

bool BuiltinPrismWT::loadWavetableFromWav(int osc_index,
                                          const std::string& wav_path,
                                          int frame_size) {
  std::vector<float> data;
  int channels = 0;
  double dur = 0.0;
  if (!LoadWav(wav_path, data, channels, dur).ok() || data.empty() ||
      channels <= 0) {
    return false;
  }
  std::vector<float> mono;
  if (channels == 1) {
    mono = std::move(data);
  } else {
    size_t frames = data.size() / static_cast<size_t>(channels);
    mono.resize(frames);
    for (size_t i = 0; i < frames; ++i) {
      mono[i] = data[i * static_cast<size_t>(channels)];
    }
  }
  return loadWavetableSamples(osc_index, mono.data(),
                              static_cast<int>(mono.size()), frame_size);
}

bool BuiltinPrismWT::loadWavetableSamples(int osc_index, const float* samples,
                                          int num_samples, int frame_size) {
  if (osc_index < 0 || osc_index > 1 || !samples || num_samples <= 0 ||
      frame_size <= 0) {
    return false;
  }
  if (!d_prism_wt_load_custom_table(impl_->state, osc_index, samples,
                                    num_samples, frame_size)) {
    return false;
  }
  impl_->custom_samples[osc_index].assign(samples, samples + num_samples);
  impl_->custom_frame_size[osc_index] = frame_size;
  return true;
}

void BuiltinPrismWT::setModSlot(int slot, ModSource src, ModDest dst,
                                float amount) {
  if (slot < 0 || slot >= kNumModSlots) return;
  uint32_t base = P_MOD0_SRC + static_cast<uint32_t>(slot) * 3;
  setParameterValue(base, static_cast<double>(src) / 7.0);
  setParameterValue(base + 1, static_cast<double>(dst) / 12.0);
  setParameterValue(base + 2, std::clamp(0.5 + 0.5 * amount, 0.0, 1.0));
}

int BuiltinPrismWT::getProgramCount() const { return 10; }

std::string BuiltinPrismWT::getProgramName(int index) const {
  static const char* kPresetNames[10] = {
      "Saw Morph Lead",   "Warm Analog Pad", "Vocal Choir",
      "FM Glass Bell",    "Sub Wobble Bass", "Digital Acid",
      "Complextro Growl", "Formant Wobble",  "Hyper Pluck",
      "Neuro Sub",
  };
  if (index < 0 || index >= 10) return "";
  return kPresetNames[index];
}

int BuiltinPrismWT::getCurrentProgram() const { return impl_->current_program; }

bool BuiltinPrismWT::setProgram(int index) {
  if (index < 0 || index >= 10) return false;
  impl_->current_program = index;
  // Reset all parameters to defaults before applying curated patch overrides.
  for (int i = 0; i < kTotalParams; ++i) {
    setParameterValue(static_cast<uint32_t>(i),
                      d_prism_wt_get_default_value(i));
  }
  auto enumNorm = [](int val, int max_val) {
    return static_cast<double>(val) / static_cast<double>(max_val);
  };
  switch (index) {
    case 0:  // Saw Morph Lead
      setParameterValue(P_OSCA_BANK, enumNorm(BANK_BASIC, 5));
      setParameterValue(P_OSCA_POS, 0.65);
      setParameterValue(P_OSCA_LEVEL, 0.85);
      setParameterValue(P_OSCB_BANK, enumNorm(BANK_ANALOG, 5));
      setParameterValue(P_OSCB_POS, 0.35);
      setParameterValue(P_OSCB_LEVEL, 0.55);
      setParameterValue(P_UNISON_VOICES, 3.0 / 7.0);
      setParameterValue(P_UNISON_DETUNE, 0.35);
      setParameterValue(P_UNISON_SPREAD, 0.70);
      setParameterValue(P_FILT1_TYPE, enumNorm(FILT_LP24, 4));
      setParameterValue(P_FILT1_CUT, 0.78);
      setParameterValue(P_FILT1_RES, 0.22);
      setParameterValue(P_ENV1_A, 0.01);
      setParameterValue(P_ENV1_D, 0.25);
      setParameterValue(P_ENV1_S, 0.82);
      setParameterValue(P_ENV1_R, 0.28);
      setModSlot(0, MOD_SRC_ENV2, MOD_DST_FILT1_CUT, 0.35f);
      setParameterValue(P_VOLUME, 0.80);
      break;
    case 1:  // Warm Analog Pad
      setParameterValue(P_OSCA_BANK, enumNorm(BANK_ANALOG, 5));
      setParameterValue(P_OSCA_POS, 0.25);
      setParameterValue(P_OSCA_LEVEL, 0.75);
      setParameterValue(P_OSCB_BANK, enumNorm(BANK_ANALOG, 5));
      setParameterValue(P_OSCB_POS, 0.70);
      setParameterValue(P_OSCB_LEVEL, 0.65);
      setParameterValue(P_UNISON_VOICES, 5.0 / 7.0);
      setParameterValue(P_UNISON_MODE, enumNorm(UNISON_SHIMMER, 3));
      setParameterValue(P_UNISON_DETUNE, 0.45);
      setParameterValue(P_UNISON_SPREAD, 0.90);
      setParameterValue(P_FILT1_TYPE, enumNorm(FILT_LP12, 4));
      setParameterValue(P_FILT1_CUT, 0.58);
      setParameterValue(P_FILT1_RES, 0.18);
      setParameterValue(P_ENV1_A, 0.12);
      setParameterValue(P_ENV1_D, 0.35);
      setParameterValue(P_ENV1_S, 0.88);
      setParameterValue(P_ENV1_R, 0.55);
      setParameterValue(P_VOLUME, 0.78);
      break;
    case 2:  // Vocal Choir
      setParameterValue(P_OSCA_BANK, enumNorm(BANK_VOCAL, 5));
      setParameterValue(P_OSCA_POS, 0.45);
      setParameterValue(P_OSCA_LEVEL, 0.85);
      setParameterValue(P_OSCB_BANK, enumNorm(BANK_VOCAL, 5));
      setParameterValue(P_OSCB_POS, 0.75);
      setParameterValue(P_OSCB_LEVEL, 0.60);
      setParameterValue(P_UNISON_VOICES, 4.0 / 7.0);
      setParameterValue(P_UNISON_MODE, enumNorm(UNISON_PHASE_SPREAD, 3));
      setParameterValue(P_UNISON_DETUNE, 0.30);
      setParameterValue(P_UNISON_SPREAD, 0.85);
      setParameterValue(P_FILT_ROUTING, enumNorm(ROUTE_PARALLEL, 2));
      setParameterValue(P_FILT1_TYPE, enumNorm(FILT_LP24, 4));
      setParameterValue(P_FILT1_CUT, 0.72);
      setParameterValue(P_FILT1_RES, 0.25);
      setParameterValue(P_FILT2_TYPE, enumNorm(FILT_BP12, 4));
      setParameterValue(P_FILT2_CUT, 0.65);
      setParameterValue(P_FILT2_RES, 0.20);
      setParameterValue(P_ENV1_A, 0.10);
      setParameterValue(P_ENV1_D, 0.30);
      setParameterValue(P_ENV1_S, 0.85);
      setParameterValue(P_ENV1_R, 0.45);
      setParameterValue(P_VOLUME, 0.80);
      break;
    case 3:  // FM Glass Bell
      setParameterValue(P_OSCA_BANK, enumNorm(BANK_FM, 5));
      setParameterValue(P_OSCA_POS, 0.35);
      setParameterValue(P_OSCA_WARP_MODE, enumNorm(WARP_FM, 5));
      setParameterValue(P_OSCA_WARP_AMT, 0.35);
      setParameterValue(P_OSCA_LEVEL, 0.85);
      setParameterValue(P_OSCB_BANK, enumNorm(BANK_DIGITAL, 5));
      setParameterValue(P_OSCB_POS, 0.60);
      setParameterValue(P_OSCB_LEVEL, 0.45);
      setParameterValue(P_FILT1_TYPE, enumNorm(FILT_LP12, 4));
      setParameterValue(P_FILT1_CUT, 0.88);
      setParameterValue(P_FILT1_RES, 0.12);
      setParameterValue(P_ENV1_A, 0.005);
      setParameterValue(P_ENV1_D, 0.45);
      setParameterValue(P_ENV1_S, 0.25);
      setParameterValue(P_ENV1_R, 0.55);
      setParameterValue(P_VOLUME, 0.80);
      break;
    case 4:  // Sub Wobble Bass
      setParameterValue(P_OSCA_BANK, enumNorm(BANK_BASIC, 5));
      setParameterValue(P_OSCA_POS, 0.85);
      setParameterValue(P_OSCA_WARP_MODE, enumNorm(WARP_FOLD, 5));
      setParameterValue(P_OSCA_WARP_AMT, 0.40);
      setParameterValue(P_OSCA_OCT, 0.25);
      setParameterValue(P_OSCA_LEVEL, 0.85);
      setParameterValue(P_SUB_OCT, 0.25);
      setParameterValue(P_SUB_LEVEL, 0.75);
      setParameterValue(P_FILT1_TYPE, enumNorm(FILT_LP24, 4));
      setParameterValue(P_FILT1_CUT, 0.45);
      setParameterValue(P_FILT1_RES, 0.45);
      setParameterValue(P_FILT1_DRIVE, 0.35);
      setParameterValue(P_LFO1_RATE, 0.45);
      setModSlot(0, MOD_SRC_LFO1, MOD_DST_FILT1_CUT, 0.40f);
      setParameterValue(P_ENV1_A, 0.005);
      setParameterValue(P_ENV1_D, 0.20);
      setParameterValue(P_ENV1_S, 0.90);
      setParameterValue(P_ENV1_R, 0.15);
      setParameterValue(P_VOLUME, 0.82);
      break;
    case 5:  // Digital Acid
      setParameterValue(P_OSCA_BANK, enumNorm(BANK_DIGITAL, 5));
      setParameterValue(P_OSCA_POS, 0.75);
      setParameterValue(P_OSCA_WARP_MODE, enumNorm(WARP_SYNC, 5));
      setParameterValue(P_OSCA_WARP_AMT, 0.45);
      setParameterValue(P_OSCA_LEVEL, 0.90);
      setParameterValue(P_FILT1_TYPE, enumNorm(FILT_LP24, 4));
      setParameterValue(P_FILT1_CUT, 0.48);
      setParameterValue(P_FILT1_RES, 0.62);
      setParameterValue(P_FILT1_DRIVE, 0.40);
      setParameterValue(P_ENV1_A, 0.005);
      setParameterValue(P_ENV1_D, 0.22);
      setParameterValue(P_ENV1_S, 0.55);
      setParameterValue(P_ENV1_R, 0.18);
      setParameterValue(P_ENV2_A, 0.005);
      setParameterValue(P_ENV2_D, 0.18);
      setParameterValue(P_ENV2_S, 0.10);
      setParameterValue(P_ENV2_R, 0.15);
      setModSlot(0, MOD_SRC_ENV2, MOD_DST_FILT1_CUT, 0.55f);
      setParameterValue(P_VOLUME, 0.80);
      break;
    case 6:  // Complextro Growl
      setParameterValue(P_OSCA_BANK, enumNorm(BANK_VOCAL, 5));
      setParameterValue(P_OSCA_POS, 0.30);
      setParameterValue(P_OSCA_WARP_MODE, enumNorm(WARP_FM, 5));
      setParameterValue(P_OSCA_WARP_AMT, 0.58);
      setParameterValue(P_OSCA_OCT, 0.25);
      setParameterValue(P_OSCA_LEVEL, 0.90);
      setParameterValue(P_SUB_OCT, 0.25);
      setParameterValue(P_SUB_LEVEL, 0.72);
      setParameterValue(P_FILT1_TYPE, enumNorm(FILT_LP24, 4));
      setParameterValue(P_FILT1_CUT, 0.50);
      setParameterValue(P_FILT1_RES, 0.54);
      setParameterValue(P_FILT1_DRIVE, 0.55);
      setParameterValue(P_LFO1_RATE, 0.55);
      setModSlot(0, MOD_SRC_LFO1, MOD_DST_OSCA_POS, 0.48f);
      setModSlot(1, MOD_SRC_LFO1, MOD_DST_FILT1_CUT, 0.38f);
      setParameterValue(P_ENV1_A, 0.004);
      setParameterValue(P_ENV1_D, 0.18);
      setParameterValue(P_ENV1_S, 0.88);
      setParameterValue(P_ENV1_R, 0.10);
      setParameterValue(P_VOLUME, 0.84);
      break;
    case 7:  // Formant Wobble
      setParameterValue(P_OSCA_BANK, enumNorm(BANK_VOCAL, 5));
      setParameterValue(P_OSCA_POS, 0.62);
      setParameterValue(P_OSCA_WARP_MODE, enumNorm(WARP_FOLD, 5));
      setParameterValue(P_OSCA_WARP_AMT, 0.42);
      setParameterValue(P_OSCA_OCT, 0.25);
      setParameterValue(P_OSCA_LEVEL, 0.88);
      setParameterValue(P_FILT_ROUTING, enumNorm(ROUTE_PARALLEL, 2));
      setParameterValue(P_FILT1_TYPE, enumNorm(FILT_BP12, 4));
      setParameterValue(P_FILT1_CUT, 0.46);
      setParameterValue(P_FILT1_RES, 0.52);
      setParameterValue(P_FILT2_TYPE, enumNorm(FILT_LP24, 4));
      setParameterValue(P_FILT2_CUT, 0.70);
      setParameterValue(P_LFO1_RATE, 0.60);
      setModSlot(0, MOD_SRC_LFO1, MOD_DST_FILT1_CUT, 0.45f);
      setParameterValue(P_VOLUME, 0.82);
      break;
    case 8:  // Hyper Pluck
      setParameterValue(P_OSCA_BANK, enumNorm(BANK_BASIC, 5));
      setParameterValue(P_OSCA_POS, 0.55);
      setParameterValue(P_OSCA_LEVEL, 0.85);
      setParameterValue(P_UNISON_VOICES, 5.0 / 7.0);
      setParameterValue(P_UNISON_DETUNE, 0.42);
      setParameterValue(P_UNISON_SPREAD, 0.85);
      setParameterValue(P_FILT1_TYPE, enumNorm(FILT_LP24, 4));
      setParameterValue(P_FILT1_CUT, 0.35);
      setParameterValue(P_FILT1_RES, 0.26);
      setParameterValue(P_ENV1_A, 0.002);
      setParameterValue(P_ENV1_D, 0.22);
      setParameterValue(P_ENV1_S, 0.12);
      setParameterValue(P_ENV1_R, 0.20);
      setParameterValue(P_ENV2_A, 0.002);
      setParameterValue(P_ENV2_D, 0.16);
      setParameterValue(P_ENV2_S, 0.05);
      setModSlot(0, MOD_SRC_ENV2, MOD_DST_FILT1_CUT, 0.62f);
      setParameterValue(P_VOLUME, 0.82);
      break;
    case 9:  // Neuro Sub
      setParameterValue(P_OSCA_BANK, enumNorm(BANK_FM, 5));
      setParameterValue(P_OSCA_POS, 0.48);
      setParameterValue(P_OSCA_OCT, 0.25);
      setParameterValue(P_OSCA_LEVEL, 0.82);
      setParameterValue(P_SUB_OCT, 0.25);
      setParameterValue(P_SUB_LEVEL, 0.90);
      setParameterValue(P_UNISON_VOICES, 3.0 / 7.0);
      setParameterValue(P_UNISON_DETUNE, 0.28);
      setParameterValue(P_FILT1_TYPE, enumNorm(FILT_LP24, 4));
      setParameterValue(P_FILT1_CUT, 0.56);
      setParameterValue(P_FILT1_RES, 0.38);
      setParameterValue(P_FILT1_DRIVE, 0.48);
      setParameterValue(P_VOLUME, 0.85);
      break;
  }
  setParameterValue(P_ENABLE, 1.0);
  return true;
}

}  // namespace hibiki
