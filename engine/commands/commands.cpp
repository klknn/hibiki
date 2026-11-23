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
         prop.has_record_armed() || prop.has_plugin_index() ||
         prop.update_midi_effects();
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
    if (prop.has_plugin_midi_source_track_index()) {
      if (prop.plugin_midi_source_track_index() < 0) {
        track->plugin_midi_source.erase(pidx);
      } else {
        track->plugin_midi_source[pidx] = prop.plugin_midi_source_track_index();
      }
    }
  }

  if (prop.update_midi_effects()) {
    track->midi_effects.clear();
    for (const auto& mf_data : prop.midi_effects()) {
      auto fx = CreateBuiltinMidiEffect(mf_data.path());
      if (!fx) continue;
      for (const auto& pm : mf_data.params()) {
        fx->setParameterValue(pm.id(), pm.current_value());
      }
      uint64_t eid = mf_data.effect_id();
      if (eid == 0) {
        eid = state.allocEntityId();
      } else {
        state.advanceEntityIdWatermark(eid);
      }
      Track::MidiEffectSlot slot;
      slot.effect = std::move(fx);
      slot.effect_id = eid;
      slot.bypassed = mf_data.bypassed();
      track->midi_effects.push_back(std::move(slot));
    }
  }

  return absl::OkStatus();
}

void rebuildClipMidiWaveformSummary(Clip& clip) {
  clip.waveform_summary.clear();
  double total_beats = clip.duration_beats > 0 ? clip.duration_beats : 1.0;
  for (size_t i = 0; i < clip.midi_events.size(); ++i) {
    const auto& ev = clip.midi_events[i];
    if (isNoteOn(ev)) {
      double duration = 0.1;
      for (size_t j = i + 1; j < clip.midi_events.size(); ++j) {
        const auto& off_ev = clip.midi_events[j];
        if (off_ev.note == ev.note && off_ev.channel == ev.channel &&
            isNoteOff(off_ev)) {
          duration = off_ev.beats - ev.beats;
          break;
        }
      }
      clip.waveform_summary.push_back(
          static_cast<float>(ev.beats / total_beats));
      clip.waveform_summary.push_back(static_cast<float>(ev.note));
      clip.waveform_summary.push_back(
          static_cast<float>(duration / total_beats));
    }
  }
}

