module engine.core.tempo_sequence;

import core.stdc.math : exp, fabs, log;
import core.stdc.stdlib : free, malloc;

/// Strong compile-time musical time position in quarter-note beats.
struct BeatPos {
  double value = 0.0;

@nogc nothrow pure @safe:
  this(double v) {
    value = v;
  }

  BeatPos opBinary(string op)(BeatDuration d) const if (op == "+" || op == "-") {
    static if (op == "+")
      return BeatPos(value + d.value);
    else
      return BeatPos(value - d.value);
  }

  BeatDuration opBinary(string op : "-")(BeatPos other) const {
    return BeatDuration(value - other.value);
  }

  int opCmp(BeatPos other) const {
    return value < other.value ? -1 : (value > other.value ? 1 : 0);
  }

  bool opEquals(BeatPos other) const {
    return value == other.value;
  }
}

/// Strong compile-time musical duration in quarter-note beats.
struct BeatDuration {
  double value = 0.0;

@nogc nothrow pure @safe:
  this(double v) {
    value = v;
  }

  BeatDuration opBinary(string op)(BeatDuration other) const 
      if (op == "+" || op == "-") {
    static if (op == "+")
      return BeatDuration(value + other.value);
    else
      return BeatDuration(value - other.value);
  }

  BeatDuration opBinary(string op)(double scalar) const if (op == "*" || op == "/") {
    static if (op == "*")
      return BeatDuration(value * scalar);
    else
      return BeatDuration(value / scalar);
  }

  int opCmp(BeatDuration other) const {
    return value < other.value ? -1 : (value > other.value ? 1 : 0);
  }

  bool opEquals(BeatDuration other) const {
    return value == other.value;
  }
}

/// Strong compile-time sample-domain position (double precision for exact round-trips).
struct SamplePos {
  double value = 0.0;

@nogc nothrow pure @safe:
  this(double v) {
    value = v;
  }

  long rounded() const {
    return cast(long)(value >= 0.0 ? value + 0.5 : value - 0.5);
  }

  SamplePos opBinary(string op)(SamplePos other) const if (op == "+" || op == "-") {
    static if (op == "+")
      return SamplePos(value + other.value);
    else
      return SamplePos(value - other.value);
  }

  int opCmp(SamplePos other) const {
    return value < other.value ? -1 : (value > other.value ? 1 : 0);
  }

  bool opEquals(SamplePos other) const {
    return value == other.value;
  }
}

/// Strong compile-time wall-clock time in seconds.
struct Seconds {
  double value = 0.0;

@nogc nothrow pure @safe:
  this(double v) {
    value = v;
  }

  Seconds opBinary(string op)(Seconds other) const if (op == "+" || op == "-") {
    static if (op == "+")
      return Seconds(value + other.value);
    else
      return Seconds(value - other.value);
  }

  int opCmp(Seconds other) const {
    return value < other.value ? -1 : (value > other.value ? 1 : 0);
  }

  bool opEquals(Seconds other) const {
    return value == other.value;
  }
}

/// A tempo map event at a musical beat position.
struct TempoEvent {
  BeatPos beat;
  double bpm = 120.0;
  bool is_ramp = false;
}

/// A time-signature change event at a musical beat position.
struct TimeSigEvent {
  BeatPos beat;
  int num = 4;
  int denom = 4;
}

/// Musical bar/beat coordinate (1-based bar, 0-based beatInBar in denominator units).
struct BarBeatPos {
  int bar = 1;
  double beatInBar = 0.0;
  int num = 4;
  int denom = 4;
}

/// Compute elapsed seconds across a segment starting at (b0, bpm0) with optional
/// linear ramp to (b1, bpm1), evaluated at delta beat `u = b - b0`.
private double segmentBeatToSec(double u, double db, double bpm0, double bpm1, bool isRamp) @nogc nothrow {
  if (!isRamp || db <= 0.0 || fabs(bpm1 - bpm0) < 1e-12) {
    return u * 60.0 / bpm0;
  }
  double k = (bpm1 - bpm0) / db;
  double ratio = (bpm0 + k * u) / bpm0;
  if (ratio <= 1e-12) {
    return u * 60.0 / bpm0;
  }
  return (60.0 / k) * log(ratio);
}

