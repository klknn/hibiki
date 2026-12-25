#pragma once

#include <array>
#include <cmath>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

#include "engine/audio/midi_input.hpp"
#include "engine/audio/sound.hpp"
#include "engine/core/clip.hpp"
#include "engine/core/modulator.hpp"
#include "engine/core/param_smoother.hpp"
#include "engine/core/time_stretch.hpp"
#include "engine/midi_fx/imidi_effect.hpp"
#include "engine/plugin/iplugin.hpp"
#include "engine/plugin/plugin_proxy.hpp"
#include "engine/vst3/vst3_host.hpp"
#include "pb/commands.pb.h"
#include "pb/core.pb.h"
#include "pb/notifications.pb.h"

namespace hibiki {

// struct DummyMutex {
//   void lock() {}
//   void unlock() {}
// };
using DummyMutex = std::mutex;

// A clip-bound automation lane embedded inside a TimelineClip or
// SequencerPattern (control point times are clip-local beats).
struct ClipAutomationLane {
  int target_track_index = -1;  // -1 = owning clip's track
  int plugin_idx = 0;
  uint64_t plugin_id = 0;
  uint32_t param_id = 0;
  std::string param_name;
  std::vector<pb::core::AutomationPoint> points;
};

struct TimelineClip {
  uint64_t clip_id = 0;  // Stable monotonically allocated clip ID
  std::unique_ptr<Clip> clip;
  double start_time_sec = 0.0;
  double duration_sec = 0.0;      // Duration in seconds (for audio clips)
  double duration_beats = 0.0;    // Duration in beats (for MIDI clips)
  double trim_start_beats = 0.0;  // Head-trim offset into clip content
  int alias_source = -1;  // Source clip index for aliases (-1 = not alias)
  double loop_interval_beats =
      0.0;                    // Loop repeat period in beats (0 = full content)
  double fade_in_sec = 0.0;   // Fade-in duration in seconds
  double fade_out_sec = 0.0;  // Fade-out duration in seconds
  int fade_curve =
      0;  // FadeCurveType: 0=EqualPower, 1=Linear, 2=SCurve, 3=LogExp
  float gain_db = 0.0f;     // Non-destructive clip gain [-24, +24] dB
  bool reversed = false;    // Non-destructive reverse playback
  bool muted = false;       // Clip is muted (bounced-in-place)
  int pattern_index = -1;   // Sequencer pattern index (-1 = not pattern clip)
  uint64_t pattern_id = 0;  // Stable pattern ID (0 = none/legacy)

  // Phase 4: Non-destructive audio time-stretching / Warp state
  WarpModeCode warp_mode = WarpModeCode::OFF;
  double original_bpm = 0.0;     // 0 = unwarped / match project BPM
  float pitch_semitones = 0.0f;  // Independent pitch shift [-24, +24]
  std::vector<WarpMarkerPod> warp_markers;
  std::unique_ptr<TimeStretcherHandle> time_stretcher;

