module engine.core.audio_analysis;

import core.stdc.math : cos, exp, fabs, floor, log, log2, pow, round, sin, sqrt;
import core.stdc.stdlib : calloc, free, malloc;

private enum double PI = 3.14159265358979323846;

/// Detected audio transient / onset event.
struct OnsetEvent {
  size_t sample_pos = 0;
  double time_sec = 0.0;
  double strength = 0.0;
}

/// Result of automatic BPM and beat-phase estimation.
struct TempoDetectResult {
  double bpm = 120.0;
  double confidence = 0.0;
  double first_beat_sec = 0.0;
}

/// Binary-compatible with engine.core.time_stretch.WarpMarker and C++ WarpMarkerPod.
struct AnalysisWarpMarker {
  double sample_pos = 0.0;
  double beat_pos = 0.0;
}

/// Extracted MIDI note from Drum-to-MIDI or Monophonic Melody-to-MIDI analysis.
struct ExtractedMidiNote {
  double start_sec = 0.0;
  double duration_sec = 0.1;
  int pitch = 60;
  int velocity = 100;
}

/// Internal helper: compute multi-band log-energy onset strength function (OSF).
/// Caller owns the returned `malloc` buffer and must `free()` it.
private double* computeOnsetStrengthFunction(const(float)* srcInterleaved,
    size_t srcFrames,
    int numChannels, double sampleRate, int hopSize, out size_t outNumFrames) @nogc nothrow {
  outNumFrames = 0;
  if (srcInterleaved is null || srcFrames == 0 || numChannels <= 0 ||
      sampleRate <= 100.0 || hopSize <= 0) {
    return null;
  }

  size_t numFrames = srcFrames / cast(size_t)hopSize;
  if (numFrames < 2) {
    return null;
  }

  double* osf = cast(double*)calloc(numFrames, double.sizeof);
  if (osf is null) {
    return null;
  }

  // Two 1-pole lowpass filters create a 3-band crossover:
  //   low  : <= 200 Hz
  //   mid  : 200 Hz .. 2500 Hz
  //   high : > 2500 Hz
  double aLow = exp(-2.0 * PI * 200.0 / sampleRate);
  double aMid = exp(-2.0 * PI * 2500.0 / sampleRate);
  double lpLow = 0.0;
  double lpMid = 0.0;

  double prevELow = 0.0;
  double prevEMid = 0.0;
  double prevEHigh = 0.0;
  const double invHop = 1.0 / cast(double)hopSize;
  const double invCh = 1.0 / cast(double)numChannels;

  for (size_t f = 0; f < numFrames; ++f) {
    double sumLow = 0.0;
    double sumMid = 0.0;
    double sumHigh = 0.0;
    size_t base = f * cast(size_t)hopSize;

    for (size_t s = 0; s < cast(size_t)hopSize; ++s) {
      size_t idx = (base + s) * cast(size_t)numChannels;
      double mono = 0.0;
      for (int c = 0; c < numChannels; ++c) {
        double v = cast(double)srcInterleaved[idx + cast(size_t)c];
        // Guard against NaN/Inf in corrupted inputs.
        if (v == v && fabs(v) < 1e6) {
          mono += v;
        }
      }
      mono *= invCh;

      lpLow = (1.0 - aLow) * mono + aLow * lpLow;
      lpMid = (1.0 - aMid) * mono + aMid * lpMid;

      double bandLow = lpLow;
      double bandMid = lpMid - lpLow;
      double bandHigh = mono - lpMid;

      sumLow += bandLow * bandLow;
      sumMid += bandMid * bandMid;
      sumHigh += bandHigh * bandHigh;
    }

    double rmsLow = sqrt(sumLow * invHop);
    double rmsMid = sqrt(sumMid * invHop);
    double rmsHigh = sqrt(sumHigh * invHop);

    // Log compression provides loudness invariance across quiet and loud clips.
    double eLow = log(1.0 + 100.0 * rmsLow);
    double eMid = log(1.0 + 100.0 * rmsMid);
    double eHigh = log(1.0 + 100.0 * rmsHigh);

    if (f > 0) {
      double dLow = eLow - prevELow;
      double dMid = eMid - prevEMid;
      double dHigh = eHigh - prevEHigh;
      double flux = 0.0;
      if (dLow > 0.0)
        flux += 1.3 * dLow;
      if (dMid > 0.0)
        flux += 1.0 * dMid;
      if (dHigh > 0.0)
        flux += 0.7 * dHigh;
      osf[f] = flux;
    }

    prevELow = eLow;
    prevEMid = eMid;
    prevEHigh = eHigh;
  }

  outNumFrames = numFrames;
  return osf;
}

