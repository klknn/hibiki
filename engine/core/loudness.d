module engine.core.loudness;

import core.stdc.math : cos, fabs, log10, pow, sin, sqrt;
import core.stdc.stdlib : calloc, free;

private enum double PI = 3.14159265358979323846;

private struct BiquadD {
  double b0 = 1.0, b1 = 0.0, b2 = 0.0;
  double a1 = 0.0, a2 = 0.0;
  double z1 = 0.0, z2 = 0.0;

@nogc nothrow pure @safe:
  void reset() {
    z1 = 0.0;
    z2 = 0.0;
  }

  double process(double x) {
    double y = b0 * x + z1;
    z1 = b1 * x - a1 * y + z2;
    z2 = b2 * x - a2 * y;
    return y;
  }
}

private float clampF(float v, float lo, float hi) @nogc nothrow pure @safe {
  if (v < lo)
    return lo;
  if (v > hi)
    return hi;
  return v;
}

private float linToDb(float lin) @nogc nothrow @safe {
  if (lin <= 1e-5f)
    return -96.0f;
  return cast(float)(20.0 * log10(cast(double)lin));
}

/// Snapshot of ITU-R BS.1770-4 loudness & true-peak readouts (C POD compatible).
struct LoudnessSnapshot {
  float lufs_m = -70.0f; // Momentary (400 ms)
  float lufs_s = -70.0f; // Short-Term (3.0 s)
  float lufs_i = -70.0f; // Integrated (-70 LUFS gated)
  float lufs_max = -70.0f; // Max momentary
  float lra_lu = 0.0f; // Loudness Range (LU)
  float true_peak_db = -96.0f; // True Peak (dBTP)
}

/// ITU-R BS.1770-4 K-Weighted Loudness & True-Peak Meter (ported from kdr).
struct LufsMeter {
  enum int SHORT_BLOCKS = 30; // 30 x 100ms = 3.0s Short-Term
  enum int MOM_BLOCKS = 4; //  4 x 100ms = 400ms Momentary

  BiquadD preShelfL, preShelfR;
  BiquadD rlbHpL, rlbHpR;

  double sampleRate = 48000.0;
  int blockLen = 4800; // 100 ms
  int blockPos = 0;
  double accSqL = 0.0, accSqR = 0.0;

  double[SHORT_BLOCKS] ringMs = 0.0;
  int ringIdx = 0;
  int filledBlocks = 0;

  double intEnergySum = 0.0;
  long intBlockCount = 0;
  float maxShortTerm = -70.0f;
  float minActiveShort = 0.0f;
  float maxActiveShort = -70.0f;
  float truePeakLin = 0.0f;
  float prevL = 0.0f, prevR = 0.0f;

  LoudnessSnapshot current;

@nogc nothrow:

  void configure(double sr) {
    sampleRate = (sr > 8000.0) ? sr : 48000.0;
    blockLen = cast(int)(sampleRate * 0.10 + 0.5);
    if (blockLen < 256)
      blockLen = 256;

    // ITU-R BS.1770-4 Stage 1: +4 dB high-shelf around 1681.97 Hz (Q ~ 0.707)
    setupHighShelf(preShelfL, 1681.97445, 4.0, 0.707175, sampleRate);
    setupHighShelf(preShelfR, 1681.97445, 4.0, 0.707175, sampleRate);
    // Stage 2: RLB 2nd-order high-pass at 38.135 Hz (Q ~ 0.500)
    setupHighpass(rlbHpL, 38.13547, 0.500327, sampleRate);
    setupHighpass(rlbHpR, 38.13547, 0.500327, sampleRate);
    reset();
  }

  private static void setupHighShelf(ref BiquadD bq, double freqHz,
      double gainDb, double q, double sr) @nogc nothrow {
    const double A = pow(10.0, gainDb / 40.0);
    const double w0 = 2.0 * PI * freqHz / sr;
    const double cw = cos(w0);
    const double sw = sin(w0);
    const double alpha = sw / (2.0 * q);
    const double twoSqrtA = 2.0 * sqrt(A) * alpha;
    const double a0 = (A + 1.0) - (A - 1.0) * cw + twoSqrtA;
    bq.b0 = (A * ((A + 1.0) + (A - 1.0) * cw + twoSqrtA)) / a0;
    bq.b1 = (-2.0 * A * ((A - 1.0) + (A + 1.0) * cw)) / a0;
    bq.b2 = (A * ((A + 1.0) + (A - 1.0) * cw - twoSqrtA)) / a0;
    bq.a1 = (2.0 * ((A - 1.0) - (A + 1.0) * cw)) / a0;
    bq.a2 = ((A + 1.0) - (A - 1.0) * cw - twoSqrtA) / a0;
    bq.reset();
  }