  // Phase 5: Clip-bound automation lanes (move/copy/undo with this clip)
  std::vector<ClipAutomationLane> clip_automation_lanes;
};

// Special plugin_idx sentinel for Track-level automation lanes
// (Volume/Pan/Mute/EQ/Aux).
constexpr int kTrackAutomationPluginIdx = -1;

enum TrackAutoParam : uint32_t {
  TRACK_AUTO_VOLUME = 0,       // [0..1] -> track volume [0..2] (0.5 = 1.0)
  TRACK_AUTO_PAN = 1,          // [0..1] -> track pan [-1..+1] (0.5 = center)
  TRACK_AUTO_MUTE = 2,         // >= 0.5 -> muted
  TRACK_AUTO_EQ_LOW = 3,       // [0..1] -> 3-band EQ low
  TRACK_AUTO_EQ_MID = 4,       // [0..1] -> 3-band EQ mid
  TRACK_AUTO_EQ_HIGH = 5,      // [0..1] -> 3-band EQ high
  TRACK_AUTO_AUX_SEND_0 = 10,  // [0..1] -> aux_sends[param_id - 10].level
};

// Automation lane targeting a single plugin parameter (or track parameter when
// `plugin_idx == kTrackAutomationPluginIdx`).
struct AutomationLane {
  int plugin_idx = 0;
  uint64_t plugin_id = 0;  // Stable plugin ID (0 = legacy index lookup)
  uint32_t param_id = 0;
  std::vector<std::unique_ptr<TimelineClip>> clips;
};

// Tension-based interpolation between two automation points
// tension=0 → linear, >0 → ease-in (slow start), <0 → ease-out (fast start)
inline float InterpolateAutomation(float v0, float v1, float t, float tension) {
  if (t <= 0.0f) return v0;
  if (t >= 1.0f) return v1;
  // Apply tension curve: t' = t^(2^tension)
  // tension=0 → t^1 (linear), tension=1 → t^2 (ease-in), tension=-1 → t^0.5
  // (ease-out)
  float exponent = std::pow(2.0f, tension);
  float curved_t = std::pow(t, exponent);
  return v0 + (v1 - v0) * curved_t;
}

// Evaluates a sorted vector of clip-local AutomationPoints at `local_beats`.
inline float EvaluateAutomationPoints(
    const std::vector<pb::core::AutomationPoint>& points, double local_beats) {
  if (points.empty()) return 0.0f;
  if (points.size() == 1) return points[0].value();
  if (local_beats <= points.front().time_beats()) return points.front().value();
  if (local_beats >= points.back().time_beats()) return points.back().value();

  size_t lo = 0, hi = points.size() - 1;
  while (lo + 1 < hi) {
    size_t mid = (lo + hi) / 2;
    if (points[mid].time_beats() <= local_beats)
      lo = mid;
    else
      hi = mid;
  }
  const auto& p0 = points[lo];
  const auto& p1 = points[hi];
  if (p0.hold()) return p0.value();
  const double denom = p1.time_beats() - p0.time_beats();
  if (denom <= 1e-9) return p1.value();
  float segment_t = static_cast<float>((local_beats - p0.time_beats()) / denom);
  return InterpolateAutomation(p0.value(), p1.value(), segment_t, p0.tension());
}

// Get the automation value at a given time in beats
inline float GetAutomationValue(const AutomationLane& lane, double time_beats,
                                double bpm) {
  if (lane.clips.empty()) return 0.0f;

  const TimelineClip* prev_clip = nullptr;
  const TimelineClip* active_clip = nullptr;

  for (const auto& tc : lane.clips) {
    if (!tc || !tc->clip || tc->clip->type != Clip::AUTOMATION) continue;

    double clip_start_beats = tc->start_time_sec * (bpm / 60.0);
    double clip_end_beats = clip_start_beats + tc->duration_beats;

    if (time_beats >= clip_start_beats && time_beats < clip_end_beats) {
      active_clip = tc.get();
      break;
    } else if (time_beats >= clip_end_beats) {
      if (!prev_clip || tc->start_time_sec > prev_clip->start_time_sec) {
        prev_clip = tc.get();
      }
    }
  }

  if (active_clip) {
    const auto& points = active_clip->clip->automation_points;
    if (points.empty()) return 0.0f;
    double local_beats =
        time_beats - (active_clip->start_time_sec * (bpm / 60.0));

    if (points.size() == 1) return points[0].value();
    if (local_beats <= points.front().time_beats())
      return points.front().value();
    if (local_beats >= points.back().time_beats()) return points.back().value();

    // Binary search for the segment containing local_beats
    size_t lo = 0, hi = points.size() - 1;
    while (lo + 1 < hi) {
      size_t mid = (lo + hi) / 2;
      if (points[mid].time_beats() <= local_beats)
        lo = mid;
      else
        hi = mid;
    }
    const auto& p0 = points[lo];
    const auto& p1 = points[hi];
    float segment_t = (float)((local_beats - p0.time_beats()) /
                              (p1.time_beats() - p0.time_beats()));
    return InterpolateAutomation(p0.value(), p1.value(), segment_t,
                                 p0.tension());
  } else if (prev_clip) {
    const auto& points = prev_clip->clip->automation_points;
    if (points.empty()) return 0.0f;
    return points.back().value();
  } else {
    // Find the earliest clip's first point
    float first_val = 0.0f;
    double min_start = 1e9;
    for (const auto& tc : lane.clips) {
      if (!tc || !tc->clip || tc->clip->type != Clip::AUTOMATION) continue;
      if (!tc->clip->automation_points.empty() &&
          tc->start_time_sec < min_start) {
        min_start = tc->start_time_sec;
        first_val = tc->clip->automation_points.front().value();
      }
    }
    return first_val;
  }
}

class Track {
 public:
  // Track type: Normal, Group (bus), Aux (return), or Master
  enum class TrackType { NORMAL = 0, GROUP = 1, AUX = 2, MASTER = 3 };