/// Exact inverse of `segmentBeatToSec`: given elapsed seconds `dt` within a segment,
/// returns delta beat `u = b - b0`.
private double segmentSecToBeat(double dt, double db, double bpm0, double bpm1, bool isRamp) @nogc nothrow {
  if (!isRamp || db <= 0.0 || fabs(bpm1 - bpm0) < 1e-12) {
    return dt * bpm0 / 60.0;
  }
  double k = (bpm1 - bpm0) / db;
  double x = dt * k / 60.0;
  // Numerically stable (exp(x) - 1) for small |x|
  double exm1 = (fabs(x) < 1e-7) ? (x + 0.5 * x * x + (1.0 / 6.0) * x * x * x) : (
      exp(x) - 1.0);
  return (bpm0 / k) * exm1;
}

/// Ordered tempo and time-signature sequence with O(log N) conversions.
struct TempoSequence {
  enum size_t MAX_EVENTS = 1024;

  TempoEvent[MAX_EVENTS] tempoEvents;
  double[MAX_EVENTS] tempoStartSec;
  size_t tempoCount = 0;

  TimeSigEvent[MAX_EVENTS] timeSigEvents;
  int[MAX_EVENTS] timeSigStartBar;
  size_t timeSigCount = 0;

@nogc nothrow:

  void reset(double defaultBpm = 120.0, int num = 4, int denom = 4) {
    tempoCount = 0;
    timeSigCount = 0;
    if (defaultBpm <= 0.0)
      defaultBpm = 120.0;
    if (num <= 0)
      num = 4;
    if (denom <= 0)
      denom = 4;
    addTempoEvent(BeatPos(0.0), defaultBpm, false);
    addTimeSigEvent(BeatPos(0.0), num, denom);
  }

  void clearTempoEvents() {
    tempoCount = 0;
  }

  void clearTimeSigEvents() {
    timeSigCount = 0;
  }

  private void recomputeTempoTimeline() {
    if (tempoCount == 0)
      return;
    // Start time at event 0: if event 0 is at beat > 0, integrate from 0 at event 0's bpm.
    tempoStartSec[0] = tempoEvents[0].beat.value * 60.0 / tempoEvents[0].bpm;
    for (size_t i = 0; i + 1 < tempoCount; ++i) {
      double db = tempoEvents[i + 1].beat.value - tempoEvents[i].beat.value;
      double dt = segmentBeatToSec(db, db, tempoEvents[i].bpm,
          tempoEvents[i + 1].bpm, tempoEvents[i].is_ramp);
      tempoStartSec[i + 1] = tempoStartSec[i] + dt;
    }
  }

  private void recomputeTimeSigBars() {
    if (timeSigCount == 0)
      return;
    timeSigStartBar[0] = 1;
    for (size_t i = 0; i + 1 < timeSigCount; ++i) {
      double db = timeSigEvents[i + 1].beat.value - timeSigEvents[i].beat.value;
      double barLen = cast(double)timeSigEvents[i].num * (4.0 / cast(double)timeSigEvents[i]
          .denom);
      int barsElapsed = (barLen > 0.0) ? cast(int)(db / barLen + 1e-9) : 0;
      timeSigStartBar[i + 1] = timeSigStartBar[i] + barsElapsed;
    }
  }

  bool addTempoEvent(BeatPos beat, double bpm, bool isRamp) {
    if (bpm <= 0.0 || beat.value < 0.0)
      return false;

    // Replace existing event at identical beat position.
    for (size_t i = 0; i < tempoCount; ++i) {
      if (fabs(tempoEvents[i].beat.value - beat.value) < 1e-12) {
        tempoEvents[i] = TempoEvent(beat, bpm, isRamp);
        recomputeTempoTimeline();
        return true;
      }
    }

    if (tempoCount >= MAX_EVENTS)
      return false;

    // Insert keeping beat order ascending.
    size_t pos = tempoCount;
    while (pos > 0 && tempoEvents[pos - 1].beat.value > beat.value) {
      tempoEvents[pos] = tempoEvents[pos - 1];
      --pos;
    }
    tempoEvents[pos] = TempoEvent(beat, bpm, isRamp);
    ++tempoCount;
    recomputeTempoTimeline();
    return true;
  }

