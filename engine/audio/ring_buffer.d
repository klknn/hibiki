module engine.audio.ring_buffer;

import core.atomic : atomicLoad, atomicStore, MemoryOrder;
import core.stdc.stdlib : calloc, free;

/// Lock-free Single-Producer Single-Consumer (SPSC) audio ring buffer (@nogc nothrow).
/// Safe for real-time audio callbacks when one thread writes and one thread reads.
struct AudioRingBuffer {
  private float* buffer_ = null;
  private size_t capacity_ = 0;
  private shared size_t readPtr_ = 0;
  private shared size_t writePtr_ = 0;

  /// Allocates backing storage for `capacity` samples (minimum 2048).
  bool initialize(size_t capacity) @nogc nothrow @trusted {
    destroy();
    if (capacity < 2048) {
      capacity = 2048;
    }
    buffer_ = cast(float*)calloc(capacity, float.sizeof);
    if (buffer_ is null) {
      return false;
    }
    capacity_ = capacity;
    atomicStore!(MemoryOrder.rel)(readPtr_, 0);
    atomicStore!(MemoryOrder.rel)(writePtr_, 0);
    return true;
  }

  /// Frees the backing storage.
  void destroy() @nogc nothrow @trusted {
    if (buffer_ !is null) {
      free(buffer_);
      buffer_ = null;
    }
    capacity_ = 0;
    atomicStore!(MemoryOrder.rel)(readPtr_, 0);
    atomicStore!(MemoryOrder.rel)(writePtr_, 0);
  }

  /// Resets read/write pointers to empty without freeing backing storage.
  void reset() @nogc nothrow @trusted {
    atomicStore!(MemoryOrder.rel)(readPtr_, 0);
    atomicStore!(MemoryOrder.rel)(writePtr_, 0);
  }

  /// Returns the total capacity in samples.
  size_t capacity() const @nogc nothrow pure @safe {
    return capacity_;
  }

  /// Returns the number of samples available to read.
  size_t availableRead() const @nogc nothrow @trusted {
    if (capacity_ == 0)
      return 0;
    const size_t r = atomicLoad!(MemoryOrder.acq)(readPtr_);
    const size_t w = atomicLoad!(MemoryOrder.acq)(writePtr_);
    return (w >= r) ? (w - r) : (capacity_ - r + w);
  }

  /// Returns the number of samples that can be written without overflowing.
  size_t availableWrite() const @nogc nothrow @trusted {
    if (capacity_ == 0)
      return 0;
    return capacity_ - availableRead() - 1;
  }

  /// Writes up to `data.length` samples into the ring buffer. Returns samples written.
  size_t write(const(float)[] data) @nogc nothrow @trusted {
    if (buffer_ is null || capacity_ == 0 || data.length == 0)
      return 0;
    const size_t avail = availableWrite();
    const size_t count = data.length < avail ? data.length : avail;
    size_t w = atomicLoad!(MemoryOrder.raw)(writePtr_);
    foreach (i; 0 .. count) {
      buffer_[w] = data[i];
      w = (w + 1 == capacity_) ? 0 : (w + 1);
    }
    atomicStore!(MemoryOrder.rel)(writePtr_, w);
    return count;
  }

  /// Reads up to `outData.length` samples from the ring buffer. Returns samples read.
  size_t read(float[] outData) @nogc nothrow @trusted {
    if (buffer_ is null || capacity_ == 0 || outData.length == 0)
      return 0;
    const size_t avail = availableRead();
    const size_t count = outData.length < avail ? outData.length : avail;
    size_t r = atomicLoad!(MemoryOrder.raw)(readPtr_);
    foreach (i; 0 .. count) {
      outData[i] = buffer_[r];
      r = (r + 1 == capacity_) ? 0 : (r + 1);
    }
    atomicStore!(MemoryOrder.rel)(readPtr_, r);
    return count;
  }

  /// Reads `numFrames` interleaved stereo frames into separate `outL` and `outR` buffers.
  /// Zero-fills `outL` / `outR` on underflow and returns false.
  bool readDeinterleavedStereo(float[] outL, float[] outR) @nogc nothrow @trusted {
    const size_t frames = outL.length < outR.length ? outL.length : outR.length;
    const size_t needed = frames * 2;
    if (buffer_ is null || availableRead() < needed) {
      outL[0 .. frames] = 0.0f;
      outR[0 .. frames] = 0.0f;
      return false;
    }
    size_t r = atomicLoad!(MemoryOrder.raw)(readPtr_);
    foreach (i; 0 .. frames) {
      outL[i] = buffer_[r];
      r = (r + 1 == capacity_) ? 0 : (r + 1);
      outR[i] = buffer_[r];
      r = (r + 1 == capacity_) ? 0 : (r + 1);
    }
    atomicStore!(MemoryOrder.rel)(readPtr_, r);
    return true;
  }
}

