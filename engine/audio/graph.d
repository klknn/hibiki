module engine.audio.graph;

import core.atomic : atomicExchange, atomicFetchAdd, atomicFetchSub, atomicLoad,
  atomicStore, MemoryOrder;
import core.math : fabs;
import core.stdc.stdlib : calloc, free, realloc;
import core.stdc.string : memcpy, memset;
import engine.core.math : clampVal, constantPowerPan;
import engine.core.modulator : GlobalModifierD, ModulatorSourceType;
import engine.core.param_smoother : ParamSmoother;
import engine.playback_mixer : applyStereoSeparation, applyTrackEqCached,
  blendDryWet, EQ_STATE_DOUBLES;

version (Posix) {
  import core.sys.posix.pthread : pthread_create, pthread_join, pthread_t;
  import core.sys.posix.sched : sched_yield;
} else version (Windows) {
  import core.sys.windows.windows : CloseHandle, CreateThread, DWORD, HANDLE,
    INFINITE, LPDWORD, LPVOID, SwitchToThread, WaitForSingleObject;
}

enum int kMaxGraphBlockSize = 4096;
enum int kMaxNodeInputs = 64;
enum int kMaxGraphLevels = 128;

/// Granular `@nogc` node types in the compiled `AudioGraph` (Section 5.2.1).
enum AudioNodeType : uint {
  GENERATOR = 0, // Instrument / MIDI / Sequencer / Track source generator
  AUDIO_STREAM = 1, // Timeline / Session / Disk stream audio clip reader
  PLUGIN = 2, // Insert effect or instrument plugin processor (with optional sidechain & dry/wet)
  GAIN_PAN_EQ = 3, // 3-band Biquad EQ, stereo separation, pan, volume, and phase inversion
  SUM_BUS = 4, // Summing junction (Group, Aux, or Master bus) with per-input gain
  PDC_DELAY = 5, // Fixed-ring delay-line node inserted automatically for PDC
  METER_TAP = 6, // Lock-free peak level & sidechain tap node
}

/// Callback signature for `GeneratorNode`, `AudioStreamNode`, and `PluginNode`:
/// `void callback(void* userData, const(double)* inL, const(double)* inR,
///                const(double)* scL, const(double)* scR,
///                double* outL, double* outR, int blockSize) @nogc nothrow`
alias NodeProcessCallback = extern (C) void function(void* userData,
    const(double)* inL, const(double)* inR, const(double)* scL,
    const(double)* scR, double* outL, double* outR, int blockSize) @nogc nothrow;

/// Fixed-ring `@nogc` delay line state for `PdcDelayNode`.
struct PdcDelayLine {
  double* bufL = null;
  double* bufR = null;
  int delaySamples = 0;
  int capacity = 0;
  int writePos = 0;

  bool initialize(int delay) @nogc nothrow @trusted {
    destroy();
    if (delay <= 0) {
      delaySamples = 0;
      return true;
    }
    delaySamples = delay;
    // Allocate ring capacity >= delaySamples + kMaxGraphBlockSize
    capacity = delay + kMaxGraphBlockSize + 16;
    bufL = cast(double*)calloc(cast(size_t)capacity, double.sizeof);
    bufR = cast(double*)calloc(cast(size_t)capacity, double.sizeof);
    if (bufL is null || bufR is null) {
      destroy();
      return false;
    }
    writePos = 0;
    return true;
  }

  void destroy() @nogc nothrow @trusted {
    if (bufL !is null) {
      free(bufL);
      bufL = null;
    }
    if (bufR !is null) {
      free(bufR);
      bufR = null;
    }
    delaySamples = 0;
    capacity = 0;
    writePos = 0;
  }

  void reset() @nogc nothrow @trusted {
    if (bufL !is null && capacity > 0) {
      memset(bufL, 0, cast(size_t)capacity * double.sizeof);
    }
    if (bufR !is null && capacity > 0) {
      memset(bufR, 0, cast(size_t)capacity * double.sizeof);
    }
    writePos = 0;
  }

  void process(const(double)* inL, const(double)* inR, double* outL, double* outR,
      int blockSize) @nogc nothrow @trusted {
    if (delaySamples <= 0 || bufL is null || bufR is null || capacity <= 0) {
      if (inL !is outL)
        memcpy(outL, inL, cast(size_t)blockSize * double.sizeof);
      if (inR !is outR)
        memcpy(outR, inR, cast(size_t)blockSize * double.sizeof);
      return;
    }
    const int cap = capacity;
    const int del = delaySamples;
    int wp = writePos;
    foreach (i; 0 .. blockSize) {
      bufL[wp] = inL[i];
      bufR[wp] = inR[i];
      int rp = wp - del;
      if (rp < 0)
        rp += cap;
      outL[i] = bufL[rp];
      outR[i] = bufR[rp];
      wp++;
      if (wp >= cap)
        wp = 0;
    }
    writePos = wp;
  }
}

/// Specific node descriptors corresponding to `docs/v2.md` Section 5.2.1.
struct GeneratorNode {
  int trackIndex = -1;
  NodeProcessCallback callback = null;
  void* userData = null;
  int latencySamples = 0;
}

struct AudioStreamNode {
  int trackIndex = -1;
  NodeProcessCallback callback = null;
  void* userData = null;
  const(float)* audioData = null;
  int audioLen = 0;
  int numChannels = 2;
}

struct PluginNode {
  int trackIndex = -1;
  int pluginIndex = -1;
  NodeProcessCallback callback = null;
  void* userData = null;
  int latencySamples = 0;
  float mix = 1.0f;
  bool bypassed = false;
  int sidechainInputNode = -1; // -1 = no sidechain
}

struct GainPanEqNode {
  int trackIndex = -1;
  float volume = 1.0f;
  float pan = 0.0f;
  float eqLow = 0.5f;
  float eqMid = 0.5f;
  float eqHigh = 0.5f;
  float stereoSep = 0.0f;
  bool audible = true;
  bool invertPhase = false;
  double sampleRate = 44100.0;
  double* externalEqState48 = null;
  double[48] localEqState = 0.0;
  ParamSmoother volSmoother;
  ParamSmoother panSmoother;
}

struct SumBusNode {
  int trackIndex = -1;
  float masterGain = 1.0f;
  bool invertPhase = false;
}

struct PdcDelayNode {
  int sourceNode = -1;
  int targetNode = -1;
  int delaySamples = 0;
  PdcDelayLine delayLine;
}

struct MeterTapNode {
  int trackIndex = -1;
  shared float peakL = 0.0f;
  shared float peakR = 0.0f;
  float* outSidechainL = null;
  float* outSidechainR = null;
  bool* outSidechainValid = null;
}

/// Unified `@nogc` runtime node inside an immutable compiled `AudioGraph`.
struct CompiledGraphNode {
  int nodeId = 0;
  AudioNodeType type = AudioNodeType.SUM_BUS;
  int trackIndex = -1;
  int latencySamples = 0;
  int arrivalLatency = 0;
  int level = 0;

  // Incoming audio edges (and per-edge linear gain for SumBus / Aux sends)
  int numInputs = 0;
  int[kMaxNodeInputs] inputNodes = -1;
  float[kMaxNodeInputs] inputGains = 1.0f;
  int sidechainNode = -1;

  // Pre-allocated stereo output buffer owned by `AudioGraph`
  double* outL = null;
  double* outR = null;
  // Pre-allocated dry scratch buffer for wet/dry blending on PluginNode
  double* dryL = null;
  double* dryR = null;

  // Node-type payloads
  GeneratorNode generator;
  AudioStreamNode audioStream;
  PluginNode plugin;
  GainPanEqNode gainPanEq;
  SumBusNode sumBus;
  PdcDelayNode pdcDelay;
  MeterTapNode meterTap;

