#pragma once

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

#include "engine/plugin/iplugin.hpp"

namespace hibiki {

struct DriftShiftDspState;

struct DriftShiftMidiEvent {
  int sample_offset;
  int pitch;
  float velocity;
  bool is_note_on;
};

DriftShiftDspState* d_driftshift_create(double sample_rate);
void d_driftshift_destroy(DriftShiftDspState* state);
void d_driftshift_reset(DriftShiftDspState* state);
void d_driftshift_set_parameter(DriftShiftDspState* state, uint32_t id,
                                double value);
double d_driftshift_get_parameter(const DriftShiftDspState* state, uint32_t id);
int d_driftshift_get_latency_samples(const DriftShiftDspState* state);
void d_driftshift_process(DriftShiftDspState* state, const float* in_l,
                          const float* in_r, float* out_l, float* out_r,
                          int num_samples, double sample_rate,
                          const DriftShiftMidiEvent* events, int num_events);

// Real-Time Pitch, Formant & Frequency Shifter ("DriftShift",
// builtin://driftshift) with 3 modes:
//   - Pitch: +/-24 st + cents phase-vocoder pitch shift with formant
//   preservation
//   - Freq:  Hilbert-transform single-sideband frequency shift in Hz
//   - Ring:  Ring modulation with internal or MIDI-tracked oscillator
class BuiltinDriftShift : public IPlugin {
 public:
  static constexpr const char* kPath = "builtin://driftshift";
  static constexpr const char* kName = "DriftShift";

  enum ParamId {
    PARAM_MODE = 0,
    PARAM_SEMITONES = 1,
    PARAM_FINE_CENTS = 2,
    PARAM_FORMANT = 3,
    PARAM_FREQ_HZ = 4,
    PARAM_MIDI_TRACK = 5,
    PARAM_FEEDBACK = 6,
    PARAM_MIX = 7,
    PARAM_ENABLE = 8,
    kTotalParams = 9,
  };

  enum ShiftMode {
    MODE_PITCH = 0,
    MODE_FREQ = 1,
    MODE_RING = 2,
  };

  BuiltinDriftShift();
  ~BuiltinDriftShift() override;

  bool load(const std::string& path, int plugin_index = 0,
            double sample_rate = 44100.0) override;
  void showEditor() override {}
  void stopEditor() override {}
  void process(float** inputs, float** outputs, int num_samples,
               const HostProcessContext& context,
               const std::vector<MidiNoteEvent>& events,
               float** sidechain = nullptr) override;
  int getParameterCount() const override;
  bool getParameterInfo(int index, VstParamInfo& info) const override;
  void setParameterValue(uint32_t id, double value) override;
  double getParameterValue(uint32_t id) const override;
  const std::string& getName() const override;
  const std::string& getPath() const override;
  int getPluginIndex() const override;
  bool isInstrument() const override;
  int getLatencySamples() const override;

  static double modeToNorm(ShiftMode m) { return static_cast<double>(m) / 2.0; }
  static double semitonesToNorm(double st) { return (st + 24.0) / 48.0; }
  static double freqShiftHzToNorm(double hz) { return (hz + 1000.0) / 2000.0; }
  static double ringHzToNorm(double hz) { return hz / 2000.0; }

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

}  // namespace hibiki
