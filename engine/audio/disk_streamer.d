module engine.audio.disk_streamer;

import core.atomic : atomicFetchAdd, atomicLoad, atomicStore, MemoryOrder;
import core.stdc.stdio : FILE, fclose, fopen, fread, fseek, SEEK_SET;
import core.stdc.stdlib : calloc, free, malloc;
import engine.audio.ring_buffer : AudioRingBuffer;
import engine.core.audio_file : d_decode_wav_samples, d_inspect_wav_bytes, WAV_OK;

/// Files strictly smaller than 4 MB stay resident in RAM for zero-latency triggering.
enum size_t RAM_RESIDENT_THRESHOLD_BYTES = 4 * 1024 * 1024;

/// Default lookahead duration for async disk streaming (3 seconds).
enum double DEFAULT_LOOKAHEAD_SEC = 3.0;

/// Streaming audio reader supporting RAM-resident short clips and
/// lock-free SPSC ring-buffered async disk streaming for long clips / stems.
struct DiskAudioStream {
  // File metadata
  int channels = 0;
  int sampleRate = 0;
  int bitsPerSample = 0;
  int audioFormat = 0;
  long totalFrames = 0;
  size_t dataOffset = 0;
  size_t dataSize = 0;
  bool isOpen = false;
  bool isRamResident = false;

  // RAM-resident backing (for files < 4 MB)
  float* ramInterleaved = null;
  long ramReadFrame = 0;

  // Disk-streaming backing (for files >= 4 MB)
  FILE* fileHandle = null;
  AudioRingBuffer ringBuffer;
  ubyte* ioRawChunk = null;
  float* ioFloatChunk = null;
  float* ioStereoChunk = null;
  size_t ioChunkFrames = 4096;

  // I/O thread state
  long ioReadFrame = 0;

  // Loop & seek atomics (shared between audio/transport thread and I/O thread)
  shared int loopEnabled = 0;
  shared long loopStartFrame = 0;
  shared long loopEndFrame = 0;

  shared int seekPending = 0;
  shared long seekTargetFrame = 0;
  shared size_t seekGeneration = 0;
  shared size_t completedSeekGeneration = 0;
  shared int eofReached = 0;
  shared size_t underrunCount = 0;

@nogc nothrow:

  private size_t bytesPerFrame() const {
    return cast(size_t)channels * cast(size_t)(bitsPerSample / 8);
  }

  private long clampFrame(long f) const {
    if (f < 0)
      return 0;
    if (f > totalFrames)
      return totalFrames;
    return f;
  }

  private bool seekFileToFrame(long frame) {
    if (fileHandle is null)
      return false;
    long bytePos = cast(long)dataOffset + frame * cast(long)bytesPerFrame();
    return fseek(fileHandle, bytePos, SEEK_SET) == 0;
  }

