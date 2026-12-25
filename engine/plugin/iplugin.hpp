#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace hibiki {

struct HostProcessContext {
  double sampleRate;
  double tempo;
  int32_t timeSigNumerator;
  int32_t timeSigDenominator;
  int64_t continuousTimeSamples;
  double projectTimeMusic;
};

enum class MidiEventKind : uint8_t {
  NOTE = 0,            // Note On / Note Off (uses pitch, velocity, isNoteOn)
  PITCH_BEND = 1,      // 14-bit MIDI Pitch Bend [-1.0 .. +1.0] (status 0xE0)
  CONTROL_CHANGE = 2,  // MIDI Control Change (ccNumber 0..127, ccValue [0..1])
};

struct MidiNoteEvent {
  int32_t sampleOffset = 0;
  uint8_t channel = 0;
  uint8_t pitch = 0;
  float velocity = 0.0f;  // 0.0 - 1.0
  bool isNoteOn = false;
  float pan = 0.0f;  // [-1.0 .. 1.0], 0.0 = center
  MidiEventKind kind = MidiEventKind::NOTE;
  float pitchBend = 0.0f;  // Normalized [-1.0 .. +1.0] (typically +-12 semis)
  uint8_t ccNumber = 0;    // MIDI CC # (1 = Mod Wheel, 64 = Sustain, etc.)
  float ccValue = 0.0f;    // Normalized [0.0 .. 1.0]
  bool isSlide = false;    // Per-note glide / slide flag
};

// Sample-accurate parameter automation event (matches D
// `ParamAutomationEvent`).
struct ParamAutomationEvent {
  int32_t sample_offset = 0;  // [0 .. num_samples - 1]
  uint32_t param_id = 0;
  float target_value = 0.0f;  // Normalized [0.0, 1.0]
};

struct VstParamInfo {
  uint32_t id;
  std::string name;
  double defaultValue;
};

struct PluginDescription {
  int index;
  std::string name;
  std::string vendor;
  bool is_instrument = false;
};

// Abstract interface for audio plugins.
// Implemented by Vst3Plugin (in-process) and PluginProxy (out-of-process).
// Uses raw pointers for ABI compatibility across process boundaries.
class IPlugin {
 public:
  virtual ~IPlugin() = default;

  virtual bool load(const std::string& path, int plugin_index = 0,
                    double sample_rate = 44100.0) = 0;
  virtual void showEditor() = 0;
  virtual void stopEditor() = 0;
  virtual void process(float** inputs, float** outputs, int num_samples,
                       const HostProcessContext& context,
                       const std::vector<MidiNoteEvent>& events,
                       float** sidechain = nullptr) = 0;

  /// Queues sorted per-block sample-accurate parameter automation events to be
  /// consumed on the next `process()` call (e.g. VST3 `IParameterChanges` or
  /// built-in D `ParamRamp`/`ParamSmoother`). Default applies via
  /// `setParameterValue` (and `processWithSubBlockAutomation` splits blocks at
  /// event offsets automatically for any plugin that does not override this).
  virtual void queueParamEvents(
      const std::vector<ParamAutomationEvent>& events) {
    for (const auto& ev : events) {
      setParameterValue(ev.param_id, static_cast<double>(ev.target_value));
    }
  }

