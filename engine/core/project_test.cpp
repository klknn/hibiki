#include "engine/core/project.hpp"

#include <gtest/gtest.h>

#include <cstdio>
#include <fstream>

#include "absl/log/log.h"
#include "absl/status/status.h"
#include "absl/status/status_matchers.h"
#include "engine/builtin_registry.hpp"
#include "engine/core/audio_file.hpp"
#include "engine/core/history.hpp"
#include "engine/instruments/builtin_3xosc.hpp"
#include "engine/ipc/ipc.hpp"
#include "engine/plugin/mock_plugin.hpp"
#include "engine/test_utils.hpp"
#include "engine/test_utils_state.hpp"

using ::absl_testing::IsOk;

namespace hibiki {

class ProjectTest : public ::testing::Test {
 protected:
  void SetUp() override {
    // Disable IPC to prevent blocking on stdout writes during tests
    hibiki::g_ipc_enabled = false;
  }
};

std::string GetDexedPath() {
  std::string path = "testdata/Dexed.vst3";
#ifdef _WIN32
  std::string win_path = "testdata/Dexed.vst3/Contents/x86_64-win/Dexed.vst3";
  std::string resolved = hibiki::find_test_file(win_path);
  if (resolved != win_path) {
    return resolved;
  }
#endif
  return hibiki::find_test_file(path);
}

TEST_F(ProjectTest, GetOrCreateTrack) {
  hibiki::ProjectState state;
  auto track0 = hibiki::GetOrCreateTrack(state, 0);
  ASSERT_NE(track0, nullptr);
  EXPECT_EQ(track0->index, 0);

  auto track1 = hibiki::GetOrCreateTrack(state, 1);
  ASSERT_NE(track1, nullptr);
  EXPECT_EQ(track1->index, 1);
  EXPECT_NE(track0, track1);

  auto track0_again = hibiki::GetOrCreateTrack(state, 0);
  EXPECT_EQ(track0, track0_again);
}

TEST_F(ProjectTest, SaveAndLoad) {
  hibiki::ProjectState state;
  state.bpm = 120.0;

  auto track = hibiki::GetOrCreateTrack(state, 0);
  track->LoadClip(0, hibiki::find_test_file("testdata/loop140.wav"));

  std::string tmp_file = std::tmpnam(nullptr);

  // Save
  ASSERT_THAT(hibiki::SaveProject(state, tmp_file), IsOk());

  // Modify state before load
  state.bpm = 140.0;
  state.tracks.clear();

  // Load
  ASSERT_THAT(hibiki::LoadProject(state, tmp_file), IsOk());

  EXPECT_DOUBLE_EQ(state.bpm, 120.0);
  auto loaded_track = hibiki::GetOrCreateTrack(state, 0);
  EXPECT_EQ(loaded_track->clips.count(0), 1);
  EXPECT_EQ(loaded_track->clips[0]->type, hibiki::Clip::Type::AUDIO);

  std::remove(tmp_file.c_str());
}

TEST_F(ProjectTest, SaveAndLoadTrackName) {
  hibiki::ProjectState state;
  state.bpm = 120.0;

  auto track = hibiki::GetOrCreateTrack(state, 0);
  track->name = "Drums";

  auto track1 = hibiki::GetOrCreateTrack(state, 1);
  track1->name = "Bass";

  std::string tmp_file = std::tmpnam(nullptr);

  // Save
  ASSERT_THAT(hibiki::SaveProject(state, tmp_file), IsOk());

  // Modify state before load
  state.tracks.clear();

  // Load
  ASSERT_THAT(hibiki::LoadProject(state, tmp_file), IsOk());

  auto loaded_track0 = hibiki::GetOrCreateTrack(state, 0);
  EXPECT_EQ(loaded_track0->name, "Drums");

  auto loaded_track1 = hibiki::GetOrCreateTrack(state, 1);
  EXPECT_EQ(loaded_track1->name, "Bass");

  std::remove(tmp_file.c_str());
}

TEST_F(ProjectTest, BounceProjectWithDexed) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto track = hibiki::GetOrCreateTrack(state, 0);
  std::string dexed_path = GetDexedPath();
  int pidx = track->LoadPlugin(dexed_path, 0, state.sample_rate).index;
  ASSERT_GE(pidx, 0) << "Failed to load Dexed plugin";

  std::string mid_path = hibiki::find_test_file("testdata/test.mid");
  track->AddTimelineClip(mid_path, 0.0, state.bpm);
  ASSERT_EQ(track->timeline_clips.size(), 1);

  std::string tmp_wav = "test_bounce_output.wav";

  // Run Bounce
  hibiki::BounceProject(state, tmp_wav);

  std::vector<float> audio_data;
  int channels = 0;
  double duration = 0.0;
  auto loaded_status = hibiki::LoadWav(tmp_wav, audio_data, channels, duration);

  EXPECT_THAT(loaded_status, IsOk());
  EXPECT_GT(audio_data.size(), 0) << "Should have written some audio frames";

  float max_amp = 0.0f;
  for (float f : audio_data) {
    if (std::abs(f) > max_amp) max_amp = std::abs(f);
  }

  EXPECT_GT(max_amp, 0.0f) << "Expected non-zero signal rendered from Dexed";

  // Explicitly clean up VST3 plugins before test exit to prevent hang
  state.tracks.clear();

  std::remove(tmp_wav.c_str());
}

TEST_F(ProjectTest, LoadProjectWithTimelineClips) {
  hibiki::ProjectState state;
  state.bpm = 140.0;
  state.sample_rate = 44100.0;

  // Build a project with a plugin and a timeline clip
  auto track = hibiki::GetOrCreateTrack(state, 0);
  std::string dexed_path = GetDexedPath();
  int pidx = track->LoadPlugin(dexed_path, 0, state.sample_rate).index;
  ASSERT_GE(pidx, 0) << "Failed to load Dexed plugin";

  std::string mid_path = hibiki::find_test_file("testdata/test.mid");
  track->AddTimelineClip(mid_path, 2.0, state.bpm);
  ASSERT_EQ(track->timeline_clips.size(), 1);

  // Save the project
  std::string tmp_file = std::tmpnam(nullptr);
  ASSERT_THAT(hibiki::SaveProject(state, tmp_file), IsOk());

  // Clear state and reload
  state.tracks.clear();
  auto load_result = hibiki::LoadProject(state, tmp_file);
  ASSERT_THAT(load_result, IsOk());

  // Verify BPM was loaded
  EXPECT_FLOAT_EQ(state.bpm, 140.0f) << "BPM should be 140";

  // Verify tracks were created
  EXPECT_EQ(state.tracks.size(), 1) << "Should have one track";

  // Check the track contents
  auto loaded_track = state.tracks.at(0).get();
  EXPECT_EQ(loaded_track->plugins.size(), 1) << "Should have 1 plugin";
  EXPECT_EQ(loaded_track->timeline_clips.size(), 1)
      << "Should have 1 timeline clip";

  if (!loaded_track->timeline_clips.empty()) {
    const auto& tc = loaded_track->timeline_clips[0];
    ASSERT_NE(tc->clip, nullptr) << "Timeline clip should be loaded";
    EXPECT_EQ(tc->clip->type, hibiki::Clip::Type::MIDI);
    EXPECT_FLOAT_EQ(tc->start_time_sec, 2.0f);
    EXPECT_GT(tc->duration_beats, 0.0)
        << "MIDI clip should have duration in beats";
  }

  // Clean up
  state.tracks.clear();
  std::remove(tmp_file.c_str());
}

// Test that a correctly structured project (plugin + MIDI on same track) plays
// back correctly
TEST_F(ProjectTest, SaveAndLoadCorrectProjectStructure) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  // Create a track with BOTH plugin AND timeline clip (correct structure)
  auto track = hibiki::GetOrCreateTrack(state, 1);
  std::string dexed_path = GetDexedPath();
  int pidx = track->LoadPlugin(dexed_path, 0, state.sample_rate).index;
  ASSERT_GE(pidx, 0) << "Failed to load Dexed plugin";

  std::string mid_path = hibiki::find_test_file("testdata/test.mid");
  track->AddTimelineClip(mid_path, 0.0, state.bpm);
  ASSERT_EQ(track->timeline_clips.size(), 1);

  // Save the project
  std::string tmp_file = "test_correct_project.hbk";
  ASSERT_THAT(hibiki::SaveProject(state, tmp_file), IsOk());

  // Clear and reload
  state.tracks.clear();
  ASSERT_THAT(hibiki::LoadProject(state, tmp_file), IsOk());

  // Verify structure is correct
  EXPECT_EQ(state.bpm, 120.0);
  EXPECT_EQ(state.tracks.size(), 1);

  auto loaded_track = state.tracks.at(1).get();
  EXPECT_EQ(loaded_track->plugins.size(), 1) << "Should have 1 plugin";
  EXPECT_EQ(loaded_track->timeline_clips.size(), 1)
      << "Should have 1 timeline clip";

  if (!loaded_track->plugins.empty() && !loaded_track->timeline_clips.empty()) {
    EXPECT_TRUE(loaded_track->plugins[0]->isInstrument())
        << "Plugin should be instrument";
    EXPECT_EQ(loaded_track->timeline_clips[0]->clip->type,
              hibiki::Clip::Type::MIDI);
    LOG(INFO) << "Correct structure: Track 1 has both Dexed plugin and MIDI "
                 "timeline clip";
  }

  // Clean up
  state.tracks.clear();
  std::remove(tmp_file.c_str());
}

// Test for bug: crash when deleting plugin then loading new plugin to empty
// track
TEST_F(ProjectTest, DeletePluginThenLoadNew) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto track = hibiki::GetOrCreateTrack(state, 0);
  std::string dexed_path = GetDexedPath();

  // Step 1: Load a plugin
  int pidx = track->LoadPlugin(dexed_path, 0, state.sample_rate).index;
  ASSERT_GE(pidx, 0) << "Failed to load Dexed plugin";
  EXPECT_EQ(track->plugins.size(), 1);

  // Step 2: Delete the plugin
  auto removed = track->RemovePlugin(0);
  EXPECT_TRUE(removed != nullptr) << "Should successfully remove plugin";
  EXPECT_EQ(track->plugins.size(), 0) << "Track should now be empty";

  // Step 3: Load a new plugin to the now-empty track (this was crashing)
  int pidx2 = track->LoadPlugin(dexed_path, 0, state.sample_rate).index;
  ASSERT_GE(pidx2, 0) << "Failed to load Dexed plugin to empty track";
  EXPECT_EQ(track->plugins.size(), 1);

  // Clean up
  state.tracks.clear();
}

// ── Error case tests ────────────────────────────────────────────────

TEST_F(ProjectTest, LoadProjectFileNotFound) {
  hibiki::ProjectState state;
  EXPECT_THAT(hibiki::LoadProject(state, "/nonexistent/path/to/project.hbk"),
              absl_testing::StatusIs(absl::StatusCode::kNotFound));
}

TEST_F(ProjectTest, SaveProjectUnwritablePath) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  EXPECT_THAT(hibiki::SaveProject(state, "/nonexistent/dir/project.hbk"),
              absl_testing::StatusIs(absl::StatusCode::kPermissionDenied));
}

TEST_F(ProjectTest, LoadProjectCorruptedFile) {
  // Create a file with garbage content
  std::string tmp = "test_corrupt_project.hbk";
  {
    std::ofstream out(tmp, std::ios::binary);
    out << "THIS_IS_NOT_A_VALID_PROJECT_FILE";
  }
  hibiki::ProjectState state;
  auto status = hibiki::LoadProject(state, tmp);
  EXPECT_THAT(status, ::testing::Not(IsOk()))
      << "LoadProject should fail on corrupted file";
  std::remove(tmp.c_str());
}

// ── Undo/Redo round-trip tests ──────────────────────────────────────

TEST_F(ProjectTest, CaptureAndApplyState) {
  hibiki::ProjectState state;
  state.bpm = 130.0;
  state.sample_rate = 44100.0;

  auto track = hibiki::GetOrCreateTrack(state, 0);
  track->name = "Lead";
  track->volume = 0.75f;
  track->pan = -0.5f;
  track->muted = true;
  track->soloed = false;
  track->record_armed = true;
  track->LoadClip(0, hibiki::find_test_file("testdata/loop140.wav"));

  // Capture
  auto snapshot = hibiki::CaptureProjectState(state);
  EXPECT_GT(snapshot.size(), 0u);

  // Apply to empty state
  hibiki::ProjectState restored;
  restored.sample_rate = 44100.0;
  ASSERT_THAT(hibiki::ApplyProjectState(restored, snapshot), IsOk());

  EXPECT_DOUBLE_EQ(restored.bpm, 130.0);
  EXPECT_EQ(restored.tracks.size(), 1u);
  auto* rt = restored.tracks.at(0).get();
  EXPECT_EQ(rt->name, "Lead");
  EXPECT_EQ(rt->clips.count(0), 1u);
}

TEST_F(ProjectTest, UndoRedoRoundTrip) {
  hibiki::HistoryManager history;
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto track = hibiki::GetOrCreateTrack(state, 0);
  track->LoadClip(0, hibiki::find_test_file("testdata/loop140.wav"));

  // Push initial state
  history.pushState(hibiki::CaptureProjectState(state));

  // Modify: change BPM and add a clip
  state.bpm = 180.0;

  // Undo: should restore BPM=120
  auto current = hibiki::CaptureProjectState(state);
  std::vector<uint8_t> prev;
  ASSERT_TRUE(history.undo(current, prev));
  ASSERT_THAT(hibiki::ApplyProjectState(state, prev), IsOk());
  EXPECT_DOUBLE_EQ(state.bpm, 120.0);

  // Redo: should restore BPM=180
  current = hibiki::CaptureProjectState(state);
  std::vector<uint8_t> next;
  ASSERT_TRUE(history.redo(current, next));
  ASSERT_THAT(hibiki::ApplyProjectState(state, next), IsOk());
  EXPECT_DOUBLE_EQ(state.bpm, 180.0);
}

TEST_F(ProjectTest, UndoEmptyHistory) {
  hibiki::HistoryManager history;
  std::vector<uint8_t> current = {1, 2, 3};
  std::vector<uint8_t> out;
  EXPECT_FALSE(history.undo(current, out));
}

TEST_F(ProjectTest, RedoEmptyHistory) {
  hibiki::HistoryManager history;
  std::vector<uint8_t> current = {1, 2, 3};
  std::vector<uint8_t> out;
  EXPECT_FALSE(history.redo(current, out));
}

TEST_F(ProjectTest, RedoClearedOnNewPush) {
  hibiki::HistoryManager history;
  hibiki::ProjectState state;
  state.bpm = 100.0;
  state.sample_rate = 44100.0;

  // State 1
  history.pushState(hibiki::CaptureProjectState(state));

  // State 2
  state.bpm = 200.0;
  auto current = hibiki::CaptureProjectState(state);

  // Undo to state 1
  std::vector<uint8_t> prev;
  ASSERT_TRUE(history.undo(current, prev));

  // Push new state 3 (should clear redo)
  state.bpm = 300.0;
  history.pushState(hibiki::CaptureProjectState(state));

  // Redo should fail
  current = hibiki::CaptureProjectState(state);
  std::vector<uint8_t> next;
  EXPECT_FALSE(history.redo(current, next));
}

TEST_F(ProjectTest, MultipleUndoSteps) {
  hibiki::HistoryManager history;
  hibiki::ProjectState state;
  state.bpm = 100.0;
  state.sample_rate = 44100.0;

  // Push 3 states
  history.pushState(hibiki::CaptureProjectState(state));  // BPM=100
  state.bpm = 110.0;
  history.pushState(hibiki::CaptureProjectState(state));  // BPM=110
  state.bpm = 120.0;
  history.pushState(hibiki::CaptureProjectState(state));  // BPM=120
  state.bpm = 130.0;                                      // Current

  // Undo 3 times
  std::vector<uint8_t> out;
  auto current = hibiki::CaptureProjectState(state);

  ASSERT_TRUE(history.undo(current, out));
  ASSERT_THAT(hibiki::ApplyProjectState(state, out), IsOk());
  EXPECT_DOUBLE_EQ(state.bpm, 120.0);

  current = hibiki::CaptureProjectState(state);
  ASSERT_TRUE(history.undo(current, out));
  ASSERT_THAT(hibiki::ApplyProjectState(state, out), IsOk());
  EXPECT_DOUBLE_EQ(state.bpm, 110.0);

  current = hibiki::CaptureProjectState(state);
  ASSERT_TRUE(history.undo(current, out));
  ASSERT_THAT(hibiki::ApplyProjectState(state, out), IsOk());
  EXPECT_DOUBLE_EQ(state.bpm, 100.0);

  // 4th undo should fail
  current = hibiki::CaptureProjectState(state);
  EXPECT_FALSE(history.undo(current, out));
}

TEST_F(ProjectTest, ApplyProjectState_EmptyData) {
  hibiki::ProjectState state;
  auto status = hibiki::ApplyProjectState(state, {});
  EXPECT_THAT(status, ::testing::Not(IsOk()));
}

TEST_F(ProjectTest, InMemoryMidiClipUndoRedo) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  // Create an in-memory MIDI clip
  auto* track = hibiki::GetOrCreateTrack(state, 0);
  track->AddTimelineClip("", 0.0, state.bpm, 4.0, state.sample_rate);
  ASSERT_EQ(track->timeline_clips.size(), 1);
  auto* clip = track->timeline_clips[0]->clip.get();
  ASSERT_NE(clip, nullptr);
  EXPECT_EQ(clip->type, hibiki::Clip::Type::MIDI);
  EXPECT_TRUE(clip->path.empty());

  // Add MIDI events to the in-memory clip
  hibiki::MidiEvent noteOn;
  noteOn.beats = 1.0;
  noteOn.note = 64;
  noteOn.velocity = 90;
  noteOn.type = 0x90;
  noteOn.channel = 0;
  clip->midi_events.push_back(noteOn);

  hibiki::MidiEvent noteOff;
  noteOff.beats = 2.0;
  noteOff.note = 64;
  noteOff.velocity = 0;
  noteOff.type = 0x80;
  noteOff.channel = 0;
  clip->midi_events.push_back(noteOff);

  // Capture the project state
  auto snapshot = hibiki::CaptureProjectState(state);

  // Apply to a new project state
  hibiki::ProjectState restored_state;
  restored_state.sample_rate = state.sample_rate.load();
  auto status = hibiki::ApplyProjectState(restored_state, snapshot);
  ASSERT_THAT(status, IsOk());

  // Verify the timeline clip and its notes are restored
  ASSERT_EQ(restored_state.tracks.size(), 1);
  auto* restored_track = restored_state.tracks[0].get();
  ASSERT_EQ(restored_track->timeline_clips.size(), 1);
  auto* restored_clip = restored_track->timeline_clips[0]->clip.get();
  ASSERT_NE(restored_clip, nullptr);
  EXPECT_EQ(restored_clip->type, hibiki::Clip::Type::MIDI);
  EXPECT_TRUE(restored_clip->path.empty());
  EXPECT_EQ(restored_clip->midi_events.size(), 2);
  EXPECT_EQ(restored_track->timeline_clips[0]->duration_beats, 4.0);
}

TEST_F(ProjectTest, UndoInstrumentLoadOverDrumMachine) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  hibiki::HistoryManager history;

  // 1. Create a track
  auto* track = hibiki::GetOrCreateTrack(state, 0);

  // 2. Load the drum machine plugin
  auto result =
      track->LoadPlugin("builtin://drum_machine", 0, state.sample_rate);
  ASSERT_GE(result.index, 0);
  ASSERT_EQ(track->plugins.size(), 1);
  EXPECT_EQ(track->plugins[0]->getPath(), "builtin://drum_machine");

  // 3. Add MIDI clip to the timeline
  track->AddTimelineClip("", 0.0, state.bpm, 4.0, state.sample_rate);
  ASSERT_EQ(track->timeline_clips.size(), 1);
  EXPECT_EQ(track->timeline_clips[0]->clip->type, hibiki::Clip::Type::MIDI);
  EXPECT_EQ(track->timeline_clips[0]->duration_beats, 4.0);

  // 4. Capture the project state before the next instrument load (which will be
  // undone)
  history.pushState(hibiki::CaptureProjectState(state));

  // 5. Load a new instrument (3xOsc) over the drum machine
  auto result2 = track->LoadPlugin("builtin://3xosc", 0, state.sample_rate);
  ASSERT_GE(result2.index, 0);
  ASSERT_EQ(track->plugins.size(), 1);
  EXPECT_EQ(track->plugins[0]->getPath(), "builtin://3xosc");

  // 6. Undo the instrument load
  ASSERT_TRUE(hibiki::test::UndoOnce(history, state));

  // 7. Verify the drum machine is restored and the MIDI timeline clip is still
  // there
  ASSERT_EQ(state.tracks[0]->plugins.size(), 1);
  EXPECT_EQ(state.tracks[0]->plugins[0]->getPath(), "builtin://drum_machine");
  ASSERT_EQ(state.tracks[0]->timeline_clips.size(), 1);
  EXPECT_EQ(state.tracks[0]->timeline_clips[0]->clip->type,
            hibiki::Clip::Type::MIDI);
  EXPECT_EQ(state.tracks[0]->timeline_clips[0]->duration_beats, 4.0);
}