  bool open(const(char)* path, double lookaheadSec = DEFAULT_LOOKAHEAD_SEC,
      bool forceStreaming = false) {
    close();
    if (path is null)
      return false;

    FILE* f = fopen(path, "rb");
    if (f is null)
      return false;

    // Read up to 64 KB header to locate 'fmt ' and 'data' chunks.
    enum size_t HEADER_READ_MAX = 65536;
    ubyte* hdr = cast(ubyte*)malloc(HEADER_READ_MAX);
    if (hdr is null) {
      fclose(f);
      return false;
    }
    size_t hdrLen = fread(hdr, 1, HEADER_READ_MAX, f);

    int ch = 0;
    int sr = 0;
    int bps = 0;
    int fmt = 0;
    int totalSamples = 0;
    size_t dOff = 0;
    size_t dSize = 0;
    int err = d_inspect_wav_bytes(hdr, hdrLen, &ch, &sr, &bps, &fmt,
        &totalSamples, &dOff, &dSize);
    free(hdr);

    if (err != WAV_OK || ch <= 0 || sr <= 0 || bps <= 0) {
      fclose(f);
      return false;
    }

    channels = ch;
    sampleRate = sr;
    bitsPerSample = bps;
    audioFormat = fmt;
    dataOffset = dOff;
    dataSize = dSize;
    totalFrames = cast(long)(dSize / (cast(size_t)ch * cast(size_t)(bps / 8)));

    atomicStore!(MemoryOrder.rel)(loopEnabled, 0);
    atomicStore!(MemoryOrder.rel)(loopStartFrame, 0);
    atomicStore!(MemoryOrder.rel)(loopEndFrame, totalFrames);
    atomicStore!(MemoryOrder.rel)(seekPending, 0);
    atomicStore!(MemoryOrder.rel)(seekTargetFrame, 0);
    atomicStore!(MemoryOrder.rel)(seekGeneration, 0);
    atomicStore!(MemoryOrder.rel)(completedSeekGeneration, 0);
    atomicStore!(MemoryOrder.rel)(eofReached, 0);
    atomicStore!(MemoryOrder.rel)(underrunCount, 0);

    if (!forceStreaming && dSize < RAM_RESIDENT_THRESHOLD_BYTES) {
      // Load entire short clip into RAM for zero-latency triggering.
      ubyte* rawBuf = cast(ubyte*)malloc(dSize > 0 ? dSize : 1);
      size_t totalSampleCount = cast(size_t)totalFrames * cast(size_t)ch;
      float* decBuf = cast(float*)malloc((totalSampleCount > 0 ? totalSampleCount : 1) * float
          .sizeof);
      ramInterleaved = cast(float*)malloc((totalFrames > 0 ?
          cast(size_t)totalFrames * 2 : 2) * float.sizeof);
      if (rawBuf is null || decBuf is null || ramInterleaved is null) {
        if (rawBuf !is null)
          free(rawBuf);
        if (decBuf !is null)
          free(decBuf);
        if (ramInterleaved !is null) {
          free(ramInterleaved);
          ramInterleaved = null;
        }
        fclose(f);
        return false;
      }

      fseek(f, cast(long)dOff, SEEK_SET);
      size_t got = fread(rawBuf, 1, dSize, f);
      fclose(f);

      d_decode_wav_samples(rawBuf, got, fmt, bps, cast(int)totalSampleCount, decBuf);
      free(rawBuf);

      for (long i = 0; i < totalFrames; ++i) {
        if (ch == 1) {
          float s = decBuf[i];
          ramInterleaved[i * 2] = s;
          ramInterleaved[i * 2 + 1] = s;
        } else {
          ramInterleaved[i * 2] = decBuf[i * ch];
          ramInterleaved[i * 2 + 1] = decBuf[i * ch + 1];
        }
      }
      free(decBuf);

      isRamResident = true;
      ramReadFrame = 0;
      isOpen = true;
      return true;
    }

    // Async Disk Streaming mode: allocate 2–4 sec lookahead SPSC ring buffer.
    if (lookaheadSec < 0.25)
      lookaheadSec = DEFAULT_LOOKAHEAD_SEC;
    size_t ringSamples = cast(size_t)(cast(double)sr * lookaheadSec) * 2;
    if (ringSamples < 16384)
      ringSamples = 16384;
    if (!ringBuffer.initialize(ringSamples)) {
      fclose(f);
      return false;
    }

    ioChunkFrames = 4096;
    size_t rawChunkBytes = ioChunkFrames * bytesPerFrame();
    ioRawChunk = cast(ubyte*)malloc(rawChunkBytes);
    ioFloatChunk = cast(float*)malloc(ioChunkFrames * cast(size_t)ch * float
        .sizeof);
    ioStereoChunk = cast(float*)malloc(ioChunkFrames * 2 * float.sizeof);
    if (ioRawChunk is null || ioFloatChunk is null || ioStereoChunk is null) {
      fclose(f);
      close();
      return false;
    }

    fileHandle = f;
    ioReadFrame = 0;
    seekFileToFrame(0);
    isRamResident = false;
    isOpen = true;
    return true;
  }