absl::Status applyMidiNoteDelta(
    ProjectState& state, const pb::history::MidiNoteDelta& d,
    const google::protobuf::RepeatedPtrField<pb::core::MidiEvent>& events,
    float target_duration_beats) {
  Track* track = findTrackForDelta(state, d.track_index(), d.track_id());
  if (!track) {
    return absl::NotFoundError("Track not found for MidiNoteDelta");
  }
  Clip* clip = nullptr;
  TimelineClip* tc = nullptr;
  int cidx = d.timeline_clip_index();
  if (d.session_slot() >= 0) {
    auto it = track->clips.find(d.session_slot());
    if (it != track->clips.end()) {
      clip = it->second.get();
    }
  } else if (cidx >= 0) {
    if (cidx < static_cast<int>(track->timeline_clips.size()) &&
        track->timeline_clips[cidx] &&
        (d.clip_id() == 0 ||
         track->timeline_clips[cidx]->clip_id == d.clip_id())) {
      tc = track->timeline_clips[cidx].get();
    } else if (d.clip_id() != 0) {
      for (size_t i = 0; i < track->timeline_clips.size(); ++i) {
        if (track->timeline_clips[i] &&
            track->timeline_clips[i]->clip_id == d.clip_id()) {
          tc = track->timeline_clips[i].get();
          cidx = static_cast<int>(i);
          break;
        }
      }
    }
    if (tc) clip = tc->clip.get();
  }
  if (!clip) {
    return absl::NotFoundError("Clip not found for MidiNoteDelta");
  }

  const double ppq =
      d.resolution() > 0 ? static_cast<double>(d.resolution()) : 480.0;
  clip->midi_events.clear();
  for (const auto& ev : events) {
    double start_beats = static_cast<double>(ev.tick()) / ppq;
    double end_beats =
        static_cast<double>(ev.tick() + ev.duration_ticks()) / ppq;
    MidiEvent note_on;
    note_on.beats = start_beats;
    note_on.type = 0x90;
    note_on.channel = 0;
    note_on.note = static_cast<uint8_t>(ev.pitch());
    note_on.velocity = static_cast<uint8_t>(ev.velocity());
    clip->midi_events.push_back(note_on);

    MidiEvent note_off;
    note_off.beats = end_beats;
    note_off.type = 0x80;
    note_off.channel = 0;
    note_off.note = static_cast<uint8_t>(ev.pitch());
    note_off.velocity = 0;
    clip->midi_events.push_back(note_off);
  }
  std::sort(
      clip->midi_events.begin(), clip->midi_events.end(),
      [](const MidiEvent& a, const MidiEvent& b) { return a.beats < b.beats; });

  if (target_duration_beats > 0.0f) {
    clip->duration_beats = target_duration_beats;
  } else {
    double note_end = 4.0;
    if (!clip->midi_events.empty()) {
      note_end = std::max(4.0, clip->midi_events.back().beats + 0.1);
    }
    clip->duration_beats = note_end;
  }
  rebuildClipMidiWaveformSummary(*clip);

  if (tc) {
    tc->duration_beats = clip->duration_beats;
    for (int ai = 0; ai < static_cast<int>(track->timeline_clips.size());
         ++ai) {
      if (ai == cidx) continue;
      auto& atc = track->timeline_clips[ai];
      if (atc && atc->alias_source == cidx && atc->clip) {
        atc->clip->midi_events = clip->midi_events;
        atc->clip->duration_beats = clip->duration_beats;
        atc->clip->waveform_summary = clip->waveform_summary;
      }
    }
  }
  return absl::OkStatus();
}

SequencerChannel* findOrCreateSeqChannelForDelta(ProjectState& state,
                                                 int ch_idx, uint64_t ch_id) {
  for (auto& ch : state.sequencer_channels) {
    if (ch.channel_index == ch_idx) {
      if (ch_id != 0 && ch.channel_id == 0) ch.channel_id = ch_id;
      return &ch;
    }
  }
  SequencerChannel ch;
  ch.channel_id = ch_id != 0 ? ch_id : state.allocEntityId();
  state.advanceEntityIdWatermark(ch.channel_id);
  ch.channel_index = ch_idx;
  state.sequencer_channels.push_back(ch);
  return &state.sequencer_channels.back();
}

SequencerPattern* findOrCreateSeqPatternForDelta(ProjectState& state,
                                                 int pat_idx, uint64_t pat_id) {
  for (auto& pat : state.sequencer_patterns) {
    if (pat.pattern_index == pat_idx) {
      if (pat_id != 0 && pat.pattern_id == 0) pat.pattern_id = pat_id;
      return &pat;
    }
  }
  SequencerPattern pat;
  pat.pattern_id = pat_id != 0 ? pat_id : state.allocEntityId();
  state.advanceEntityIdWatermark(pat.pattern_id);
  pat.pattern_index = pat_idx;
  pat.name = "Pattern " + std::to_string(pat_idx + 1);
  state.sequencer_patterns.push_back(pat);
  return &state.sequencer_patterns.back();
}

void syncGeneratorTrackFromSeqChannel(ProjectState& state,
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
}