/// Detect audio transients / onsets using multi-band log-energy flux and
/// adaptive local-mean thresholding with minimum IOI debouncing.
///
/// Writes up to `maxOut` events into `outEvents` and returns the number written.
/// `sensitivity` is in `[0.0 .. 1.0]` (default 0.5; higher detects softer hits).
size_t detectOnsets(const(float)* srcInterleaved, size_t srcFrames,
    int numChannels, double sampleRate,
    double sensitivity, double minIoiSec, OnsetEvent* outEvents, size_t maxOut) @nogc nothrow {
  if (outEvents is null || maxOut == 0) {
    return 0;
  }
  enum int HOP = 256;
  size_t numFrames = 0;
  double* osf = computeOnsetStrengthFunction(srcInterleaved, srcFrames,
      numChannels, sampleRate, HOP, numFrames);
  if (osf is null || numFrames < 4) {
    if (osf !is null)
      free(osf);
    return 0;
  }

  double sens = sensitivity;
  if (sens < 0.0)
    sens = 0.0;
  if (sens > 1.0)
    sens = 1.0;

  double globalSum = 0.0;
  double maxVal = 0.0;
  for (size_t i = 0; i < numFrames; ++i) {
    globalSum += osf[i];
    if (osf[i] > maxVal)
      maxVal = osf[i];
  }
  if (maxVal < 1e-4) {
    free(osf);
    return 0;
  }

  double globalMean = globalSum / cast(double)numFrames;
  // Multiplier scales inversely with sensitivity: sens=0 -> 2.8x, sens=0.5 -> 1.8x, sens=1 -> 1.1x.
  double threshMult = 2.8 - 1.7 * sens;
  double noiseFloor = 0.04 + 0.12 * (1.0 - sens);
  double relFloor = maxVal * (0.04 + 0.12 * (1.0 - sens));
  if (relFloor > noiseFloor) {
    noiseFloor = relFloor;
  }
  if (globalMean * 0.5 > noiseFloor) {
    noiseFloor = globalMean * 0.5;
  }

  int minIoiFrames = cast(int)round((minIoiSec > 0.01 ? minIoiSec : 0.05) *
      sampleRate / cast(double)HOP);
  if (minIoiFrames < 1)
    minIoiFrames = 1;

  enum int WIN_HALF = 6;
  size_t written = 0;
  long lastPeak = -minIoiFrames - 1;

  for (size_t i = 1; i + 1 < numFrames; ++i) {
    double cur = osf[i];
    if (cur < osf[i - 1] || cur < osf[i + 1]) {
      continue;
    }

    size_t lo = (i > cast(size_t)WIN_HALF) ? (i - cast(size_t)WIN_HALF) : 0;
    size_t hi = (i + cast(size_t)WIN_HALF < numFrames) ? (i + cast(size_t)WIN_HALF) : (
        numFrames - 1);
    double localSum = 0.0;
    for (size_t j = lo; j <= hi; ++j) {
      localSum += osf[j];
    }
    double localMean = localSum / cast(double)(hi - lo + 1);
    double threshold = localMean * threshMult + noiseFloor;

    if (cur > threshold && (cast(long)i - lastPeak) >= minIoiFrames) {
      // Parabolic peak interpolation for sub-hop timing precision.
      double denom = osf[i - 1] - 2.0 * cur + osf[i + 1];
      double delta = 0.0;
      if (fabs(denom) > 1e-12) {
        delta = 0.5 * (osf[i - 1] - osf[i + 1]) / denom;
        if (delta < -0.5)
          delta = -0.5;
        if (delta > 0.5)
          delta = 0.5;
      }
      double framePos = cast(double)i + delta;
      if (framePos < 0.0)
        framePos = 0.0;
      double samplePosF = framePos * cast(double)HOP;
      size_t samplePos = cast(size_t)round(samplePosF);
      if (samplePos >= srcFrames)
        samplePos = srcFrames - 1;

      outEvents[written].sample_pos = samplePos;
      outEvents[written].time_sec = cast(double)samplePos / sampleRate;
      outEvents[written].strength = cur / maxVal;
      written++;
      lastPeak = cast(long)i;
      if (written >= maxOut)
        break;
    }
  }

  free(osf);
  return written;
}