  /// Processes a stereo block while applying sorted `ParamAutomationEvent`s at
  /// sub-block boundaries (sample-accurate step/ramp delivery for any plugin).
  void processWithSubBlockAutomation(
      float** inputs, float** outputs, int num_samples,
      const HostProcessContext& context,
      const std::vector<MidiNoteEvent>& midi_events,
      const std::vector<ParamAutomationEvent>& param_events,
      float** sidechain = nullptr) {
    if (param_events.size() <= 1 || num_samples <= 1) {
      if (!param_events.empty()) queueParamEvents(param_events);
      process(inputs, outputs, num_samples, context, midi_events, sidechain);
      return;
    }
    int cur_sample = 0;
    size_t p_idx = 0;
    while (cur_sample < num_samples) {
      // Apply all parameter events at or before `cur_sample`.
      while (p_idx < param_events.size() &&
             param_events[p_idx].sample_offset <= cur_sample) {
        setParameterValue(
            param_events[p_idx].param_id,
            static_cast<double>(param_events[p_idx].target_value));
        p_idx++;
      }
      int next_sample = num_samples;
      if (p_idx < param_events.size()) {
        int next_off = param_events[p_idx].sample_offset;
        if (next_off > cur_sample && next_off < next_sample) {
          next_sample = next_off;
        }
      }
      int sub_len = next_sample - cur_sample;
      if (sub_len <= 0) break;

      float* sub_in[2] = {inputs ? (inputs[0] + cur_sample) : nullptr,
                          inputs ? (inputs[1] + cur_sample) : nullptr};
      float* sub_out[2] = {outputs[0] + cur_sample, outputs[1] + cur_sample};
      float* sub_sc[2] = {sidechain ? (sidechain[0] + cur_sample) : nullptr,
                          sidechain ? (sidechain[1] + cur_sample) : nullptr};
      std::vector<MidiNoteEvent> sub_midi;
      for (const auto& me : midi_events) {
        if (me.sampleOffset >= cur_sample && me.sampleOffset < next_sample) {
          MidiNoteEvent copy = me;
          copy.sampleOffset -= cur_sample;
          sub_midi.push_back(copy);
        }
      }
      HostProcessContext sub_ctx = context;
      sub_ctx.continuousTimeSamples += cur_sample;
      if (context.sampleRate > 0.0 && context.tempo > 0.0) {
        sub_ctx.projectTimeMusic +=
            (static_cast<double>(cur_sample) / context.sampleRate) *
            (context.tempo / 60.0);
      }
      process(inputs ? sub_in : nullptr, sub_out, sub_len, sub_ctx, sub_midi,
              sidechain ? sub_sc : nullptr);
      cur_sample = next_sample;
    }
    // Apply any remaining trailing events (e.g. offset == num_samples - 1).
    while (p_idx < param_events.size()) {
      setParameterValue(param_events[p_idx].param_id,
                        static_cast<double>(param_events[p_idx].target_value));
      p_idx++;
    }
  }

  virtual int getParameterCount() const = 0;
  virtual bool getParameterInfo(int index, VstParamInfo& info) const = 0;
  virtual void setParameterValue(uint32_t id, double valueNormalized) = 0;
  virtual double getParameterValue(uint32_t id) const = 0;
  virtual const std::string& getName() const = 0;
  virtual const std::string& getPath() const = 0;
  virtual int getPluginIndex() const = 0;
  virtual bool isInstrument() const = 0;

  /// Returns processing latency in audio samples introduced by this plugin
  /// (e.g. lookahead limiters, FFT partition latency, or VST3 latency).
  virtual int getLatencySamples() const { return 0; }

  // Editor framebuffer capture (for remote GUI forwarding).
  // Returns raw BGRA pixel data in `rgba`, sets width/height.
  virtual bool captureEditorFrame(std::vector<uint8_t>& /*rgba*/, int& /*w*/,
                                  int& /*h*/) {
    return false;
  }
  // Forward mouse/keyboard input to the editor window.
  virtual void sendEditorInput(int /*type*/, int /*x*/, int /*y*/,
                               int /*button*/, int /*key_code*/,
                               int /*delta*/) {}

  // Get and set serialized binary state (for project save/load or preset
  // handling)
  virtual bool getState(std::vector<uint8_t>& /*state*/) const { return false; }
  virtual bool setState(const std::vector<uint8_t>& /*state*/) { return false; }

  // Factory / program preset API.
  virtual int getProgramCount() const { return 0; }
  virtual std::string getProgramName(int /*index*/) const { return ""; }
  virtual bool setProgram(int /*index*/) { return false; }
  virtual int getCurrentProgram() const { return 0; }
};

}  // namespace hibiki