// ── E2E: Automation Edit + Undo/Redo ────────────────────────────────
// NOTE: Automation clips DO round-trip their breakpoint data, so we test those.

TEST_F(ProjectTest, AutomationEditUndoRedo) {
  hibiki::HistoryManager history;
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  // Create track with automation lane containing 2 points
  auto* track = hibiki::GetOrCreateTrack(state, 0);
  hibiki::AutomationLane lane;
  lane.plugin_idx = 0;
  lane.param_id = 1;
  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip = hibiki::test::MakeAutomationClip({{0.0f, 0.0f}, {4.0f, 1.0f}});
  tc->start_time_sec = 0.0;
  tc->duration_beats = tc->clip->duration_beats;
  lane.clips.push_back(std::move(tc));
  track->automation_lanes.push_back(std::move(lane));

  // Push initial state, then edit: change second point value
  history.pushState(hibiki::CaptureProjectState(state));
  track->automation_lanes[0].clips[0]->clip->automation_points[1].set_value(
      0.5f);

  // Undo: should restore value 1.0
  ASSERT_TRUE(hibiki::test::UndoOnce(history, state));
  track = state.tracks[0].get();
  EXPECT_FLOAT_EQ(
      track->automation_lanes[0].clips[0]->clip->automation_points[1].value(),
      1.0f);

  // Redo: should restore value 0.5
  ASSERT_TRUE(hibiki::test::RedoOnce(history, state));
  track = state.tracks[0].get();
  EXPECT_FLOAT_EQ(
      track->automation_lanes[0].clips[0]->clip->automation_points[1].value(),
      0.5f);
}

TEST_F(ProjectTest, AutomationAddPointUndoRedo) {
  hibiki::HistoryManager history;
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  // Start with 1 automation point
  auto* track = hibiki::GetOrCreateTrack(state, 0);
  hibiki::AutomationLane lane;
  lane.plugin_idx = 0;
  lane.param_id = 2;
  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip = hibiki::test::MakeAutomationClip({{0.0f, 0.5f}});
  tc->start_time_sec = 0.0;
  tc->duration_beats = tc->clip->duration_beats;
  lane.clips.push_back(std::move(tc));
  track->automation_lanes.push_back(std::move(lane));
  ASSERT_EQ(track->automation_lanes[0].clips[0]->clip->automation_points.size(),
            1);

  // Push, then add a point
  history.pushState(hibiki::CaptureProjectState(state));
  pb::core::AutomationPoint pt;
  pt.set_time_beats(8.0f);
  pt.set_value(1.0f);
  track->automation_lanes[0].clips[0]->clip->automation_points.push_back(pt);
  ASSERT_EQ(track->automation_lanes[0].clips[0]->clip->automation_points.size(),
            2);

  // Undo: back to 1 point
  ASSERT_TRUE(hibiki::test::UndoOnce(history, state));
  track = state.tracks[0].get();
  EXPECT_EQ(track->automation_lanes[0].clips[0]->clip->automation_points.size(),
            1);

  // Redo: back to 2 points
  ASSERT_TRUE(hibiki::test::RedoOnce(history, state));
  track = state.tracks[0].get();
  EXPECT_EQ(track->automation_lanes[0].clips[0]->clip->automation_points.size(),
            2);
}

TEST_F(ProjectTest, TrackNameEditUndoRedo) {
  hibiki::HistoryManager history;
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  track->name = "Lead";
  history.pushState(hibiki::CaptureProjectState(state));

  // Rename
  track->name = "Synth Lead";

  // Undo
  ASSERT_TRUE(hibiki::test::UndoOnce(history, state));
  EXPECT_EQ(state.tracks[0]->name, "Lead");

  // Redo
  ASSERT_TRUE(hibiki::test::RedoOnce(history, state));
  EXPECT_EQ(state.tracks[0]->name, "Synth Lead");
}

TEST_F(ProjectTest, MultiTrackUndoRedo) {
  hibiki::HistoryManager history;
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  // State 0: 1 track
  hibiki::GetOrCreateTrack(state, 0)->name = "Track 1";
  history.pushState(hibiki::CaptureProjectState(state));

  // State 1: 2 tracks
  hibiki::GetOrCreateTrack(state, 1)->name = "Track 2";
  history.pushState(hibiki::CaptureProjectState(state));

  // State 2: 3 tracks
  hibiki::GetOrCreateTrack(state, 2)->name = "Track 3";

  // Undo to 2 tracks
  ASSERT_TRUE(hibiki::test::UndoOnce(history, state));
  EXPECT_EQ(state.tracks.size(), 2u);
  EXPECT_TRUE(state.tracks.count(0));
  EXPECT_TRUE(state.tracks.count(1));

  // Undo to 1 track
  ASSERT_TRUE(hibiki::test::UndoOnce(history, state));
  EXPECT_EQ(state.tracks.size(), 1u);
  EXPECT_EQ(state.tracks[0]->name, "Track 1");

  // Redo to 2 tracks
  ASSERT_TRUE(hibiki::test::RedoOnce(history, state));
  EXPECT_EQ(state.tracks.size(), 2u);
}

TEST_F(ProjectTest, TrackMixerStateSaveLoad) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  track->name = "Mixer Test";
  track->record_armed = true;
  track->input_device_id = "hw:0";
  track->input_channel_start = 2;
  track->input_stereo = false;

  // Save/load to snapshot (undo path)
  auto snapshot = hibiki::CaptureProjectState(state);
  hibiki::ProjectState restored;
  restored.sample_rate = 44100.0;
  ASSERT_THAT(hibiki::ApplyProjectState(restored, snapshot), IsOk());

  auto* rt = restored.tracks[0].get();
  EXPECT_EQ(rt->name, "Mixer Test");
  EXPECT_TRUE(rt->record_armed);
  EXPECT_EQ(rt->input_device_id, "hw:0");
  EXPECT_EQ(rt->input_channel_start, 2);
  EXPECT_FALSE(rt->input_stereo);
}

TEST_F(ProjectTest, AutomationLaneSaveLoad) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  hibiki::AutomationLane lane;
  lane.plugin_idx = 0;
  lane.param_id = 42;
  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip = hibiki::test::MakeAutomationClip(
      {{0.0f, 0.0f}, {4.0f, 1.0f}, {8.0f, 0.5f}});
  tc->start_time_sec = 0.0;
  tc->duration_beats = tc->clip->duration_beats;
  lane.clips.push_back(std::move(tc));
  track->automation_lanes.push_back(std::move(lane));

  // Save/load via snapshot
  auto snapshot = hibiki::CaptureProjectState(state);
  hibiki::ProjectState restored;
  restored.sample_rate = 44100.0;
  ASSERT_THAT(hibiki::ApplyProjectState(restored, snapshot), IsOk());

  ASSERT_EQ(restored.tracks[0]->automation_lanes.size(), 1u);
  auto& rl = restored.tracks[0]->automation_lanes[0];
  EXPECT_EQ(rl.plugin_idx, 0);
  EXPECT_EQ(rl.param_id, 42u);
  ASSERT_EQ(rl.clips.size(), 1u);
  ASSERT_EQ(rl.clips[0]->clip->automation_points.size(), 3);
  EXPECT_FLOAT_EQ(rl.clips[0]->clip->automation_points[0].value(), 0.0f);
  EXPECT_FLOAT_EQ(rl.clips[0]->clip->automation_points[1].value(), 1.0f);
  EXPECT_FLOAT_EQ(rl.clips[0]->clip->automation_points[2].value(), 0.5f);
}

TEST_F(ProjectTest, AddTrackSaveLoadRoundTrip) {
  hibiki::ProjectState state;
  state.bpm = 140.0;
  state.sample_rate = 44100.0;

  hibiki::GetOrCreateTrack(state, 0)->name = "Drums";
  hibiki::GetOrCreateTrack(state, 1)->name = "Bass";
  hibiki::GetOrCreateTrack(state, 2)->name = "Keys";

  std::string tmp = std::tmpnam(nullptr);
  ASSERT_THAT(hibiki::SaveProject(state, tmp), IsOk());

  hibiki::ProjectState loaded;
  loaded.sample_rate = 44100.0;
  ASSERT_THAT(hibiki::LoadProject(loaded, tmp), IsOk());

  EXPECT_DOUBLE_EQ(loaded.bpm, 140.0);
  EXPECT_EQ(loaded.tracks.size(), 3u);
  EXPECT_EQ(loaded.tracks[0]->name, "Drums");
  EXPECT_EQ(loaded.tracks[1]->name, "Bass");
  EXPECT_EQ(loaded.tracks[2]->name, "Keys");
  std::remove(tmp.c_str());
}

TEST_F(ProjectTest, FullProjectUndoRedoSaveLoad) {
  hibiki::HistoryManager history;
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  // Build a multi-track project (no file-backed clips to avoid load failures)
  auto* t0 = hibiki::GetOrCreateTrack(state, 0);
  t0->name = "Piano";
  auto* t1 = hibiki::GetOrCreateTrack(state, 1);
  t1->name = "Strings";

  // Add automation lane to track 1
  hibiki::AutomationLane lane;
  lane.plugin_idx = 0;
  lane.param_id = 7;
  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip = hibiki::test::MakeAutomationClip({{0.0f, 0.5f}, {4.0f, 1.0f}});
  tc->start_time_sec = 0.0;
  tc->duration_beats = tc->clip->duration_beats;
  lane.clips.push_back(std::move(tc));
  t1->automation_lanes.push_back(std::move(lane));

  // Push initial state
  history.pushState(hibiki::CaptureProjectState(state));

  // Modify: change BPM and rename
  state.bpm = 140.0;
  state.tracks[0]->name = "Grand Piano";
  history.pushState(hibiki::CaptureProjectState(state));

  // Further modify: delete track 1
  state.tracks.erase(1);

  // Undo: track 1 restored, BPM=140
  ASSERT_TRUE(hibiki::test::UndoOnce(history, state));
  EXPECT_EQ(state.tracks.size(), 2u);
  EXPECT_DOUBLE_EQ(state.bpm, 140.0);
  EXPECT_EQ(state.tracks[0]->name, "Grand Piano");

  // Undo again: BPM=120, original name
  ASSERT_TRUE(hibiki::test::UndoOnce(history, state));
  EXPECT_DOUBLE_EQ(state.bpm, 120.0);
  EXPECT_EQ(state.tracks[0]->name, "Piano");

  // Redo: BPM=140
  ASSERT_TRUE(hibiki::test::RedoOnce(history, state));
  EXPECT_DOUBLE_EQ(state.bpm, 140.0);

  // Save current state
  std::string tmp = std::tmpnam(nullptr);
  ASSERT_THAT(hibiki::SaveProject(state, tmp), IsOk());

  // Load into fresh state
  hibiki::ProjectState loaded;
  loaded.sample_rate = 44100.0;
  ASSERT_THAT(hibiki::LoadProject(loaded, tmp), IsOk());
  EXPECT_DOUBLE_EQ(loaded.bpm, 140.0);
  EXPECT_EQ(loaded.tracks.size(), 2u);
  EXPECT_EQ(loaded.tracks[0]->name, "Grand Piano");
  // Automation lane should be preserved
  EXPECT_EQ(loaded.tracks[1]->automation_lanes.size(), 1u);
  std::remove(tmp.c_str());
}

// ── Automation-Based Clip Operations ────────────────────────────────
// NOTE: Timeline clips (MIDI/audio) reload from file path during proto
// round-trip, so in-memory edits don't survive undo/redo. Only automation
// clips fully round-trip their data. These tests exercise clip operations
// (remove, copy, move, resize) through automation lanes.

TEST_F(ProjectTest, AutomationClipRemoveUndoRedo) {
  hibiki::HistoryManager history;
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  hibiki::AutomationLane lane;
  lane.plugin_idx = 0;
  lane.param_id = 1;
  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip = hibiki::test::MakeAutomationClip({{0.0f, 0.5f}});
  tc->start_time_sec = 0.0;
  tc->duration_beats = 4.0;
  lane.clips.push_back(std::move(tc));
  track->automation_lanes.push_back(std::move(lane));
  ASSERT_EQ(track->automation_lanes[0].clips.size(), 1u);

  // Push, remove the clip
  history.pushState(hibiki::CaptureProjectState(state));
  track->automation_lanes[0].clips.erase(
      track->automation_lanes[0].clips.begin());
  ASSERT_EQ(track->automation_lanes[0].clips.size(), 0u);

  // Undo: clip restored
  ASSERT_TRUE(hibiki::test::UndoOnce(history, state));
  EXPECT_EQ(state.tracks[0]->automation_lanes[0].clips.size(), 1u);

  // Redo: clip removed again
  ASSERT_TRUE(hibiki::test::RedoOnce(history, state));
  EXPECT_EQ(state.tracks[0]->automation_lanes[0].clips.size(), 0u);
}

TEST_F(ProjectTest, TimelineClipCopyUndoRedo) {
  hibiki::HistoryManager history;
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  hibiki::AutomationLane lane;
  lane.plugin_idx = 0;
  lane.param_id = 1;
  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip = hibiki::test::MakeAutomationClip({{0.0f, 0.5f}, {4.0f, 1.0f}});
  tc->start_time_sec = 0.0;
  tc->duration_beats = 4.0;
  lane.clips.push_back(std::move(tc));
  track->automation_lanes.push_back(std::move(lane));
  ASSERT_EQ(track->automation_lanes[0].clips.size(), 1u);

  // Push, copy clip
  history.pushState(hibiki::CaptureProjectState(state));
  auto copy = std::make_unique<hibiki::TimelineClip>();
  copy->clip = hibiki::test::MakeAutomationClip({{0.0f, 0.5f}, {4.0f, 1.0f}});
  copy->start_time_sec = 4.0;
  copy->duration_beats = 4.0;
  track->automation_lanes[0].clips.push_back(std::move(copy));
  ASSERT_EQ(track->automation_lanes[0].clips.size(), 2u);

  // Undo: back to 1 clip
  ASSERT_TRUE(hibiki::test::UndoOnce(history, state));
  EXPECT_EQ(state.tracks[0]->automation_lanes[0].clips.size(), 1u);

  // Redo: 2 clips
  ASSERT_TRUE(hibiki::test::RedoOnce(history, state));
  EXPECT_EQ(state.tracks[0]->automation_lanes[0].clips.size(), 2u);
}

// ── Automation Clip Lifecycle ───────────────────────────────────────

TEST_F(ProjectTest, AutomationLaneAddRemoveUndoRedo) {
  hibiki::HistoryManager history;
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  ASSERT_EQ(track->automation_lanes.size(), 0u);

  // Push, add lane
  history.pushState(hibiki::CaptureProjectState(state));
  hibiki::AutomationLane lane;
  lane.plugin_idx = 0;
  lane.param_id = 7;
  track->automation_lanes.push_back(std::move(lane));
  ASSERT_EQ(track->automation_lanes.size(), 1u);

  // Undo: lane removed
  ASSERT_TRUE(hibiki::test::UndoOnce(history, state));
  EXPECT_EQ(state.tracks[0]->automation_lanes.size(), 0u);

  // Redo: lane restored
  ASSERT_TRUE(hibiki::test::RedoOnce(history, state));
  EXPECT_EQ(state.tracks[0]->automation_lanes.size(), 1u);
  EXPECT_EQ(state.tracks[0]->automation_lanes[0].param_id, 7u);
}

TEST_F(ProjectTest, AutomationClipMoveUndoRedo) {
  hibiki::HistoryManager history;
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  hibiki::AutomationLane lane;
  lane.plugin_idx = 0;
  lane.param_id = 1;
  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip = hibiki::test::MakeAutomationClip({{0.0f, 0.0f}});
  tc->start_time_sec = 0.0;
  tc->duration_beats = 4.0;
  lane.clips.push_back(std::move(tc));
  track->automation_lanes.push_back(std::move(lane));

  // Push, move clip
  history.pushState(hibiki::CaptureProjectState(state));
  track->automation_lanes[0].clips[0]->start_time_sec = 10.0;

  // Undo: position reverts
  ASSERT_TRUE(hibiki::test::UndoOnce(history, state));
  EXPECT_DOUBLE_EQ(
      state.tracks[0]->automation_lanes[0].clips[0]->start_time_sec, 0.0);

  // Redo: position forward
  ASSERT_TRUE(hibiki::test::RedoOnce(history, state));
  EXPECT_DOUBLE_EQ(
      state.tracks[0]->automation_lanes[0].clips[0]->start_time_sec, 10.0);
}

TEST_F(ProjectTest, AutomationClipResizeUndoRedo) {
  hibiki::HistoryManager history;
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  hibiki::AutomationLane lane;
  lane.plugin_idx = 0;
  lane.param_id = 2;
  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip = hibiki::test::MakeAutomationClip({{0.0f, 0.5f}});
  tc->start_time_sec = 0.0;
  tc->duration_beats = 4.0;
  tc->clip->duration_beats = 4.0;
  lane.clips.push_back(std::move(tc));
  track->automation_lanes.push_back(std::move(lane));

  // Push, resize
  history.pushState(hibiki::CaptureProjectState(state));
  track->automation_lanes[0].clips[0]->duration_beats = 16.0;
  track->automation_lanes[0].clips[0]->clip->duration_beats = 16.0;

  // Undo: size reverts
  ASSERT_TRUE(hibiki::test::UndoOnce(history, state));
  EXPECT_DOUBLE_EQ(
      state.tracks[0]->automation_lanes[0].clips[0]->duration_beats, 4.0);

  // Redo: expanded again
  ASSERT_TRUE(hibiki::test::RedoOnce(history, state));
  EXPECT_DOUBLE_EQ(
      state.tracks[0]->automation_lanes[0].clips[0]->duration_beats, 16.0);
}

TEST_F(ProjectTest, AutomationUpdatePointsUndoRedo) {
  hibiki::HistoryManager history;
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  hibiki::AutomationLane lane;
  lane.plugin_idx = 0;
  lane.param_id = 1;
  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip = hibiki::test::MakeAutomationClip({{0.0f, 0.0f}, {4.0f, 1.0f}});
  tc->start_time_sec = 0.0;
  tc->duration_beats = 4.0;
  lane.clips.push_back(std::move(tc));
  track->automation_lanes.push_back(std::move(lane));

  // Push, replace all points with a different set
  history.pushState(hibiki::CaptureProjectState(state));
  auto& pts = track->automation_lanes[0].clips[0]->clip->automation_points;
  pts.clear();
  pb::core::AutomationPoint p;
  p.set_time_beats(0.0f);
  p.set_value(0.5f);
  pts.push_back(p);

  // Undo: 2 points restored
  ASSERT_TRUE(hibiki::test::UndoOnce(history, state));
  EXPECT_EQ(state.tracks[0]
                ->automation_lanes[0]
                .clips[0]
                ->clip->automation_points.size(),
            2u);

  // Redo: back to 1 point
  ASSERT_TRUE(hibiki::test::RedoOnce(history, state));
  EXPECT_EQ(state.tracks[0]
                ->automation_lanes[0]
                .clips[0]
                ->clip->automation_points.size(),
            1u);
}

// ── Project-Level State ──────────────────────────────────────────────

TEST_F(ProjectTest, BpmUndoRedoRoundTrip) {
  hibiki::HistoryManager history;
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  history.pushState(hibiki::CaptureProjectState(state));
  state.bpm = 180.0;

  ASSERT_TRUE(hibiki::test::UndoOnce(history, state));
  EXPECT_DOUBLE_EQ(state.bpm, 120.0);

  ASSERT_TRUE(hibiki::test::RedoOnce(history, state));
  EXPECT_DOUBLE_EQ(state.bpm, 180.0);
}

TEST_F(ProjectTest, PlayheadSaveLoadRoundTrip) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;
  state.playhead_pos_sec = 42.5;

  auto data = hibiki::CaptureProjectState(state);
  hibiki::ProjectState restored;
  restored.sample_rate = 44100.0;
  ASSERT_THAT(hibiki::ApplyProjectState(restored, data), IsOk());
  EXPECT_DOUBLE_EQ(restored.playhead_pos_sec, 42.5);
}

TEST_F(ProjectTest, TrackInputDeviceSaveLoad) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  track->name = "Guitar";
  track->record_armed = true;
  track->input_device_id = "hw:1,0";
  track->input_channel_start = 2;
  track->input_stereo = true;

  auto data = hibiki::CaptureProjectState(state);
  hibiki::ProjectState restored;
  restored.sample_rate = 44100.0;
  ASSERT_THAT(hibiki::ApplyProjectState(restored, data), IsOk());

  ASSERT_EQ(restored.tracks.size(), 1u);
  auto* rt = restored.tracks[0].get();
  EXPECT_EQ(rt->name, "Guitar");
  EXPECT_TRUE(rt->record_armed);
  EXPECT_EQ(rt->input_device_id, "hw:1,0");
  EXPECT_EQ(rt->input_channel_start, 2);
  EXPECT_TRUE(rt->input_stereo);
}

