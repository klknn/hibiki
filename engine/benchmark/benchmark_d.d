module engine.benchmark.benchmark_d;

import core.runtime : rt_init, rt_term;
import core.stdc.stdlib : calloc, free;
import dproto.proto : Arena, decodeProto, encodeProto;
import engine.audio.graph : AudioGraph, d_audio_graph_destroy, GraphBuilder,
  ParallelLevelExecutor;
import engine.core.biquad_filter : BiquadFilter;
import engine.core.history : HistoryManagerD;
import engine.core.math : constantPowerPan, dbToLinear;
import engine.effects.builtin_compressor : CompressorDspState, d_compressor_process;
import engine.playback_mixer : accumulateMix, applyTrackGainAndPan,
  processMasterOutput, TrackMixStrip;
import pb.commands : Request, TransportCmd;
import pb.core : Clip, ClipType, MidiEvent, Project, TimelineClip, Track;
import pb.notifications : Notification, PlayheadInfo;

private Request makeSampleRequest() @nogc nothrow pure @safe {
  Request req;
  TransportCmd t;
  t.action = TransportCmd.Action.ACTION_PLAY;
  req.transport.set(t);
  return req;
}

private Notification makeSampleNotification() @nogc nothrow pure @safe {
  Notification notif;
  PlayheadInfo phi;
  phi.position_sec = 12.5f;
  phi.bpm = 128.0f;
  phi.loop_enabled = true;
  phi.loop_start = 1.0f;
  phi.loop_end = 5.0f;
  notif.playhead_info.set(phi);
  return notif;
}

private Project makeSampleProject() @safe {
  Project proj;
  proj.bpm = 128.0f;
  proj.playhead_sec = 16.0f;
  proj.tracks = new Track[](8);
  foreach (t; 0 .. 8) {
    Track track;
    track.track_index = cast(uint)t;
    track.name = "Track";
    track.timeline_clips = new TimelineClip[](4);
    foreach (c; 0 .. 4) {
      TimelineClip tc;
      tc.clip_index = cast(uint)c;
      tc.start_time_sec = c * 4.0f;
      tc.duration_beats = 4.0f;
      Clip clip;
      clip.type = ClipType.CLIP_TYPE_MIDI;
      clip.name = "Midi Clip";
      clip.midi_events = new MidiEvent[](16);
      foreach (m; 0 .. 16) {
        MidiEvent ev;
        ev.tick = m * 120;
        ev.pitch = cast(uint)(60 + (m % 12));
        ev.duration_ticks = 100;
        ev.velocity = 100;
        clip.midi_events[m] = ev;
      }
      tc.clip = clip;
      track.timeline_clips[c] = tc;
    }
    proj.tracks[t] = track;
  }
  return proj;
}

