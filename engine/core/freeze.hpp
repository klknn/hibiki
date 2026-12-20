#pragma once

#include <cstdint>
#include <string>
#include <vector>

#include "absl/status/status.h"
#include "absl/status/statusor.h"
#include "engine/core/project.hpp"

namespace hibiki {

struct FreezeOptions {
  // Optional override for the freeze cache directory. If empty, defaults to
  // `<project_dir>/.hibiki_cache` (or `/tmp/hibiki/.hibiki_cache` if unsaved).
  std::string cache_dir;
  // Minimum tail seconds to append after the last clip end. If <= 0 and
  // `auto_tail_detect` is true, renders until RMS drops below
  // `tail_threshold_db` up to `max_tail_sec`.
  float tail_sec = 0.0f;
  bool auto_tail_detect = true;
  float tail_threshold_db = -80.0f;
  float max_tail_sec = 8.0f;
  int block_size = 512;
  // When true (FREEZE_PRE_FX), freezes only the generator/source audio (slot 0)
  // while keeping insert effects (slot >= 1) live and editable on the track.
  bool pre_fx = false;
};

struct StemExportOptions {
  std::string output_dir;
  bool float32 = true;  // true = 32-bit IEEE float WAV, false = 16-bit PCM WAV
  float tail_sec = 0.0f;
  double start_sec = 0.0;
  double duration_sec = 0.0;  // 0 = auto from GetProjectDuration
  int block_size = 512;
};

struct StemExportResult {
  std::string master_wav_path;
  std::vector<std::pair<int, std::string>> track_stems;  // (track_index, path)
  int total_frames = 0;
  int sample_rate = 44100;
};

// Freezes `track_idx` (post-insert / pre-fader) into a 32-bit float WAV stem in
// `<cache_dir>/freeze_track_<id>_rev<N>.wav`, marks `is_frozen = true`,
// suspends/bypasses generator & insert plugins, and publishes a new AudioGraph
// replacing the track's live chain with an AudioStreamNode.
// Caller must hold `state.tracks_mutex` (or own an isolated ProjectState).
absl::Status FreezeTrack(ProjectState& state, int track_idx,
                         const FreezeOptions& opts = {});

// Reversibly unfreezes `track_idx`, restoring pre-freeze plugin bypass states,
// clearing `is_frozen`, and publishing a live AudioGraph immediately.
// Caller must hold `state.tracks_mutex` (or own an isolated ProjectState).
absl::Status UnfreezeTrack(ProjectState& state, int track_idx);

// Exports Master + all active Mixer Inserts / tracks as phase-aligned WAV stems
// in a single offline pass.
absl::StatusOr<StemExportResult> ExportStems(const ProjectState& live_state,
                                             const StemExportOptions& opts);

}  // namespace hibiki
