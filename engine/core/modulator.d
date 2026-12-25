module engine.core.modulator;

import core.stdc.math : cos, exp, fabs, floor, sin, sqrt;
import engine.core.math : clampVal, pi;

/// Deterministic Xorshift32 PRNG step returning a value in [-1.0, 1.0].
float nextXorshiftBipolar(ref uint rng_state) @nogc nothrow pure @safe {
  uint x = rng_state != 0 ? rng_state : 42u;
  x ^= x << 13;
  x ^= x >> 17;
  x ^= x << 5;
  rng_state = x;
  return (cast(float)(x & 0xFFFF) / 32767.5f) - 1.0f;
}

/// Real-time @nogc (-betterC) LFO modulator for plugin parameters.
struct ModulatorD {
  enum int kMaxSlots = 3;

  enum Waveform : int {
    SINE = 0,
    SAW = 1,
    SQUARE = 2,
    RANDOM = 3,
    TRIANGLE = 4,
    RANDOM_SMOOTH = 5,
  }

  Waveform waveform = Waveform.SINE;
  float rate_hz = 1.0f;
  float depth = 0.0f;
  float phase_offset = 0.0f;
  int plugin_idx = -1;
  uint param_id = 0;
  bool assigned = false;
  bool sync_to_tempo = false;

  double phase = 0.0;
  float last_random = 0.0f;
  float next_random = 0.0f;
  bool random_initialized = false;
  uint rng_state = 42;

  float tick(int num_samples, double sample_rate, double tempo) @nogc nothrow {
    if (!assigned || depth == 0.0f || sample_rate <= 0.0 || num_samples <= 0) {
      return 0.0f;
    }
    double freq = rate_hz;
    if (sync_to_tempo) {
      if (tempo <= 0.0 || rate_hz <= 0.0f) {
        return 0.0f;
      }
      // rate_hz represents bar divisions: 1.0 = 1 bar (4 beats), 0.25 = 1 beat
      freq = (tempo / 60.0) / (cast(double)rate_hz * 4.0);
    } else if (freq <= 0.0) {
      return 0.0f;
    }

    if (!random_initialized) {
      last_random = nextXorshiftBipolar(rng_state);
      next_random = nextXorshiftBipolar(rng_state);
      random_initialized = true;
    }

    const double phase_inc = freq * cast(double)num_samples / sample_rate;
    const double raw_phase = phase + phase_inc;
    const int wraps = cast(int)floor(raw_phase);
    phase = raw_phase - cast(double)wraps;
    if (phase < 0.0) {
      phase += 1.0;
    }

    if (wraps > 0) {
      // Advance PRNG once per wrapped cycle (capped to avoid pathological loops)
      const int steps = wraps > 16 ? 16 : wraps;
      foreach (_; 0 .. steps) {
        last_random = next_random;
        next_random = nextXorshiftBipolar(rng_state);
      }
    }

    double p = phase + cast(double)phase_offset;
    p -= floor(p);
    if (p < 0.0) {
      p += 1.0;
    }

    float val = 0.0f;
    final switch (waveform) {
    case Waveform.SINE:
      val = cast(float)sin(p * 2.0 * pi);
      break;
    case Waveform.SAW:
      val = cast(float)(2.0 * p - 1.0);
      break;
    case Waveform.SQUARE:
      val = (p < 0.5) ? 1.0f : -1.0f;
      break;
    case Waveform.RANDOM:
      val = last_random;
      break;
    case Waveform.TRIANGLE:
      if (p < 0.25) {
        val = cast(float)(4.0 * p);
      } else if (p < 0.75) {
        val = cast(float)(2.0 - 4.0 * p);
      } else {
        val = cast(float)(4.0 * p - 4.0);
      }
      break;
    case Waveform.RANDOM_SMOOTH: {
        // Cosine interpolation between last_random and next_random
        const float mu = cast(float)(0.5 * (1.0 - cos(p * pi)));
        val = last_random + (next_random - last_random) * mu;
        break;
      }
    }
    return val * depth;
  }

