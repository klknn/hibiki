#include "engine/commands/commands.hpp"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <string>

#include "absl/log/log.h"
#include "engine/audio/midi_input.hpp"
#include "engine/core/track.hpp"
#include "engine/ipc/ipc.hpp"
#include "pb/notifications.pb.h"

namespace hibiki {

int64_t currentTimestampMs() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(
             std::chrono::steady_clock::now().time_since_epoch())
      .count();
}

namespace {

Track* findTrackForDelta(ProjectState& state, uint32_t track_index,
                         uint64_t track_id) {
  auto it = state.tracks.find(static_cast<int>(track_index));
  if (it != state.tracks.end() && it->second) {
    return it->second.get();
  }
  if (track_id != 0) {
    for (auto& [idx, trk] : state.tracks) {
      if (trk && trk->track_id == track_id) {
        return trk.get();
      }
    }
  }
  return nullptr;
}

IPlugin* findPluginForDelta(Track& track, uint32_t plugin_index,
                            uint64_t plugin_id) {
  if (plugin_index < track.plugins.size() && track.plugins[plugin_index]) {
    if (plugin_id == 0 || track.GetPluginId(plugin_index) == plugin_id) {
      return track.plugins[plugin_index].get();
    }
  }
  if (plugin_id != 0) {
    for (size_t i = 0; i < track.plugins.size(); ++i) {
      if (track.plugins[i] && track.GetPluginId(i) == plugin_id) {
        return track.plugins[i].get();
      }
    }
  }
  if (plugin_index < track.plugins.size()) {
    return track.plugins[plugin_index].get();
  }
  return nullptr;
}

absl::Status applyPluginParamValue(
    ProjectState& state, const pb::history::SetPluginParamDelta& delta,
    float target_value) {
  Track* track =
      findTrackForDelta(state, delta.track_index(), delta.track_id());
  if (!track) {
    return absl::NotFoundError("Track not found for SetPluginParamDelta");
  }
  IPlugin* plugin =
      findPluginForDelta(*track, delta.plugin_index(), delta.plugin_id());
  if (!plugin) {
    return absl::NotFoundError("Plugin not found for SetPluginParamDelta");
  }
  plugin->setParameterValue(delta.param_id(), target_value);
  return absl::OkStatus();
}

bool hasTrackFieldsInPropState(const pb::history::TrackPropState& prop) {
  return prop.has_volume() || prop.has_pan() || prop.has_muted() ||
         prop.has_soloed() || prop.has_eq_low() || prop.has_eq_mid() ||
         prop.has_eq_high() || prop.has_stereo_sep() || prop.has_track_type() ||
         prop.has_output_track_index() || prop.has_group_parent_index() ||
         prop.update_aux_sends() || prop.has_name() ||
         prop.has_record_armed() || prop.has_plugin_index();
}

absl::Status applyTrackPropState(ProjectState& state, uint32_t track_index,
                                 uint64_t track_id,
                                 const pb::history::TrackPropState& prop) {
  if (prop.has_project_bpm()) {
    const double old_bpm = state.bpm.load();
    const double new_bpm = prop.project_bpm();
    if (new_bpm > 0.0 && !std::isnan(old_bpm) && old_bpm > 0.0 &&
        old_bpm != new_bpm) {
      const double scale = old_bpm / new_bpm;
      state.bpm = new_bpm;
      for (auto& [tidx, trk] : state.tracks) {
        if (!trk) continue;
        for (auto& tc : trk->timeline_clips) {
          if (tc) tc->start_time_sec *= scale;
        }
        for (auto& lane : trk->automation_lanes) {
          for (auto& tc : lane.clips) {
            if (tc) tc->start_time_sec *= scale;
          }
        }
      }
      state.playhead_pos_sec.store(state.playhead_pos_sec.load() * scale);
      state.record_start_sec.store(state.record_start_sec.load() * scale);
      state.loop_start_sec.store(state.loop_start_sec.load() * scale);
      state.loop_end_sec.store(state.loop_end_sec.load() * scale);
    } else if (new_bpm > 0.0) {
      state.bpm = new_bpm;
    }
  }

  if (!hasTrackFieldsInPropState(prop)) {
    return absl::OkStatus();
  }

  Track* track = findTrackForDelta(state, track_index, track_id);
  if (!track) {
    track = GetOrCreateTrack(state, static_cast<int>(track_index));
    if (track_id != 0) {
      track->track_id = track_id;
      state.advanceEntityIdWatermark(track_id);
    }
  }

  if (prop.has_volume()) track->volume = prop.volume();
  if (prop.has_pan()) track->pan = prop.pan();
  if (prop.has_muted()) track->muted = prop.muted();
  if (prop.has_soloed()) track->soloed = prop.soloed();
  if (prop.has_eq_low()) track->eq_low = prop.eq_low();
  if (prop.has_eq_mid()) track->eq_mid = prop.eq_mid();
  if (prop.has_eq_high()) track->eq_high = prop.eq_high();
  if (prop.has_stereo_sep()) track->stereo_sep = prop.stereo_sep();
  if (prop.has_track_type()) {
    track->track_type =
        static_cast<Track::TrackType>(static_cast<int>(prop.track_type()));
  }
  if (prop.has_output_track_index()) {
    track->output_track_index = prop.output_track_index();
  }
  if (prop.has_group_parent_index()) {
    track->group_parent_index = prop.group_parent_index();
  }
  if (prop.update_aux_sends()) {
    track->aux_sends.clear();
    for (const auto& s : prop.aux_sends()) {
      track->aux_sends.push_back(
          {s.aux_track_index(), s.level(), s.pre_fader()});
    }
  }
  if (prop.has_name()) track->name = prop.name();
  if (prop.has_record_armed()) track->record_armed = prop.record_armed();

  if (prop.has_plugin_index()) {
    const int pidx = static_cast<int>(prop.plugin_index());
    if (prop.has_plugin_bypassed()) {
      if (prop.plugin_bypassed()) {
        track->plugin_bypass[pidx] = true;
      } else {
        track->plugin_bypass.erase(pidx);
      }
    }
    if (prop.has_plugin_mix()) {
      track->plugin_mix[pidx] = prop.plugin_mix();
    }
    if (prop.has_plugin_sidechain_track_index()) {
      if (prop.plugin_sidechain_track_index() < 0) {
        track->plugin_sidechain.erase(pidx);
      } else {
        track->plugin_sidechain[pidx] = {prop.plugin_sidechain_track_index()};
      }
    }
  }

  return absl::OkStatus();
}

bool transactionUsesSnapshotFallback(const pb::history::UndoTransaction& tx) {
  for (const auto& op : tx.ops()) {
    if (op.has_full_snapshot_fallback()) return true;
  }
  return false;
}

}  // namespace

