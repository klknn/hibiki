module engine.instruments.builtin_nebula;

import core.stdc.math : cosf, expf, fabsf, powf, sinf, sqrtf, tanf;
import core.stdc.stdlib : calloc, free;
import engine.core.math : clampVal, pi;
import engine.instruments.adsr : Adsr;

extern (C++,"hibiki") {

  enum kNebulaMaxVoices = 4;
  enum kNebulaMaxGrainsPerVoice = 64;
  enum kNebulaNumParams = 19;
  enum kNebulaMaxBufferFrames = 192000; // 4 seconds @ 48 kHz
  enum kNebulaDefaultFrames = 96000; // 2 seconds @ 48 kHz

  enum NebulaParamId {
    P_MODE = 0,
    P_POSITION = 1,
    P_SPRAY = 2,
    P_GRAIN_SIZE = 3,
    P_DENSITY = 4,
    P_PITCH = 5,
    P_PITCH_RAND = 6,
    P_WINDOW = 7,
    P_PAN_SPREAD = 8,
    P_LIVE_CAPTURE = 9,
    P_AMP_A = 10,
    P_AMP_D = 11,
    P_AMP_S = 12,
    P_AMP_R = 13,
    P_FILT_CUT = 14,
    P_FILT_RES = 15,
    P_ROOT_NOTE = 16,
    P_VOLUME = 17,
    P_ENABLE = 18,
  }

  struct NebulaMidiEvent {
    int sample_offset = 0;
    int pitch = 60;
    float velocity = 0.0f;
    bool is_note_on = false;
    float pan = 0.0f;
  }

  struct NebulaZdfSvf {
    float ic1eq = 0.0f;
    float ic2eq = 0.0f;

    void reset() nothrow @nogc @safe {
      ic1eq = 0.0f;
      ic2eq = 0.0f;
    }

    float processLp(float v0, float g, float k) nothrow @nogc @safe {
      const float a1 = 1.0f / (1.0f + g * (g + k));
      const float a2 = g * a1;
      const float a3 = g * a2;
      const float v3 = v0 - ic2eq;
      const float v1 = a1 * ic1eq + a2 * v3;
      const float v2 = ic2eq + a2 * ic1eq + a3 * v3;
      ic1eq = 2.0f * v1 - ic1eq;
      ic2eq = 2.0f * v2 - ic2eq;
      return v2;
    }
  }

  struct NebulaGrain {
    bool active = false;
    double read_pos = 0.0;
    double read_inc = 1.0;
    float age_samples = 0.0f;
    float duration_samples = 2048.0f;
    float pan_l = 0.70710678f;
    float pan_r = 0.70710678f;
  }

  struct NebulaVoice {
    bool active = false;
    bool held = false;
    int note = 60;
    float velocity = 0.0f;
    float pan = 0.0f;
    float spawn_countdown = 0.0f;
    double loop_cursor = 0.0;
    Adsr amp_env;
    NebulaZdfSvf filt_l;
    NebulaZdfSvf filt_r;
    NebulaGrain[kNebulaMaxGrainsPerVoice] grains;
    ulong age = 0;
  }

  struct NebulaDspState {
    float[kNebulaNumParams] params = 0.0f;
    NebulaVoice[kNebulaMaxVoices] voices;
    float* sample_l = null;
    float* sample_r = null;
    int sample_length = 0;
    double sample_buf_sr = 48000.0;

    float* cap_l = null;
    float* cap_r = null;
    int cap_length = 0;
    int cap_write = 0;
    double cap_sr = 48000.0;
    bool was_capturing = false;
    bool use_capture_buf = false;

    ulong voice_counter = 0;
    uint rng_state = 0x3C6EF35Fu;
    double sample_rate = 48000.0;
  }

  extern (D) private float nextRand01(ref uint rng) nothrow @nogc @safe {
    rng = rng * 1664525u + 1013904223u;
    return cast(float)(rng >> 8) / 16777216.0f;
  }

  extern (D) private float nextRandSigned(ref uint rng) nothrow @nogc @safe {
    return nextRand01(rng) * 2.0f - 1.0f;
  }

  extern (D) private float evalWindow(int shape, float t) nothrow @nogc @safe {
    const float u = clampVal(t, 0.0f, 1.0f);
    if (shape == 1) {
      // Tukey (alpha = 0.4)
      if (u < 0.2f)
        return 0.5f * (1.0f - cosf(cast(float)pi * u / 0.2f));
      if (u > 0.8f)
        return 0.5f * (1.0f - cosf(cast(float)pi * (1.0f - u) / 0.2f));
      return 1.0f;
    }
    if (shape == 2) {
      // Triangle
      return u < 0.5f ? (2.0f * u) : (2.0f * (1.0f - u));
    }
    if (shape == 3) {
      // Percussive (smooth raised-cosine attack + exponential tail reaching 0 at u=1)
      if (u < 0.08f)
        return 0.5f * (1.0f - cosf(cast(float)pi * u / 0.08f));
      const float tail = (u - 0.08f) / 0.92f;
      return expf(-3.5f * tail) * (1.0f - tail);
    }
    // Hann (default)
    return 0.5f * (1.0f - cosf(2.0f * cast(float)pi * u));
  }

  extern (D) private void populateDefaultSample(NebulaDspState* state) nothrow @nogc @trusted {
    if (state is null || state.sample_l is null || state.sample_r is null)
      return;
    const double sr = 48000.0;
    state.sample_length = kNebulaDefaultFrames;
    state.sample_buf_sr = sr;
    enum float twoPi = 2.0f * cast(float)pi;
    // Rich evolving harmonic pad (C4 + G4 + C5 + D5) so Nebula plays out of the box
    foreach (i; 0 .. kNebulaDefaultFrames) {
      const float t = cast(float)i / cast(float)sr;
      const float morph = 0.5f + 0.5f * sinf(twoPi * 0.5f * t);
      const float f0 = 261.625565f; // C4
      const float s1 = sinf(twoPi * f0 * t) * 0.40f;
      const float s2 = sinf(twoPi * f0 * 1.4983f * t + 0.3f) * (0.25f + 0.15f * morph);
      const float s3 = sinf(twoPi * f0 * 2.0f * t + 1.1f) * (0.20f * (1.0f - 0.5f * morph));
      const float s4 = sinf(twoPi * f0 * 2.2449f * t) * (0.12f * morph);
      state.sample_l[i] = s1 + s2 + s3 + s4;
      state.sample_r[i] = s1 + s2 * 0.92f - s3 * 0.85f + s4;
    }
  }

  extern (D) private void syncVoiceEnv(const NebulaDspState* state, ref NebulaVoice v) nothrow @nogc @safe {
    v.amp_env.setNormalized(state.params[NebulaParamId.P_AMP_A],
        state.params[NebulaParamId.P_AMP_D],
        state.params[NebulaParamId.P_AMP_S],
        state.params[NebulaParamId.P_AMP_R]);
  }

  double d_nebula_get_default_value(int id) nothrow @nogc @safe {
    switch (id) {
    case NebulaParamId.P_MODE:
      return 0.0; // Classic
    case NebulaParamId.P_POSITION:
      return 0.25;
    case NebulaParamId.P_SPRAY:
      return 0.15;
    case NebulaParamId.P_GRAIN_SIZE:
      return 0.50; // ~50 ms
    case NebulaParamId.P_DENSITY:
      return 0.45; // ~14 overlapping grains
    case NebulaParamId.P_PITCH:
      return 0.50; // 0 semitones
    case NebulaParamId.P_PITCH_RAND:
      return 0.0;
    case NebulaParamId.P_WINDOW:
      return 0.0; // Hann
    case NebulaParamId.P_PAN_SPREAD:
      return 0.50;
    case NebulaParamId.P_LIVE_CAPTURE:
      return 0.0;
    case NebulaParamId.P_AMP_A:
      return 0.05;
    case NebulaParamId.P_AMP_D:
      return 0.35;
    case NebulaParamId.P_AMP_S:
      return 0.90;
    case NebulaParamId.P_AMP_R:
      return 0.30;
    case NebulaParamId.P_FILT_CUT:
      return 0.95;
    case NebulaParamId.P_FILT_RES:
      return 0.10;
    case NebulaParamId.P_ROOT_NOTE:
      return 60.0 / 127.0; // C4
    case NebulaParamId.P_VOLUME:
      return 0.80;
    case NebulaParamId.P_ENABLE:
      return 1.0;
    default:
      return 0.0;
    }
  }

  NebulaDspState* d_nebula_create() nothrow @nogc @trusted {
    auto s = cast(NebulaDspState*)calloc(1, NebulaDspState.sizeof);
    if (s is null)
      return null;
    s.sample_l = cast(float*)calloc(kNebulaMaxBufferFrames, float.sizeof);
    s.sample_r = cast(float*)calloc(kNebulaMaxBufferFrames, float.sizeof);
    s.cap_l = cast(float*)calloc(kNebulaMaxBufferFrames, float.sizeof);
    s.cap_r = cast(float*)calloc(kNebulaMaxBufferFrames, float.sizeof);
    if (s.sample_l is null || s.sample_r is null || s.cap_l is null || s.cap_r is null) {
      d_nebula_destroy(s);
      return null;
    }
    d_nebula_reset(s);
    return s;
  }

  void d_nebula_destroy(NebulaDspState* state) nothrow @nogc @trusted {
    if (state is null)
      return;
    if (state.sample_l !is null)
      free(state.sample_l);
    if (state.sample_r !is null)
      free(state.sample_r);
    if (state.cap_l !is null)
      free(state.cap_l);
    if (state.cap_r !is null)
      free(state.cap_r);
    free(state);
  }

  void d_nebula_reset(NebulaDspState* state) nothrow @nogc @trusted {
    if (state is null)
      return;
    foreach (i; 0 .. kNebulaNumParams) {
      state.params[i] = cast(float)d_nebula_get_default_value(i);
    }
    state.voice_counter = 0;
    state.rng_state = 0x3C6EF35Fu;
    state.cap_length = 0;
    state.cap_write = 0;
    state.was_capturing = false;
    state.use_capture_buf = false;
    foreach (ref v; state.voices) {
      v = NebulaVoice.init;
      syncVoiceEnv(state, v);
    }
    populateDefaultSample(state);
  }

  void d_nebula_set_parameter(NebulaDspState* state, uint id, float value) nothrow @nogc @safe {
    if (state is null || id >= kNebulaNumParams)
      return;
    state.params[id] = clampVal(value, 0.0f, 1.0f);
    if (id >= NebulaParamId.P_AMP_A && id <= NebulaParamId.P_AMP_R) {
      foreach (ref v; state.voices) {
        syncVoiceEnv(state, v);
      }
    }
  }

  float d_nebula_get_parameter(const NebulaDspState* state, uint id) nothrow @nogc @safe {
    if (state is null || id >= kNebulaNumParams)
      return 0.0f;
    return state.params[id];
  }

  bool d_nebula_load_sample(NebulaDspState* state, const float* interleaved,
      int num_frames, int channels, double sample_rate) nothrow @nogc @trusted {
    if (state is null || interleaved is null || num_frames <= 0 || channels <= 0 ||
        state.sample_l is null || state.sample_r is null)
      return false;
    const int n = num_frames < kNebulaMaxBufferFrames ? num_frames : kNebulaMaxBufferFrames;
    foreach (i; 0 .. n) {
      if (channels == 1) {
        const float v = interleaved[i];
        state.sample_l[i] = v;
        state.sample_r[i] = v;
      } else {
        state.sample_l[i] = interleaved[i * channels];
        state.sample_r[i] = interleaved[i * channels + 1];
      }
    }
    state.sample_length = n;
    state.sample_buf_sr = sample_rate > 0.0 ? sample_rate : 48000.0;
    state.use_capture_buf = false;
    return true;
  }

  int d_nebula_get_active_grain_count(const NebulaDspState* state) nothrow @nogc @safe {
    if (state is null)
      return 0;
    int count = 0;
    foreach (ref v; state.voices) {
      if (!v.active && v.amp_env.isIdle())
        continue;
      foreach (ref g; v.grains) {
        if (g.active)
          count++;
      }
    }
    return count;
  }

  extern (D) private void triggerNoteOn(NebulaDspState* state, int pitch, float velocity,
      float pan) nothrow @nogc @safe {
    int target = -1;
    foreach (i; 0 .. kNebulaMaxVoices) {
      if (!state.voices[i].active && state.voices[i].amp_env.isIdle()) {
        target = cast(int)i;
        break;
      }
    }
    if (target < 0) {
      ulong minAge = ulong.max;
      foreach (i; 0 .. kNebulaMaxVoices) {
        if (state.voices[i].age < minAge) {
          minAge = state.voices[i].age;
          target = cast(int)i;
        }
      }
    }
    if (target < 0)
      target = 0;

    auto v = &state.voices[target];
    v.active = true;
    v.held = true;
    v.note = pitch;
    v.velocity = clampVal(velocity, 0.0f, 1.0f);
    v.pan = clampVal(pan, -1.0f, 1.0f);
    v.spawn_countdown = 0.0f;
    v.age = ++state.voice_counter;

    const int bufLen = state.use_capture_buf ? state.cap_length : state
      .sample_length;
    v.loop_cursor = cast(double)(
        state.params[NebulaParamId.P_POSITION] * cast(float)(bufLen > 0 ? bufLen : 1));

    foreach (ref g; v.grains) {
      g.active = false;
    }
    v.filt_l.reset();
    v.filt_r.reset();
    syncVoiceEnv(state, *v);
    v.amp_env.noteOn();
  }

  extern (D) private void triggerNoteOff(NebulaDspState* state, int pitch) nothrow @nogc @safe {
    foreach (ref v; state.voices) {
      if (v.active && (pitch < 0 || pitch > 127 || v.note == pitch)) {
        v.held = false;
        v.amp_env.noteOff();
      }
    }
  }

  extern (D) private void spawnGrain(NebulaDspState* state, ref NebulaVoice v,
      int mode, int bufLen, double bufSr, double sr, float grainLenSamples, int rootNote) nothrow @nogc @safe {
    if (bufLen <= 1)
      return;
    // Find an inactive grain slot (never abruptly steal mid-envelope to avoid clicks)
    int slot = -1;
    foreach (idx; 0 .. kNebulaMaxGrainsPerVoice) {
      if (!v.grains[idx].active) {
        slot = cast(int)idx;
        break;
      }
    }
    if (slot < 0)
      return;

    const float posNorm = state.params[NebulaParamId.P_POSITION];
    const float spray = state.params[NebulaParamId.P_SPRAY];
    const float pitchSemi = (state.params[NebulaParamId.P_PITCH] - 0.5f) * 48.0f;
    const float pitchRand = state.params[NebulaParamId.P_PITCH_RAND] * 12.0f;
    const float panSpread = state.params[NebulaParamId.P_PAN_SPREAD];

    double startPos = 0.0;
    if (mode == 1) {
      // Loop: scan continuously from loop_cursor
      startPos = v.loop_cursor + cast(double)(
          nextRandSigned(state.rng_state) * spray * 0.25f * cast(float)bufLen);
    } else if (mode == 2) {
      // Cloud: broader stochastic scatter around Position
      const float cloudSpray = 0.08f + spray * 0.5f;
      startPos = cast(double)posNorm * cast(double)bufLen + cast(double)(
          nextRandSigned(state.rng_state) * cloudSpray * cast(float)bufLen);
    } else {
      // Classic: Position + Spray jitter
      startPos = cast(double)posNorm * cast(double)bufLen + cast(double)(
          nextRandSigned(state.rng_state) * spray * 0.5f * cast(float)bufLen);
    }

    // Wrap startPos cleanly into [0, bufLen)
    const double lenD = cast(double)bufLen;
    while (startPos < 0.0)
      startPos += lenD;
    while (startPos >= lenD)
      startPos -= lenD;

    const float randSemi = nextRandSigned(state.rng_state) * pitchRand;
    const float totalSemi = cast(float)(v.note - rootNote) + pitchSemi + randSemi;
    const double readInc = cast(double)powf(2.0f, totalSemi / 12.0f) * (bufSr / sr);

    const float gPan = clampVal(nextRandSigned(state.rng_state) * panSpread, -1.0f,
        1.0f);
    const float angle = (gPan + 1.0f) * 0.25f * cast(float)pi;

    auto g = &v.grains[slot];
    g.active = true;
    g.read_pos = startPos;
    g.read_inc = readInc > 0.01 ? readInc : 0.01;
    g.age_samples = 0.0f;
    g.duration_samples = grainLenSamples;
    g.pan_l = cosf(angle);
    g.pan_r = sinf(angle);
  }

  void d_nebula_process(NebulaDspState* state, const float* in_l,
      const float* in_r,
      const float* sc_l, const float* sc_r, float* out_l, float* out_r,
      int num_samples,
      double sample_rate, const NebulaMidiEvent* events, int num_events) nothrow @nogc @trusted {
    if (out_l is null || out_r is null || num_samples <= 0)
      return;
    foreach (i; 0 .. num_samples) {
      out_l[i] = 0.0f;
      out_r[i] = 0.0f;
    }
    if (state is null || state.params[NebulaParamId.P_ENABLE] < 0.5f)
      return;

    const double sr = sample_rate > 0.0 ? sample_rate : 48000.0;
    state.sample_rate = sr;
    const float srF = cast(float)sr;

    // Live Capture from sidechain (preferred) or track input audio
    const bool capturing = state.params[NebulaParamId.P_LIVE_CAPTURE] >= 0.5f;
    if (capturing) {
      if (!state.was_capturing) {
        state.cap_write = 0;
        state.cap_length = 0;
        state.cap_sr = sr;
        state.was_capturing = true;
        state.use_capture_buf = true;
      }
      const(float)* srcL = sc_l !is null ? sc_l : in_l;
      const(float)* srcR = sc_r !is null ? sc_r : (in_r !is null ? in_r : srcL);
      if (srcL !is null && state.cap_l !is null && state.cap_r !is null) {
        foreach (i; 0 .. num_samples) {
          state.cap_l[state.cap_write] = srcL[i];
          state.cap_r[state.cap_write] = srcR !is null ? srcR[i] : srcL[i];
          state.cap_write++;
          if (state.cap_write >= kNebulaMaxBufferFrames)
            state.cap_write = 0;
          if (state.cap_length < kNebulaMaxBufferFrames)
            state.cap_length++;
        }
      }
    } else {
      state.was_capturing = false;
    }

    const(float)* bufL = state.use_capture_buf ? state.cap_l : state.sample_l;
    const(float)* bufR = state.use_capture_buf ? state.cap_r : state.sample_r;
    const int bufLen = state.use_capture_buf ? state.cap_length : state
      .sample_length;
    const double bufSr = state.use_capture_buf ? state.cap_sr : state
      .sample_buf_sr;

    const int mode = cast(int)(state.params[NebulaParamId.P_MODE] * 2.0f + 0.5f);
    const float grainMs = 5.0f * powf(100.0f, state.params[NebulaParamId
        .P_GRAIN_SIZE]); // 5..500 ms
    const float grainLenSamples = clampVal(grainMs * 0.001f * srF, 64.0f, srF);
    const float pDens = state.params[NebulaParamId.P_DENSITY];
    const float targetOverlap = 1.0f + 63.0f * pDens * pDens; // 1..64 simultaneous grains
    const float baseInterval = clampVal(grainLenSamples / targetOverlap, 8.0f, srF);
    const float overlapNorm = 0.55f / sqrtf(targetOverlap);
    const int winShape = cast(int)(state.params[NebulaParamId.P_WINDOW] * 3.0f + 0.5f);
    const int rootNote = cast(int)(state.params[NebulaParamId.P_ROOT_NOTE] * 127.0f + 0.5f);

    const float cutHz = clampVal(20.0f * powf(1000.0f,
        state.params[NebulaParamId.P_FILT_CUT]), 20.0f, srF * 0.45f);
    const float gFilt = tanf(cast(float)pi * cutHz / srF);
    const float kFilt = 2.0f - clampVal(state.params[NebulaParamId.P_FILT_RES], 0.0f,
        0.95f) * 1.9f;
    const float masterVol = state.params[NebulaParamId.P_VOLUME];

    int evIdx = 0;
    foreach (i; 0 .. num_samples) {
      while (events !is null && evIdx < num_events && events[evIdx].sample_offset <= i) {
        const auto ev = events[evIdx];
        if (ev.is_note_on && ev.velocity > 0.0f) {
          triggerNoteOn(state, ev.pitch, ev.velocity, ev.pan);
        } else {
          triggerNoteOff(state, ev.pitch);
        }
        evIdx++;
      }

      if (bufL is null || bufR is null || bufLen <= 1)
        continue;

      float mixL = 0.0f;
      float mixR = 0.0f;

      foreach (ref v; state.voices) {
        if (!v.active && v.amp_env.isIdle())
          continue;

        const float envVal = v.amp_env.process(srF);
        if (v.amp_env.isIdle()) {
          v.active = false;
          continue;
        }

        // Advance loop cursor in Loop mode
        if (mode == 1) {
          v.loop_cursor += bufSr / sr;
          if (v.loop_cursor >= cast(double)bufLen)
            v.loop_cursor -= cast(double)bufLen;
        }

        // Grain scheduler
        v.spawn_countdown -= 1.0f;
        if (v.spawn_countdown <= 0.0f) {
          spawnGrain(state, v, mode, bufLen, bufSr, sr, grainLenSamples, rootNote);
          if (mode == 2) {
            // Cloud: asynchronous stochastic spacing
            v.spawn_countdown = baseInterval * (0.35f + 1.3f * nextRand01(state
                .rng_state));
          } else {
            v.spawn_countdown = baseInterval;
          }
        }

        // Render all active grains (up to 64 per voice)
        float vL = 0.0f;
        float vR = 0.0f;
        const double lenD = cast(double)bufLen;
        foreach (ref g; v.grains) {
          if (!g.active)
            continue;
          const float phase = g.age_samples / g.duration_samples;
          if (phase >= 1.0f) {
            g.active = false;
            continue;
          }
          const float win = evalWindow(winShape, phase);
          const int idx0 = cast(int)g.read_pos % bufLen;
          const int idx1 = (idx0 + 1) % bufLen;
          const float frac = cast(float)(g.read_pos - cast(int)g.read_pos);
          const float sL = bufL[idx0] + frac * (bufL[idx1] - bufL[idx0]);
          const float sR = bufR[idx0] + frac * (bufR[idx1] - bufR[idx0]);

          vL += sL * win * g.pan_l;
          vR += sR * win * g.pan_r;

          g.read_pos += g.read_inc;
          if (g.read_pos >= lenD)
            g.read_pos -= lenD;
          g.age_samples += 1.0f;
        }

        vL *= overlapNorm;
        vR *= overlapNorm;

        // Per-voice ZDF lowpass filter
        vL = v.filt_l.processLp(vL, gFilt, kFilt);
        vR = v.filt_r.processLp(vR, gFilt, kFilt);

        const float gPanL = 1.0f - clampVal(v.pan, 0.0f, 1.0f);
        const float gPanR = 1.0f + clampVal(v.pan, -1.0f, 0.0f);
        const float gain = envVal * v.velocity;
        mixL += vL * gain * gPanL;
        mixR += vR * gain * gPanR;
      }

      out_l[i] = mixL * masterVol;
      out_r[i] = mixR * masterVol;
    }
  }
} // extern (C++, "hibiki")