  void reset() @nogc nothrow pure @safe {
    phase = 0.0;
    last_random = 0.0f;
    next_random = 0.0f;
    random_initialized = false;
    rng_state = 42;
  }
}

/// DAW-wide modulation source type (matches `hibiki.pb.core.ModulatorType`).
enum ModulatorSourceType : int {
  LFO = 0,
  ENVELOPE_FOLLOWER = 1,
  STEP_MODULATOR = 2,
  RANDOM_SMOOTH = 3,
  MACRO = 4,
}

/// LFO waveform shape (matches `hibiki.pb.core.LfoShape`).
enum LfoShapeD : int {
  SINE = 0,
  SAW = 1,
  SQUARE = 2,
  TRIANGLE = 3,
  RANDOM_STEP = 4,
  RANDOM_SMOOTH = 5,
}

/// Cross-track modulation routing destination.
struct ModulationDestD {
  int track_index = -1;
  ulong track_id = 0;
  int plugin_index = -1;
  ulong plugin_id = 0;
  uint param_id = 0;
  float depth = 0.0f; // [-1.0, 1.0]
  bool bipolar = true; // true: [-1, 1] * depth, false: [0, 1] * depth
}

/// Pluggable `@nogc` `-betterC` DAW-wide modifier node supporting:
/// - `LFO`: tempo-synced or free Hz, phase offset, smooth/step shapes
/// - `EnvelopeFollower`: RMS or peak follower on any track/sidechain bus with attack/release
/// - `StepModulator`: 16/32-step trance gate / rhythmic filter sequencer
/// - `RandomSmooth`: per-beat or free-rate smoothed S&H
///
/// Targets up to `kMaxDestinations` cross-track `(track, plugin, param, depth, bipolar)` sinks.
struct GlobalModifierD {
  enum int kMaxDestinations = 16;
  enum int kMaxSteps = 32;

  ulong modifier_id = 0;
  ModulatorSourceType type = ModulatorSourceType.LFO;
  bool enabled = true;

  // LFO / Step / RandomSmooth configuration
  LfoShapeD lfo_shape = LfoShapeD.SINE;
  float rate_hz = 1.0f; // Free Hz, or beat divisions if sync_to_tempo (1.0 = 1 beat for Step/Random, 1 bar for LFO)
  bool sync_to_tempo = false;
  float phase_offset = 0.0f; // [0, 1)

  // EnvelopeFollower configuration
  int source_track_index = -1;
  ulong source_track_id = 0;
  float attack_ms = 5.0f;
  float release_ms = 120.0f;
  float env_gain = 1.0f;
  bool env_use_rms = true;

  // StepModulator configuration (up to 32 steps, values in [0, 1])
  int num_steps = 16;
  float[kMaxSteps] step_values = 0.0f;
  float step_smooth = 0.0f; // [0, 1] glide between steps

  // Macro knob value [0, 1] when type == MACRO
  float macro_value = 0.0f;

  // Multi-destination cross-track routing table
  int num_destinations = 0;
  ModulationDestD[kMaxDestinations] destinations;

  // Real-time internal state
  double phase = 0.0;
  float current_value = 0.0f; // Bipolar [-1, 1] for LFO/RandomSmooth; Unipolar [0, 1] for Env/Step
  float env_state = 0.0f;
  float step_smoothed_val = 0.0f;
  float rand_prev = 0.0f;
  float rand_next = 0.0f;
  bool rand_initialized = false;
  uint rng_state = 1337;

  void reset() @nogc nothrow pure @safe {
    phase = 0.0;
    current_value = 0.0f;
    env_state = 0.0f;
    step_smoothed_val = 0.0f;
    rand_prev = 0.0f;
    rand_next = 0.0f;
    rand_initialized = false;
    rng_state = 1337;
  }

