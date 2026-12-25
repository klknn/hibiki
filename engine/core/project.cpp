#include "engine/core/project.hpp"

#include <filesystem>
#include <fstream>
#include <set>

#include "absl/log/check.h"
#include "absl/log/log.h"
#include "engine/core/audio_file.hpp"
#include "engine/core/math.hpp"
#include "engine/core/midi.hpp"
#include "engine/instruments/builtin_drum_machine.hpp"
#include "engine/ipc/ipc.hpp"
#include "pb/core.pb.h"
#include "pb/notifications.pb.h"

extern void d_apply_track_gain_and_pan(double* bufferL, double* bufferR,
                                       int blockSize, float volume, float pan,
                                       bool audible, float* outPeakL,
                                       float* outPeakR);
extern void d_accumulate_mix(const double* trackL, const double* trackR,
                             double* masterL, double* masterR, int blockSize);
extern void d_render_audio_clip_block(
    const float* audioData, int audioLen, int numChannels, bool isLoop,
    int trimSamples, int startSample, int loopLen, double clipLocalTime,
    double clipDuration, double fadeInSec, double fadeOutSec, double sampleRate,
    double* bufferL, double* bufferR, int blockSize);
extern double d_eval_fade_curve(double t, int curveType);
extern void d_render_audio_clip_block_ex(
    const float* audioData, int audioLen, int numChannels, bool isLoop,
    int trimSamples, int startSample, int loopLen, double clipLocalTime,
    double clipDuration, double fadeInSec, double fadeOutSec, int fadeCurveType,
    double xfadeInSec, double xfadeOutSec, double gainLinear, bool reversed,
    double sampleRate, double* bufferL, double* bufferR, int blockSize);
extern void d_accumulate_aux_send(const double* srcL, const double* srcR,
                                  double* dstL, double* dstR, int blockSize,
                                  float level);
extern void d_double_to_float_stereo(const double* srcL, const double* srcR,
                                     float* dstL, float* dstR, int blockSize);
extern void d_float_to_double_stereo(const float* srcL, const float* srcR,
                                     double* dstL, double* dstR, int blockSize);
extern void d_render_session_audio_clip_block(const float* audioData,
                                              int audioLen, int numChannels,
                                              bool isLoop, int startSample,
                                              double* bufferL, double* bufferR,
                                              int blockSize);

extern "C" {
void d_apply_track_gain_and_pan_smoothed(double* bufferL, double* bufferR,
                                         int blockSize, float volume, float pan,
                                         bool audible, double sampleRate,
                                         ParamSmootherD* volSmoother,
                                         ParamSmootherD* panSmoother,
                                         float* outPeakL, float* outPeakR);
void d_apply_track_eq_and_stereo_sep(double* bufL, double* bufR, int blockSize,
                                     double sampleRate, float eqLow,
                                     float eqMid, float eqHigh, float stereoSep,
                                     double* eqState24);
void d_blend_dry_wet(const double* dryL, const double* dryR, double* wetL,
                     double* wetR, int blockSize, float mix);
void d_apply_track_eq_and_stereo_sep_f32(float* bufL, float* bufR,
                                         int blockSize, double sampleRate,
                                         float eqLow, float eqMid, float eqHigh,
                                         float stereoSep, double* eqState24);
void d_blend_dry_wet_f32(const float* dryL, const float* dryR, float* wetL,
                         float* wetR, int blockSize, float mix);
}

namespace hibiki {

double beatsToSec(double beats, double bpm) {
  CHECK_GT(bpm, 0);
  return beats * 60.0 / bpm;
}

Track* GetOrCreateTrack(ProjectState& state, int track_index) {
  auto it = state.tracks.find(track_index);
  if (it == state.tracks.end()) {
    auto track = std::make_unique<Track>(track_index);
    track->track_id = state.allocEntityId();
    Track* ptr = track.get();
    state.tracks[track_index] = std::move(track);
    return ptr;
  }
  if (it->second && it->second->track_id == 0) {
    it->second->track_id = state.allocEntityId();
  }
  return it->second.get();
}

void EnsureProjectEntityIds(ProjectState& state) {
  for (auto& ch : state.sequencer_channels) {
    if (ch.channel_id == 0) ch.channel_id = state.allocEntityId();
  }
  for (auto& pat : state.sequencer_patterns) {
    if (pat.pattern_id == 0) pat.pattern_id = state.allocEntityId();
  }
  for (auto& [idx, track] : state.tracks) {
    if (!track) continue;
    if (track->track_id == 0) track->track_id = state.allocEntityId();
    if (track->plugin_ids.size() < track->plugins.size()) {
      track->plugin_ids.resize(track->plugins.size(), 0);
    }
    for (size_t pi = 0; pi < track->plugins.size(); ++pi) {
      if (track->plugin_ids[pi] == 0) {
        track->plugin_ids[pi] = state.allocEntityId();
      }
    }
    for (auto& tc : track->timeline_clips) {
      if (!tc) continue;
      if (tc->clip_id == 0) tc->clip_id = state.allocEntityId();
      if (tc->pattern_index >= 0 && tc->pattern_id == 0) {
        for (const auto& pat : state.sequencer_patterns) {
          if (pat.pattern_index == tc->pattern_index) {
            tc->pattern_id = pat.pattern_id;
            break;
          }
        }
      }
    }
    for (auto& lane : track->automation_lanes) {
      if (lane.plugin_id == 0 && lane.plugin_idx >= 0 &&
          lane.plugin_idx < static_cast<int>(track->plugin_ids.size())) {
        lane.plugin_id = track->plugin_ids[lane.plugin_idx];
      }
      for (auto& tc : lane.clips) {
        if (tc && tc->clip_id == 0) tc->clip_id = state.allocEntityId();
      }
    }
  }
}

static void SerializeClipMidiEvents(const Clip& clip,
                                    pb::core::Clip* proto_clip) {
  if (clip.type == Clip::Type::MIDI) {
    proto_clip->set_type(pb::core::CLIP_TYPE_MIDI);
  } else if (clip.type == Clip::Type::AUTOMATION) {
    proto_clip->set_type(pb::core::CLIP_TYPE_AUTOMATION);
  } else {
    proto_clip->set_type(pb::core::CLIP_TYPE_AUDIO);
  }
  proto_clip->set_path(clip.path);
  proto_clip->set_name(clip.name);
  proto_clip->set_is_loop(clip.is_loop);
  proto_clip->set_duration_beats(clip.duration_beats);
  proto_clip->set_duration_sec(clip.duration_sec);

  for (float val : clip.waveform_summary) {
    proto_clip->add_waveform_summary(val);
  }
  for (float val : clip.spectrogram_summary) {
    proto_clip->add_spectrogram_summary(val);
  }
  for (const auto& pt : clip.automation_points) {
    *proto_clip->add_automation_points() = pt;
  }

  if (clip.type == Clip::Type::MIDI) {
    const double ppq = 480.0;
    proto_clip->set_resolution(ppq);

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
        auto* pme = proto_clip->add_midi_events();
        pme->set_tick(std::round(ev.beats * ppq));
        pme->set_pitch(ev.note);
        pme->set_duration_ticks(std::round(duration * ppq));
        pme->set_velocity(ev.velocity);
      }
    }
  }
}

hibiki::pb::core::Clip BuildSessionClipProto(const Clip& clip) {
  hibiki::pb::core::Clip pc;
  SerializeClipMidiEvents(clip, &pc);
  return pc;
}

hibiki::pb::core::Plugin BuildPluginProto(const Track& track, size_t pi) {
  hibiki::pb::core::Plugin ps;
  if (pi >= track.plugins.size() || !track.plugins[pi]) return ps;
  const auto& plugin = track.plugins[pi];
  ps.set_path(plugin->getPath());
  ps.set_plugin_index(plugin->getPluginIndex());
  ps.set_sub_plugin_index(plugin->getPluginIndex());
  ps.set_plugin_id(track.GetPluginId(pi));
  ps.set_name(plugin->getName());
  ps.set_is_instrument(plugin->isInstrument());

  std::vector<uint8_t> stateBytes;
  if (plugin->getState(stateBytes)) {
    ps.set_state(reinterpret_cast<const char*>(stateBytes.data()),
                 stateBytes.size());
  }

  int num_params = plugin->getParameterCount();
  for (int p = 0; p < num_params; ++p) {
    VstParamInfo info;
    if (plugin->getParameterInfo(p, info)) {
      double val = plugin->getParameterValue(info.id);
      auto* param = ps.add_params();
      param->set_id(info.id);
      param->set_name(info.name);
      param->set_default_value(static_cast<float>(info.defaultValue));
      param->set_current_value(static_cast<float>(val));
    }
  }

  auto sc_it = track.plugin_sidechain.find(static_cast<int>(pi));
  if (sc_it != track.plugin_sidechain.end() &&
      sc_it->second.source_track_index >= 0) {
    ps.set_sidechain_track_index(sc_it->second.source_track_index);
    ps.set_sidechain_pre_fader(sc_it->second.pre_fader);
  }
  auto ms_it = track.plugin_midi_source.find(static_cast<int>(pi));
  if (ms_it != track.plugin_midi_source.end() && ms_it->second >= 0) {
    ps.set_midi_source_track_index(ms_it->second);
  }

  if (auto* dm = dynamic_cast<BuiltinDrumMachine*>(plugin.get())) {
    dm->serializeState(ps.mutable_drum_machine_state());
  }
  return ps;
}

hibiki::pb::core::AutomationLane BuildAutomationLaneProto(
    size_t lane_idx, const AutomationLane& lane,
    const std::vector<std::unique_ptr<IPlugin>>& plugins) {
  hibiki::pb::core::AutomationLane als;
  als.set_lane_id(static_cast<uint32_t>(lane_idx));
  als.set_plugin_index(lane.plugin_idx);
  als.set_plugin_id(lane.plugin_id);
  als.set_param_id(lane.param_id);
  if (lane.plugin_idx >= 0 &&
      lane.plugin_idx < static_cast<int>(plugins.size()) &&
      plugins[lane.plugin_idx]) {
    auto& plug = plugins[lane.plugin_idx];
    int nparams = plug->getParameterCount();
    for (int p = 0; p < nparams; ++p) {
      VstParamInfo info;
      if (plug->getParameterInfo(p, info) && info.id == lane.param_id) {
        als.set_param_name(info.name);
        break;
      }
    }
  }
  for (size_t cidx = 0; cidx < lane.clips.size(); ++cidx) {
    const auto& tc = lane.clips[cidx];
    if (!tc || !tc->clip) continue;
    auto* tcs = als.add_clips();
    tcs->set_clip_index(static_cast<uint32_t>(cidx));
    tcs->set_clip_id(tc->clip_id);
    auto* clip = tcs->mutable_clip();
    clip->set_type(hibiki::pb::core::CLIP_TYPE_AUTOMATION);
    clip->set_name(tc->clip->name);
    clip->set_duration_beats(tc->duration_beats);
    tcs->set_start_time_sec(tc->start_time_sec);
    for (const auto& pt : tc->clip->automation_points) {
      *clip->add_automation_points() = pt;
    }
  }
  return als;
}

hibiki::pb::core::TimelineClip BuildTimelineClipProto(int clip_idx,
                                                      const TimelineClip& tc) {
  hibiki::pb::core::TimelineClip tcs;
  tcs.set_clip_index(static_cast<uint32_t>(clip_idx));
  tcs.set_clip_id(tc.clip_id);
  tcs.set_start_time_sec(static_cast<float>(tc.start_time_sec));
  tcs.set_alias_source(tc.alias_source);
  tcs.set_fade_in_sec(static_cast<float>(tc.fade_in_sec));
  tcs.set_fade_out_sec(static_cast<float>(tc.fade_out_sec));
  tcs.set_fade_curve(static_cast<pb::core::FadeCurveType>(tc.fade_curve));
  tcs.set_gain_db(tc.gain_db);
  tcs.set_reversed(tc.reversed);
  tcs.set_muted(tc.muted);
  tcs.set_duration_beats(static_cast<float>(tc.duration_beats));
  tcs.set_loop_interval_beats(static_cast<float>(tc.loop_interval_beats));
  if (tc.pattern_index >= 0) tcs.set_pattern_index(tc.pattern_index);
  if (tc.pattern_id != 0) tcs.set_pattern_id(tc.pattern_id);
  tcs.set_warp_mode(
      static_cast<pb::core::WarpMode>(static_cast<int>(tc.warp_mode)));
  tcs.set_original_bpm(tc.original_bpm);
  tcs.set_pitch_semitones(tc.pitch_semitones);
  for (const auto& wm : tc.warp_markers) {
    auto* pm = tcs.add_warp_markers();
    pm->set_sample_pos(wm.sample_pos);
    pm->set_beat_pos(wm.beat_pos);
  }
  for (const auto& cal : tc.clip_automation_lanes) {
    auto* pl = tcs.add_clip_automation_lanes();
    pl->set_plugin_index(static_cast<uint32_t>(cal.plugin_idx));
    pl->set_plugin_id(cal.plugin_id);
    pl->set_param_id(cal.param_id);
    pl->set_param_name(cal.param_name);
    pl->set_target_track_index(cal.target_track_index);
    for (const auto& pt : cal.points) {
      *pl->add_points() = pt;
    }
  }

  if (tc.clip) {
    auto* clip = tcs.mutable_clip();
    SerializeClipMidiEvents(*tc.clip, clip);
    clip->set_duration_sec(static_cast<float>(tc.duration_sec));
    clip->set_trim_start_beats(static_cast<float>(tc.trim_start_beats));
  }
  return tcs;
}

