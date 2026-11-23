module engine.midi_fx.midi_fx_types;

/// C-compatible MIDI event exchanged between C++ IMidiEffect and @nogc -betterC D MIDI FX.
extern (C) struct HbkMidiFxEvent {
  int sampleOffset;
  uint channel;
  uint pitch;
  float velocity;
  bool isNoteOn;
}

/// C-compatible block process context for @nogc -betterC D MIDI FX.
extern (C) struct HbkMidiFxContext {
  double sampleRate;
  double tempo;
  int timeSigNumerator;
  int timeSigDenominator;
  long continuousTimeSamples;
  double projectTimeMusic;
  int numSamples;
}

pragma(inline, true) uint clampMidiPitch(int p) pure nothrow @nogc @safe {
  if (p < 0)
    return 0;
  if (p > 127)
    return 127;
  return cast(uint)p;
}

pragma(inline, true) float clampMidiVelocity(float v) pure nothrow @nogc @safe {
  if (v < 0.0f)
    return 0.0f;
  if (v > 1.0f)
    return 1.0f;
  return v;
}

pragma(inline, true) int clampSampleOffset(int off, int numSamples) pure nothrow @nogc @safe {
  if (off < 0)
    return 0;
  if (numSamples <= 0)
    return 0;
  if (off >= numSamples)
    return numSamples - 1;
  return off;
}

pragma(inline, true) bool appendMidiFxEvent(HbkMidiFxEvent* outEvents,
    int maxOut, ref int outCount, HbkMidiFxEvent ev) nothrow @nogc @trusted {
  if (outEvents is null || outCount >= maxOut)
    return false;
  outEvents[outCount++] = ev;
  return true;
}

/// Deterministic xorshift32 PRNG suitable for @nogc -betterC real-time MIDI FX.
pragma(inline, true) uint midiFxXorshift32(ref uint state) pure nothrow @nogc @safe {
  if (state == 0)
    state = 0x9E3779B9u;
  uint x = state;
  x ^= x << 13;
  x ^= x >> 17;
  x ^= x << 5;
  state = x;
  return x;
}

/// Returns deterministic uniform float in [0.0f, 1.0f).
pragma(inline, true) float midiFxRand01(ref uint state) pure nothrow @nogc @safe {
  return cast(float)(midiFxXorshift32(state) & 0x00FFFFFFu) / 16777216.0f;
}
