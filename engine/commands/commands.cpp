#include "engine/commands/commands.hpp"

#include <string>

#include "absl/log/log.h"
#include "engine/audio/midi_input.hpp"
#include "engine/core/track.hpp"
#include "engine/ipc/ipc.hpp"
#include "pb/notifications.pb.h"

namespace hibiki {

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