  void close() {
    if (fileHandle !is null) {
      fclose(fileHandle);
      fileHandle = null;
    }
    if (ramInterleaved !is null) {
      free(ramInterleaved);
      ramInterleaved = null;
    }
    if (ioRawChunk !is null) {
      free(ioRawChunk);
      ioRawChunk = null;
    }
    if (ioFloatChunk !is null) {
      free(ioFloatChunk);
      ioFloatChunk = null;
    }
    if (ioStereoChunk !is null) {
      free(ioStereoChunk);
      ioStereoChunk = null;
    }
    ringBuffer.destroy();
    isOpen = false;
    isRamResident = false;
    totalFrames = 0;
  }

  void setLoop(bool enabled, long startFrame, long endFrame) {
    long s = clampFrame(startFrame);
    long e = clampFrame(endFrame);
    if (e <= s)
      e = totalFrames;
    atomicStore!(MemoryOrder.rel)(loopStartFrame, s);
    atomicStore!(MemoryOrder.rel)(loopEndFrame, e);
    atomicStore!(MemoryOrder.rel)(loopEnabled, enabled ? 1 : 0);
  }

  size_t requestSeek(long targetFrame) {
    long clamped = clampFrame(targetFrame);
    if (isRamResident) {
      ramReadFrame = clamped;
      return atomicLoad!(MemoryOrder.acq)(seekGeneration);
    }
    atomicStore!(MemoryOrder.rel)(seekTargetFrame, clamped);
    size_t newGen = atomicFetchAdd!(MemoryOrder.acq_rel)(seekGeneration, 1) + 1;
    atomicStore!(MemoryOrder.rel)(seekPending, 1);
    return newGen;
  }

  /// Called exclusively by the background I/O thread (or synchronously during open prefetch).
  /// Reads and decodes up to `maxFrames` from disk into the lock-free SPSC ring buffer,
  /// seamlessly handling seek prefetching and loop-boundary wraps.
  size_t pumpIO(size_t maxFrames) {
    if (!isOpen || isRamResident || fileHandle is null || totalFrames <= 0)
      return 0;

    // Handle pending seek request before pumping new frames.
    if (atomicLoad!(MemoryOrder.acq)(seekPending) != 0) {
      long target = atomicLoad!(MemoryOrder.acq)(seekTargetFrame);
      size_t gen = atomicLoad!(MemoryOrder.acq)(seekGeneration);
      ringBuffer.reset();
      ioReadFrame = clampFrame(target);
      seekFileToFrame(ioReadFrame);
      atomicStore!(MemoryOrder.rel)(eofReached, 0);
      atomicStore!(MemoryOrder.rel)(seekPending, 0);
      atomicStore!(MemoryOrder.rel)(completedSeekGeneration, gen);
    }

    size_t totalPumped = 0;
    const size_t bpf = bytesPerFrame();
    const bool looping = atomicLoad!(MemoryOrder.acq)(loopEnabled) != 0;
    const long lStart = atomicLoad!(MemoryOrder.acq)(loopStartFrame);
    const long lEnd = atomicLoad!(MemoryOrder.acq)(loopEndFrame);
    const long effectiveEnd = (looping && lEnd > lStart && lEnd <= totalFrames) ? lEnd : totalFrames;

    while (totalPumped < maxFrames) {
      // Abort early if a newer seek arrived while pumping.
      if (atomicLoad!(MemoryOrder.acq)(seekPending) != 0)
        break;

      const size_t availWriteFrames = ringBuffer.availableWrite() / 2;
      if (availWriteFrames == 0)
        break;

      if (ioReadFrame >= effectiveEnd) {
        if (looping && lStart < effectiveEnd) {
          ioReadFrame = lStart;
          seekFileToFrame(ioReadFrame);
        } else {
          atomicStore!(MemoryOrder.rel)(eofReached, 1);
          break;
        }
      }

      long framesUntilEnd = effectiveEnd - ioReadFrame;
      size_t toRead = maxFrames - totalPumped;
      if (toRead > availWriteFrames)
        toRead = availWriteFrames;
      if (toRead > ioChunkFrames)
        toRead = ioChunkFrames;
      if (cast(long)toRead > framesUntilEnd)
        toRead = cast(size_t)framesUntilEnd;
      if (toRead == 0)
        break;

      const size_t rawBytes = toRead * bpf;
      const size_t gotBytes = fread(ioRawChunk, 1, rawBytes, fileHandle);
      const size_t gotFrames = gotBytes / bpf;
      if (gotFrames == 0) {
        atomicStore!(MemoryOrder.rel)(eofReached, 1);
        break;
      }

      const int gotSamples = cast(int)(gotFrames * cast(size_t)channels);
      d_decode_wav_samples(ioRawChunk, gotBytes, audioFormat, bitsPerSample,
          gotSamples, ioFloatChunk);

      if (channels == 1) {
        for (size_t i = 0; i < gotFrames; ++i) {
          float v = ioFloatChunk[i];
          ioStereoChunk[i * 2] = v;
          ioStereoChunk[i * 2 + 1] = v;
        }
      } else {
        for (size_t i = 0; i < gotFrames; ++i) {
          ioStereoChunk[i * 2] = ioFloatChunk[i * channels];
          ioStereoChunk[i * 2 + 1] = ioFloatChunk[i * channels + 1];
        }
      }

      ringBuffer.write(ioStereoChunk[0 .. gotFrames * 2]);
      ioReadFrame += cast(long)gotFrames;
      totalPumped += gotFrames;
    }

    return totalPumped;
  }

