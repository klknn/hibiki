#include <google/protobuf/text_format.h>

#include <algorithm>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <string>
#include <thread>

#include "absl/log/log.h"
#include "engine/commands/commands.hpp"
#include "engine/core/freeze.hpp"
#include "engine/core/track.hpp"
#include "engine/ipc/ipc.hpp"
#include "pb/commands.pb.h"
#include "pb/notifications.pb.h"

namespace hibiki {

namespace {

void emitHistoryTreeInfo(const HistoryManager& history) {
  pb::notifications::Notification n;
  auto* hti = n.mutable_history_tree_info();
  hti->set_current_node_id(history.currentNodeId());
  hti->set_root_node_id(history.rootNodeId());
  for (const auto& node : history.nodes()) {
    auto* info = hti->add_nodes();
    info->set_node_id(node.node_id());
    info->set_parent_id(node.parent_id());
    info->set_label(node.label());
    info->set_timestamp_ms(node.timestamp_ms());
    for (uint64_t cid : node.children_ids()) {
      info->add_children_ids(cid);
    }
  }
  std::string data;
  n.SerializeToString(&data);
  sendNotification(reinterpret_cast<const uint8_t*>(data.data()), data.size());
}

}  // namespace

void handleProjectCmd(const pb::commands::ProjectCmd& cmd, ProjectState& state,
                      HistoryManager& history) {
  switch (cmd.action()) {
    case pb::commands::ProjectCmd::ACTION_SAVE: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      // Copy /tmp/hibiki recordings to audio/ subdir next to project file
      std::string project_path = cmd.path();
      std::filesystem::path proj_dir =
          std::filesystem::path(project_path).parent_path();
      if (!proj_dir.empty()) {
        std::error_code dir_ec;
        std::filesystem::create_directories(proj_dir, dir_ec);
      }
      state.project_dir = proj_dir.string();
      std::filesystem::path audio_dir = proj_dir / "audio";
      std::filesystem::path tmp_dir = "/tmp/hibiki";
      if (std::filesystem::exists(tmp_dir)) {
        std::filesystem::create_directories(audio_dir);
        for (auto& [tidx, track] : state.tracks) {
          for (auto& tc : track->timeline_clips) {
            if (!tc || !tc->clip) continue;
            std::string cpath = tc->clip->path;
            if (cpath.find("/tmp/hibiki/") == 0) {
              std::filesystem::path src(cpath);
              std::filesystem::path dst = audio_dir / src.filename();
              std::error_code ec;
              std::filesystem::copy_file(
                  src, dst, std::filesystem::copy_options::overwrite_existing,
                  ec);
              if (!ec) {
                tc->clip->path = dst.string();
              }
            }
          }
        }
      }
      auto save_status = SaveProject(state, project_path);
      if (!save_status.ok()) {
        LOG(ERROR) << "Save failed: " << save_status.message();
      }
      sendAck("SAVE_PROJECT", save_status.ok());
      // Notify GUI of project directory
      {
        pb::notifications::Notification n;
        auto* pi = n.mutable_project_info();
        pi->set_project_dir(state.project_dir);
        std::string data;
        n.SerializeToString(&data);
        sendNotification(reinterpret_cast<const uint8_t*>(data.data()),
                         data.size());
      }
      break;
    }
    case pb::commands::ProjectCmd::ACTION_LOAD: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      auto load_status = LoadProject(state, cmd.path());
      if (load_status.ok()) {
        history.clear();
        state.project_dir =
            std::filesystem::path(cmd.path()).parent_path().string();
        state.bumpRevision();
        SyncProjectToGui(state);
      } else {
        LOG(ERROR) << "Load failed: " << load_status.message();
      }
      sendAck("LOAD_PROJECT", load_status.ok());
      // Notify GUI of project directory
      if (!state.project_dir.empty()) {
        pb::notifications::Notification n;
        auto* pi = n.mutable_project_info();
        pi->set_project_dir(state.project_dir);
        std::string data;
        n.SerializeToString(&data);
        sendNotification(reinterpret_cast<const uint8_t*>(data.data()),
                         data.size());
      }
      break;
    }
    case pb::commands::ProjectCmd::ACTION_BOUNCE: {
      std::string path = cmd.path();
      std::thread([&state, path]() { BounceProject(state, path); }).detach();
      break;
    }
    case pb::commands::ProjectCmd::ACTION_UNDO: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (undoProjectTransaction(state, history)) {
        state.bumpRevision();
        SyncProjectToGui(state);
        sendAck("UNDO", true);
      } else {
        sendAck("UNDO", false);
      }
      break;
    }
    case pb::commands::ProjectCmd::ACTION_REDO: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      int branch_idx = cmd.has_branch_index() ? cmd.branch_index() : -1;
      if (redoProjectTransaction(state, history, branch_idx)) {
        state.bumpRevision();
        SyncProjectToGui(state);
        sendAck("REDO", true);
      } else {
        sendAck("REDO", false);
      }
      break;
    }
    case pb::commands::ProjectCmd::ACTION_LIST_HISTORY: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      emitHistoryTreeInfo(history);
      sendAck("LIST_HISTORY", true);
      break;
    }
    case pb::commands::ProjectCmd::ACTION_SWITCH_HISTORY_NODE: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (switchToProjectHistoryNode(state, history, cmd.target_node_id())) {
        state.bumpRevision();
        SyncProjectToGui(state);
        emitHistoryTreeInfo(history);
        sendAck("SWITCH_HISTORY_NODE", true);
      } else {
        sendAck("SWITCH_HISTORY_NODE", false);
      }
      break;
    }
    case pb::commands::ProjectCmd::ACTION_QUIT: {
      state.quit = true;
      break;
    }
    case pb::commands::ProjectCmd::ACTION_SET_BPM: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      double old_bpm = state.bpm;
      double new_bpm = cmd.bpm();
      if (new_bpm > 0 && !std::isnan(old_bpm) && old_bpm > 0 &&
          old_bpm != new_bpm) {
        pb::history::UndoTransaction tx;
        tx.set_label("Set BPM");
        tx.set_timestamp_ms(currentTimestampMs());
        tx.set_coalesce_key("project:bpm");
        auto* op = tx.add_ops()->mutable_set_track_prop();
        op->set_track_existed_before(true);
        op->set_old_value(static_cast<float>(old_bpm));
        op->set_new_value(static_cast<float>(new_bpm));
        op->mutable_old_state()->set_project_bpm(static_cast<float>(old_bpm));
        op->mutable_new_state()->set_project_bpm(static_cast<float>(new_bpm));
        history.pushTransaction(std::move(tx));

        state.bpm = new_bpm;
        double scale = old_bpm / new_bpm;
        for (auto& [tidx, track] : state.tracks) {
          for (int tc_idx = 0;
               tc_idx < static_cast<int>(track->timeline_clips.size());
               ++tc_idx) {
            auto& tc = track->timeline_clips[tc_idx];
            tc->start_time_sec *= scale;
            if (!tc->clip) continue;
            std::string cname =
                tc->clip->name.empty() ? tc->clip->path : tc->clip->name;
            const size_t last_slash = cname.find_last_of("/\\");
            if (last_slash != std::string::npos) {
              cname = cname.substr(last_slash + 1);
            }
            if (cname.empty()) cname = "New Clip";
            const float dur_gui =
                (tc->duration_beats > 0)
                    ? static_cast<float>(tc->duration_beats * 60.0 / state.bpm)
                    : static_cast<float>(tc->duration_sec);
            const float li_sec =
                (tc->loop_interval_beats > 0)
                    ? static_cast<float>(tc->loop_interval_beats * 60.0 /
                                         state.bpm)
                    : 0.0f;
            sendTimelineClipInfo(
                tidx, tc_idx, cname, tc->clip->path, tc->start_time_sec,
                dur_gui, tc->clip->waveform_summary, tc->clip->is_loop,
                tc->alias_source, li_sec, static_cast<float>(tc->fade_in_sec),
                static_cast<float>(tc->fade_out_sec), tc->muted,
                tc->pattern_index, tc->clip->type == Clip::Type::MIDI);
          }
          for (auto& lane : track->automation_lanes) {
            for (auto& tc : lane.clips) {
              tc->start_time_sec *= scale;
            }
          }
          if (!track->automation_lanes.empty()) {
            sendAutomationLanesData(tidx, track->automation_lanes,
                                    track->plugins);
          }
        }
        state.playhead_pos_sec.store(state.playhead_pos_sec.load() * scale);
        state.record_start_sec.store(state.record_start_sec.load() * scale);
        state.loop_start_sec.store(state.loop_start_sec.load() * scale);
        state.loop_end_sec.store(state.loop_end_sec.load() * scale);

        pb::notifications::StateDiff diff;
        auto* meta = diff.mutable_project_meta();
        meta->set_bpm(static_cast<float>(state.bpm.load()));
        meta->set_loop_start_sec(state.loop_start_sec.load());
        meta->set_loop_end_sec(state.loop_end_sec.load());
        for (const auto& [tidx, track] : state.tracks) {
          if (!track || (track->timeline_clips.empty() &&
                         track->automation_lanes.empty())) {
            continue;
          }
          auto* td = diff.add_track_diffs();
          td->set_track_id(track->track_id);
          td->set_track_index(static_cast<uint32_t>(tidx));
          td->set_removed(false);
          *td->mutable_track() = BuildTrackProto(tidx, *track);
        }
        commitStateDiff(state, std::move(diff));
      } else if (new_bpm > 0 && new_bpm != old_bpm) {
        state.bpm = new_bpm;
        pb::notifications::ProjectMetaDiff meta;
        meta.set_bpm(static_cast<float>(state.bpm.load()));
        commitProjectMetaDiff(state, meta);
      }
      sendAck("SET_BPM", true);
      break;
    }
    case pb::commands::ProjectCmd::ACTION_COLLECT_FILES: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (!cmd.path().empty()) {
        state.project_dir = cmd.path();
      }
      if (state.project_dir.empty()) {
        sendAck("COLLECT_FILES", false);
        break;
      }
      namespace fs = std::filesystem;
      fs::path proj_dir(state.project_dir);
      fs::path audio_dir = proj_dir / "audio";
      fs::path midi_dir = proj_dir / "midi";
      fs::create_directories(audio_dir);
      fs::create_directories(midi_dir);

      int collected = 0;
      auto collectClipPath = [&](std::string& cpath) {
        if (cpath.empty()) return;
        fs::path src(cpath);
        // Skip if already inside project directory
        std::error_code ec;
        auto rel = fs::relative(src, proj_dir, ec);
        if (!ec && !rel.empty() &&
            rel.string().find("..") == std::string::npos) {
          return;  // Already under project dir
        }
        if (!fs::exists(src)) return;

        // Determine target subdir based on extension
        std::string ext = src.extension().string();
        std::transform(ext.begin(), ext.end(), ext.begin(), ::tolower);
        fs::path target_dir;
        if (ext == ".wav" || ext == ".flac" || ext == ".aiff" ||
            ext == ".ogg" || ext == ".mp3") {
          target_dir = audio_dir;
        } else if (ext == ".mid" || ext == ".midi") {
          target_dir = midi_dir;
        } else {
          target_dir = audio_dir;  // Default to audio
        }

        // Avoid name collision with numeric suffix
        fs::path dst = target_dir / src.filename();
        int suffix = 1;
        while (fs::exists(dst)) {
          std::string stem = src.stem().string();
          std::string new_name = stem + "_" + std::to_string(suffix) + ext;
          dst = target_dir / new_name;
          suffix++;
        }

        std::error_code copy_ec;
        fs::copy_file(src, dst, fs::copy_options::overwrite_existing, copy_ec);
        if (!copy_ec) {
          cpath = dst.string();
          collected++;
        }
      };

      for (auto& [tidx, track] : state.tracks) {
        // Timeline clips
        for (auto& tc : track->timeline_clips) {
          if (!tc || !tc->clip) continue;
          collectClipPath(tc->clip->path);
        }
        // Session clips
        for (auto& [cidx, clip] : track->clips) {
          if (!clip) continue;
          collectClipPath(clip->path);
        }
      }

      LOG(INFO) << "Collected " << collected << " files into "
                << proj_dir.string();
      sendAck("COLLECT_FILES", true);
      // Send project info to refresh browser
      {
        pb::notifications::Notification n;
        auto* pi = n.mutable_project_info();
        pi->set_project_dir(state.project_dir);
        std::string data;
        n.SerializeToString(&data);
        sendNotification(reinterpret_cast<const uint8_t*>(data.data()),
                         data.size());
      }
      break;
    }
    case pb::commands::ProjectCmd::ACTION_CLEAR_HISTORY: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      history.clear();
      sendAck("CLEAR_HISTORY", true);
      break;
    }
    case pb::commands::ProjectCmd::ACTION_EXPORT_STEMS: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      StemExportOptions sopts;
      sopts.output_dir = cmd.path();
      sopts.float32 = cmd.export_float32();
      sopts.tail_sec = cmd.tail_sec();
      auto res = ExportStems(state, sopts);
      if (res.ok()) {
        sendBounceFinished(res->master_wav_path, true);
        sendAck("EXPORT_STEMS", true);
      } else {
        LOG(ERROR) << "ExportStems failed: " << res.status().message();
        sendBounceFinished(cmd.path(), false);
        sendAck("EXPORT_STEMS", false);
      }
      break;
    }
    case pb::commands::ProjectCmd::ACTION_SET_TEMPO_MAP: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (cmd.tempo_events_size() > 0) {
        state.tempo_sequence.clearTempoEvents();
        for (const auto& te : cmd.tempo_events()) {
          if (te.bpm() > 0.0) {
            state.tempo_sequence.addTempoEvent(BeatPos(te.beat()), te.bpm(),
                                               te.is_ramp());
          }
        }
        TempoEventData first_ev;
        if (state.tempo_sequence.getTempoEvent(0, first_ev) &&
            first_ev.bpm > 0.0) {
          state.bpm = first_ev.bpm;
        }
      }
      if (cmd.time_sig_events_size() > 0) {
        state.tempo_sequence.clearTimeSigEvents();
        for (const auto& tse : cmd.time_sig_events()) {
          if (tse.num() > 0 && tse.denom() > 0) {
            state.tempo_sequence.addTimeSigEvent(BeatPos(tse.beat()), tse.num(),
                                                 tse.denom());
          }
        }
      }
      state.bumpRevision();
      SyncProjectToGui(state);
      sendAck("SET_TEMPO_MAP", true);
      break;
    }
    default:
      break;
  }
}

