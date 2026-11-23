module engine.core.time_stretch;

import core.stdc.math : atan2, cos, fabs, floor, pow, sin, sqrt;
import core.stdc.stdlib : calloc, free, malloc;

private enum double PI = 3.14159265358979323846;
private enum double TWO_PI = 6.28318530717958647692;

/// Non-destructive audio clip time-stretching / warp mode (matches pb/core.proto).
enum WarpMode : int {
  OFF = 0,
  RESAMPLE = 1,
  BEATS_TRANSIENT = 2,
  TONAL_STRETCH = 3,
}

/// Piecewise anchor mapping a source audio sample position to a musical beat position.
struct WarpMarker {
  double sample_pos = 0.0;
  double beat_pos = 0.0;
}

/// Maps a musical beat position `beat` (relative to clip start) to a source audio
/// sample position using piecewise-linear interpolation across sorted `markers`
/// (falling back to `originalBpm` outside or when `markers` is empty).
double mapBeatToSourceSample(double beat, double originalBpm, double sampleRate,
    const(WarpMarker)* markers, size_t markerCount) @nogc nothrow {
  const double safeBpm = (originalBpm > 1.0) ? originalBpm : 120.0;
  const double samplesPerBeat = (60.0 / safeBpm) * sampleRate;
  if (markers is null || markerCount == 0) {
    return beat * samplesPerBeat;
  }
  if (markerCount == 1) {
    return markers[0].sample_pos + (beat - markers[0].beat_pos) * samplesPerBeat;
  }
  if (beat <= markers[0].beat_pos) {
    return markers[0].sample_pos + (beat - markers[0].beat_pos) * samplesPerBeat;
  }
  if (beat >= markers[markerCount - 1].beat_pos) {
    return markers[markerCount - 1].sample_pos + (
        beat - markers[markerCount - 1].beat_pos) * samplesPerBeat;
  }
  for (size_t i = 0; i + 1 < markerCount; ++i) {
    if (beat >= markers[i].beat_pos && beat <= markers[i + 1].beat_pos) {
      double db = markers[i + 1].beat_pos - markers[i].beat_pos;
      if (db <= 1e-12)
        return markers[i].sample_pos;
      double t = (beat - markers[i].beat_pos) / db;
      return markers[i].sample_pos + t * (markers[i + 1].sample_pos - markers[i]
          .sample_pos);
    }
  }
  return beat * samplesPerBeat;
}

/// Helper: wrap or clamp source frame index into `[0, srcFrames)`.
private int resolveSrcFrame(int idx, int srcFrames, bool isLoop) @nogc nothrow pure {
  if (srcFrames <= 0)
    return -1;
  if (isLoop) {
    int m = idx % srcFrames;
    if (m < 0)
      m += srcFrames;
    return m;
  }
  if (idx < 0 || idx >= srcFrames)
    return -1;
  return idx;
}

/// Helper: read stereo sample at integer frame index.
private void readSrcFrame(const(float)* src, int srcFrames, int numChannels,
    bool isLoop, int idx, out double outL, out double outR) @nogc nothrow {
  int f = resolveSrcFrame(idx, srcFrames, isLoop);
  if (f < 0) {
    outL = 0.0;
    outR = 0.0;
    return;
  }
  if (numChannels == 1) {
    double v = src[f];
    outL = v;
    outR = v;
  } else {
    outL = src[f * numChannels];
    outR = src[f * numChannels + 1];
  }
}

/// Helper: read stereo sample at fractional frame position using linear interpolation.
private void readSrcInterp(const(float)* src, int srcFrames, int numChannels,
    bool isLoop, double pos, out double outL, out double outR) @nogc nothrow {
  int i0 = cast(int)floor(pos);
  double frac = pos - cast(double)i0;
  double l0 = 0.0, r0 = 0.0, l1 = 0.0, r1 = 0.0;
  readSrcFrame(src, srcFrames, numChannels, isLoop, i0, l0, r0);
  readSrcFrame(src, srcFrames, numChannels, isLoop, i0 + 1, l1, r1);
  outL = l0 + (l1 - l0) * frac;
  outR = r0 + (r1 - r0) * frac;
}

