module gui_d.e2e_ipc_test;

import core.sync.mutex : Mutex;
import core.thread : Thread, msecs;
import gui_d.ipc_client;
import gui_d.transport_model;
import pb.commands : PluginHostMode, TransportCmd;
import pb.core : PbAutoPoint = AutomationPoint, PbPlaybackMode = PlaybackMode,
  PbProject = Project, TrackType;
import pb.notifications : Notification, ProjectMetaDiff, StateDiff, StateSync;
import std.file : exists, getSize, mkdirRecurse, remove, rmdirRecurse, tempDir;
import std.path : buildPath, dirName;
import std.process : environment;
import std.stdio : stderr, writeln;

private string resolveHbkPlayPath() {
  string[] candidates = [
    "engine/hbk-play", "./engine/hbk-play", "../engine/hbk-play",
  ];
  const string srcdir = environment.get("TEST_SRCDIR", "");
  if (srcdir.length > 0) {
    candidates ~= buildPath(srcdir, "_main", "engine", "hbk-play");
    candidates ~= buildPath(srcdir, "engine", "hbk-play");
  }
  const string rdir = environment.get("RUNFILES_DIR", "");
  if (rdir.length > 0) {
    candidates ~= buildPath(rdir, "_main", "engine", "hbk-play");
  }
  foreach (c; candidates) {
    if (exists(c))
      return c;
  }
  return "";
}

private string resolveTestdataPath(string rel) {
  if (exists(rel))
    return rel;
  const string srcdir = environment.get("TEST_SRCDIR", "");
  if (srcdir.length > 0) {
    const p = buildPath(srcdir, "_main", rel);
    if (exists(p))
      return p;
  }
  return rel;
}

