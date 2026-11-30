#pragma once

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

#include "engine/plugin/iplugin.hpp"

namespace hibiki {

struct ChronoCutDspState;

struct ChronoCutMidiEvent {
  int sample_offset;
  int pitch;
  float velocity;
  bool is_note_on;
};

struct ChronoCutPoint {
  float x;  // Normalized phase in [0, 1]
  float y;  // Time slot: offset in beats (>=0); Vol slot: gain in [0, 1]
};

ChronoCutDspState* d_chronocut_create(double sample_rate);
void d_chronocut_destroy(ChronoCutDspState* state);
void d_chronocut_reset(ChronoCutDspState* state);
void d_chronocut_set_parameter(ChronoCutDspState* state, uint32_t id,
                               double value);
double d_chronocut_get_parameter(const ChronoCutDspState* state, uint32_t id);
int d_chronocut_get_active_time_slot(const ChronoCutDspState* state);
int d_chronocut_get_active_vol_slot(const ChronoCutDspState* state);
void d_chronocut_set_time_envelope(ChronoCutDspState* state, int slot,
                                   const ChronoCutPoint* pts, int count);
void d_chronocut_set_vol_envelope(ChronoCutDspState* state, int slot,
                                  const ChronoCutPoint* pts, int count);
void d_chronocut_process(ChronoCutDspState* state, const float* in_l,
                         const float* in_r, float* out_l, float* out_r,
                         int num_samples, double sample_rate, double tempo,
                         double project_time_music,
                         const ChronoCutMidiEvent* events, int num_events);

// Tempo-synced 2-bar circular buffer Time & Volume Glitch effect ("ChronoCut",
// builtin://chronocut) with editable breakpoint envelopes and 12-slot instant
// preset switching via MIDI notes.
class BuiltinChronoCut : public IPlugin {
 public:
  static constexpr const char* kPath = "builtin://chronocut";
  static constexpr const char* kName = "ChronoCut";
  static constexpr int kNumSlots = 12;

  enum ParamId {
    PARAM_TIME_SLOT = 0,
    PARAM_VOL_SLOT = 1,
    PARAM_TIME_MIX = 2,
    PARAM_VOL_MIX = 3,
    PARAM_CYCLE_BARS = 4,
    PARAM_SMOOTH_MS = 5,
    PARAM_DRY_WET = 6,
    PARAM_ENABLE = 7,
    kTotalParams = 8,
  };

  enum TimePreset {
    TIME_BYPASS = 0,
    TIME_HALF_TIME = 1,
    TIME_STUTTER_HALF = 2,
    TIME_REVERSE = 3,
    TIME_TAPE_STOP = 4,
    TIME_SCRATCH = 5,
    TIME_QUARTER_TIME = 6,
    TIME_STUTTER_QUARTER = 7,
    TIME_GLITCH_ROLL = 8,
    TIME_REVERSE_HALF = 9,
    TIME_TAPE_STOP_FAST = 10,
    TIME_DOUBLE_SPEED = 11,
  };

  enum VolPreset {
    VOL_FLAT = 0,
    VOL_SIDECHAIN_PUMP = 1,
    VOL_TRANCE_GATE_8 = 2,
    VOL_TRANCE_GATE_16 = 3,
    VOL_TRANCE_SYNCOPATED = 4,
    VOL_HALF_SWELL = 5,
    VOL_STUTTER_8 = 6,
    VOL_STUTTER_16 = 7,
    VOL_OFFBEAT_DUCK = 8,
    VOL_TRIPLET_GATE = 9,
    VOL_BAR_FADEOUT = 10,
    VOL_MUTE = 11,
  };

  BuiltinChronoCut();
  ~BuiltinChronoCut() override;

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

  int getProgramCount() const override;
  std::string getProgramName(int index) const override;
  bool setProgram(int index) override;
  int getCurrentProgram() const override;

  int getActiveTimeSlot() const;
  int getActiveVolSlot() const;
  void setTimeEnvelope(int slot, const std::vector<ChronoCutPoint>& points);
  void setVolEnvelope(int slot, const std::vector<ChronoCutPoint>& points);

  static double slotToNorm(int slot) {
    return static_cast<double>(slot) / static_cast<double>(kNumSlots - 1);
  }

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

}  // namespace hibiki