  bool addDestination(int track_index, ulong track_id, int plugin_index,
      ulong plugin_id, uint param_id, float depth, bool bipolar) @nogc nothrow pure @safe {
    if (num_destinations >= kMaxDestinations) {
      return false;
    }
    ModulationDestD d;
    d.track_index = track_index;
    d.track_id = track_id;
    d.plugin_index = plugin_index;
    d.plugin_id = plugin_id;
    d.param_id = param_id;
    d.depth = clampVal(depth, -1.0f, 1.0f);
    d.bipolar = bipolar;
    destinations[num_destinations++] = d;
    return true;
  }

  /// Advances time-based modulation sources (`LFO`, `STEP_MODULATOR`, `RANDOM_SMOOTH`)
  /// by `num_samples` and updates `current_value`.
  float tickControl(int num_samples, double sample_rate, double tempo) @nogc nothrow {
    if (!enabled || num_samples <= 0 || sample_rate <= 0.0) {
      current_value = 0.0f;
      return 0.0f;
    }
    if (type == ModulatorSourceType.ENVELOPE_FOLLOWER) {
      // Envelope follower is driven by `processEnvelopeBlock`
      return current_value;
    }
    if (type == ModulatorSourceType.MACRO) {
      current_value = clampVal(macro_value, 0.0f, 1.0f);
      return current_value;
    }

    double freq = cast(double)rate_hz;
    if (sync_to_tempo) {
      if (tempo <= 0.0 || rate_hz <= 0.0f) {
        return current_value;
      }
      if (type == ModulatorSourceType.LFO) {
        // 1.0 = 1 bar (4 beats)
        freq = (tempo / 60.0) / (cast(double)rate_hz * 4.0);
      } else {
        // StepModulator / RandomSmooth: rate_hz = beats per cycle/step (e.g. 0.25 = 16th note, 1.0 = per beat)
        freq = (tempo / 60.0) / cast(double)rate_hz;
      }
    } else if (freq <= 0.0) {
      return current_value;
    }

    if (!rand_initialized) {
      rand_prev = nextXorshiftBipolar(rng_state);
      rand_next = nextXorshiftBipolar(rng_state);
      rand_initialized = true;
    }

    const double phase_inc = freq * cast(double)num_samples / sample_rate;
    const double raw_phase = phase + phase_inc;
    const int wraps = cast(int)floor(raw_phase);
    phase = raw_phase - cast(double)wraps;
    if (phase < 0.0) {
      phase += 1.0;
    }

    if (wraps > 0) {
      const int steps = wraps > 32 ? 32 : wraps;
      foreach (_; 0 .. steps) {
        rand_prev = rand_next;
        rand_next = nextXorshiftBipolar(rng_state);
      }
    }

    double p = phase + cast(double)phase_offset;
    p -= floor(p);
    if (p < 0.0) {
      p += 1.0;
    }

    final switch (type) {
    case ModulatorSourceType.LFO: {
        float val = 0.0f;
        final switch (lfo_shape) {
        case LfoShapeD.SINE:
          val = cast(float)sin(p * 2.0 * pi);
          break;
        case LfoShapeD.SAW:
          val = cast(float)(2.0 * p - 1.0);
          break;
        case LfoShapeD.SQUARE:
          val = (p < 0.5) ? 1.0f : -1.0f;
          break;
        case LfoShapeD.TRIANGLE:
          if (p < 0.25) {
            val = cast(float)(4.0 * p);
          } else if (p < 0.75) {
            val = cast(float)(2.0 - 4.0 * p);
          } else {
            val = cast(float)(4.0 * p - 4.0);
          }
          break;
        case LfoShapeD.RANDOM_STEP:
          val = rand_prev;
          break;
        case LfoShapeD.RANDOM_SMOOTH: {
            const float mu = cast(float)(0.5 * (1.0 - cos(p * pi)));
            val = rand_prev + (rand_next - rand_prev) * mu;
            break;
          }
        }
        current_value = val;
        return current_value;
      }

    case ModulatorSourceType.STEP_MODULATOR: {
        int n = num_steps;
        if (n < 1)
          n = 1;
        if (n > kMaxSteps)
          n = kMaxSteps;
        int idx = cast(int)floor(p * cast(double)n);
        if (idx < 0)
          idx = 0;
        if (idx >= n)
          idx = n - 1;
        const float target = clampVal(step_values[idx], 0.0f, 1.0f);
        const float sm = clampVal(step_smooth, 0.0f, 0.999f);
        if (sm <= 1e-4f) {
          step_smoothed_val = target;
        } else {
          const float alpha = 1.0f - sm;
          step_smoothed_val += alpha * (target - step_smoothed_val);
        }
        current_value = step_smoothed_val;
        return current_value;
      }

    case ModulatorSourceType.RANDOM_SMOOTH: {
        // Cosine-smoothed S&H in [-1.0, 1.0]
        const float mu = cast(float)(0.5 * (1.0 - cos(p * pi)));
        current_value = rand_prev + (rand_next - rand_prev) * mu;
        return current_value;
      }

    case ModulatorSourceType.ENVELOPE_FOLLOWER:
      return current_value;

    case ModulatorSourceType.MACRO:
      current_value = clampVal(macro_value, 0.0f, 1.0f);
      return current_value;
    }
  }