/// Estimate clip tempo (BPM), confidence `[0..1]`, and first-beat phase offset (sec)
/// using weighted autocorrelation of the multi-band onset strength function.
TempoDetectResult detectTempoBpm(const(float)* srcInterleaved, size_t srcFrames,
    int numChannels, double sampleRate, double minBpm = 60.0, double maxBpm = 185.0) @nogc nothrow {
  TempoDetectResult res;
  res.bpm = 120.0;
  res.confidence = 0.0;
  res.first_beat_sec = 0.0;

  if (srcInterleaved is null || srcFrames == 0 || numChannels <= 0 || sampleRate <= 100.0) {
    return res;
  }

  if (minBpm < 30.0)
    minBpm = 30.0;
  if (maxBpm <= minBpm + 5.0)
    maxBpm = minBpm + 60.0;

  // Require at least ~0.8 seconds of audio to estimate periodicity reliably.
  if (cast(double)srcFrames / sampleRate < 0.8) {
    return res;
  }

  enum int HOP = 256;
  size_t numFrames = 0;
  double* osf = computeOnsetStrengthFunction(srcInterleaved, srcFrames,
      numChannels, sampleRate, HOP, numFrames);
  if (osf is null || numFrames < 16) {
    if (osf !is null)
      free(osf);
    return res;
  }

  // Compute zero-mean energy check.
  double mean = 0.0;
  double maxVal = 0.0;
  for (size_t i = 0; i < numFrames; ++i) {
    mean += osf[i];
    if (osf[i] > maxVal)
      maxVal = osf[i];
  }
  if (maxVal < 1e-4) {
    free(osf);
    return res;
  }
  mean /= cast(double)numFrames;

  // Center OSF around 0 for cleaner autocorrelation peaks.
  double* centered = cast(double*)calloc(numFrames, double.sizeof);
  if (centered is null) {
    free(osf);
    return res;
  }
  double zeroLag = 0.0;
  for (size_t i = 0; i < numFrames; ++i) {
    double v = osf[i] - mean;
    centered[i] = v;
    zeroLag += v * v;
  }
  if (zeroLag < 1e-9) {
    free(centered);
    free(osf);
    return res;
  }

  const double framesPerSec = sampleRate / cast(double)HOP;
  size_t minLag = cast(size_t)floor(60.0 * framesPerSec / maxBpm);
  size_t maxLag = cast(size_t)floor(60.0 * framesPerSec / minBpm) + 1;
  if (minLag < 2)
    minLag = 2;
  if (maxLag >= numFrames)
    maxLag = numFrames - 1;
  if (maxLag <= minLag + 2) {
    free(centered);
    free(osf);
    return res;
  }

  // Evaluate autocorrelation up to 2*maxLag (bounded by numFrames - 1) for harmonic scoring.
  size_t acfLen = maxLag * 2 + 2;
  if (acfLen >= numFrames)
    acfLen = numFrames;
  double* acf = cast(double*)calloc(acfLen, double.sizeof);
  if (acf is null) {
    free(centered);
    free(osf);
    return res;
  }

  for (size_t lag = 1; lag < acfLen; ++lag) {
    double sum = 0.0;
    size_t count = numFrames - lag;
    for (size_t i = 0; i < count; ++i) {
      sum += centered[i] * centered[i + lag];
    }
    // Unbiased normalization by overlap length so longer lags are not penalized.
    acf[lag] = sum / (cast(double)count * (zeroLag / cast(double)numFrames));
  }

  // Score candidate lags with harmonic reinforcement + gentle musical tempo prior (120 BPM).
  double bestScore = -1e30;
  size_t bestLag = minLag;
  double* scores = cast(double*)calloc(maxLag + 2, double.sizeof);
  if (scores is null) {
    free(acf);
    free(centered);
    free(osf);
    return res;
  }

  for (size_t lag = minLag; lag <= maxLag; ++lag) {
    double candBpm = 60.0 * framesPerSec / cast(double)lag;
    double octDist = log2(candBpm / 120.0);
    // Gentle Gaussian prior centered at 120 BPM (sigma = 0.65 octaves).
    double prior = exp(-0.5 * (octDist / 0.65) * (octDist / 0.65));

    double baseAcf = acf[lag];
    double harm2 = (lag * 2 < acfLen) ? acf[lag * 2] : 0.0;
    double harm3 = (lag * 3 < acfLen) ? acf[lag * 3] : 0.0;
    double sub2 = 0.0;
    if (lag / 2 >= 2) {
      size_t half = lag / 2;
      sub2 = acf[half];
      if (half > 1 && acf[half - 1] > sub2)
        sub2 = acf[half - 1];
      if (half + 1 < acfLen && acf[half + 1] > sub2)
        sub2 = acf[half + 1];
    }

    // Emphasize fundamental beat period and its integer multiples (2x, 3x bar period),
    // while penalizing half-time multiples where lag/2 already has strong autocorrelation.
    double comb = baseAcf + 0.45 * (harm2 > 0.0 ? harm2 : 0.0) + 0.20 * (harm3 > 0.0 ?
  harm3 : 0.0) - 0.45 * (sub2 > 0.0 ? sub2 : 0.0);

    double score = comb * (0.75 + 0.25 * prior);
    scores[lag] = score;
    if (score > bestScore) {
      bestScore = score;
      bestLag = lag;
    }
  }

  // Half-time disambiguation: if `bestLag / 2` is within `[minLag, maxLag]` and
  // exhibits strong autocorrelation (>= 70% of `bestLag`), `bestLag` is a 2-beat
  // multiple of the true beat period.
  if (bestLag / 2 >= minLag) {
    size_t halfCenter = bestLag / 2;
    size_t halfBest = halfCenter;
    if (halfCenter > minLag && acf[halfCenter - 1] > acf[halfBest])
      halfBest = halfCenter - 1;
    if (halfCenter + 1 <= maxLag && acf[halfCenter + 1] > acf[halfBest])
      halfBest = halfCenter + 1;
    if (acf[halfBest] >= 0.70 * acf[bestLag] && acf[halfBest] > 0.25) {
      bestLag = halfBest;
    }
  }

  // Parabolic peak interpolation around bestLag on raw ACF for accurate fractional BPM.
  double refinedLag = cast(double)bestLag;
  if (bestLag > minLag && bestLag < maxLag) {
    double y0 = acf[bestLag - 1];
    double y1 = acf[bestLag];
    double y2 = acf[bestLag + 1];
    double denom = y0 - 2.0 * y1 + y2;
    if (fabs(denom) > 1e-12) {
      double delta = 0.5 * (y0 - y2) / denom;
      if (delta >= -0.5 && delta <= 0.5) {
        refinedLag = cast(double)bestLag + delta;
      }
    }
  }

  double estBpm = 60.0 * framesPerSec / refinedLag;
  double rawConf = acf[bestLag];
  if (rawConf < 0.0)
    rawConf = 0.0;
  if (rawConf > 1.0)
    rawConf = 1.0;

  // Estimate first-beat phase by folding OSF modulo periodFrames.
  size_t periodBins = cast(size_t)round(refinedLag);
  if (periodBins < 1)
    periodBins = 1;
  double* phaseHist = cast(double*)calloc(periodBins, double.sizeof);
  double firstBeatSec = 0.0;
  if (phaseHist !is null) {
    for (size_t i = 0; i < numFrames; ++i) {
      double phase = cast(double)i - floor(cast(double)i / refinedLag) * refinedLag;
      size_t bin = cast(size_t)round(phase) % periodBins;
      phaseHist[bin] += osf[i];
    }
    size_t bestBin = 0;
    double bestPhaseVal = -1.0;
    for (size_t b = 0; b < periodBins; ++b) {
      if (phaseHist[b] > bestPhaseVal) {
        bestPhaseVal = phaseHist[b];
        bestBin = b;
      }
    }
    firstBeatSec = cast(double)bestBin * cast(double)HOP / sampleRate;
    free(phaseHist);
  }

  free(scores);
  free(acf);
  free(centered);
  free(osf);

  res.bpm = estBpm;
  res.confidence = rawConf;
  res.first_beat_sec = firstBeatSec;
  return res;
}

