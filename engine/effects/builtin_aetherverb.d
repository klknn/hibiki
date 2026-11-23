module engine.effects.builtin_aetherverb;

import core.stdc.math : cos, exp, fabs, floor, sin, sqrt;
import core.stdc.stdlib : calloc, free;
import engine.core.math : clampVal, pi;

extern (C++,"hibiki") {

  enum kAetherTotalParams = 13;
  enum kFdnChannels = 8;
  enum kFdnBufSize = 16384;
  enum kFdnBufMask = kFdnBufSize - 1;
  enum kPreDelayBufSize = 65536;
  enum kPreDelayBufMask = kPreDelayBufSize - 1;
  enum kShimBufSize = 8192;
  enum kShimBufMask = kShimBufSize - 1;
  enum kShimGrain = 2048;

  enum kConvBlock = 256;
  enum kConvFft = 512;
  enum kConvBins = kConvFft / 2 + 1;
  enum kMaxConvParts = 16;

  enum AetherVerbParamId {
    PARAM_MODE = 0,
    PARAM_BLEND = 1,
    PARAM_DECAY = 2,
    PARAM_DAMPING = 3,
    PARAM_SHIMMER = 4,
    PARAM_SHIMMER_PITCH = 5,
    PARAM_FREEZE = 6,
    PARAM_PRE_DELAY = 7,
    PARAM_PRE_DELAY_SYNC = 8,
    PARAM_MOD_DEPTH = 9,
    PARAM_DUCKING = 10,
    PARAM_MIX = 11,
    PARAM_ENABLE = 12,
  }

  __gshared immutable double[kAetherTotalParams] kDefaultAetherParams = [
    0.0, 0.5, 0.7, 0.3, 0.0, 1.0, 0.0, 0.05, 0.0, 0.25, 0.0, 0.4, 1.0
  ];

  __gshared immutable int[kFdnChannels] kFdnBaseDelays = [
    1087, 1283, 1481, 1693, 1901, 2111, 2333, 2557
  ];

  __gshared immutable float[kFdnChannels] kFdnModRates = [
    0.31f, 0.37f, 0.43f, 0.53f, 0.61f, 0.71f, 0.79f, 0.89f
  ];

  __gshared immutable float[8] kPreDelayDivisions = [
    0.0625f, 0.125f, 0.1875f, 0.25f, 0.375f, 0.5f, 0.75f, 1.0f
  ];

  private void fftRadix2F(float* re, float* im, int n, bool inverse) nothrow @nogc @trusted {
    int j = 0;
    for (int i = 1; i < n; ++i) {
      int bit = n >> 1;
      while ((j & bit) != 0) {
        j ^= bit;
        bit >>= 1;
      }
      j ^= bit;
      if (i < j) {
        float tr = re[i];
        re[i] = re[j];
        re[j] = tr;
        float ti = im[i];
        im[i] = im[j];
        im[j] = ti;
      }
    }

    for (int len = 2; len <= n; len <<= 1) {
      double ang = (inverse ? 2.0 * pi : -2.0 * pi) / cast(double)len;
      float wlen_re = cast(float)cos(ang);
      float wlen_im = cast(float)sin(ang);
      int half = len >> 1;
      for (int i = 0; i < n; i += len) {
        float w_re = 1.0f;
        float w_im = 0.0f;
        for (int k = 0; k < half; ++k) {
          int u = i + k;
          int v = u + half;
          float u_re = re[u];
          float u_im = im[u];
          float v_re = re[v] * w_re - im[v] * w_im;
          float v_im = re[v] * w_im + im[v] * w_re;
          re[u] = u_re + v_re;
          im[u] = u_im + v_im;
          re[v] = u_re - v_re;
          im[v] = u_im - v_im;
          float nw_re = w_re * wlen_re - w_im * wlen_im;
          w_im = w_re * wlen_im + w_im * wlen_re;
          w_re = nw_re;
        }
      }
    }

    if (inverse) {
      float inv_n = 1.0f / cast(float)n;
      for (int i = 0; i < n; ++i) {
        re[i] *= inv_n;
        im[i] *= inv_n;
      }
    }
  }

  /// 8-point orthonormal Walsh-Hadamard transform (scaled by 1/sqrt(8)).
  private void hadamard8(float* x) nothrow @nogc @trusted {
    enum float kInvSqrt8 = 0.35355339059f;
    // Stage 1 (stride 1)
    foreach (i; 0 .. 4) {
      int a = i * 2;
      float s = x[a] + x[a + 1];
      float d = x[a] - x[a + 1];
      x[a] = s;
      x[a + 1] = d;
    }
    // Stage 2 (stride 2)
    foreach (b; 0 .. 2) {
      int base = b * 4;
      foreach (k; 0 .. 2) {
        float s = x[base + k] + x[base + k + 2];
        float d = x[base + k] - x[base + k + 2];
        x[base + k] = s;
        x[base + k + 2] = d;
      }
    }
    // Stage 3 (stride 4)
    foreach (k; 0 .. 4) {
      float s = x[k] + x[k + 4];
      float d = x[k] - x[k + 4];
      x[k] = s * kInvSqrt8;
      x[k + 4] = d * kInvSqrt8;
    }
  }

  struct ShimmerChannel {
    float[kShimBufSize] buf = 0.0f;
    int write_pos = 0;
    double phase = 0.0;

    void reset() nothrow @nogc @safe {
      foreach (i; 0 .. kShimBufSize)
        buf[i] = 0.0f;
      write_pos = 0;
      phase = 0.0;
    }

    float readFrac(double delay_samples) nothrow @nogc @safe {
      double rf = cast(double)write_pos - delay_samples;
      int i0 = cast(int)floor(rf);
      float frac = cast(float)(rf - cast(double)i0);
      float s0 = buf[i0 & kShimBufMask];
      float s1 = buf[(i0 + 1) & kShimBufMask];
      return s0 + (s1 - s0) * frac;
    }

    float process(float x, bool octave_up) nothrow @nogc @trusted {
      buf[write_pos] = x;
      double p0 = phase;
      double p1 = p0 + 0.5;
      if (p1 >= 1.0)
        p1 -= 1.0;

      double d0, d1;
      if (octave_up) {
        // +12 st (2.0x speed): delay decreases as phase advances
        d0 = (1.0 - p0) * cast(double)kShimGrain + 2.0;
        d1 = (1.0 - p1) * cast(double)kShimGrain + 2.0;
        phase += 1.0 / cast(double)kShimGrain;
      } else {
        // -12 st (0.5x speed): delay increases as phase advances
        d0 = p0 * cast(double)kShimGrain + 2.0;
        d1 = p1 * cast(double)kShimGrain + 2.0;
        phase += 0.5 / cast(double)kShimGrain;
      }
      if (phase >= 1.0)
        phase -= 1.0;

      float w0 = cast(float)(0.5 * (1.0 - cos(2.0 * pi * p0)));
      float w1 = cast(float)(0.5 * (1.0 - cos(2.0 * pi * p1)));
      float y = readFrac(d0) * w0 + readFrac(d1) * w1;
      write_pos = (write_pos + 1) & kShimBufMask;
      return y;
    }
  }

  struct AetherVerbDspState {
    double[kAetherTotalParams] params = 0.0;
    double sample_rate = 44100.0;
    bool enabled = true;

    // Pre-delay circular buffers
    float* pd_l = null;
    float* pd_r = null;
    int pd_pos = 0;

    // 8-channel FDN delay lines
    float*[kFdnChannels] fdn_bufs;
    int[kFdnChannels] fdn_delays;
    int[kFdnChannels] fdn_pos;
    float[kFdnChannels] fdn_lp;
    double[kFdnChannels] mod_phase;

    // Shimmer pitch shifters (L/R)
    ShimmerChannel* shim_l = null;
    ShimmerChannel* shim_r = null;

    // Partitioned FFT Convolver (stereo, @nogc)
    int conv_num_parts = 0;
    int conv_fdl_pos = 0;
    int conv_in_pos = 0;
    float[kConvBlock] conv_in_l = 0.0f;
    float[kConvBlock] conv_in_r = 0.0f;
    float[kConvBlock] conv_out_l = 0.0f;
    float[kConvBlock] conv_out_r = 0.0f;
    float[kConvBlock] conv_ovl_l = 0.0f;
    float[kConvBlock] conv_ovl_r = 0.0f;

    // Flat arrays: [kMaxConvParts * kConvFft]
    float* ir_re_l = null;
    float* ir_im_l = null;
    float* ir_re_r = null;
    float* ir_im_r = null;
    float* fdl_re_l = null;
    float* fdl_im_l = null;
    float* fdl_re_r = null;
    float* fdl_im_r = null;

    // Scratch FFT buffers (zero allocation in process)
    float[kConvFft] fft_re = 0.0f;
    float[kConvFft] fft_im = 0.0f;
    float[kConvFft] acc_re_l = 0.0f;
    float[kConvFft] acc_im_l = 0.0f;
    float[kConvFft] acc_re_r = 0.0f;
    float[kConvFft] acc_im_r = 0.0f;

    // Dry-signal ducking envelope follower
    float duck_env = 0.0f;

    void resetState() nothrow @nogc @trusted {
      if (pd_l !is null) {
        foreach (i; 0 .. kPreDelayBufSize)
          pd_l[i] = 0.0f;
      }
      if (pd_r !is null) {
        foreach (i; 0 .. kPreDelayBufSize)
          pd_r[i] = 0.0f;
      }
      pd_pos = 0;

      foreach (c; 0 .. kFdnChannels) {
        if (fdn_bufs[c]!is null) {
          foreach (i; 0 .. kFdnBufSize)
            fdn_bufs[c][i] = 0.0f;
        }
        fdn_pos[c] = 0;
        fdn_lp[c] = 0.0f;
        mod_phase[c] = cast(double)c / cast(double)kFdnChannels;
      }

      if (shim_l !is null)
        shim_l.reset();
      if (shim_r !is null)
        shim_r.reset();

      conv_fdl_pos = 0;
      conv_in_pos = 0;
      foreach (i; 0 .. kConvBlock) {
        conv_in_l[i] = 0.0f;
        conv_in_r[i] = 0.0f;
        conv_out_l[i] = 0.0f;
        conv_out_r[i] = 0.0f;
        conv_ovl_l[i] = 0.0f;
        conv_ovl_r[i] = 0.0f;
      }
      int fdl_total = kMaxConvParts * kConvFft;
      if (fdl_re_l !is null) {
        foreach (i; 0 .. fdl_total) {
          fdl_re_l[i] = 0.0f;
          fdl_im_l[i] = 0.0f;
          fdl_re_r[i] = 0.0f;
          fdl_im_r[i] = 0.0f;
        }
      }
      duck_env = 0.0f;
    }

    void processConvBlock() nothrow @nogc @trusted {
      if (conv_num_parts <= 0 || ir_re_l is null)
        return;

      int base = conv_fdl_pos * kConvFft;

      // Forward FFT L
      foreach (i; 0 .. kConvBlock) {
        fft_re[i] = conv_in_l[i];
        fft_im[i] = 0.0f;
      }
      foreach (i; kConvBlock .. kConvFft) {
        fft_re[i] = 0.0f;
        fft_im[i] = 0.0f;
      }
      fftRadix2F(fft_re.ptr, fft_im.ptr, kConvFft, false);
      foreach (i; 0 .. kConvFft) {
        fdl_re_l[base + i] = fft_re[i];
        fdl_im_l[base + i] = fft_im[i];
      }

      // Forward FFT R
      foreach (i; 0 .. kConvBlock) {
        fft_re[i] = conv_in_r[i];
        fft_im[i] = 0.0f;
      }
      foreach (i; kConvBlock .. kConvFft) {
        fft_re[i] = 0.0f;
        fft_im[i] = 0.0f;
      }
      fftRadix2F(fft_re.ptr, fft_im.ptr, kConvFft, false);
      foreach (i; 0 .. kConvFft) {
        fdl_re_r[base + i] = fft_re[i];
        fdl_im_r[base + i] = fft_im[i];
      }

      // Multiply-accumulate across partitions
      foreach (i; 0 .. kConvFft) {
        acc_re_l[i] = 0.0f;
        acc_im_l[i] = 0.0f;
        acc_re_r[i] = 0.0f;
        acc_im_r[i] = 0.0f;
      }

      for (int p = 0; p < conv_num_parts; ++p) {
        int fdl_idx = conv_fdl_pos - p;
        if (fdl_idx < 0)
          fdl_idx += conv_num_parts;
        int foff = fdl_idx * kConvFft;
        int hoff = p * kConvFft;
        foreach (i; 0 .. kConvFft) {
          float xr_l = fdl_re_l[foff + i];
          float xi_l = fdl_im_l[foff + i];
          float hr_l = ir_re_l[hoff + i];
          float hi_l = ir_im_l[hoff + i];
          acc_re_l[i] += xr_l * hr_l - xi_l * hi_l;
          acc_im_l[i] += xr_l * hi_l + xi_l * hr_l;

          float xr_r = fdl_re_r[foff + i];
          float xi_r = fdl_im_r[foff + i];
          float hr_r = ir_re_r[hoff + i];
          float hi_r = ir_im_r[hoff + i];
          acc_re_r[i] += xr_r * hr_r - xi_r * hi_r;
          acc_im_r[i] += xr_r * hi_r + xi_r * hr_r;
        }
      }

      // Inverse FFT L & R
      fftRadix2F(acc_re_l.ptr, acc_im_l.ptr, kConvFft, true);
      fftRadix2F(acc_re_r.ptr, acc_im_r.ptr, kConvFft, true);

      foreach (i; 0 .. kConvBlock) {
        conv_out_l[i] = acc_re_l[i] + conv_ovl_l[i];
        conv_out_r[i] = acc_re_r[i] + conv_ovl_r[i];
        conv_ovl_l[i] = acc_re_l[i + kConvBlock];
        conv_ovl_r[i] = acc_re_r[i + kConvBlock];
      }

      conv_fdl_pos = (conv_fdl_pos + 1) % conv_num_parts;
    }

    void processConvSample(float in_l, float in_r, out float out_l, out float out_r) nothrow @nogc @trusted {
      if (conv_num_parts <= 0) {
        out_l = in_l;
        out_r = in_r;
        return;
      }
      out_l = conv_out_l[conv_in_pos];
      out_r = conv_out_r[conv_in_pos];
      conv_in_l[conv_in_pos] = in_l;
      conv_in_r[conv_in_pos] = in_r;
      conv_in_pos++;
      if (conv_in_pos >= kConvBlock) {
        conv_in_pos = 0;
        processConvBlock();
      }
    }
  }

  void d_aetherverb_load_ir(AetherVerbDspState* state, const(float)* ir_l,
      const(float)* ir_r, int num_samples) nothrow @nogc @trusted {
    if (state is null || ir_l is null || num_samples <= 0)
      return;
    int max_len = kMaxConvParts * kConvBlock;
    int len = num_samples > max_len ? max_len : num_samples;
    int parts = (len + kConvBlock - 1) / kConvBlock;
    if (parts > kMaxConvParts)
      parts = kMaxConvParts;
    state.conv_num_parts = parts;

    for (int p = 0; p < parts; ++p) {
      int start = p * kConvBlock;
      int cnt = len - start;
      if (cnt > kConvBlock)
        cnt = kConvBlock;
      int off = p * kConvFft;

      // Left IR partition
      foreach (i; 0 .. kConvFft) {
        state.fft_re[i] = (i < cnt) ? ir_l[start + i] : 0.0f;
        state.fft_im[i] = 0.0f;
      }
      fftRadix2F(state.fft_re.ptr, state.fft_im.ptr, kConvFft, false);
      foreach (i; 0 .. kConvFft) {
        state.ir_re_l[off + i] = state.fft_re[i];
        state.ir_im_l[off + i] = state.fft_im[i];
      }

      // Right IR partition
      const(float)* src_r = ir_r !is null ? ir_r : ir_l;
      foreach (i; 0 .. kConvFft) {
        state.fft_re[i] = (i < cnt) ? src_r[start + i] : 0.0f;
        state.fft_im[i] = 0.0f;
      }
      fftRadix2F(state.fft_re.ptr, state.fft_im.ptr, kConvFft, false);
      foreach (i; 0 .. kConvFft) {
        state.ir_re_r[off + i] = state.fft_re[i];
        state.ir_im_r[off + i] = state.fft_im[i];
      }
    }

    state.resetState();
  }

  private void generateDefaultIR(AetherVerbDspState* state) nothrow @nogc @trusted {
    enum int kIrLen = 2048;
    float[kIrLen] ir_l;
    float[kIrLen] ir_r;
    uint seed_l = 0x13579BDFu;
    uint seed_r = 0x2468ACE1u;

    double energy_l = 0.0;
    double energy_r = 0.0;
    foreach (i; 0 .. kIrLen) {
      seed_l ^= seed_l << 13;
      seed_l ^= seed_l >> 17;
      seed_l ^= seed_l << 5;
      float nl = (cast(float)(seed_l & 0xFFFFu) / 32768.0f) - 1.0f;

      seed_r ^= seed_r << 13;
      seed_r ^= seed_r >> 17;
      seed_r ^= seed_r << 5;
      float nr = (cast(float)(seed_r & 0xFFFFu) / 32768.0f) - 1.0f;

      float env = cast(float)exp(-5.5 * cast(double)i / cast(double)kIrLen);
      ir_l[i] = nl * env;
      ir_r[i] = nr * env;
      energy_l += ir_l[i] * ir_l[i];
      energy_r += ir_r[i] * ir_r[i];
    }
    // Add crisp early-reflection taps
    ir_l[0] += 0.35f;
    ir_r[0] += 0.35f;
    ir_l[113] += 0.25f;
    ir_r[149] += 0.25f;
    ir_l[317] += 0.18f;
    ir_r[293] += 0.18f;

    float norm_l = cast(float)(0.8 / sqrt(energy_l + 1e-6));
    float norm_r = cast(float)(0.8 / sqrt(energy_r + 1e-6));
    foreach (i; 0 .. kIrLen) {
      ir_l[i] *= norm_l;
      ir_r[i] *= norm_r;
    }
    d_aetherverb_load_ir(state, ir_l.ptr, ir_r.ptr, kIrLen);
  }

  AetherVerbDspState* d_aetherverb_create(double sample_rate) nothrow @nogc @trusted {
    auto s = cast(AetherVerbDspState*)calloc(1, AetherVerbDspState.sizeof);
    if (s is null)
      return null;
    s.sample_rate = sample_rate > 0.0 ? sample_rate : 44100.0;
    foreach (i; 0 .. kAetherTotalParams)
      s.params[i] = kDefaultAetherParams[i];
    s.enabled = true;

    s.pd_l = cast(float*)calloc(kPreDelayBufSize, float.sizeof);
    s.pd_r = cast(float*)calloc(kPreDelayBufSize, float.sizeof);

    double scale = s.sample_rate / 44100.0;
    foreach (c; 0 .. kFdnChannels) {
      s.fdn_bufs[c] = cast(float*)calloc(kFdnBufSize, float.sizeof);
      int d = cast(int)(cast(double)kFdnBaseDelays[c] * scale);
      s.fdn_delays[c] = clampVal(d, 64, kFdnBufSize - 64);
    }

    s.shim_l = cast(ShimmerChannel*)calloc(1, ShimmerChannel.sizeof);
    s.shim_r = cast(ShimmerChannel*)calloc(1, ShimmerChannel.sizeof);

    int fdl_total = kMaxConvParts * kConvFft;
    s.ir_re_l = cast(float*)calloc(fdl_total, float.sizeof);
    s.ir_im_l = cast(float*)calloc(fdl_total, float.sizeof);
    s.ir_re_r = cast(float*)calloc(fdl_total, float.sizeof);
    s.ir_im_r = cast(float*)calloc(fdl_total, float.sizeof);
    s.fdl_re_l = cast(float*)calloc(fdl_total, float.sizeof);
    s.fdl_im_l = cast(float*)calloc(fdl_total, float.sizeof);
    s.fdl_re_r = cast(float*)calloc(fdl_total, float.sizeof);
    s.fdl_im_r = cast(float*)calloc(fdl_total, float.sizeof);

    generateDefaultIR(s);
    return s;
  }

  void d_aetherverb_destroy(AetherVerbDspState* state) nothrow @nogc @trusted {
    if (state is null)
      return;
    if (state.pd_l !is null)
      free(state.pd_l);
    if (state.pd_r !is null)
      free(state.pd_r);
    foreach (c; 0 .. kFdnChannels) {
      if (state.fdn_bufs[c]!is null)
        free(state.fdn_bufs[c]);
    }
    if (state.shim_l !is null)
      free(state.shim_l);
    if (state.shim_r !is null)
      free(state.shim_r);
    if (state.ir_re_l !is null)
      free(state.ir_re_l);
    if (state.ir_im_l !is null)
      free(state.ir_im_l);
    if (state.ir_re_r !is null)
      free(state.ir_re_r);
    if (state.ir_im_r !is null)
      free(state.ir_im_r);
    if (state.fdl_re_l !is null)
      free(state.fdl_re_l);
    if (state.fdl_im_l !is null)
      free(state.fdl_im_l);
    if (state.fdl_re_r !is null)
      free(state.fdl_re_r);
    if (state.fdl_im_r !is null)
      free(state.fdl_im_r);
    free(state);
  }

  void d_aetherverb_reset(AetherVerbDspState* state) nothrow @nogc @trusted {
    if (state !is null)
      state.resetState();
  }

  void d_aetherverb_set_parameter(AetherVerbDspState* state, uint id, double value) nothrow @nogc @safe {
    if (state is null || id >= kAetherTotalParams)
      return;
    state.params[id] = clampVal(value, 0.0, 1.0);
    if (id == AetherVerbParamId.PARAM_ENABLE)
      state.enabled = (value >= 0.5);
  }

  double d_aetherverb_get_parameter(const AetherVerbDspState* state, uint id) nothrow @nogc @safe {
    return (state !is null && id < kAetherTotalParams) ? state.params[id] : 0.0;
  }

  void d_aetherverb_process(AetherVerbDspState* state, const(float)* in_l,
      const(float)* in_r,
      float* out_l, float* out_r, int num_samples, double sample_rate, double tempo) nothrow @nogc @trusted {
    if (state is null || num_samples <= 0)
      return;

    if (!state.enabled) {
      foreach (i; 0 .. num_samples) {
        out_l[i] = in_l !is null ? in_l[i] : 0.0f;
        out_r[i] = in_r !is null ? in_r[i] : 0.0f;
      }
      return;
    }

    double sr = sample_rate > 0.0 ? sample_rate : state.sample_rate;
    state.sample_rate = sr;
    double bpm = tempo > 1.0 ? tempo : 120.0;

    int mode = clampVal(cast(int)(state.params[AetherVerbParamId.PARAM_MODE] * 3.0 + 0.5),
        0, 3);
    float blend = cast(float)state.params[AetherVerbParamId.PARAM_BLEND];
    float decay_norm = cast(float)state.params[AetherVerbParamId.PARAM_DECAY];
    float damp_norm = cast(float)state.params[AetherVerbParamId.PARAM_DAMPING];
    float shimmer = cast(float)state.params[AetherVerbParamId.PARAM_SHIMMER];
    bool shimmer_up = state.params[AetherVerbParamId.PARAM_SHIMMER_PITCH] >= 0.5;
    bool freeze = state.params[AetherVerbParamId.PARAM_FREEZE] >= 0.5;
    float pd_norm = cast(float)state.params[AetherVerbParamId.PARAM_PRE_DELAY];
    bool pd_sync = state.params[AetherVerbParamId.PARAM_PRE_DELAY_SYNC] >= 0.5;
    float mod_depth = cast(float)state.params[AetherVerbParamId.PARAM_MOD_DEPTH] * 12.0f;
    float ducking = cast(float)state.params[AetherVerbParamId.PARAM_DUCKING];
    float mix = cast(float)state.params[AetherVerbParamId.PARAM_MIX];

    // Pre-delay in samples
    int pd_samples = 0;
    if (pd_sync) {
      int didx = clampVal(cast(int)(pd_norm * 7.0f + 0.5f), 0, 7);
      double sec = cast(double)kPreDelayDivisions[didx] * 60.0 / bpm;
      pd_samples = clampVal(cast(int)(sec * sr), 0, kPreDelayBufSize - 2);
    } else {
      pd_samples = clampVal(cast(int)(pd_norm * 0.25 * sr), 0, kPreDelayBufSize - 2);
    }

    // FDN feedback & damping
    float fb_gain = freeze ? 1.0f : (0.65f + decay_norm * 0.34f);
    float damp_lp_alpha = 1.0f - damp_norm * 0.75f; // 1.0 = bright, 0.25 = dark
    float in_gain = freeze ? 0.0f : 0.45f;

    // Ducking envelope coefficients
    float duck_atk = 1.0f - cast(float)exp(-1.0 / (0.005 * sr));
    float duck_rel = 1.0f - cast(float)exp(-1.0 / (0.120 * sr));

    foreach (i; 0 .. num_samples) {
      float dry_l = in_l !is null ? in_l[i] : 0.0f;
      float dry_r = in_r !is null ? in_r[i] : 0.0f;

      // Pre-delay
      state.pd_l[state.pd_pos] = dry_l;
      state.pd_r[state.pd_pos] = dry_r;
      int pd_read = (state.pd_pos - pd_samples) & kPreDelayBufMask;
      float pre_l = state.pd_l[pd_read];
      float pre_r = state.pd_r[pd_read];
      state.pd_pos = (state.pd_pos + 1) & kPreDelayBufMask;

      float conv_l = 0.0f, conv_r = 0.0f;
      if (mode != 2) { // Serial, Parallel, or Conv-Only
        state.processConvSample(pre_l, pre_r, conv_l, conv_r);
      }

      float algo_l = 0.0f, algo_r = 0.0f;
      if (mode != 3) { // Serial, Parallel, or Algo-Only
        float fdn_in_l = (mode == 0) ? conv_l : pre_l;
        float fdn_in_r = (mode == 0) ? conv_r : pre_r;

        float[kFdnChannels] taps;
        foreach (c; 0 .. kFdnChannels) {
          float mod_off = 0.0f;
          if (mod_depth > 1e-4f) {
            state.mod_phase[c] += cast(double)kFdnModRates[c] / sr;
            if (state.mod_phase[c] >= 1.0)
              state.mod_phase[c] -= 1.0;
            mod_off = mod_depth * cast(float)sin(2.0 * pi * state.mod_phase[c]);
          }
          double rd = cast(double)state.fdn_pos[c] - (
              cast(double)state.fdn_delays[c] + cast(double)mod_off);
          int i0 = cast(int)floor(rd);
          float frac = cast(float)(rd - cast(double)i0);
          float s0 = state.fdn_bufs[c][i0 & kFdnBufMask];
          float s1 = state.fdn_bufs[c][(i0 + 1) & kFdnBufMask];
          taps[c] = s0 + (s1 - s0) * frac;
        }

        algo_l = (taps[0] + taps[2] + taps[4] + taps[6]) * 0.5f;
        algo_r = (taps[1] + taps[3] + taps[5] + taps[7]) * 0.5f;

        // Shimmer pitch-shifted feedback
        float shim_out_l = 0.0f, shim_out_r = 0.0f;
        if (shimmer > 1e-4f && state.shim_l !is null && state.shim_r !is null) {
          shim_out_l = state.shim_l.process(algo_l, shimmer_up);
          shim_out_r = state.shim_r.process(algo_r, shimmer_up);
        }

        // Hadamard orthogonal feedback mixing
        hadamard8(taps.ptr);

        float direct_fb = fb_gain * (1.0f - shimmer * 0.12f);
        float shim_fb = fb_gain * shimmer * 0.22f;

        foreach (c; 0 .. kFdnChannels) {
          float x = taps[c];
          if (!freeze) {
            state.fdn_lp[c] += damp_lp_alpha * (x - state.fdn_lp[c]);
            x = state.fdn_lp[c];
          }
          float inj = ((c & 1) == 0) ? fdn_in_l : fdn_in_r;
          float shim_inj = ((c & 1) == 0) ? shim_out_l : shim_out_r;
          if ((c & 2) != 0)
            shim_inj = -shim_inj;
          float next_val = inj * in_gain + x * direct_fb + shim_inj * shim_fb;
          // Gentle safety clamp only at extreme levels
          if (next_val > 4.0f)
            next_val = 4.0f;
          else if (next_val < -4.0f)
            next_val = -4.0f;
          state.fdn_bufs[c][state.fdn_pos[c]] = next_val;
          state.fdn_pos[c] = (state.fdn_pos[c] + 1) & kFdnBufMask;
        }

        algo_l += shim_out_l * shimmer * 0.75f;
        algo_r += shim_out_r * shimmer * 0.75f;
      }

      // Routing combination
      float wet_l, wet_r;
      if (mode == 0) { // Serial: blend conv ER and serial algo tail
        wet_l = conv_l * (1.0f - blend) + algo_l * blend;
        wet_r = conv_r * (1.0f - blend) + algo_r * blend;
      } else if (mode == 1) { // Parallel
        wet_l = conv_l * (1.0f - blend) + algo_l * blend;
        wet_r = conv_r * (1.0f - blend) + algo_r * blend;
      } else if (mode == 2) { // Algo-Only
        wet_l = algo_l;
        wet_r = algo_r;
      } else { // Conv-Only
        wet_l = conv_l;
        wet_r = conv_r;
      }

      // Built-in dry-signal ducking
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
    }
  }

}