// ── Mixer State Serialization Tests ─────────────────────────────────
// Volume/pan/mute/solo/bypass survive undo/redo snapshots and save/load.

TEST_F(ProjectTest, MixerStateSerializedInSnapshot) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  track->volume = 0.5f;
  track->pan = -0.3f;
  track->muted = true;
  track->soloed = true;
  track->plugin_bypass[1] = true;

  auto data = hibiki::CaptureProjectState(state);
  hibiki::ProjectState restored;
  restored.sample_rate = 44100.0;
  ASSERT_THAT(hibiki::ApplyProjectState(restored, data), IsOk());

  auto* rt = restored.tracks[0].get();
  EXPECT_FLOAT_EQ(rt->volume, 0.5f);
  EXPECT_FLOAT_EQ(rt->pan, -0.3f);
  EXPECT_TRUE(rt->muted);
  EXPECT_TRUE(rt->soloed);
  EXPECT_TRUE(rt->plugin_bypass[1]);
}

TEST_F(ProjectTest, LegacyProjectWithoutOptionalVolumePreservesDefault) {
  hibiki::pb::core::Project proto;
  proto.set_bpm(125.0);
  auto* ts = proto.add_tracks();
  ts->set_track_index(0);
  ts->set_name("Legacy Track");
  std::string str;
  ASSERT_TRUE(proto.SerializeToString(&str));
  std::vector<uint8_t> data(str.begin(), str.end());

  hibiki::ProjectState restored;
  restored.sample_rate = 44100.0;
  ASSERT_THAT(hibiki::ApplyProjectState(restored, data), IsOk());

  ASSERT_NE(restored.tracks.find(0), restored.tracks.end());
  auto* rt = restored.tracks[0].get();
  EXPECT_FLOAT_EQ(rt->volume, 0.31623f);
  EXPECT_FLOAT_EQ(rt->pan, 0.0f);
  EXPECT_FALSE(rt->muted);
  EXPECT_FALSE(rt->soloed);
}

TEST_F(ProjectTest, AutomationLaneFullRoundTrip) {
  // Verify all automation lane fields survive: plugin_idx, param_id,
  // clip count, clip start_time_sec, clip duration_beats, and all points.
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  hibiki::AutomationLane lane;
  lane.plugin_idx = 2;
  lane.param_id = 42;
  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip = hibiki::test::MakeAutomationClip(
      {{0.0f, 0.0f}, {2.0f, 0.75f}, {4.0f, 1.0f}});
  // Set tension on point 1
  tc->clip->automation_points[1].set_tension(0.5f);
  tc->start_time_sec = 3.0;
  tc->duration_beats = 8.0;
  tc->clip->duration_beats = 8.0;
  lane.clips.push_back(std::move(tc));
  track->automation_lanes.push_back(std::move(lane));

  auto data = hibiki::CaptureProjectState(state);
  hibiki::ProjectState restored;
  restored.sample_rate = 44100.0;
  ASSERT_THAT(hibiki::ApplyProjectState(restored, data), IsOk());

  ASSERT_EQ(restored.tracks[0]->automation_lanes.size(), 1u);
  auto& rl = restored.tracks[0]->automation_lanes[0];
  EXPECT_EQ(rl.plugin_idx, 2);
  EXPECT_EQ(rl.param_id, 42u);
  ASSERT_EQ(rl.clips.size(), 1u);
  EXPECT_DOUBLE_EQ(rl.clips[0]->start_time_sec, 3.0);
  EXPECT_DOUBLE_EQ(rl.clips[0]->duration_beats, 8.0);
  ASSERT_EQ(rl.clips[0]->clip->automation_points.size(), 3u);
  EXPECT_FLOAT_EQ(rl.clips[0]->clip->automation_points[0].value(), 0.0f);
  EXPECT_FLOAT_EQ(rl.clips[0]->clip->automation_points[1].value(), 0.75f);
  EXPECT_FLOAT_EQ(rl.clips[0]->clip->automation_points[1].tension(), 0.5f);
  EXPECT_FLOAT_EQ(rl.clips[0]->clip->automation_points[2].value(), 1.0f);
}

// ── File-Backed Timeline Clip Operations ─────────────────────────────
// These tests use real MIDI/audio files so clips survive proto round-trips
// (LoadTracksFromProto reloads clips from file path).

TEST_F(ProjectTest, TimelineClipAddUndoRedo) {
  hibiki::HistoryManager history;
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  std::string mid = hibiki::find_test_file("testdata/test.mid");

  // Push initial (empty), add clip
  history.pushState(hibiki::CaptureProjectState(state));
  track->AddTimelineClip(mid, 2.0, state.bpm);
  ASSERT_EQ(track->timeline_clips.size(), 1u);
  EXPECT_FLOAT_EQ(track->timeline_clips[0]->start_time_sec, 2.0f);

  // Undo: clip removed
  ASSERT_TRUE(hibiki::test::UndoOnce(history, state));
  EXPECT_EQ(state.tracks[0]->timeline_clips.size(), 0u);

  // Redo: clip re-added (reloaded from path)
  ASSERT_TRUE(hibiki::test::RedoOnce(history, state));
  ASSERT_EQ(state.tracks[0]->timeline_clips.size(), 1u);
  EXPECT_FLOAT_EQ(state.tracks[0]->timeline_clips[0]->start_time_sec, 2.0f);
}

TEST_F(ProjectTest, TimelineClipMoveUndoRedo) {
  hibiki::HistoryManager history;
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  std::string mid = hibiki::find_test_file("testdata/test.mid");
  track->AddTimelineClip(mid, 1.0, state.bpm);

  // Push, move clip
  history.pushState(hibiki::CaptureProjectState(state));
  track->timeline_clips[0]->start_time_sec = 5.0;

  // Undo: back to 1.0
  ASSERT_TRUE(hibiki::test::UndoOnce(history, state));
  EXPECT_FLOAT_EQ(state.tracks[0]->timeline_clips[0]->start_time_sec, 1.0f);

  // Redo: back to 5.0
  ASSERT_TRUE(hibiki::test::RedoOnce(history, state));
  EXPECT_FLOAT_EQ(state.tracks[0]->timeline_clips[0]->start_time_sec, 5.0f);
}

TEST_F(ProjectTest, TimelineClipResizeUndoRedo) {
  hibiki::HistoryManager history;
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  std::string mid = hibiki::find_test_file("testdata/test.mid");
  track->AddTimelineClip(mid, 0.0, state.bpm);
  double original_dur = track->timeline_clips[0]->duration_beats;
  ASSERT_GT(original_dur, 0.0);

  // Push, resize clip
  history.pushState(hibiki::CaptureProjectState(state));
  track->timeline_clips[0]->duration_beats = 16.0;

  // Undo: duration back to original (file-determined)
  ASSERT_TRUE(hibiki::test::UndoOnce(history, state));
  // After undo, clip reloads from file — duration_beats comes from file
  EXPECT_GT(state.tracks[0]->timeline_clips[0]->duration_beats, 0.0);

  // Redo: back to 16.0 — but since proto doesn't persist timeline
  // duration_beats directly, this round-trips the file's own duration.
  // This documents a known limitation.
  ASSERT_TRUE(hibiki::test::RedoOnce(history, state));
}

TEST_F(ProjectTest, TimelineClipTrimUndoRedo) {
  hibiki::HistoryManager history;
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  std::string mid = hibiki::find_test_file("testdata/test.mid");
  track->AddTimelineClip(mid, 0.0, state.bpm);
  EXPECT_DOUBLE_EQ(track->timeline_clips[0]->trim_start_beats, 0.0);

  // Push, set trim
  history.pushState(hibiki::CaptureProjectState(state));
  track->timeline_clips[0]->trim_start_beats = 2.5;

  // Undo: trim back to 0.0
  ASSERT_TRUE(hibiki::test::UndoOnce(history, state));
  EXPECT_DOUBLE_EQ(state.tracks[0]->timeline_clips[0]->trim_start_beats, 0.0);

  // Redo: trim back to 2.5
  ASSERT_TRUE(hibiki::test::RedoOnce(history, state));
  EXPECT_DOUBLE_EQ(state.tracks[0]->timeline_clips[0]->trim_start_beats, 2.5);
}

TEST_F(ProjectTest, TimelineClipDeleteUndoRedo) {
  hibiki::HistoryManager history;
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  std::string mid = hibiki::find_test_file("testdata/test.mid");
  track->AddTimelineClip(mid, 1.0, state.bpm);
  ASSERT_EQ(track->timeline_clips.size(), 1u);

  // Push, delete clip
  history.pushState(hibiki::CaptureProjectState(state));
  track->RemoveTimelineClip(0);
  ASSERT_EQ(track->timeline_clips.size(), 0u);

  // Undo: clip restored
  ASSERT_TRUE(hibiki::test::UndoOnce(history, state));
  ASSERT_EQ(state.tracks[0]->timeline_clips.size(), 1u);
  EXPECT_FLOAT_EQ(state.tracks[0]->timeline_clips[0]->start_time_sec, 1.0f);

  // Redo: clip deleted again
  ASSERT_TRUE(hibiki::test::RedoOnce(history, state));
  EXPECT_EQ(state.tracks[0]->timeline_clips.size(), 0u);
}

TEST_F(ProjectTest, TimelineClipLoopUndoRedo) {
  hibiki::HistoryManager history;
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  std::string mid = hibiki::find_test_file("testdata/test.mid");
  track->AddTimelineClip(mid, 0.0, state.bpm);
  EXPECT_FALSE(track->timeline_clips[0]->clip->is_loop);

  // Push, enable loop
  history.pushState(hibiki::CaptureProjectState(state));
  track->timeline_clips[0]->clip->is_loop = true;
  track->timeline_clips[0]->loop_interval_beats = 4.0;

  // Undo: loop disabled
  ASSERT_TRUE(hibiki::test::UndoOnce(history, state));
  EXPECT_FALSE(state.tracks[0]->timeline_clips[0]->clip->is_loop);
  EXPECT_DOUBLE_EQ(state.tracks[0]->timeline_clips[0]->loop_interval_beats,
                   0.0);

  // Redo: loop re-enabled
  ASSERT_TRUE(hibiki::test::RedoOnce(history, state));
  EXPECT_TRUE(state.tracks[0]->timeline_clips[0]->clip->is_loop);
  EXPECT_DOUBLE_EQ(state.tracks[0]->timeline_clips[0]->loop_interval_beats,
                   4.0);
}

TEST_F(ProjectTest, TimelineClipCopyFileBackedUndoRedo) {
  hibiki::HistoryManager history;
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  std::string mid = hibiki::find_test_file("testdata/test.mid");
  track->AddTimelineClip(mid, 0.0, state.bpm);
  ASSERT_EQ(track->timeline_clips.size(), 1u);

  // Push, add a copy by duplicating the clip
  history.pushState(hibiki::CaptureProjectState(state));
  auto& src = track->timeline_clips[0];
  auto copy = std::make_unique<hibiki::TimelineClip>();
  copy->clip = std::make_unique<hibiki::Clip>();
  copy->clip->path = src->clip->path;
  copy->clip->type = src->clip->type;
  copy->clip->midi_events = src->clip->midi_events;
  copy->clip->duration_beats = src->clip->duration_beats;
  copy->clip->duration_sec = src->clip->duration_sec;
  copy->start_time_sec = 4.0;
  copy->duration_beats = src->duration_beats;
  track->timeline_clips.push_back(std::move(copy));
  ASSERT_EQ(track->timeline_clips.size(), 2u);

  // Undo: back to 1 clip
  ASSERT_TRUE(hibiki::test::UndoOnce(history, state));
  EXPECT_EQ(state.tracks[0]->timeline_clips.size(), 1u);

  // Redo: back to 2 clips
  ASSERT_TRUE(hibiki::test::RedoOnce(history, state));
  EXPECT_EQ(state.tracks[0]->timeline_clips.size(), 2u);
}

TEST_F(ProjectTest, TimelineClipCrossTrackMoveUndoRedo) {
  hibiki::HistoryManager history;
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track0 = hibiki::GetOrCreateTrack(state, 0);
  auto* track1 = hibiki::GetOrCreateTrack(state, 1);
  std::string mid = hibiki::find_test_file("testdata/test.mid");
  track0->AddTimelineClip(mid, 1.0, state.bpm);
  ASSERT_EQ(track0->timeline_clips.size(), 1u);
  ASSERT_EQ(track1->timeline_clips.size(), 0u);

  // Push, move clip from track 0 to track 1
  history.pushState(hibiki::CaptureProjectState(state));
  auto tc = std::move(track0->timeline_clips[0]);
  track0->timeline_clips.erase(track0->timeline_clips.begin());
  tc->start_time_sec = 3.0;
  track1->timeline_clips.push_back(std::move(tc));

  EXPECT_EQ(track0->timeline_clips.size(), 0u);
  EXPECT_EQ(track1->timeline_clips.size(), 1u);

  // Undo: clip back on track 0
  ASSERT_TRUE(hibiki::test::UndoOnce(history, state));
  EXPECT_EQ(state.tracks[0]->timeline_clips.size(), 1u);
  EXPECT_EQ(state.tracks[1]->timeline_clips.size(), 0u);
  EXPECT_FLOAT_EQ(state.tracks[0]->timeline_clips[0]->start_time_sec, 1.0f);

  // Redo: clip on track 1
  ASSERT_TRUE(hibiki::test::RedoOnce(history, state));
  EXPECT_EQ(state.tracks[0]->timeline_clips.size(), 0u);
  EXPECT_EQ(state.tracks[1]->timeline_clips.size(), 1u);
}

TEST_F(ProjectTest, TimelineClipSaveLoadRoundTrip) {
  hibiki::ProjectState state;
  state.bpm = 140.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  std::string mid = hibiki::find_test_file("testdata/test.mid");
  track->AddTimelineClip(mid, 2.0, state.bpm);
  auto& tc = track->timeline_clips[0];
  tc->trim_start_beats = 1.5;
  tc->clip->is_loop = true;
  tc->loop_interval_beats = 4.0;

  // Save / load
  std::string tmp = std::tmpnam(nullptr);
  ASSERT_THAT(hibiki::SaveProject(state, tmp), IsOk());

  hibiki::ProjectState restored;
  restored.sample_rate = 44100.0;
  ASSERT_THAT(hibiki::LoadProject(restored, tmp), IsOk());

  // Verify all fields round-tripped
  ASSERT_EQ(restored.tracks[0]->timeline_clips.size(), 1u);
  auto& rtc = restored.tracks[0]->timeline_clips[0];
  ASSERT_NE(rtc->clip, nullptr);
  EXPECT_FLOAT_EQ(rtc->start_time_sec, 2.0f);
  EXPECT_DOUBLE_EQ(rtc->trim_start_beats, 1.5);
  EXPECT_TRUE(rtc->clip->is_loop);
  EXPECT_DOUBLE_EQ(rtc->loop_interval_beats, 4.0);
  EXPECT_EQ(rtc->clip->type, hibiki::Clip::Type::MIDI);

  restored.tracks.clear();
  std::remove(tmp.c_str());
}

TEST_F(ProjectTest, AudioClipSaveLoadRoundTrip) {
  hibiki::ProjectState state;
  state.bpm = 140.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  std::string wav = hibiki::find_test_file("testdata/bb140.wav");
  track->AddTimelineClip(wav, 0.0, state.bpm, 0, state.sample_rate);
  ASSERT_EQ(track->timeline_clips.size(), 1u);
  auto& tc = track->timeline_clips[0];
  ASSERT_NE(tc->clip, nullptr);
  EXPECT_EQ(tc->clip->type, hibiki::Clip::Type::AUDIO);

  // Save / load
  std::string tmp = std::tmpnam(nullptr);
  ASSERT_THAT(hibiki::SaveProject(state, tmp), IsOk());

  hibiki::ProjectState restored;
  restored.sample_rate = 44100.0;
  ASSERT_THAT(hibiki::LoadProject(restored, tmp), IsOk());

  ASSERT_EQ(restored.tracks[0]->timeline_clips.size(), 1u);
  auto& rtc = restored.tracks[0]->timeline_clips[0];
  ASSERT_NE(rtc->clip, nullptr);
  EXPECT_EQ(rtc->clip->type, hibiki::Clip::Type::AUDIO);
  EXPECT_FLOAT_EQ(rtc->start_time_sec, 0.0f);
  EXPECT_GT(rtc->clip->audio_data.size(), 0u);

  restored.tracks.clear();
  std::remove(tmp.c_str());
}

// ── Plugin/Device Operations ────────────────────────────────────────

TEST_F(ProjectTest, PluginAddSaveLoadRoundTrip) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  std::string dexed_path = GetDexedPath();
  auto result = track->LoadPlugin(dexed_path, 0, state.sample_rate);
  ASSERT_GE(result.index, 0) << "Failed to load Dexed plugin";

  std::string tmp = std::tmpnam(nullptr);
  ASSERT_THAT(hibiki::SaveProject(state, tmp), IsOk());

  // Clear and reload — plugins are saved by path, so they reload
  state.tracks.clear();
  ASSERT_THAT(hibiki::LoadProject(state, tmp), IsOk());

  ASSERT_EQ(state.tracks[0]->plugins.size(), 1u);
  EXPECT_EQ(state.tracks[0]->plugins[0]->getPath(), dexed_path);

  state.tracks.clear();
  std::remove(tmp.c_str());
}

TEST_F(ProjectTest, PluginStateSaveLoadRoundTrip) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  std::string dexed_path = GetDexedPath();
  auto result = track->LoadPlugin(dexed_path, 0, state.sample_rate);
  ASSERT_GE(result.index, 0) << "Failed to load Dexed plugin";
  auto* plugin = track->plugins[result.index].get();

  // Get a parameter and change it so the state changes from default
  VstParamInfo param_info;
  ASSERT_TRUE(plugin->getParameterInfo(0, param_info));
  uint32_t param_id = param_info.id;
  double original_val = plugin->getParameterValue(param_id);
  double target_val = original_val > 0.5 ? 0.1 : 0.9;
  plugin->setParameterValue(param_id, target_val);

  std::vector<uint8_t> modified_state;
  ASSERT_TRUE(plugin->getState(modified_state)) << "getState returned false";
  ASSERT_FALSE(modified_state.empty()) << "getState returned empty vector";

  // Save project to a temp file
  std::string tmp = std::tmpnam(nullptr);
  ASSERT_THAT(hibiki::SaveProject(state, tmp), IsOk());

  // Verify that the serialized protobuf contains the state bytes, then clear
  // parameter mappings to force verification of setState.
  {
    std::ifstream ifs(tmp, std::ios::binary);
    hibiki::pb::core::Project project_proto;
    ASSERT_TRUE(project_proto.ParseFromIstream(&ifs))
        << "Failed to parse project proto";
    ifs.close();

    ASSERT_EQ(project_proto.tracks_size(), 1);
    ASSERT_EQ(project_proto.tracks(0).plugins_size(), 1);
    EXPECT_FALSE(project_proto.tracks(0).plugins(0).state().empty())
        << "Plugin state was not written to protobuf";

    // Clear the params to force setState to do the restoration work
    project_proto.mutable_tracks(0)->mutable_plugins(0)->clear_params();

    std::ofstream ofs(tmp, std::ios::binary);
    ASSERT_TRUE(project_proto.SerializeToOstream(&ofs));
    ofs.close();
  }

  // Load project and verify that the reloaded plugin's parameter value matches
  // target_val, which means the state was successfully loaded and restored.
  state.tracks.clear();
  ASSERT_THAT(hibiki::LoadProject(state, tmp), IsOk());

  ASSERT_EQ(state.tracks[0]->plugins.size(), 1u);
  auto* reloaded_plugin = state.tracks[0]->plugins[0].get();
  EXPECT_NEAR(reloaded_plugin->getParameterValue(param_id), target_val, 1e-6)
      << "Parameter value was not restored via setState (since params list was "
         "cleared)";

  state.tracks.clear();
  std::remove(tmp.c_str());
}