  /// Real-time audio callback read (lock-free, @nogc, zero file I/O).
  bool readStereo(float* outL, float* outR, size_t numFrames) {
    if (!isOpen || outL is null || outR is null || numFrames == 0)
      return false;

    if (isRamResident) {
      const bool looping = atomicLoad!(MemoryOrder.acq)(loopEnabled) != 0;
      const long lStart = atomicLoad!(MemoryOrder.acq)(loopStartFrame);
      const long lEnd = atomicLoad!(MemoryOrder.acq)(loopEndFrame);
      const long effectiveEnd = (looping && lEnd > lStart && lEnd <= totalFrames) ? lEnd : totalFrames;
      for (size_t i = 0; i < numFrames; ++i) {
        if (ramReadFrame >= effectiveEnd) {
          if (looping && lStart < effectiveEnd) {
            ramReadFrame = lStart;
          } else {
            outL[i] = 0.0f;
            outR[i] = 0.0f;
            continue;
          }
        }
        outL[i] = ramInterleaved[ramReadFrame * 2];
        outR[i] = ramInterleaved[ramReadFrame * 2 + 1];
        ++ramReadFrame;
      }
      return true;
    }

    if (!ringBuffer.readDeinterleavedStereo(outL[0 .. numFrames], outR[0 .. numFrames])) {
      if (atomicLoad!(MemoryOrder.acq)(eofReached) == 0) {
        atomicFetchAdd!(MemoryOrder.acq_rel)(underrunCount, 1);
      }
      return false;
    }
    return true;
  }

  size_t getUnderrunCount() const {
    return atomicLoad!(MemoryOrder.acq)(underrunCount);
  }
}

