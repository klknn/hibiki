#include "engine/instruments/builtin_sylph.hpp"

#include <cstdint>
#include <vector>

namespace hibiki {

static const std::string kSylphName = "Sylph";
static const std::string kSylphPath = "builtin://sylph";

struct SylphDspState;

struct SylphMidiEvent {
  int pitch;
  float velocity;
  bool is_note_on;
  float pan = 0.0f;
};

SylphDspState* d_sylph_create();
void d_sylph_destroy(SylphDspState* state);
void d_sylph_reset(SylphDspState* state);
int d_sylph_apply_preset(SylphDspState& state, int preset_idx);
double d_sylph_get_default_value(int id);
float d_sylph_get_param(const SylphDspState* state, uint32_t id);
void d_sylph_set_parameter(SylphDspState& state, uint32_t id, float value);
void d_sylph_process(SylphDspState& state, float* out_l, float* out_r,
                     int num_samples, double sample_rate,
                     const SylphMidiEvent* events, int num_events);

struct BuiltinSylph::Impl {
  SylphDspState* state = nullptr;
  double sample_rate = 44100.0;
  int current_program = 0;

  Impl() : state(d_sylph_create()) {}
  ~Impl() { d_sylph_destroy(state); }
  void reset() { d_sylph_reset(state); }
};

BuiltinSylph::BuiltinSylph() : impl_(std::make_unique<Impl>()) {
  impl_->reset();
}

BuiltinSylph::~BuiltinSylph() = default;

bool BuiltinSylph::load(const std::string& /*path*/, int /*plugin_index*/,
                        double sample_rate) {
  impl_->sample_rate = sample_rate;
  impl_->reset();
  return true;
}

void BuiltinSylph::process(float** /*inputs*/, float** outputs, int num_samples,
                           const HostProcessContext& context,
                           const std::vector<MidiNoteEvent>& events,
                           float** /*sidechain*/) {
  impl_->sample_rate = context.sampleRate;

  std::vector<SylphMidiEvent> midi_events;
  midi_events.reserve(events.size());
  for (const auto& ev : events) {
    SylphMidiEvent mev;
    mev.pitch = ev.pitch;
    mev.velocity = ev.velocity;
    mev.pan = ev.pan;
    mev.is_note_on = ev.isNoteOn;
    midi_events.push_back(mev);
  }

  d_sylph_process(*impl_->state, outputs[0], outputs[1], num_samples,
                  impl_->sample_rate, midi_events.data(),
                  static_cast<int>(midi_events.size()));
}

int BuiltinSylph::getParameterCount() const { return kTotalParams; }

bool BuiltinSylph::getParameterInfo(int index, VstParamInfo& info) const {
  if (index < 0 || index >= kTotalParams) return false;
  static const char* kParamNames[kTotalParams] = {
      "OscA Wave",     "OscA Octave",   "OscA Semi",     "OscA Unison",
      "OscA Detune",   "OscA Stereo",   "OscA Retrig",   "OscA Vol",
      "FiltA Type",    "FiltA Cutoff",  "FiltA Reso",    "FiltA Drive",
      "FiltA EnvAmt",  "AmpA Attack",   "AmpA Decay",    "AmpA Sustain",
      "AmpA Release",  "FiltA Attack",  "FiltA Decay",   "FiltA Sustain",
      "FiltA Release", "OscB Wave",     "OscB Octave",   "OscB Semi",
      "OscB Unison",   "OscB Detune",   "OscB Stereo",   "OscB Retrig",
      "OscB Vol",      "FiltB Type",    "FiltB Cutoff",  "FiltB Reso",
      "FiltB Drive",   "FiltB EnvAmt",  "AmpB Attack",   "AmpB Decay",
      "AmpB Sustain",  "AmpB Release",  "FiltB Attack",  "FiltB Decay",
      "FiltB Sustain", "FiltB Release", "Sub Wave",      "Sub Octave",
      "Sub Vol",       "Click / Noise", "Pitch Env Amt", "Pitch Decay",
      "Pitch Curve",   "LFO Rate",      "LFO -> Pitch",  "LFO -> Cutoff",
      "Play Mode",     "Glide",         "Master Volume", "Dist On",
      "Dist Drive",    "Dist Tone",     "Dist Mix",      "Chorus On",
      "Chorus Rate",   "Chorus Depth",  "Chorus Mix",    "Delay On",
      "Delay Time",    "Delay Fdbk",    "Delay Mix",     "Reverb On",
      "Reverb Size",   "Reverb Damp",   "Reverb Mix",
  };
  info.id = index;
  info.name = kParamNames[index];
  info.defaultValue = d_sylph_get_default_value(index);
  return true;
}

void BuiltinSylph::setParameterValue(uint32_t id, double value) {
  if (impl_->state && id < kTotalParams) {
    d_sylph_set_parameter(*impl_->state, id, static_cast<float>(value));
  }
}

double BuiltinSylph::getParameterValue(uint32_t id) const {
  if (impl_->state && id < kTotalParams) {
    return d_sylph_get_param(impl_->state, id);
  }
  return 0.0;
}

void BuiltinSylph::applyPreset(int preset_index) {
  if (impl_->state) {
    d_sylph_apply_preset(*impl_->state, preset_index);
  }
}

int BuiltinSylph::getProgramCount() const { return 8; }

std::string BuiltinSylph::getProgramName(int index) const {
  static const char* kNames[8] = {
      "Trance Anthem Lead", "Hard EDM Kick",       "Tight 909 Punch",
      "Euphoric Pluck",     "Hive Supersaw Pad",   "Rolling Psy Bass",
      "Complextro Growl",   "Electro Stutter Saw",
  };
  if (index < 0 || index >= 8) return "";
  return kNames[index];
}

int BuiltinSylph::getCurrentProgram() const { return impl_->current_program; }

bool BuiltinSylph::setProgram(int index) {
  if (index < 0 || index >= 8) return false;
  impl_->current_program = index;
  if (index < kNumPresets) {
    applyPreset(index);
    return true;
  }
  // Curated Complextro / Electro patches built on top of base voice
  applyPreset(0);
  if (index == 6) {
    // Complextro Growl: aggressive distorted unison + resonant LP24 + LFO cut
    setParameterValue(P_OSC1_OCT, 0.25);
    setParameterValue(P_OSC1_UNISON, 0.67);
    setParameterValue(P_OSC1_DETUNE, 0.52);
    setParameterValue(P_OSC2_WAVE, 0.50);
    setParameterValue(P_OSC2_OCT, 0.25);
    setParameterValue(P_FILTA_CUT, 0.42);
    setParameterValue(P_FILTA_RES, 0.58);
    setParameterValue(P_FILTA_DRIVE, 0.72);
    setParameterValue(P_SUB_VOL, 0.78);
    setParameterValue(P_LFO_RATE, 0.62);
    setParameterValue(P_LFO_CUT, 0.55);
    setParameterValue(P_DIST_ON, 1.0);
    setParameterValue(P_DIST_DRIVE, 0.75);
    setParameterValue(P_DIST_MIX, 0.65);
    setParameterValue(P_REVERB_ON, 0.0);
  } else if (index == 7) {
    // Electro Stutter Saw: tight snappy supersaw stab with bright bite
    setParameterValue(P_OSC1_UNISON, 1.0);
    setParameterValue(P_OSC1_DETUNE, 0.44);
    setParameterValue(P_FILTA_CUT, 0.82);
    setParameterValue(P_FILTA_RES, 0.30);
    setParameterValue(P_AMPA_A, 0.01);
    setParameterValue(P_AMPA_D, 0.32);
    setParameterValue(P_AMPA_S, 0.62);
    setParameterValue(P_AMPA_R, 0.14);
    setParameterValue(P_DIST_ON, 1.0);
    setParameterValue(P_DIST_DRIVE, 0.48);
    setParameterValue(P_DIST_MIX, 0.40);
    setParameterValue(P_CHORUS_ON, 1.0);
    setParameterValue(P_CHORUS_MIX, 0.45);
  }
  return true;
}

const std::string& BuiltinSylph::getName() const { return kSylphName; }
const std::string& BuiltinSylph::getPath() const { return kSylphPath; }
int BuiltinSylph::getPluginIndex() const { return 0; }
bool BuiltinSylph::isInstrument() const { return true; }

}  // namespace hibiki