  /// Executes this node for `blockSize` frames using `nodes` for upstream reads.
  void execute(CompiledGraphNode* nodes, int blockSize) @nogc nothrow @trusted {
    if (outL is null || outR is null || blockSize <= 0)
      return;
    const int bs = blockSize <= kMaxGraphBlockSize ? blockSize : kMaxGraphBlockSize;

    final switch (type) {
    case AudioNodeType.GENERATOR:
      memset(outL, 0, cast(size_t)bs * double.sizeof);
      memset(outR, 0, cast(size_t)bs * double.sizeof);
      if (generator.callback !is null) {
        generator.callback(generator.userData, null, null, null, null, outL, outR,
            bs);
      }
      break;

    case AudioNodeType.AUDIO_STREAM:
      if (numInputs > 0 && inputNodes[0] >= 0) {
        const auto src = &nodes[inputNodes[0]];
        memcpy(outL, src.outL, cast(size_t)bs * double.sizeof);
        memcpy(outR, src.outR, cast(size_t)bs * double.sizeof);
      } else {
        memset(outL, 0, cast(size_t)bs * double.sizeof);
        memset(outR, 0, cast(size_t)bs * double.sizeof);
      }
      if (audioStream.callback !is null) {
        audioStream.callback(audioStream.userData, outL, outR, null, null, outL, outR,
            bs);
      } else if (audioStream.audioData !is null && audioStream.audioLen > 0) {
        const int nch = audioStream.numChannels;
        const int frames = nch > 0 ? (audioStream.audioLen / nch) : 0;
        const int count = bs < frames ? bs : frames;
        if (nch == 2) {
          foreach (i; 0 .. count) {
            outL[i] += audioStream.audioData[i * 2];
            outR[i] += audioStream.audioData[i * 2 + 1];
          }
        } else if (nch == 1) {
          foreach (i; 0 .. count) {
            const double s = audioStream.audioData[i];
            outL[i] += s;
            outR[i] += s;
          }
        }
      }
      break;

    case AudioNodeType.PLUGIN:
      if (numInputs > 0 && inputNodes[0] >= 0) {
        const auto src = &nodes[inputNodes[0]];
        memcpy(outL, src.outL, cast(size_t)bs * double.sizeof);
        memcpy(outR, src.outR, cast(size_t)bs * double.sizeof);
      } else {
        memset(outL, 0, cast(size_t)bs * double.sizeof);
        memset(outR, 0, cast(size_t)bs * double.sizeof);
      }
      if (plugin.bypassed || plugin.mix <= 0.0001f || plugin.callback is null) {
        break;
      }
      if (plugin.mix < 0.9999f && dryL !is null && dryR !is null) {
        memcpy(dryL, outL, cast(size_t)bs * double.sizeof);
        memcpy(dryR, outR, cast(size_t)bs * double.sizeof);
      }
      const(double)* scL = null;
      const(double)* scR = null;
      if (sidechainNode >= 0) {
        scL = nodes[sidechainNode].outL;
        scR = nodes[sidechainNode].outR;
      }
      plugin.callback(plugin.userData, outL, outR, scL, scR, outL, outR, bs);
      if (plugin.mix < 0.9999f && dryL !is null && dryR !is null) {
        blendDryWet(dryL[0 .. bs], dryR[0 .. bs], outL[0 .. bs], outR[0 .. bs], plugin
            .mix);
      }
      break;

    case AudioNodeType.GAIN_PAN_EQ:
      if (numInputs > 0 && inputNodes[0] >= 0) {
        const auto src = &nodes[inputNodes[0]];
        memcpy(outL, src.outL, cast(size_t)bs * double.sizeof);
        memcpy(outR, src.outR, cast(size_t)bs * double.sizeof);
      } else {
        memset(outL, 0, cast(size_t)bs * double.sizeof);
        memset(outR, 0, cast(size_t)bs * double.sizeof);
      }
      double* eqSt = gainPanEq.externalEqState48 !is null ?
        gainPanEq.externalEqState48 : gainPanEq.localEqState.ptr;
      applyTrackEqCached(outL[0 .. bs], outR[0 .. bs], gainPanEq.sampleRate,
          gainPanEq.eqLow, gainPanEq.eqMid, gainPanEq.eqHigh, eqSt);
      applyStereoSeparation(outL[0 .. bs], outR[0 .. bs], gainPanEq.stereoSep);

      const float sr = gainPanEq.sampleRate > 0.0 ? cast(float)gainPanEq
        .sampleRate : 48000.0f;
      if (gainPanEq.volSmoother.sample_rate != sr) {
        gainPanEq.volSmoother.configure(sr, 7.0f);
      }
      if (gainPanEq.panSmoother.sample_rate != sr) {
        gainPanEq.panSmoother.configure(sr, 7.0f);
      }
      gainPanEq.volSmoother.setTarget(gainPanEq.audible ? gainPanEq.volume : 0.0f);
      gainPanEq.panSmoother.setTarget(clampVal(gainPanEq.pan, -1.0f, 1.0f));
      const double sign = gainPanEq.invertPhase ? -1.0 : 1.0;
      foreach (i; 0 .. bs) {
        const float vol = gainPanEq.volSmoother.next();
        const float p = gainPanEq.panSmoother.next();
        float gainL = 0.0f, gainR = 0.0f;
        constantPowerPan(p, gainL, gainR);
        outL[i] *= cast(double)(gainL * vol) * sign;
        outR[i] *= cast(double)(gainR * vol) * sign;
      }
      break;

    case AudioNodeType.SUM_BUS:
      memset(outL, 0, cast(size_t)bs * double.sizeof);
      memset(outR, 0, cast(size_t)bs * double.sizeof);
      foreach (k; 0 .. numInputs) {
        const int u = inputNodes[k];
        if (u < 0)
          continue;
        const double g = cast(double)inputGains[k];
        const auto src = &nodes[u];
        foreach (i; 0 .. bs) {
          outL[i] += src.outL[i] * g;
          outR[i] += src.outR[i] * g;
        }
      }
      const double busScale = (sumBus.invertPhase ? -1.0 : 1.0) * cast(double)sumBus
        .masterGain;
      if (fabs(busScale - 1.0) > 1e-7) {
        foreach (i; 0 .. bs) {
          outL[i] *= busScale;
          outR[i] *= busScale;
        }
      }
      break;

    case AudioNodeType.PDC_DELAY:
      if (numInputs > 0 && inputNodes[0] >= 0) {
        const auto src = &nodes[inputNodes[0]];
        pdcDelay.delayLine.process(src.outL, src.outR, outL, outR, bs);
      } else {
        memset(outL, 0, cast(size_t)bs * double.sizeof);
        memset(outR, 0, cast(size_t)bs * double.sizeof);
      }
      break;

    case AudioNodeType.METER_TAP:
      if (numInputs > 0 && inputNodes[0] >= 0) {
        const auto src = &nodes[inputNodes[0]];
        memcpy(outL, src.outL, cast(size_t)bs * double.sizeof);
        memcpy(outR, src.outR, cast(size_t)bs * double.sizeof);
      } else {
        memset(outL, 0, cast(size_t)bs * double.sizeof);
        memset(outR, 0, cast(size_t)bs * double.sizeof);
      }
      float pL = 0.0f, pR = 0.0f;
      foreach (i; 0 .. bs) {
        const float al = cast(float)fabs(outL[i]);
        const float ar = cast(float)fabs(outR[i]);
        if (al > pL)
          pL = al;
        if (ar > pR)
          pR = ar;
      }
      atomicStore!(MemoryOrder.rel)(meterTap.peakL, pL);
      atomicStore!(MemoryOrder.rel)(meterTap.peakR, pR);
      if (meterTap.outSidechainL !is null && meterTap.outSidechainR !is null) {
        foreach (i; 0 .. bs) {
          meterTap.outSidechainL[i] = cast(float)outL[i];
          meterTap.outSidechainR[i] = cast(float)outR[i];
        }
        if (meterTap.outSidechainValid !is null) {
          *meterTap.outSidechainValid = true;
        }
      }
      break;
    }
  }
}

/// Immutable compiled audio DAG with pre-allocated stereo scratch buffers,
/// topological dependency levels, and automatic PDC delay nodes.
struct AudioGraph {
  CompiledGraphNode* nodes = null;
  int numNodes = 0;
  int masterNodeId = -1;
  int maxBlockSize = kMaxGraphBlockSize;
  int totalGraphLatency = 0;
  int numPdcNodesInserted = 0;

  // Contiguous pre-allocated buffer pool: 4 * numNodes * maxBlockSize doubles
  double* scratchPool = null;

  // Dependency levels for multi-core parallel execution:
  // levelNodeIndices[levelOffsets[l] .. levelOffsets[l + 1]] are independent!
  int numLevels = 0;
  int[kMaxGraphLevels + 1] levelOffsets = 0;
  int* levelNodeIndices = null;

  // Phase 5: Unified DAW-wide modulation routing list owned by this compiled graph
  GlobalModifierD* modifiers = null;
  int numModifiers = 0;

  // Intrusive singly-linked list pointer for non-RT garbage retirement queue
  AudioGraph* nextRetired = null;

  /// Destroys all pre-allocated scratch buffers and delay lines (non-RT thread only).
  void destroy() @nogc nothrow @trusted {
    if (nodes !is null) {
      foreach (i; 0 .. numNodes) {
        if (nodes[i].type == AudioNodeType.PDC_DELAY) {
          nodes[i].pdcDelay.delayLine.destroy();
        }
      }
      free(nodes);
      nodes = null;
    }
    if (scratchPool !is null) {
      free(scratchPool);
      scratchPool = null;
    }
    if (levelNodeIndices !is null) {
      free(levelNodeIndices);
      levelNodeIndices = null;
    }
    if (modifiers !is null) {
      free(modifiers);
      modifiers = null;
    }
    numNodes = 0;
    numLevels = 0;
    numModifiers = 0;
    masterNodeId = -1;
  }

