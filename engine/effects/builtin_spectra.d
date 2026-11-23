module engine.effects.builtin_spectra;

import core.stdc.math : fabsf, log10, log10f, pow, tan;
import engine.core.math : clampVal, pi;

extern (C++,"hibiki") {

  enum kSpectraTotalParams = 3;
  enum kSpectraShortTermBlocks = 30; // 30 * 100 ms = 3.0 s
  enum kSpectraMomentaryBlocks = 4; // 4 * 100 ms = 400 ms

  enum SpectraParamId : uint {
    PARAM_FREEZE = 0,
    PARAM_RESET = 1,
    PARAM_ENABLE = 2,
  }

  struct KWeightBiquad {
    double b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0;
    double x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0;

    void resetState() nothrow @nogc @safe {
      x1 = 0.0;
      x2 = 0.0;
      y1 = 0.0;
      y2 = 0.0;
    }

    pragma(inline, true) double process(double x) nothrow @nogc @safe {
      double y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
      x2 = x1;
      x1 = x;
      y2 = y1;
      y1 = y;
      return y;
    }
  }

  struct SpectraDspState {
    double[kSpectraTotalParams] params = 0.0;
    double sample_rate = 0.0;
    bool enabled = true;

    KWeightBiquad[2] pre_shelf;
    KWeightBiquad[2] rlb_hp;

    // 100 ms block ring buffer for Momentary (400 ms) & Short-Term (3 s) LUFS
    double[kSpectraShortTermBlocks] block_energy = 0.0;
    int block_write = 0;
    int blocks_filled = 0;
    double cur_block_sum = 0.0;
    int cur_block_samples = 0;

    // Integrated LUFS (absolute-gated > -70 LUFS)
    double integ_energy_sum = 0.0;
    long integ_block_count = 0;

    // 4x cubic Hermite true-peak detector history
    float[4][2] tp_hist;
    float true_peak_lin = 0.0f;

    // Published meter readings
    float momentary_lufs = -100.0f;
    float short_term_lufs = -100.0f;
    float integrated_lufs = -100.0f;
    float true_peak_db = -100.0f;

    void setupKWeighting(double fs) nothrow @nogc @trusted {
      if (fs < 1000.0)
        fs = 48000.0;
      sample_rate = fs;

      // Stage 1: ITU-R BS.1770-4 pre-filter high shelf
      const double db = 3.999843853973347;
      const double f0 = 1681.974450955533;
      const double q = 0.7071752369554196;
      const double vh = pow(10.0, db / 20.0);
      const double vb = pow(vh, 0.4996667741545416);
      const double k1 = tan(pi * f0 / fs);
      const double a0_1 = 1.0 + k1 / q + k1 * k1;

      // Stage 2: RLB high-pass filter
      const double f0_2 = 38.13547087602444;
      const double q_2 = 0.5003270373238773;
      const double k2 = tan(pi * f0_2 / fs);
      const double a0_2 = 1.0 + k2 / q_2 + k2 * k2;

      foreach (ch; 0 .. 2) {
        pre_shelf[ch].b0 = (vh + vb * k1 / q + k1 * k1) / a0_1;
        pre_shelf[ch].b1 = 2.0 * (k1 * k1 - vh) / a0_1;
        pre_shelf[ch].b2 = (vh - vb * k1 / q + k1 * k1) / a0_1;
        pre_shelf[ch].a1 = 2.0 * (k1 * k1 - 1.0) / a0_1;
        pre_shelf[ch].a2 = (1.0 - k1 / q + k1 * k1) / a0_1;
        pre_shelf[ch].resetState();

        rlb_hp[ch].b0 = 1.0 / a0_2;
        rlb_hp[ch].b1 = -2.0 / a0_2;
        rlb_hp[ch].b2 = 1.0 / a0_2;
        rlb_hp[ch].a1 = 2.0 * (k2 * k2 - 1.0) / a0_2;
        rlb_hp[ch].a2 = (1.0 - k2 / q_2 + k2 * k2) / a0_2;
        rlb_hp[ch].resetState();
      }
    }

    void resetMeters() nothrow @nogc @safe {
      foreach (i; 0 .. kSpectraShortTermBlocks)
        block_energy[i] = 0.0;
      block_write = 0;
      blocks_filled = 0;
      cur_block_sum = 0.0;
      cur_block_samples = 0;
      integ_energy_sum = 0.0;
      integ_block_count = 0;
      foreach (ch; 0 .. 2) {
        pre_shelf[ch].resetState();
        rlb_hp[ch].resetState();
        foreach (k; 0 .. 4)
          tp_hist[ch][k] = 0.0f;
      }
      true_peak_lin = 0.0f;
      momentary_lufs = -100.0f;
      short_term_lufs = -100.0f;
      integrated_lufs = -100.0f;
      true_peak_db = -100.0f;
    }

    void reset() nothrow @nogc @trusted {
      params[SpectraParamId.PARAM_FREEZE] = 0.0;
      params[SpectraParamId.PARAM_RESET] = 0.0;
      params[SpectraParamId.PARAM_ENABLE] = 1.0;
      enabled = true;
      if (sample_rate < 1000.0)
        setupKWeighting(48000.0);
      resetMeters();
    }
  }

  private float catmullRom(float y0, float y1, float y2, float y3, float t) nothrow @nogc @safe {
    const float t2 = t * t;
    const float t3 = t2 * t;
    return 0.5f * ((2.0f * y1) + (-y0 + y2) * t + (
        2.0f * y0 - 5.0f * y1 + 4.0f * y2 - y3) * t2 + (-y0 + 3.0f * y1 - 3.0f * y2 + y3) * t3);
  }

  SpectraDspState* d_spectra_create() nothrow @nogc @trusted {
    import core.stdc.stdlib : malloc;

    auto s = cast(SpectraDspState*)malloc(SpectraDspState.sizeof);
    if (s !is null) {
      *s = SpectraDspState.init;
      s.reset();
    }
    return s;
  }

  void d_spectra_destroy(SpectraDspState* state) nothrow @nogc @trusted {
    import core.stdc.stdlib : free;

    if (state !is null)
      free(state);
  }

  void d_spectra_reset(SpectraDspState* state) nothrow @nogc @trusted {
    if (state !is null)
      state.reset();
  }

  void d_spectra_set_parameter(SpectraDspState* state, uint id, double value) nothrow @nogc @safe {
    if (state is null || id >= kSpectraTotalParams)
      return;
    state.params[id] = clampVal(value, 0.0, 1.0);
    if (id == SpectraParamId.PARAM_ENABLE)
      state.enabled = state.params[id] >= 0.5;
    if (id == SpectraParamId.PARAM_RESET && value >= 0.5)
      state.resetMeters();
  }

  double d_spectra_get_parameter(const(SpectraDspState)* state, uint id) nothrow @nogc @safe {
    if (state is null || id >= kSpectraTotalParams)
      return 0.0;
    return state.params[id];
  }

  float d_spectra_get_momentary_lufs(const(SpectraDspState)* state) nothrow @nogc @safe {
    return state !is null ? state.momentary_lufs : -100.0f;
  }

  float d_spectra_get_short_term_lufs(const(SpectraDspState)* state) nothrow @nogc @safe {
    return state !is null ? state.short_term_lufs : -100.0f;
  }

  float d_spectra_get_integrated_lufs(const(SpectraDspState)* state) nothrow @nogc @safe {
    return state !is null ? state.integrated_lufs : -100.0f;
  }

  float d_spectra_get_true_peak_db(const(SpectraDspState)* state) nothrow @nogc @safe {
    return state !is null ? state.true_peak_db : -100.0f;
  }

  void d_spectra_process(SpectraDspState* state, const(float)* in_l, const(
      float)* in_r, float* out_l, float* out_r, int num_samples, double sample_rate) nothrow @nogc @trusted {
    if (state is null || out_l is null || out_r is null || num_samples <= 0)
      return;

    // Bit-exact audio passthrough
    if (in_l !is null && in_l !is out_l)
      out_l[0 .. num_samples] = in_l[0 .. num_samples];
    if (in_r !is null && in_r !is out_r)
      out_r[0 .. num_samples] = in_r[0 .. num_samples];

    if (!state.enabled || state.params[SpectraParamId.PARAM_FREEZE] >= 0.5)
      return;

    const double fs = sample_rate > 1000.0 ? sample_rate : 48000.0;
    if (state.sample_rate != fs) {
      state.setupKWeighting(fs);
    }

    const int block_len = cast(int)(fs * 0.1 + 0.5); // 100 ms blocks

    foreach (i; 0 .. num_samples) {
      const float xl = out_l[i];
      const float xr = out_r[i];

      // 4x Cubic Hermite True-Peak tracking
      float[2] cur = [xl, xr];
      foreach (ch; 0 .. 2) {
        state.tp_hist[ch][0] = state.tp_hist[ch][1];
        state.tp_hist[ch][1] = state.tp_hist[ch][2];
        state.tp_hist[ch][2] = state.tp_hist[ch][3];
        state.tp_hist[ch][3] = cur[ch];
        const float y0 = state.tp_hist[ch][0];
        const float y1 = state.tp_hist[ch][1];
        const float y2 = state.tp_hist[ch][2];
        const float y3 = state.tp_hist[ch][3];
        float p0 = fabsf(y1);
        float p1 = fabsf(catmullRom(y0, y1, y2, y3, 0.25f));
        float p2 = fabsf(catmullRom(y0, y1, y2, y3, 0.50f));
        float p3 = fabsf(catmullRom(y0, y1, y2, y3, 0.75f));
        float pm = p0;
        if (p1 > pm)
          pm = p1;
        if (p2 > pm)
          pm = p2;
        if (p3 > pm)
          pm = p3;
        if (pm > state.true_peak_lin)
          state.true_peak_lin = pm;
      }

      // K-weighted energy accumulation
      const double kl = state.rlb_hp[0].process(state.pre_shelf[0].process(cast(double)xl));
      const double kr = state.rlb_hp[1].process(state.pre_shelf[1].process(cast(double)xr));
      state.cur_block_sum += kl * kl + kr * kr;
      state.cur_block_samples += 1;

      if (state.cur_block_samples >= block_len) {
        const double block_ms = state.cur_block_sum / cast(double)state
          .cur_block_samples;
        state.cur_block_sum = 0.0;
        state.cur_block_samples = 0;

        state.block_energy[state.block_write] = block_ms;
        state.block_write = (state.block_write + 1) % kSpectraShortTermBlocks;
        if (state.blocks_filled < kSpectraShortTermBlocks)
          state.blocks_filled += 1;

        // Momentary (400 ms = 4 blocks)
        int m_cnt = state.blocks_filled < kSpectraMomentaryBlocks ?
          state.blocks_filled : kSpectraMomentaryBlocks;
        double m_sum = 0.0;
        foreach (k; 0 .. m_cnt) {
          int idx = state.block_write - 1 - k;
          if (idx < 0)
            idx += kSpectraShortTermBlocks;
          m_sum += state.block_energy[idx];
        }
        double m_avg = m_sum / cast(double)m_cnt;
        state.momentary_lufs = m_avg > 1e-12 ? cast(float)(-0.691 + 10.0 * log10(
            m_avg)) : -100.0f;

        // Short-Term (3000 ms = 30 blocks)
        double s_sum = 0.0;
        foreach (k; 0 .. state.blocks_filled) {
          s_sum += state.block_energy[k];
        }
        double s_avg = s_sum / cast(double)state.blocks_filled;
        state.short_term_lufs = s_avg > 1e-12 ? cast(float)(-0.691 + 10.0 * log10(
            s_avg)) : -100.0f;

        // Integrated (absolute gate > -70 LUFS)
        if (block_ms > 1e-7) {
          double block_lufs = -0.691 + 10.0 * log10(block_ms);
          if (block_lufs > -70.0) {
            state.integ_energy_sum += block_ms;
            state.integ_block_count += 1;
            double i_avg = state.integ_energy_sum / cast(double)state
              .integ_block_count;
            state.integrated_lufs = cast(float)(-0.691 + 10.0 * log10(i_avg));
          }
        }
      }
    }

    if (state.true_peak_lin > 1e-6f) {
      state.true_peak_db = 20.0f * log10f(state.true_peak_lin);
    }
  }
}