/// Wrap angle into `[-PI, PI]`.
private double wrapPhase(double x) @nogc nothrow pure {
  double y = x - TWO_PI * floor((x + PI) / TWO_PI);
  return y;
}

/// In-place radix-2 Cooley-Tukey FFT (`inverse == false` -> forward, `true` -> inverse / N).
private void fftRadix2(double* re, double* im, size_t n, bool inverse) @nogc nothrow {
  // Bit-reversal permutation
  size_t j = 0;
  for (size_t i = 1; i < n; ++i) {
    size_t bit = n >> 1;
    while (j & bit) {
      j ^= bit;
      bit >>= 1;
    }
    j ^= bit;
    if (i < j) {
      double tr = re[i];
      re[i] = re[j];
      re[j] = tr;
      double ti = im[i];
      im[i] = im[j];
      im[j] = ti;
    }
  }

  for (size_t len = 2; len <= n; len <<= 1) {
    double ang = (inverse ? TWO_PI : -TWO_PI) / cast(double)len;
    double wlenRe = cos(ang);
    double wlenIm = sin(ang);
    size_t half = len >> 1;
    for (size_t i = 0; i < n; i += len) {
      double wRe = 1.0;
      double wIm = 0.0;
      for (size_t k = 0; k < half; ++k) {
        size_t uIdx = i + k;
        size_t vIdx = uIdx + half;
        double uRe = re[uIdx];
        double uIm = im[uIdx];
        double vRe = re[vIdx] * wRe - im[vIdx] * wIm;
        double vIm = re[vIdx] * wIm + im[vIdx] * wRe;
        re[uIdx] = uRe + vRe;
        im[uIdx] = uIm + vIm;
        re[vIdx] = uRe - vRe;
        im[vIdx] = uIm - vIm;
        double nextWRe = wRe * wlenRe - wIm * wlenIm;
        wIm = wRe * wlenIm + wIm * wlenRe;
        wRe = nextWRe;
      }
    }
  }

  if (inverse) {
    double invN = 1.0 / cast(double)n;
    for (size_t i = 0; i < n; ++i) {
      re[i] *= invN;
      im[i] *= invN;
    }
  }
}

/// Real-time `@nogc` `-betterC` audio time-stretcher supporting OFF, RESAMPLE,
/// BEATS_TRANSIENT (transient-preserving WSOLA), and TONAL_STRETCH (phase-vocoder + pitch shift).
struct TimeStretcher {
  enum size_t FFT_SIZE = 1024;
  enum size_t HOP_SIZE = 256;
  enum size_t HALF_BINS = FFT_SIZE / 2 + 1;

  // Phase-vocoder per-channel state
  double[HALF_BINS] prevPhaseL = 0.0;
  double[HALF_BINS] prevPhaseR = 0.0;
  double[HALF_BINS] synthPhaseL = 0.0;
  double[HALF_BINS] synthPhaseR = 0.0;
  bool pvInitialized = false;

@nogc nothrow:

  void reset() {
    for (size_t i = 0; i < HALF_BINS; ++i) {
      prevPhaseL[i] = 0.0;
      prevPhaseR[i] = 0.0;
      synthPhaseL[i] = 0.0;
      synthPhaseR[i] = 0.0;
    }
    pvInitialized = false;
  }