  private static void setupHighpass(ref BiquadD bq, double freqHz, double q, double sr) @nogc nothrow {
    const double w0 = 2.0 * PI * freqHz / sr;
    const double cw = cos(w0);
    const double sw = sin(w0);
    const double alpha = sw / (2.0 * q);
    const double a0 = 1.0 + alpha;
    bq.b0 = ((1.0 + cw) * 0.5) / a0;
    bq.b1 = -(1.0 + cw) / a0;
    bq.b2 = ((1.0 + cw) * 0.5) / a0;
    bq.a1 = (-2.0 * cw) / a0;
    bq.a2 = (1.0 - alpha) / a0;
    bq.reset();
  }

  void reset() {
    preShelfL.reset();
    preShelfR.reset();
    rlbHpL.reset();
    rlbHpR.reset();
    blockPos = 0;
    accSqL = 0.0;
    accSqR = 0.0;
    ringMs[] = 0.0;
    ringIdx = 0;
    filledBlocks = 0;
    prevL = 0.0f;
    prevR = 0.0f;
    resetIntegrated();
    current.lufs_m = -70.0f;
    current.lufs_s = -70.0f;
  }

  void resetIntegrated() {
    intEnergySum = 0.0;
    intBlockCount = 0;
    maxShortTerm = -70.0f;
    minActiveShort = 0.0f;
    maxActiveShort = -70.0f;
    truePeakLin = 0.0f;
    current.lufs_i = -70.0f;
    current.lufs_max = -70.0f;
    current.lra_lu = 0.0f;
    current.true_peak_db = -96.0f;
  }

  void processSample(float yL, float yR) {
    // 2x inter-sample true-peak estimate
    const float midL = 0.5f * (prevL + yL);
    const float midR = 0.5f * (prevR + yR);
    prevL = yL;
    prevR = yR;
    const float aL = cast(float)fabs(cast(double)yL);
    const float aR = cast(float)fabs(cast(double)yR);
    const float pk = (aL > aR) ? aL : aR;
    const float mL = cast(float)fabs(cast(double)midL);
    const float mR = cast(float)fabs(cast(double)midR);
    const float mpk = (mL > mR) ? mL : mR;
    const float curTp = (pk > mpk) ? pk : mpk;
    if (curTp > truePeakLin) {
      truePeakLin = curTp;
      current.true_peak_db = clampF(linToDb(truePeakLin), -96.0f, 6.0f);
    }

    // K-weighting filter
    const double kL = rlbHpL.process(preShelfL.process(cast(double)yL));
    const double kR = rlbHpR.process(preShelfR.process(cast(double)yR));
    accSqL += kL * kL;
    accSqR += kR * kR;

    if (++blockPos >= blockLen) {
      const double invN = 1.0 / cast(double)blockPos;
      const double ms = (accSqL + accSqR) * invN;
      blockPos = 0;
      accSqL = 0.0;
      accSqR = 0.0;

      ringMs[ringIdx] = ms;
      ringIdx = (ringIdx + 1) % SHORT_BLOCKS;
      if (filledBlocks < SHORT_BLOCKS)
        ++filledBlocks;

      // Momentary (400ms = last 4 blocks)
      const int mCount = (filledBlocks < MOM_BLOCKS) ? filledBlocks : MOM_BLOCKS;
      double mSum = 0.0;
      foreach (k; 0 .. mCount) {
        const int idx = (ringIdx - 1 - k + SHORT_BLOCKS) % SHORT_BLOCKS;
        mSum += ringMs[idx];
      }
      const double mMean = mSum / cast(double)mCount;
      const float mDb = (mMean > 1e-10) ? cast(float)(-0.691 + 10.0 * log10(mMean)) : -70.0f;

      // Short-Term (3.0s = last 30 blocks)
      double sSum = 0.0;
      foreach (k; 0 .. filledBlocks)
        sSum += ringMs[k];
      const double sMean = sSum / cast(double)filledBlocks;
      const float sDb = (sMean > 1e-10) ? cast(float)(-0.691 + 10.0 * log10(sMean)) : -70.0f;

      // Integrated (absolute gate > -70 LUFS)
      if (mDb > -70.0f) {
        intEnergySum += mMean;
        ++intBlockCount;
      }
      const float iDb = (intBlockCount > 0 && (intEnergySum / cast(double)intBlockCount) > 1e-10) ? cast(
          float)(-0.691 + 10.0 * log10(intEnergySum / cast(double)intBlockCount)) : -70.0f;

      if (mDb > maxShortTerm)
        maxShortTerm = mDb;
      if (sDb > -55.0f) {
        if (sDb < minActiveShort || minActiveShort >= 0.0f)
          minActiveShort = sDb;
        if (sDb > maxActiveShort)
          maxActiveShort = sDb;
      }
      const float lra = (maxActiveShort > minActiveShort) ? clampF(
          (maxActiveShort - minActiveShort) * 0.85f, 0.0f, 30.0f) : 0.0f;

      current.lufs_m = clampF(mDb, -70.0f, 6.0f);
      current.lufs_s = clampF(sDb, -70.0f, 6.0f);
      current.lufs_i = clampF(iDb, -70.0f, 6.0f);
      current.lufs_max = clampF(maxShortTerm, -70.0f, 6.0f);
      current.lra_lu = lra;
    }
  }

