module engine.midi_fx.chordify;

import core.stdc.stdlib : calloc, free;
import engine.midi_fx.midi_fx_types;

/// Chordify (`midi://chord`) parameter IDs.
enum ChordifyParam : uint {
  INTERVAL_1 = 0, // -24..+24 semitones (0.5 = 0 st)
  INTERVAL_2 = 1,
  INTERVAL_3 = 2,
  INTERVAL_4 = 3,
  INTERVAL_5 = 4,
  INTERVAL_6 = 5,
  STRUM_MS = 6, // 0..100 ms strum delay between consecutive chord voices
  INVERSION = 7, // 0..3 (number of lowest voices transposed +12 st)
}

private enum int kMaxPendingStrum = 64;

private struct PendingChordEvent {
  bool active;
  int samplesRemaining;
  uint sourcePitch;
  uint channel;
  uint pitch;
  float velocity;
}

struct ChordifyState {
  double[8] params;
  // Active output pitches generated for each held input pitch [0..127]
  uint[6][128] activePitches;
  int[128] activeCounts;
  PendingChordEvent[kMaxPendingStrum] pending;
}

private int decodeIntervalSemitones(double norm) pure nothrow @nogc @safe {
  int st = cast(int)(norm * 48.0 + 0.5) - 24;
  if (st < -24)
    return -24;
  if (st > 24)
    return 24;
  return st;
}

private double encodeIntervalSemitones(int st) pure nothrow @nogc @safe {
  return cast(double)(st + 24) / 48.0;
}

private int decodeInversion(double norm) pure nothrow @nogc @safe {
  int inv = cast(int)(norm * 3.0 + 0.5);
  if (inv < 0)
    return 0;
  if (inv > 3)
    return 3;
  return inv;
}

private void sortSmallIntArray(ref int[6] arr, int count) pure nothrow @nogc @safe {
  foreach (i; 1 .. count) {
    int key = arr[i];
    int j = i - 1;
    while (j >= 0 && arr[j] > key) {
      arr[j + 1] = arr[j];
      j--;
    }
    arr[j + 1] = key;
  }
}

private int buildChordPitches(const ref ChordifyState st, uint rootPitch, ref int[6] outPitches) pure nothrow @nogc @safe {
  int[6] raw;
  int count = 0;

  // Always include Interval 1; include Intervals 2..6 when distinct from already added pitches
  foreach (k; 0 .. 6) {
    const int semi = decodeIntervalSemitones(st.params[k]);
    // For slots 1..5, 0 semitones means disabled (root is slot 0)
    if (k > 0 && semi == 0)
      continue;
    int p = cast(int)rootPitch + semi;
    if (p < 0)
      p = 0;
    if (p > 127)
      p = 127;
    bool dup = false;
    foreach (j; 0 .. count) {
      if (raw[j] == p) {
        dup = true;
        break;
      }
    }
    if (!dup && count < 6) {
      raw[count++] = p;
    }
  }

  sortSmallIntArray(raw, count);

  const int inv = decodeInversion(st.params[ChordifyParam.INVERSION]);
  if (inv > 0 && count > 1) {
    int numRaise = inv < count ? inv : count - 1;
    foreach (i; 0 .. numRaise) {
      int raised = raw[i] + 12;
      if (raised <= 127)
        raw[i] = raised;
    }
    sortSmallIntArray(raw, count);
  }

  foreach (i; 0 .. count)
    outPitches[i] = raw[i];
  return count;
}

extern (C) nothrow @nogc:

/// Allocates and initializes a Chordify state instance (default: major triad [0, +4, +7]).
ChordifyState* hbk_chordify_create() {
  auto st = cast(ChordifyState*)calloc(1, ChordifyState.sizeof);
  if (st !is null) {
    st.params[ChordifyParam.INTERVAL_1] = encodeIntervalSemitones(0);
    st.params[ChordifyParam.INTERVAL_2] = encodeIntervalSemitones(4);
    st.params[ChordifyParam.INTERVAL_3] = encodeIntervalSemitones(7);
    st.params[ChordifyParam.INTERVAL_4] = encodeIntervalSemitones(0);
    st.params[ChordifyParam.INTERVAL_5] = encodeIntervalSemitones(0);
    st.params[ChordifyParam.INTERVAL_6] = encodeIntervalSemitones(0);
    st.params[ChordifyParam.STRUM_MS] = 0.0;
    st.params[ChordifyParam.INVERSION] = 0.0;
  }
  return st;
}

/// Frees a Chordify state instance.
void hbk_chordify_destroy(ChordifyState* st) {
  if (st !is null)
    free(st);
}

