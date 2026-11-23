#include <algorithm>
#include <cctype>
#include <filesystem>
#include <mutex>
#include <string>
#include <thread>
#include <unordered_set>
#include <vector>

#include "absl/log/log.h"
#include "engine/commands/commands.hpp"
#include "engine/core/track.hpp"
#include "engine/instruments/builtin_drum_machine.hpp"
#include "engine/instruments/builtin_sampler.hpp"
#include "engine/ipc/ipc.hpp"
#include "engine/ipc/tcp.hpp"
#include "engine/plugin/plugin_scanner.hpp"
#include "pb/commands.pb.h"
#include "pb/notifications.pb.h"
#include "pb/plugin_worker.pb.h"

#ifdef _WIN32
#include <winsock2.h>
#else
#include <arpa/inet.h>
#include <netdb.h>
#include <sys/socket.h>
#endif

namespace hibiki {

namespace {
// Convenience: collect all parameter infos into a vector.
std::vector<VstParamInfo> collectParams(const IPlugin& plugin) {
  std::vector<VstParamInfo> params;
  for (int i = 0; i < plugin.getParameterCount(); ++i) {
    VstParamInfo info;
    if (plugin.getParameterInfo(i, info)) params.push_back(info);
  }
  return params;
}

bool endsWithVst3(const std::string& path) {
  if (path.size() <= 5) return false;
  std::string ext = path.substr(path.size() - 5);
  std::transform(ext.begin(), ext.end(), ext.begin(), [](unsigned char c) {
    return static_cast<char>(std::tolower(c));
  });
  return ext == ".vst3";
}

bool isNonBundleDirectory(const std::string& path) {
  if (path.empty() || endsWithVst3(path)) return false;
  std::error_code ec;
  return std::filesystem::is_directory(path, ec);
}

std::string normalizedPathKey(const std::string& path) {
  std::error_code ec;
  auto canon = std::filesystem::weakly_canonical(path, ec);
  if (!ec) return canon.string();
  return std::filesystem::path(path).lexically_normal().string();
}

std::vector<std::string> dedupeBundlePaths(
    const std::vector<std::string>& paths) {
  std::vector<std::string> out;
  std::unordered_set<std::string> seen;
  for (const auto& p : paths) {
    if (seen.insert(normalizedPathKey(p)).second) {
      out.push_back(p);
    }
  }
  return out;
}
}  // namespace

std::vector<std::string> resolvePluginListTargets(
    const pb::commands::PluginCmd& cmd) {
  if (cmd.paths_size() > 0) {
    std::vector<std::string> bundles;
    for (const auto& p : cmd.paths()) {
      if (isNonBundleDirectory(p)) {
        auto expanded = collectVst3Bundles({p});
        bundles.insert(bundles.end(), expanded.begin(), expanded.end());
      } else if (!p.empty()) {
        bundles.push_back(p);
      }
    }
    return dedupeBundlePaths(bundles);
  }
  if (cmd.path().empty()) {
    auto dirs = Vst3Plugin::getDefaultVst3Dirs();
    std::error_code ec;
    if (std::filesystem::is_directory("testdata", ec)) {
      dirs.push_back("testdata");
    }
    return collectVst3Bundles(dirs);
  }
  if (isNonBundleDirectory(cmd.path())) {
    return collectVst3Bundles({cmd.path()});
  }
  return {cmd.path()};
}

void handlePluginCmd(const pb::commands::PluginCmd& cmd, ProjectState& state,
                     HistoryManager& history) {
  int tidx = cmd.target().track_index();
  switch (cmd.action()) {
    case pb::commands::PluginCmd::ACTION_LOAD: {
      std::string vpath = cmd.path();
      int pidx = cmd.target().plugin_index();
      double sr = state.sample_rate.load();
      if (std::isnan(sr) || sr <= 0.0) sr = 44100.0;
      PluginHostMode host_mode = PluginHostMode::IN_PROCESS;
      {
        std::lock_guard<std::mutex> lock(state.tracks_mutex);
        host_mode = state.plugin_host_mode;
      }
      LOG(INFO) << "BACKEND: Loading plugin: " << vpath;
      sendLog("Loading plugin: " + vpath + " ...");
      auto loaded_plugin = Track::CreateAndLoadPlugin(
          vpath, pidx, tidx, sr, host_mode, cmd.remote_host());

      // Displaced plugin must be destroyed OUTSIDE tracks_mutex to avoid
      // blocking the audio thread during VST3 teardown (editor thread join,
      // COM release, etc.)
      std::unique_ptr<IPlugin> displaced;
      {
        std::lock_guard<std::mutex> lock(state.tracks_mutex);
        if (!loaded_plugin) {
          sendLog("Failed to load plugin: " + vpath);
        } else {
          const bool track_existed =
              state.tracks.count(tidx) > 0 && state.tracks[tidx] != nullptr;
          auto track = GetOrCreateTrack(state, tidx);

          pb::history::UndoTransaction tx;
          tx.set_label("Load Plugin " + loaded_plugin->getName());
          tx.set_timestamp_ms(currentTimestampMs());
          if (!track_existed) {
            auto* top = tx.add_ops()->mutable_track_entity();
            top->set_track_index(static_cast<uint32_t>(tidx));
            top->set_track_id(track->track_id);
            top->set_existed_before(false);
            top->set_exists_after(true);
            top->set_lane_index(-1);
          }

          // Capture any session audio clips that will be cleared by instrument
          // exclusivity rule, and any existing instrument that will be
          // displaced
          bool has_old_inst = false;
          pb::core::Plugin old_inst_proto;
          bool old_inst_bp = false;
          float old_inst_mix = 1.0f;
          if (loaded_plugin->isInstrument()) {
            for (const auto& [slot, clip] : track->clips) {
              if (clip && clip->type == Clip::Type::AUDIO) {
                auto* cop = tx.add_ops()->mutable_clip_entity();
                cop->set_track_index(static_cast<uint32_t>(tidx));
                cop->set_track_id(track->track_id);
                cop->set_session_slot(slot);
                cop->set_lane_index(-1);
                *cop->mutable_old_session_clip() = BuildSessionClipProto(*clip);
              }
            }
            for (size_t i = 0; i < track->plugins.size(); ++i) {
              if (track->plugins[i] && track->plugins[i]->isInstrument()) {
                has_old_inst = true;
                old_inst_proto = BuildPluginProto(*track, i);
                old_inst_bp =
                    track->plugin_bypass.count(static_cast<int>(i)) > 0 &&
                    track->plugin_bypass[static_cast<int>(i)];
                old_inst_mix = track->GetPluginMix(static_cast<int>(i));
                break;
              }
            }
          }

          auto result = track->InsertLoadedPlugin(std::move(loaded_plugin));
          displaced = std::move(result.displaced);
          int target_idx = result.index;
          if (target_idx != -1) {
            track->SetPluginId(static_cast<size_t>(target_idx),
                               state.allocEntityId());
            auto& plugin = track->plugins[target_idx];
            bool bp = track->plugin_bypass.count(target_idx) > 0;

            auto* pop = tx.add_ops()->mutable_plugin_entity();
            pop->set_op_type(
                pb::history::PluginEntityDelta::OP_INSERT_OR_REPLACE);
            pop->set_track_index(static_cast<uint32_t>(tidx));
            pop->set_track_id(track->track_id);
            pop->set_plugin_index(static_cast<uint32_t>(target_idx));
            pop->set_plugin_id(
                track->GetPluginId(static_cast<size_t>(target_idx)));
            if (has_old_inst) {
              *pop->mutable_old_plugin() = std::move(old_inst_proto);
              pop->set_old_bypassed(old_inst_bp);
              pop->set_old_mix(old_inst_mix);
            }
            *pop->mutable_new_plugin() =
                BuildPluginProto(*track, static_cast<size_t>(target_idx));
            pop->set_new_bypassed(bp);
            pop->set_new_mix(track->GetPluginMix(target_idx));
            history.pushTransaction(std::move(tx));

            const auto params = collectParams(*plugin);
            sendParamList(tidx, target_idx, plugin->getName(),
                          plugin->isInstrument(), params, bp,
                          track->GetPluginMix(target_idx));
            // Push all current param values to UI so knobs reflect
            // the state set during load() (e.g. DX7 preset import).
            for (const auto& info : params) {
              sendParamValueChange(
                  tidx, target_idx, info.id,
                  static_cast<float>(plugin->getParameterValue(info.id)));
            }
            if (auto* dm = dynamic_cast<BuiltinDrumMachine*>(plugin.get())) {
              dm->sendAllPadStates();
            }
            // If instrument was inserted at front, re-send param lists for all
            // shifted effect plugins so Java panel indices stay in sync.
            if (plugin->isInstrument() && !displaced) {
              for (int i = 0; i < (int)track->plugins.size(); ++i) {
                if (i == target_idx) continue;
                auto& p = track->plugins[i];
                bool pbp = track->plugin_bypass.count(i) > 0;
                sendParamList(tidx, i, p->getName(), p->isInstrument(),
                              collectParams(*p), pbp, track->GetPluginMix(i));
              }
            }
            commitTrackDiff(state, tidx);
          } else {
            sendLog("Failed to load plugin: " + vpath);
          }
        }
      }
      // `displaced` destroyed here, outside the mutex
      break;
    }
    case pb::commands::PluginCmd::ACTION_REMOVE: {
      int pidx = cmd.target().plugin_index();
      std::unique_ptr<IPlugin> removed;
      {
        std::lock_guard<std::mutex> lock(state.tracks_mutex);
        auto it = state.tracks.find(tidx);
        if (it != state.tracks.end() && it->second && pidx >= 0 &&
            pidx < static_cast<int>(it->second->plugins.size())) {
          auto* track = it->second.get();
          pb::core::Plugin old_plug_proto =
              BuildPluginProto(*track, static_cast<size_t>(pidx));
          bool old_bp = track->plugin_bypass.count(pidx) > 0 &&
                        track->plugin_bypass[pidx];
          float old_mix = track->GetPluginMix(pidx);

          removed = track->RemovePlugin(pidx);
          sendAck("REMOVE_PLUGIN", removed != nullptr);
          if (removed) {
            pb::history::UndoTransaction tx;
            tx.set_label("Remove Plugin " + removed->getName());
            tx.set_timestamp_ms(currentTimestampMs());
            auto* pop = tx.add_ops()->mutable_plugin_entity();
            pop->set_op_type(pb::history::PluginEntityDelta::OP_REMOVE);
            pop->set_track_index(static_cast<uint32_t>(tidx));
            pop->set_track_id(track->track_id);
            pop->set_plugin_index(static_cast<uint32_t>(pidx));
            pop->set_plugin_id(old_plug_proto.plugin_id());
            *pop->mutable_old_plugin() = std::move(old_plug_proto);
            pop->set_old_bypassed(old_bp);
            pop->set_old_mix(old_mix);
            history.pushTransaction(std::move(tx));

            // If we removed an instrument, close MIDI input so track
            // becomes a pure audio/effects track.
            if (removed->isInstrument()) {
              track->midi_input_device.reset();
            }
            // Notify Java: send empty param list for removed index
            sendParamList(tidx, pidx, "", false, {});
            // Re-send param lists for all remaining plugins at their new
            // indices
            for (int i = 0; i < (int)track->plugins.size(); ++i) {
              auto& p = track->plugins[i];
              bool pbp = track->plugin_bypass.count(i) > 0;
              sendParamList(tidx, i, p->getName(), p->isInstrument(),
                            collectParams(*p), pbp, track->GetPluginMix(i));
            }
            commitTrackDiff(state, tidx);
          }
        } else {
          sendAck("REMOVE_PLUGIN", false);
        }
      }
      // `removed` destroyed here, outside the mutex
      break;
    }
    case pb::commands::PluginCmd::ACTION_SHOW_GUI: {
      int pidx = cmd.target().plugin_index();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (state.tracks.count(tidx)) {
        auto& plugins = state.tracks[tidx]->plugins;
        if (pidx >= 0 && pidx < (int)plugins.size()) {
          plugins[pidx]->showEditor();
          sendAck("SHOW_PLUGIN_GUI", true);
        } else
          sendAck("SHOW_PLUGIN_GUI", false);
      } else
        sendAck("SHOW_PLUGIN_GUI", false);
      break;
    }
    case pb::commands::PluginCmd::ACTION_SET_PARAM: {
      int pidx = cmd.target().plugin_index();
      uint32_t param_id = cmd.param_id();
      float value = cmd.param_value();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (state.tracks.count(tidx)) {
        auto& track = state.tracks[tidx];
        auto& plugins = track->plugins;
        if (pidx >= 0 && pidx < (int)plugins.size() && plugins[pidx]) {
          float old_val =
              static_cast<float>(plugins[pidx]->getParameterValue(param_id));
          plugins[pidx]->setParameterValue(param_id, value);
          track->setBaseParam(pidx, param_id, value);
          float new_val =
              static_cast<float>(plugins[pidx]->getParameterValue(param_id));

          pb::history::UndoTransaction tx;
          tx.set_label(plugins[pidx]->getName() + " Param " +
                       std::to_string(param_id));
          tx.set_timestamp_ms(currentTimestampMs());
          tx.set_coalesce_key("param:" + std::to_string(tidx) + ":" +
                              std::to_string(pidx) + ":" +
                              std::to_string(param_id));
          auto* op = tx.add_ops()->mutable_set_plugin_param();
          op->set_track_index(static_cast<uint32_t>(tidx));
          op->set_track_id(track->track_id);
          op->set_plugin_index(static_cast<uint32_t>(pidx));
          op->set_plugin_id(track->GetPluginId(static_cast<size_t>(pidx)));
          op->set_param_id(param_id);
          op->set_old_value(old_val);
          op->set_new_value(new_val);
          history.pushTransaction(std::move(tx));

          sendParamValueChange(tidx, pidx, param_id, new_val);
          commitPluginParamDiff(state, tidx, pidx, param_id, new_val);
        }
      }
      break;
    }
    case pb::commands::PluginCmd::ACTION_LIST: {
      pb::commands::PluginCmd cmd_copy = cmd;
      const bool single_bundle = cmd_copy.paths_size() == 0 &&
                                 !cmd_copy.path().empty() &&
                                 !isNonBundleDirectory(cmd_copy.path());
      std::thread([cmd_copy = std::move(cmd_copy), single_bundle]() {
        if (single_bundle) {
          const std::string& path = cmd_copy.path();
          sendPluginList(path, Vst3Plugin::listPluginsIsolated(path));
          return;
        }
        auto bundles = resolvePluginListTargets(cmd_copy);
        scanBundlesParallel(bundles, Vst3Plugin::listPluginsIsolated,
                            [](const std::string& path,
                               const std::vector<PluginDescription>& plugins) {
                              sendPluginList(path, plugins);
                            });
      }).detach();
      break;
    }
    case pb::commands::PluginCmd::ACTION_GET_EDITOR_FRAME: {
      int pidx = cmd.target().plugin_index();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (state.tracks.count(tidx)) {
        auto& plugins = state.tracks[tidx]->plugins;
        if (pidx >= 0 && pidx < (int)plugins.size()) {
          std::vector<uint8_t> rgba;
          int w = 0, h = 0;
          if (plugins[pidx]->captureEditorFrame(rgba, w, h)) {
            sendEditorFrameData(tidx, pidx, w, h, rgba);
          }
        }
      }
      break;
    }
    case pb::commands::PluginCmd::ACTION_SEND_EDITOR_INPUT: {
      int pidx = cmd.target().plugin_index();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (state.tracks.count(tidx)) {
        auto& plugins = state.tracks[tidx]->plugins;
        if (pidx >= 0 && pidx < (int)plugins.size()) {
          plugins[pidx]->sendEditorInput(cmd.input_type(), cmd.input_x(),
                                         cmd.input_y(), cmd.input_button(),
                                         cmd.input_key(), cmd.input_delta());
        }
      }
      break;
    }
    case pb::commands::PluginCmd::ACTION_STOP_GUI: {
      int pidx = cmd.target().plugin_index();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (state.tracks.count(tidx)) {
        auto& plugins = state.tracks[tidx]->plugins;
        if (pidx >= 0 && pidx < (int)plugins.size()) {
          plugins[pidx]->stopEditor();
          sendAck("STOP_PLUGIN_GUI", true);
        } else
          sendAck("STOP_PLUGIN_GUI", false);
      } else
        sendAck("STOP_PLUGIN_GUI", false);
      break;
    }
    case pb::commands::PluginCmd::ACTION_LOAD_SAMPLE: {
      int pidx = cmd.target().plugin_index();
      std::string sample_path = cmd.sample_path();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (state.tracks.count(tidx)) {
        auto& plugins = state.tracks[tidx]->plugins;
        if (pidx >= 0 && pidx < (int)plugins.size()) {
          auto* sampler = dynamic_cast<BuiltinSampler*>(plugins[pidx].get());
          if (sampler && sampler->loadSample(sample_path)) {
            pb::notifications::Notification notification;
            auto* sd = notification.mutable_plugin_sample_data();
            sd->set_track_index(tidx);
            sd->set_plugin_index(pidx);
            for (float v : sampler->getWaveformSummary()) {
              sd->add_waveform(v);
            }
            auto slash = sample_path.rfind('/');
            sd->set_sample_name(slash != std::string::npos
                                    ? sample_path.substr(slash + 1)
                                    : sample_path);
            sd->set_sample_duration_sec(sampler->getSampleDurationSec());
            std::string data;
            notification.SerializeToString(&data);
            sendNotification(reinterpret_cast<const uint8_t*>(data.data()),
                             data.size());
            commitTrackDiff(state, tidx);
            sendAck("LOAD_SAMPLE", true);
          } else {
            sendAck("LOAD_SAMPLE", false);
          }
        } else {
          sendAck("LOAD_SAMPLE", false);
        }
      } else {
        sendAck("LOAD_SAMPLE", false);
      }
      break;
    }
    case pb::commands::PluginCmd::ACTION_SET_SIDECHAIN: {
      int pidx = cmd.target().plugin_index();
      int sc_tidx = cmd.sidechain_track_index();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (state.tracks.count(tidx)) {
        auto& track = state.tracks[tidx];
        auto sc_it = track->plugin_sidechain.find(pidx);
        int old_sc = (sc_it != track->plugin_sidechain.end())
                         ? sc_it->second.source_track_index
                         : -1;
        if (sc_tidx < 0) {
          track->plugin_sidechain.erase(pidx);
        } else {
          track->plugin_sidechain[pidx] = {sc_tidx};
        }

        pb::history::UndoTransaction tx;
        tx.set_label("Set Plugin Sidechain");
        tx.set_timestamp_ms(currentTimestampMs());
        auto* op = tx.add_ops()->mutable_set_track_prop();
        op->set_track_index(static_cast<uint32_t>(tidx));
        op->set_track_id(track->track_id);
        op->set_track_existed_before(true);
        op->mutable_old_state()->set_plugin_index(static_cast<uint32_t>(pidx));
        op->mutable_old_state()->set_plugin_sidechain_track_index(old_sc);
        op->mutable_new_state()->set_plugin_index(static_cast<uint32_t>(pidx));
        op->mutable_new_state()->set_plugin_sidechain_track_index(sc_tidx);
        history.pushTransaction(std::move(tx));

        commitTrackDiff(state, tidx);
        sendAck("SET_SIDECHAIN", true);
      } else {
        sendAck("SET_SIDECHAIN", false);
      }
      break;
    }
    case pb::commands::PluginCmd::ACTION_SET_MIDI_SOURCE: {
      int pidx = cmd.target().plugin_index();
      int midi_tidx = cmd.midi_source_track_index();
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (state.tracks.count(tidx)) {
        auto& track = state.tracks[tidx];
        auto ms_it = track->plugin_midi_source.find(pidx);
        int old_ms =
            (ms_it != track->plugin_midi_source.end()) ? ms_it->second : -1;
        if (midi_tidx < 0) {
          track->plugin_midi_source.erase(pidx);
        } else {
          track->plugin_midi_source[pidx] = midi_tidx;
        }

        pb::history::UndoTransaction tx;
        tx.set_label("Set Plugin MIDI Source");
        tx.set_timestamp_ms(currentTimestampMs());
        auto* op = tx.add_ops()->mutable_set_track_prop();
        op->set_track_index(static_cast<uint32_t>(tidx));
        op->set_track_id(track->track_id);
        op->set_track_existed_before(true);
        op->mutable_old_state()->set_plugin_index(static_cast<uint32_t>(pidx));
        op->mutable_old_state()->set_plugin_midi_source_track_index(old_ms);
        op->mutable_new_state()->set_plugin_index(static_cast<uint32_t>(pidx));
        op->mutable_new_state()->set_plugin_midi_source_track_index(midi_tidx);
        history.pushTransaction(std::move(tx));

        commitTrackDiff(state, tidx);
        sendAck("SET_MIDI_SOURCE", true);
      } else {
        sendAck("SET_MIDI_SOURCE", false);
      }
      break;
    }
    case pb::commands::PluginCmd::ACTION_SET_BYPASS: {
      int pidx = cmd.target().plugin_index();
      bool bypassed = !cmd.flag();  // flag=true means "on", so bypassed = !on
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      if (state.tracks.count(tidx)) {
        auto& track = state.tracks[tidx];
        bool old_bypassed =
            track->plugin_bypass.count(pidx) > 0 && track->plugin_bypass[pidx];
        if (bypassed) {
          track->plugin_bypass[pidx] = true;
        } else {
          track->plugin_bypass.erase(pidx);
        }

        pb::history::UndoTransaction tx;
        tx.set_label("Set Plugin Bypass");
        tx.set_timestamp_ms(currentTimestampMs());
        auto* op = tx.add_ops()->mutable_set_track_prop();
        op->set_track_index(static_cast<uint32_t>(tidx));
        op->set_track_id(track->track_id);
        op->set_track_existed_before(true);
        op->mutable_old_state()->set_plugin_index(static_cast<uint32_t>(pidx));
        op->mutable_old_state()->set_plugin_bypassed(old_bypassed);
        op->mutable_new_state()->set_plugin_index(static_cast<uint32_t>(pidx));
        op->mutable_new_state()->set_plugin_bypassed(bypassed);
        history.pushTransaction(std::move(tx));

        LOG(INFO) << "Plugin " << pidx << " on track " << tidx
                  << (bypassed ? " bypassed" : " enabled");
        commitTrackDiff(state, tidx);
        sendAck("SET_PLUGIN_BYPASS", true);
      } else {
        sendAck("SET_PLUGIN_BYPASS", false);
      }
      break;
    }
    case pb::commands::PluginCmd::ACTION_REORDER_PLUGIN: {
      int from_idx = cmd.target().plugin_index();
      int to_idx = cmd.target_plugin_index();
      {
        std::lock_guard<std::mutex> lock(state.tracks_mutex);
        auto it = state.tracks.find(tidx);
        if (it != state.tracks.end() && it->second) {
          auto* track = it->second.get();
          int n = static_cast<int>(track->plugins.size());
          if (from_idx >= 0 && from_idx < n && to_idx >= 0 && to_idx < n &&
              from_idx != to_idx) {
            uint64_t moved_pid =
                track->GetPluginId(static_cast<size_t>(from_idx));
            track->ReorderPlugin(from_idx, to_idx);

            pb::history::UndoTransaction tx;
            tx.set_label("Reorder Plugin");
            tx.set_timestamp_ms(currentTimestampMs());
            auto* pop = tx.add_ops()->mutable_plugin_entity();
            pop->set_op_type(pb::history::PluginEntityDelta::OP_REORDER);
            pop->set_track_index(static_cast<uint32_t>(tidx));
            pop->set_track_id(track->track_id);
            pop->set_plugin_index(static_cast<uint32_t>(from_idx));
            pop->set_target_plugin_index(static_cast<uint32_t>(to_idx));
            pop->set_plugin_id(moved_pid);
            history.pushTransaction(std::move(tx));

            // Re-send param lists for all plugins at their new indices
            for (int i = 0; i < (int)track->plugins.size(); ++i) {
              auto& p = track->plugins[i];
              bool pbp = track->plugin_bypass.count(i) > 0;
              sendParamList(tidx, i, p->getName(), p->isInstrument(),
                            collectParams(*p), pbp, track->GetPluginMix(i));
            }
            commitTrackDiff(state, tidx);
          }
        }
      }
      LOG(INFO) << "Reordered plugin on track " << tidx << ": " << from_idx
                << " -> " << to_idx;
      sendAck("REORDER_PLUGIN", true);
      break;
    }
    case pb::commands::PluginCmd::ACTION_SET_MIX: {
      int pidx = cmd.target().plugin_index();
      float mix = std::max(0.0f, std::min(1.0f, cmd.param_value()));
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      bool existed_before =
          state.tracks.count(tidx) > 0 && state.tracks[tidx] != nullptr;
      auto track = GetOrCreateTrack(state, tidx);
      float old_mix = track->GetPluginMix(pidx);
      track->plugin_mix[pidx] = mix;

      pb::history::UndoTransaction tx;
      tx.set_label("Set Plugin Mix");
      tx.set_timestamp_ms(currentTimestampMs());
      tx.set_coalesce_key("plugin_mix:" + std::to_string(tidx) + ":" +
                          std::to_string(pidx));
      auto* op = tx.add_ops()->mutable_set_track_prop();
      op->set_track_index(static_cast<uint32_t>(tidx));
      op->set_track_id(track->track_id);
      op->set_track_existed_before(existed_before);
      op->set_old_value(old_mix);
      op->set_new_value(mix);
      op->mutable_old_state()->set_plugin_index(static_cast<uint32_t>(pidx));
      op->mutable_old_state()->set_plugin_mix(old_mix);
      op->mutable_new_state()->set_plugin_index(static_cast<uint32_t>(pidx));
      op->mutable_new_state()->set_plugin_mix(mix);
      history.pushTransaction(std::move(tx));

      commitTrackDiff(state, tidx);
      sendAck("SET_PLUGIN_MIX", true);
      break;
    }
    default:
      break;
  }
}

void handleSetPluginHostMode(const pb::commands::SetPluginHostMode& cmd,
                             ProjectState& state) {
  switch (cmd.mode()) {
    case pb::commands::PLUGIN_HOST_LOCAL_SANDBOX:
      state.plugin_host_mode = PluginHostMode::LOCAL_SANDBOX;
      break;
    case pb::commands::PLUGIN_HOST_IN_PROCESS:
    default:
      state.plugin_host_mode = PluginHostMode::IN_PROCESS;
      break;
  }
  // Always update remote hosts list (independent of local mode)
  state.remote_hosts.clear();
  for (const auto& host : cmd.remote_hosts()) {
    state.remote_hosts.push_back(host);
  }
  sendAck("SET_PLUGIN_HOST_MODE", true);
  saveConfig(state);
}

void handleScanRemotePlugins(const pb::commands::ScanRemotePlugins& cmd) {
  // Query each remote daemon for its plugin list in parallel.
  for (const auto& host_port : cmd.remote_hosts()) {
    std::string hp = host_port;
    std::thread([hp]() {
      std::string host = hp;
      int port = 9100;
      auto colon = hp.rfind(':');
      if (colon != std::string::npos) {
        host = hp.substr(0, colon);
        port = std::stoi(hp.substr(colon + 1));
      }

      tcp_init();

      socket_t fd = socket(AF_INET, SOCK_STREAM, 0);
      if (fd == INVALID_SOCK) {
        LOG(ERROR) << "ScanRemote: socket() failed for " << hp;
        return;
      }

      struct sockaddr_in addr;
      memset(&addr, 0, sizeof(addr));
      addr.sin_family = AF_INET;
      addr.sin_port = htons(port);

      // Resolve hostname
      struct hostent* he = gethostbyname(host.c_str());
      if (!he) {
        LOG(INFO) << "ScanRemote: cannot resolve " << host;
        tcp_close(fd);
        return;
      }
      memcpy(&addr.sin_addr, he->h_addr_list[0], he->h_length);

      if (connect(fd, (struct sockaddr*)&addr, sizeof(addr)) < 0) {
        LOG(ERROR) << "ScanRemote: connect failed for " << hp;
        tcp_close(fd);
        return;
      }

      // Helper: length-prefixed send/recv
      auto tcpSend = [&](const std::string& data) -> bool {
        uint32_t size = static_cast<uint32_t>(data.size());
        const uint8_t* p = reinterpret_cast<const uint8_t*>(&size);
        size_t rem = sizeof(size);
        while (rem > 0) {
          int n = tcp_send(fd, p, rem);
          if (n <= 0) return false;
          p += n;
          rem -= n;
        }
        p = reinterpret_cast<const uint8_t*>(data.data());
        rem = data.size();
        while (rem > 0) {
          int n = tcp_send(fd, p, rem);
          if (n <= 0) return false;
          p += n;
          rem -= n;
        }
        return true;
      };

      auto tcpRecv = [&](std::string& out) -> bool {
        uint32_t size = 0;
        uint8_t* p = reinterpret_cast<uint8_t*>(&size);
        size_t rem = sizeof(size);
        while (rem > 0) {
          int n = tcp_recv(fd, p, rem);
          if (n <= 0) return false;
          p += n;
          rem -= n;
        }
        if (size > 4 * 1024 * 1024) return false;
        out.resize(size);
        p = reinterpret_cast<uint8_t*>(out.data());
        rem = size;
        while (rem > 0) {
          int n = tcp_recv(fd, p, rem);
          if (n <= 0) return false;
          p += n;
          rem -= n;
        }
        return true;
      };

      // Send ListPlugins request
      pb::worker::WorkerRequest req;
      auto* lp = req.mutable_list_plugins();
      lp->set_search_path("/");  // daemon scans its local paths

      std::string req_data;
      req.SerializeToString(&req_data);
      if (!tcpSend(req_data)) {
        LOG(ERROR) << "ScanRemote: send failed for " << hp;
        tcp_close(fd);
        return;
      }

      // Read streamed plugin chunks until is_complete=true
      int total_plugins = 0;
      while (true) {
        std::string resp_data;
        if (!tcpRecv(resp_data)) {
          LOG(ERROR) << "ScanRemote: recv failed for " << hp;
          break;
        }

        pb::worker::WorkerResponse resp;
        if (!resp.ParseFromString(resp_data) ||
            resp.result_case() !=
                pb::worker::WorkerResponse::kListPluginsResult) {
          LOG(INFO) << "ScanRemote: bad response from " << hp;
          break;
        }

        const auto& chunk = resp.list_plugins_result();

        // Forward this chunk as a notification (even if empty)
        if (chunk.plugins_size() > 0) {
          pb::notifications::PluginListResponse plr;
          plr.set_path("/");
          plr.set_remote_host(hp);
          for (const auto& pi : chunk.plugins()) {
            auto* pd = plr.add_plugins();
            pd->set_index(pi.plugin_index());
            pd->set_name(pi.name());
            pd->set_vendor("");  // worker proto doesn't have vendor
            pd->set_path(pi.path());
          }
          total_plugins += chunk.plugins_size();

          pb::notifications::Notification notif;
          *notif.mutable_plugin_list() = plr;
          std::string notif_data;
          notif.SerializeToString(&notif_data);
          sendNotification(reinterpret_cast<const uint8_t*>(notif_data.data()),
                           notif_data.size());
        }

        if (chunk.is_complete()) break;
      }

      LOG(INFO) << "ScanRemote: found " << total_plugins << " plugins on "
                << hp;

      // Send shutdown to be polite, then close
      pb::worker::WorkerRequest shutdown_req;
      shutdown_req.mutable_shutdown();
      std::string sd;
      shutdown_req.SerializeToString(&sd);
      tcpSend(sd);
      tcp_close(fd);
    }).detach();
  }
  sendAck("SCAN_REMOTE_PLUGINS", true);
}

void handleDrumPadCmd(const pb::commands::DrumPadCmd& cmd,
                      ProjectState& state) {
  int tidx = cmd.track_index();
  int pidx = cmd.plugin_index();
  int pad_idx = cmd.pad_index();

  std::lock_guard<std::mutex> lock(state.tracks_mutex);
  if (!state.tracks.count(tidx)) {
    sendAck("DRUM_PAD_CMD", false);
    return;
  }

  auto& plugins = state.tracks[tidx]->plugins;
  if (pidx < 0 || pidx >= (int)plugins.size()) {
    sendAck("DRUM_PAD_CMD", false);
    return;
  }

  auto* dm = dynamic_cast<BuiltinDrumMachine*>(plugins[pidx].get());
  if (!dm) {
    sendAck("DRUM_PAD_CMD", false);
    return;
  }

  absl::Status status = absl::OkStatus();
  switch (cmd.action()) {
    case pb::commands::DrumPadCmd::ACTION_LOAD_PLUGIN:
      if (cmd.target_effect()) {
        status =
            dm->loadPadEffect(pad_idx, cmd.effect_index(), cmd.plugin_path());
      } else {
        status = dm->loadPadPlugin(pad_idx, cmd.plugin_path());
      }
      break;
    case pb::commands::DrumPadCmd::ACTION_REMOVE_PLUGIN:
      if (cmd.target_effect()) {
        status = dm->removePadEffect(pad_idx, cmd.effect_index());
      } else {
        status = dm->removePadPlugin(pad_idx);
      }
      break;
    case pb::commands::DrumPadCmd::ACTION_SET_PARAM:
      status = dm->setPadParam(pad_idx, cmd.param_id(), cmd.param_value(),
                               cmd.target_effect(), cmd.effect_index());
      break;
    case pb::commands::DrumPadCmd::ACTION_LOAD_SAMPLE:
      status = dm->loadPadSample(pad_idx, cmd.sample_path());
      break;
    case pb::commands::DrumPadCmd::ACTION_SET_VOLUME:
      dm->setPadVolume(pad_idx, cmd.param_value());
      break;
    case pb::commands::DrumPadCmd::ACTION_SET_PAN:
      dm->setPadPan(pad_idx, cmd.param_value());
      break;
    case pb::commands::DrumPadCmd::ACTION_SET_MUTE:
      dm->setPadMute(pad_idx, cmd.param_value() >= 0.5f);
      break;
    case pb::commands::DrumPadCmd::ACTION_SET_SOLO:
      dm->setPadSolo(pad_idx, cmd.param_value() >= 0.5f);
      break;
    case pb::commands::DrumPadCmd::ACTION_SET_TRIGGER_NOTE:
      dm->setPadTriggerNote(pad_idx, cmd.trigger_note());
      break;
    case pb::commands::DrumPadCmd::ACTION_SHOW_GUI:
      status =
          dm->showPadEditor(pad_idx, cmd.target_effect(), cmd.effect_index());
      break;
    default:
      status = absl::InvalidArgumentError("Unknown drum pad action");
      break;
  }

  if (!status.ok()) {
    LOG(ERROR) << "Drum pad command failed: " << status.message();
    sendAck("DRUM_PAD_CMD", false);
  } else {
    if (cmd.action() != pb::commands::DrumPadCmd::ACTION_SHOW_GUI) {
      commitTrackDiff(state, tidx);
    }
    sendAck("DRUM_PAD_CMD", true);
  }
}

namespace {

void snapshotTrackMidiEffects(const Track& track,
                              pb::history::TrackPropState* prop) {
  prop->set_update_midi_effects(true);
  prop->clear_midi_effects();
  for (size_t i = 0; i < track.midi_effects.size(); ++i) {
    const auto& slot = track.midi_effects[i];
    if (!slot.effect) continue;
    auto* ms = prop->add_midi_effects();
    ms->set_index(static_cast<uint32_t>(i));
    ms->set_path(slot.effect->getPath());
    ms->set_name(slot.effect->getName());
    ms->set_bypassed(slot.bypassed);
    ms->set_effect_id(slot.effect_id);
    const int nparams = slot.effect->getParameterCount();
    for (int p = 0; p < nparams; ++p) {
      VstParamInfo info;
      if (slot.effect->getParameterInfo(p, info)) {
        auto* param = ms->add_params();
        param->set_id(info.id);
        param->set_name(info.name);
        param->set_default_value(static_cast<float>(info.defaultValue));
        param->set_current_value(
            static_cast<float>(slot.effect->getParameterValue(info.id)));
      }
    }
  }
}

}  // namespace

void handleMidiFxCmd(const pb::commands::MidiFxCmd& cmd, ProjectState& state,
                     HistoryManager& history) {
  int tidx = cmd.target().track_index();
  std::lock_guard<std::mutex> lock(state.tracks_mutex);
  const bool existed_before = state.tracks.count(tidx) > 0;
  auto* track = GetOrCreateTrack(state, tidx);

  pb::history::UndoTransaction tx;
  tx.set_timestamp_ms(currentTimestampMs());
  auto* op = tx.add_ops()->mutable_set_track_prop();
  op->set_track_index(static_cast<uint32_t>(tidx));
  op->set_track_id(track->track_id);
  op->set_track_existed_before(existed_before);
  snapshotTrackMidiEffects(*track, op->mutable_old_state());

  bool ok = false;
  switch (cmd.action()) {
    case pb::commands::MidiFxCmd::ACTION_ADD: {
      tx.set_label("Add MIDI Effect");
      auto fx = CreateBuiltinMidiEffect(cmd.path());
      if (fx) {
        Track::MidiEffectSlot slot;
        slot.effect = std::move(fx);
        slot.effect_id = state.allocEntityId();
        slot.bypassed = false;
        track->midi_effects.push_back(std::move(slot));
        ok = true;
      }
      break;
    }
    case pb::commands::MidiFxCmd::ACTION_REMOVE: {
      tx.set_label("Remove MIDI Effect");
      const int idx = static_cast<int>(cmd.target().plugin_index());
      if (idx >= 0 && idx < static_cast<int>(track->midi_effects.size())) {
        track->midi_effects.erase(track->midi_effects.begin() + idx);
        ok = true;
      }
      break;
    }
    case pb::commands::MidiFxCmd::ACTION_SET_BYPASS: {
      tx.set_label("Toggle MIDI Effect Bypass");
      const int idx = static_cast<int>(cmd.target().plugin_index());
      if (idx >= 0 && idx < static_cast<int>(track->midi_effects.size())) {
        track->midi_effects[idx].bypassed = cmd.flag();
        ok = true;
      }
      break;
    }
    case pb::commands::MidiFxCmd::ACTION_SET_PARAM: {
      tx.set_label("Set MIDI Effect Param");
      const int idx = static_cast<int>(cmd.target().plugin_index());
      if (idx >= 0 && idx < static_cast<int>(track->midi_effects.size()) &&
          track->midi_effects[idx].effect) {
        track->midi_effects[idx].effect->setParameterValue(cmd.param_id(),
                                                           cmd.param_value());
        ok = true;
      }
      break;
    }
    default:
      break;
  }

  if (ok) {
    snapshotTrackMidiEffects(*track, op->mutable_new_state());
    history.pushTransaction(std::move(tx));
    commitTrackDiff(state, tidx);
  }
  sendAck("MIDI_FX_CMD", ok);
}

}  // namespace hibiki
