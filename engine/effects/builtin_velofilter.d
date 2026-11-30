module engine.effects.builtin_velofilter;

import core.stdc.math : expf, fabsf, log, pow, powf, sinf, tanf, tanhf;
import engine.core.math : clampVal, pi;

extern (C++,"hibiki") {

  enum kVeloFilterTotalParams = 15;
  enum kVeloCombBufSize = 4096;

  enum VeloFilterParamId : uint {
    PARAM_MODE = 0,
    PARAM_CUTOFF = 1,
    PARAM_RESONANCE = 2,
    PARAM_DRIVE = 3,
    PARAM_MORPH = 4,
    PARAM_LFO_RATE = 5,
    PARAM_LFO_SYNC = 6,
    PARAM_LFO_AMOUNT = 7,
    PARAM_LFO_PHASE = 8,
    PARAM_ENV_AMOUNT = 9,
    PARAM_ENV_ATTACK = 10,
    PARAM_ENV_RELEASE = 11,
    PARAM_ENV_RES_AMT = 12,
    PARAM_DRY_WET = 13,
    PARAM_ENABLE = 14,
  }

  struct ZdfSvf {
    float ic1eq = 0.0f;
    float ic2eq = 0.0f;

    void reset() nothrow @nogc @safe {
      ic1eq = 0.0f;
      ic2eq = 0.0f;
    }

    pragma(inline, true) void process(float v0, float g, float k, out float lp,
        out float bp, out float hp, out float notch) nothrow @nogc @safe {
      const float a1 = 1.0f / (1.0f + g * (g + k));
      const float a2 = g * a1;
      const float a3 = g * a2;
      const float v3 = v0 - ic2eq;
      const float v1 = a1 * ic1eq + a2 * v3;
      const float v2 = ic2eq + a2 * ic1eq + a3 * v3;
      ic1eq = 2.0f * v1 - ic1eq;
      ic2eq = 2.0f * v2 - ic2eq;
      lp = v2;
      bp = k * v1;
      hp = v0 - bp - lp;
      notch = v0 - bp;
    }
  }

  struct CombDelay {
    float[kVeloCombBufSize] buf = 0.0f;
    int pos = 0;

    void reset() nothrow @nogc @safe {
      foreach (i; 0 .. kVeloCombBufSize)
        buf[i] = 0.0f;
      pos = 0;
    }

    pragma(inline, true) float process(float x, float delay_samples, float fb) nothrow @nogc @safe {
      const float d = clampVal(delay_samples, 2.0f, cast(float)(kVeloCombBufSize - 2));
      const int d_int = cast(int)d;
      const float frac = d - cast(float)d_int;
      int idx0 = pos - d_int;
      if (idx0 < 0)
        idx0 += kVeloCombBufSize;
      int idx1 = idx0 - 1;
      if (idx1 < 0)
        idx1 += kVeloCombBufSize;
      const float delayed = buf[idx0] * (1.0f - frac) + buf[idx1] * frac;
      const float y = x + delayed * fb;
      buf[pos] = clampVal(y, -4.0f, 4.0f);
      pos = (pos + 1) & (kVeloCombBufSize - 1);
      return y * (1.0f - 0.5f * fb);
    }
  }

  struct VeloFilterDspState {
    double[kVeloFilterTotalParams] params = 0.0;
    bool enabled = true;
    double lfo_phase = 0.0;
    float env_level = 0.0f;

    ZdfSvf[2] svf1;
    ZdfSvf[2] svf2;
    CombDelay[2] comb;

    void reset() nothrow @nogc @safe {
      params[VeloFilterParamId.PARAM_MODE] = 0.0; // LP12
      params[VeloFilterParamId.PARAM_CUTOFF] = 0.75;
      params[VeloFilterParamId.PARAM_RESONANCE] = 0.15;
      params[VeloFilterParamId.PARAM_DRIVE] = 0.0;
      params[VeloFilterParamId.PARAM_MORPH] = 0.0;
      params[VeloFilterParamId.PARAM_LFO_RATE] = 0.25;
      params[VeloFilterParamId.PARAM_LFO_SYNC] = 0.0;
      params[VeloFilterParamId.PARAM_LFO_AMOUNT] = 0.5; // 0 modulation
      params[VeloFilterParamId.PARAM_LFO_PHASE] = 0.0;
      params[VeloFilterParamId.PARAM_ENV_AMOUNT] = 0.5; // 0 modulation
      params[VeloFilterParamId.PARAM_ENV_ATTACK] = 0.1;
      params[VeloFilterParamId.PARAM_ENV_RELEASE] = 0.3;
      params[VeloFilterParamId.PARAM_ENV_RES_AMT] = 0.0;
      params[VeloFilterParamId.PARAM_DRY_WET] = 1.0;
      params[VeloFilterParamId.PARAM_ENABLE] = 1.0;
      enabled = true;
      lfo_phase = 0.0;
      env_level = 0.0f;
      foreach (ch; 0 .. 2) {
        svf1[ch].reset();
        svf2[ch].reset();
        comb[ch].reset();
      }
    }
  }

  float d_velofilter_norm_to_cutoff(double norm) nothrow @nogc @trusted {
    return cast(float)(20.0 * pow(1000.0, clampVal(norm, 0.0, 1.0)));
  }

  double d_velofilter_cutoff_to_norm(float hz) nothrow @nogc @trusted {
    return clampVal(log(clampVal(hz, 20.0f, 20000.0f) / 20.0) / log(1000.0), 0.0, 1.0);
  }

  VeloFilterDspState* d_velofilter_create() nothrow @nogc @trusted {
    import core.stdc.stdlib : malloc;

    auto s = cast(VeloFilterDspState*)malloc(VeloFilterDspState.sizeof);
    if (s !is null) {
      *s = VeloFilterDspState.init;
      s.reset();
    }
    return s;
  }

  void d_velofilter_destroy(VeloFilterDspState* state) nothrow @nogc @trusted {
    import core.stdc.stdlib : free;

    if (state !is null)
      free(state);
  }

  void d_velofilter_reset(VeloFilterDspState* state) nothrow @nogc @safe {
    if (state !is null)
      state.reset();
  }

  void d_velofilter_set_parameter(VeloFilterDspState* state, uint id, double value) nothrow @nogc @safe {
    if (state is null || id >= kVeloFilterTotalParams)
      return;
    state.params[id] = clampVal(value, 0.0, 1.0);
    if (id == VeloFilterParamId.PARAM_ENABLE)
      state.enabled = state.params[id] >= 0.5;
  }

  double d_velofilter_get_parameter(const(VeloFilterDspState)* state, uint id) nothrow @nogc @safe {
    if (state is null || id >= kVeloFilterTotalParams)
      return 0.0;
    return state.params[id];
  }

  float d_velofilter_get_env_level(const(VeloFilterDspState)* state) nothrow @nogc @safe {
    if (state is null)
      return 0.0f;
    return state.env_level;
  }

  private float evalSvfChannel(ref ZdfSvf s1, ref ZdfSvf s2, ref CombDelay comb,
      float x, int mode, float cutoff_hz, float q, float drive_lin, float morph, float sr) nothrow @nogc @trusted {
    const float driven = (drive_lin > 1.001f) ? tanhf(x * drive_lin) / tanhf(drive_lin) : x;
    if (mode == 7) { // Comb
      const float delay_s = sr / clampVal(cutoff_hz, 20.0f, sr * 0.45f);
      const float fb = clampVal((q - 0.5f) / 17.5f * 0.9f, 0.0f, 0.9f);
      return comb.process(driven, delay_s, fb);
    }

    const float fc = clampVal(cutoff_hz, 20.0f, sr * 0.45f);
    const float g = tanf(cast(float)pi * fc / sr);
    const float k = 1.0f / clampVal(q, 0.5f, 18.0f);

    float lp1, bp1, hp1, n1;
    s1.process(driven, g, k, lp1, bp1, hp1, n1);

    switch (mode) {
    case 0: // LP12
      return lp1;
    case 1: { // LP24
        float lp2, bp2, hp2, n2;
        s2.process(lp1, g, k, lp2, bp2, hp2, n2);
        return lp2;
      }
    case 2: // HP12
      return hp1;
    case 3: { // HP24
        float lp2, bp2, hp2, n2;
        s2.process(hp1, g, k, lp2, bp2, hp2, n2);
        return hp2;
      }
    case 4: // BP12
      return bp1;
    case 5: { // BP24
        float lp2, bp2, hp2, n2;
        s2.process(bp1, g, k, lp2, bp2, hp2, n2);
        return bp2;
      }
    case 6: // Notch
      return n1;
    case 8: { // Morph: LP -> BP -> HP -> Notch
        float m = clampVal(morph, 0.0f, 1.0f) * 3.0f;
        if (m < 1.0f)
          return lp1 * (1.0f - m) + bp1 * m;
        if (m < 2.0f) {
          float t = m - 1.0f;
          return bp1 * (1.0f - t) + hp1 * t;
        }
        float t = m - 2.0f;
        return hp1 * (1.0f - t) + n1 * t;
      }
    default:
      return lp1;
    }
  }

  void d_velofilter_process(VeloFilterDspState* state, const(float)* in_l,
      const(float)* in_r,
      float* out_l, float* out_r, int num_samples, double sample_rate,
      double tempo, const(float)* sc_l, const(float)* sc_r) nothrow @nogc @trusted {
    if (state is null || out_l is null || out_r is null || num_samples <= 0)
      return;

    if (!state.enabled) {
      if (in_l !is null && in_l !is out_l)
        out_l[0 .. num_samples] = in_l[0 .. num_samples];
      if (in_r !is null && in_r !is out_r)
        out_r[0 .. num_samples] = in_r[0 .. num_samples];
      return;
    }

    const float sr = cast(float)(sample_rate > 1000.0 ? sample_rate : 44100.0);
    const int mode = clampVal(cast(int)(state.params[VeloFilterParamId.PARAM_MODE] * 8.0 + 0.5),
        0, 8);
    const float base_cutoff = d_velofilter_norm_to_cutoff(
        state.params[VeloFilterParamId.PARAM_CUTOFF]);
    const float base_q = 0.5f + cast(float)(state.params[VeloFilterParamId
        .PARAM_RESONANCE] * 17.5);
    const float drive_lin = powf(10.0f,
        cast(float)(state.params[VeloFilterParamId.PARAM_DRIVE] * 24.0) / 20.0f);
    const float morph = cast(float)state.params[VeloFilterParamId.PARAM_MORPH];

    const bool lfo_sync = state.params[VeloFilterParamId.PARAM_LFO_SYNC] >= 0.5;
    double lfo_hz;
    if (lfo_sync) {
      static immutable double[8] kSyncBeats = [
        4.0, 2.0, 1.0, 0.5, 0.25, 0.125, 0.0625, 0.333333
      ];
      int idx = clampVal(cast(int)(state.params[VeloFilterParamId.PARAM_LFO_RATE] * 7.0 + 0.5),
          0, 7);
      double bpm = tempo > 20.0 ? tempo : 120.0;
      lfo_hz = (bpm / 60.0) / kSyncBeats[idx];
    } else {
      lfo_hz = 0.05 * pow(400.0, state.params[VeloFilterParamId.PARAM_LFO_RATE]);
    }
    const double lfo_inc = lfo_hz / sr;
    const float lfo_amt = cast(float)((state.params[VeloFilterParamId
        .PARAM_LFO_AMOUNT] - 0.5) * 2.0) * 4.0f;
    const double lfo_stereo_off = state.params[VeloFilterParamId.PARAM_LFO_PHASE];

    const float env_amt = cast(float)((state.params[VeloFilterParamId
        .PARAM_ENV_AMOUNT] - 0.5) * 2.0) * 5.0f;
    const float env_res_amt = cast(float)state.params[VeloFilterParamId
        .PARAM_ENV_RES_AMT] * 8.0f;
    const float atk_s = 0.0005f * powf(400.0f,
        cast(float)state.params[VeloFilterParamId.PARAM_ENV_ATTACK]);
    const float rel_s = 0.005f * powf(200.0f,
        cast(float)state.params[VeloFilterParamId.PARAM_ENV_RELEASE]);
    const float atk_coeff = expf(-1.0f / (atk_s * sr));
    const float rel_coeff = expf(-1.0f / (rel_s * sr));

    const float wet_mix = cast(float)state.params[VeloFilterParamId.PARAM_DRY_WET];
    const float dry_mix = 1.0f - wet_mix;

    foreach (i; 0 .. num_samples) {
      const float xl = in_l !is null ? in_l[i] : 0.0f;
      const float xr = in_r !is null ? in_r[i] : xl;

      // Envelope follower (external sidechain if present, else main input)
      const float dl = sc_l !is null ? fabsf(sc_l[i]) : fabsf(xl);
      const float dr = sc_r !is null ? fabsf(sc_r[i]) : (sc_l !is null ? dl : fabsf(
          xr));
      const float det = dl > dr ? dl : dr;
      if (det > state.env_level)
        state.env_level = det + atk_coeff * (state.env_level - det);
      else
        state.env_level = det + rel_coeff * (state.env_level - det);

      // Stereo LFO
      const float lfo_l = sinf(cast(float)(2.0 * pi * state.lfo_phase));
      double ph_r = state.lfo_phase + lfo_stereo_off;
      if (ph_r >= 1.0)
        ph_r -= 1.0;
      const float lfo_r = sinf(cast(float)(2.0 * pi * ph_r));
      state.lfo_phase += lfo_inc;
      if (state.lfo_phase >= 1.0)
        state.lfo_phase -= 1.0;

      const float mod_oct_l = lfo_l * lfo_amt + state.env_level * env_amt;
      const float mod_oct_r = lfo_r * lfo_amt + state.env_level * env_amt;
      const float cut_l = clampVal(base_cutoff * powf(2.0f, mod_oct_l), 20.0f, sr * 0.45f);
      const float cut_r = clampVal(base_cutoff * powf(2.0f, mod_oct_r), 20.0f, sr * 0.45f);
      const float q_eff = clampVal(base_q + state.env_level * env_res_amt, 0.5f, 18.0f);

      const float yl = evalSvfChannel(state.svf1[0], state.svf2[0],
          state.comb[0], xl, mode, cut_l, q_eff, drive_lin, morph, sr);
      const float yr = evalSvfChannel(state.svf1[1], state.svf2[1],
          state.comb[1], xr, mode, cut_r, q_eff, drive_lin, morph, sr);

      out_l[i] = xl * dry_mix + yl * wet_mix;
      out_r[i] = xr * dry_mix + yr * wet_mix;
    }
  }
}
