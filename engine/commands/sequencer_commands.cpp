#include <algorithm>
#include <mutex>

#include "engine/commands/commands.hpp"
#include "engine/instruments/builtin_drum_machine.hpp"
#include "engine/ipc/ipc.hpp"

namespace hibiki {

namespace {

SequencerChannel* findOrCreateChannel(ProjectState& state, int ch_idx) {
  for (auto& ch : state.sequencer_channels) {
    if (ch.channel_index == ch_idx) {
      if (ch.channel_id == 0) ch.channel_id = state.allocEntityId();
      return &ch;
    }
  }
  SequencerChannel ch;
  ch.channel_id = state.allocEntityId();
  ch.channel_index = ch_idx;
  state.sequencer_channels.push_back(ch);
  return &state.sequencer_channels.back();
}

SequencerPattern* findOrCreatePattern(ProjectState& state, int pat_idx,
                                      bool* created = nullptr) {
  for (auto& pat : state.sequencer_patterns) {
    if (pat.pattern_index == pat_idx) {
      if (pat.pattern_id == 0) pat.pattern_id = state.allocEntityId();
      if (created) *created = false;
      return &pat;
    }
  }
  SequencerPattern pat;
  pat.pattern_id = state.allocEntityId();
  pat.pattern_index = pat_idx;
  pat.name = "Pattern " + std::to_string(pat_idx + 1);
  state.sequencer_patterns.push_back(pat);
  if (created) *created = true;
  return &state.sequencer_patterns.back();
}

Track* syncChannelGeneratorTrack(ProjectState& state,
                                 const SequencerChannel& ch) {
  const int trk_idx = 100 + ch.channel_index;
  Track* trk = GetOrCreateTrack(state, trk_idx);
  trk->track_type = Track::TrackType::NORMAL;
  if (!ch.name.empty()) trk->name = ch.name;
  trk->output_track_index = ch.mixer_insert;
  trk->volume = ch.volume;
  trk->pan = ch.pan;
  trk->muted = ch.muted;
  trk->soloed = ch.soloed;
  return trk;
}

}  // namespace

void handleSequencerCmd(const pb::commands::SequencerCmd& cmd,
                        ProjectState& state, HistoryManager& history) {
  const int pat_idx = static_cast<int>(cmd.pattern_index());
  const int ch_idx = static_cast<int>(cmd.channel_index());

  switch (cmd.action()) {
    case pb::commands::SequencerCmd::ACTION_SET_PLAYBACK_MODE: {
      state.playback_mode =
          (cmd.playback_mode() == pb::core::PLAYBACK_MODE_SONG)
              ? SequencerPlaybackMode::SONG
              : SequencerPlaybackMode::PAT;
      pb::notifications::ProjectMetaDiff meta;
      meta.set_playback_mode(state.playback_mode == SequencerPlaybackMode::SONG
                                 ? pb::core::PLAYBACK_MODE_SONG
                                 : pb::core::PLAYBACK_MODE_PAT);
      commitProjectMetaDiff(state, meta);
      sendAck("SEQ_SET_PLAYBACK_MODE", true);
      break;
    }
    case pb::commands::SequencerCmd::ACTION_SET_SWING: {
      state.swing_amount = std::clamp(cmd.value(), 0.0f, 1.0f);
      pb::notifications::ProjectMetaDiff meta;
      meta.set_swing_amount(state.swing_amount.load());
      commitProjectMetaDiff(state, meta);
      sendAck("SEQ_SET_SWING", true);
      break;
    }
    case pb::commands::SequencerCmd::ACTION_SELECT_PATTERN: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      state.selected_pattern_index = std::max(0, pat_idx);
      bool created = false;
      SequencerPattern* pat =
          findOrCreatePattern(state, state.selected_pattern_index, &created);
      pb::notifications::StateDiff diff;
      auto* meta = diff.mutable_project_meta();
      meta->set_selected_pattern_index(state.selected_pattern_index.load());
      meta->set_selected_pattern_id(pat->pattern_id);
      if (created) {
        auto* pd = diff.add_pattern_diffs();
        pd->set_pattern_id(pat->pattern_id);
        pd->set_pattern_index(static_cast<uint32_t>(pat->pattern_index));
        pd->set_removed(false);
        *pd->mutable_pattern() = BuildSequencerPatternProto(state, *pat);
      }
      commitStateDiff(state, std::move(diff));
      sendAck("SEQ_SELECT_PATTERN", true);
      break;
    }
    case pb::commands::SequencerCmd::ACTION_ADD_PATTERN: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      bool pat_existed = false;
      for (const auto& p : state.sequencer_patterns) {
        if (p.pattern_index == pat_idx) {
          pat_existed = true;
          break;
        }
      }
      SequencerPattern* pat = findOrCreatePattern(state, pat_idx);
      pb::core::SequencerPattern old_pat_proto;
      if (pat_existed) {
        old_pat_proto = BuildSequencerPatternProto(state, *pat);
      }
      if (!cmd.name().empty()) pat->name = cmd.name();
      if (cmd.color() != 0) pat->color = cmd.color();
      if (cmd.length_steps() > 0) {
        pat->length_steps = std::clamp(cmd.length_steps(), 1, 64);
      }

      pb::history::UndoTransaction tx;
      tx.set_label("Add Pattern");
      tx.set_timestamp_ms(currentTimestampMs());
      auto* op = tx.add_ops()->mutable_step_seq();
      op->set_pattern_index(static_cast<uint32_t>(pat_idx));
      op->set_pattern_id(pat->pattern_id);
      op->set_step_index(-1);
      op->set_graph_param(-1);
      op->set_pattern_existed_before(pat_existed);
      if (pat_existed) {
        *op->mutable_old_pattern() = std::move(old_pat_proto);
      }
      *op->mutable_new_pattern() = BuildSequencerPatternProto(state, *pat);
      history.pushTransaction(std::move(tx));

      commitPatternDiff(state, pat_idx);
      sendAck("SEQ_ADD_PATTERN", true);
      break;
    }
    case pb::commands::SequencerCmd::ACTION_SET_PATTERN_LENGTH: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      bool pat_existed = false;
      for (const auto& p : state.sequencer_patterns) {
        if (p.pattern_index == pat_idx) {
          pat_existed = true;
          break;
        }
      }
      SequencerPattern* pat = findOrCreatePattern(state, pat_idx);
      pb::core::SequencerPattern old_pat_proto;
      if (pat_existed) {
        old_pat_proto = BuildSequencerPatternProto(state, *pat);
      }
      const int len = std::clamp(cmd.length_steps(), 1, 64);
      pat->length_steps = len;