extern (C) {
  /// Creates a heap-allocated `AudioRingBuffer` for C++ backends.
  AudioRingBuffer* d_ring_buffer_create(size_t capacity) @nogc nothrow {
    auto rb = cast(AudioRingBuffer*)calloc(1, AudioRingBuffer.sizeof);
    if (rb is null)
      return null;
    if (!rb.initialize(capacity)) {
      free(rb);
      return null;
    }
    return rb;
  }

  /// Destroys a `AudioRingBuffer` created by `d_ring_buffer_create`.
  void d_ring_buffer_destroy(AudioRingBuffer* rb) @nogc nothrow {
    if (rb !is null) {
      rb.destroy();
      free(rb);
    }
  }

  size_t d_ring_buffer_available_read(const(AudioRingBuffer)* rb) @nogc nothrow {
    return rb ? rb.availableRead() : 0;
  }

  size_t d_ring_buffer_available_write(const(AudioRingBuffer)* rb) @nogc nothrow {
    return rb ? rb.availableWrite() : 0;
  }

  size_t d_ring_buffer_write(AudioRingBuffer* rb, const(float)* data, size_t count) @nogc nothrow {
    if (!rb || !data || count == 0)
      return 0;
    return rb.write(data[0 .. count]);
  }

  size_t d_ring_buffer_read(AudioRingBuffer* rb, float* outData, size_t count) @nogc nothrow {
    if (!rb || !outData || count == 0)
      return 0;
    return rb.read(outData[0 .. count]);
  }

  bool d_ring_buffer_read_stereo(AudioRingBuffer* rb, float* outL, float* outR, size_t numFrames) @nogc nothrow {
    if (!rb || !outL || !outR || numFrames == 0)
      return false;
    return rb.readDeinterleavedStereo(outL[0 .. numFrames], outR[0 .. numFrames]);
  }
}

/// Event kinds transported over the wait-free SPSC real-time control queue
/// from IPC/UI threads to the real-time audio callback.
enum RtControlEventType : uint {
  PARAM_UPDATE = 0, // Real-time plugin parameter change
  TRACK_GAIN_PAN = 1, // Track volume/pan/mute/solo update
  TRACK_EQ_SEP = 2, // Track 3-band EQ / stereo separation update
  TRANSPORT_CMD = 3, // Play / stop / seek / BPM / loop command
  LIVE_MIDI_NOTE = 4, // Virtual keyboard / live MIDI NoteOn/NoteOff
  PANIC = 5, // All-notes-off panic across tracks or specific track
  PLUGIN_BYPASS_MIX = 6, // Per-plugin bypass / wet-dry mix update
}

/// Transport sub-actions for `RtControlEventType.TRANSPORT_CMD`.
enum RtTransportAction : uint {
  PLAY = 0,
  STOP = 1,
  SEEK = 2,
  SET_BPM = 3,
  SET_LOOP = 4,
  SET_MASTER_VOL = 5,
  SET_MASTER_PITCH = 6,
}

/// Fixed-size 32-byte POD message for wait-free SPSC control queue.
extern (C) struct RtControlEvent {
  RtControlEventType type = RtControlEventType.PARAM_UPDATE;
  int trackIndex = 0;
  int pluginIndex = 0;
  uint paramId = 0; // Or RtTransportAction / MIDI channel+pitch packed
  double value0 = 0.0; // Primary value (normalized param, seek sec, BPM, loop start)
  float value1 = 0.0f; // Secondary value (pan, velocity, eqMid, loop end)
  float value2 = 0.0f; // Tertiary value (eqHigh, stereoSep, flags)
}

/// Generic `@nogc` `-betterC`-compatible wait-free Single-Producer Single-Consumer
/// (SPSC) ring buffer for fixed-size POD structs (`T`).
struct SpscQueue(T) {
  private T* buffer_ = null;
  private size_t capacity_ = 0;
  private shared size_t readPtr_ = 0;
  private shared size_t writePtr_ = 0;

  /// Allocates backing storage for `capacity` elements (minimum 16).
  bool initialize(size_t capacity) @nogc nothrow @trusted {
    destroy();
    if (capacity < 16) {
      capacity = 16;
    }
    buffer_ = cast(T*)calloc(capacity, T.sizeof);
    if (buffer_ is null) {
      return false;
    }
    capacity_ = capacity;
    atomicStore!(MemoryOrder.rel)(readPtr_, 0);
    atomicStore!(MemoryOrder.rel)(writePtr_, 0);
    return true;
  }

