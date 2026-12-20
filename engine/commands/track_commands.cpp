#include <algorithm>
#include <cmath>
#include <filesystem>
#include <mutex>
#include <string>
#include <unordered_set>
#include <vector>

#include "absl/log/check.h"
#include "absl/log/log.h"
#include "engine/commands/commands.hpp"
#include "engine/core/audio_analysis.hpp"
#include "engine/core/audio_file.hpp"
#include "engine/core/clip.hpp"
#include "engine/core/freeze.hpp"
#include "engine/core/midi.hpp"
#include "engine/core/project.hpp"
#include "engine/core/track.hpp"
#include "engine/ipc/ipc.hpp"
#include "pb/commands.pb.h"

namespace hibiki {

namespace {

bool WouldCreateRoutingCycle(const ProjectState& state, int src_idx,
                             int target_idx) {
  if (target_idx < 0) return false;
  if (target_idx == src_idx) return true;
  std::vector<int> stack{target_idx};
  std::unordered_set<int> visited;
  while (!stack.empty()) {
    int cur = stack.back();
    stack.pop_back();
    if (cur == src_idx) return true;
    if (!visited.insert(cur).second) continue;
    auto it = state.tracks.find(cur);
    if (it == state.tracks.end() || !it->second) continue;
    const Track* tr = it->second.get();
    int out_idx = tr->output_track_index >= 0 ? tr->output_track_index
                                              : tr->group_parent_index;
    if (out_idx >= 0) stack.push_back(out_idx);
    for (const auto& send : tr->aux_sends) {
      if (send.aux_track_index >= 0 && send.level > 0.0f) {
        stack.push_back(send.aux_track_index);
      }
    }
    for (const auto& [d_idx, d_tr] : state.tracks) {
      if (!d_tr) continue;
      for (const auto& [pidx, sc] : d_tr->plugin_sidechain) {
        if (sc.source_track_index == cur) {
          stack.push_back(d_idx);
        }
      }
    }
  }
  return false;
}

pb::history::ClipTransformState captureTimelineClipTransformState(
    int track_index, uint64_t track_id, int clip_index,
    const TimelineClip& tc) {
  pb::history::ClipTransformState s;
  s.set_track_index(static_cast<uint32_t>(track_index));
  s.set_track_id(track_id);
  s.set_lane_index(-1);
  s.set_session_slot(-1);
  s.set_clip_index(static_cast<uint32_t>(clip_index));
  s.set_start_time_sec(static_cast<float>(tc.start_time_sec));
  s.set_duration_beats(static_cast<float>(tc.duration_beats));
  s.set_duration_sec(static_cast<float>(tc.duration_sec));
  s.set_trim_start_beats(static_cast<float>(tc.trim_start_beats));
  s.set_fade_in_sec(static_cast<float>(tc.fade_in_sec));
  s.set_fade_out_sec(static_cast<float>(tc.fade_out_sec));
  s.set_gain(1.0f);
  s.set_is_loop(tc.clip ? tc.clip->is_loop : false);
  s.set_loop_interval_beats(static_cast<float>(tc.loop_interval_beats));
  s.set_muted(tc.muted);
  s.set_name(tc.clip ? tc.clip->name : "");
  return s;
}

pb::history::ClipTransformState captureSessionClipTransformState(
    int track_index, uint64_t track_id, int slot_index, const Clip& clip) {
  pb::history::ClipTransformState s;
  s.set_track_index(static_cast<uint32_t>(track_index));
  s.set_track_id(track_id);
  s.set_lane_index(-1);
  s.set_session_slot(slot_index);
  s.set_clip_index(0);
  s.set_duration_beats(static_cast<float>(clip.duration_beats));
  s.set_duration_sec(static_cast<float>(clip.duration_sec));
  s.set_is_loop(clip.is_loop);
  s.set_name(clip.name);
  return s;
}

}  // namespace

void handleTrackCmd(const pb::commands::TrackCmd& cmd, ProjectState& state,
                    HistoryManager& history) {
  int tidx = cmd.target().track_index();
  switch (cmd.action()) {
    case pb::commands::TrackCmd::ACTION_PLAY_SLOT: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (cmd.target().has_session_slot()) {
        int sidx = cmd.target().session_slot();
        GetOrCreateTrack(state, tidx)->PlayClip(sidx);
      } else {
        int sidx = cmd.value();
        for (auto& pair : state.tracks) pair.second->PlayClip(sidx);
      }
      sendAck("PLAY_CLIP", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_STOP: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      GetOrCreateTrack(state, tidx)->Stop();
      sendAck("STOP_TRACK", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_LOAD_CLIP: {
      int sidx = cmd.target().session_slot();
      std::string mpath = cmd.clip_data().path();
      bool is_loop = cmd.clip_data().is_loop();
      double sr = state.sample_rate.load();
      auto loaded = hibiki::LoadClip(mpath, is_loop, sr);
      if (!loaded.ok()) {
        sendLog("Failed to load clip: " + mpath);
        break;
      }
      auto clip = std::make_unique<Clip>(std::move(*loaded));
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      const bool track_existed =
          state.tracks.count(tidx) > 0 && state.tracks[tidx] != nullptr;
      auto track = GetOrCreateTrack(state, tidx);

      pb::history::UndoTransaction tx;
      tx.set_label("Load Session Clip");
      tx.set_timestamp_ms(currentTimestampMs());
      if (!track_existed) {
        auto* top = tx.add_ops()->mutable_track_entity();
        top->set_track_index(static_cast<uint32_t>(tidx));
        top->set_track_id(track->track_id);
        top->set_existed_before(false);
        top->set_exists_after(true);
        top->set_lane_index(-1);
      }
      if (clip->type == Clip::Type::AUDIO) {
        for (size_t i = 0; i < track->plugins.size(); ++i) {
          if (track->plugins[i] && track->plugins[i]->isInstrument()) {
            auto* pop = tx.add_ops()->mutable_plugin_entity();
            pop->set_op_type(pb::history::PluginEntityDelta::OP_REMOVE);
            pop->set_track_index(static_cast<uint32_t>(tidx));
            pop->set_track_id(track->track_id);
            pop->set_plugin_index(static_cast<uint32_t>(i));
            pop->set_plugin_id(track->GetPluginId(i));
            *pop->mutable_old_plugin() = BuildPluginProto(*track, i);
            pop->set_old_bypassed(
                track->plugin_bypass.count(static_cast<int>(i)) > 0 &&
                track->plugin_bypass[static_cast<int>(i)]);
            pop->set_old_mix(track->GetPluginMix(static_cast<int>(i)));
          }
        }
      }
      const bool had_old_clip =
          track->clips.count(sidx) > 0 && track->clips[sidx] != nullptr;
      pb::core::Clip old_clip_proto;
      if (had_old_clip) {
        old_clip_proto = BuildSessionClipProto(*track->clips[sidx]);
      }

      if (track->InsertLoadedClip(sidx, std::move(clip), mpath)) {
        auto* cop = tx.add_ops()->mutable_clip_entity();
        cop->set_track_index(static_cast<uint32_t>(tidx));
        cop->set_track_id(track->track_id);
        cop->set_session_slot(sidx);
        cop->set_lane_index(-1);
        if (had_old_clip) {
          *cop->mutable_old_session_clip() = std::move(old_clip_proto);
        }
        *cop->mutable_new_session_clip() =
            BuildSessionClipProto(*track->clips[sidx]);
        history.pushTransaction(std::move(tx));

        sendAck("LOAD_CLIP", true);
        std::string name = mpath;
        size_t last_slash = mpath.find_last_of("/\\");
        if (last_slash != std::string::npos)
          name = mpath.substr(last_slash + 1);
        sendClipInfo(tidx, sidx, name, mpath);
        commitTrackDiff(state, tidx);
      } else {
        sendLog("Failed to load clip: " + mpath);
      }
      break;
    }
    case pb::commands::TrackCmd::ACTION_DELETE_CLIP: {
      int sidx = cmd.target().session_slot();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      auto it = state.tracks.find(tidx);
      if (it != state.tracks.end() && it->second &&
          it->second->clips.count(sidx) && it->second->clips[sidx]) {
        pb::core::Clip old_clip_proto =
            BuildSessionClipProto(*it->second->clips[sidx]);
        it->second->DeleteClip(sidx);

        pb::history::UndoTransaction tx;
        tx.set_label("Delete Session Clip");
        tx.set_timestamp_ms(currentTimestampMs());
        auto* cop = tx.add_ops()->mutable_clip_entity();
        cop->set_track_index(static_cast<uint32_t>(tidx));
        cop->set_track_id(it->second->track_id);
        cop->set_session_slot(sidx);
        cop->set_lane_index(-1);
        *cop->mutable_old_session_clip() = std::move(old_clip_proto);
        history.pushTransaction(std::move(tx));

        sendAck("DELETE_CLIP", true);
        sendClipInfo(tidx, sidx, "", "");
        commitTrackDiff(state, tidx);
      } else {
        sendAck("DELETE_CLIP", false);
      }
      break;
    }
    case pb::commands::TrackCmd::ACTION_SET_CLIP_LOOP: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      auto* track = GetOrCreateTrack(state, tidx);
      if (cmd.target().has_timeline_clip()) {
        // Timeline clip loop
        int tcidx = cmd.target().timeline_clip();
        if (tcidx >= 0 && tcidx < (int)track->timeline_clips.size()) {
          auto& tc = track->timeline_clips[tcidx];
          if (tc && tc->clip) {
            if (tc->clip_id == 0) tc->clip_id = state.allocEntityId();
            auto old_s = captureTimelineClipTransformState(
                tidx, track->track_id, tcidx, *tc);
            tc->clip->is_loop = cmd.flag();
            // Store loop interval from cmd.value() (in beats)
            if (cmd.flag() && cmd.value() > 0) {
              tc->loop_interval_beats = cmd.value();
            } else if (!cmd.flag()) {
              tc->loop_interval_beats = 0.0;
            }
            auto new_s = captureTimelineClipTransformState(
                tidx, track->track_id, tcidx, *tc);

            pb::history::UndoTransaction tx;
            tx.set_label("Set Clip Loop");
            tx.set_timestamp_ms(currentTimestampMs());
            auto* op = tx.add_ops()->mutable_clip_transform();
            op->set_clip_id(tc->clip_id);
            *op->mutable_old_state() = std::move(old_s);
            *op->mutable_new_state() = std::move(new_s);
            history.pushTransaction(std::move(tx));

            // Notify GUI of the change
            std::string clipname = tc->clip->path;
            if (clipname.empty())
              clipname = tc->clip->name.empty() ? "Clip" : tc->clip->name;
            clipname = pathBasename(clipname);
            CHECK_GT(state.bpm, 0);
            float duration_for_gui =
                (tc->duration_beats > 0)
                    ? (float)beatsToSec(tc->duration_beats, state.bpm)
                    : (float)tc->duration_sec;
            float li_sec =
                (tc->loop_interval_beats > 0)
                    ? (float)beatsToSec(tc->loop_interval_beats, state.bpm)
                    : 0.0f;
            sendTimelineClipInfo(
                tidx, tcidx, clipname, tc->clip->path,
                (float)tc->start_time_sec, duration_for_gui,
                tc->clip->waveform_summary, tc->clip->is_loop, tc->alias_source,
                li_sec, (float)tc->fade_in_sec, (float)tc->fade_out_sec,
                tc->muted, tc->pattern_index,
                tc->clip->type == Clip::Type::MIDI);
            commitClipDiff(state, tidx, tcidx);
          }
        }
      } else {
        // Session clip loop
        int sidx = cmd.target().session_slot();
        if (track->clips.count(sidx) && track->clips[sidx]) {
          auto old_s = captureSessionClipTransformState(
              tidx, track->track_id, sidx, *track->clips[sidx]);
          track->SetClipLoop(sidx, cmd.flag());
          auto new_s = captureSessionClipTransformState(
              tidx, track->track_id, sidx, *track->clips[sidx]);

          pb::history::UndoTransaction tx;
          tx.set_label("Set Session Clip Loop");
          tx.set_timestamp_ms(currentTimestampMs());
          auto* op = tx.add_ops()->mutable_clip_transform();
          *op->mutable_old_state() = std::move(old_s);
          *op->mutable_new_state() = std::move(new_s);
          history.pushTransaction(std::move(tx));

          commitTrackDiff(state, tidx);
        }
      }
      sendAck("SET_CLIP_LOOP", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_ADD_TIMELINE_CLIP: {
      std::string path = cmd.clip_data().path();
      double start = cmd.value();
      double dur_beats = cmd.clip_data().duration_beats();
      double sr = state.sample_rate.load();
      int pattern_idx = -1;
      auto clip = Track::PrepareTimelineClip(path, dur_beats, sr, pattern_idx);
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (clip) {
        const bool track_existed =
            state.tracks.count(tidx) > 0 && state.tracks[tidx] != nullptr;
        auto* track = GetOrCreateTrack(state, tidx);
        track->InsertPreparedTimelineClip(std::move(clip), path, start,
                                          state.bpm.load(), pattern_idx);
        if (!track->timeline_clips.empty()) {
          int new_cidx = static_cast<int>(track->timeline_clips.size()) - 1;
          auto& added = track->timeline_clips[new_cidx];
          added->clip_id = state.allocEntityId();
          if (pattern_idx >= 0) {
            for (const auto& pat : state.sequencer_patterns) {
              if (pat.pattern_index == pattern_idx) {
                added->pattern_id = pat.pattern_id;
                break;
              }
            }
          }

          pb::history::UndoTransaction tx;
          tx.set_label("Add Timeline Clip");
          tx.set_timestamp_ms(currentTimestampMs());
          if (!track_existed) {
            auto* top = tx.add_ops()->mutable_track_entity();
            top->set_track_index(static_cast<uint32_t>(tidx));
            top->set_track_id(track->track_id);
            top->set_existed_before(false);
            top->set_exists_after(true);
            top->set_lane_index(-1);
          }
          auto* cop = tx.add_ops()->mutable_clip_entity();
          cop->set_track_index(static_cast<uint32_t>(tidx));
          cop->set_track_id(track->track_id);
          cop->set_session_slot(-1);
          cop->set_lane_index(-1);
          cop->set_clip_index(static_cast<uint32_t>(new_cidx));
          cop->set_clip_id(added->clip_id);
          *cop->mutable_new_timeline_clip() =
              BuildTimelineClipProto(new_cidx, *added);
          history.pushTransaction(std::move(tx));

          commitClipDiff(state, tidx, new_cidx);
        }
      }
      sendAck("ADD_TIMELINE_CLIP", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_REMOVE_TIMELINE_CLIP: {
      int cidx = cmd.target().timeline_clip();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      auto it = state.tracks.find(tidx);
      if (it != state.tracks.end() && it->second && cidx >= 0 &&
          cidx < static_cast<int>(it->second->timeline_clips.size()) &&
          it->second->timeline_clips[cidx]) {
        auto& tc = it->second->timeline_clips[cidx];
        if (tc->clip_id == 0) tc->clip_id = state.allocEntityId();
        uint64_t removed_id = tc->clip_id;
        pb::core::TimelineClip old_tc_proto = BuildTimelineClipProto(cidx, *tc);
        it->second->RemoveTimelineClip(cidx);

        pb::history::UndoTransaction tx;
        tx.set_label("Remove Timeline Clip");
        tx.set_timestamp_ms(currentTimestampMs());
        auto* cop = tx.add_ops()->mutable_clip_entity();
        cop->set_track_index(static_cast<uint32_t>(tidx));
        cop->set_track_id(it->second->track_id);
        cop->set_session_slot(-1);
        cop->set_lane_index(-1);
        cop->set_clip_index(static_cast<uint32_t>(cidx));
        cop->set_clip_id(removed_id);
        *cop->mutable_old_timeline_clip() = std::move(old_tc_proto);
        history.pushTransaction(std::move(tx));

        commitClipDiff(state, tidx, cidx, removed_id);
      }
      sendAck("REMOVE_TIMELINE_CLIP", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_RESIZE_TIMELINE_CLIP: {
      int cidx = cmd.target().timeline_clip();
      float dur_beats = cmd.clip_data().duration_beats();
      float trim_start = cmd.clip_data().trim_start_beats();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (state.tracks.count(tidx)) {
        auto& track = state.tracks[tidx];
        if (cidx >= 0 && cidx < (int)track->timeline_clips.size() &&
            track->timeline_clips[cidx]) {
          auto& tc = track->timeline_clips[cidx];
          if (tc->clip_id == 0) tc->clip_id = state.allocEntityId();
          auto old_s = captureTimelineClipTransformState(tidx, track->track_id,
                                                         cidx, *tc);
          if (dur_beats > 0) {
            tc->duration_beats = dur_beats;
          }
          tc->trim_start_beats = trim_start;
          auto new_s = captureTimelineClipTransformState(tidx, track->track_id,
                                                         cidx, *tc);

          pb::history::UndoTransaction tx;
          tx.set_label("Resize Timeline Clip");
          tx.set_timestamp_ms(currentTimestampMs());
          tx.set_coalesce_key("clip_resize:" + std::to_string(tc->clip_id));
          auto* op = tx.add_ops()->mutable_clip_transform();
          op->set_clip_id(tc->clip_id);
          *op->mutable_old_state() = std::move(old_s);
          *op->mutable_new_state() = std::move(new_s);
          history.pushTransaction(std::move(tx));

          CHECK_GT(state.bpm, 0);
          float duration_for_gui =
              (float)beatsToSec(tc->duration_beats, state.bpm);
          std::string clipname = tc->clip ? tc->clip->path : "";
          if (clipname.empty()) clipname = "New Clip";
          clipname = pathBasename(clipname);
          float li_sec_r =
              (tc->loop_interval_beats > 0)
                  ? (float)beatsToSec(tc->loop_interval_beats, state.bpm)
                  : 0.0f;
          sendTimelineClipInfo(
              tidx, cidx, clipname, tc->clip ? tc->clip->path : "",
              (float)tc->start_time_sec, duration_for_gui,
              tc->clip ? tc->clip->waveform_summary : std::vector<float>{},
              tc->clip ? tc->clip->is_loop : false, tc->alias_source, li_sec_r,
              (float)tc->fade_in_sec, (float)tc->fade_out_sec, tc->muted,
              tc->pattern_index,
              tc->clip && tc->clip->type == Clip::Type::MIDI);
          commitClipDiff(state, tidx, cidx);
        }
      }
      sendAck("RESIZE_TIMELINE_CLIP", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_MOVE_TIMELINE_CLIP: {
      int cidx = cmd.target().timeline_clip();
      float new_start_sec = cmd.value();
      int target_tidx = cmd.target_track_index();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (state.tracks.count(tidx)) {
        auto& src_track = state.tracks[tidx];
        if (cidx >= 0 && cidx < (int)src_track->timeline_clips.size() &&
            src_track->timeline_clips[cidx]) {
          auto& src_tc = src_track->timeline_clips[cidx];
          if (src_tc->clip_id == 0) src_tc->clip_id = state.allocEntityId();
          const uint64_t moved_clip_id = src_tc->clip_id;
          auto old_s = captureTimelineClipTransformState(
              tidx, src_track->track_id, cidx, *src_tc);

          if (target_tidx == tidx || !state.tracks.count(target_tidx)) {
            // Same-track move: just update start time
            src_tc->start_time_sec = new_start_sec;
            auto new_s = captureTimelineClipTransformState(
                tidx, src_track->track_id, cidx, *src_tc);

            pb::history::UndoTransaction tx;
            tx.set_label("Move Timeline Clip");
            tx.set_timestamp_ms(currentTimestampMs());
            tx.set_coalesce_key("clip_move:" + std::to_string(moved_clip_id));
            auto* op = tx.add_ops()->mutable_clip_transform();
            op->set_clip_id(moved_clip_id);
            *op->mutable_old_state() = std::move(old_s);
            *op->mutable_new_state() = std::move(new_s);
            history.pushTransaction(std::move(tx));

            commitClipDiff(state, tidx, cidx);
          } else {
            // Cross-track move: transfer clip to target track
            auto tc = std::move(src_track->timeline_clips[cidx]);
            src_track->timeline_clips.erase(src_track->timeline_clips.begin() +
                                            cidx);
            tc->start_time_sec = new_start_sec;
            auto& dst_track = state.tracks[target_tidx];
            dst_track->timeline_clips.push_back(std::move(tc));
            int dst_cidx =
                static_cast<int>(dst_track->timeline_clips.size()) - 1;

            auto new_s = captureTimelineClipTransformState(
                target_tidx, dst_track->track_id, dst_cidx,
                *dst_track->timeline_clips[dst_cidx]);

            pb::history::UndoTransaction tx;
            tx.set_label("Move Timeline Clip");
            tx.set_timestamp_ms(currentTimestampMs());
            tx.set_coalesce_key("clip_move:" + std::to_string(moved_clip_id));
            auto* op = tx.add_ops()->mutable_clip_transform();
            op->set_clip_id(moved_clip_id);
            *op->mutable_old_state() = std::move(old_s);
            *op->mutable_new_state() = std::move(new_s);
            history.pushTransaction(std::move(tx));

            pb::notifications::StateDiff diff;
            auto* rm_cd = diff.add_clip_diffs();
            rm_cd->set_track_id(src_track->track_id);
            rm_cd->set_track_index(static_cast<uint32_t>(tidx));
            rm_cd->set_clip_id(moved_clip_id);
            rm_cd->set_clip_index(static_cast<uint32_t>(cidx));
            rm_cd->set_removed(true);

            auto* add_cd = diff.add_clip_diffs();
            add_cd->set_track_id(dst_track->track_id);
            add_cd->set_track_index(static_cast<uint32_t>(target_tidx));
            add_cd->set_clip_id(moved_clip_id);
            add_cd->set_clip_index(static_cast<uint32_t>(dst_cidx));
            add_cd->set_removed(false);
            *add_cd->mutable_clip() = BuildTimelineClipProto(
                dst_cidx, *dst_track->timeline_clips[dst_cidx]);
            commitStateDiff(state, std::move(diff));
          }
        }
      }
      sendAck("MOVE_TIMELINE_CLIP", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_COPY_TIMELINE_CLIP: {
      int src_cidx = cmd.target().timeline_clip();
      float new_start_sec = cmd.value();
      int target_tidx = cmd.target_track_index();
      bool is_alias = cmd.flag();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (state.tracks.count(tidx)) {
        auto& src_track = state.tracks[tidx];
        if (src_cidx >= 0 && src_cidx < (int)src_track->timeline_clips.size() &&
            src_track->timeline_clips[src_cidx] &&
            src_track->timeline_clips[src_cidx]->clip) {
          const bool dst_existed = state.tracks.count(target_tidx) > 0 &&
                                   state.tracks[target_tidx] != nullptr;
          auto& src_tc = src_track->timeline_clips[src_cidx];
          auto new_tc = std::make_unique<TimelineClip>();
          new_tc->clip_id = state.allocEntityId();
          new_tc->pattern_index = src_tc->pattern_index;
          new_tc->pattern_id = src_tc->pattern_id;
          new_tc->clip_automation_lanes = src_tc->clip_automation_lanes;
          new_tc->clip = std::make_unique<Clip>();
          // Copy clip data
          new_tc->clip->path = src_tc->clip->path;
          new_tc->clip->type = src_tc->clip->type;
          new_tc->clip->audio_data = src_tc->clip->audio_data;
          new_tc->clip->sample_rate = src_tc->clip->sample_rate;
          new_tc->clip->num_channels = src_tc->clip->num_channels;
          new_tc->clip->duration_sec = src_tc->clip->duration_sec;
          new_tc->clip->duration_beats = src_tc->clip->duration_beats;
          new_tc->clip->midi_events = src_tc->clip->midi_events;
          new_tc->clip->waveform_summary = src_tc->clip->waveform_summary;
          new_tc->clip->is_loop = src_tc->clip->is_loop;
          new_tc->clip->name = src_tc->clip->name;
          // Copy timeline position
          new_tc->start_time_sec = new_start_sec;
          new_tc->duration_sec = src_tc->duration_sec;
          new_tc->duration_beats = src_tc->duration_beats;
          new_tc->trim_start_beats = src_tc->trim_start_beats;
          if (is_alias) {
            new_tc->alias_source = src_cidx;
          }
          // Add to target track
          auto* dest_track = GetOrCreateTrack(state, target_tidx);
          dest_track->timeline_clips.push_back(std::move(new_tc));
          int new_cidx = (int)dest_track->timeline_clips.size() - 1;
          auto& added = dest_track->timeline_clips[new_cidx];

          pb::history::UndoTransaction tx;
          tx.set_label("Copy Timeline Clip");
          tx.set_timestamp_ms(currentTimestampMs());
          if (!dst_existed) {
            auto* top = tx.add_ops()->mutable_track_entity();
            top->set_track_index(static_cast<uint32_t>(target_tidx));
            top->set_track_id(dest_track->track_id);
            top->set_existed_before(false);
            top->set_exists_after(true);
            top->set_lane_index(-1);
          }
          auto* cop = tx.add_ops()->mutable_clip_entity();
          cop->set_track_index(static_cast<uint32_t>(target_tidx));
          cop->set_track_id(dest_track->track_id);
          cop->set_session_slot(-1);
          cop->set_lane_index(-1);
          cop->set_clip_index(static_cast<uint32_t>(new_cidx));
          cop->set_clip_id(added->clip_id);
          *cop->mutable_new_timeline_clip() =
              BuildTimelineClipProto(new_cidx, *added);
          history.pushTransaction(std::move(tx));

          // Compute display info
          std::string clipname = added->clip->path;
          if (clipname.empty())
            clipname = added->clip->name.empty() ? "Clip" : added->clip->name;
          clipname = pathBasename(clipname);
          CHECK_GT(state.bpm, 0);
          float duration_for_gui =
              (added->duration_beats > 0)
                  ? (float)beatsToSec(added->duration_beats, state.bpm)
                  : (float)added->duration_sec;
          float li_sec_c =
              (added->loop_interval_beats > 0)
                  ? (float)beatsToSec(added->loop_interval_beats, state.bpm)
                  : 0.0f;
          sendTimelineClipInfo(
              target_tidx, new_cidx, clipname, added->clip->path,
              (float)added->start_time_sec, duration_for_gui,
              added->clip->waveform_summary, added->clip->is_loop,
              added->alias_source, li_sec_c, (float)added->fade_in_sec,
              (float)added->fade_out_sec, added->muted, added->pattern_index,
              added->clip->type == Clip::Type::MIDI);
          commitClipDiff(state, target_tidx, new_cidx);
        }
      }
      sendAck("COPY_TIMELINE_CLIP", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_SET_CLIP_FADE: {
      int cidx = cmd.target().timeline_clip();
      float fade_in = cmd.value();
      float fade_out = cmd.fade_out_sec();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (state.tracks.count(tidx)) {
        auto& track = state.tracks[tidx];
        if (cidx >= 0 && cidx < (int)track->timeline_clips.size() &&
            track->timeline_clips[cidx]) {
          auto& tc = track->timeline_clips[cidx];
          if (tc->clip_id == 0) tc->clip_id = state.allocEntityId();
          auto old_s = captureTimelineClipTransformState(tidx, track->track_id,
                                                         cidx, *tc);
          tc->fade_in_sec = std::max(0.0, (double)fade_in);
          tc->fade_out_sec = std::max(0.0, (double)fade_out);
          tc->fade_curve = static_cast<int>(cmd.fade_curve());
          auto new_s = captureTimelineClipTransformState(tidx, track->track_id,
                                                         cidx, *tc);

          pb::history::UndoTransaction tx;
          tx.set_label("Set Clip Fade");
          tx.set_timestamp_ms(currentTimestampMs());
          tx.set_coalesce_key("clip_fade:" + std::to_string(tc->clip_id));
          auto* op = tx.add_ops()->mutable_clip_transform();
          op->set_clip_id(tc->clip_id);
          *op->mutable_old_state() = std::move(old_s);
          *op->mutable_new_state() = std::move(new_s);
          history.pushTransaction(std::move(tx));

          CHECK_GT(state.bpm, 0);
          float duration_for_gui =
              (tc->duration_beats > 0)
                  ? (float)beatsToSec(tc->duration_beats, state.bpm)
                  : (float)tc->duration_sec;
          std::string clipname = tc->clip ? tc->clip->path : "";
          if (clipname.empty()) clipname = "Clip";
          clipname = pathBasename(clipname);
          float li_sec =
              (tc->loop_interval_beats > 0)
                  ? (float)beatsToSec(tc->loop_interval_beats, state.bpm)
                  : 0.0f;
          sendTimelineClipInfo(
              tidx, cidx, clipname, tc->clip ? tc->clip->path : "",
              (float)tc->start_time_sec, duration_for_gui,
              tc->clip ? tc->clip->waveform_summary : std::vector<float>{},
              tc->clip ? tc->clip->is_loop : false, tc->alias_source, li_sec,
              (float)tc->fade_in_sec, (float)tc->fade_out_sec, tc->muted,
              tc->pattern_index,
              tc->clip && tc->clip->type == Clip::Type::MIDI);
          commitClipDiff(state, tidx, cidx);
        }
      }
      sendAck("SET_CLIP_FADE", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_BOUNCE_IN_PLACE: {
      int cidx = cmd.target().timeline_clip();
      float tail_sec = cmd.bounce_tail_sec();

      // Phase 1: Under mutex, capture snapshot and clip time info
      std::vector<uint8_t> snapshot;
      double clip_start = 0, bounce_end = 0;
      double bpm = 0;
      float sr = 0;
      std::string bounce_path;
      std::vector<std::unique_ptr<TimelineClip>> clips_copy;
      {
        std::lock_guard<std::mutex> lock(state.tracks_mutex);
        if (!state.tracks.count(tidx)) {
          sendAck("BOUNCE_IN_PLACE", false);
          break;
        }
        auto& track = state.tracks[tidx];
        if (cidx < 0 || cidx >= (int)track->timeline_clips.size() ||
            !track->timeline_clips[cidx]) {
          sendAck("BOUNCE_IN_PLACE", false);
          break;
        }
        auto& tc = track->timeline_clips[cidx];
        clip_start = tc->start_time_sec;
        double clip_duration = (tc->duration_beats > 0)
                                   ? tc->duration_beats * 60.0 / state.bpm
                                   : tc->duration_sec;
        bounce_end = clip_start + clip_duration + tail_sec;
        bpm = state.bpm;
        sr = state.sample_rate;
        std::string bounce_dir =
            !cmd.cache_dir().empty() ? cmd.cache_dir() : "/tmp";
        std::error_code dir_ec;
        std::filesystem::create_directories(bounce_dir, dir_ec);
        bounce_path = (std::filesystem::path(bounce_dir) /
                       ("hibiki_bounce_" + std::to_string(tidx) + "_" +
                        std::to_string(cidx) + ".wav"))
                          .string();
        snapshot = CaptureProjectState(state);

        // Deep-copy timeline clips to preserve MIDI events and audio data
        for (const auto& src : track->timeline_clips) {
          if (!src || !src->clip) continue;
          auto copy = std::make_unique<TimelineClip>();
          copy->start_time_sec = src->start_time_sec;
          copy->duration_sec = src->duration_sec;
          copy->duration_beats = src->duration_beats;
          copy->trim_start_beats = src->trim_start_beats;
          copy->alias_source = src->alias_source;
          copy->loop_interval_beats = src->loop_interval_beats;
          copy->fade_in_sec = src->fade_in_sec;
          copy->fade_out_sec = src->fade_out_sec;
          copy->muted = src->muted;
          copy->clip = std::make_unique<Clip>();
          *copy->clip = *src->clip;  // Deep copy clip data
          clips_copy.push_back(std::move(copy));
        }
      }

      // Phase 2: Without mutex, render single track offline
      bool ok = BounceTrackClip(snapshot, sr, bpm, tidx, clips_copy, clip_start,
                                bounce_end, bounce_path);
      if (!ok) {
        LOG(ERROR) << "BounceTrackClip failed for track " << tidx;
        sendAck("BOUNCE_IN_PLACE", false);
        break;
      }

      // Phase 3: Re-acquire mutex, mute original, load bounced clip
      {
        std::lock_guard<std::mutex> lock(state.tracks_mutex);
        auto& tc = state.tracks[tidx]->timeline_clips[cidx];
        if (tc->clip_id == 0) tc->clip_id = state.allocEntityId();
        auto old_src_state = captureTimelineClipTransformState(
            tidx, state.tracks[tidx]->track_id, cidx, *tc);
        tc->muted = true;
        auto new_src_state = captureTimelineClipTransformState(
            tidx, state.tracks[tidx]->track_id, cidx, *tc);

        // Notify GUI about muted source clip
        std::string clipname = tc->clip ? tc->clip->path : "";
        if (clipname.empty()) clipname = "Clip";
        clipname = pathBasename(clipname);
        float dur_gui = (tc->duration_beats > 0)
                            ? (float)beatsToSec(tc->duration_beats, state.bpm)
                            : (float)tc->duration_sec;
        float li_sec =
            (tc->loop_interval_beats > 0)
                ? (float)beatsToSec(tc->loop_interval_beats, state.bpm)
                : 0.0f;
        sendTimelineClipInfo(
            tidx, cidx, clipname, tc->clip ? tc->clip->path : "",
            (float)tc->start_time_sec, dur_gui,
            tc->clip ? tc->clip->waveform_summary : std::vector<float>{},
            tc->clip ? tc->clip->is_loop : false, tc->alias_source, li_sec,
            (float)tc->fade_in_sec, (float)tc->fade_out_sec, tc->muted,
            tc->pattern_index, tc->clip && tc->clip->type == Clip::Type::MIDI);

        // Find next available track index
        int new_tidx = 0;
        for (auto& [idx, t] : state.tracks) {
          new_tidx = std::max(new_tidx, idx + 1);
        }
        auto* new_track = GetOrCreateTrack(state, new_tidx);
        new_track->name = "Bounced";

        // Load bounced WAV
        auto new_tc = std::make_unique<TimelineClip>();
        new_tc->clip_id = state.allocEntityId();
        auto clip_result = LoadClip(bounce_path, false, state.sample_rate);
        if (clip_result.ok()) {
          new_tc->clip = std::make_unique<Clip>(std::move(*clip_result));
          new_tc->start_time_sec = clip_start;
          new_tc->duration_sec = new_tc->clip->duration_sec;
        } else {
          LOG(ERROR) << "Failed to load bounced audio: "
                     << clip_result.status();
          sendAck("BOUNCE_IN_PLACE", false);
          break;
        }
        int new_cidx = (int)new_track->timeline_clips.size();
        new_track->timeline_clips.push_back(std::move(new_tc));

        pb::history::UndoTransaction tx;
        tx.set_label("Bounce Clip In Place");
        tx.set_timestamp_ms(currentTimestampMs());
        auto* mute_op = tx.add_ops()->mutable_clip_transform();
        mute_op->set_clip_id(tc->clip_id);
        *mute_op->mutable_old_state() = std::move(old_src_state);
        *mute_op->mutable_new_state() = std::move(new_src_state);
        auto* trk_op = tx.add_ops()->mutable_track_entity();
        trk_op->set_track_index(static_cast<uint32_t>(new_tidx));
        trk_op->set_track_id(new_track->track_id);
        trk_op->set_existed_before(false);
        trk_op->set_exists_after(true);
        trk_op->set_lane_index(-1);
        *trk_op->mutable_new_track() = BuildTrackProto(new_tidx, *new_track);
        history.pushTransaction(std::move(tx));

        // Notify GUI about new track and clip
        sendTrackInfo(new_tidx, "Bounced");
        auto& added = new_track->timeline_clips[new_cidx];
        if (added && added->clip) {
          sendTimelineClipInfo(new_tidx, new_cidx,
                               pathBasename(added->clip->path),
                               added->clip->path, (float)added->start_time_sec,
                               (float)added->duration_sec,
                               added->clip->waveform_summary, false, -1, 0.0f);
        }
        pb::notifications::StateDiff diff;
        auto* src_cd = diff.add_clip_diffs();
        src_cd->set_track_id(state.tracks[tidx]->track_id);
        src_cd->set_track_index(static_cast<uint32_t>(tidx));
        src_cd->set_clip_id(tc->clip_id);
        src_cd->set_clip_index(static_cast<uint32_t>(cidx));
        src_cd->set_removed(false);
        *src_cd->mutable_clip() = BuildTimelineClipProto(cidx, *tc);
        auto* new_td = diff.add_track_diffs();
        new_td->set_track_id(new_track->track_id);
        new_td->set_track_index(static_cast<uint32_t>(new_tidx));
        new_td->set_removed(false);
        *new_td->mutable_track() = BuildTrackProto(new_tidx, *new_track);
        commitStateDiff(state, std::move(diff));
      }

      sendAck("BOUNCE_IN_PLACE", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_SET_CLIP_MUTED: {
      int cidx = cmd.target().timeline_clip();
      bool muted = cmd.flag();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (state.tracks.count(tidx)) {
        auto& track = state.tracks[tidx];
        if (cidx >= 0 && cidx < (int)track->timeline_clips.size() &&
            track->timeline_clips[cidx]) {
          auto& tc = track->timeline_clips[cidx];
          if (tc->clip_id == 0) tc->clip_id = state.allocEntityId();
          auto old_s = captureTimelineClipTransformState(tidx, track->track_id,
                                                         cidx, *tc);
          tc->muted = muted;
          auto new_s = captureTimelineClipTransformState(tidx, track->track_id,
                                                         cidx, *tc);

          pb::history::UndoTransaction tx;
          tx.set_label("Set Clip Muted");
          tx.set_timestamp_ms(currentTimestampMs());
          auto* op = tx.add_ops()->mutable_clip_transform();
          op->set_clip_id(tc->clip_id);
          *op->mutable_old_state() = std::move(old_s);
          *op->mutable_new_state() = std::move(new_s);
          history.pushTransaction(std::move(tx));

          std::string clipname = tc->clip ? tc->clip->path : "";
          if (clipname.empty()) clipname = "Clip";
          clipname = pathBasename(clipname);
          float dur_gui = (tc->duration_beats > 0)
                              ? (float)beatsToSec(tc->duration_beats, state.bpm)
                              : (float)tc->duration_sec;
          float li_sec =
              (tc->loop_interval_beats > 0)
                  ? (float)beatsToSec(tc->loop_interval_beats, state.bpm)
                  : 0.0f;
          sendTimelineClipInfo(
              tidx, cidx, clipname, tc->clip ? tc->clip->path : "",
              (float)tc->start_time_sec, dur_gui,
              tc->clip ? tc->clip->waveform_summary : std::vector<float>{},
              tc->clip ? tc->clip->is_loop : false, tc->alias_source, li_sec,
              (float)tc->fade_in_sec, (float)tc->fade_out_sec, tc->muted,
              tc->pattern_index,
              tc->clip && tc->clip->type == Clip::Type::MIDI);
          commitClipDiff(state, tidx, cidx);
        }
      }
      sendAck("SET_CLIP_MUTED", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_ARM_RECORD: {
      bool should_arm = false;
      std::string dev_id;
      bool needs_midi_open = false;
      {
        std::lock_guard<std::mutex> lock(state.tracks_mutex);
        bool existed_before =
            state.tracks.count(tidx) > 0 && state.tracks[tidx] != nullptr;
        auto track = GetOrCreateTrack(state, tidx);
        bool old_armed = track->record_armed;
        should_arm = !old_armed;
        track->record_armed = should_arm;

        pb::history::UndoTransaction tx;
        tx.set_label("Arm Track Record");
        tx.set_timestamp_ms(currentTimestampMs());
        auto* op = tx.add_ops()->mutable_set_track_prop();
        op->set_track_index(static_cast<uint32_t>(tidx));
        op->set_track_id(track->track_id);
        op->set_track_existed_before(existed_before);
        op->mutable_old_state()->set_record_armed(old_armed);
        op->mutable_new_state()->set_record_armed(should_arm);
        history.pushTransaction(std::move(tx));

        if (should_arm) {
          track->record_buffer.reserve(44100 * 16);
          track->midi_record_buffer.reserve(4096);
          if (!track->midi_input_device &&
              !track->midi_input_device_id.empty()) {
            dev_id = track->midi_input_device_id;
            needs_midi_open = true;
          }
        }
        commitTrackDiff(state, tidx);
      }
      if (needs_midi_open) {
        auto midi = MidiInput::create();
        if (midi && midi->open(dev_id)) {
          std::lock_guard<std::mutex> lock(state.tracks_mutex);
          auto* track = GetOrCreateTrack(state, tidx);
          if (!track->midi_input_device &&
              track->midi_input_device_id == dev_id) {
            track->midi_input_device = std::move(midi);
          }
        }
      }
      sendAck("ARM_RECORD", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_SET_INPUT_DEVICE: {
      std::unique_ptr<SoundDevice> old_dev;
      {
        std::lock_guard<std::mutex> lock(state.tracks_mutex);
        auto track = GetOrCreateTrack(state, tidx);
        track->input_device_id = cmd.input_device_id();
        track->input_channel_start = cmd.input_channel_start();
        track->input_stereo = cmd.input_stereo();
        old_dev = std::move(track->input_device);
        commitTrackDiff(state, tidx);
      }
      sendAck("SET_INPUT_DEVICE", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_SET_MIDI_INPUT: {
      const std::string dev_id = cmd.midi_input_device_id();
      std::unique_ptr<MidiInput> new_midi;
      if (!dev_id.empty()) {
        new_midi = MidiInput::create();
        if (new_midi && !new_midi->open(dev_id)) {
          new_midi.reset();
        }
      }
      std::unique_ptr<MidiInput> old_midi;
      {
        std::lock_guard<std::mutex> lock(state.tracks_mutex);
        auto track = GetOrCreateTrack(state, tidx);
        track->midi_input_device_id = dev_id;
        old_midi = std::move(track->midi_input_device);
        track->midi_input_device = std::move(new_midi);
        commitTrackDiff(state, tidx);
      }
      sendAck("SET_MIDI_INPUT", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_SET_RECORD_MODE: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      auto track = GetOrCreateTrack(state, tidx);
      track->record_mode = cmd.record_mode() == 1
                               ? Track::RecordMode::RECORD_MIDI
                               : Track::RecordMode::RECORD_AUDIO;
      commitTrackDiff(state, tidx);
      sendAck("SET_RECORD_MODE", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_SET_VOLUME: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      bool existed_before =
          state.tracks.count(tidx) > 0 && state.tracks[tidx] != nullptr;
      auto track = GetOrCreateTrack(state, tidx);
      float old_vol = track->volume;
      float new_vol = std::max(0.0f, std::min(2.0f, cmd.value()));
      track->volume = new_vol;

      pb::history::UndoTransaction tx;
      tx.set_label("Set Track Volume");
      tx.set_timestamp_ms(currentTimestampMs());
      tx.set_coalesce_key("track_vol:" + std::to_string(tidx));
      auto* op = tx.add_ops()->mutable_set_track_prop();
      op->set_track_index(static_cast<uint32_t>(tidx));
      op->set_track_id(track->track_id);
      op->set_track_existed_before(existed_before);
      op->set_old_value(old_vol);
      op->set_new_value(new_vol);
      op->mutable_old_state()->set_volume(old_vol);
      op->mutable_new_state()->set_volume(new_vol);
      history.pushTransaction(std::move(tx));

      commitTrackDiff(state, tidx);
      sendAck("SET_VOLUME", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_SET_PAN: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      bool existed_before =
          state.tracks.count(tidx) > 0 && state.tracks[tidx] != nullptr;
      auto track = GetOrCreateTrack(state, tidx);
      float old_pan = track->pan;
      float new_pan = std::max(-1.0f, std::min(1.0f, cmd.value()));
      track->pan = new_pan;

      pb::history::UndoTransaction tx;
      tx.set_label("Set Track Pan");
      tx.set_timestamp_ms(currentTimestampMs());
      tx.set_coalesce_key("track_pan:" + std::to_string(tidx));
      auto* op = tx.add_ops()->mutable_set_track_prop();
      op->set_track_index(static_cast<uint32_t>(tidx));
      op->set_track_id(track->track_id);
      op->set_track_existed_before(existed_before);
      op->set_old_value(old_pan);
      op->set_new_value(new_pan);
      op->mutable_old_state()->set_pan(old_pan);
      op->mutable_new_state()->set_pan(new_pan);
      history.pushTransaction(std::move(tx));

      commitTrackDiff(state, tidx);
      sendAck("SET_PAN", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_SET_MUTE: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      bool existed_before =
          state.tracks.count(tidx) > 0 && state.tracks[tidx] != nullptr;
      auto track = GetOrCreateTrack(state, tidx);
      bool old_muted = track->muted;
      bool new_muted = cmd.flag();
      track->muted = new_muted;

      pb::history::UndoTransaction tx;
      tx.set_label("Set Track Mute");
      tx.set_timestamp_ms(currentTimestampMs());
      auto* op = tx.add_ops()->mutable_set_track_prop();
      op->set_track_index(static_cast<uint32_t>(tidx));
      op->set_track_id(track->track_id);
      op->set_track_existed_before(existed_before);
      op->set_old_value(old_muted ? 1.0f : 0.0f);
      op->set_new_value(new_muted ? 1.0f : 0.0f);
      op->mutable_old_state()->set_muted(old_muted);
      op->mutable_new_state()->set_muted(new_muted);
      history.pushTransaction(std::move(tx));

      commitTrackDiff(state, tidx);
      sendAck("SET_MUTE", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_SET_SOLO: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      bool existed_before =
          state.tracks.count(tidx) > 0 && state.tracks[tidx] != nullptr;
      auto track = GetOrCreateTrack(state, tidx);
      bool old_solo = track->soloed;
      bool new_solo = cmd.flag();
      track->soloed = new_solo;

      pb::history::UndoTransaction tx;
      tx.set_label("Set Track Solo");
      tx.set_timestamp_ms(currentTimestampMs());
      auto* op = tx.add_ops()->mutable_set_track_prop();
      op->set_track_index(static_cast<uint32_t>(tidx));
      op->set_track_id(track->track_id);
      op->set_track_existed_before(existed_before);
      op->set_old_value(old_solo ? 1.0f : 0.0f);
      op->set_new_value(new_solo ? 1.0f : 0.0f);
      op->mutable_old_state()->set_soloed(old_solo);
      op->mutable_new_state()->set_soloed(new_solo);
      history.pushTransaction(std::move(tx));

      commitTrackDiff(state, tidx);
      sendAck("SET_SOLO", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_SET_TRACK_TYPE: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      bool existed_before =
          state.tracks.count(tidx) > 0 && state.tracks[tidx] != nullptr;
      auto track = GetOrCreateTrack(state, tidx);
      auto old_type = track->track_type;
      int type_val = cmd.record_mode();  // Reuse record_mode field for type int
      track->track_type = static_cast<Track::TrackType>(type_val);

      pb::history::UndoTransaction tx;
      tx.set_label("Set Track Type");
      tx.set_timestamp_ms(currentTimestampMs());
      auto* op = tx.add_ops()->mutable_set_track_prop();
      op->set_track_index(static_cast<uint32_t>(tidx));
      op->set_track_id(track->track_id);
      op->set_track_existed_before(existed_before);
      op->mutable_old_state()->set_track_type(
          static_cast<pb::core::TrackType>(static_cast<int>(old_type)));
      op->mutable_new_state()->set_track_type(static_cast<pb::core::TrackType>(
          static_cast<int>(track->track_type)));
      history.pushTransaction(std::move(tx));

      std::vector<std::tuple<int, float, bool>> sends;
      for (const auto& s : track->aux_sends)
        sends.emplace_back(s.aux_track_index, s.level, s.pre_fader);
      sendTrackInfoFull(tidx, track->name, static_cast<int>(track->track_type),
                        track->output_track_index, sends,
                        track->group_parent_index, track->volume, track->pan,
                        true, track->muted, track->soloed, track->eq_low,
                        track->eq_mid, track->eq_high, track->stereo_sep);
      commitTrackDiff(state, tidx);
      sendAck("SET_TRACK_TYPE", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_SET_OUTPUT_ROUTING: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      int target_idx = cmd.target_track_index();
      if (WouldCreateRoutingCycle(state, tidx, target_idx)) {
        sendLog("Rejected routing cycle on track " + std::to_string(tidx) +
                " -> " + std::to_string(target_idx));
        sendAck("SET_OUTPUT_ROUTING", false);
        break;
      }
      bool existed_before =
          state.tracks.count(tidx) > 0 && state.tracks[tidx] != nullptr;
      auto track = GetOrCreateTrack(state, tidx);
      int old_out = track->output_track_index;
      track->output_track_index = target_idx;

      pb::history::UndoTransaction tx;
      tx.set_label("Set Output Routing");
      tx.set_timestamp_ms(currentTimestampMs());
      auto* op = tx.add_ops()->mutable_set_track_prop();
      op->set_track_index(static_cast<uint32_t>(tidx));
      op->set_track_id(track->track_id);
      op->set_track_existed_before(existed_before);
      op->mutable_old_state()->set_output_track_index(old_out);
      op->mutable_new_state()->set_output_track_index(target_idx);
      history.pushTransaction(std::move(tx));

      std::vector<std::tuple<int, float, bool>> sends;
      for (const auto& s : track->aux_sends)
        sends.emplace_back(s.aux_track_index, s.level, s.pre_fader);
      sendTrackInfoFull(tidx, track->name, static_cast<int>(track->track_type),
                        track->output_track_index, sends,
                        track->group_parent_index, track->volume, track->pan,
                        true, track->muted, track->soloed, track->eq_low,
                        track->eq_mid, track->eq_high, track->stereo_sep);
      commitTrackDiff(state, tidx);
      sendAck("SET_OUTPUT_ROUTING", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_SET_AUX_SEND: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      int aux_idx = cmd.aux_track_index();
      float level = cmd.send_level();
      bool pre = cmd.pre_fader();
      if (level > 0.0f && WouldCreateRoutingCycle(state, tidx, aux_idx)) {
        sendLog("Rejected aux routing cycle on track " + std::to_string(tidx) +
                " -> " + std::to_string(aux_idx));
        sendAck("SET_AUX_SEND", false);
        break;
      }
      bool existed_before =
          state.tracks.count(tidx) > 0 && state.tracks[tidx] != nullptr;
      auto track = GetOrCreateTrack(state, tidx);
      auto old_sends = track->aux_sends;
      bool found = false;
      for (auto& send : track->aux_sends) {
        if (send.aux_track_index == aux_idx) {
          send.level = level;
          send.pre_fader = pre;
          found = true;
          break;
        }
      }
      if (!found && level > 0.0f) {
        track->aux_sends.push_back({aux_idx, level, pre});
      }
      track->aux_sends.erase(
          std::remove_if(
              track->aux_sends.begin(), track->aux_sends.end(),
              [](const Track::AuxSend& s) { return s.level <= 0.0f; }),
          track->aux_sends.end());

      pb::history::UndoTransaction tx;
      tx.set_label("Set Aux Send");
      tx.set_timestamp_ms(currentTimestampMs());
      tx.set_coalesce_key("track_aux:" + std::to_string(tidx) + ":" +
                          std::to_string(aux_idx));
      auto* op = tx.add_ops()->mutable_set_track_prop();
      op->set_track_index(static_cast<uint32_t>(tidx));
      op->set_track_id(track->track_id);
      op->set_track_existed_before(existed_before);
      op->mutable_old_state()->set_update_aux_sends(true);
      for (const auto& s : old_sends) {
        auto* as = op->mutable_old_state()->add_aux_sends();
        as->set_aux_track_index(s.aux_track_index);
        as->set_level(s.level);
        as->set_pre_fader(s.pre_fader);
      }
      op->mutable_new_state()->set_update_aux_sends(true);
      for (const auto& s : track->aux_sends) {
        auto* as = op->mutable_new_state()->add_aux_sends();
        as->set_aux_track_index(s.aux_track_index);
        as->set_level(s.level);
        as->set_pre_fader(s.pre_fader);
      }
      history.pushTransaction(std::move(tx));

      std::vector<std::tuple<int, float, bool>> sends;
      for (const auto& s : track->aux_sends)
        sends.emplace_back(s.aux_track_index, s.level, s.pre_fader);
      sendTrackInfoFull(tidx, track->name, static_cast<int>(track->track_type),
                        track->output_track_index, sends,
                        track->group_parent_index, track->volume, track->pan,
                        true, track->muted, track->soloed, track->eq_low,
                        track->eq_mid, track->eq_high, track->stereo_sep);
      commitTrackDiff(state, tidx);
      sendAck("SET_AUX_SEND", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_SET_GROUP_PARENT: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      int parent_idx = cmd.target_track_index();
      if (WouldCreateRoutingCycle(state, tidx, parent_idx)) {
        sendLog("Rejected group parent cycle on track " + std::to_string(tidx) +
                " -> " + std::to_string(parent_idx));
        sendAck("SET_GROUP_PARENT", false);
        break;
      }
      bool existed_before =
          state.tracks.count(tidx) > 0 && state.tracks[tidx] != nullptr;
      auto track = GetOrCreateTrack(state, tidx);
      int old_parent = track->group_parent_index;
      track->group_parent_index = parent_idx;

      pb::history::UndoTransaction tx;
      tx.set_label("Set Group Parent");
      tx.set_timestamp_ms(currentTimestampMs());
      auto* op = tx.add_ops()->mutable_set_track_prop();
      op->set_track_index(static_cast<uint32_t>(tidx));
      op->set_track_id(track->track_id);
      op->set_track_existed_before(existed_before);
      op->mutable_old_state()->set_group_parent_index(old_parent);
      op->mutable_new_state()->set_group_parent_index(parent_idx);
      history.pushTransaction(std::move(tx));

      std::vector<std::tuple<int, float, bool>> sends;
      for (const auto& s : track->aux_sends)
        sends.emplace_back(s.aux_track_index, s.level, s.pre_fader);
      sendTrackInfoFull(tidx, track->name, static_cast<int>(track->track_type),
                        track->output_track_index, sends,
                        track->group_parent_index, track->volume, track->pan,
                        true, track->muted, track->soloed, track->eq_low,
                        track->eq_mid, track->eq_high, track->stereo_sep);
      commitTrackDiff(state, tidx);
      sendAck("SET_GROUP_PARENT", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_SET_EQ: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      bool existed_before =
          state.tracks.count(tidx) > 0 && state.tracks[tidx] != nullptr;
      auto track = GetOrCreateTrack(state, tidx);
      float old_low = track->eq_low;
      float old_mid = track->eq_mid;
      float old_high = track->eq_high;
      track->eq_low = std::max(0.0f, std::min(1.0f, cmd.eq_low()));
      track->eq_mid = std::max(0.0f, std::min(1.0f, cmd.eq_mid()));
      track->eq_high = std::max(0.0f, std::min(1.0f, cmd.eq_high()));

      pb::history::UndoTransaction tx;
      tx.set_label("Set Track EQ");
      tx.set_timestamp_ms(currentTimestampMs());
      tx.set_coalesce_key("track_eq:" + std::to_string(tidx));
      auto* op = tx.add_ops()->mutable_set_track_prop();
      op->set_track_index(static_cast<uint32_t>(tidx));
      op->set_track_id(track->track_id);
      op->set_track_existed_before(existed_before);
      op->mutable_old_state()->set_eq_low(old_low);
      op->mutable_old_state()->set_eq_mid(old_mid);
      op->mutable_old_state()->set_eq_high(old_high);
      op->mutable_new_state()->set_eq_low(track->eq_low);
      op->mutable_new_state()->set_eq_mid(track->eq_mid);
      op->mutable_new_state()->set_eq_high(track->eq_high);
      history.pushTransaction(std::move(tx));

      commitTrackDiff(state, tidx);
      sendAck("SET_EQ", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_SET_STEREO_SEP: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      bool existed_before =
          state.tracks.count(tidx) > 0 && state.tracks[tidx] != nullptr;
      auto track = GetOrCreateTrack(state, tidx);
      float old_sep = track->stereo_sep;
      float new_sep = std::max(-1.0f, std::min(1.0f, cmd.value()));
      track->stereo_sep = new_sep;

      pb::history::UndoTransaction tx;
      tx.set_label("Set Stereo Separation");
      tx.set_timestamp_ms(currentTimestampMs());
      tx.set_coalesce_key("track_sep:" + std::to_string(tidx));
      auto* op = tx.add_ops()->mutable_set_track_prop();
      op->set_track_index(static_cast<uint32_t>(tidx));
      op->set_track_id(track->track_id);
      op->set_track_existed_before(existed_before);
      op->set_old_value(old_sep);
      op->set_new_value(new_sep);
      op->mutable_old_state()->set_stereo_sep(old_sep);
      op->mutable_new_state()->set_stereo_sep(new_sep);
      history.pushTransaction(std::move(tx));

      commitTrackDiff(state, tidx);
      sendAck("SET_STEREO_SEP", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_SET_CLIP_WARP: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      auto it = state.tracks.find(tidx);
      if (it == state.tracks.end() || !it->second) {
        sendAck("SET_CLIP_WARP", false);
        break;
      }
      auto* track = it->second.get();
      int cidx = static_cast<int>(cmd.target().timeline_clip());
      if (cidx < 0 || cidx >= static_cast<int>(track->timeline_clips.size()) ||
          !track->timeline_clips[cidx]) {
        sendAck("SET_CLIP_WARP", false);
        break;
      }
      auto& tc = track->timeline_clips[cidx];
      if (tc->clip_id == 0) tc->clip_id = state.allocEntityId();
      pb::core::TimelineClip old_tc_proto = BuildTimelineClipProto(cidx, *tc);
      tc->warp_mode =
          static_cast<WarpModeCode>(static_cast<int>(cmd.warp_mode()));
      tc->original_bpm = cmd.original_bpm();
      tc->pitch_semitones =
          std::max(-24.0f, std::min(24.0f, cmd.pitch_semitones()));
      tc->warp_markers.clear();
      for (const auto& wm : cmd.warp_markers()) {
        tc->warp_markers.push_back({wm.sample_pos(), wm.beat_pos()});
      }
      if (tc->time_stretcher) {
        tc->time_stretcher->reset();
      }
      {
        pb::history::UndoTransaction tx;
        tx.set_label("Set Clip Warp");
        tx.set_timestamp_ms(currentTimestampMs());
        tx.set_coalesce_key("clip_warp:" + std::to_string(tc->clip_id));
        auto* cop = tx.add_ops()->mutable_clip_entity();
        cop->set_track_index(static_cast<uint32_t>(tidx));
        cop->set_track_id(track->track_id);
        cop->set_session_slot(-1);
        cop->set_lane_index(-1);
        cop->set_clip_index(static_cast<uint32_t>(cidx));
        cop->set_clip_id(tc->clip_id);
        *cop->mutable_old_timeline_clip() = std::move(old_tc_proto);
        *cop->mutable_new_timeline_clip() = BuildTimelineClipProto(cidx, *tc);
        history.pushTransaction(std::move(tx));
      }
      commitClipDiff(state, tidx, cidx);
      sendAck("SET_CLIP_WARP", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_AUTO_WARP_CLIP: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      auto it = state.tracks.find(tidx);
      if (it == state.tracks.end() || !it->second) {
        sendAck("AUTO_WARP_CLIP", false);
        break;
      }
      auto* track = it->second.get();
      int cidx = static_cast<int>(cmd.target().timeline_clip());
      if (cidx < 0 || cidx >= static_cast<int>(track->timeline_clips.size()) ||
          !track->timeline_clips[cidx] || !track->timeline_clips[cidx]->clip ||
          track->timeline_clips[cidx]->clip->audio_data.empty()) {
        sendAck("AUTO_WARP_CLIP", false);
        break;
      }
      auto& tc = track->timeline_clips[cidx];
      if (tc->clip_id == 0) tc->clip_id = state.allocEntityId();
      pb::core::TimelineClip old_tc_proto = BuildTimelineClipProto(cidx, *tc);
      const int num_ch = std::max(1, tc->clip->num_channels);
      const size_t frames =
          tc->clip->audio_data.size() / static_cast<size_t>(num_ch);
      const double sr_val = state.sample_rate.load();
      const double sr = sr_val > 100.0 ? sr_val : 44100.0;
      const TempoDetectResultPod det = d_detect_audio_tempo_bpm(
          tc->clip->audio_data.data(), frames, num_ch, sr, 60.0, 185.0);
      const double rounded_bpm = std::round(det.bpm * 10.0) / 10.0;
      const double step_beats = (cmd.value() >= 0.25f) ? cmd.value() : 4.0;
      std::vector<AnalysisWarpMarkerPod> detected_markers(128);
      const size_t n_markers = d_build_auto_warp_markers(
          tc->clip->audio_data.data(), frames, num_ch, sr, rounded_bpm,
          det.first_beat_sec, step_beats, cmd.flag(), detected_markers.data(),
          detected_markers.size());

      tc->original_bpm = rounded_bpm;
      const auto requested_mode =
          static_cast<WarpModeCode>(static_cast<int>(cmd.warp_mode()));
      tc->warp_mode = (requested_mode != WarpModeCode::OFF)
                          ? requested_mode
                          : WarpModeCode::BEATS_TRANSIENT;
      tc->warp_markers.clear();
      tc->warp_markers.reserve(n_markers);
      for (size_t i = 0; i < n_markers; ++i) {
        tc->warp_markers.push_back(
            {detected_markers[i].sample_pos, detected_markers[i].beat_pos});
      }
      if (tc->time_stretcher) {
        tc->time_stretcher->reset();
      }
      {
        pb::history::UndoTransaction tx;
        tx.set_label("Auto-Warp Clip");
        tx.set_timestamp_ms(currentTimestampMs());
        auto* cop = tx.add_ops()->mutable_clip_entity();
        cop->set_track_index(static_cast<uint32_t>(tidx));
        cop->set_track_id(track->track_id);
        cop->set_session_slot(-1);
        cop->set_lane_index(-1);
        cop->set_clip_index(static_cast<uint32_t>(cidx));
        cop->set_clip_id(tc->clip_id);
        *cop->mutable_old_timeline_clip() = std::move(old_tc_proto);
        *cop->mutable_new_timeline_clip() = BuildTimelineClipProto(cidx, *tc);
        history.pushTransaction(std::move(tx));
      }
      commitClipDiff(state, tidx, cidx);
      sendAck("AUTO_WARP_CLIP", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_SET_CLIP_DSP: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      auto it = state.tracks.find(tidx);
      if (it == state.tracks.end() || !it->second) {
        sendAck("SET_CLIP_DSP", false);
        break;
      }
      auto* track = it->second.get();
      int cidx = static_cast<int>(cmd.target().timeline_clip());
      if (cidx < 0 || cidx >= static_cast<int>(track->timeline_clips.size()) ||
          !track->timeline_clips[cidx]) {
        sendAck("SET_CLIP_DSP", false);
        break;
      }
      auto& tc = track->timeline_clips[cidx];
      if (tc->clip_id == 0) tc->clip_id = state.allocEntityId();
      pb::core::TimelineClip old_tc_proto = BuildTimelineClipProto(cidx, *tc);
      tc->gain_db = std::max(-24.0f, std::min(24.0f, cmd.clip_gain_db()));
      tc->reversed = cmd.flag();
      {
        pb::history::UndoTransaction tx;
        tx.set_label("Set Clip Gain/Reverse");
        tx.set_timestamp_ms(currentTimestampMs());
        tx.set_coalesce_key("clip_dsp:" + std::to_string(tc->clip_id));
        auto* cop = tx.add_ops()->mutable_clip_entity();
        cop->set_track_index(static_cast<uint32_t>(tidx));
        cop->set_track_id(track->track_id);
        cop->set_session_slot(-1);
        cop->set_lane_index(-1);
        cop->set_clip_index(static_cast<uint32_t>(cidx));
        cop->set_clip_id(tc->clip_id);
        *cop->mutable_old_timeline_clip() = std::move(old_tc_proto);
        *cop->mutable_new_timeline_clip() = BuildTimelineClipProto(cidx, *tc);
        history.pushTransaction(std::move(tx));
      }
      commitClipDiff(state, tidx, cidx);
      sendAck("SET_CLIP_DSP", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_AUDIO_TO_MIDI: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      auto it = state.tracks.find(tidx);
      if (it == state.tracks.end() || !it->second) {
        sendAck("AUDIO_TO_MIDI", false);
        break;
      }
      auto* src_track = it->second.get();
      int cidx = static_cast<int>(cmd.target().timeline_clip());
      if (cidx < 0 ||
          cidx >= static_cast<int>(src_track->timeline_clips.size()) ||
          !src_track->timeline_clips[cidx] ||
          !src_track->timeline_clips[cidx]->clip ||
          src_track->timeline_clips[cidx]->clip->audio_data.empty()) {
        sendAck("AUDIO_TO_MIDI", false);
        break;
      }
      auto& tc = src_track->timeline_clips[cidx];
      const int num_ch = std::max(1, tc->clip->num_channels);
      const size_t frames =
          tc->clip->audio_data.size() / static_cast<size_t>(num_ch);
      const double sr_val = state.sample_rate.load();
      const double sr = sr_val > 100.0 ? sr_val : 44100.0;
      const double bpm_val = state.bpm.load();
      const double cur_bpm = bpm_val > 1.0 ? bpm_val : 120.0;
      const double bps = cur_bpm / 60.0;

      std::vector<ExtractedMidiNotePod> extracted(512);
      const bool melody_mode = cmd.flag();
      const size_t n_notes =
          melody_mode
              ? d_extract_melody_to_midi(tc->clip->audio_data.data(), frames,
                                         num_ch, sr, 0.05, extracted.data(),
                                         extracted.size())
              : d_extract_drums_to_midi(tc->clip->audio_data.data(), frames,
                                        num_ch, sr, 0.5, extracted.data(),
                                        extracted.size());

      int new_tidx = 0;
      for (const auto& [idx, t] : state.tracks) {
        new_tidx = std::max(new_tidx, idx + 1);
      }
      auto* new_track = GetOrCreateTrack(state, new_tidx);
      new_track->name =
          src_track->name + (melody_mode ? " (Melody MIDI)" : " (Drums MIDI)");

      auto new_tc = std::make_unique<TimelineClip>();
      new_tc->clip_id = state.allocEntityId();
      new_tc->clip = std::make_unique<Clip>();
      new_tc->clip->type = Clip::Type::MIDI;
      new_tc->clip->name = (tc->clip->name.empty() ? "Audio" : tc->clip->name) +
                           (melody_mode ? " Melody" : " Drums");
      new_tc->start_time_sec = tc->start_time_sec;
      const double dur_sec =
          tc->duration_sec > 0.0 ? tc->duration_sec : (frames / sr);
      new_tc->duration_beats = std::max(1.0, dur_sec * bps);
      new_tc->clip->duration_beats = new_tc->duration_beats;

      for (size_t i = 0; i < n_notes; ++i) {
        const double on_beat = extracted[i].start_sec * bps;
        const double off_beat =
            (extracted[i].start_sec + extracted[i].duration_sec) * bps;
        const uint8_t note =
            static_cast<uint8_t>(std::clamp(extracted[i].pitch, 0, 127));
        const uint8_t vel =
            static_cast<uint8_t>(std::clamp(extracted[i].velocity, 1, 127));
        new_tc->clip->midi_events.push_back({on_beat, 0x90, 0, note, vel});
        new_tc->clip->midi_events.push_back({off_beat, 0x80, 0, note, 0});
      }
      new_track->timeline_clips.push_back(std::move(new_tc));

      pb::history::UndoTransaction tx;
      tx.set_label(melody_mode ? "Audio to Melody MIDI"
                               : "Audio to Drums MIDI");
      tx.set_timestamp_ms(currentTimestampMs());
      auto* trk_op = tx.add_ops()->mutable_track_entity();
      trk_op->set_track_index(static_cast<uint32_t>(new_tidx));
      trk_op->set_track_id(new_track->track_id);
      trk_op->set_existed_before(false);
      trk_op->set_exists_after(true);
      trk_op->set_lane_index(-1);
      *trk_op->mutable_new_track() = BuildTrackProto(new_tidx, *new_track);
      history.pushTransaction(std::move(tx));

      commitTrackDiff(state, new_tidx);
      sendAck("AUDIO_TO_MIDI", true);
      break;
    }
    case pb::commands::TrackCmd::ACTION_FREEZE_TRACK: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      FreezeOptions fopts;
      if (!cmd.cache_dir().empty()) {
        fopts.cache_dir = cmd.cache_dir();
      }
      if (cmd.freeze_mode() == pb::core::FREEZE_PRE_FX) {
        fopts.pre_fx = true;
      } else if (cmd.freeze_mode() == pb::core::FREEZE_WITH_TAIL) {
        fopts.auto_tail_detect = true;
        fopts.tail_sec = std::max(cmd.bounce_tail_sec(), 0.5f);
        fopts.max_tail_sec = 8.0f;
      }
      if (cmd.bounce_tail_sec() > 0.0f &&
          cmd.freeze_mode() != pb::core::FREEZE_WITH_TAIL) {
        fopts.tail_sec = cmd.bounce_tail_sec();
        fopts.auto_tail_detect = false;
      }
      auto status = FreezeTrack(state, tidx, fopts);
      if (status.ok()) {
        commitTrackDiff(state, tidx);
        sendAck("FREEZE_TRACK", true);
      } else {
        LOG(ERROR) << "FreezeTrack failed: " << status.message();
        sendAck("FREEZE_TRACK", false);
      }
      break;
    }
    case pb::commands::TrackCmd::ACTION_UNFREEZE_TRACK: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      auto status = UnfreezeTrack(state, tidx);
      if (status.ok()) {
        commitTrackDiff(state, tidx);
        sendAck("UNFREEZE_TRACK", true);
      } else {
        LOG(ERROR) << "UnfreezeTrack failed: " << status.message();
        sendAck("UNFREEZE_TRACK", false);
      }
      break;
    }
    case pb::commands::TrackCmd::ACTION_BOUNCE_TRACK_IN_PLACE: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      auto it = state.tracks.find(tidx);
      if (it == state.tracks.end() || !it->second) {
        sendAck("BOUNCE_TRACK_IN_PLACE", false);
        break;
      }
      Track* src_track = it->second.get();
      if (src_track->timeline_clips.empty()) {
        sendAck("BOUNCE_TRACK_IN_PLACE", false);
        break;
      }

      // Render track stem via FreezeTrack into cache dir, then unfreeze source
      // track so its original state stays intact while creating an undoable
      // bounced audio track on the timeline.
      const bool was_frozen = src_track->freeze_state.is_frozen;
      std::string wav_path;
      if (was_frozen && !src_track->freeze_state.frozen_wav_path.empty()) {
        wav_path = src_track->freeze_state.frozen_wav_path;
      } else {
        FreezeOptions fopts;
        if (!cmd.cache_dir().empty()) {
          fopts.cache_dir = cmd.cache_dir();
        }
        if (cmd.bounce_tail_sec() > 0.0f) {
          fopts.tail_sec = cmd.bounce_tail_sec();
          fopts.auto_tail_detect = false;
        }
        auto fst = FreezeTrack(state, tidx, fopts);
        if (!fst.ok()) {
          LOG(ERROR) << "BounceTrackInPlace render failed: " << fst.message();
          sendAck("BOUNCE_TRACK_IN_PLACE", false);
          break;
        }
        wav_path = src_track->freeze_state.frozen_wav_path;
        (void)UnfreezeTrack(state, tidx);
      }

      auto clip_result = LoadClip(wav_path, false, state.sample_rate.load());
      if (!clip_result.ok()) {
        LOG(ERROR) << "BounceTrackInPlace failed to load WAV: "
                   << clip_result.status().message();
        sendAck("BOUNCE_TRACK_IN_PLACE", false);
        break;
      }

      const auto bmode = cmd.bounce_mode();
      // BOUNCE_NORMALIZE: scale bounced audio peak to -0.5 dBFS (~0.94406).
      if (bmode == pb::core::BOUNCE_NORMALIZE &&
          !clip_result->audio_data.empty()) {
        float peak = 0.0f;
        for (float s : clip_result->audio_data) {
          peak = std::max(peak, std::abs(s));
        }
        if (peak > 1e-6f) {
          const float scale = 0.94406088f / peak;
          for (float& s : clip_result->audio_data) {
            s *= scale;
          }
          for (float& w : clip_result->waveform_summary) {
            w = std::min(1.0f, w * scale);
          }
        }
      }

      if (bmode == pb::core::BOUNCE_REPLACE_IN_PLACE) {
        // Replace clips directly on the source track & bypass plugins
        // (undoable).
        pb::core::Track old_trk_proto = BuildTrackProto(tidx, *src_track);
        src_track->timeline_clips.clear();
        for (size_t pi = 0; pi < src_track->plugins.size(); ++pi) {
          src_track->plugin_bypass[static_cast<int>(pi)] = true;
        }
        auto rep_tc = std::make_unique<TimelineClip>();
        rep_tc->clip_id = state.allocEntityId();
        rep_tc->clip = std::make_unique<Clip>(std::move(*clip_result));
        rep_tc->start_time_sec = 0.0;
        rep_tc->duration_sec = rep_tc->clip->duration_sec;
        src_track->timeline_clips.push_back(std::move(rep_tc));

        pb::history::UndoTransaction tx;
        tx.set_label("Bounce Track (Replace In Place)");
        tx.set_timestamp_ms(currentTimestampMs());
        auto* trk_op = tx.add_ops()->mutable_track_entity();
        trk_op->set_track_index(static_cast<uint32_t>(tidx));
        trk_op->set_track_id(src_track->track_id);
        trk_op->set_existed_before(true);
        trk_op->set_exists_after(true);
        trk_op->set_lane_index(-1);
        *trk_op->mutable_old_track() = std::move(old_trk_proto);
        *trk_op->mutable_new_track() = BuildTrackProto(tidx, *src_track);
        history.pushTransaction(std::move(tx));

        commitTrackDiff(state, tidx);
        sendAck("BOUNCE_TRACK_IN_PLACE", true);
        break;
      }

      pb::history::UndoTransaction tx;
      tx.set_label("Bounce Track In Place");
      tx.set_timestamp_ms(currentTimestampMs());

      // Mute all active source clips on the original track (undoable).
      pb::notifications::StateDiff diff;
      for (int cidx = 0;
           cidx < static_cast<int>(src_track->timeline_clips.size()); ++cidx) {
        auto& tc = src_track->timeline_clips[cidx];
        if (!tc || tc->muted) continue;
        if (tc->clip_id == 0) tc->clip_id = state.allocEntityId();
        auto old_s = captureTimelineClipTransformState(
            tidx, src_track->track_id, cidx, *tc);
        tc->muted = true;
        auto new_s = captureTimelineClipTransformState(
            tidx, src_track->track_id, cidx, *tc);
        auto* mop = tx.add_ops()->mutable_clip_transform();
        mop->set_clip_id(tc->clip_id);
        *mop->mutable_old_state() = std::move(old_s);
        *mop->mutable_new_state() = std::move(new_s);

        auto* cd = diff.add_clip_diffs();
        cd->set_track_id(src_track->track_id);
        cd->set_track_index(static_cast<uint32_t>(tidx));
        cd->set_clip_id(tc->clip_id);
        cd->set_clip_index(static_cast<uint32_t>(cidx));
        cd->set_removed(false);
        *cd->mutable_clip() = BuildTimelineClipProto(cidx, *tc);
      }

      // Create new audio track containing the bounced audio clip.
      int new_tidx = 0;
      for (const auto& [idx, t] : state.tracks) {
        new_tidx = std::max(new_tidx, idx + 1);
      }
      auto* new_track = GetOrCreateTrack(state, new_tidx);
      new_track->name = src_track->name + " (Bounced)";
      new_track->volume = src_track->volume;
      new_track->pan = src_track->pan;

      auto new_tc = std::make_unique<TimelineClip>();
      new_tc->clip_id = state.allocEntityId();
      new_tc->clip = std::make_unique<Clip>(std::move(*clip_result));
      new_tc->start_time_sec = 0.0;
      new_tc->duration_sec = new_tc->clip->duration_sec;
      new_track->timeline_clips.push_back(std::move(new_tc));

      auto* trk_op = tx.add_ops()->mutable_track_entity();
      trk_op->set_track_index(static_cast<uint32_t>(new_tidx));
      trk_op->set_track_id(new_track->track_id);
      trk_op->set_existed_before(false);
      trk_op->set_exists_after(true);
      trk_op->set_lane_index(-1);
      *trk_op->mutable_new_track() = BuildTrackProto(new_tidx, *new_track);
      history.pushTransaction(std::move(tx));

      auto* new_td = diff.add_track_diffs();
      new_td->set_track_id(new_track->track_id);
      new_td->set_track_index(static_cast<uint32_t>(new_tidx));
      new_td->set_removed(false);
      *new_td->mutable_track() = BuildTrackProto(new_tidx, *new_track);
      commitStateDiff(state, std::move(diff));

      sendTrackInfo(new_tidx, new_track->name);
      sendAck("BOUNCE_TRACK_IN_PLACE", true);
      break;
    }
    default:
      break;
  }
}

}  // namespace hibiki
