#include <algorithm>
#include <mutex>
#include <string>

#include "engine/commands/commands.hpp"
#include "engine/core/clip.hpp"
#include "engine/core/track.hpp"
#include "engine/ipc/ipc.hpp"
#include "pb/commands.pb.h"
#include "pb/core.pb.h"

namespace hibiki {

namespace {

pb::history::ClipTransformState captureAutomationClipTransformState(
    int track_index, uint64_t track_id, int lane_index, int clip_index,
    const TimelineClip& tc) {
  pb::history::ClipTransformState s;
  s.set_track_index(static_cast<uint32_t>(track_index));
  s.set_track_id(track_id);
  s.set_lane_index(lane_index);
  s.set_session_slot(-1);
  s.set_clip_index(static_cast<uint32_t>(clip_index));
  s.set_start_time_sec(static_cast<float>(tc.start_time_sec));
  s.set_duration_beats(static_cast<float>(tc.duration_beats));
  s.set_duration_sec(static_cast<float>(tc.duration_sec));
  s.set_name(tc.clip ? tc.clip->name : "");
  return s;
}

}  // namespace

void handleAutomationCmd(const pb::commands::AutomationCmd& cmd,
                         ProjectState& state, HistoryManager& history) {
  int tidx = cmd.target().track_index();
  switch (cmd.action()) {
    case pb::commands::AutomationCmd::ACTION_ADD_LANE: {
      int pidx = cmd.target().plugin_index();
      uint32_t param_id = cmd.param_id();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      const bool track_existed =
          state.tracks.count(tidx) > 0 && state.tracks[tidx] != nullptr;
      auto track = GetOrCreateTrack(state, tidx);
      int lidx = track->AddAutomationLane(pidx, param_id);
      if (lidx >= 0 &&
          lidx < static_cast<int>(track->automation_lanes.size())) {
        track->automation_lanes[lidx].plugin_id =
            track->GetPluginId(static_cast<size_t>(pidx));

        pb::history::UndoTransaction tx;
        tx.set_label("Add Automation Lane");
        tx.set_timestamp_ms(currentTimestampMs());
        auto* op = tx.add_ops()->mutable_track_entity();
        op->set_track_index(static_cast<uint32_t>(tidx));
        op->set_track_id(track->track_id);
        op->set_existed_before(track_existed);
        op->set_exists_after(true);
        op->set_lane_index(lidx);
        *op->mutable_new_lane() = BuildAutomationLaneProto(
            static_cast<size_t>(lidx), track->automation_lanes[lidx],
            track->plugins);
        history.pushTransaction(std::move(tx));
      }
      sendAutomationLanesData(tidx, track->automation_lanes, track->plugins);
      commitTrackDiff(state, tidx);
      sendAck("ADD_AUTOMATION_LANE", true);
      break;
    }
    case pb::commands::AutomationCmd::ACTION_REMOVE_LANE: {
      int lidx = cmd.target().lane_index();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      auto it = state.tracks.find(tidx);
      if (it != state.tracks.end() && it->second && lidx >= 0 &&
          lidx < static_cast<int>(it->second->automation_lanes.size())) {
        pb::core::AutomationLane old_lane_proto = BuildAutomationLaneProto(
            static_cast<size_t>(lidx), it->second->automation_lanes[lidx],
            it->second->plugins);
        it->second->RemoveAutomationLane(lidx);

        pb::history::UndoTransaction tx;
        tx.set_label("Remove Automation Lane");
        tx.set_timestamp_ms(currentTimestampMs());
        auto* op = tx.add_ops()->mutable_track_entity();
        op->set_track_index(static_cast<uint32_t>(tidx));
        op->set_track_id(it->second->track_id);
        op->set_existed_before(true);
        op->set_exists_after(true);
        op->set_lane_index(lidx);
        *op->mutable_old_lane() = std::move(old_lane_proto);
        history.pushTransaction(std::move(tx));

        sendAutomationLanesData(tidx, it->second->automation_lanes,
                                it->second->plugins);
        commitTrackDiff(state, tidx);
        sendAck("REMOVE_AUTOMATION_LANE", true);
      } else {
        sendAck("REMOVE_AUTOMATION_LANE", false);
      }
      break;
    }
    case pb::commands::AutomationCmd::ACTION_UPDATE_POINTS: {
      int lidx = cmd.target().lane_index();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (state.tracks.count(tidx)) {
        auto& track = state.tracks[tidx];
        if (lidx >= 0 && lidx < (int)track->automation_lanes.size()) {
          auto& lane = track->automation_lanes[lidx];
          int clip_idx = cmd.clip_index();
          if (clip_idx >= 0 && clip_idx < (int)lane.clips.size() &&
              lane.clips[clip_idx] && lane.clips[clip_idx]->clip) {
            auto& tc = lane.clips[clip_idx];
            if (tc->clip_id == 0) tc->clip_id = state.allocEntityId();
            auto& points_dest = tc->clip->automation_points;
            auto old_points = points_dest;
            points_dest.clear();
            for (const auto& pt : cmd.points()) {
              pb::core::AutomationPoint p;
              p.set_time_beats(pt.time_beats());
              p.set_value(std::max(0.0f, std::min(1.0f, pt.value())));
              p.set_tension(std::max(-1.0f, std::min(1.0f, pt.tension())));
              p.set_hold(pt.hold());
              points_dest.push_back(p);
            }
            std::sort(points_dest.begin(), points_dest.end(),
                      [](const pb::core::AutomationPoint& a,
                         const pb::core::AutomationPoint& b) {
                        return a.time_beats() < b.time_beats();
                      });

            pb::history::UndoTransaction tx;
            tx.set_label("Update Automation Points");
            tx.set_timestamp_ms(currentTimestampMs());
            tx.set_coalesce_key("auto_pts:" + std::to_string(tidx) + ":" +
                                std::to_string(lidx) + ":" +
                                std::to_string(clip_idx));
            auto* op = tx.add_ops()->mutable_automation_point();
            op->set_track_index(static_cast<uint32_t>(tidx));
            op->set_track_id(track->track_id);
            op->set_lane_index(static_cast<uint32_t>(lidx));
            op->set_clip_index(static_cast<uint32_t>(clip_idx));
            op->set_clip_id(tc->clip_id);
            for (const auto& pt : old_points) *op->add_old_points() = pt;
            for (const auto& pt : points_dest) *op->add_new_points() = pt;
            history.pushTransaction(std::move(tx));

            sendAutomationLanesData(tidx, track->automation_lanes,
                                    track->plugins);
            commitTrackDiff(state, tidx);
            sendAck("UPDATE_AUTOMATION_LANE", true);
          } else {
            sendAck("UPDATE_AUTOMATION_LANE", false);
          }
        } else {
          sendAck("UPDATE_AUTOMATION_LANE", false);
        }
      } else {
        sendAck("UPDATE_AUTOMATION_LANE", false);
      }
      break;
    }
    case pb::commands::AutomationCmd::ACTION_ADD_CLIP: {
      int lidx = cmd.target().lane_index();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (state.tracks.count(tidx)) {
        auto& track = state.tracks[tidx];
        if (lidx >= 0 && lidx < (int)track->automation_lanes.size()) {
          auto& lane = track->automation_lanes[lidx];
          auto tc = std::make_unique<TimelineClip>();
          tc->clip_id = state.allocEntityId();
          tc->clip = std::make_unique<Clip>();
          tc->clip->type = Clip::Type::AUTOMATION;
          tc->start_time_sec = cmd.start_time_sec();
          tc->duration_beats = cmd.duration_beats();
          tc->clip->duration_beats = cmd.duration_beats();
          int new_cidx = static_cast<int>(lane.clips.size());
          lane.clips.push_back(std::move(tc));

          pb::history::UndoTransaction tx;
          tx.set_label("Add Automation Clip");
          tx.set_timestamp_ms(currentTimestampMs());
          auto* op = tx.add_ops()->mutable_clip_entity();
          op->set_track_index(static_cast<uint32_t>(tidx));
          op->set_track_id(track->track_id);
          op->set_session_slot(-1);
          op->set_lane_index(lidx);
          op->set_clip_index(static_cast<uint32_t>(new_cidx));
          op->set_clip_id(lane.clips[new_cidx]->clip_id);
          *op->mutable_new_timeline_clip() =
              BuildTimelineClipProto(new_cidx, *lane.clips[new_cidx]);
          history.pushTransaction(std::move(tx));

          sendAutomationLanesData(tidx, track->automation_lanes,
                                  track->plugins);
          commitTrackDiff(state, tidx);
          sendAck("ADD_AUTOMATION_CLIP", true);
        } else {
          sendAck("ADD_AUTOMATION_CLIP", false);
        }
      } else {
        sendAck("ADD_AUTOMATION_CLIP", false);
      }
      break;
    }
    case pb::commands::AutomationCmd::ACTION_REMOVE_CLIP: {
      int lidx = cmd.target().lane_index();
      int clip_idx = cmd.clip_index();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (state.tracks.count(tidx)) {
        auto& track = state.tracks[tidx];
        if (lidx >= 0 && lidx < (int)track->automation_lanes.size()) {
          auto& lane = track->automation_lanes[lidx];
          if (clip_idx >= 0 && clip_idx < (int)lane.clips.size() &&
              lane.clips[clip_idx]) {
            auto& tc = lane.clips[clip_idx];
            if (tc->clip_id == 0) tc->clip_id = state.allocEntityId();
            uint64_t removed_id = tc->clip_id;
            pb::core::TimelineClip old_tc_proto =
                BuildTimelineClipProto(clip_idx, *tc);
            lane.clips.erase(lane.clips.begin() + clip_idx);

            pb::history::UndoTransaction tx;
            tx.set_label("Remove Automation Clip");
            tx.set_timestamp_ms(currentTimestampMs());
            auto* op = tx.add_ops()->mutable_clip_entity();
            op->set_track_index(static_cast<uint32_t>(tidx));
            op->set_track_id(track->track_id);
            op->set_session_slot(-1);
            op->set_lane_index(lidx);
            op->set_clip_index(static_cast<uint32_t>(clip_idx));
            op->set_clip_id(removed_id);
            *op->mutable_old_timeline_clip() = std::move(old_tc_proto);
            history.pushTransaction(std::move(tx));

            sendAutomationLanesData(tidx, track->automation_lanes,
                                    track->plugins);
            commitTrackDiff(state, tidx);
            sendAck("REMOVE_AUTOMATION_CLIP", true);
          } else {
            sendAck("REMOVE_AUTOMATION_CLIP", false);
          }
        } else {
          sendAck("REMOVE_AUTOMATION_CLIP", false);
        }
      } else {
        sendAck("REMOVE_AUTOMATION_CLIP", false);
      }
      break;
    }
    case pb::commands::AutomationCmd::ACTION_MOVE_CLIP: {
      int lidx = cmd.target().lane_index();
      int clip_idx = cmd.clip_index();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (state.tracks.count(tidx)) {
        auto& track = state.tracks[tidx];
        if (lidx >= 0 && lidx < (int)track->automation_lanes.size()) {
          auto& lane = track->automation_lanes[lidx];
          if (clip_idx >= 0 && clip_idx < (int)lane.clips.size() &&
              lane.clips[clip_idx]) {
            auto& tc = lane.clips[clip_idx];
            if (tc->clip_id == 0) tc->clip_id = state.allocEntityId();
            auto old_s = captureAutomationClipTransformState(
                tidx, track->track_id, lidx, clip_idx, *tc);
            tc->start_time_sec = cmd.start_time_sec();
            auto new_s = captureAutomationClipTransformState(
                tidx, track->track_id, lidx, clip_idx, *tc);

            pb::history::UndoTransaction tx;
            tx.set_label("Move Automation Clip");
            tx.set_timestamp_ms(currentTimestampMs());
            tx.set_coalesce_key("auto_clip_move:" +
                                std::to_string(tc->clip_id));
            auto* op = tx.add_ops()->mutable_clip_transform();
            op->set_clip_id(tc->clip_id);
            *op->mutable_old_state() = std::move(old_s);
            *op->mutable_new_state() = std::move(new_s);
            history.pushTransaction(std::move(tx));

            sendAutomationLanesData(tidx, track->automation_lanes,
                                    track->plugins);
            commitTrackDiff(state, tidx);
            sendAck("MOVE_AUTOMATION_CLIP", true);
          } else {
            sendAck("MOVE_AUTOMATION_CLIP", false);
          }
        } else {
          sendAck("MOVE_AUTOMATION_CLIP", false);
        }
      } else {
        sendAck("MOVE_AUTOMATION_CLIP", false);
      }
      break;
    }
    case pb::commands::AutomationCmd::ACTION_RESIZE_CLIP: {
      int lidx = cmd.target().lane_index();
      int clip_idx = cmd.clip_index();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (state.tracks.count(tidx)) {
        auto& track = state.tracks[tidx];
        if (lidx >= 0 && lidx < (int)track->automation_lanes.size()) {
          auto& lane = track->automation_lanes[lidx];
          if (clip_idx >= 0 && clip_idx < (int)lane.clips.size() &&
              lane.clips[clip_idx]) {
            auto& tc = lane.clips[clip_idx];
            if (tc->clip_id == 0) tc->clip_id = state.allocEntityId();
            auto old_s = captureAutomationClipTransformState(
                tidx, track->track_id, lidx, clip_idx, *tc);
            tc->duration_beats = cmd.duration_beats();
            if (tc->clip) {
              tc->clip->duration_beats = cmd.duration_beats();
            }
            auto new_s = captureAutomationClipTransformState(
                tidx, track->track_id, lidx, clip_idx, *tc);

            pb::history::UndoTransaction tx;
            tx.set_label("Resize Automation Clip");
            tx.set_timestamp_ms(currentTimestampMs());
            tx.set_coalesce_key("auto_clip_resize:" +
                                std::to_string(tc->clip_id));
            auto* op = tx.add_ops()->mutable_clip_transform();
            op->set_clip_id(tc->clip_id);
            *op->mutable_old_state() = std::move(old_s);
            *op->mutable_new_state() = std::move(new_s);
            history.pushTransaction(std::move(tx));

            sendAutomationLanesData(tidx, track->automation_lanes,
                                    track->plugins);
            commitTrackDiff(state, tidx);
            sendAck("RESIZE_AUTOMATION_CLIP", true);
          } else {
            sendAck("RESIZE_AUTOMATION_CLIP", false);
          }
        } else {
          sendAck("RESIZE_AUTOMATION_CLIP", false);
        }
      } else {
        sendAck("RESIZE_AUTOMATION_CLIP", false);
      }
      break;
    }
    case pb::commands::AutomationCmd::ACTION_RENAME_CLIP: {
      int lidx = cmd.target().lane_index();
      int clip_idx = cmd.clip_index();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (state.tracks.count(tidx)) {
        auto& track = state.tracks[tidx];
        if (lidx >= 0 && lidx < (int)track->automation_lanes.size()) {
          auto& lane = track->automation_lanes[lidx];
          if (clip_idx >= 0 && clip_idx < (int)lane.clips.size() &&
              lane.clips[clip_idx]) {
            auto& tc = lane.clips[clip_idx];
            if (tc->clip_id == 0) tc->clip_id = state.allocEntityId();
            auto old_s = captureAutomationClipTransformState(
                tidx, track->track_id, lidx, clip_idx, *tc);
            if (tc->clip) {
              tc->clip->name = cmd.clip_name();
            }
            auto new_s = captureAutomationClipTransformState(
                tidx, track->track_id, lidx, clip_idx, *tc);

            pb::history::UndoTransaction tx;
            tx.set_label("Rename Automation Clip");
            tx.set_timestamp_ms(currentTimestampMs());
            auto* op = tx.add_ops()->mutable_clip_transform();
            op->set_clip_id(tc->clip_id);
            *op->mutable_old_state() = std::move(old_s);
            *op->mutable_new_state() = std::move(new_s);
            history.pushTransaction(std::move(tx));

            sendAutomationLanesData(tidx, track->automation_lanes,
                                    track->plugins);
            commitTrackDiff(state, tidx);
            sendAck("RENAME_AUTOMATION_CLIP", true);
          } else {
            sendAck("RENAME_AUTOMATION_CLIP", false);
          }
        } else {
          sendAck("RENAME_AUTOMATION_CLIP", false);
        }
      } else {
        sendAck("RENAME_AUTOMATION_CLIP", false);
      }
      break;
    }
    case pb::commands::AutomationCmd::ACTION_GET_LANES: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (state.tracks.count(tidx)) {
        auto& track = state.tracks[tidx];
        sendAutomationLanesData(tidx, track->automation_lanes, track->plugins);
        sendAck("GET_AUTOMATION_LANES", true);
      } else
        sendAck("GET_AUTOMATION_LANES", false);
      break;
    }
    case pb::commands::AutomationCmd::ACTION_SET_CLIP_AUTOMATION: {
      int pidx = cmd.target().plugin_index();
      int cidx = static_cast<int>(cmd.clip_index());
      uint32_t param_id = cmd.param_id();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      auto it = state.tracks.find(tidx);
      if (it == state.tracks.end() || !it->second || cidx < 0 ||
          cidx >= static_cast<int>(it->second->timeline_clips.size()) ||
          !it->second->timeline_clips[cidx]) {
        sendAck("SET_CLIP_AUTOMATION", false);
        break;
      }
      auto& track = it->second;
      auto& tc = track->timeline_clips[cidx];
      if (tc->clip_id == 0) tc->clip_id = state.allocEntityId();
      pb::core::TimelineClip old_tc_proto = BuildTimelineClipProto(cidx, *tc);

      std::vector<pb::core::AutomationPoint> sorted_pts;
      for (const auto& pt : cmd.points()) {
        pb::core::AutomationPoint p;
        p.set_time_beats(pt.time_beats());
        p.set_value(std::clamp(pt.value(), 0.0f, 1.0f));
        p.set_tension(std::clamp(pt.tension(), -1.0f, 1.0f));
        sorted_pts.push_back(p);
      }
      std::sort(sorted_pts.begin(), sorted_pts.end(),
                [](const pb::core::AutomationPoint& a,
                   const pb::core::AutomationPoint& b) {
                  return a.time_beats() < b.time_beats();
                });

      auto lane_it = std::find_if(
          tc->clip_automation_lanes.begin(), tc->clip_automation_lanes.end(),
          [pidx, param_id](const ClipAutomationLane& l) {
            return l.plugin_idx == pidx && l.param_id == param_id;
          });
      if (sorted_pts.empty()) {
        if (lane_it != tc->clip_automation_lanes.end()) {
          tc->clip_automation_lanes.erase(lane_it);
        }
      } else if (lane_it != tc->clip_automation_lanes.end()) {
        lane_it->points = std::move(sorted_pts);
      } else {
        ClipAutomationLane cal;
        cal.target_track_index =
            cmd.target_track_index() != 0 ? cmd.target_track_index() : -1;
        cal.plugin_idx = pidx;
        cal.plugin_id = track->GetPluginId(static_cast<size_t>(pidx));
        cal.param_id = param_id;
        cal.points = std::move(sorted_pts);
        tc->clip_automation_lanes.push_back(std::move(cal));
      }

      pb::core::TimelineClip new_tc_proto = BuildTimelineClipProto(cidx, *tc);
      pb::history::UndoTransaction tx;
      tx.set_label("Edit Clip Automation");
      tx.set_timestamp_ms(currentTimestampMs());
      // Record as remove-old + insert-new clip entity op so undo/redo restores
      // the exact TimelineClip including its clip_automation_lanes.
      auto* rm_op = tx.add_ops()->mutable_clip_entity();
      rm_op->set_track_index(static_cast<uint32_t>(tidx));
      rm_op->set_track_id(track->track_id);
      rm_op->set_session_slot(-1);
      rm_op->set_lane_index(-1);
      rm_op->set_clip_index(static_cast<uint32_t>(cidx));
      rm_op->set_clip_id(tc->clip_id);
      *rm_op->mutable_old_timeline_clip() = std::move(old_tc_proto);

      auto* add_op = tx.add_ops()->mutable_clip_entity();
      add_op->set_track_index(static_cast<uint32_t>(tidx));
      add_op->set_track_id(track->track_id);
      add_op->set_session_slot(-1);
      add_op->set_lane_index(-1);
      add_op->set_clip_index(static_cast<uint32_t>(cidx));
      add_op->set_clip_id(tc->clip_id);
      *add_op->mutable_new_timeline_clip() = std::move(new_tc_proto);
      history.pushTransaction(std::move(tx));

      commitTrackDiff(state, tidx);
      sendAck("SET_CLIP_AUTOMATION", true);
      break;
    }
    case pb::commands::AutomationCmd::ACTION_SET_PATTERN_AUTOMATION: {
      int pat_idx = static_cast<int>(cmd.pattern_index());
      int pidx = cmd.target().plugin_index();
      uint32_t param_id = cmd.param_id();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      auto pit = std::find_if(state.sequencer_patterns.begin(),
                              state.sequencer_patterns.end(),
                              [pat_idx](const SequencerPattern& p) {
                                return p.pattern_index == pat_idx;
                              });
      if (pit == state.sequencer_patterns.end()) {
        sendAck("SET_PATTERN_AUTOMATION", false);
        break;
      }
      std::vector<pb::core::AutomationPoint> sorted_pts;
      for (const auto& pt : cmd.points()) {
        pb::core::AutomationPoint p;
        p.set_time_beats(pt.time_beats());
        p.set_value(std::clamp(pt.value(), 0.0f, 1.0f));
        p.set_tension(std::clamp(pt.tension(), -1.0f, 1.0f));
        sorted_pts.push_back(p);
      }
      std::sort(sorted_pts.begin(), sorted_pts.end(),
                [](const pb::core::AutomationPoint& a,
                   const pb::core::AutomationPoint& b) {
                  return a.time_beats() < b.time_beats();
                });

      int target_tidx = cmd.target_track_index();
      auto lane_it = std::find_if(
          pit->clip_automation_lanes.begin(), pit->clip_automation_lanes.end(),
          [target_tidx, pidx, param_id](const ClipAutomationLane& l) {
            return l.target_track_index == target_tidx &&
                   l.plugin_idx == pidx && l.param_id == param_id;
          });
      if (sorted_pts.empty()) {
        if (lane_it != pit->clip_automation_lanes.end()) {
          pit->clip_automation_lanes.erase(lane_it);
        }
      } else if (lane_it != pit->clip_automation_lanes.end()) {
        lane_it->points = std::move(sorted_pts);
      } else {
        ClipAutomationLane cal;
        cal.target_track_index = target_tidx;
        cal.plugin_idx = pidx;
        cal.param_id = param_id;
        cal.points = std::move(sorted_pts);
        pit->clip_automation_lanes.push_back(std::move(cal));
      }
      state.bumpRevision();
      sendAck("SET_PATTERN_AUTOMATION", true);
      break;
    }
    default:
      break;
  }
}

}  // namespace hibiki