  // Aux send from this track to an aux bus
  struct AuxSend {
    int aux_track_index = -1;  // Target aux track index
    float level = 0.0f;        // Send level [0.0, 1.0]
    bool pre_fader = false;    // true = pre-fader send
  };

  DummyMutex mutex;
  int index;
  uint64_t track_id = 0;  // Stable monotonically allocated track ID
  std::string name;       // User-defined track name
  std::vector<std::unique_ptr<IPlugin>> plugins;
  std::vector<uint64_t>
      plugin_ids;  // Parallel to `plugins` (stable plugin IDs)
  uint64_t GetPluginId(size_t pidx) const {
    return (pidx < plugin_ids.size()) ? plugin_ids[pidx] : 0;
  }
  void SetPluginId(size_t pidx, uint64_t id) {
    if (plugin_ids.size() < plugins.size()) {
      plugin_ids.resize(plugins.size(), 0);
    }
    if (pidx < plugin_ids.size()) {
      plugin_ids[pidx] = id;
    }
  }
  std::map<int, std::unique_ptr<Clip>> clips;
  std::vector<std::unique_ptr<TimelineClip>> timeline_clips;
  std::vector<AutomationLane> automation_lanes;
  std::map<int, PluginModulation> modulations;  // key = plugin_idx
  // Non-destructive base parameter values keyed by (plugin_idx, param_id) so
  // LFO / GlobalModulator offsets are applied relative to base without drift.
  std::map<std::pair<int, uint32_t>, double> base_param_values;

  double getOrCaptureBaseParam(int pidx, uint32_t param_id, IPlugin* plugin) {
    auto key = std::make_pair(pidx, param_id);
    auto it = base_param_values.find(key);
    if (it != base_param_values.end()) return it->second;
    double val = plugin ? plugin->getParameterValue(param_id) : 0.0;
    base_param_values[key] = val;
    return val;
  }

  void setBaseParam(int pidx, uint32_t param_id, double value) {
    base_param_values[std::make_pair(pidx, param_id)] = value;
  }

  // Sidechain routing: per-plugin source track index (-1 = no sidechain)
  struct SidechainRoute {
    int source_track_index = -1;  // -1 = disabled
    bool pre_fader =
        false;  // true = tap pre-fader (works when source is muted!)
  };
  std::map<int, SidechainRoute> plugin_sidechain;  // key = plugin_index
  // MIDI-to-FX routing: per-plugin MIDI source track index (absent/-1 = own
  // track)
  std::map<int, int> plugin_midi_source;  // key = plugin_index
  // Pre-generator native MIDI effects chain (v2.1 Phase 1)
  struct MidiEffectSlot {
    std::unique_ptr<IMidiEffect> effect;
    uint64_t effect_id = 0;
    bool bypassed = false;
  };
  std::vector<MidiEffectSlot> midi_effects;
  // Per-block collected/processed MIDI events (populated in Pass 0 for
  // instruments & MIDI-to-FX)
  std::vector<MidiNoteEvent> rt_block_midi_events;
  std::map<int, bool> plugin_bypass;  // key = plugin_index, true = bypassed
  std::map<int, float> plugin_mix;  // key = plugin_index, default = 1.0f (wet)
  float GetPluginMix(int pidx) const {
    auto it = plugin_mix.find(pidx);
    return (it != plugin_mix.end()) ? it->second : 1.0f;
  }

