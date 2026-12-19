module engine.effects.builtin_eq;

import core.stdc.math : cos, expf, fabsf, log, log10, log10f, pow, sin;
import engine.core.biquad_filter : BiquadFilter;
import engine.core.math : clampVal, pi;
import engine.core.param_smoother : ParamAutomationEvent;

extern (C++,"hibiki") {

  enum kNumEqBands = 8;
  enum kParamsPerEqBand = 4;
  enum kEqEnableParamId = kNumEqBands * kParamsPerEqBand; // 32
  enum kEqDynThreshOffset = kEqEnableParamId + 1; // 33..40
  enum kEqDynRangeOffset = kEqDynThreshOffset + kNumEqBands; // 41..48
  enum kTotalEqParams = kEqDynRangeOffset + kNumEqBands; // 49

  __gshared immutable float[kNumEqBands] kDefaultEqFreqs = [
    30.0f, 80.0f, 250.0f, 700.0f, 2000.0f, 5000.0f, 10000.0f, 16000.0f
  ];

  struct EqBandParams {
    BiquadFilter.Type type = BiquadFilter.Type.OFF;
    float freq = 1000.0f;
    float gain_db = 0.0f;
    float q = 0.707f;
    float dyn_thresh_db = 0.0f;
    float dyn_range_db = 0.0f; // 0 = static, <0 = downward cut, >0 = upward boost
  }

  struct EqDspState {
    EqBandParams[kNumEqBands] bands;
    BiquadFilter[2][kNumEqBands] filters;
    BiquadFilter[2][kNumEqBands] dyn_detectors;
    float[kNumEqBands] dyn_env = 0.0f;
    float[kNumEqBands] dyn_gain_db = 0.0f;
    double[kTotalEqParams] params = 0.0;
    double sample_rate = 44100.0;
    bool enabled = true;

    void reset() nothrow @nogc @safe {
      foreach (b; 0 .. kNumEqBands) {
        bands[b].type = BiquadFilter.Type.OFF;
        bands[b].freq = kDefaultEqFreqs[b];
        bands[b].gain_db = 0.0f;
        bands[b].q = 0.707f;
        bands[b].dyn_thresh_db = 0.0f;
        bands[b].dyn_range_db = 0.0f;
        filters[b][0].reset();
        filters[b][1].reset();
        dyn_detectors[b][0].reset();
        dyn_detectors[b][1].reset();
        dyn_env[b] = 0.0f;
        dyn_gain_db[b] = 0.0f;
      }
      foreach (b; 0 .. kNumEqBands) {
        params[b] = 0.0; // OFF
        params[b + kNumEqBands] = d_eq_freq_to_norm(kDefaultEqFreqs[b]);
        params[b + kNumEqBands * 2] = 0.5; // 0 dB
        params[b + kNumEqBands * 3] = d_eq_q_to_norm(0.707f);
        params[kEqDynThreshOffset + b] = 1.0; // 0 dB
        params[kEqDynRangeOffset + b] = 0.5; // 0 dB (static)
      }
      params[kEqEnableParamId] = 1.0;
      enabled = true;
    }

    void updateBand(int b) nothrow @nogc @safe {
      if (b < 0 || b >= kNumEqBands)
        return;
      bands[b].type = BiquadFilter.normToTypeV2(cast(float)params[b]);
      bands[b].freq = d_eq_norm_to_freq(params[b + kNumEqBands]);
      bands[b].gain_db = cast(float)(params[b + kNumEqBands * 2] - 0.5) * 48.0f;
      bands[b].q = d_eq_norm_to_q(params[b + kNumEqBands * 3]);
      bands[b].dyn_thresh_db = cast(float)(params[kEqDynThreshOffset + b] * 60.0 - 60.0);
      bands[b].dyn_range_db = cast(float)(params[kEqDynRangeOffset + b] - 0.5) * 48.0f;

      float sr_f = cast(float)sample_rate;
      float eff_gain = bands[b].gain_db + dyn_gain_db[b];
      filters[b][0].setParams(bands[b].type, bands[b].freq, bands[b].q, eff_gain, sr_f);
      filters[b][1].setParams(bands[b].type, bands[b].freq, bands[b].q, eff_gain, sr_f);

      if (fabsf(bands[b].dyn_range_db) > 0.01f) {
        float det_q = clampVal(bands[b].q, 0.5f, 8.0f);
        dyn_detectors[b][0].setParams(BiquadFilter.Type.BANDPASS, bands[b].freq, det_q,
            0.0f, sr_f);
        dyn_detectors[b][1].setParams(BiquadFilter.Type.BANDPASS, bands[b].freq, det_q,
            0.0f, sr_f);
      } else {
        dyn_gain_db[b] = 0.0f;
      }
    }

    void recalcAllCoeffs() nothrow @nogc @safe {
      foreach (b; 0 .. kNumEqBands) {
        updateBand(cast(int)b);
      }
    }
  }

  nothrow @nogc @trusted float d_eq_norm_to_freq(double norm) {
    return cast(float)(20.0 * pow(1000.0, norm));
  }

  nothrow @nogc @trusted double d_eq_freq_to_norm(float freq) {
    return log(freq / 20.0) / log(1000.0);
  }

  nothrow @nogc @trusted float d_eq_norm_to_q(double norm) {
    return cast(float)(0.1 * pow(180.0, norm));
  }

  nothrow @nogc @trusted double d_eq_q_to_norm(float q) {
    return log(q / 0.1) / log(180.0);
  }

  EqDspState* d_eq_create() nothrow @nogc @trusted {
    import core.stdc.stdlib : malloc;

    auto s = cast(EqDspState*)malloc(EqDspState.sizeof);
    if (s !is null) {
      *s = EqDspState.init;
      s.reset();
    }
    return s;
  }

  void d_eq_destroy(EqDspState* state) nothrow @nogc @trusted {
    import core.stdc.stdlib : free;

    if (state !is null) {
      free(state);
    }
  }

  void d_eq_reset(EqDspState* state) nothrow @nogc @safe {
    if (state !is null) {
      state.reset();
    }
  }

  void d_eq_set_parameter(EqDspState* state, uint id, double value) nothrow @nogc @safe {
    if (state is null || id >= kTotalEqParams)
      return;
    if (!(value == value)) {
      value = 0.0;
    } else if (id >= kNumEqBands) {
      if (value < 0.0)
        value = 0.0;
      else if (value > 1.0)
        value = 1.0;
    } else {
      if (value < 0.0)
        value = 0.0;
      else if (value > 10.0)
        value = 10.0;
    }
    state.params[id] = value;
    if (id == kEqEnableParamId) {
      state.enabled = value >= 0.5;
      return;
    }
    int band;
    if (id < kEqEnableParamId) {
      band = cast(int)(id % kNumEqBands);
    } else if (id < kEqDynRangeOffset) {
      band = cast(int)(id - kEqDynThreshOffset);
    } else {
      band = cast(int)(id - kEqDynRangeOffset);
    }
    state.updateBand(band);
  }

  double d_eq_get_parameter(const(EqDspState)* state, uint id) nothrow @nogc @safe {
    if (state is null || id >= kTotalEqParams)
      return 0.0;
    return state.params[id];
  }

  bool d_eq_is_enabled(const(EqDspState)* state) nothrow @nogc @safe {
    return state !is null && state.enabled;
  }

  float d_eq_get_magnitude_db(const(EqDspState)* state, float freq) nothrow @nogc @trusted {
    if (state is null || !state.enabled)
      return 0.0f;
    float total_db = 0.0f;
    double w = 2.0 * pi * freq / state.sample_rate;
    double cos_w = cos(w);
    double cos_2w = cos(2.0 * w);
    double sin_w = sin(w);
    double sin_2w = sin(2.0 * w);

    foreach (b; 0 .. kNumEqBands) {
      if (state.bands[b].type == BiquadFilter.Type.OFF)
        continue;
      double mag_sq = state.filters[b][0].getMagnitudeSq(cos_w, cos_2w, sin_w, sin_2w);
      if (mag_sq > 0.0) {
        total_db += 10.0f * log10(mag_sq);
      }
    }
    return total_db;
  }

  void d_eq_process(EqDspState* state, float* out_l, float* out_r,
      int num_samples, double sample_rate) nothrow @nogc @trusted {
    d_eq_process_with_param_events(state, out_l, out_r, num_samples, sample_rate, null,
        0);
  }
}

