module engine.effects.builtin_flare;

import core.stdc.math : atanf, cosf, expf, fabsf, floorf, powf, sinf, tanhf;
import engine.core.biquad_filter : BiquadFilter;
import engine.core.math : clampVal, pi;

extern (C++,"hibiki") {

  enum kFlareTotalParams = 22;
  enum kFlareFirTaps = 25;
  enum kFlareFirHalf = 12; // (25 - 1) / 2
  enum kFlareMaxDryDelay = 32;

  enum FlareParamId : uint {
    PARAM_ROUTING = 0,
    PARAM_OVERSAMPLE = 1,
    PARAM_STAGE1_TYPE = 2,
    PARAM_STAGE1_DRIVE = 3,
    PARAM_STAGE1_BIAS = 4,
    PARAM_STAGE1_MIX = 5,
    PARAM_STAGE2_TYPE = 6,
    PARAM_STAGE2_DRIVE = 7,
    PARAM_STAGE2_BIAS = 8,
    PARAM_STAGE2_MIX = 9,
    PARAM_STAGE3_TYPE = 10,
    PARAM_STAGE3_DRIVE = 11,
    PARAM_STAGE3_BIAS = 12,
    PARAM_STAGE3_MIX = 13,
    PARAM_XOVER_LOW = 14,
    PARAM_XOVER_HIGH = 15,
    PARAM_FEEDBACK = 16,
    PARAM_FB_FREQ = 17,
    PARAM_FB_RES = 18,
    PARAM_OUTPUT_GAIN = 19,
    PARAM_DRY_WET = 20,
    PARAM_ENABLE = 21,
  }

  struct HalfbandFir {
    float[kFlareFirTaps] buf = 0.0f;
    int pos = 0;

    void reset() nothrow @nogc @safe {
      foreach (i; 0 .. kFlareFirTaps)
        buf[i] = 0.0f;
      pos = 0;
    }

    pragma(inline, true) float process(float x, const(float)* coeffs) nothrow @nogc @trusted {
      buf[pos] = x;
      float acc = 0.0f;
      int idx = pos;
      foreach (k; 0 .. kFlareFirTaps) {
        acc += coeffs[k] * buf[idx];
        idx -= 1;
        if (idx < 0)
          idx = kFlareFirTaps - 1;
      }
      pos += 1;
      if (pos >= kFlareFirTaps)
        pos = 0;
      return acc;
    }
  }

  // Linkwitz-Riley 4th-order (cascaded 2x Butterworth) crossover per channel.
  struct Lr4Band {
    BiquadFilter lp1, lp2;
    BiquadFilter hp1, hp2;

    void setFreq(float freq_hz, float sr) nothrow @nogc @trusted {
      const float q = 0.70710678f;
      const float f = clampVal(freq_hz, 20.0f, sr * 0.45f);
      lp1.setParams(BiquadFilter.Type.LOWPASS, f, q, 0.0f, sr);
      lp2.setParams(BiquadFilter.Type.LOWPASS, f, q, 0.0f, sr);
      hp1.setParams(BiquadFilter.Type.HIGHPASS, f, q, 0.0f, sr);
      hp2.setParams(BiquadFilter.Type.HIGHPASS, f, q, 0.0f, sr);
    }

    void reset() nothrow @nogc @safe {
      lp1.reset();
      lp2.reset();
      hp1.reset();
      hp2.reset();
    }

    void split(float x, out float low, out float high) nothrow @nogc @safe {
      low = lp2.process(lp1.process(x));
      high = hp2.process(hp1.process(x));
    }
  }

  private float evalCurveRaw(int curve, float u) nothrow @nogc @trusted {
    switch (curve) {
    case 0: // Soft Clip
      return tanhf(u);
    case 1: // Tube Bias (asymmetric warm tube)
      if (u >= 0.0f)
        return tanhf(u * 1.2f);
      return tanhf(u * 0.8f) / (1.0f + 0.3f * u * u);
    case 2: // Tape
      return (2.0f / cast(float)pi) * atanf(u * 1.5f + 0.15f * u * u);
    case 3: // Hard Clip
      return clampVal(u, -1.0f, 1.0f);
    case 4: // Wavefold
      return sinf(u * (cast(float)pi * 0.5f));
    case 5: { // Bit/Rectify
        float q = floorf(u * 8.0f + 0.5f) / 8.0f;
        float rect = (u >= 0.0f) ? q : -0.35f * q;
        return clampVal(rect, -1.0f, 1.0f);
      }
    case 6: // Diode
      if (u >= 0.0f)
        return 1.0f - expf(-u * 2.0f);
      return -(1.0f - expf(u * 1.5f)) * 0.85f;
    default:
      return tanhf(u);
    }
  }

  private float processStage(float x, int curve, float drive_lin, float bias, float mix) nothrow @nogc @trusted {
    if (mix <= 1e-6f)
      return x;
    const float b_off = bias * 0.5f;
    const float dc = evalCurveRaw(curve, b_off);
    const float wet = evalCurveRaw(curve, x * drive_lin + b_off) - dc;
    return x * (1.0f - mix) + wet * mix;
  }

  struct FlareDspState {
    double[kFlareTotalParams] params = 0.0;
    float[kFlareFirTaps] fir_coeffs = 0.0f;
    double sample_rate = 44100.0;
    int last_os_factor = 1;
    bool enabled = true;

    // 2x outer and 4x inner polyphase FIR filters (L & R)
    HalfbandFir[2] up2;
    HalfbandFir[2] down2;
    HalfbandFir[2] up4;
    HalfbandFir[2] down4;

    // 3-band Linkwitz-Riley crossovers (L & R)
    Lr4Band[2] xover_lo;
    Lr4Band[2] xover_hi;

    // Feedback resonant filter and previous sample (L & R)
    BiquadFilter[2] fb_filter;
    float[2] fb_prev = 0.0f;

    // Dry delay line for latency-compensated dry/wet mix
    float[kFlareMaxDryDelay][2] dry_delay;
    int dry_pos = 0;

    void initFirCoeffs() nothrow @nogc @trusted {
      double sum = 0.0;
      foreach (n; 0 .. kFlareFirTaps) {
        int k = cast(int)n - kFlareFirHalf;
        double h = (k == 0) ? 0.5 : (sinf(cast(float)(pi * 0.5 * k)) / (pi * k));
        double w = 0.42 - 0.5 * cosf(
            cast(float)(2.0 * pi * n / (kFlareFirTaps - 1))) + 0.08 * cosf(
            cast(float)(4.0 * pi * n / (kFlareFirTaps - 1)));
        double val = h * w;
        fir_coeffs[n] = cast(float)val;
        sum += val;
      }
      if (sum > 1e-9) {
        foreach (n; 0 .. kFlareFirTaps)
          fir_coeffs[n] = cast(float)(fir_coeffs[n] / sum);
      }
    }

    void resetDsp() nothrow @nogc @safe {
      foreach (ch; 0 .. 2) {
        up2[ch].reset();
        down2[ch].reset();
        up4[ch].reset();
        down4[ch].reset();
        xover_lo[ch].reset();
        xover_hi[ch].reset();
        fb_filter[ch].reset();
        fb_prev[ch] = 0.0f;
        foreach (i; 0 .. kFlareMaxDryDelay)
          dry_delay[ch][i] = 0.0f;
      }
      dry_pos = 0;
    }

    void reset() nothrow @nogc @trusted {
      initFirCoeffs();
      params[FlareParamId.PARAM_ROUTING] = 0.0; // Single
      params[FlareParamId.PARAM_OVERSAMPLE] = 0.0; // 1x
      params[FlareParamId.PARAM_STAGE1_TYPE] = 0.0; // Soft Clip
      params[FlareParamId.PARAM_STAGE1_DRIVE] = 0.35;
      params[FlareParamId.PARAM_STAGE1_BIAS] = 0.5;
      params[FlareParamId.PARAM_STAGE1_MIX] = 1.0;
      params[FlareParamId.PARAM_STAGE2_TYPE] = 0.0;
      params[FlareParamId.PARAM_STAGE2_DRIVE] = 0.25;
      params[FlareParamId.PARAM_STAGE2_BIAS] = 0.5;
      params[FlareParamId.PARAM_STAGE2_MIX] = 0.5;
      params[FlareParamId.PARAM_STAGE3_TYPE] = 0.0;
      params[FlareParamId.PARAM_STAGE3_DRIVE] = 0.25;
      params[FlareParamId.PARAM_STAGE3_BIAS] = 0.5;
      params[FlareParamId.PARAM_STAGE3_MIX] = 0.5;
      params[FlareParamId.PARAM_XOVER_LOW] = 0.35;
      params[FlareParamId.PARAM_XOVER_HIGH] = 0.5;
      params[FlareParamId.PARAM_FEEDBACK] = 0.0;
      params[FlareParamId.PARAM_FB_FREQ] = 0.5;
      params[FlareParamId.PARAM_FB_RES] = 0.2;
      params[FlareParamId.PARAM_OUTPUT_GAIN] = 0.5; // 0 dB
      params[FlareParamId.PARAM_DRY_WET] = 1.0;
      params[FlareParamId.PARAM_ENABLE] = 1.0;
      enabled = true;
      last_os_factor = 1;
      resetDsp();
    }

    int oversampleFactor() const nothrow @nogc @safe {
      double v = params[FlareParamId.PARAM_OVERSAMPLE];
      if (v >= 0.75)
        return 4;
      if (v >= 0.25)
        return 2;
      return 1;
    }

    int latencySamples() const nothrow @nogc @safe {
      if (!enabled)
        return 0;
      int os = oversampleFactor();
      if (os == 4)
        return kFlareFirHalf + kFlareFirHalf / 2; // 18 samples
      if (os == 2)
        return kFlareFirHalf; // 12 samples
      return 0;
    }

    void processCoreSample(float x_l, float x_r, out float y_l, out float y_r,
        int routing, int c1, float d1, float b1, float m1, int c2, float d2, float b2,
        float m2, int c3, float d3, float b3, float m3, float fb_amt) nothrow @nogc @trusted {
      switch (routing) {
      case 0: // Single
        y_l = processStage(x_l, c1, d1, b1, m1);
        y_r = processStage(x_r, c1, d1, b1, m1);
        break;
      case 1: { // Serial
          float l = processStage(x_l, c1, d1, b1, m1);
          l = processStage(l, c2, d2, b2, m2);
          y_l = processStage(l, c3, d3, b3, m3);
          float r = processStage(x_r, c1, d1, b1, m1);
          r = processStage(r, c2, d2, b2, m2);
          y_r = processStage(r, c3, d3, b3, m3);
          break;
        }
      case 2: { // Parallel
          float l1 = processStage(x_l, c1, d1, b1, m1);
          float l2 = processStage(x_l, c2, d2, b2, m2);
          float l3 = processStage(x_l, c3, d3, b3, m3);
          y_l = (l1 + l2 + l3) * (1.0f / 3.0f);
          float r1 = processStage(x_r, c1, d1, b1, m1);
          float r2 = processStage(x_r, c2, d2, b2, m2);
          float r3 = processStage(x_r, c3, d3, b3, m3);
          y_r = (r1 + r2 + r3) * (1.0f / 3.0f);
          break;
        }
      case 3: { // 3-Band Multiband
          float lo_l, rest_l, mid_l, hi_l;
          xover_lo[0].split(x_l, lo_l, rest_l);
          xover_hi[0].split(rest_l, mid_l, hi_l);
          y_l = processStage(lo_l, c1, d1, b1, m1) + processStage(mid_l, c2, d2,
              b2, m2) + processStage(hi_l, c3, d3, b3, m3);

          float lo_r, rest_r, mid_r, hi_r;
          xover_lo[1].split(x_r, lo_r, rest_r);
          xover_hi[1].split(rest_r, mid_r, hi_r);
          y_r = processStage(lo_r, c1, d1, b1, m1) + processStage(mid_r, c2, d2,
              b2, m2) + processStage(hi_r, c3, d3, b3, m3);
          break;
        }
      case 4: { // Mid/Side
          float mid = (x_l + x_r) * 0.5f;
          float side = (x_l - x_r) * 0.5f;
          mid = processStage(mid, c1, d1, b1, m1);
          side = processStage(side, c2, d2, b2, m2);
          y_l = processStage(mid + side, c3, d3, b3, m3);
          y_r = processStage(mid - side, c3, d3, b3, m3);
          break;
        }
      case 5: { // Feedback
          float fl = fb_filter[0].process(fb_prev[0]) * fb_amt;
          float fr = fb_filter[1].process(fb_prev[1]) * fb_amt;
          float l = processStage(x_l + fl, c1, d1, b1, m1);
          l = processStage(l, c2, d2, b2, m2);
          l = tanhf(l); // safety limit in feedback loop
          fb_prev[0] = l;
          y_l = l;

          float r = processStage(x_r + fr, c1, d1, b1, m1);
          r = processStage(r, c2, d2, b2, m2);
          r = tanhf(r);
          fb_prev[1] = r;
          y_r = r;
          break;
        }
      default:
        y_l = processStage(x_l, c1, d1, b1, m1);
        y_r = processStage(x_r, c1, d1, b1, m1);
        break;
      }
    }
  }

  FlareDspState* d_flare_create() nothrow @nogc @trusted {
    import core.stdc.stdlib : malloc;

    auto s = cast(FlareDspState*)malloc(FlareDspState.sizeof);
    if (s !is null) {
      *s = FlareDspState.init;
      s.reset();
    }
    return s;
  }

  void d_flare_destroy(FlareDspState* state) nothrow @nogc @trusted {
    import core.stdc.stdlib : free;

    if (state !is null)
      free(state);
  }

  void d_flare_reset(FlareDspState* state) nothrow @nogc @trusted {
    if (state !is null)
      state.reset();
  }

  void d_flare_set_parameter(FlareDspState* state, uint id, double value) nothrow @nogc @safe {
    if (state is null || id >= kFlareTotalParams)
      return;
    state.params[id] = clampVal(value, 0.0, 1.0);
    if (id == FlareParamId.PARAM_ENABLE)
      state.enabled = state.params[id] >= 0.5;
  }

  double d_flare_get_parameter(const(FlareDspState)* state, uint id) nothrow @nogc @safe {
    if (state is null || id >= kFlareTotalParams)
      return 0.0;
    return state.params[id];
  }

  int d_flare_get_latency_samples(const(FlareDspState)* state) nothrow @nogc @safe {
    if (state is null)
      return 0;
    return state.latencySamples();
  }

  void d_flare_process(FlareDspState* state, const(float)* in_l, const(
      float)* in_r, float* out_l, float* out_r, int num_samples, double sample_rate) nothrow @nogc @trusted {
    if (state is null || out_l is null || out_r is null || num_samples <= 0)
      return;

    if (!state.enabled) {
      if (in_l !is null && in_l !is out_l)
        out_l[0 .. num_samples] = in_l[0 .. num_samples];
      if (in_r !is null && in_r !is out_r)
        out_r[0 .. num_samples] = in_r[0 .. num_samples];
      return;
    }

    const int os = state.oversampleFactor();
    if (os != state.last_os_factor || sample_rate != state.sample_rate) {
      state.sample_rate = sample_rate;
      state.last_os_factor = os;
      state.resetDsp();
    }

    const float eff_sr = cast(float)(sample_rate * os);
    const int routing = clampVal(
        cast(int)(state.params[FlareParamId.PARAM_ROUTING] * 5.0 + 0.5), 0, 5);
    const int c1 = clampVal(cast(int)(state.params[FlareParamId.PARAM_STAGE1_TYPE] * 6.0 + 0.5),
        0, 6);
    const float d1 = powf(10.0f,
        cast(float)(state.params[FlareParamId.PARAM_STAGE1_DRIVE] * 36.0) / 20.0f);
    const float b1 = cast(float)(state.params[FlareParamId.PARAM_STAGE1_BIAS] * 2.0 - 1.0);
    const float m1 = cast(float)state.params[FlareParamId.PARAM_STAGE1_MIX];

    const int c2 = clampVal(cast(int)(state.params[FlareParamId.PARAM_STAGE2_TYPE] * 6.0 + 0.5),
        0, 6);
    const float d2 = powf(10.0f,
        cast(float)(state.params[FlareParamId.PARAM_STAGE2_DRIVE] * 36.0) / 20.0f);
    const float b2 = cast(float)(state.params[FlareParamId.PARAM_STAGE2_BIAS] * 2.0 - 1.0);
    const float m2 = cast(float)state.params[FlareParamId.PARAM_STAGE2_MIX];

    const int c3 = clampVal(cast(int)(state.params[FlareParamId.PARAM_STAGE3_TYPE] * 6.0 + 0.5),
        0, 6);
    const float d3 = powf(10.0f,
        cast(float)(state.params[FlareParamId.PARAM_STAGE3_DRIVE] * 36.0) / 20.0f);
    const float b3 = cast(float)(state.params[FlareParamId.PARAM_STAGE3_BIAS] * 2.0 - 1.0);
    const float m3 = cast(float)state.params[FlareParamId.PARAM_STAGE3_MIX];

    const float xlo = 20.0f * powf(50.0f, cast(float)state.params[FlareParamId
        .PARAM_XOVER_LOW]);
    const float xhi = 500.0f * powf(24.0f, cast(float)state.params[FlareParamId
        .PARAM_XOVER_HIGH]);
    if (routing == 3) {
      state.xover_lo[0].setFreq(xlo, eff_sr);
      state.xover_lo[1].setFreq(xlo, eff_sr);
      state.xover_hi[0].setFreq(xhi, eff_sr);
      state.xover_hi[1].setFreq(xhi, eff_sr);
    }

    const float fb_amt = cast(float)(state.params[FlareParamId.PARAM_FEEDBACK] * 0.92);
    const float fb_freq = 40.0f * powf(400.0f, cast(float)state.params[FlareParamId
        .PARAM_FB_FREQ]);
    const float fb_q = 0.5f + cast(float)(state.params[FlareParamId.PARAM_FB_RES] * 9.5);
    if (routing == 5) {
      state.fb_filter[0].setParams(BiquadFilter.Type.BANDPASS, fb_freq, fb_q, 0.0f,
          eff_sr);
      state.fb_filter[1].setParams(BiquadFilter.Type.BANDPASS, fb_freq, fb_q, 0.0f,
          eff_sr);
    }

    const float out_gain = powf(10.0f, cast(float)(
        (state.params[FlareParamId.PARAM_OUTPUT_GAIN] - 0.5) * 48.0) / 20.0f);
    const float wet_mix = cast(float)state.params[FlareParamId.PARAM_DRY_WET];
    const float dry_mix = 1.0f - wet_mix;
    const int lat = state.latencySamples();

    foreach (i; 0 .. num_samples) {
      const float xl = in_l !is null ? in_l[i] : 0.0f;
      const float xr = in_r !is null ? in_r[i] : xl;

      // Latency-aligned dry sample
      state.dry_delay[0][state.dry_pos] = xl;
      state.dry_delay[1][state.dry_pos] = xr;
      int rd = state.dry_pos - lat;
      if (rd < 0)
        rd += kFlareMaxDryDelay;
      const float dry_l = state.dry_delay[0][rd];
      const float dry_r = state.dry_delay[1][rd];
      state.dry_pos = (state.dry_pos + 1) & (kFlareMaxDryDelay - 1);

      float wl = 0.0f;
      float wr = 0.0f;

      if (os == 1) {
        state.processCoreSample(xl, xr, wl, wr, routing, c1, d1, b1, m1, c2,
            d2, b2, m2, c3, d3, b3, m3, fb_amt);
      } else if (os == 2) {
        float u0_l = state.up2[0].process(xl * 2.0f, state.fir_coeffs.ptr);
        float u0_r = state.up2[1].process(xr * 2.0f, state.fir_coeffs.ptr);
        float u1_l = state.up2[0].process(0.0f, state.fir_coeffs.ptr);
        float u1_r = state.up2[1].process(0.0f, state.fir_coeffs.ptr);

        float v0_l, v0_r, v1_l, v1_r;
        state.processCoreSample(u0_l, u0_r, v0_l, v0_r, routing, c1, d1, b1,
            m1, c2, d2, b2, m2, c3, d3, b3, m3, fb_amt);
        state.processCoreSample(u1_l, u1_r, v1_l, v1_r, routing, c1, d1, b1,
            m1, c2, d2, b2, m2, c3, d3, b3, m3, fb_amt);

        wl = state.down2[0].process(v0_l, state.fir_coeffs.ptr);
        wr = state.down2[1].process(v0_r, state.fir_coeffs.ptr);
        cast(void)state.down2[0].process(v1_l, state.fir_coeffs.ptr);
        cast(void)state.down2[1].process(v1_r, state.fir_coeffs.ptr);
      } else { // 4x (2x outer -> 2x inner -> core -> 2x inner down -> 2x outer down)
        float[2] s2_l, s2_r;
        s2_l[0] = state.up2[0].process(xl * 2.0f, state.fir_coeffs.ptr);
        s2_r[0] = state.up2[1].process(xr * 2.0f, state.fir_coeffs.ptr);
        s2_l[1] = state.up2[0].process(0.0f, state.fir_coeffs.ptr);
        s2_r[1] = state.up2[1].process(0.0f, state.fir_coeffs.ptr);

        float[2] d2_l, d2_r;
        foreach (k; 0 .. 2) {
          float q0_l = state.up4[0].process(s2_l[k] * 2.0f, state.fir_coeffs.ptr);
          float q0_r = state.up4[1].process(s2_r[k] * 2.0f, state.fir_coeffs.ptr);
          float q1_l = state.up4[0].process(0.0f, state.fir_coeffs.ptr);
          float q1_r = state.up4[1].process(0.0f, state.fir_coeffs.ptr);

          float p0_l, p0_r, p1_l, p1_r;
          state.processCoreSample(q0_l, q0_r, p0_l, p0_r, routing, c1, d1, b1,
              m1, c2, d2, b2, m2, c3, d3, b3, m3, fb_amt);
          state.processCoreSample(q1_l, q1_r, p1_l, p1_r, routing, c1, d1, b1,
              m1, c2, d2, b2, m2, c3, d3, b3, m3, fb_amt);

          d2_l[k] = state.down4[0].process(p0_l, state.fir_coeffs.ptr);
          d2_r[k] = state.down4[1].process(p0_r, state.fir_coeffs.ptr);
          cast(void)state.down4[0].process(p1_l, state.fir_coeffs.ptr);
          cast(void)state.down4[1].process(p1_r, state.fir_coeffs.ptr);
        }

        wl = state.down2[0].process(d2_l[0], state.fir_coeffs.ptr);
        wr = state.down2[1].process(d2_r[0], state.fir_coeffs.ptr);
        cast(void)state.down2[0].process(d2_l[1], state.fir_coeffs.ptr);
        cast(void)state.down2[1].process(d2_r[1], state.fir_coeffs.ptr);
      }

      out_l[i] = (dry_l * dry_mix + wl * wet_mix) * out_gain;
      out_r[i] = (dry_r * dry_mix + wr * wet_mix) * out_gain;
    }
  }
}