TEST_F(ProjectTest, MockPluginStateRoundTrip) {
  // Dynamically register mock plugin for this test
  hibiki::registerTestBuiltinPlugin(MockPlugin::kPath, [](const std::string&) {
    return std::make_unique<MockPlugin>();
  });

  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  auto result =
      track->LoadPlugin("builtin://mock_plugin", 0, state.sample_rate);
  ASSERT_GE(result.index, 0);
  auto* plugin = dynamic_cast<MockPlugin*>(track->plugins[result.index].get());
  ASSERT_NE(plugin, nullptr);

  // Set mock-specific state
  std::vector<uint8_t> new_mock_data = {9, 8, 7, 6, 5};
  plugin->setInternalMockData(new_mock_data);
  plugin->setParameterValue(0, 0.25);

  // Save project
  std::string tmp = std::tmpnam(nullptr);
  ASSERT_THAT(hibiki::SaveProject(state, tmp), IsOk());

  // Load project
  state.tracks.clear();
  ASSERT_THAT(hibiki::LoadProject(state, tmp), IsOk());

  ASSERT_EQ(state.tracks[0]->plugins.size(), 1u);
  auto* reloaded_plugin =
      dynamic_cast<MockPlugin*>(state.tracks[0]->plugins[0].get());
  ASSERT_NE(reloaded_plugin, nullptr);

  // Verify state and parameter values are restored
  EXPECT_EQ(reloaded_plugin->getInternalMockData(), new_mock_data);
  EXPECT_NEAR(reloaded_plugin->getParameterValue(0), 0.25, 1e-6);

  state.tracks.clear();
  std::remove(tmp.c_str());
}

TEST_F(ProjectTest, PluginRemoveSaveLoadRoundTrip) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  std::string dexed_path = GetDexedPath();
  auto result = track->LoadPlugin(dexed_path, 0, state.sample_rate);
  ASSERT_GE(result.index, 0);
  ASSERT_EQ(track->plugins.size(), 1u);

  // Remove the plugin
  auto displaced = track->RemovePlugin(0);
  EXPECT_NE(displaced, nullptr);
  EXPECT_EQ(track->plugins.size(), 0u);

  // Save / load — track should have no plugins
  std::string tmp = std::tmpnam(nullptr);
  ASSERT_THAT(hibiki::SaveProject(state, tmp), IsOk());

  state.tracks.clear();
  ASSERT_THAT(hibiki::LoadProject(state, tmp), IsOk());
  EXPECT_EQ(state.tracks[0]->plugins.size(), 0u);

  state.tracks.clear();
  std::remove(tmp.c_str());
}

TEST_F(ProjectTest, BounceTrackClipWithMidiClip) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  std::string dexed_path = GetDexedPath();
  int pidx = track->LoadPlugin(dexed_path, 0, state.sample_rate).index;
  ASSERT_GE(pidx, 0) << "Failed to load Dexed plugin";

  // Create an in-memory MIDI clip (no file path, like piano roll editing)
  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip = std::make_unique<hibiki::Clip>();
  tc->clip->type = hibiki::Clip::Type::MIDI;
  tc->start_time_sec = 0.0;
  tc->duration_beats = 4.0;  // 4 beats = 2 sec at 120bpm
  tc->duration_sec = 2.0;
  // Add some MIDI notes
  hibiki::MidiEvent noteOn;
  noteOn.beats = 0.0;
  noteOn.note = 60;
  noteOn.velocity = 100;
  noteOn.type = 0x90;  // note on
  noteOn.channel = 0;
  tc->clip->midi_events.push_back(noteOn);
  hibiki::MidiEvent noteOff;
  noteOff.beats = 1.0;
  noteOff.note = 60;
  noteOff.velocity = 0;
  noteOff.type = 0x80;  // note off
  noteOff.channel = 0;
  tc->clip->midi_events.push_back(noteOff);
  track->timeline_clips.push_back(std::move(tc));

  // Deep-copy timeline clips (same procedure as handler)
  std::vector<std::unique_ptr<hibiki::TimelineClip>> clips_copy;
  for (const auto& src : track->timeline_clips) {
    if (!src || !src->clip) continue;
    auto copy = std::make_unique<hibiki::TimelineClip>();
    copy->start_time_sec = src->start_time_sec;
    copy->duration_sec = src->duration_sec;
    copy->duration_beats = src->duration_beats;
    copy->trim_start_beats = src->trim_start_beats;
    copy->alias_source = src->alias_source;
    copy->loop_interval_beats = src->loop_interval_beats;
    copy->fade_in_sec = src->fade_in_sec;
    copy->fade_out_sec = src->fade_out_sec;
    copy->muted = src->muted;
    copy->clip = std::make_unique<hibiki::Clip>();
    *copy->clip = *src->clip;
    clips_copy.push_back(std::move(copy));
  }
  ASSERT_EQ(clips_copy.size(), 1u);
  ASSERT_EQ(clips_copy[0]->clip->midi_events.size(), 2u)
      << "Deep copy should preserve MIDI events";

  // Capture snapshot (for plugin chain only)
  auto snapshot = hibiki::CaptureProjectState(state);

  std::string tmp_wav = "test_bounce_track_clip.wav";
  bool ok = hibiki::BounceTrackClip(snapshot, state.sample_rate, state.bpm, 0,
                                    clips_copy, 0.0, 2.5, tmp_wav);
  ASSERT_TRUE(ok) << "BounceTrackClip should succeed";

  // Verify output is non-silent
  std::vector<float> audio_data;
  int channels = 0;
  double duration = 0.0;
  auto loaded = hibiki::LoadWav(tmp_wav, audio_data, channels, duration);
  EXPECT_THAT(loaded, IsOk());
  EXPECT_GT(audio_data.size(), 0u) << "Should have written audio";

  float max_amp = 0.0f;
  for (float f : audio_data) {
    if (std::abs(f) > max_amp) max_amp = std::abs(f);
  }
  EXPECT_GT(max_amp, 0.0f) << "BounceTrackClip should produce non-silent "
                              "output from MIDI+instrument";

  state.tracks.clear();
  std::remove(tmp_wav.c_str());
}

TEST_F(ProjectTest, BounceTrackClipWithFades) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);

  // Create a 2-second mono audio clip filled with constant amplitude 1.0
  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip = std::make_unique<hibiki::Clip>();
  tc->clip->type = hibiki::Clip::Type::AUDIO;
  tc->clip->num_channels = 1;
  int total_samples = (int)(2.0 * state.sample_rate);
  tc->clip->audio_data.resize(total_samples, 1.0f);
  tc->clip->duration_sec = 2.0;
  tc->start_time_sec = 0.0;
  tc->duration_sec = 2.0;
  tc->fade_in_sec = 0.5;   // 0.5s fade-in
  tc->fade_out_sec = 0.5;  // 0.5s fade-out
  track->timeline_clips.push_back(std::move(tc));

  // Deep-copy timeline clips
  std::vector<std::unique_ptr<hibiki::TimelineClip>> clips_copy;
  for (const auto& src : track->timeline_clips) {
    if (!src || !src->clip) continue;
    auto copy = std::make_unique<hibiki::TimelineClip>();
    copy->start_time_sec = src->start_time_sec;
    copy->duration_sec = src->duration_sec;
    copy->duration_beats = src->duration_beats;
    copy->trim_start_beats = src->trim_start_beats;
    copy->alias_source = src->alias_source;
    copy->loop_interval_beats = src->loop_interval_beats;
    copy->fade_in_sec = src->fade_in_sec;
    copy->fade_out_sec = src->fade_out_sec;
    copy->muted = src->muted;
    copy->clip = std::make_unique<hibiki::Clip>();
    *copy->clip = *src->clip;
    clips_copy.push_back(std::move(copy));
  }

  auto snapshot = hibiki::CaptureProjectState(state);
  std::string tmp_wav = "test_bounce_fades.wav";
  bool ok = hibiki::BounceTrackClip(snapshot, state.sample_rate, state.bpm, 0,
                                    clips_copy, 0.0, 2.0, tmp_wav);
  ASSERT_TRUE(ok) << "BounceTrackClip should succeed";

  std::vector<float> audio_data;
  int channels = 0;
  double duration = 0.0;
  auto loaded = hibiki::LoadWav(tmp_wav, audio_data, channels, duration);
  EXPECT_THAT(loaded, IsOk());
  EXPECT_EQ(channels, 2);

  // Check fade-in: first 100 samples (L channel at index 0,2,4,...) should be
  // significantly attenuated compared to mid-clip. At t=0, fade gain ~= -30dB
  // ≈ 0.032, so very early samples should be well below 0.5.
  float early_max = 0.0f;
  for (int i = 0; i < 100 && i * 2 < (int)audio_data.size(); ++i) {
    early_max = std::max(early_max, std::abs(audio_data[i * 2]));
  }

  // Check middle: around 1.0 second mark, fade gain should be 1.0
  int mid_start = (int)(1.0 * state.sample_rate);
  float mid_max = 0.0f;
  for (int i = mid_start; i < mid_start + 100 && i * 2 < (int)audio_data.size();
       ++i) {
    mid_max = std::max(mid_max, std::abs(audio_data[i * 2]));
  }

  // Check fade-out: last 100 samples should be attenuated
  int end_start = (int)audio_data.size() / 2 - 100;
  float late_max = 0.0f;
  for (int i = std::max(0, end_start); i * 2 + 1 < (int)audio_data.size();
       ++i) {
    late_max = std::max(late_max, std::abs(audio_data[i * 2]));
  }

  EXPECT_GT(mid_max, 0.5f) << "Mid-clip should be near full amplitude";
  EXPECT_LT(early_max, mid_max * 0.5f)
      << "Fade-in: early samples should be significantly quieter than middle";
  EXPECT_LT(late_max, mid_max * 0.5f)
      << "Fade-out: late samples should be significantly quieter than middle";

  state.tracks.clear();
  std::remove(tmp_wav.c_str());
}

TEST_F(ProjectTest, SequencerSaveLoadAndPatternClipRoundTrip) {
  hibiki::ProjectState state;
  state.bpm = 136.0;
  state.sample_rate = 44100.0;
  state.playback_mode = hibiki::SequencerPlaybackMode::PAT;
  state.swing_amount = 0.5f;
  state.selected_pattern_index = 1;

  hibiki::SequencerChannel ch;
  ch.channel_index = 0;
  ch.name = "DR-8 Kick";
  ch.uri = "builtin://dr8_kick";
  ch.category = "Drums";
  ch.color = 0x00466480;
  ch.mixer_insert = 3;
  ch.volume = 0.85f;
  ch.pan = -0.15f;
  state.sequencer_channels.push_back(ch);

  hibiki::SequencerPattern p0;
  p0.pattern_index = 0;
  p0.name = "Intro";
  p0.length_steps = 16;
  hibiki::SequencerPattern p1;
  p1.pattern_index = 1;
  p1.name = "Drop";
  p1.length_steps = 16;
  hibiki::ChannelPatternStepData cpd;
  cpd.steps[0] = true;
  cpd.steps[1] = true;
  cpd.step_velocities[1] = 0.6f;
  cpd.step_pitches[1] = 0.5f;
  cpd.step_pans[1] = 0.4f;
  cpd.step_shifts[1] = 0.25f;
  hibiki::pb::core::MidiEvent ev;
  ev.set_tick(480);
  ev.set_pitch(67);
  ev.set_duration_ticks(240);
  ev.set_velocity(112);
  cpd.notes.push_back(ev);
  p1.channels[0] = cpd;
  state.sequencer_patterns = {p0, p1};

  auto* t1 = hibiki::GetOrCreateTrack(state, 1);
  t1->AddTimelineClip("pattern://1", 0.0, state.bpm, 4.0);

  auto data = hibiki::CaptureProjectState(state);
  hibiki::ProjectState restored;
  restored.sample_rate = 44100.0;
  ASSERT_THAT(hibiki::ApplyProjectState(restored, data), IsOk());

  EXPECT_EQ(restored.playback_mode, hibiki::SequencerPlaybackMode::PAT);
  EXPECT_FLOAT_EQ(restored.swing_amount, 0.5f);
  EXPECT_EQ(restored.selected_pattern_index, 1);
  ASSERT_EQ(restored.sequencer_channels.size(), 1u);
  EXPECT_EQ(restored.sequencer_channels[0].uri, "builtin://dr8_kick");
  EXPECT_EQ(restored.sequencer_channels[0].mixer_insert, 3);
  ASSERT_EQ(restored.sequencer_patterns.size(), 2u);
  ASSERT_NE(restored.sequencer_patterns[1].channels.find(0),
            restored.sequencer_patterns[1].channels.end());
  EXPECT_TRUE(restored.sequencer_patterns[1].channels[0].steps[1]);
  EXPECT_FLOAT_EQ(restored.sequencer_patterns[1].channels[0].step_shifts[1],
                  0.25f);
  ASSERT_EQ(restored.sequencer_patterns[1].channels[0].notes.size(), 1u);
  EXPECT_EQ(restored.sequencer_patterns[1].channels[0].notes[0].pitch(), 67u);
  ASSERT_EQ(restored.tracks[1]->timeline_clips.size(), 1u);
  EXPECT_EQ(restored.tracks[1]->timeline_clips[0]->pattern_index, 1);
}

TEST_F(ProjectTest, CollectPatternBlockMidiEventsSwingAndWrap) {
  hibiki::SequencerPattern pat;
  pat.pattern_index = 0;
  pat.length_steps = 16;
  hibiki::ChannelPatternStepData ch;
  ch.steps[1] = true;  // Odd 16th step -> affected by Swing!
  ch.step_velocities[1] = 0.9f;
  pat.channels[0] = ch;

  const double bpm = 120.0;  // 0.5s/beat -> 1 step = 0.25 beats = 0.125s
  const float sr = 44100.0f;
  std::vector<hibiki::MidiNoteEvent> events;
  // With swing = 1.0, step 1 fires at 0.25 + 0.5 * 0.25 = 0.375 beats.
  hibiki::CollectPatternBlockMidiEvents(
      pat, /*ch_idx=*/0, /*swing_amount=*/1.0f, /*loop_beats=*/4.0,
      /*win_start_beats=*/0.25, /*block_dur_beats=*/0.25, bpm, sr,
      /*block_size=*/5512, /*wrap_loop=*/true, events);

  bool saw_note_on = false;
  for (const auto& ev : events) {
    if (ev.isNoteOn) {
      saw_note_on = true;
      EXPECT_GT(ev.sampleOffset, 2000)
          << "Swing should delay odd step past start of step 1 window";
    }
  }
  EXPECT_TRUE(saw_note_on);
}

TEST_F(ProjectTest, BounceProjectRendersRoutedGeneratorInPatMode) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;
  state.playback_mode = hibiki::SequencerPlaybackMode::PAT;
  state.selected_pattern_index = 0;

  auto* master = hibiki::GetOrCreateTrack(state, 0);
  master->track_type = hibiki::Track::TrackType::MASTER;
  master->volume = 1.0f;

  auto* insert1 = hibiki::GetOrCreateTrack(state, 1);
  insert1->track_type = hibiki::Track::TrackType::GROUP;
  insert1->output_track_index = 0;
  insert1->volume = 1.0f;

  auto* gen0 = hibiki::GetOrCreateTrack(state, 100);
  gen0->track_type = hibiki::Track::TrackType::NORMAL;
  gen0->output_track_index = 1;
  gen0->volume = 1.0f;
  ASSERT_GE(gen0->LoadPlugin("builtin://3xosc", 0, state.sample_rate).index, 0);

  hibiki::SequencerChannel ch;
  ch.channel_index = 0;
  ch.name = "3x Osc";
  ch.uri = "builtin://3xosc";
  ch.mixer_insert = 1;
  state.sequencer_channels.push_back(ch);

  hibiki::SequencerPattern pat;
  pat.pattern_index = 0;
  pat.length_steps = 16;
  hibiki::ChannelPatternStepData cpd;
  cpd.steps[0] = true;
  cpd.steps[2] = true;
  pat.channels[0] = cpd;
  state.sequencer_patterns.push_back(pat);

  const std::string out_wav = "test_bounce_pat_seq.wav";
  hibiki::BounceProject(state, out_wav);

  std::vector<float> audio;
  int nch = 0;
  double dur = 0.0;
  ASSERT_THAT(hibiki::LoadWav(out_wav, audio, nch, dur), IsOk());
  float peak = 0.0f;
  for (float s : audio) peak = std::max(peak, std::abs(s));
  EXPECT_GT(peak, 0.01f)
      << "Routed generator in PAT mode should produce audible WAV";
  std::remove(out_wav.c_str());
}

TEST_F(ProjectTest, MixerEqStereoSepAndPluginMixRoundTrip) {
  hibiki::ProjectState state;
  state.bpm = 128.0;
  state.sample_rate = 44100.0;

  auto* t1 = hibiki::GetOrCreateTrack(state, 1);
  t1->track_type = hibiki::Track::TrackType::GROUP;
  t1->eq_low = 0.75f;
  t1->eq_mid = 0.25f;
  t1->eq_high = 0.85f;
  t1->stereo_sep = -0.5f;
  ASSERT_GE(t1->LoadPlugin("builtin://eq", 0, state.sample_rate).index, 0);
  t1->plugin_mix[0] = 0.35f;

  auto data = hibiki::CaptureProjectState(state);
  hibiki::ProjectState restored;
  restored.sample_rate = 44100.0;
  ASSERT_THAT(hibiki::ApplyProjectState(restored, data), IsOk());

  ASSERT_NE(restored.tracks.find(1), restored.tracks.end());
  auto* rt = restored.tracks[1].get();
  EXPECT_FLOAT_EQ(rt->eq_low, 0.75f);
  EXPECT_FLOAT_EQ(rt->eq_mid, 0.25f);
  EXPECT_FLOAT_EQ(rt->eq_high, 0.85f);
  EXPECT_FLOAT_EQ(rt->stereo_sep, -0.5f);
  EXPECT_FLOAT_EQ(rt->GetPluginMix(0), 0.35f);
}

TEST_F(ProjectTest, BounceProjectAppliesEqStereoSepAndFxMix) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;
  state.playback_mode = hibiki::SequencerPlaybackMode::PAT;
  state.selected_pattern_index = 0;

  auto* master = hibiki::GetOrCreateTrack(state, 0);
  master->track_type = hibiki::Track::TrackType::MASTER;
  master->volume = 1.0f;

  auto* gen = hibiki::GetOrCreateTrack(state, 100);
  gen->track_type = hibiki::Track::TrackType::NORMAL;
  gen->output_track_index = 0;
  gen->volume = 1.0f;
  gen->pan = 0.0f;
  gen->stereo_sep = -1.0f;  // Merge 100% -> must produce mono L == R!
  ASSERT_GE(gen->LoadPlugin("builtin://3xosc", 0, state.sample_rate).index, 0);
  gen->plugins[0]->setParameterValue(4, 1.0);  // Osc1 Pan hard right (L != R)

  hibiki::SequencerChannel ch;
  ch.channel_index = 0;
  ch.name = "3x Osc";
  ch.uri = "builtin://3xosc";
  ch.mixer_insert = 0;
  state.sequencer_channels.push_back(ch);

  hibiki::SequencerPattern pat;
  pat.pattern_index = 0;
  pat.length_steps = 16;
  hibiki::ChannelPatternStepData cpd;
  cpd.steps[0] = true;
  pat.channels[0] = cpd;
  state.sequencer_patterns.push_back(pat);

  const std::string out_wav = "test_bounce_stereo_merge.wav";
  hibiki::BounceProject(state, out_wav);

  std::vector<float> audio;
  int nch = 0;
  double dur = 0.0;
  ASSERT_THAT(hibiki::LoadWav(out_wav, audio, nch, dur), IsOk());
  ASSERT_EQ(nch, 2);
  float max_diff = 0.0f;
  float peak = 0.0f;
  for (size_t i = 0; i + 1 < audio.size(); i += 2) {
    peak = std::max(peak, std::abs(audio[i]));
    max_diff = std::max(max_diff, std::abs(audio[i] - audio[i + 1]));
  }
  EXPECT_GT(peak, 0.01f);
  EXPECT_LT(max_diff, 1e-4f)
      << "stereo_sep = -1.0f should merge L and R into identical mono signal";
  std::remove(out_wav.c_str());

  // Also verify track->pan applies AFTER stereo_sep (panning mono bus right)
  gen->pan = 0.8f;
  const std::string pan_wav = "test_bounce_post_sep_pan.wav";
  hibiki::BounceProject(state, pan_wav);
  std::vector<float> pan_audio;
  ASSERT_THAT(hibiki::LoadWav(pan_wav, pan_audio, nch, dur), IsOk());
  float peakL = 0.0f, peakR = 0.0f;
  for (size_t i = 0; i + 1 < pan_audio.size(); i += 2) {
    peakL = std::max(peakL, std::abs(pan_audio[i]));
    peakR = std::max(peakR, std::abs(pan_audio[i + 1]));
  }
  EXPECT_GT(peakR, peakL * 2.0f) << "Track pan=0.8 after stereo_sep=-1.0 "
                                    "should pan right in BounceProject";
  std::remove(pan_wav.c_str());
}