  // Track routing
  TrackType track_type = TrackType::NORMAL;
  int output_track_index = -1;  // -1 = master, else group track index
  std::vector<AuxSend> aux_sends;
  int group_parent_index = -1;  // -1 = no group parent

  // Phase 6: Reversible Track Freeze state (post-insert / pre-fader)
  struct FreezeState {
    bool is_frozen = false;
    std::string frozen_wav_path;
    uint64_t frozen_revision = 0;
    float tail_sec = 0.0f;
    int sample_rate = 44100;
    double duration_sec = 0.0;
    // Loaded 32-bit float interleaved stereo stem for zero-latency RT playback.
    std::vector<float> frozen_audio_data;
    int frozen_num_channels = 2;
    // Snapshot of plugin bypass flags prior to freeze so Unfreeze restores
    // exact pre-freeze plugin bypass states.
    std::map<int, bool> pre_freeze_plugin_bypass;
  };
  FreezeState freeze_state;

  int playing_slot = -1;
  double current_time_sec = 0.0;
  int current_midi_idx = 0;
  std::atomic<bool> panic_requested_{false};

  Track(int idx) : index(idx), name("Track " + std::to_string(idx)) {}

  // Mixer state
  float volume = 0.31623f;  // linear gain; default = -10 dB
  float pan = 0.0f;  // -1.0 (full left) to 1.0 (full right), 0.0 = center
  bool muted = false;
  bool soloed = false;
  bool invert_phase = false;  // true = invert polarity (-1.0x)
  float eq_low = 0.5f;        // [0..1] 0.5 = 0 dB flat
  float eq_mid = 0.5f;        // [0..1] 0.5 = 0 dB flat
  float eq_high = 0.5f;       // [0..1] 0.5 = 0 dB flat
  float stereo_sep = 0.0f;    // [-1..1] -1 = mono, 0 = default, +1 = wide
  double eq_filter_state[48] = {0.0};
  // Phase 5: Zipper-free per-sample mixer fader & pan smoothers
  ParamSmootherD rt_vol_smoother;
  ParamSmootherD rt_pan_smoother;

  // Automatic Plugin Delay Compensation (PDC) state per track
  int rt_self_latency_samples = 0;
  int rt_arrival_latency_samples = 0;

  // Per-incoming-edge PDC delay line (keyed by upstream source_track_index;
  // sidechain edges use key = -(source_track_index + 1000 * (plugin_idx + 1))).
  struct EdgePdcDelay {
    std::vector<double> buf_l;
    std::vector<double> buf_r;
    int delay_samples = 0;
    int write_pos = 0;

    void configure(int delay, int max_block = kMaxRealtimeBlockSize) {
      if (delay <= 0) {
        delay_samples = 0;
        return;
      }
      const size_t needed = static_cast<size_t>(delay + max_block + 16);
      if (delay != delay_samples || buf_l.size() < needed) {
        buf_l.assign(needed, 0.0);
        buf_r.assign(needed, 0.0);
        write_pos = 0;
      }
      delay_samples = delay;
    }

    void process(const double* in_l, const double* in_r, double* out_l,
                 double* out_r, int bs) {
      if (delay_samples <= 0 || buf_l.empty()) {
        if (in_l != out_l) std::copy_n(in_l, bs, out_l);
        if (in_r != out_r) std::copy_n(in_r, bs, out_r);
        return;
      }
      const int cap = static_cast<int>(buf_l.size());
      const int del = delay_samples;
      int wp = write_pos;
      for (int i = 0; i < bs; ++i) {
        const double xl = in_l[i];
        const double xr = in_r[i];
        buf_l[wp] = xl;
        buf_r[wp] = xr;
        int rp = wp - del;
        if (rp < 0) rp += cap;
        out_l[i] = buf_l[rp];
        out_r[i] = buf_r[rp];
        if (++wp >= cap) wp = 0;
      }
      write_pos = wp;
    }
  };
  std::map<int, EdgePdcDelay> rt_pdc_delays;