  bool addTimeSigEvent(BeatPos beat, int num, int denom) {
    if (num <= 0 || denom <= 0 || beat.value < 0.0)
      return false;

    // Replace existing event at identical beat position.
    for (size_t i = 0; i < timeSigCount; ++i) {
      if (fabs(timeSigEvents[i].beat.value - beat.value) < 1e-12) {
        timeSigEvents[i] = TimeSigEvent(beat, num, denom);
        recomputeTimeSigBars();
        return true;
      }
    }

    if (timeSigCount >= MAX_EVENTS)
      return false;

    size_t pos = timeSigCount;
    while (pos > 0 && timeSigEvents[pos - 1].beat.value > beat.value) {
      timeSigEvents[pos] = timeSigEvents[pos - 1];
      --pos;
    }
    timeSigEvents[pos] = TimeSigEvent(beat, num, denom);
    ++timeSigCount;
    recomputeTimeSigBars();
    return true;
  }

  /// Binary search for the last tempo event with `event.beat <= b`.
  private size_t findTempoIndexForBeat(BeatPos b) const {
    size_t lo = 0;
    size_t hi = tempoCount - 1;
    while (lo < hi) {
      size_t mid = lo + (hi - lo + 1) / 2;
      if (tempoEvents[mid].beat.value <= b.value)
        lo = mid;
      else
        hi = mid - 1;
    }
    return lo;
  }

  /// Binary search for the last tempo event with `tempoStartSec[i] <= s`.
  private size_t findTempoIndexForSec(Seconds s) const {
    size_t lo = 0;
    size_t hi = tempoCount - 1;
    while (lo < hi) {
      size_t mid = lo + (hi - lo + 1) / 2;
      if (tempoStartSec[mid] <= s.value)
        lo = mid;
      else
        hi = mid - 1;
    }
    return lo;
  }

  /// Binary search for the last time-signature event with `event.beat <= b`.
  private size_t findTimeSigIndexForBeat(BeatPos b) const {
    size_t lo = 0;
    size_t hi = timeSigCount - 1;
    while (lo < hi) {
      size_t mid = lo + (hi - lo + 1) / 2;
      if (timeSigEvents[mid].beat.value <= b.value + 1e-12)
        lo = mid;
      else
        hi = mid - 1;
    }
    return lo;
  }

  /// Binary search for the last time-signature event with `timeSigStartBar[i] <= bar`.
  private size_t findTimeSigIndexForBar(int bar) const {
    size_t lo = 0;
    size_t hi = timeSigCount - 1;
    while (lo < hi) {
      size_t mid = lo + (hi - lo + 1) / 2;
      if (timeSigStartBar[mid] <= bar)
        lo = mid;
      else
        hi = mid - 1;
    }
    return lo;
  }

  double bpmAtBeat(BeatPos b) const {
    if (tempoCount == 0)
      return 120.0;
    if (b.value <= tempoEvents[0].beat.value)
      return tempoEvents[0].bpm;
    size_t i = findTempoIndexForBeat(b);
    if (i + 1 >= tempoCount || !tempoEvents[i].is_ramp)
      return tempoEvents[i].bpm;
    double db = tempoEvents[i + 1].beat.value - tempoEvents[i].beat.value;
    if (db <= 0.0)
      return tempoEvents[i].bpm;
    double frac = (b.value - tempoEvents[i].beat.value) / db;
    return tempoEvents[i].bpm + frac * (tempoEvents[i + 1].bpm - tempoEvents[i]
        .bpm);
  }

