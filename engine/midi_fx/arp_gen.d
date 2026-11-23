module engine.midi_fx.arp_gen;

import core.stdc.stdlib : calloc, free;
import engine.midi_fx.midi_fx_types;

/// ArpGen (`midi://arp`) parameter IDs.
enum ArpParam : uint {
  MODE = 0, // 0=Up, 1=Down, 2=Up-Down, 3=Random, 4=Chord
  OCTAVES = 1, // 1..4 octaves
  RATE = 2, // 0..7 synced rate (1/4, 1/4T, 1/8, 1/8T, 1/16, 1/16T, 1/32, 1/32T)
  GATE = 3, // 0.05..1.0 gate length fraction
  SWING = 4, // 0.0..0.5 swing fraction on odd steps
}

private immutable double[8] kRateBeats = [
  1.0, // 1/4
  2.0 / 3.0, // 1/4T
  0.5, // 1/8
  1.0 / 3.0, // 1/8T
  0.25, // 1/16
  1.0 / 6.0, // 1/16T
  0.125, // 1/32
  1.0 / 12.0, // 1/32T
];

struct ArpGenState {
  double[5] params;
  bool[128] held;
  float[128] heldVel;
  uint[128] heldChan;
  int heldCount;

  // Currently sounding arpeggiated notes (up to 16 for Chord mode)
  uint[16] activePitch;
  uint[16] activeChan;
  int activeCount;

  double samplesUntilStep;
  double samplesUntilGateOff;
  bool gateActive;
  int stepIndex;
  bool upDownAscending;
  uint rngState;
}

private int decodeMode(double norm) pure nothrow @nogc @safe {
  int m = cast(int)(norm * 4.0 + 0.5);
  if (m < 0)
    return 0;
  if (m > 4)
    return 4;
  return m;
}

private int decodeOctaves(double norm) pure nothrow @nogc @safe {
  int o = 1 + cast(int)(norm * 3.0 + 0.5);
  if (o < 1)
    return 1;
  if (o > 4)
    return 4;
  return o;
}

private int decodeRateIdx(double norm) pure nothrow @nogc @safe {
  int r = cast(int)(norm * 7.0 + 0.5);
  if (r < 0)
    return 0;
  if (r > 7)
    return 7;
  return r;
}

private double decodeGate(double norm) pure nothrow @nogc @safe {
  double g = 0.05 + norm * 0.95;
  if (g < 0.05)
    return 0.05;
  if (g > 1.0)
    return 1.0;
  return g;
}

private double decodeSwing(double norm) pure nothrow @nogc @safe {
  double s = norm * 0.5;
  if (s < 0.0)
    return 0.0;
  if (s > 0.5)
    return 0.5;
  return s;
}

private void releaseActiveNotes(ref ArpGenState st, int sampleOffset,
    int numSamples, HbkMidiFxEvent* outEvents, int maxOut, ref int outCount) nothrow @nogc @trusted {
  const int off = clampSampleOffset(sampleOffset, numSamples);
  foreach (i; 0 .. st.activeCount) {
    HbkMidiFxEvent ev;
    ev.sampleOffset = off;
    ev.channel = st.activeChan[i];
    ev.pitch = st.activePitch[i];
    ev.velocity = 0.0f;
    ev.isNoteOn = false;
    appendMidiFxEvent(outEvents, maxOut, outCount, ev);
  }
  st.activeCount = 0;
  st.gateActive = false;
}

private int buildExpandedPool(const ref ArpGenState st, int octaves,
    ref uint[128] poolPitch, ref float[128] poolVel, ref uint[128] poolChan) pure nothrow @nogc @safe {
  int count = 0;
  foreach (oct; 0 .. octaves) {
    foreach (p; 0 .. 128) {
      if (!st.held[p])
        continue;
      int shifted = p + oct * 12;
      if (shifted > 127)
        continue;
      if (count < 128) {
        poolPitch[count] = cast(uint)shifted;
        poolVel[count] = st.heldVel[p];
        poolChan[count] = st.heldChan[p];
        ++count;
      }
    }
  }
  return count;
}

