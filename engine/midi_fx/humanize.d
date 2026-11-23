module engine.midi_fx.humanize;

import core.stdc.math : powf;
import core.stdc.stdlib : calloc, free;
import engine.midi_fx.midi_fx_types;

/// Humanize (`midi://velocity`) parameter IDs.
enum HumanizeParam : uint {
  CURVE = 0, // 0..1 (0.5=linear, <0.5=soft/concave, >0.5=hard/convex)
  COMP = 1, // 0..1 (compresses velocity range toward 0.5)
  VEL_MIN = 2, // 0..1 lower velocity clamp
  VEL_MAX = 3, // 0..1 upper velocity clamp
  VEL_JITTER = 4, // 0..1 deterministic seeded random velocity jitter
  TIMING_MS = 5, // 0..1 -> 0..50 ms deterministic micro-timing offset
  SEED = 6, // 0..1 deterministic PRNG seed selector
}

private enum int kMaxPendingHuman = 128;

private struct PendingHumanEvent {
  bool active;
  int samplesRemaining;
  HbkMidiFxEvent ev;
}

struct HumanizeState {
  double[7] params;
  uint rngState;
  PendingHumanEvent[kMaxPendingHuman] pending;
}

private uint seedFromNorm(double norm) pure nothrow @nogc @safe {
  uint s = cast(uint)(norm * 65535.0 + 0.5);
  return 0xA5A51235u ^ (s * 2654435761u);
}

private float shapeVelocity(ref HumanizeState st, float vel) nothrow @nogc @trusted {
  float v = clampMidiVelocity(vel);

  // 1. Velocity curve: exponent from 0.25 (boost/convex at curve=1) to 4.0 (soft/concave at curve=0)
  const float curve = cast(float)st.params[HumanizeParam.CURVE];
  const float expVal = powf(4.0f, 1.0f - 2.0f * curve);
  if (v > 0.0f) {
    v = powf(v, expVal);
  }

  // 2. Compression toward 0.5
  const float comp = cast(float)st.params[HumanizeParam.COMP];
  v = v * (1.0f - comp) + 0.5f * comp;

  // 3. Deterministic seeded jitter in [-0.5 * jitter, +0.5 * jitter]
  const float jitter = cast(float)st.params[HumanizeParam.VEL_JITTER];
  if (jitter > 0.0f) {
    const float r = midiFxRand01(st.rngState) - 0.5f;
    v += r * jitter;
  }

  // 4. Min/Max limiter
  float vMin = cast(float)st.params[HumanizeParam.VEL_MIN];
  float vMax = cast(float)st.params[HumanizeParam.VEL_MAX];
  if (vMax < vMin) {
    float tmp = vMin;
    vMin = vMax;
    vMax = tmp;
  }
  if (v < vMin)
    v = vMin;
  if (v > vMax)
    v = vMax;
  return clampMidiVelocity(v);
}

extern (C) nothrow @nogc:

/// Allocates and initializes a Humanize state instance.
HumanizeState* hbk_humanize_create() {
  auto st = cast(HumanizeState*)calloc(1, HumanizeState.sizeof);
  if (st !is null) {
    st.params[HumanizeParam.CURVE] = 0.5; // linear
    st.params[HumanizeParam.COMP] = 0.0; // none
    st.params[HumanizeParam.VEL_MIN] = 0.0;
    st.params[HumanizeParam.VEL_MAX] = 1.0;
    st.params[HumanizeParam.VEL_JITTER] = 0.0;
    st.params[HumanizeParam.TIMING_MS] = 0.0;
    st.params[HumanizeParam.SEED] = 0.0;
    st.rngState = seedFromNorm(0.0);
  }
  return st;
}

/// Frees a Humanize state instance.
void hbk_humanize_destroy(HumanizeState* st) {
  if (st !is null)
    free(st);
}

/// Resets PRNG to current seed and clears pending delayed events.
void hbk_humanize_reset(HumanizeState* st) {
  if (st is null)
    return;
  st.rngState = seedFromNorm(st.params[HumanizeParam.SEED]);
  foreach (i; 0 .. kMaxPendingHuman)
    st.pending[i].active = false;
}

/// Sets a normalized [0, 1] parameter on Humanize.
void hbk_humanize_set_param(HumanizeState* st, uint paramId, double value) {
  if (st is null || paramId >= 7)
    return;
  if (value < 0.0)
    value = 0.0;
  if (value > 1.0)
    value = 1.0;
  st.params[paramId] = value;
  if (paramId == HumanizeParam.SEED) {
    st.rngState = seedFromNorm(value);
  }
}

/// Gets a normalized [0, 1] parameter from Humanize.
double hbk_humanize_get_param(const HumanizeState* st, uint paramId) {
  if (st is null || paramId >= 7)
    return 0.0;
  return st.params[paramId];
}

/// Processes one block of MIDI events through Humanize.
int hbk_humanize_process(HumanizeState* st, const HbkMidiFxEvent* inEvents,
    int inCount, HbkMidiFxEvent* outEvents, int maxOut, const HbkMidiFxContext* ctx) {
  if (st is null || ctx is null || outEvents is null || maxOut <= 0)
    return 0;

  const int numSamples = ctx.numSamples > 0 ? ctx.numSamples : 0;
  const double sr = ctx.sampleRate > 1.0 ? ctx.sampleRate : 44100.0;
  const double maxTimingMs = st.params[HumanizeParam.TIMING_MS] * 50.0;
  const int maxDelaySamples = cast(int)(maxTimingMs * 0.001 * sr + 0.5);

  int outCount = 0;

  // 1. Emit pending micro-delayed events due in this block
  foreach (i; 0 .. kMaxPendingHuman) {
    if (!st.pending[i].active)
      continue;
    if (st.pending[i].samplesRemaining < numSamples) {
      auto ev = st.pending[i].ev;
      ev.sampleOffset = clampSampleOffset(st.pending[i].samplesRemaining, numSamples);
      appendMidiFxEvent(outEvents, maxOut, outCount, ev);
      st.pending[i].active = false;
    } else {
      st.pending[i].samplesRemaining -= numSamples;
    }
  }

  // 2. Process incoming events
  foreach (i; 0 .. inCount) {
    HbkMidiFxEvent ev = inEvents[i];
    int delaySamples = 0;
    if (ev.isNoteOn && ev.velocity > 0.0f) {
      ev.velocity = shapeVelocity(*st, ev.velocity);
      if (maxDelaySamples > 0) {
        delaySamples = cast(int)(midiFxRand01(st.rngState) * cast(float)(maxDelaySamples + 1));
        if (delaySamples > maxDelaySamples)
          delaySamples = maxDelaySamples;
      }
    }
    const int targetOff = clampSampleOffset(ev.sampleOffset, numSamples) + delaySamples;
    if (targetOff < numSamples) {
      ev.sampleOffset = clampSampleOffset(targetOff, numSamples);
      appendMidiFxEvent(outEvents, maxOut, outCount, ev);
    } else {
      foreach (s; 0 .. kMaxPendingHuman) {
        if (!st.pending[s].active) {
          st.pending[s].active = true;
          st.pending[s].samplesRemaining = targetOff - numSamples;
          st.pending[s].ev = ev;
          break;
        }
      }
    }
  }

  return outCount;
}
