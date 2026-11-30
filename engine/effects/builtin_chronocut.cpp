#include "engine/effects/builtin_chronocut.hpp"

namespace hibiki {

static const std::string kChronoCutName = BuiltinChronoCut::kName;
static const std::string kChronoCutPath = BuiltinChronoCut::kPath;

struct BuiltinChronoCut::Impl {
  ChronoCutDspState* state = nullptr;
  double sample_rate = 44100.0;
  int current_program = 0;

  explicit Impl(double sr = 44100.0)
      : state(d_chronocut_create(sr)), sample_rate(sr) {}
  ~Impl() { d_chronocut_destroy(state); }
};

BuiltinChronoCut::BuiltinChronoCut() : impl_(std::make_unique<Impl>()) {}
BuiltinChronoCut::~BuiltinChronoCut() = default;

bool BuiltinChronoCut::load(const std::string& /*path*/, int /*plugin_index*/,
                            double sample_rate) {
  impl_->sample_rate = sample_rate;
  d_chronocut_reset(impl_->state);
  return true;
}

void BuiltinChronoCut::process(float** inputs, float** outputs, int num_samples,
                               const HostProcessContext& context,
                               const std::vector<MidiNoteEvent>& events,
                               float** /*sidechain*/) {
  const float* in_l = (inputs && inputs[0]) ? inputs[0] : nullptr;
  const float* in_r = (inputs && inputs[1]) ? inputs[1] : nullptr;
  double sr =
      context.sampleRate > 0.0 ? context.sampleRate : impl_->sample_rate;

  std::vector<ChronoCutMidiEvent> d_events;
  d_events.reserve(events.size());
  for (const auto& ev : events) {
    ChronoCutMidiEvent dev;
    dev.sample_offset = ev.sampleOffset;
    dev.pitch = ev.pitch;
    dev.velocity = ev.velocity;
    dev.is_note_on = ev.isNoteOn;
    d_events.push_back(dev);
  }

  d_chronocut_process(impl_->state, in_l, in_r, outputs[0], outputs[1],
                      num_samples, sr, context.tempo, context.projectTimeMusic,
                      d_events.empty() ? nullptr : d_events.data(),
                      static_cast<int>(d_events.size()));
}

int BuiltinChronoCut::getParameterCount() const { return kTotalParams; }

bool BuiltinChronoCut::getParameterInfo(int index, VstParamInfo& info) const {
  if (index < 0 || index >= kTotalParams) return false;
  static const char* kNames[kTotalParams] = {
      "Time Slot",  "Vol Slot", "Time Mix", "Vol Mix",
      "Cycle Bars", "Smooth",   "Dry/Wet",  "Enable",
  };
  static const double kDefaults[kTotalParams] = {
      0.0, 0.0, 1.0, 1.0, 1.0, 0.2, 1.0, 1.0,
  };
  info.id = static_cast<uint32_t>(index);
  info.name = kNames[index];
  info.defaultValue = kDefaults[index];
  return true;
}

void BuiltinChronoCut::setParameterValue(uint32_t id, double value) {
  d_chronocut_set_parameter(impl_->state, id, value);
}

double BuiltinChronoCut::getParameterValue(uint32_t id) const {
  return d_chronocut_get_parameter(impl_->state, id);
}

const std::string& BuiltinChronoCut::getName() const { return kChronoCutName; }
const std::string& BuiltinChronoCut::getPath() const { return kChronoCutPath; }
int BuiltinChronoCut::getPluginIndex() const { return 0; }
bool BuiltinChronoCut::isInstrument() const { return false; }

int BuiltinChronoCut::getActiveTimeSlot() const {
  return d_chronocut_get_active_time_slot(impl_->state);
}

int BuiltinChronoCut::getActiveVolSlot() const {
  return d_chronocut_get_active_vol_slot(impl_->state);
}

void BuiltinChronoCut::setTimeEnvelope(
    int slot, const std::vector<ChronoCutPoint>& points) {
  d_chronocut_set_time_envelope(impl_->state, slot,
                                points.empty() ? nullptr : points.data(),
                                static_cast<int>(points.size()));
}

void BuiltinChronoCut::setVolEnvelope(
    int slot, const std::vector<ChronoCutPoint>& points) {
  d_chronocut_set_vol_envelope(impl_->state, slot,
                               points.empty() ? nullptr : points.data(),
                               static_cast<int>(points.size()));
}

int BuiltinChronoCut::getProgramCount() const { return 6; }

std::string BuiltinChronoCut::getProgramName(int index) const {
  static const char* kPresetNames[6] = {
      "Half-Time Drop", "Trance Gate 1/8", "Tape Stop Break",
      "Reverse Swell",  "1/16 Stutter",    "Sidechain Pump",
  };
  if (index < 0 || index >= 6) return "";
  return kPresetNames[index];
}

int BuiltinChronoCut::getCurrentProgram() const {
  return impl_->current_program;
}

bool BuiltinChronoCut::setProgram(int index) {
  if (index < 0 || index >= 6) return false;
  static const double kPresets[6][kTotalParams] = {
      // 0: Half-Time Drop
      {1.0 / 11.0, 0.0, 1.0, 0.0, 1.0, 0.25, 1.0, 1.0},
      // 1: Trance Gate 1/8
      {0.0, 2.0 / 11.0, 0.0, 1.0, 0.0, 0.15, 1.0, 1.0},
      // 2: Tape Stop Break
      {4.0 / 11.0, 0.0, 1.0, 0.0, 0.0, 0.20, 1.0, 1.0},
      // 3: Reverse Swell
      {3.0 / 11.0, 5.0 / 11.0, 0.85, 0.65, 1.0, 0.30, 0.90, 1.0},
      // 4: 1/16 Stutter
      {7.0 / 11.0, 7.0 / 11.0, 0.80, 0.70, 0.0, 0.12, 0.90, 1.0},
      // 5: Sidechain Pump
      {0.0, 1.0 / 11.0, 0.0, 0.90, 0.0, 0.20, 1.0, 1.0},
  };
  impl_->current_program = index;
  for (int i = 0; i < kTotalParams; ++i) {
    setParameterValue(static_cast<uint32_t>(i), kPresets[index][i]);
  }
  return true;
}

}  // namespace hibiki