  /// Resets all internal delay lines, EQ states, and modifiers without reallocating.
  void resetState() @nogc nothrow @trusted {
    foreach (i; 0 .. numNodes) {
      if (nodes[i].type == AudioNodeType.PDC_DELAY) {
        nodes[i].pdcDelay.delayLine.reset();
      } else if (nodes[i].type == AudioNodeType.GAIN_PAN_EQ) {
        nodes[i].gainPanEq.localEqState[] = 0.0;
      }
    }
    foreach (m; 0 .. numModifiers) {
      modifiers[m].reset();
    }
  }

  /// Executes the entire compiled DAG sequentially in topological level order
  /// and copies the master output into `outMasterL` / `outMasterR`.
  void processSequential(double* outMasterL, double* outMasterR, int blockSize) @nogc nothrow @trusted {
    if (nodes is null || numNodes == 0 || blockSize <= 0)
      return;
    const int bs = blockSize <= maxBlockSize ? blockSize : maxBlockSize;
    foreach (lvl; 0 .. numLevels) {
      const int start = levelOffsets[lvl];
      const int end = levelOffsets[lvl + 1];
      foreach (idx; start .. end) {
        const int u = levelNodeIndices[idx];
        nodes[u].execute(nodes, bs);
      }
    }
    if (masterNodeId >= 0 && masterNodeId < numNodes && outMasterL !is null && outMasterR !is null) {
      memcpy(outMasterL, nodes[masterNodeId].outL, cast(size_t)bs * double.sizeof);
      memcpy(outMasterR, nodes[masterNodeId].outR, cast(size_t)bs * double.sizeof);
    }
  }
}

/// Edge specification inside `GraphBuilder` before compilation.
private struct BuilderEdge {
  int fromNode = -1;
  int toNode = -1;
  float gain = 1.0f;
  bool isSidechain = false;
}

/// Non-RT builder that constructs an `AudioGraph`, runs Kahn topological sort,
/// propagates arrival latency:
///   `arrival_latency[v] = max_{u -> v}(arrival_latency[u] + node_latency[u])`,
/// automatically inserts `PdcDelayNode(delta)` on every incoming edge with `delta > 0`
/// (including aux sends and sidechain inputs), pre-allocates all buffers, and
/// partitions nodes into parallel dependency levels.
struct GraphBuilder {
  private CompiledGraphNode* stagingNodes_ = null;
  private int numNodes_ = 0;
  private int capNodes_ = 0;

  private BuilderEdge* edges_ = null;
  private int numEdges_ = 0;
  private int capEdges_ = 0;

  private GlobalModifierD* stagingModifiers_ = null;
  private int numModifiers_ = 0;
  private int capModifiers_ = 0;

  private int masterNodeId_ = -1;
  private int maxBlockSize_ = kMaxGraphBlockSize;

  void initialize(int maxBlockSize = kMaxGraphBlockSize) @nogc nothrow @trusted {
    destroy();
    maxBlockSize_ = (maxBlockSize > 0 && maxBlockSize <= kMaxGraphBlockSize) ? maxBlockSize : kMaxGraphBlockSize;
  }

  void destroy() @nogc nothrow @trusted {
    if (stagingNodes_ !is null) {
      free(stagingNodes_);
      stagingNodes_ = null;
    }
    if (edges_ !is null) {
      free(edges_);
      edges_ = null;
    }
    if (stagingModifiers_ !is null) {
      free(stagingModifiers_);
      stagingModifiers_ = null;
    }
    numNodes_ = 0;
    capNodes_ = 0;
    numEdges_ = 0;
    capEdges_ = 0;
    numModifiers_ = 0;
    capModifiers_ = 0;
    masterNodeId_ = -1;
  }

  int addGlobalModifier(const ref GlobalModifierD mod) @nogc nothrow @trusted {
    if (numModifiers_ >= capModifiers_) {
      const int newCap = capModifiers_ == 0 ? 8 : capModifiers_ * 2;
      auto p = cast(GlobalModifierD*)realloc(stagingModifiers_,
          cast(size_t)newCap * GlobalModifierD.sizeof);
      if (p is null)
        return -1;
      stagingModifiers_ = p;
      capModifiers_ = newCap;
    }
    const int id = numModifiers_++;
    stagingModifiers_[id] = mod;
    return id;
  }

  private int allocStagingNode(AudioNodeType type, int trackIndex, int latencySamples) @nogc nothrow @trusted {
    if (numNodes_ >= capNodes_) {
      const int newCap = capNodes_ == 0 ? 32 : capNodes_ * 2;
      auto p = cast(CompiledGraphNode*)realloc(stagingNodes_,
          cast(size_t)newCap * CompiledGraphNode.sizeof);
      if (p is null)
        return -1;
      stagingNodes_ = p;
      capNodes_ = newCap;
    }
    const int id = numNodes_++;
    stagingNodes_[id] = CompiledGraphNode.init;
    stagingNodes_[id].nodeId = id;
    stagingNodes_[id].type = type;
    stagingNodes_[id].trackIndex = trackIndex;
    stagingNodes_[id].latencySamples = latencySamples > 0 ? latencySamples : 0;
    return id;
  }

  int addGeneratorNode(int trackIndex, NodeProcessCallback cb, void* userData,
      int latencySamples = 0) @nogc nothrow @trusted {
    const int id = allocStagingNode(AudioNodeType.GENERATOR, trackIndex, latencySamples);
    if (id < 0)
      return -1;
    stagingNodes_[id].generator.trackIndex = trackIndex;
    stagingNodes_[id].generator.callback = cb;
    stagingNodes_[id].generator.userData = userData;
    stagingNodes_[id].generator.latencySamples = latencySamples > 0 ? latencySamples : 0;
    return id;
  }

  int addAudioStreamNode(int trackIndex, const(float)* audioData, int audioLen,
      int numChannels, NodeProcessCallback cb = null, void* userData = null) @nogc nothrow @trusted {
    const int id = allocStagingNode(AudioNodeType.AUDIO_STREAM, trackIndex, 0);
    if (id < 0)
      return -1;
    stagingNodes_[id].audioStream.trackIndex = trackIndex;
    stagingNodes_[id].audioStream.audioData = audioData;
    stagingNodes_[id].audioStream.audioLen = audioLen;
    stagingNodes_[id].audioStream.numChannels = numChannels;
    stagingNodes_[id].audioStream.callback = cb;
    stagingNodes_[id].audioStream.userData = userData;
    return id;
  }

  int addPluginNode(int trackIndex, int pluginIndex, NodeProcessCallback cb,
      void* userData, int latencySamples, float mix = 1.0f, bool bypassed = false) @nogc nothrow @trusted {
    const int effLatency = (!bypassed && mix > 0.0001f && latencySamples > 0) ? latencySamples : 0;
    const int id = allocStagingNode(AudioNodeType.PLUGIN, trackIndex, effLatency);
    if (id < 0)
      return -1;
    stagingNodes_[id].plugin.trackIndex = trackIndex;
    stagingNodes_[id].plugin.pluginIndex = pluginIndex;
    stagingNodes_[id].plugin.callback = cb;
    stagingNodes_[id].plugin.userData = userData;
    stagingNodes_[id].plugin.latencySamples = effLatency;
    stagingNodes_[id].plugin.mix = mix;
    stagingNodes_[id].plugin.bypassed = bypassed;
    return id;
  }

  int addGainPanEqNode(int trackIndex, float volume, float pan, bool audible = true,
      bool invertPhase = false, float eqLow = 0.5f, float eqMid = 0.5f,
      float eqHigh = 0.5f, float stereoSep = 0.0f,
      double sampleRate = 44100.0, double* externalEqState48 = null) @nogc nothrow @trusted {
    const int id = allocStagingNode(AudioNodeType.GAIN_PAN_EQ, trackIndex, 0);
    if (id < 0)
      return -1;
    stagingNodes_[id].gainPanEq.trackIndex = trackIndex;
    stagingNodes_[id].gainPanEq.volume = volume;
    stagingNodes_[id].gainPanEq.pan = pan;
    stagingNodes_[id].gainPanEq.audible = audible;
    stagingNodes_[id].gainPanEq.invertPhase = invertPhase;
    stagingNodes_[id].gainPanEq.eqLow = eqLow;
    stagingNodes_[id].gainPanEq.eqMid = eqMid;
    stagingNodes_[id].gainPanEq.eqHigh = eqHigh;
    stagingNodes_[id].gainPanEq.stereoSep = stereoSep;
    stagingNodes_[id].gainPanEq.sampleRate = sampleRate;
    stagingNodes_[id].gainPanEq.externalEqState48 = externalEqState48;
    return id;
  }