  /// Frees the backing storage.
  void destroy() @nogc nothrow @trusted {
    if (buffer_ !is null) {
      free(buffer_);
      buffer_ = null;
    }
    capacity_ = 0;
    atomicStore!(MemoryOrder.rel)(readPtr_, 0);
    atomicStore!(MemoryOrder.rel)(writePtr_, 0);
  }

  /// Resets read/write pointers to empty without freeing backing storage.
  void reset() @nogc nothrow @trusted {
    atomicStore!(MemoryOrder.rel)(readPtr_, 0);
    atomicStore!(MemoryOrder.rel)(writePtr_, 0);
  }

  /// Returns total slot capacity (usable items = capacity - 1).
  size_t capacity() const @nogc nothrow pure @safe {
    return capacity_;
  }

  /// Returns number of queued items ready to pop.
  size_t availableRead() const @nogc nothrow @trusted {
    if (capacity_ == 0)
      return 0;
    const size_t r = atomicLoad!(MemoryOrder.acq)(readPtr_);
    const size_t w = atomicLoad!(MemoryOrder.acq)(writePtr_);
    return (w >= r) ? (w - r) : (capacity_ - r + w);
  }

  /// Returns number of items that can be pushed without overflowing.
  size_t availableWrite() const @nogc nothrow @trusted {
    if (capacity_ == 0)
      return 0;
    return capacity_ - availableRead() - 1;
  }

  /// Wait-free single-element push (producer thread only). Returns false if full.
  bool push(const ref T item) @nogc nothrow @trusted {
    if (buffer_ is null || capacity_ == 0)
      return false;
    const size_t w = atomicLoad!(MemoryOrder.raw)(writePtr_);
    const size_t r = atomicLoad!(MemoryOrder.acq)(readPtr_);
    const size_t nextW = (w + 1 == capacity_) ? 0 : (w + 1);
    if (nextW == r)
      return false;
    buffer_[w] = item;
    atomicStore!(MemoryOrder.rel)(writePtr_, nextW);
    return true;
  }

  /// Wait-free single-element pop (consumer thread only). Returns false if empty.
  bool pop(out T outItem) @nogc nothrow @trusted {
    if (buffer_ is null || capacity_ == 0)
      return false;
    const size_t r = atomicLoad!(MemoryOrder.raw)(readPtr_);
    const size_t w = atomicLoad!(MemoryOrder.acq)(writePtr_);
    if (r == w)
      return false;
    outItem = buffer_[r];
    const size_t nextR = (r + 1 == capacity_) ? 0 : (r + 1);
    atomicStore!(MemoryOrder.rel)(readPtr_, nextR);
    return true;
  }

  /// Wait-free batch pop of up to `outBatch.length` items. Returns count popped.
  size_t popBatch(T[] outBatch) @nogc nothrow @trusted {
    if (buffer_ is null || capacity_ == 0 || outBatch.length == 0)
      return 0;
    const size_t avail = availableRead();
    const size_t count = outBatch.length < avail ? outBatch.length : avail;
    size_t r = atomicLoad!(MemoryOrder.raw)(readPtr_);
    foreach (i; 0 .. count) {
      outBatch[i] = buffer_[r];
      r = (r + 1 == capacity_) ? 0 : (r + 1);
    }
    atomicStore!(MemoryOrder.rel)(readPtr_, r);
    return count;
  }

  /// Clears all pending items (consumer thread only).
  void clear() @nogc nothrow @trusted {
    const size_t w = atomicLoad!(MemoryOrder.acq)(writePtr_);
    atomicStore!(MemoryOrder.rel)(readPtr_, w);
  }
}

alias RtControlQueue = SpscQueue!RtControlEvent;

extern (C) {
  /// Creates a heap-allocated `RtControlQueue` for C++ IPC/audio thread interop.
  RtControlQueue* d_control_queue_create(size_t capacity) @nogc nothrow {
    auto q = cast(RtControlQueue*)calloc(1, RtControlQueue.sizeof);
    if (q is null)
      return null;
    if (!q.initialize(capacity)) {
      free(q);
      return null;
    }
    return q;
  }

  /// Destroys a `RtControlQueue` created by `d_control_queue_create`.
  void d_control_queue_destroy(RtControlQueue* q) @nogc nothrow {
    if (q !is null) {
      q.destroy();
      free(q);
    }
  }

  size_t d_control_queue_available_read(const(RtControlQueue)* q) @nogc nothrow {
    return q ? q.availableRead() : 0;
  }

  size_t d_control_queue_available_write(const(RtControlQueue)* q) @nogc nothrow {
    return q ? q.availableWrite() : 0;
  }

  bool d_control_queue_push(RtControlQueue* q, const(RtControlEvent)* ev) @nogc nothrow {
    if (!q || !ev)
      return false;
    return q.push(*ev);
  }

  bool d_control_queue_pop(RtControlQueue* q, RtControlEvent* outEv) @nogc nothrow {
    if (!q || !outEv)
      return false;
    RtControlEvent tmp;
    if (!q.pop(tmp))
      return false;
    *outEv = tmp;
    return true;
  }

  size_t d_control_queue_pop_batch(RtControlQueue* q, RtControlEvent* outBuf, size_t maxEvents) @nogc nothrow {
    if (!q || !outBuf || maxEvents == 0)
      return 0;
    return q.popBatch(outBuf[0 .. maxEvents]);
  }

  void d_control_queue_clear(RtControlQueue* q) @nogc nothrow {
    if (q !is null)
      q.clear();
  }
}