  /// Phase-vocoder stretch core (unit pitch, time-mapped by `startBeat` -> `endBeat`).
  private void renderPhaseVocoderCore(const(float)* srcInterleaved,
      int srcFrames, int numChannels, bool isLoop,
      double startBeat, double beatsPerOutSample,
      double sampleRate, double originalBpm, const(WarpMarker)* markers,
      size_t markerCount, double* outL, double* outR, int outFrames) {
    for (int i = 0; i < outFrames; ++i) {
      outL[i] = 0.0;
      outR[i] = 0.0;
    }

    double[FFT_SIZE] win;
    for (size_t n = 0; n < FFT_SIZE; ++n) {
      win[n] = 0.5 * (1.0 - cos(TWO_PI * cast(double)n / cast(double)FFT_SIZE));
    }

    double[FFT_SIZE] reL, imL, reR, imR;
    const double colaNorm = 1.5; // 4x overlap Hann^2 sum = 1.5

    // Start one full window before 0 so boundary frames have full 4x OLA coverage.
    int synthPos = -cast(int)(FFT_SIZE - HOP_SIZE);
    double prevSrcPos = mapBeatToSourceSample(
        startBeat + cast(double)synthPos * beatsPerOutSample,
        originalBpm, sampleRate, markers, markerCount);
    bool havePrev = false;

    while (synthPos < outFrames) {
      double curBeat = startBeat + cast(double)synthPos * beatsPerOutSample;
      double curSrcPos = mapBeatToSourceSample(curBeat, originalBpm,
          sampleRate, markers, markerCount);
      double ha = havePrev ? (curSrcPos - prevSrcPos) : cast(double)HOP_SIZE;
      if (ha < 1.0)
        ha = 1.0;

      for (size_t n = 0; n < FFT_SIZE; ++n) {
        double sL = 0.0, sR = 0.0;
        readSrcInterp(srcInterleaved, srcFrames, numChannels, isLoop,
            curSrcPos + cast(double)n, sL, sR);
        reL[n] = sL * win[n];
        imL[n] = 0.0;
        reR[n] = sR * win[n];
        imR[n] = 0.0;
      }

      fftRadix2(reL.ptr, imL.ptr, FFT_SIZE, false);
      fftRadix2(reR.ptr, imR.ptr, FFT_SIZE, false);

      for (size_t k = 0; k < HALF_BINS; ++k) {
        double magL = sqrt(reL[k] * reL[k] + imL[k] * imL[k]);
        double phiL = atan2(imL[k], reL[k]);
        double magR = sqrt(reR[k] * reR[k] + imR[k] * imR[k]);
        double phiR = atan2(imR[k], reR[k]);

        if (!havePrev) {
          synthPhaseL[k] = phiL;
          synthPhaseR[k] = phiR;
        } else {
          double expected = TWO_PI * cast(double)k * ha / cast(double)FFT_SIZE;
          double dPhiL = wrapPhase(phiL - prevPhaseL[k] - expected);
          double omegaL = (TWO_PI * cast(double)k / cast(double)FFT_SIZE) + dPhiL / ha;
          synthPhaseL[k] = wrapPhase(synthPhaseL[k] + omegaL * cast(double)HOP_SIZE);

          double dPhiR = wrapPhase(phiR - prevPhaseR[k] - expected);
          double omegaR = (TWO_PI * cast(double)k / cast(double)FFT_SIZE) + dPhiR / ha;
          synthPhaseR[k] = wrapPhase(synthPhaseR[k] + omegaR * cast(double)HOP_SIZE);
        }
        prevPhaseL[k] = phiL;
        prevPhaseR[k] = phiR;

        reL[k] = magL * cos(synthPhaseL[k]);
        imL[k] = magL * sin(synthPhaseL[k]);
        reR[k] = magR * cos(synthPhaseR[k]);
        imR[k] = magR * sin(synthPhaseR[k]);
        if (k > 0 && k < FFT_SIZE / 2) {
          reL[FFT_SIZE - k] = reL[k];
          imL[FFT_SIZE - k] = -imL[k];
          reR[FFT_SIZE - k] = reR[k];
          imR[FFT_SIZE - k] = -imR[k];
        }
      }

      fftRadix2(reL.ptr, imL.ptr, FFT_SIZE, true);
      fftRadix2(reR.ptr, imR.ptr, FFT_SIZE, true);

      for (size_t n = 0; n < FFT_SIZE; ++n) {
        int dst = synthPos + cast(int)n;
        if (dst >= 0 && dst < outFrames) {
          double w = win[n] / colaNorm;
          outL[dst] += reL[n] * w;
          outR[dst] += reR[n] * w;
        }
      }

      prevSrcPos = curSrcPos;
      havePrev = true;
      synthPos += cast(int)HOP_SIZE;
    }
  }