private void processEqBandSample(EqDspState* state, int b, ref float l, ref float r,
    float atk_coeff, float rel_coeff, float sr_f, bool update_coeffs) nothrow @nogc @trusted {
  const float dyn_range = state.bands[b].dyn_range_db;
  if (fabsf(dyn_range) > 0.01f) {
    const float dl = state.dyn_detectors[b][0].process(l);
    const float dr = state.dyn_detectors[b][1].process(r);
    const float det = fabsf(dl) > fabsf(dr) ? fabsf(dl) : fabsf(dr);
    const float c = det > state.dyn_env[b] ? atk_coeff : rel_coeff;
    state.dyn_env[b] = det + c * (state.dyn_env[b] - det);

    if (update_coeffs) {
      const float env_db = 20.0f * log10f(state.dyn_env[b] + 1e-12f);
      const float over_db = env_db - state.bands[b].dyn_thresh_db;
      float target_dyn = 0.0f;
      if (over_db > 0.0f) {
        const float max_abs = fabsf(dyn_range);
        const float amt = over_db < max_abs ? over_db : max_abs;
        target_dyn = dyn_range >= 0.0f ? amt : -amt;
      }
      state.dyn_gain_db[b] = target_dyn;
      const float eff_gain = clampVal(state.bands[b].gain_db + target_dyn, -36.0f,
          36.0f);
      state.filters[b][0].setParams(state.bands[b].type, state.bands[b].freq,
          state.bands[b].q, eff_gain, sr_f);
      state.filters[b][1].setParams(state.bands[b].type, state.bands[b].freq,
          state.bands[b].q, eff_gain, sr_f);
    }
  }
  l = state.filters[b][0].process(l);
  r = state.filters[b][1].process(r);
}