/// Resets active chord voices and pending strum events.
void hbk_chordify_reset(ChordifyState* st) {
  if (st is null)
    return;
  foreach (i; 0 .. 128)
    st.activeCounts[i] = 0;
  foreach (i; 0 .. kMaxPendingStrum)
    st.pending[i].active = false;
}

/// Sets a normalized [0, 1] parameter on Chordify.
void hbk_chordify_set_param(ChordifyState* st, uint paramId, double value) {
  if (st is null || paramId >= 8)
    return;
  if (value < 0.0)
    value = 0.0;
  if (value > 1.0)
    value = 1.0;
  st.params[paramId] = value;
}

/// Gets a normalized [0, 1] parameter from Chordify.
double hbk_chordify_get_param(const ChordifyState* st, uint paramId) {
  if (st is null || paramId >= 8)
    return 0.0;
  return st.params[paramId];
}

/// Processes one block of MIDI events through Chordify.
int hbk_chordify_process(ChordifyState* st, const HbkMidiFxEvent* inEvents,
    int inCount, HbkMidiFxEvent* outEvents, int maxOut, const HbkMidiFxContext* ctx) {
  if (st is null || ctx is null || outEvents is null || maxOut <= 0)
    return 0;

  const int numSamples = ctx.numSamples > 0 ? ctx.numSamples : 0;
  const double sr = ctx.sampleRate > 1.0 ? ctx.sampleRate : 44100.0;
  const double strumMs = st.params[ChordifyParam.STRUM_MS] * 100.0;
  const int strumSamples = cast(int)(strumMs * 0.001 * sr + 0.5);

  int outCount = 0;

  // 1. Emit any pending strummed note-ons due in this block
  foreach (i; 0 .. kMaxPendingStrum) {
    if (!st.pending[i].active)
      continue;
    if (st.pending[i].samplesRemaining < numSamples) {
      HbkMidiFxEvent ev;
      ev.sampleOffset = clampSampleOffset(st.pending[i].samplesRemaining, numSamples);
      ev.channel = st.pending[i].channel;
      ev.pitch = st.pending[i].pitch;
      ev.velocity = st.pending[i].velocity;
      ev.isNoteOn = true;
      appendMidiFxEvent(outEvents, maxOut, outCount, ev);
      st.pending[i].active = false;
    } else {
      st.pending[i].samplesRemaining -= numSamples;
    }
  }

  // 2. Process incoming note-ons and note-offs
  foreach (i; 0 .. inCount) {
    const auto ev = inEvents[i];
    const uint inPitch = clampMidiPitch(cast(int)ev.pitch);
    const int baseOff = clampSampleOffset(ev.sampleOffset, numSamples);

    if (ev.isNoteOn && ev.velocity > 0.0f) {
      int[6] pitches;
      const int n = buildChordPitches(*st, inPitch, pitches);
      st.activeCounts[inPitch] = n;
      foreach (k; 0 .. n) {
        st.activePitches[inPitch][k] = cast(uint)pitches[k];
        const int targetOff = baseOff + k * strumSamples;
        if (targetOff < numSamples) {
          HbkMidiFxEvent cev;
          cev.sampleOffset = clampSampleOffset(targetOff, numSamples);
          cev.channel = ev.channel;
          cev.pitch = cast(uint)pitches[k];
          cev.velocity = clampMidiVelocity(ev.velocity);
          cev.isNoteOn = true;
          appendMidiFxEvent(outEvents, maxOut, outCount, cev);
        } else {
          // Queue for future block
          foreach (s; 0 .. kMaxPendingStrum) {
            if (!st.pending[s].active) {
              st.pending[s].active = true;
              st.pending[s].samplesRemaining = targetOff - numSamples;
              st.pending[s].sourcePitch = inPitch;
              st.pending[s].channel = ev.channel;
              st.pending[s].pitch = cast(uint)pitches[k];
              st.pending[s].velocity = clampMidiVelocity(ev.velocity);
              break;
            }
          }
        }
      }
    } else {
      // Cancel any pending strummed notes for this source pitch
      foreach (s; 0 .. kMaxPendingStrum) {
        if (st.pending[s].active && st.pending[s].sourcePitch == inPitch) {
          st.pending[s].active = false;
        }
      }
      // Emit note-offs for all active chord voices
      const int n = st.activeCounts[inPitch];
      foreach (k; 0 .. n) {
        HbkMidiFxEvent cev;
        cev.sampleOffset = baseOff;
        cev.channel = ev.channel;
        cev.pitch = st.activePitches[inPitch][k];
        cev.velocity = 0.0f;
        cev.isNoteOn = false;
        appendMidiFxEvent(outEvents, maxOut, outCount, cev);
      }
      st.activeCounts[inPitch] = 0;
    }
  }

  return outCount;
}