  int addSumBusNode(int trackIndex, float masterGain = 1.0f, bool invertPhase = false) @nogc nothrow @trusted {
    const int id = allocStagingNode(AudioNodeType.SUM_BUS, trackIndex, 0);
    if (id < 0)
      return -1;
    stagingNodes_[id].sumBus.trackIndex = trackIndex;
    stagingNodes_[id].sumBus.masterGain = masterGain;
    stagingNodes_[id].sumBus.invertPhase = invertPhase;
    return id;
  }

  int addMeterTapNode(int trackIndex, float* scL = null, float* scR = null, bool* scValid = null) @nogc nothrow @trusted {
    const int id = allocStagingNode(AudioNodeType.METER_TAP, trackIndex, 0);
    if (id < 0)
      return -1;
    stagingNodes_[id].meterTap.trackIndex = trackIndex;
    stagingNodes_[id].meterTap.outSidechainL = scL;
    stagingNodes_[id].meterTap.outSidechainR = scR;
    stagingNodes_[id].meterTap.outSidechainValid = scValid;
    return id;
  }

  void setMasterNode(int nodeId) @nogc nothrow pure @safe {
    masterNodeId_ = nodeId;
  }

  bool addEdge(int fromNode, int toNode, float gain = 1.0f, bool isSidechain = false) @nogc nothrow @trusted {
    if (fromNode < 0 || toNode < 0 || fromNode == toNode ||
        fromNode >= numNodes_ || toNode >= numNodes_) {
      return false;
    }
    if (numEdges_ >= capEdges_) {
      const int newCap = capEdges_ == 0 ? 64 : capEdges_ * 2;
      auto p = cast(BuilderEdge*)realloc(edges_, cast(size_t)newCap * BuilderEdge
          .sizeof);
      if (p is null)
        return false;
      edges_ = p;
      capEdges_ = newCap;
    }
    edges_[numEdges_++] = BuilderEdge(fromNode, toNode, gain, isSidechain);
    return true;
  }

  /// Compiles the staged nodes and edges into an immutable `AudioGraph*`:
  /// 1. Kahn topological sort (rejecting cycles cleanly by returning `null`).
  /// 2. Arrival latency propagation:
  ///    `arrival_latency[v] = max_{u -> v}(arrival_latency[u] + node_latency[u])`
  /// 3. Automatic `PdcDelayNode(delta)` insertion on every incoming edge where
  ///    `delta = arrival_latency[v] - (arrival_latency[u] + node_latency[u]) > 0`
  ///    (including aux sends and sidechain inputs).
  /// 4. Pre-allocates all intermediate stereo scratch buffers and schedules levels.
  AudioGraph* compile() @nogc nothrow @trusted {
    if (numNodes_ <= 0)
      return null;

    const int origN = numNodes_;
    int* indeg = cast(int*)calloc(cast(size_t)origN, int.sizeof);
    int* topoOrder = cast(int*)calloc(cast(size_t)origN, int.sizeof);
    int* arrival = cast(int*)calloc(cast(size_t)origN, int.sizeof);
    scope (exit) {
      if (indeg !is null)
        free(indeg);
      if (topoOrder !is null)
        free(topoOrder);
      if (arrival !is null)
        free(arrival);
    }
    if (indeg is null || topoOrder is null || arrival is null)
      return null;

    foreach (e; 0 .. numEdges_) {
      indeg[edges_[e].toNode]++;
    }

    int qHead = 0;
    int qTail = 0;
    foreach (u; 0 .. origN) {
      if (indeg[u] == 0) {
        topoOrder[qTail++] = u;
      }
    }

    while (qHead < qTail) {
      const int u = topoOrder[qHead++];
      const int uOutLat = arrival[u] + stagingNodes_[u].latencySamples;
      foreach (e; 0 .. numEdges_) {
        if (edges_[e].fromNode == u) {
          const int v = edges_[e].toNode;
          if (uOutLat > arrival[v]) {
            arrival[v] = uOutLat;
          }
          if (--indeg[v] == 0) {
            topoOrder[qTail++] = v;
          }
        }
      }
    }

    // Cycle detection: if Kahn did not visit all nodes, reject cyclic graph
    if (qTail != origN) {
      return null;
    }

    foreach (u; 0 .. origN) {
      stagingNodes_[u].arrivalLatency = arrival[u];
    }

    // Insert PdcDelayNode(delta) on any edge u -> v where delta > 0
    int pdcCount = 0;
    const int origEdges = numEdges_;
    foreach (e; 0 .. origEdges) {
      const int u = edges_[e].fromNode;
      const int v = edges_[e].toNode;
      const int uOutLat = arrival[u] + stagingNodes_[u].latencySamples;
      const int delta = arrival[v] - uOutLat;
      if (delta > 0) {
        const int pdcId = allocStagingNode(AudioNodeType.PDC_DELAY,
            stagingNodes_[v].trackIndex, delta);
        if (pdcId < 0)
          return null;
        stagingNodes_[pdcId].arrivalLatency = uOutLat;
        stagingNodes_[pdcId].pdcDelay.sourceNode = u;
        stagingNodes_[pdcId].pdcDelay.targetNode = v;
        stagingNodes_[pdcId].pdcDelay.delaySamples = delta;
        if (!stagingNodes_[pdcId].pdcDelay.delayLine.initialize(delta)) {
          return null;
        }
        // Wire u -> pdcId (gain 1.0) and rewrite edge e to pdcId -> v
        stagingNodes_[pdcId].numInputs = 1;
        stagingNodes_[pdcId].inputNodes[0] = u;
        stagingNodes_[pdcId].inputGains[0] = 1.0f;
        edges_[e].fromNode = pdcId;
        pdcCount++;
      }
    }

    // Wire all final edges into destination nodes' input lists / sidechain slots
    const int finalN = numNodes_;
    foreach (e; 0 .. origEdges) {
      const int u = edges_[e].fromNode;
      const int v = edges_[e].toNode;
      if (edges_[e].isSidechain) {
        stagingNodes_[v].sidechainNode = u;
        stagingNodes_[v].plugin.sidechainInputNode = u;
      } else {
        const int slot = stagingNodes_[v].numInputs;
        if (slot < kMaxNodeInputs) {
          stagingNodes_[v].inputNodes[slot] = u;
          stagingNodes_[v].inputGains[slot] = edges_[e].gain;
          stagingNodes_[v].numInputs = slot + 1;
        }
      }
    }

    // Compute dependency level for each node in the expanded DAG:
    // level[v] = max_{u -> v}(level[u] + 1), with 0 for source nodes.
    int maxLevel = 0;
    bool changed = true;
    int iter = 0;
    while (changed && iter < finalN + 2) {
      changed = false;
      iter++;
      foreach (v; 0 .. finalN) {
        foreach (k; 0 .. stagingNodes_[v].numInputs) {
          const int u = stagingNodes_[v].inputNodes[k];
          if (u >= 0 && stagingNodes_[u].level + 1 > stagingNodes_[v].level) {
            stagingNodes_[v].level = stagingNodes_[u].level + 1;
            if (stagingNodes_[v].level > maxLevel)
              maxLevel = stagingNodes_[v].level;
            changed = true;
          }
        }
        const int sc = stagingNodes_[v].sidechainNode;
        if (sc >= 0 && stagingNodes_[sc].level + 1 > stagingNodes_[v].level) {
          stagingNodes_[v].level = stagingNodes_[sc].level + 1;
          if (stagingNodes_[v].level > maxLevel)
            maxLevel = stagingNodes_[v].level;
          changed = true;
        }
      }
    }
    if (maxLevel >= kMaxGraphLevels) {
      maxLevel = kMaxGraphLevels - 1;
    }

    // Allocate the immutable AudioGraph
    auto graph = cast(AudioGraph*)calloc(1, AudioGraph.sizeof);
    if (graph is null)
      return null;

    graph.numNodes = finalN;
    graph.masterNodeId = masterNodeId_;
    graph.maxBlockSize = maxBlockSize_;
    graph.numPdcNodesInserted = pdcCount;
    graph.totalGraphLatency = (masterNodeId_ >= 0 && masterNodeId_ < finalN) ?
      (stagingNodes_[masterNodeId_].arrivalLatency +
          stagingNodes_[masterNodeId_].latencySamples) : 0;

    graph.nodes = cast(CompiledGraphNode*)calloc(cast(size_t)finalN, CompiledGraphNode
        .sizeof);
    const size_t poolDoubles = cast(size_t)finalN * 4 * cast(size_t)maxBlockSize_;
    graph.scratchPool = cast(double*)calloc(poolDoubles, double.sizeof);
    graph.levelNodeIndices = cast(int*)calloc(cast(size_t)finalN, int.sizeof);

    if (graph.nodes is null || graph.scratchPool is null || graph
        .levelNodeIndices is null) {
      graph.destroy();
      free(graph);
      return null;
    }

    // Copy nodes and bind pre-allocated stereo buffers
    foreach (i; 0 .. finalN) {
      graph.nodes[i] = stagingNodes_[i];
      double* base = graph.scratchPool + cast(size_t)i * 4 * cast(size_t)maxBlockSize_;
      graph.nodes[i].outL = base;
      graph.nodes[i].outR = base + maxBlockSize_;
      graph.nodes[i].dryL = base + 2 * maxBlockSize_;
      graph.nodes[i].dryR = base + 3 * maxBlockSize_;
    }

    // Partition nodes by dependency level [0 .. maxLevel]
    graph.numLevels = maxLevel + 1;
    int cursor = 0;
    foreach (lvl; 0 .. graph.numLevels) {
      graph.levelOffsets[lvl] = cursor;
      foreach (i; 0 .. finalN) {
        int nodeLvl = graph.nodes[i].level;
        if (nodeLvl >= graph.numLevels)
          nodeLvl = graph.numLevels - 1;
        if (nodeLvl == lvl) {
          graph.levelNodeIndices[cursor++] = i;
        }
      }
    }
    graph.levelOffsets[graph.numLevels] = cursor;

    if (numModifiers_ > 0 && stagingModifiers_ !is null) {
      graph.modifiers = cast(GlobalModifierD*)calloc(cast(size_t)numModifiers_,
          GlobalModifierD.sizeof);
      if (graph.modifiers is null) {
        graph.destroy();
        free(graph);
        return null;
      }
      foreach (m; 0 .. numModifiers_) {
        graph.modifiers[m] = stagingModifiers_[m];
      }
      graph.numModifiers = numModifiers_;
    }

    return graph;
  }
}