TEST_F(ProjectTest, SaveClearLoadAndUndoRedoFullProjectRoundTrip) {
  hibiki::ProjectState state;
  hibiki::HistoryManager history;
  state.bpm = 132.0;
  state.sample_rate = 44100.0;
  state.playback_mode = hibiki::SequencerPlaybackMode::SONG;
  state.swing_amount = 0.25f;

  auto* t1 = hibiki::GetOrCreateTrack(state, 1);
  t1->track_type = hibiki::Track::TrackType::GROUP;
  t1->output_track_index = 0;
  t1->eq_low = 0.7f;
  t1->eq_mid = 0.4f;
  t1->eq_high = 0.8f;
  t1->stereo_sep = 0.3f;
  ASSERT_GE(t1->LoadPlugin("builtin://eq", 0, state.sample_rate).index, 0);
  t1->plugin_mix[0] = 0.65f;

  hibiki::SequencerChannel ch;
  ch.channel_index = 0;
  ch.name = "Bass";
  ch.uri = "builtin://acid_bass";
  ch.mixer_insert = 1;
  state.sequencer_channels.push_back(ch);

  hibiki::SequencerPattern pat;
  pat.pattern_index = 0;
  pat.name = "Pattern 1";
  pat.length_steps = 16;
  hibiki::ChannelPatternStepData cpd;
  cpd.steps[0] = true;
  cpd.steps[8] = true;
  pat.channels[0] = cpd;
  state.sequencer_patterns.push_back(pat);

  const std::string proj_path = "test_phase5_roundtrip.hbk";
  ASSERT_THAT(hibiki::SaveProject(state, proj_path), IsOk());

  // Undoable edit: boost EQ low + add channel, then undo and redo
  history.pushState(hibiki::CaptureProjectState(state));
  t1->eq_low = 0.95f;
  EXPECT_FLOAT_EQ(state.tracks[1]->eq_low, 0.95f);
  ASSERT_TRUE(hibiki::test::UndoOnce(history, state));
  EXPECT_FLOAT_EQ(state.tracks[1]->eq_low, 0.7f);
  ASSERT_TRUE(hibiki::test::RedoOnce(history, state));
  EXPECT_FLOAT_EQ(state.tracks[1]->eq_low, 0.95f);

  // Clear and reload from .hbk file
  hibiki::ProjectState loaded;
  loaded.sample_rate = 44100.0;
  ASSERT_THAT(hibiki::LoadProject(loaded, proj_path), IsOk());
  EXPECT_DOUBLE_EQ(loaded.bpm, 132.0);
  EXPECT_FLOAT_EQ(loaded.swing_amount, 0.25f);
  ASSERT_EQ(loaded.sequencer_channels.size(), 1u);
  EXPECT_EQ(loaded.sequencer_channels[0].mixer_insert, 1);
  ASSERT_EQ(loaded.sequencer_patterns.size(), 1u);
  EXPECT_TRUE(loaded.sequencer_patterns[0].channels[0].steps[8]);
  ASSERT_NE(loaded.tracks.find(1), loaded.tracks.end());
  EXPECT_FLOAT_EQ(loaded.tracks[1]->eq_low, 0.7f);
  EXPECT_FLOAT_EQ(loaded.tracks[1]->stereo_sep, 0.3f);
  EXPECT_FLOAT_EQ(loaded.tracks[1]->GetPluginMix(0), 0.65f);

  std::remove(proj_path.c_str());
}

TEST_F(ProjectTest, SongModePatternClipStopsNotesAtClipEnd) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;
  state.playback_mode = hibiki::SequencerPlaybackMode::SONG;
  state.loop_enabled = false;
  state.loop_start_sec = 0.0;
  state.loop_end_sec = 0.0;

  auto* master = hibiki::GetOrCreateTrack(state, 0);
  master->track_type = hibiki::Track::TrackType::MASTER;
  master->volume = 1.0f;

  auto* gen = hibiki::GetOrCreateTrack(state, 100);
  gen->track_type = hibiki::Track::TrackType::NORMAL;
  gen->output_track_index = 0;
  gen->volume = 1.0f;
  ASSERT_GE(gen->LoadPlugin("builtin://3xosc", 0, state.sample_rate).index, 0);
  gen->plugins[0]->setParameterValue(17, 1.0);   // P_GAIN_S = 1.0
  gen->plugins[0]->setParameterValue(18, 0.01);  // P_GAIN_R = fast

  hibiki::SequencerChannel ch;
  ch.channel_index = 0;
  ch.name = "3x Osc";
  ch.uri = "builtin://3xosc";
  ch.mixer_insert = 0;
  state.sequencer_channels.push_back(ch);

  hibiki::SequencerPattern pat;
  pat.pattern_index = 0;
  pat.length_steps = 16;
  hibiki::ChannelPatternStepData cpd;
  hibiki::pb::core::MidiEvent ev;
  ev.set_tick(0);
  ev.set_pitch(60);
  ev.set_duration_ticks(1440);  // 3 beats (1.5s at 120 BPM) > 2-beat clip
  ev.set_velocity(110);
  cpd.notes.push_back(ev);
  pat.channels[0] = cpd;
  state.sequencer_patterns.push_back(pat);

  // Place 2-beat (1.0s) pattern clip on Track 1, then silence up to 3.0s.
  auto* t1 = hibiki::GetOrCreateTrack(state, 1);
  t1->track_type = hibiki::Track::TrackType::GROUP;
  t1->AddTimelineClip("pattern://0", 0.0, state.bpm, 2.0, state.sample_rate);

  const std::string out_wav = "test_song_pat_end_noteoff.wav";
  hibiki::BounceProject(state, out_wav);

  std::vector<float> audio;
  int nch = 0;
  double dur = 0.0;
  ASSERT_THAT(hibiki::LoadWav(out_wav, audio, nch, dur), IsOk());
  ASSERT_EQ(nch, 2);

  auto rmsRange = [&](double start_s, double end_s) {
    size_t i0 = static_cast<size_t>(start_s * 44100.0) * 2;
    size_t i1 =
        std::min(audio.size(), static_cast<size_t>(end_s * 44100.0) * 2);
    double sum = 0.0;
    size_t cnt = 0;
    for (size_t i = i0; i < i1; ++i) {
      sum += static_cast<double>(audio[i]) * audio[i];
      ++cnt;
    }
    return cnt > 0 ? std::sqrt(sum / cnt) : 0.0;
  };

  EXPECT_GT(rmsRange(0.2, 0.8), 0.02);
  EXPECT_LT(rmsRange(1.8, 2.5), 0.002)
      << "Note started inside SONG pattern clip must receive NoteOff when "
         "clip ends at 1.0s";
  std::remove(out_wav.c_str());
}

TEST_F(ProjectTest, PatternLoopFourBeatNoteAtTickZeroIsAudible) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;
  state.playback_mode = hibiki::SequencerPlaybackMode::PAT;
  state.selected_pattern_index = 0;

  auto* gen = hibiki::GetOrCreateTrack(state, 100);
  gen->track_type = hibiki::Track::TrackType::NORMAL;
  gen->output_track_index = 0;
  gen->volume = 1.0f;
  ASSERT_GE(gen->LoadPlugin("builtin://3xosc", 0, state.sample_rate).index, 0);
  gen->plugins[0]->setParameterValue(17, 1.0);  // P_GAIN_S

  hibiki::SequencerChannel ch;
  ch.channel_index = 0;
  ch.name = "3x Osc";
  ch.uri = "builtin://3xosc";
  ch.mixer_insert = 0;
  state.sequencer_channels.push_back(ch);

  hibiki::SequencerPattern pat;
  pat.pattern_index = 0;
  pat.length_steps = 16;  // 4.0 beats
  hibiki::ChannelPatternStepData cpd;
  hibiki::pb::core::MidiEvent ev;
  ev.set_tick(0);
  ev.set_pitch(60);
  ev.set_duration_ticks(1920);  // Exactly 4.0 beats (full 1-bar note)
  ev.set_velocity(110);
  cpd.notes.push_back(ev);
  pat.channels[0] = cpd;
  state.sequencer_patterns.push_back(pat);

  const std::string out_wav = "test_pat_4beat_note.wav";
  hibiki::BounceProject(state, out_wav);

  std::vector<float> audio;
  int nch = 0;
  double dur = 0.0;
  ASSERT_THAT(hibiki::LoadWav(out_wav, audio, nch, dur), IsOk());
  float peak = 0.0f;
  for (float s : audio) peak = std::max(peak, std::abs(s));
  EXPECT_GT(peak, 0.02f)
      << "A full 4-beat (1-bar) note at tick 0 in a 16-step pattern must not "
         "self-cancel on beat 0 via fmod";
  std::remove(out_wav.c_str());
}

TEST_F(ProjectTest, ReverseOrderBusRoutingAndBounceParity) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;
  state.playback_mode = hibiki::SequencerPlaybackMode::PAT;
  state.selected_pattern_index = 0;

  // Bus 5 (GROUP) -> Bus 2 (GROUP) -> Master (reverse track index order!)
  auto* bus2 = hibiki::GetOrCreateTrack(state, 2);
  bus2->track_type = hibiki::Track::TrackType::GROUP;
  bus2->volume = 1.0f;

  auto* bus5 = hibiki::GetOrCreateTrack(state, 5);
  bus5->track_type = hibiki::Track::TrackType::GROUP;
  bus5->output_track_index = 2;
  bus5->volume = 1.0f;

  auto* gen = hibiki::GetOrCreateTrack(state, 100);
  gen->track_type = hibiki::Track::TrackType::NORMAL;
  gen->output_track_index = 5;
  gen->volume = 0.8f;
  ASSERT_GE(gen->LoadPlugin("builtin://3xosc", 0, state.sample_rate).index, 0);
  gen->plugins[0]->setParameterValue(17, 1.0);  // P_GAIN_S

  hibiki::SequencerChannel ch;
  ch.channel_index = 0;
  ch.name = "3x Osc";
  ch.uri = "builtin://3xosc";
  ch.mixer_insert = 5;
  state.sequencer_channels.push_back(ch);

  hibiki::SequencerPattern pat;
  pat.pattern_index = 0;
  pat.length_steps = 16;
  hibiki::ChannelPatternStepData cpd;
  hibiki::pb::core::MidiEvent ev;
  ev.set_tick(0);
  ev.set_pitch(60);
  ev.set_duration_ticks(480);
  ev.set_velocity(120);
  cpd.notes.push_back(ev);
  pat.channels[0] = cpd;
  state.sequencer_patterns.push_back(pat);

  const std::string out_wav = "test_reverse_bus_order.wav";
  hibiki::BounceProject(state, out_wav);

  std::vector<float> audio;
  int nch = 0;
  double dur = 0.0;
  ASSERT_THAT(hibiki::LoadWav(out_wav, audio, nch, dur), IsOk());
  float peak = 0.0f;
  for (float s : audio) peak = std::max(peak, std::abs(s));
  EXPECT_GT(peak, 0.02f) << "Reverse-order bus routing (Bus 5 -> Bus 2 -> "
                            "Master) must remain audible";

  // Verify Track mute is respected by unified BounceProject
  bus5->muted = true;
  const std::string muted_wav = "test_reverse_bus_muted.wav";
  hibiki::BounceProject(state, muted_wav);
  std::vector<float> muted_audio;
  ASSERT_THAT(hibiki::LoadWav(muted_wav, muted_audio, nch, dur), IsOk());
  float muted_peak = 0.0f;
  for (float s : muted_audio) muted_peak = std::max(muted_peak, std::abs(s));
  EXPECT_LT(muted_peak, 1e-4f)
      << "Muting intermediate GROUP bus in BounceProject must silence output";

  std::remove(out_wav.c_str());
  std::remove(muted_wav.c_str());
}

TEST_F(ProjectTest, ProjectScalarSettingsSaveLoadAnd32StepRoundTrip) {
  hibiki::ProjectState state;
  state.bpm = 128.0;
  state.sample_rate = 44100.0;
  state.metronome_enabled = true;
  state.master_volume = 0.61f;
  state.master_pitch = 3.0f;
  state.loop_enabled = true;
  state.loop_start_sec = 1.5;
  state.loop_end_sec = 5.25;

  hibiki::SequencerChannel ch;
  ch.channel_index = 0;
  ch.name = "Lead";
  ch.uri = "builtin://3xosc";
  state.sequencer_channels.push_back(ch);

  hibiki::SequencerPattern pat;
  pat.pattern_index = 0;
  pat.length_steps = 32;
  hibiki::ChannelPatternStepData cpd;
  cpd.steps[24] = true;
  cpd.step_pans[24] = -0.9f;
  pat.channels[0] = cpd;
  state.sequencer_patterns.push_back(pat);

  const std::string hbk = "test_scalar_32step_roundtrip.hbk";
  ASSERT_THAT(hibiki::SaveProject(state, hbk), IsOk());

  hibiki::ProjectState loaded;
  loaded.sample_rate = 44100.0;
  ASSERT_THAT(hibiki::LoadProject(loaded, hbk), IsOk());
  EXPECT_TRUE(loaded.metronome_enabled.load());
  EXPECT_FLOAT_EQ(loaded.master_volume.load(), 0.61f);
  EXPECT_FLOAT_EQ(loaded.master_pitch.load(), 3.0f);
  EXPECT_TRUE(loaded.loop_enabled.load());
  EXPECT_DOUBLE_EQ(loaded.loop_start_sec.load(), 1.5);
  EXPECT_DOUBLE_EQ(loaded.loop_end_sec.load(), 5.25);
  ASSERT_EQ(loaded.sequencer_patterns.size(), 1u);
  EXPECT_EQ(loaded.sequencer_patterns[0].length_steps, 32);
  EXPECT_TRUE(loaded.sequencer_patterns[0].channels[0].steps[24]);
  EXPECT_FLOAT_EQ(loaded.sequencer_patterns[0].channels[0].step_pans[24],
                  -0.9f);
  std::remove(hbk.c_str());

  // Legacy project proto without optional master_volume preserves default 0.82f
  hibiki::pb::core::Project legacy_proto;
  legacy_proto.set_bpm(120.0f);
  std::string raw;
  ASSERT_TRUE(legacy_proto.SerializeToString(&raw));
  std::vector<uint8_t> bytes(raw.begin(), raw.end());
  hibiki::ProjectState legacy_state;
  legacy_state.sample_rate = 44100.0;
  ASSERT_THAT(hibiki::ApplyProjectState(legacy_state, bytes), IsOk());
  EXPECT_FLOAT_EQ(legacy_state.master_volume.load(), 0.82f);
}

TEST_F(ProjectTest, SequencerStepPanShiftsLeftRightRms) {
  auto bounceWithPan = [](float pan_val, const std::string& wav) {
    hibiki::ProjectState state;
    state.bpm = 120.0;
    state.sample_rate = 44100.0;
    state.playback_mode = hibiki::SequencerPlaybackMode::PAT;
    state.selected_pattern_index = 0;

    auto* gen = hibiki::GetOrCreateTrack(state, 100);
    gen->track_type = hibiki::Track::TrackType::NORMAL;
    gen->output_track_index = 0;
    gen->volume = 1.0f;
    ASSERT_GE(gen->LoadPlugin("builtin://3xosc", 0, state.sample_rate).index,
              0);
    gen->plugins[0]->setParameterValue(17, 1.0);

    hibiki::SequencerChannel ch;
    ch.channel_index = 0;
    ch.name = "3x Osc";
    ch.uri = "builtin://3xosc";
    ch.mixer_insert = 0;
    state.sequencer_channels.push_back(ch);

    hibiki::SequencerPattern pat;
    pat.pattern_index = 0;
    pat.length_steps = 16;
    hibiki::ChannelPatternStepData cpd;
    cpd.steps[0] = true;
    cpd.step_pans[0] = pan_val;
    pat.channels[0] = cpd;
    state.sequencer_patterns.push_back(pat);

    hibiki::BounceProject(state, wav);
  };

  auto computeLrRms = [](const std::string& wav) -> std::pair<double, double> {
    std::vector<float> audio;
    int nch = 0;
    double dur = 0.0;
    EXPECT_THAT(hibiki::LoadWav(wav, audio, nch, dur), IsOk());
    double sumL = 0.0, sumR = 0.0;
    size_t frames = audio.size() / 2;
    for (size_t i = 0; i + 1 < audio.size(); i += 2) {
      sumL += static_cast<double>(audio[i]) * audio[i];
      sumR += static_cast<double>(audio[i + 1]) * audio[i + 1];
    }
    std::remove(wav.c_str());
    return {std::sqrt(sumL / std::max<size_t>(1, frames)),
            std::sqrt(sumR / std::max<size_t>(1, frames))};
  };

  bounceWithPan(-1.0f, "test_step_pan_left.wav");
  auto [l1, r1] = computeLrRms("test_step_pan_left.wav");
  EXPECT_GT(l1, 0.01);
  EXPECT_GT(l1, r1 * 10.0)
      << "step_pans[0]=-1.0 must isolate note to Left channel";

  bounceWithPan(1.0f, "test_step_pan_right.wav");
  auto [l2, r2] = computeLrRms("test_step_pan_right.wav");
  EXPECT_GT(r2, 0.01);
  EXPECT_GT(r2, l2 * 10.0)
      << "step_pans[0]=+1.0 must isolate note to Right channel";
}

TEST_F(ProjectTest, GroupTrackAudioClipPlaysOnlyInScheduledBarInSongMode) {
  hibiki::ProjectState state;
  state.bpm = 140.0;
  state.sample_rate = 44100.0;
  state.playback_mode = hibiki::SequencerPlaybackMode::SONG;

  // Include a sequencer pattern so PAT vs SONG gating is exercised.
  hibiki::SequencerPattern pat;
  pat.pattern_index = 0;
  pat.length_steps = 16;
  state.sequencer_patterns.push_back(pat);

  const double bar_sec = 4.0 * (60.0 / state.bpm);
  auto* bus3 = hibiki::GetOrCreateTrack(state, 3);
  bus3->track_type = hibiki::Track::TrackType::GROUP;
  bus3->output_track_index = 0;
  bus3->volume = 1.0f;
  bus3->AddTimelineClip(hibiki::find_test_file("testdata/loop140.wav"), bar_sec,
                        state.bpm, 0.0, state.sample_rate);
  ASSERT_EQ(bus3->timeline_clips.size(), 1u);

  const int bs = 512;
  hibiki::RenderProjectWorkspace ws;
  ws.reserve(bs);
  hibiki::HostProcessContext ctx{};
  ctx.sampleRate = 44100.0;
  ctx.tempo = state.bpm;

  auto maxAmpInRange = [&](double start_sec, double end_sec) {
    float peak = 0.0f;
    for (double t = start_sec; t < end_sec; t += bs / state.sample_rate) {
      hibiki::RenderBlockOptions opts;
      opts.cur_bpm = state.bpm;
      opts.cur_playhead_sec = t;
      opts.sample_rate = 44100.0f;
      opts.cur_playing = true;
      opts.render_metronome = false;
      hibiki::RenderProjectAudioBlock(state, ctx, ws, bs, opts);
      for (int i = 0; i < bs; ++i) {
        peak = std::max(peak, static_cast<float>(std::abs(ws.mixBufferL[i])));
        peak = std::max(peak, static_cast<float>(std::abs(ws.mixBufferR[i])));
      }
    }
    return peak;
  };

  // Bar 1 [0 .. bar_sec): silent before audio clip starts
  EXPECT_FLOAT_EQ(maxAmpInRange(0.0, bar_sec - 0.05), 0.0f);
  // Bar 2 [bar_sec .. 2*bar_sec): loop140.wav plays on GROUP track 3
  EXPECT_GT(maxAmpInRange(bar_sec + 0.05, 2.0 * bar_sec - 0.05), 0.05f);
  // Bars 3..4 [2*bar_sec .. 4*bar_sec): silent after 1-bar loop140.wav ends
  EXPECT_FLOAT_EQ(maxAmpInRange(2.0 * bar_sec + 0.05, 4.0 * bar_sec), 0.0f);

  // In PAT mode, Playlist audio clip must remain silent during Bar 2
  state.playback_mode = hibiki::SequencerPlaybackMode::PAT;
  EXPECT_FLOAT_EQ(maxAmpInRange(bar_sec + 0.05, 2.0 * bar_sec - 0.05), 0.0f);
}

TEST_F(ProjectTest, SaveAndLoadPreservesSecondPluginSidechain) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  auto* track = hibiki::GetOrCreateTrack(state, 0);
  ASSERT_EQ(track->LoadPlugin("builtin://3xosc", 0, state.sample_rate).index,
            0);
  ASSERT_EQ(
      track->LoadPlugin("builtin://compressor", 0, state.sample_rate).index, 1);
  track->plugin_sidechain[1] = {3};

  auto snapshot = hibiki::CaptureProjectState(state);
  hibiki::ProjectState restored;
  restored.bpm = 120.0;
  restored.sample_rate = 44100.0;
  ASSERT_THAT(hibiki::ApplyProjectState(restored, snapshot), IsOk());

  ASSERT_TRUE(restored.tracks.count(0));
  auto* rtrack = restored.tracks[0].get();
  ASSERT_EQ(rtrack->plugins.size(), 2u);
  EXPECT_EQ(rtrack->plugin_sidechain.count(0), 0u);
  ASSERT_EQ(rtrack->plugin_sidechain.count(1), 1u);
  EXPECT_EQ(rtrack->plugin_sidechain[1].source_track_index, 3);
}