/// Build auto-warp markers spanning the clip from detected BPM and beat phase.
/// If `snapToOnsets` is true, each beat anchor snaps to the nearest detected onset
/// within `±35 ms` while maintaining strictly increasing `sample_pos` and `beat_pos`.
size_t buildAutoWarpMarkers(const(float)* srcInterleaved, size_t srcFrames,
    int numChannels, double sampleRate, double detectedBpm,
    double firstBeatSec,
    double beatsPerMarker, bool snapToOnsets, AnalysisWarpMarker* outMarkers, size_t maxOut) @nogc nothrow {
  if (outMarkers is null || maxOut == 0 || srcFrames == 0 || sampleRate <= 100.0) {
    return 0;
  }

  double bpm = (detectedBpm >= 20.0 && detectedBpm <= 300.0) ? detectedBpm : 120.0;
  double stepBeats = (beatsPerMarker >= 0.25) ? beatsPerMarker : 4.0;
  double samplesPerBeat = (60.0 / bpm) * sampleRate;
  double firstSample = firstBeatSec * sampleRate;
  if (firstSample < 0.0)
    firstSample = 0.0;
  if (firstSample >= cast(double)srcFrames)
    firstSample = 0.0;

  OnsetEvent* onsets = null;
  size_t onsetCount = 0;
  if (snapToOnsets && srcInterleaved !is null && numChannels > 0) {
    enum size_t MAX_ONSETS = 1024;
    onsets = cast(OnsetEvent*)calloc(MAX_ONSETS, OnsetEvent.sizeof);
    if (onsets !is null) {
      onsetCount = detectOnsets(srcInterleaved, srcFrames, numChannels,
          sampleRate, 0.5, 0.05, onsets, MAX_ONSETS);
    }
  }

  const double snapWindowSamples = 0.035 * sampleRate;
  size_t written = 0;
  double lastSamplePos = -1.0;

  for (size_t k = 0; written < maxOut; ++k) {
    double beat = cast(double)k * stepBeats;
    double nominalSample = firstSample + beat * samplesPerBeat;
    if (nominalSample >= cast(double)srcFrames) {
      break;
    }

    double chosenSample = nominalSample;
    if (onsets !is null && onsetCount > 0) {
      double bestDist = snapWindowSamples + 1.0;
      double bestStrength = -1.0;
      for (size_t j = 0; j < onsetCount; ++j) {
        double dist = fabs(cast(double)onsets[j].sample_pos - nominalSample);
        if (dist <= snapWindowSamples) {
          // Prefer closer onset, breaking ties by onset strength.
          if (dist < bestDist - 1e-6 || (fabs(dist - bestDist) <= 1e-6 &&
              onsets[j].strength > bestStrength)) {
            bestDist = dist;
            bestStrength = onsets[j].strength;
            chosenSample = cast(double)onsets[j].sample_pos;
          }
        }
      }
    }

    // Ensure strictly increasing sample_pos.
    if (chosenSample <= lastSamplePos + 1.0) {
      chosenSample = nominalSample;
      if (chosenSample <= lastSamplePos + 1.0) {
        break;
      }
    }

    outMarkers[written].sample_pos = chosenSample;
    outMarkers[written].beat_pos = beat;
    lastSamplePos = chosenSample;
    written++;
  }

  if (onsets !is null) {
    free(onsets);
  }
  return written;
}

/// Drum-to-MIDI extraction: detects percussive onsets and classifies each hit into
/// GM Kick (36), Snare (38), or Hi-Hat (42) using 3-band spectral energy ratios.
size_t extractDrumsToMidi(const(float)* srcInterleaved, size_t srcFrames,
    int numChannels,
    double sampleRate, double sensitivity, ExtractedMidiNote* outNotes, size_t maxOut) @nogc nothrow {
  if (srcInterleaved is null || srcFrames == 0 || numChannels <= 0 ||
      sampleRate <= 100.0 || outNotes is null || maxOut == 0) {
    return 0;
  }

  size_t cap = maxOut < 1024 ? maxOut : 1024;
  OnsetEvent* onsets = cast(OnsetEvent*)calloc(cap, OnsetEvent.sizeof);
  if (onsets is null)
    return 0;
  scope (exit)
    free(onsets);

  size_t nOnsets = detectOnsets(srcInterleaved, srcFrames, numChannels,
      sampleRate, sensitivity, 0.05, onsets, cap);
  if (nOnsets == 0)
    return 0;

  const double aLow = exp(-2.0 * PI * 200.0 / sampleRate);
  const double aMid = exp(-2.0 * PI * 2500.0 / sampleRate);
  const size_t winLen = cast(size_t)round(0.025 * sampleRate); // 25 ms analysis window
  const double invCh = 1.0 / cast(double)numChannels;

  size_t written = 0;
  for (size_t i = 0; i < nOnsets && written < maxOut; ++i) {
    size_t startF = onsets[i].sample_pos;
    size_t endF = startF + winLen;
    if (endF > srcFrames)
      endF = srcFrames;

    double lpLow = 0.0;
    double lpMid = 0.0;
    double eLow = 0.0, eMid = 0.0, eHigh = 0.0;
    for (size_t f = startF; f < endF; ++f) {
      double mono = 0.0;
      for (int c = 0; c < numChannels; ++c) {
        mono += cast(double)srcInterleaved[f * cast(size_t)numChannels + cast(size_t)c];
      }
      mono *= invCh;
      lpLow = (1.0 - aLow) * mono + aLow * lpLow;
      lpMid = (1.0 - aMid) * mono + aMid * lpMid;
      double bLow = lpLow;
      double bMid = lpMid - lpLow;
      double bHigh = mono - lpMid;
      eLow += bLow * bLow;
      eMid += bMid * bMid;
      eHigh += bHigh * bHigh;
    }

    double total = eLow + eMid + eHigh + 1e-12;
    double rLow = eLow / total;
    double rHigh = eHigh / total;

    int pitch = 38; // GM Snare default
    if (rLow > 0.50) {
      pitch = 36; // GM Kick
    } else if (rHigh > 0.45) {
      pitch = 42; // GM Closed Hi-Hat
    }

    double dur = 0.12;
    if (i + 1 < nOnsets) {
      double gap = onsets[i + 1].time_sec - onsets[i].time_sec;
      if (gap > 0.02 && gap * 0.9 < dur)
        dur = gap * 0.9;
    }
    int vel = cast(int)round(40.0 + 87.0 * onsets[i].strength);
    if (vel < 30)
      vel = 30;
    if (vel > 127)
      vel = 127;

    outNotes[written].start_sec = onsets[i].time_sec;
    outNotes[written].duration_sec = dur;
    outNotes[written].pitch = pitch;
    outNotes[written].velocity = vel;
    written++;
  }
  return written;
}