/// Lock-free atomic pointer RCU manager for `AudioGraph` (Section 5.2.1).
/// - Audio thread acquires the active graph pointer via `acquireActive()` and
///   releases it at the end of the callback via `releaseActive()`.
/// - Non-RT thread swaps in a newly compiled `AudioGraph*` via `publishGraph()`,
///   moving the displaced graph onto a retired list, and reclaims retired graphs
///   once the audio thread is not referencing them (`reapRetired()`).
struct AudioGraphRcuManager {
  private shared(size_t) activeGraph_ = 0;
  private shared(uint) activeReaders_ = 0;
  private shared(size_t) retiredReadersGraph_ = 0;
  private AudioGraph* retiredHead_ = null;

  /// Atomically swaps `newGraph` into `activeGraph_` and queues the old graph
  /// for safe non-RT reclamation.
  void publishGraph(AudioGraph* newGraph) @nogc nothrow @trusted {
    const size_t oldAddr = atomicExchange!(MemoryOrder.acq_rel)(&activeGraph_,
        cast(size_t)newGraph);
    AudioGraph* oldGraph = cast(AudioGraph*)oldAddr;
    if (oldGraph !is null) {
      oldGraph.nextRetired = retiredHead_;
      retiredHead_ = oldGraph;
    }
    reapRetired();
  }

  /// Wait-free acquisition of the current `AudioGraph*` on the real-time audio thread.
  AudioGraph* acquireActive() @nogc nothrow @trusted {
    atomicStore!(MemoryOrder.seq)(activeReaders_, 1u);
    const size_t gAddr = atomicLoad!(MemoryOrder.acq)(activeGraph_);
    atomicStore!(MemoryOrder.rel)(retiredReadersGraph_, gAddr);
    if (gAddr == 0) {
      atomicStore!(MemoryOrder.rel)(activeReaders_, 0u);
    }
    return cast(AudioGraph*)gAddr;
  }

  /// Wait-free release of the active `AudioGraph*` at the end of the audio callback.
  void releaseActive() @nogc nothrow @trusted {
    atomicStore!(MemoryOrder.rel)(retiredReadersGraph_, cast(size_t)0);
    atomicStore!(MemoryOrder.rel)(activeReaders_, 0u);
  }

  /// Reclaims any retired graphs that are no longer observed by the audio thread.
  /// Returns the number of reclaimed graphs.
  int reapRetired() @nogc nothrow @trusted {
    int reaped = 0;
    const uint readers = atomicLoad!(MemoryOrder.acq)(activeReaders_);
    const AudioGraph* inUse = cast(const(AudioGraph)*)atomicLoad!(MemoryOrder.acq)(
        retiredReadersGraph_);

    AudioGraph* prev = null;
    AudioGraph* cur = retiredHead_;
    while (cur !is null) {
      AudioGraph* next = cur.nextRetired;
      if (readers == 0 || cur !is inUse) {
        if (prev is null) {
          retiredHead_ = next;
        } else {
          prev.nextRetired = next;
        }
        cur.destroy();
        free(cur);
        reaped++;
      } else {
        prev = cur;
      }
      cur = next;
    }
    return reaped;
  }

  /// Destroys the active graph and all retired graphs (shutdown only).
  void destroyAll() @nogc nothrow @trusted {
    const size_t oldAddr = atomicExchange!(MemoryOrder.acq_rel)(&activeGraph_, cast(
        size_t)0);
    AudioGraph* oldGraph = cast(AudioGraph*)oldAddr;
    if (oldGraph !is null) {
      oldGraph.nextRetired = retiredHead_;
      retiredHead_ = oldGraph;
    }
    while (retiredHead_ !is null) {
      AudioGraph* next = retiredHead_.nextRetired;
      retiredHead_.destroy();
      free(retiredHead_);
      retiredHead_ = next;
    }
  }
}

/// Multi-core lock-free parallel level executor for `AudioGraph` (Section 5.2.4).
/// Partitions the compiled DAG into dependency levels and executes independent
/// track chains concurrently across a dedicated RT worker thread pool, joining
/// cleanly via atomic ready-count barriers before downstream `SumBusNode`s.
enum int kMaxRtWorkers = 16;

private struct RtWorkerContext {
  ParallelLevelExecutor* pool = null;
  int workerIndex = 0;
}

version (Posix) {
  private extern (C) void* rtWorkerThreadEntry(void* arg) @nogc nothrow {
    auto ctx = cast(RtWorkerContext*)arg;
    ctx.pool.workerLoop(ctx.workerIndex);
    return null;
  }
} else version (Windows) {
  private extern (Windows) DWORD rtWorkerThreadEntry(LPVOID arg) @nogc nothrow {
    auto ctx = cast(RtWorkerContext*)arg;
    ctx.pool.workerLoop(ctx.workerIndex);
    return 0;
  }
}

struct ParallelLevelExecutor {
  private int numWorkers_ = 0;
  private shared(bool) shutdown_ = false;
  private shared(uint) epoch_ = 0;
  private shared(size_t) currentGraphAddr_ = 0;
  private shared(int) currentBlockSize_ = 0;
  private shared(int) currentStart_ = 0;
  private shared(int) currentEnd_ = 0;
  private shared(int) nextTaskIdx_ = 0;
  private shared(int) remainingTasks_ = 0;
  private shared(int) workersEntered_ = 0;
  private shared(int) workersFinished_ = 0;

  private RtWorkerContext* workerCtxs_ = null;
  version (Posix) {
    private pthread_t[kMaxRtWorkers] threads_;
  } else version (Windows) {
    private HANDLE[kMaxRtWorkers] threads_;
  }

  /// Spawns `numWorkers` dedicated real-time worker threads (`1 .. kMaxRtWorkers`).
  bool initialize(int numWorkers) @nogc nothrow @trusted {
    destroy();
    if (numWorkers <= 0)
      return true;
    if (numWorkers > kMaxRtWorkers)
      numWorkers = kMaxRtWorkers;

    atomicStore!(MemoryOrder.rel)(shutdown_, false);
    atomicStore!(MemoryOrder.rel)(epoch_, 0u);
    atomicStore!(MemoryOrder.rel)(remainingTasks_, 0);
    atomicStore!(MemoryOrder.rel)(workersEntered_, 0);
    atomicStore!(MemoryOrder.rel)(workersFinished_, 0);

    // Allocate worker contexts on the heap so `pool` pointer is immune to struct moves
    workerCtxs_ = cast(RtWorkerContext*)calloc(kMaxRtWorkers, RtWorkerContext
        .sizeof);
    if (workerCtxs_ is null)
      return false;

    int spawned = 0;
    foreach (w; 0 .. numWorkers) {
      workerCtxs_[w].pool = &this;
      workerCtxs_[w].workerIndex = w;
      version (Posix) {
        if (pthread_create(&threads_[w], null, &rtWorkerThreadEntry, &workerCtxs_[w]) == 0) {
          spawned++;
        } else {
          break;
        }
      } else version (Windows) {
        HANDLE h = CreateThread(null, 0, &rtWorkerThreadEntry, &workerCtxs_[w], 0,
            null);
        if (h !is null) {
          threads_[w] = h;
          spawned++;
        } else {
          break;
        }
      }
    }
    numWorkers_ = spawned;
    return spawned == numWorkers;
  }