unittest {
  const string engineBin = resolveHbkPlayPath();
  assert(engineBin.length > 0, "Could not locate hbk-play binary in Bazel runfiles");

  auto qMutex = new Mutex();
  Notification[] rxQueue;

  auto client = new EngineProcessClient((Notification notif) {
    synchronized (qMutex) {
      rxQueue ~= notif;
    }
  });
  assert(client.start(engineBin), "Failed to spawn hbk-play subprocess: " ~ engineBin);
  scope (exit)
    client.stop();

  TransportModel model;
  model.initDefaultTemplate();
  bool hasLatestSnapshot = false;
  PbProject latestSnapshot;
  ulong latestSnapshotRev = 0;

  void drainNotifications(int waitMs = 15) {
    if (waitMs > 0)
      Thread.sleep(waitMs.msecs);
    Notification[] batch;
    synchronized (qMutex) {
      batch = rxQueue.dup;
      rxQueue.length = 0;
    }
    foreach (n; batch) {
      if (n.state_sync.hasValue && n.state_sync.value.is_full_snapshot &&
          n.state_sync.value.full_snapshot.hasValue) {
        hasLatestSnapshot = true;
        latestSnapshot = n.state_sync.value.full_snapshot.value;
        latestSnapshotRev = n.state_sync.value.revision;
      } else if (n.full_sync.hasValue) {
        hasLatestSnapshot = true;
        latestSnapshot = n.full_sync.value;
        latestSnapshotRev = n.full_sync.value.state_revision;
      }
      model.applyNotification(n);
      ulong reqRev = 0;
      if (model.consumeFullSyncRequest(reqRev)) {
        client.sendRequest(makeRequestFullSyncRequest(reqRev));
      }
    }
  }

  void assertModelMatchesSnapshot(ref const(TransportModel) m, ref const(PbProject) p) {
    import core.math : fabs;

    if (p.bpm > 0.0f) {
      assert(fabs(m.bpm - cast(double)p.bpm) < 0.05,
          "BPM parity mismatch between TransportModel and engine Project snapshot");
    }
    assert(fabs(cast(double)m.swingAmount - cast(double)p.swing_amount) < 0.01,
        "Swing parity mismatch between TransportModel and engine Project snapshot");
    assert(m.selectedPatternIndex == p.selected_pattern_index,
        "Selected pattern index parity mismatch");
    assert(m.channels.length == p.channels.length, "Channel count parity mismatch between TransportModel and engine Project snapshot");
    foreach (i, const ref pc; p.channels) {
      const ref mc = m.channels[i];
      assert(mc.index == cast(int)pc.channel_index, "Channel index parity mismatch");
      assert(mc.name == pc.name, "Channel name parity mismatch");
      assert(mc.uri == pc.uri, "Channel URI parity mismatch");
      assert(mc.mixerInsert == pc.mixer_insert, "Channel mixerInsert parity mismatch");
      assert(mc.muted == pc.muted && mc.soloed == pc.soloed, "Channel mute/solo parity mismatch");
      assert(mc.channelId == pc.channel_id, "Channel stable ID parity mismatch");
    }
    assert(m.patterns.length == p.patterns.length, "Pattern count parity mismatch between TransportModel and engine Project snapshot");
    foreach (i, const ref pp; p.patterns) {
      const ref mp = m.patterns[i];
      assert(mp.index == cast(int)pp.pattern_index, "Pattern index parity mismatch");
      assert(mp.lengthSteps == pp.length_steps, "Pattern lengthSteps parity mismatch");
      assert(mp.patternId == pp.pattern_id, "Pattern stable ID parity mismatch");
    }
    foreach (const ref pt; p.tracks) {
      if (pt.track_index >= 100)
        continue;
      bool foundTrack = false;
      foreach (const ref mt; m.tracks) {
        if (mt.index == cast(int)pt.track_index) {
          foundTrack = true;
          assert(mt.trackId == pt.track_id, "Track stable ID parity mismatch");
          assert(mt.muted == pt.muted && mt.soloed == pt.soloed, "Track mute/solo parity mismatch");
          if (pt.volume.hasValue) {
            assert(fabs(cast(double)mt.volume - cast(
                double)pt.volume.value) < 0.01, "Track volume parity mismatch");
          }
          if (pt.pan.hasValue) {
            assert(fabs(cast(double)mt.pan - cast(double)pt.pan.value) < 0.01,
                "Track pan parity mismatch");
          }
          assert(mt.plugins.length == pt.plugins.length, "Track plugin count parity mismatch");
          break;
        }
      }
      assert(foundTrack, "Expected every engine mixer track to exist in TransportModel");
    }
  }

  bool waitUntil(bool delegate() pred, int timeoutMs = 4000) {
    int elapsed = 0;
    while (elapsed < timeoutMs) {
      drainNotifications(15);
      if (pred())
        return true;
      elapsed += 15;
    }
    drainNotifications(0);
    return pred();
  }

  // Wait for initial ConfigInfo from runIpcLoop()
  assert(waitUntil(() => model.bufferLatencyMs > 0),
      "Timed out waiting for initial ConfigInfo from hbk-play");

  // 1. Sync default FL template -> engine (including track 4 automation + channels 0..3)
  model.saveCurrentPatternToStore();
  client.sendRequest(makeSetBpmRequest(cast(float)model.bpm));
  foreach (ref trk; model.tracks) {
    client.sendRequest(makeSetTrackTypeRequest(trk.index, trk.index == 0 ?
        TrackType.TRACK_MASTER : TrackType.TRACK_GROUP));
    if (trk.index > 0) {
      client.sendRequest(makeSetOutputRoutingRequest(trk.index, trk.routedTo));
    }
    client.sendRequest(makeTrackVolumeRequest(trk.index, trk.volume));
    client.sendRequest(makeTrackPanRequest(trk.index, trk.pan));
    foreach (ref plug; trk.plugins) {
      if (plug.uri.length > 0) {
        client.sendRequest(makePluginLoadRequest(trk.index, plug.uri, plug
            .pluginIndex));
      }
    }
  }
  foreach (ref ch; model.channels) {
    client.sendRequest(makeSequencerAddChannelRequest(ch.index, ch.name,
        ch.uri, ch.category, ch.color, ch.mixerInsert));
    client.sendRequest(makeSequencerVolumeChannelRequest(ch.index, ch.volume));
  }
  // Route Channel 0 -> Master (0) explicitly to verify mixer_insert=0 preservation across save/load
  model.channels[0].mixerInsert = 0;
  client.sendRequest(makeSequencerRouteChannelRequest(0, 0));

  foreach (ref pat; model.patterns) {
    client.sendRequest(makeSequencerAddPatternRequest(pat.index, pat.name,
        pat.color, pat.lengthSteps));
    foreach (ref cp; pat.channelSteps) {
      foreach (stepIdx; 0 .. 16) {
        if (cp.steps[stepIdx]) {
          client.sendRequest(makeSequencerStepRequest(pat.index, cp.channelIndex, stepIdx,
              true));
        }
      }
      if (cp.notes.length > 0) {
        client.sendRequest(makeSequencerChannelNotesRequest(pat.index, cp
            .channelIndex, cp.notes));
      }
    }
  }

  const string loopWav = resolveTestdataPath("testdata/loop140.wav");
  assert(exists(loopWav), "Missing testdata/loop140.wav in runfiles");

  foreach (ref trk; model.tracks) {
    bool addedAuto = false;
    uint autoIdx = 0;
    foreach (ref cl; trk.clips) {
      const float durBeats = cast(float)(cl.durationSec * (model.bpm / 60.0));
      if (cl.kind == PlaylistClipKind.PATTERN) {
        client.sendRequest(makeAddPatternTimelineClipRequest(trk.index,
            cl.patternIndex, cast(float)cl.startTimeSec, durBeats));
      } else if (cl.kind == PlaylistClipKind.AUDIO) {
        client.sendRequest(makeAddTimelineClipRequest(trk.index, loopWav,
            cast(float)cl.startTimeSec, durBeats));
      } else if (cl.kind == PlaylistClipKind.AUTOMATION) {
        if (!addedAuto) {
          client.sendRequest(makeAutomationAddLaneRequest(trk.index, 0, 0));
          addedAuto = true;
        }
        client.sendRequest(makeAutomationAddClipRequest(trk.index, 0,
            cast(float)cl.startTimeSec, durBeats));
        PbAutoPoint[] pts;
        foreach (const ref ap; cl.autoPoints) {
          pts ~= PbAutoPoint(ap.normTime * durBeats, ap.value, 0.0f);
        }
        client.sendRequest(makeAutomationUpdatePointsRequest(trk.index, 0, autoIdx,
            pts));
        ++autoIdx;
      }
    }
  }

  // Verify generator ParamList arrived with real parameters
  const bool syncedInitial = waitUntil(() => model.channels.length >= 4 &&
      model.channels[3].generatorPlugin.params.length > 0 &&
      model.channels[3].generatorPlugin.name.length > 0);
  if (!syncedInitial) {
    stderr.writefln("E2E initial sync failed: ch=%d ch3_params=%d ch0_ins=%d",
        model.channels.length, model.channels.length > 3 ?
        model.channels[3].generatorPlugin.params.length : 0,
        model.channels.length > 0 ? model.channels[0].mixerInsert : -1);
  }
  assert(syncedInitial, "Expected hbk-play to sync 4 channels and generator ParamList");

  // 2. Verify SET_BPM updates BPM cleanly without clearing channels or clips
  client.sendRequest(makeSetBpmRequest(128.0f));
  assert(waitUntil(() => model.bpm > 127.0 && model.bpm < 129.0),
      "Expected BPM update to reach TransportModel");
  assert(model.channels.length >= 4, "SET_BPM must not wipe channels via ClearProject");

  // 3. Verify Remove FX slot leaves no zombie 'Plugin'
  const size_t t1Arr = model.ensureTrackIndex(1);
  const size_t origFxCount = model.tracks[t1Arr].plugins.length;
  if (origFxCount > 0) {
    client.sendRequest(makePluginRemoveRequest(1, 0));
    assert(waitUntil(() => model.tracks[t1Arr].plugins.length == origFxCount - 1),
        "Expected FX removal to update Track 1 plugins cleanly");
    foreach (ref p; model.tracks[t1Arr].plugins) {
      assert(p.name != "Plugin", "FX removal left a zombie 'Plugin' slot");
    }
  }

  // 4. Verify Save (nested parent dir), Collect Files, Bounce WAV, and Load round-trip
  const string testDir = buildPath(tempDir(), "hibiki_gui_e2e_test");
  if (exists(testDir))
    rmdirRecurse(testDir);
  mkdirRecurse(testDir);
  scope (exit) {
    if (exists(testDir))
      rmdirRecurse(testDir);
  }

  const string projPath = buildPath(testDir, "nested", "dir", "song.hbk");
  const string collectDir = buildPath(testDir, "collected");
  const string bounceWav = buildPath(testDir, "renders", "mix.wav");

  client.sendRequest(makeProjectSaveRequest(projPath));
  assert(waitUntil(() => exists(projPath) && getSize(projPath) > 0, 5000),
      "Expected ACTION_SAVE to create parent directories and write non-empty .hbk");

  client.sendRequest(makeProjectCollectFilesRequest(collectDir));
  const string collectedAudio = buildPath(collectDir, "audio", "loop140.wav");
  assert(waitUntil(() => exists(collectedAudio) && getSize(collectedAudio) > 0,
      5000),
      "Expected ACTION_COLLECT_FILES to copy loop140.wav into collectDir/audio");

  client.sendRequest(makeProjectBounceRequest(bounceWav));
  assert(waitUntil(() => model.lastBouncePath == bounceWav && exists(bounceWav) &&
      getSize(bounceWav) > 44, 15000),
      "Expected ACTION_BOUNCE to create parent dirs and render non-empty WAV");

  // Verify bounced mix.wav contains non-silent audio samples
  {
    import std.file : read;

    const ubyte[] wavBytes = cast(const(ubyte)[])read(bounceWav);
    assert(wavBytes.length > 44 && wavBytes[0 .. 4] == cast(const(ubyte)[])"RIFF",
        "Expected valid RIFF WAV header from ACTION_BOUNCE");
    const ushort audioFmt = cast(ushort)(wavBytes[20] | (wavBytes[21] << 8));
    const ushort bitsPerSample = cast(ushort)(wavBytes[34] | (wavBytes[35] << 8));
    // Scan 'data' chunk payload after finding "data" marker
    size_t dataOff = 36;
    uint dataSize = 0;
    while (dataOff + 8 <= wavBytes.length) {
      const uint chunkSz = cast(uint)wavBytes[dataOff + 4] | (cast(
          uint)wavBytes[dataOff + 5] << 8) | (
          cast(uint)wavBytes[dataOff + 6] << 16) | (
          cast(uint)wavBytes[dataOff + 7] << 24);
      if (wavBytes[dataOff .. dataOff + 4] == cast(const(ubyte)[])"data") {
        dataOff += 8;
        dataSize = chunkSz;
        break;
      }
      dataOff += 8 + chunkSz;
    }
    assert(dataSize > 0 && dataOff + dataSize <= wavBytes.length,
        "Expected non-empty WAV data chunk");
    double peakAmp = 0.0;
    if (audioFmt == 1 && bitsPerSample == 16) {
      for (size_t i = dataOff; i + 1 < dataOff + dataSize; i += 2) {
        const short s = cast(short)(wavBytes[i] | (wavBytes[i + 1] << 8));
        const double a = (s < 0 ? -cast(double)s : cast(double)s) / 32768.0;
        if (a > peakAmp)
          peakAmp = a;
      }
    } else if (audioFmt == 1 && bitsPerSample == 24) {
      for (size_t i = dataOff; i + 2 < dataOff + dataSize; i += 3) {
        int v = wavBytes[i] | (wavBytes[i + 1] << 8) | (wavBytes[i + 2] << 16);
        if ((v & 0x800000) != 0)
          v |= 0xFF000000;
        const double a = (v < 0 ? -cast(double)v : cast(double)v) / 8388608.0;
        if (a > peakAmp)
          peakAmp = a;
      }
    } else {
      // Fallback non-zero byte check for IEEE float or other valid PCM formats
      foreach (b; wavBytes[dataOff .. dataOff + dataSize]) {
        if (b != 0) {
          peakAmp = 0.5;
          break;
        }
      }
    }
    assert(peakAmp > 0.001, "Expected bounced mix.wav to contain non-silent audio waveform");
  }

  // 5. Verify PAT/SONG switch, 32-step toggle, Undo/Redo, and ACTION_CLEAR_HISTORY
  client.sendRequest(makeSequencerModeRequest(PbPlaybackMode.PLAYBACK_MODE_PAT));
  assert(waitUntil(() => model.playbackMode == PlaybackMode.PAT, 4000),
      "Expected PLAYBACK_MODE_PAT sync");
  client.sendRequest(makeSequencerModeRequest(PbPlaybackMode.PLAYBACK_MODE_SONG));
  assert(waitUntil(() => model.playbackMode == PlaybackMode.SONG, 4000),
      "Expected PLAYBACK_MODE_SONG sync");

  client.sendRequest(makeSequencerPatternLengthRequest(0, 32));
  client.sendRequest(makeSequencerStepRequest(0, 0, 20, true));

  // Corrupt local flags so assertions prove notifications came back from engine SyncProjectToGui
  model.patterns[0].lengthSteps = 16;
  model.channels[0].steps[20] = true;
  client.sendRequest(makeUndoRedoRequest(false));
  assert(waitUntil(() => model.patterns.length > 0 &&
      model.patterns[0].lengthSteps == 32 && model.channels.length > 0 &&
      !model.channels[0].steps[20], 4000), "Expected Undo to revert sequencer step 20 while retaining 32-step pattern length");

  client.sendRequest(makeUndoRedoRequest(true));
  assert(waitUntil(() => model.channels.length > 0 && model.channels[0].steps[20],
      4000), "Expected Redo to restore sequencer step 20");

  client.sendRequest(makeClearHistoryRequest());
  client.sendRequest(makeUndoRedoRequest(false));
  const string proj32Path = buildPath(testDir, "nested", "dir", "song32.hbk");
  client.sendRequest(makeProjectSaveRequest(proj32Path));
  assert(waitUntil(() => exists(proj32Path) && getSize(proj32Path) > 0, 4000),
      "Expected Save after ClearHistory to succeed");
  model.patterns[0].lengthSteps = 16;
  model.channels[0].steps[20] = false;
  client.sendRequest(makeProjectLoadRequest(proj32Path));
  assert(waitUntil(() => model.patterns.length > 0 &&
      model.patterns[0].lengthSteps == 32 && model.channels.length > 0 &&
      model.channels[0].steps[20], 4000), "Expected ACTION_CLEAR_HISTORY + Save/Load to prove Undo left step 20 active in 32-step pattern");

  // 6. Wipe model, load saved .hbk back, and verify channels + automation clips come back from engine
  model.channels.length = 0;
  model.patterns.length = 0;
  client.sendRequest(makeProjectLoadRequest(projPath));
  const size_t t4Arr = model.ensureTrackIndex(4);
  assert(waitUntil(() {
      if (model.channels.length < 4 || model.patterns.length < 1)
        return false;
      const size_t idx4 = model.ensureTrackIndex(4);
      foreach (const ref cl; model.tracks[idx4].clips) {
        if (cl.kind == PlaylistClipKind.AUTOMATION && cl.autoPoints.length >= 2)
          return true;
      }
      return false;
    }, 5000), "Expected ACTION_LOAD round-trip to restore channels, patterns, and Track 4 automation clips");
  assert(model.channels[0].mixerInsert == 0, "Expected mixerInsert=0 preserved after Save/Load");

  // 7. Phase 1 SSOT: Revisioned state parity & revision-gap auto-resync via RequestFullSync
  {
    hasLatestSnapshot = false;
    client.sendRequest(makeRequestFullSyncRequest(0));
    assert(waitUntil(() => hasLatestSnapshot && model.lastAppliedRevision > 0, 4000),
        "Expected RequestFullSync to deliver full StateSync snapshot with revision > 0");
    assertModelMatchesSnapshot(model, latestSnapshot);

    const ulong revBefore = model.lastAppliedRevision;
    // Perform a sequence of channel, pattern, mixer, and plugin mutations
    client.sendRequest(makeSetBpmRequest(134.0f));
    client.sendRequest(makeTrackMuteRequest(2, true));
    client.sendRequest(makeTrackVolumeRequest(2, 0.55f));
    client.sendRequest(makeSequencerSwingRequest(0.22f));
    client.sendRequest(makeSequencerMuteChannelRequest(1, true));
    client.sendRequest(makeSequencerStepRequest(0, 0, 2, true));
    assert(waitUntil(() => model.lastAppliedRevision > revBefore &&
        model.bpm > 133.5 && model.bpm < 134.5, 4000), "Expected mutations to advance lastAppliedRevision and update TransportModel");

    // Request authoritative full snapshot and assert strict GUI <-> Engine parity
    hasLatestSnapshot = false;
    client.sendRequest(makeRequestFullSyncRequest(model.lastAppliedRevision));
    assert(waitUntil(() => hasLatestSnapshot, 4000),
        "Expected full snapshot after mutations for parity verification");
    assertModelMatchesSnapshot(model, latestSnapshot);

    // Simulate a dropped diff (revision gap) and verify auto-resync restores parity
    const ulong preGapRev = model.lastAppliedRevision;
    StateSync gapSync;
    gapSync.revision = preGapRev + 5;
    gapSync.is_full_snapshot = false;
    StateDiff gapDiff;
    ProjectMetaDiff gapMeta;
    gapMeta.bpm.set(199.0f);
    gapDiff.project_meta.set(gapMeta);
    gapSync.diff.set(gapDiff);
    Notification nGap;
    nGap.state_sync.set(gapSync);
    model.applyNotification(nGap);
    ulong gapReqRev = 0;
    assert(model.consumeFullSyncRequest(gapReqRev) && gapReqRev == preGapRev,
        "Expected revision gap to trigger auto-resync request");
    assert(model.bpm < 150.0, "Gapped diff must not have been applied");

    hasLatestSnapshot = false;
    client.sendRequest(makeRequestFullSyncRequest(gapReqRev));
    assert(waitUntil(() => hasLatestSnapshot, 4000), "Expected engine to answer revision-gap RequestFullSync with full snapshot");
    assertModelMatchesSnapshot(model, latestSnapshot);
  }

  // 8. v2.2 Phase 1: Verify DeviceTelemetry delivery from Spectra & Chroma over live IPC
  {
    const int telTrack = 0;
    client.sendRequest(makePluginLoadRequest(telTrack, "builtin://spectra", 0));
    client.sendRequest(makePluginLoadRequest(telTrack, "builtin://chroma", 0));
    client.sendRequest(makeTransportRequest(TransportCmd.Action.ACTION_PLAY));
    assert(waitUntil(() {
        bool gotSpectra = false;
        bool gotChroma = false;
        foreach (const ref dt; model.deviceTelemetry.byValue()) {
          if (cast(int)dt.trackIndex != telTrack || !dt.hasTelemetry)
            continue;
          if (dt.pluginUri == "builtin://spectra" && dt.spectrumBins.length == 64)
            gotSpectra = true;
          if (dt.pluginUri == "builtin://chroma")
            gotChroma = true;
        }
        return gotSpectra && gotChroma;
      }, 5000), "Expected live DeviceTelemetry notifications from Spectra and Chroma");
    client.sendRequest(makeTransportRequest(TransportCmd.Action.ACTION_STOP));
  }

  // 8b. v2.2 Phase 4: Verify adding, bypassing, and tweaking ArpGen -> ScaleLock over live IPC
  {
    const int genTrk = 100; // Channel 0 generator track
    client.sendRequest(makeMidiFxAddRequest(genTrk, "midi://arp"));
    client.sendRequest(makeMidiFxAddRequest(genTrk, "midi://scale"));
    assert(waitUntil(() => model.channels.length > 0 &&
        model.channels[0].midiEffects.length == 2 &&
        model.channels[0].midiEffects[0].path == "midi://arp" &&
        model.channels[0].midiEffects[1].path == "midi://scale", 4000),
        "Expected ArpGen -> ScaleLock MIDI FX chain to sync back to Channel 0");

    // Tweak ArpGen Mode (param 0 -> 0.5 = Up-Down) and bypass ScaleLock (slot 1 -> true)
    client.sendRequest(makeMidiFxSetParamRequest(genTrk, 0, 0, 0.5f));
    client.sendRequest(makeMidiFxBypassRequest(genTrk, 1, true));
    assert(waitUntil(() => model.channels[0].midiEffects.length == 2 &&
        model.channels[0].midiEffects[0].params.length > 0 &&
        model.channels[0].midiEffects[0].params[0].currentValue > 0.49f &&
        model.channels[0].midiEffects[0].params[0].currentValue < 0.51f &&
        model.channels[0].midiEffects[1].bypassed, 4000), "Expected MidiFxCmd param tweak and bypass state to sync via StateSync");

    // Remove ScaleLock (slot 1) and verify chain shrinks to 1
    client.sendRequest(makeMidiFxRemoveRequest(genTrk, 1));
    assert(waitUntil(() => model.channels[0].midiEffects.length == 1 &&
        model.channels[0].midiEffects[0].path == "midi://arp", 4000), "Expected MidiFxCmd ACTION_REMOVE to shrink Channel 0 MIDI FX chain to 1");
  }

  // 8c. v2.2 Phase 4: Verify loading Kumi Modular Rack and sweeping Macro 1 & Routing Mode over live IPC
  {
    const int kumiTrack = 1;
    client.sendRequest(makePluginLoadRequest(kumiTrack, "builtin://kumi", 0));
    int kumiSlotIdx = -1;
    assert(waitUntil(() {
        foreach (const ref t; model.tracks) {
          if (t.index != kumiTrack)
            continue;
          foreach (const ref p; t.plugins) {
            if (p.uri == "builtin://kumi") {
              kumiSlotIdx = p.pluginIndex;
              return true;
            }
          }
        }
        return false;
      }, 4000), "Expected builtin://kumi to load onto Insert Track 1");

    // Sweep Macro 1 (param 0 -> 0.85) and switch Routing Mode (param 8 -> 1.0 = 3-Band Split)
    client.sendRequest(makePluginSetParamRequest(kumiTrack, kumiSlotIdx, 0, 0.85f));
    client.sendRequest(makePluginSetParamRequest(kumiTrack, kumiSlotIdx, 8, 1.0f));
    assert(waitUntil(() {
        auto kp = model.findPlugin(kumiTrack, kumiSlotIdx);
        if (kp is null)
          return false;
        bool macroOk = false;
        bool routeOk = false;
        foreach (const ref pm; kp.params) {
          if (pm.id == 0 && pm.currentValue > 0.84f && pm.currentValue < 0.86f)
            macroOk = true;
          if (pm.id == 8 && pm.currentValue > 0.99f)
            routeOk = true;
        }
        return macroOk && routeOk;
      }, 4000), "Expected Kumi Macro 1 sweep and 3-Band Split routing mode to sync over live IPC");
  }

  // 8d. v2.2 Phase 5: Verify Undo Tree listing & node switching over live IPC
  {
    client.sendRequest(makeSetBpmRequest(132.0f));
    assert(waitUntil(() => model.bpm > 131.5 && model.bpm < 132.5, 3000));
    // Interleave track mute so Set BPM transactions do not coalesce
    client.sendRequest(makeTrackMuteRequest(1, true));
    assert(waitUntil(() {
        foreach (const ref t; model.tracks)
          if (t.index == 1 && t.muted)
            return true;
        return false;
      }, 3000));
    client.sendRequest(makeSetBpmRequest(146.0f));
    assert(waitUntil(() => model.bpm > 145.5 && model.bpm < 146.5, 3000));
    client.sendRequest(makeUndoRedoRequest(false));
    assert(waitUntil(() => model.bpm > 131.5 && model.bpm < 132.5, 3000));
    // Create a second branch
    client.sendRequest(makeSetBpmRequest(152.0f));
    assert(waitUntil(() => model.bpm > 151.5 && model.bpm < 152.5, 3000));

    import std.format : format;

    client.sendRequest(makeListHistoryRequest());
    assert(waitUntil(() => model.historyNodes.length >= 3 && model
        .currentHistoryNodeId != 0, 4000), format("Expected ACTION_LIST_HISTORY to populate TransportModel.historyNodes (got len=%d cur=%d)",
        model.historyNodes.length, model.currentHistoryNodeId));

    // Pick a different non-root node in the history tree and switch to it
    ulong targetNodeId = 0;
    foreach (const ref hn; model.historyNodes) {
      if (hn.nodeId != 0 && hn.nodeId != model.currentHistoryNodeId) {
        targetNodeId = hn.nodeId;
        break;
      }
    }
    assert(targetNodeId != 0, "Expected at least one alternate history node");
    client.sendRequest(makeSwitchHistoryNodeRequest(targetNodeId));
    assert(waitUntil(() => model.currentHistoryNodeId == targetNodeId, 4000),
        "Expected ACTION_SWITCH_HISTORY_NODE to update currentHistoryNodeId");
  }

  // 8e. v2.2 Phase 5: Verify Tempo & Time-Signature Map sync over live IPC
  {
    client.sendRequest(makeSetTempoMapRequest([
      TempoEventState(0.0, 126.0, true), TempoEventState(8.0, 148.0, false),
    ], [TimeSigEventState(0.0, 4, 4), TimeSigEventState(8.0, 7, 8),]));
    assert(waitUntil(() => model.tempoEvents.length == 2 &&
        model.tempoEvents[0].bpm > 125.5 && model.tempoEvents[0].bpm < 126.5 &&
        model.tempoEvents[0].isRamp && model.timeSigEvents.length == 2 &&
        model.timeSigEvents[1].num == 7 && model.timeSigEvents[1].denom == 8, 4000),
        "Expected ACTION_SET_TEMPO_MAP to sync tempoEvents and timeSigEvents via StateSync");
  }

  // 8f. v2.2 Phase 5: Verify Track Freeze / Unfreeze toggle & Batch Stem Export over live IPC
  {
    const string frzCacheDir = buildPath(tempDir(), "hibiki_e2e_freeze_cache");
    mkdirRecurse(frzCacheDir);
    scope (exit) {
      if (exists(frzCacheDir))
        rmdirRecurse(frzCacheDir);
    }
    const int frzTrk = 1;
    client.sendRequest(makeFreezeTrackRequest(frzTrk, 0.1f, frzCacheDir));
    assert(waitUntil(() {
        foreach (const ref t; model.tracks)
          if (t.index == frzTrk && t.isFrozen)
            return true;
        return false;
      }, 6000), "Expected ACTION_FREEZE_TRACK to set track 1 isFrozen=true via StateSync");

    client.sendRequest(makeUnfreezeTrackRequest(frzTrk));
    assert(waitUntil(() {
        foreach (const ref t; model.tracks)
          if (t.index == frzTrk && !t.isFrozen)
            return true;
        return false;
      }, 4000), "Expected ACTION_UNFREEZE_TRACK to set track 1 isFrozen=false via StateSync");

    // Batch Stem Export
    const string stemsDir = buildPath(tempDir(), "hibiki_e2e_stems_out");
    if (exists(stemsDir))
      rmdirRecurse(stemsDir);
    mkdirRecurse(stemsDir);
    scope (exit) {
      if (exists(stemsDir))
        rmdirRecurse(stemsDir);
    }
    model.lastBouncePath = "";
    client.sendRequest(makeExportStemsRequest(stemsDir, true, 0.1f));
    assert(waitUntil(() => model.lastBouncePath.length > 0 &&
        exists(model.lastBouncePath) && getSize(model.lastBouncePath) > 44, 8000),
        "Expected ACTION_EXPORT_STEMS to export WAV stems and emit BounceFinished");
  }

  // 8g. Phase 4: Save Project -> Restart fresh hbk-play -> Load Project Round-Trip Parity
  {
    const string savePath = buildPath(tempDir(), "hibiki_e2e_roundtrip.hbk");
    if (exists(savePath))
      remove(savePath);
    scope (exit) {
      if (exists(savePath))
        remove(savePath);
    }

    const double savedBpm = model.bpm;
    const size_t savedChannelCount = model.channels.length;
    const size_t savedPatternCount = model.patterns.length;
    client.sendRequest(makeProjectSaveRequest(savePath));
    assert(waitUntil(() => exists(savePath) && getSize(savePath) > 16, 5000),
        "Expected ACTION_SAVE to persist non-empty .hbk project file");

    // Shut down original engine and launch a brand-new hbk-play instance
    client.stop();

    auto qMutex2 = new Mutex();
    Notification[] rxQueue2;
    auto client2 = new EngineProcessClient((Notification notif) {
      synchronized (qMutex2) {
        rxQueue2 ~= notif;
      }
    });
    assert(client2.start(engineBin), "Failed to spawn second hbk-play for load round-trip");
    scope (exit)
      client2.stop();

    TransportModel model2;
    model2.initDefaultTemplate();
    bool hasSnap2 = false;
    PbProject snap2;

    void drain2(int waitMs = 15) {
      if (waitMs > 0)
        Thread.sleep(waitMs.msecs);
      Notification[] batch;
      synchronized (qMutex2) {
        batch = rxQueue2.dup;
        rxQueue2.length = 0;
      }
      foreach (n; batch) {
        if (n.state_sync.hasValue && n.state_sync.value.is_full_snapshot &&
            n.state_sync.value.full_snapshot.hasValue) {
          hasSnap2 = true;
          snap2 = n.state_sync.value.full_snapshot.value;
        } else if (n.full_sync.hasValue) {
          hasSnap2 = true;
          snap2 = n.full_sync.value;
        }
        model2.applyNotification(n);
      }
    }

    client2.sendRequest(makeProjectLoadRequest(savePath));
    bool loadedOk = false;
    foreach (_; 0 .. 250) {
      drain2(20);
      if (hasSnap2 && model2.channels.length == savedChannelCount &&
          model2.patterns.length == savedPatternCount &&
          model2.bpm > savedBpm - 0.1 && model2.bpm < savedBpm + 0.1) {
        loadedOk = true;
        break;
      }
    }
    assert(loadedOk, "Expected fresh hbk-play to restore saved project state via StateSync");
    assertModelMatchesSnapshot(model2, snap2);

    // Resilience check: sending after clean stop() must be a safe no-op without crashing
    client2.stop();
    client2.sendRequest(makeSetBpmRequest(123.0f));
    assert(!client2.isRunning(),
        "Expected EngineProcessClient.isRunning() to be false after stop()");
  }

  // 9. Verify EngineProcessClient.onError surfaces process spawn failure
  string capturedErr;
  auto errClient = new EngineProcessClient((Notification n) {}, (string err) {
    capturedErr = err;
  });
  assert(!errClient.start("/nonexistent_hibiki_engine_binary_path_xyz"));
  assert(capturedErr.length > 0, "Expected failed start() to invoke EngineProcessClient.onError");
}