hibiki::pb::core::Track BuildTrackProto(int idx, const Track& track) {
  hibiki::pb::core::Track ts;
  ts.set_track_index(static_cast<uint32_t>(idx));
  ts.set_track_id(track.track_id);
  ts.set_name(track.name);
  ts.set_record_armed(track.record_armed);
  ts.set_input_device_id(track.input_device_id);
  ts.set_input_channel_start(track.input_channel_start);
  ts.set_input_stereo(track.input_stereo);
  ts.set_midi_input_device_id(track.midi_input_device_id);
  ts.set_track_type(
      static_cast<pb::core::TrackType>(static_cast<int>(track.track_type)));
  ts.set_output_track_index(track.output_track_index);
  for (const auto& send : track.aux_sends) {
    auto* as = ts.add_aux_sends();
    as->set_aux_track_index(send.aux_track_index);
    as->set_level(send.level);
    as->set_pre_fader(send.pre_fader);
  }
  ts.set_group_parent_index(track.group_parent_index);
  ts.set_volume(track.volume);
  ts.set_pan(track.pan);
  ts.set_muted(track.muted);
  ts.set_soloed(track.soloed);
  ts.set_eq_low(track.eq_low);
  ts.set_eq_mid(track.eq_mid);
  ts.set_eq_high(track.eq_high);
  ts.set_stereo_sep(track.stereo_sep);
  for (const auto& [bp_idx, is_bp] : track.plugin_bypass) {
    if (is_bp) ts.add_bypassed_plugins(bp_idx);
  }
  for (size_t pi = 0; pi < track.plugins.size(); ++pi) {
    ts.add_plugin_mix(track.GetPluginMix(static_cast<int>(pi)));
  }
  if (track.freeze_state.is_frozen ||
      !track.freeze_state.frozen_wav_path.empty()) {
    auto* fs = ts.mutable_freeze_state();
    fs->set_is_frozen(track.freeze_state.is_frozen);
    fs->set_frozen_wav_path(track.freeze_state.frozen_wav_path);
    fs->set_frozen_revision(track.freeze_state.frozen_revision);
    fs->set_tail_sec(track.freeze_state.tail_sec);
    fs->set_sample_rate(track.freeze_state.sample_rate);
    fs->set_duration_sec(track.freeze_state.duration_sec);
  }

  for (size_t pi = 0; pi < track.plugins.size(); ++pi) {
    const auto& plugin = track.plugins[pi];
    if (!plugin) continue;
    auto* ps = ts.add_plugins();
    ps->set_path(plugin->getPath());
    ps->set_plugin_index(plugin->getPluginIndex());
    ps->set_sub_plugin_index(plugin->getPluginIndex());
    ps->set_plugin_id(track.GetPluginId(pi));
    ps->set_name(plugin->getName());
    ps->set_is_instrument(plugin->isInstrument());

    // Save binary plugin state
    std::vector<uint8_t> stateBytes;
    if (plugin->getState(stateBytes)) {
      ps->set_state(reinterpret_cast<const char*>(stateBytes.data()),
                    stateBytes.size());
    }

    int num_params = plugin->getParameterCount();
    for (int p = 0; p < num_params; ++p) {
      VstParamInfo info;
      if (plugin->getParameterInfo(p, info)) {
        double val = plugin->getParameterValue(info.id);
        auto* param = ps->add_params();
        param->set_id(info.id);
        param->set_name(info.name);
        param->set_default_value(static_cast<float>(info.defaultValue));
        param->set_current_value(static_cast<float>(val));
      }
    }

    // Save sidechain routes (keyed by chain slot index `pi`)
    auto sc_it = track.plugin_sidechain.find(static_cast<int>(pi));
    if (sc_it != track.plugin_sidechain.end() &&
        sc_it->second.source_track_index >= 0) {
      ps->set_sidechain_track_index(sc_it->second.source_track_index);
      ps->set_sidechain_pre_fader(sc_it->second.pre_fader);
    }
    auto ms_it = track.plugin_midi_source.find(static_cast<int>(pi));
    if (ms_it != track.plugin_midi_source.end() && ms_it->second >= 0) {
      ps->set_midi_source_track_index(ms_it->second);
    }

    if (auto* dm = dynamic_cast<BuiltinDrumMachine*>(plugin.get())) {
      dm->serializeState(ps->mutable_drum_machine_state());
    }
  }

  for (const auto& [slot, clip] : track.clips) {
    if (!clip) continue;
    auto* ss = ts.add_session_slots();
    ss->set_slot_index(slot);
    SerializeClipMidiEvents(*clip, ss->mutable_clip());
  }

  for (size_t tc_idx = 0; tc_idx < track.timeline_clips.size(); ++tc_idx) {
    const auto& tc = track.timeline_clips[tc_idx];
    if (!tc || !tc->clip) continue;
    *ts.add_timeline_clips() =
        BuildTimelineClipProto(static_cast<int>(tc_idx), *tc);
  }

  for (size_t lane_idx = 0; lane_idx < track.automation_lanes.size();
       ++lane_idx) {
    const auto& lane = track.automation_lanes[lane_idx];
    auto* als = ts.add_automation_lanes();
    als->set_lane_id(static_cast<uint32_t>(lane_idx));
    als->set_plugin_index(lane.plugin_idx);
    als->set_plugin_id(lane.plugin_id);
    als->set_param_id(lane.param_id);
    if (lane.plugin_idx >= 0 &&
        lane.plugin_idx < static_cast<int>(track.plugins.size()) &&
        track.plugins[lane.plugin_idx]) {
      auto& plug = track.plugins[lane.plugin_idx];
      int nparams = plug->getParameterCount();
      for (int p = 0; p < nparams; ++p) {
        VstParamInfo info;
        if (plug->getParameterInfo(p, info) && info.id == lane.param_id) {
          als->set_param_name(info.name);
          break;
        }
      }
    }
    for (size_t cidx = 0; cidx < lane.clips.size(); ++cidx) {
      const auto& tc = lane.clips[cidx];
      if (!tc || !tc->clip) continue;
      auto* tcs = als->add_clips();
      tcs->set_clip_index(static_cast<uint32_t>(cidx));
      tcs->set_clip_id(tc->clip_id);
      auto* clip = tcs->mutable_clip();
      clip->set_type(hibiki::pb::core::CLIP_TYPE_AUTOMATION);
      clip->set_name(tc->clip->name);
      clip->set_duration_beats(tc->duration_beats);
      tcs->set_start_time_sec(tc->start_time_sec);
      for (const auto& pt : tc->clip->automation_points) {
        *clip->add_automation_points() = pt;
      }
    }
  }
  for (size_t mi = 0; mi < track.midi_effects.size(); ++mi) {
    const auto& slot = track.midi_effects[mi];
    if (!slot.effect) continue;
    auto* ms = ts.add_midi_effects();
    ms->set_index(static_cast<uint32_t>(mi));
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
  return ts;
}

hibiki::pb::core::SequencerChannel BuildSequencerChannelProto(
    const SequencerChannel& ch) {
  hibiki::pb::core::SequencerChannel sc;
  sc.set_channel_index(static_cast<uint32_t>(ch.channel_index));
  sc.set_channel_id(ch.channel_id);
  sc.set_name(ch.name);
  sc.set_uri(ch.uri);
  sc.set_category(ch.category);
  sc.set_color(ch.color);
  sc.set_mixer_insert(ch.mixer_insert);
  sc.set_volume(ch.volume);
  sc.set_pan(ch.pan);
  sc.set_muted(ch.muted);
  sc.set_soloed(ch.soloed);
  return sc;
}

hibiki::pb::core::SequencerPattern BuildSequencerPatternProto(
    const ProjectState& state, const SequencerPattern& pat) {
  hibiki::pb::core::SequencerPattern sp;
  sp.set_pattern_index(static_cast<uint32_t>(pat.pattern_index));
  sp.set_pattern_id(pat.pattern_id);
  sp.set_name(pat.name);
  sp.set_color(pat.color);
  sp.set_length_steps(pat.length_steps);
  const int emit_steps = std::clamp(pat.length_steps, 16, 64);
  for (const auto& [ch_idx, data] : pat.channels) {
    auto* cp = sp.add_channels();
    cp->set_channel_index(static_cast<uint32_t>(ch_idx));
    for (const auto& ch : state.sequencer_channels) {
      if (ch.channel_index == ch_idx) {
        cp->set_channel_id(ch.channel_id);
        break;
      }
    }
    const int ns = std::min(static_cast<int>(data.steps.size()), emit_steps);
    for (int s = 0; s < ns; ++s) cp->add_steps(data.steps[s]);
    for (int s = 0; s < std::min(static_cast<int>(data.step_velocities.size()),
                                 emit_steps);
         ++s) {
      cp->add_step_velocities(data.step_velocities[s]);
    }
    for (int s = 0;
         s < std::min(static_cast<int>(data.step_pitches.size()), emit_steps);
         ++s) {
      cp->add_step_pitches(data.step_pitches[s]);
    }
    for (int s = 0;
         s < std::min(static_cast<int>(data.step_pans.size()), emit_steps);
         ++s) {
      cp->add_step_pans(data.step_pans[s]);
    }
    for (int s = 0;
         s < std::min(static_cast<int>(data.step_shifts.size()), emit_steps);
         ++s) {
      cp->add_step_shifts(data.step_shifts[s]);
    }
    for (const auto& ev : data.notes) *cp->add_notes() = ev;
  }
  for (const auto& cal : pat.clip_automation_lanes) {
    auto* pl = sp.add_clip_automation_lanes();
    pl->set_plugin_index(static_cast<uint32_t>(cal.plugin_idx));
    pl->set_plugin_id(cal.plugin_id);
    pl->set_param_id(cal.param_id);
    pl->set_param_name(cal.param_name);
    pl->set_target_track_index(cal.target_track_index);
    for (const auto& pt : cal.points) {
      *pl->add_points() = pt;
    }
  }
  return sp;
}

// Helper: populate a Project protobuf from a ProjectState
hibiki::pb::core::GlobalModulator BuildGlobalModulatorProto(
    const GlobalModulator& mod) {
  hibiki::pb::core::GlobalModulator m;
  m.set_modifier_id(mod.modifier_id);
  m.set_name(mod.name);
  m.set_type(static_cast<hibiki::pb::core::ModulatorType>(mod.type));
  m.set_enabled(mod.enabled);
  m.set_lfo_shape(static_cast<hibiki::pb::core::LfoShape>(mod.lfo_shape));
  m.set_rate_hz(mod.rate_hz);
  m.set_sync_to_tempo(mod.sync_to_tempo);
  m.set_phase_offset(mod.phase_offset);
  m.set_source_track_index(mod.source_track_index);
  m.set_source_track_id(mod.source_track_id);
  m.set_attack_ms(mod.attack_ms);
  m.set_release_ms(mod.release_ms);
  m.set_env_gain(mod.env_gain);
  m.set_env_use_rms(mod.env_use_rms);
  m.set_num_steps(mod.num_steps);
  for (float sv : mod.step_values) {
    m.add_step_values(sv);
  }
  m.set_step_smooth(mod.step_smooth);
  m.set_macro_value(mod.macro_value);
  for (const auto& d : mod.destinations) {
    auto* dp = m.add_destinations();
    dp->set_track_index(d.track_index);
    dp->set_track_id(d.track_id);
    dp->set_plugin_index(d.plugin_index);
    dp->set_plugin_id(d.plugin_id);
    dp->set_param_id(d.param_id);
    dp->set_depth(d.depth);
    dp->set_bipolar(d.bipolar);
    dp->set_param_name(d.param_name);
  }
  return m;
}

GlobalModulator BuildGlobalModulatorFromProto(
    ProjectState& state, const hibiki::pb::core::GlobalModulator& m_data) {
  GlobalModulator mod;
  if (m_data.modifier_id() != 0) {
    mod.modifier_id = m_data.modifier_id();
    state.advanceEntityIdWatermark(mod.modifier_id);
  } else {
    mod.modifier_id = state.allocEntityId();
  }
  mod.name = m_data.name();
  mod.type = static_cast<GlobalModulator::Type>(m_data.type());
  mod.enabled = m_data.enabled();
  mod.lfo_shape = static_cast<GlobalModulator::LfoShape>(m_data.lfo_shape());
  mod.rate_hz = m_data.rate_hz() > 0.0f ? m_data.rate_hz() : 1.0f;
  mod.sync_to_tempo = m_data.sync_to_tempo();
  mod.phase_offset = m_data.phase_offset();
  mod.source_track_index = m_data.source_track_index();
  mod.source_track_id = m_data.source_track_id();
  mod.attack_ms = m_data.attack_ms() > 0.0f ? m_data.attack_ms() : 5.0f;
  mod.release_ms = m_data.release_ms() > 0.0f ? m_data.release_ms() : 120.0f;
  mod.env_gain = m_data.env_gain() > 0.0f ? m_data.env_gain() : 1.0f;
  mod.env_use_rms = m_data.env_use_rms();
  mod.num_steps =
      m_data.num_steps() > 0
          ? std::clamp(m_data.num_steps(), 1, GlobalModifierD::kMaxSteps)
          : 16;
  mod.step_values.clear();
  if (m_data.step_values_size() > 0) {
    for (float sv : m_data.step_values()) {
      mod.step_values.push_back(std::clamp(sv, 0.0f, 1.0f));
    }
  } else {
    mod.step_values.assign(static_cast<size_t>(mod.num_steps), 0.5f);
  }
  mod.step_smooth = std::clamp(m_data.step_smooth(), 0.0f, 1.0f);
  mod.macro_value = std::clamp(m_data.macro_value(), 0.0f, 1.0f);
  for (const auto& dp : m_data.destinations()) {
    ModulationDestination d;
    d.track_index = dp.track_index();
    d.track_id = dp.track_id();
    d.plugin_index = dp.plugin_index();
    d.plugin_id = dp.plugin_id();
    d.param_id = dp.param_id();
    d.depth = std::clamp(dp.depth(), -1.0f, 1.0f);
    d.bipolar = dp.bipolar();
    d.param_name = dp.param_name();
    mod.destinations.push_back(std::move(d));
  }
  mod.syncConfigToRt();
  return mod;
}

hibiki::pb::core::Project BuildProjectSnapshot(const ProjectState& state) {
  hibiki::pb::core::Project project;
  project.set_bpm(state.bpm);
  project.set_playhead_sec(state.playhead_pos_sec);
  project.set_transport_state(state.is_recording.load()
                                  ? pb::core::TRANSPORT_STATE_RECORDING
                                  : (state.is_timeline_playing.load()
                                         ? pb::core::TRANSPORT_STATE_PLAYING
                                         : pb::core::TRANSPORT_STATE_STOPPED));
  project.set_state_revision(state.state_revision.load());
  project.set_next_entity_id(state.next_entity_id.load());

  for (const auto& [idx, track] : state.tracks) {
    if (!track) continue;
    *project.add_tracks() = BuildTrackProto(idx, *track);
  }

  project.set_playback_mode(state.playback_mode == SequencerPlaybackMode::SONG
                                ? pb::core::PLAYBACK_MODE_SONG
                                : pb::core::PLAYBACK_MODE_PAT);
  project.set_swing_amount(state.swing_amount);
  project.set_selected_pattern_index(state.selected_pattern_index);
  project.set_metronome_enabled(state.metronome_enabled);
  project.set_master_volume(state.master_volume);
  project.set_master_pitch(state.master_pitch);
  project.set_loop_enabled(state.loop_enabled);
  project.set_loop_start_sec(state.loop_start_sec);
  project.set_loop_end_sec(state.loop_end_sec);
  for (const auto& ch : state.sequencer_channels) {
    *project.add_channels() = BuildSequencerChannelProto(ch);
  }
  for (const auto& pat : state.sequencer_patterns) {
    *project.add_patterns() = BuildSequencerPatternProto(state, pat);
  }
  const size_t n_tempo = state.tempo_sequence.tempoCount();
  for (size_t i = 0; i < n_tempo; ++i) {
    TempoEventData ev;
    if (state.tempo_sequence.getTempoEvent(i, ev)) {
      auto* pe = project.add_tempo_events();
      pe->set_beat(ev.beat.value);
      pe->set_bpm(ev.bpm);
      pe->set_is_ramp(ev.is_ramp);
    }
  }
  const size_t n_ts = state.tempo_sequence.timeSigCount();
  for (size_t i = 0; i < n_ts; ++i) {
    TimeSigEventData ev;
    if (state.tempo_sequence.getTimeSigEvent(i, ev)) {
      auto* pe = project.add_time_sig_events();
      pe->set_beat(ev.beat.value);
      pe->set_num(ev.num);
      pe->set_denom(ev.denom);
    }
  }
  for (const auto& mod : state.global_modulators) {
    *project.add_global_modulators() = BuildGlobalModulatorProto(mod);
  }
  return project;
}

static hibiki::pb::core::Project BuildProjectProto(const ProjectState& state) {
  return BuildProjectSnapshot(state);
}

std::unique_ptr<Clip> BuildClipFromProto(
    const hibiki::pb::core::Clip& clip_data, double sample_rate) {
  std::unique_ptr<Clip> clip;
  if (clip_data.type() == pb::core::CLIP_TYPE_AUTOMATION) {
    clip = std::make_unique<Clip>();
    clip->type = Clip::Type::AUTOMATION;
    clip->name = clip_data.name();
    clip->duration_beats = clip_data.duration_beats();
    for (const auto& pt : clip_data.automation_points()) {
      clip->automation_points.push_back(pt);
    }
    return clip;
  }

  if (clip_data.type() == pb::core::CLIP_TYPE_MIDI) {
    bool loaded_from_file = false;
    if (clip_data.path().empty() ||
        clip_data.path().rfind("pattern://", 0) == 0) {
      clip = std::make_unique<Clip>();
      clip->type = Clip::Type::MIDI;
      clip->path = clip_data.path();
      clip->duration_beats = clip_data.duration_beats();
      clip->duration_sec = 0.0;
    } else {
      auto result =
          hibiki::LoadClip(clip_data.path(), clip_data.is_loop(), sample_rate);
      if (result.ok()) {
        clip = std::make_unique<Clip>(std::move(*result));
        loaded_from_file = true;
        if (clip_data.duration_beats() > 0.0f) {
          clip->duration_beats = clip_data.duration_beats();
        }
      } else {
        clip = std::make_unique<Clip>();
        clip->type = Clip::Type::MIDI;
        clip->path = clip_data.path();
        clip->duration_beats = clip_data.duration_beats();
        clip->duration_sec = 0.0;
      }
    }

    bool keep_file_events = false;
    if (loaded_from_file) {
      pb::core::Clip check_proto;
      SerializeClipMidiEvents(*clip, &check_proto);
      if (check_proto.midi_events_size() == clip_data.midi_events_size()) {
        keep_file_events = true;
        for (int i = 0; i < clip_data.midi_events_size(); ++i) {
          const auto& a = check_proto.midi_events(i);
          const auto& b = clip_data.midi_events(i);
          if (a.tick() != b.tick() || a.pitch() != b.pitch() ||
              a.duration_ticks() != b.duration_ticks() ||
              a.velocity() != b.velocity()) {
            keep_file_events = false;
            break;
          }
        }
      }
    }

    if (!keep_file_events) {
      clip->midi_events.clear();
      const double ppq =
          clip_data.resolution() > 0 ? clip_data.resolution() : 480.0;
      for (const auto& ev : clip_data.midi_events()) {
        double startBeats = (double)ev.tick() / ppq;
        double endBeats = (double)(ev.tick() + ev.duration_ticks()) / ppq;
        MidiEvent noteOn;
        noteOn.beats = startBeats;
        noteOn.type = 0x90;
        noteOn.channel = 0;
        noteOn.note = (uint8_t)ev.pitch();
        noteOn.velocity = (uint8_t)ev.velocity();
        clip->midi_events.push_back(noteOn);

        MidiEvent noteOff;
        noteOff.beats = endBeats;
        noteOff.type = 0x80;
        noteOff.channel = 0;
        noteOff.note = (uint8_t)ev.pitch();
        noteOff.velocity = 0;
        clip->midi_events.push_back(noteOff);
      }
      std::stable_sort(clip->midi_events.begin(), clip->midi_events.end(),
                       [](const MidiEvent& a, const MidiEvent& b) {
                         if (a.beats != b.beats) return a.beats < b.beats;
                         return isNoteOff(a) && isNoteOn(b);
                       });
    }
  } else {
    auto result =
        hibiki::LoadClip(clip_data.path(), clip_data.is_loop(), sample_rate);
    if (result.ok()) {
      clip = std::make_unique<Clip>(std::move(*result));
    } else {
      clip = std::make_unique<Clip>();
      clip->type = Clip::Type::AUDIO;
      clip->path = clip_data.path();
      clip->duration_sec = clip_data.duration_sec();
    }
  }

  if (clip) {
    clip->name = clip_data.name();
    if (clip->name.empty() && !clip->path.empty()) {
      std::string basename = clip->path;
      size_t pos = basename.find_last_of("/\\");
      if (pos != std::string::npos) basename = basename.substr(pos + 1);
      clip->name = basename;
    }
    clip->is_loop = clip_data.is_loop();
    clip->waveform_summary.assign(clip_data.waveform_summary().begin(),
                                  clip_data.waveform_summary().end());
    clip->spectrogram_summary.assign(clip_data.spectrogram_summary().begin(),
                                     clip_data.spectrogram_summary().end());
  }
  return clip;
}

std::unique_ptr<TimelineClip> BuildTimelineClipFromProto(
    ProjectState& state, const hibiki::pb::core::TimelineClip& tc_data) {
  auto tc = std::make_unique<TimelineClip>();
  double sr = state.sample_rate.load();
  if (std::isnan(sr) || sr <= 0.0) sr = 44100.0;
  if (tc_data.has_clip()) {
    tc->clip = BuildClipFromProto(tc_data.clip(), sr);
  }
  tc->start_time_sec = tc_data.start_time_sec();
  tc->duration_sec =
      tc->clip ? tc->clip->duration_sec : tc_data.clip().duration_sec();
  tc->duration_beats = tc_data.duration_beats() > 0
                           ? tc_data.duration_beats()
                           : (tc->clip ? tc->clip->duration_beats : 0.0);
  tc->loop_interval_beats = tc_data.loop_interval_beats();
  tc->alias_source = tc_data.alias_source();
  tc->trim_start_beats = tc_data.clip().trim_start_beats();
  if (tc_data.clip().is_loop() && tc->clip) {
    tc->clip->is_loop = true;
  }
  tc->fade_in_sec = tc_data.fade_in_sec();
  tc->fade_out_sec = tc_data.fade_out_sec();
  tc->fade_curve = static_cast<int>(tc_data.fade_curve());
  tc->gain_db = tc_data.gain_db();
  tc->reversed = tc_data.reversed();
  tc->muted = tc_data.muted();
  tc->pattern_index =
      tc_data.has_pattern_index() ? tc_data.pattern_index() : -1;
  tc->pattern_id = tc_data.pattern_id();
  tc->warp_mode =
      static_cast<WarpModeCode>(static_cast<int>(tc_data.warp_mode()));
  tc->original_bpm = tc_data.original_bpm();
  tc->pitch_semitones = tc_data.pitch_semitones();
  tc->warp_markers.clear();
  for (const auto& pm : tc_data.warp_markers()) {
    tc->warp_markers.push_back({pm.sample_pos(), pm.beat_pos()});
  }
  tc->clip_automation_lanes.clear();
  for (const auto& pl : tc_data.clip_automation_lanes()) {
    ClipAutomationLane cal;
    cal.plugin_idx = static_cast<int>(pl.plugin_index());
    cal.plugin_id = pl.plugin_id();
    cal.param_id = pl.param_id();
    cal.param_name = pl.param_name();
    cal.target_track_index = pl.target_track_index();
    for (const auto& pt : pl.points()) {
      cal.points.push_back(pt);
    }
    tc->clip_automation_lanes.push_back(std::move(cal));
  }
  if (tc_data.clip_id() != 0) {
    tc->clip_id = tc_data.clip_id();
    state.advanceEntityIdWatermark(tc->clip_id);
  } else {
    tc->clip_id = state.allocEntityId();
  }
  return tc;
}

AutomationLane BuildAutomationLaneFromProto(
    ProjectState& state, const hibiki::pb::core::AutomationLane& lane_data) {
  AutomationLane lane;
  lane.plugin_idx = lane_data.plugin_index();
  lane.plugin_id = lane_data.plugin_id();
  lane.param_id = lane_data.param_id();
  for (const auto& tc_data : lane_data.clips()) {
    if (!tc_data.has_clip()) continue;
    auto tc = std::make_unique<TimelineClip>();
    if (tc_data.clip_id() != 0) {
      tc->clip_id = tc_data.clip_id();
      state.advanceEntityIdWatermark(tc->clip_id);
    } else {
      tc->clip_id = state.allocEntityId();
    }
    tc->clip = std::make_unique<Clip>();
    tc->clip->type = Clip::Type::AUTOMATION;
    tc->clip->name = tc_data.clip().name();
    for (const auto& pt : tc_data.clip().automation_points()) {
      tc->clip->automation_points.push_back(pt);
    }
    tc->start_time_sec = tc_data.start_time_sec();
    tc->duration_beats = tc_data.clip().duration_beats();
    tc->clip->duration_beats = tc->duration_beats;
    lane.clips.push_back(std::move(tc));
  }
  return lane;
}

bool RestoreSinglePluginFromProto(ProjectState& state, Track& track,
                                  size_t target_idx,
                                  const hibiki::pb::core::Plugin& plugin_data,
                                  bool bypassed, float mix,
                                  bool replace_existing) {
  if (plugin_data.path().empty()) return false;
  double sr = state.sample_rate.load();
  if (std::isnan(sr) || sr <= 0.0) sr = 44100.0;
  auto plugin =
      Track::CreateAndLoadPlugin(plugin_data.path(), plugin_data.plugin_index(),
                                 track.index, sr, state.plugin_host_mode);
  if (!plugin) return false;

  if (!plugin_data.state().empty()) {
    std::vector<uint8_t> state_bytes(plugin_data.state().begin(),
                                     plugin_data.state().end());
    plugin->setState(state_bytes);
  }
  for (const auto& param_data : plugin_data.params()) {
    plugin->setParameterValue(param_data.id(), param_data.current_value());
  }
  if (plugin_data.has_drum_machine_state()) {
    if (auto* dm = dynamic_cast<BuiltinDrumMachine*>(plugin.get())) {
      dm->deserializeState(plugin_data.drum_machine_state());
    }
  }

  if (track.plugin_ids.size() < track.plugins.size()) {
    track.plugin_ids.resize(track.plugins.size(), 0);
  }
  uint64_t pid = plugin_data.plugin_id() != 0 ? plugin_data.plugin_id()
                                              : state.allocEntityId();
  state.advanceEntityIdWatermark(pid);

  size_t slot = target_idx;
  if (replace_existing && target_idx < track.plugins.size()) {
    if (track.plugins[target_idx]) track.plugins[target_idx]->stopEditor();
    track.plugins[target_idx] = std::move(plugin);
    track.plugin_ids[target_idx] = pid;
  } else {
    slot = std::min(target_idx, track.plugins.size());
    const int islot = static_cast<int>(slot);

    std::map<int, bool> new_bypass;
    for (auto& [idx, val] : track.plugin_bypass) {
      new_bypass[idx >= islot ? idx + 1 : idx] = val;
    }
    track.plugin_bypass = std::move(new_bypass);

    std::map<int, float> new_mix;
    for (auto& [idx, val] : track.plugin_mix) {
      new_mix[idx >= islot ? idx + 1 : idx] = val;
    }
    track.plugin_mix = std::move(new_mix);

    std::map<int, Track::SidechainRoute> new_sc;
    for (auto& [idx, val] : track.plugin_sidechain) {
      new_sc[idx >= islot ? idx + 1 : idx] = val;
    }
    track.plugin_sidechain = std::move(new_sc);

    std::map<int, int> new_ms;
    for (auto& [idx, val] : track.plugin_midi_source) {
      new_ms[idx >= islot ? idx + 1 : idx] = val;
    }
    track.plugin_midi_source = std::move(new_ms);

    std::map<int, PluginModulation> new_mods;
    for (auto& [idx, val] : track.modulations) {
      int nidx = idx >= islot ? idx + 1 : idx;
      for (auto& s : val.slots) s.plugin_idx = nidx;
      new_mods[nidx] = std::move(val);
    }
    track.modulations = std::move(new_mods);

    track.plugins.insert(track.plugins.begin() + slot, std::move(plugin));
    track.plugin_ids.insert(track.plugin_ids.begin() + slot, pid);
  }

  const int ipidx = static_cast<int>(slot);
  if (bypassed) {
    track.plugin_bypass[ipidx] = true;
  } else {
    track.plugin_bypass.erase(ipidx);
  }
  track.plugin_mix[ipidx] = std::clamp(mix, 0.0f, 1.0f);
  if (plugin_data.has_sidechain_track_index() &&
      plugin_data.sidechain_track_index() >= 0) {
    track.plugin_sidechain[ipidx] = {plugin_data.sidechain_track_index(),
                                     plugin_data.sidechain_pre_fader()};
  } else {
    track.plugin_sidechain.erase(ipidx);
  }
  if (plugin_data.has_midi_source_track_index() &&
      plugin_data.midi_source_track_index() >= 0) {
    track.plugin_midi_source[ipidx] = plugin_data.midi_source_track_index();
  } else {
    track.plugin_midi_source.erase(ipidx);
  }
  return true;
}

void RestoreTrackFromProto(ProjectState& state,
                           const hibiki::pb::core::Track& track_data) {
  const int tidx = static_cast<int>(track_data.track_index());
  state.tracks.erase(tidx);
  auto* track = GetOrCreateTrack(state, tidx);
  if (track_data.track_id() != 0) {
    track->track_id = track_data.track_id();
    state.advanceEntityIdWatermark(track->track_id);
  }
  if (!track_data.name().empty()) {
    track->name = track_data.name();
  }
  track->record_armed = track_data.record_armed();
  track->input_device_id = track_data.input_device_id();
  track->input_channel_start = track_data.input_channel_start();
  track->input_stereo = track_data.input_stereo();
  if (!track_data.midi_input_device_id().empty()) {
    track->midi_input_device_id = track_data.midi_input_device_id();
  }
  track->track_type =
      static_cast<Track::TrackType>(static_cast<int>(track_data.track_type()));
  track->output_track_index = track_data.output_track_index();
  track->aux_sends.clear();
  for (const auto& send_data : track_data.aux_sends()) {
    track->aux_sends.push_back({send_data.aux_track_index(), send_data.level(),
                                send_data.pre_fader()});
  }
  track->group_parent_index = track_data.group_parent_index();
  if (track_data.has_volume()) track->volume = track_data.volume();
  if (track_data.has_pan()) track->pan = track_data.pan();
  track->muted = track_data.muted();
  track->soloed = track_data.soloed();
  if (track_data.has_eq_low()) track->eq_low = track_data.eq_low();
  if (track_data.has_eq_mid()) track->eq_mid = track_data.eq_mid();
  if (track_data.has_eq_high()) track->eq_high = track_data.eq_high();
  if (track_data.has_stereo_sep()) track->stereo_sep = track_data.stereo_sep();

  std::set<int> bp_set(track_data.bypassed_plugins().begin(),
                       track_data.bypassed_plugins().end());
  for (int pi = 0; pi < track_data.plugins_size(); ++pi) {
    float mix =
        (pi < track_data.plugin_mix_size()) ? track_data.plugin_mix(pi) : 1.0f;
    RestoreSinglePluginFromProto(state, *track, static_cast<size_t>(pi),
                                 track_data.plugins(pi), bp_set.count(pi) > 0,
                                 mix, /*replace_existing=*/false);
  }
  track->midi_effects.clear();
  for (const auto& mf_data : track_data.midi_effects()) {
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
  double sr = state.sample_rate.load();
  if (std::isnan(sr) || sr <= 0.0) sr = 44100.0;
  for (const auto& slot_data : track_data.session_slots()) {
    if (!slot_data.has_clip()) continue;
    auto clip = BuildClipFromProto(slot_data.clip(), sr);
    if (clip) track->clips[slot_data.slot_index()] = std::move(clip);
  }
  for (const auto& tc_data : track_data.timeline_clips()) {
    if (!tc_data.has_clip()) continue;
    track->timeline_clips.push_back(BuildTimelineClipFromProto(state, tc_data));
  }
  for (const auto& lane_data : track_data.automation_lanes()) {
    track->automation_lanes.push_back(
        BuildAutomationLaneFromProto(state, lane_data));
  }
  if (track_data.has_freeze_state()) {
    const auto& fs = track_data.freeze_state();
    track->freeze_state.is_frozen = fs.is_frozen();
    track->freeze_state.frozen_wav_path = fs.frozen_wav_path();
    track->freeze_state.frozen_revision = fs.frozen_revision();
    track->freeze_state.tail_sec = fs.tail_sec();
    track->freeze_state.sample_rate =
        fs.sample_rate() > 0 ? fs.sample_rate() : static_cast<int>(sr);
    track->freeze_state.duration_sec = fs.duration_sec();
    if (track->freeze_state.is_frozen &&
        !track->freeze_state.frozen_wav_path.empty()) {
      int ch = 2;
      double dur = 0.0;
      if (LoadWav(track->freeze_state.frozen_wav_path,
                  track->freeze_state.frozen_audio_data, ch, dur)
              .ok()) {
        track->freeze_state.frozen_num_channels = ch;
        if (track->freeze_state.duration_sec <= 0.0) {
          track->freeze_state.duration_sec = dur;
        }
      }
    }
  }
}

// Helper: populate a ProjectState from a Project protobuf (no plugin loading)
static void LoadTracksFromProto(ProjectState& state,
                                const hibiki::pb::core::Project& project) {
  state.bpm = project.bpm();
  state.playhead_pos_sec = project.playhead_sec();
  if (project.next_entity_id() > 0) {
    state.advanceEntityIdWatermark(project.next_entity_id() - 1);
  }
  state.tracks.clear();

  for (const auto& track_data : project.tracks()) {
    auto track = GetOrCreateTrack(state, track_data.track_index());
    if (track_data.track_id() != 0) {
      track->track_id = track_data.track_id();
      state.advanceEntityIdWatermark(track->track_id);
    }

    if (!track_data.name().empty()) {
      track->name = track_data.name();
    }
    track->record_armed = track_data.record_armed();
    track->input_device_id = track_data.input_device_id();
    track->input_channel_start = track_data.input_channel_start();
    track->input_stereo = track_data.input_stereo();
    if (!track_data.midi_input_device_id().empty()) {
      track->midi_input_device_id = track_data.midi_input_device_id();
    }
    track->track_type = static_cast<Track::TrackType>(
        static_cast<int>(track_data.track_type()));
    track->output_track_index = track_data.output_track_index();
    track->aux_sends.clear();
    for (const auto& send_data : track_data.aux_sends()) {
      Track::AuxSend send;
      send.aux_track_index = send_data.aux_track_index();
      send.level = send_data.level();
      send.pre_fader = send_data.pre_fader();
      track->aux_sends.push_back(send);
    }
    track->group_parent_index = track_data.group_parent_index();
    if (track_data.has_volume()) {
      track->volume = track_data.volume();
    }
    if (track_data.has_pan()) {
      track->pan = track_data.pan();
    }
    track->muted = track_data.muted();
    track->soloed = track_data.soloed();
    if (track_data.has_eq_low()) track->eq_low = track_data.eq_low();
    if (track_data.has_eq_mid()) track->eq_mid = track_data.eq_mid();
    if (track_data.has_eq_high()) track->eq_high = track_data.eq_high();
    if (track_data.has_stereo_sep())
      track->stereo_sep = track_data.stereo_sep();
    std::fill(std::begin(track->eq_filter_state),
              std::end(track->eq_filter_state), 0.0);
    track->plugin_bypass.clear();
    for (int bp_idx : track_data.bypassed_plugins()) {
      track->plugin_bypass[bp_idx] = true;
    }
    track->plugin_mix.clear();
    for (int mi = 0; mi < track_data.plugin_mix_size(); ++mi) {
      track->plugin_mix[mi] =
          std::max(0.0f, std::min(1.0f, track_data.plugin_mix(mi)));
    }

    for (const auto& plugin_data : track_data.plugins()) {
      if (plugin_data.path().empty()) continue;
      auto result =
          track->LoadPlugin(plugin_data.path(), plugin_data.plugin_index(),
                            state.sample_rate, state.plugin_host_mode);
      int pidx = result.index;
      if (pidx >= 0 && pidx < static_cast<int>(track->plugins.size()) &&
          track->plugins[pidx]) {
        if (plugin_data.plugin_id() != 0) {
          track->SetPluginId(static_cast<size_t>(pidx),
                             plugin_data.plugin_id());
          state.advanceEntityIdWatermark(plugin_data.plugin_id());
        } else {
          track->SetPluginId(static_cast<size_t>(pidx), state.allocEntityId());
        }
        if (!plugin_data.state().empty()) {
          std::vector<uint8_t> state_bytes(plugin_data.state().begin(),
                                           plugin_data.state().end());
          track->plugins[pidx]->setState(state_bytes);
        }

        for (const auto& param_data : plugin_data.params()) {
          track->plugins[pidx]->setParameterValue(param_data.id(),
                                                  param_data.current_value());
        }
        // Restore sidechain route
        if (plugin_data.has_sidechain_track_index()) {
          track->plugin_sidechain[pidx] = {plugin_data.sidechain_track_index(),
                                           plugin_data.sidechain_pre_fader()};
        }
        // Restore MIDI-to-FX source route
        if (plugin_data.has_midi_source_track_index() &&
            plugin_data.midi_source_track_index() >= 0) {
          track->plugin_midi_source[pidx] =
              plugin_data.midi_source_track_index();
        }

        if (plugin_data.has_drum_machine_state()) {
          if (auto* dm = dynamic_cast<BuiltinDrumMachine*>(
                  track->plugins[pidx].get())) {
            dm->deserializeState(plugin_data.drum_machine_state());
          }
        }
      }
    }

    track->midi_effects.clear();
    for (const auto& mf_data : track_data.midi_effects()) {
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

    for (const auto& slot_data : track_data.session_slots()) {
      if (!slot_data.has_clip()) continue;
      const auto& clip_data = slot_data.clip();
      std::unique_ptr<Clip> clip;
      if (clip_data.type() == pb::core::CLIP_TYPE_MIDI) {
        if (clip_data.path().empty()) {
          clip = std::make_unique<Clip>();
          clip->type = Clip::Type::MIDI;
          clip->path = "";
          clip->duration_beats = clip_data.duration_beats();
          clip->duration_sec = 0.0;
        } else {
          auto result = hibiki::LoadClip(clip_data.path());
          if (result.ok()) {
            clip = std::make_unique<Clip>(std::move(*result));
          } else {
            clip = std::make_unique<Clip>();
            clip->type = Clip::Type::MIDI;
            clip->path = clip_data.path();
            clip->duration_beats = clip_data.duration_beats();
            clip->duration_sec = 0.0;
          }
        }

        // Restore midi events
        clip->midi_events.clear();
        const double ppq = 480.0;
        for (const auto& ev : clip_data.midi_events()) {
          double startBeats = (double)ev.tick() / ppq;
          double endBeats = (double)(ev.tick() + ev.duration_ticks()) / ppq;
          MidiEvent noteOn;
          noteOn.beats = startBeats;
          noteOn.type = 0x90;
          noteOn.channel = 0;
          noteOn.note = (uint8_t)ev.pitch();
          noteOn.velocity = (uint8_t)ev.velocity();
          clip->midi_events.push_back(noteOn);

          MidiEvent noteOff;
          noteOff.beats = endBeats;
          noteOff.type = 0x80;
          noteOff.channel = 0;
          noteOff.note = (uint8_t)ev.pitch();
          noteOff.velocity = 0;
          clip->midi_events.push_back(noteOff);
        }
        std::sort(clip->midi_events.begin(), clip->midi_events.end(),
                  [](const MidiEvent& a, const MidiEvent& b) {
                    return a.beats < b.beats;
                  });
      } else {
        // AUDIO clip
        auto result = hibiki::LoadClip(clip_data.path(), clip_data.is_loop());
        if (result.ok()) {
          clip = std::make_unique<Clip>(std::move(*result));
        }
      }

      if (clip) {
        clip->name = clip_data.name();
        if (clip->name.empty() && !clip->path.empty()) {
          std::string basename = clip->path;
          size_t pos = basename.find_last_of("/\\");
          if (pos != std::string::npos) basename = basename.substr(pos + 1);
          clip->name = basename;
        }
        clip->is_loop = clip_data.is_loop();
        if (clip_data.waveform_summary_size() > 0) {
          clip->waveform_summary.clear();
          for (float val : clip_data.waveform_summary()) {
            clip->waveform_summary.push_back(val);
          }
        }
        track->clips[slot_data.slot_index()] = std::move(clip);
      }
    }

    for (const auto& tc_data : track_data.timeline_clips()) {
      if (!tc_data.has_clip()) continue;
      const auto& clip_data = tc_data.clip();
      auto tc = std::make_unique<TimelineClip>();

      std::unique_ptr<Clip> clip;
      if (clip_data.type() == pb::core::CLIP_TYPE_MIDI) {
        if (clip_data.path().empty()) {
          clip = std::make_unique<Clip>();
          clip->type = Clip::Type::MIDI;
          clip->path = "";
          clip->duration_beats = clip_data.duration_beats();
          clip->duration_sec = 0.0;
        } else {
          auto result = hibiki::LoadClip(clip_data.path());
          if (result.ok()) {
            clip = std::make_unique<Clip>(std::move(*result));
          } else {
            clip = std::make_unique<Clip>();
            clip->type = Clip::Type::MIDI;
            clip->path = clip_data.path();
            clip->duration_beats = clip_data.duration_beats();
            clip->duration_sec = 0.0;
          }
        }

        // Restore midi events
        clip->midi_events.clear();
        const double ppq = 480.0;
        for (const auto& ev : clip_data.midi_events()) {
          double startBeats = (double)ev.tick() / ppq;
          double endBeats = (double)(ev.tick() + ev.duration_ticks()) / ppq;
          MidiEvent noteOn;
          noteOn.beats = startBeats;
          noteOn.type = 0x90;
          noteOn.channel = 0;
          noteOn.note = (uint8_t)ev.pitch();
          noteOn.velocity = (uint8_t)ev.velocity();
          clip->midi_events.push_back(noteOn);

          MidiEvent noteOff;
          noteOff.beats = endBeats;
          noteOff.type = 0x80;
          noteOff.channel = 0;
          noteOff.note = (uint8_t)ev.pitch();
          noteOff.velocity = 0;
          clip->midi_events.push_back(noteOff);
        }
        std::sort(clip->midi_events.begin(), clip->midi_events.end(),
                  [](const MidiEvent& a, const MidiEvent& b) {
                    return a.beats < b.beats;
                  });
      } else {
        // AUDIO clip
        auto result = hibiki::LoadClip(clip_data.path());
        if (result.ok()) {
          clip = std::make_unique<Clip>(std::move(*result));
        }
      }

      if (clip) {
        clip->name = clip_data.name();
        if (clip->name.empty() && !clip->path.empty()) {
          std::string basename = clip->path;
          size_t pos = basename.find_last_of("/\\");
          if (pos != std::string::npos) basename = basename.substr(pos + 1);
          clip->name = basename;
        }
        clip->is_loop = clip_data.is_loop();
        if (clip_data.waveform_summary_size() > 0) {
          clip->waveform_summary.clear();
          for (float val : clip_data.waveform_summary()) {
            clip->waveform_summary.push_back(val);
          }
        }
        tc->clip = std::move(clip);
      }

      tc->start_time_sec = tc_data.start_time_sec();
      tc->duration_sec =
          tc->clip ? tc->clip->duration_sec : tc_data.clip().duration_sec();
      tc->duration_beats = tc_data.duration_beats() > 0
                               ? tc_data.duration_beats()
                               : (tc->clip ? tc->clip->duration_beats : 0.0);
      tc->loop_interval_beats = tc_data.loop_interval_beats();
      tc->alias_source = tc_data.alias_source();
      tc->trim_start_beats = tc_data.clip().trim_start_beats();
      if (tc_data.clip().is_loop() && tc->clip) {
        tc->clip->is_loop = true;
        if (tc->loop_interval_beats <= 0.0) {
          tc->loop_interval_beats = tc_data.clip().duration_beats();
        }
      }
      tc->warp_mode =
          static_cast<WarpModeCode>(static_cast<int>(tc_data.warp_mode()));
      tc->original_bpm = tc_data.original_bpm();
      tc->pitch_semitones = tc_data.pitch_semitones();
      tc->fade_curve = static_cast<int>(tc_data.fade_curve());
      tc->gain_db = tc_data.gain_db();
      tc->reversed = tc_data.reversed();
      tc->warp_markers.clear();
      for (const auto& pm : tc_data.warp_markers()) {
        tc->warp_markers.push_back({pm.sample_pos(), pm.beat_pos()});
      }
      tc->clip_automation_lanes.clear();
      for (const auto& pl : tc_data.clip_automation_lanes()) {
        ClipAutomationLane cal;
        cal.plugin_idx = static_cast<int>(pl.plugin_index());
        cal.plugin_id = pl.plugin_id();
        cal.param_id = pl.param_id();
        cal.param_name = pl.param_name();
        cal.target_track_index = pl.target_track_index();
        for (const auto& pt : pl.points()) {
          cal.points.push_back(pt);
        }
        tc->clip_automation_lanes.push_back(std::move(cal));
      }
      tc->fade_in_sec = tc_data.fade_in_sec();
      tc->fade_out_sec = tc_data.fade_out_sec();
      tc->muted = tc_data.muted();
      tc->pattern_index =
          tc_data.has_pattern_index() ? tc_data.pattern_index() : -1;
      tc->pattern_id = tc_data.pattern_id();
      if (tc_data.clip_id() != 0) {
        tc->clip_id = tc_data.clip_id();
        state.advanceEntityIdWatermark(tc->clip_id);
      } else {
        tc->clip_id = state.allocEntityId();
      }
      track->timeline_clips.push_back(std::move(tc));
    }

    for (const auto& lane_data : track_data.automation_lanes()) {
      AutomationLane lane;
      lane.plugin_idx = lane_data.plugin_index();
      lane.plugin_id = lane_data.plugin_id();
      lane.param_id = lane_data.param_id();
      for (const auto& tc_data : lane_data.clips()) {
        if (!tc_data.has_clip()) continue;
        auto tc = std::make_unique<TimelineClip>();
        if (tc_data.clip_id() != 0) {
          tc->clip_id = tc_data.clip_id();
          state.advanceEntityIdWatermark(tc->clip_id);
        } else {
          tc->clip_id = state.allocEntityId();
        }
        tc->clip = std::make_unique<Clip>();
        tc->clip->type = Clip::Type::AUTOMATION;
        tc->clip->name = tc_data.clip().name();
        for (const auto& pt : tc_data.clip().automation_points()) {
          tc->clip->automation_points.push_back(pt);
        }
        tc->start_time_sec = tc_data.start_time_sec();
        tc->duration_beats = tc_data.clip().duration_beats();
        lane.clips.push_back(std::move(tc));
      }
      track->automation_lanes.push_back(std::move(lane));
    }
    if (track_data.has_freeze_state()) {
      const auto& fs = track_data.freeze_state();
      track->freeze_state.is_frozen = fs.is_frozen();
      track->freeze_state.frozen_wav_path = fs.frozen_wav_path();
      track->freeze_state.frozen_revision = fs.frozen_revision();
      track->freeze_state.tail_sec = fs.tail_sec();
      track->freeze_state.sample_rate =
          fs.sample_rate() > 0 ? fs.sample_rate()
                               : static_cast<int>(state.sample_rate);
      track->freeze_state.duration_sec = fs.duration_sec();
      if (track->freeze_state.is_frozen &&
          !track->freeze_state.frozen_wav_path.empty()) {
        int ch = 2;
        double dur = 0.0;
        if (LoadWav(track->freeze_state.frozen_wav_path,
                    track->freeze_state.frozen_audio_data, ch, dur)
                .ok()) {
          track->freeze_state.frozen_num_channels = ch;
          if (track->freeze_state.duration_sec <= 0.0) {
            track->freeze_state.duration_sec = dur;
          }
        }
      }
    }
  }

  state.playback_mode =
      (project.playback_mode() == pb::core::PLAYBACK_MODE_SONG)
          ? SequencerPlaybackMode::SONG
          : SequencerPlaybackMode::PAT;
  state.swing_amount = project.swing_amount();
  state.selected_pattern_index = project.selected_pattern_index();
  state.metronome_enabled = project.metronome_enabled();
  state.master_volume =
      project.has_master_volume() ? project.master_volume() : 0.82f;
  state.master_pitch = project.master_pitch();
  state.loop_enabled = project.loop_enabled();
  state.loop_start_sec = project.loop_start_sec();
  state.loop_end_sec = project.loop_end_sec();

  double fallback_bpm = project.bpm() > 0.0f ? project.bpm() : 120.0;
  state.tempo_sequence.clearTempoEvents();
  if (project.tempo_events_size() > 0) {
    for (const auto& te : project.tempo_events()) {
      state.tempo_sequence.addTempoEvent(BeatPos(te.beat()), te.bpm(),
                                         te.is_ramp());
    }
  } else {
    state.tempo_sequence.addTempoEvent(BeatPos(0.0), fallback_bpm, false);
  }
  state.tempo_sequence.clearTimeSigEvents();
  if (project.time_sig_events_size() > 0) {
    for (const auto& tse : project.time_sig_events()) {
      state.tempo_sequence.addTimeSigEvent(BeatPos(tse.beat()), tse.num(),
                                           tse.denom());
    }
  } else {
    state.tempo_sequence.addTimeSigEvent(BeatPos(0.0), 4, 4);
  }
  state.global_modulators.clear();
  for (const auto& gm : project.global_modulators()) {
    state.global_modulators.push_back(BuildGlobalModulatorFromProto(state, gm));
  }
  state.sequencer_channels.clear();
  for (const auto& sc : project.channels()) {
    SequencerChannel ch;
    ch.channel_index = static_cast<int>(sc.channel_index());
    if (sc.channel_id() != 0) {
      ch.channel_id = sc.channel_id();
      state.advanceEntityIdWatermark(ch.channel_id);
    } else {
      ch.channel_id = state.allocEntityId();
    }
    ch.name = sc.name();
    ch.uri = sc.uri();
    ch.category = sc.category();
    ch.color = sc.color();
    ch.mixer_insert = sc.mixer_insert();
    ch.volume = sc.volume();
    ch.pan = sc.pan();
    ch.muted = sc.muted();
    ch.soloed = sc.soloed();
    state.sequencer_channels.push_back(std::move(ch));
  }
  state.sequencer_patterns.clear();
  for (const auto& sp : project.patterns()) {
    SequencerPattern pat;
    pat.pattern_index = static_cast<int>(sp.pattern_index());
    if (sp.pattern_id() != 0) {
      pat.pattern_id = sp.pattern_id();
      state.advanceEntityIdWatermark(pat.pattern_id);
    } else {
      pat.pattern_id = state.allocEntityId();
    }
    pat.name = sp.name();
    pat.color = sp.color();
    pat.length_steps = sp.length_steps() > 0 ? sp.length_steps() : 16;
    for (const auto& cp : sp.channels()) {
      ChannelPatternStepData data;
      for (int s = 0;
           s < ChannelPatternStepData::kMaxSteps && s < cp.steps_size(); ++s)
        data.steps[s] = cp.steps(s);
      for (int s = 0; s < ChannelPatternStepData::kMaxSteps &&
                      s < cp.step_velocities_size();
           ++s)
        data.step_velocities[s] = cp.step_velocities(s);
      for (int s = 0;
           s < ChannelPatternStepData::kMaxSteps && s < cp.step_pitches_size();
           ++s)
        data.step_pitches[s] = cp.step_pitches(s);
      for (int s = 0;
           s < ChannelPatternStepData::kMaxSteps && s < cp.step_pans_size();
           ++s)
        data.step_pans[s] = cp.step_pans(s);
      for (int s = 0;
           s < ChannelPatternStepData::kMaxSteps && s < cp.step_shifts_size();
           ++s)
        data.step_shifts[s] = cp.step_shifts(s);
      for (const auto& ev : cp.notes()) data.notes.push_back(ev);
      pat.channels[static_cast<int>(cp.channel_index())] = std::move(data);
    }
    for (const auto& pl : sp.clip_automation_lanes()) {
      ClipAutomationLane cal;
      cal.plugin_idx = static_cast<int>(pl.plugin_index());
      cal.plugin_id = pl.plugin_id();
      cal.param_id = pl.param_id();
      cal.param_name = pl.param_name();
      cal.target_track_index = pl.target_track_index();
      for (const auto& pt : pl.points()) {
        cal.points.push_back(pt);
      }
      pat.clip_automation_lanes.push_back(std::move(cal));
    }
    state.sequencer_patterns.push_back(std::move(pat));
  }
  EnsureProjectEntityIds(state);
}

absl::Status SaveProject(const ProjectState& state, const std::string& path) {
  hibiki::pb::core::Project project = BuildProjectProto(state);

  std::ofstream out(path, std::ios::binary);
  if (!out) {
    return absl::PermissionDeniedError(
        absl::StrCat("Failed to open project file for writing: ", path));
  }
  if (!project.SerializeToOstream(&out)) {
    return absl::InternalError(
        absl::StrCat("Failed to serialize project to: ", path));
  }
  return absl::OkStatus();
}

absl::Status LoadProject(ProjectState& state, const std::string& path) {
  std::ifstream in(path, std::ios::binary);
  if (!in) {
    return absl::NotFoundError(
        absl::StrCat("Failed to open project file for reading: ", path));
  }

  hibiki::pb::core::Project project;
  if (!project.ParseFromIstream(&in)) {
    return absl::DataLossError(
        absl::StrCat("Failed to parse project file: ", path));
  }

  LoadTracksFromProto(state, project);
  return absl::OkStatus();
}

std::vector<uint8_t> CaptureProjectState(const ProjectState& state) {
  hibiki::pb::core::Project project = BuildProjectProto(state);
  std::string data;
  project.SerializeToString(&data);
  return std::vector<uint8_t>(data.begin(), data.end());
}

absl::Status ApplyProjectState(ProjectState& state,
                               const std::vector<uint8_t>& data) {
  if (data.empty())
    return absl::InvalidArgumentError("Empty project state data");
  hibiki::pb::core::Project project;
  if (!project.ParseFromArray(data.data(), data.size()))
    return absl::DataLossError("Failed to parse project state from snapshot");
  LoadTracksFromProto(state, project);
  return absl::OkStatus();
}

void SyncProjectToGui(const ProjectState& state) {
  hibiki::sendClearProject();
  hibiki::sendPlayheadInfo(
      (float)state.playhead_pos_sec, (float)state.bpm,
      state.is_timeline_playing, state.loop_enabled,
      (float)state.loop_start_sec, (float)state.loop_end_sec,
      state.is_recording, state.cpu_percent, nullptr,
      static_cast<int>(state.playback_mode.load()), state.swing_amount,
      state.selected_pattern_index, state.state_revision.load());

  if (!state.sequencer_channels.empty() || !state.sequencer_patterns.empty()) {
    pb::notifications::SequencerSync sync;
    sync.set_state_revision(state.state_revision.load());
    sync.set_playback_mode(state.playback_mode == SequencerPlaybackMode::SONG
                               ? pb::core::PLAYBACK_MODE_SONG
                               : pb::core::PLAYBACK_MODE_PAT);
    sync.set_swing_amount(state.swing_amount);
    sync.set_selected_pattern_index(state.selected_pattern_index);
    for (const auto& ch : state.sequencer_channels) {
      auto* sc = sync.add_channels();
      sc->set_channel_index(ch.channel_index);
      sc->set_name(ch.name);
      sc->set_uri(ch.uri);
      sc->set_category(ch.category);
      sc->set_color(ch.color);
      sc->set_mixer_insert(ch.mixer_insert);
      sc->set_volume(ch.volume);
      sc->set_pan(ch.pan);
      sc->set_muted(ch.muted);
      sc->set_soloed(ch.soloed);
    }
    for (const auto& pat : state.sequencer_patterns) {
      auto* sp = sync.add_patterns();
      sp->set_pattern_index(pat.pattern_index);
      sp->set_name(pat.name);
      sp->set_color(pat.color);
      sp->set_length_steps(pat.length_steps);
      const int emit_steps = std::clamp(pat.length_steps, 16, 64);
      for (const auto& [ch_idx, data] : pat.channels) {
        auto* cp = sp->add_channels();
        cp->set_channel_index(ch_idx);
        for (int s = 0;
             s < std::min(static_cast<int>(data.steps.size()), emit_steps); ++s)
          cp->add_steps(data.steps[s]);
        for (int s = 0;
             s < std::min(static_cast<int>(data.step_velocities.size()),
                          emit_steps);
             ++s)
          cp->add_step_velocities(data.step_velocities[s]);
        for (int s = 0; s < std::min(static_cast<int>(data.step_pitches.size()),
                                     emit_steps);
             ++s)
          cp->add_step_pitches(data.step_pitches[s]);
        for (int s = 0;
             s < std::min(static_cast<int>(data.step_pans.size()), emit_steps);
             ++s)
          cp->add_step_pans(data.step_pans[s]);
        for (int s = 0; s < std::min(static_cast<int>(data.step_shifts.size()),
                                     emit_steps);
             ++s)
          cp->add_step_shifts(data.step_shifts[s]);
        for (const auto& ev : data.notes) *cp->add_notes() = ev;
      }
    }
    hibiki::sendSequencerSync(sync);
  }

  auto emitMidiNotes = [](int tidx, int sidx, int cidx, const Clip& clip) {
    if (clip.type != Clip::Type::MIDI) return;
    constexpr int ppq = 480;
    std::vector<pb::core::MidiEvent> notes;
    std::map<int, std::pair<long, int>> active_notes;
    for (const auto& ev : clip.midi_events) {
      long tick = std::lround(ev.beats * ppq);
      if (isNoteOn(ev)) {
        active_notes[ev.note] = {tick, ev.velocity};
      } else if (isNoteOff(ev)) {
        auto it = active_notes.find(ev.note);
        if (it != active_notes.end()) {
          pb::core::MidiEvent me;
          me.set_tick(it->second.first);
          me.set_pitch(ev.note);
          me.set_duration_ticks(std::max(1L, tick - it->second.first));
          me.set_velocity(it->second.second);
          notes.push_back(me);
          active_notes.erase(it);
        }
      }
    }
    hibiki::sendClipMidiData(tidx, sidx, cidx, ppq, notes);
  };

  for (const auto& [tidx, track] : state.tracks) {
    std::vector<std::tuple<int, float, bool>> aux_tuples;
    for (const auto& send : track->aux_sends) {
      aux_tuples.emplace_back(send.aux_track_index, send.level, send.pre_fader);
    }
    hibiki::sendTrackInfoFull(
        tidx, track->name, static_cast<int>(track->track_type),
        track->output_track_index, aux_tuples, track->group_parent_index,
        track->volume, track->pan, true, track->muted, track->soloed,
        track->eq_low, track->eq_mid, track->eq_high, track->stereo_sep);

    // Sync Session Clips
    for (const auto& [sidx, clip] : track->clips) {
      if (!clip) continue;
      std::string cname = clip->name.empty() ? clip->path : clip->name;
      size_t last_slash = cname.find_last_of("/\\");
      if (last_slash != std::string::npos) {
        cname = cname.substr(last_slash + 1);
      }
      if (cname.empty()) {
        cname = "New Clip";
      }
      hibiki::sendClipInfo(tidx, sidx, cname, clip->path);
      emitMidiNotes(tidx, sidx, -1, *clip);
    }
    // Sync Plugins + current live parameter values
    for (int pidx = 0; pidx < (int)track->plugins.size(); ++pidx) {
      auto& plugin = track->plugins[pidx];
      if (!plugin) continue;
      std::vector<VstParamInfo> params;
      for (int i = 0; i < plugin->getParameterCount(); ++i) {
        VstParamInfo info;
        if (plugin->getParameterInfo(i, info)) {
          params.push_back(info);
        }
      }
      bool bypassed = track->plugin_bypass.count(pidx) > 0;
      hibiki::sendParamList(tidx, pidx, plugin->getName(),
                            plugin->isInstrument(), params, bypassed,
                            track->GetPluginMix(pidx));
      for (const auto& info : params) {
        hibiki::sendParamValueChange(tidx, pidx, info.id,
                                     (float)plugin->getParameterValue(info.id));
      }
      if (auto* dm = dynamic_cast<BuiltinDrumMachine*>(plugin.get())) {
        dm->sendAllPadStates();
      }
    }
    // Sync Timeline Clips
    for (int tc_idx = 0; tc_idx < (int)track->timeline_clips.size(); ++tc_idx) {
      const auto& tc = track->timeline_clips[tc_idx];
      if (!tc->clip) continue;
      std::string cname =
          tc->clip->name.empty() ? tc->clip->path : tc->clip->name;
      size_t last_slash = cname.find_last_of("/\\");
      if (last_slash != std::string::npos) {
        cname = cname.substr(last_slash + 1);
      }
      if (cname.empty()) {
        cname = "New Clip";
      }
      // For MIDI clips, convert duration_beats to seconds using project BPM
      float duration_for_gui =
          (tc->duration_beats > 0)
              ? (float)(tc->duration_beats * 60.0 / state.bpm)
              : (float)tc->duration_sec;
      float li_sec = (tc->loop_interval_beats > 0)
                         ? (float)(tc->loop_interval_beats * 60.0 / state.bpm)
                         : 0.0f;
      hibiki::sendTimelineClipInfo(
          tidx, tc_idx, cname, tc->clip->path, tc->start_time_sec,
          duration_for_gui, tc->clip->waveform_summary, tc->clip->is_loop,
          tc->alias_source, li_sec, (float)tc->fade_in_sec,
          (float)tc->fade_out_sec, tc->muted, tc->pattern_index,
          tc->clip->type == Clip::Type::MIDI);
      emitMidiNotes(tidx, -1, tc_idx, *tc->clip);
    }
    // Sync Automation Lanes
    if (!track->automation_lanes.empty()) {
      hibiki::sendAutomationLanesData(tidx, track->automation_lanes,
                                      track->plugins);
    }
  }

  // Emit authoritative Phase 1 full-snapshot StateSync at current revision.
  pb::notifications::StateSync state_sync;
  state_sync.set_revision(state.state_revision.load());
  state_sync.set_is_full_snapshot(true);
  *state_sync.mutable_full_snapshot() = BuildProjectSnapshot(state);
  hibiki::sendStateSync(state_sync);
}

static void fillMidiNoteEventFromClipEvent(const MidiEvent& me,
                                           int sample_offset,
                                           MidiNoteEvent& e) {
  e.sampleOffset = sample_offset;
  e.channel = me.channel;
  const uint8_t hi = me.type & 0xF0;
  if (hi == 0xE0) {
    e.kind = MidiEventKind::PITCH_BEND;
    int val14 = (static_cast<int>(me.note) & 0x7F) |
                ((static_cast<int>(me.velocity) & 0x7F) << 7);
    e.pitchBend = std::clamp((static_cast<float>(val14) - 8192.0f) / 8192.0f,
                             -1.0f, 1.0f);
    e.isNoteOn = false;
    e.pitch = 0;
    e.velocity = 0.0f;
  } else if (hi == 0xB0) {
    e.kind = MidiEventKind::CONTROL_CHANGE;
    e.ccNumber = me.note & 0x7F;
    e.ccValue = static_cast<float>(me.velocity & 0x7F) / 127.0f;
    e.isNoteOn = false;
    e.pitch = 0;
    e.velocity = 0.0f;
  } else {
    e.kind = MidiEventKind::NOTE;
    e.pitch = me.note;
    e.isNoteOn = isNoteOn(me);
    e.velocity = e.isNoteOn ? me.velocity / 127.0f : 0.0f;
  }
}

void CollectPatternBlockMidiEvents(const SequencerPattern& pat, int ch_idx,
                                   float swing_amount, double loop_beats,
                                   double win_start_beats,
                                   double block_dur_beats, double bpm,
                                   float sample_rate, int block_size,
                                   bool wrap_loop,
                                   std::vector<MidiNoteEvent>& out) {
  auto it = pat.channels.find(ch_idx);
  if (it == pat.channels.end() || loop_beats <= 0.0 || bpm <= 0.0 ||
      block_dur_beats <= 0.0) {
    return;
  }
  const auto& data = it->second;
  const int max_steps = std::min((int)data.steps.size(),
                                 pat.length_steps > 0 ? pat.length_steps : 16);

  double s0 =
      wrap_loop ? std::fmod(win_start_beats, loop_beats) : win_start_beats;
  if (s0 < 0.0) s0 += loop_beats;
  const double s1 = s0 + block_dur_beats;

  auto inWindow = [&](double ev_beat, int& out_offset) -> bool {
    double rel_beats = -1.0;
    if (!wrap_loop) {
      if (ev_beat >= s0 && ev_beat < s1) {
        rel_beats = ev_beat - s0;
      }
    } else {
      double b = std::fmod(ev_beat, loop_beats);
      if (b < 0.0) b += loop_beats;
      if (s1 <= loop_beats) {
        if (b >= s0 && b < s1) rel_beats = b - s0;
      } else {
        if (b >= s0 && b < loop_beats) {
          rel_beats = b - s0;
        } else if (b >= 0.0 && b < (s1 - loop_beats)) {
          rel_beats = (loop_beats - s0) + b;
        }
      }
    }
    if (rel_beats < 0.0) return false;
    int offset = (int)std::llround((rel_beats * 60.0 / bpm) * sample_rate);
    out_offset = std::clamp(offset, 0, std::max(0, block_size - 1));
    return true;
  };

  for (int s = 0; s < max_steps; ++s) {
    if (!data.steps[s]) continue;
    const double swing_beats =
        (s % 2 == 1) ? (std::clamp(swing_amount, 0.0f, 1.0f) * 0.5 * 0.25)
                     : 0.0;
    const double shift_beats =
        (s < (int)data.step_shifts.size())
            ? (std::clamp(data.step_shifts[s], 0.0f, 1.0f) * 0.5 * 0.25)
            : 0.0;
    const double on_beat = s * 0.25 + swing_beats + shift_beats;
    double off_beat = on_beat + 0.20;
    if (wrap_loop && loop_beats > 0.0) {
      if (off_beat >= loop_beats && on_beat < loop_beats &&
          (off_beat - on_beat) >= loop_beats - 1e-4) {
        off_beat = std::max(on_beat + 1e-4, loop_beats - 1e-4);
      }
    } else if (!wrap_loop && off_beat >= loop_beats) {
      off_beat = std::max(on_beat + 0.01, loop_beats - 0.001);
    }
    const float p_norm =
        (s < (int)data.step_pitches.size()) ? data.step_pitches[s] : 0.0f;
    const int pitch = std::clamp(60 + (int)std::lround(p_norm * 12.0f), 0, 127);
    const float vel = (s < (int)data.step_velocities.size())
                          ? std::clamp(data.step_velocities[s], 0.05f, 1.0f)
                          : 0.78f;
    const float pan = (s < (int)data.step_pans.size())
                          ? std::clamp(data.step_pans[s], -1.0f, 1.0f)
                          : 0.0f;
    int off = 0;
    if (inWindow(on_beat, off)) {
      MidiNoteEvent e;
      e.sampleOffset = off;
      e.channel = 0;
      e.pitch = pitch;
      e.isNoteOn = true;
      e.velocity = vel;
      e.pan = pan;
      out.push_back(e);
    }
    if (inWindow(off_beat, off)) {
      MidiNoteEvent e;
      e.sampleOffset = off;
      e.channel = 0;
      e.pitch = pitch;
      e.isNoteOn = false;
      e.velocity = 0.0f;
      e.pan = pan;
      out.push_back(e);
    }
  }

  constexpr double kPpq = 480.0;
  for (const auto& ev : data.notes) {
    const double on_beat = ev.tick() / kPpq;
    const double dur_beats = std::max(1, (int)ev.duration_ticks()) / kPpq;
    double off_beat = on_beat + dur_beats;
    if (wrap_loop && loop_beats > 0.0) {
      // Avoid modulo wrap colliding off_beat onto on_beat in the same block.
      double on_mod = std::fmod(on_beat, loop_beats);
      if (on_mod < 0.0) on_mod += loop_beats;
      double off_mod = std::fmod(off_beat, loop_beats);
      if (off_mod < 0.0) off_mod += loop_beats;
      if (std::abs(off_mod - on_mod) < 1e-4) {
        off_beat = std::max(on_beat + 1e-4, off_beat - 1e-3);
      }
    } else if (!wrap_loop && off_beat >= loop_beats) {
      off_beat = std::max(on_beat + 0.01, loop_beats - 0.001);
    }
    int off = 0;
    if (inWindow(on_beat, off)) {
      MidiNoteEvent e;
      e.sampleOffset = off;
      e.channel = 0;
      e.pitch = std::clamp((int)ev.pitch(), 0, 127);
      e.isNoteOn = true;
      e.velocity = std::clamp(ev.velocity() / 127.0f, 0.05f, 1.0f);
      out.push_back(e);
    }
    if (inWindow(off_beat, off)) {
      MidiNoteEvent e;
      e.sampleOffset = off;
      e.channel = 0;
      e.pitch = std::clamp((int)ev.pitch(), 0, 127);
      e.isNoteOn = false;
      e.velocity = 0.0f;
      out.push_back(e);
    }
  }
}

void CollectSongPatternClipBlockEvents(const ProjectState& state, int ch_idx,
                                       double block_start_sec,
                                       double time_per_block, float sample_rate,
                                       int block_size,
                                       std::vector<MidiNoteEvent>& out) {
  if (state.bpm <= 0.0 || time_per_block <= 0.0 || block_size <= 0 ||
      state.sequencer_patterns.empty()) {
    return;
  }
  const double bps = state.bpm / 60.0;
  const double block_end_sec = block_start_sec + time_per_block;

  for (const auto& [lane_idx, lane_track] : state.tracks) {
    for (const auto& tc : lane_track->timeline_clips) {
      if (tc->muted || tc->pattern_index < 0) continue;
      const double clip_dur = (tc->duration_beats > 0)
                                  ? tc->duration_beats * 60.0 / state.bpm
                                  : tc->duration_sec;
      if (clip_dur <= 0.0) continue;
      const double clip_end_sec = tc->start_time_sec + clip_dur;
      if (block_end_sec <= tc->start_time_sec ||
          block_start_sec >= clip_end_sec) {
        continue;
      }

      for (const auto& pat : state.sequencer_patterns) {
        if (pat.pattern_index != tc->pattern_index) continue;
        const double pat_loop_beats =
            (pat.length_steps > 0 ? pat.length_steps : 16) * 0.25;
        const double ov_start_sec =
            std::max(block_start_sec, tc->start_time_sec);
        const double ov_end_sec = std::min(block_end_sec, clip_end_sec);
        if (ov_end_sec > ov_start_sec) {
          const int sample_shift = std::clamp(
              (int)std::llround((ov_start_sec - block_start_sec) * sample_rate),
              0, std::max(0, block_size - 1));
          const int sub_block = std::max(1, block_size - sample_shift);
          std::vector<MidiNoteEvent> clip_events;
          CollectPatternBlockMidiEvents(
              pat, ch_idx, state.swing_amount, pat_loop_beats,
              (ov_start_sec - tc->start_time_sec) * bps,
              (ov_end_sec - ov_start_sec) * bps, state.bpm, sample_rate,
              sub_block, true, clip_events);
          for (auto& ev : clip_events) {
            ev.sampleOffset =
                std::clamp(ev.sampleOffset + sample_shift, 0, block_size - 1);
            out.push_back(ev);
          }
        }

        // If this block crosses the end of the pattern clip, emit NoteOffs for
        // all pitches used by this channel in the pattern so long notes stop.
        if (block_start_sec < clip_end_sec && block_end_sec >= clip_end_sec) {
          auto it = pat.channels.find(ch_idx);
          if (it != pat.channels.end()) {
            const int end_offset =
                std::clamp((int)std::llround((clip_end_sec - block_start_sec) *
                                             sample_rate),
                           0, block_size - 1);
            bool active_pitches[128]{};
            const int max_steps =
                std::min((int)it->second.steps.size(),
                         pat.length_steps > 0 ? pat.length_steps : 16);
            for (int s = 0; s < max_steps; ++s) {
              if (!it->second.steps[s]) continue;
              const float p_norm = (s < (int)it->second.step_pitches.size())
                                       ? it->second.step_pitches[s]
                                       : 0.0f;
              active_pitches[std::clamp(60 + (int)std::lround(p_norm * 12.0f),
                                        0, 127)] = true;
            }
            for (const auto& nev : it->second.notes) {
              active_pitches[std::clamp((int)nev.pitch(), 0, 127)] = true;
            }
            for (int pitch = 0; pitch < 128; ++pitch) {
              if (!active_pitches[pitch]) continue;
              MidiNoteEvent off_ev;
              off_ev.sampleOffset = end_offset;
              off_ev.channel = 0;
              off_ev.pitch = pitch;
              off_ev.isNoteOn = false;
              off_ev.velocity = 0.0f;
              out.push_back(off_ev);
            }
          }
        }
      }
    }
  }
}

double GetProjectDuration(const ProjectState& state) {
  double max_duration = 0.0;
  for (const auto& [idx, track] : state.tracks) {
    for (const auto& tc : track->timeline_clips) {
      // For MIDI clips, convert duration_beats to seconds using project BPM
      double clip_duration_sec = (tc->duration_beats > 0)
                                     ? tc->duration_beats * 60.0 / state.bpm
                                     : tc->duration_sec;
      double end_time = tc->start_time_sec + clip_duration_sec;
      if (end_time > max_duration) {
        max_duration = end_time;
      }
    }
  }
  if (max_duration <= 0.0 &&
      state.playback_mode == SequencerPlaybackMode::PAT &&
      !state.sequencer_patterns.empty() && state.bpm > 0.0) {
    int psteps = 16;
    for (const auto& pat : state.sequencer_patterns) {
      if (pat.pattern_index == state.selected_pattern_index) {
        psteps = pat.length_steps > 0 ? pat.length_steps : 16;
        break;
      }
    }
    return (psteps * 0.25) * (60.0 / state.bpm);
  }
  return max_duration > 0.0 ? max_duration + 2.0 : 0.0;
}

void DrainRtControlQueue(ProjectState& state) {
  RtControlEvent batch[256];
  while (true) {
    size_t n = state.rt_control_queue.popBatch(batch, 256);
    if (n == 0) break;
    for (size_t i = 0; i < n; ++i) {
      const auto& ev = batch[i];
      switch (ev.type) {
        case RtControlEventType::PARAM_UPDATE: {
          auto it = state.tracks.find(ev.trackIndex);
          if (it != state.tracks.end() && it->second) {
            auto& plugins = it->second->plugins;
            if (ev.pluginIndex >= 0 &&
                ev.pluginIndex < static_cast<int>(plugins.size()) &&
                plugins[ev.pluginIndex]) {
              plugins[ev.pluginIndex]->setParameterValue(ev.paramId, ev.value0);
            }
          }
          break;
        }
        case RtControlEventType::TRACK_GAIN_PAN: {
          auto it = state.tracks.find(ev.trackIndex);
          if (it != state.tracks.end() && it->second) {
            it->second->volume = static_cast<float>(ev.value0);
            it->second->pan = ev.value1;
            const uint32_t flags = ev.paramId;
            if (flags & 1u) it->second->muted = (flags & 2u) != 0;
            if (flags & 4u) it->second->soloed = (flags & 8u) != 0;
          }
          break;
        }
        case RtControlEventType::TRACK_EQ_SEP: {
          auto it = state.tracks.find(ev.trackIndex);
          if (it != state.tracks.end() && it->second) {
            it->second->eq_low = static_cast<float>(ev.value0);
            it->second->eq_mid = ev.value1;
            it->second->eq_high = ev.value2;
          }
          break;
        }
        case RtControlEventType::TRANSPORT_CMD: {
          const auto act = static_cast<RtTransportAction>(ev.paramId);
          switch (act) {
            case RtTransportAction::PLAY:
              state.is_timeline_playing.store(true, std::memory_order_relaxed);
              break;
            case RtTransportAction::STOP:
              state.is_timeline_playing.store(false, std::memory_order_relaxed);
              for (auto& [tidx, tr] : state.tracks) {
                if (tr) {
                  tr->playing_slot = -1;
                  tr->panic_requested_.store(true, std::memory_order_relaxed);
                }
              }
              break;
            case RtTransportAction::SEEK:
              state.playhead_pos_sec.store(ev.value0,
                                           std::memory_order_relaxed);
              break;
            case RtTransportAction::SET_BPM:
              if (ev.value0 > 0.0) {
                state.bpm.store(ev.value0, std::memory_order_relaxed);
              }
              break;
            case RtTransportAction::SET_LOOP:
              state.loop_enabled.store(ev.value2 > 0.5f,
                                       std::memory_order_relaxed);
              state.loop_start_sec.store(ev.value0, std::memory_order_relaxed);
              state.loop_end_sec.store(static_cast<double>(ev.value1),
                                       std::memory_order_relaxed);
              break;
            case RtTransportAction::SET_MASTER_VOL:
              state.master_volume.store(
                  std::clamp(static_cast<float>(ev.value0), 0.0f, 1.5f),
                  std::memory_order_relaxed);
              break;
            case RtTransportAction::SET_MASTER_PITCH:
              state.master_pitch.store(
                  std::clamp(static_cast<float>(ev.value0), -12.0f, 12.0f),
                  std::memory_order_relaxed);
              break;
          }
          break;
        }
        case RtControlEventType::LIVE_MIDI_NOTE: {
          auto it = state.tracks.find(ev.trackIndex);
          if (it != state.tracks.end() && it->second) {
            MidiNoteEvent me{};
            me.sampleOffset = 0;
            me.isNoteOn = ((ev.paramId >> 16) & 1u) != 0;
            me.channel = static_cast<uint8_t>((ev.paramId >> 8) & 0xFFu);
            me.pitch = static_cast<uint8_t>(ev.paramId & 0x7Fu);
            me.velocity = ev.value1;
            me.pan = ev.value2;
            std::lock_guard<std::mutex> mlock(it->second->virtual_midi_mutex);
            it->second->virtual_midi_queue.push_back(me);
          }
          break;
        }
        case RtControlEventType::PANIC: {
          for (auto& [tidx, tr] : state.tracks) {
            if (!tr) continue;
            if (ev.trackIndex < 0 || ev.trackIndex == tidx) {
              tr->playing_slot = -1;
              tr->panic_requested_.store(true, std::memory_order_relaxed);
            }
          }
          break;
        }
        case RtControlEventType::PLUGIN_BYPASS_MIX: {
          auto it = state.tracks.find(ev.trackIndex);
          if (it != state.tracks.end() && it->second) {
            const bool bypassed = (ev.paramId & 1u) != 0;
            if (bypassed) {
              it->second->plugin_bypass[ev.pluginIndex] = true;
            } else {
              it->second->plugin_bypass.erase(ev.pluginIndex);
            }
            if (ev.paramId & 2u) {
              it->second->plugin_mix[ev.pluginIndex] =
                  std::clamp(ev.value1, 0.0f, 1.0f);
            }
          }
          break;
        }
      }
    }
  }
}

AudioGraph* RebuildAndPublishAudioGraph(ProjectState& state,
                                        int max_block_size) {
  GraphBuilder* b = d_graph_builder_create(max_block_size);
  if (!b) return nullptr;

  const double sr = state.sample_rate.load(std::memory_order_relaxed) > 0.0
                        ? state.sample_rate.load(std::memory_order_relaxed)
                        : 44100.0;
  bool any_normal_soloed = false;
  bool any_bus_soloed = false;
  for (const auto& [idx, tr] : state.tracks) {
    if (!tr || !tr->soloed) continue;
    if (tr->track_type == Track::TrackType::NORMAL)
      any_normal_soloed = true;
    else if (tr->track_type == Track::TrackType::GROUP ||
             tr->track_type == Track::TrackType::AUX)
      any_bus_soloed = true;
  }

  std::map<int, int> track_entry_node;
  std::map<int, int> track_pre_fader_node;
  std::map<int, int> track_post_fader_node;
  std::map<std::pair<int, int>, int> plugin_node_map;

  int master_sum_node = d_graph_builder_add_sum_bus(
      b, 0, state.master_volume.load(std::memory_order_relaxed), false);
  int master_out_node = master_sum_node;

  for (auto& [tidx, track] : state.tracks) {
    if (!track) continue;
    int cur_node = -1;
    if (track->freeze_state.is_frozen &&
        track->track_type == Track::TrackType::NORMAL) {
      cur_node = d_graph_builder_add_audio_stream(
          b, tidx,
          track->freeze_state.frozen_audio_data.empty()
              ? nullptr
              : track->freeze_state.frozen_audio_data.data(),
          static_cast<int>(track->freeze_state.frozen_audio_data.size()),
          track->freeze_state.frozen_num_channels, nullptr, track.get());
      track_entry_node[tidx] = cur_node;
    } else if (track->track_type == Track::TrackType::NORMAL) {
      int inst_lat = 0;
      if (!track->plugins.empty() && track->plugins[0] &&
          track->plugins[0]->isInstrument() && !track->plugin_bypass.count(0)) {
        inst_lat = std::max(0, track->plugins[0]->getLatencySamples());
      }
      cur_node = d_graph_builder_add_generator(b, tidx, nullptr, track.get(),
                                               inst_lat);
      track_entry_node[tidx] = cur_node;
    } else if (track->track_type == Track::TrackType::GROUP ||
               track->track_type == Track::TrackType::AUX) {
      cur_node = d_graph_builder_add_sum_bus(b, tidx, 1.0f, false);
      track_entry_node[tidx] = cur_node;
    } else if (track->track_type == Track::TrackType::MASTER) {
      cur_node = master_sum_node;
      track_entry_node[tidx] = cur_node;
    }

    if (!track->freeze_state.is_frozen) {
      for (size_t pi = 0; pi < track->plugins.size(); ++pi) {
        if (!track->plugins[pi]) continue;
        if (pi == 0 && track->plugins[pi]->isInstrument()) continue;
        const bool bp = track->plugin_bypass.count(static_cast<int>(pi)) > 0;
        const float mix = track->GetPluginMix(static_cast<int>(pi));
        const int lat =
            (!bp && mix > 0.0001f)
                ? std::max(0, track->plugins[pi]->getLatencySamples())
                : 0;
        const int pnode =
            d_graph_builder_add_plugin(b, tidx, static_cast<int>(pi), nullptr,
                                       track->plugins[pi].get(), lat, mix, bp);
        d_graph_builder_add_edge(b, cur_node, pnode, 1.0f, false);
        plugin_node_map[{tidx, static_cast<int>(pi)}] = pnode;
        cur_node = pnode;
      }
    }

    const int sc_tap = d_graph_builder_add_meter_tap(
        b, tidx, track->rt_sc_l.data(), track->rt_sc_r.data(),
        &track->rt_sc_valid);
    d_graph_builder_add_edge(b, cur_node, sc_tap, 1.0f, false);
    track_pre_fader_node[tidx] = sc_tap;

    const bool scope_soloed = (track->track_type == Track::TrackType::NORMAL)
                                  ? any_normal_soloed
                              : (track->track_type == Track::TrackType::GROUP ||
                                 track->track_type == Track::TrackType::AUX)
                                  ? any_bus_soloed
                                  : false;
    const bool audible = !(track->muted || (scope_soloed && !track->soloed));
    const int gpe_node = d_graph_builder_add_gain_pan_eq(
        b, tidx, track->volume, track->pan, audible, track->invert_phase,
        track->eq_low, track->eq_mid, track->eq_high, track->stereo_sep, sr,
        track->eq_filter_state);
    d_graph_builder_add_edge(b, sc_tap, gpe_node, 1.0f, false);
    track_post_fader_node[tidx] = gpe_node;
    if (track->track_type == Track::TrackType::MASTER) {
      master_out_node = gpe_node;
    }
  }

  for (const auto& [tidx, track] : state.tracks) {
    if (!track || track->track_type == Track::TrackType::MASTER) continue;
    const int post_node = track_post_fader_node[tidx];
    const int pre_node = track_pre_fader_node[tidx];

    int out_idx = track->output_track_index >= 0 ? track->output_track_index
                                                 : track->group_parent_index;
    int dst_entry = master_sum_node;
    if (out_idx >= 0) {
      auto git = state.tracks.find(out_idx);
      if (git != state.tracks.end() && git->second &&
          (git->second->track_type == Track::TrackType::GROUP ||
           git->second->track_type == Track::TrackType::AUX)) {
        dst_entry = track_entry_node[out_idx];
      }
    }
    d_graph_builder_add_edge(b, post_node, dst_entry, 1.0f, false);

    for (const auto& send : track->aux_sends) {
      if (send.level <= 0.0f) continue;
      auto ait = state.tracks.find(send.aux_track_index);
      if (ait != state.tracks.end() && ait->second &&
          ait->second->track_type == Track::TrackType::AUX) {
        const int src_n = send.pre_fader ? pre_node : post_node;
        d_graph_builder_add_edge(b, src_n,
                                 track_entry_node[send.aux_track_index],
                                 send.level, false);
      }
    }

    for (const auto& [pidx, sc] : track->plugin_sidechain) {
      if (sc.source_track_index < 0) continue;
      auto pit = plugin_node_map.find({tidx, pidx});
      auto sit = track_pre_fader_node.find(sc.source_track_index);
      if (pit != plugin_node_map.end() && sit != track_pre_fader_node.end()) {
        d_graph_builder_add_edge(b, sit->second, pit->second, 1.0f, true);
      }
    }
  }

  d_graph_builder_set_master(b, master_out_node);
  AudioGraph* compiled = d_graph_builder_compile(b);
  d_graph_builder_destroy(b);
  if (compiled) {
    state.total_pdc_latency_samples.store(
        d_audio_graph_get_total_latency(compiled), std::memory_order_relaxed);
    state.audio_graph_rcu.publish(compiled);
    state.compiled_graph_revision.store(
        state.state_revision.load(std::memory_order_relaxed),
        std::memory_order_relaxed);
  }
  return compiled;
}

void RenderProjectAudioBlock(ProjectState& state, HostProcessContext& context,
                             RenderProjectWorkspace& ws, int block_size,
                             const RenderBlockOptions& opts) {
  DrainRtControlQueue(state);
  const uint64_t cur_rev = state.state_revision.load(std::memory_order_relaxed);
  if (state.audio_graph_rcu.acquire() == nullptr ||
      state.compiled_graph_revision.load(std::memory_order_relaxed) !=
          cur_rev) {
    state.audio_graph_rcu.release();
    RebuildAndPublishAudioGraph(state);
  } else {
    state.audio_graph_rcu.release();
  }
  AudioGraph* active_graph = state.audio_graph_rcu.acquire();
  struct GraphReleaseGuard {
    AudioGraphRcuHandle& rcu;
    ~GraphReleaseGuard() { rcu.release(); }
  } graph_guard{state.audio_graph_rcu};
  (void)active_graph;

  const int bs = std::min(block_size, RenderProjectWorkspace::kMaxBlockSize);
  if (static_cast<int>(ws.pdcBufL.size()) < bs) {
    ws.pdcBufL.assign(bs, 0.0);
    ws.pdcBufR.assign(bs, 0.0);
    ws.scPdcBufL.assign(bs, 0.0f);
    ws.scPdcBufR.assign(bs, 0.0f);
  }
  double* pdcBufL = ws.pdcBufL.data();
  double* pdcBufR = ws.pdcBufR.data();
  float* scPdcBufL = ws.scPdcBufL.data();
  float* scPdcBufR = ws.scPdcBufR.data();
  double* bufferL = ws.bufferL.data();
  double* bufferR = ws.bufferR.data();
  double* dryBufL = ws.dryBufL.data();
  double* dryBufR = ws.dryBufR.data();
  float* plugBufL = ws.plugBufL.data();
  float* plugBufR = ws.plugBufR.data();
  float* outChannels[] = {plugBufL, plugBufR};

  std::fill_n(ws.mixBufferL.data(), bs, 0.0);
  std::fill_n(ws.mixBufferR.data(), bs, 0.0);
  std::fill_n(plugBufL, bs, 0.0f);
  std::fill_n(plugBufR, bs, 0.0f);

  const double cur_bpm = opts.cur_bpm > 0.0 ? opts.cur_bpm : 120.0;
  const double cur_playhead = opts.cur_playhead_sec;
  const float sample_rate =
      opts.sample_rate > 0.0f ? opts.sample_rate : 44100.0f;
  const double time_per_block = bs / static_cast<double>(sample_rate);
  const double bps = cur_bpm / 60.0;
  const bool cur_playing = opts.cur_playing;
  const bool cur_recording = opts.cur_recording;
  const bool use_double =
      state.use_double_precision.load(std::memory_order_relaxed);
  const int master_pitch_shift = static_cast<int>(
      std::lround(state.master_pitch.load(std::memory_order_relaxed)));

  bool any_normal_soloed = false;
  bool any_bus_soloed = false;
  for (const auto& sp : state.tracks) {
    if (!sp.second->soloed) continue;
    if (sp.second->track_type == Track::TrackType::NORMAL) {
      any_normal_soloed = true;
    } else if (sp.second->track_type == Track::TrackType::GROUP ||
               sp.second->track_type == Track::TrackType::AUX) {
      any_bus_soloed = true;
    }
  }

  for (const auto& p : state.tracks) {
    p.second->rt_sc_valid = false;
    int self_lat = 0;
    if (!p.second->freeze_state.is_frozen) {
      for (size_t pi = 0; pi < p.second->plugins.size(); ++pi) {
        if (!p.second->plugins[pi]) continue;
        if (p.second->plugin_bypass.count(static_cast<int>(pi))) continue;
        if (pi > 0 && p.second->GetPluginMix(static_cast<int>(pi)) <= 0.0001f)
          continue;
        self_lat += std::max(0, p.second->plugins[pi]->getLatencySamples());
      }
    }
    p.second->rt_self_latency_samples = self_lat;
    p.second->rt_arrival_latency_samples = 0;
    if (p.second->track_type == Track::TrackType::GROUP ||
        p.second->track_type == Track::TrackType::AUX) {
      std::fill_n(p.second->rt_bus_in_l.data(), bs, 0.0);
      std::fill_n(p.second->rt_bus_in_r.data(), bs, 0.0);
    }
  }

  // Propagate topological arrival latency across all tracks -> buses -> master:
  // arrival_latency[v] = max_{u -> v}(arrival_latency[u] + node_latency[u])
  int master_arrival_latency = 0;
  for (int pass = 0; pass < static_cast<int>(state.tracks.size()) + 1; ++pass) {
    bool changed = false;
    for (const auto& [uid, utr] : state.tracks) {
      if (!utr || utr->track_type == Track::TrackType::MASTER) continue;
      const int u_out_lat =
          utr->rt_arrival_latency_samples + utr->rt_self_latency_samples;
      int out_idx = utr->output_track_index >= 0 ? utr->output_track_index
                                                 : utr->group_parent_index;
      bool routed_to_bus = false;
      if (out_idx >= 0) {
        auto git = state.tracks.find(out_idx);
        if (git != state.tracks.end() && git->second &&
            (git->second->track_type == Track::TrackType::GROUP ||
             git->second->track_type == Track::TrackType::AUX)) {
          routed_to_bus = true;
          if (u_out_lat > git->second->rt_arrival_latency_samples) {
            git->second->rt_arrival_latency_samples = u_out_lat;
            changed = true;
          }
        }
      }
      if (!routed_to_bus && u_out_lat > master_arrival_latency) {
        master_arrival_latency = u_out_lat;
        changed = true;
      }
      for (const auto& send : utr->aux_sends) {
        if (send.level <= 0.0f) continue;
        auto ait = state.tracks.find(send.aux_track_index);
        if (ait != state.tracks.end() && ait->second &&
            ait->second->track_type == Track::TrackType::AUX) {
          if (u_out_lat > ait->second->rt_arrival_latency_samples) {
            ait->second->rt_arrival_latency_samples = u_out_lat;
            changed = true;
          }
        }
      }
    }
    if (!changed) break;
  }
  state.total_pdc_latency_samples.store(master_arrival_latency,
                                        std::memory_order_relaxed);

  const bool allow_timeline_clips =
      (state.playback_mode.load(std::memory_order_relaxed) !=
           SequencerPlaybackMode::PAT ||
       state.sequencer_patterns.empty());

  // Tick control-rate DAW-wide global modifiers (LFO, StepModulator,
  // RandomSmooth) once per audio block before rendering tracks.
  // EnvelopeFollower modifiers are fed right after their source track captures
  // its post-FX audio buffer (`rt_sc_l`/`rt_sc_r`).
  for (auto& gmod : state.global_modulators) {
    if (!gmod.enabled) continue;
    if (gmod.type != GlobalModulator::Type::ENVELOPE_FOLLOWER) {
      gmod.tickControl(bs, sample_rate, cur_bpm);
    }
  }

  auto renderTrack = [&](Track* track, int track_idx, bool render_content) {
    // Fast path for frozen tracks (Phase 6): bypass generator, clips,
    // automation, modulation, and insert FX completely so plugin process()
    // call count is 0, and play back the pre-rendered 32-bit float stem
    // directly into bufferL/bufferR (post-insert / pre-fader).
    if (track->freeze_state.is_frozen) {
      std::fill_n(bufferL, bs, 0.0);
      std::fill_n(bufferR, bs, 0.0);
      if (cur_playing && !track->freeze_state.frozen_audio_data.empty()) {
        const int ch = std::max(1, track->freeze_state.frozen_num_channels);
        const int64_t total_frames =
            static_cast<int64_t>(track->freeze_state.frozen_audio_data.size()) /
            ch;
        const int64_t start_frame =
            static_cast<int64_t>(std::llround(cur_playhead * sample_rate));
        const float* src = track->freeze_state.frozen_audio_data.data();
        for (int i = 0; i < bs; ++i) {
          const int64_t f = start_frame + i;
          if (f >= 0 && f < total_frames) {
            if (ch >= 2) {
              bufferL[i] = static_cast<double>(src[f * ch]);
              bufferR[i] = static_cast<double>(src[f * ch + 1]);
            } else {
              bufferL[i] = static_cast<double>(src[f]);
              bufferR[i] = static_cast<double>(src[f]);
            }
          }
        }
      }
    } else {
      // 0. Apply Automation & Modulation (per-plugin + cross-track
      // GlobalModulators) before instruments and effects render so slot-0
      // synths and insert FX both receive up-to-date values on the current
      // block without cumulative drift.
      if (cur_playing) {
        double current_beats = cur_playhead * bps;
        double end_beats = (cur_playhead + time_per_block) * bps;
        std::map<int, std::vector<ParamAutomationEvent>> per_plugin_events;
        for (const auto& lane : track->automation_lanes) {
          if (lane.clips.empty()) continue;
          // Track-level automation target (Volume / Pan / Mute / EQ / Aux
          // Sends)
          if (lane.plugin_idx == kTrackAutomationPluginIdx) {
            float val = std::clamp(
                GetAutomationValue(lane, current_beats, cur_bpm), 0.0f, 1.0f);
            if (lane.param_id == TRACK_AUTO_VOLUME) {
              track->volume = val * 2.0f;
            } else if (lane.param_id == TRACK_AUTO_PAN) {
              track->pan = val * 2.0f - 1.0f;
            } else if (lane.param_id == TRACK_AUTO_MUTE) {
              track->muted = (val >= 0.5f);
            } else if (lane.param_id == TRACK_AUTO_EQ_LOW) {
              track->eq_low = val;
            } else if (lane.param_id == TRACK_AUTO_EQ_MID) {
              track->eq_mid = val;
            } else if (lane.param_id == TRACK_AUTO_EQ_HIGH) {
              track->eq_high = val;
            } else if (lane.param_id >= TRACK_AUTO_AUX_SEND_0) {
              size_t aux_i =
                  static_cast<size_t>(lane.param_id - TRACK_AUTO_AUX_SEND_0);
              if (aux_i < track->aux_sends.size()) {
                track->aux_sends[aux_i].level = val;
              }
            }
            continue;
          }
          if (lane.plugin_idx >= 0 &&
              lane.plugin_idx < static_cast<int>(track->plugins.size()) &&
              track->plugins[lane.plugin_idx]) {
            float start_val = GetAutomationValue(lane, current_beats, cur_bpm);
            auto& evs = per_plugin_events[lane.plugin_idx];
            evs.push_back({0, lane.param_id, start_val});

            // Emit interior automation breakpoints falling inside this block
            // for sample-accurate delivery.
            for (const auto& tc : lane.clips) {
              if (!tc || !tc->clip || tc->clip->type != Clip::AUTOMATION)
                continue;
              double clip_start_b = tc->start_time_sec * bps;
              double clip_end_b = clip_start_b + tc->duration_beats;
              if (clip_end_b <= current_beats || clip_start_b >= end_beats)
                continue;
              for (const auto& pt : tc->clip->automation_points) {
                double pt_beats = clip_start_b + pt.time_beats();
                if (pt_beats > current_beats && pt_beats < end_beats) {
                  int off = static_cast<int>(
                      ((pt_beats - current_beats) / bps) * sample_rate);
                  off = std::clamp(off, 1, std::max(1, bs - 1));
                  evs.push_back({off, lane.param_id, pt.value()});
                }
              }
            }

            float end_val = GetAutomationValue(lane, end_beats, cur_bpm);
            if (bs > 1 && std::abs(end_val - start_val) > 1e-6f) {
              evs.push_back({bs - 1, lane.param_id, end_val});
            }
            track->setBaseParam(lane.plugin_idx, lane.param_id, end_val);
          }
        }

        // 0b. Evaluate Clip-Bound Automation lanes embedded inside
        // TimelineClips (and SequencerPatterns referenced by pattern clips or
        // active in PAT mode).
        auto applyClipLaneOverWindow = [&](const ClipAutomationLane& cal,
                                           double local_start_beats,
                                           double local_end_beats) {
          if (cal.points.empty()) return;
          if (cal.target_track_index >= 0 &&
              cal.target_track_index != track_idx)
            return;
          int pidx = cal.plugin_idx;
          if (cal.plugin_id != 0) {
            for (size_t pi = 0; pi < track->plugin_ids.size(); ++pi) {
              if (track->plugin_ids[pi] == cal.plugin_id) {
                pidx = static_cast<int>(pi);
                break;
              }
            }
          }
          if (pidx < 0 || pidx >= static_cast<int>(track->plugins.size()) ||
              !track->plugins[pidx])
            return;
          float start_val =
              EvaluateAutomationPoints(cal.points, local_start_beats);
          auto& evs = per_plugin_events[pidx];
          evs.push_back({0, cal.param_id, start_val});
          for (const auto& pt : cal.points) {
            if (pt.time_beats() > local_start_beats &&
                pt.time_beats() < local_end_beats) {
              int off = static_cast<int>(
                  ((pt.time_beats() - local_start_beats) / bps) * sample_rate);
              off = std::clamp(off, 1, std::max(1, bs - 1));
              evs.push_back({off, cal.param_id, pt.value()});
            }
          }
          float end_val = EvaluateAutomationPoints(cal.points, local_end_beats);
          if (bs > 1 && std::abs(end_val - start_val) > 1e-6f) {
            evs.push_back({bs - 1, cal.param_id, end_val});
          }
          track->setBaseParam(pidx, cal.param_id, end_val);
        };

        if (allow_timeline_clips) {
          for (const auto& tc : track->timeline_clips) {
            if (!tc || tc->muted) continue;
            double clip_start_b = tc->start_time_sec * bps;
            double clip_dur_b =
                tc->duration_beats > 0.0
                    ? tc->duration_beats
                    : (tc->duration_sec > 0.0 ? tc->duration_sec * bps : 0.0);
            if (clip_dur_b <= 0.0) continue;
            double clip_end_b = clip_start_b + clip_dur_b;
            if (end_beats <= clip_start_b || current_beats >= clip_end_b)
              continue;

            double local_start_b = std::max(0.0, current_beats - clip_start_b) +
                                   tc->trim_start_beats;
            double local_end_b =
                std::min(clip_dur_b, end_beats - clip_start_b) +
                tc->trim_start_beats;
            if (tc->clip && tc->clip->is_loop &&
                tc->loop_interval_beats > 0.0) {
              local_start_b = tc->trim_start_beats +
                              std::fmod(local_start_b - tc->trim_start_beats,
                                        tc->loop_interval_beats);
              local_end_b = local_start_b + (end_beats - current_beats);
            }

            for (const auto& cal : tc->clip_automation_lanes) {
              applyClipLaneOverWindow(cal, local_start_b, local_end_b);
            }

            // If this TimelineClip is a SequencerPattern clip, also evaluate
            // the pattern's own clip_automation_lanes!
            if (tc->pattern_index >= 0) {
              for (const auto& pat : state.sequencer_patterns) {
                if (pat.pattern_index == tc->pattern_index) {
                  for (const auto& cal : pat.clip_automation_lanes) {
                    applyClipLaneOverWindow(cal, local_start_b, local_end_b);
                  }
                  break;
                }
              }
            }
          }
        } else if (!state.sequencer_patterns.empty()) {
          // PAT mode: evaluate selected pattern's clip_automation_lanes wrapped
          // to the pattern length.
          int sel =
              state.selected_pattern_index.load(std::memory_order_relaxed);
          for (const auto& pat : state.sequencer_patterns) {
            if (pat.pattern_index == sel) {
              double pat_beats = std::max(1, pat.length_steps) * 0.25;
              double local_start_b = std::fmod(current_beats, pat_beats);
              double local_end_b = local_start_b + (end_beats - current_beats);
              for (const auto& cal : pat.clip_automation_lanes) {
                applyClipLaneOverWindow(cal, local_start_b, local_end_b);
              }
              break;
            }
          }
        }

        for (auto& [pidx, evs] : per_plugin_events) {
          std::stable_sort(
              evs.begin(), evs.end(),
              [](const ParamAutomationEvent& a, const ParamAutomationEvent& b) {
                return a.sample_offset < b.sample_offset;
              });
          track->plugins[pidx]->queueParamEvents(evs);
        }
      }

      {
        std::map<std::pair<int, uint32_t>, double> mod_offsets;
        for (auto& [pidx, pmod] : track->modulations) {
          if (pidx < 0 || pidx >= static_cast<int>(track->plugins.size()) ||
              !track->plugins[pidx])
            continue;
          for (int s = 0; s < Modulator::kMaxSlots; ++s) {
            auto& mod = pmod.slots[s];
            if (!mod.assigned || mod.depth == 0.0f) continue;
            float offset = mod.tick(bs, sample_rate, cur_bpm);
            mod_offsets[{pidx, mod.param_id}] += static_cast<double>(offset);
          }
        }
        for (const auto& gmod : state.global_modulators) {
          if (!gmod.enabled) continue;
          for (const auto& dest : gmod.destinations) {
            const bool track_match =
                (dest.track_id != 0 && track->track_id != 0)
                    ? (dest.track_id == track->track_id)
                    : (dest.track_index == track_idx);
            if (!track_match) continue;
            int pidx = dest.plugin_index;
            if (dest.plugin_id != 0) {
              for (size_t i = 0; i < track->plugin_ids.size(); ++i) {
                if (track->plugin_ids[i] == dest.plugin_id) {
                  pidx = static_cast<int>(i);
                  break;
                }
              }
            }
            if (pidx < 0 || pidx >= static_cast<int>(track->plugins.size()) ||
                !track->plugins[pidx])
              continue;
            float offset = gmod.computeOffset(dest.depth, dest.bipolar);
            mod_offsets[{pidx, dest.param_id}] += static_cast<double>(offset);
          }
        }
        for (const auto& [key, total_offset] : mod_offsets) {
          auto* plugin = track->plugins[key.first].get();
          double base =
              track->getOrCaptureBaseParam(key.first, key.second, plugin);
          double modulated = std::clamp(base + total_offset, 0.0, 1.0);
          plugin->setParameterValue(key.second, modulated);
        }
      }
      if (track->track_type == Track::TrackType::GROUP ||
          track->track_type == Track::TrackType::AUX) {
        for (int i = 0; i < bs; ++i) {
          bufferL[i] = track->rt_bus_in_l[i];
          bufferR[i] = track->rt_bus_in_r[i];
        }
      } else {
        std::fill_n(bufferL, bs, 0.0);
        std::fill_n(bufferR, bs, 0.0);
      }

      if (render_content) {
        // 1. Session clip playback (MIDI events already collected in Pass 0)
        if (track->playing_slot >= 0 &&
            track->clips.count(track->playing_slot) &&
            track->clips[track->playing_slot]) {
          auto& clip = track->clips[track->playing_slot];
          if (clip->type == Clip::Type::AUDIO) {
            int start_sample =
                static_cast<int>(track->current_time_sec * sample_rate);
            d_render_session_audio_clip_block(
                clip->audio_data.data(),
                static_cast<int>(clip->audio_data.size()), clip->num_channels,
                clip->is_loop, start_sample, bufferL, bufferR, bs);
          }
          track->current_time_sec += time_per_block;
        }

        // 1c. Run instrument plugin using Pass-0 collected/processed MIDI
        if (!track->plugins.empty() && track->plugins[0]->isInstrument()) {
          if (!track->plugin_bypass.count(0)) {
            track->plugins[0]->process(nullptr, outChannels, bs, context,
                                       track->rt_block_midi_events);
            for (int i = 0; i < bs; ++i) {
              bufferL[i] += plugBufL[i];
              bufferR[i] += plugBufR[i];
            }
            std::fill_n(plugBufL, bs, 0.0f);
            std::fill_n(plugBufR, bs, 0.0f);
          }
        }
      }  // end if (render_content)

      // 2. Timeline audio clip playback (Playlist Audio clips on NORMAL or
      // GROUP tracks)
      if (cur_playing && allow_timeline_clips) {
        for (const auto& tc : track->timeline_clips) {
          if (!tc->clip || tc->muted || tc->pattern_index >= 0) continue;
          if (tc->clip->type == Clip::Type::MIDI) continue;
          double clip_duration = (tc->duration_beats > 0)
                                     ? tc->duration_beats * 60.0 / cur_bpm
                                     : tc->duration_sec;
          if (cur_playhead + time_per_block > tc->start_time_sec &&
              cur_playhead < tc->start_time_sec + clip_duration) {
            // Automatic overlap crossfade detection on same track (zero-alloc)
            const double start_a = tc->start_time_sec;
            const double end_a = start_a + clip_duration;
            double auto_xfade_in = 0.0;
            double auto_xfade_out = 0.0;
            for (const auto& other : track->timeline_clips) {
              if (!other || other.get() == tc.get() || !other->clip ||
                  other->muted || other->pattern_index >= 0 ||
                  other->clip->type == Clip::Type::MIDI) {
                continue;
              }
              double other_dur = (other->duration_beats > 0)
                                     ? other->duration_beats * 60.0 / cur_bpm
                                     : other->duration_sec;
              if (other_dur <= 0.0) continue;
              const double start_b = other->start_time_sec;
              const double end_b = start_b + other_dur;
              if (start_b < start_a && end_b > start_a && end_b < end_a) {
                auto_xfade_in = std::max(auto_xfade_in, end_b - start_a);
              }
              if (start_b > start_a && start_b < end_a && end_b > end_a) {
                auto_xfade_out = std::max(auto_xfade_out, end_a - start_b);
              }
            }
            const double gain_lin =
                (std::abs(tc->gain_db) > 1e-4f)
                    ? std::pow(10.0, static_cast<double>(tc->gain_db) / 20.0)
                    : 1.0;

            double clip_local_time = cur_playhead - tc->start_time_sec;
            int content_samples = static_cast<int>(tc->clip->audio_data.size());
            if (tc->clip->num_channels == 2) content_samples /= 2;
            int trim_samples =
                (bps > 0)
                    ? static_cast<int>(tc->trim_start_beats / bps * sample_rate)
                    : 0;
            int start_sample =
                trim_samples + static_cast<int>(clip_local_time * sample_rate);
            int loop_len;
            if (tc->loop_interval_beats > 0 && bps > 0) {
              loop_len =
                  static_cast<int>(tc->loop_interval_beats / bps * sample_rate);
            } else {
              loop_len = content_samples - trim_samples;
            }
            const bool is_warped = (tc->warp_mode != WarpModeCode::OFF) ||
                                   (std::abs(tc->pitch_semitones) > 1e-4f) ||
                                   !tc->warp_markers.empty();
            if (is_warped && content_samples > 0) {
              if (!tc->time_stretcher) {
                tc->time_stretcher = std::make_unique<TimeStretcherHandle>();
              }
              const double start_beat =
                  tc->trim_start_beats + clip_local_time * bps;
              const double orig_bpm =
                  (tc->original_bpm > 1.0) ? tc->original_bpm : cur_bpm;
              std::vector<double> wL(static_cast<size_t>(bs), 0.0);
              std::vector<double> wR(static_cast<size_t>(bs), 0.0);
              tc->time_stretcher->renderBlock(
                  tc->clip->audio_data.data(), content_samples,
                  tc->clip->num_channels, tc->clip->is_loop, start_beat,
                  cur_bpm, sample_rate, tc->warp_mode, orig_bpm,
                  tc->pitch_semitones,
                  tc->warp_markers.empty() ? nullptr : tc->warp_markers.data(),
                  tc->warp_markers.size(), wL.data(), wR.data(), bs);
              for (int i = 0; i < bs; ++i) {
                double t =
                    clip_local_time + static_cast<double>(i) / sample_rate;
                if (t < 0.0 || t >= clip_duration) continue;
                double gain = gain_lin;
                double in_g = 1.0;
                if (tc->fade_in_sec > 0.0 && t < tc->fade_in_sec) {
                  in_g = d_eval_fade_curve(t / tc->fade_in_sec, tc->fade_curve);
                }
                if (auto_xfade_in > 0.0 && t < auto_xfade_in) {
                  in_g =
                      std::min(in_g, d_eval_fade_curve(t / auto_xfade_in, 0));
                }
                double out_g = 1.0;
                if (tc->fade_out_sec > 0.0 &&
                    t > clip_duration - tc->fade_out_sec) {
                  out_g = d_eval_fade_curve(
                      (clip_duration - t) / tc->fade_out_sec, tc->fade_curve);
                }
                if (auto_xfade_out > 0.0 &&
                    t > clip_duration - auto_xfade_out) {
                  out_g = std::min(
                      out_g, d_eval_fade_curve(
                                 (clip_duration - t) / auto_xfade_out, 0));
                }
                gain *= in_g * out_g;
                bufferL[i] += wL[i] * gain;
                bufferR[i] += wR[i] * gain;
              }
            } else {
              d_render_audio_clip_block_ex(
                  tc->clip->audio_data.data(),
                  static_cast<int>(tc->clip->audio_data.size()),
                  tc->clip->num_channels, tc->clip->is_loop, trim_samples,
                  start_sample, loop_len, clip_local_time, clip_duration,
                  tc->fade_in_sec, tc->fade_out_sec, tc->fade_curve,
                  auto_xfade_in, auto_xfade_out, gain_lin, tc->reversed,
                  sample_rate, bufferL, bufferR, bs);
            }
          }
        }
      }

      if (render_content) {
        // 2a. Recording audio input capture
        if (opts.capture_live_inputs && cur_recording && track->record_armed &&
            track->input_device && track->input_device->is_ready()) {
          ws.input_block.clear();
          int input_ch = track->input_device->get_channels();
          if (track->input_device->read(ws.input_block, bs)) {
            int ch_start = track->input_channel_start;
            bool stereo = track->input_stereo;
            for (int i = 0; i < bs; ++i) {
              if (stereo) {
                int idx_l = i * input_ch + ch_start;
                int idx_r = i * input_ch + ch_start + 1;
                float l = (idx_l < static_cast<int>(ws.input_block.size()))
                              ? ws.input_block[idx_l]
                              : 0.0f;
                float r = (idx_r < static_cast<int>(ws.input_block.size()))
                              ? ws.input_block[idx_r]
                              : 0.0f;
                track->record_buffer.push_back(l);
                track->record_buffer.push_back(r);
                bufferL[i] += l;
                bufferR[i] += r;
              } else {
                int idx = i * input_ch + ch_start;
                float s = (idx < static_cast<int>(ws.input_block.size()))
                              ? ws.input_block[idx]
                              : 0.0f;
                track->record_buffer.push_back(s);
                bufferL[i] += s;
                bufferR[i] += s;
              }
            }
          }
        }
      }  // end if (render_content)

      // (Automation & Modulation already applied in Step 0 before
      // instrument/FX)

      // 4. Process effects (skip instrument at slot 0) with per-slot wet/dry
      // mix
      for (size_t i = 0; i < track->plugins.size(); ++i) {
        if (i == 0 && track->plugins[i]->isInstrument()) continue;
        if (track->plugin_bypass.count(static_cast<int>(i))) continue;
        const float mix = track->GetPluginMix(static_cast<int>(i));
        if (mix <= 0.0001f) continue;
        if (mix < 0.9999f) {
          std::copy(bufferL, bufferL + bs, dryBufL);
          std::copy(bufferR, bufferR + bs, dryBufR);
        }
        float** sc_ptr = nullptr;
        float* sc_ch[2] = {nullptr, nullptr};
        auto sc_it = track->plugin_sidechain.find(static_cast<int>(i));
        if (sc_it != track->plugin_sidechain.end() &&
            sc_it->second.source_track_index >= 0) {
          auto src_it = state.tracks.find(sc_it->second.source_track_index);
          const bool sc_allowed =
              (src_it != state.tracks.end() && src_it->second->rt_sc_valid &&
               (sc_it->second.pre_fader || !src_it->second->muted));
          if (sc_allowed) {
            const int src_out_lat = src_it->second->rt_arrival_latency_samples +
                                    src_it->second->rt_self_latency_samples;
            int cur_plug_arrival = track->rt_arrival_latency_samples;
            for (size_t prev_p = 0; prev_p < i; ++prev_p) {
              if (!track->plugins[prev_p]) continue;
              if (track->plugin_bypass.count(static_cast<int>(prev_p)))
                continue;
              if (prev_p > 0 &&
                  track->GetPluginMix(static_cast<int>(prev_p)) <= 0.0001f)
                continue;
              cur_plug_arrival +=
                  std::max(0, track->plugins[prev_p]->getLatencySamples());
            }
            const int sc_delta = std::max(0, cur_plug_arrival - src_out_lat);
            const int sc_key = -(sc_it->second.source_track_index +
                                 1000 * (static_cast<int>(i) + 1));
            auto& sc_pdc = track->rt_pdc_delays[sc_key];
            sc_pdc.configure(sc_delta, bs);
            if (sc_delta > 0) {
              d_float_to_double_stereo(src_it->second->rt_sc_l.data(),
                                       src_it->second->rt_sc_r.data(), pdcBufL,
                                       pdcBufR, bs);
              sc_pdc.process(pdcBufL, pdcBufR, pdcBufL, pdcBufR, bs);
              d_double_to_float_stereo(pdcBufL, pdcBufR, scPdcBufL, scPdcBufR,
                                       bs);
              sc_ch[0] = scPdcBufL;
              sc_ch[1] = scPdcBufR;
            } else {
              sc_ch[0] = src_it->second->rt_sc_l.data();
              sc_ch[1] = src_it->second->rt_sc_r.data();
            }
            sc_ptr = sc_ch;
          }
        }
        // Resolve MIDI-to-FX events: cross-track source if configured, else own
        // track's processed MIDI events.
        static const std::vector<MidiNoteEvent> kEmptyMidi;
        const std::vector<MidiNoteEvent>* fx_midi =
            &track->rt_block_midi_events;
        auto ms_it = track->plugin_midi_source.find(static_cast<int>(i));
        if (ms_it != track->plugin_midi_source.end() && ms_it->second >= 0) {
          auto src_it = state.tracks.find(ms_it->second);
          if (src_it != state.tracks.end() && src_it->second) {
            fx_midi = &src_it->second->rt_block_midi_events;
          } else {
            fx_midi = &kEmptyMidi;
          }
        }
        d_double_to_float_stereo(bufferL, bufferR, plugBufL, plugBufR, bs);
        track->plugins[i]->process(outChannels, outChannels, bs, context,
                                   *fx_midi, sc_ptr);
        d_float_to_double_stereo(plugBufL, plugBufR, bufferL, bufferR, bs);
        if (mix < 0.9999f) {
          d_blend_dry_wet(dryBufL, dryBufR, bufferL, bufferR, bs, mix);
        }
      }
    }  // end if (!track->freeze_state.is_frozen)

    // 4a. Strip 3-band EQ & Stereo Separation
    d_apply_track_eq_and_stereo_sep(
        bufferL, bufferR, bs, sample_rate, track->eq_low, track->eq_mid,
        track->eq_high, track->stereo_sep, track->eq_filter_state);

    // 4b. Capture post-effects output for sidechain & EnvelopeFollower sources
    d_double_to_float_stereo(bufferL, bufferR, track->rt_sc_l.data(),
                             track->rt_sc_r.data(), bs);
    track->rt_sc_valid = true;

    for (auto& gmod : state.global_modulators) {
      if (!gmod.enabled ||
          gmod.type != GlobalModulator::Type::ENVELOPE_FOLLOWER)
        continue;
      const bool src_match = (gmod.source_track_id != 0 && track->track_id != 0)
                                 ? (gmod.source_track_id == track->track_id)
                                 : (gmod.source_track_index == track_idx);
      if (src_match) {
        gmod.processEnvelopeBlock(track->rt_sc_l.data(), track->rt_sc_r.data(),
                                  bs, sample_rate);
      }
    }

    const bool scope_soloed = (track->track_type == Track::TrackType::NORMAL)
                                  ? any_normal_soloed
                              : (track->track_type == Track::TrackType::GROUP ||
                                 track->track_type == Track::TrackType::AUX)
                                  ? any_bus_soloed
                                  : false;
    bool is_silenced = track->muted || (scope_soloed && !track->soloed);

    const int track_out_lat =
        track->rt_arrival_latency_samples + track->rt_self_latency_samples;

    // 4c. Send pre-fader aux sends (use pre-volume signal when audible, with
    // PDC)
    if (!is_silenced) {
      for (const auto& send : track->aux_sends) {
        if (!send.pre_fader) continue;
        auto it = state.tracks.find(send.aux_track_index);
        if (it == state.tracks.end() ||
            it->second->track_type != Track::TrackType::AUX)
          continue;
        const int aux_delta =
            std::max(0, it->second->rt_arrival_latency_samples - track_out_lat);
        auto& aux_pdc = it->second->rt_pdc_delays[track_idx + 100000];
        aux_pdc.configure(aux_delta, bs);
        if (aux_delta > 0) {
          aux_pdc.process(bufferL, bufferR, pdcBufL, pdcBufR, bs);
          d_accumulate_aux_send(pdcBufL, pdcBufR,
                                it->second->rt_bus_in_l.data(),
                                it->second->rt_bus_in_r.data(), bs, send.level);
        } else {
          d_accumulate_aux_send(bufferL, bufferR,
                                it->second->rt_bus_in_l.data(),
                                it->second->rt_bus_in_r.data(), bs, send.level);
        }
      }
    }

    // 5. Apply zipper-free smoothed volume, pan, mute/solo scope, and phase inv
    float peakL = 0.0f, peakR = 0.0f;
    d_apply_track_gain_and_pan_smoothed(
        bufferL, bufferR, bs, track->volume, track->pan, !is_silenced,
        sample_rate, &track->rt_vol_smoother, &track->rt_pan_smoother, &peakL,
        &peakR);
    if (track->invert_phase) {
      for (int i = 0; i < bs; ++i) {
        bufferL[i] = -bufferL[i];
        bufferR[i] = -bufferR[i];
      }
    }

    // 5b. Send post-fader aux sends (use post-volume/pan signal, with PDC)
    if (!is_silenced) {
      for (const auto& send : track->aux_sends) {
        if (send.pre_fader) continue;
        auto it = state.tracks.find(send.aux_track_index);
        if (it == state.tracks.end() ||
            it->second->track_type != Track::TrackType::AUX)
          continue;
        const int aux_delta =
            std::max(0, it->second->rt_arrival_latency_samples - track_out_lat);
        auto& aux_pdc = it->second->rt_pdc_delays[track_idx + 200000];
        aux_pdc.configure(aux_delta, bs);
        if (aux_delta > 0) {
          aux_pdc.process(bufferL, bufferR, pdcBufL, pdcBufR, bs);
          d_accumulate_aux_send(pdcBufL, pdcBufR,
                                it->second->rt_bus_in_l.data(),
                                it->second->rt_bus_in_r.data(), bs, send.level);
        } else {
          d_accumulate_aux_send(bufferL, bufferR,
                                it->second->rt_bus_in_l.data(),
                                it->second->rt_bus_in_r.data(), bs, send.level);
        }
      }
    }

    if (!use_double) {
      for (int i = 0; i < bs; ++i) {
        bufferL[i] = static_cast<float>(bufferL[i]);
        bufferR[i] = static_cast<float>(bufferR[i]);
      }
    }

    int out_idx = track->output_track_index;
    if (out_idx < 0 && track->group_parent_index >= 0) {
      out_idx = track->group_parent_index;
    }
    double* dest_l = ws.mixBufferL.data();
    double* dest_r = ws.mixBufferR.data();
    int target_arrival_lat = master_arrival_latency;
    Track::EdgePdcDelay* edge_pdc = nullptr;
    if (out_idx >= 0) {
      auto git = state.tracks.find(out_idx);
      if (git != state.tracks.end() &&
          (git->second->track_type == Track::TrackType::GROUP ||
           git->second->track_type == Track::TrackType::AUX)) {
        dest_l = git->second->rt_bus_in_l.data();
        dest_r = git->second->rt_bus_in_r.data();
        target_arrival_lat = git->second->rt_arrival_latency_samples;
        edge_pdc = &git->second->rt_pdc_delays[track_idx];
      }
    }
    if (!edge_pdc) {
      edge_pdc = &track->rt_pdc_delays[-1];
    }
    const int out_delta = std::max(0, target_arrival_lat - track_out_lat);
    edge_pdc->configure(out_delta, bs);
    const double* final_l = bufferL;
    const double* final_r = bufferR;
    if (out_delta > 0) {
      edge_pdc->process(bufferL, bufferR, pdcBufL, pdcBufR, bs);
      final_l = pdcBufL;
      final_r = pdcBufR;
    }
    d_accumulate_mix(final_l, final_r, dest_l, dest_r, bs);
    if (opts.stem_taps != nullptr) {
      auto tap_it = opts.stem_taps->find(track_idx);
      if (tap_it != opts.stem_taps->end()) {
        const float gmv = state.master_volume.load(std::memory_order_relaxed);
        auto& out_buf = tap_it->second;
        for (int i = 0; i < bs; ++i) {
          out_buf.push_back(static_cast<float>(final_l[i] * gmv));
          out_buf.push_back(static_cast<float>(final_r[i] * gmv));
        }
      }
    }

    if (opts.update_meters) {
      std::lock_guard<std::mutex> llock(state.levels_mutex);
      state.track_levels[track_idx] = {peakL, peakR};
    }
  };

  // ---- Pass 0: Collect & process MIDI for all tracks (before instruments &
  // MIDI-to-FX) ----
  const bool pat_mode_active_p0 =
      (state.playback_mode.load(std::memory_order_relaxed) ==
       SequencerPlaybackMode::PAT) &&
      !state.sequencer_patterns.empty();
  for (auto& pair : state.tracks) {
    Track* track = pair.second.get();
    const int track_idx = pair.first;
    track->rt_block_midi_events.clear();
    if (track->track_type != Track::TrackType::NORMAL ||
        track->freeze_state.is_frozen) {
      continue;
    }
    const bool allow_timeline_clips = !pat_mode_active_p0;
    ws.clipMidiEvents.clear();
    if (track->playing_slot >= 0 && track->clips.count(track->playing_slot) &&
        track->clips[track->playing_slot]) {
      auto& clip = track->clips[track->playing_slot];
      if (clip->type == Clip::Type::MIDI) {
        double current_beats = track->current_time_sec * bps;
        double block_end_beats =
            (track->current_time_sec + time_per_block) * bps;
        double loop_beats =
            clip->duration_beats > 0 ? clip->duration_beats : 4.0;
        if (clip->is_loop && loop_beats > 0) {
          current_beats = std::fmod(current_beats, loop_beats);
          block_end_beats = current_beats + time_per_block * bps;
        }
        for (const auto& me : clip->midi_events) {
          if (me.beats >= current_beats && me.beats < block_end_beats) {
            MidiNoteEvent e;
            double event_sec = me.beats / bps - track->current_time_sec;
            if (clip->is_loop && loop_beats > 0) {
              event_sec = (me.beats - current_beats) / bps;
            }
            int off = std::max(0, static_cast<int>(event_sec * sample_rate));
            if (off >= bs) off = bs - 1;
            fillMidiNoteEventFromClipEvent(me, off, e);
            ws.clipMidiEvents.push_back(e);
          }
        }
      }
    }

    ws.timelineMidiEvents.clear();
    if (cur_playing) {
      if (allow_timeline_clips) {
        for (const auto& tc : track->timeline_clips) {
          if (tc->muted || tc->pattern_index >= 0 || !tc->clip ||
              tc->clip->type != Clip::Type::MIDI)
            continue;
          double clip_duration = (tc->duration_beats > 0)
                                     ? tc->duration_beats * 60.0 / cur_bpm
                                     : tc->duration_sec;
          if (cur_playhead + time_per_block > tc->start_time_sec &&
              cur_playhead < tc->start_time_sec + clip_duration) {
            double clip_local_time = cur_playhead - tc->start_time_sec;
            double content_dur_beats = tc->clip->duration_beats;
            double loop_length_beats =
                (tc->loop_interval_beats > 0)
                    ? tc->loop_interval_beats
                    : (content_dur_beats - tc->trim_start_beats);
            double window_start_beats =
                clip_local_time * bps + tc->trim_start_beats;
            double window_end_beats =
                (clip_local_time + time_per_block) * bps + tc->trim_start_beats;
            if (tc->clip->is_loop && loop_length_beats > 0) {
              window_start_beats =
                  tc->trim_start_beats +
                  std::fmod(window_start_beats - tc->trim_start_beats,
                            loop_length_beats);
              window_end_beats = window_start_beats + time_per_block * bps;
            }
            for (const auto& me : tc->clip->midi_events) {
              double me_beats = me.beats;
              if (me_beats < tc->trim_start_beats ||
                  me_beats >= content_dur_beats)
                continue;
              double loop_end_beats = tc->trim_start_beats + loop_length_beats;
              if (tc->clip->is_loop && loop_length_beats > 0 &&
                  window_end_beats > loop_end_beats) {
                bool in_range =
                    (me_beats >= window_start_beats &&
                     me_beats < window_end_beats) ||
                    (me_beats >= tc->trim_start_beats &&
                     me_beats <
                         tc->trim_start_beats +
                             std::fmod(window_end_beats - tc->trim_start_beats,
                                       loop_length_beats));
                if (!in_range) continue;
              } else {
                if (me_beats < window_start_beats ||
                    me_beats >= window_end_beats)
                  continue;
              }
              MidiNoteEvent e;
              double event_local_sec = me.beats / bps - clip_local_time;
              if (tc->clip->is_loop && loop_length_beats > 0) {
                double rel_beat = me.beats - tc->trim_start_beats;
                double loop_length_sec = loop_length_beats / bps;
                double local_in_content =
                    std::fmod(clip_local_time, loop_length_sec);
                event_local_sec = rel_beat / bps - local_in_content;
                if (event_local_sec < 0) event_local_sec += loop_length_sec;
              }
              int off =
                  std::max(0, static_cast<int>(event_local_sec * sample_rate));
              if (off >= bs) off = bs - 1;
              fillMidiNoteEventFromClipEvent(me, off, e);
              ws.timelineMidiEvents.push_back(e);
            }
          }
        }
      }

      if (track_idx >= 100 && !state.sequencer_patterns.empty()) {
        const int ch_idx = track_idx - 100;
        const auto mode = state.playback_mode.load(std::memory_order_relaxed);
        const float swing = state.swing_amount.load(std::memory_order_relaxed);
        const int sel_pat =
            state.selected_pattern_index.load(std::memory_order_relaxed);
        if (mode == SequencerPlaybackMode::PAT) {
          for (const auto& pat : state.sequencer_patterns) {
            if (pat.pattern_index != sel_pat) continue;
            const double pat_loop_beats =
                (pat.length_steps > 0 ? pat.length_steps : 16) * 0.25;
            CollectPatternBlockMidiEvents(
                pat, ch_idx, swing, pat_loop_beats, cur_playhead * bps,
                time_per_block * bps, cur_bpm, sample_rate, bs, true,
                ws.timelineMidiEvents);
          }
        } else {
          CollectSongPatternClipBlockEvents(state, ch_idx, cur_playhead,
                                            time_per_block, sample_rate, bs,
                                            ws.timelineMidiEvents);
        }
      }
      std::stable_sort(ws.timelineMidiEvents.begin(),
                       ws.timelineMidiEvents.end(),
                       [](const MidiNoteEvent& a, const MidiNoteEvent& b) {
                         if (a.sampleOffset != b.sampleOffset) {
                           return a.sampleOffset < b.sampleOffset;
                         }
                         return !a.isNoteOn && b.isNoteOn;
                       });
    }

    auto& block_events = track->rt_block_midi_events;
    block_events.insert(block_events.end(), ws.clipMidiEvents.begin(),
                        ws.clipMidiEvents.end());
    block_events.insert(block_events.end(), ws.timelineMidiEvents.begin(),
                        ws.timelineMidiEvents.end());
    if (opts.capture_live_inputs) {
      if (track->midi_input_device) {
        auto hwEvents = track->midi_input_device->read();
        block_events.insert(block_events.end(), hwEvents.begin(),
                            hwEvents.end());
      }
      {
        std::lock_guard<std::mutex> mlock(track->virtual_midi_mutex);
        block_events.insert(block_events.end(),
                            track->virtual_midi_queue.begin(),
                            track->virtual_midi_queue.end());
        track->virtual_midi_queue.clear();
      }
      if (track->panic_requested_.exchange(false)) {
        for (int note = 0; note < 128; ++note) {
          MidiNoteEvent e;
          e.sampleOffset = 0;
          e.channel = 0;
          e.pitch = note;
          e.isNoteOn = false;
          e.velocity = 0.0f;
          block_events.push_back(e);
        }
      }
      if (cur_recording && track->record_armed &&
          track->record_mode == Track::RecordMode::RECORD_MIDI) {
        for (const auto& ev : block_events) {
          Track::TimestampedMidiEvent tev;
          tev.time_sec = cur_playhead + ev.sampleOffset / sample_rate;
          tev.event = ev;
          track->midi_record_buffer.push_back(tev);
        }
      }
    }
    const bool is_drum_inst =
        !track->plugins.empty() && track->plugins[0] &&
        dynamic_cast<BuiltinDrumMachine*>(track->plugins[0].get()) != nullptr;
    if (master_pitch_shift != 0 && !is_drum_inst) {
      for (auto& ev : block_events) {
        ev.pitch = std::clamp(ev.pitch + master_pitch_shift, 0, 127);
      }
    }
    // Run native pre-generator MIDI effects chain (feeds both slot-0
    // instruments and MIDI-to-FX insert effects).
    if (!track->midi_effects.empty()) {
      for (auto& slot : track->midi_effects) {
        if (!slot.effect || slot.bypassed) continue;
        ws.allEvents.clear();
        slot.effect->processMidi(block_events, ws.allEvents, context, bs);
        block_events.swap(ws.allEvents);
      }
    }
  }

  // ---- Pass 1: Render normal tracks ----
  for (auto& pair : state.tracks) {
    if (pair.second->track_type == Track::TrackType::NORMAL) {
      renderTrack(pair.second.get(), pair.first, /*render_content=*/true);
    }
  }

  // ---- Pass 2: Render group and aux tracks in topological DAG order ----
  int bus_count = 0;
  for (const auto& pair : state.tracks) {
    if (pair.second->track_type == Track::TrackType::GROUP ||
        pair.second->track_type == Track::TrackType::AUX) {
      if (bus_count < RenderProjectWorkspace::kMaxBusTracks) {
        ws.bus_indices[bus_count] = pair.first;
        ws.bus_indeg[bus_count] = 0;
        ws.bus_out[bus_count] = -1;
        ws.bus_visited[bus_count] = false;
        ++bus_count;
      }
    }
  }
  auto findBusSlot = [&](int tid) -> int {
    for (int i = 0; i < bus_count; ++i) {
      if (ws.bus_indices[i] == tid) return i;
    }
    return -1;
  };
  for (int u = 0; u < bus_count; ++u) {
    const Track* tr = state.tracks[ws.bus_indices[u]].get();
    int out_idx = tr->output_track_index >= 0 ? tr->output_track_index
                                              : tr->group_parent_index;
    int v = (out_idx >= 0) ? findBusSlot(out_idx) : -1;
    if (v == u) v = -1;
    ws.bus_out[u] = v;
    if (v >= 0) ws.bus_indeg[v]++;
    for (const auto& send : tr->aux_sends) {
      auto aux_it = state.tracks.find(send.aux_track_index);
      if (aux_it == state.tracks.end() ||
          aux_it->second->track_type != Track::TrackType::AUX)
        continue;
      int av = findBusSlot(send.aux_track_index);
      if (av >= 0 && av != u) ws.bus_indeg[av]++;
    }
    for (const auto& [pidx, sc] : tr->plugin_sidechain) {
      if (sc.source_track_index < 0) continue;
      int su = findBusSlot(sc.source_track_index);
      if (su >= 0 && su != u) ws.bus_indeg[u]++;
    }
  }
  int q_head = 0;
  int q_tail = 0;
  for (int u = 0; u < bus_count; ++u) {
    if (ws.bus_indeg[u] == 0) {
      ws.bus_queue[q_tail++] = u;
    }
  }
  while (q_head < q_tail) {
    int u = ws.bus_queue[q_head++];
    if (ws.bus_visited[u]) continue;
    ws.bus_visited[u] = true;
    int tid = ws.bus_indices[u];
    Track* tr = state.tracks[tid].get();
    renderTrack(tr, tid, /*render_content=*/false);
    int v = ws.bus_out[u];
    if (v >= 0 && !ws.bus_visited[v]) {
      if (--ws.bus_indeg[v] == 0) {
        ws.bus_queue[q_tail++] = v;
      }
    }
    for (const auto& send : tr->aux_sends) {
      auto aux_it = state.tracks.find(send.aux_track_index);
      if (aux_it == state.tracks.end() ||
          aux_it->second->track_type != Track::TrackType::AUX)
        continue;
      int av = findBusSlot(send.aux_track_index);
      if (av >= 0 && av != u && !ws.bus_visited[av]) {
        if (--ws.bus_indeg[av] == 0) {
          ws.bus_queue[q_tail++] = av;
        }
      }
    }
    for (int dv = 0; dv < bus_count; ++dv) {
      if (dv == u || ws.bus_visited[dv]) continue;
      const Track* dtr = state.tracks[ws.bus_indices[dv]].get();
      for (const auto& [pidx, sc] : dtr->plugin_sidechain) {
        if (sc.source_track_index == tid) {
          if (--ws.bus_indeg[dv] == 0) {
            ws.bus_queue[q_tail++] = dv;
          }
        }
      }
    }
  }
  // Cycle fallback: ensure any malformed cyclic bus still renders
  for (int u = 0; u < bus_count; ++u) {
    if (!ws.bus_visited[u]) {
      ws.bus_visited[u] = true;
      int tid = ws.bus_indices[u];
      renderTrack(state.tracks[tid].get(), tid, /*render_content=*/false);
    }
  }

  // ---- Metronome click synthesis ----
  if (opts.render_metronome && cur_playing &&
      state.metronome_enabled.load(std::memory_order_relaxed) &&
      cur_bpm > 0.0 && sample_rate > 0.0f) {
    const double click_dur_beats = 0.03 * bps;
    for (int i = 0; i < bs; ++i) {
      const double beat_pos =
          (cur_playhead + static_cast<double>(i) / sample_rate) * bps;
      if (beat_pos < 0.0) continue;
      const double beat_idx_f = std::floor(beat_pos);
      const double frac = beat_pos - beat_idx_f;
      if (frac < click_dur_beats) {
        const int beat_idx = static_cast<int>(beat_idx_f);
        const bool accent = (beat_idx % 4 == 0);
        const double freq = accent ? 1480.0 : 980.0;
        const double t_sec = frac / bps;
        const double env = std::exp(-t_sec * 140.0);
        const double click = std::sin(2.0 * hibiki::pi * freq * t_sec) * env *
                             (accent ? 0.35 : 0.22);
        ws.mixBufferL[i] += click;
        ws.mixBufferR[i] += click;
      }
    }
  }

  // ---- Pass 3: Dedicated Master Bus track (if present) ----
  for (auto& pair : state.tracks) {
    Track* master_track = pair.second.get();
    if (master_track->track_type != Track::TrackType::MASTER) continue;
    std::copy_n(ws.mixBufferL.data(), bs, bufferL);
    std::copy_n(ws.mixBufferR.data(), bs, bufferR);
    for (size_t i = 0; i < master_track->plugins.size(); ++i) {
      if (i == 0 && master_track->plugins[i]->isInstrument()) continue;
      if (master_track->plugin_bypass.count(static_cast<int>(i))) continue;
      const float mix = master_track->GetPluginMix(static_cast<int>(i));
      if (mix <= 0.0001f) continue;
      if (mix < 0.9999f) {
        std::copy(bufferL, bufferL + bs, dryBufL);
        std::copy(bufferR, bufferR + bs, dryBufR);
      }
      d_double_to_float_stereo(bufferL, bufferR, plugBufL, plugBufR, bs);
      master_track->plugins[i]->process(outChannels, outChannels, bs, context,
                                        {});
      d_float_to_double_stereo(plugBufL, plugBufR, bufferL, bufferR, bs);
      if (mix < 0.9999f) {
        d_blend_dry_wet(dryBufL, dryBufR, bufferL, bufferR, bs, mix);
      }
    }
    d_apply_track_eq_and_stereo_sep(
        bufferL, bufferR, bs, sample_rate, master_track->eq_low,
        master_track->eq_mid, master_track->eq_high, master_track->stereo_sep,
        master_track->eq_filter_state);
    float pkL = 0.0f, pkR = 0.0f;
    d_apply_track_gain_and_pan(bufferL, bufferR, bs, master_track->volume,
                               master_track->pan, !master_track->muted, &pkL,
                               &pkR);
    for (int i = 0; i < bs; ++i) {
      ws.mixBufferL[i] = bufferL[i];
      ws.mixBufferR[i] = bufferR[i];
    }
  }

  const float global_master_vol =
      state.master_volume.load(std::memory_order_relaxed);
  for (int i = 0; i < bs; ++i) {
    ws.mixBufferL[i] *= global_master_vol;
    ws.mixBufferR[i] *= global_master_vol;
  }

  // Update Master ITU-R BS.1770-4 K-weighted LUFS & True Peak meter.
  if (state.master_lufs) {
    const double sr = opts.sample_rate > 100.0f
                          ? static_cast<double>(opts.sample_rate)
                          : 48000.0;
    if (std::abs(state.master_lufs_sr - sr) > 1.0) {
      state.master_lufs->init(sr);
      state.master_lufs_sr = sr;
    }
    state.master_lufs->processDouble(ws.mixBufferL.data(), ws.mixBufferR.data(),
                                     bs);
    const auto snap = state.master_lufs->snapshot();
    state.master_lufs_m.store(snap.lufs_m, std::memory_order_relaxed);
    state.master_lufs_s.store(snap.lufs_s, std::memory_order_relaxed);
    state.master_lufs_i.store(snap.lufs_i, std::memory_order_relaxed);
    state.master_true_peak_db.store(snap.true_peak_db,
                                    std::memory_order_relaxed);
  }
}

void BounceProject(ProjectState& live_state, const std::string& path) {
  std::vector<uint8_t> snapshot;
  double duration = 0.0;
  double start_sec = 0.0;
  {
    std::lock_guard<std::mutex> lock(live_state.tracks_mutex);
    snapshot = CaptureProjectState(live_state);
    duration = GetProjectDuration(live_state);
  }

  // Use loop region for bounce if markers are set
  if (live_state.loop_end_sec > live_state.loop_start_sec) {
    start_sec = live_state.loop_start_sec;
    duration = live_state.loop_end_sec;
  }

  if (duration <= 0.0) {
    hibiki::sendBounceFinished(path, false);
    return;
  }

  ProjectState state;
  state.sample_rate = live_state.sample_rate.load();
  if (auto status = ApplyProjectState(state, snapshot); !status.ok()) {
    LOG(ERROR) << "Bounce ApplyProjectState failed: " << status.message();
    hibiki::sendBounceFinished(path, false);
    return;
  }
  state.is_timeline_playing = true;
  state.playhead_pos_sec = start_sec;

  const int block_size = 512;
  const float sample_rate = state.sample_rate.load();
  const int actual_channels = 2;
  std::vector<float> output_buffer;

  HostProcessContext context;
  context.sampleRate = sample_rate;
  context.tempo = state.bpm.load();
  context.timeSigNumerator = 4;
  context.timeSigDenominator = 4;

  auto ws = std::make_unique<RenderProjectWorkspace>();
  ws->reserve(block_size);

  RenderBlockOptions opts;
  opts.capture_live_inputs = false;
  opts.update_meters = false;
  opts.render_metronome = false;
  opts.cur_bpm = state.bpm.load();
  opts.sample_rate = sample_rate;
  opts.cur_playing = true;
  opts.cur_recording = false;

  const double time_per_block = block_size / static_cast<double>(sample_rate);
  while (state.playhead_pos_sec < duration) {
    opts.cur_playhead_sec = state.playhead_pos_sec.load();
    RenderProjectAudioBlock(state, context, *ws, block_size, opts);

    for (int i = 0; i < block_size; ++i) {
      output_buffer.push_back(static_cast<float>(ws->mixBufferL[i]));
      output_buffer.push_back(static_cast<float>(ws->mixBufferR[i]));
    }

    state.playhead_pos_sec.store(state.playhead_pos_sec.load() +
                                 time_per_block);
    context.continuousTimeSamples = state.playhead_pos_sec * sample_rate;
    context.projectTimeMusic = state.playhead_pos_sec * (context.tempo / 60.0);
  }

  const auto parent_dir = std::filesystem::path(path).parent_path();
  if (!parent_dir.empty()) {
    std::error_code ec;
    std::filesystem::create_directories(parent_dir, ec);
  }
  auto status = SaveWav(path, output_buffer, actual_channels, sample_rate);
  if (!status.ok()) {
    LOG(ERROR) << "Bounce save failed: " << status.message();
  }
  hibiki::sendBounceFinished(path, status.ok());
}

bool BounceTrackClip(
    const std::vector<uint8_t>& snapshot, float sample_rate, double bpm,
    int track_idx,
    const std::vector<std::unique_ptr<TimelineClip>>& timeline_clips,
    double start_sec, double end_sec, const std::string& path) {
  ProjectState state;
  state.sample_rate = sample_rate;
  auto s = ApplyProjectState(state, snapshot);
  if (!s.ok()) return false;
  state.bpm = bpm;

  Track* track = nullptr;
  if (state.tracks.find(track_idx) != state.tracks.end()) {
    track = state.tracks[track_idx].get();
  }

  state.is_timeline_playing = true;
  state.playhead_pos_sec = start_sec;

  const int block_size = 512;
  std::vector<float> output_buffer;

  HostProcessContext context;
  context.sampleRate = sample_rate;
  context.tempo = bpm;
  context.timeSigNumerator = 4;
  context.timeSigDenominator = 4;

  alignas(32) double dBufferL[512];
  alignas(32) double dBufferR[512];
  alignas(32) float bufferL[512];
  alignas(32) float bufferR[512];
  alignas(32) float dryBufL[512];
  alignas(32) float dryBufR[512];
  float* outChannels[] = {bufferL, bufferR};

  const double time_per_block = block_size / static_cast<double>(sample_rate);
  const double bps = bpm / 60.0;

  while (state.playhead_pos_sec < end_sec) {
    std::fill(dBufferL, dBufferL + block_size, 0.0);
    std::fill(dBufferR, dBufferR + block_size, 0.0);
    std::fill(bufferL, bufferL + block_size, 0.0f);
    std::fill(bufferR, bufferR + block_size, 0.0f);

    for (const auto& tc : timeline_clips) {
      if (!tc || !tc->clip || tc->muted) continue;
      double clip_duration = (tc->duration_beats > 0)
                                 ? tc->duration_beats * 60.0 / bpm
                                 : tc->duration_sec;
      if (state.playhead_pos_sec + time_per_block > tc->start_time_sec &&
          state.playhead_pos_sec < tc->start_time_sec + clip_duration) {
        double clip_local_time = state.playhead_pos_sec - tc->start_time_sec;

        if (tc->clip->type == Clip::Type::MIDI) {
          std::vector<MidiNoteEvent> blockEvents;
          double window_start_beats =
              clip_local_time * bps + tc->trim_start_beats;
          double window_end_beats =
              (clip_local_time + time_per_block) * bps + tc->trim_start_beats;
          for (const auto& me : tc->clip->midi_events) {
            if (me.beats >= window_start_beats && me.beats < window_end_beats) {
              MidiNoteEvent e;
              double event_local_sec =
                  (me.beats - tc->trim_start_beats) / bps - clip_local_time;
              e.sampleOffset =
                  std::max(0, static_cast<int>(event_local_sec * sample_rate));
              if (e.sampleOffset >= block_size) e.sampleOffset = block_size - 1;
              e.channel = me.channel;
              e.pitch = me.note;
              e.isNoteOn = hibiki::isNoteOn(me);
              e.velocity = e.isNoteOn ? me.velocity / 127.0f : 0.0f;
              blockEvents.push_back(e);
            }
          }
          if (track && !track->plugins.empty() &&
              track->plugins[0]->isInstrument() &&
              !track->plugin_bypass.count(0)) {
            track->plugins[0]->process(nullptr, outChannels, block_size,
                                       context, blockEvents);
            for (int i = 0; i < block_size; ++i) {
              dBufferL[i] += bufferL[i];
              dBufferR[i] += bufferR[i];
            }
          }
        } else {
          int content_samples = static_cast<int>(tc->clip->audio_data.size());
          if (tc->clip->num_channels == 2) content_samples /= 2;
          int trim_samples =
              (bps > 0)
                  ? static_cast<int>(tc->trim_start_beats / bps * sample_rate)
                  : 0;
          int start_sample =
              trim_samples + static_cast<int>(clip_local_time * sample_rate);
          int loop_len = (tc->loop_interval_beats > 0 && bps > 0)
                             ? static_cast<int>(tc->loop_interval_beats / bps *
                                                sample_rate)
                             : (content_samples - trim_samples);
          d_render_audio_clip_block(
              tc->clip->audio_data.data(),
              static_cast<int>(tc->clip->audio_data.size()),
              tc->clip->num_channels, tc->clip->is_loop, trim_samples,
              start_sample, loop_len, clip_local_time, clip_duration,
              tc->fade_in_sec, tc->fade_out_sec, sample_rate, dBufferL,
              dBufferR, block_size);
        }
      }
    }

    d_double_to_float_stereo(dBufferL, dBufferR, bufferL, bufferR, block_size);

    if (track) {
      double current_beats = state.playhead_pos_sec * bps;
      for (const auto& lane : track->automation_lanes) {
        if (!lane.clips.empty() && lane.plugin_idx >= 0 &&
            lane.plugin_idx < static_cast<int>(track->plugins.size())) {
          float val = GetAutomationValue(lane, current_beats, bpm);
          track->plugins[lane.plugin_idx]->setParameterValue(lane.param_id,
                                                             val);
        }
      }

      for (size_t i = 0; i < track->plugins.size(); ++i) {
        if (i == 0 && track->plugins[i]->isInstrument()) continue;
        if (track->plugin_bypass.count(static_cast<int>(i))) continue;
        const float mix = track->GetPluginMix(static_cast<int>(i));
        if (mix <= 0.0001f) continue;
        if (mix < 0.9999f) {
          std::copy(bufferL, bufferL + block_size, dryBufL);
          std::copy(bufferR, bufferR + block_size, dryBufR);
        }
        track->plugins[i]->process(outChannels, outChannels, block_size,
                                   context, {});
        if (mix < 0.9999f) {
          d_blend_dry_wet_f32(dryBufL, dryBufR, bufferL, bufferR, block_size,
                              mix);
        }
      }

      d_apply_track_eq_and_stereo_sep_f32(
          bufferL, bufferR, block_size, sample_rate, track->eq_low,
          track->eq_mid, track->eq_high, track->stereo_sep,
          track->eq_filter_state);
    }

    for (int i = 0; i < block_size; ++i) {
      output_buffer.push_back(bufferL[i]);
      output_buffer.push_back(bufferR[i]);
    }

    state.playhead_pos_sec.store(state.playhead_pos_sec.load() +
                                 time_per_block);
    context.continuousTimeSamples = state.playhead_pos_sec * sample_rate;
    context.projectTimeMusic = state.playhead_pos_sec * (bpm / 60.0);
  }

  auto status = SaveWav(path, output_buffer, 2, static_cast<int>(sample_rate));
  return status.ok();
}

void sendAutomationLanesData(
    int track_idx, const std::vector<AutomationLane>& lanes,
    const std::vector<std::unique_ptr<IPlugin>>& plugins) {
  hibiki::pb::notifications::Notification notification;
  auto* ald = notification.mutable_automation_lanes_data();
  ald->set_track_index(track_idx);
  for (int i = 0; i < (int)lanes.size(); ++i) {
    const auto& lane = lanes[i];
    auto* li = ald->add_lanes();
    li->set_track_index(track_idx);
    li->set_lane_index(i);
    li->set_plugin_index(lane.plugin_idx);
    li->set_param_id(lane.param_id);
    // Get parameter name from plugin
    std::string param_name = "param " + std::to_string(lane.param_id);
    if (lane.plugin_idx >= 0 && lane.plugin_idx < (int)plugins.size()) {
      VstParamInfo info;
      for (int pi = 0; pi < plugins[lane.plugin_idx]->getParameterCount();
           ++pi) {
        if (plugins[lane.plugin_idx]->getParameterInfo(pi, info) &&
            info.id == lane.param_id) {
          param_name = info.name;
          break;
        }
      }
    }
    li->set_param_name(param_name);
    for (const auto& tc : lane.clips) {
      if (!tc || !tc->clip) continue;
      auto* tcs = li->add_clips();
      auto* clip = tcs->mutable_clip();
      clip->set_type(hibiki::pb::core::CLIP_TYPE_AUTOMATION);
      clip->set_name(tc->clip->name);
      tcs->set_start_time_sec(tc->start_time_sec);
      clip->set_duration_beats(tc->duration_beats);
      for (const auto& pt : tc->clip->automation_points) {
        *clip->add_automation_points() = pt;
      }
    }
  }
  std::string data;
  notification.SerializeToString(&data);
  sendNotification(reinterpret_cast<const uint8_t*>(data.data()), data.size());
}

}  // namespace hibiki