extern (C) void d_eq_process_with_param_events(EqDspState* state, float* out_l,
    float* out_r, int num_samples, double sample_rate,
    const(ParamAutomationEvent)* param_events, int num_param_events) nothrow @nogc @trusted {
  if (state is null)
    return;
  if (state.sample_rate != sample_rate) {
    state.sample_rate = sample_rate;
    state.recalcAllCoeffs();
  }

  const float sr_f = cast(float)(sample_rate > 1000.0 ? sample_rate : 44100.0);
  const float atk_coeff = expf(-1.0f / (0.005f * sr_f));
  const float rel_coeff = expf(-1.0f / (0.080f * sr_f));

  if (num_param_events <= 0 || param_events is null) {
    if (!state.enabled)
      return;
    foreach (b; 0 .. kNumEqBands) {
      if (state.bands[b].type == BiquadFilter.Type.OFF)
        continue;
      if (fabsf(state.bands[b].dyn_range_db) <= 0.01f) {
        foreach (i; 0 .. num_samples) {
          out_l[i] = state.filters[b][0].process(out_l[i]);
          out_r[i] = state.filters[b][1].process(out_r[i]);
        }
      } else {
        foreach (i; 0 .. num_samples) {
          float l = out_l[i];
          float r = out_r[i];
          processEqBandSample(state, cast(int)b, l, r, atk_coeff, rel_coeff, sr_f,
              (i & 15) == 0);
          out_l[i] = l;
          out_r[i] = r;
        }
      }
    }
    return;
  }

  int ev_idx = 0;
  foreach (i; 0 .. num_samples) {
    while (ev_idx < num_param_events && param_events[ev_idx].sample_offset <= i) {
      const pev = param_events[ev_idx++];
      d_eq_set_parameter(state, pev.param_id, cast(double)pev.target_value);
    }
    if (!state.enabled)
      continue;
    foreach (b; 0 .. kNumEqBands) {
      if (state.bands[b].type == BiquadFilter.Type.OFF)
        continue;
      float l = out_l[i];
      float r = out_r[i];
      processEqBandSample(state, cast(int)b, l, r, atk_coeff, rel_coeff, sr_f, (i & 15) == 0);
      out_l[i] = l;
      out_r[i] = r;
    }
  }
  while (ev_idx < num_param_events) {
    const pev = param_events[ev_idx++];
    d_eq_set_parameter(state, pev.param_id, cast(double)pev.target_value);
  }
}
