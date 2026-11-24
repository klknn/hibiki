module engine.effects.builtin_kasset;

import core.stdc.math : exp, fabs, floor, pow, sin, tanh;
import core.stdc.stdlib : calloc, free;
import engine.core.biquad_filter : BiquadFilter;
import engine.core.math : clampVal, pi;

extern (C++,"hibiki") {

  enum kKassetTotalParams = 15;
  enum kKassetBufSize = 524288; // ~10.9s @ 48kHz, power of 2
  enum kKassetBufMask = kKassetBufSize - 1;
  enum kDiffSize1L = 149;
  enum kDiffSize2L = 277;
  enum kDiffSize1R = 173;
  enum kDiffSize2R = 307;

  enum KassetParamId {
    PARAM_MODE = 0,
    PARAM_SYNC = 1,
    PARAM_TIME_L = 2,
    PARAM_TIME_R = 3,
    PARAM_FEEDBACK = 4,
    PARAM_SATURATION = 5,
    PARAM_WOW = 6,
    PARAM_FLUTTER = 7,
    PARAM_DIFFUSION = 8,
    PARAM_HP_FREQ = 9,
    PARAM_LP_FREQ = 10,
    PARAM_FILTER_RES = 11,
    PARAM_DUCKING = 12,
    PARAM_MIX = 13,
    PARAM_ENABLE = 14,
  }

  __gshared immutable double[kKassetTotalParams] kDefaultKassetParams = [
    0.0, 1.0, 10.0 / 15.0, 10.0 / 15.0, 0.45, 0.3, 0.2, 0.15, 0.2, 0.15,
    0.75, 0.1, 0.0, 0.35, 1.0
  ];

  __gshared immutable float[16] kKassetDivisions = [
    0.08333f, 0.125f, 0.16667f, 0.1875f, 0.25f, 0.33333f, 0.375f, 0.5f,
    0.66667f, 0.75f, 1.0f, 1.33333f, 1.5f, 2.0f, 3.0f, 4.0f
  ];

  struct KassetAllpass(int N) {
    float[N] buf = 0.0f;
    int pos = 0;

    void reset() nothrow @nogc @safe {
      foreach (i; 0 .. N)
        buf[i] = 0.0f;
      pos = 0;
    }

    float process(float x, float g) nothrow @nogc @safe {
      float b = buf[pos];
      float y = -x * g + b;
      buf[pos] = x + y * g;
      if (++pos >= N)
        pos = 0;
      return y;
    }
  }

  struct KassetDspState {
    double[kKassetTotalParams] params = 0.0;
    double sample_rate = 44100.0;
    bool enabled = true;

    float* buf_l = null;
    float* buf_r = null;
    int write_pos = 0;

    double wow_phase = 0.0;
    double flutter_phase = 0.0;

    BiquadFilter hp_l;
    BiquadFilter hp_r;
    BiquadFilter lp_l;
    BiquadFilter lp_r;

    KassetAllpass!kDiffSize1L diff1_l;
    KassetAllpass!kDiffSize2L diff2_l;
    KassetAllpass!kDiffSize1R diff1_r;
    KassetAllpass!kDiffSize2R diff2_r;

    float duck_env = 0.0f;

    void reset() nothrow @nogc @trusted {
      if (buf_l !is null) {
        foreach (i; 0 .. kKassetBufSize)
          buf_l[i] = 0.0f;
      }
      if (buf_r !is null) {
        foreach (i; 0 .. kKassetBufSize)
          buf_r[i] = 0.0f;
      }
      write_pos = 0;
      wow_phase = 0.0;
      flutter_phase = 0.0;
      hp_l.reset();
      hp_r.reset();
      lp_l.reset();
      lp_r.reset();
      diff1_l.reset();
      diff2_l.reset();
      diff1_r.reset();
      diff2_r.reset();
      duck_env = 0.0f;
    }
  }

  private float readDelayHermite(const(float)* buf, int write_pos, double delay) nothrow @nogc @trusted {
    if (delay < 1.0)
      delay = 1.0;
    double max_d = cast(double)(kKassetBufSize - 4);
    if (delay > max_d)
      delay = max_d;

    double rf = cast(double)write_pos - delay;
    int i1 = cast(int)floor(rf);
    float frac = cast(float)(rf - cast(double)i1);

    float y0 = buf[(i1 - 1) & kKassetBufMask];
    float y1 = buf[i1 & kKassetBufMask];
    float y2 = buf[(i1 + 1) & kKassetBufMask];
    float y3 = buf[(i1 + 2) & kKassetBufMask];

    float c0 = y1;
    float c1 = 0.5f * (y2 - y0);
    float c2 = y0 - 2.5f * y1 + 2.0f * y2 - 0.5f * y3;
    float c3 = 0.5f * (y3 - y0) + 1.5f * (y1 - y2);
    return ((c3 * frac + c2) * frac + c1) * frac + c0;
  }

  private float tapeSaturate(float x, float sat) nothrow @nogc @trusted {
    if (sat <= 1e-4f)
      return x;
    float drive = 1.0f + sat * 5.0f;
    float norm = cast(float)(1.0 / tanh(cast(double)drive));
    // Slight asymmetry for warm even+odd tape harmonics
    float biased = x * drive + 0.08f * sat * x * x;
    return cast(float)tanh(cast(double)biased) * norm;
  }

  float d_kasset_norm_to_division_beats(double norm) nothrow @nogc @safe {
    int idx = clampVal(cast(int)(norm * 15.0 + 0.5), 0, 15);
    return kKassetDivisions[idx];
  }

  KassetDspState* d_kasset_create(double sample_rate) nothrow @nogc @trusted {
    auto s = cast(KassetDspState*)calloc(1, KassetDspState.sizeof);
    if (s is null)
      return null;
    s.sample_rate = sample_rate > 0.0 ? sample_rate : 44100.0;
    s.buf_l = cast(float*)calloc(kKassetBufSize, float.sizeof);
    s.buf_r = cast(float*)calloc(kKassetBufSize, float.sizeof);
    foreach (i; 0 .. kKassetTotalParams)
      s.params[i] = kDefaultKassetParams[i];
    s.enabled = true;
    return s;
  }

  void d_kasset_destroy(KassetDspState* state) nothrow @nogc @trusted {
    if (state !is null) {
      if (state.buf_l !is null)
        free(state.buf_l);
      if (state.buf_r !is null)
        free(state.buf_r);
      free(state);
    }
  }

  void d_kasset_reset(KassetDspState* state) nothrow @nogc @trusted {
    if (state !is null)
      state.reset();
  }

  void d_kasset_set_parameter(KassetDspState* state, uint id, double value) nothrow @nogc @safe {
    if (state is null || id >= kKassetTotalParams)
      return;
    state.params[id] = clampVal(value, 0.0, 1.0);
    if (id == KassetParamId.PARAM_ENABLE)
      state.enabled = (value >= 0.5);
  }

  double d_kasset_get_parameter(const KassetDspState* state, uint id) nothrow @nogc @safe {
    return (state !is null && id < kKassetTotalParams) ? state.params[id] : 0.0;
  }

  void d_kasset_process(KassetDspState* state, const(float)* in_l, const(
      float)* in_r, float* out_l, float* out_r, int num_samples, double sample_rate,
      double tempo) nothrow @nogc @trusted {
    if (state is null || num_samples <= 0)
      return;

    if (!state.enabled || state.buf_l is null || state.buf_r is null) {
      foreach (i; 0 .. num_samples) {
        out_l[i] = in_l !is null ? in_l[i] : 0.0f;
        out_r[i] = in_r !is null ? in_r[i] : 0.0f;
      }
      return;
    }

    double sr = sample_rate > 0.0 ? sample_rate : state.sample_rate;
    state.sample_rate = sr;
    float sr_f = cast(float)sr;
    double bpm = tempo > 1.0 ? tempo : 120.0;

    int mode = clampVal(cast(int)(state.params[KassetParamId.PARAM_MODE] * 2.0 + 0.5),
        0, 2);
    bool sync = state.params[KassetParamId.PARAM_SYNC] >= 0.5;
    double time_l_norm = state.params[KassetParamId.PARAM_TIME_L];
    double time_r_norm = state.params[KassetParamId.PARAM_TIME_R];

    double delay_l_ms, delay_r_ms;
    if (sync) {
      delay_l_ms = cast(double)d_kasset_norm_to_division_beats(time_l_norm) * 60000.0 / bpm;
      delay_r_ms = cast(double)d_kasset_norm_to_division_beats(time_r_norm) * 60000.0 / bpm;
    } else {
      delay_l_ms = pow(2000.0, time_l_norm);
      delay_r_ms = pow(2000.0, time_r_norm);
    }

    double base_delay_l = clampVal(delay_l_ms * 0.001 * sr, 1.0,
        cast(double)(kKassetBufSize - 1024));
    double base_delay_r = clampVal(delay_r_ms * 0.001 * sr, 1.0,
        cast(double)(kKassetBufSize - 1024));

    float feedback = clampVal(cast(float)state.params[KassetParamId
        .PARAM_FEEDBACK], 0.0f, 0.95f);
    float saturation = cast(float)state.params[KassetParamId.PARAM_SATURATION];
    float wow = cast(float)state.params[KassetParamId.PARAM_WOW];
    float flutter = cast(float)state.params[KassetParamId.PARAM_FLUTTER];
    float diffusion = cast(float)state.params[KassetParamId.PARAM_DIFFUSION];
    float hp_norm = cast(float)state.params[KassetParamId.PARAM_HP_FREQ];
    float lp_norm = cast(float)state.params[KassetParamId.PARAM_LP_FREQ];
    float res_norm = cast(float)state.params[KassetParamId.PARAM_FILTER_RES];
    float ducking = cast(float)state.params[KassetParamId.PARAM_DUCKING];
    float mix = cast(float)state.params[KassetParamId.PARAM_MIX];

    // Configure resonant HP/LP biquad filters
    float hp_freq = 20.0f * cast(float)pow(100.0, cast(double)hp_norm);
    float lp_freq = 1000.0f * cast(float)pow(20.0, cast(double)lp_norm);
    float q = 0.707f + res_norm * 5.0f;
    bool use_hp = hp_norm > 0.01f;
    bool use_lp = lp_norm < 0.99f;
    if (use_hp) {
      state.hp_l.setParams(BiquadFilter.Type.HIGHPASS, hp_freq, q, 0.0f, sr_f);
      state.hp_r.setParams(BiquadFilter.Type.HIGHPASS, hp_freq, q, 0.0f, sr_f);
    }
    if (use_lp) {
      state.lp_l.setParams(BiquadFilter.Type.LOWPASS, lp_freq, q, 0.0f, sr_f);
      state.lp_r.setParams(BiquadFilter.Type.LOWPASS, lp_freq, q, 0.0f, sr_f);
    }

    double wow_inc = 0.55 / sr;
    double flut_inc = 6.8 / sr;
    double wow_depth = cast(double)wow * 0.006 * sr; // up to +/- 6 ms
    double flut_depth = cast(double)flutter * 0.0015 * sr; // up to +/- 1.5 ms

    float duck_atk = 1.0f - cast(float)exp(-1.0 / (0.005 * sr));
    float duck_rel = 1.0f - cast(float)exp(-1.0 / (0.120 * sr));

    foreach (i; 0 .. num_samples) {
      float dry_l = in_l !is null ? in_l[i] : 0.0f;
      float dry_r = in_r !is null ? in_r[i] : 0.0f;

      // Wow & flutter LFO modulation
      double mod_l = 0.0, mod_r = 0.0;
      if (wow > 1e-4f || flutter > 1e-4f) {
        mod_l = wow_depth * sin(2.0 * pi * state.wow_phase) + flut_depth * sin(
            2.0 * pi * state.flutter_phase);
        mod_r = wow_depth * sin(2.0 * pi * (state.wow_phase + 0.25)) + flut_depth *
          sin(2.0 * pi * (state.flutter_phase + 0.37));
        state.wow_phase += wow_inc;
        if (state.wow_phase >= 1.0)
          state.wow_phase -= 1.0;
        state.flutter_phase += flut_inc;
        if (state.flutter_phase >= 1.0)
          state.flutter_phase -= 1.0;
      }

      float del_l = readDelayHermite(state.buf_l, state.write_pos, base_delay_l + mod_l);
      float del_r = readDelayHermite(state.buf_r, state.write_pos, base_delay_r + mod_r);

      // Tape saturation on wet tap
      float tap_l = tapeSaturate(del_l, saturation);
      float tap_r = tapeSaturate(del_r, saturation);

      // Feedback filtering (resonant HP/LP)
      float fb_l = tap_l;
      float fb_r = tap_r;
      if (use_hp) {
        fb_l = state.hp_l.process(fb_l);
        fb_r = state.hp_r.process(fb_r);
      }
      if (use_lp) {
        fb_l = state.lp_l.process(fb_l);
        fb_r = state.lp_r.process(fb_r);
      }

      // Feedback diffusion network (2 cascaded allpasses per channel)
      if (diffusion > 1e-4f) {
        float g = diffusion * 0.65f;
        float d_l = state.diff2_l.process(state.diff1_l.process(fb_l, g), g);
        float d_r = state.diff2_r.process(state.diff1_r.process(fb_r, g), g);
        fb_l = fb_l * (1.0f - diffusion) + d_l * diffusion;
        fb_r = fb_r * (1.0f - diffusion) + d_r * diffusion;
      }

      // Write into circular buffers according to routing mode
      float wet_l, wet_r;
      if (mode == 0) { // Stereo
        state.buf_l[state.write_pos] = dry_l + fb_l * feedback;
        state.buf_r[state.write_pos] = dry_r + fb_r * feedback;
        wet_l = tap_l;
        wet_r = tap_r;
      } else if (mode == 1) { // Ping-Pong
        state.buf_l[state.write_pos] = dry_l + fb_r * feedback;
        state.buf_r[state.write_pos] = dry_r + fb_l * feedback;
        wet_l = tap_l;
        wet_r = tap_r;
      } else { // Mid-Side
        float mid_in = (dry_l + dry_r) * 0.5f;
        float side_in = (dry_l - dry_r) * 0.5f;
        state.buf_l[state.write_pos] = mid_in + fb_l * feedback;
        state.buf_r[state.write_pos] = side_in + fb_r * feedback;
        wet_l = tap_l + tap_r;
        wet_r = tap_l - tap_r;
      }

      // Dry-signal ducking
      float dry_peak = cast(float)fabs(dry_l) > cast(float)fabs(dry_r) ? cast(float)fabs(
          dry_l) : cast(float)fabs(dry_r);
      float coef = dry_peak > state.duck_env ? duck_atk : duck_rel;
      state.duck_env += coef * (dry_peak - state.duck_env);
      if (ducking > 1e-4f) {
        float duck_gain = 1.0f / (1.0f + state.duck_env * ducking * 12.0f);
        wet_l *= duck_gain;
        wet_r *= duck_gain;
      }

      out_l[i] = dry_l * (1.0f - mix) + wet_l * mix;
      out_r[i] = dry_r * (1.0f - mix) + wet_r * mix;

      state.write_pos = (state.write_pos + 1) & kKassetBufMask;
    }
  }

}