void restorePatternFromProto(SequencerPattern& pat,
                             const pb::core::SequencerPattern& sp) {
  if (sp.pattern_id() != 0) pat.pattern_id = sp.pattern_id();
  pat.pattern_index = static_cast<int>(sp.pattern_index());
  pat.name = sp.name();
  pat.color = sp.color();
  pat.length_steps = sp.length_steps() > 0 ? sp.length_steps() : 16;
  pat.channels.clear();
  for (const auto& cp : sp.channels()) {
    ChannelPatternStepData data;
    for (int s = 0;
         s < ChannelPatternStepData::kMaxSteps && s < cp.steps_size(); ++s) {
      data.steps[s] = cp.steps(s);
    }
    for (int s = 0;
         s < ChannelPatternStepData::kMaxSteps && s < cp.step_velocities_size();
         ++s) {
      data.step_velocities[s] = cp.step_velocities(s);
    }
    for (int s = 0;
         s < ChannelPatternStepData::kMaxSteps && s < cp.step_pitches_size();
         ++s) {
      data.step_pitches[s] = cp.step_pitches(s);
    }
    for (int s = 0;
         s < ChannelPatternStepData::kMaxSteps && s < cp.step_pans_size();
         ++s) {
      data.step_pans[s] = cp.step_pans(s);
    }
    for (int s = 0;
         s < ChannelPatternStepData::kMaxSteps && s < cp.step_shifts_size();
         ++s) {
      data.step_shifts[s] = cp.step_shifts(s);
    }
    for (const auto& ev : cp.notes()) data.notes.push_back(ev);
    pat.channels[static_cast<int>(cp.channel_index())] = std::move(data);
  }
}

absl::Status applyStepSequencerDelta(ProjectState& state,
                                     const pb::history::StepSequencerDelta& d,
                                     bool is_undo) {
  const int pat_idx = static_cast<int>(d.pattern_index());
  const int ch_idx = static_cast<int>(d.channel_index());

  if (d.has_old_channel() || d.has_new_channel()) {
    if (is_undo) {
      if (!d.channel_existed_before()) {
        state.sequencer_channels.erase(
            std::remove_if(state.sequencer_channels.begin(),
                           state.sequencer_channels.end(),
                           [ch_idx](const SequencerChannel& c) {
                             return c.channel_index == ch_idx;
                           }),
            state.sequencer_channels.end());
        state.tracks.erase(100 + ch_idx);
        return absl::OkStatus();
      } else if (d.has_old_channel()) {
        const auto& sc = d.old_channel();
        auto* ch =
            findOrCreateSeqChannelForDelta(state, ch_idx, sc.channel_id());
        ch->name = sc.name();
        ch->uri = sc.uri();
        ch->category = sc.category();
        ch->color = sc.color();
        ch->mixer_insert = sc.mixer_insert();
        ch->volume = sc.volume();
        ch->pan = sc.pan();
        ch->muted = sc.muted();
        ch->soloed = sc.soloed();
        syncGeneratorTrackFromSeqChannel(state, *ch);
        return absl::OkStatus();
      }
    } else if (d.has_new_channel()) {
      const auto& sc = d.new_channel();
      auto* ch = findOrCreateSeqChannelForDelta(state, ch_idx, sc.channel_id());
      ch->name = sc.name();
      ch->uri = sc.uri();
      ch->category = sc.category();
      ch->color = sc.color();
      ch->mixer_insert = sc.mixer_insert();
      ch->volume = sc.volume();
      ch->pan = sc.pan();
      ch->muted = sc.muted();
      ch->soloed = sc.soloed();
      syncGeneratorTrackFromSeqChannel(state, *ch);
      return absl::OkStatus();
    }
  }

  if (is_undo && !d.pattern_existed_before()) {
    state.sequencer_patterns.erase(
        std::remove_if(state.sequencer_patterns.begin(),
                       state.sequencer_patterns.end(),
                       [pat_idx](const SequencerPattern& p) {
                         return p.pattern_index == pat_idx;
                       }),
        state.sequencer_patterns.end());
    return absl::OkStatus();
  }

  if (d.has_old_pattern() || d.has_new_pattern()) {
    const auto& sp = is_undo ? d.old_pattern() : d.new_pattern();
    auto* pat = findOrCreateSeqPatternForDelta(state, pat_idx, sp.pattern_id());
    restorePatternFromProto(*pat, sp);
    return absl::OkStatus();
  }

  auto* pat = findOrCreateSeqPatternForDelta(state, pat_idx, d.pattern_id());
  if (is_undo && !d.channel_existed_before()) {
    pat->channels.erase(ch_idx);
    return absl::OkStatus();
  }

  auto& data = pat->channels[ch_idx];
  if (static_cast<int>(data.steps.size()) < ChannelPatternStepData::kMaxSteps) {
    data.steps.resize(ChannelPatternStepData::kMaxSteps, false);
  }
  if (static_cast<int>(data.step_velocities.size()) <
      ChannelPatternStepData::kMaxSteps) {
    data.step_velocities.resize(ChannelPatternStepData::kMaxSteps, 0.78f);
    data.step_pitches.resize(ChannelPatternStepData::kMaxSteps, 0.0f);
    data.step_pans.resize(ChannelPatternStepData::kMaxSteps, 0.0f);
    data.step_shifts.resize(ChannelPatternStepData::kMaxSteps, 0.0f);
  }

  const int sidx = d.step_index();
  if (sidx >= 0 && sidx < ChannelPatternStepData::kMaxSteps) {
    if (d.graph_param() < 0) {
      data.steps[sidx] = is_undo ? d.old_step_enabled() : d.new_step_enabled();
    } else {
      const float val = is_undo ? d.old_value() : d.new_value();
      switch (d.graph_param()) {
        case 0:
          data.step_velocities[sidx] = val;
          break;
        case 1:
          data.step_pitches[sidx] = val;
          break;
        case 2:
          data.step_pans[sidx] = val;
          break;
        case 3:
          data.step_shifts[sidx] = val;
          break;
        default:
          break;
      }
    }
  }

  if (d.update_notes()) {
    if (is_undo) {
      data.notes.assign(d.old_notes().begin(), d.old_notes().end());
    } else {
      data.notes.assign(d.new_notes().begin(), d.new_notes().end());
    }
  }
  return absl::OkStatus();
}