  // Pre-allocated real-time audio scratch buffers (avoids per-block heap
  // allocation and std::map lookups on the audio thread).
  static constexpr int kMaxRealtimeBlockSize = 4096;
  std::array<double, kMaxRealtimeBlockSize> rt_bus_in_l{};
  std::array<double, kMaxRealtimeBlockSize> rt_bus_in_r{};
  std::array<float, kMaxRealtimeBlockSize> rt_sc_l{};
  std::array<float, kMaxRealtimeBlockSize> rt_sc_r{};
  bool rt_sc_valid = false;

  // Recording state
  enum class RecordMode { RECORD_AUDIO = 0, RECORD_MIDI = 1 };
  RecordMode record_mode =
      RecordMode::RECORD_MIDI;  // Default to MIDI for new tracks
  bool record_armed = false;
  std::string input_device_id;                // Selected input device
  int input_channel_start = 0;                // 0-based start channel
  bool input_stereo = true;                   // true = stereo, false = mono
  std::unique_ptr<SoundDevice> input_device;  // Lazily created on record start
  std::vector<float> record_buffer;           // Accumulates captured audio

  // MIDI recording buffer
  struct TimestampedMidiEvent {
    double time_sec;  // Absolute time from record start
    MidiNoteEvent event;
  };
  std::vector<TimestampedMidiEvent> midi_record_buffer;

  // MIDI input state
  std::string midi_input_device_id = MIDI_GLOBAL_ID;  // Default: global
  std::unique_ptr<MidiInput> midi_input_device;

  // Virtual MIDI queue (from PC keyboard / on-screen piano)
  std::mutex virtual_midi_mutex;
  std::vector<MidiNoteEvent> virtual_midi_queue;

  struct LoadResult {
    int index = -1;                      // slot index, -1 on failure
    std::unique_ptr<IPlugin> displaced;  // old plugin displaced by replacement
  };
  static std::unique_ptr<IPlugin> CreateAndLoadPlugin(
      const std::string& path, int plugin_index, int track_index,
      double sample_rate, PluginHostMode host_mode = PluginHostMode::IN_PROCESS,
      const std::string& remote_host = "");
  LoadResult InsertLoadedPlugin(std::unique_ptr<IPlugin> plugin);
  LoadResult LoadPlugin(const std::string& path, int plugin_index,
                        double sample_rate,
                        PluginHostMode host_mode = PluginHostMode::IN_PROCESS,
                        const std::string& remote_host = "");
  bool DeleteClip(int slot);
  bool InsertLoadedClip(int slot, std::unique_ptr<Clip> clip,
                        const std::string& path);
  bool LoadClip(int slot, const std::string& path, bool is_loop = false,
                double sample_rate = 0.0);
  void SetClipLoop(int slot, bool is_loop);
  void PlayClip(int slot);
  void Stop();
  void Panic();
  std::unique_ptr<IPlugin> RemovePlugin(size_t pidx);
  void ReorderPlugin(int from_index, int to_index);

  static std::unique_ptr<Clip> PrepareTimelineClip(const std::string& path,
                                                   double duration_beats,
                                                   double sample_rate,
                                                   int& out_pattern_idx);
  void InsertPreparedTimelineClip(std::unique_ptr<Clip> clip,
                                  const std::string& path,
                                  double start_time_sec, double bpm,
                                  int pattern_idx);
  void AddTimelineClip(const std::string& path, double start_time_sec,
                       double bpm, double duration_beats = 0,
                       double sample_rate = 0.0);
  void RemoveTimelineClip(int clip_index);

  int AddAutomationLane(int plugin_idx, uint32_t param_id);
  bool RemoveAutomationLane(int lane_index);
};

}  // namespace hibiki
