#include "engine/core/freeze.hpp"

#include <gtest/gtest.h>

#include <atomic>
#include <cmath>
#include <cstdlib>
#include <filesystem>
#include <memory>
#include <string>
#include <vector>

#include "engine/core/audio_file.hpp"
#include "engine/core/clip.hpp"
#include "engine/core/midi.hpp"
#include "engine/core/project.hpp"
#include "engine/core/track.hpp"
#include "engine/plugin/iplugin.hpp"

namespace hibiki {
namespace {

std::string getTestTempDir(const std::string& subdir) {
  const char* tmp = std::getenv("TEST_TMPDIR");
  std::filesystem::path base =
      tmp ? std::filesystem::path(tmp) : std::filesystem::temp_directory_path();
  std::filesystem::path dir = base / subdir;
  std::error_code ec;
  std::filesystem::create_directories(dir, ec);
  return dir.string();
}

// Deterministic counting sine synth plugin to verify both exact RMS parity
// (< 1e-5) and that plugin process() call count drops to 0 while frozen.
class CountingSynthPlugin : public IPlugin {
 public:
  explicit CountingSynthPlugin(int latency_samples = 0)
      : latency_samples_(latency_samples) {}

  bool load(const std::string& path, int plugin_index = 0,
            double sample_rate = 44100.0) override {
    path_ = path;
    plugin_index_ = plugin_index;
    sample_rate_ = sample_rate;
    return true;
  }
  void showEditor() override {}
  void stopEditor() override {}

  void process(float** inputs, float** outputs, int num_samples,
               const HostProcessContext& context,
               const std::vector<MidiNoteEvent>& events,
               float** sidechain = nullptr) override {
    (void)inputs;
    (void)sidechain;
    process_calls_.fetch_add(1, std::memory_order_relaxed);
    const double sr = context.sampleRate > 0.0 ? context.sampleRate : 44100.0;
    size_t ev_idx = 0;
    for (int i = 0; i < num_samples; ++i) {
      while (ev_idx < events.size() && events[ev_idx].sampleOffset <= i) {
        const auto& e = events[ev_idx++];
        if (e.isNoteOn && e.velocity > 0.0f) {
          active_ = true;
          freq_ = 440.0 * std::pow(2.0, (e.pitch - 69) / 12.0);
          vel_ = e.velocity;
          phase_ = 0.0;
        } else if (!e.isNoteOn) {
          active_ = false;
        }
      }
      float s = 0.0f;
      if (active_) {
        s = static_cast<float>(std::sin(2.0 * 3.14159265358979323846 * phase_) *
                               0.5 * vel_);
        phase_ += freq_ / sr;
        if (phase_ >= 1.0) phase_ -= 1.0;
      }
      outputs[0][i] = s;
      outputs[1][i] = s * 0.8f;
    }
  }

  int getParameterCount() const override { return 1; }
  bool getParameterInfo(int index, VstParamInfo& info) const override {
    if (index != 0) return false;
    info.id = 0;
    info.name = "Gain";
    info.defaultValue = 1.0;
    return true;
  }
  void setParameterValue(uint32_t id, double val) override {
    if (id == 0) gain_ = val;
  }
  double getParameterValue(uint32_t id) const override {
    return id == 0 ? gain_ : 0.0;
  }
  const std::string& getName() const override { return name_; }
  const std::string& getPath() const override { return path_; }
  int getPluginIndex() const override { return plugin_index_; }
  bool isInstrument() const override { return true; }
  int getLatencySamples() const override { return latency_samples_; }
  bool getState(std::vector<uint8_t>& state) const override {
    state.clear();
    return true;
  }
  bool setState(const std::vector<uint8_t>& state) override {
    (void)state;
    active_ = false;
    phase_ = 0.0;
    return true;
  }

  int processCallCount() const {
    return process_calls_.load(std::memory_order_relaxed);
  }
  void resetProcessCallCount() {
    process_calls_.store(0, std::memory_order_relaxed);
  }
  void resetVoice() {
    active_ = false;
    phase_ = 0.0;
  }