/// YIN fundamental frequency estimator on a mono frame `buf[0 .. winSize]`.
/// Returns estimated Hz (0.0 if unvoiced / silent).
double estimatePitchYin(const(double)* buf, size_t winSize, double sampleRate,
    double minHz = 65.0, double maxHz = 1200.0, double threshold = 0.15) @nogc nothrow {
  if (buf is null || winSize < 64 || sampleRate <= 100.0)
    return 0.0;

  // Energy gate to skip silence.
  double rmsSq = 0.0;
  for (size_t i = 0; i < winSize; ++i)
    rmsSq += buf[i] * buf[i];
  if (sqrt(rmsSq / cast(double)winSize) < 0.01)
    return 0.0;

  size_t halfW = winSize / 2;
  size_t tauMin = cast(size_t)floor(sampleRate / maxHz);
  size_t tauMax = cast(size_t)floor(sampleRate / minHz);
  if (tauMin < 2)
    tauMin = 2;
  if (tauMax >= halfW)
    tauMax = halfW - 1;
  if (tauMax <= tauMin + 2)
    return 0.0;

  double* d = cast(double*)calloc(tauMax + 2, double.sizeof);
  if (d is null)
    return 0.0;
  scope (exit)
    free(d);

  // Difference function + CMNDF
  double runningSum = 0.0;
  d[0] = 1.0;
  for (size_t tau = 1; tau <= tauMax; ++tau) {
    double sum = 0.0;
    for (size_t j = 0; j < halfW; ++j) {
      double diff = buf[j] - buf[j + tau];
      sum += diff * diff;
    }
    runningSum += sum;
    d[tau] = (runningSum > 1e-12) ? (sum * cast(double)tau / runningSum) : 1.0;
  }

  // First local minimum below `threshold`
  size_t bestTau = 0;
  for (size_t tau = tauMin; tau <= tauMax; ++tau) {
    if (d[tau] < threshold) {
      while (tau + 1 <= tauMax && d[tau + 1] < d[tau]) {
        tau++;
      }
      bestTau = tau;
      break;
    }
  }
  if (bestTau == 0)
    return 0.0;

  // Parabolic interpolation around bestTau
  double betterTau = cast(double)bestTau;
  if (bestTau > 1 && bestTau < tauMax) {
    double s0 = d[bestTau - 1];
    double s1 = d[bestTau];
    double s2 = d[bestTau + 1];
    double denom = 2.0 * (s0 - 2.0 * s1 + s2);
    if (fabs(denom) > 1e-12) {
      double delta = (s0 - s2) / denom;
      if (delta >= -0.5 && delta <= 0.5)
        betterTau = cast(double)bestTau + delta;
    }
  }
  return sampleRate / betterTau;
}

/// Monophonic Melody-to-MIDI extraction using YIN pitch tracking with note-duration
/// merging and short-glitch filtering (`minNoteSec`).
size_t extractMelodyToMidi(const(float)* srcInterleaved, size_t srcFrames,
    int numChannels,
    double sampleRate, double minNoteSec, ExtractedMidiNote* outNotes, size_t maxOut) @nogc nothrow {
  if (srcInterleaved is null || srcFrames < 2048 || numChannels <= 0 ||
      sampleRate <= 100.0 || outNotes is null || maxOut == 0) {
    return 0;
  }

  enum size_t WIN = 2048;
  enum size_t HOP = 512;
  double[WIN] frame;
  const double invCh = 1.0 / cast(double)numChannels;
  const double hopSec = cast(double)HOP / sampleRate;
  const double minDur = minNoteSec > 0.02 ? minNoteSec : 0.05;

  size_t written = 0;
  int activePitch = -1;
  double activeStart = 0.0;
  double activePeak = 0.0;

  void flushNote(double endSec) @nogc nothrow {
    if (activePitch >= 0 && written < maxOut) {
      double dur = endSec - activeStart;
      if (dur >= minDur) {
        int vel = cast(int)round(50.0 + 77.0 * (activePeak > 1.0 ? 1.0 : activePeak));
        if (vel < 35)
          vel = 35;
        if (vel > 127)
          vel = 127;
        outNotes[written].start_sec = activeStart;
        outNotes[written].duration_sec = dur;
        outNotes[written].pitch = activePitch;
        outNotes[written].velocity = vel;
        written++;
      }
    }
    activePitch = -1;
    activePeak = 0.0;
  }

  for (size_t pos = 0; pos + WIN <= srcFrames; pos += HOP) {
    double peak = 0.0;
    for (size_t i = 0; i < WIN; ++i) {
      double mono = 0.0;
      for (int c = 0; c < numChannels; ++c) {
        mono += cast(double)srcInterleaved[(pos + i) * cast(size_t)numChannels + cast(
              size_t)c];
      }
      mono *= invCh;
      frame[i] = mono;
      if (fabs(mono) > peak)
        peak = fabs(mono);
    }

    double f0 = estimatePitchYin(frame.ptr, WIN, sampleRate);
    int midiNote = -1;
    if (f0 > 40.0 && f0 < 2000.0) {
      midiNote = cast(int)round(69.0 + 12.0 * log2(f0 / 440.0));
      if (midiNote < 24 || midiNote > 108)
        midiNote = -1;
    }

    double curSec = cast(double)pos / sampleRate;
    if (midiNote != activePitch) {
      flushNote(curSec);
      if (midiNote >= 0) {
        activePitch = midiNote;
        activeStart = curSec;
        activePeak = peak;
      }
    } else if (activePitch >= 0 && peak > activePeak) {
      activePeak = peak;
    }
  }
  flushNote(cast(double)srcFrames / sampleRate);
  return written;
}