absl::Status applyDeltaOpUndo(ProjectState& state,
                              const pb::history::DeltaOp& op) {
  switch (op.op_case()) {
    case pb::history::DeltaOp::kSetPluginParam:
      return applyPluginParamValue(state, op.set_plugin_param(),
                                   op.set_plugin_param().old_value());
    case pb::history::DeltaOp::kSetTrackProp: {
      const auto& d = op.set_track_prop();
      if (!d.track_existed_before() &&
          hasTrackFieldsInPropState(d.new_state())) {
        state.tracks.erase(static_cast<int>(d.track_index()));
        if (d.old_state().has_project_bpm()) {
          return applyTrackPropState(state, d.track_index(), d.track_id(),
                                     d.old_state());
        }
        return absl::OkStatus();
      }
      return applyTrackPropState(state, d.track_index(), d.track_id(),
                                 d.old_state());
    }
    case pb::history::DeltaOp::kFullSnapshotFallback: {
      const auto& raw = op.full_snapshot_fallback();
      std::vector<uint8_t> bytes(raw.begin(), raw.end());
      return ApplyProjectState(state, bytes);
    }
    default:
      return absl::UnimplementedError("DeltaOp undo variant not yet wired");
  }
}

absl::Status applyDeltaOpRedo(ProjectState& state,
                              const pb::history::DeltaOp& op) {
  switch (op.op_case()) {
    case pb::history::DeltaOp::kSetPluginParam:
      return applyPluginParamValue(state, op.set_plugin_param(),
                                   op.set_plugin_param().new_value());
    case pb::history::DeltaOp::kSetTrackProp: {
      const auto& d = op.set_track_prop();
      return applyTrackPropState(state, d.track_index(), d.track_id(),
                                 d.new_state());
    }
    case pb::history::DeltaOp::kFullSnapshotFallback: {
      const auto& raw = op.full_snapshot_fallback();
      std::vector<uint8_t> bytes(raw.begin(), raw.end());
      return ApplyProjectState(state, bytes);
    }
    default:
      return absl::UnimplementedError("DeltaOp redo variant not yet wired");
  }
}

