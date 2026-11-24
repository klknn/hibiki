module engine.instruments.builtin_resona;

import core.stdc.math : atan2, cos, cosf, expf, fabsf, floor, pow, powf, sin, sinf,
  sqrtf, tanhf;
import core.stdc.stdlib : calloc, free;
import engine.core.math : clampVal, midiNoteToHz, pi;

extern (C++,"hibiki") {

  enum kResonaMaxVoices = 8;
  enum kResonaNumModes = 16;
  enum kResonaNumParams = 16;
  enum kResonaBufSize = 4096;
  enum kResonaBufMask = kResonaBufSize - 1;

  enum ResonaParamId {
    P_RESONATOR_MODE = 0,
    P_EXCITER_TYPE = 1,
    P_EXCITER_LEVEL = 2,
    P_EXCITER_HARDNESS = 3,
    P_EXCITER_TIME = 4,
    P_DAMPING = 5,
    P_BRIGHTNESS = 6,
    P_DECAY = 7,
    P_RELEASE = 8,
    P_MATERIAL = 9,
    P_INHARMONICITY = 10,
    P_SPREAD = 11,
    P_STEREO_WIDTH = 12,
    P_TUNE_CENTS = 13,
    P_VOLUME = 14,
    P_ENABLE = 15,
  }

  struct ResonaMidiEvent {
    int sample_offset = 0;
    int pitch = 60;
    float velocity = 0.0f;
    bool is_note_on = false;
    float pan = 0.0f;
  }

  struct ResonaVoice {
    bool active = false;
    bool gate = false;
    int note = 60;
    float velocity = 0.0f;
    float pan = 0.0f;
    ulong age = 0;
    double base_freq = 440.0;

    // Exciter state
    int exc_sample = 0;
    int exc_len = 64;
    float bow_env = 0.0f;
    float exc_lpf = 0.0f;
    uint rng = 2463534242u;

    // Karplus-Strong waveguide state
    float[kResonaBufSize] delay_buf = 0.0f;
    int write_pos = 0;
    float lp_prev = 0.0f;
    float ap_x1 = 0.0f;
    float ap_y1 = 0.0f;
    float dc_x1 = 0.0f;
    float dc_y1 = 0.0f;
    float last_out = 0.0f;

    // 16-mode modal resonator bank state (coupled-form complex resonators)
    float[kResonaNumModes] mode_re = 0.0f;
    float[kResonaNumModes] mode_im = 0.0f;
    float[kResonaNumModes] mode_cos = 1.0f;
    float[kResonaNumModes] mode_sin = 0.0f;
    float[kResonaNumModes] mode_r = 0.999f;
    float[kResonaNumModes] mode_gain = 0.0f;

    float env_energy = 0.0f;
  }

  struct ResonaDspState {
    float[kResonaNumParams] params = 0.0f;
    ResonaVoice[kResonaMaxVoices] voices;
    ulong voice_counter = 0;
    double sample_rate = 48000.0;
  }

  private float resonaNextNoise(ref uint rng) @nogc nothrow pure @safe {
    uint x = rng;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    rng = x;
    return (cast(float)(x & 0x00FFFFFFu) / 8388608.0f) - 1.0f;
  }

  private float resonaModalBaseRatio(int material, int k) @nogc nothrow pure @safe {
    // 16 mode frequency ratios for Harmonic / Marimba / Bell / Plate
    static immutable float[16] kMarimba = [
      1.0f, 3.93f, 9.54f, 16.0f, 24.5f, 34.0f, 45.0f, 57.0f, 70.0f, 84.0f,
      99.0f, 115.0f, 132.0f, 150.0f, 169.0f, 189.0f
    ];
    static immutable float[16] kBell = [
      1.0f, 2.0f, 2.4f, 3.0f, 4.0f, 4.5f, 5.4f, 6.2f, 7.1f, 8.2f, 9.3f, 10.5f,
      11.8f, 13.1f, 14.6f, 16.0f
    ];
    static immutable float[16] kPlate = [
      1.0f, 1.59f, 2.14f, 2.30f, 2.65f, 2.92f, 3.16f, 3.50f, 3.89f, 4.18f,
      4.60f, 5.02f, 5.44f, 5.91f, 6.38f, 6.90f
    ];
    if (k <= 0)
      return 1.0f;
    if (k >= 16)
      k = 15;
    switch (material) {
    case 1:
      return kMarimba[k];
    case 2:
      return kBell[k];
    case 3:
      return kPlate[k];
    default:
      return cast(float)(k + 1);
    }
  }

  private void resonaConfigureModalBank(ref ResonaVoice v,
      const(ResonaDspState)* st, double sr, bool released) @nogc nothrow {
    int material = cast(int)(st.params[ResonaParamId.P_MATERIAL] * 3.0f + 0.5f);
    material = clampVal(material, 0, 3);
    float inharm = st.params[ResonaParamId.P_INHARMONICITY];
    float spread = st.params[ResonaParamId.P_SPREAD];
    float damping = st.params[ResonaParamId.P_DAMPING];
    float brightness = st.params[ResonaParamId.P_BRIGHTNESS];
    float decay_s = 0.08f * powf(75.0f, st.params[ResonaParamId.P_DECAY]); // 0.08..6.0s
    float release_s = 0.02f * powf(100.0f, st.params[ResonaParamId.P_RELEASE]); // 0.02..2.0s
    float base_tau = released ? (release_s < decay_s ? release_s : decay_s) : decay_s;

    double tune_cents = (cast(double)st.params[ResonaParamId.P_TUNE_CENTS] - 0.5) * 200.0;
    double f0 = v.base_freq * pow(2.0, tune_cents / 1200.0);

    foreach (k; 0 .. kResonaNumModes) {
      float r_base = resonaModalBaseRatio(material, k);
      float ratio = r_base;
      if (k > 0) {
        ratio = r_base * sqrtf(1.0f + inharm * 0.15f * cast(float)(k * k));
        ratio = 1.0f + (ratio - 1.0f) * (0.5f + spread);
      }
      double fk = f0 * cast(double)ratio;
      if (fk >= 0.45 * sr || fk < 10.0) {
        v.mode_gain[k] = 0.0f;
        v.mode_r[k] = 0.0f;
        v.mode_cos[k] = 1.0f;
        v.mode_sin[k] = 0.0f;
        continue;
      }
      double w = 2.0 * pi * fk / sr;
      v.mode_cos[k] = cast(float)cos(w);
      v.mode_sin[k] = cast(float)sin(w);

      // Higher modes decay faster with damping
      float tau_k = base_tau / (1.0f + damping * cast(float)k * 0.6f);
      if (tau_k < 0.005f)
        tau_k = 0.005f;
      v.mode_r[k] = expf(-1.0f / (tau_k * cast(float)sr));

      // Mode amplitude rolloff controlled by brightness
      float rolloff = 1.0f / powf(cast(float)(k + 1), 1.5f - brightness * 1.1f);
      v.mode_gain[k] = rolloff * 0.35f;
    }
  }

  private void resonaResetVoice(ref ResonaVoice v) @nogc nothrow {
    v.active = false;
    v.gate = false;
    v.exc_sample = 0;
    v.bow_env = 0.0f;
    v.exc_lpf = 0.0f;
    v.write_pos = 0;
    v.lp_prev = 0.0f;
    v.ap_x1 = 0.0f;
    v.ap_y1 = 0.0f;
    v.dc_x1 = 0.0f;
    v.dc_y1 = 0.0f;
    v.last_out = 0.0f;
    v.env_energy = 0.0f;
    foreach (i; 0 .. kResonaBufSize) {
      v.delay_buf[i] = 0.0f;
    }
    foreach (k; 0 .. kResonaNumModes) {
      v.mode_re[k] = 0.0f;
      v.mode_im[k] = 0.0f;
    }
  }

  double d_resona_get_default_value(int id) @nogc nothrow pure @safe {
    switch (id) {
    case ResonaParamId.P_RESONATOR_MODE:
      return 0.0; // String
    case ResonaParamId.P_EXCITER_TYPE:
      return 0.0; // Mallet
    case ResonaParamId.P_EXCITER_LEVEL:
      return 0.8;
    case ResonaParamId.P_EXCITER_HARDNESS:
      return 0.5;
    case ResonaParamId.P_EXCITER_TIME:
      return 0.3;
    case ResonaParamId.P_DAMPING:
      return 0.25;
    case ResonaParamId.P_BRIGHTNESS:
      return 0.7;
    case ResonaParamId.P_DECAY:
      return 0.65;
    case ResonaParamId.P_RELEASE:
      return 0.35;
    case ResonaParamId.P_MATERIAL:
      return 0.0;
    case ResonaParamId.P_INHARMONICITY:
      return 0.0;
    case ResonaParamId.P_SPREAD:
      return 0.5;
    case ResonaParamId.P_STEREO_WIDTH:
      return 0.35;
    case ResonaParamId.P_TUNE_CENTS:
      return 0.5; // 0 cents
    case ResonaParamId.P_VOLUME:
      return 0.8;
    case ResonaParamId.P_ENABLE:
      return 1.0;
    default:
      return 0.0;
    }
  }

  ResonaDspState* d_resona_create() @nogc nothrow {
    auto st = cast(ResonaDspState*)calloc(1, ResonaDspState.sizeof);
    if (st is null)
      return null;
    st.sample_rate = 48000.0;
    foreach (i; 0 .. kResonaNumParams) {
      st.params[i] = cast(float)d_resona_get_default_value(i);
    }
    d_resona_reset(st);
    return st;
  }

  void d_resona_destroy(ResonaDspState* state) @nogc nothrow {
    if (state !is null)
      free(state);
  }

  void d_resona_reset(ResonaDspState* state) @nogc nothrow {
    if (state is null)
      return;
    state.voice_counter = 0;
    foreach (i; 0 .. kResonaMaxVoices) {
      resonaResetVoice(state.voices[i]);
      state.voices[i].rng = 0x12345678u + cast(uint)(i * 2654435761u);
    }
  }

  void d_resona_set_parameter(ResonaDspState* state, uint id, float value) @nogc nothrow {
    if (state is null || id >= kResonaNumParams)
      return;
    state.params[id] = clampVal(value, 0.0f, 1.0f);
  }

  float d_resona_get_parameter(const(ResonaDspState)* state, uint id) @nogc nothrow {
    if (state is null || id >= kResonaNumParams)
      return 0.0f;
    return state.params[id];
  }

  private void resonaTriggerVoice(ResonaDspState* state, int pitch,
      float velocity, float pan, double sr) @nogc nothrow {
    int slot = -1;
    foreach (i; 0 .. kResonaMaxVoices) {
      if (!state.voices[i].active) {
        slot = i;
        break;
      }
    }
    if (slot < 0) {
      ulong oldest = ulong.max;
      slot = 0;
      foreach (i; 0 .. kResonaMaxVoices) {
        if (state.voices[i].age < oldest) {
          oldest = state.voices[i].age;
          slot = i;
        }
      }
    }

    auto v = &state.voices[slot];
    uint saved_rng = v.rng;
    resonaResetVoice(*v);
    v.rng = saved_rng != 0 ? saved_rng : 0x9E3779B9u;
    v.active = true;
    v.gate = true;
    v.note = pitch;
    v.velocity = clampVal(velocity, 0.05f, 1.0f);
    v.pan = clampVal(pan, -1.0f, 1.0f);
    v.age = ++state.voice_counter;
    v.base_freq = midiNoteToHz(pitch);
    v.env_energy = 1.0f;

    int exc_type = cast(int)(state.params[ResonaParamId.P_EXCITER_TYPE] * 3.0f + 0.5f);
    exc_type = clampVal(exc_type, 0, 3);
    float exc_time = state.params[ResonaParamId.P_EXCITER_TIME];
    float hardness = state.params[ResonaParamId.P_EXCITER_HARDNESS];

    if (exc_type == 0) {
      // Mallet: 1..12 ms raised-cosine impact (harder = shorter)
      float ms = 12.0f - hardness * 10.5f;
      v.exc_len = cast(int)(ms * 0.001f * sr);
      if (v.exc_len < 8)
        v.exc_len = 8;
    } else if (exc_type == 1) {
      // Pick: short crisp pluck (~0.5..3 ms)
      float ms = 0.5f + (1.0f - hardness) * 2.5f;
      v.exc_len = cast(int)(ms * 0.001f * sr);
      if (v.exc_len < 4)
        v.exc_len = 4;
    } else if (exc_type == 2) {
      // Noise burst: 5..80 ms
      float ms = 5.0f + exc_time * 75.0f;
      v.exc_len = cast(int)(ms * 0.001f * sr);
      if (v.exc_len < 16)
        v.exc_len = 16;
    } else {
      // Bow: continuous while gate is true
      v.exc_len = 0;
      v.bow_env = 0.0f;
    }

    resonaConfigureModalBank(*v, state, sr, false);
  }

  void d_resona_process(ResonaDspState* state, float* out_l, float* out_r,
      int num_samples,
      double sample_rate, const(ResonaMidiEvent)* events, int num_events) @nogc nothrow {
    if (state is null || out_l is null || out_r is null || num_samples <= 0)
      return;
    double sr = sample_rate > 0.0 ? sample_rate : 48000.0;
    state.sample_rate = sr;

    foreach (i; 0 .. num_samples) {
      out_l[i] = 0.0f;
      out_r[i] = 0.0f;
    }
    if (state.params[ResonaParamId.P_ENABLE] < 0.5f)
      return;

    const int res_mode = (state.params[ResonaParamId.P_RESONATOR_MODE] >= 0.5f) ? 1 : 0;
    int exc_type = cast(int)(state.params[ResonaParamId.P_EXCITER_TYPE] * 3.0f + 0.5f);
    exc_type = clampVal(exc_type, 0, 3);
    const float exc_level = state.params[ResonaParamId.P_EXCITER_LEVEL];
    const float hardness = state.params[ResonaParamId.P_EXCITER_HARDNESS];
    const float exc_time = state.params[ResonaParamId.P_EXCITER_TIME];
    const float damping = state.params[ResonaParamId.P_DAMPING];
    const float brightness = state.params[ResonaParamId.P_BRIGHTNESS];
    const float decay_s = 0.08f * powf(75.0f, state.params[ResonaParamId.P_DECAY]);
    const float release_s = 0.02f * powf(100.0f, state.params[ResonaParamId
        .P_RELEASE]);
    const float stereo_w = state.params[ResonaParamId.P_STEREO_WIDTH];
    const double tune_cents = (cast(double)state.params[ResonaParamId
        .P_TUNE_CENTS] - 0.5) * 200.0;
    const double tune_ratio = pow(2.0, tune_cents / 1200.0);
    const float master_vol = state.params[ResonaParamId.P_VOLUME];

    // Precompute string damping coefficient d in [0.02, 0.5]
    const float str_d = 0.02f + damping * 0.48f;
    const float exc_lp_alpha = 0.08f + brightness * 0.90f;

    int ev_idx = 0;
    foreach (s; 0 .. num_samples) {
      while (ev_idx < num_events && events !is null && events[ev_idx]
          .sample_offset <= s) {
        const ev = events[ev_idx];
        if (ev.is_note_on && ev.velocity > 0.0f) {
          resonaTriggerVoice(state, ev.pitch, ev.velocity, ev.pan, sr);
        } else {
          foreach (vi; 0 .. kResonaMaxVoices) {
            if (state.voices[vi].active && state.voices[vi].note == ev.pitch) {
              state.voices[vi].gate = false;
              resonaConfigureModalBank(state.voices[vi], state, sr, true);
            }
          }
        }
        ev_idx++;
      }

      float mix_l = 0.0f;
      float mix_r = 0.0f;

      foreach (vi; 0 .. kResonaMaxVoices) {
        auto v = &state.voices[vi];
        if (!v.active)
          continue;

        // 1. Compute exciter sample
        float exc = 0.0f;
        if (exc_type == 0) {
          // Mallet: smooth raised-cosine pulse + slight click at high hardness
          if (v.exc_sample < v.exc_len) {
            float t = cast(float)v.exc_sample / cast(float)v.exc_len;
            float pulse = 0.5f * (1.0f - cosf(2.0f * cast(float)pi * t));
            float noise_part = resonaNextNoise(v.rng) * hardness * 0.25f;
            exc = (pulse + noise_part * pulse) * v.velocity * exc_level;
            v.exc_sample++;
          }
        } else if (exc_type == 1) {
          // Pick: crisp bipolar transient + bright noise
          if (v.exc_sample < v.exc_len) {
            float t = cast(float)v.exc_sample / cast(float)v.exc_len;
            float env = expf(-4.0f * t);
            float n = resonaNextNoise(v.rng);
            float imp = (v.exc_sample == 0) ? 1.0f : ((v.exc_sample == 1) ? -0.6f : 0.0f);
            exc = (imp * 0.7f + n * 0.6f * env) * v.velocity * exc_level;
            v.exc_sample++;
          }
        } else if (exc_type == 2) {
          // Noise burst: exponentially decaying filtered noise
          if (v.exc_sample < v.exc_len) {
            float t = cast(float)v.exc_sample / cast(float)v.exc_len;
            float env = expf(-3.5f * t);
            float n = resonaNextNoise(v.rng);
            v.exc_lpf += exc_lp_alpha * (n - v.exc_lpf);
            exc = v.exc_lpf * env * v.velocity * exc_level * 0.85f;
            v.exc_sample++;
          }
        } else {
          // Bow: continuous stick-slip friction excitation while gate is held
          float atk_s = 0.015f + exc_time * 0.18f;
          float atk_step = 1.0f / (atk_s * cast(float)sr);
          if (v.gate) {
            v.bow_env += atk_step;
            if (v.bow_env > 1.0f)
              v.bow_env = 1.0f;
          } else {
            v.bow_env -= atk_step * 2.5f;
            if (v.bow_env < 0.0f)
              v.bow_env = 0.0f;
          }
          if (v.bow_env > 1e-5f) {
            float bow_vel = (0.35f + hardness * 0.65f) * v.velocity * v.bow_env;
            float delta_v = bow_vel - v.last_out;
            // Nonlinear friction force + rosin noise
            float friction = tanhf(delta_v * (2.5f + hardness * 3.0f)) * 0.06f;
            float rosin = resonaNextNoise(v.rng) * 0.025f * v.bow_env;
            exc = (friction + rosin) * exc_level;
          }
        }

        // 2. Drive resonator
        float sig_l = 0.0f;
        float sig_r = 0.0f;

        if (res_mode == 0) {
          // Karplus-Strong waveguide string with exact LPF phase compensation
          // + Thiran 1st-order allpass fractional delay
          double freq = v.base_freq * tune_ratio;
          if (freq < 20.0)
            freq = 20.0;
          if (freq > sr * 0.4)
            freq = sr * 0.4;
          double period = sr / freq;
          double w = 2.0 * pi * freq / sr;
          // Phase delay of 2-point FIR H(z) = (1-d) + d*z^-1
          double re_lp = (1.0 - cast(double)str_d) + cast(double)str_d * cos(w);
          double im_lp = -cast(double)str_d * sin(w);
          double tau_lp = (w > 1e-9) ? (-atan2(im_lp, re_lp) / w) : cast(double)str_d;

          double d_exact = period - tau_lp;
          if (d_exact < 2.0)
            d_exact = 2.0;
          if (d_exact > kResonaBufSize - 4)
            d_exact = kResonaBufSize - 4;
          int d_int = cast(int)floor(d_exact - 0.5);
          if (d_int < 1)
            d_int = 1;
          double frac = d_exact - cast(double)d_int;
          float ap_c = cast(float)((1.0 - frac) / (1.0 + frac));

          int read_pos = (v.write_pos - d_int) & kResonaBufMask;
          float delayed = v.delay_buf[read_pos];

          // 2-point FIR damping LPF
          float lp_out = (1.0f - str_d) * delayed + str_d * v.lp_prev;
          v.lp_prev = delayed;

          // Thiran 1st-order allpass fractional delay
          float ap_out = ap_c * lp_out + v.ap_x1 - ap_c * v.ap_y1;
          v.ap_x1 = lp_out;
          v.ap_y1 = ap_out;

          // Feedback gain for target RT60
          float rt60 = v.gate ? decay_s : (release_s < decay_s ? release_s : decay_s);
          if (rt60 < 0.02f)
            rt60 = 0.02f;
          float fb = cast(float)pow(0.001, period / (cast(double)rt60 * sr));
          fb = clampVal(fb, 0.85f, 0.9997f);

          float next_val = ap_out * fb + exc;
          // Soft safety limiter in feedback loop (especially for Bow mode)
          if (next_val > 1.5f || next_val < -1.5f) {
            next_val = 1.5f * tanhf(next_val / 1.5f);
          }

          v.delay_buf[v.write_pos] = next_val;
          v.write_pos = (v.write_pos + 1) & kResonaBufMask;

          // DC blocker on output
          float dc_out = next_val - v.dc_x1 + 0.995f * v.dc_y1;
          v.dc_x1 = next_val;
          v.dc_y1 = dc_out;
          v.last_out = dc_out;

          // Stereo tap slightly offset along the string
          int tap_off = (d_int > 4) ? (d_int / 4) : 1;
          float tap_val = v.delay_buf[(v.write_pos - tap_off) & kResonaBufMask];
          sig_l = dc_out;
          sig_r = dc_out * (1.0f - stereo_w * 0.45f) + tap_val * (stereo_w * 0.45f);
        } else {
          // 16-mode modal resonator bank (coupled-form complex resonators)
          float sum_l = 0.0f;
          float sum_r = 0.0f;
          foreach (k; 0 .. kResonaNumModes) {
            float gk = v.mode_gain[k];
            if (gk <= 0.0f)
              continue;
            float rk = v.mode_r[k];
            float ck = v.mode_cos[k];
            float sk = v.mode_sin[k];
            float re = v.mode_re[k];
            float im = v.mode_im[k];
            float nre = rk * (ck * re - sk * im) + exc * gk;
            float nim = rk * (sk * re + ck * im);
            v.mode_re[k] = nre;
            v.mode_im[k] = nim;
            // Odd/even mode stereo panning
            float pan_k = ((k & 1) == 0 ? -1.0f : 1.0f) * stereo_w * 0.5f;
            sum_l += nim * (1.0f - pan_k);
            sum_r += nim * (1.0f + pan_k);
          }
          v.last_out = 0.5f * (sum_l + sum_r);
          sig_l = sum_l;
          sig_r = sum_r;
        }

        // Voice pan & accumulate
        float gl = (v.pan > 0.0f) ? (1.0f - v.pan) : 1.0f;
        float gr = (v.pan < 0.0f) ? (1.0f + v.pan) : 1.0f;
        mix_l += sig_l * gl;
        mix_r += sig_r * gr;

        // Track energy for voice auto-deactivation
        float abs_o = fabsf(sig_l) + fabsf(sig_r);
        v.env_energy = v.env_energy * 0.999f + abs_o * 0.001f;
        if (!v.gate && v.exc_sample >= v.exc_len && v.bow_env <= 1e-5f && v
            .env_energy < 1e-5f) {
          v.active = false;
        }
      }

      out_l[s] = tanhf(mix_l * master_vol);
      out_r[s] = tanhf(mix_r * master_vol);
    }
  }
}
