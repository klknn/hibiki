#include "engine/effects/builtin_driftshift.hpp"

namespace hibiki {

static const std::string kDriftShiftName = BuiltinDriftShift::kName;
static const std::string kDriftShiftPath = BuiltinDriftShift::kPath;

struct BuiltinDriftShift::Impl {
  DriftShiftDspState* state = nullptr;
  double sample_rate = 44100.0;

  explicit Impl(double sr = 44100.0)
      : state(d_driftshift_create(sr)), sample_rate(sr) {}
  ~Impl() { d_driftshift_destroy(state); }
};

BuiltinDriftShift::BuiltinDriftShift() : impl_(std::make_unique<Impl>()) {}
BuiltinDriftShift::~BuiltinDriftShift() = default;

bool BuiltinDriftShift::load(const std::string& /*path*/, int /*plugin_index*/,
                             double sample_rate) {
  impl_->sample_rate = sample_rate > 0.0 ? sample_rate : 44100.0;
  d_driftshift_reset(impl_->state);
  return true;
}

void BuiltinDriftShift::process(float** inputs, float** outputs,
                                int num_samples,
                                const HostProcessContext& context,
                                const std::vector<MidiNoteEvent>& events,
                                float** /*sidechain*/) {
  const float* in_l = (inputs && inputs[0]) ? inputs[0] : nullptr;
  const float* in_r = (inputs && inputs[1]) ? inputs[1] : nullptr;
  double sr =
      context.sampleRate > 0.0 ? context.sampleRate : impl_->sample_rate;

  std::vector<DriftShiftMidiEvent> d_events;
  d_events.reserve(events.size());
  for (const auto& ev : events) {
    DriftShiftMidiEvent dev;
    dev.sample_offset = ev.sampleOffset;
    dev.pitch = ev.pitch;
    dev.velocity = ev.velocity;
    dev.is_note_on = ev.isNoteOn;
    d_events.push_back(dev);
  }

  d_driftshift_process(impl_->state, in_l, in_r, outputs[0], outputs[1],
                       num_samples, sr,
                       d_events.empty() ? nullptr : d_events.data(),
                       static_cast<int>(d_events.size()));
}

int BuiltinDriftShift::getParameterCount() const { return kTotalParams; }

bool BuiltinDriftShift::getParameterInfo(int index, VstParamInfo& info) const {
  if (index < 0 || index >= kTotalParams) return false;
  static const char* kNames[kTotalParams] = {
      "Mode",     "Semitones", "Fine Cents", "Formant", "Freq Hz",
      "MIDI Trk", "Feedback",  "Mix",        "Enable",
  };
  static const double kDefaults[kTotalParams] = {
      0.0, 0.5, 0.5, 0.0, 0.5, 0.0, 0.0, 1.0, 1.0,
  };
  info.id = static_cast<uint32_t>(index);
  info.name = kNames[index];
  info.defaultValue = kDefaults[index];
  return true;
}

void BuiltinDriftShift::setParameterValue(uint32_t id, double value) {
  d_driftshift_set_parameter(impl_->state, id, value);
}

double BuiltinDriftShift::getParameterValue(uint32_t id) const {
  return d_driftshift_get_parameter(impl_->state, id);
}

const std::string& BuiltinDriftShift::getName() const {
  return kDriftShiftName;
}
const std::string& BuiltinDriftShift::getPath() const {
  return kDriftShiftPath;
}
int BuiltinDriftShift::getPluginIndex() const { return 0; }
bool BuiltinDriftShift::isInstrument() const { return false; }

int BuiltinDriftShift::getLatencySamples() const {
  return d_driftshift_get_latency_samples(impl_->state);
}

}  // namespace hibiki