  /// Processes a stereo audio block through the `EnvelopeFollower` and returns
  /// the resulting envelope value in `[0.0, 1.0]`.
  float processEnvelopeBlock(const(float)* inL, const(float)* inR,
      int num_samples, double sample_rate) @nogc nothrow @trusted {
    if (!enabled || type != ModulatorSourceType.ENVELOPE_FOLLOWER ||
        num_samples <= 0 || sample_rate <= 0.0) {
      return current_value;
    }

    const double atkSec = (attack_ms > 0.05f ? cast(double)attack_ms : 0.05) * 0.001;
    const double relSec = (release_ms > 0.05f ? cast(double)release_ms : 0.05) * 0.001;
    // In RMS mode we filter squared power (`envSq`) and take `sqrt(envSq)`.
    // Halving the power time constants ensures the resulting amplitude envelope
    // `sqrt(envSq)` has the exact requested `attack_ms` / `release_ms` decay.
    const double effAtkSec = env_use_rms ? (atkSec * 0.5) : atkSec;
    const double effRelSec = env_use_rms ? (relSec * 0.5) : relSec;
    const float atkCoeff = cast(float)(1.0 - exp(-1.0 / (effAtkSec * sample_rate)));
    const float relCoeff = cast(float)(1.0 - exp(-1.0 / (effRelSec * sample_rate)));
    const float gain = env_gain > 0.0f ? env_gain : 1.0f;

    float env = env_state;
    if (env_use_rms) {
      // Sample-by-sample RMS-squared follower (or instant power with attack/release)
      // then sqrt for smooth RMS envelope
      float envSq = env * env;
      foreach (i; 0 .. num_samples) {
        const float l = inL !is null ? inL[i] : 0.0f;
        const float r = inR !is null ? inR[i] : l;
        const float power = 0.5f * (l * l + r * r) * (gain * gain);
        const float coeff = (power > envSq) ? atkCoeff : relCoeff;
        envSq += coeff * (power - envSq);
      }
      env = envSq > 0.0f ? cast(float)sqrt(cast(double)envSq) : 0.0f;
    } else {
      foreach (i; 0 .. num_samples) {
        const float l = inL !is null ? cast(float)fabs(cast(double)inL[i]) : 0.0f;
        const float r = inR !is null ? cast(float)fabs(cast(double)inR[i]) : l;
        const float pk = (l > r ? l : r) * gain;
        const float coeff = (pk > env) ? atkCoeff : relCoeff;
        env += coeff * (pk - env);
      }
    }

    env_state = clampVal(env, 0.0f, 1.0f);
    current_value = env_state;
    return current_value;
  }

