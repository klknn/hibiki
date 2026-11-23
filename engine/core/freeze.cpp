#include "engine/core/freeze.hpp"

#include <algorithm>
#include <cmath>
#include <filesystem>
#include <memory>
#include <string>
#include <utility>
#include <vector>

#include "absl/log/log.h"
#include "absl/status/status.h"
#include "absl/strings/str_cat.h"
#include "engine/core/audio_file.hpp"

namespace hibiki {
namespace {

double computeTrackContentDurationSec(const ProjectState& state,
                                      const Track& track, int track_idx,
                                      double bpm) {
  double max_end = 0.0;
  for (const auto& tc : track.timeline_clips) {
    if (!tc || tc->muted) continue;
    double dur = (tc->duration_beats > 0.0) ? (tc->duration_beats * 60.0 / bpm)
                                            : tc->duration_sec;
    double end_t = tc->start_time_sec + std::max(0.0, dur);
    if (end_t > max_end) max_end = end_t;
  }
  if (max_end <= 0.0 && track_idx >= 100 && !state.sequencer_patterns.empty()) {
    // Channel Rack generator driven by pattern clips or PAT mode
    max_end = GetProjectDuration(state);
  }
  if (max_end <= 0.0) {
    max_end = GetProjectDuration(state);
  }
  return max_end;
}

std::string resolveFreezeCacheDir(const ProjectState& state,
                                  const FreezeOptions& opts) {
  if (!opts.cache_dir.empty()) {
    return opts.cache_dir;
  }
  if (!state.project_dir.empty()) {
    return (std::filesystem::path(state.project_dir) / ".hibiki_cache")
        .string();
  }
  return "/tmp/hibiki/.hibiki_cache";
}

}  // namespace

absl::Status FreezeTrack(ProjectState& state, int track_idx,
                         const FreezeOptions& opts) {
  auto it = state.tracks.find(track_idx);
  if (it == state.tracks.end() || !it->second) {
    return absl::NotFoundError(absl::StrCat("Track not found: ", track_idx));
  }
  Track* track = it->second.get();

  // If already frozen, restore pre-freeze bypass state before re-freezing so we
  // capture the true live chain.
  if (track->freeze_state.is_frozen) {
    track->plugin_bypass = track->freeze_state.pre_freeze_plugin_bypass;
    track->freeze_state.is_frozen = false;
    track->freeze_state.frozen_audio_data.clear();
  }

  double sr = state.sample_rate.load();
  if (std::isnan(sr) || sr <= 0.0) sr = 44100.0;
  double bpm = state.bpm.load();
  if (std::isnan(bpm) || bpm <= 0.0) bpm = 120.0;

  const double content_end_sec =
      computeTrackContentDurationSec(state, *track, track_idx, bpm);
  const double effective_content_sec =
      content_end_sec > 0.0 ? content_end_sec : 1.0;

  // Compute target track's own insert latency for PDC alignment.
  int self_lat = 0;
  for (size_t pi = 0; pi < track->plugins.size(); ++pi) {
    if (!track->plugins[pi]) continue;
    if (track->plugin_bypass.count(static_cast<int>(pi))) continue;
    if (pi > 0 && track->GetPluginMix(static_cast<int>(pi)) <= 0.0001f)
      continue;
    self_lat += std::max(0, track->plugins[pi]->getLatencySamples());
  }

  // Build an isolated offline ProjectState snapshot so live playback state is
  // untouched.
  std::vector<uint8_t> snapshot = CaptureProjectState(state);
  ProjectState offline;
  offline.sample_rate = sr;
  auto apply_status = ApplyProjectState(offline, snapshot);
  if (!apply_status.ok()) {
    return apply_status;
  }
  offline.bpm = bpm;
  offline.master_volume = 1.0f;
  offline.is_timeline_playing = true;
  offline.playhead_pos_sec = 0.0;

  auto off_it = offline.tracks.find(track_idx);
  if (off_it == offline.tracks.end() || !off_it->second) {
    return absl::InternalError(
        absl::StrCat("Offline snapshot missing track ", track_idx));
  }
  Track* off_track = off_it->second.get();

  // If the live track contains custom in-memory IPlugin instances that
  // CreateAndLoadPlugin could not re-instantiate (e.g. unit-test mocks),
  // temporarily borrow the live plugins into `offline` and return them cleanly.
  const bool borrowed_live_plugins =
      (off_track->plugins.size() != track->plugins.size());
  std::vector<std::unique_ptr<IPlugin>> saved_offline_plugins;
  std::vector<std::vector<uint8_t>> saved_live_plugin_states;
  if (borrowed_live_plugins) {
    saved_live_plugin_states.resize(track->plugins.size());
    for (size_t pi = 0; pi < track->plugins.size(); ++pi) {
      if (track->plugins[pi]) {
        track->plugins[pi]->getState(saved_live_plugin_states[pi]);
      }
    }
    saved_offline_plugins = std::move(off_track->plugins);
    off_track->plugins = std::move(track->plugins);
    off_track->plugin_ids = track->plugin_ids;
  }

  // Isolate the target track post-insert / pre-fader:
  // - Solo only the target track (sidechain source tracks still run Step 4b).
  // - Neutralize target track's EQ, StereoSep, Volume, Pan, Phase, Routing,
  //   and Aux Sends.
  // - Remove any MASTER track so master FX/fader are NOT baked into the stem.
  for (auto mit = offline.tracks.begin(); mit != offline.tracks.end();) {
    if (mit->second && mit->second->track_type == Track::TrackType::MASTER) {
      mit = offline.tracks.erase(mit);
    } else {
      if (mit->second) {
        mit->second->soloed = (mit->first == track_idx);
        mit->second->muted = false;
      }
      ++mit;
    }
  }
  off_track->volume = 1.0f;
  off_track->pan = 0.0f;
  off_track->muted = false;
  off_track->soloed = true;
  off_track->invert_phase = false;
  off_track->eq_low = 0.5f;
  off_track->eq_mid = 0.5f;
  off_track->eq_high = 0.5f;
  off_track->stereo_sep = 0.0f;
  off_track->output_track_index = -1;
  off_track->group_parent_index = -1;
  off_track->aux_sends.clear();
  off_track->freeze_state.is_frozen = false;
  off_track->freeze_state.frozen_audio_data.clear();
  std::fill(std::begin(off_track->eq_filter_state),
            std::end(off_track->eq_filter_state), 0.0);

  const int block_size = std::clamp(opts.block_size, 64, 4096);
  const double time_per_block = block_size / sr;
  const double pdc_sec = static_cast<double>(self_lat) / sr;
  const double min_tail = std::max(0.0f, opts.tail_sec);
  const double max_tail = opts.auto_tail_detect
                              ? std::max<double>(min_tail, opts.max_tail_sec)
                              : min_tail;
  const double min_end_sec = effective_content_sec + min_tail + pdc_sec;
  const double max_end_sec = effective_content_sec + max_tail + pdc_sec;
  const double rms_thresh = std::pow(10.0, opts.tail_threshold_db / 20.0);

  HostProcessContext ctx{};
  ctx.sampleRate = sr;
  ctx.tempo = bpm;
  ctx.timeSigNumerator = 4;
  ctx.timeSigDenominator = 4;

  RenderProjectWorkspace ws;
  ws.reserve(block_size);

  RenderBlockOptions ropts;
  ropts.capture_live_inputs = false;
  ropts.update_meters = false;
  ropts.render_metronome = false;
  ropts.cur_bpm = bpm;
  ropts.sample_rate = static_cast<float>(sr);
  ropts.cur_playing = true;
  ropts.cur_recording = false;

  std::vector<float> raw_interleaved;
  raw_interleaved.reserve(static_cast<size_t>(std::ceil(min_end_sec * sr)) * 2 +
                          block_size * 2);

  int silent_blocks = 0;
  int block_idx = 0;
  double cur_sec = 0.0;
  while (cur_sec < max_end_sec) {
    ropts.cur_playhead_sec = cur_sec;
    ctx.continuousTimeSamples = static_cast<int64_t>(block_idx) * block_size;
    ctx.projectTimeMusic = cur_sec * (bpm / 60.0);

    RenderProjectAudioBlock(offline, ctx, ws, block_size, ropts);

    double sum_sq = 0.0;
    for (int i = 0; i < block_size; ++i) {
      // Read from rt_sc_l / rt_sc_r: exact post-insert / pre-fader tap
      // (before constant-power pan and track fader).
      float l = off_track->rt_sc_l[i];
      float r = off_track->rt_sc_r[i];
      raw_interleaved.push_back(l);
      raw_interleaved.push_back(r);
      sum_sq += static_cast<double>(l) * l + static_cast<double>(r) * r;
    }

    ++block_idx;
    cur_sec = block_idx * time_per_block;

    if (cur_sec >= min_end_sec) {
      if (!opts.auto_tail_detect) break;
      double block_rms = std::sqrt(sum_sq / (2.0 * block_size));
      if (block_rms < rms_thresh) {
        if (++silent_blocks >= 4) break;
      } else {
        silent_blocks = 0;
      }
    }
  }

  // Return borrowed plugins to live track and restore their state.
  if (borrowed_live_plugins) {
    track->plugins = std::move(off_track->plugins);
    off_track->plugins = std::move(saved_offline_plugins);
    for (size_t pi = 0; pi < track->plugins.size(); ++pi) {
      if (track->plugins[pi] && pi < saved_live_plugin_states.size()) {
        track->plugins[pi]->setState(saved_live_plugin_states[pi]);
      }
    }
  }

  // Compensate for the track's own insert latency by trimming leading
  // `self_lat` frames so the frozen stem is 0-latency phase-aligned.
  std::vector<float> aligned_interleaved;
  const size_t skip_samples = static_cast<size_t>(std::max(0, self_lat)) * 2;
  if (skip_samples < raw_interleaved.size()) {
    aligned_interleaved.assign(raw_interleaved.begin() + skip_samples,
                               raw_interleaved.end());
  }

  // Write 32-bit IEEE float WAV stem into cache directory.
  const std::string cache_dir = resolveFreezeCacheDir(state, opts);
  std::error_code dir_ec;
  std::filesystem::create_directories(cache_dir, dir_ec);
  if (dir_ec) {
    return absl::InternalError(absl::StrCat("Failed to create freeze cache ",
                                            cache_dir, ": ", dir_ec.message()));
  }

  const uint64_t next_rev = track->freeze_state.frozen_revision + 1;
  const uint64_t id_tag =
      track->track_id != 0 ? track->track_id : static_cast<uint64_t>(track_idx);
  const std::string wav_filename =
      absl::StrCat("freeze_track_", id_tag, "_rev", next_rev, ".wav");
  const std::string wav_path =
      (std::filesystem::path(cache_dir) / wav_filename).string();

  auto save_status = SaveWavFloat32(wav_path, aligned_interleaved, 2,
                                    static_cast<int>(std::llround(sr)));
  if (!save_status.ok()) {
    return save_status;
  }

  // Save pre-freeze plugin bypass flags and suspend/bypass all plugins on this
  // track so CPU usage drops to 0 while frozen.
  track->freeze_state.pre_freeze_plugin_bypass = track->plugin_bypass;
  for (size_t pi = 0; pi < track->plugins.size(); ++pi) {
    track->plugin_bypass[static_cast<int>(pi)] = true;
  }

  const double stem_dur_sec =
      static_cast<double>(aligned_interleaved.size() / 2) / sr;
  track->freeze_state.is_frozen = true;
  track->freeze_state.frozen_wav_path = wav_path;
  track->freeze_state.frozen_revision = next_rev;
  track->freeze_state.tail_sec =
      static_cast<float>(std::max(0.0, stem_dur_sec - effective_content_sec));
  track->freeze_state.sample_rate = static_cast<int>(std::llround(sr));
  track->freeze_state.duration_sec = stem_dur_sec;
  track->freeze_state.frozen_audio_data = std::move(aligned_interleaved);
  track->freeze_state.frozen_num_channels = 2;

  state.bumpRevision();
  RebuildAndPublishAudioGraph(state);
  return absl::OkStatus();
}

absl::Status UnfreezeTrack(ProjectState& state, int track_idx) {
  auto it = state.tracks.find(track_idx);
  if (it == state.tracks.end() || !it->second) {
    return absl::NotFoundError(absl::StrCat("Track not found: ", track_idx));
  }
  Track* track = it->second.get();
  if (!track->freeze_state.is_frozen) {
    return absl::OkStatus();
  }

  track->plugin_bypass = track->freeze_state.pre_freeze_plugin_bypass;
  track->freeze_state.pre_freeze_plugin_bypass.clear();
  track->freeze_state.is_frozen = false;
  track->freeze_state.frozen_audio_data.clear();

  state.bumpRevision();
  RebuildAndPublishAudioGraph(state);
  return absl::OkStatus();
}

absl::StatusOr<StemExportResult> ExportStems(const ProjectState& live_state,
                                             const StemExportOptions& opts) {
  (void)live_state;
  (void)opts;
  return absl::UnimplementedError("ExportStems not implemented yet");
}

}  // namespace hibiki
