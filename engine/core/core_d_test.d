module engine.core.core_d_test;

import core.math : fabs;
import engine.core.audio_file;
import engine.core.biquad_filter;
import engine.core.history;
import engine.core.math;
import engine.core.midi;
import engine.core.modulator;
import engine.core.project;
import engine.core.resample;
import engine.instruments.adsr;
import engine.instruments.multi_point_envelope;
import pb.core : AutomationPoint;
import pb.history : DeltaOp, SetPluginParamDelta, UndoTransaction;

@nogc nothrow unittest {
  // 1. Math utilities
  assert(clampVal(5.0f, 0.0f, 1.0f) == 1.0f);
  assert(clampVal(-2.0f, 0.0f, 1.0f) == 0.0f);
  assert(fabs(dbToLinear(0.0f) - 1.0f) < 1e-6f);
  assert(fabs(midiNoteToHz(69.0f) - 440.0f) < 1e-4f);

  // 2. BiquadFilter in @nogc mode
  BiquadFilter lpf;
  lpf.setParams(BiquadFilter.Type.LOWPASS, 1000.0f, 0.707f, 0.0f, 48000.0f);
  float y0 = lpf.process(1.0f);
  assert(y0 > 0.0f && y0 < 1.0f);
  lpf.reset();

  // 3. Adsr in @nogc mode
  Adsr env;
  env.setParams(0.01f, 0.05f, 0.5f, 0.02f);
  assert(env.isIdle());
  env.noteOn();
  float v = 0.0f;
  foreach (_; 0 .. 480) {
    v = env.process(48000.0f);
  }
  assert(v > 0.9f);
  env.noteOff();
  foreach (_; 0 .. 2000) {
    v = env.process(48000.0f);
  }
  assert(env.isIdle());

  // 4. ModulatorD in @nogc mode
  ModulatorD mod;
  mod.assigned = true;
  mod.depth = 0.5f;
  mod.rate_hz = 2.0f;
  mod.waveform = ModulatorD.Waveform.SINE;
  float mval = mod.tick(512, 48000.0, 120.0);
  assert(mval >= -0.5f && mval <= 0.5f);

  // 4b. Regression test: ModulatorD RANDOM S&H must initialize on first tick
  // and must update when phase_inc >= 1.0 (multi-cycle step).
  ModulatorD randMod;
  randMod.assigned = true;
  randMod.depth = 1.0f;
  randMod.rate_hz = 1.0f;
  randMod.waveform = ModulatorD.Waveform.RANDOM;
  float r0 = randMod.tick(512, 48000.0, 120.0);
  assert(r0 != 0.0f);
  // Step by > 1 full cycle (1.1 cycles) so phase wraps past previous phase:
  randMod.rate_hz = 100.0f;
  float r1 = randMod.tick(528, 48000.0, 120.0); // 100 * 528 / 48000 = 1.1 cycles
  assert(r1 != r0);

  // 4c. GlobalModifierD: LFO with phase offset & multi-destination bipolar/unipolar
  GlobalModifierD glfo;
  glfo.type = ModulatorSourceType.LFO;
  glfo.lfo_shape = LfoShapeD.SINE;
  glfo.rate_hz = 1.0f;
  glfo.phase_offset = 0.25f; // cosine-like start near +1.0
  assert(glfo.addDestination(1, 10, 0, 100, 0, 0.3f, true));
  assert(glfo.addDestination(2, 20, 0, 200, 1, 0.4f, false));
  float gval = glfo.tickControl(1, 48000.0, 120.0);
  assert(gval > 0.99f);
  float d0Val = glfo.computeModulatedValue(0.5f, 0); // bipolar: 0.5 + ~1.0 * 0.3 = ~0.8
  float d1Val = glfo.computeModulatedValue(0.2f, 1); // unipolar: 0.2 + ~1.0 * 0.4 = ~0.6
  assert(fabs(d0Val - 0.8f) < 0.01f);
  assert(fabs(d1Val - 0.6f) < 0.01f);

  // 4d. GlobalModifierD: StepModulator (16-step trance gate)
  GlobalModifierD gstep;
  gstep.type = ModulatorSourceType.STEP_MODULATOR;
  gstep.num_steps = 16;
  gstep.rate_hz = 1.0f; // 1 cycle per second
  foreach (i; 0 .. 16) {
    gstep.step_values[i] = (i % 2 == 0) ? 1.0f : 0.0f;
  }
  float s0 = gstep.tickControl(1, 48000.0, 120.0); // step 0 -> 1.0
  assert(fabs(s0 - 1.0f) < 1e-5f);
  float s1 = gstep.tickControl(3000, 48000.0, 120.0); // step 1 (1/16 s = 3000 samples) -> 0.0
  assert(fabs(s1 - 0.0f) < 1e-5f);

  // 4e. GlobalModifierD: RandomSmooth (continuous smoothed S&H)
  GlobalModifierD grand;
  grand.type = ModulatorSourceType.RANDOM_SMOOTH;
  grand.rate_hz = 2.0f;
  float prevRand = grand.tickControl(1, 48000.0, 120.0);
  float maxRandStep = 0.0f;
  foreach (_; 0 .. 100) {
    float cur = grand.tickControl(240, 48000.0, 120.0);
    float diff = fabs(cur - prevRand);
    if (diff > maxRandStep)
      maxRandStep = diff;
    prevRand = cur;
  }
  assert(maxRandStep > 0.0f && maxRandStep < 0.5f);

  // 4f. Mandatory Envelope Follower cross-track test (D @nogc)
  GlobalModifierD genv;
  genv.type = ModulatorSourceType.ENVELOPE_FOLLOWER;
  genv.source_track_index = 1;
  genv.attack_ms = 2.0f;
  genv.release_ms = 60.0f;
  genv.env_gain = 1.0f;
  genv.env_use_rms = true;
  assert(genv.addDestination(2, 0, 0, 0, 9, 0.6f, false)); // Track 2 filter cutoff

  float[512] kickBuf = 0.8f; // Strong kick pulse
  float[512] silentBuf = 0.0f;
  // Attack phase: 2 blocks (~21 ms at 48 kHz)
  genv.processEnvelopeBlock(kickBuf.ptr, kickBuf.ptr, 512, 48000.0);
  float envPeak = genv.processEnvelopeBlock(kickBuf.ptr, kickBuf.ptr, 512, 48000.0);
  assert(envPeak > 0.7f);
  float cutoffPeak = genv.computeModulatedValue(0.2f, 0);
  assert(cutoffPeak > 0.6f); // 0.2 + (>0.7)*0.6 > 0.62

  // Release phase: verify monotonic decay over 10 silent blocks
  float prevCutoff = cutoffPeak;
  foreach (_; 0 .. 10) {
    genv.processEnvelopeBlock(silentBuf.ptr, silentBuf.ptr, 512, 48000.0);
    float c = genv.computeModulatedValue(0.2f, 0);
    assert(c < prevCutoff);
    prevCutoff = c;
  }
  assert(prevCutoff < 0.35f && prevCutoff > 0.2f);

  // 5. Resampler rational approximation
  int a = 0, b = 0;
  d_rational_approx(44100.0 / 48000.0, 1000, &a, &b);
  assert(a == 147 && b == 160);
}