 private:
  std::string name_ = "CountingSynth";
  std::string path_ = "test://counting_synth";
  int plugin_index_ = 0;
  double sample_rate_ = 44100.0;
  double gain_ = 1.0;
  int latency_samples_ = 0;
  bool active_ = false;
  double freq_ = 440.0;
  float vel_ = 1.0f;
  double phase_ = 0.0;
  std::atomic<int> process_calls_{0};
};

void addMidiNoteClip(Track* track, double start_sec, double duration_beats,
                     uint8_t note, double note_start_beat = 0.0,
                     double note_end_beat = 1.0) {
  auto tc = std::make_unique<TimelineClip>();
  tc->start_time_sec = start_sec;
  tc->duration_beats = duration_beats;
  tc->clip = std::make_unique<Clip>();
  tc->clip->type = Clip::Type::MIDI;
  tc->clip->name = "TestMidi";
  tc->clip->duration_beats = duration_beats;

  MidiEvent on{};
  on.beats = note_start_beat;
  on.type = 0x90;
  on.channel = 0;
  on.note = note;
  on.velocity = 110;
  tc->clip->midi_events.push_back(on);

  MidiEvent off{};
  off.beats = note_end_beat;
  off.type = 0x80;
  off.channel = 0;
  off.note = note;
  off.velocity = 0;
  tc->clip->midi_events.push_back(off);

  track->timeline_clips.push_back(std::move(tc));
}

std::vector<float> renderProjectBlocks(ProjectState& state, double duration_sec,
                                       int block_size = 512) {
  const float sr = static_cast<float>(state.sample_rate.load());
  const double bpm = state.bpm.load();
  const double time_per_block = block_size / static_cast<double>(sr);
  HostProcessContext ctx{};
  ctx.sampleRate = sr;
  ctx.tempo = bpm;
  ctx.timeSigNumerator = 4;
  ctx.timeSigDenominator = 4;

  RenderProjectWorkspace ws;
  ws.reserve(block_size);

  RenderBlockOptions opts;
  opts.cur_bpm = bpm;
  opts.sample_rate = sr;
  opts.cur_playing = true;

  std::vector<float> out;
  const int num_blocks =
      static_cast<int>(std::ceil(duration_sec / time_per_block));
  for (int b = 0; b < num_blocks; ++b) {
    opts.cur_playhead_sec = b * time_per_block;
    ctx.continuousTimeSamples = static_cast<int64_t>(b) * block_size;
    ctx.projectTimeMusic = opts.cur_playhead_sec * (bpm / 60.0);
    RenderProjectAudioBlock(state, ctx, ws, block_size, opts);
    for (int i = 0; i < block_size; ++i) {
      out.push_back(static_cast<float>(ws.mixBufferL[i]));
      out.push_back(static_cast<float>(ws.mixBufferR[i]));
    }
  }
  return out;
}

double computeRmsError(const std::vector<float>& a,
                       const std::vector<float>& b) {
  const size_t n = std::min(a.size(), b.size());
  if (n == 0) return 1.0;
  double sum_sq = 0.0;
  for (size_t i = 0; i < n; ++i) {
    double d = static_cast<double>(a[i]) - static_cast<double>(b[i]);
    sum_sq += d * d;
  }
  return std::sqrt(sum_sq / static_cast<double>(n));
}

double computeRmsLevel(const std::vector<float>& a) {
  if (a.empty()) return 0.0;
  double sum_sq = 0.0;
  for (float v : a) sum_sq += static_cast<double>(v) * v;
  return std::sqrt(sum_sq / static_cast<double>(a.size()));
}

TEST(FreezeTest, FreezeAndUnfreezeCountingSynthMatchesUnfrozenAndZeroesCpu) {
  ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;
  state.master_volume = 1.0f;

  Track* tr = GetOrCreateTrack(state, 1);
  tr->volume = 0.75f;
  tr->pan = -0.2f;
  auto synth = std::make_unique<CountingSynthPlugin>();
  CountingSynthPlugin* synth_ptr = synth.get();
  tr->plugins.push_back(std::move(synth));
  tr->plugin_ids.push_back(state.allocEntityId());
  addMidiNoteClip(tr, 0.0, 2.0, 60, 0.0, 1.5);

  // 1. Render unfrozen reference
  synth_ptr->resetVoice();
  synth_ptr->resetProcessCallCount();
  auto ref_audio = renderProjectBlocks(state, 1.0);
  EXPECT_GT(computeRmsLevel(ref_audio), 0.05);
  EXPECT_GT(synth_ptr->processCallCount(), 0);

  // 2. Freeze track into TEST_TMPDIR cache
  synth_ptr->resetVoice();
  FreezeOptions fopts;
  fopts.cache_dir = getTestTempDir("freeze_counting_cache");
  fopts.tail_sec = 0.25f;
  fopts.auto_tail_detect = false;
  auto status = FreezeTrack(state, 1, fopts);
  ASSERT_TRUE(status.ok()) << status.message();
  EXPECT_TRUE(tr->freeze_state.is_frozen);
  EXPECT_TRUE(std::filesystem::exists(tr->freeze_state.frozen_wav_path));

  // 3. Render frozen live output: RMS error < 1e-5 AND process() count == 0
  synth_ptr->resetProcessCallCount();
  tr->rt_vol_smoother = ParamSmootherD{};
  tr->rt_pan_smoother = ParamSmootherD{};
  auto frozen_audio = renderProjectBlocks(state, 1.0);
  EXPECT_EQ(synth_ptr->processCallCount(), 0);
  double rms_err = computeRmsError(ref_audio, frozen_audio);
  EXPECT_LT(rms_err, 1e-5) << "Frozen vs live RMS error too high: " << rms_err;

  // 4. Unfreeze track and edit MIDI pitch -> verify live audio changes again
  auto ustatus = UnfreezeTrack(state, 1);
  ASSERT_TRUE(ustatus.ok()) << ustatus.message();
  EXPECT_FALSE(tr->freeze_state.is_frozen);

  // Change MIDI note from C4 (60) to G4 (67)
  ASSERT_EQ(tr->timeline_clips.size(), 1u);
  for (auto& ev : tr->timeline_clips[0]->clip->midi_events) {
    ev.note = 67;
  }
  synth_ptr->resetVoice();
  synth_ptr->resetProcessCallCount();
  auto edited_audio = renderProjectBlocks(state, 1.0);
  EXPECT_GT(synth_ptr->processCallCount(), 0);
  EXPECT_GT(computeRmsError(ref_audio, edited_audio), 0.05);
}

TEST(FreezeTest, FreezeAndUnfreezeSylphTrackMatchesUnfrozenWithinThreshold) {
  ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;
  state.master_volume = 1.0f;

  Track* tr = GetOrCreateTrack(state, 1);
  tr->volume = 0.8f;
  auto load_res = tr->LoadPlugin("builtin://sylph", 0, 44100.0);
  ASSERT_GE(load_res.index, 0);
  tr->SetPluginId(0, state.allocEntityId());
  addMidiNoteClip(tr, 0.0, 2.0, 60, 0.0, 1.0);

  // Render unfrozen Sylph from a fresh snapshot so initial oscillator phase
  // matches the offline freeze render cleanly.
  auto snap = CaptureProjectState(state);
  ProjectState ref_state;
  ref_state.sample_rate = 44100.0;
  ASSERT_TRUE(ApplyProjectState(ref_state, snap).ok());
  auto ref_audio = renderProjectBlocks(ref_state, 1.0);
  EXPECT_GT(computeRmsLevel(ref_audio), 0.01);

  FreezeOptions fopts;
  fopts.cache_dir = getTestTempDir("freeze_sylph_cache");
  fopts.tail_sec = 0.5f;
  fopts.auto_tail_detect = false;
  auto status = FreezeTrack(state, 1, fopts);
  ASSERT_TRUE(status.ok()) << status.message();
  EXPECT_TRUE(tr->freeze_state.is_frozen);
  EXPECT_TRUE(std::filesystem::exists(tr->freeze_state.frozen_wav_path));

  auto frozen_audio = renderProjectBlocks(state, 1.0);
  double rms_err = computeRmsError(ref_audio, frozen_audio);
  EXPECT_LT(rms_err, 1e-5) << "Sylph frozen vs live RMS error: " << rms_err;

  // Unfreeze and edit MIDI note -> verify live output changes
  ASSERT_TRUE(UnfreezeTrack(state, 1).ok());
  EXPECT_FALSE(tr->freeze_state.is_frozen);
  for (auto& ev : tr->timeline_clips[0]->clip->midi_events) {
    ev.note = 72;  // C5
  }
  auto edited_audio = renderProjectBlocks(state, 1.0);
  EXPECT_GT(computeRmsError(ref_audio, edited_audio), 0.01);
}

TEST(FreezeTest, FreezeAutoTailDetectionAndProjectSerializationRoundTrip) {
  ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;
  state.master_volume = 1.0f;

  Track* tr = GetOrCreateTrack(state, 1);
  auto load_res = tr->LoadPlugin("builtin://sylph", 0, 44100.0);
  ASSERT_GE(load_res.index, 0);
  tr->SetPluginId(0, state.allocEntityId());
  addMidiNoteClip(tr, 0.0, 1.0, 64, 0.0, 0.5);

  FreezeOptions fopts;
  fopts.cache_dir = getTestTempDir("freeze_tail_roundtrip_cache");
  fopts.tail_sec = 0.0f;
  fopts.auto_tail_detect = true;
  fopts.tail_threshold_db = -80.0f;
  fopts.max_tail_sec = 3.0f;
  ASSERT_TRUE(FreezeTrack(state, 1, fopts).ok());
  EXPECT_TRUE(tr->freeze_state.is_frozen);
  EXPECT_EQ(tr->freeze_state.frozen_revision, 1u);
  EXPECT_GE(tr->freeze_state.duration_sec, 0.5);

  // Round-trip through ProjectState serialization (Capture -> Apply)
  auto snap = CaptureProjectState(state);
  ProjectState restored;
  restored.sample_rate = 44100.0;
  ASSERT_TRUE(ApplyProjectState(restored, snap).ok());
  ASSERT_TRUE(restored.tracks.count(1) > 0);
  const auto& rfs = restored.tracks[1]->freeze_state;
  EXPECT_TRUE(rfs.is_frozen);
  EXPECT_EQ(rfs.frozen_wav_path, tr->freeze_state.frozen_wav_path);
  EXPECT_EQ(rfs.frozen_revision, 1u);
  EXPECT_FALSE(rfs.frozen_audio_data.empty());
  EXPECT_EQ(rfs.frozen_audio_data.size(),
            tr->freeze_state.frozen_audio_data.size());
}

TEST(FreezeTest, BatchStemExportPhaseAlignedSumMatchesMaster) {
  ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;
  state.master_volume = 0.85f;

  // Track 1: Sylph playing C4
  Track* t1 = GetOrCreateTrack(state, 1);
  t1->name = "Lead";
  t1->volume = 0.7f;
  t1->pan = -0.3f;
  ASSERT_GE(t1->LoadPlugin("builtin://sylph", 0, 44100.0).index, 0);
  t1->SetPluginId(0, state.allocEntityId());
  addMidiNoteClip(t1, 0.0, 2.0, 60, 0.0, 1.0);

  // Track 2: 3xOsc playing G4
  Track* t2 = GetOrCreateTrack(state, 2);
  t2->name = "Bass";
  t2->volume = 0.6f;
  t2->pan = 0.4f;
  ASSERT_GE(t2->LoadPlugin("builtin://3xosc", 0, 44100.0).index, 0);
  t2->SetPluginId(0, state.allocEntityId());
  addMidiNoteClip(t2, 0.0, 2.0, 67, 0.25, 1.25);

  StemExportOptions sopts;
  sopts.output_dir = getTestTempDir("stem_export_phase_test");
  sopts.float32 = true;
  sopts.tail_sec = 0.25f;
  sopts.duration_sec = 1.0;

  auto res_or = ExportStems(state, sopts);
  ASSERT_TRUE(res_or.ok()) << res_or.status().message();
  const auto& res = *res_or;

  EXPECT_TRUE(std::filesystem::exists(res.master_wav_path));
  ASSERT_EQ(res.track_stems.size(), 2u);

  std::vector<float> master_data;
  int master_ch = 0;
  double master_dur = 0.0;
  ASSERT_TRUE(
      LoadWav(res.master_wav_path, master_data, master_ch, master_dur).ok());
  EXPECT_EQ(master_ch, 2);
  EXPECT_GT(computeRmsLevel(master_data), 0.01);

  std::vector<float> sum_stems(master_data.size(), 0.0f);
  for (const auto& [tidx, stem_path] : res.track_stems) {
    EXPECT_TRUE(std::filesystem::exists(stem_path));
    std::vector<float> stem_data;
    int ch = 0;
    double dur = 0.0;
    ASSERT_TRUE(LoadWav(stem_path, stem_data, ch, dur).ok());
    EXPECT_EQ(ch, 2);
    ASSERT_EQ(stem_data.size(), master_data.size());
    EXPECT_GT(computeRmsLevel(stem_data), 0.005);
    for (size_t i = 0; i < sum_stems.size(); ++i) {
      sum_stems[i] += stem_data[i];
    }
  }

  double rms_err = computeRmsError(master_data, sum_stems);
  EXPECT_LT(rms_err, 1e-5) << "sum(stems) vs Master RMS error: " << rms_err;
}

}  // namespace
}  // namespace hibiki