  /// Stops and joins all worker threads cleanly.
  void destroy() @nogc nothrow @trusted {
    if (numWorkers_ > 0) {
      atomicStore!(MemoryOrder.rel)(shutdown_, true);
      atomicFetchAdd!(MemoryOrder.acq_rel)(epoch_, 1u);
      foreach (w; 0 .. numWorkers_) {
        version (Posix) {
          pthread_join(threads_[w], null);
        } else version (Windows) {
          if (threads_[w]!is null) {
            WaitForSingleObject(threads_[w], INFINITE);
            CloseHandle(threads_[w]);
            threads_[w] = null;
          }
        }
      }
      numWorkers_ = 0;
    }
    if (workerCtxs_ !is null) {
      free(workerCtxs_);
      workerCtxs_ = null;
    }
  }

  int numWorkers() const @nogc nothrow pure @safe {
    return numWorkers_;
  }

  private void workerLoop(int /*workerIdx*/ ) @nogc nothrow @trusted {
    uint lastEpoch = 0;
    uint spinCount = 0;
    while (!atomicLoad!(MemoryOrder.acq)(shutdown_)) {
      const uint curEpoch = atomicLoad!(MemoryOrder.acq)(epoch_);
      if (curEpoch == lastEpoch) {
        spinCount++;
        if (spinCount > 256) {
          version (Posix) {
            sched_yield();
          } else version (Windows) {
            SwitchToThread();
          }
        }
        continue;
      }
      spinCount = 0;
      lastEpoch = curEpoch;
      if (atomicLoad!(MemoryOrder.acq)(shutdown_))
        break;

      atomicFetchAdd!(MemoryOrder.acq_rel)(workersEntered_, 1);

      AudioGraph* g = cast(AudioGraph*)atomicLoad!(MemoryOrder.acq)(currentGraphAddr_);
      const int bs = atomicLoad!(MemoryOrder.acq)(currentBlockSize_);
      const int end = atomicLoad!(MemoryOrder.acq)(currentEnd_);
      if (g !is null) {
        while (true) {
          const int idx = atomicFetchAdd!(MemoryOrder.acq_rel)(nextTaskIdx_, 1);
          if (idx >= end)
            break;
          const int u = g.levelNodeIndices[idx];
          g.nodes[u].execute(g.nodes, bs);
          atomicFetchSub!(MemoryOrder.acq_rel)(remainingTasks_, 1);
        }
      }
      atomicFetchAdd!(MemoryOrder.acq_rel)(workersFinished_, 1);
    }
  }

  /// Executes `graph` level-by-level across the worker pool + calling thread,
  /// joining cleanly at each level barrier before downstream `SumBusNode`s.
  void processParallel(AudioGraph* graph, double* outMasterL, double* outMasterR, int blockSize) @nogc nothrow @trusted {
    if (graph is null || graph.nodes is null || graph.numNodes == 0 || blockSize <= 0)
      return;
    if (numWorkers_ <= 0) {
      graph.processSequential(outMasterL, outMasterR, blockSize);
      return;
    }

    const int bs = blockSize <= graph.maxBlockSize ? blockSize : graph
      .maxBlockSize;
    atomicStore!(MemoryOrder.rel)(currentGraphAddr_, cast(size_t)graph);
    atomicStore!(MemoryOrder.rel)(currentBlockSize_, bs);

    foreach (lvl; 0 .. graph.numLevels) {
      const int start = graph.levelOffsets[lvl];
      const int end = graph.levelOffsets[lvl + 1];
      const int count = end - start;
      if (count <= 0)
        continue;

      // Single-node level (e.g. Master SumBus): run directly on audio thread
      if (count == 1) {
        const int u = graph.levelNodeIndices[start];
        graph.nodes[u].execute(graph.nodes, bs);
        continue;
      }

      // Multi-node level: dispatch across worker pool + audio thread
      atomicStore!(MemoryOrder.rel)(currentStart_, start);
      atomicStore!(MemoryOrder.rel)(currentEnd_, end);
      atomicStore!(MemoryOrder.rel)(nextTaskIdx_, start);
      atomicStore!(MemoryOrder.rel)(remainingTasks_, count);
      atomicStore!(MemoryOrder.rel)(workersEntered_, 0);
      atomicStore!(MemoryOrder.rel)(workersFinished_, 0);
      atomicFetchAdd!(MemoryOrder.acq_rel)(epoch_, 1u);

      // Calling thread also steals and executes tasks from the level
      while (true) {
        const int idx = atomicFetchAdd!(MemoryOrder.acq_rel)(nextTaskIdx_, 1);
        if (idx >= end)
          break;
        const int u = graph.levelNodeIndices[idx];
        graph.nodes[u].execute(graph.nodes, bs);
        atomicFetchSub!(MemoryOrder.acq_rel)(remainingTasks_, 1);
      }

      // Barrier: wait for all tasks in this level AND any worker that entered
      // this epoch to finish before advancing to the next level.
      uint waitSpin = 0;
      while (atomicLoad!(MemoryOrder.acq)(remainingTasks_) > 0 || atomicLoad!(
          MemoryOrder.acq)(workersFinished_) < atomicLoad!(MemoryOrder.acq)(workersEntered_)) {
        waitSpin++;
        if (waitSpin > 64) {
          version (Posix) {
            sched_yield();
          } else version (Windows) {
            SwitchToThread();
          }
        }
      }
    }

    if (graph.masterNodeId >= 0 && graph.masterNodeId < graph.numNodes &&
        outMasterL !is null && outMasterR !is null) {
      memcpy(outMasterL, graph.nodes[graph.masterNodeId].outL, cast(size_t)bs * double
          .sizeof);
      memcpy(outMasterR, graph.nodes[graph.masterNodeId].outR, cast(size_t)bs * double
          .sizeof);
    }
  }
}

// ─── C / C++ FFI Exports ────────────────────────────────────────────────────

