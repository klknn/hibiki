#include <algorithm>
#include <mutex>
#include <string>

#include "engine/commands/commands.hpp"
#include "engine/core/modulator.hpp"
#include "engine/core/track.hpp"
#include "engine/ipc/ipc.hpp"
#include "pb/commands.pb.h"
#include "pb/notifications.pb.h"

namespace hibiki {

static void sendModulationInfo(Track* track, int plugin_idx) {
  pb::notifications::Notification notif;
  auto* info = notif.mutable_modulation_info();
  info->set_track_index(track->index);
  info->set_plugin_index(plugin_idx);

  auto it = track->modulations.find(plugin_idx);
  if (it != track->modulations.end()) {
    for (int s = 0; s < Modulator::kMaxSlots; ++s) {
      auto& mod = it->second.slots[s];
      auto* slot = info->add_slots();
      slot->set_slot_index(s);
      slot->set_waveform(static_cast<int>(mod.waveform));
      slot->set_rate_hz(mod.rate_hz);
      slot->set_depth(mod.depth);
      slot->set_target_param_id(mod.param_id);
      slot->set_target_param_name(mod.param_name);
      slot->set_assigned(mod.assigned);
      slot->set_sync_to_tempo(mod.sync_to_tempo);
    }
  }

  std::string data;
  notif.SerializeToString(&data);
  sendNotification(reinterpret_cast<const uint8_t*>(data.data()), data.size());
}

void handleModulationCmd(const pb::commands::ModulationCmd& cmd,
                         ProjectState& state) {
  // Handle DAW-wide GlobalModulator actions first (cross-track, no single
  // track/plugin prerequisite).
  switch (cmd.action()) {
    case pb::commands::ModulationCmd::ACTION_ADD_GLOBAL: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      GlobalModulator mod =
          BuildGlobalModulatorFromProto(state, cmd.global_modulator());
      if (mod.modifier_id == 0) {
        mod.modifier_id = state.allocEntityId();
      }
      if (mod.name.empty()) {
        mod.name =
            "Modifier " + std::to_string(state.global_modulators.size() + 1);
      }
      mod.syncConfigToRt();
      state.global_modulators.push_back(std::move(mod));
      commitFullStateSync(state);
      sendAck("ADD_GLOBAL_MODULATOR", true);
      return;
    }
    case pb::commands::ModulationCmd::ACTION_REMOVE_GLOBAL: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      uint64_t mid = cmd.modifier_id();
      auto it = std::find_if(
          state.global_modulators.begin(), state.global_modulators.end(),
          [mid](const GlobalModulator& m) { return m.modifier_id == mid; });
      if (it == state.global_modulators.end()) {
        sendAck("REMOVE_GLOBAL_MODULATOR", false);
        return;
      }
      state.global_modulators.erase(it);
      commitFullStateSync(state);
      sendAck("REMOVE_GLOBAL_MODULATOR", true);
      return;
    }
    case pb::commands::ModulationCmd::ACTION_CONFIGURE_GLOBAL: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      uint64_t mid = cmd.modifier_id() != 0
                         ? cmd.modifier_id()
                         : cmd.global_modulator().modifier_id();
      auto it = std::find_if(
          state.global_modulators.begin(), state.global_modulators.end(),
          [mid](const GlobalModulator& m) { return m.modifier_id == mid; });
      if (it == state.global_modulators.end()) {
        sendAck("CONFIGURE_GLOBAL_MODULATOR", false);
        return;
      }
      GlobalModulator updated =
          BuildGlobalModulatorFromProto(state, cmd.global_modulator());
      updated.modifier_id = it->modifier_id;
      if (updated.name.empty()) {
        updated.name = it->name;
      }
      if (cmd.global_modulator().destinations_size() == 0) {
        updated.destinations = it->destinations;
      }
      // Preserve runtime phase/envelope continuity if type unchanged
      if (updated.type == it->type) {
        updated.rt_state = it->rt_state;
      }
      updated.syncConfigToRt();
      *it = std::move(updated);
      commitFullStateSync(state);
      sendAck("CONFIGURE_GLOBAL_MODULATOR", true);
      return;
    }
    case pb::commands::ModulationCmd::ACTION_ADD_DESTINATION: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      uint64_t mid = cmd.modifier_id();
      auto it = std::find_if(
          state.global_modulators.begin(), state.global_modulators.end(),
          [mid](const GlobalModulator& m) { return m.modifier_id == mid; });
      if (it == state.global_modulators.end() ||
          static_cast<int>(it->destinations.size()) >=
              GlobalModifierD::kMaxDestinations) {
        sendAck("ADD_MODULATION_DESTINATION", false);
        return;
      }
      const auto& dp = cmd.destination();
      ModulationDestination d;
      d.track_index = dp.track_index();
      d.track_id = dp.track_id();
      d.plugin_index = dp.plugin_index();
      d.plugin_id = dp.plugin_id();
      d.param_id = dp.param_id();
      d.depth = std::clamp(dp.depth(), -1.0f, 1.0f);
      d.bipolar = dp.bipolar();
      d.param_name = dp.param_name();
      it->destinations.push_back(std::move(d));
      it->syncConfigToRt();
      commitFullStateSync(state);
      sendAck("ADD_MODULATION_DESTINATION", true);
      return;
    }
    case pb::commands::ModulationCmd::ACTION_REMOVE_DESTINATION: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      uint64_t mid = cmd.modifier_id();
      auto it = std::find_if(
          state.global_modulators.begin(), state.global_modulators.end(),
          [mid](const GlobalModulator& m) { return m.modifier_id == mid; });
      int didx = cmd.destination_index();
      if (it == state.global_modulators.end() || didx < 0 ||
          didx >= static_cast<int>(it->destinations.size())) {
        sendAck("REMOVE_MODULATION_DESTINATION", false);
        return;
      }
      it->destinations.erase(it->destinations.begin() + didx);
      it->syncConfigToRt();
      commitFullStateSync(state);
      sendAck("REMOVE_MODULATION_DESTINATION", true);
      return;
    }
    default:
      break;
  }

  int tidx = cmd.target().track_index();
  int pidx = cmd.target().plugin_index();
  int slot = cmd.slot_index();

  std::lock_guard<std::mutex> lock(state.tracks_mutex);
  if (!state.tracks.count(tidx) || !state.tracks[tidx]) return;
  auto& track = state.tracks[tidx];
  if (pidx < 0 || pidx >= (int)track->plugins.size() || !track->plugins[pidx])
    return;
  if (slot < 0 || slot >= Modulator::kMaxSlots) return;

  auto& pmod = track->modulations[pidx];
  auto& mod = pmod.slots[slot];

  switch (cmd.action()) {
    case pb::commands::ModulationCmd::ACTION_ADD: {
      mod = Modulator{};
      mod.waveform = static_cast<Modulator::Waveform>(
          std::clamp(cmd.waveform(), 0,
                     static_cast<int>(Modulator::Waveform::RANDOM_SMOOTH)));
      mod.rate_hz = cmd.rate_hz() > 0 ? cmd.rate_hz() : 1.0f;
      mod.depth = std::clamp(cmd.depth(), -1.0f, 1.0f);
      mod.sync_to_tempo = cmd.sync_to_tempo();
      mod.plugin_idx = pidx;
      mod.reset();
      break;
    }
    case pb::commands::ModulationCmd::ACTION_REMOVE: {
      // Restore base parameter value before clearing the slot
      if (mod.assigned && track->plugins[pidx]) {
        auto key = std::make_pair(pidx, mod.param_id);
        auto bit = track->base_param_values.find(key);
        if (bit != track->base_param_values.end()) {
          track->plugins[pidx]->setParameterValue(mod.param_id, bit->second);
        }
      }
      mod = Modulator{};  // Reset to defaults
      break;
    }
    case pb::commands::ModulationCmd::ACTION_CONFIGURE: {
      mod.waveform = static_cast<Modulator::Waveform>(
          std::clamp(cmd.waveform(), 0,
                     static_cast<int>(Modulator::Waveform::RANDOM_SMOOTH)));
      mod.rate_hz = cmd.rate_hz() > 0 ? cmd.rate_hz() : mod.rate_hz;
      mod.depth = std::clamp(cmd.depth(), -1.0f, 1.0f);
      mod.sync_to_tempo = cmd.sync_to_tempo();
      break;
    }
    case pb::commands::ModulationCmd::ACTION_ASSIGN: {
      mod.plugin_idx = pidx;
      mod.param_id = cmd.target_param_id();
      mod.assigned = true;

      // Capture base value before modulation alters it
      auto* plugin = track->plugins[pidx].get();
      track->getOrCaptureBaseParam(pidx, mod.param_id, plugin);

      // Look up the param name for display
      VstParamInfo pinfo;
      int param_count = plugin->getParameterCount();
      for (int i = 0; i < param_count; ++i) {
        if (plugin->getParameterInfo(i, pinfo) &&
            pinfo.id == cmd.target_param_id()) {
          mod.param_name = pinfo.name;
          break;
        }
      }
      break;
    }
    default:
      return;
  }

  sendModulationInfo(track.get(), pidx);
  commitTrackDiff(state, tidx);
}

}  // namespace hibiki