extern (C) @nogc nothrow {
  DiskAudioStream* d_disk_stream_create() {
    return cast(DiskAudioStream*)calloc(1, DiskAudioStream.sizeof);
  }

  void d_disk_stream_destroy(DiskAudioStream* s) {
    if (s !is null) {
      s.close();
      free(s);
    }
  }

  bool d_disk_stream_open(DiskAudioStream* s, const(char)* path,
      double lookaheadSec, bool forceStreaming) {
    return s !is null && s.open(path, lookaheadSec, forceStreaming);
  }

  void d_disk_stream_close(DiskAudioStream* s) {
    if (s !is null)
      s.close();
  }

  bool d_disk_stream_is_ram_resident(const(DiskAudioStream)* s) {
    return s !is null && s.isRamResident;
  }

  int d_disk_stream_sample_rate(const(DiskAudioStream)* s) {
    return s !is null ? s.sampleRate : 0;
  }

  int d_disk_stream_channels(const(DiskAudioStream)* s) {
    return s !is null ? s.channels : 0;
  }

  long d_disk_stream_total_frames(const(DiskAudioStream)* s) {
    return s !is null ? s.totalFrames : 0;
  }

  void d_disk_stream_set_loop(DiskAudioStream* s, bool enabled, long startFrame, long endFrame) {
    if (s !is null)
      s.setLoop(enabled, startFrame, endFrame);
  }

  size_t d_disk_stream_request_seek(DiskAudioStream* s, long targetFrame) {
    return s !is null ? s.requestSeek(targetFrame) : 0;
  }

  size_t d_disk_stream_completed_seek_gen(const(DiskAudioStream)* s) {
    return s !is null ? atomicLoad!(MemoryOrder.acq)(s.completedSeekGeneration) : 0;
  }

  size_t d_disk_stream_pump_io(DiskAudioStream* s, size_t maxFrames) {
    return s !is null ? s.pumpIO(maxFrames) : 0;
  }

  bool d_disk_stream_read_stereo(DiskAudioStream* s, float* outL, float* outR, size_t numFrames) {
    return s !is null && s.readStereo(outL, outR, numFrames);
  }

  size_t d_disk_stream_available_frames(const(DiskAudioStream)* s) {
    if (s is null || !s.isOpen)
      return 0;
    if (s.isRamResident)
      return cast(size_t)(s.totalFrames > s.ramReadFrame ? s.totalFrames - s
          .ramReadFrame : 0);
    return s.ringBuffer.availableRead() / 2;
  }

  size_t d_disk_stream_underrun_count(const(DiskAudioStream)* s) {
    return s !is null ? s.getUnderrunCount() : 0;
  }
}

version (unittest) {
  import core.stdc.stdio : fwrite, remove;
  import engine.core.audio_file : d_encode_wav_pcm16;

  @nogc nothrow unittest {
    // 1. Write a small synthetic WAV (< 4 MB) and verify RAM-resident mode works.
    enum int sr = 44100;
    enum int frames = 1024;
    float[frames * 2] src;
    for (int i = 0; i < frames; ++i) {
      src[i * 2] = 0.5f;
      src[i * 2 + 1] = -0.25f;
    }
    ubyte[44] hdr;
    short[frames * 2] pcm;
    d_encode_wav_pcm16(src.ptr, frames * 2, 2, sr, hdr.ptr, pcm.ptr);

    const(char)* path = "/tmp/hibiki_disk_streamer_d_test.wav";
    FILE* f = fopen(path, "wb");
    assert(f !is null);
    fwrite(hdr.ptr, 1, 44, f);
    fwrite(pcm.ptr, short.sizeof, frames * 2, f);
    fclose(f);

    DiskAudioStream s;
    assert(s.open(path, 2.0, false));
    assert(s.isRamResident);
    float[512] outL;
    float[512] outR;
    assert(s.readStereo(outL.ptr, outR.ptr, 512));
    assert(outL[0] > 0.49f && outL[0] < 0.51f);
    assert(outR[0] < -0.24f && outR[0] > -0.26f);
    s.close();

    // 2. Force streaming mode with loop wrap and verify pumpIO + readStereo.
    assert(s.open(path, 2.0, true));
    assert(!s.isRamResident);
    s.setLoop(true, 0, frames);
    assert(s.pumpIO(4096) > 0);
    for (int blk = 0; blk < 6; ++blk) {
      assert(s.readStereo(outL.ptr, outR.ptr, 512));
      assert(outL[0] > 0.49f && outL[0] < 0.51f);
      assert(outR[0] < -0.24f && outR[0] > -0.26f);
    }
    assert(s.getUnderrunCount() == 0);
    s.close();
    remove(path);
  }
}
