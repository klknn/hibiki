#pragma once

#include <algorithm>
#include <array>
#include <cstdint>
#include <string>
#include <vector>

extern "C" {

// POD mirror of `engine.core.modulator.ModulationDestD` (for FFI / AudioGraph).
struct ModulationDestD {
  int32_t track_index = -1;
  uint64_t track_id = 0;
  int32_t plugin_index = -1;
  uint64_t plugin_id = 0;
  uint32_t param_id = 0;
  float depth = 0.0f;
  bool bipolar = true;
};

// POD mirror of `engine.core.modulator.GlobalModifierD`.
struct GlobalModifierD {
  static constexpr int kMaxDestinations = 16;
  static constexpr int kMaxSteps = 32;

  uint64_t modifier_id = 0;
  int32_t type =
      0;  // 0=LFO, 1=ENVELOPE_FOLLOWER, 2=STEP_MODULATOR, 3=RANDOM_SMOOTH
  bool enabled = true;

  int32_t lfo_shape = 0;
  float rate_hz = 1.0f;
  bool sync_to_tempo = false;
  float phase_offset = 0.0f;

  int32_t source_track_index = -1;
  uint64_t source_track_id = 0;
  float attack_ms = 5.0f;
  float release_ms = 120.0f;
  float env_gain = 1.0f;
  bool env_use_rms = true;

  int32_t num_steps = 16;
  float step_values[kMaxSteps] = {0.0f};
  float step_smooth = 0.0f;

  float macro_value = 0.0f;

  int32_t num_destinations = 0;
  ModulationDestD destinations[kMaxDestinations];

  double phase = 0.0;
  float current_value = 0.0f;
  float env_state = 0.0f;
  float step_smoothed_val = 0.0f;
  float rand_prev = 0.0f;
  float rand_next = 0.0f;
  bool rand_initialized = false;
  uint32_t rng_state = 1337;
};

float d_modulator_tick(int waveform, float rate_hz, float depth,
                       float phase_offset, bool assigned, bool sync_to_tempo,
                       int num_samples, double sample_rate, double tempo,
                       double* io_phase, float* io_last_random,
                       float* io_next_random, bool* io_random_initialized,
                       uint32_t* io_rng_state);

float d_global_modifier_tick_control(GlobalModifierD* mod, int num_samples,
                                     double sample_rate, double tempo);

float d_global_modifier_process_envelope(GlobalModifierD* mod, const float* inL,
                                         const float* inR, int num_samples,
                                         double sample_rate);

float d_global_modifier_compute_offset(const GlobalModifierD* mod, float depth,
                                       bool bipolar);

}  // extern "C"

namespace hibiki {

// Per-slot LFO modulator for plugin parameters (delegates to @nogc D engine).
struct Modulator {
  static constexpr int kMaxSlots = 3;

  enum class Waveform {
    SINE = 0,
    SAW = 1,
    SQUARE = 2,
    RANDOM = 3,
    TRIANGLE = 4,
    RANDOM_SMOOTH = 5
  };

  Waveform waveform = Waveform::SINE;
  float rate_hz = 1.0f;        // LFO frequency (Hz, or beat-relative if synced)
  float depth = 0.0f;          // -1.0 to 1.0 modulation scale
  float phase_offset = 0.0f;   // [0.0, 1.0)
  int plugin_idx = -1;         // target plugin index on the track
  uint32_t param_id = 0;       // target parameter ID
  bool assigned = false;       // true if this slot targets a param
  bool sync_to_tempo = false;  // if true, rate is in beat divisions
  std::string param_name;      // human-readable param name (for UI)

  // Runtime state (audio thread only)
  double phase = 0.0;
  float last_random = 0.0f;
  float next_random = 0.0f;
  bool random_initialized = false;
  uint32_t rng_state = 42;

  // Advance phase by one block and return the modulation offset
  // (-depth..+depth)
  float tick(int num_samples, double sample_rate, double tempo) {
    return d_modulator_tick(static_cast<int>(waveform), rate_hz, depth,
                            phase_offset, assigned, sync_to_tempo, num_samples,
                            sample_rate, tempo, &phase, &last_random,
                            &next_random, &random_initialized, &rng_state);
  }