TEST_F(ProjectTest, StateRevisionAndStableEntityIdsRoundTrip) {
  hibiki::ProjectState state;
  state.bpm = 128.0;
  state.sample_rate = 44100.0;
  state.is_timeline_playing = true;

  auto* t0 = hibiki::GetOrCreateTrack(state, 0);
  ASSERT_GT(t0->track_id, 0u);
  t0->midi_input_device_id = "test-midi-port";

  auto res0 = t0->LoadPlugin("builtin://3xosc", 0, state.sample_rate);
  ASSERT_EQ(res0.index, 0);
  t0->SetPluginId(0, state.allocEntityId());
  const uint64_t orig_plugin_id = t0->GetPluginId(0);
  ASSERT_GT(orig_plugin_id, 0u);

  t0->AddTimelineClip("", 1.0, state.bpm, 4.0, state.sample_rate);
  t0->timeline_clips[0]->clip_id = state.allocEntityId();
  const uint64_t orig_clip_id = t0->timeline_clips[0]->clip_id;

  int lane_idx = t0->AddAutomationLane(0, 0);
  t0->automation_lanes[lane_idx].plugin_id = orig_plugin_id;

  hibiki::SequencerChannel ch;
  ch.channel_index = 0;
  ch.channel_id = state.allocEntityId();
  ch.name = "3xOsc";
  state.sequencer_channels.push_back(ch);

  hibiki::SequencerPattern pat;
  pat.pattern_index = 0;
  pat.pattern_id = state.allocEntityId();
  pat.name = "Pattern 1";
  pat.channels[0].steps[0] = true;
  state.sequencer_patterns.push_back(pat);

  EXPECT_EQ(state.bumpRevision(), 1u);
  EXPECT_EQ(state.bumpRevision(), 2u);

  auto proto = hibiki::BuildProjectSnapshot(state);
  EXPECT_EQ(proto.state_revision(), 2u);
  EXPECT_GT(proto.next_entity_id(), pat.pattern_id);
  EXPECT_EQ(proto.transport_state(), hibiki::pb::core::TRANSPORT_STATE_PLAYING);
  ASSERT_EQ(proto.tracks_size(), 1);
  EXPECT_EQ(proto.tracks(0).track_id(), t0->track_id);
  EXPECT_EQ(proto.tracks(0).midi_input_device_id(), "test-midi-port");
  ASSERT_EQ(proto.tracks(0).plugins_size(), 1);
  EXPECT_EQ(proto.tracks(0).plugins(0).plugin_id(), orig_plugin_id);
  EXPECT_FALSE(proto.tracks(0).plugins(0).name().empty());
  EXPECT_TRUE(proto.tracks(0).plugins(0).is_instrument());
  // Full ParamInfo metadata (including default-valued params) must be present.
  EXPECT_GT(proto.tracks(0).plugins(0).params_size(), 0);
  EXPECT_FALSE(proto.tracks(0).plugins(0).params(0).name().empty());
  ASSERT_EQ(proto.tracks(0).timeline_clips_size(), 1);
  EXPECT_EQ(proto.tracks(0).timeline_clips(0).clip_index(), 0u);
  EXPECT_EQ(proto.tracks(0).timeline_clips(0).clip_id(), orig_clip_id);
  ASSERT_EQ(proto.tracks(0).automation_lanes_size(), 1);
  EXPECT_EQ(proto.tracks(0).automation_lanes(0).lane_id(), 0u);
  EXPECT_EQ(proto.tracks(0).automation_lanes(0).plugin_id(), orig_plugin_id);
  EXPECT_FALSE(proto.tracks(0).automation_lanes(0).param_name().empty());
  ASSERT_EQ(proto.channels_size(), 1);
  EXPECT_EQ(proto.channels(0).channel_id(), ch.channel_id);
  ASSERT_EQ(proto.patterns_size(), 1);
  EXPECT_EQ(proto.patterns(0).pattern_id(), pat.pattern_id);
  ASSERT_EQ(proto.patterns(0).channels_size(), 1);
  EXPECT_EQ(proto.patterns(0).channels(0).channel_id(), ch.channel_id);

  // Restore into a fresh ProjectState: IDs preserved and watermark advanced.
  auto bytes = hibiki::CaptureProjectState(state);
  hibiki::ProjectState restored;
  restored.bpm = 120.0;
  restored.sample_rate = 44100.0;
  restored.state_revision = 5;  // Must NOT go backwards on ApplyProjectState.
  ASSERT_THAT(hibiki::ApplyProjectState(restored, bytes), IsOk());

  EXPECT_EQ(restored.state_revision.load(), 5u);
  EXPECT_EQ(restored.tracks[0]->track_id, t0->track_id);
  EXPECT_EQ(restored.tracks[0]->GetPluginId(0), orig_plugin_id);
  EXPECT_EQ(restored.tracks[0]->timeline_clips[0]->clip_id, orig_clip_id);
  EXPECT_EQ(restored.sequencer_channels[0].channel_id, ch.channel_id);
  EXPECT_EQ(restored.sequencer_patterns[0].pattern_id, pat.pattern_id);
  // Newly allocated ID after restore must never collide with existing IDs.
  uint64_t fresh_id = restored.allocEntityId();
  EXPECT_GT(fresh_id, pat.pattern_id);
}

TEST_F(ProjectTest, PostFaderAuxSendRespectsTrackVolumeAndMute) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;
  state.playback_mode = hibiki::SequencerPlaybackMode::SONG;
  state.master_volume = 1.0f;

  // Source track 1 sends to Aux track 2 (post-fader: pre_fader = false),
  // while routing its direct output to a muted Group track 3 so only Aux track
  // 2 reaches the Master output.
  auto* src = hibiki::GetOrCreateTrack(state, 1);
  src->track_type = hibiki::Track::TrackType::NORMAL;
  src->output_track_index = 3;  // Direct output isolated to muted group
  src->volume = 0.0f;           // Fader at 0 (or muted)
  src->pan = 0.0f;
  src->aux_sends.push_back({2, 1.0f, /*pre_fader=*/false});
  src->AddTimelineClip(hibiki::find_test_file("testdata/loop140.wav"), 0.0,
                       state.bpm, 0.0, state.sample_rate);

  auto* aux = hibiki::GetOrCreateTrack(state, 2);
  aux->track_type = hibiki::Track::TrackType::AUX;
  aux->output_track_index = -1;  // To master
  aux->volume = 1.0f;

  auto* sink_group = hibiki::GetOrCreateTrack(state, 3);
  sink_group->track_type = hibiki::Track::TrackType::GROUP;
  sink_group->muted = true;

  const int bs = 512;
  hibiki::RenderProjectWorkspace ws;
  ws.reserve(bs);
  hibiki::HostProcessContext ctx{};
  ctx.sampleRate = 44100.0;
  ctx.tempo = state.bpm;

  hibiki::RenderBlockOptions opts;
  opts.cur_bpm = state.bpm;
  opts.cur_playhead_sec = 0.1;
  opts.sample_rate = 44100.0f;
  opts.cur_playing = true;

  // 1. With post-fader send and source track volume = 0.0f, aux output must be
  // silent.
  hibiki::RenderProjectAudioBlock(state, ctx, ws, bs, opts);
  float peak_post_zero = 0.0f;
  for (int i = 0; i < bs; ++i) {
    peak_post_zero = std::max(peak_post_zero,
                              static_cast<float>(std::abs(ws.mixBufferL[i])));
  }
  EXPECT_LT(peak_post_zero, 1e-6f)
      << "Post-fader aux send must be silent when source track volume is 0";

  // 2. With pre-fader send (pre_fader = true) and source track volume = 0.0f,
  // aux send taps pre-fader signal and must be audible (unless source track is
  // muted).
  src->aux_sends[0].pre_fader = true;
  hibiki::RenderProjectAudioBlock(state, ctx, ws, bs, opts);
  float peak_pre_zero = 0.0f;
  for (int i = 0; i < bs; ++i) {
    peak_pre_zero =
        std::max(peak_pre_zero, static_cast<float>(std::abs(ws.mixBufferL[i])));
  }
  EXPECT_GT(peak_pre_zero, 0.01f)
      << "Pre-fader aux send must remain audible when source fader is at 0";
}

TEST_F(ProjectTest, BusSidechainOrderingWaitsForUpstreamBus) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;
  state.playback_mode = hibiki::SequencerPlaybackMode::SONG;
  state.master_volume = 1.0f;

  // Track 1 (NORMAL) feeds Group Bus 5 (higher index).
  // Group Bus 2 (lower index!) has a plugin sidechained from Group Bus 5.
  // Topological sort must execute Group Bus 5 BEFORE Group Bus 2 so Bus 5's
  // rt_sc_valid is true when Bus 2 processes its sidechain input!
  auto* t1 = hibiki::GetOrCreateTrack(state, 1);
  t1->track_type = hibiki::Track::TrackType::NORMAL;
  t1->output_track_index = 5;
  t1->volume = 1.0f;
  t1->AddTimelineClip(hibiki::find_test_file("testdata/loop140.wav"), 0.0,
                      state.bpm, 0.0, state.sample_rate);

  auto* bus5 = hibiki::GetOrCreateTrack(state, 5);
  bus5->track_type = hibiki::Track::TrackType::GROUP;
  bus5->output_track_index = -1;
  bus5->volume = 1.0f;

  // Custom mock effect on Bus 2 that records whether sidechain pointer was
  // valid
  class SidechainProbePlugin : public hibiki::MockPlugin {
   public:
    bool saw_valid_sidechain = false;
    float max_sc_sample = 0.0f;
    bool isInstrument() const override { return false; }
    void process(float** /*inputs*/, float** outputs, int num_samples,
                 const hibiki::HostProcessContext& /*context*/,
                 const std::vector<hibiki::MidiNoteEvent>& /*events*/,
                 float** sidechain) override {
      if (sidechain && sidechain[0]) {
        saw_valid_sidechain = true;
        for (int i = 0; i < num_samples; ++i) {
          max_sc_sample = std::max(max_sc_sample, std::abs(sidechain[0][i]));
        }
      }
      for (int i = 0; i < num_samples; ++i) {
        outputs[0][i] = 0.0f;
        outputs[1][i] = 0.0f;
      }
    }
  };

  auto* bus2 = hibiki::GetOrCreateTrack(state, 2);
  bus2->track_type = hibiki::Track::TrackType::GROUP;
  bus2->output_track_index = -1;
  bus2->volume = 1.0f;
  auto probe = std::make_unique<SidechainProbePlugin>();
  auto* probe_ptr = probe.get();
  bus2->plugins.push_back(std::move(probe));
  bus2->plugin_ids.push_back(state.allocEntityId());
  bus2->plugin_sidechain[0] = {5};  // Sidechain from Group Bus 5

  const int bs = 512;
  hibiki::RenderProjectWorkspace ws;
  ws.reserve(bs);
  hibiki::HostProcessContext ctx{};
  ctx.sampleRate = 44100.0;
  ctx.tempo = state.bpm;

  hibiki::RenderBlockOptions opts;
  opts.cur_bpm = state.bpm;
  opts.cur_playhead_sec = 0.1;
  opts.sample_rate = 44100.0f;
  opts.cur_playing = true;

  hibiki::RenderProjectAudioBlock(state, ctx, ws, bs, opts);
  EXPECT_TRUE(probe_ptr->saw_valid_sidechain)
      << "Bus 2 must run after its sidechain source Bus 5 in topological order";
  EXPECT_GT(probe_ptr->max_sc_sample, 0.01f)
      << "Sidechain signal from Bus 5 into Bus 2 must contain rendered audio";
}

TEST_F(ProjectTest, PdcPhaseCancellationNullTestAcrossParallelBuses) {
  // Mandatory Phase 3.4 Verification Gate (docs/v2.md Section 5.3):
  // Route an impulse through two parallel buses:
  //   - Bus A (track 2): dry (0 latency)
  //   - Bus B (track 3): mock plugin reporting N = 256 samples latency and
  //                      delaying output by 256 samples
  // Invert Bus B, sum to Master, and assert peak residual < 1e-6.
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;
  state.playback_mode = hibiki::SequencerPlaybackMode::SONG;
  state.master_volume = 1.0f;
  state.use_double_precision = true;

  class ImpulseInstrumentPlugin : public hibiki::MockPlugin {
   public:
    int blocks_rendered = 0;
    bool isInstrument() const override { return true; }
    void process(float** /*inputs*/, float** outputs, int num_samples,
                 const hibiki::HostProcessContext& /*context*/,
                 const std::vector<hibiki::MidiNoteEvent>& /*events*/,
                 float** /*sidechain*/) override {
      for (int i = 0; i < num_samples; ++i) {
        const int g = blocks_rendered * num_samples + i;
        float val = 0.0f;
        if (g == 0) {
          val = 1.0f;
        } else if (g < 64) {
          val = 0.5f / static_cast<float>(g + 1);
        }
        outputs[0][i] = val;
        outputs[1][i] = -val;
      }
      ++blocks_rendered;
    }
  };

  class Delay256EffectPlugin : public hibiki::MockPlugin {
   public:
    enum { kLatency = 256 };
    float ring_l[1024]{};
    float ring_r[1024]{};
    int write_pos = 0;

    bool isInstrument() const override { return false; }
    int getLatencySamples() const override { return kLatency; }
    void process(float** inputs, float** outputs, int num_samples,
                 const hibiki::HostProcessContext& /*context*/,
                 const std::vector<hibiki::MidiNoteEvent>& /*events*/,
                 float** /*sidechain*/) override {
      for (int i = 0; i < num_samples; ++i) {
        const float in_l = inputs[0][i];
        const float in_r = inputs[1][i];
        ring_l[write_pos] = in_l;
        ring_r[write_pos] = in_r;
        int rp = (write_pos - kLatency + 1024) % 1024;
        outputs[0][i] = ring_l[rp];
        outputs[1][i] = ring_r[rp];
        write_pos = (write_pos + 1) % 1024;
      }
    }
  };

  // Source Track 1: generates impulse train and sends at unity gain (1.0) to
  // Bus A (Aux 2) and Bus B (Aux 3), while direct output is disconnected via a
  // muted group (Track 4).
  auto* src = hibiki::GetOrCreateTrack(state, 1);
  src->track_type = hibiki::Track::TrackType::NORMAL;
  src->output_track_index = 4;
  src->volume = 1.0f;
  src->pan = 0.0f;
  src->plugins.push_back(std::make_unique<ImpulseInstrumentPlugin>());
  src->plugin_ids.push_back(state.allocEntityId());
  src->aux_sends.push_back({2, 1.0f, /*pre_fader=*/true});
  src->aux_sends.push_back({3, 1.0f, /*pre_fader=*/true});

  // Bus A (Track 2): dry parallel bus -> Master
  auto* bus_a = hibiki::GetOrCreateTrack(state, 2);
  bus_a->track_type = hibiki::Track::TrackType::AUX;
  bus_a->output_track_index = -1;
  bus_a->volume = 1.0f;
  bus_a->pan = 0.0f;

  // Bus B (Track 3): 256-sample latency plugin + phase inversion -> Master
  auto* bus_b = hibiki::GetOrCreateTrack(state, 3);
  bus_b->track_type = hibiki::Track::TrackType::AUX;
  bus_b->output_track_index = -1;
  bus_b->volume = 1.0f;
  bus_b->pan = 0.0f;
  bus_b->invert_phase = true;
  bus_b->plugins.push_back(std::make_unique<Delay256EffectPlugin>());
  bus_b->plugin_ids.push_back(state.allocEntityId());

  auto* sink = hibiki::GetOrCreateTrack(state, 4);
  sink->track_type = hibiki::Track::TrackType::GROUP;
  sink->muted = true;

  const int bs = 512;
  hibiki::RenderProjectWorkspace ws;
  ws.reserve(bs);
  hibiki::HostProcessContext ctx{};
  ctx.sampleRate = 44100.0;
  ctx.tempo = state.bpm;

  hibiki::RenderBlockOptions opts;
  opts.cur_bpm = state.bpm;
  opts.sample_rate = 44100.0f;
  opts.cur_playing = true;

  double peak_residual = 0.0;
  for (int blk = 0; blk < 4; ++blk) {
    opts.cur_playhead_sec = blk * (bs / 44100.0);
    hibiki::RenderProjectAudioBlock(state, ctx, ws, bs, opts);
    for (int i = 0; i < bs; ++i) {
      peak_residual = std::max(peak_residual, std::abs(ws.mixBufferL[i]));
      peak_residual = std::max(peak_residual, std::abs(ws.mixBufferR[i]));
    }
  }

  EXPECT_EQ(state.total_pdc_latency_samples.load(), 256);
  EXPECT_LT(peak_residual, 1e-6)
      << "Automatic PDC must align Bus A (dry) and Bus B (256-sample latency, "
         "phase-inverted) so their sum cancels to < 1e-6 residual";
}

// Phase 4 Auto-PDC Sidechain Alignment Test:
// Track 1 (0 latency) emits an impulse and feeds Sidechain of Track 2's
// second FX plugin. Track 2 emits an identical impulse through a 256-sample
// latency plugin before the sidechain-receiving plugin. Auto-PDC must delay
// the sidechain feed by exactly 256 samples so main[i] == sidechain[i].
TEST_F(ProjectTest, PdcAlignsSidechainInputWithDelayedMainTrack) {
  class ImpulseInst : public hibiki::MockPlugin {
   public:
    bool fired = false;
    bool isInstrument() const override { return true; }
    void process(float** /*inputs*/, float** outputs, int num_samples,
                 const hibiki::HostProcessContext& /*ctx*/,
                 const std::vector<hibiki::MidiNoteEvent>& /*events*/,
                 float** /*sidechain*/) override {
      for (int i = 0; i < num_samples; ++i) {
        float v = (!fired && i == 0) ? 1.0f : 0.0f;
        outputs[0][i] = v;
        outputs[1][i] = v;
      }
      fired = true;
    }
  };

  class Delay256Fx : public hibiki::MockPlugin {
   public:
    enum { kLat = 256 };
    std::vector<float> buf_l = std::vector<float>(kLat, 0.0f);
    std::vector<float> buf_r = std::vector<float>(kLat, 0.0f);
    int pos = 0;
    bool isInstrument() const override { return false; }
    int getLatencySamples() const override { return kLat; }
    void process(float** inputs, float** outputs, int num_samples,
                 const hibiki::HostProcessContext& /*ctx*/,
                 const std::vector<hibiki::MidiNoteEvent>& /*events*/,
                 float** /*sidechain*/) override {
      for (int i = 0; i < num_samples; ++i) {
        float ol = buf_l[pos], or_ = buf_r[pos];
        buf_l[pos] = inputs[0][i];
        buf_r[pos] = inputs[1][i];
        pos = (pos + 1) % kLat;
        outputs[0][i] = ol;
        outputs[1][i] = or_;
      }
    }
  };

  class SidechainAlignmentProbe : public hibiki::MockPlugin {
   public:
    float max_diff = 0.0f;
    float max_sc = 0.0f;
    float max_main = 0.0f;
    bool isInstrument() const override { return false; }
    void process(float** inputs, float** outputs, int num_samples,
                 const hibiki::HostProcessContext& /*ctx*/,
                 const std::vector<hibiki::MidiNoteEvent>& /*events*/,
                 float** sidechain) override {
      for (int i = 0; i < num_samples; ++i) {
        float ml = inputs[0][i];
        float sl = (sidechain && sidechain[0]) ? sidechain[0][i] : 0.0f;
        max_main = std::max(max_main, std::abs(ml));
        max_sc = std::max(max_sc, std::abs(sl));
        max_diff = std::max(max_diff, std::abs(ml - sl));
        outputs[0][i] = ml;
        outputs[1][i] = inputs[1][i];
      }
    }
  };

  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;

  // Track 1: Sidechain source (0 latency)
  auto* sc_src = hibiki::GetOrCreateTrack(state, 1);
  sc_src->output_track_index = -1;
  sc_src->volume = 1.0f;
  sc_src->pan = 0.0f;
  sc_src->plugins.push_back(std::make_unique<ImpulseInst>());
  sc_src->plugin_ids.push_back(state.allocEntityId());

  // Track 2: Main track -> 256-sample delay -> SidechainAlignmentProbe (sc from
  // Track 1)
  auto* main_trk = hibiki::GetOrCreateTrack(state, 2);
  main_trk->output_track_index = -1;
  main_trk->volume = 1.0f;
  main_trk->pan = 0.0f;
  main_trk->plugins.push_back(std::make_unique<ImpulseInst>());
  main_trk->plugin_ids.push_back(state.allocEntityId());
  main_trk->plugins.push_back(std::make_unique<Delay256Fx>());
  main_trk->plugin_ids.push_back(state.allocEntityId());
  auto probe = std::make_unique<SidechainAlignmentProbe>();
  auto* probe_ptr = probe.get();
  main_trk->plugins.push_back(std::move(probe));
  main_trk->plugin_ids.push_back(state.allocEntityId());
  main_trk->plugin_sidechain[2] =
      hibiki::Track::SidechainRoute{1};  // plugin idx 2 sidechains from Track 1

  const int bs = 512;
  hibiki::RenderProjectWorkspace ws;
  ws.reserve(bs);
  hibiki::HostProcessContext ctx{};
  ctx.sampleRate = 44100.0;
  ctx.tempo = state.bpm;
  hibiki::RenderBlockOptions opts;
  opts.cur_bpm = state.bpm;
  opts.sample_rate = 44100.0f;
  opts.cur_playing = true;

  for (int blk = 0; blk < 3; ++blk) {
    opts.cur_playhead_sec = blk * (bs / 44100.0);
    hibiki::RenderProjectAudioBlock(state, ctx, ws, bs, opts);
  }

  EXPECT_EQ(state.total_pdc_latency_samples.load(), 256);
  EXPECT_GT(probe_ptr->max_main, 0.9f) << "Main impulse must reach probe";
  EXPECT_GT(probe_ptr->max_sc, 0.9f) << "Sidechain impulse must reach probe";
  EXPECT_LT(probe_ptr->max_diff, 1e-6f)
      << "Auto-PDC must delay sidechain input by 256 samples to align exactly "
         "with the delayed main signal";
}