void applyAttributesToTimelineClip(TimelineClip& tc,
                                   const pb::history::ClipTransformState& s) {
  tc.start_time_sec = s.start_time_sec();
  tc.duration_beats = s.duration_beats();
  tc.duration_sec = s.duration_sec();
  tc.trim_start_beats = s.trim_start_beats();
  tc.fade_in_sec = s.fade_in_sec();
  tc.fade_out_sec = s.fade_out_sec();
  tc.loop_interval_beats = s.loop_interval_beats();
  tc.muted = s.muted();
  if (tc.clip) {
    tc.clip->is_loop = s.is_loop();
    tc.clip->name = s.name();
    if (tc.clip->type == Clip::Type::AUTOMATION) {
      tc.clip->duration_beats = s.duration_beats();
    }
  }
}

TimelineClip* findTimelineClipInVector(
    std::vector<std::unique_ptr<TimelineClip>>& vec, uint32_t hint_idx,
    uint64_t clip_id, int* out_idx = nullptr) {
  if (hint_idx < vec.size() && vec[hint_idx] &&
      (clip_id == 0 || vec[hint_idx]->clip_id == clip_id)) {
    if (out_idx) *out_idx = static_cast<int>(hint_idx);
    return vec[hint_idx].get();
  }
  if (clip_id != 0) {
    for (size_t i = 0; i < vec.size(); ++i) {
      if (vec[i] && vec[i]->clip_id == clip_id) {
        if (out_idx) *out_idx = static_cast<int>(i);
        return vec[i].get();
      }
    }
  }
  if (hint_idx < vec.size() && vec[hint_idx]) {
    if (out_idx) *out_idx = static_cast<int>(hint_idx);
    return vec[hint_idx].get();
  }
  return nullptr;
}