  Seconds beatToSeconds(BeatPos b) const {
    if (tempoCount == 0)
      return Seconds(b.value * 60.0 / 120.0);
    if (b.value <= tempoEvents[0].beat.value)
      return Seconds(b.value * 60.0 / tempoEvents[0].bpm);
    size_t i = findTempoIndexForBeat(b);
    double u = b.value - tempoEvents[i].beat.value;
    if (i + 1 < tempoCount) {
      double db = tempoEvents[i + 1].beat.value - tempoEvents[i].beat.value;
      return Seconds(tempoStartSec[i] + segmentBeatToSec(u, db,
          tempoEvents[i].bpm, tempoEvents[i + 1].bpm, tempoEvents[i].is_ramp));
    }
    return Seconds(tempoStartSec[i] + u * 60.0 / tempoEvents[i].bpm);
  }

  BeatPos secondsToBeat(Seconds s) const {
    if (tempoCount == 0)
      return BeatPos(s.value * 120.0 / 60.0);
    if (s.value <= tempoStartSec[0])
      return BeatPos(s.value * tempoEvents[0].bpm / 60.0);
    size_t i = findTempoIndexForSec(s);
    double dt = s.value - tempoStartSec[i];
    if (i + 1 < tempoCount) {
      double db = tempoEvents[i + 1].beat.value - tempoEvents[i].beat.value;
      return BeatPos(tempoEvents[i].beat.value + segmentSecToBeat(dt, db,
          tempoEvents[i].bpm, tempoEvents[i + 1].bpm, tempoEvents[i].is_ramp));
    }
    return BeatPos(tempoEvents[i].beat.value + dt * tempoEvents[i].bpm / 60.0);
  }

  SamplePos beatToSample(BeatPos b, double sampleRate) const {
    return SamplePos(beatToSeconds(b).value * sampleRate);
  }

  BeatPos sampleToBeat(SamplePos s, double sampleRate) const {
    if (sampleRate <= 0.0)
      return BeatPos(0.0);
    return secondsToBeat(Seconds(s.value / sampleRate));
  }

  BarBeatPos beatToBarBeat(BeatPos b) const {
    if (timeSigCount == 0) {
      int bar = cast(int)(b.value / 4.0) + 1;
      double rem = b.value - cast(double)(bar - 1) * 4.0;
      return BarBeatPos(bar, rem, 4, 4);
    }
    size_t i = findTimeSigIndexForBeat(b);
    const ref ts = timeSigEvents[i];
    double unitBeats = 4.0 / cast(double)ts.denom;
    double barLen = cast(double)ts.num * unitBeats;
    double localBeats = b.value - ts.beat.value;
    if (localBeats < 0.0)
      localBeats = 0.0;
    int barsOffset = cast(int)(localBeats / barLen + 1e-12);
    double remQuarterNotes = localBeats - cast(double)barsOffset * barLen;
    if (remQuarterNotes < 0.0)
      remQuarterNotes = 0.0;
    return BarBeatPos(timeSigStartBar[i] + barsOffset, remQuarterNotes / unitBeats,
        ts.num, ts.denom);
  }

  BeatPos barBeatToBeat(int bar, double beatInBar) const {
    if (bar < 1)
      bar = 1;
    if (timeSigCount == 0) {
      return BeatPos(cast(double)(bar - 1) * 4.0 + beatInBar);
    }
    size_t i = findTimeSigIndexForBar(bar);
    const ref ts = timeSigEvents[i];
    double unitBeats = 4.0 / cast(double)ts.denom;
    double barLen = cast(double)ts.num * unitBeats;
    int barsOffset = bar - timeSigStartBar[i];
    return BeatPos(ts.beat.value + cast(double)barsOffset * barLen + beatInBar * unitBeats);
  }
}

