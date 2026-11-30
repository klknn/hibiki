module engine.effects.builtin_gator;

import core.stdc.math : expf, fabsf, log10f, powf;
import engine.core.biquad_filter : BiquadFilter;
import engine.core.math : clampVal;

extern (C++,"hibiki") {

  enum kGatorTotalParams = 12;
  enum kGatorMaxLookahead = 2048; // > 10 ms at 192 kHz

  enum GatorParamId : uint {
    PARAM_THRESHOLD = 0,
    PARAM_RETURN = 1,
    PARAM_RATIO = 2,
    PARAM_FLOOR = 3,
    PARAM_ATTACK = 4,
    PARAM_HOLD = 5,
    PARAM_RELEASE = 6,
    PARAM_LOOKAHEAD = 7,
    PARAM_FLIP = 8,
    PARAM_SC_HPF = 9,
    PARAM_SC_LPF = 10,
    PARAM_ENABLE = 11,
  }

  enum GatePhase : int {
    CLOSED = 0,
    OPEN = 1,
    HOLD = 2,
  }

  struct GatorDspState {
    double[kGatorTotalParams] params = 0.0;
    bool enabled = true;

    float[kGatorMaxLookahead] la_buf_l = 0.0f;
    float[kGatorMaxLookahead] la_buf_r = 0.0f;
    int la_pos = 0;

    BiquadFilter[2] sc_hpf;
    BiquadFilter[2] sc_lpf;

    GatePhase phase = GatePhase.CLOSED;
    int hold_counter = 0;
    float gain_db = -80.0f;
    float gain_reduction_db = 0.0f;

    void reset() nothrow @nogc @safe {
      params[GatorParamId.PARAM_THRESHOLD] = 0.625; // -30 dB
      params[GatorParamId.PARAM_RETURN] = 0.25; // 6 dB
      params[GatorParamId.PARAM_RATIO] = 1.0; // hard gate
      params[GatorParamId.PARAM_FLOOR] = 0.0; // -80 dB
      params[GatorParamId.PARAM_ATTACK] = 0.1;
      params[GatorParamId.PARAM_HOLD] = 0.1;
      params[GatorParamId.PARAM_RELEASE] = 0.25;
      params[GatorParamId.PARAM_LOOKAHEAD] = 0.0;
      params[GatorParamId.PARAM_FLIP] = 0.0;
      params[GatorParamId.PARAM_SC_HPF] = 0.0;
      params[GatorParamId.PARAM_SC_LPF] = 1.0;
      params[GatorParamId.PARAM_ENABLE] = 1.0;
      enabled = true;
      foreach (i; 0 .. kGatorMaxLookahead) {
        la_buf_l[i] = 0.0f;
        la_buf_r[i] = 0.0f;
      }
      la_pos = 0;
      foreach (ch; 0 .. 2) {
        sc_hpf[ch].reset();
        sc_lpf[ch].reset();
      }
      phase = GatePhase.CLOSED;
      hold_counter = 0;
      gain_db = -80.0f;
      gain_reduction_db = 0.0f;
    }
  }

  GatorDspState* d_gator_create() nothrow @nogc @trusted {
    import core.stdc.stdlib : malloc;

    auto s = cast(GatorDspState*)malloc(GatorDspState.sizeof);
    if (s !is null) {
      *s = GatorDspState.init;
      s.reset();
    }
    return s;
  }

  void d_gator_destroy(GatorDspState* state) nothrow @nogc @trusted {
    import core.stdc.stdlib : free;

    if (state !is null)
      free(state);
  }

  void d_gator_reset(GatorDspState* state) nothrow @nogc @safe {
    if (state !is null)
      state.reset();
  }

  void d_gator_set_parameter(GatorDspState* state, uint id, double value) nothrow @nogc @safe {
    if (state is null || id >= kGatorTotalParams)
      return;
    state.params[id] = clampVal(value, 0.0, 1.0);
    if (id == GatorParamId.PARAM_ENABLE)
      state.enabled = state.params[id] >= 0.5;
  }

  double d_gator_get_parameter(const(GatorDspState)* state, uint id) nothrow @nogc @safe {
    if (state is null || id >= kGatorTotalParams)
      return 0.0;
    return state.params[id];
  }

  int d_gator_get_latency_samples(const(GatorDspState)* state, double sample_rate) nothrow @nogc @safe {
    if (state is null || !state.enabled)
      return 0;
    const double sr = sample_rate > 1000.0 ? sample_rate : 44100.0;
    const double la_ms = state.params[GatorParamId.PARAM_LOOKAHEAD] * 10.0;
    int samples = cast(int)(la_ms * sr / 1000.0 + 0.5);
    return clampVal(samples, 0, kGatorMaxLookahead - 1);
  }

  float d_gator_get_gain_reduction_db(const(GatorDspState)* state) nothrow @nogc @safe {
    if (state is null)
      return 0.0f;
    return state.gain_reduction_db;
  }

  bool d_gator_is_gate_open(const(GatorDspState)* state) nothrow @nogc @safe {
    if (state is null)
      return false;
    return state.phase != GatePhase.CLOSED;
  }

  void d_gator_process(GatorDspState* state, const(float)* in_l, const(
      float)* in_r, float* out_l, float* out_r, int num_samples,
      double sample_rate, const(float)* sc_l, const(float)* sc_r) nothrow @nogc @trusted {
    if (state is null || out_l is null || out_r is null || num_samples <= 0)
      return;

    if (!state.enabled) {
      if (in_l !is null && in_l !is out_l)
        out_l[0 .. num_samples] = in_l[0 .. num_samples];
      if (in_r !is null && in_r !is out_r)
        out_r[0 .. num_samples] = in_r[0 .. num_samples];
      state.gain_reduction_db = 0.0f;
      return;
    }

    const float sr = cast(float)(sample_rate > 1000.0 ? sample_rate : 44100.0);
    const float open_thresh = cast(float)(state.params[GatorParamId
        .PARAM_THRESHOLD] * 80.0 - 80.0);
    const float ret_db = cast(float)(state.params[GatorParamId.PARAM_RETURN] * 24.0);
    const float close_thresh = open_thresh - ret_db;
    const float ratio = 1.0f + powf(cast(float)state.params[GatorParamId
        .PARAM_RATIO], 2.0f) * 99.0f;
    const float floor_db = cast(float)(state.params[GatorParamId.PARAM_FLOOR] * 80.0 - 80.0);
    const bool flip = state.params[GatorParamId.PARAM_FLIP] >= 0.5;

    const float atk_s = 0.0001f * powf(1000.0f, cast(float)state.params[GatorParamId
        .PARAM_ATTACK]);
    const int hold_samples = cast(int)(state.params[GatorParamId.PARAM_HOLD] * 0.5 * sr);
    const float rel_s = 0.005f * powf(400.0f, cast(float)state.params[GatorParamId
        .PARAM_RELEASE]);
    const float atk_coeff = expf(-1.0f / (atk_s * sr));
    const float rel_coeff = expf(-1.0f / (rel_s * sr));

    const int la_samples = d_gator_get_latency_samples(state, sample_rate);

    const bool use_hpf = state.params[GatorParamId.PARAM_SC_HPF] > 0.001;
    const bool use_lpf = state.params[GatorParamId.PARAM_SC_LPF] < 0.999;
    if (use_hpf) {
      float f = 20.0f * powf(100.0f, cast(float)state.params[GatorParamId
          .PARAM_SC_HPF]);
      state.sc_hpf[0].setParams(BiquadFilter.Type.HIGHPASS, f, 0.707f, 0.0f, sr);
      state.sc_hpf[1].setParams(BiquadFilter.Type.HIGHPASS, f, 0.707f, 0.0f, sr);
    }
    if (use_lpf) {
      float f = 500.0f * powf(40.0f, cast(float)state.params[GatorParamId
          .PARAM_SC_LPF]);
      state.sc_lpf[0].setParams(BiquadFilter.Type.LOWPASS, f, 0.707f, 0.0f, sr);
      state.sc_lpf[1].setParams(BiquadFilter.Type.LOWPASS, f, 0.707f, 0.0f, sr);
    }

    foreach (i; 0 .. num_samples) {
      const float xl = in_l !is null ? in_l[i] : 0.0f;
      const float xr = in_r !is null ? in_r[i] : xl;

      // Sidechain detector signal
      float dl = sc_l !is null ? sc_l[i] : xl;
      float dr = sc_r !is null ? sc_r[i] : (sc_l !is null ? dl : xr);
      if (use_hpf) {
        dl = state.sc_hpf[0].process(dl);
        dr = state.sc_hpf[1].process(dr);
      }
      if (use_lpf) {
        dl = state.sc_lpf[0].process(dl);
        dr = state.sc_lpf[1].process(dr);
      }

      const float peak = fabsf(dl) > fabsf(dr) ? fabsf(dl) : fabsf(dr);
      const float det_db = 20.0f * log10f(peak + 1e-12f);

      // Hysteresis state machine
      final switch (state.phase) {
      case GatePhase.CLOSED:
        if (det_db >= open_thresh) {
          state.phase = GatePhase.OPEN;
        }
        break;
      case GatePhase.OPEN:
        if (det_db < close_thresh) {
          if (hold_samples > 0) {
            state.phase = GatePhase.HOLD;
            state.hold_counter = hold_samples;
          } else {
            state.phase = GatePhase.CLOSED;
          }
        }
        break;
      case GatePhase.HOLD:
        if (det_db >= open_thresh) {
          state.phase = GatePhase.OPEN;
        } else {
          state.hold_counter -= 1;
          if (state.hold_counter <= 0) {
            state.phase = GatePhase.CLOSED;
          }
        }
        break;
      }

      // Compute target gain in dB
      float target_db = 0.0f;
      if (state.phase == GatePhase.OPEN || state.phase == GatePhase.HOLD) {
        target_db = flip ? floor_db : 0.0f;
      } else {
        if (flip) {
          target_db = 0.0f;
        } else if (ratio >= 50.0f) {
          target_db = floor_db;
        } else {
          float below = close_thresh - det_db;
          if (below < 0.0f)
            below = 0.0f;
          target_db = -below * (ratio - 1.0f);
          if (target_db < floor_db)
            target_db = floor_db;
        }
      }

      // Smooth gain (attack when opening/triggering, release when closing)
      const bool is_attack = (state.phase == GatePhase.OPEN);
      const float coeff = is_attack ? atk_coeff : rel_coeff;
      state.gain_db = target_db + coeff * (state.gain_db - target_db);
      state.gain_reduction_db = state.gain_db;

      const float gain_lin = powf(10.0f, state.gain_db / 20.0f);

      // Lookahead delay line
      state.la_buf_l[state.la_pos] = xl;
      state.la_buf_r[state.la_pos] = xr;
      const int rd = (state.la_pos - la_samples) & (kGatorMaxLookahead - 1);
      const float delayed_l = state.la_buf_l[rd];
      const float delayed_r = state.la_buf_r[rd];
      state.la_pos = (state.la_pos + 1) & (kGatorMaxLookahead - 1);

      out_l[i] = delayed_l * gain_lin;
      out_r[i] = delayed_r * gain_lin;
    }
  }
}