void loadConfig(ProjectState& state) {
  std::ifstream in(kConfigFile);
  if (!in.is_open()) {
    LOG(INFO) << "No config file found (" << kConfigFile << "), using defaults";
    return;
  }
  std::string content((std::istreambuf_iterator<char>(in)),
                      std::istreambuf_iterator<char>());
  pb::commands::HibikiConfig config;
  if (!google::protobuf::TextFormat::ParseFromString(content, &config)) {
    LOG(ERROR) << "Failed to parse " << kConfigFile << ", using defaults";
    return;
  }
  // Apply config to state
  state.plugin_host_mode =
      (config.plugin_host_mode() == pb::commands::PLUGIN_HOST_LOCAL_SANDBOX)
          ? PluginHostMode::LOCAL_SANDBOX
          : PluginHostMode::IN_PROCESS;
  state.remote_hosts.clear();
  for (const auto& host : config.remote_hosts()) {
    state.remote_hosts.push_back(host);
  }
  if (config.buffer_latency_ms() > 0) {
    state.buffer_latency_ms = std::max(10, config.buffer_latency_ms());
  }
  state.use_double_precision = config.use_double_precision();
  LOG(INFO) << "Loaded config from " << kConfigFile;
}

void saveConfig(const ProjectState& state) {
  pb::commands::HibikiConfig config;
  config.set_plugin_host_mode(
      (state.plugin_host_mode == PluginHostMode::LOCAL_SANDBOX)
          ? pb::commands::PLUGIN_HOST_LOCAL_SANDBOX
          : pb::commands::PLUGIN_HOST_IN_PROCESS);
  for (const auto& host : state.remote_hosts) {
    config.add_remote_hosts(host);
  }
  config.set_buffer_latency_ms(state.buffer_latency_ms);
  config.set_use_double_precision(state.use_double_precision);

  std::string text;
  google::protobuf::TextFormat::PrintToString(config, &text);
  std::ofstream out(kConfigFile);
  if (out.is_open()) {
    out << text;
    LOG(INFO) << "Saved config to " << kConfigFile;
  } else {
    LOG(ERROR) << "Failed to save config to " << kConfigFile;
  }
}

void handleSetAudioBufferSize(const pb::commands::SetAudioBufferSize& cmd,
                              ProjectState& state) {
  int ms = cmd.buffer_size_ms();
  if (ms < 5) ms = 5;
  if (ms > 2000) ms = 2000;
  state.buffer_latency_ms = ms;
  state.audio_restart_requested.store(true);
  LOG(INFO) << "Audio buffer size set to " << ms << " ms";
  sendAck("SET_AUDIO_BUFFER_SIZE", true);
  saveConfig(state);
}

void handleSetProcessingPrecision(
    const pb::commands::SetProcessingPrecision& cmd, ProjectState& state) {
  state.use_double_precision = cmd.use_double();
  LOG(INFO) << "Processing precision set to "
            << (state.use_double_precision ? "64-bit double" : "32-bit float");
  sendAck("SET_PROCESSING_PRECISION", true);
  saveConfig(state);
}

}  // namespace hibiki