/// Compact in-place radix-2 FFT for `@nogc` spectrogram summary computation.
private void analysisFftRadix2(double* re, double* im, size_t n) @nogc nothrow {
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
    double ang = -2.0 * PI / cast(double)len;
    double wlenRe = cos(ang);
    double wlenIm = sin(ang);
    for (size_t i = 0; i < n; i += len) {
      double wRe = 1.0;
      double wIm = 0.0;
      size_t half = len >> 1;
      for (size_t k = 0; k < half; ++k) {
        double uRe = re[i + k];
        double uIm = im[i + k];
        double vRe = re[i + k + half] * wRe - im[i + k + half] * wIm;
        double vIm = re[i + k + half] * wIm + im[i + k + half] * wRe;
        re[i + k] = uRe + vRe;
        im[i + k] = uIm + vIm;
        re[i + k + half] = uRe - vRe;
        im[i + k + half] = uIm - vIm;
        double nxtRe = wRe * wlenRe - wIm * wlenIm;
        wIm = wRe * wlenIm + wIm * wlenRe;
        wRe = nxtRe;
      }
    }
  }
}

/// Computes a compact log-frequency STFT spectrogram summary (`numCols * numBins`
/// row-major by column: `outGrid[col * numBins + bin]`, normalized `[0.0 .. 1.0]`,
/// bin 0 = lowest frequency ~60 Hz, bin `numBins - 1` = highest ~14 kHz).
void computeSpectrogramSummary(const(float)* srcInterleaved, size_t srcFrames,
    int numChannels, double sampleRate, float* outGrid, int numCols, int numBins) @nogc nothrow {
  if (outGrid is null || numCols <= 0 || numBins <= 0)
    return;
  const size_t totalOut = cast(size_t)numCols * cast(size_t)numBins;
  for (size_t i = 0; i < totalOut; ++i)
    outGrid[i] = 0.0f;

  if (srcInterleaved is null || srcFrames == 0 || numChannels <= 0 || sampleRate <= 100.0) {
    return;
  }

  enum size_t FFT_N = 512;
  enum size_t HALF_N = FFT_N / 2;
  double[FFT_N] win;
  for (size_t n = 0; n < FFT_N; ++n) {
    win[n] = 0.5 * (1.0 - cos(2.0 * PI * cast(double)n / cast(double)FFT_N));
  }

  const double fMin = 60.0;
  double fMax = sampleRate * 0.45;
  if (fMax > 14000.0)
    fMax = 14000.0;
  if (fMax <= fMin * 2.0)
    fMax = fMin * 4.0;
  const double logRatio = log(fMax / fMin);
  const double invCh = 1.0 / cast(double)numChannels;

  double[FFT_N] re;
  double[FFT_N] im;

  for (int col = 0; col < numCols; ++col) {
    size_t center = (numCols > 1) ? cast(size_t)((cast(double)col / cast(double)(
        numCols - 1)) * cast(double)(srcFrames > 1 ? srcFrames - 1 : 0)) : 0;
    long startF = cast(long)center - cast(long)(FFT_N / 2);

    for (size_t n = 0; n < FFT_N; ++n) {
      long idx = startF + cast(long)n;
      double mono = 0.0;
      if (idx >= 0 && idx < cast(long)srcFrames) {
        size_t base = cast(size_t)idx * cast(size_t)numChannels;
        for (int c = 0; c < numChannels; ++c) {
          mono += cast(double)srcInterleaved[base + cast(size_t)c];
        }
        mono *= invCh;
      }
      re[n] = mono * win[n];
      im[n] = 0.0;
    }

    analysisFftRadix2(re.ptr, im.ptr, FFT_N);

    for (int b = 0; b < numBins; ++b) {
      double f0 = fMin * exp(logRatio * cast(double)b / cast(double)numBins);
      double f1 = fMin * exp(logRatio * cast(double)(b + 1) / cast(double)numBins);
      size_t k0 = cast(size_t)floor(f0 * cast(double)FFT_N / sampleRate);
      size_t k1 = cast(size_t)floor(f1 * cast(double)FFT_N / sampleRate);
      if (k0 < 1)
        k0 = 1;
      if (k1 <= k0)
        k1 = k0 + 1;
      if (k1 > HALF_N)
        k1 = HALF_N;

      double peakMag = 0.0;
      for (size_t k = k0; k < k1; ++k) {
        double mag = sqrt(re[k] * re[k] + im[k] * im[k]) / (cast(double)FFT_N * 0.25);
        if (mag > peakMag)
          peakMag = mag;
      }
      // Map [-60 dB .. 0 dB] -> [0.0 .. 1.0]
      double db = 20.0 * log(peakMag + 1e-6) / log(10.0);
      double norm = (db + 60.0) / 60.0;
      if (norm < 0.0)
        norm = 0.0;
      if (norm > 1.0)
        norm = 1.0;
      outGrid[cast(size_t)col * cast(size_t)numBins + cast(size_t)b] = cast(float)norm;
    }
  }
}

