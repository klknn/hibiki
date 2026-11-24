module engine.instruments.builtin_kizami;

import core.stdc.math : cosf, expf, fabsf, floor, powf, sinf, sqrtf, tanf;
import core.stdc.stdlib : calloc, free;
import engine.core.math : clampVal, pi;
import engine.core.time_stretch : TimeStretcher, WarpMode;
import engine.instruments.adsr : Adsr;

extern (C++,"hibiki") {

  enum kKizamiMaxVoices = 16;
  enum kKizamiMaxSlices = 64;
  enum kKizamiMaxZones = 64;
  enum kKizamiMaxRrGroups = 16;
  enum kKizamiBaseSliceNote = 36; // C2
  enum kKizamiNumParams = 32;
  enum kKizamiMaxSampleFrames = 480000; // 10 seconds @ 48 kHz
  enum kKizamiDefaultFrames = 96000; // 2.0 seconds @ 48 kHz (4 beats @ 120 BPM)
  enum kKizamiMaxWarpBlock = 8192;

  enum KizamiParamId {
    P_MODE = 0,
    P_SENSITIVITY = 1,
    P_MIN_SLICE_MS = 2,
    P_WARP_MODE = 3,
    P_ORIG_BPM = 4,
    P_AMP_A = 5,
    P_AMP_D = 6,
    P_AMP_S = 7,
    P_AMP_R = 8,
    P_FILT_CUT = 9,
    P_FILT_RES = 10,
    P_PITCH = 11,
    P_VOLUME = 12,
    P_ENABLE = 13,
    P_SEL_SLICE = 14,
    P_SLICE_START = 15,
    P_SLICE_END = 16,
    P_SLICE_PITCH = 17,
    P_SLICE_PAN = 18,
    P_SLICE_LP = 19,
    P_SLICE_HP = 20,
    P_SLICE_REV = 21,
    P_SLICE_GAIN = 22,
    P_SLICE_CHOKE = 23,
    P_MARKER_0 = 24,
    P_MARKER_1 = 25,
    P_MARKER_2 = 26,
    P_MARKER_3 = 27,
    P_MARKER_4 = 28,
    P_MARKER_5 = 29,
    P_MARKER_6 = 30,
    P_MARKER_7 = 31,
  }

  struct KizamiMidiEvent {
    int sample_offset = 0;
    int pitch = 36;
    float velocity = 0.0f;
    bool is_note_on = false;
    float pan = 0.0f;
  }

  struct KizamiSlice {
    int start_sample = 0;
    int end_sample = 0;
    float pitch_semitones = 0.0f;
    float pan = 0.0f;
    float lp_cutoff_hz = 20000.0f;
    float hp_cutoff_hz = 20.0f;
    bool reverse = false;
    float gain = 1.0f;
    int choke_group = 0;
  }

  struct KizamiZoneParams {
    int low_note = 0;
    int high_note = 127;
    int root_note = 60;
    int low_vel = 0;
    int high_vel = 127;
    int vel_xfade_low = 0;
    int vel_xfade_high = 0;
    int rr_group = 0;
    int rr_index = 0;
    bool loop_enabled = false;
    int loop_start = 0;
    int loop_end = 0;
    int loop_xfade_samples = 0;
    float gain = 1.0f;
    float pan = 0.0f;
    float tune_semitones = 0.0f;
    float lp_cutoff_hz = 20000.0f;
    float hp_cutoff_hz = 20.0f;
    int warp_mode = 0;
    double original_bpm = 120.0;
  }

  struct KizamiZone {
    bool used = false;
    KizamiZoneParams cfg;
    float* sample_interleaved = null;
    int num_frames = 0;
    double sample_rate = 48000.0;
  }

  struct KizamiZdfSvf {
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

    float processHp(float v0, float g, float k) nothrow @nogc @safe {
      const float a1 = 1.0f / (1.0f + g * (g + k));
      const float a2 = g * a1;
      const float a3 = g * a2;
      const float v3 = v0 - ic2eq;
      const float v1 = a1 * ic1eq + a2 * v3;
      const float v2 = ic2eq + a2 * ic1eq + a3 * v3;
      ic1eq = 2.0f * v1 - ic1eq;
      ic2eq = 2.0f * v2 - ic2eq;
      return v0 - k * v1 - v2;
    }
  }

  struct KizamiVoice {
    bool active = false;
    bool is_slice = true;
    int note = 36;
    int slice_idx = 0;
    int zone_idx = -1;
    int choke_group = 0;
    bool choking = false;
    float choke_gain = 1.0f;
    float velocity = 1.0f;
    float vel_xfade_gain = 1.0f;
    float pan = 0.0f;
    double read_pos = 0.0;
    double warp_beat = 0.0;
    Adsr amp_env;
    KizamiZdfSvf lp_l, lp_r;
    KizamiZdfSvf hp_l, hp_r;
    TimeStretcher stretcher;
    ulong age = 0;
  }

  struct KizamiDspState {
    float[kKizamiNumParams] params = 0.0f;
    KizamiVoice[kKizamiMaxVoices] voices;
    KizamiSlice[kKizamiMaxSlices] slices;
    int slice_count = 0;
    KizamiZone[kKizamiMaxZones] zones;
    int zone_count = 0;
    int[kKizamiMaxRrGroups + 1] rr_counters = 0;

    float* sample_interleaved = null; // 2 channels interleaved
    int sample_length = 0;
    double sample_buf_sr = 48000.0;
    double* warp_l = null;
    double* warp_r = null;

    ulong voice_counter = 0;
    double sample_rate = 48000.0;
  }

  // --- Private DSP Helpers ---

  extern (D) private float nextRandSigned(ref uint rng) nothrow @nogc @safe {
    rng = rng * 1664525u + 1013904223u;
    return (cast(float)(rng >> 8) / 16777216.0f) * 2.0f - 1.0f;
  }

  extern (D) private float normToCutoffHz(float n) nothrow @nogc @safe {
    const float u = clampVal(n, 0.0f, 1.0f);
    return 20.0f * powf(1000.0f, u); // 20 Hz .. 20 kHz
  }

  extern (D) private float cutoffHzToNorm(float hz) nothrow @nogc @safe {
    if (hz <= 20.0f)
      return 0.0f;
    if (hz >= 20000.0f)
      return 1.0f;
    // log10(hz/20) / 3 using natural log approximation via powf inverse isn't needed;
    // compute via logf
    import core.stdc.math : logf;

    return clampVal(logf(hz / 20.0f) / logf(1000.0f), 0.0f, 1.0f);
  }

  extern (D) private float normToMinSliceMs(float n) nothrow @nogc @safe {
    return 10.0f + clampVal(n, 0.0f, 1.0f) * 490.0f; // 10 .. 500 ms
  }

  extern (D) private double normToBpm(float n) nothrow @nogc @safe {
    return 40.0 + cast(double)clampVal(n, 0.0f, 1.0f) * 200.0; // 40 .. 240 BPM
  }

  extern (D) private int normToWarpMode(float n) nothrow @nogc @safe {
    int m = cast(int)(clampVal(n, 0.0f, 1.0f) * 3.0f + 0.5f);
    if (m < 0)
      m = 0;
    if (m > 3)
      m = 3;
    return m;
  }

  /// In-place 128-point radix-2 FFT for spectral-flux transient detection.
  extern (D) private void fft128(float* re, float* im) nothrow @nogc {
    enum size_t N = 128;
    size_t j = 0;
    for (size_t i = 1; i < N; ++i) {
      size_t bit = N >> 1;
      while (j & bit) {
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
    for (size_t len = 2; len <= N; len <<= 1) {
      float ang = -2.0f * cast(float)pi / cast(float)len;
      float wlenRe = cosf(ang);
      float wlenIm = sinf(ang);
      size_t half = len >> 1;
      for (size_t i = 0; i < N; i += len) {
        float wRe = 1.0f;
        float wIm = 0.0f;
        for (size_t k = 0; k < half; ++k) {
          size_t u = i + k;
          size_t v = u + half;
          float uRe = re[u];
          float uIm = im[u];
          float vRe = re[v] * wRe - im[v] * wIm;
          float vIm = re[v] * wIm + im[v] * wRe;
          re[u] = uRe + vRe;
          im[u] = uIm + vIm;
          re[v] = uRe - vRe;
          im[v] = uIm - vIm;
          float nwRe = wRe * wlenRe - wIm * wlenIm;
          wIm = wRe * wlenIm + wIm * wlenRe;
          wRe = nwRe;
        }
      }
    }
  }

  extern (D) private void syncSliceParamsFromState(KizamiDspState* state) nothrow @nogc {
    if (state is null || state.sample_length <= 0)
      return;
    const float invLen = 1.0f / cast(float)state.sample_length;
    foreach (k; 0 .. 8) {
      if (k < state.slice_count) {
        state.params[KizamiParamId.P_MARKER_0 + k] = clampVal(
            cast(float)state.slices[k].start_sample * invLen, 0.0f, 1.0f);
      } else {
        state.params[KizamiParamId.P_MARKER_0 + k] = 1.0f;
      }
    }
    int sel = cast(int)(clampVal(state.params[KizamiParamId.P_SEL_SLICE], 0.0f,
        1.0f) * cast(float)(kKizamiMaxSlices - 1) + 0.5f);
    if (sel >= state.slice_count && state.slice_count > 0)
      sel = state.slice_count - 1;
    if (sel >= 0 && sel < state.slice_count) {
      const s = state.slices[sel];
      state.params[KizamiParamId.P_SLICE_START] = clampVal(
          cast(float)s.start_sample * invLen, 0.0f, 1.0f);
      state.params[KizamiParamId.P_SLICE_END] = clampVal(
          cast(float)s.end_sample * invLen, 0.0f, 1.0f);
      state.params[KizamiParamId.P_SLICE_PITCH] = clampVal(
          (s.pitch_semitones + 24.0f) / 48.0f, 0.0f, 1.0f);
      state.params[KizamiParamId.P_SLICE_PAN] = clampVal((s.pan + 1.0f) * 0.5f, 0.0f,
          1.0f);
      state.params[KizamiParamId.P_SLICE_LP] = cutoffHzToNorm(s.lp_cutoff_hz);
      state.params[KizamiParamId.P_SLICE_HP] = cutoffHzToNorm(s.hp_cutoff_hz);
      state.params[KizamiParamId.P_SLICE_REV] = s.reverse ? 1.0f : 0.0f;
      state.params[KizamiParamId.P_SLICE_GAIN] = clampVal(s.gain * 0.5f, 0.0f, 1.0f);
      state.params[KizamiParamId.P_SLICE_CHOKE] = clampVal(
          cast(float)s.choke_group / 8.0f, 0.0f, 1.0f);
    }
  }

  extern (D) private int detectTransientsImpl(KizamiDspState* state) nothrow @nogc {
    if (state is null || state.sample_interleaved is null || state.sample_length <= 0)
      return 0;

    const int total = state.sample_length;
    const double sr = state.sample_buf_sr > 1000.0 ? state.sample_buf_sr : 48000.0;
    const float sensitivity = clampVal(state.params[KizamiParamId.P_SENSITIVITY], 0.0f,
        1.0f);
    const float minSliceMs = normToMinSliceMs(state.params[KizamiParamId
        .P_MIN_SLICE_MS]);
    int minSliceSamples = cast(int)(minSliceMs * 0.001 * sr);
    if (minSliceSamples < 64)
      minSliceSamples = 64;

    enum int WIN = 128;
    enum int HOP = 32;
    enum int BINS = WIN / 2 + 1;

    int numHops = (total + HOP - 1) / HOP;
    if (numHops < 1)
      numHops = 1;

    float* nov = cast(float*)calloc(cast(size_t)numHops, float.sizeof);
    if (nov is null) {
      state.slice_count = 1;
      state.slices[0] = KizamiSlice(0, total, 0.0f, 0.0f, 20000.0f, 20.0f, false, 1.0f,
          0);
      syncSliceParamsFromState(state);
      return 1;
    }

    float[WIN] hann;
    foreach (n; 0 .. WIN) {
      hann[n] = 0.5f * (1.0f - cosf(2.0f * cast(float)pi * cast(float)n / cast(float)WIN));
    }

    float[WIN] re, im;
    float[BINS] prevMag = 0.0f;
    float prevRms = 0.0f;
    float maxNov = 0.0f;

    foreach (h; 0 .. numHops) {
      const int base = h * HOP;
      float sumSq = 0.0f;
      foreach (n; 0 .. WIN) {
        int idx = base + n;
        float m = 0.0f;
        if (idx < total) {
          m = 0.5f * (state.sample_interleaved[idx * 2] + state
              .sample_interleaved[idx * 2 + 1]);
        }
        sumSq += m * m;
        re[n] = m * hann[n];
        im[n] = 0.0f;
      }
      const float rms = sqrtf(sumSq / cast(float)WIN);
      fft128(re.ptr, im.ptr);

      float flux = 0.0f;
      foreach (k; 1 .. BINS) {
        const float mag = sqrtf(re[k] * re[k] + im[k] * im[k]);
        const float diff = mag - prevMag[k];
        if (diff > 0.0f) {
          // Slight high-frequency emphasis sharpens percussive transients
          flux += diff * (1.0f + 0.02f * cast(float)k);
        }
        prevMag[k] = mag;
      }
      const float rmsOnset = rms > prevRms ? (rms - prevRms) : 0.0f;
      prevRms = rms;

      const float score = flux + rmsOnset * 12.0f;
      nov[h] = score;
      if (score > maxNov)
        maxNov = score;
    }

    int[kKizamiMaxSlices] onsets;
    int onsetCount = 0;

    if (maxNov > 1e-5f) {
      const float invMax = 1.0f / maxNov;
      foreach (h; 0 .. numHops) {
        nov[h] *= invMax;
      }

      const int minHops = (minSliceSamples + HOP - 1) / HOP;
      const float mult = 2.8f - 1.8f * sensitivity; // sens=0.55 -> ~1.81
      const float absFloor = 0.30f - 0.24f * sensitivity; // sens=0.55 -> ~0.168
      const int localWin = 20;

      int lastOnsetSample = -minSliceSamples * 2;
      int lastOnsetHop = -minHops * 2;

      foreach (h; 0 .. numHops) {
        const float v = nov[h];
        if (v < absFloor)
          continue;
        if (h > 0 && v < nov[h - 1])
          continue;
        if (h + 1 < numHops && v < nov[h + 1])
          continue;
        if (h - lastOnsetHop < minHops)
          continue;

        // Local average around hop h
        int w0 = h - localWin;
        if (w0 < 0)
          w0 = 0;
        int w1 = h + localWin + 1;
        if (w1 > numHops)
          w1 = numHops;
        float sum = 0.0f;
        foreach (j; w0 .. w1) {
          sum += nov[j];
        }
        const float localMean = sum / cast(float)(w1 - w0);
        const float thresh = localMean * mult + absFloor * 0.5f;
        if (v < thresh)
          continue;

        // Refine exact onset sample by finding the leading edge of amplitude
        // within [h*HOP - WIN, h*HOP + WIN]
        const int center = h * HOP;
        int searchStart = center - WIN;
        if (searchStart < 0)
          searchStart = 0;
        if (onsetCount > 0 && searchStart < lastOnsetSample + minSliceSamples / 2)
          searchStart = lastOnsetSample + minSliceSamples / 2;
        int searchEnd = center + WIN;
        if (searchEnd > total)
          searchEnd = total;

        float peakAmp = 0.0f;
        int peakIdx = center < total ? center : total - 1;
        for (int s = searchStart; s < searchEnd; ++s) {
          const float a = fabsf(0.5f * (
              state.sample_interleaved[s * 2] + state.sample_interleaved[s * 2 + 1]));
          if (a > peakAmp) {
            peakAmp = a;
            peakIdx = s;
          }
        }

        int refined = peakIdx;
        if (peakAmp > 1e-5f) {
          const float edgeThresh = peakAmp * 0.12f;
          // Scan backward from peakIdx to find where the transient leaves the noise floor
          int backLimit = peakIdx - WIN;
          if (backLimit < searchStart)
            backLimit = searchStart;
          for (int s = backLimit; s <= peakIdx; ++s) {
            const float a = fabsf(0.5f * (
                state.sample_interleaved[s * 2] + state.sample_interleaved[s * 2 + 1]));
            if (a >= edgeThresh) {
              refined = s;
              break;
            }
          }
        }

        if (onsetCount > 0 && refined - lastOnsetSample < minSliceSamples)
          continue;

        onsets[onsetCount++] = refined;
        lastOnsetSample = refined;
        lastOnsetHop = h;
        if (onsetCount >= kKizamiMaxSlices)
          break;
      }
    }

    free(nov);

    if (onsetCount == 0) {
      onsets[0] = 0;
      onsetCount = 1;
    }

    state.slice_count = onsetCount;
    foreach (i; 0 .. onsetCount) {
      KizamiSlice sl;
      sl.start_sample = onsets[i];
      sl.end_sample = (i + 1 < onsetCount) ? onsets[i + 1] : total;
      sl.pitch_semitones = 0.0f;
      sl.pan = 0.0f;
      sl.lp_cutoff_hz = 20000.0f;
      sl.hp_cutoff_hz = 20.0f;
      sl.reverse = false;
      sl.gain = 1.0f;
      sl.choke_group = 0;
      state.slices[i] = sl;
    }

    syncSliceParamsFromState(state);
    return onsetCount;
  }

  /// Generates a built-in 2.0s 120 BPM 4-hit synthetic drum break so Kizami
  /// plays immediately out-of-the-box.
  extern (D) private void populateDefaultDrumBreak(KizamiDspState* state) nothrow @nogc {
    if (state is null || state.sample_interleaved is null)
      return;
    const double sr = 48000.0;
    const int beatFrames = 24000; // 0.5s @ 48 kHz = 120 BPM
    const int total = beatFrames * 4;
    state.sample_length = total;
    state.sample_buf_sr = sr;

    foreach (i; 0 .. total * 2) {
      state.sample_interleaved[i] = 0.0f;
    }

    uint rng = 0x51A7C31Fu;
    enum float twoPi = 2.0f * cast(float)pi;

    // Beat 0: Punchy kick
    foreach (i; 0 .. 9600) {
      const float t = cast(float)i / cast(float)sr;
      const float env = expf(-t * 22.0f);
      const float freq = 52.0f + 130.0f * expf(-t * 55.0f);
      const float s = sinf(twoPi * freq * t) * env * 0.9f;
      state.sample_interleaved[i * 2] = s;
      state.sample_interleaved[i * 2 + 1] = s;
    }

    // Beat 1: Crisp snare
    foreach (i; 0 .. 8000) {
      const float t = cast(float)i / cast(float)sr;
      const float env = expf(-t * 28.0f);
      const float body = sinf(twoPi * 195.0f * t) * expf(-t * 45.0f) * 0.55f;
      const float noise = nextRandSigned(rng) * env * 0.55f;
      const float s = body + noise;
      const int idx = beatFrames + i;
      state.sample_interleaved[idx * 2] = s;
      state.sample_interleaved[idx * 2 + 1] = s;
    }

    // Beat 2: Tight hi-hat + punchy transient
    foreach (i; 0 .. 5000) {
      const float t = cast(float)i / cast(float)sr;
      const float env = expf(-t * 45.0f);
      const float metal = (sinf(twoPi * 3100.0f * t) + sinf(twoPi * 4720.0f * t)) * 0.25f;
      const float noise = nextRandSigned(rng) * 0.55f;
      const float s = (metal + noise) * env;
      const int idx = beatFrames * 2 + i;
      state.sample_interleaved[idx * 2] = s;
      state.sample_interleaved[idx * 2 + 1] = s;
    }

    // Beat 3: Clap / rimshot
    foreach (i; 0 .. 7200) {
      const float t = cast(float)i / cast(float)sr;
      const float env = expf(-t * 32.0f);
      const float tone = sinf(twoPi * 520.0f * t) * expf(-t * 60.0f) * 0.5f;
      const float noise = nextRandSigned(rng) * env * 0.6f;
      const float s = tone + noise;
      const int idx = beatFrames * 3 + i;
      state.sample_interleaved[idx * 2] = s;
      state.sample_interleaved[idx * 2 + 1] = s;
    }

    detectTransientsImpl(state);
  }

  extern (D) private int allocateVoice(KizamiDspState* state) nothrow @nogc {
    foreach (i; 0 .. kKizamiMaxVoices) {
      if (!state.voices[i].active)
        return i;
    }
    int oldest = 0;
    ulong minAge = state.voices[0].age;
    foreach (i; 1 .. kKizamiMaxVoices) {
      if (state.voices[i].age < minAge) {
        minAge = state.voices[i].age;
        oldest = i;
      }
    }
    return oldest;
  }

  extern (D) private void readInterleavedLinear(const(float)* buf,
      int numFrames, double pos, out float outL, out float outR) nothrow @nogc {
    if (buf is null || numFrames <= 0) {
      outL = 0.0f;
      outR = 0.0f;
      return;
    }
    int i0 = cast(int)floor(pos);
    float frac = cast(float)(pos - cast(double)i0);
    if (i0 < 0 || i0 >= numFrames) {
      outL = 0.0f;
      outR = 0.0f;
      return;
    }
    int i1 = i0 + 1;
    if (i1 >= numFrames)
      i1 = numFrames - 1;
    outL = buf[i0 * 2] + (buf[i1 * 2] - buf[i0 * 2]) * frac;
    outR = buf[i0 * 2 + 1] + (buf[i1 * 2 + 1] - buf[i0 * 2 + 1]) * frac;
  }

  extern (D) private void triggerSliceVoice(KizamiDspState* state, int note,
      float velocity, float pan) nothrow @nogc {
    if (state.slice_count <= 0 || state.sample_length <= 0)
      return;
    const int sIdx = note - kKizamiBaseSliceNote;
    if (sIdx < 0 || sIdx >= state.slice_count)
      return;

    const sl = state.slices[sIdx];
    if (sl.end_sample <= sl.start_sample)
      return;

    // Choke group: cleanly fade out any active slice voice in the same choke group
    if (sl.choke_group > 0) {
      foreach (ref v; state.voices) {
        if (v.active && v.is_slice && v.choke_group == sl.choke_group) {
          v.choking = true;
        }
      }
    }

    const int vi = allocateVoice(state);
    auto v = &state.voices[vi];
    v.active = true;
    v.is_slice = true;
    v.note = note;
    v.slice_idx = sIdx;
    v.zone_idx = -1;
    v.choke_group = sl.choke_group;
    v.choking = false;
    v.choke_gain = 1.0f;
    v.velocity = clampVal(velocity, 0.0f, 1.0f);
    v.vel_xfade_gain = 1.0f;
    v.pan = clampVal(pan + sl.pan, -1.0f, 1.0f);
    v.read_pos = sl.reverse ? cast(double)(sl.end_sample - 1) : cast(double)sl
      .start_sample;
    v.warp_beat = 0.0;
    v.age = ++state.voice_counter;
    v.lp_l.reset();
    v.lp_r.reset();
    v.hp_l.reset();
    v.hp_r.reset();
    v.stretcher.reset();
    v.amp_env = Adsr.init;
    v.amp_env.setNormalized(state.params[KizamiParamId.P_AMP_A],
        state.params[KizamiParamId.P_AMP_D],
        state.params[KizamiParamId.P_AMP_S],
        state.params[KizamiParamId.P_AMP_R]);
    v.amp_env.noteOn();
  }

  extern (D) private void triggerMultiZoneVoices(KizamiDspState* state,
      int note, float velocity, float pan) nothrow @nogc {
    if (state.zone_count <= 0)
      return;
    int midiVel = cast(int)(clampVal(velocity, 0.0f, 1.0f) * 127.0f + 0.5f);
    if (midiVel < 1)
      midiVel = 1;
    if (midiVel > 127)
      midiVel = 127;

    // Count matching zones per round-robin group (1..16)
    int[kKizamiMaxRrGroups + 1] rrMatchCount = 0;
    bool[kKizamiMaxZones] matches = false;

    foreach (zi; 0 .. state.zone_count) {
      const z = &state.zones[zi];
      if (!z.used || z.sample_interleaved is null || z.num_frames <= 0)
        continue;
      if (note < z.cfg.low_note || note > z.cfg.high_note)
        continue;
      if (midiVel < z.cfg.low_vel || midiVel > z.cfg.high_vel)
        continue;
      matches[zi] = true;
      if (z.cfg.rr_group >= 1 && z.cfg.rr_group <= kKizamiMaxRrGroups) {
        rrMatchCount[z.cfg.rr_group]++;
      }
    }

    // Determine target round-robin index for each active RR group and advance counter
    int[kKizamiMaxRrGroups + 1] rrTarget = -1;
    foreach (g; 1 .. kKizamiMaxRrGroups + 1) {
      if (rrMatchCount[g] > 0) {
        rrTarget[g] = state.rr_counters[g] % rrMatchCount[g];
        state.rr_counters[g]++;
      }
    }

    int[kKizamiMaxRrGroups + 1] rrSeen = 0;
    foreach (zi; 0 .. state.zone_count) {
      if (!matches[zi])
        continue;
      const z = &state.zones[zi];
      if (z.cfg.rr_group >= 1 && z.cfg.rr_group <= kKizamiMaxRrGroups) {
        const int g = z.cfg.rr_group;
        const int ord = rrSeen[g]++;
        // Prefer explicit rr_index match if within range, else ordinal order
        const int zoneRr = (z.cfg.rr_index >= 0 && z.cfg.rr_index < rrMatchCount[g]) ? z
          .cfg.rr_index : ord;
        if (zoneRr != rrTarget[g])
          continue;
      }

      // Compute velocity crossfade gain
      float xfade = 1.0f;
      if (z.cfg.vel_xfade_low > 0 && midiVel < z.cfg.low_vel + z.cfg
          .vel_xfade_low) {
        xfade *= clampVal(cast(float)(midiVel - z.cfg.low_vel) / cast(
            float)z.cfg.vel_xfade_low, 0.0f, 1.0f);
      }
      if (z.cfg.vel_xfade_high > 0 && midiVel > z.cfg.high_vel - z.cfg
          .vel_xfade_high) {
        xfade *= clampVal(cast(float)(z.cfg.high_vel - midiVel) / cast(
            float)z.cfg.vel_xfade_high, 0.0f, 1.0f);
      }
      if (xfade <= 0.0001f)
        continue;

      const int vi = allocateVoice(state);
      auto v = &state.voices[vi];
      v.active = true;
      v.is_slice = false;
      v.note = note;
      v.slice_idx = -1;
      v.zone_idx = zi;
      v.choke_group = 0;
      v.choking = false;
      v.choke_gain = 1.0f;
      v.velocity = clampVal(velocity, 0.0f, 1.0f);
      v.vel_xfade_gain = xfade;
      v.pan = clampVal(pan + z.cfg.pan, -1.0f, 1.0f);
      v.read_pos = 0.0;
      v.warp_beat = 0.0;
      v.age = ++state.voice_counter;
      v.lp_l.reset();
      v.lp_r.reset();
      v.hp_l.reset();
      v.hp_r.reset();
      v.stretcher.reset();
      v.amp_env = Adsr.init;
      v.amp_env.setNormalized(state.params[KizamiParamId.P_AMP_A],
          state.params[KizamiParamId.P_AMP_D],
          state.params[KizamiParamId.P_AMP_S], state.params[KizamiParamId.P_AMP_R]);
      v.amp_env.noteOn();
    }
  }

  extern (D) private void handleNoteOff(KizamiDspState* state, int note) nothrow @nogc {
    foreach (ref v; state.voices) {
      if (v.active && v.note == note) {
        v.amp_env.noteOff();
      }
    }
  }

  // --- Public C++ ABI ---

  double d_kizami_get_default_value(int id) nothrow @nogc @safe {
    switch (id) {
    case KizamiParamId.P_MODE:
      return 0.0;
    case KizamiParamId.P_SENSITIVITY:
      return 0.55;
    case KizamiParamId.P_MIN_SLICE_MS:
      return 0.12; // ~69 ms
    case KizamiParamId.P_WARP_MODE:
      return 0.0; // OFF
    case KizamiParamId.P_ORIG_BPM:
      return 0.4; // 120 BPM
    case KizamiParamId.P_AMP_A:
      return 0.0;
    case KizamiParamId.P_AMP_D:
      return 0.2;
    case KizamiParamId.P_AMP_S:
      return 1.0;
    case KizamiParamId.P_AMP_R:
      return 0.1;
    case KizamiParamId.P_FILT_CUT:
      return 1.0;
    case KizamiParamId.P_FILT_RES:
      return 0.0;
    case KizamiParamId.P_PITCH:
      return 0.5; // 0 semitones
    case KizamiParamId.P_VOLUME:
      return 0.85;
    case KizamiParamId.P_ENABLE:
      return 1.0;
    case KizamiParamId.P_SLICE_END:
      return 1.0;
    case KizamiParamId.P_SLICE_PITCH:
      return 0.5;
    case KizamiParamId.P_SLICE_PAN:
      return 0.5;
    case KizamiParamId.P_SLICE_LP:
      return 1.0;
    case KizamiParamId.P_SLICE_GAIN:
      return 0.5;
    default:
      return 0.0;
    }
  }

  KizamiDspState* d_kizami_create() nothrow @nogc {
    auto state = cast(KizamiDspState*)calloc(1, KizamiDspState.sizeof);
    if (state is null)
      return null;
    state.sample_interleaved = cast(float*)calloc(
        cast(size_t)kKizamiMaxSampleFrames * 2, float.sizeof);
    state.warp_l = cast(double*)calloc(cast(size_t)kKizamiMaxWarpBlock, double
        .sizeof);
    state.warp_r = cast(double*)calloc(cast(size_t)kKizamiMaxWarpBlock, double
        .sizeof);
    d_kizami_reset(state);
    return state;
  }

  void d_kizami_destroy(KizamiDspState* state) nothrow @nogc {
    if (state is null)
      return;
    d_kizami_clear_zones(state);
    if (state.sample_interleaved !is null) {
      free(state.sample_interleaved);
      state.sample_interleaved = null;
    }
    if (state.warp_l !is null) {
      free(state.warp_l);
      state.warp_l = null;
    }
    if (state.warp_r !is null) {
      free(state.warp_r);
      state.warp_r = null;
    }
    free(state);
  }

  void d_kizami_reset(KizamiDspState* state) nothrow @nogc {
    if (state is null)
      return;
    foreach (i; 0 .. kKizamiNumParams) {
      state.params[i] = cast(float)d_kizami_get_default_value(i);
    }
    foreach (ref v; state.voices) {
      v.active = false;
      v.choking = false;
      v.amp_env = Adsr.init;
      v.lp_l.reset();
      v.lp_r.reset();
      v.hp_l.reset();
      v.hp_r.reset();
      v.stretcher.reset();
    }
    foreach (i; 0 .. kKizamiMaxRrGroups + 1) {
      state.rr_counters[i] = 0;
    }
    state.voice_counter = 0;
    state.sample_rate = 48000.0;
    populateDefaultDrumBreak(state);
  }

  void d_kizami_set_parameter(KizamiDspState* state, uint id, float value) nothrow @nogc {
    if (state is null || id >= kKizamiNumParams)
      return;
    const float v = clampVal(value, 0.0f, 1.0f);
    state.params[id] = v;

    if (id == KizamiParamId.P_SENSITIVITY || id == KizamiParamId.P_MIN_SLICE_MS) {
      if (state.sample_length > 0) {
        detectTransientsImpl(state);
      }
      return;
    }
    if (id == KizamiParamId.P_SEL_SLICE) {
      syncSliceParamsFromState(state);
      return;
    }
    // Direct draggable slice markers (P_MARKER_0 .. P_MARKER_7)
    if (id >= KizamiParamId.P_MARKER_0 && id <= KizamiParamId.P_MARKER_7) {
      const int k = cast(int)(id - KizamiParamId.P_MARKER_0);
      if (k < state.slice_count && state.sample_length > 0) {
        int newStart = cast(int)(v * cast(float)state.sample_length + 0.5f);
        int lo = (k > 0) ? (state.slices[k - 1].start_sample + 1) : 0;
        int hi = (k + 1 < state.slice_count) ? (state.slices[k + 1].start_sample - 1) : (
            state.sample_length - 1);
        if (hi < lo)
          hi = lo;
        if (newStart < lo)
          newStart = lo;
        if (newStart > hi)
          newStart = hi;
        state.slices[k].start_sample = newStart;
        if (k > 0) {
          state.slices[k - 1].end_sample = newStart;
        }
      }
      return;
    }
    // Selected slice per-slice parameters
    if (id >= KizamiParamId.P_SLICE_START && id <= KizamiParamId.P_SLICE_CHOKE) {
      int sel = cast(int)(clampVal(state.params[KizamiParamId.P_SEL_SLICE],
          0.0f, 1.0f) * cast(float)(kKizamiMaxSlices - 1) + 0.5f);
      if (sel >= 0 && sel < state.slice_count) {
        auto sl = &state.slices[sel];
        switch (id) {
        case KizamiParamId.P_SLICE_START:
          sl.start_sample = cast(int)(v * cast(float)state.sample_length);
          if (sl.start_sample >= sl.end_sample && sl.end_sample > 0)
            sl.start_sample = sl.end_sample - 1;
          break;
        case KizamiParamId.P_SLICE_END:
          sl.end_sample = cast(int)(v * cast(float)state.sample_length);
          if (sl.end_sample <= sl.start_sample)
            sl.end_sample = sl.start_sample + 1;
          if (sl.end_sample > state.sample_length)
            sl.end_sample = state.sample_length;
          break;
        case KizamiParamId.P_SLICE_PITCH:
          sl.pitch_semitones = (v - 0.5f) * 48.0f;
          break;
        case KizamiParamId.P_SLICE_PAN:
          sl.pan = (v - 0.5f) * 2.0f;
          break;
        case KizamiParamId.P_SLICE_LP:
          sl.lp_cutoff_hz = normToCutoffHz(v);
          break;
        case KizamiParamId.P_SLICE_HP:
          sl.hp_cutoff_hz = normToCutoffHz(v);
          break;
        case KizamiParamId.P_SLICE_REV:
          sl.reverse = v >= 0.5f;
          break;
        case KizamiParamId.P_SLICE_GAIN:
          sl.gain = v * 2.0f;
          break;
        case KizamiParamId.P_SLICE_CHOKE:
          sl.choke_group = cast(int)(v * 8.0f + 0.5f);
          break;
        default:
          break;
        }
      }
    }
  }

  float d_kizami_get_parameter(const(KizamiDspState)* state, uint id) nothrow @nogc {
    if (state is null || id >= kKizamiNumParams)
      return 0.0f;
    return state.params[id];
  }

  bool d_kizami_load_sample(KizamiDspState* state, const(float)* interleaved,
      int num_frames, int channels, double sample_rate) nothrow @nogc {
    if (state is null || state.sample_interleaved is null || interleaved is null ||
        num_frames <= 0 || channels <= 0)
      return false;
    int copyFrames = num_frames;
    if (copyFrames > kKizamiMaxSampleFrames)
      copyFrames = kKizamiMaxSampleFrames;
    foreach (i; 0 .. copyFrames) {
      if (channels == 1) {
        const float s = interleaved[i];
        state.sample_interleaved[i * 2] = s;
        state.sample_interleaved[i * 2 + 1] = s;
      } else {
        state.sample_interleaved[i * 2] = interleaved[i * channels];
        state.sample_interleaved[i * 2 + 1] = interleaved[i * channels + 1];
      }
    }
    state.sample_length = copyFrames;
    state.sample_buf_sr = sample_rate > 1000.0 ? sample_rate : 48000.0;
    detectTransientsImpl(state);
    return true;
  }

  int d_kizami_detect_transients(KizamiDspState* state) nothrow @nogc {
    return detectTransientsImpl(state);
  }

  int d_kizami_get_slice_count(const(KizamiDspState)* state) nothrow @nogc {
    return state !is null ? state.slice_count : 0;
  }

  bool d_kizami_get_slice(const(KizamiDspState)* state, int index, KizamiSlice* out_slice) nothrow @nogc {
    if (state is null || out_slice is null || index < 0 || index >= state
        .slice_count)
      return false;
    *out_slice = state.slices[index];
    return true;
  }

  bool d_kizami_set_slice(KizamiDspState* state, int index, const(KizamiSlice)* slice) nothrow @nogc {
    if (state is null || slice is null || index < 0 || index >= kKizamiMaxSlices)
      return false;
    state.slices[index] = *slice;
    if (index >= state.slice_count)
      state.slice_count = index + 1;
    syncSliceParamsFromState(state);
    return true;
  }

  int d_kizami_get_sample_length(const(KizamiDspState)* state) nothrow @nogc {
    return state !is null ? state.sample_length : 0;
  }

  double d_kizami_get_sample_rate_file(const(KizamiDspState)* state) nothrow @nogc {
    return state !is null ? state.sample_buf_sr : 48000.0;
  }

  void d_kizami_clear_zones(KizamiDspState* state) nothrow @nogc {
    if (state is null)
      return;
    foreach (ref z; state.zones) {
      if (z.sample_interleaved !is null) {
        free(z.sample_interleaved);
        z.sample_interleaved = null;
      }
      z.used = false;
      z.num_frames = 0;
    }
    state.zone_count = 0;
    foreach (i; 0 .. kKizamiMaxRrGroups + 1) {
      state.rr_counters[i] = 0;
    }
  }

  int d_kizami_add_zone(KizamiDspState* state, const(KizamiZoneParams)* cfg,
      const(float)* interleaved, int num_frames, int channels, double sample_rate) nothrow @nogc {
    if (state is null || cfg is null || interleaved is null || num_frames <= 0 || channels <= 0)
      return -1;
    if (state.zone_count >= kKizamiMaxZones)
      return -1;
    int copyFrames = num_frames;
    if (copyFrames > kKizamiMaxSampleFrames)
      copyFrames = kKizamiMaxSampleFrames;
    float* buf = cast(float*)calloc(cast(size_t)copyFrames * 2, float.sizeof);
    if (buf is null)
      return -1;
    foreach (i; 0 .. copyFrames) {
      if (channels == 1) {
        const float s = interleaved[i];
        buf[i * 2] = s;
        buf[i * 2 + 1] = s;
      } else {
        buf[i * 2] = interleaved[i * channels];
        buf[i * 2 + 1] = interleaved[i * channels + 1];
      }
    }
    const int idx = state.zone_count++;
    auto z = &state.zones[idx];
    z.used = true;
    z.cfg = *cfg;
    if (z.cfg.loop_end <= 0 || z.cfg.loop_end > copyFrames)
      z.cfg.loop_end = copyFrames;
    if (z.cfg.loop_start < 0)
      z.cfg.loop_start = 0;
    if (z.cfg.loop_start >= z.cfg.loop_end)
      z.cfg.loop_start = 0;
    z.sample_interleaved = buf;
    z.num_frames = copyFrames;
    z.sample_rate = sample_rate > 1000.0 ? sample_rate : 48000.0;
    return idx;
  }

  int d_kizami_get_zone_count(const(KizamiDspState)* state) nothrow @nogc {
    return state !is null ? state.zone_count : 0;
  }

  bool d_kizami_get_zone_config(const(KizamiDspState)* state, int index, KizamiZoneParams* out_cfg) nothrow @nogc {
    if (state is null || out_cfg is null || index < 0 || index >= state
        .zone_count)
      return false;
    *out_cfg = state.zones[index].cfg;
    return true;
  }

  void d_kizami_process(KizamiDspState* state, float* out_l, float* out_r,
      int num_samples, double sample_rate,
      double tempo, const(KizamiMidiEvent)* events, int num_events) nothrow @nogc {
    if (out_l is null || out_r is null || num_samples <= 0)
      return;
    foreach (i; 0 .. num_samples) {
      out_l[i] = 0.0f;
      out_r[i] = 0.0f;
    }
    if (state is null || state.params[KizamiParamId.P_ENABLE] < 0.5f)
      return;

    const double sr = sample_rate > 1000.0 ? sample_rate : 48000.0;
    const double projBpm = tempo > 1.0 ? tempo : 120.0;
    state.sample_rate = sr;

    const bool multiZoneMode = state.params[KizamiParamId.P_MODE] >= 0.5f;
    const float globalPitchSt = (state.params[KizamiParamId.P_PITCH] - 0.5f) * 48.0f;
    const float masterVol = state.params[KizamiParamId.P_VOLUME];
    const float masterLpHz = normToCutoffHz(state.params[KizamiParamId.P_FILT_CUT]);
    const float masterRes = clampVal(state.params[KizamiParamId.P_FILT_RES], 0.0f,
        0.95f);
    const float kFilt = 2.0f - 1.9f * masterRes;
    const int globalWarpMode = normToWarpMode(state.params[KizamiParamId
        .P_WARP_MODE]);
    const double globalOrigBpm = normToBpm(state.params[KizamiParamId.P_ORIG_BPM]);
    const float chokeStep = 1.0f / (0.0015f * cast(float)sr); // 1.5 ms click-free choke

    // Process block in sub-chunks aligned to MIDI events (up to kKizamiMaxWarpBlock samples)
    enum int MAX_CHUNK = kKizamiMaxWarpBlock;
    double* warpL = state.warp_l;
    double* warpR = state.warp_r;

    int evIdx = 0;
    int pos = 0;
    while (pos < num_samples) {
      // Dispatch all MIDI events at or before `pos`
      while (evIdx < num_events && events[evIdx].sample_offset <= pos) {
        const ev = events[evIdx];
        if (ev.is_note_on && ev.velocity > 0.0f) {
          if (multiZoneMode) {
            triggerMultiZoneVoices(state, ev.pitch, ev.velocity, ev.pan);
          } else {
            triggerSliceVoice(state, ev.pitch, ev.velocity, ev.pan);
          }
        } else {
          handleNoteOff(state, ev.pitch);
        }
        evIdx++;
      }

      int nextStop = pos + MAX_CHUNK;
      if (nextStop > num_samples)
        nextStop = num_samples;
      if (evIdx < num_events && events[evIdx].sample_offset < nextStop) {
        nextStop = events[evIdx].sample_offset;
        if (nextStop <= pos)
          nextStop = pos + 1;
      }
      const int chunkLen = nextStop - pos;

      foreach (vi; 0 .. kKizamiMaxVoices) {
        auto v = &state.voices[vi];
        if (!v.active)
          continue;

        // Determine source buffer, pitch, filters, loop, warp mode
        const(float)* srcBuf = null;
        int srcFrames = 0;
        double srcSr = 48000.0;
        int startFrame = 0;
        int endFrame = 0;
        bool reverse = false;
        bool loopEnabled = false;
        int loopStart = 0;
        int loopEnd = 0;
        int loopXfade = 0;
        float voiceGain = 1.0f;
        float pitchSt = globalPitchSt;
        float lpHz = masterLpHz;
        float hpHz = 20.0f;
        int warpMode = globalWarpMode;
        double origBpm = globalOrigBpm;

        if (v.is_slice) {
          if (v.slice_idx < 0 || v.slice_idx >= state.slice_count ||
              state.sample_interleaved is null || state.sample_length <= 0) {
            v.active = false;
            continue;
          }
          const sl = state.slices[v.slice_idx];
          srcBuf = state.sample_interleaved;
          srcFrames = state.sample_length;
          srcSr = state.sample_buf_sr;
          startFrame = sl.start_sample;
          endFrame = sl.end_sample;
          if (endFrame > srcFrames)
            endFrame = srcFrames;
          if (startFrame < 0)
            startFrame = 0;
          reverse = sl.reverse;
          voiceGain = sl.gain;
          pitchSt += sl.pitch_semitones;
          if (sl.lp_cutoff_hz < lpHz)
            lpHz = sl.lp_cutoff_hz;
          hpHz = sl.hp_cutoff_hz;
        } else {
          if (v.zone_idx < 0 || v.zone_idx >= state.zone_count) {
            v.active = false;
            continue;
          }
          const z = &state.zones[v.zone_idx];
          if (!z.used || z.sample_interleaved is null || z.num_frames <= 0) {
            v.active = false;
            continue;
          }
          srcBuf = z.sample_interleaved;
          srcFrames = z.num_frames;
          srcSr = z.sample_rate;
          startFrame = 0;
          endFrame = z.num_frames;
          loopEnabled = z.cfg.loop_enabled && z.cfg.loop_end > z.cfg.loop_start;
          loopStart = z.cfg.loop_start;
          loopEnd = z.cfg.loop_end;
          loopXfade = z.cfg.loop_xfade_samples;
          voiceGain = z.cfg.gain * v.vel_xfade_gain;
          pitchSt += cast(float)(v.note - z.cfg.root_note) + z.cfg.tune_semitones;
          if (z.cfg.lp_cutoff_hz < lpHz)
            lpHz = z.cfg.lp_cutoff_hz;
          hpHz = z.cfg.hp_cutoff_hz;
          if (z.cfg.warp_mode != WarpMode.OFF) {
            warpMode = z.cfg.warp_mode;
            origBpm = z.cfg.original_bpm;
          }
        }

        const bool useLp = lpHz < 19500.0f;
        const bool useHp = hpHz > 25.0f;
        const float lpG = useLp ? tanf(cast(float)pi * clampVal(lpHz / cast(float)sr,
            0.0002f, 0.45f)) : 1.0f;
        const float hpG = useHp ? tanf(cast(float)pi * clampVal(hpHz / cast(float)sr,
            0.0002f, 0.45f)) : 0.0f;
        const float balL = clampVal(1.0f - v.pan, 0.0f, 1.0f);
        const float balR = clampVal(1.0f + v.pan, 0.0f, 1.0f);

        const bool useWarp = (!reverse && warpMode != WarpMode.OFF && warpL !is null && warpR !is null);
        if (useWarp) {
          const(float)* warpSrc = srcBuf + cast(size_t)startFrame * 2;
          const int warpFrames = endFrame - startFrame;
          if (warpFrames <= 0) {
            v.active = false;
            continue;
          }
          v.stretcher.renderBlock(warpSrc, warpFrames, 2, loopEnabled,
              v.warp_beat,
              projBpm, sr, cast(WarpMode)warpMode, origBpm, pitchSt, null, 0,
              warpL, warpR, chunkLen);
          v.warp_beat += cast(double)chunkLen * (projBpm / (60.0 * sr));
        }

        const double step = powf(2.0f, pitchSt / 12.0f) * (srcSr / sr);

        foreach (c; 0 .. chunkLen) {
          const float envVal = v.amp_env.process(cast(float)sr);
          if (v.amp_env.isIdle()) {
            v.active = false;
            break;
          }
          if (v.choking) {
            v.choke_gain -= chokeStep;
            if (v.choke_gain <= 0.0f) {
              v.choke_gain = 0.0f;
              v.active = false;
              break;
            }
          }

          float sL = 0.0f;
          float sR = 0.0f;
          if (useWarp) {
            sL = cast(float)warpL[c];
            sR = cast(float)warpR[c];
          } else {
            if (!reverse) {
              if (loopEnabled && v.read_pos >= cast(double)loopEnd) {
                const double span = cast(double)(loopEnd - loopStart);
                if (span > 0.0) {
                  while (v.read_pos >= cast(double)loopEnd)
                    v.read_pos -= span;
                }
              }
              if (v.read_pos >= cast(double)endFrame) {
                v.amp_env.noteOff();
                v.active = false;
                break;
              }
              readInterleavedLinear(srcBuf, srcFrames, v.read_pos, sL, sR);
              // Loop crossfade near loopEnd
              if (loopEnabled && loopXfade > 0 && v.read_pos >= cast(double)(loopEnd - loopXfade)) {
                const double xPos = v.read_pos - cast(double)(loopEnd - loopXfade);
                const float t = clampVal(cast(float)(xPos / cast(double)loopXfade),
                    0.0f, 1.0f);
                float xL = 0.0f, xR = 0.0f;
                readInterleavedLinear(srcBuf, srcFrames, cast(double)loopStart + xPos,
                    xL, xR);
                sL = sL * (1.0f - t) + xL * t;
                sR = sR * (1.0f - t) + xR * t;
              }
              v.read_pos += step;
            } else {
              if (v.read_pos < cast(double)startFrame) {
                v.amp_env.noteOff();
                v.active = false;
                break;
              }
              readInterleavedLinear(srcBuf, srcFrames, v.read_pos, sL, sR);
              v.read_pos -= step;
            }
          }

          if (useLp) {
            sL = v.lp_l.processLp(sL, lpG, kFilt);
            sR = v.lp_r.processLp(sR, lpG, kFilt);
          }
          if (useHp) {
            sL = v.hp_l.processHp(sL, hpG, 1.414f);
            sR = v.hp_r.processHp(sR, hpG, 1.414f);
          }

          const float g = envVal * v.choke_gain * v.velocity * voiceGain * masterVol;
          out_l[pos + c] += sL * g * balL;
          out_r[pos + c] += sR * g * balR;
        }
      }

      pos = nextStop;
    }
  }
}