absl::Status applyClipTransformDelta(
    ProjectState& state, uint64_t clip_id,
    const pb::history::ClipTransformState& from_s,
    const pb::history::ClipTransformState& to_s) {
  if (to_s.session_slot() >= 0) {
    Track* track =
        findTrackForDelta(state, to_s.track_index(), to_s.track_id());
    if (!track) {
      return absl::NotFoundError("Track not found for session clip transform");
    }
    auto it = track->clips.find(to_s.session_slot());
    if (it == track->clips.end() || !it->second) {
      return absl::NotFoundError("Session clip not found");
    }
    it->second->is_loop = to_s.is_loop();
    it->second->name = to_s.name();
    it->second->duration_beats = to_s.duration_beats();
    it->second->duration_sec = to_s.duration_sec();
    return absl::OkStatus();
  }

  if (to_s.lane_index() >= 0) {
    Track* track =
        findTrackForDelta(state, to_s.track_index(), to_s.track_id());
    if (!track ||
        to_s.lane_index() >= static_cast<int>(track->automation_lanes.size())) {
      return absl::NotFoundError(
          "Automation lane not found for ClipTransformDelta");
    }
    auto& lane = track->automation_lanes[to_s.lane_index()];
    TimelineClip* tc =
        findTimelineClipInVector(lane.clips, to_s.clip_index(), clip_id);
    if (!tc) {
      return absl::NotFoundError("Automation clip not found");
    }
    applyAttributesToTimelineClip(*tc, to_s);
    return absl::OkStatus();
  }

  if (from_s.track_index() != to_s.track_index()) {
    Track* src_track =
        findTrackForDelta(state, from_s.track_index(), from_s.track_id());
    if (!src_track) {
      return absl::NotFoundError(
          "Source track not found for cross-track ClipTransformDelta");
    }
    int src_idx = -1;
    TimelineClip* tc_ptr = findTimelineClipInVector(
        src_track->timeline_clips, from_s.clip_index(), clip_id, &src_idx);
    if (!tc_ptr || src_idx < 0) {
      return absl::NotFoundError("Source timeline clip not found");
    }
    auto moved = std::move(src_track->timeline_clips[src_idx]);
    src_track->timeline_clips.erase(src_track->timeline_clips.begin() +
                                    src_idx);

    Track* dst_track =
        findTrackForDelta(state, to_s.track_index(), to_s.track_id());
    if (!dst_track) {
      dst_track = GetOrCreateTrack(state, static_cast<int>(to_s.track_index()));
      if (to_s.track_id() != 0) dst_track->track_id = to_s.track_id();
    }
    applyAttributesToTimelineClip(*moved, to_s);
    const size_t insert_pos =
        std::min<size_t>(to_s.clip_index(), dst_track->timeline_clips.size());
    dst_track->timeline_clips.insert(
        dst_track->timeline_clips.begin() + insert_pos, std::move(moved));
    return absl::OkStatus();
  }

  Track* track = findTrackForDelta(state, to_s.track_index(), to_s.track_id());
  if (!track) {
    return absl::NotFoundError("Track not found for ClipTransformDelta");
  }
  TimelineClip* tc = findTimelineClipInVector(track->timeline_clips,
                                              to_s.clip_index(), clip_id);
  if (!tc) {
    return absl::NotFoundError("Timeline clip not found");
  }
  applyAttributesToTimelineClip(*tc, to_s);
  return absl::OkStatus();
}

absl::Status applyAutomationPointDelta(
    ProjectState& state, const pb::history::AutomationPointDelta& d,
    const google::protobuf::RepeatedPtrField<pb::core::AutomationPoint>&
        points) {
  Track* track = findTrackForDelta(state, d.track_index(), d.track_id());
  if (!track || d.lane_index() >= track->automation_lanes.size()) {
    return absl::NotFoundError(
        "Automation lane not found for AutomationPointDelta");
  }
  auto& lane = track->automation_lanes[d.lane_index()];
  TimelineClip* tc =
      findTimelineClipInVector(lane.clips, d.clip_index(), d.clip_id());
  if (!tc || !tc->clip) {
    return absl::NotFoundError("Automation clip not found");
  }
  tc->clip->automation_points.assign(points.begin(), points.end());
  return absl::OkStatus();
}