      pb::history::UndoTransaction tx;
      tx.set_label("Set Pattern Length");
      tx.set_timestamp_ms(currentTimestampMs());
      auto* op = tx.add_ops()->mutable_step_seq();
      op->set_pattern_index(static_cast<uint32_t>(pat_idx));
      op->set_pattern_id(pat->pattern_id);
      op->set_step_index(-1);
      op->set_graph_param(-1);
      op->set_pattern_existed_before(pat_existed);
      if (pat_existed) {
        *op->mutable_old_pattern() = std::move(old_pat_proto);
      }
      *op->mutable_new_pattern() = BuildSequencerPatternProto(state, *pat);
      history.pushTransaction(std::move(tx));

      commitPatternDiff(state, pat_idx);
      sendAck("SEQ_SET_PATTERN_LENGTH", true);
      break;
    }
    case pb::commands::SequencerCmd::ACTION_ADD_CHANNEL: {
      std::unique_ptr<IPlugin> preloaded;
      if (!cmd.uri().empty()) {
        double sr = state.sample_rate.load();
        if (std::isnan(sr) || sr <= 0.0) sr = 44100.0;
        PluginHostMode host_mode = PluginHostMode::IN_PROCESS;
        {
          std::lock_guard<std::mutex> lock(state.tracks_mutex);
          host_mode = state.plugin_host_mode;
        }
        preloaded = Track::CreateAndLoadPlugin(cmd.uri(), 0, 100 + ch_idx, sr,
                                               host_mode);
      }
      std::unique_ptr<IPlugin> displaced;
      {
        std::lock_guard<std::mutex> lock(state.tracks_mutex);
        bool ch_existed = false;
        for (const auto& c : state.sequencer_channels) {
          if (c.channel_index == ch_idx) {
            ch_existed = true;
            break;
          }
        }
        const int gen_tidx = 100 + ch_idx;
        const bool gen_track_existed = state.tracks.count(gen_tidx) > 0 &&
                                       state.tracks[gen_tidx] != nullptr;
        pb::core::Track old_gen_track_proto;
        if (gen_track_existed) {
          old_gen_track_proto =
              BuildTrackProto(gen_tidx, *state.tracks[gen_tidx]);
        }

        SequencerChannel* ch = findOrCreateChannel(state, ch_idx);
        pb::core::SequencerChannel old_ch_proto;
        if (ch_existed) {
          old_ch_proto = BuildSequencerChannelProto(*ch);
        }
        if (!cmd.name().empty()) ch->name = cmd.name();
        if (!cmd.uri().empty()) ch->uri = cmd.uri();
        if (!cmd.category().empty()) ch->category = cmd.category();
        if (cmd.color() != 0) ch->color = cmd.color();
        ch->mixer_insert = cmd.mixer_insert();
        Track* trk = syncChannelGeneratorTrack(state, *ch);
        if (!ch->uri.empty() &&
            (trk->plugins.empty() || trk->plugins[0]->getPath() != ch->uri)) {
          auto res = trk->InsertLoadedPlugin(std::move(preloaded));
          displaced = std::move(res.displaced);
          if (res.index >= 0 &&
              res.index < static_cast<int>(trk->plugins.size()) &&
              trk->plugins[res.index]) {
            trk->SetPluginId(static_cast<size_t>(res.index),
                             state.allocEntityId());
            auto& plugin = trk->plugins[res.index];
            std::vector<VstParamInfo> params;
            for (int i = 0; i < plugin->getParameterCount(); ++i) {
              VstParamInfo info;
              if (plugin->getParameterInfo(i, info)) params.push_back(info);
            }
            const bool bp = trk->plugin_bypass.count(res.index) > 0;
            sendParamList(trk->index, res.index, plugin->getName(),
                          plugin->isInstrument(), params, bp,
                          trk->GetPluginMix(res.index));
            for (const auto& info : params) {
              sendParamValueChange(
                  trk->index, res.index, info.id,
                  static_cast<float>(plugin->getParameterValue(info.id)));
            }
            if (auto* dm = dynamic_cast<BuiltinDrumMachine*>(plugin.get())) {
              dm->sendAllPadStates();
            }
          }
        }

        pb::history::UndoTransaction tx;
        tx.set_label("Add Channel " + ch->name);
        tx.set_timestamp_ms(currentTimestampMs());
        auto* sop = tx.add_ops()->mutable_step_seq();
        sop->set_channel_index(static_cast<uint32_t>(ch_idx));
        sop->set_channel_id(ch->channel_id);
        sop->set_step_index(-1);
        sop->set_graph_param(-1);
        sop->set_pattern_existed_before(true);
        sop->set_channel_existed_before(ch_existed);
        if (ch_existed) *sop->mutable_old_channel() = std::move(old_ch_proto);
        *sop->mutable_new_channel() = BuildSequencerChannelProto(*ch);

        auto* top = tx.add_ops()->mutable_track_entity();
        top->set_track_index(static_cast<uint32_t>(gen_tidx));
        top->set_track_id(trk->track_id);
        top->set_existed_before(gen_track_existed);
        top->set_exists_after(true);
        top->set_lane_index(-1);
        if (gen_track_existed) {
          *top->mutable_old_track() = std::move(old_gen_track_proto);
        }
        *top->mutable_new_track() = BuildTrackProto(gen_tidx, *trk);
        history.pushTransaction(std::move(tx));

        commitChannelDiff(state, ch_idx, /*include_generator_track=*/true);
      }
      sendAck("SEQ_ADD_CHANNEL", true);
      break;
    }
    case pb::commands::SequencerCmd::ACTION_SET_CHANNEL_ROUTE: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      bool ch_existed = false;
      for (const auto& c : state.sequencer_channels) {
        if (c.channel_index == ch_idx) {
          ch_existed = true;
          break;
        }
      }
      SequencerChannel* ch = findOrCreateChannel(state, ch_idx);
      pb::core::SequencerChannel old_ch_proto = BuildSequencerChannelProto(*ch);
      ch->mixer_insert = cmd.mixer_insert();
      syncChannelGeneratorTrack(state, *ch);

      pb::history::UndoTransaction tx;
      tx.set_label("Set Channel Route");
      tx.set_timestamp_ms(currentTimestampMs());
      auto* op = tx.add_ops()->mutable_step_seq();
      op->set_channel_index(static_cast<uint32_t>(ch_idx));
      op->set_channel_id(ch->channel_id);
      op->set_step_index(-1);
      op->set_graph_param(-1);
      op->set_pattern_existed_before(true);
      op->set_channel_existed_before(ch_existed);
      if (ch_existed) *op->mutable_old_channel() = std::move(old_ch_proto);
      *op->mutable_new_channel() = BuildSequencerChannelProto(*ch);
      history.pushTransaction(std::move(tx));

      commitChannelDiff(state, ch_idx, /*include_generator_track=*/true);
      sendAck("SEQ_SET_CHANNEL_ROUTE", true);
      break;
    }
    case pb::commands::SequencerCmd::ACTION_SET_CHANNEL_MUTE: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      bool ch_existed = false;
      for (const auto& c : state.sequencer_channels) {
        if (c.channel_index == ch_idx) {
          ch_existed = true;
          break;
        }
      }
      SequencerChannel* ch = findOrCreateChannel(state, ch_idx);
      pb::core::SequencerChannel old_ch_proto = BuildSequencerChannelProto(*ch);
      ch->muted = cmd.enabled();
      syncChannelGeneratorTrack(state, *ch);

      pb::history::UndoTransaction tx;
      tx.set_label("Set Channel Mute");
      tx.set_timestamp_ms(currentTimestampMs());
      auto* op = tx.add_ops()->mutable_step_seq();
      op->set_channel_index(static_cast<uint32_t>(ch_idx));
      op->set_channel_id(ch->channel_id);
      op->set_step_index(-1);
      op->set_graph_param(-1);
      op->set_pattern_existed_before(true);
      op->set_channel_existed_before(ch_existed);
      if (ch_existed) *op->mutable_old_channel() = std::move(old_ch_proto);
      *op->mutable_new_channel() = BuildSequencerChannelProto(*ch);
      history.pushTransaction(std::move(tx));

      commitChannelDiff(state, ch_idx, /*include_generator_track=*/true);
      sendAck("SEQ_SET_CHANNEL_MUTE", true);
      break;
    }
    case pb::commands::SequencerCmd::ACTION_SET_CHANNEL_SOLO: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      bool ch_existed = false;
      for (const auto& c : state.sequencer_channels) {
        if (c.channel_index == ch_idx) {
          ch_existed = true;
          break;
        }
      }
      SequencerChannel* ch = findOrCreateChannel(state, ch_idx);
      pb::core::SequencerChannel old_ch_proto = BuildSequencerChannelProto(*ch);
      ch->soloed = cmd.enabled();
      syncChannelGeneratorTrack(state, *ch);

      pb::history::UndoTransaction tx;
      tx.set_label("Set Channel Solo");
      tx.set_timestamp_ms(currentTimestampMs());
      auto* op = tx.add_ops()->mutable_step_seq();
      op->set_channel_index(static_cast<uint32_t>(ch_idx));
      op->set_channel_id(ch->channel_id);
      op->set_step_index(-1);
      op->set_graph_param(-1);
      op->set_pattern_existed_before(true);
      op->set_channel_existed_before(ch_existed);
      if (ch_existed) *op->mutable_old_channel() = std::move(old_ch_proto);
      *op->mutable_new_channel() = BuildSequencerChannelProto(*ch);
      history.pushTransaction(std::move(tx));

      commitChannelDiff(state, ch_idx, /*include_generator_track=*/true);
      sendAck("SEQ_SET_CHANNEL_SOLO", true);
      break;
    }
    case pb::commands::SequencerCmd::ACTION_SET_CHANNEL_VOLUME: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      bool ch_existed = false;
      for (const auto& c : state.sequencer_channels) {
        if (c.channel_index == ch_idx) {
          ch_existed = true;
          break;
        }
      }
      SequencerChannel* ch = findOrCreateChannel(state, ch_idx);
      pb::core::SequencerChannel old_ch_proto = BuildSequencerChannelProto(*ch);
      ch->volume = std::clamp(cmd.value(), 0.0f, 1.5f);
      syncChannelGeneratorTrack(state, *ch);

      pb::history::UndoTransaction tx;
      tx.set_label("Set Channel Volume");
      tx.set_timestamp_ms(currentTimestampMs());
      tx.set_coalesce_key("seq_ch_vol:" + std::to_string(ch_idx));
      auto* op = tx.add_ops()->mutable_step_seq();
      op->set_channel_index(static_cast<uint32_t>(ch_idx));
      op->set_channel_id(ch->channel_id);
      op->set_step_index(-1);
      op->set_graph_param(-1);
      op->set_pattern_existed_before(true);
      op->set_channel_existed_before(ch_existed);
      if (ch_existed) *op->mutable_old_channel() = std::move(old_ch_proto);
      *op->mutable_new_channel() = BuildSequencerChannelProto(*ch);
      history.pushTransaction(std::move(tx));

      commitChannelDiff(state, ch_idx, /*include_generator_track=*/true);
      sendAck("SEQ_SET_CHANNEL_VOLUME", true);
      break;
    }
    case pb::commands::SequencerCmd::ACTION_SET_CHANNEL_PAN: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      bool ch_existed = false;
      for (const auto& c : state.sequencer_channels) {
        if (c.channel_index == ch_idx) {
          ch_existed = true;
          break;
        }
      }
      SequencerChannel* ch = findOrCreateChannel(state, ch_idx);
      pb::core::SequencerChannel old_ch_proto = BuildSequencerChannelProto(*ch);
      ch->pan = std::clamp(cmd.value(), -1.0f, 1.0f);
      syncChannelGeneratorTrack(state, *ch);

      pb::history::UndoTransaction tx;
      tx.set_label("Set Channel Pan");
      tx.set_timestamp_ms(currentTimestampMs());
      tx.set_coalesce_key("seq_ch_pan:" + std::to_string(ch_idx));
      auto* op = tx.add_ops()->mutable_step_seq();
      op->set_channel_index(static_cast<uint32_t>(ch_idx));
      op->set_channel_id(ch->channel_id);
      op->set_step_index(-1);
      op->set_graph_param(-1);
      op->set_pattern_existed_before(true);
      op->set_channel_existed_before(ch_existed);
      if (ch_existed) *op->mutable_old_channel() = std::move(old_ch_proto);
      *op->mutable_new_channel() = BuildSequencerChannelProto(*ch);
      history.pushTransaction(std::move(tx));

      commitChannelDiff(state, ch_idx, /*include_generator_track=*/true);
      sendAck("SEQ_SET_CHANNEL_PAN", true);
      break;
    }
    case pb::commands::SequencerCmd::ACTION_SET_STEP: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      bool pat_existed = false;
      for (const auto& p : state.sequencer_patterns) {
        if (p.pattern_index == pat_idx) {
          pat_existed = true;
          break;
        }
      }
      SequencerPattern* pat = findOrCreatePattern(state, pat_idx);
      const bool ch_existed = pat->channels.count(ch_idx) > 0;
      auto& data = pat->channels[ch_idx];
      if (static_cast<int>(data.steps.size()) <
          ChannelPatternStepData::kMaxSteps) {
        data.steps.resize(ChannelPatternStepData::kMaxSteps, false);
      }
      const int sidx = static_cast<int>(cmd.step_index());
      bool old_enabled = false;
      if (sidx >= 0 && sidx < ChannelPatternStepData::kMaxSteps) {
        old_enabled = data.steps[sidx];
        data.steps[sidx] = cmd.enabled();
      }

      pb::history::UndoTransaction tx;
      tx.set_label("Toggle Sequencer Step");
      tx.set_timestamp_ms(currentTimestampMs());
      auto* op = tx.add_ops()->mutable_step_seq();
      op->set_pattern_index(static_cast<uint32_t>(pat_idx));
      op->set_pattern_id(pat->pattern_id);
      op->set_channel_index(static_cast<uint32_t>(ch_idx));
      op->set_step_index(sidx);
      op->set_graph_param(-1);
      op->set_old_step_enabled(old_enabled);
      op->set_new_step_enabled(cmd.enabled());
      op->set_pattern_existed_before(pat_existed);
      op->set_channel_existed_before(ch_existed);
      history.pushTransaction(std::move(tx));

      commitPatternDiff(state, pat_idx);
      sendAck("SEQ_SET_STEP", true);
      break;
    }
    case pb::commands::SequencerCmd::ACTION_SET_STEP_GRAPH: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      bool pat_existed = false;
      for (const auto& p : state.sequencer_patterns) {
        if (p.pattern_index == pat_idx) {
          pat_existed = true;
          break;
        }
      }
      SequencerPattern* pat = findOrCreatePattern(state, pat_idx);
      const bool ch_existed = pat->channels.count(ch_idx) > 0;
      auto& data = pat->channels[ch_idx];
      if (static_cast<int>(data.step_velocities.size()) <
          ChannelPatternStepData::kMaxSteps) {
        data.step_velocities.resize(ChannelPatternStepData::kMaxSteps, 0.78f);
        data.step_pitches.resize(ChannelPatternStepData::kMaxSteps, 0.0f);
        data.step_pans.resize(ChannelPatternStepData::kMaxSteps, 0.0f);
        data.step_shifts.resize(ChannelPatternStepData::kMaxSteps, 0.0f);
      }
      const int sidx = static_cast<int>(cmd.step_index());
      float old_val = 0.0f;
      float new_val = 0.0f;
      if (sidx >= 0 && sidx < ChannelPatternStepData::kMaxSteps) {
        switch (cmd.graph_param()) {
          case 0:
            old_val = data.step_velocities[sidx];
            new_val = std::clamp(cmd.value(), 0.0f, 1.0f);
            data.step_velocities[sidx] = new_val;
            break;
          case 1:
            old_val = data.step_pitches[sidx];
            new_val = std::clamp(cmd.value(), -1.0f, 1.0f);
            data.step_pitches[sidx] = new_val;
            break;
          case 2:
            old_val = data.step_pans[sidx];
            new_val = std::clamp(cmd.value(), -1.0f, 1.0f);
            data.step_pans[sidx] = new_val;
            break;
          case 3:
            old_val = data.step_shifts[sidx];
            new_val = std::clamp(cmd.value(), 0.0f, 1.0f);
            data.step_shifts[sidx] = new_val;
            break;
          default:
            break;
        }
      }

      pb::history::UndoTransaction tx;
      tx.set_label("Set Step Graph");
      tx.set_timestamp_ms(currentTimestampMs());
      tx.set_coalesce_key("step_graph:" + std::to_string(pat_idx) + ":" +
                          std::to_string(ch_idx) + ":" + std::to_string(sidx) +
                          ":" + std::to_string(cmd.graph_param()));
      auto* op = tx.add_ops()->mutable_step_seq();
      op->set_pattern_index(static_cast<uint32_t>(pat_idx));
      op->set_pattern_id(pat->pattern_id);
      op->set_channel_index(static_cast<uint32_t>(ch_idx));
      op->set_step_index(sidx);
      op->set_graph_param(cmd.graph_param());
      op->set_old_value(old_val);
      op->set_new_value(new_val);
      op->set_pattern_existed_before(pat_existed);
      op->set_channel_existed_before(ch_existed);
      history.pushTransaction(std::move(tx));

      commitPatternDiff(state, pat_idx);
      sendAck("SEQ_SET_STEP_GRAPH", true);
      break;
    }
    case pb::commands::SequencerCmd::ACTION_SET_CHANNEL_NOTES: {
      std::lock_guard<std::mutex> lock(state.tracks_mutex);
      bool pat_existed = false;
      for (const auto& p : state.sequencer_patterns) {
        if (p.pattern_index == pat_idx) {
          pat_existed = true;
          break;
        }
      }
      SequencerPattern* pat = findOrCreatePattern(state, pat_idx);
      const bool ch_existed = pat->channels.count(ch_idx) > 0;
      auto& data = pat->channels[ch_idx];
      auto old_notes = data.notes;
      data.notes.assign(cmd.notes().begin(), cmd.notes().end());

      pb::history::UndoTransaction tx;
      tx.set_label("Set Pattern Channel Notes");
      tx.set_timestamp_ms(currentTimestampMs());
      auto* op = tx.add_ops()->mutable_step_seq();
      op->set_pattern_index(static_cast<uint32_t>(pat_idx));
      op->set_pattern_id(pat->pattern_id);
      op->set_channel_index(static_cast<uint32_t>(ch_idx));
      op->set_step_index(-1);
      op->set_graph_param(-1);
      op->set_update_notes(true);
      for (const auto& ev : old_notes) *op->add_old_notes() = ev;
      for (const auto& ev : data.notes) *op->add_new_notes() = ev;
      op->set_pattern_existed_before(pat_existed);
      op->set_channel_existed_before(ch_existed);
      history.pushTransaction(std::move(tx));

      commitPatternDiff(state, pat_idx);
      sendAck("SEQ_SET_CHANNEL_NOTES", true);
      break;
    }
    default:
      break;
  }
}

}  // namespace hibiki