  void reset() {
    phase = 0.0;
    last_random = 0.0f;
    next_random = 0.0f;
    random_initialized = false;
    rng_state = 42;
  }
};

// Per-plugin modulation storage (up to kMaxSlots modulators)
struct PluginModulation {
  Modulator slots[Modulator::kMaxSlots];
};

// Cross-track modulation destination (C++ document model).
struct ModulationDestination {
  int track_index = -1;
  uint64_t track_id = 0;
  int plugin_index = -1;
  uint64_t plugin_id = 0;
  uint32_t param_id = 0;
  float depth = 0.0f;
  bool bipolar = true;
  std::string param_name;
};

// DAW-wide pluggable modulation node (LFO, EnvelopeFollower, StepModulator,
// RandomSmooth) with multi-destination cross-track routing.
struct GlobalModulator {
  enum class Type {
    LFO = 0,
    ENVELOPE_FOLLOWER = 1,
    STEP_MODULATOR = 2,
    RANDOM_SMOOTH = 3,
    MACRO = 4
  };

  enum class LfoShape {
    SINE = 0,
    SAW = 1,
    SQUARE = 2,
    TRIANGLE = 3,
    RANDOM_STEP = 4,
    RANDOM_SMOOTH = 5
  };

  uint64_t modifier_id = 0;
  std::string name;
  Type type = Type::LFO;
  bool enabled = true;

  // LFO / Step / RandomSmooth settings
  LfoShape lfo_shape = LfoShape::SINE;
  float rate_hz = 1.0f;
  bool sync_to_tempo = false;
  float phase_offset = 0.0f;

  // EnvelopeFollower settings
  int source_track_index = -1;
  uint64_t source_track_id = 0;
  float attack_ms = 5.0f;
  float release_ms = 120.0f;
  float env_gain = 1.0f;
  bool env_use_rms = true;

  // StepModulator settings (up to 32 steps)
  int num_steps = 16;
  std::vector<float> step_values = std::vector<float>(16, 0.5f);
  float step_smooth = 0.0f;

  // Macro knob value [0.0, 1.0] when type == Type::MACRO
  float macro_value = 0.0f;

  // Multi-destination cross-track routings
  std::vector<ModulationDestination> destinations;

  // Real-time D DSP engine state
  GlobalModifierD rt_state;

  void syncConfigToRt() {
    rt_state.modifier_id = modifier_id;
    rt_state.type = static_cast<int32_t>(type);
    rt_state.enabled = enabled;
    rt_state.lfo_shape = static_cast<int32_t>(lfo_shape);
    rt_state.rate_hz = rate_hz;
    rt_state.sync_to_tempo = sync_to_tempo;
    rt_state.phase_offset = phase_offset;
    rt_state.source_track_index = source_track_index;
    rt_state.source_track_id = source_track_id;
    rt_state.attack_ms = attack_ms;
    rt_state.release_ms = release_ms;
    rt_state.env_gain = env_gain;
    rt_state.env_use_rms = env_use_rms;
    rt_state.num_steps = std::clamp(num_steps, 1, GlobalModifierD::kMaxSteps);
    rt_state.step_smooth = step_smooth;
    rt_state.macro_value = std::clamp(macro_value, 0.0f, 1.0f);
    for (int i = 0; i < GlobalModifierD::kMaxSteps; ++i) {
      rt_state.step_values[i] =
          (i < static_cast<int>(step_values.size())) ? step_values[i] : 0.0f;
    }
    rt_state.num_destinations = std::min(static_cast<int>(destinations.size()),
                                         GlobalModifierD::kMaxDestinations);
    for (int i = 0; i < rt_state.num_destinations; ++i) {
      const auto& d = destinations[i];
      rt_state.destinations[i].track_index = d.track_index;
      rt_state.destinations[i].track_id = d.track_id;
      rt_state.destinations[i].plugin_index = d.plugin_index;
      rt_state.destinations[i].plugin_id = d.plugin_id;
      rt_state.destinations[i].param_id = d.param_id;
      rt_state.destinations[i].depth = d.depth;
      rt_state.destinations[i].bipolar = d.bipolar;
    }
  }

  float tickControl(int num_samples, double sample_rate, double tempo) {
    syncConfigToRt();
    return d_global_modifier_tick_control(&rt_state, num_samples, sample_rate,
                                          tempo);
  }

  float processEnvelopeBlock(const float* inL, const float* inR,
                             int num_samples, double sample_rate) {
    syncConfigToRt();
    return d_global_modifier_process_envelope(&rt_state, inL, inR, num_samples,
                                              sample_rate);
  }

  float computeOffset(float depth, bool bipolar) const {
    return d_global_modifier_compute_offset(&rt_state, depth, bipolar);
  }

  void reset() {
    rt_state.phase = 0.0;
    rt_state.current_value = 0.0f;
    rt_state.env_state = 0.0f;
    rt_state.step_smoothed_val = 0.0f;
    rt_state.rand_prev = 0.0f;
    rt_state.rand_next = 0.0f;
    rt_state.rand_initialized = false;
    rt_state.rng_state = 1337;
  }
};

}  // namespace hibiki