// TDD Regression Test: LFO modulation must oscillate around the user's base
// parameter value without cumulatively drifting/integrating to 1.0 or 0.0.
TEST_F(ProjectTest, ModulatorDoesNotCumulativelyDriftBaseParam) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 48000.0;

  auto* track = hibiki::GetOrCreateTrack(state, 1);
  auto mock = std::make_unique<hibiki::MockPlugin>();
  mock->setParameterValue(0, 0.5);
  auto* mock_ptr = mock.get();
  track->plugins.push_back(std::move(mock));
  track->plugin_ids.push_back(state.allocEntityId());

  auto& mod = track->modulations[0].slots[0];
  mod.assigned = true;
  mod.plugin_idx = 0;
  mod.param_id = 0;
  mod.waveform = hibiki::Modulator::Waveform::SINE;
  mod.rate_hz = 1.0f;
  mod.depth = 0.2f;  // Should keep param strictly within [0.3, 0.7]

  const int bs = 480;  // 10 ms blocks at 48 kHz -> 100 blocks = 1 full cycle
  hibiki::RenderProjectWorkspace ws;
  ws.reserve(bs);
  hibiki::HostProcessContext ctx{};
  ctx.sampleRate = 48000.0;
  ctx.tempo = 120.0;
  hibiki::RenderBlockOptions opts;
  opts.cur_bpm = 120.0;
  opts.sample_rate = 48000.0f;
  opts.cur_playing = true;

  double max_val = 0.0;
  double min_val = 1.0;
  for (int blk = 0; blk < 100; ++blk) {
    opts.cur_playhead_sec = blk * (bs / 48000.0);
    hibiki::RenderProjectAudioBlock(state, ctx, ws, bs, opts);
    double v = mock_ptr->getParameterValue(0);
    max_val = std::max(max_val, v);
    min_val = std::min(min_val, v);
  }
  EXPECT_LE(max_val, 0.701) << "LFO drifted above base + depth (0.7)";
  EXPECT_GE(min_val, 0.299) << "LFO drifted below base - depth (0.3)";
  EXPECT_GT(max_val, 0.68) << "LFO should reach near base + depth";
  EXPECT_LT(min_val, 0.32) << "LFO should reach near base - depth";
}

// Mandatory Phase 5 Verification Test: Envelope Follower cross-track routing.
// Feed a kick pulse on Track 1 into an EnvelopeFollower targeting Track 2's
// filter cutoff parameter and verify expected modulation depth and release
// curve, plus project state save/load round-trip.
TEST_F(ProjectTest, EnvelopeFollowerCrossTrackModulationAndReleaseCurve) {
  class KickPulsePlugin : public hibiki::MockPlugin {
   public:
    int samples_emitted = 0;
    int pulse_samples = 960;  // 20 ms kick pulse at 48 kHz
    void process(float** /*inputs*/, float** outputs, int num_samples,
                 const hibiki::HostProcessContext& /*ctx*/,
                 const std::vector<hibiki::MidiNoteEvent>& /*events*/,
                 float** /*sidechain*/ = nullptr) override {
      for (int i = 0; i < num_samples; ++i) {
        float s = (samples_emitted < pulse_samples) ? 0.9f : 0.0f;
        outputs[0][i] = s;
        outputs[1][i] = s;
        samples_emitted++;
      }
    }
  };

  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 48000.0;

  // Track 1: Kick source
  auto* trk1 = hibiki::GetOrCreateTrack(state, 1);
  trk1->track_id = state.allocEntityId();
  trk1->volume = 1.0f;
  trk1->plugins.push_back(std::make_unique<KickPulsePlugin>());
  trk1->plugin_ids.push_back(state.allocEntityId());

  // Track 2: Target synth/filter with base cutoff = 0.2
  auto* trk2 = hibiki::GetOrCreateTrack(state, 2);
  trk2->track_id = state.allocEntityId();
  auto target_plug = std::make_unique<hibiki::MockPlugin>();
  target_plug->setParameterValue(0, 0.2);
  auto* target_ptr = target_plug.get();
  trk2->plugins.push_back(std::move(target_plug));
  trk2->plugin_ids.push_back(state.allocEntityId());

  // DAW-wide EnvelopeFollower: Track 1 -> Track 2 plugin 0 param 0 (depth +0.6)
  hibiki::GlobalModulator env_mod;
  env_mod.modifier_id = state.allocEntityId();
  env_mod.name = "Kick Sidechain Env";
  env_mod.type = hibiki::GlobalModulator::Type::ENVELOPE_FOLLOWER;
  env_mod.enabled = true;
  env_mod.source_track_index = 1;
  env_mod.source_track_id = trk1->track_id;
  env_mod.attack_ms = 2.0f;
  env_mod.release_ms = 60.0f;
  env_mod.env_gain = 1.0f;
  env_mod.env_use_rms = true;

  hibiki::ModulationDestination dest;
  dest.track_index = 2;
  dest.track_id = trk2->track_id;
  dest.plugin_index = 0;
  dest.plugin_id = trk2->plugin_ids[0];
  dest.param_id = 0;
  dest.depth = 0.6f;
  dest.bipolar = false;
  dest.param_name = "Filter Cutoff";
  env_mod.destinations.push_back(dest);
  env_mod.syncConfigToRt();
  state.global_modulators.push_back(env_mod);

  // Verify CaptureProjectState / ApplyProjectState round-trip for
  // GlobalModulator
  auto snap = hibiki::CaptureProjectState(state);
  hibiki::ProjectState restored;
  restored.bpm = 120.0;
  restored.sample_rate = 48000.0;
  ASSERT_TRUE(hibiki::ApplyProjectState(restored, snap).ok());
  ASSERT_EQ(restored.global_modulators.size(), 1u);
  EXPECT_EQ(restored.global_modulators[0].type,
            hibiki::GlobalModulator::Type::ENVELOPE_FOLLOWER);
  EXPECT_EQ(restored.global_modulators[0].source_track_index, 1);
  ASSERT_EQ(restored.global_modulators[0].destinations.size(), 1u);
  EXPECT_NEAR(restored.global_modulators[0].destinations[0].depth, 0.6f, 1e-5f);

  const int bs = 480;  // 10 ms blocks at 48 kHz
  hibiki::RenderProjectWorkspace ws;
  ws.reserve(bs);
  hibiki::HostProcessContext ctx{};
  ctx.sampleRate = 48000.0;
  ctx.tempo = 120.0;
  hibiki::RenderBlockOptions opts;
  opts.cur_bpm = 120.0;
  opts.sample_rate = 48000.0f;
  opts.cur_playing = true;

  // Blocks 0..1: Kick pulse active (20 ms) -> cutoff rises strongly
  double peak_cutoff = 0.0;
  for (int blk = 0; blk < 2; ++blk) {
    opts.cur_playhead_sec = blk * (bs / 48000.0);
    hibiki::RenderProjectAudioBlock(state, ctx, ws, bs, opts);
    peak_cutoff = std::max(peak_cutoff, target_ptr->getParameterValue(0));
  }
  // Base 0.2 + ~0.89 * 0.6 ~= 0.73
  EXPECT_GT(peak_cutoff, 0.65)
      << "EnvelopeFollower must modulate Track 2 filter cutoff upward on kick";
  EXPECT_LE(peak_cutoff, 0.801);

  // Blocks 2..14: Kick silent -> verify monotonic exponential release curve
  double prev_cutoff = peak_cutoff;
  for (int blk = 2; blk < 14; ++blk) {
    opts.cur_playhead_sec = blk * (bs / 48000.0);
    hibiki::RenderProjectAudioBlock(state, ctx, ws, bs, opts);
    double cur = target_ptr->getParameterValue(0);
    EXPECT_LT(cur, prev_cutoff)
        << "Release curve must decay monotonically at block " << blk;
    EXPECT_GE(cur, 0.2 - 1e-6);
    prev_cutoff = cur;
  }
  // After ~120 ms (2x release time constant) it should have decayed
  // substantially
  EXPECT_LT(prev_cutoff, 0.35);
}

// Mandatory Phase 5 Verification Test: Zipper-noise test.
// Sweep a Builtin3xOsc sine oscillator's gain and filter cutoff from 0.0 -> 1.0
// across 8 blocks using ParamRamp / sample-accurate ParamAutomationEvent
// delivery and assert maximum sample-to-sample derivative stays strictly
// bounded (no block-boundary step discontinuities).
TEST_F(ProjectTest, ZipperNoiseSineSweepBoundedDerivative) {
  hibiki::Builtin3xOsc synth;
  synth.load(hibiki::Builtin3xOsc::kPath, 0, 48000.0);
  // Configure pure sine wave on Osc1 with instant attack / full sustain
  synth.setParameterValue(hibiki::Builtin3xOsc::P_WAVEFORM, 0.0);  // SINE
  synth.setParameterValue(hibiki::Builtin3xOsc::P_VOL, 1.0);
  synth.setParameterValue(hibiki::Builtin3xOsc::P_GAIN_A, 0.0);
  synth.setParameterValue(hibiki::Builtin3xOsc::P_GAIN_S, 1.0);
  synth.setParameterValue(hibiki::Builtin3xOsc::P_FILT_TYPE, 0.25);  // LP
  synth.setParameterValue(hibiki::Builtin3xOsc::P_FILT_DEPTH, 0.5);  // neutral
  synth.setParameterValue(hibiki::Builtin3xOsc::P_VOLUME, 0.0);
  synth.setParameterValue(hibiki::Builtin3xOsc::P_FILT_CUT, 0.0);

  const int kBlocks = 8;
  const int kBlockSize = 512;
  std::vector<float> bufL(kBlockSize, 0.0f);
  std::vector<float> bufR(kBlockSize, 0.0f);
  float* outs[2] = {bufL.data(), bufR.data()};

  hibiki::HostProcessContext ctx{};
  ctx.sampleRate = 48000.0;
  ctx.tempo = 120.0;

  // Trigger A4 (440 Hz) and warm up 1 silent block so initial gain/cutoff ramps
  // settle at 0.0 cleanly before the 8-block sweep.
  hibiki::MidiNoteEvent note_on{};
  note_on.sampleOffset = 0;
  note_on.pitch = 69;
  note_on.velocity = 1.0f;
  note_on.isNoteOn = true;
  synth.process(nullptr, outs, kBlockSize, ctx, {note_on});

  float prev_sample = bufL[kBlockSize - 1];
  float max_derivative = 0.0f;
  float peak_output = 0.0f;

  for (int blk = 0; blk < kBlocks; ++blk) {
    float target = static_cast<float>(blk + 1) / static_cast<float>(kBlocks);
    synth.queueParamEvents({
        {0, hibiki::Builtin3xOsc::P_VOLUME, target},
        {0, hibiki::Builtin3xOsc::P_FILT_CUT, target},
    });
    synth.process(nullptr, outs, kBlockSize, ctx, {});
    for (int i = 0; i < kBlockSize; ++i) {
      float deriv = std::abs(bufL[i] - prev_sample);
      max_derivative = std::max(max_derivative, deriv);
      peak_output = std::max(peak_output, std::abs(bufL[i]));
      prev_sample = bufL[i];
    }
  }

  // Output must actually reach significant amplitude by block 8
  EXPECT_GT(peak_output, 0.15f);
  // Theoretical max derivative of 440 Hz sine at peak ~0.2 and 48 kHz is
  // ~0.012. With smooth ParamRamp, max sample-to-sample derivative stays
  // strictly bounded below 0.03 (no zipper step discontinuities at block
  // boundaries).
  EXPECT_LT(max_derivative, 0.03f)
      << "Detected zipper-noise step discontinuity during 8-block gain/cutoff "
         "sweep";
}

// Phase 5.3 Test: Clip-bound automation inside TimelineClip & SequencerPattern
// evaluates accurately during RenderProjectAudioBlock and round-trips through
// CaptureProjectState / ApplyProjectState.
TEST_F(ProjectTest,
       ClipBoundAutomationTimelineClipAndPatternRoundTripAndRender) {
  hibiki::ProjectState state;
  state.bpm = 120.0;  // 2 beats per second
  state.sample_rate = 48000.0;
  state.playback_mode = hibiki::SequencerPlaybackMode::SONG;

  auto* track = hibiki::GetOrCreateTrack(state, 1);
  track->track_id = state.allocEntityId();
  auto plug = std::make_unique<hibiki::MockPlugin>();
  plug->setParameterValue(0, 0.0);
  auto* plug_ptr = plug.get();
  track->plugins.push_back(std::move(plug));
  track->plugin_ids.push_back(state.allocEntityId());

  // Create a 4-beat TimelineClip placed at t = 2.0s (beats 4..8) with a
  // clip-bound automation curve sweeping param 0 from 0.1 -> 0.9 across local
  // beats 0..4.
  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip_id = state.allocEntityId();
  tc->clip = std::make_unique<hibiki::Clip>();
  tc->clip->type = hibiki::Clip::Type::MIDI;
  tc->clip->name = "Lead Phrase";
  tc->start_time_sec = 2.0;  // Beat 4
  tc->duration_beats = 4.0;  // Beats 4..8

  hibiki::ClipAutomationLane cal;
  cal.target_track_index = -1;
  cal.plugin_idx = 0;
  cal.plugin_id = track->plugin_ids[0];
  cal.param_id = 0;
  cal.param_name = "Cutoff";
  hibiki::pb::core::AutomationPoint p0;
  p0.set_time_beats(0.0f);
  p0.set_value(0.1f);
  hibiki::pb::core::AutomationPoint p1;
  p1.set_time_beats(4.0f);
  p1.set_value(0.9f);
  cal.points = {p0, p1};
  tc->clip_automation_lanes.push_back(cal);
  track->timeline_clips.push_back(std::move(tc));

  // Also attach a clip-bound automation lane to a SequencerPattern
  hibiki::SequencerPattern pat;
  pat.pattern_id = state.allocEntityId();
  pat.pattern_index = 0;
  pat.name = "Acid Pattern";
  pat.length_steps = 16;
  pat.clip_automation_lanes.push_back(cal);
  state.sequencer_patterns.push_back(pat);

  // Save/load round-trip check
  auto snap = hibiki::CaptureProjectState(state);
  hibiki::ProjectState restored;
  restored.bpm = 120.0;
  restored.sample_rate = 48000.0;
  ASSERT_TRUE(hibiki::ApplyProjectState(restored, snap).ok());
  ASSERT_EQ(restored.tracks[1]->timeline_clips.size(), 1u);
  ASSERT_EQ(restored.tracks[1]->timeline_clips[0]->clip_automation_lanes.size(),
            1u);
  ASSERT_EQ(restored.tracks[1]
                ->timeline_clips[0]
                ->clip_automation_lanes[0]
                .points.size(),
            2u);
  ASSERT_EQ(restored.sequencer_patterns.size(), 1u);
  ASSERT_EQ(restored.sequencer_patterns[0].clip_automation_lanes.size(), 1u);

  // Render midpoint of the clip: t = 3.0s (beat 6 -> local beat 2.0 -> value
  // 0.5)
  const int bs = 480;  // 10 ms
  hibiki::RenderProjectWorkspace ws;
  ws.reserve(bs);
  hibiki::HostProcessContext ctx{};
  ctx.sampleRate = 48000.0;
  ctx.tempo = 120.0;
  hibiki::RenderBlockOptions opts;
  opts.cur_bpm = 120.0;
  opts.sample_rate = 48000.0f;
  opts.cur_playing = true;
  opts.cur_playhead_sec = 3.0;  // local beat 2.0
  hibiki::RenderProjectAudioBlock(state, ctx, ws, bs, opts);

  EXPECT_NEAR(plug_ptr->getParameterValue(0), 0.5, 0.02);
}

TEST_F(ProjectTest, VocodeyReceivesOwnTrackMidiInRenderBlock) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 48000.0;

  auto* trk = hibiki::GetOrCreateTrack(state, 0);
  trk->track_id = state.allocEntityId();
  ASSERT_GE(trk->LoadPlugin("builtin://vocodey", 0, 48000.0).index, 0);
  ASSERT_EQ(trk->plugins.size(), 1u);
  // Wet = 1.0, Dry = 0.0, Volume = 1.0, Attack fast, Noise Bleed = 0.0
  trk->plugins[0]->setParameterValue(0, 0.0);  // PARAM_ATTACK (fast)
  trk->plugins[0]->setParameterValue(3, 0.0);  // PARAM_NOISE_BLEED
  trk->plugins[0]->setParameterValue(5, 0.0);  // PARAM_DRY
  trk->plugins[0]->setParameterValue(6, 1.0);  // PARAM_WET
  trk->plugins[0]->setParameterValue(7, 1.0);  // PARAM_VOLUME

  // Add a broadband modulator audio clip on Track 0 (noise/sawtooth at 220 Hz)
  auto audio_clip = std::make_unique<hibiki::Clip>();
  audio_clip->type = hibiki::Clip::Type::AUDIO;
  audio_clip->num_channels = 2;
  audio_clip->sample_rate = 48000;
  audio_clip->duration_sec = 2.0;
  audio_clip->audio_data.resize(48000 * 2 * 2, 0.0f);
  for (int i = 0; i < 48000 * 2; ++i) {
    float phase = std::fmod(i * 220.0f / 48000.0f, 1.0f);
    float s = (2.0f * phase - 1.0f) * 0.8f;
    audio_clip->audio_data[i * 2] = s;
    audio_clip->audio_data[i * 2 + 1] = s;
  }
  auto tc_audio = std::make_unique<hibiki::TimelineClip>();
  tc_audio->clip = std::move(audio_clip);
  tc_audio->start_time_sec = 0.0;
  tc_audio->duration_sec = 2.0;
  trk->timeline_clips.push_back(std::move(tc_audio));

  // Add a MIDI clip on Track 0 playing A3 (pitch 57) from beat 0 to beat 2
  auto midi_clip = std::make_unique<hibiki::Clip>();
  midi_clip->type = hibiki::Clip::Type::MIDI;
  midi_clip->duration_beats = 4.0;
  hibiki::MidiEvent on{};
  on.beats = 0.0;
  on.type = 0x90;
  on.channel = 0;
  on.note = 57;
  on.velocity = 120;
  hibiki::MidiEvent off{};
  off.beats = 2.0;
  off.type = 0x80;
  off.channel = 0;
  off.note = 57;
  off.velocity = 0;
  midi_clip->midi_events = {on, off};
  auto tc_midi = std::make_unique<hibiki::TimelineClip>();
  tc_midi->clip = std::move(midi_clip);
  tc_midi->start_time_sec = 0.0;
  tc_midi->duration_beats = 4.0;
  trk->timeline_clips.push_back(std::move(tc_midi));

  const int bs = 480;
  hibiki::RenderProjectWorkspace ws;
  ws.reserve(bs);
  hibiki::HostProcessContext ctx{};
  ctx.sampleRate = 48000.0;
  ctx.tempo = 120.0;
  hibiki::RenderBlockOptions opts;
  opts.cur_bpm = 120.0;
  opts.sample_rate = 48000.0f;
  opts.cur_playing = true;

  double max_abs = 0.0;
  for (int blk = 0; blk < 10; ++blk) {
    opts.cur_playhead_sec = blk * (bs / 48000.0);
    hibiki::RenderProjectAudioBlock(state, ctx, ws, bs, opts);
    for (int i = 0; i < bs; ++i) {
      max_abs = std::max(max_abs, std::abs(ws.mixBufferL[i]));
    }
  }
  EXPECT_GT(max_abs, 0.02)
      << "BuiltinVocodey insert FX must receive track MIDI notes and produce "
         "non-silent vocoded carrier output";
}