absl::Status applyTransactionUndo(ProjectState& state,
                                  const pb::history::UndoTransaction& tx) {
  for (int i = tx.ops_size() - 1; i >= 0; --i) {
    auto st = applyDeltaOpUndo(state, tx.ops(i));
    if (!st.ok()) return st;
  }
  return absl::OkStatus();
}

absl::Status applyTransactionRedo(ProjectState& state,
                                  const pb::history::UndoTransaction& tx) {
  for (int i = 0; i < tx.ops_size(); ++i) {
    auto st = applyDeltaOpRedo(state, tx.ops(i));
    if (!st.ok()) return st;
  }
  return absl::OkStatus();
}

bool undoProjectTransaction(ProjectState& state, HistoryManager& history) {
  if (!history.canUndo()) return false;
  const auto* cur_node = history.getNode(history.currentNodeId());
  if (!cur_node) return false;
  if (transactionUsesSnapshotFallback(*cur_node)) {
    std::vector<uint8_t> current = CaptureProjectState(state);
    std::vector<uint8_t> prev;
    if (!history.undo(current, prev)) return false;
    return ApplyProjectState(state, prev).ok();
  }
  const auto* undone = history.undoTransaction();
  if (!undone) return false;
  return applyTransactionUndo(state, *undone).ok();
}

bool redoProjectTransaction(ProjectState& state, HistoryManager& history,
                            int branch_index) {
  if (!history.canRedo(branch_index)) return false;
  const auto* cur_node = history.getNode(history.currentNodeId());
  if (!cur_node || cur_node->children_ids_size() == 0) return false;
  const int idx =
      (branch_index < 0) ? (cur_node->children_ids_size() - 1) : branch_index;
  if (idx < 0 || idx >= cur_node->children_ids_size()) return false;
  const auto* child_node = history.getNode(cur_node->children_ids(idx));
  if (!child_node) return false;

  if (transactionUsesSnapshotFallback(*child_node)) {
    std::vector<uint8_t> current = CaptureProjectState(state);
    std::vector<uint8_t> next;
    if (!history.redo(current, next, branch_index)) return false;
    return ApplyProjectState(state, next).ok();
  }
  const auto* redone = history.redoTransaction(branch_index);
  if (!redone) return false;
  return applyTransactionRedo(state, *redone).ok();
}

bool switchToProjectHistoryNode(ProjectState& state, HistoryManager& history,
                                uint64_t target_node_id) {
  std::vector<pb::history::UndoTransaction> undo_path;
  std::vector<pb::history::UndoTransaction> redo_path;
  if (!history.switchToNode(target_node_id, undo_path, redo_path)) {
    return false;
  }
  for (const auto& tx : undo_path) {
    if (!applyTransactionUndo(state, tx).ok()) return false;
  }
  for (const auto& tx : redo_path) {
    if (!applyTransactionRedo(state, tx).ok()) return false;
  }
  return true;
}

void handleListAudioInputs() {
  auto devices = SoundDevice::listInputDevices();
  pb::notifications::Notification notif;
  auto* list = notif.mutable_audio_input_list();
  for (const auto& dev : devices) {
    auto* d = list->add_devices();
    d->set_id(dev.id);
    d->set_name(dev.name);
    d->set_channel_count(dev.channel_count);
  }
  std::string data;
  notif.SerializeToString(&data);
  sendNotification(reinterpret_cast<const uint8_t*>(data.data()), data.size());
}

void handleListMidiInputs() {
  auto devices = MidiInput::listDevices();
  pb::notifications::Notification notif;
  auto* list = notif.mutable_midi_input_list();
  for (const auto& dev : devices) {
    auto* d = list->add_devices();
    d->set_id(dev.id);
    d->set_name(dev.name);
    d->set_port_count(dev.port_count);
  }
  std::string data;
  notif.SerializeToString(&data);
  sendNotification(reinterpret_cast<const uint8_t*>(data.data()), data.size());
}

void emitFullStateSync(const ProjectState& state) {
  pb::notifications::StateSync sync;
  sync.set_revision(state.state_revision.load());
  sync.set_is_full_snapshot(true);
  *sync.mutable_full_snapshot() = BuildProjectSnapshot(state);
  sendStateSync(sync);
}

void commitFullStateSync(ProjectState& state) {
  state.bumpRevision();
  emitFullStateSync(state);
}

void commitStateDiff(ProjectState& state, pb::notifications::StateDiff&& diff) {
  uint64_t rev = state.bumpRevision();
  pb::notifications::StateSync sync;
  sync.set_revision(rev);
  sync.set_is_full_snapshot(false);
  *sync.mutable_diff() = std::move(diff);
  sendStateSync(sync);
}

