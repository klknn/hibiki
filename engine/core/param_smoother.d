module engine.core.param_smoother;

import core.stdc.math : exp, fabs, sin;
import engine.core.math : clampVal, pi;

/// Sample-accurate parameter automation event delivered per audio block.
/// Binary-compatible with C++ `hibiki::ParamAutomationEvent`.
extern (C) struct ParamAutomationEvent {
  int sample_offset = 0; // [0 .. block_size - 1]
  uint param_id = 0;
  float target_value = 0.0f; // Normalized [0.0, 1.0]
}

/// Stable `@nogc` in-place insertion sort of `ParamAutomationEvent` by
/// `sample_offset` ascending (optimal for small per-block event arrays).
extern (C) void d_sort_param_events(ParamAutomationEvent* events, int count) @nogc nothrow @trusted {
  if (events is null || count <= 1)
    return;
  foreach (i; 1 .. count) {
    const ParamAutomationEvent key = events[i];
    int j = i - 1;
    while (j >= 0 && events[j].sample_offset > key.sample_offset) {
      events[j + 1] = events[j];
      j--;
    }
    events[j + 1] = key;
  }
}

/// `@nogc` `-betterC` exponential one-pole parameter smoother (5-10 ms default).
/// Eliminates zipper noise on mixer faders, pan, EQ, and synth filter cutoffs.
struct ParamSmoother {
  float current_val = 0.0f;
  float target_val = 0.0f;
  float coeff = 1.0f; // 1 - exp(-1 / (tau * sr))
  float smoothing_ms = 7.0f;
  float sample_rate = 48000.0f;
  bool initialized = false;

  void configure(float sr, float smoothMs = 7.0f) @nogc nothrow @trusted {
    if (sr > 0.0f)
      sample_rate = sr;
    smoothing_ms = smoothMs >= 0.0f ? smoothMs : 0.0f;
    if (smoothing_ms <= 0.01f || sample_rate <= 0.0f) {
      coeff = 1.0f;
    } else {
      const double tauSec = cast(double)smoothing_ms * 0.001;
      // Use tau / 3 so ~95% convergence completes within smoothing_ms
      coeff = cast(float)(1.0 - exp(-1.0 / ((tauSec / 3.0) * cast(double)sample_rate)));
      if (coeff > 1.0f)
        coeff = 1.0f;
      if (coeff < 1e-6f)
        coeff = 1e-6f;
    }
  }

  void jumpTo(float value) @nogc nothrow pure @safe {
    current_val = value;
    target_val = value;
    initialized = true;
  }

  void setTarget(float target) @nogc nothrow pure @safe {
    if (!initialized) {
      jumpTo(target);
      return;
    }
    target_val = target;
  }

  float next() @nogc nothrow @trusted {
    const float diff = target_val - current_val;
    if (fabs(cast(double)diff) < 1e-7) {
      current_val = target_val;
      return current_val;
    }
    current_val += coeff * diff;
    return current_val;
  }

  bool isSmoothing() const @nogc nothrow @trusted {
    return fabs(cast(double)(target_val - current_val)) >= 1e-7;
  }
}

/// `@nogc` `-betterC` linear sample-accurate parameter ramp (`5-10 ms` default).
/// Guarantees a strictly bounded sample-to-sample derivative across block boundaries.
struct ParamRamp {
  float current_val = 0.0f;
  float target_val = 0.0f;
  float step_per_sample = 0.0f;
  int samples_remaining = 0;
  bool initialized = false;

  void jumpTo(float value) @nogc nothrow pure @safe {
    current_val = value;
    target_val = value;
    step_per_sample = 0.0f;
    samples_remaining = 0;
    initialized = true;
  }

  void rampTo(float target, int rampSamples) @nogc nothrow pure @safe {
    if (!initialized) {
      jumpTo(target);
      return;
    }
    target_val = target;
    if (rampSamples <= 0) {
      current_val = target;
      step_per_sample = 0.0f;
      samples_remaining = 0;
      return;
    }
    samples_remaining = rampSamples;
    step_per_sample = (target_val - current_val) / cast(float)rampSamples;
  }

  void rampMs(float target, float rampMsVal, float sampleRate) @nogc nothrow pure @safe {
    const int n = (rampMsVal > 0.0f && sampleRate > 0.0f) ? cast(int)(
        rampMsVal * 0.001f * sampleRate + 0.5f) : 0;
    rampTo(target, n);
  }

  float next() @nogc nothrow pure @safe {
    if (samples_remaining > 0) {
      current_val += step_per_sample;
      samples_remaining--;
      if (samples_remaining == 0) {
        current_val = target_val;
        step_per_sample = 0.0f;
      }
    }
    return current_val;
  }

  bool isRamping() const @nogc nothrow pure @safe {
    return samples_remaining > 0;
  }
}

// ─── C / C++ FFI Exports (`@nogc`, `-betterC`) ──────────────────────────────