absl::Status applyTrackEntityDelta(ProjectState& state,
                                   const pb::history::TrackEntityDelta& d,
                                   bool is_undo) {
  const int tidx = static_cast<int>(d.track_index());
  if (d.lane_index() >= 0) {
    if (is_undo && !d.existed_before()) {
      state.tracks.erase(tidx);
      return absl::OkStatus();
    }
    Track* track = findTrackForDelta(state, d.track_index(), d.track_id());
    if (!track && !is_undo && !d.existed_before()) {
      track = GetOrCreateTrack(state, tidx);
      if (d.track_id() != 0) track->track_id = d.track_id();
    }
    if (!track) {
      return absl::NotFoundError("Track not found for TrackEntityDelta lane");
    }
    const size_t lidx = static_cast<size_t>(d.lane_index());
    const bool has_old = d.has_old_lane();
    const bool has_new = d.has_new_lane();
    if (has_old && has_new) {
      auto lane = BuildAutomationLaneFromProto(
          state, is_undo ? d.old_lane() : d.new_lane());
      if (lidx < track->automation_lanes.size()) {
        track->automation_lanes[lidx] = std::move(lane);
      } else {
        track->automation_lanes.push_back(std::move(lane));
      }
      return absl::OkStatus();
    }
    if (!has_old && has_new) {
      if (is_undo) {
        track->RemoveAutomationLane(static_cast<int>(lidx));
      } else {
        auto lane = BuildAutomationLaneFromProto(state, d.new_lane());
        if (lidx <= track->automation_lanes.size()) {
          track->automation_lanes.insert(
              track->automation_lanes.begin() + static_cast<ptrdiff_t>(lidx),
              std::move(lane));
        } else {
          track->automation_lanes.push_back(std::move(lane));
        }
      }
      return absl::OkStatus();
    }
    if (has_old && !has_new) {
      if (is_undo) {
        auto lane = BuildAutomationLaneFromProto(state, d.old_lane());
        if (lidx <= track->automation_lanes.size()) {
          track->automation_lanes.insert(
              track->automation_lanes.begin() + static_cast<ptrdiff_t>(lidx),
              std::move(lane));
        } else {
          track->automation_lanes.push_back(std::move(lane));
        }
      } else {
        track->RemoveAutomationLane(static_cast<int>(lidx));
      }
      return absl::OkStatus();
    }
    return absl::OkStatus();
  }

  const bool should_exist = is_undo ? d.existed_before() : d.exists_after();
  if (!should_exist) {
    state.tracks.erase(tidx);
    return absl::OkStatus();
  }
  const bool has_target = is_undo ? d.has_old_track() : d.has_new_track();
  if (has_target) {
    RestoreTrackFromProto(state, is_undo ? d.old_track() : d.new_track());
  } else {
    Track* track = GetOrCreateTrack(state, tidx);
    if (d.track_id() != 0) track->track_id = d.track_id();
  }
  return absl::OkStatus();
}