void commitProjectMetaDiff(ProjectState& state,
                           const pb::notifications::ProjectMetaDiff& meta) {
  pb::notifications::StateDiff diff;
  *diff.mutable_project_meta() = meta;
  commitStateDiff(state, std::move(diff));
}

void commitTrackDiff(ProjectState& state, int track_index, bool removed) {
  pb::notifications::StateDiff diff;
  auto* td = diff.add_track_diffs();
  td->set_track_index(static_cast<uint32_t>(track_index));
  td->set_removed(removed);
  auto it = state.tracks.find(track_index);
  if (it != state.tracks.end() && it->second) {
    td->set_track_id(it->second->track_id);
    if (!removed) {
      *td->mutable_track() = BuildTrackProto(track_index, *it->second);
    }
  }
  commitStateDiff(state, std::move(diff));
}

void commitClipDiff(ProjectState& state, int track_index, int clip_index,
                    uint64_t removed_clip_id) {
  pb::notifications::StateDiff diff;
  auto* cd = diff.add_clip_diffs();
  cd->set_track_index(static_cast<uint32_t>(track_index));
  cd->set_clip_index(static_cast<uint32_t>(clip_index));
  auto it = state.tracks.find(track_index);
  if (it != state.tracks.end() && it->second) {
    cd->set_track_id(it->second->track_id);
    if (removed_clip_id != 0) {
      cd->set_clip_id(removed_clip_id);
      cd->set_removed(true);
    } else if (clip_index >= 0 &&
               clip_index <
                   static_cast<int>(it->second->timeline_clips.size()) &&
               it->second->timeline_clips[clip_index]) {
      const auto& tc = *it->second->timeline_clips[clip_index];
      cd->set_clip_id(tc.clip_id);
      cd->set_removed(false);
      *cd->mutable_clip() = BuildTimelineClipProto(clip_index, tc);
    }
  } else if (removed_clip_id != 0) {
    cd->set_clip_id(removed_clip_id);
    cd->set_removed(true);
  }
  commitStateDiff(state, std::move(diff));
}

void commitChannelDiff(ProjectState& state, int channel_index,
                       bool include_generator_track) {
  pb::notifications::StateDiff diff;
  for (const auto& ch : state.sequencer_channels) {
    if (ch.channel_index == channel_index) {
      auto* cd = diff.add_channel_diffs();
      cd->set_channel_id(ch.channel_id);
      cd->set_channel_index(static_cast<uint32_t>(ch.channel_index));
      cd->set_removed(false);
      *cd->mutable_channel() = BuildSequencerChannelProto(ch);
      break;
    }
  }
  if (include_generator_track) {
    const int gen_tidx = 100 + channel_index;
    auto it = state.tracks.find(gen_tidx);
    if (it != state.tracks.end() && it->second) {
      auto* td = diff.add_track_diffs();
      td->set_track_id(it->second->track_id);
      td->set_track_index(static_cast<uint32_t>(gen_tidx));
      td->set_removed(false);
      *td->mutable_track() = BuildTrackProto(gen_tidx, *it->second);
    }
  }
  commitStateDiff(state, std::move(diff));
}

void commitPatternDiff(ProjectState& state, int pattern_index) {
  pb::notifications::StateDiff diff;
  for (const auto& pat : state.sequencer_patterns) {
    if (pat.pattern_index == pattern_index) {
      auto* pd = diff.add_pattern_diffs();
      pd->set_pattern_id(pat.pattern_id);
      pd->set_pattern_index(static_cast<uint32_t>(pat.pattern_index));
      pd->set_removed(false);
      *pd->mutable_pattern() = BuildSequencerPatternProto(state, pat);
      break;
    }
  }
  commitStateDiff(state, std::move(diff));
}

void commitPluginParamDiff(ProjectState& state, int track_index,
                           int plugin_index, uint32_t param_id, float value) {
  pb::notifications::StateDiff diff;
  auto* ppd = diff.add_plugin_param_diffs();
  ppd->set_track_index(static_cast<uint32_t>(track_index));
  ppd->set_plugin_index(static_cast<uint32_t>(plugin_index));
  ppd->set_param_id(param_id);
  ppd->set_value(value);
  auto it = state.tracks.find(track_index);
  if (it != state.tracks.end() && it->second) {
    ppd->set_track_id(it->second->track_id);
    ppd->set_plugin_id(
        it->second->GetPluginId(static_cast<size_t>(plugin_index)));
  }
  commitStateDiff(state, std::move(diff));
}

}  // namespace hibiki