  /// Transient-preserving WSOLA overlap-add core (`BEATS_TRANSIENT`).
  private void renderWsolaCore(const(float)* srcInterleaved, int srcFrames,
      int numChannels, bool isLoop,
      double startBeat, double beatsPerOutSample,
      double sampleRate, double originalBpm, const(WarpMarker)* markers,
      size_t markerCount, double* outL, double* outR, int outFrames) {
    enum int W = 512;
    enum int HS = 256;
    enum int SEARCH = 96;

    for (int i = 0; i < outFrames; ++i) {
      outL[i] = 0.0;
      outR[i] = 0.0;
    }

    double[W] win;
    for (int n = 0; n < W; ++n) {
      win[n] = 0.5 * (1.0 - cos(TWO_PI * cast(double)n / cast(double)W));
    }

    double[W] naturalL;
    int synthPos = -HS;
    double prevChosenSrc = mapBeatToSourceSample(
        startBeat + cast(double)synthPos * beatsPerOutSample,
        originalBpm, sampleRate, markers, markerCount);
    bool havePrev = false;

    while (synthPos < outFrames) {
      double curBeat = startBeat + cast(double)synthPos * beatsPerOutSample;
      double targetSrc = mapBeatToSourceSample(curBeat, originalBpm,
          sampleRate, markers, markerCount);

      double chosenSrc = targetSrc;

      // Transient detection: check peak-to-RMS crest in target grain
      double peak = 0.0;
      double sumSq = 0.0;
      for (int n = 0; n < W; ++n) {
        double sL = 0.0, sR = 0.0;
        readSrcInterp(srcInterleaved, srcFrames, numChannels, isLoop,
            targetSrc + cast(double)n, sL, sR);
        double a = fabs(sL) > fabs(sR) ? fabs(sL) : fabs(sR);
        if (a > peak)
          peak = a;
        sumSq += sL * sL;
      }
      double rms = sqrt(sumSq / cast(double)W);
      bool isTransient = (rms > 1e-5 && (peak / rms) > 2.4);

      if (havePrev && !isTransient) {
        // WSOLA similarity search: align candidate grain with natural continuation of previous grain
        double natBase = prevChosenSrc + cast(double)HS;
        for (int n = 0; n < HS; ++n) {
          double sL = 0.0, sR = 0.0;
          readSrcInterp(srcInterleaved, srcFrames, numChannels, isLoop,
              natBase + cast(double)n, sL, sR);
          naturalL[n] = sL;
        }
        int bestDelta = 0;
        double bestCorr = -1e30;
        for (int delta = -SEARCH; delta <= SEARCH; delta += 2) {
          double corr = 0.0;
          double candBase = targetSrc + cast(double)delta;
          for (int n = 0; n < HS; n += 2) {
            double sL = 0.0, sR = 0.0;
            readSrcInterp(srcInterleaved, srcFrames, numChannels, isLoop,
                candBase + cast(double)n, sL, sR);
            corr += sL * naturalL[n];
          }
          if (corr > bestCorr) {
            bestCorr = corr;
            bestDelta = delta;
          }
        }
        chosenSrc = targetSrc + cast(double)bestDelta;
      }

      for (int n = 0; n < W; ++n) {
        int dst = synthPos + n;
        if (dst >= 0 && dst < outFrames) {
          double sL = 0.0, sR = 0.0;
          readSrcInterp(srcInterleaved, srcFrames, numChannels, isLoop,
              chosenSrc + cast(double)n, sL, sR);
          outL[dst] += sL * win[n];
          outR[dst] += sR * win[n];
        }
      }

      prevChosenSrc = chosenSrc;
      havePrev = true;
      synthPos += HS;
    }
  }