extern (C) {
  int d_bench_init() {
    return rt_init();
  }

  int d_bench_term() {
    return rt_term();
  }

  // 1. Protobuf Request encode / decode (loop in D, pre-built message, reused Arena)
  int d_bench_encode_request_once(ubyte* outBuf, int capacity) @nogc nothrow {
    Request req = makeSampleRequest();
    return cast(int)encodeProto(req, outBuf[0 .. capacity]);
  }

  ulong d_bench_encode_request_loop(ubyte* outBuf, int capacity, int iterations) @nogc nothrow {
    Request req = makeSampleRequest();
    ubyte[] buf = outBuf[0 .. capacity];
    ulong checksum = 0;
    foreach (_; 0 .. iterations) {
      size_t written = encodeProto(req, buf);
      checksum += written + buf[0];
    }
    return checksum;
  }

  ulong d_bench_decode_request_loop(const(ubyte)* inData, int len, int iterations) @nogc nothrow {
    if (!inData || len <= 0)
      return 0;
    const(ubyte)[] slice = inData[0 .. len];
    ubyte[4096] scratch = void;
    Arena arena = Arena(scratch[]);
    ulong checksum = 0;
    foreach (_; 0 .. iterations) {
      arena.reset();
      Request req;
      if (decodeProto(slice, req, arena)) {
        checksum += cast(ulong)req.transport.value.action;
      }
    }
    return checksum;
  }

  // 2. Protobuf Notification encode / decode
  int d_bench_encode_notification_once(ubyte* outBuf, int capacity) @nogc nothrow {
    Notification notif = makeSampleNotification();
    return cast(int)encodeProto(notif, outBuf[0 .. capacity]);
  }

  ulong d_bench_encode_notification_loop(ubyte* outBuf, int capacity, int iterations) @nogc nothrow {
    Notification notif = makeSampleNotification();
    ubyte[] buf = outBuf[0 .. capacity];
    ulong checksum = 0;
    foreach (_; 0 .. iterations) {
      size_t written = encodeProto(notif, buf);
      checksum += written + buf[0];
    }
    return checksum;
  }

  ulong d_bench_decode_notification_loop(const(ubyte)* inData, int len, int iterations) @nogc nothrow {
    if (!inData || len <= 0)
      return 0;
    const(ubyte)[] slice = inData[0 .. len];
    ubyte[4096] scratch = void;
    Arena arena = Arena(scratch[]);
    ulong checksum = 0;
    foreach (_; 0 .. iterations) {
      arena.reset();
      Notification notif;
      if (decodeProto(slice, notif, arena)) {
        checksum += cast(ulong)notif.playhead_info.value.bpm;
      }
    }
    return checksum;
  }

  // 3. Protobuf Full Project Session (pre-built Project outside loop, reused Arena for decode)
  int d_bench_encode_project_once(ubyte* outBuf, int capacity) {
    Project proj = makeSampleProject();
    return cast(int)encodeProto(proj, outBuf[0 .. capacity]);
  }

  ulong d_bench_encode_project_loop(ubyte* outBuf, int capacity, int iterations) {
    Project proj = makeSampleProject();
    ubyte[] buf = outBuf[0 .. capacity];
    ulong checksum = 0;
    foreach (_; 0 .. iterations) {
      size_t written = encodeProto(proj, buf);
      checksum += written + buf[0];
    }
    return checksum;
  }

  ulong d_bench_decode_project_loop(const(ubyte)* inData, int len, int iterations) @nogc nothrow {
    if (!inData || len <= 0)
      return 0;
    const(ubyte)[] slice = inData[0 .. len];
    ubyte[65536] scratch = void;
    Arena arena = Arena(scratch[]);
    ulong checksum = 0;
    foreach (_; 0 .. iterations) {
      arena.reset();
      Project proj;
      if (decodeProto(slice, proj, arena)) {
        checksum += proj.tracks.length + cast(ulong)proj.bpm;
      }
    }
    return checksum;
  }

  // 4. DSP Biquad Filter (reads from immutable src, writes to dst)
  void d_bench_biquad(const(float)* src, float* dst, int numSamples) @nogc nothrow {
    BiquadFilter filter;
    filter.setParams(BiquadFilter.Type.LOWPASS, 1000.0f, 0.707f, 0.0f, 44100.0f);
    filter.processBlock(src, dst, numSamples);
  }

  // 5. DSP Compressor (full production d_compressor_process)
  void d_bench_compressor(const(float)* inL, const(float)* inR, float* outL,
      float* outR, int numBlocks, int blockSize) @nogc nothrow {
    CompressorDspState state;
    state.reset();

    foreach (b; 0 .. numBlocks) {
      int offset = b * blockSize;
      d_compressor_process(state, inL + offset, inR + offset, outL + offset,
          outR + offset, blockSize, 44100.0, 0.7, // threshold (-18 dB)
          0.75, // ratio (4:1)
          0.2, // attack
          0.3, // release
          0.2, // knee (6 dB soft knee)
          0.2, // makeup
          0.0, // up_threshold
          0.0, // up_ratio
          false, true, null, null);
    }
  }

  // 6. 512-sample Block Mixer in D
  double d_bench_mixer(double* trackBufL, double* trackBufR, double* masterL,
      double* masterR,
      float* outInterleaved, int numTracks, int numBlocks, int blockSize) @nogc nothrow {
    double peakAccum = 0.0;
    double[] mL = masterL[0 .. blockSize];
    double[] mR = masterR[0 .. blockSize];
    double[] tL = trackBufL[0 .. blockSize];
    double[] tR = trackBufR[0 .. blockSize];
    float[] outBuf = outInterleaved[0 .. blockSize * 2];

    foreach (b; 0 .. numBlocks) {
      mL[] = 0.0;
      mR[] = 0.0;

      foreach (t; 0 .. numTracks) {
        TrackMixStrip strip;
        strip.volume = 0.8f;
        strip.pan = (t % 2 == 0) ? -0.25f : 0.25f;
        strip.audible = true;

        tL[] = 0.1;
        tR[] = 0.1;

        applyTrackGainAndPan(tL, tR, strip);
        accumulateMix(tL, tR, mL, mR);
      }

      float pL = 0.0f, pR = 0.0f;
      processMasterOutput(mL, mR, outBuf, pL, pR);
      peakAccum += pL + pR;
    }
    return peakAccum;
  }

  // 7. Undo/Redo History Manager in D (64-byte state snapshot)
  ulong d_bench_history(int iterations) @safe {
    HistoryManagerD hist;
    hist.maxHistory = 50;

    ubyte[64] initData;
    foreach (k; 0 .. 64) {
      initData[k] = cast(ubyte)(k + 1);
    }
    ubyte[] stateBytes = initData.dup;
    ubyte[] temp;
    ulong checksum = 0;

    foreach (i; 0 .. iterations) {
      stateBytes[0] = cast(ubyte)(i & 0xFF);
      hist.pushState(stateBytes);
      if (i % 4 == 0) {
        if (hist.undo(stateBytes, temp)) {
          checksum += temp[0];
          if (hist.redo(temp, stateBytes)) {
            checksum += stateBytes[0];
          }
        }
      }
    }
    return checksum;
  }

  // 8. Fast Math Primitives in D
  double d_bench_math(int iterations) @nogc nothrow {
    double sum = 0.0;
    foreach (i; 0 .. iterations) {
      float pan = cast(float)(i % 200 - 100) / 100.0f;
      float gL = 0.0f, gR = 0.0f;
      constantPowerPan(pan, gL, gR);

      float db = cast(float)(i % 120 - 60);
      float lin = dbToLinear(db);
      sum += cast(double)(gL + gR + lin);
    }
    return sum;
  }

  // 9. Phase 3 AudioGraph DAG Benchmark: 32 tracks x 2 plugins = 64 plugins + PDC
  // Compares single-threaded sequential DAG execution vs multi-threaded ParallelLevelExecutor.
  private struct BenchSynthPluginState {
    CompressorDspState comp;
    BiquadFilter filtL;
    BiquadFilter filtR;
    int trackId = 0;
  }

  private extern (C) void benchGeneratorCb(void* userData, const(double)*  /*inL*/ ,
      const(double)*  /*inR*/ , const(double)*  /*scL*/ , const(double)*  /*scR*/ , double* outL,
      double* outR, int blockSize) @nogc nothrow {
    import core.stdc.math : cos, sin;

    const int tid = (cast(BenchSynthPluginState*)userData).trackId;
    const double freq = 110.0 + (tid % 12) * 20.0;
    const double step = 2.0 * 3.14159265358979323846 * freq / 44100.0;
    foreach (i; 0 .. blockSize) {
      const double ph = i * step;
      outL[i] = 0.25 * sin(ph) + 0.1 * cos(ph * 2.0);
      outR[i] = 0.25 * cos(ph) + 0.1 * sin(ph * 2.0);
    }
  }

  private extern (C) void benchPluginCb(void* userData, const(double)* inL,
      const(double)* inR, const(double)*  /*scL*/ , const(double)*  /*scR*/ , double* outL,
      double* outR, int blockSize) @nogc nothrow {
    auto st = cast(BenchSynthPluginState*)userData;
    float[512] fInL = void;
    float[512] fInR = void;
    float[512] fOutL = void;
    float[512] fOutR = void;
    const int bs = blockSize <= 512 ? blockSize : 512;
    foreach (i; 0 .. bs) {
      fInL[i] = st.filtL.process(cast(float)inL[i]);
      fInR[i] = st.filtR.process(cast(float)inR[i]);
    }
    d_compressor_process(st.comp, fInL.ptr, fInR.ptr, fOutL.ptr, fOutR.ptr, bs,
        44100.0, 0.65, 0.75, 0.2, 0.3, 0.2, 0.2, 0.0, 0.0, false, true, null, null);
    foreach (i; 0 .. bs) {
      outL[i] = fOutL[i];
      outR[i] = fOutR[i];
    }
  }

  double d_bench_audio_dag_32tracks_64plugins(int numWorkers, int numBlocks, int blockSize) @nogc nothrow {
    enum int NUM_TRACKS = 32;
    enum int PLUGINS_PER_TRACK = 2; // 32 * 2 = 64 plugins total
    BenchSynthPluginState[NUM_TRACKS] genStates;
    BenchSynthPluginState[NUM_TRACKS * PLUGINS_PER_TRACK] plugStates;

    GraphBuilder builder;
    builder.initialize(blockSize);
    scope (exit)
      builder.destroy();

    const int masterId = builder.addSumBusNode(0, 0.82f, false);
    foreach (t; 0 .. NUM_TRACKS) {
      genStates[t].trackId = t;
      const int genNode = builder.addGeneratorNode(t + 1, &benchGeneratorCb, &genStates[t],
          0);
      int prevNode = genNode;
      foreach (p; 0 .. PLUGINS_PER_TRACK) {
        const int idx = t * PLUGINS_PER_TRACK + p;
        plugStates[idx].trackId = t;
        plugStates[idx].comp.reset();
        plugStates[idx].filtL.setParams(BiquadFilter.Type.LOWPASS, 1800.0f,
            0.707f, 0.0f, 44100.0f);
        plugStates[idx].filtR.setParams(BiquadFilter.Type.LOWPASS, 1800.0f,
            0.707f, 0.0f, 44100.0f);
        // Every 4th track reports 128 samples lookahead latency to exercise PDC
        const int lat = (t % 4 == 0 && p == 1) ? 128 : 0;
        const int plugNode = builder.addPluginNode(t + 1, p, &benchPluginCb,
            &plugStates[idx], lat, 1.0f, false);
        builder.addEdge(prevNode, plugNode);
        prevNode = plugNode;
      }
      const float pan = (t % 2 == 0) ? -0.25f : 0.25f;
      const int gpeNode = builder.addGainPanEqNode(t + 1, 0.25f, pan, true,
          false, 0.6f, 0.45f, 0.55f, 0.1f, 44100.0);
      builder.addEdge(prevNode, gpeNode);
      builder.addEdge(gpeNode, masterId);
    }
    builder.setMasterNode(masterId);

    AudioGraph* graph = builder.compile();
    if (graph is null)
      return 0.0;
    scope (exit)
      d_audio_graph_destroy(graph);

    static __gshared ParallelLevelExecutor* sharedPool = null;
    static __gshared int sharedPoolWorkers = 0;
    if (numWorkers > 0) {
      if (sharedPool is null || sharedPoolWorkers != numWorkers) {
        if (sharedPool !is null) {
          sharedPool.destroy();
          free(sharedPool);
        }
        sharedPool = cast(ParallelLevelExecutor*)calloc(1, ParallelLevelExecutor
            .sizeof);
        if (sharedPool !is null) {
          sharedPool.initialize(numWorkers);
          sharedPoolWorkers = numWorkers;
        }
      }
    }

    double[512] outL = 0.0;
    double[512] outR = 0.0;
    const int bs = blockSize <= 512 ? blockSize : 512;
    double accum = 0.0;
    foreach (_; 0 .. numBlocks) {
      if (numWorkers > 0 && sharedPool !is null) {
        sharedPool.processParallel(graph, outL.ptr, outR.ptr, bs);
      } else {
        graph.processSequential(outL.ptr, outR.ptr, bs);
      }
      accum += outL[0] + outR[bs - 1];
    }
    return accum;
  }
}
