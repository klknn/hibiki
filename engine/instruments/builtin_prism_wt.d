module engine.instruments.builtin_prism_wt;

import core.stdc.math : cosf, expf, fabsf, powf, sinf, sqrtf, tanf, tanhf;
import core.stdc.stdlib : calloc, free;
import engine.core.math : clampVal, midiNoteToHz, pi;
import engine.instruments.adsr : Adsr;

extern (C++,"hibiki") {

  enum kPrismMaxVoices = 8;
  enum kPrismMaxUnison = 8;
  enum kPrismNumModSlots = 8;
  enum kPrismNumParams = 80;
  enum kPrismTableSize = 2048;
  enum kPrismNumMips = 11; // 1024, 512, 256, 128, 64, 32, 16, 8, 4, 2, 1
  enum kPrismBuiltinFrames = 16;
  enum kPrismNumBuiltinBanks = 5;
  enum kPrismMaxCustomFrames = 256;

  enum PrismParamId {
    P_OSCA_BANK = 0,
    P_OSCA_POS = 1,
    P_OSCA_WARP_MODE = 2,
    P_OSCA_WARP_AMT = 3,
    P_OSCA_OCT = 4,
    P_OSCA_SEMI = 5,
    P_OSCA_FINE = 6,
    P_OSCA_LEVEL = 7,
    P_OSCA_PAN = 8,

    P_OSCB_BANK = 9,
    P_OSCB_POS = 10,
    P_OSCB_WARP_MODE = 11,
    P_OSCB_WARP_AMT = 12,
    P_OSCB_OCT = 13,
    P_OSCB_SEMI = 14,
    P_OSCB_FINE = 15,
    P_OSCB_LEVEL = 16,
    P_OSCB_PAN = 17,

    P_SUB_WAVE = 18,
    P_SUB_OCT = 19,
    P_SUB_LEVEL = 20,
    P_NOISE_TYPE = 21,
    P_NOISE_LEVEL = 22,

    P_UNISON_VOICES = 23,
    P_UNISON_MODE = 24,
    P_UNISON_DETUNE = 25,
    P_UNISON_SPREAD = 26,

    P_FILT1_TYPE = 27,
    P_FILT1_CUT = 28,
    P_FILT1_RES = 29,
    P_FILT1_DRIVE = 30,
    P_FILT2_TYPE = 31,
    P_FILT2_CUT = 32,
    P_FILT2_RES = 33,
    P_FILT2_DRIVE = 34,
    P_FILT_ROUTING = 35,

    P_ENV1_A = 36,
    P_ENV1_D = 37,
    P_ENV1_S = 38,
    P_ENV1_R = 39,
    P_ENV2_A = 40,
    P_ENV2_D = 41,
    P_ENV2_S = 42,
    P_ENV2_R = 43,
    P_ENV3_A = 44,
    P_ENV3_D = 45,
    P_ENV3_S = 46,
    P_ENV3_R = 47,

    P_LFO1_SHAPE = 48,
    P_LFO1_RATE = 49,
    P_LFO1_RETRIG = 50,
    P_LFO2_SHAPE = 51,
    P_LFO2_RATE = 52,
    P_LFO2_RETRIG = 53,

    P_MOD0_SRC = 54,
    P_MOD0_DST = 55,
    P_MOD0_AMT = 56,

    P_VOLUME = 78,
    P_ENABLE = 79,
  }

  struct PrismWtMidiEvent {
    int sample_offset = 0;
    int pitch = 60;
    float velocity = 0.0f;
    bool is_note_on = false;
    float pan = 0.0f;
  }

  /// Zero-delay-feedback (Cytomic TPT) SVF filter stage.
  struct PrismZdfSvf {
    float ic1eq = 0.0f;
    float ic2eq = 0.0f;

    void reset() nothrow @nogc @safe {
      ic1eq = 0.0f;
      ic2eq = 0.0f;
    }

    /// mode: 0=LP, 1=HP, 2=BP, 3=Notch
    float process(float v0, float g, float k, int mode) nothrow @nogc @safe {
      const float a1 = 1.0f / (1.0f + g * (g + k));
      const float a2 = g * a1;
      const float a3 = g * a2;
      const float v3 = v0 - ic2eq;
      const float v1 = a1 * ic1eq + a2 * v3;
      const float v2 = ic2eq + a2 * ic1eq + a3 * v3;
      ic1eq = 2.0f * v1 - ic1eq;
      ic2eq = 2.0f * v2 - ic2eq;
      if (mode == 1)
        return v0 - k * v1 - v2; // HP
      if (mode == 2)
        return v1; // BP
      if (mode == 3)
        return v0 - k * v1; // Notch
      return v2; // LP
    }
  }

  struct PrismWtVoice {
    bool active = false;
    bool held = false;
    int note = -1;
    float velocity = 0.0f;
    float pan = 0.0f;
    float base_freq = 440.0f;
    double[kPrismMaxUnison] osca_phase = 0.0;
    double[kPrismMaxUnison] oscb_phase = 0.0;
    double sub_phase = 0.0;
    double lfo1_phase = 0.0;
    double lfo2_phase = 0.0;
    float lfo1_sh = 0.0f;
    float lfo2_sh = 0.0f;
    float pink_b0 = 0.0f;
    float pink_b1 = 0.0f;
    float pink_b2 = 0.0f;
    Adsr env1;
    Adsr env2;
    Adsr env3;
    PrismZdfSvf f1a_l;
    PrismZdfSvf f1b_l;
    PrismZdfSvf f1a_r;
    PrismZdfSvf f1b_r;
    PrismZdfSvf f2a_l;
    PrismZdfSvf f2b_l;
    PrismZdfSvf f2a_r;
    PrismZdfSvf f2b_r;
    ulong age = 0;
  }

  struct PrismWtDspState {
    float[kPrismNumParams] params = 0.0f;
    PrismWtVoice[kPrismMaxVoices] voices;
    float*[2] custom_tables = [null, null];
    int[2] custom_num_frames = [0, 0];
    ulong voice_counter = 0;
    uint rng_state = 0x7A31C9E5u;
    double sample_rate = 44100.0;
    float pitch_bend_semis = 0.0f;
  }

  extern (D) private __gshared float* g_builtin_banks = null;

  extern (D) private void fft2048(float* re, float* im, bool inverse) nothrow @nogc @trusted {
    enum N = kPrismTableSize;
    int j = 0;
    foreach (i; 1 .. N) {
      int bit = N >> 1;
      for (; (j & bit) != 0; bit >>= 1)
        j ^= bit;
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
    const float sign = inverse ? 1.0f : -1.0f;
    for (int len = 2; len <= N; len <<= 1) {
      const float ang = sign * 2.0f * cast(float)pi / cast(float)len;
      const float wlen_r = cosf(ang);
      const float wlen_i = sinf(ang);
      const int half = len >> 1;
      for (int i = 0; i < N; i += len) {
        float wr = 1.0f;
        float wi = 0.0f;
        foreach (k; 0 .. half) {
          const int u = i + k;
          const int v = u + half;
          const float vr = re[v] * wr - im[v] * wi;
          const float vi = re[v] * wi + im[v] * wr;
          re[v] = re[u] - vr;
          im[v] = im[u] - vi;
          re[u] += vr;
          im[u] += vi;
          const float nwr = wr * wlen_r - wi * wlen_i;
          wi = wr * wlen_i + wi * wlen_r;
          wr = nwr;
        }
      }
    }
    if (inverse) {
      const float invN = 1.0f / cast(float)N;
      foreach (i; 0 .. N) {
        re[i] *= invN;
        im[i] *= invN;
      }
    }
  }

  /// Builds all 11 band-limited mipmap levels from a single 2048-sample frame.
  extern (D) private void buildFrameMips(const float* srcFrame, float* dstMips) nothrow @nogc @trusted {
    float[kPrismTableSize] baseRe = void;
    float[kPrismTableSize] baseIm = void;
    float[kPrismTableSize] workRe = void;
    float[kPrismTableSize] workIm = void;

    foreach (i; 0 .. kPrismTableSize) {
      baseRe[i] = srcFrame[i];
      baseIm[i] = 0.0f;
    }
    fft2048(baseRe.ptr, baseIm.ptr, false);

    // Zero DC bin
    baseRe[0] = 0.0f;
    baseIm[0] = 0.0f;

    foreach (m; 0 .. kPrismNumMips) {
      const int maxHarm = (kPrismTableSize / 2) >> m;
      foreach (i; 0 .. kPrismTableSize) {
        workRe[i] = 0.0f;
        workIm[i] = 0.0f;
      }
      const int lim = maxHarm < (kPrismTableSize / 2) ? maxHarm : (kPrismTableSize / 2 - 1);
      foreach (k; 1 .. lim + 1) {
        workRe[k] = baseRe[k];
        workIm[k] = baseIm[k];
        workRe[kPrismTableSize - k] = baseRe[kPrismTableSize - k];
        workIm[kPrismTableSize - k] = baseIm[kPrismTableSize - k];
      }
      fft2048(workRe.ptr, workIm.ptr, true);
      float* outMip = dstMips + m * kPrismTableSize;
      foreach (i; 0 .. kPrismTableSize) {
        outMip[i] = workRe[i];
      }
    }
  }

  extern (D) private void normalizeFrame(float* frame) nothrow @nogc @trusted {
    float mean = 0.0f;
    foreach (i; 0 .. kPrismTableSize)
      mean += frame[i];
    mean /= cast(float)kPrismTableSize;
    float peak = 0.0f;
    foreach (i; 0 .. kPrismTableSize) {
      frame[i] -= mean;
      const float a = fabsf(frame[i]);
      if (a > peak)
        peak = a;
    }
    if (peak > 1e-6f) {
      const float inv = 0.98f / peak;
      foreach (i; 0 .. kPrismTableSize)
        frame[i] *= inv;
    }
  }

  extern (D) private void ensureBuiltinBanks() nothrow @nogc @trusted {
    if (g_builtin_banks !is null)
      return;
    enum size_t totalFloats = cast(size_t)kPrismNumBuiltinBanks *
      kPrismBuiltinFrames * kPrismNumMips * kPrismTableSize;
    g_builtin_banks = cast(float*)calloc(totalFloats, float.sizeof);
    if (g_builtin_banks is null)
      return;

    float[kPrismTableSize] frame = void;
    enum float twoPi = 2.0f * cast(float)pi;

    foreach (bank; 0 .. kPrismNumBuiltinBanks) {
      foreach (f; 0 .. kPrismBuiltinFrames) {
        const float t = cast(float)f / cast(float)(kPrismBuiltinFrames - 1);
        foreach (i; 0 .. kPrismTableSize) {
          const float ph = cast(float)i / cast(float)kPrismTableSize;
          float s = 0.0f;

          if (bank == 0) {
            // Basic: 0=Sine -> 5=Triangle -> 10=Saw -> 15=Square
            const float sine = sinf(twoPi * ph);
            const float tri = 4.0f * fabsf(ph - 0.5f) - 1.0f;
            const float saw = 2.0f * ph - 1.0f;
            const float sq = ph < 0.5f ? 1.0f : -1.0f;
            if (f <= 5) {
              const float a = cast(float)f / 5.0f;
              s = sine * (1.0f - a) + tri * a;
            } else if (f <= 10) {
              const float a = cast(float)(f - 5) / 5.0f;
              s = tri * (1.0f - a) + saw * a;
            } else {
              const float a = cast(float)(f - 10) / 5.0f;
              s = saw * (1.0f - a) + sq * a;
            }
          } else if (bank == 1) {
            // Analog: Warm Saw -> Fat Pulse -> Sync-like -> Harmonic cluster
            const float pw = 0.5f - 0.38f * t;
            const float pulse = ph < pw ? 1.0f : -1.0f;
            const float saw = 2.0f * ph - 1.0f;
            const float sub = sinf(twoPi * ph);
            const float syncPh = ph * (1.0f + 3.0f * t);
            const float syncW = sinf(twoPi * (syncPh - cast(int)syncPh)) * (1.0f - ph);
            s = saw * (1.0f - 0.5f * t) + pulse * (0.4f * t) + sub * 0.25f + syncW * (
                0.5f * t);
          } else if (bank == 2) {
            // Digital: Chebyshev / Metallic comb harmonics
            const float base = sinf(twoPi * ph);
            const float h3 = sinf(twoPi * ph * 3.0f) * (0.2f + 0.6f * t);
            const float h5 = sinf(twoPi * ph * 5.0f) * (0.1f + 0.5f * t);
            const float h7 = cosf(twoPi * ph * 7.0f) * (0.4f * t);
            const float h11 = sinf(twoPi * ph * 11.0f) * (0.35f * t * t);
            s = base + h3 + h5 + h7 + h11;
          } else if (bank == 3) {
            // Vocal: Formant vowel morph (Ah -> Eh -> Ee -> Oh -> Oo)
            const float f1 = 2.5f + 4.5f * sinf(t * cast(float)pi);
            const float f2 = 6.0f + 10.0f * t;
            float acc = sinf(twoPi * ph);
            foreach (h; 2 .. 20) {
              const float hf = cast(float)h;
              const float g1 = expf(-0.35f * (hf - f1) * (hf - f1));
              const float g2 = expf(-0.18f * (hf - f2) * (hf - f2));
              acc += (g1 + 0.7f * g2) * sinf(twoPi * ph * hf) / sqrtf(hf);
            }
            s = acc;
          } else {
            // FM: 2-op FM with morphing index & harmonic ratio
            const float ratio = (f < 8) ? 2.0f : 3.0f;
            const float idx = 0.5f + 5.5f * t;
            s = sinf(twoPi * ph + idx * sinf(twoPi * ph * ratio));
          }
          frame[i] = s;
        }
        normalizeFrame(frame.ptr);
        const size_t offset = ((cast(size_t)bank * kPrismBuiltinFrames + f) * kPrismNumMips) * kPrismTableSize;
        buildFrameMips(frame.ptr, g_builtin_banks + offset);
      }
    }
  }

  extern (D) private float nextRandSigned(ref uint rng) nothrow @nogc @safe {
    rng = rng * 1664525u + 1013904223u;
    return (cast(float)(rng >> 8) / 8388608.0f) - 1.0f;
  }

  extern (D) private float normToCutoffHz(float norm) nothrow @nogc @safe {
    return 20.0f * powf(1000.0f, clampVal(norm, 0.0f, 1.0f));
  }

  extern (D) private float normToLfoHz(float norm) nothrow @nogc @safe {
    return 0.05f * powf(600.0f, clampVal(norm, 0.0f, 1.0f));
  }

  extern (D) private int normToOctave(float norm) nothrow @nogc @safe {
    return cast(int)(clampVal(norm, 0.0f, 1.0f) * 4.0f + 0.5f) - 2; // -2..+2
  }

  extern (D) private int normToSemi(float norm) nothrow @nogc @safe {
    return cast(int)(clampVal(norm, 0.0f, 1.0f) * 24.0f + 0.5f) - 12; // -12..+12
  }

  extern (D) private float sampleMipFrame(const float* mips, int mip, float phase) nothrow @nogc @trusted {
    float p = phase - cast(int)phase;
    if (p < 0.0f)
      p += 1.0f;
    const float fidx = p * cast(float)kPrismTableSize;
    const int i0 = cast(int)fidx & (kPrismTableSize - 1);
    const int i1 = (i0 + 1) & (kPrismTableSize - 1);
    const float frac = fidx - cast(int)fidx;
    const float* tbl = mips + mip * kPrismTableSize;
    return tbl[i0] + frac * (tbl[i1] - tbl[i0]);
  }

  extern (D) private float sampleWavetable(const PrismWtDspState* state,
      int oscIdx, int bank, float pos, float phase, float freqHz, double sampleRate) nothrow @nogc @trusted {
    const(float)* tableBase = null;
    int numFrames = 0;

    if (bank >= kPrismNumBuiltinBanks && state.custom_tables[oscIdx]!is null &&
        state.custom_num_frames[oscIdx] > 0) {
      tableBase = state.custom_tables[oscIdx];
      numFrames = state.custom_num_frames[oscIdx];
    } else {
      const int b = bank < 0 ? 0 : (bank >= kPrismNumBuiltinBanks ? 0 : bank);
      tableBase = g_builtin_banks + (
          cast(size_t)b * kPrismBuiltinFrames * kPrismNumMips * kPrismTableSize);
      numFrames = kPrismBuiltinFrames;
    }
    if (tableBase is null || numFrames <= 0)
      return 0.0f;

    const float maxAllowedHarm = (cast(float)sampleRate * 0.45f) / (freqHz > 1.0f ? freqHz : 1.0f);
    int mip = 0;
    while (mip < kPrismNumMips - 1 && ((kPrismTableSize / 2) >> mip) > maxAllowedHarm) {
      mip++;
    }

    const float clampedPos = clampVal(pos, 0.0f, 1.0f);
    if (numFrames == 1) {
      return sampleMipFrame(tableBase, mip, phase);
    }
    const float fPos = clampedPos * cast(float)(numFrames - 1);
    int f0 = cast(int)fPos;
    if (f0 >= numFrames - 1)
      f0 = numFrames - 2;
    const int f1 = f0 + 1;
    const float fFrac = fPos - cast(float)f0;
    const size_t stride = cast(size_t)kPrismNumMips * kPrismTableSize;
    const float s0 = sampleMipFrame(tableBase + cast(size_t)f0 * stride, mip, phase);
    const float s1 = sampleMipFrame(tableBase + cast(size_t)f1 * stride, mip, phase);
    return s0 + fFrac * (s1 - s0);
  }

  extern (D) private float applyPhaseWarp(float phase, int warpMode, float warpAmt,
      float fmMod) nothrow @nogc @safe {
    float p = phase;
    if (warpMode == 1) {
      // Sync
      const float mult = 1.0f + warpAmt * 7.0f;
      p = p * mult;
      p -= cast(int)p;
    } else if (warpMode == 3) {
      // Bend
      const float power = 1.0f + warpAmt * 3.0f;
      p = powf(clampVal(p, 0.0f, 0.999999f), power);
    } else if (warpMode == 4) {
      // PWM
      const float pw = 0.5f - warpAmt * 0.42f;
      if (p < pw) {
        p = 0.5f * (p / (pw > 0.01f ? pw : 0.01f));
      } else {
        p = 0.5f + 0.5f * ((p - pw) / ((1.0f - pw) > 0.01f ? (1.0f - pw) : 0.01f));
      }
    } else if (warpMode == 5) {
      // FM
      p = p + fmMod * warpAmt * 0.45f;
      p -= cast(int)p;
      if (p < 0.0f)
        p += 1.0f;
    }
    return p;
  }

  extern (D) private float evalLfo(int shape, double phase, float shVal) nothrow @nogc @safe {
    const float p = cast(float)phase;
    if (shape == 1)
      return 4.0f * fabsf(p - 0.5f) - 1.0f; // Tri
    if (shape == 2)
      return 2.0f * p - 1.0f; // Saw
    if (shape == 3)
      return p < 0.5f ? 1.0f : -1.0f; // Square
    if (shape == 4)
      return shVal; // S&H
    return sinf(2.0f * cast(float)pi * p); // Sine
  }

  extern (D) private void applyFilterBlock(ref PrismZdfSvf s1L,
      ref PrismZdfSvf s2L, ref PrismZdfSvf s1R,
      ref PrismZdfSvf s2R, ref float xL, ref float xR, int fType, float cutoffHz,
      float res, float drive, float sr) nothrow @nogc @safe {
    const float drvGain = 1.0f + drive * 4.0f;
    if (drive > 0.01f) {
      xL = tanhf(xL * drvGain) / tanhf(drvGain);
      xR = tanhf(xR * drvGain) / tanhf(drvGain);
    }
    const float fc = clampVal(cutoffHz, 20.0f, sr * 0.45f);
    const float g = tanf(cast(float)pi * fc / sr);
    const float k = 2.0f - clampVal(res, 0.0f, 0.96f) * 1.92f;
    if (fType == 1) {
      // LP24 (two cascaded LP12 stages)
      xL = s1L.process(xL, g, k, 0);
      xL = s2L.process(xL, g, k * 0.85f, 0);
      xR = s1R.process(xR, g, k, 0);
      xR = s2R.process(xR, g, k * 0.85f, 0);
    } else {
      int svfMode = 0; // LP12
      if (fType == 2)
        svfMode = 1; // HP12
      else if (fType == 3)
        svfMode = 2; // BP12
      else if (fType == 4)
        svfMode = 3; // Notch
      xL = s1L.process(xL, g, k, svfMode);
      xR = s1R.process(xR, g, k, svfMode);
    }
  }

  extern (D) private void syncVoiceEnvs(const PrismWtDspState* state, ref PrismWtVoice v) nothrow @nogc @safe {
    v.env1.setNormalized(state.params[PrismParamId.P_ENV1_A],
        state.params[PrismParamId.P_ENV1_D],
        state.params[PrismParamId.P_ENV1_S],
        state.params[PrismParamId.P_ENV1_R]);
    v.env2.setNormalized(state.params[PrismParamId.P_ENV2_A],
        state.params[PrismParamId.P_ENV2_D],
        state.params[PrismParamId.P_ENV2_S],
        state.params[PrismParamId.P_ENV2_R]);
    v.env3.setNormalized(state.params[PrismParamId.P_ENV3_A],
        state.params[PrismParamId.P_ENV3_D],
        state.params[PrismParamId.P_ENV3_S],
        state.params[PrismParamId.P_ENV3_R]);
  }

  double d_prism_wt_get_default_value(int id) nothrow @nogc @safe {
    switch (id) {
    case PrismParamId.P_OSCA_BANK:
      return 0.0;
    case PrismParamId.P_OSCA_POS:
      return 10.0 / 15.0; // Sawtooth in Basic bank
    case PrismParamId.P_OSCA_WARP_MODE:
    case PrismParamId.P_OSCA_WARP_AMT:
      return 0.0;
    case PrismParamId.P_OSCA_OCT:
    case PrismParamId.P_OSCA_SEMI:
    case PrismParamId.P_OSCA_FINE:
    case PrismParamId.P_OSCA_PAN:
      return 0.5;
    case PrismParamId.P_OSCA_LEVEL:
      return 0.85;

    case PrismParamId.P_OSCB_BANK:
      return 1.0 / 5.0; // Analog bank
    case PrismParamId.P_OSCB_POS:
      return 0.35;
    case PrismParamId.P_OSCB_WARP_MODE:
    case PrismParamId.P_OSCB_WARP_AMT:
      return 0.0;
    case PrismParamId.P_OSCB_OCT:
    case PrismParamId.P_OSCB_SEMI:
    case PrismParamId.P_OSCB_FINE:
    case PrismParamId.P_OSCB_PAN:
      return 0.5;
    case PrismParamId.P_OSCB_LEVEL:
      return 0.35;

    case PrismParamId.P_SUB_WAVE:
      return 0.0;
    case PrismParamId.P_SUB_OCT:
      return 0.5; // -1 oct
    case PrismParamId.P_SUB_LEVEL:
      return 0.0;
    case PrismParamId.P_NOISE_TYPE:
    case PrismParamId.P_NOISE_LEVEL:
      return 0.0;

    case PrismParamId.P_UNISON_VOICES:
      return 0.0; // 1 voice default
    case PrismParamId.P_UNISON_MODE:
      return 0.0;
    case PrismParamId.P_UNISON_DETUNE:
      return 0.25;
    case PrismParamId.P_UNISON_SPREAD:
      return 0.75;

    case PrismParamId.P_FILT1_TYPE:
      return 0.0; // LP12
    case PrismParamId.P_FILT1_CUT:
      return 0.92;
    case PrismParamId.P_FILT1_RES:
      return 0.10;
    case PrismParamId.P_FILT1_DRIVE:
      return 0.0;
    case PrismParamId.P_FILT2_TYPE:
      return 0.0; // LP12
    case PrismParamId.P_FILT2_CUT:
      return 1.0;
    case PrismParamId.P_FILT2_RES:
      return 0.0;
    case PrismParamId.P_FILT2_DRIVE:
      return 0.0;
    case PrismParamId.P_FILT_ROUTING:
      return 0.0; // Serial

    case PrismParamId.P_ENV1_A:
      return 0.02;
    case PrismParamId.P_ENV1_D:
      return 0.35;
    case PrismParamId.P_ENV1_S:
      return 0.85;
    case PrismParamId.P_ENV1_R:
      return 0.25;
    case PrismParamId.P_ENV2_A:
      return 0.02;
    case PrismParamId.P_ENV2_D:
      return 0.40;
    case PrismParamId.P_ENV2_S:
      return 0.30;
    case PrismParamId.P_ENV2_R:
      return 0.30;
    case PrismParamId.P_ENV3_A:
      return 0.05;
    case PrismParamId.P_ENV3_D:
      return 0.50;
    case PrismParamId.P_ENV3_S:
      return 0.50;
    case PrismParamId.P_ENV3_R:
      return 0.35;

    case PrismParamId.P_LFO1_SHAPE:
    case PrismParamId.P_LFO2_SHAPE:
      return 0.0;
    case PrismParamId.P_LFO1_RATE:
      return 0.35;
    case PrismParamId.P_LFO2_RATE:
      return 0.50;
    case PrismParamId.P_LFO1_RETRIG:
    case PrismParamId.P_LFO2_RETRIG:
      return 1.0;

    case PrismParamId.P_VOLUME:
      return 0.78;
    case PrismParamId.P_ENABLE:
      return 1.0;
    default:
      if (id >= PrismParamId.P_MOD0_SRC && id < PrismParamId.P_VOLUME) {
        const int off = (id - PrismParamId.P_MOD0_SRC) % 3;
        return off == 2 ? 0.5 : 0.0; // Amt defaults to 0.5 (zero bipolar mod)
      }
      return 0.0;
    }
  }

  PrismWtDspState* d_prism_wt_create() nothrow @nogc @trusted {
    ensureBuiltinBanks();
    auto s = cast(PrismWtDspState*)calloc(1, PrismWtDspState.sizeof);
    if (s !is null) {
      d_prism_wt_reset(s);
    }
    return s;
  }

  void d_prism_wt_destroy(PrismWtDspState* state) nothrow @nogc @trusted {
    if (state is null)
      return;
    foreach (i; 0 .. 2) {
      if (state.custom_tables[i]!is null) {
        free(state.custom_tables[i]);
        state.custom_tables[i] = null;
      }
    }
    free(state);
  }

  void d_prism_wt_reset(PrismWtDspState* state) nothrow @nogc @safe {
    if (state is null)
      return;
    foreach (i; 0 .. kPrismNumParams) {
      state.params[i] = cast(float)d_prism_wt_get_default_value(i);
    }
    state.voice_counter = 0;
    state.rng_state = 0x7A31C9E5u;
    foreach (ref v; state.voices) {
      v = PrismWtVoice.init;
      syncVoiceEnvs(state, v);
    }
  }

  void d_prism_wt_set_parameter(PrismWtDspState* state, uint id, float value) nothrow @nogc @safe {
    if (state is null || id >= kPrismNumParams)
      return;
    state.params[id] = clampVal(value, 0.0f, 1.0f);
    if (id >= PrismParamId.P_ENV1_A && id <= PrismParamId.P_ENV3_R) {
      foreach (ref v; state.voices) {
        syncVoiceEnvs(state, v);
      }
    }
  }

  float d_prism_wt_get_parameter(const PrismWtDspState* state, uint id) nothrow @nogc @safe {
    if (state is null || id >= kPrismNumParams)
      return 0.0f;
    return state.params[id];
  }

  bool d_prism_wt_load_custom_table(PrismWtDspState* state, int osc_index,
      const float* samples, int num_samples, int frame_size) nothrow @nogc @trusted {
    if (state is null || osc_index < 0 || osc_index > 1 || samples is null ||
        num_samples <= 0 || frame_size <= 0)
      return false;

    int numFrames = num_samples / frame_size;
    if (numFrames <= 0)
      numFrames = 1;
    if (numFrames > kPrismMaxCustomFrames)
      numFrames = kPrismMaxCustomFrames;

    const size_t totalFloats = cast(size_t)numFrames * kPrismNumMips * kPrismTableSize;
    float* newTbl = cast(float*)calloc(totalFloats, float.sizeof);
    if (newTbl is null)
      return false;

    float[kPrismTableSize] resampled = void;
    foreach (f; 0 .. numFrames) {
      const int srcBase = f * frame_size;
      foreach (i; 0 .. kPrismTableSize) {
        const float srcPos = (cast(float)i / cast(float)kPrismTableSize) * cast(float)frame_size;
        const int s0 = srcBase + (cast(int)srcPos % frame_size);
        const int s1 = srcBase + ((cast(int)srcPos + 1) % frame_size);
        const float frac = srcPos - cast(int)srcPos;
        const float v0 = (s0 < num_samples) ? samples[s0] : 0.0f;
        const float v1 = (s1 < num_samples) ? samples[s1] : v0;
        resampled[i] = v0 + frac * (v1 - v0);
      }
      normalizeFrame(resampled.ptr);
      buildFrameMips(resampled.ptr, newTbl + cast(size_t)f * kPrismNumMips * kPrismTableSize);
    }

    if (state.custom_tables[osc_index]!is null) {
      free(state.custom_tables[osc_index]);
    }
    state.custom_tables[osc_index] = newTbl;
    state.custom_num_frames[osc_index] = numFrames;
    // Switch that oscillator to BANK_CUSTOM (5 / 5 = 1.0)
    const uint bankParam = (osc_index == 0) ? PrismParamId.P_OSCA_BANK : PrismParamId
      .P_OSCB_BANK;
    state.params[bankParam] = 1.0f;
    return true;
  }

  extern (D) private void triggerNoteOn(PrismWtDspState* state, int pitch, float velocity,
      float pan) nothrow @nogc @safe {
    int target = -1;
    foreach (i; 0 .. kPrismMaxVoices) {
      if (!state.voices[i].active && state.voices[i].env1.isIdle()) {
        target = cast(int)i;
        break;
      }
    }
    if (target < 0) {
      ulong minAge = ulong.max;
      foreach (i; 0 .. kPrismMaxVoices) {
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
    v.base_freq = cast(float)midiNoteToHz(pitch);
    v.age = ++state.voice_counter;

    const int uniVoices = 1 + cast(int)(state.params[PrismParamId.P_UNISON_VOICES] * 7.0f + 0.5f);
    const int uniMode = cast(int)(state.params[PrismParamId.P_UNISON_MODE] * 3.0f + 0.5f);
    foreach (u; 0 .. kPrismMaxUnison) {
      if (uniMode == 3) {
        // Phase-Spread
        v.osca_phase[u] = cast(double)u / cast(double)uniVoices;
        v.oscb_phase[u] = cast(double)((u + 1) % uniVoices) / cast(double)uniVoices;
      } else if (u == 0) {
        v.osca_phase[u] = 0.0;
        v.oscb_phase[u] = 0.0;
      } else {
        v.osca_phase[u] = cast(double)((nextRandSigned(state.rng_state) + 1.0f) * 0.5f);
        v.oscb_phase[u] = cast(double)((nextRandSigned(state.rng_state) + 1.0f) * 0.5f);
      }
    }
    v.sub_phase = 0.0;
    if (state.params[PrismParamId.P_LFO1_RETRIG] >= 0.5f)
      v.lfo1_phase = 0.0;
    if (state.params[PrismParamId.P_LFO2_RETRIG] >= 0.5f)
      v.lfo2_phase = 0.0;
    v.lfo1_sh = nextRandSigned(state.rng_state);
    v.lfo2_sh = nextRandSigned(state.rng_state);

    v.f1a_l.reset();
    v.f1b_l.reset();
    v.f1a_r.reset();
    v.f1b_r.reset();
    v.f2a_l.reset();
    v.f2b_l.reset();
    v.f2a_r.reset();
    v.f2b_r.reset();

    syncVoiceEnvs(state, *v);
    v.env1.noteOn();
    v.env2.noteOn();
    v.env3.noteOn();
  }

  extern (D) private void triggerNoteOff(PrismWtDspState* state, int pitch) nothrow @nogc @safe {
    foreach (ref v; state.voices) {
      if (v.active && (pitch < 0 || pitch > 127 || v.note == pitch)) {
        v.held = false;
        v.env1.noteOff();
        v.env2.noteOff();
        v.env3.noteOff();
      }
    }
  }

  void d_prism_wt_set_pitch_bend(PrismWtDspState* state, float semis) nothrow @nogc {
    if (state is null)
      return;
    state.pitch_bend_semis = clampVal(semis, -24.0f, 24.0f);
  }

  void d_prism_wt_process(PrismWtDspState* state, float* out_l, float* out_r,
      int num_samples,
      double sample_rate, const PrismWtMidiEvent* events, int num_events) nothrow @nogc @trusted {
    if (out_l is null || out_r is null || num_samples <= 0)
      return;
    foreach (i; 0 .. num_samples) {
      out_l[i] = 0.0f;
      out_r[i] = 0.0f;
    }
    if (state is null || state.params[PrismParamId.P_ENABLE] < 0.5f)
      return;

    ensureBuiltinBanks();
    const double sr = sample_rate > 0.0 ? sample_rate : 44100.0;
    state.sample_rate = sr;
    const float srF = cast(float)sr;

    const int oscABank = cast(int)(state.params[PrismParamId.P_OSCA_BANK] * 5.0f + 0.5f);
    const float oscAPosBase = state.params[PrismParamId.P_OSCA_POS];
    const int oscAWarpMode = cast(int)(state.params[PrismParamId.P_OSCA_WARP_MODE] * 5.0f + 0.5f);
    const float oscAWarpBase = state.params[PrismParamId.P_OSCA_WARP_AMT];
    const float oscAPitchMult = powf(2.0f,
        cast(float)normToOctave(state.params[PrismParamId.P_OSCA_OCT]) + (
          cast(float)normToSemi(state.params[PrismParamId.P_OSCA_SEMI]) + (
          state.params[PrismParamId.P_OSCA_FINE] - 0.5f) * 2.0f) / 12.0f);
    const float oscALevel = state.params[PrismParamId.P_OSCA_LEVEL];
    const float oscAPan = (state.params[PrismParamId.P_OSCA_PAN] - 0.5f) * 2.0f;

    const int oscBBank = cast(int)(state.params[PrismParamId.P_OSCB_BANK] * 5.0f + 0.5f);
    const float oscBPosBase = state.params[PrismParamId.P_OSCB_POS];
    const int oscBWarpMode = cast(int)(state.params[PrismParamId.P_OSCB_WARP_MODE] * 5.0f + 0.5f);
    const float oscBWarpBase = state.params[PrismParamId.P_OSCB_WARP_AMT];
    const float oscBPitchMult = powf(2.0f,
        cast(float)normToOctave(state.params[PrismParamId.P_OSCB_OCT]) + (
          cast(float)normToSemi(state.params[PrismParamId.P_OSCB_SEMI]) + (
          state.params[PrismParamId.P_OSCB_FINE] - 0.5f) * 2.0f) / 12.0f);
    const float oscBLevel = state.params[PrismParamId.P_OSCB_LEVEL];
    const float oscBPan = (state.params[PrismParamId.P_OSCB_PAN] - 0.5f) * 2.0f;

    const int subWave = cast(int)(state.params[PrismParamId.P_SUB_WAVE] * 3.0f + 0.5f);
    const int subOct = cast(int)(state.params[PrismParamId.P_SUB_OCT] * 2.0f + 0.5f) - 2; // -2,-1,0
    const float subMult = powf(2.0f, cast(float)subOct);
    const float subLevel = state.params[PrismParamId.P_SUB_LEVEL];
    const bool pinkNoise = state.params[PrismParamId.P_NOISE_TYPE] >= 0.5f;
    const float noiseLevel = state.params[PrismParamId.P_NOISE_LEVEL];

    const int uniVoices = 1 + cast(int)(state.params[PrismParamId.P_UNISON_VOICES] * 7.0f + 0.5f);
    const int uniMode = cast(int)(state.params[PrismParamId.P_UNISON_MODE] * 3.0f + 0.5f);
    const float uniDetune = state.params[PrismParamId.P_UNISON_DETUNE];
    const float uniSpread = state.params[PrismParamId.P_UNISON_SPREAD];
    const float uniGain = 1.0f / sqrtf(cast(float)uniVoices);

    const int f1Type = cast(int)(state.params[PrismParamId.P_FILT1_TYPE] * 4.0f + 0.5f);
    const float f1CutBase = state.params[PrismParamId.P_FILT1_CUT];
    const float f1ResBase = state.params[PrismParamId.P_FILT1_RES];
    const float f1Drive = state.params[PrismParamId.P_FILT1_DRIVE];

    const int f2Type = cast(int)(state.params[PrismParamId.P_FILT2_TYPE] * 4.0f + 0.5f);
    const float f2CutBase = state.params[PrismParamId.P_FILT2_CUT];
    const float f2ResBase = state.params[PrismParamId.P_FILT2_RES];
    const float f2Drive = state.params[PrismParamId.P_FILT2_DRIVE];
    const int fRouting = cast(int)(state.params[PrismParamId.P_FILT_ROUTING] * 2.0f + 0.5f);

    const int lfo1Shape = cast(int)(state.params[PrismParamId.P_LFO1_SHAPE] * 4.0f + 0.5f);
    const double lfo1Inc = cast(double)normToLfoHz(state.params[PrismParamId
        .P_LFO1_RATE]) / sr;
    const int lfo2Shape = cast(int)(state.params[PrismParamId.P_LFO2_SHAPE] * 4.0f + 0.5f);
    const double lfo2Inc = cast(double)normToLfoHz(state.params[PrismParamId
        .P_LFO2_RATE]) / sr;
    const float masterVol = state.params[PrismParamId.P_VOLUME];

    // Pre-decode 8 mod matrix slots
    int[kPrismNumModSlots] modSrc = void;
    int[kPrismNumModSlots] modDst = void;
    float[kPrismNumModSlots] modAmt = void;
    foreach (s; 0 .. kPrismNumModSlots) {
      const int b = PrismParamId.P_MOD0_SRC + s * 3;
      modSrc[s] = cast(int)(state.params[b] * 7.0f + 0.5f);
      modDst[s] = cast(int)(state.params[b + 1] * 12.0f + 0.5f);
      modAmt[s] = (state.params[b + 2] - 0.5f) * 2.0f;
    }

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

      float mixL = 0.0f;
      float mixR = 0.0f;

      foreach (ref v; state.voices) {
        if (!v.active && v.env1.isIdle())
          continue;

        const float e1 = v.env1.process(srF);
        const float e2 = v.env2.process(srF);
        const float e3 = v.env3.process(srF);
        if (v.env1.isIdle()) {
          v.active = false;
          continue;
        }

        // Advance per-voice LFOs
        v.lfo1_phase += lfo1Inc;
        if (v.lfo1_phase >= 1.0) {
          v.lfo1_phase -= 1.0;
          v.lfo1_sh = nextRandSigned(state.rng_state);
        }
        v.lfo2_phase += lfo2Inc;
        if (v.lfo2_phase >= 1.0) {
          v.lfo2_phase -= 1.0;
          v.lfo2_sh = nextRandSigned(state.rng_state);
        }
        const float l1 = evalLfo(lfo1Shape, v.lfo1_phase, v.lfo1_sh);
        const float l2 = evalLfo(lfo2Shape, v.lfo2_phase, v.lfo2_sh);
        const float keyTrack = clampVal((cast(float)v.note - 60.0f) / 48.0f, -1.0f,
            1.0f);

        // Evaluate 8-slot mod matrix
        float[13] modAcc = 0.0f;
        foreach (s; 0 .. kPrismNumModSlots) {
          if (modSrc[s] == 0 || modDst[s] == 0 || fabsf(modAmt[s]) < 1e-5f)
            continue;
          float srcVal = 0.0f;
          switch (modSrc[s]) {
          case 1:
            srcVal = e1;
            break;
          case 2:
            srcVal = e2;
            break;
          case 3:
            srcVal = e3;
            break;
          case 4:
            srcVal = l1;
            break;
          case 5:
            srcVal = l2;
            break;
          case 6:
            srcVal = v.velocity;
            break;
          case 7:
            srcVal = keyTrack;
            break;
          default:
            break;
          }
          if (modDst[s] > 0 && modDst[s] < 13) {
            modAcc[modDst[s]] += srcVal * modAmt[s];
          }
        }

        const float pbMult = (state.pitch_bend_semis != 0.0f) ? powf(2.0f,
            state.pitch_bend_semis / 12.0f) : 1.0f;
        const float oscAPos = clampVal(oscAPosBase + modAcc[1], 0.0f, 1.0f);
        const float oscAWarp = clampVal(oscAWarpBase + modAcc[2], 0.0f, 1.0f);
        const float oscAFreqBase = v.base_freq * pbMult * oscAPitchMult * powf(2.0f,
            modAcc[3]);
        const float oscBPos = clampVal(oscBPosBase + modAcc[4], 0.0f, 1.0f);
        const float oscBWarp = clampVal(oscBWarpBase + modAcc[5], 0.0f, 1.0f);
        const float oscBFreqBase = v.base_freq * pbMult * oscBPitchMult * powf(2.0f,
            modAcc[6]);

        float aL = 0.0f;
        float aR = 0.0f;
        float bL = 0.0f;
        float bR = 0.0f;

        foreach (u; 0 .. uniVoices) {
          const float normU = (uniVoices > 1) ? (
              2.0f * cast(float)u / cast(float)(uniVoices - 1) - 1.0f) : 0.0f;
          float detuneSemi = normU * uniDetune * 0.5f; // up to +-50 cents
          if (uniMode == 1 && (u & 1) == 1) {
            // Shimmer: alternating voices add subtle octave/fifth shimmer
            detuneSemi += (u == 1 || u == 5) ? 12.0f : 7.0f;
          } else if (uniMode == 2) {
            // Noise: subtle stochastic pitch drift per unison voice
            detuneSemi += nextRandSigned(state.rng_state) * uniDetune * 0.08f;
          }
          const float detMult = powf(2.0f, detuneSemi / 12.0f);
          const float panU = normU * uniSpread;
          const float panUL = 0.5f * (1.0f - panU);
          const float panUR = 0.5f * (1.0f + panU);

          // Render Osc B first so Osc A can FM from Osc B
          float sampleB = 0.0f;
          if (oscBLevel > 0.001f || oscAWarpMode == 5) {
            const float fB = clampVal(oscBFreqBase * detMult, 10.0f, srF * 0.45f);
            const float phB = applyPhaseWarp(cast(float)v.oscb_phase[u],
                oscBWarpMode, oscBWarp, 0.0f);
            sampleB = sampleWavetable(state, 1, oscBBank, oscBPos, phB, fB, sr);
            if (oscBWarpMode == 2 && oscBWarp > 0.001f) {
              sampleB = sinf(sampleB * (1.0f + oscBWarp * 5.0f));
            }
            v.oscb_phase[u] += cast(double)fB / sr;
            if (v.oscb_phase[u] >= 1.0)
              v.oscb_phase[u] -= 1.0;

            if (oscBLevel > 0.001f) {
              const float sb = sampleB * uniGain * oscBLevel;
              bL += sb * panUL;
              bR += sb * panUR;
            }
          }

          if (oscALevel > 0.001f) {
            const float fA = clampVal(oscAFreqBase * detMult, 10.0f, srF * 0.45f);
            const float phA = applyPhaseWarp(cast(float)v.osca_phase[u],
                oscAWarpMode, oscAWarp, sampleB);
            float sampleA = sampleWavetable(state, 0, oscABank, oscAPos, phA, fA, sr);
            if (oscAWarpMode == 2 && oscAWarp > 0.001f) {
              sampleA = sinf(sampleA * (1.0f + oscAWarp * 5.0f));
            }
            v.osca_phase[u] += cast(double)fA / sr;
            if (v.osca_phase[u] >= 1.0)
              v.osca_phase[u] -= 1.0;

            const float sa = sampleA * uniGain * oscALevel;
            aL += sa * panUL;
            aR += sa * panUR;
          }
        }

        // Apply Osc A / B pan
        aL *= 1.0f - clampVal(oscAPan, 0.0f, 1.0f);
        aR *= 1.0f + clampVal(oscAPan, -1.0f, 0.0f);
        bL *= 1.0f - clampVal(oscBPan, 0.0f, 1.0f);
        bR *= 1.0f + clampVal(oscBPan, -1.0f, 0.0f);

        // Sub oscillator
        float subS = 0.0f;
        if (subLevel > 0.001f) {
          const float fSub = clampVal(v.base_freq * subMult, 10.0f, srF * 0.45f);
          const float sp = cast(float)v.sub_phase;
          if (subWave == 1)
            subS = 4.0f * fabsf(sp - 0.5f) - 1.0f;
          else if (subWave == 2)
            subS = 2.0f * sp - 1.0f;
          else if (subWave == 3)
            subS = sp < 0.5f ? 1.0f : -1.0f;
          else
            subS = sinf(2.0f * cast(float)pi * sp);
          subS *= subLevel * 0.5f;
          v.sub_phase += cast(double)fSub / sr;
          if (v.sub_phase >= 1.0)
            v.sub_phase -= 1.0;
        }

        // Noise generator
        float noiseS = 0.0f;
        if (noiseLevel > 0.001f) {
          const float w = nextRandSigned(state.rng_state);
          if (pinkNoise) {
            v.pink_b0 = 0.99765f * v.pink_b0 + w * 0.099046f;
            v.pink_b1 = 0.96300f * v.pink_b1 + w * 0.2965164f;
            v.pink_b2 = 0.57000f * v.pink_b2 + w * 1.0526913f;
            noiseS = (v.pink_b0 + v.pink_b1 + v.pink_b2 + w * 0.1848f) * 0.2f * noiseLevel;
          } else {
            noiseS = w * 0.35f * noiseLevel;
          }
        }

        // Dual ZDF Filters (Serial / Parallel / Split)
        const float cut1Hz = normToCutoffHz(f1CutBase + modAcc[7]);
        const float res1 = clampVal(f1ResBase + modAcc[8], 0.0f, 0.96f);
        const float cut2Hz = normToCutoffHz(f2CutBase + modAcc[9]);
        const float res2 = clampVal(f2ResBase + modAcc[10], 0.0f, 0.96f);

        float vL = 0.0f;
        float vR = 0.0f;
        if (fRouting == 0) {
          // Serial: (OscA + OscB + Sub + Noise) -> F1 -> F2
          vL = aL + bL + subS + noiseS;
          vR = aR + bR + subS + noiseS;
          applyFilterBlock(v.f1a_l, v.f1b_l, v.f1a_r, v.f1b_r, vL, vR, f1Type,
              cut1Hz, res1, f1Drive, srF);
          applyFilterBlock(v.f2a_l, v.f2b_l, v.f2a_r, v.f2b_r, vL, vR, f2Type,
              cut2Hz, res2, f2Drive, srF);
        } else if (fRouting == 1) {
          // Parallel: All -> F1 and F2 in parallel, summed
          float p1L = aL + bL + subS + noiseS;
          float p1R = aR + bR + subS + noiseS;
          float p2L = p1L;
          float p2R = p1R;
          applyFilterBlock(v.f1a_l, v.f1b_l, v.f1a_r, v.f1b_r, p1L, p1R,
              f1Type, cut1Hz, res1, f1Drive, srF);
          applyFilterBlock(v.f2a_l, v.f2b_l, v.f2a_r, v.f2b_r, p2L, p2R,
              f2Type, cut2Hz, res2, f2Drive, srF);
          vL = 0.5f * (p1L + p2L);
          vR = 0.5f * (p1R + p2R);
        } else {
          // Split: (OscA + Sub) -> F1, (OscB + Noise) -> F2
          float s1L = aL + subS;
          float s1R = aR + subS;
          float s2L = bL + noiseS;
          float s2R = bR + noiseS;
          applyFilterBlock(v.f1a_l, v.f1b_l, v.f1a_r, v.f1b_r, s1L, s1R,
              f1Type, cut1Hz, res1, f1Drive, srF);
          applyFilterBlock(v.f2a_l, v.f2b_l, v.f2a_r, v.f2b_r, s2L, s2R,
              f2Type, cut2Hz, res2, f2Drive, srF);
          vL = s1L + s2L;
          vR = s1R + s2R;
        }

        const float ampMod = clampVal(1.0f + modAcc[11], 0.0f, 2.0f);
        const float vPan = clampVal(v.pan + modAcc[12], -1.0f, 1.0f);
        const float gPanL = 1.0f - clampVal(vPan, 0.0f, 1.0f);
        const float gPanR = 1.0f + clampVal(vPan, -1.0f, 0.0f);
        const float gain = e1 * v.velocity * ampMod * 0.65f;
        mixL += vL * gain * gPanL;
        mixR += vR * gain * gPanR;
      }

      out_l[i] = mixL * masterVol;
      out_r[i] = mixR * masterVol;
    }
  }
} // extern (C++, "hibiki")