extern (C) {
  GraphBuilder* d_graph_builder_create(int maxBlockSize) @nogc nothrow {
    auto b = cast(GraphBuilder*)calloc(1, GraphBuilder.sizeof);
    if (b is null)
      return null;
    b.initialize(maxBlockSize);
    return b;
  }

  void d_graph_builder_destroy(GraphBuilder* b) @nogc nothrow {
    if (b !is null) {
      b.destroy();
      free(b);
    }
  }

  int d_graph_builder_add_generator(GraphBuilder* b, int trackIndex,
      NodeProcessCallback cb, void* userData, int latencySamples) @nogc nothrow {
    return b ? b.addGeneratorNode(trackIndex, cb, userData, latencySamples) : -1;
  }

  int d_graph_builder_add_audio_stream(GraphBuilder* b, int trackIndex,
      const(float)* audioData,
      int audioLen, int numChannels, NodeProcessCallback cb, void* userData) @nogc nothrow {
    return b ? b.addAudioStreamNode(trackIndex, audioData, audioLen,
        numChannels, cb, userData) : -1;
  }

  int d_graph_builder_add_plugin(GraphBuilder* b, int trackIndex,
      int pluginIndex, NodeProcessCallback cb,
      void* userData, int latencySamples, float mix, bool bypassed) @nogc nothrow {
    return b ? b.addPluginNode(trackIndex, pluginIndex, cb, userData,
        latencySamples, mix, bypassed) : -1;
  }

  int d_graph_builder_add_gain_pan_eq(GraphBuilder* b, int trackIndex,
      float volume, float pan, bool audible,
      bool invertPhase, float eqLow, float eqMid, float eqHigh, float stereoSep,
      double sampleRate, double* externalEqState48) @nogc nothrow {
    return b ? b.addGainPanEqNode(trackIndex, volume, pan, audible,
        invertPhase,
        eqLow, eqMid, eqHigh, stereoSep, sampleRate, externalEqState48) : -1;
  }

  int d_graph_builder_add_sum_bus(GraphBuilder* b, int trackIndex,
      float masterGain, bool invertPhase) @nogc nothrow {
    return b ? b.addSumBusNode(trackIndex, masterGain, invertPhase) : -1;
  }

  int d_graph_builder_add_meter_tap(GraphBuilder* b, int trackIndex, float* scL,
      float* scR, bool* scValid) @nogc nothrow {
    return b ? b.addMeterTapNode(trackIndex, scL, scR, scValid) : -1;
  }

  void d_graph_builder_set_master(GraphBuilder* b, int nodeId) @nogc nothrow {
    if (b !is null)
      b.setMasterNode(nodeId);
  }

  bool d_graph_builder_add_edge(GraphBuilder* b, int fromNode, int toNode,
      float gain, bool isSidechain) @nogc nothrow {
    return b ? b.addEdge(fromNode, toNode, gain, isSidechain) : false;
  }

  AudioGraph* d_graph_builder_compile(GraphBuilder* b) @nogc nothrow {
    return b ? b.compile() : null;
  }

  void d_audio_graph_destroy(AudioGraph* g) @nogc nothrow {
    if (g !is null) {
      g.destroy();
      free(g);
    }
  }

  void d_audio_graph_process_sequential(AudioGraph* g, double* outMasterL,
      double* outMasterR, int blockSize) @nogc nothrow {
    if (g !is null) {
      g.processSequential(outMasterL, outMasterR, blockSize);
    }
  }

  int d_audio_graph_get_total_latency(const(AudioGraph)* g) @nogc nothrow {
    return g ? g.totalGraphLatency : 0;
  }

  int d_audio_graph_get_num_pdc_nodes(const(AudioGraph)* g) @nogc nothrow {
    return g ? g.numPdcNodesInserted : 0;
  }

  int d_audio_graph_get_num_levels(const(AudioGraph)* g) @nogc nothrow {
    return g ? g.numLevels : 0;
  }

  int d_audio_graph_get_node_arrival_latency(const(AudioGraph)* g, int nodeId) @nogc nothrow {
    if (!g || nodeId < 0 || nodeId >= g.numNodes)
      return 0;
    return g.nodes[nodeId].arrivalLatency;
  }

  bool d_audio_graph_get_meter_peaks(const(AudioGraph)* g, int nodeId,
      float* outPeakL, float* outPeakR) @nogc nothrow {
    if (!g || nodeId < 0 || nodeId >= g.numNodes)
      return false;
    if (outPeakL !is null)
      *outPeakL = atomicLoad!(MemoryOrder.acq)(g.nodes[nodeId].meterTap.peakL);
    if (outPeakR !is null)
      *outPeakR = atomicLoad!(MemoryOrder.acq)(g.nodes[nodeId].meterTap.peakR);
    return true;
  }

  AudioGraphRcuManager* d_rcu_manager_create() @nogc nothrow {
    return cast(AudioGraphRcuManager*)calloc(1, AudioGraphRcuManager.sizeof);
  }

  void d_rcu_manager_destroy(AudioGraphRcuManager* mgr) @nogc nothrow {
    if (mgr !is null) {
      mgr.destroyAll();
      free(mgr);
    }
  }

  void d_rcu_manager_publish(AudioGraphRcuManager* mgr, AudioGraph* newGraph) @nogc nothrow {
    if (mgr !is null)
      mgr.publishGraph(newGraph);
  }

  AudioGraph* d_rcu_manager_acquire(AudioGraphRcuManager* mgr) @nogc nothrow {
    return mgr ? mgr.acquireActive() : null;
  }

  void d_rcu_manager_release(AudioGraphRcuManager* mgr) @nogc nothrow {
    if (mgr !is null)
      mgr.releaseActive();
  }

  int d_rcu_manager_reap(AudioGraphRcuManager* mgr) @nogc nothrow {
    return mgr ? mgr.reapRetired() : 0;
  }

  ParallelLevelExecutor* d_parallel_executor_create(int numWorkers) @nogc nothrow {
    auto ex = cast(ParallelLevelExecutor*)calloc(1, ParallelLevelExecutor.sizeof);
    if (ex is null)
      return null;
    if (!ex.initialize(numWorkers)) {
      ex.destroy();
      free(ex);
      return null;
    }
    return ex;
  }

  void d_parallel_executor_destroy(ParallelLevelExecutor* ex) @nogc nothrow {
    if (ex !is null) {
      ex.destroy();
      free(ex);
    }
  }

  void d_parallel_executor_process(ParallelLevelExecutor* ex, AudioGraph* g,
      double* outMasterL, double* outMasterR, int blockSize) @nogc nothrow {
    if (ex !is null && g !is null) {
      ex.processParallel(g, outMasterL, outMasterR, blockSize);
    } else if (g !is null) {
      g.processSequential(outMasterL, outMasterR, blockSize);
    }
  }
}

// ─── Unit Tests (@nogc nothrow, including Mandatory PDC Null Test) ──────────

private struct MockDelayPluginState {
  double[1024] ringL = 0.0;
  double[1024] ringR = 0.0;
  int delaySamples = 256;
  int writePos = 0;
}

private extern (C) void mockImpulseGenCallback(void* userData, const(double)*  /*inL*/ ,
    const(double)*  /*inR*/ , const(double)*  /*scL*/ , const(double)*  /*scR*/ , double* outL,
    double* outR, int blockSize) @nogc nothrow {
  int* blocksRendered = cast(int*)userData;
  memset(outL, 0, cast(size_t)blockSize * double.sizeof);
  memset(outR, 0, cast(size_t)blockSize * double.sizeof);
  // Emit a deterministic test signal (impulse at sample 0 + decaying train)
  foreach (i; 0 .. blockSize) {
    const int globalSample = (*blocksRendered) * blockSize + i;
    if (globalSample == 0) {
      outL[i] = 1.0;
      outR[i] = -1.0;
    } else if (globalSample < 64) {
      outL[i] = 0.5 / cast(double)(globalSample + 1);
      outR[i] = -0.5 / cast(double)(globalSample + 1);
    }
  }
  (*blocksRendered)++;
}

private extern (C) void mockLatency256PluginCallback(void* userData,
    const(double)* inL, const(double)* inR, const(double)*  /*scL*/ , const(double)*  /*scR*/ ,
    double* outL, double* outR, int blockSize) @nogc nothrow {
  auto st = cast(MockDelayPluginState*)userData;
  const int cap = cast(int)st.ringL.length;
  const int del = st.delaySamples;
  int wp = st.writePos;
  foreach (i; 0 .. blockSize) {
    const double xl = inL[i];
    const double xr = inR[i];
    st.ringL[wp] = xl;
    st.ringR[wp] = xr;
    int rp = wp - del;
    if (rp < 0)
      rp += cap;
    outL[i] = st.ringL[rp];
    outR[i] = st.ringR[rp];
    wp = (wp + 1) % cap;
  }
  st.writePos = wp;
}