absl::Status applyPluginEntityDelta(ProjectState& state,
                                    const pb::history::PluginEntityDelta& d,
                                    bool is_undo) {
  Track* track = findTrackForDelta(state, d.track_index(), d.track_id());
  if (!track) {
    return absl::NotFoundError("Track not found for PluginEntityDelta");
  }
  if (d.op_type() == pb::history::PluginEntityDelta::OP_REORDER) {
    const int from_idx =
        static_cast<int>(is_undo ? d.target_plugin_index() : d.plugin_index());
    const int to_idx =
        static_cast<int>(is_undo ? d.plugin_index() : d.target_plugin_index());
    track->ReorderPlugin(from_idx, to_idx);
    return absl::OkStatus();
  }

  const size_t pidx = static_cast<size_t>(d.plugin_index());
  const bool has_old = d.has_old_plugin();
  const bool has_new = d.has_new_plugin();

  if (has_old && has_new) {
    const auto& proto = is_undo ? d.old_plugin() : d.new_plugin();
    const bool bp = is_undo ? d.old_bypassed() : d.new_bypassed();
    const float mix = is_undo ? d.old_mix() : d.new_mix();
    if (!RestoreSinglePluginFromProto(state, *track, pidx, proto, bp, mix,
                                      /*replace_existing=*/true)) {
      return absl::InternalError("Failed to restore replaced plugin");
    }
    return absl::OkStatus();
  }
  if (!has_old && has_new) {
    if (is_undo) {
      if (!track->RemovePlugin(static_cast<int>(pidx))) {
        return absl::NotFoundError("Plugin not found for removal on undo");
      }
      return absl::OkStatus();
    } else {
      if (!RestoreSinglePluginFromProto(state, *track, pidx, d.new_plugin(),
                                        d.new_bypassed(), d.new_mix(),
                                        /*replace_existing=*/false)) {
        return absl::InternalError("Failed to restore inserted plugin");
      }
      return absl::OkStatus();
    }
  }
  if (has_old && !has_new) {
    if (is_undo) {
      if (!RestoreSinglePluginFromProto(state, *track, pidx, d.old_plugin(),
                                        d.old_bypassed(), d.old_mix(),
                                        /*replace_existing=*/false)) {
        return absl::InternalError("Failed to restore removed plugin on undo");
      }
      return absl::OkStatus();
    } else {
      if (!track->RemovePlugin(static_cast<int>(pidx))) {
        return absl::NotFoundError("Plugin not found for removal on redo");
      }
      return absl::OkStatus();
    }
  }
  return absl::OkStatus();
}

