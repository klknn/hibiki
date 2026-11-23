module engine.midi_fx.scale_lock;

import core.stdc.stdlib : calloc, free;
import engine.midi_fx.midi_fx_types;

/// ScaleLock (`midi://scale`) parameter IDs.
enum ScaleLockParam : uint {
  ROOT = 0, // 0..11 (C..B)
  SCALE = 1, // 0..14 (15 musical scales)
  MODE = 2, // 0=Snap-to-Scale, 1=Filter
}

/// 15 built-in 12-bit pitch-class masks (bit i set = semitone i from root is in scale).
private immutable ushort[15] kScaleMasks = [
  0b101010110101, // 0: Major (Ionian)        0,2,4,5,7,9,11
  0b010110101101, // 1: Natural Minor         0,2,3,5,7,8,10
  0b100110101101, // 2: Harmonic Minor        0,2,3,5,7,8,11
  0b101010101101, // 3: Melodic Minor         0,2,3,5,7,9,11
  0b011010101101, // 4: Dorian                0,2,3,5,7,9,10
  0b010110101011, // 5: Phrygian              0,1,3,5,7,8,10
  0b101011010101, // 6: Lydian                0,2,4,6,7,9,11
  0b011010110101, // 7: Mixolydian            0,2,4,5,7,9,10
  0b010101101011, // 8: Locrian               0,1,3,5,6,8,10
  0b001010010101, // 9: Major Pentatonic      0,2,4,7,9
  0b010010101001, // 10: Minor Pentatonic     0,3,5,7,10
  0b010011101001, // 11: Blues                0,3,5,6,7,10
  0b010101010101, // 12: Whole Tone           0,2,4,6,8,10
  0b011011011011, // 13: Diminished (H-W)     0,1,3,4,6,7,9,10
  0b111111111111, // 14: Chromatic            all 12
];

struct ScaleLockState {
  double[3] params;
  int[128] activeMappedPitch; // -1 = inactive/filtered, 0..127 = active mapped pitch
}

private int decodeRoot(double norm) pure nothrow @nogc @safe {
  int r = cast(int)(norm * 11.0 + 0.5);
  if (r < 0)
    return 0;
  if (r > 11)
    return 11;
  return r;
}

private int decodeScaleIdx(double norm) pure nothrow @nogc @safe {
  int s = cast(int)(norm * 14.0 + 0.5);
  if (s < 0)
    return 0;
  if (s > 14)
    return 14;
  return s;
}

private bool isInScale(int pitch, int root, ushort mask) pure nothrow @nogc @safe {
  int deg = ((pitch - root) % 12 + 12) % 12;
  return ((mask >> deg) & 1) != 0;
}

private int snapPitchToScale(int pitch, int root, ushort mask) pure nothrow @nogc @safe {
  if (isInScale(pitch, root, mask))
    return pitch;
  foreach (dist; 1 .. 12) {
    // Prefer downward snap on ties for musical stability, then upward
    if (pitch - dist >= 0 && isInScale(pitch - dist, root, mask))
      return pitch - dist;
    if (pitch + dist <= 127 && isInScale(pitch + dist, root, mask))
      return pitch + dist;
  }
  return pitch;
}

extern (C) nothrow @nogc:

/// Allocates and initializes a ScaleLock state instance.
ScaleLockState* hbk_scale_create() {
  auto st = cast(ScaleLockState*)calloc(1, ScaleLockState.sizeof);
  if (st !is null) {
    st.params[ScaleLockParam.ROOT] = 0.0; // C
    st.params[ScaleLockParam.SCALE] = 0.0; // Major
    st.params[ScaleLockParam.MODE] = 0.0; // Snap
    foreach (i; 0 .. 128)
      st.activeMappedPitch[i] = -1;
  }
  return st;
}

/// Frees a ScaleLock state instance.
void hbk_scale_destroy(ScaleLockState* st) {
  if (st !is null)
    free(st);
}

/// Resets active pitch mapping table.
void hbk_scale_reset(ScaleLockState* st) {
  if (st is null)
    return;
  foreach (i; 0 .. 128)
    st.activeMappedPitch[i] = -1;
}

/// Sets a normalized [0, 1] parameter on ScaleLock.
void hbk_scale_set_param(ScaleLockState* st, uint paramId, double value) {
  if (st is null || paramId >= 3)
    return;
  if (value < 0.0)
    value = 0.0;
  if (value > 1.0)
    value = 1.0;
  st.params[paramId] = value;
}

/// Gets a normalized [0, 1] parameter from ScaleLock.
double hbk_scale_get_param(const ScaleLockState* st, uint paramId) {
  if (st is null || paramId >= 3)
    return 0.0;
  return st.params[paramId];
}

/// Processes one block of MIDI events through ScaleLock.
int hbk_scale_process(ScaleLockState* st, const HbkMidiFxEvent* inEvents,
    int inCount, HbkMidiFxEvent* outEvents, int maxOut, const HbkMidiFxContext* ctx) {
  if (st is null || outEvents is null || maxOut <= 0)
    return 0;

  const int root = decodeRoot(st.params[ScaleLockParam.ROOT]);
  const ushort mask = kScaleMasks[decodeScaleIdx(st.params[ScaleLockParam.SCALE])];
  const bool filterMode = st.params[ScaleLockParam.MODE] >= 0.5;
  int outCount = 0;

  foreach (i; 0 .. inCount) {
    HbkMidiFxEvent ev = inEvents[i];
    const uint inPitch = clampMidiPitch(cast(int)ev.pitch);
    if (ev.isNoteOn && ev.velocity > 0.0f) {
      if (filterMode && !isInScale(cast(int)inPitch, root, mask)) {
        st.activeMappedPitch[inPitch] = -1;
        continue;
      }
      const int mapped = snapPitchToScale(cast(int)inPitch, root, mask);
      st.activeMappedPitch[inPitch] = mapped;
      ev.pitch = cast(uint)mapped;
      appendMidiFxEvent(outEvents, maxOut, outCount, ev);
    } else {
      const int mapped = st.activeMappedPitch[inPitch];
      if (mapped >= 0) {
        ev.pitch = cast(uint)mapped;
        st.activeMappedPitch[inPitch] = -1;
        appendMidiFxEvent(outEvents, maxOut, outCount, ev);
      } else if (!filterMode) {
        // Fallback if note-off arrives without prior note-on
        ev.pitch = cast(uint)snapPitchToScale(cast(int)inPitch, root, mask);
        appendMidiFxEvent(outEvents, maxOut, outCount, ev);
      }
    }
  }
  return outCount;
}