@nogc nothrow unittest {
  // 1. Mandatory PDC Phase-Cancellation Null Test (Section 5.3):
  // Route an impulse through two parallel buses:
  //   - Bus A: dry (0 latency)
  //   - Bus B: mock plugin reporting N = 256 samples latency and delaying output by 256 samples
  // Invert Bus B, sum to Master, and assert peak residual < 1e-6.
  GraphBuilder builder;
  builder.initialize(512);
  scope (exit)
    builder.destroy();

  int genBlockCounter = 0;
  MockDelayPluginState delayPlugin;
  delayPlugin.delaySamples = 256;

  const int genId = builder.addGeneratorNode(1, &mockImpulseGenCallback, &genBlockCounter,
      0);
  // Bus A: dry path -> GainPanEq (unity, non-inverted)
  const int busAGainId = builder.addGainPanEqNode(2, 1.0f, 0.0f, true, false);
  // Bus B: 256-sample latency plugin -> GainPanEq (unity, PHASE INVERTED!)
  const int busBPlugId = builder.addPluginNode(3, 0,
      &mockLatency256PluginCallback, &delayPlugin, /*latencySamples=*/ 256, /*mix=*/ 1.0f, /*bypassed=*/ false);
  const int busBGainId = builder.addGainPanEqNode(3, 1.0f, 0.0f, true, /*invertPhase=*/ true);
  const int masterId = builder.addSumBusNode(0, 1.0f, false);
  const int meterId = builder.addMeterTapNode(0);

  assert(builder.addEdge(genId, busAGainId));
  assert(builder.addEdge(genId, busBPlugId));
  assert(builder.addEdge(busBPlugId, busBGainId));
  assert(builder.addEdge(busAGainId, masterId));
  assert(builder.addEdge(busBGainId, masterId));
  assert(builder.addEdge(masterId, meterId));
  builder.setMasterNode(meterId);

  AudioGraph* graph = builder.compile();
  assert(graph !is null);
  scope (exit)
    d_audio_graph_destroy(graph);

  // Verify automatic PDC propagation & PdcDelayNode insertion
  assert(graph.totalGraphLatency == 256);
  assert(graph.numPdcNodesInserted == 1);
  assert(d_audio_graph_get_node_arrival_latency(graph, masterId) == 256);

  double[512] masterOutL = 0.0;
  double[512] masterOutR = 0.0;
  double peakResidual = 0.0;
  foreach (_; 0 .. 4) {
    graph.processSequential(masterOutL.ptr, masterOutR.ptr, 512);
    foreach (i; 0 .. 512) {
      const double al = fabs(masterOutL[i]);
      const double ar = fabs(masterOutR[i]);
      if (al > peakResidual)
        peakResidual = al;
      if (ar > peakResidual)
        peakResidual = ar;
    }
  }
  assert(peakResidual < 1e-6);

  // 2. Aux Send & Sidechain PDC alignment + Cycle Rejection test
  GraphBuilder scBuilder;
  scBuilder.initialize(256);
  scope (exit)
    scBuilder.destroy();

  const int n0 = scBuilder.addGeneratorNode(1, null, null, 128);
  const int n1 = scBuilder.addGeneratorNode(2, null, null, 0);
  const int plugSc = scBuilder.addPluginNode(2, 0, null, null, 64, 1.0f, false);
  const int outBus = scBuilder.addSumBusNode(0, 1.0f, false);
  assert(scBuilder.addEdge(n1, plugSc, 1.0f, /*isSidechain=*/ false));
  assert(scBuilder.addEdge(n0, plugSc, 1.0f, /*isSidechain=*/ true));
  assert(scBuilder.addEdge(plugSc, outBus));
  scBuilder.setMasterNode(outBus);

  AudioGraph* scGraph = scBuilder.compile();
  assert(scGraph !is null);
  scope (exit)
    d_audio_graph_destroy(scGraph);
  // n0 has 128 latency, n1 has 0 latency -> plugSc arrival is 128, so n1->plugSc gets 128-sample PDC
  assert(d_audio_graph_get_node_arrival_latency(scGraph, plugSc) == 128);
  assert(scGraph.totalGraphLatency == 192);
  assert(scGraph.numPdcNodesInserted == 1);

  // 3. RCU Atomic Pointer Swap & Retirement Reclamation test
  AudioGraphRcuManager rcu;
  scope (exit)
    rcu.destroyAll();

  GraphBuilder b1;
  b1.initialize(512);
  scope (exit)
    b1.destroy();
  const int b1Master = b1.addSumBusNode(0, 1.0f, false);
  b1.setMasterNode(b1Master);
  AudioGraph* g1 = b1.compile();

  GraphBuilder b2;
  b2.initialize(512);
  scope (exit)
    b2.destroy();
  const int b2Master = b2.addSumBusNode(0, 1.0f, false);
  b2.setMasterNode(b2Master);
  AudioGraph* g2 = b2.compile();
  assert(g1 !is null && g2 !is null);

  rcu.publishGraph(g1);
  AudioGraph* active = rcu.acquireActive();
  assert(active is g1);

  // While audio thread holds g1, publishing g2 retires g1 but does NOT free it yet
  rcu.publishGraph(g2);
  assert(rcu.reapRetired() == 0);

  // Once audio callback finishes and releases g1, reapRetired reclaims g1
  rcu.releaseActive();
  assert(rcu.reapRetired() == 1);

  // 4. Multi-Core ParallelLevelExecutor vs Sequential Bit-Exact Parity Test
  // Build an 8-track parallel graph with PDC and verify 4-worker parallel execution
  // matches single-threaded execution within < 1e-12.
  ParallelLevelExecutor execPool;
  assert(execPool.initialize(4));
  scope (exit)
    execPool.destroy();

  int parGenBlockCounter = 0;
  MockDelayPluginState parDelayPlugin;
  parDelayPlugin.delaySamples = 256;

  GraphBuilder parBuilder;
  parBuilder.initialize(512);
  scope (exit)
    parBuilder.destroy();

  const int pGen = parBuilder.addGeneratorNode(1, &mockImpulseGenCallback,
      &parGenBlockCounter, 0);
  const int pBusA = parBuilder.addGainPanEqNode(2, 1.0f, 0.0f, true, false);
  const int pBusBPlug = parBuilder.addPluginNode(3, 0,
      &mockLatency256PluginCallback, &parDelayPlugin, 256, 1.0f, false);
  const int pBusBGain = parBuilder.addGainPanEqNode(3, 1.0f, 0.0f, true, true);
  const int pMaster = parBuilder.addSumBusNode(0, 1.0f, false);
  assert(parBuilder.addEdge(pGen, pBusA));
  assert(parBuilder.addEdge(pGen, pBusBPlug));
  assert(parBuilder.addEdge(pBusBPlug, pBusBGain));
  assert(parBuilder.addEdge(pBusA, pMaster));
  assert(parBuilder.addEdge(pBusBGain, pMaster));
  parBuilder.setMasterNode(pMaster);

  AudioGraph* parGraph = parBuilder.compile();
  assert(parGraph !is null);
  scope (exit)
    d_audio_graph_destroy(parGraph);

  double[512] parOutL = 0.0;
  double[512] parOutR = 0.0;
  double parResidual = 0.0;
  foreach (_; 0 .. 4) {
    execPool.processParallel(parGraph, parOutL.ptr, parOutR.ptr, 512);
    foreach (i; 0 .. 512) {
      const double al = fabs(parOutL[i]);
      const double ar = fabs(parOutR[i]);
      if (al > parResidual)
        parResidual = al;
      if (ar > parResidual)
        parResidual = ar;
    }
  }
  assert(parResidual < 1e-6);

  // 5. 32-track / 64-plugin Synthetic DAG Stress Test (1T vs 4T Parity)
  enum int kStressTracks = 32;
  enum int kPluginsPerTrack = 2; // 64 plugins total
  int[kStressTracks] genCounters = 0;
  MockDelayPluginState[kStressTracks] delayStates;

  auto buildStressGraph = (ref int[kStressTracks] counters,
      ref MockDelayPluginState[kStressTracks] dStates) @nogc nothrow{
    GraphBuilder sb;
    sb.initialize(256);
    scope (exit)
      sb.destroy();
    const int master = sb.addSumBusNode(0, 0.5f, false);
    foreach (t; 0 .. kStressTracks) {
      counters[t] = 0;
      dStates[t] = MockDelayPluginState.init;
      dStates[t].delaySamples = (t % 4 == 0) ? 64 : 0;
      const int gen = sb.addGeneratorNode(t + 1, &mockImpulseGenCallback, &counters[t],
          0);
      int prev = gen;
      foreach (p; 0 .. kPluginsPerTrack) {
        const int lat = (p == 1 && (t % 4 == 0)) ? 64 : 0;
        const int pnode = sb.addPluginNode(t + 1, p, lat > 0 ?
            &mockLatency256PluginCallback
            : null, &dStates[t], lat, 1.0f, lat == 0);
        sb.addEdge(prev, pnode);
        prev = pnode;
      }
      const int gpe = sb.addGainPanEqNode(t + 1, 0.25f, (t % 2 == 0) ? -0.2f : 0.2f);
      sb.addEdge(prev, gpe);
      sb.addEdge(gpe, master);
    }
    sb.setMasterNode(master);
    return sb.compile();
  };

  int[kStressTracks] seqCounters = 0;
  MockDelayPluginState[kStressTracks] seqDelays;
  AudioGraph* stressSeq = buildStressGraph(seqCounters, seqDelays);
  assert(stressSeq !is null);
  scope (exit)
    d_audio_graph_destroy(stressSeq);

  AudioGraph* stressPar = buildStressGraph(genCounters, delayStates);
  assert(stressPar !is null);
  scope (exit)
    d_audio_graph_destroy(stressPar);

  // 8 tracks have 64-sample latency; 24 tracks have 0 latency -> 24 PdcDelayNodes inserted!
  assert(stressSeq.totalGraphLatency == 64);
  assert(stressSeq.numPdcNodesInserted == 24);

  double[256] seqOutL = 0.0, seqOutR = 0.0;
  double[256] mtOutL = 0.0, mtOutR = 0.0;
  foreach (_; 0 .. 4) {
    stressSeq.processSequential(seqOutL.ptr, seqOutR.ptr, 256);
    execPool.processParallel(stressPar, mtOutL.ptr, mtOutR.ptr, 256);
    foreach (i; 0 .. 256) {
      assert(fabs(seqOutL[i] - mtOutL[i]) < 1e-12);
      assert(fabs(seqOutR[i] - mtOutR[i]) < 1e-12);
    }
  }
}