extern (C) @nogc nothrow {
  size_t d_detect_audio_onsets(const(float)* srcInterleaved, size_t srcFrames,
      int numChannels, double sampleRate,
      double sensitivity, double minIoiSec, OnsetEvent* outEvents, size_t maxOut) {
    return detectOnsets(srcInterleaved, srcFrames, numChannels, sampleRate,
        sensitivity, minIoiSec, outEvents, maxOut);
  }

  TempoDetectResult d_detect_audio_tempo_bpm(const(float)* srcInterleaved,
      size_t srcFrames,
      int numChannels, double sampleRate, double minBpm, double maxBpm) {
    return detectTempoBpm(srcInterleaved, srcFrames, numChannels, sampleRate, minBpm,
        maxBpm);
  }

  size_t d_build_auto_warp_markers(const(float)* srcInterleaved,
      size_t srcFrames, int numChannels, double sampleRate,
      double detectedBpm, double firstBeatSec,
      double beatsPerMarker, bool snapToOnsets, AnalysisWarpMarker* outMarkers, size_t maxOut) {
    return buildAutoWarpMarkers(srcInterleaved, srcFrames, numChannels,
        sampleRate, detectedBpm,
        firstBeatSec, beatsPerMarker, snapToOnsets, outMarkers, maxOut);
  }

  size_t d_extract_drums_to_midi(const(float)* srcInterleaved, size_t srcFrames,
      int numChannels, double sampleRate,
      double sensitivity, ExtractedMidiNote* outNotes, size_t maxOut) {
    return extractDrumsToMidi(srcInterleaved, srcFrames, numChannels,
        sampleRate, sensitivity, outNotes, maxOut);
  }

  size_t d_extract_melody_to_midi(const(float)* srcInterleaved,
      size_t srcFrames, int numChannels, double sampleRate,
      double minNoteSec, ExtractedMidiNote* outNotes, size_t maxOut) {
    return extractMelodyToMidi(srcInterleaved, srcFrames, numChannels,
        sampleRate, minNoteSec, outNotes, maxOut);
  }

  void d_compute_spectrogram_summary(const(float)* srcInterleaved,
      size_t srcFrames,
      int numChannels, double sampleRate, float* outGrid, int numCols, int numBins) {
    computeSpectrogramSummary(srcInterleaved, srcFrames, numChannels,
        sampleRate, outGrid, numCols, numBins);
  }
}