  /// Renders `outFrames` stereo samples from `srcInterleaved` (`srcFrames` frames,
  /// `numChannels` 1 or 2) starting at output beat `startBeat` at `projectBpm`,
  /// using the selected `mode`, `originalBpm`, `pitchSemitones`, and optional `markers`.
  void renderBlock(const(float)* srcInterleaved, int srcFrames, int numChannels,
      bool isLoop, double startBeat,
      double projectBpm, double sampleRate, WarpMode mode, double originalBpm,
      float pitchSemitones, const(WarpMarker)* markers,
      size_t markerCount, double* outL, double* outR, int outFrames) {
    if (srcInterleaved is null || srcFrames <= 0 || outL is null || outR is null || outFrames <= 0)
      return;

    const double safeProjBpm = (projectBpm > 1.0) ? projectBpm : 120.0;
    const double safeOrigBpm = (originalBpm > 1.0) ? originalBpm : safeProjBpm;
    const double beatsPerOutSample = safeProjBpm / (60.0 * sampleRate);
    const double pitchRatio = (fabs(pitchSemitones) > 1e-4f) ? pow(2.0,
        cast(double)pitchSemitones / 12.0) : 1.0;

    if (mode == WarpMode.OFF) {
      double startSec = startBeat * 60.0 / safeProjBpm;
      int baseSample = cast(int)floor(startSec * sampleRate + 0.5);
      for (int i = 0; i < outFrames; ++i) {
        readSrcFrame(srcInterleaved, srcFrames, numChannels, isLoop,
            baseSample + i, outL[i], outR[i]);
      }
      return;
    }

    if (mode == WarpMode.RESAMPLE) {
      for (int i = 0; i < outFrames; ++i) {
        double b = startBeat + cast(double)i * beatsPerOutSample * pitchRatio;
        double srcPos = mapBeatToSourceSample(b, safeOrigBpm, sampleRate, markers,
            markerCount);
        readSrcInterp(srcInterleaved, srcFrames, numChannels, isLoop, srcPos, outL[i],
            outR[i]);
      }
      return;
    }

    // For BEATS_TRANSIENT and TONAL_STRETCH:
    if (fabs(pitchRatio - 1.0) < 1e-4) {
      if (mode == WarpMode.BEATS_TRANSIENT) {
        renderWsolaCore(srcInterleaved, srcFrames, numChannels, isLoop,
            startBeat, beatsPerOutSample,
            sampleRate, safeOrigBpm, markers, markerCount, outL, outR, outFrames);
      } else {
        renderPhaseVocoderCore(srcInterleaved, srcFrames, numChannels, isLoop,
            startBeat, beatsPerOutSample,
            sampleRate, safeOrigBpm, markers, markerCount, outL, outR, outFrames);
      }
      return;
    }

    // Independent pitch shift: stretch to `stretchedFrames = outFrames * pitchRatio`,
    // then resample back to `outFrames` at step `pitchRatio`.
    int stretchedFrames = cast(int)floor(cast(double)outFrames * pitchRatio) + 4;
    if (stretchedFrames < 8)
      stretchedFrames = 8;
    double* tmpL = cast(double*)malloc(cast(size_t)stretchedFrames * double
        .sizeof);
    double* tmpR = cast(double*)malloc(cast(size_t)stretchedFrames * double
        .sizeof);
    if (tmpL is null || tmpR is null) {
      if (tmpL !is null)
        free(tmpL);
      if (tmpR !is null)
        free(tmpR);
      return;
    }

    const double stretchedBeatsPerSample = beatsPerOutSample / pitchRatio;
    if (mode == WarpMode.BEATS_TRANSIENT) {
      renderWsolaCore(srcInterleaved, srcFrames, numChannels, isLoop,
          startBeat, stretchedBeatsPerSample, sampleRate,
          safeOrigBpm, markers, markerCount, tmpL, tmpR, stretchedFrames);
    } else {
      renderPhaseVocoderCore(srcInterleaved, srcFrames, numChannels, isLoop,
          startBeat, stretchedBeatsPerSample, sampleRate,
          safeOrigBpm, markers, markerCount, tmpL, tmpR, stretchedFrames);
    }

    for (int i = 0; i < outFrames; ++i) {
      double pos = cast(double)i * pitchRatio;
      int idx0 = cast(int)floor(pos);
      double frac = pos - cast(double)idx0;
      if (idx0 < 0)
        idx0 = 0;
      int idx1 = idx0 + 1;
      if (idx0 >= stretchedFrames)
        idx0 = stretchedFrames - 1;
      if (idx1 >= stretchedFrames)
        idx1 = stretchedFrames - 1;
      outL[i] = tmpL[idx0] + (tmpL[idx1] - tmpL[idx0]) * frac;
      outR[i] = tmpR[idx0] + (tmpR[idx1] - tmpR[idx0]) * frac;
    }

    free(tmpL);
    free(tmpR);
  }
}

