module engine.commands.dispatcher;

import dproto.proto : decodeProto;
import engine.core.history : HistoryManagerD;
import engine.core.project : ClipD, ProjectStateD, TimelineClipD, TrackD;
import pb.commands : AutomationCmd, MidiCmd, PluginCmd, ProjectCmd, Request,
  TrackCmd, TransportCmd;
import pb.history : DeltaOp, SetTrackPropDelta, UndoTransaction;

import engine.bridge : hibiki;

/// Safe D command handler for TransportCmd on ProjectStateD.
void handleTransportCmdD(const ref TransportCmd cmd, ProjectStateD state,
    void delegate(string, bool) @safe ackSender = null) @safe {
  switch (cmd.action) {
  case TransportCmd.Action.ACTION_PLAY:
    state.isTimelinePlaying = true;
    state.bumpRevision();
    if (ackSender)
      ackSender("PLAY", true);
    break;
  case TransportCmd.Action.ACTION_STOP:
    state.isTimelinePlaying = false;
    state.isRecording = false;
    foreach (track; state.tracks) {
      track.stop();
    }
    state.bumpRevision();
    if (ackSender)
      ackSender("STOP", true);
    break;
  case TransportCmd.Action.ACTION_RECORD:
    state.recordStartSec = state.playheadPosSec;
    state.isRecording = true;
    state.isTimelinePlaying = true;
    state.bumpRevision();
    if (ackSender)
      ackSender("RECORD", true);
    break;
  case TransportCmd.Action.ACTION_SEEK:
    state.playheadPosSec = cmd.seek_pos;
    if (ackSender)
      ackSender("SEEK", true);
    break;
  case TransportCmd.Action.ACTION_SET_LOOP:
    state.loopEnabled = cmd.loop_enabled;
    state.loopStartSec = cmd.loop_start;
    state.loopEndSec = cmd.loop_end;
    state.bumpRevision();
    if (ackSender)
      ackSender("SET_LOOP", true);
    break;
  default:
    break;
  }
}

/// Safe D command handler for ProjectCmd on ProjectStateD.
void handleProjectCmdD(const ref ProjectCmd cmd, ProjectStateD state,
    ref HistoryManagerD history, void delegate(string, bool) @safe ackSender = null) @safe {
  switch (cmd.action) {
  case ProjectCmd.Action.ACTION_QUIT:
    state.quit = true;
    break;
  case ProjectCmd.Action.ACTION_SET_BPM:
    float oldBpm = cast(float)state.bpm;
    state.setBpm(cmd.bpm);
    UndoTransaction tx;
    tx.label = "Set BPM";
    tx.coalesce_key = "project:bpm";
    SetTrackPropDelta d;
    d.old_value = oldBpm;
    d.new_value = cmd.bpm;
    d.old_state.project_bpm.set(oldBpm);
    d.new_state.project_bpm.set(cmd.bpm);
    DeltaOp op;
    op.set_track_prop.set(d);
    tx.ops = [op];
    history.pushTransaction(tx);
    state.bumpRevision();
    if (ackSender)
      ackSender("SET_BPM", true);
    break;
  case ProjectCmd.Action.ACTION_UNDO:
    UndoTransaction undone;
    if (history.undoTransaction(undone) && undone.ops.length > 0) {
      foreach_reverse (ref const(DeltaOp) op; undone.ops) {
        if (op.set_track_prop.hasValue && op.set_track_prop.value.old_state
            .project_bpm.hasValue) {
          state.setBpm(op.set_track_prop.value.old_state.project_bpm.value);
        }
      }
      state.bumpRevision();
      if (ackSender)
        ackSender("UNDO", true);
    } else {
      if (ackSender)
        ackSender("UNDO", false);
    }
    break;
  case ProjectCmd.Action.ACTION_REDO:
    int branchIdx = cmd.branch_index.hasValue ?
      cmd.branch_index.value : -1;
    UndoTransaction redone;
    if (history.redoTransaction(redone, branchIdx) && redone.ops.length > 0) {
      foreach (ref const(DeltaOp) op; redone.ops) {
        if (op.set_track_prop.hasValue && op.set_track_prop.value.new_state
            .project_bpm.hasValue) {
          state.setBpm(op.set_track_prop.value.new_state.project_bpm.value);
        }
      }
      state.bumpRevision();
      if (ackSender)
        ackSender("REDO", true);
    } else {
      if (ackSender)
        ackSender("REDO", false);
    }
    break;
  default:
    break;
  }
}