absl::Status applyClipEntityDelta(ProjectState& state,
                                  const pb::history::ClipEntityDelta& d,
                                  bool is_undo) {
  Track* track = findTrackForDelta(state, d.track_index(), d.track_id());
  if (!track) {
    return absl::NotFoundError("Track not found for ClipEntityDelta");
  }

  if (d.session_slot() >= 0) {
    const int slot = d.session_slot();
    const bool has_target =
        is_undo ? d.has_old_session_clip() : d.has_new_session_clip();
    if (!has_target) {
      track->DeleteClip(slot);
      return absl::OkStatus();
    }
    const auto& proto = is_undo ? d.old_session_clip() : d.new_session_clip();
    track->clips[slot] = BuildClipFromProto(proto, state.sample_rate);
    return absl::OkStatus();
  }

  std::vector<std::unique_ptr<TimelineClip>>* clips_vec =
      &track->timeline_clips;
  if (d.lane_index() >= 0) {
    const size_t lidx = static_cast<size_t>(d.lane_index());
    if (lidx >= track->automation_lanes.size()) {
      return absl::NotFoundError(
          "Automation lane not found for ClipEntityDelta");
    }
    clips_vec = &track->automation_lanes[lidx].clips;
  }

  const size_t cidx = static_cast<size_t>(d.clip_index());
  const bool has_old = d.has_old_timeline_clip();
  const bool has_new = d.has_new_timeline_clip();
  auto removeFromVec = [&]() {
    if (d.clip_id() != 0) {
      for (size_t i = 0; i < clips_vec->size(); ++i) {
        if ((*clips_vec)[i] && (*clips_vec)[i]->clip_id == d.clip_id()) {
          clips_vec->erase(clips_vec->begin() + static_cast<ptrdiff_t>(i));
          return;
        }
      }
    }
    if (cidx < clips_vec->size()) {
      clips_vec->erase(clips_vec->begin() + static_cast<ptrdiff_t>(cidx));
    }
  };
  auto insertIntoVec = [&](std::unique_ptr<TimelineClip> tc) {
    if (cidx <= clips_vec->size()) {
      clips_vec->insert(clips_vec->begin() + static_cast<ptrdiff_t>(cidx),
                        std::move(tc));
    } else {
      clips_vec->push_back(std::move(tc));
    }
  };

  if (has_old && has_new) {
    const auto& proto = is_undo ? d.old_timeline_clip() : d.new_timeline_clip();
    auto tc = BuildTimelineClipFromProto(state, proto);
    if (cidx < clips_vec->size()) {
      (*clips_vec)[cidx] = std::move(tc);
    } else {
      clips_vec->push_back(std::move(tc));
    }
    return absl::OkStatus();
  }
  if (!has_old && has_new) {
    if (is_undo) {
      removeFromVec();
    } else {
      insertIntoVec(BuildTimelineClipFromProto(state, d.new_timeline_clip()));
    }
    return absl::OkStatus();
  }
  if (has_old && !has_new) {
    if (is_undo) {
      insertIntoVec(BuildTimelineClipFromProto(state, d.old_timeline_clip()));
    } else {
      removeFromVec();
    }
    return absl::OkStatus();
  }

  return absl::OkStatus();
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
    case pb::history::DeltaOp::kMidiNote: {
      const auto& d = op.midi_note();
      return applyMidiNoteDelta(state, d, d.old_events(),
                                d.old_duration_beats());
    }
    case pb::history::DeltaOp::kStepSeq:
      return applyStepSequencerDelta(state, op.step_seq(), /*is_undo=*/true);
    case pb::history::DeltaOp::kClipTransform: {
      const auto& d = op.clip_transform();
      return applyClipTransformDelta(state, d.clip_id(), d.new_state(),
                                     d.old_state());
    }
    case pb::history::DeltaOp::kAutomationPoint: {
      const auto& d = op.automation_point();
      return applyAutomationPointDelta(state, d, d.old_points());
    }
    case pb::history::DeltaOp::kTrackEntity:
      return applyTrackEntityDelta(state, op.track_entity(), /*is_undo=*/true);
    case pb::history::DeltaOp::kPluginEntity:
      return applyPluginEntityDelta(state, op.plugin_entity(),
                                    /*is_undo=*/true);
    case pb::history::DeltaOp::kClipEntity:
      return applyClipEntityDelta(state, op.clip_entity(), /*is_undo=*/true);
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
    case pb::history::DeltaOp::kMidiNote: {
      const auto& d = op.midi_note();
      return applyMidiNoteDelta(state, d, d.new_events(),
                                d.new_duration_beats());
    }
    case pb::history::DeltaOp::kStepSeq:
      return applyStepSequencerDelta(state, op.step_seq(), /*is_undo=*/false);
    case pb::history::DeltaOp::kClipTransform: {
      const auto& d = op.clip_transform();
      return applyClipTransformDelta(state, d.clip_id(), d.old_state(),
                                     d.new_state());
    }
    case pb::history::DeltaOp::kAutomationPoint: {
      const auto& d = op.automation_point();
      return applyAutomationPointDelta(state, d, d.new_points());
    }
    case pb::history::DeltaOp::kTrackEntity:
      return applyTrackEntityDelta(state, op.track_entity(), /*is_undo=*/false);
    case pb::history::DeltaOp::kPluginEntity:
      return applyPluginEntityDelta(state, op.plugin_entity(),
                                    /*is_undo=*/false);
    case pb::history::DeltaOp::kClipEntity:
      return applyClipEntityDelta(state, op.clip_entity(), /*is_undo=*/false);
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
  const auto* undone = history.undoTransaction();
  if (!undone) return false;
  return applyTransactionUndo(state, *undone).ok();
}

bool redoProjectTransaction(ProjectState& state, HistoryManager& history,
                            int branch_index) {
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
