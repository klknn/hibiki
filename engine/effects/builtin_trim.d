module engine.effects.builtin_trim;

import core.stdc.math : expf, powf;
import engine.core.biquad_filter : BiquadFilter;
import engine.core.math : clampVal, pi;

extern (C++,"hibiki") {

  enum kTrimTotalParams = 9;

  enum TrimParamId : uint {
    PARAM_GAIN = 0,
    PARAM_INVERT_L = 1,
    PARAM_INVERT_R = 2,
    PARAM_CHANNEL_MODE = 3,
    PARAM_WIDTH = 4,
    PARAM_BASS_MONO_ON = 5,
    PARAM_BASS_MONO_FREQ = 6,
    PARAM_DC_FILTER = 7,
    PARAM_ENABLE = 8,
  }

  struct TrimDspState {
    double[kTrimTotalParams] params = 0.0;
    bool enabled = true;

    // Bass Mono side HPF (2nd-order Butterworth cascaded = 4th-order on Side)
    BiquadFilter side_hpf1;
    BiquadFilter side_hpf2;

    // 1st-order DC blocking HPF state
    float[2] dc_x1 = 0.0f;
    float[2] dc_y1 = 0.0f;

    void reset() nothrow @nogc @safe {
      params[TrimParamId.PARAM_GAIN] = 0.5; // 0 dB
      params[TrimParamId.PARAM_INVERT_L] = 0.0;
      params[TrimParamId.PARAM_INVERT_R] = 0.0;
      params[TrimParamId.PARAM_CHANNEL_MODE] = 0.0; // Stereo
      params[TrimParamId.PARAM_WIDTH] = 0.25; // 100%
      params[TrimParamId.PARAM_BASS_MONO_ON] = 0.0;
      params[TrimParamId.PARAM_BASS_MONO_FREQ] = 0.5; // ~100 Hz
      params[TrimParamId.PARAM_DC_FILTER] = 0.0;
      params[TrimParamId.PARAM_ENABLE] = 1.0;
      enabled = true;
      side_hpf1.reset();
      side_hpf2.reset();
      dc_x1[0] = 0.0f;
      dc_x1[1] = 0.0f;
      dc_y1[0] = 0.0f;
      dc_y1[1] = 0.0f;
    }
  }

  TrimDspState* d_trim_create() nothrow @nogc @trusted {
    import core.stdc.stdlib : malloc;

    auto s = cast(TrimDspState*)malloc(TrimDspState.sizeof);
    if (s !is null) {
      *s = TrimDspState.init;
      s.reset();
    }
    return s;
  }

  void d_trim_destroy(TrimDspState* state) nothrow @nogc @trusted {
    import core.stdc.stdlib : free;

    if (state !is null)
      free(state);
  }

  void d_trim_reset(TrimDspState* state) nothrow @nogc @safe {
    if (state !is null)
      state.reset();
  }

  void d_trim_set_parameter(TrimDspState* state, uint id, double value) nothrow @nogc @safe {
    if (state is null || id >= kTrimTotalParams)
      return;
    state.params[id] = clampVal(value, 0.0, 1.0);
    if (id == TrimParamId.PARAM_ENABLE)
      state.enabled = state.params[id] >= 0.5;
  }

  double d_trim_get_parameter(const(TrimDspState)* state, uint id) nothrow @nogc @safe {
    if (state is null || id >= kTrimTotalParams)
      return 0.0;
    return state.params[id];
  }

  void d_trim_process(TrimDspState* state, const(float)* in_l, const(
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

    const float sr = cast(float)(sample_rate > 1000.0 ? sample_rate : 44100.0);
    const float gain_db = cast(float)((state.params[TrimParamId.PARAM_GAIN] - 0.5) * 72.0);
    const float gain = (gain_db == 0.0f) ? 1.0f : powf(10.0f, gain_db / 20.0f);
    const float inv_l = state.params[TrimParamId.PARAM_INVERT_L] >= 0.5 ? -1.0f : 1.0f;
    const float inv_r = state.params[TrimParamId.PARAM_INVERT_R] >= 0.5 ? -1.0f : 1.0f;
    const int ch_mode = clampVal(
        cast(int)(state.params[TrimParamId.PARAM_CHANNEL_MODE] * 3.0 + 0.5), 0, 3);
    const float width = cast(float)(state.params[TrimParamId.PARAM_WIDTH] * 4.0); // 0..4.0 (0..400%)
    const bool bass_mono = state.params[TrimParamId.PARAM_BASS_MONO_ON] >= 0.5;
    const bool dc_on = state.params[TrimParamId.PARAM_DC_FILTER] >= 0.5;

    if (bass_mono) {
      const float bm_freq = 20.0f * powf(25.0f,
          cast(float)state.params[TrimParamId.PARAM_BASS_MONO_FREQ]);
      state.side_hpf1.setParams(BiquadFilter.Type.HIGHPASS, bm_freq, 0.70710678f, 0.0f,
          sr);
      state.side_hpf2.setParams(BiquadFilter.Type.HIGHPASS, bm_freq, 0.70710678f, 0.0f,
          sr);
    }

    // 1st-order DC blocking HPF at ~10 Hz: y[n] = R * (y[n-1] + x[n] - x[n-1])
    const float dc_r = expf(-2.0f * cast(float)pi * 10.0f / sr);

    foreach (i; 0 .. num_samples) {
      float raw_l = in_l !is null ? in_l[i] : 0.0f;
      float raw_r = in_r !is null ? in_r[i] : raw_l;

      float l = raw_l;
      float r = raw_r;
      if (ch_mode == 1) {
        r = raw_l;
      } else if (ch_mode == 2) {
        l = raw_r;
      } else if (ch_mode == 3) {
        l = raw_r;
        r = raw_l;
      }

      if (dc_on) {
        float yl = dc_r * (state.dc_y1[0] + l - state.dc_x1[0]);
        state.dc_x1[0] = l;
        state.dc_y1[0] = yl;
        l = yl;

        float yr = dc_r * (state.dc_y1[1] + r - state.dc_x1[1]);
        state.dc_x1[1] = r;
        state.dc_y1[1] = yr;
        r = yr;
      }

      if (width != 1.0f || bass_mono) {
        const float mid = (l + r) * 0.5f;
        float side = (l - r) * 0.5f * width;
        if (bass_mono) {
          side = state.side_hpf2.process(state.side_hpf1.process(side));
        }
        l = mid + side;
        r = mid - side;
      }

      out_l[i] = l * gain * inv_l;
      out_r[i] = r * gain * inv_r;
    }
  }
}