@safe unittest {
  // 6. HistoryManagerD undo/redo stack
  HistoryManagerD hist;
  hist.maxHistory = 3;
  hist.pushState([1]);
  hist.pushState([2]);
  hist.pushState([3]);
  hist.pushState([4]); // drops [1]
  assert(hist.undoCount() == 3);

  ubyte[] outState;
  assert(hist.undo([5], outState));
  assert(outState == [4]);
  assert(hist.redo([4], outState));
  assert(outState == [5]);

  // 6b. HistoryManagerD Undo Tree branching, switchToNode, and 50-event coalescing
  HistoryManagerD treeHist;
  treeHist.pushState([10], "Init->A", 100);
  // Undo from node 1 (recording state [20] at node 1) back to root node 0
  assert(treeHist.undo([20], outState));
  assert(outState == [10]);
  // Push sibling branch B from root node 0
  treeHist.pushState([10], "Init->B", 200);
  assert(treeHist.currentNodeId() == 2);
  assert(treeHist.childrenIds(0).length == 2);
  assert(treeHist.childrenIds(0)[0] == 1);
  assert(treeHist.childrenIds(0)[1] == 2);

  // Switch directly from branch B (node 2, state [30]) to sibling branch A (node 1)
  assert(treeHist.switchToNode(1, [30], outState));
  assert(treeHist.currentNodeId() == 1);
  assert(outState == [20]);

  // Switch back to branch B (node 2)
  assert(treeHist.switchToNode(2, [20], outState));
  assert(treeHist.currentNodeId() == 2);
  assert(outState == [30]);

  // Coalesce 50 rapid parameter events (10ms apart, <= 400ms) into 1 UndoTransaction
  HistoryManagerD coalHist;
  float initVal = 0.1f;
  float prevVal = initVal;
  ulong coalNodeId = 0;
  foreach (i; 1 .. 51) {
    float nextVal = initVal + (0.8f * cast(float)i / 50.0f);
    UndoTransaction tx;
    tx.label = "Sylph Cutoff";
    tx.timestamp_ms = 1000 + i * 10;
    tx.coalesce_key = "param:100:0:9";
    DeltaOp op;
    SetPluginParamDelta spd;
    spd.track_index = 100;
    spd.plugin_index = 0;
    spd.param_id = 9;
    spd.old_value = prevVal;
    spd.new_value = nextVal;
    op.set_plugin_param.set(spd);
    tx.ops = [op];
    ulong nid = coalHist.pushTransaction(tx);
    if (i == 1) {
      coalNodeId = nid;
    } else {
      assert(nid == coalNodeId);
    }
    prevVal = nextVal;
  }
  assert(coalHist.undoCount() == 1);
  assert(coalHist.nodeCount() == 2);
  UndoTransaction undoneCoal;
  assert(coalHist.undoTransaction(undoneCoal));
  assert(undoneCoal.ops.length == 1);
  assert(undoneCoal.ops[0].set_plugin_param.hasValue);
  assert(fabs(undoneCoal.ops[0].set_plugin_param.value.old_value - 0.1f) < 1e-6f);
  assert(fabs(undoneCoal.ops[0].set_plugin_param.value.new_value - 0.9f) < 1e-6f);

  // 7. ProjectStateD & automation tests
  assert(beatsToSec(4.0, 120.0) == 2.0);
  assert(secToBeats(2.0, 120.0) == 4.0);

  // Linear automation interpolation
  assert(interpolateAutomation(0.0f, 1.0f, 0.5f, 0.0f) == 0.5f);

  auto proj = new ProjectStateD();
  proj.bpm = 120.0;
  proj.playheadPosSec = 4.0;
  proj.loopStartSec = 1.0;
  proj.loopEndSec = 5.0;

  auto trk = proj.getOrCreateTrack(0);
  trk.name = "Lead";
  trk.addTimelineClip("audio.wav", 2.0, proj.bpm, 4.0);
  trk.addAutomationLane(0, 1);

  // Add automation clip with points
  auto autoClip = new ClipD();
  autoClip.type = ClipD.Type.AUTOMATION;
  autoClip.durationBeats = 4.0;
  AutomationPoint p0;
  p0.time_beats = 0.0f;
  p0.value = 0.2f;
  AutomationPoint p1;
  p1.time_beats = 4.0f;
  p1.value = 0.8f;
  autoClip.automationPoints ~= p0;
  autoClip.automationPoints ~= p1;

  auto tcAuto = new TimelineClipD();
  tcAuto.clip = autoClip;
  tcAuto.startTimeSec = 3.0;
  tcAuto.durationBeats = 4.0;
  trk.automationLanes[0].clips ~= tcAuto;

  // Test getAutomationValue
  float val = getAutomationValue(trk.automationLanes[0], 6.0, proj.bpm);
  // At start (3.0s * 120/60 = 6.0 beats), localBeats = 0.0 -> value = 0.2
  assert(fabs(val - 0.2f) < 1e-5f);

  // Test setBpm: 120 -> 60 (factor of 2.0)
  proj.setBpm(60.0);
  assert(proj.bpm == 60.0);
  assert(proj.playheadPosSec == 8.0);
  assert(proj.loopStartSec == 2.0);
  assert(proj.loopEndSec == 10.0);
  assert(trk.timelineClips[0].startTimeSec == 4.0);
  assert(trk.automationLanes[0].clips[0].startTimeSec == 6.0);

  // Test captureState / applyState serialization roundtrip
  ubyte[] snapshot = proj.captureState();
  assert(snapshot.length > 0);

  auto proj2 = new ProjectStateD();
  assert(proj2.applyState(snapshot));
  assert(proj2.bpm == 60.0);
  assert(proj2.playheadPosSec == 8.0);
  assert(0 in proj2.tracks);
  assert(proj2.tracks[0].name == "Lead");
  assert(proj2.tracks[0].timelineClips.length == 1);
  assert(proj2.tracks[0].timelineClips[0].startTimeSec == 4.0);
  assert(proj2.tracks[0].automationLanes.length == 1);
  assert(proj2.tracks[0].automationLanes[0].clips.length == 1);
  assert(proj2.tracks[0].automationLanes[0].clips[0].startTimeSec == 6.0);
}