TEST_F(ProjectTest, VocodeyReceivesCrossTrackMidiSourceAndRoundTrips) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 48000.0;

  // Track 0: modulator audio + BuiltinVocodey, NO MIDI clip on Track 0
  auto* trk0 = hibiki::GetOrCreateTrack(state, 0);
  trk0->track_id = state.allocEntityId();
  ASSERT_GE(trk0->LoadPlugin("builtin://vocodey", 0, 48000.0).index, 0);
  trk0->plugins[0]->setParameterValue(0, 0.0);  // fast attack
  trk0->plugins[0]->setParameterValue(3, 0.0);  // no noise bleed
  trk0->plugins[0]->setParameterValue(5, 0.0);  // dry = 0
  trk0->plugins[0]->setParameterValue(6, 1.0);  // wet = 1
  trk0->plugins[0]->setParameterValue(7, 1.0);  // vol = 1
  trk0->plugin_midi_source[0] = 1;              // MIDI-to-FX from Track 1

  auto audio_clip = std::make_unique<hibiki::Clip>();
  audio_clip->type = hibiki::Clip::Type::AUDIO;
  audio_clip->num_channels = 2;
  audio_clip->sample_rate = 48000;
  audio_clip->duration_sec = 2.0;
  audio_clip->audio_data.resize(48000 * 2 * 2, 0.0f);
  for (int i = 0; i < 48000 * 2; ++i) {
    float phase = std::fmod(i * 220.0f / 48000.0f, 1.0f);
    float s = (2.0f * phase - 1.0f) * 0.8f;
    audio_clip->audio_data[i * 2] = s;
    audio_clip->audio_data[i * 2 + 1] = s;
  }
  auto tc_audio = std::make_unique<hibiki::TimelineClip>();
  tc_audio->clip = std::move(audio_clip);
  tc_audio->start_time_sec = 0.0;
  tc_audio->duration_sec = 2.0;
  trk0->timeline_clips.push_back(std::move(tc_audio));

  // Track 1: MIDI source track playing C4 (pitch 60)
  auto* trk1 = hibiki::GetOrCreateTrack(state, 1);
  trk1->track_id = state.allocEntityId();
  auto midi_clip = std::make_unique<hibiki::Clip>();
  midi_clip->type = hibiki::Clip::Type::MIDI;
  midi_clip->duration_beats = 4.0;
  hibiki::MidiEvent on{};
  on.beats = 0.0;
  on.type = 0x90;
  on.channel = 0;
  on.note = 60;
  on.velocity = 120;
  hibiki::MidiEvent off{};
  off.beats = 2.0;
  off.type = 0x80;
  off.channel = 0;
  off.note = 60;
  off.velocity = 0;
  midi_clip->midi_events = {on, off};
  auto tc_midi = std::make_unique<hibiki::TimelineClip>();
  tc_midi->clip = std::move(midi_clip);
  tc_midi->start_time_sec = 0.0;
  tc_midi->duration_beats = 4.0;
  trk1->timeline_clips.push_back(std::move(tc_midi));

  // Verify CaptureProjectState / ApplyProjectState round-trips
  // midi_source_track_index
  auto snap = hibiki::CaptureProjectState(state);
  hibiki::ProjectState restored;
  restored.bpm = 120.0;
  restored.sample_rate = 48000.0;
  ASSERT_TRUE(hibiki::ApplyProjectState(restored, snap).ok());
  ASSERT_EQ(restored.tracks[0]->plugin_midi_source.count(0), 1u);
  EXPECT_EQ(restored.tracks[0]->plugin_midi_source[0], 1);

  const int bs = 480;
  hibiki::RenderProjectWorkspace ws;
  ws.reserve(bs);
  hibiki::HostProcessContext ctx{};
  ctx.sampleRate = 48000.0;
  ctx.tempo = 120.0;
  hibiki::RenderBlockOptions opts;
  opts.cur_bpm = 120.0;
  opts.sample_rate = 48000.0f;
  opts.cur_playing = true;

  double max_abs = 0.0;
  for (int blk = 0; blk < 10; ++blk) {
    opts.cur_playhead_sec = blk * (bs / 48000.0);
    hibiki::RenderProjectAudioBlock(state, ctx, ws, bs, opts);
    for (int i = 0; i < bs; ++i) {
      max_abs = std::max(max_abs, std::abs(ws.mixBufferL[i]));
    }
  }
  EXPECT_GT(max_abs, 0.02)
      << "BuiltinVocodey on Track 0 must receive cross-track MIDI from Track 1";
}

TEST_F(ProjectTest, MidiEffectsChainRunsBeforeGeneratorAndRoundTrips) {
  class MidiRecordingInstrument : public hibiki::MockPlugin {
   public:
    void process(float** /*inputs*/, float** outputs, int num_samples,
                 const hibiki::HostProcessContext& /*context*/,
                 const std::vector<hibiki::MidiNoteEvent>& events,
                 float** /*sidechain*/ = nullptr) override {
      for (const auto& ev : events) {
        if (ev.isNoteOn) recorded_pitches.push_back(ev.pitch);
      }
      if (outputs && outputs[0] && outputs[1]) {
        std::fill_n(outputs[0], num_samples, 0.0f);
        std::fill_n(outputs[1], num_samples, 0.0f);
      }
    }
    std::vector<int> recorded_pitches;
  };

  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 48000.0;

  auto* trk = hibiki::GetOrCreateTrack(state, 0);
  trk->track_id = state.allocEntityId();
  auto rec = std::make_unique<MidiRecordingInstrument>();
  auto* rec_ptr = rec.get();
  trk->plugins.push_back(std::move(rec));
  trk->plugin_ids.push_back(state.allocEntityId());

  // Add ArpGen -> ScaleLock (C Natural Minor) pre-generator MIDI FX chain
  auto arp = hibiki::CreateBuiltinMidiEffect("midi://arp");
  ASSERT_NE(arp, nullptr);
  arp->setParameterValue(0, 0.0);        // Up
  arp->setParameterValue(1, 0.0);        // 1 octave
  arp->setParameterValue(2, 4.0 / 7.0);  // 1/16 rate
  arp->setParameterValue(3, 0.5);        // 50% gate
  trk->midi_effects.push_back({std::move(arp), state.allocEntityId(), false});

  auto scale = hibiki::CreateBuiltinMidiEffect("midi://scale");
  ASSERT_NE(scale, nullptr);
  scale->setParameterValue(0, 0.0);         // Root C
  scale->setParameterValue(1, 1.0 / 14.0);  // Natural Minor
  scale->setParameterValue(2, 0.0);         // Snap
  trk->midi_effects.push_back({std::move(scale), state.allocEntityId(), false});

  // Verify CaptureProjectState / ApplyProjectState round-trips midi_effects
  auto snap = hibiki::CaptureProjectState(state);
  hibiki::ProjectState restored;
  restored.bpm = 120.0;
  restored.sample_rate = 48000.0;
  ASSERT_TRUE(hibiki::ApplyProjectState(restored, snap).ok());
  ASSERT_EQ(restored.tracks[0]->midi_effects.size(), 2u);
  EXPECT_EQ(restored.tracks[0]->midi_effects[0].effect->getPath(),
            "midi://arp");
  EXPECT_EQ(restored.tracks[0]->midi_effects[1].effect->getPath(),
            "midi://scale");

  // Hold C-minor triad (C4, Eb4, G4) in a MIDI clip from beat 0 to beat 2
  auto midi_clip = std::make_unique<hibiki::Clip>();
  midi_clip->type = hibiki::Clip::Type::MIDI;
  midi_clip->duration_beats = 4.0;
  for (uint8_t note : {uint8_t{60}, uint8_t{63}, uint8_t{67}}) {
    midi_clip->midi_events.push_back({0.0, 0x90, 0, note, 110});
    midi_clip->midi_events.push_back({2.0, 0x80, 0, note, 0});
  }
  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip = std::move(midi_clip);
  tc->start_time_sec = 0.0;
  tc->duration_beats = 4.0;
  trk->timeline_clips.push_back(std::move(tc));

  const int bs = 1000;
  hibiki::RenderProjectWorkspace ws;
  ws.reserve(bs);
  hibiki::HostProcessContext ctx{};
  ctx.sampleRate = 48000.0;
  ctx.tempo = 120.0;
  hibiki::RenderBlockOptions opts;
  opts.cur_bpm = 120.0;
  opts.sample_rate = 48000.0f;
  opts.cur_playing = true;

  for (int blk = 0; blk < 24; ++blk) {
    opts.cur_playhead_sec = blk * (bs / 48000.0);
    hibiki::RenderProjectAudioBlock(state, ctx, ws, bs, opts);
  }

  ASSERT_EQ(rec_ptr->recorded_pitches.size(), 4u)
      << "ArpGen -> ScaleLock must expand held C-minor triad into 4 1/16th "
         "notes over 0.5s at 120 BPM";
  const std::vector<int> expected = {60, 63, 67, 60};
  EXPECT_EQ(rec_ptr->recorded_pitches, expected);
}

TEST_F(ProjectTest, AutoCrossfadeProducesConstantPowerOverlap) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 48000.0;
  state.playback_mode = hibiki::SequencerPlaybackMode::SONG;

  auto* trk = hibiki::GetOrCreateTrack(state, 0);
  trk->volume = 1.0f;

  // Clip A: [0.0, 1.0] sec, sine wave 480 Hz (amplitude 0.5)
  // Clip B: [0.5, 1.5] sec, cosine wave 480 Hz (amplitude 0.5, orthogonal to
  // A!) Because sin & cos are orthogonal, an exact equal-power crossfade
  // cos(u*pi/2)*A + sin(u*pi/2)*B has constant instantaneous amplitude = 0.5
  // across the entire overlap window [0.5, 1.0]!
  const int sr = 48000;
  auto makeClip = [&](double start_sec, bool use_cos) {
    auto tc = std::make_unique<hibiki::TimelineClip>();
    tc->clip_id = state.allocEntityId();
    tc->clip = std::make_unique<hibiki::Clip>();
    tc->clip->type = hibiki::Clip::Type::AUDIO;
    tc->clip->num_channels = 2;
    tc->start_time_sec = start_sec;
    tc->duration_sec = 1.0;
    tc->clip->duration_sec = 1.0;
    tc->clip->audio_data.resize(static_cast<size_t>(sr) * 2, 0.0f);
    for (int i = 0; i < sr; ++i) {
      double ph = 2.0 * 3.14159265358979323846 * 480.0 * i / sr;
      float v =
          static_cast<float>(0.5 * (use_cos ? std::cos(ph) : std::sin(ph)));
      tc->clip->audio_data[i * 2] = v;
      tc->clip->audio_data[i * 2 + 1] = v;
    }
    return tc;
  };
  trk->timeline_clips.push_back(makeClip(0.0, false));
  trk->timeline_clips.push_back(makeClip(0.5, true));

  const int bs = 480;  // 10 ms blocks (exact 4.8 cycles of 480 Hz ->
                       // 480/100=4.8, let's use 1000=10 cycles)
  (void)bs;
  const int block = 1000;
  hibiki::RenderProjectWorkspace ws;
  ws.reserve(block);
  hibiki::HostProcessContext ctx{};
  ctx.sampleRate = 48000.0;
  ctx.tempo = 120.0;
  hibiki::RenderBlockOptions opts;
  opts.cur_bpm = 120.0;
  opts.sample_rate = 48000.0f;
  opts.cur_playing = true;

  auto measureRmsAt = [&](double t_sec) {
    opts.cur_playhead_sec = t_sec;
    hibiki::RenderProjectAudioBlock(state, ctx, ws, block, opts);
    double sum_sq = 0.0;
    for (int i = 0; i < block; ++i) {
      sum_sq += ws.mixBufferL[i] * ws.mixBufferL[i];
    }
    return std::sqrt(sum_sq / block);
  };

  const double rms_before = measureRmsAt(0.2);   // Clip A only
  const double rms_mid_xf = measureRmsAt(0.75);  // Midpoint of auto-crossfade
  const double rms_after = measureRmsAt(1.2);    // Clip B only

  // Constant-power crossfade maintains identical RMS across before, midpoint,
  // and after.
  EXPECT_GT(rms_before, 0.15);
  EXPECT_NEAR(rms_mid_xf, rms_before, 1e-4);
  EXPECT_NEAR(rms_after, rms_before, 1e-4);
}

TEST_F(ProjectTest, ClipFadeCurvesGainAndReverseRenderAndRoundTrip) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 48000.0;
  state.playback_mode = hibiki::SequencerPlaybackMode::SONG;

  auto* trk = hibiki::GetOrCreateTrack(state, 0);
  trk->volume = 1.0f;

  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip_id = state.allocEntityId();
  tc->clip = std::make_unique<hibiki::Clip>();
  tc->clip->type = hibiki::Clip::Type::AUDIO;
  tc->clip->num_channels = 2;
  tc->start_time_sec = 0.0;
  tc->duration_sec = 1.0;
  tc->clip->duration_sec = 1.0;
  tc->fade_curve = 2;     // S_CURVE
  tc->gain_db = 6.0206f;  // ~2.0x linear
  tc->reversed = true;
  // Ramp from 0.0 to 0.5 over 1.0s
  const int sr = 48000;
  tc->clip->audio_data.resize(static_cast<size_t>(sr) * 2, 0.0f);
  for (int i = 0; i < sr; ++i) {
    float v = static_cast<float>(0.5 * i / (sr - 1));
    tc->clip->audio_data[i * 2] = v;
    tc->clip->audio_data[i * 2 + 1] = v;
  }
  trk->timeline_clips.push_back(std::move(tc));

  // Verify proto serialization round-trip preserves fade_curve, gain_db,
  // reversed.
  auto data = hibiki::CaptureProjectState(state);
  hibiki::ProjectState restored;
  restored.sample_rate = 48000.0;
  ASSERT_THAT(hibiki::ApplyProjectState(restored, data), IsOk());
  ASSERT_EQ(restored.tracks[0]->timeline_clips.size(), 1u);
  EXPECT_EQ(restored.tracks[0]->timeline_clips[0]->fade_curve, 2);
  EXPECT_NEAR(restored.tracks[0]->timeline_clips[0]->gain_db, 6.0206f, 1e-3f);
  EXPECT_TRUE(restored.tracks[0]->timeline_clips[0]->reversed);

  // Render first block at t=0.0: reversed ramp starts at 0.5, scaled by +6dB
  // (2x) through center pan law (1/sqrt(2)) and default master volume (0.82) ->
  // ~0.58.
  const int block = 256;
  hibiki::RenderProjectWorkspace ws;
  ws.reserve(block);
  hibiki::HostProcessContext ctx{};
  ctx.sampleRate = 48000.0;
  ctx.tempo = 120.0;
  hibiki::RenderBlockOptions opts;
  opts.cur_bpm = 120.0;
  opts.sample_rate = 48000.0f;
  opts.cur_playing = true;
  opts.cur_playhead_sec = 0.0;
  hibiki::RenderProjectAudioBlock(state, ctx, ws, block, opts);
  const double boosted_s0 = ws.mixBufferL[0];
  EXPECT_GT(boosted_s0, 0.5);
  EXPECT_GT(boosted_s0, ws.mixBufferL[block - 1]);

  // Verify 0 dB produces exact 0.5x amplitude of +6.0206 dB.
  state.tracks[0]->timeline_clips[0]->gain_db = 0.0f;
  hibiki::RenderProjectAudioBlock(state, ctx, ws, block, opts);
  EXPECT_NEAR(boosted_s0 / ws.mixBufferL[0], 2.0, 0.01);
}

TEST_F(ProjectTest, TrackAutoHoldCurvePitchBendAndGhostSidechain) {
  hibiki::ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 48000.0;
  state.playback_mode = hibiki::SequencerPlaybackMode::SONG;

  // 1. Verify Hold / Step automation curve holds p0 flat until p1.
  std::vector<hibiki::pb::core::AutomationPoint> hpts(2);
  hpts[0].set_time_beats(0.0f);
  hpts[0].set_value(0.2f);
  hpts[0].set_hold(true);
  hpts[1].set_time_beats(4.0f);
  hpts[1].set_value(0.9f);
  EXPECT_FLOAT_EQ(hibiki::EvaluateAutomationPoints(hpts, 2.0), 0.2f);
  EXPECT_FLOAT_EQ(hibiki::EvaluateAutomationPoints(hpts, 3.99), 0.2f);
  EXPECT_FLOAT_EQ(hibiki::EvaluateAutomationPoints(hpts, 4.0), 0.9f);

  // 2. Track-level automation (Volume, Pan, Mute, AuxSend) + MIDI Pitch Bend
  auto* trk0 = hibiki::GetOrCreateTrack(state, 0);
  trk0->track_id = state.allocEntityId();
  ASSERT_GE(trk0->LoadPlugin("builtin://3xosc", 0, 48000.0).index, 0);
  trk0->aux_sends.push_back({1, 0.0f, false});

  // MIDI clip with Note On C4 (60) + Pitch Bend +1.0 (0x7F, 0x7F -> +12
  // semitones)
  auto mc = std::make_unique<hibiki::Clip>();
  mc->type = hibiki::Clip::Type::MIDI;
  mc->duration_beats = 4.0;
  mc->midi_events.push_back({0.0, 0x90, 0, 60, 110});
  mc->midi_events.push_back({0.0, 0xE0, 0, 0x7F, 0x7F});  // Full up bend
  auto mtc = std::make_unique<hibiki::TimelineClip>();
  mtc->clip_id = state.allocEntityId();
  mtc->clip = std::move(mc);
  mtc->start_time_sec = 0.0;
  mtc->duration_beats = 4.0;
  trk0->timeline_clips.push_back(std::move(mtc));

  // Track-level Volume automation: 0.75 -> volume 1.5, Pan 1.0 -> +1.0, Aux0 ->
  // 0.8
  auto addTrackAuto = [&](uint32_t param, float val) {
    hibiki::AutomationLane lane;
    lane.plugin_idx = hibiki::kTrackAutomationPluginIdx;
    lane.param_id = param;
    auto ac = std::make_unique<hibiki::Clip>();
    ac->type = hibiki::Clip::Type::AUTOMATION;
    ac->duration_beats = 4.0;
    hibiki::pb::core::AutomationPoint pt;
    pt.set_time_beats(0.0f);
    pt.set_value(val);
    pt.set_hold(true);
    ac->automation_points.push_back(pt);
    auto atc = std::make_unique<hibiki::TimelineClip>();
    atc->clip_id = state.allocEntityId();
    atc->clip = std::move(ac);
    atc->start_time_sec = 0.0;
    atc->duration_beats = 4.0;
    lane.clips.push_back(std::move(atc));
    trk0->automation_lanes.push_back(std::move(lane));
  };
  addTrackAuto(hibiki::TRACK_AUTO_VOLUME, 0.75f);
  addTrackAuto(hibiki::TRACK_AUTO_PAN, 1.0f);
  addTrackAuto(hibiki::TRACK_AUTO_AUX_SEND_0, 0.8f);

  // 3. Pre-fader Ghost Sidechain round-trip check
  auto* trk1 = hibiki::GetOrCreateTrack(state, 1);
  trk1->track_id = state.allocEntityId();
  ASSERT_GE(trk1->LoadPlugin("builtin://compressor", 0, 48000.0).index, 0);
  trk1->plugin_sidechain[0] = {0, true};  // pre_fader = true (Ghost Kick!)

  auto snap = hibiki::CaptureProjectState(state);
  hibiki::ProjectState restored;
  restored.sample_rate = 48000.0;
  ASSERT_THAT(hibiki::ApplyProjectState(restored, snap), IsOk());
  ASSERT_TRUE(restored.tracks[1]->plugin_sidechain.count(0) == 1);
  EXPECT_EQ(restored.tracks[1]->plugin_sidechain[0].source_track_index, 0);
  EXPECT_TRUE(restored.tracks[1]->plugin_sidechain[0].pre_fader);

  // Render a block on `state` and verify track automation updated live fields!
  const int bs = 512;
  hibiki::RenderProjectWorkspace ws;
  ws.reserve(bs);
  hibiki::HostProcessContext ctx{};
  ctx.sampleRate = 48000.0;
  ctx.tempo = 120.0;
  hibiki::RenderBlockOptions opts;
  opts.cur_bpm = 120.0;
  opts.sample_rate = 48000.0f;
  opts.cur_playing = true;
  opts.cur_playhead_sec = 0.0;
  hibiki::RenderProjectAudioBlock(state, ctx, ws, bs, opts);

  EXPECT_NEAR(trk0->volume, 1.5f, 1e-4f);
  EXPECT_NEAR(trk0->pan, 1.0f, 1e-4f);
  EXPECT_NEAR(trk0->aux_sends[0].level, 0.8f, 1e-4f);
}

}  // namespace hibiki