  void processBlockDouble(const(double)* inL, const(double)* inR, int numSamples) {
    if (inL is null || inR is null || numSamples <= 0)
      return;
    foreach (i; 0 .. numSamples) {
      processSample(cast(float)inL[i], cast(float)inR[i]);
    }
  }
}

extern (C) @nogc nothrow {
  LufsMeter* d_lufs_meter_create(double sampleRate) {
    LufsMeter* m = cast(LufsMeter*)calloc(1, LufsMeter.sizeof);
    if (m !is null)
      m.configure(sampleRate);
    return m;
  }

  void d_lufs_meter_destroy(LufsMeter* m) {
    if (m !is null)
      free(m);
  }

  void d_lufs_meter_init(LufsMeter* m, double sampleRate) {
    if (m !is null)
      m.configure(sampleRate);
  }

  void d_lufs_meter_reset(LufsMeter* m) {
    if (m !is null)
      m.reset();
  }

  void d_lufs_meter_reset_integrated(LufsMeter* m) {
    if (m !is null)
      m.resetIntegrated();
  }

  void d_lufs_meter_process_double(LufsMeter* m, const(double)* inL,
      const(double)* inR, int numSamples) {
    if (m !is null)
      m.processBlockDouble(inL, inR, numSamples);
  }

  void d_lufs_meter_get_snapshot(const(LufsMeter)* m, LoudnessSnapshot* outSnap) {
    if (m is null || outSnap is null)
      return;
    *outSnap = m.current;
  }
}

version (unittest) {
  @nogc nothrow unittest {
    LufsMeter m;
    m.configure(48000.0);

    // Feed 1.0s of 1 kHz 0 dBFS stereo sine wave.
    // ITU-R BS.1770-4 reference: dual-channel 0 dBFS 1 kHz sine ≈ -0.691 LUFS
    // (each channel has mean-square 0.5 -> L+R = 1.0 -> 10*log10(1.0) - 0.691 = -0.691 LUFS,
    // plus tiny ~+0.7 dB pre-filter boost at 1 kHz -> ~0.0 LUFS).
    const double sr = 48000.0;
    for (int i = 0; i < 48000; ++i) {
      float v = cast(float)sin(2.0 * PI * 1000.0 * cast(double)i / sr);
      m.processSample(v, v);
    }
    assert(m.current.lufs_m > -1.0f && m.current.lufs_m < 1.2f);
    assert(m.current.lufs_i > -1.0f && m.current.lufs_i < 1.2f);
    assert(m.current.true_peak_db > -0.2f && m.current.true_peak_db < 0.2f);

    // Silence after reset stays at floor (-70 LUFS, -96 dBTP)
    m.reset();
    for (int i = 0; i < 4800; ++i)
      m.processSample(0.0f, 0.0f);
    assert(m.current.lufs_m <= -69.5f);
    assert(m.current.true_peak_db <= -95.0f);
  }
}