// C ABI bridge for C++ engine integration.
extern (C) @nogc nothrow {
  TempoSequence* d_tempo_seq_create(double defaultBpm, int num, int denom) {
    auto seq = cast(TempoSequence*)malloc(TempoSequence.sizeof);
    if (seq !is null) {
      *seq = TempoSequence.init;
      seq.reset(defaultBpm, num, denom);
    }
    return seq;
  }

  void d_tempo_seq_destroy(TempoSequence* seq) {
    if (seq !is null) {
      free(seq);
    }
  }

  void d_tempo_seq_reset(TempoSequence* seq, double defaultBpm, int num, int denom) {
    if (seq !is null)
      seq.reset(defaultBpm, num, denom);
  }

  void d_tempo_seq_clear_tempo(TempoSequence* seq) {
    if (seq !is null)
      seq.clearTempoEvents();
  }

  void d_tempo_seq_clear_time_sig(TempoSequence* seq) {
    if (seq !is null)
      seq.clearTimeSigEvents();
  }

  bool d_tempo_seq_add_tempo(TempoSequence* seq, double beat, double bpm, bool isRamp) {
    if (seq is null)
      return false;
    return seq.addTempoEvent(BeatPos(beat), bpm, isRamp);
  }

  bool d_tempo_seq_add_time_sig(TempoSequence* seq, double beat, int num, int denom) {
    if (seq is null)
      return false;
    return seq.addTimeSigEvent(BeatPos(beat), num, denom);
  }

  size_t d_tempo_seq_tempo_count(const(TempoSequence)* seq) {
    return seq is null ? 0 : seq.tempoCount;
  }

  bool d_tempo_seq_get_tempo(const(TempoSequence)* seq, size_t idx,
      double* outBeat, double* outBpm, bool* outIsRamp) {
    if (seq is null || idx >= seq.tempoCount)
      return false;
    if (outBeat !is null)
      *outBeat = seq.tempoEvents[idx].beat.value;
    if (outBpm !is null)
      *outBpm = seq.tempoEvents[idx].bpm;
    if (outIsRamp !is null)
      *outIsRamp = seq.tempoEvents[idx].is_ramp;
    return true;
  }

  size_t d_tempo_seq_time_sig_count(const(TempoSequence)* seq) {
    return seq is null ? 0 : seq.timeSigCount;
  }

  bool d_tempo_seq_get_time_sig(const(TempoSequence)* seq, size_t idx,
      double* outBeat, int* outNum, int* outDenom) {
    if (seq is null || idx >= seq.timeSigCount)
      return false;
    if (outBeat !is null)
      *outBeat = seq.timeSigEvents[idx].beat.value;
    if (outNum !is null)
      *outNum = seq.timeSigEvents[idx].num;
    if (outDenom !is null)
      *outDenom = seq.timeSigEvents[idx].denom;
    return true;
  }

  double d_tempo_seq_bpm_at_beat(const(TempoSequence)* seq, double beat) {
    return seq is null ? 120.0 : seq.bpmAtBeat(BeatPos(beat));
  }

  double d_tempo_seq_beat_to_sec(const(TempoSequence)* seq, double beat) {
    return seq is null ? 0.0 : seq.beatToSeconds(BeatPos(beat)).value;
  }

  double d_tempo_seq_sec_to_beat(const(TempoSequence)* seq, double sec) {
    return seq is null ? 0.0 : seq.secondsToBeat(Seconds(sec)).value;
  }

  double d_tempo_seq_beat_to_sample(const(TempoSequence)* seq, double beat, double sampleRate) {
    return seq is null ? 0.0 : seq.beatToSample(BeatPos(beat), sampleRate).value;
  }

  double d_tempo_seq_sample_to_beat(const(TempoSequence)* seq, double sample, double sampleRate) {
    return seq is null ? 0.0 : seq.sampleToBeat(SamplePos(sample), sampleRate)
      .value;
  }

  void d_tempo_seq_beat_to_bar_beat(const(TempoSequence)* seq, double beat,
      int* outBar, double* outBeatInBar, int* outNum, int* outDenom) {
    if (seq is null)
      return;
    auto bb = seq.beatToBarBeat(BeatPos(beat));
    if (outBar !is null)
      *outBar = bb.bar;
    if (outBeatInBar !is null)
      *outBeatInBar = bb.beatInBar;
    if (outNum !is null)
      *outNum = bb.num;
    if (outDenom !is null)
      *outDenom = bb.denom;
  }

  double d_tempo_seq_bar_beat_to_beat(const(TempoSequence)* seq, int bar, double beatInBar) {
    return seq is null ? 0.0 : seq.barBeatToBeat(bar, beatInBar).value;
  }
}