unittest {
  AudioRingBuffer rb;
  assert(rb.initialize(2048));
  scope (exit)
    rb.destroy();

  assert(rb.capacity() == 2048);
  assert(rb.availableRead() == 0);
  assert(rb.availableWrite() == 2047);

  float[1024] src;
  foreach (i; 0 .. 1024) {
    src[i] = cast(float)i;
  }
  assert(rb.write(src[]) == 1024);
  assert(rb.availableRead() == 1024);

  float[512] dst;
  assert(rb.read(dst[]) == 512);
  assert(dst[0] == 0.0f && dst[511] == 511.0f);

  // Force wrap-around past 2048 boundary
  assert(rb.write(src[]) == 1024);
  assert(rb.availableRead() == 1536);

  float[512] outL, outR;
  assert(rb.readDeinterleavedStereo(outL[], outR[]));
  assert(outL[0] == 512.0f && outR[0] == 513.0f);
  assert(outL[511] == 510.0f && outR[511] == 511.0f);

  // Underflow zero-fills outputs
  assert(!rb.readDeinterleavedStereo(outL[], outR[]));
  assert(outL[0] == 0.0f && outR[0] == 0.0f);

  // Test Wait-Free SPSC RtControlQueue (@nogc -betterC compatible)
  RtControlQueue cq;
  assert(cq.initialize(32));
  scope (exit)
    cq.destroy();

  assert(cq.capacity() == 32);
  assert(cq.availableRead() == 0);
  assert(cq.availableWrite() == 31);

  // 1. Parameter update, transport command, and live MIDI note round-trip
  RtControlEvent evParam;
  evParam.type = RtControlEventType.PARAM_UPDATE;
  evParam.trackIndex = 2;
  evParam.pluginIndex = 1;
  evParam.paramId = 9;
  evParam.value0 = 0.75;
  assert(cq.push(evParam));

  RtControlEvent evTrans;
  evTrans.type = RtControlEventType.TRANSPORT_CMD;
  evTrans.paramId = RtTransportAction.SET_BPM;
  evTrans.value0 = 140.0;
  assert(cq.push(evTrans));

  RtControlEvent evMidi;
  evMidi.type = RtControlEventType.LIVE_MIDI_NOTE;
  evMidi.trackIndex = 100;
  evMidi.paramId = (1u << 16) | 60u; // noteOn=1, pitch=60
  evMidi.value1 = 0.85f; // velocity
  evMidi.value2 = -0.25f; // pan
  assert(cq.push(evMidi));

  assert(cq.availableRead() == 3);
  assert(cq.availableWrite() == 28);

  RtControlEvent popped;
  assert(cq.pop(popped));
  assert(popped.type == RtControlEventType.PARAM_UPDATE);
  assert(popped.trackIndex == 2 && popped.pluginIndex == 1 && popped.paramId == 9);
  assert(popped.value0 == 0.75);

  RtControlEvent[4] batch;
  assert(cq.popBatch(batch[]) == 2);
  assert(batch[0].type == RtControlEventType.TRANSPORT_CMD);
  assert(batch[0].paramId == RtTransportAction.SET_BPM && batch[0].value0 == 140.0);
  assert(batch[1].type == RtControlEventType.LIVE_MIDI_NOTE);
  assert(batch[1].trackIndex == 100 && batch[1].value1 == 0.85f);

  // Empty pop returns false
  assert(!cq.pop(popped));

  // 2. Wrap-around and full queue saturation check
  foreach (k; 0 .. 31) {
    RtControlEvent e;
    e.type = RtControlEventType.PARAM_UPDATE;
    e.paramId = cast(uint)k;
    e.value0 = cast(double)k * 0.01;
    assert(cq.push(e));
  }
  assert(cq.availableWrite() == 0);
  RtControlEvent overflowEv;
  assert(!cq.push(overflowEv)); // Must reject without overwriting unread items

  foreach (k; 0 .. 31) {
    assert(cq.pop(popped));
    assert(popped.paramId == cast(uint)k);
  }
  assert(cq.availableRead() == 0);
}