private void triggerArpStep(ref ArpGenState st, int sampleOffset, int numSamples,
    double stepSamples,
    double gateFrac, HbkMidiFxEvent* outEvents, int maxOut, ref int outCount) nothrow @nogc @trusted {
  if (st.gateActive) {
    releaseActiveNotes(st, sampleOffset, numSamples, outEvents, maxOut, outCount);
  }
  const int octaves = decodeOctaves(st.params[ArpParam.OCTAVES]);
  uint[128] poolPitch;
  float[128] poolVel;
  uint[128] poolChan;
  const int poolCount = buildExpandedPool(st, octaves, poolPitch, poolVel, poolChan);
  if (poolCount <= 0)
    return;

  const int mode = decodeMode(st.params[ArpParam.MODE]);
  const int off = clampSampleOffset(sampleOffset, numSamples);
  st.activeCount = 0;

  if (mode == 4) {
    // Chord mode: retrigger all held notes simultaneously
    int limit = poolCount < 16 ? poolCount : 16;
    foreach (i; 0 .. limit) {
      HbkMidiFxEvent ev;
      ev.sampleOffset = off;
      ev.channel = poolChan[i];
      ev.pitch = poolPitch[i];
      ev.velocity = poolVel[i];
      ev.isNoteOn = true;
      appendMidiFxEvent(outEvents, maxOut, outCount, ev);
      st.activePitch[st.activeCount] = ev.pitch;
      st.activeChan[st.activeCount] = ev.channel;
      st.activeCount++;
    }
  } else {
    int chosen = 0;
    if (mode == 0) {
      // Up
      chosen = st.stepIndex % poolCount;
    } else if (mode == 1) {
      // Down
      chosen = (poolCount - 1) - (st.stepIndex % poolCount);
    } else if (mode == 2) {
      // Up-Down
      if (poolCount == 1) {
        chosen = 0;
      } else {
        int cycle = (poolCount - 1) * 2;
        int pos = st.stepIndex % cycle;
        chosen = (pos < poolCount) ? pos : (cycle - pos);
      }
    } else {
      // Random (deterministic seeded xorshift32)
      chosen = cast(int)(midiFxXorshift32(st.rngState) % cast(uint)poolCount);
    }

    HbkMidiFxEvent ev;
    ev.sampleOffset = off;
    ev.channel = poolChan[chosen];
    ev.pitch = poolPitch[chosen];
    ev.velocity = poolVel[chosen];
    ev.isNoteOn = true;
    appendMidiFxEvent(outEvents, maxOut, outCount, ev);
    st.activePitch[0] = ev.pitch;
    st.activeChan[0] = ev.channel;
    st.activeCount = 1;
  }

  st.stepIndex++;
  st.gateActive = st.activeCount > 0;
  st.samplesUntilGateOff = stepSamples * gateFrac;
  if (st.samplesUntilGateOff < 1.0)
    st.samplesUntilGateOff = 1.0;
}

extern (C) nothrow @nogc:

/// Allocates and initializes an ArpGen state instance.
ArpGenState* hbk_arp_create() {
  auto st = cast(ArpGenState*)calloc(1, ArpGenState.sizeof);
  if (st !is null) {
    st.params[ArpParam.MODE] = 0.0; // Up
    st.params[ArpParam.OCTAVES] = 0.0; // 1 octave
    st.params[ArpParam.RATE] = 4.0 / 7.0; // 1/16
    st.params[ArpParam.GATE] = 0.5; // ~52% gate
    st.params[ArpParam.SWING] = 0.0; // no swing
    st.rngState = 0x12345678u;
    st.upDownAscending = true;
  }
  return st;
}

/// Frees an ArpGen state instance.
void hbk_arp_destroy(ArpGenState* st) {
  if (st !is null)
    free(st);
}

/// Resets held keys, step counters, and gate timers.
void hbk_arp_reset(ArpGenState* st) {
  if (st is null)
    return;
  foreach (i; 0 .. 128) {
    st.held[i] = false;
    st.heldVel[i] = 0.0f;
    st.heldChan[i] = 0;
  }
  st.heldCount = 0;
  st.activeCount = 0;
  st.samplesUntilStep = 0.0;
  st.samplesUntilGateOff = 0.0;
  st.gateActive = false;
  st.stepIndex = 0;
  st.upDownAscending = true;
  st.rngState = 0x12345678u;
}

/// Sets a normalized [0, 1] parameter on ArpGen.
void hbk_arp_set_param(ArpGenState* st, uint paramId, double value) {
  if (st is null || paramId >= 5)
    return;
  if (value < 0.0)
    value = 0.0;
  if (value > 1.0)
    value = 1.0;
  st.params[paramId] = value;
}

/// Gets a normalized [0, 1] parameter from ArpGen.
double hbk_arp_get_param(const ArpGenState* st, uint paramId) {
  if (st is null || paramId >= 5)
    return 0.0;
  return st.params[paramId];
}