/// Safe D command handler for TrackCmd on ProjectStateD.
void handleTrackCmdD(const ref TrackCmd cmd, ProjectStateD state,
    ref HistoryManagerD history, void delegate(string, bool) @safe ackSender = null) @safe {
  int tidx = cmd.target.track_index;
  auto t = state.getOrCreateTrack(tidx);
  switch (cmd.action) {
  case TrackCmd.Action.ACTION_SET_VOLUME:
    t.volume = cmd.value;
    state.bumpRevision();
    if (ackSender)
      ackSender("SET_VOLUME", true);
    break;
  case TrackCmd.Action.ACTION_SET_PAN:
    t.pan = cmd.value;
    state.bumpRevision();
    if (ackSender)
      ackSender("SET_PAN", true);
    break;
  case TrackCmd.Action.ACTION_SET_MUTE:
    t.muted = cmd.flag || (cmd.value > 0.5f);
    state.bumpRevision();
    if (ackSender)
      ackSender("SET_MUTE", true);
    break;
  case TrackCmd.Action.ACTION_SET_SOLO:
    t.soloed = cmd.flag || (cmd.value > 0.5f);
    state.bumpRevision();
    if (ackSender)
      ackSender("SET_SOLO", true);
    break;
  case TrackCmd.Action.ACTION_ARM_RECORD:
    t.recordArmed = cmd.flag;
    state.bumpRevision();
    if (ackSender)
      ackSender("ARM_RECORD", true);
    break;
  case TrackCmd.Action.ACTION_SET_TRACK_TYPE:
    int typeVal = cmd.record_mode != 0 ?
      cmd.record_mode : cast(int)cmd.value;
    t.trackType = cast(TrackD.TrackType)typeVal;
    state.bumpRevision();
    if (ackSender)
      ackSender("SET_TRACK_TYPE", true);
    break;
  default:
    break;
  }
}

/// Safe D command handler for AutomationCmd on ProjectStateD.
void handleAutomationCmdD(const ref AutomationCmd cmd, ProjectStateD state,
    ref HistoryManagerD history, void delegate(string, bool) @safe ackSender = null) @safe {
  int tidx = cmd.target.track_index;
  auto track = state.getOrCreateTrack(tidx);
  switch (cmd.action) {
  case AutomationCmd.Action.ACTION_ADD_LANE:
    int pidx = cmd.target.plugin_index.hasValue ?
      cast(int)cmd.target.plugin_index.value : 0;
    track.addAutomationLane(pidx, cmd.param_id);
    state.bumpRevision();
    if (ackSender)
      ackSender("ADD_LANE", true);
    break;
  case AutomationCmd.Action.ACTION_REMOVE_LANE:
    size_t lidx = cmd.target.lane_index.hasValue ?
      cast(size_t)cmd.target.lane_index.value : 0;
    track.removeAutomationLane(lidx);
    state.bumpRevision();
    if (ackSender)
      ackSender("REMOVE_LANE", true);
    break;
  case AutomationCmd.Action.ACTION_ADD_CLIP:
    size_t lidx = cmd.target.lane_index.hasValue ?
      cast(size_t)cmd.target.lane_index.value : 0;
    if (lidx < track.automationLanes.length) {
      auto tc = new TimelineClipD();
      tc.startTimeSec = cmd.start_time_sec;
      tc.durationBeats = cmd.duration_beats;
      tc.clip = new ClipD();
      tc.clip.type = ClipD.Type.AUTOMATION;
      tc.clip.durationBeats = cmd.duration_beats;
      track.automationLanes[lidx].clips ~= tc;
      state.bumpRevision();
    }
    if (ackSender)
      ackSender("ADD_CLIP", true);
    break;
  default:
    break;
  }
}

/// Main D request dispatcher operating on ProjectStateD.
bool dispatchRequestD(ref const(Request) req, ProjectStateD state,
    ref HistoryManagerD history, void delegate(string, bool) @safe ackSender = null) @safe {
  if (req.transport.hasValue) {
    handleTransportCmdD(req.transport.value, state, ackSender);
    return true;
  } else if (req.project.hasValue) {
    handleProjectCmdD(req.project.value, state, history, ackSender);
    return true;
  } else if (req.track.hasValue) {
    handleTrackCmdD(req.track.value, state, history, ackSender);
    return true;
  } else if (req.automation.hasValue) {
    handleAutomationCmdD(req.automation.value, state, history, ackSender);
    return true;
  }
  return false;
}

/// Dispatches an IPC request, delegating state-mutating commands to the C++
/// SSOT dispatcher so every committed mutation bumps `state_revision` and emits
/// a `StateSync` diff notification. Only non-document fast-paths (`SEEK`,
/// `PANIC`, `QUIT`) are handled directly in D.
bool dispatchCommandWithFallback(const(ubyte)[] buffer,
    hibiki.ProjectState* cppState, hibiki.HistoryManager* cppHistory) {
  Request req;
  if (!decodeProto(buffer, req)) {
    return false;
  }

  if (req.transport.hasValue) {
    const t = req.transport.value;
    switch (t.action) {
    case TransportCmd.Action.ACTION_SEEK:
      hibiki.setPlayheadPos(cppState, t.seek_pos);
      hibiki.sendAck("SEEK", true);
      return true;
    case TransportCmd.Action.ACTION_PANIC:
      hibiki.triggerPanic(cppState);
      hibiki.sendAck("PANIC", true);
      return true;
    default:
      break;
    }
  } else if (req.project.hasValue) {
    const p = req.project.value;
    if (p.action == ProjectCmd.Action.ACTION_QUIT) {
      hibiki.setStateQuit(cppState, true);
      return true;
    }
  }

  // Delegate all state-mutating commands and RequestFullSync to C++ SSOT handler
  return hibiki.dispatchIpcCommand(buffer.ptr, buffer.length, *cppState, *cppHistory);
}