version (unittest) {
  /// Helper: synthesize a stereo 4-on-the-floor kick + snare pattern at exact `bpm`.
  private void synthesizeBeatPattern(float* buf, size_t frames, double sr,
      double bpm, double phaseOffsetSec = 0.0) @nogc nothrow {
    for (size_t i = 0; i < frames * 2; ++i)
      buf[i] = 0.0f;

    double beatSec = 60.0 / bpm;
    for (int beatIdx = 0;; ++beatIdx) {
      double t0 = phaseOffsetSec + cast(double)beatIdx * beatSec;
      size_t startFrame = cast(size_t)round(t0 * sr);
      if (startFrame >= frames)
        break;

      // Kick drum on every beat (pitch-swept sine 140Hz -> 45Hz, 90ms decay).
      size_t hitLen = cast(size_t)(0.09 * sr);
      bool isBackbeat = (beatIdx % 2 == 1);
      for (size_t s = 0; s < hitLen && startFrame + s < frames; ++s) {
        double dt = cast(double)s / sr;
        double env = exp(-dt * 38.0);
        double freq = 45.0 + 95.0 * exp(-dt * 45.0);
        double sig = 0.85 * env * sin(2.0 * PI * freq * dt);
        if (isBackbeat) {
          // Add mid-band transient crack for snare on beats 2 & 4.
          double snareEnv = exp(-dt * 55.0);
          sig += 0.35 * snareEnv * sin(2.0 * PI * 920.0 * dt);
        }
        buf[(startFrame + s) * 2] += cast(float)sig;
        buf[(startFrame + s) * 2 + 1] += cast(float)sig;
      }
    }
  }

  @nogc nothrow unittest {
    const double SR = 44100.0;
    const size_t FRAMES = 44100 * 8; // 8 seconds
    float* buf = cast(float*)malloc(FRAMES * 2 * float.sizeof);
    assert(buf !is null);
    scope (exit)
      free(buf);

    // 1. Test BPM accuracy across 5 musical tempos (90, 120, 128, 140, 174 BPM).
    immutable double[5] targetBpms = [90.0, 120.0, 128.0, 140.0, 174.0];
    foreach (target; targetBpms) {
      synthesizeBeatPattern(buf, FRAMES, SR, target, 0.0);
      TempoDetectResult r = detectTempoBpm(buf, FRAMES, 2, SR);
      assert(fabs(r.bpm - target) < 0.75);
      assert(r.confidence > 0.35);
      assert(r.first_beat_sec < 0.05 || fabs(r.first_beat_sec - (60.0 / target)) < 0.05);
    }

    // 2. Test non-zero phase offset detection (120 BPM shifted by 0.15s).
    synthesizeBeatPattern(buf, FRAMES, SR, 120.0, 0.15);
    TempoDetectResult shifted = detectTempoBpm(buf, FRAMES, 2, SR);
    assert(fabs(shifted.bpm - 120.0) < 0.75);
    assert(fabs(shifted.first_beat_sec - 0.15) < 0.03);

    // 3. Test onset detection count & timing on 120 BPM (8s = 16 beats).
    synthesizeBeatPattern(buf, FRAMES, SR, 120.0, 0.05);
    OnsetEvent[64] onsets;
    size_t nOnsets = detectOnsets(buf, FRAMES, 2, SR, 0.5, 0.08, onsets.ptr, 64);
    assert(nOnsets >= 14 && nOnsets <= 18);
    assert(fabs(onsets[0].time_sec - 0.05) < 0.025);

    // 4. Test auto-warp marker builder with onset snapping.
    AnalysisWarpMarker[32] markers;
    size_t nMarkers = buildAutoWarpMarkers(buf, FRAMES, 2, SR, 120.0, 0.05,
        4.0, true, markers.ptr, 32);
    assert(nMarkers == 4);
    for (size_t i = 1; i < nMarkers; ++i) {
      assert(markers[i].sample_pos > markers[i - 1].sample_pos);
      assert(markers[i].beat_pos > markers[i - 1].beat_pos);
    }

    // 5. Silence & short-buffer safety (no NaN/Inf, returns safe fallback).
    for (size_t i = 0; i < FRAMES * 2; ++i)
      buf[i] = 0.0f;
    TempoDetectResult silent = detectTempoBpm(buf, FRAMES, 2, SR);
    assert(silent.bpm == 120.0);
    assert(silent.confidence == 0.0);
    size_t silentOnsets = detectOnsets(buf, FRAMES, 2, SR, 0.5, 0.05, onsets.ptr, 64);
    assert(silentOnsets == 0);

    TempoDetectResult shortRes = detectTempoBpm(buf, 512, 2, SR);
    assert(shortRes.bpm == 120.0);
    assert(shortRes.confidence == 0.0);

    // 6. Phase D: Drum-to-MIDI classification (Kick=36, Snare=38, Hi-Hat=42).
    for (size_t i = 0; i < FRAMES * 2; ++i)
      buf[i] = 0.0f;
    // t=0.2s: Kick (80 Hz), t=0.7s: Snare (800 Hz), t=1.2s: Hi-Hat (7500 Hz)
    immutable double[3] drumTimes = [0.2, 0.7, 1.2];
    immutable double[3] drumFreqs = [80.0, 800.0, 7500.0];
    immutable int[3] expectedDrums = [36, 38, 42];
    foreach (idx; 0 .. 3) {
      size_t st = cast(size_t)round(drumTimes[idx] * SR);
      size_t len = cast(size_t)(0.08 * SR);
      for (size_t s = 0; s < len; ++s) {
        double dt = cast(double)s / SR;
        float v = cast(float)(0.8 * exp(-dt * 35.0) * sin(2.0 * PI * drumFreqs[idx] * dt));
        buf[(st + s) * 2] = v;
        buf[(st + s) * 2 + 1] = v;
      }
    }
    ExtractedMidiNote[16] drumNotes;
    size_t nDrums = extractDrumsToMidi(buf, cast(size_t)(2.0 * SR), 2, SR, 0.5, drumNotes
        .ptr, 16);
    assert(nDrums == 3);
    foreach (idx; 0 .. 3) {
      assert(drumNotes[idx].pitch == expectedDrums[idx]);
    }

    // 7. Phase D: Monophonic YIN Melody-to-MIDI (C4=60, E4=64, G4=67, C5=72).
    for (size_t i = 0; i < FRAMES * 2; ++i)
      buf[i] = 0.0f;
    immutable int[4] expectedMelody = [60, 64, 67, 72];
    foreach (idx, midi; expectedMelody) {
      double hz = 440.0 * pow(2.0, (cast(double)midi - 69.0) / 12.0);
      size_t st = cast(size_t)(idx * 0.45 * SR);
      size_t len = cast(size_t)(0.38 * SR);
      for (size_t s = 0; s < len; ++s) {
        double dt = cast(double)s / SR;
        float v = cast(float)(0.6 * sin(2.0 * PI * hz * dt));
        buf[(st + s) * 2] = v;
        buf[(st + s) * 2 + 1] = v;
      }
    }
    ExtractedMidiNote[16] melNotes;
    size_t nMel = extractMelodyToMidi(buf, cast(size_t)(2.2 * SR), 2, SR, 0.1, melNotes
        .ptr, 16);
    assert(nMel == 4);
    foreach (idx; 0 .. 4) {
      assert(melNotes[idx].pitch == expectedMelody[idx]);
    }

    // 8. Spectrogram summary: low 200 Hz tone lights up low bins; 6000 Hz lights up high bins.
    for (size_t i = 0; i < 4096 * 2; ++i)
      buf[i] = 0.0f;
    for (size_t s = 0; s < 2048; ++s) {
      float v = cast(float)(0.8 * sin(2.0 * PI * 200.0 * s / SR));
      buf[s * 2] = v;
      buf[s * 2 + 1] = v;
    }
    for (size_t s = 2048; s < 4096; ++s) {
      float v = cast(float)(0.8 * sin(2.0 * PI * 6000.0 * s / SR));
      buf[s * 2] = v;
      buf[s * 2 + 1] = v;
    }
    float[16 * 16] specGrid;
    computeSpectrogramSummary(buf, 4096, 2, SR, specGrid.ptr, 16, 16);
    // Column 4 (in 200 Hz half): low bins [0..5] stronger than high bins [10..15]
    float lowSumL = 0.0f, highSumL = 0.0f;
    foreach (b; 0 .. 6)
      lowSumL += specGrid[4 * 16 + b];
    foreach (b; 10 .. 16)
      highSumL += specGrid[4 * 16 + b];
    assert(lowSumL > highSumL + 0.4f);
    // Column 12 (in 6000 Hz half): high bins [10..15] stronger than low bins [0..5]
    float lowSumR = 0.0f, highSumR = 0.0f;
    foreach (b; 0 .. 6)
      lowSumR += specGrid[12 * 16 + b];
    foreach (b; 10 .. 16)
      highSumR += specGrid[12 * 16 + b];
    assert(highSumR > lowSumR + 0.4f);
  }
}