/// Processes one audio block of MIDI events through ArpGen.
int hbk_arp_process(ArpGenState* st, const HbkMidiFxEvent* inEvents, int inCount,
    HbkMidiFxEvent* outEvents, int maxOut, const HbkMidiFxContext* ctx) {
  if (st is null || ctx is null || outEvents is null || maxOut <= 0)
    return 0;

  const int numSamples = ctx.numSamples > 0 ? ctx.numSamples : 0;
  const double sr = ctx.sampleRate > 1.0 ? ctx.sampleRate : 44100.0;
  const double bpm = ctx.tempo > 1.0 ? ctx.tempo : 120.0;
  const int rateIdx = decodeRateIdx(st.params[ArpParam.RATE]);
  const double baseStepSamples = (60.0 / bpm) * kRateBeats[rateIdx] * sr;
  const double gateFrac = decodeGate(st.params[ArpParam.GATE]);
  const double swingFrac = decodeSwing(st.params[ArpParam.SWING]);

  int outCount = 0;
  int evIdx = 0;

  // Advance sample-by-sample across event boundaries (no per-sample overhead when idle).
  int curSample = 0;
  while (curSample < numSamples) {
    // Apply all input events at curSample
    while (evIdx < inCount && clampSampleOffset(inEvents[evIdx].sampleOffset,
        numSamples) <= curSample) {
      const auto ev = inEvents[evIdx++];
      const uint p = clampMidiPitch(cast(int)ev.pitch);
      if (ev.isNoteOn && ev.velocity > 0.0f) {
        const bool wasEmpty = (st.heldCount == 0);
        if (!st.held[p]) {
          st.held[p] = true;
          st.heldCount++;
        }
        st.heldVel[p] = clampMidiVelocity(ev.velocity);
        st.heldChan[p] = ev.channel;
        if (wasEmpty) {
          st.stepIndex = 0;
          st.samplesUntilStep = 0.0;
        }
      } else {
        if (st.held[p]) {
          st.held[p] = false;
          if (st.heldCount > 0)
            st.heldCount--;
        }
        if (st.heldCount == 0 && st.gateActive) {
          releaseActiveNotes(*st, curSample, numSamples, outEvents, maxOut, outCount);
        }
      }
    }

    // Check gate-off at curSample
    if (st.gateActive && st.samplesUntilGateOff <= 0.0) {
      releaseActiveNotes(*st, curSample, numSamples, outEvents, maxOut, outCount);
    }

    // Trigger next step if due and keys are held
    if (st.heldCount > 0 && st.samplesUntilStep <= 0.0) {
      // Compute duration for this step (apply swing on even/odd pair)
      const bool isEvenStep = (st.stepIndex % 2) == 0;
      const double stepDur = isEvenStep ? baseStepSamples * (
          1.0 + swingFrac) : baseStepSamples * (1.0 - swingFrac);
      const double safeDur = stepDur >= 1.0 ? stepDur : 1.0;
      triggerArpStep(*st, curSample, numSamples, safeDur, gateFrac, outEvents, maxOut,
          outCount);
      st.samplesUntilStep = safeDur;
    }

    // Compute jump to next interesting sample in this block
    int nextEventSample = (evIdx < inCount) ? clampSampleOffset(
        inEvents[evIdx].sampleOffset, numSamples) : numSamples;
    int delta = nextEventSample - curSample;
    if (delta <= 0)
      delta = 1;

    if (st.gateActive && st.samplesUntilGateOff > 0.0) {
      int gDelta = cast(int)st.samplesUntilGateOff;
      if (gDelta < 1)
        gDelta = 1;
      if (gDelta < delta)
        delta = gDelta;
    }
    if (st.heldCount > 0 && st.samplesUntilStep > 0.0) {
      int sDelta = cast(int)st.samplesUntilStep;
      if (sDelta < 1)
        sDelta = 1;
      if (sDelta < delta)
        delta = sDelta;
    }
    if (curSample + delta > numSamples)
      delta = numSamples - curSample;
    if (delta <= 0)
      break;

    curSample += delta;
    if (st.gateActive)
      st.samplesUntilGateOff -= cast(double)delta;
    if (st.heldCount > 0)
      st.samplesUntilStep -= cast(double)delta;
  }

  // Drain any trailing events clamped to the last sample
  while (evIdx < inCount) {
    const auto ev = inEvents[evIdx++];
    const uint p = clampMidiPitch(cast(int)ev.pitch);
    if (ev.isNoteOn && ev.velocity > 0.0f) {
      if (!st.held[p]) {
        st.held[p] = true;
        st.heldCount++;
      }
      st.heldVel[p] = clampMidiVelocity(ev.velocity);
      st.heldChan[p] = ev.channel;
    } else {
      if (st.held[p]) {
        st.held[p] = false;
        if (st.heldCount > 0)
          st.heldCount--;
      }
      if (st.heldCount == 0 && st.gateActive) {
        releaseActiveNotes(*st, numSamples - 1, numSamples, outEvents, maxOut, outCount);
      }
    }
  }

  return outCount;
}