version (unittest) {
  @nogc nothrow unittest {
    // Compile-time type safety: distinct types cannot be mixed implicitly.
    static assert(!__traits(compiles, { BeatPos b = SamplePos(10.0); }));
    static assert(!__traits(compiles, { Seconds s = BeatPos(1.0); }));
    static assert(!__traits(compiles, { BeatPos b = BeatPos(1.0) + Seconds(1.0); }));
    static assert(!__traits(compiles, { bool eq = (BeatPos(1.0) == Seconds(1.0)); }));
    static assert(__traits(compiles, {
        BeatPos b = BeatPos(1.0) + BeatDuration(2.0);
      }));

    TempoSequence seq;
    seq.reset(120.0, 3, 4);
    // Stepped 120 -> 140 at beat 4, linear ramp 140 -> 90 from beat 8 to beat 16,
    // linear ramp 90 -> 180 from beat 16 to beat 24, stepped 100 at beat 28.
    assert(seq.addTempoEvent(BeatPos(4.0), 140.0, false));
    assert(seq.addTempoEvent(BeatPos(8.0), 140.0, true));
    assert(seq.addTempoEvent(BeatPos(16.0), 90.0, true));
    assert(seq.addTempoEvent(BeatPos(24.0), 180.0, false));
    assert(seq.addTempoEvent(BeatPos(28.0), 100.0, false));

    // Time signature changes: 3/4 at beat 0 -> 4/4 at beat 3 -> 7/8 at beat 7
    assert(seq.addTimeSigEvent(BeatPos(3.0), 4, 4));
    assert(seq.addTimeSigEvent(BeatPos(7.0), 7, 8));

    // Mandatory verification: sampleToBeat(beatToSample(b)) == b within < 1e-6 beats
    const double sr = 48000.0;
    for (int i = 0; i <= 400; ++i) {
      BeatPos b = BeatPos(i * 0.1);
      SamplePos s = seq.beatToSample(b, sr);
      BeatPos rt = seq.sampleToBeat(s, sr);
      assert(fabs(rt.value - b.value) < 1e-6);
    }

    // Verify meter transitions: 3/4 (bar 1: 0..3), 4/4 (bar 2: 3..7), 7/8 (bar 3: 7..10.5, bar 4: 10.5..14)
    auto bb1 = seq.beatToBarBeat(BeatPos(2.0));
    assert(bb1.bar == 1 && fabs(bb1.beatInBar - 2.0) < 1e-6 && bb1.num == 3 && bb1
        .denom == 4);

    auto bb2 = seq.beatToBarBeat(BeatPos(3.0));
    assert(bb2.bar == 2 && fabs(bb2.beatInBar - 0.0) < 1e-6 && bb2.num == 4 && bb2
        .denom == 4);

    auto bb3 = seq.beatToBarBeat(BeatPos(7.0));
    assert(bb3.bar == 3 && fabs(bb3.beatInBar - 0.0) < 1e-6 && bb3.num == 7 && bb3
        .denom == 8);

    auto bb3_6 = seq.beatToBarBeat(BeatPos(10.0));
    assert(bb3_6.bar == 3 && fabs(bb3_6.beatInBar - 6.0) < 1e-6 && bb3_6.num == 7 && bb3_6
        .denom == 8);

    auto bb4 = seq.beatToBarBeat(BeatPos(10.5));
    assert(bb4.bar == 4 && fabs(bb4.beatInBar - 0.0) < 1e-6 && bb4.num == 7 && bb4
        .denom == 8);

    // Round-trip barBeatToBeat
    assert(fabs(seq.barBeatToBeat(3, 6.0).value - 10.0) < 1e-6);
    assert(fabs(seq.barBeatToBeat(4, 0.0).value - 10.5) < 1e-6);
  }
}