extern (C) {
  void d_param_smoother_configure(ParamSmoother* s, float sr, float smoothMs) @nogc nothrow {
    if (s !is null)
      s.configure(sr, smoothMs);
  }

  void d_param_smoother_jump(ParamSmoother* s, float value) @nogc nothrow {
    if (s !is null)
      s.jumpTo(value);
  }

  void d_param_smoother_set_target(ParamSmoother* s, float target) @nogc nothrow {
    if (s !is null)
      s.setTarget(target);
  }

  float d_param_smoother_next(ParamSmoother* s) @nogc nothrow {
    return s !is null ? s.next() : 0.0f;
  }

  void d_param_ramp_jump(ParamRamp* r, float value) @nogc nothrow {
    if (r !is null)
      r.jumpTo(value);
  }

  void d_param_ramp_to(ParamRamp* r, float target, int rampSamples) @nogc nothrow {
    if (r !is null)
      r.rampTo(target, rampSamples);
  }

  void d_param_ramp_ms(ParamRamp* r, float target, float rampMsVal, float sr) @nogc nothrow {
    if (r !is null)
      r.rampMs(target, rampMsVal, sr);
  }

  float d_param_ramp_next(ParamRamp* r) @nogc nothrow {
    return r !is null ? r.next() : 0.0f;
  }
}

// ─── Unit Tests (`@nogc`, Mandatory Zipper-Noise Test) ──────────────────────

version (unittest) {
  @nogc nothrow unittest {
    // 1. Event sorting stability & order
    ParamAutomationEvent[4] evs = [
      ParamAutomationEvent(256, 1, 0.5f), ParamAutomationEvent(0, 1, 0.1f),
      ParamAutomationEvent(511, 2, 1.0f), ParamAutomationEvent(128, 1, 0.3f),
    ];
    d_sort_param_events(evs.ptr, 4);
    assert(evs[0].sample_offset == 0);
    assert(evs[1].sample_offset == 128);
    assert(evs[2].sample_offset == 256);
    assert(evs[3].sample_offset == 511);

    // 2. Mandatory Zipper-Noise Test (D @nogc):
    // Sweep a 440 Hz sine oscillator's gain from 0.0 -> 1.0 across 8 blocks
    // of 512 samples (4096 samples total at 48 kHz) using ParamRamp and
    // assert maximum sample-to-sample derivative stays strictly bounded.
    enum int kBlocks = 8;
    enum int kBlockSize = 512;
    enum double kSr = 48000.0;
    enum double kFreq = 440.0;
    // Theoretical max derivative of unit-amplitude 440 Hz sine is 2*pi*440/48000 ~= 0.0576.
    // With smooth gain ramp (1.0 / 4096 ~= 0.000244 per sample), max |y[n] - y[n-1]|
    // must stay strictly below 0.065 (no block-boundary step discontinuity!).
    // By contrast, raw block-rate stepping jumps gain by 0.125 at block boundaries,
    // producing a derivative spike > 0.12.
    ParamRamp gainRamp;
    gainRamp.jumpTo(0.0f);

    double phase = 0.0;
    const double phaseInc = 2.0 * pi * kFreq / kSr;
    float prevSmoothed = 0.0f;
    float prevStepped = 0.0f;
    float maxDerivSmoothed = 0.0f;
    float maxDerivStepped = 0.0f;

    foreach (blk; 0 .. kBlocks) {
      const float blockTarget = cast(float)(blk + 1) / cast(float)kBlocks;
      gainRamp.rampTo(blockTarget, kBlockSize);

      foreach (i; 0 .. kBlockSize) {
        const float osc = cast(float)sin(phase);
        phase += phaseInc;

        const float gSmooth = gainRamp.next();
        const float ySmooth = osc * gSmooth;
        const float yStepped = osc * blockTarget;

        if (blk > 0 || i > 0) {
          const float dSmooth = cast(float)fabs(cast(double)(ySmooth - prevSmoothed));
          const float dStep = cast(float)fabs(cast(double)(yStepped - prevStepped));
          if (dSmooth > maxDerivSmoothed)
            maxDerivSmoothed = dSmooth;
          if (dStep > maxDerivStepped)
            maxDerivStepped = dStep;
        }
        prevSmoothed = ySmooth;
        prevStepped = yStepped;
      }
    }

    assert(fabs(cast(double)(gainRamp.current_val - 1.0f)) < 1e-5);
    assert(maxDerivSmoothed < 0.065f);
    // Confirm the unsmoothed stepped sweep actually exhibits zipper discontinuity
    assert(maxDerivStepped > 0.09f);

    // 3. Exponential ParamSmoother convergence within ~7 ms
    ParamSmoother sm;
    sm.configure(48000.0f, 7.0f);
    sm.jumpTo(0.0f);
    sm.setTarget(1.0f);
    float lastVal = 0.0f;
    float maxSmStep = 0.0f;
    foreach (_; 0 .. 336) { // 7 ms at 48 kHz
      float v = sm.next();
      float d = cast(float)fabs(cast(double)(v - lastVal));
      if (d > maxSmStep)
        maxSmStep = d;
      lastVal = v;
    }
    assert(lastVal > 0.94f && lastVal <= 1.0f);
    assert(maxSmStep < 0.015f);
  }
}