extern (C) @nogc nothrow {
  TimeStretcher* d_time_stretcher_create() {
    return cast(TimeStretcher*)calloc(1, TimeStretcher.sizeof);
  }

  void d_time_stretcher_destroy(TimeStretcher* ts) {
    if (ts !is null)
      free(ts);
  }

  void d_time_stretcher_reset(TimeStretcher* ts) {
    if (ts !is null)
      ts.reset();
  }

  double d_map_beat_to_source_sample(double beat, double originalBpm,
      double sampleRate, const(WarpMarker)* markers, size_t markerCount) {
    return mapBeatToSourceSample(beat, originalBpm, sampleRate, markers, markerCount);
  }

  void d_render_warped_audio_clip_block(TimeStretcher* ts,
      const(float)* srcInterleaved, int srcFrames,
      int numChannels,
      bool isLoop, double startBeat, double projectBpm, double sampleRate,
      int warpMode, double originalBpm,
      float pitchSemitones,
      const(WarpMarker)* markers, size_t markerCount, double* outL, double* outR, int outFrames) {
    if (srcInterleaved is null || srcFrames <= 0 || outL is null || outR is null || outFrames <= 0)
      return;
    TimeStretcher localTs;
    TimeStretcher* active = ts !is null ? ts : &localTs;
    active.renderBlock(srcInterleaved, srcFrames, numChannels, isLoop,
        startBeat, projectBpm, sampleRate,
        cast(WarpMode)warpMode,
        originalBpm, pitchSemitones, markers, markerCount, outL, outR, outFrames);
  }
}

version (unittest) {
  @nogc nothrow unittest {
    // 1. Verify OFF, RESAMPLE, BEATS_TRANSIENT, TONAL_STRETCH produce valid audio.
    enum int N = 4096;
    float[N * 2] src;
    for (int i = 0; i < N; ++i) {
      float v = cast(float)sin(TWO_PI * 440.0 * i / 44100.0);
      src[i * 2] = v;
      src[i * 2 + 1] = v;
    }
    double[1024] outL;
    double[1024] outR;
    TimeStretcher ts;

    foreach (mode; [
      WarpMode.OFF, WarpMode.RESAMPLE, WarpMode.BEATS_TRANSIENT,
      WarpMode.TONAL_STRETCH
    ]) {
      ts.reset();
      ts.renderBlock(src.ptr, N, 2, true, 0.0, 140.0, 44100.0, mode, 120.0,
          0.0f, null, 0, outL.ptr, outR.ptr, 1024);
      double energy = 0.0;
      for (int i = 0; i < 1024; ++i)
        energy += outL[i] * outL[i];
      assert(energy > 50.0);
    }

    // 2. Verify piecewise WarpMarker mapping
    WarpMarker[2] mk = [WarpMarker(0.0, 0.0), WarpMarker(24000.0, 1.0)];
    assert(fabs(mapBeatToSourceSample(0.5, 120.0, 44100.0, mk.ptr, 2) - 12000.0) < 1e-6);
  }
}
