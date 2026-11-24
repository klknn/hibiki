module engine.instruments.builtin_harmonia;

import core.stdc.math : expf, fabsf, log2f, powf, sinf, tanhf;
import core.stdc.stdlib : calloc, free;
import engine.core.math : clampVal, midiNoteToHz, pi;
import engine.instruments.adsr : Adsr;

extern (C++,"hibiki") {

  enum kHarmoniaMaxVoices = 8;
  enum kHarmoniaNumPartials = 128;
  enum kHarmoniaNumParams = 18;
  enum kHarmoniaSineTableSize = 4096;
  enum kHarmoniaSineTableMask = kHarmoniaSineTableSize - 1;

  enum HarmoniaParamId {
    P_FILTER_CUTOFF = 0,
    P_FILTER_RES = 1,
    P_FILTER_WIDTH = 2,
    P_FILTER_SLOPE = 3,
    P_PRISM = 4,
    P_HARM_MIX = 5,
    P_HARM_EVEN_ODD = 6,
    P_HARM_OCTAVE = 7,
    P_BLUR_ATTACK = 8,
    P_BLUR_RELEASE = 9,
    P_SPECTRAL_TILT = 10,
    P_ENV_ATTACK = 11,
    P_ENV_DECAY = 12,
    P_ENV_SUSTAIN = 13,
    P_ENV_RELEASE = 14,
    P_STEREO_SPREAD = 15,
    P_VOLUME = 16,
    P_ENABLE = 17,
  }

  struct HarmoniaMidiEvent {
    int sample_offset = 0;
    int pitch = 60;
    float velocity = 0.0f;
    bool is_note_on = false;
    float pan = 0.0f;
  }

  struct HarmoniaVoice {
    bool active = false;
    int note = 60;
    float velocity = 0.0f;
    float pan = 0.0f;
    ulong age = 0;
    double base_freq = 440.0;
    Adsr amp_env;
    float[kHarmoniaNumPartials] phase = 0.0f;
    float[kHarmoniaNumPartials] blur_amp = 0.0f;
  }

  struct HarmoniaDspState {
    float[kHarmoniaNumParams] params = 0.0f;
    float[kHarmoniaNumPartials] partials = 0.0f;
    float[kHarmoniaSineTableSize] sine_table = 0.0f;
    HarmoniaVoice[kHarmoniaMaxVoices] voices;
    ulong voice_counter = 0;
  }

  private float harmoniaLookupSine(const(float)* tbl, float phase01) @nogc nothrow pure {
    float idx_f = phase01 * cast(float)kHarmoniaSineTableSize;
    int i0 = cast(int)idx_f & kHarmoniaSineTableMask;
    int i1 = (i0 + 1) & kHarmoniaSineTableMask;
    float frac = idx_f - cast(float)(cast(int)idx_f);
    return tbl[i0] + (tbl[i1] - tbl[i0]) * frac;
  }

  private void harmoniaInitDefaultPartials(HarmoniaDspState* st) @nogc nothrow {
    foreach (k; 0 .. kHarmoniaNumPartials) {
      // Bright harmonic sawtooth-like spectrum (1 / n)
      st.partials[k] = 1.0f / cast(float)(k + 1);
    }
  }

  double d_harmonia_get_default_value(int id) @nogc nothrow pure @safe {
    switch (id) {
    case HarmoniaParamId.P_FILTER_CUTOFF:
      return 1.0; // 20 kHz
    case HarmoniaParamId.P_FILTER_RES:
      return 0.0;
    case HarmoniaParamId.P_FILTER_WIDTH:
      return 0.35;
    case HarmoniaParamId.P_FILTER_SLOPE:
      return 0.5;
    case HarmoniaParamId.P_PRISM:
      return 0.5; // 0 shift
    case HarmoniaParamId.P_HARM_MIX:
      return 0.0;
    case HarmoniaParamId.P_HARM_EVEN_ODD:
      return 0.5;
    case HarmoniaParamId.P_HARM_OCTAVE:
      return 0.0;
    case HarmoniaParamId.P_BLUR_ATTACK:
      return 0.0;
    case HarmoniaParamId.P_BLUR_RELEASE:
      return 0.0;
    case HarmoniaParamId.P_SPECTRAL_TILT:
      return 0.5;
    case HarmoniaParamId.P_ENV_ATTACK:
      return 0.02;
    case HarmoniaParamId.P_ENV_DECAY:
      return 0.3;
    case HarmoniaParamId.P_ENV_SUSTAIN:
      return 0.85;
    case HarmoniaParamId.P_ENV_RELEASE:
      return 0.25;
    case HarmoniaParamId.P_STEREO_SPREAD:
      return 0.25;
    case HarmoniaParamId.P_VOLUME:
      return 0.8;
    case HarmoniaParamId.P_ENABLE:
      return 1.0;
    default:
      return 0.0;
    }
  }

  HarmoniaDspState* d_harmonia_create() @nogc nothrow {
    auto st = cast(HarmoniaDspState*)calloc(1, HarmoniaDspState.sizeof);
    if (st is null)
      return null;
    foreach (i; 0 .. kHarmoniaSineTableSize) {
      st.sine_table[i] = sinf(2.0f * cast(float)pi * cast(float)i / cast(float)kHarmoniaSineTableSize);
    }
    foreach (i; 0 .. kHarmoniaNumParams) {
      st.params[i] = cast(float)d_harmonia_get_default_value(i);
    }
    harmoniaInitDefaultPartials(st);
    d_harmonia_reset(st);
    return st;
  }

  void d_harmonia_destroy(HarmoniaDspState* state) @nogc nothrow {
    if (state !is null)
      free(state);
  }

  void d_harmonia_reset(HarmoniaDspState* state) @nogc nothrow {
    if (state is null)
      return;
    state.voice_counter = 0;
    foreach (vi; 0 .. kHarmoniaMaxVoices) {
      state.voices[vi].active = false;
      foreach (k; 0 .. kHarmoniaNumPartials) {
        state.voices[vi].phase[k] = 0.0f;
        state.voices[vi].blur_amp[k] = 0.0f;
      }
    }
  }

  void d_harmonia_set_parameter(HarmoniaDspState* state, uint id, float value) @nogc nothrow {
    if (state is null || id >= kHarmoniaNumParams)
      return;
    state.params[id] = clampVal(value, 0.0f, 1.0f);
  }

  float d_harmonia_get_parameter(const(HarmoniaDspState)* state, uint id) @nogc nothrow {
    if (state is null || id >= kHarmoniaNumParams)
      return 0.0f;
    return state.params[id];
  }

  void d_harmonia_set_partials(HarmoniaDspState* state, const(float)* amps, int count) @nogc nothrow {
    if (state is null || amps is null || count <= 0)
      return;
    int n = count < kHarmoniaNumPartials ? count : kHarmoniaNumPartials;
    foreach (k; 0 .. kHarmoniaNumPartials) {
      state.partials[k] = (k < n) ? clampVal(amps[k], 0.0f, 2.0f) : 0.0f;
    }
  }

  void d_harmonia_get_partials(const(HarmoniaDspState)* state, float* out_amps, int count) @nogc nothrow {
    if (state is null || out_amps is null || count <= 0)
      return;
    int n = count < kHarmoniaNumPartials ? count : kHarmoniaNumPartials;
    foreach (k; 0 .. n) {
      out_amps[k] = state.partials[k];
    }
  }

  private void triggerHarmoniaVoice(HarmoniaDspState* st, int pitch, float velocity,
      float pan) @nogc nothrow {
    int slot = -1;
    foreach (i; 0 .. kHarmoniaMaxVoices) {
      if (!st.voices[i].active) {
        slot = i;
        break;
      }
    }
    if (slot < 0) {
      ulong oldest = ulong.max;
      slot = 0;
      foreach (i; 0 .. kHarmoniaMaxVoices) {
        if (st.voices[i].age < oldest) {
          oldest = st.voices[i].age;
          slot = i;
        }
      }
    }
    auto v = &st.voices[slot];
    v.active = true;
    v.note = pitch;
    v.velocity = clampVal(velocity, 0.05f, 1.0f);
    v.pan = clampVal(pan, -1.0f, 1.0f);
    v.age = ++st.voice_counter;
    v.base_freq = midiNoteToHz(pitch);
    v.amp_env.setNormalized(st.params[HarmoniaParamId.P_ENV_ATTACK],
        st.params[HarmoniaParamId.P_ENV_DECAY],
        st.params[HarmoniaParamId.P_ENV_SUSTAIN], st.params[HarmoniaParamId
            .P_ENV_RELEASE]);
    v.amp_env.noteOn();
    foreach (k; 0 .. kHarmoniaNumPartials) {
      v.phase[k] = 0.0f;
      v.blur_amp[k] = 0.0f;
    }
  }

  private bool harmoniaIsPowerOfTwo(int n) @nogc nothrow pure @safe {
    return n > 0 && (n & (n - 1)) == 0;
  }

  void d_harmonia_process(HarmoniaDspState* state, float* out_l, float* out_r,
      int num_samples,
      double sample_rate, const(HarmoniaMidiEvent)* events, int num_events) @nogc nothrow {
    if (state is null || out_l is null || out_r is null || num_samples <= 0)
      return;
    double sr = sample_rate > 0.0 ? sample_rate : 48000.0;
    float inv_sr = cast(float)(1.0 / sr);
    float nyquist_limit = cast(float)(0.48 * sr);

    foreach (i; 0 .. num_samples) {
      out_l[i] = 0.0f;
      out_r[i] = 0.0f;
    }
    if (state.params[HarmoniaParamId.P_ENABLE] < 0.5f)
      return;

    // Precompute block-rate spectral parameters
    const float cutoff_hz = 20.0f * powf(1000.0f, state.params[HarmoniaParamId
        .P_FILTER_CUTOFF]);
    const float res = state.params[HarmoniaParamId.P_FILTER_RES];
    const float width_oct = 0.15f + state.params[HarmoniaParamId.P_FILTER_WIDTH] * 1.5f;
    const float slope_exp = 1.5f + state.params[HarmoniaParamId.P_FILTER_SLOPE] * 10.5f;
    const float prism = (state.params[HarmoniaParamId.P_PRISM] - 0.5f) * 2.0f; // [-1..+1]
    const float harm_mix = state.params[HarmoniaParamId.P_HARM_MIX];
    const float harm_eo = (state.params[HarmoniaParamId.P_HARM_EVEN_ODD] - 0.5f) * 2.0f; // [-1..+1]
    const float harm_oct = state.params[HarmoniaParamId.P_HARM_OCTAVE];
    const float tilt = (state.params[HarmoniaParamId.P_SPECTRAL_TILT] - 0.5f) * 2.0f; // [-1..+1]
    const float spread = state.params[HarmoniaParamId.P_STEREO_SPREAD];
    const float master_vol = state.params[HarmoniaParamId.P_VOLUME];

    // Blur 1-pole attack/release smoothing coefficients
    const float blur_atk_s = 0.0005f + state.params[HarmoniaParamId.P_BLUR_ATTACK] * 0.6f;
    const float blur_rel_s = 0.0005f + state.params[HarmoniaParamId
        .P_BLUR_RELEASE] * 0.8f;
    const float blur_atk_c = (state.params[HarmoniaParamId.P_BLUR_ATTACK] < 0.001f) ? 1.0f : (
        1.0f - expf(-inv_sr / blur_atk_s));
    const float blur_rel_c = (state.params[HarmoniaParamId.P_BLUR_RELEASE] < 0.001f) ? 1.0f : (
        1.0f - expf(-inv_sr / blur_rel_s));

    // Precompute harmonic ratio table & partial base gains (independent of voice pitch)
    float[kHarmoniaNumPartials] partial_ratio;
    float[kHarmoniaNumPartials] shaped_base;
    float[kHarmoniaNumPartials] pan_l_k;
    float[kHarmoniaNumPartials] pan_r_k;

    foreach (k; 0 .. kHarmoniaNumPartials) {
      int n = k + 1;
      // Prism: f_k = f0 * n^(1 + prism * 0.35), fundamental (n=1) always 1.0
      partial_ratio[k] = (k == 0 || fabsf(prism) < 1e-5f) ? cast(float)n : powf(
          cast(float)n, 1.0f + prism * 0.35f);

      float a = state.partials[k];
      // Spectral tilt
      if (fabsf(tilt) > 1e-4f && k > 0) {
        a *= powf(cast(float)n, tilt * 0.5f);
      }
      // Harmonizer (even/odd & octave partial boost)
      if (harm_mix > 1e-4f) {
        float h_gain = 1.0f;
        bool is_even = (n & 1) == 0;
        if (harm_eo < 0.0f && is_even) {
          h_gain *= (1.0f + harm_eo * 0.85f);
        } else if (harm_eo > 0.0f && !is_even && k > 0) {
          h_gain *= (1.0f - harm_eo * 0.85f);
        }
        if (harm_oct > 1e-4f && harmoniaIsPowerOfTwo(n)) {
          h_gain *= (1.0f + harm_oct * 1.5f);
        }
        a = a * (1.0f - harm_mix) + (a * h_gain) * harm_mix;
      }
      shaped_base[k] = a;

      float pk = ((k & 1) == 0 ? -1.0f : 1.0f) * spread * 0.5f;
      pan_l_k[k] = 1.0f - pk;
      pan_r_k[k] = 1.0f + pk;
    }

    int ev_idx = 0;
    foreach (s; 0 .. num_samples) {
      while (ev_idx < num_events && events !is null && events[ev_idx]
          .sample_offset <= s) {
        const ev = events[ev_idx];
        if (ev.is_note_on && ev.velocity > 0.0f) {
          triggerHarmoniaVoice(state, ev.pitch, ev.velocity, ev.pan);
        } else {
          foreach (vi; 0 .. kHarmoniaMaxVoices) {
            if (state.voices[vi].active && state.voices[vi].note == ev.pitch) {
              state.voices[vi].amp_env.noteOff();
            }
          }
        }
        ev_idx++;
      }

      float mix_l = 0.0f;
      float mix_r = 0.0f;

      foreach (vi; 0 .. kHarmoniaMaxVoices) {
        auto v = &state.voices[vi];
        if (!v.active)
          continue;

        float env = v.amp_env.process(cast(float)sr);
        if (v.amp_env.isIdle()) {
          v.active = false;
          continue;
        }

        float f0 = cast(float)v.base_freq;
        float vl = 0.0f;
        float vr = 0.0f;

        foreach (k; 0 .. kHarmoniaNumPartials) {
          float fk = f0 * partial_ratio[k];
          if (fk >= nyquist_limit)
            break;

          float base_a = shaped_base[k];
          if (base_a <= 1e-6f && v.blur_amp[k] <= 1e-6f) {
            continue;
          }

          // Spectral filter gain at frequency fk
          float ratio_cut = fk / cutoff_hz;
          float filt_g = 1.0f / (1.0f + powf(ratio_cut, slope_exp));
          if (res > 1e-4f) {
            float oct_dist = log2f(ratio_cut > 1e-4f ? ratio_cut : 1e-4f) / width_oct;
            filt_g += res * 2.5f * expf(-0.5f * oct_dist * oct_dist);
          }

          float target_amp = base_a * filt_g;
          // Blur attack/release per-partial amplitude smearing
          float cur_amp = v.blur_amp[k];
          float c = (target_amp >= cur_amp) ? blur_atk_c : blur_rel_c;
          cur_amp += c * (target_amp - cur_amp);
          v.blur_amp[k] = cur_amp;

          if (cur_amp > 1e-6f) {
            float osc = harmoniaLookupSine(state.sine_table.ptr, v.phase[k]);
            float weighted = osc * cur_amp;
            vl += weighted * pan_l_k[k];
            vr += weighted * pan_r_k[k];
          }

          float ph = v.phase[k] + fk * inv_sr;
          if (ph >= 1.0f)
            ph -= cast(float)(cast(int)ph);
          v.phase[k] = ph;
        }

        float scale = env * v.velocity * 0.45f;
        float gl = (v.pan > 0.0f) ? (1.0f - v.pan) : 1.0f;
        float gr = (v.pan < 0.0f) ? (1.0f + v.pan) : 1.0f;
        mix_l += vl * scale * gl;
        mix_r += vr * scale * gr;
      }

      out_l[s] = tanhf(mix_l * master_vol);
      out_r[s] = tanhf(mix_r * master_vol);
    }
  }
}