  /// Computes the modulated parameter value `[0.0, 1.0]` for destination `destIdx`
  /// relative to an unmodulated `baseValue`.
  float computeModulatedValue(float baseValue, int destIdx) const @nogc nothrow pure @safe {
    if (!enabled || destIdx < 0 || destIdx >= num_destinations) {
      return clampVal(baseValue, 0.0f, 1.0f);
    }
    const auto d = destinations[destIdx];
    const float offset = computeOffset(d.depth, d.bipolar);
    return clampVal(baseValue + offset, 0.0f, 1.0f);
  }

  /// Computes the signed modulation offset for a given `(depth, bipolar)` routing.
  float computeOffset(float depth, bool bipolar) const @nogc nothrow pure @safe {
    if (!enabled || depth == 0.0f) {
      return 0.0f;
    }
    const bool isUnipolarSource = (
        type == ModulatorSourceType.ENVELOPE_FOLLOWER ||
        type == ModulatorSourceType.STEP_MODULATOR ||
        type == ModulatorSourceType.MACRO);
    float norm = current_value;
    if (isUnipolarSource) {
      // Source is [0, 1]
      if (bipolar) {
        norm = norm * 2.0f - 1.0f; // [-1, 1]
      }
    } else {
      // Source is [-1, 1]
      if (!bipolar) {
        norm = 0.5f * (norm + 1.0f); // [0, 1]
      }
    }
    return norm * depth;
  }
}

// ─── C / C++ FFI Exports (`@nogc`, `-betterC`) ──────────────────────────────

extern (C) {
  /// Advances a `ModulatorD` state by `num_samples` and returns its modulation offset.
  float d_modulator_tick(int waveform, float rate_hz, float depth,
      float phase_offset, bool assigned, bool sync_to_tempo,
      int num_samples, double sample_rate, double tempo, double* io_phase,
      float* io_last_random,
      float* io_next_random, bool* io_random_initialized, uint* io_rng_state) @nogc nothrow {
    if (!io_phase || !io_last_random || !io_next_random || !io_random_initialized || !io_rng_state) {
      return 0.0f;
    }
    ModulatorD m;
    if (waveform < 0 || waveform > cast(int)ModulatorD.Waveform.RANDOM_SMOOTH) {
      m.waveform = ModulatorD.Waveform.SINE;
    } else {
      m.waveform = cast(ModulatorD.Waveform)waveform;
    }
    m.rate_hz = rate_hz;
    m.depth = depth;
    m.phase_offset = phase_offset;
    m.assigned = assigned;
    m.sync_to_tempo = sync_to_tempo;
    m.phase = *io_phase;
    m.last_random = *io_last_random;
    m.next_random = *io_next_random;
    m.random_initialized = *io_random_initialized;
    m.rng_state = *io_rng_state;

    const float result = m.tick(num_samples, sample_rate, tempo);

    *io_phase = m.phase;
    *io_last_random = m.last_random;
    *io_next_random = m.next_random;
    *io_random_initialized = m.random_initialized;
    *io_rng_state = m.rng_state;
    return result;
  }

  /// Advances a `GlobalModifierD` control source (`LFO`, `STEP_MODULATOR`, `RANDOM_SMOOTH`).
  float d_global_modifier_tick_control(GlobalModifierD* mod, int num_samples,
      double sample_rate, double tempo) @nogc nothrow {
    if (mod is null)
      return 0.0f;
    return mod.tickControl(num_samples, sample_rate, tempo);
  }

  /// Feeds a stereo audio block into a `GlobalModifierD` `EnvelopeFollower`.
  float d_global_modifier_process_envelope(GlobalModifierD* mod,
      const(float)* inL, const(float)* inR, int num_samples, double sample_rate) @nogc nothrow {
    if (mod is null)
      return 0.0f;
    return mod.processEnvelopeBlock(inL, inR, num_samples, sample_rate);
  }

  /// Computes signed modulation offset for a `GlobalModifierD` given `(depth, bipolar)`.
  float d_global_modifier_compute_offset(const(GlobalModifierD)* mod, float depth,
      bool bipolar) @nogc nothrow {
    if (mod is null)
      return 0.0f;
    return mod.computeOffset(depth, bipolar);
  }
}