@nogc nothrow unittest {
  // 8. MIDI SMF parser (engine/core/midi.d) coverage & edge cases
  MidiEvent evOn = MidiEvent(0.0, 0x90, 0, 60, 100);
  MidiEvent evOnZero = MidiEvent(1.0, 0x92, 2, 60, 0);
  MidiEvent evOff = MidiEvent(1.0, 0x80, 0, 60, 64);
  MidiEvent evCc = MidiEvent(0.5, 0xB0, 0, 1, 127);
  assert(isNoteOn(evOn) && !isNoteOff(evOn));
  assert(!isNoteOn(evOnZero) && isNoteOff(evOnZero));
  assert(!isNoteOn(evOff) && isNoteOff(evOff));
  assert(!isNoteOn(evCc) && !isNoteOff(evCc));

  // Null / short / invalid header / zero TPQ / truncated extra header
  assert(d_parse_midi_bytes(null, 0, null, 0) == 0);
  immutable ubyte[4] shortBuf = ['M', 'T', 'h', 'd'];
  assert(d_parse_midi_bytes(shortBuf.ptr, shortBuf.length, null, 0) == 0);
  immutable ubyte[14] badMagic = [
    'B', 'A', 'D', '!', 0, 0, 0, 6, 0, 1, 0, 1, 0x01, 0xE0
  ];
  assert(d_parse_midi_bytes(badMagic.ptr, badMagic.length, null, 0) == 0);
  immutable ubyte[14] zeroTpq = [
    'M', 'T', 'h', 'd', 0, 0, 0, 6, 0, 1, 0, 1, 0, 0
  ];
  assert(d_parse_midi_bytes(zeroTpq.ptr, zeroTpq.length, null, 0) == 0);
  immutable ubyte[14] badExtraHdr = [
    'M', 'T', 'h', 'd', 0, 0, 0, 12, 0, 1, 0, 1, 0x01, 0xE0
  ];
  assert(d_parse_midi_bytes(badExtraHdr.ptr, badExtraHdr.length, null, 0) == 0);

  // Valid 3-chunk SMF (2 MTrk + 1 unknown chunk skipped, extra 2 header bytes):
  // TPQ = 480 (0x01E0).
  // Track 1: delta 480 (VLQ 0x83, 0x60) NoteOn ch1 C4(60) v100;
  //          delta 0 running-status NoteOn ch1 E4(64) v90;
  //          delta 0 CC(0xB1) 7 127; ProgramChange(0xC1) 5;
  //          delta 0 Meta(0xFF) 0x51 len=3 (tempo); SysEx(0xF0) len=2;
  //          delta 240 (VLQ 0x81, 0x70) NoteOff ch1 C4(60) v0.
  // Unknown chunk "JUNK" len=2 skipped.
  // Track 2: delta 0 NoteOn ch0 A3(57) v110 (beat 0.0 -> must sort before Track 1!).
  static immutable ubyte[] smf = [
    // MThd (headerSize = 8 -> 2 extra bytes)
    'M', 'T', 'h', 'd', 0, 0, 0, 8, 0, 1, // format 1
    0, 3, // 3 chunks
    0x01, 0xE0, // 480 TPQ
    0x00, 0x00, // extra header padding
    // Track 1: 32 bytes
    'M', 'T', 'r', 'k', 0, 0, 0, 32, 0x83, 0x60, 0x91, 60, 100, // beat 1.0: NoteOn ch1 60 100
    0x00, 64, 90, // beat 1.0: running status NoteOn ch1 64 90
    0x00, 0xB1, 7, 127, // CC
    0x00, 0xC1, 5, // Program Change
    0x00, 0xFF, 0x51, 3, 0x07, 0xA1, 0x20, // Meta tempo
    0x00, 0xF0, 2, 0x7E, 0xF7, // SysEx
    0x81, 0x70, 0x81, 60, 0, // beat 1.5: NoteOff ch1 60 0
    // Unknown chunk
    'J', 'U', 'N', 'K', 0, 0, 0, 2, 0xAA, 0xBB,
    // Track 2: 4 bytes
    'M', 'T', 'r', 'k', 0, 0, 0, 4, 0x00, 0x90, 57, 110, // beat 0.0: NoteOn ch0 57 110
  ];

  // Count-only pass
  int total = d_parse_midi_bytes(smf.ptr, smf.length, null, 0);
  assert(total == 4);

  MidiEvent[8] evs;
  int parsed = d_parse_midi_bytes(smf.ptr, smf.length, evs.ptr, 8);
  assert(parsed == 4);
  // Sorted by beats ascending: beat 0.0 (note 57), 1.0 (60), 1.0 (64), 1.5 (60 off)
  assert(fabs(evs[0].beats - 0.0) < 1e-6 && evs[0].note == 57 && evs[0].channel == 0);
  assert(fabs(evs[1].beats - 1.0) < 1e-6 && evs[1].note == 60 && evs[1].channel == 1);
  assert(fabs(evs[2].beats - 1.0) < 1e-6 && evs[2].note == 64 && evs[2].velocity == 90);
  assert(fabs(evs[3].beats - 1.5) < 1e-6 && isNoteOff(evs[3]));

  // Truncated track doesn't crash
  int partial = d_parse_midi_bytes(smf.ptr, 26, evs.ptr, 8);
  assert(partial >= 0);
}
