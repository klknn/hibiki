#include "engine/commands/commands.hpp"

#include <gtest/gtest.h>

#include "engine/commands/dispatcher.hpp"
#include "engine/core/audio_file.hpp"
#include "engine/core/clip.hpp"
#include "engine/core/track.hpp"
#include "engine/ipc/ipc.hpp"
#include "engine/plugin/mock_plugin.hpp"
#include "engine/test_utils.hpp"

namespace hibiki {

class CommandsTest : public ::testing::Test {
 protected:
  hibiki::ProjectState state;
  hibiki::HistoryManager history;

  void SetUp() override {
    hibiki::g_ipc_enabled = false;
    state.bpm = 120.0;
    state.sample_rate = 44100.0;
  }
};

// ─── Project commands ───────────────────────────────────────────────

TEST_F(CommandsTest, SetBpm) {
  // Create a track with timeline clip and automation clip
  auto track = hibiki::GetOrCreateTrack(state, 0);
  track->AddTimelineClip("", 2.0, state.bpm, 4.0, state.sample_rate);

  // Add an automation lane and clip
  hibiki::pb::commands::AutomationCmd add_lane;
  add_lane.set_action(hibiki::pb::commands::AutomationCmd::ACTION_ADD_LANE);
  add_lane.mutable_target()->set_track_index(0);
  add_lane.mutable_target()->set_plugin_index(0);
  add_lane.set_param_id(1);
  hibiki::handleAutomationCmd(add_lane, state, history);

  hibiki::pb::commands::AutomationCmd add_clip;
  add_clip.set_action(hibiki::pb::commands::AutomationCmd::ACTION_ADD_CLIP);
  add_clip.mutable_target()->set_track_index(0);
  add_clip.mutable_target()->set_lane_index(0);
  add_clip.set_start_time_sec(3.0);
  add_clip.set_duration_beats(2.0);
  hibiki::handleAutomationCmd(add_clip, state, history);

  // Set transport parameters
  state.playhead_pos_sec = 4.0;
  state.loop_start_sec = 1.0;
  state.loop_end_sec = 5.0;

  hibiki::pb::commands::ProjectCmd cmd;
  cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_SET_BPM);
  cmd.set_bpm(60.0f);  // 120 -> 60 (factor of 2.0)

  hibiki::handleProjectCmd(cmd, state, history);
  EXPECT_FLOAT_EQ(state.bpm, 60.0f);

  // Verify that all positions/times are scaled by old_bpm/new_bpm = 120/60
  // = 2.0
  EXPECT_DOUBLE_EQ(track->timeline_clips[0]->start_time_sec, 4.0);
  ASSERT_EQ(track->automation_lanes.size(), 1u);
  ASSERT_EQ(track->automation_lanes[0].clips.size(), 1u);
  EXPECT_DOUBLE_EQ(track->automation_lanes[0].clips[0]->start_time_sec, 6.0);

  EXPECT_DOUBLE_EQ(state.playhead_pos_sec, 8.0);
  EXPECT_DOUBLE_EQ(state.loop_start_sec, 2.0);
  EXPECT_DOUBLE_EQ(state.loop_end_sec, 10.0);
}

TEST_F(CommandsTest, Quit) {
  hibiki::pb::commands::ProjectCmd cmd;
  cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_QUIT);

  EXPECT_FALSE(state.quit);
  hibiki::handleProjectCmd(cmd, state, history);
  EXPECT_TRUE(state.quit);
}

// ─── Transport commands ─────────────────────────────────────────────

TEST_F(CommandsTest, PlayAndStop) {
  hibiki::pb::commands::TransportCmd play;
  play.set_action(hibiki::pb::commands::TransportCmd::ACTION_PLAY);

  EXPECT_FALSE(state.is_timeline_playing);
  hibiki::handleTransportCmd(play, state);
  EXPECT_TRUE(state.is_timeline_playing);

  hibiki::pb::commands::TransportCmd stop;
  stop.set_action(hibiki::pb::commands::TransportCmd::ACTION_STOP);
  hibiki::handleTransportCmd(stop, state);
  EXPECT_FALSE(state.is_timeline_playing);
}

TEST_F(CommandsTest, Seek) {
  hibiki::pb::commands::TransportCmd cmd;
  cmd.set_action(hibiki::pb::commands::TransportCmd::ACTION_SEEK);
  cmd.set_seek_pos(5.0f);

  hibiki::handleTransportCmd(cmd, state);
  EXPECT_FLOAT_EQ(state.playhead_pos_sec, 5.0f);
}

// ─── Automation commands ────────────────────────────────────────────

TEST_F(CommandsTest, AddAndRemoveAutomationLane) {
  // Create a track first
  hibiki::GetOrCreateTrack(state, 0);

  // Add lane
  hibiki::pb::commands::AutomationCmd add;
  add.set_action(hibiki::pb::commands::AutomationCmd::ACTION_ADD_LANE);
  add.mutable_target()->set_track_index(0);
  add.mutable_target()->set_plugin_index(0);
  add.set_param_id(1);

  hibiki::handleAutomationCmd(add, state, history);
  ASSERT_EQ(state.tracks[0]->automation_lanes.size(), 1);
  EXPECT_EQ(state.tracks[0]->automation_lanes[0].param_id, 1u);

  // Remove lane
  hibiki::pb::commands::AutomationCmd rm;
  rm.set_action(hibiki::pb::commands::AutomationCmd::ACTION_REMOVE_LANE);
  rm.mutable_target()->set_track_index(0);
  rm.mutable_target()->set_lane_index(0);

  hibiki::handleAutomationCmd(rm, state, history);
  EXPECT_EQ(state.tracks[0]->automation_lanes.size(), 0);
}

TEST_F(CommandsTest, AddAutomationClip) {
  auto track = hibiki::GetOrCreateTrack(state, 0);
  track->AddAutomationLane(0, 1);

  hibiki::pb::commands::AutomationCmd cmd;
  cmd.set_action(hibiki::pb::commands::AutomationCmd::ACTION_ADD_CLIP);
  cmd.mutable_target()->set_track_index(0);
  cmd.mutable_target()->set_lane_index(0);
  cmd.set_start_time_sec(1.0f);
  cmd.set_duration_beats(4.0f);

  hibiki::handleAutomationCmd(cmd, state, history);

  auto& lane = track->automation_lanes[0];
  ASSERT_EQ(lane.clips.size(), 1);
  EXPECT_FLOAT_EQ(lane.clips[0]->start_time_sec, 1.0f);
  EXPECT_FLOAT_EQ(lane.clips[0]->duration_beats, 4.0f);
  EXPECT_EQ(lane.clips[0]->clip->type, hibiki::Clip::Type::AUTOMATION);
}

TEST_F(CommandsTest, RemoveAutomationClip) {
  auto track = hibiki::GetOrCreateTrack(state, 0);
  track->AddAutomationLane(0, 1);
  // Add a clip directly
  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip = std::make_unique<hibiki::Clip>();
  tc->clip->type = hibiki::Clip::Type::AUTOMATION;
  tc->start_time_sec = 2.0;
  tc->duration_beats = 4.0;
  track->automation_lanes[0].clips.push_back(std::move(tc));

  ASSERT_EQ(track->automation_lanes[0].clips.size(), 1);

  hibiki::pb::commands::AutomationCmd cmd;
  cmd.set_action(hibiki::pb::commands::AutomationCmd::ACTION_REMOVE_CLIP);
  cmd.mutable_target()->set_track_index(0);
  cmd.mutable_target()->set_lane_index(0);
  cmd.set_clip_index(0);

  hibiki::handleAutomationCmd(cmd, state, history);
  EXPECT_EQ(track->automation_lanes[0].clips.size(), 0);
}

TEST_F(CommandsTest, MoveAutomationClip) {
  auto track = hibiki::GetOrCreateTrack(state, 0);
  track->AddAutomationLane(0, 1);
  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip = std::make_unique<hibiki::Clip>();
  tc->clip->type = hibiki::Clip::Type::AUTOMATION;
  tc->start_time_sec = 1.0;
  tc->duration_beats = 4.0;
  track->automation_lanes[0].clips.push_back(std::move(tc));

  hibiki::pb::commands::AutomationCmd cmd;
  cmd.set_action(hibiki::pb::commands::AutomationCmd::ACTION_MOVE_CLIP);
  cmd.mutable_target()->set_track_index(0);
  cmd.mutable_target()->set_lane_index(0);
  cmd.set_clip_index(0);
  cmd.set_start_time_sec(5.0f);

  hibiki::handleAutomationCmd(cmd, state, history);
  EXPECT_FLOAT_EQ(track->automation_lanes[0].clips[0]->start_time_sec, 5.0f);
}

TEST_F(CommandsTest, ResizeAutomationClip) {
  auto track = hibiki::GetOrCreateTrack(state, 0);
  track->AddAutomationLane(0, 1);
  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip = std::make_unique<hibiki::Clip>();
  tc->clip->type = hibiki::Clip::Type::AUTOMATION;
  tc->start_time_sec = 0.0;
  tc->duration_beats = 4.0;
  track->automation_lanes[0].clips.push_back(std::move(tc));

  hibiki::pb::commands::AutomationCmd cmd;
  cmd.set_action(hibiki::pb::commands::AutomationCmd::ACTION_RESIZE_CLIP);
  cmd.mutable_target()->set_track_index(0);
  cmd.mutable_target()->set_lane_index(0);
  cmd.set_clip_index(0);
  cmd.set_duration_beats(8.0f);

  hibiki::handleAutomationCmd(cmd, state, history);
  EXPECT_FLOAT_EQ(track->automation_lanes[0].clips[0]->duration_beats, 8.0f);
  EXPECT_FLOAT_EQ(track->automation_lanes[0].clips[0]->clip->duration_beats,
                  8.0f);
}

TEST_F(CommandsTest, RenameAutomationClip) {
  auto track = hibiki::GetOrCreateTrack(state, 0);
  track->AddAutomationLane(0, 1);
  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip = std::make_unique<hibiki::Clip>();
  tc->clip->type = hibiki::Clip::Type::AUTOMATION;
  tc->clip->name = "Old Name";
  track->automation_lanes[0].clips.push_back(std::move(tc));

  hibiki::pb::commands::AutomationCmd cmd;
  cmd.set_action(hibiki::pb::commands::AutomationCmd::ACTION_RENAME_CLIP);
  cmd.mutable_target()->set_track_index(0);
  cmd.mutable_target()->set_lane_index(0);
  cmd.set_clip_index(0);
  cmd.set_clip_name("Volume Swell");

  hibiki::handleAutomationCmd(cmd, state, history);
  EXPECT_EQ(track->automation_lanes[0].clips[0]->clip->name, "Volume Swell");
}

TEST_F(CommandsTest, UpdateAutomationPoints) {
  auto track = hibiki::GetOrCreateTrack(state, 0);
  track->AddAutomationLane(0, 1);
  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip = std::make_unique<hibiki::Clip>();
  tc->clip->type = hibiki::Clip::Type::AUTOMATION;
  track->automation_lanes[0].clips.push_back(std::move(tc));

  hibiki::pb::commands::AutomationCmd cmd;
  cmd.set_action(hibiki::pb::commands::AutomationCmd::ACTION_UPDATE_POINTS);
  cmd.mutable_target()->set_track_index(0);
  cmd.mutable_target()->set_lane_index(0);
  cmd.set_clip_index(0);

  auto* pt1 = cmd.add_points();
  pt1->set_time_beats(0.0f);
  pt1->set_value(0.0f);
  pt1->set_tension(0.0f);

  auto* pt2 = cmd.add_points();
  pt2->set_time_beats(4.0f);
  pt2->set_value(1.0f);
  pt2->set_tension(0.5f);

  // Add out of order to test sorting
  auto* pt3 = cmd.add_points();
  pt3->set_time_beats(2.0f);
  pt3->set_value(0.5f);
  pt3->set_tension(-0.3f);

  hibiki::handleAutomationCmd(cmd, state, history);

  auto& points = track->automation_lanes[0].clips[0]->clip->automation_points;
  ASSERT_EQ(points.size(), 3);
  // Points should be sorted by time_beats
  EXPECT_FLOAT_EQ(points[0].time_beats(), 0.0f);
  EXPECT_FLOAT_EQ(points[1].time_beats(), 2.0f);
  EXPECT_FLOAT_EQ(points[2].time_beats(), 4.0f);
  // Check values
  EXPECT_FLOAT_EQ(points[1].value(), 0.5f);
  EXPECT_FLOAT_EQ(points[1].tension(), -0.3f);
}

TEST_F(CommandsTest, UpdateAutomationPointsClampsValues) {
  auto track = hibiki::GetOrCreateTrack(state, 0);
  track->AddAutomationLane(0, 1);
  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip = std::make_unique<hibiki::Clip>();
  tc->clip->type = hibiki::Clip::Type::AUTOMATION;
  track->automation_lanes[0].clips.push_back(std::move(tc));

  hibiki::pb::commands::AutomationCmd cmd;
  cmd.set_action(hibiki::pb::commands::AutomationCmd::ACTION_UPDATE_POINTS);
  cmd.mutable_target()->set_track_index(0);
  cmd.mutable_target()->set_lane_index(0);
  cmd.set_clip_index(0);

  auto* pt = cmd.add_points();
  pt->set_time_beats(0.0f);
  pt->set_value(2.0f);     // Over max (should clamp to 1.0)
  pt->set_tension(-5.0f);  // Under min (should clamp to -1.0)

  hibiki::handleAutomationCmd(cmd, state, history);

  auto& points = track->automation_lanes[0].clips[0]->clip->automation_points;
  ASSERT_EQ(points.size(), 1);
  EXPECT_FLOAT_EQ(points[0].value(), 1.0f);
  EXPECT_FLOAT_EQ(points[0].tension(), -1.0f);
}

// ─── Automation edge cases ──────────────────────────────────────────

TEST_F(CommandsTest, AutomationCmdInvalidTrack) {
  // Should not crash when targeting a non-existent track
  hibiki::pb::commands::AutomationCmd cmd;
  cmd.set_action(hibiki::pb::commands::AutomationCmd::ACTION_ADD_CLIP);
  cmd.mutable_target()->set_track_index(99);
  cmd.mutable_target()->set_lane_index(0);

  EXPECT_NO_FATAL_FAILURE(hibiki::handleAutomationCmd(cmd, state, history));
}

TEST_F(CommandsTest, AutomationCmdInvalidLane) {
  hibiki::GetOrCreateTrack(state, 0);

  hibiki::pb::commands::AutomationCmd cmd;
  cmd.set_action(hibiki::pb::commands::AutomationCmd::ACTION_ADD_CLIP);
  cmd.mutable_target()->set_track_index(0);
  cmd.mutable_target()->set_lane_index(99);

  EXPECT_NO_FATAL_FAILURE(hibiki::handleAutomationCmd(cmd, state, history));
}

TEST_F(CommandsTest, AutomationCmdInvalidClipIndex) {
  auto track = hibiki::GetOrCreateTrack(state, 0);
  track->AddAutomationLane(0, 1);

  hibiki::pb::commands::AutomationCmd cmd;
  cmd.set_action(hibiki::pb::commands::AutomationCmd::ACTION_MOVE_CLIP);
  cmd.mutable_target()->set_track_index(0);
  cmd.mutable_target()->set_lane_index(0);
  cmd.set_clip_index(99);
  cmd.set_start_time_sec(5.0f);

  EXPECT_NO_FATAL_FAILURE(hibiki::handleAutomationCmd(cmd, state, history));
}

// ─── Track commands ─────────────────────────────────────────────────

TEST_F(CommandsTest, StopTrack) {
  hibiki::GetOrCreateTrack(state, 0);

  hibiki::pb::commands::TrackCmd cmd;
  cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_STOP);
  cmd.mutable_target()->set_track_index(0);

  EXPECT_NO_FATAL_FAILURE(hibiki::handleTrackCmd(cmd, state, history));
}

// ─── Plugin editor commands ─────────────────────────────────────────

TEST_F(CommandsTest, ShowPluginGuiInvalidTrack) {
  // No tracks created  Eshould not crash
  hibiki::pb::commands::PluginCmd cmd;
  cmd.set_action(hibiki::pb::commands::PluginCmd::ACTION_SHOW_GUI);
  cmd.mutable_target()->set_track_index(99);
  cmd.mutable_target()->set_plugin_index(0);

  EXPECT_NO_FATAL_FAILURE(hibiki::handlePluginCmd(cmd, state, history));
}

TEST_F(CommandsTest, StopPluginGuiInvalidTrack) {
  hibiki::pb::commands::PluginCmd cmd;
  cmd.set_action(hibiki::pb::commands::PluginCmd::ACTION_STOP_GUI);
  cmd.mutable_target()->set_track_index(99);
  cmd.mutable_target()->set_plugin_index(0);

  EXPECT_NO_FATAL_FAILURE(hibiki::handlePluginCmd(cmd, state, history));
}

TEST_F(CommandsTest, GetEditorFrameNoPlugin) {
  // Create a track but no plugin  Eshould not crash
  hibiki::GetOrCreateTrack(state, 0);

  hibiki::pb::commands::PluginCmd cmd;
  cmd.set_action(hibiki::pb::commands::PluginCmd::ACTION_GET_EDITOR_FRAME);
  cmd.mutable_target()->set_track_index(0);
  cmd.mutable_target()->set_plugin_index(0);

  EXPECT_NO_FATAL_FAILURE(hibiki::handlePluginCmd(cmd, state, history));
}

TEST_F(CommandsTest, GetEditorFrameInvalidTrack) {
  hibiki::pb::commands::PluginCmd cmd;
  cmd.set_action(hibiki::pb::commands::PluginCmd::ACTION_GET_EDITOR_FRAME);
  cmd.mutable_target()->set_track_index(99);
  cmd.mutable_target()->set_plugin_index(0);

  EXPECT_NO_FATAL_FAILURE(hibiki::handlePluginCmd(cmd, state, history));
}

TEST_F(CommandsTest, SendEditorInputNoPlugin) {
  hibiki::GetOrCreateTrack(state, 0);

  hibiki::pb::commands::PluginCmd cmd;
  cmd.set_action(hibiki::pb::commands::PluginCmd::ACTION_SEND_EDITOR_INPUT);
  cmd.mutable_target()->set_track_index(0);
  cmd.mutable_target()->set_plugin_index(0);
  cmd.set_input_type(0);  // MOUSE_MOVE
  cmd.set_input_x(100);
  cmd.set_input_y(200);

  EXPECT_NO_FATAL_FAILURE(hibiki::handlePluginCmd(cmd, state, history));
}

TEST_F(CommandsTest, SendEditorInputInvalidTrack) {
  hibiki::pb::commands::PluginCmd cmd;
  cmd.set_action(hibiki::pb::commands::PluginCmd::ACTION_SEND_EDITOR_INPUT);
  cmd.mutable_target()->set_track_index(99);
  cmd.mutable_target()->set_plugin_index(0);
  cmd.set_input_type(1);  // MOUSE_DOWN

  EXPECT_NO_FATAL_FAILURE(hibiki::handlePluginCmd(cmd, state, history));
}

TEST_F(CommandsTest, MidiClipDurationUpdate) {
  auto track = hibiki::GetOrCreateTrack(state, 1);
  track->LoadClip(1, hibiki::find_test_file("testdata/test.mid"));
  ASSERT_EQ(track->clips.count(1), 1);
  auto* clip = track->clips[1].get();
  double initial_dur = clip->duration_beats;
  EXPECT_GT(initial_dur, 100.0);

  hibiki::pb::commands::MidiCmd cmd;
  cmd.set_action(hibiki::pb::commands::MidiCmd::ACTION_UPDATE);
  cmd.mutable_target()->set_track_index(1);
  cmd.mutable_target()->set_session_slot(1);
  cmd.set_resolution(480);

  auto* ev = cmd.add_events();
  ev->set_tick(0);
  ev->set_pitch(36);
  ev->set_duration_ticks(120);
  ev->set_velocity(90);

  hibiki::handleMidiCmd(cmd, state, history);

  EXPECT_DOUBLE_EQ(clip->duration_beats, 4.0);
}

TEST_F(CommandsTest, TransportMetronomePanicMasterVolPitch) {
  auto trk = hibiki::GetOrCreateTrack(state, 1);
  ASSERT_NE(trk, nullptr);

  hibiki::pb::commands::TransportCmd metro;
  metro.set_action(hibiki::pb::commands::TransportCmd::ACTION_SET_METRONOME);
  metro.set_enabled(true);
  hibiki::handleTransportCmd(metro, state);
  EXPECT_TRUE(state.metronome_enabled);

  hibiki::pb::commands::TransportCmd mv;
  mv.set_action(hibiki::pb::commands::TransportCmd::ACTION_SET_MASTER_VOLUME);
  mv.set_value(0.55f);
  hibiki::handleTransportCmd(mv, state);
  EXPECT_FLOAT_EQ(state.master_volume, 0.55f);

  hibiki::pb::commands::TransportCmd mp;
  mp.set_action(hibiki::pb::commands::TransportCmd::ACTION_SET_MASTER_PITCH);
  mp.set_value(-5.0f);
  hibiki::handleTransportCmd(mp, state);
  EXPECT_FLOAT_EQ(state.master_pitch, -5.0f);

  hibiki::pb::commands::TransportCmd panic;
  panic.set_action(hibiki::pb::commands::TransportCmd::ACTION_PANIC);
  hibiki::handleTransportCmd(panic, state);
  EXPECT_TRUE(trk->panic_requested_.load());
}

TEST_F(CommandsTest, SyncProjectToGuiIncludesMixBypassAndMidi) {
  auto track = hibiki::GetOrCreateTrack(state, 1);
  track->name = "Acid Lead";
  track->track_type = hibiki::Track::TrackType::GROUP;
  track->output_track_index = 0;
  track->volume = 0.72f;
  track->pan = -0.35f;
  track->muted = true;
  track->LoadPlugin("builtin://eq", 0, state.sample_rate);
  track->plugin_bypass[0] = true;

  std::vector<hibiki::pb::notifications::Notification> captured;
  hibiki::g_ipc_enabled = true;
  hibiki::setNotificationHandler([&](const uint8_t* buf, size_t size) {
    hibiki::pb::notifications::Notification n;
    if (n.ParseFromArray(buf, static_cast<int>(size))) {
      captured.push_back(std::move(n));
    }
  });

  hibiki::SyncProjectToGui(state);

  hibiki::setNotificationHandler(nullptr);
  hibiki::g_ipc_enabled = false;

  bool saw_playhead = false;
  bool saw_track_mix = false;
  bool saw_param_bypass = false;
  for (const auto& n : captured) {
    if (n.has_playhead_info()) {
      saw_playhead = true;
      EXPECT_FLOAT_EQ(n.playhead_info().bpm(), 120.0f);
    }
    if (n.has_track_info() && n.track_info().track_index() == 1) {
      saw_track_mix = true;
      EXPECT_FLOAT_EQ(n.track_info().volume(), 0.72f);
      EXPECT_FLOAT_EQ(n.track_info().pan(), -0.35f);
      EXPECT_TRUE(n.track_info().muted());
    }
    if (n.has_param_list() && n.param_list().track_index() == 1) {
      saw_param_bypass = n.param_list().bypassed();
    }
  }
  EXPECT_TRUE(saw_playhead);
  EXPECT_TRUE(saw_track_mix);
  EXPECT_TRUE(saw_param_bypass);
}

TEST_F(CommandsTest, SequencerCmdChannelRoutingStepsNotesAndSync) {
  state.sample_rate = 44100.0;
  state.bpm = 140.0;

  // 1. Add Channel 0 -> creates generator track 100 routed to Insert 4
  {
    hibiki::pb::commands::SequencerCmd seq;
    seq.set_action(hibiki::pb::commands::SequencerCmd::ACTION_ADD_CHANNEL);
    seq.set_channel_index(0);
    seq.set_name("DR-8 Kick");
    seq.set_uri("builtin://dr8_kick");
    seq.set_category("Drums");
    seq.set_mixer_insert(4);
    hibiki::handleSequencerCmd(seq, state, history);
  }
  ASSERT_EQ(state.sequencer_channels.size(), 1u);
  ASSERT_NE(state.tracks.find(100), state.tracks.end());
  EXPECT_EQ(state.tracks[100]->output_track_index, 4);
  EXPECT_FALSE(state.tracks[100]->plugins.empty());

  // 2. Add Pattern 0 + Pattern 1, toggle steps, set graph param & Piano Roll
  // notes
  {
    hibiki::pb::commands::SequencerCmd seq;
    seq.set_action(hibiki::pb::commands::SequencerCmd::ACTION_ADD_PATTERN);
    seq.set_pattern_index(0);
    seq.set_name("Pattern 1");
    seq.set_length_steps(16);
    hibiki::handleSequencerCmd(seq, state, history);
  }
  {
    hibiki::pb::commands::SequencerCmd seq;
    seq.set_action(hibiki::pb::commands::SequencerCmd::ACTION_SET_STEP);
    seq.set_pattern_index(0);
    seq.set_channel_index(0);
    seq.set_step_index(4);
    seq.set_enabled(true);
    hibiki::handleSequencerCmd(seq, state, history);
  }
  {
    hibiki::pb::commands::SequencerCmd seq;
    seq.set_action(hibiki::pb::commands::SequencerCmd::ACTION_SET_STEP_GRAPH);
    seq.set_pattern_index(0);
    seq.set_channel_index(0);
    seq.set_step_index(4);
    seq.set_graph_param(1);  // pitch
    seq.set_value(0.25f);
    hibiki::handleSequencerCmd(seq, state, history);
  }
  {
    hibiki::pb::commands::SequencerCmd seq;
    seq.set_action(
        hibiki::pb::commands::SequencerCmd::ACTION_SET_CHANNEL_NOTES);
    seq.set_pattern_index(0);
    seq.set_channel_index(0);
    auto* ev = seq.add_notes();
    ev->set_tick(240);
    ev->set_pitch(64);
    ev->set_duration_ticks(180);
    ev->set_velocity(110);
    hibiki::handleSequencerCmd(seq, state, history);
  }
  {
    hibiki::pb::commands::SequencerCmd seq;
    seq.set_action(hibiki::pb::commands::SequencerCmd::ACTION_SET_SWING);
    seq.set_value(0.45f);
    hibiki::handleSequencerCmd(seq, state, history);
  }
  {
    hibiki::pb::commands::SequencerCmd seq;
    seq.set_action(
        hibiki::pb::commands::SequencerCmd::ACTION_SET_PLAYBACK_MODE);
    seq.set_playback_mode(hibiki::pb::core::PLAYBACK_MODE_PAT);
    hibiki::handleSequencerCmd(seq, state, history);
  }

  ASSERT_EQ(state.sequencer_patterns.size(), 1u);
  ASSERT_EQ(state.sequencer_patterns[0].channels.size(), 1u);
  EXPECT_TRUE(state.sequencer_patterns[0].channels[0].steps[4]);
  EXPECT_FLOAT_EQ(state.sequencer_patterns[0].channels[0].step_pitches[4],
                  0.25f);
  ASSERT_EQ(state.sequencer_patterns[0].channels[0].notes.size(), 1u);
  EXPECT_EQ(state.sequencer_patterns[0].channels[0].notes[0].pitch(), 64u);
  EXPECT_FLOAT_EQ(state.swing_amount, 0.45f);
  EXPECT_EQ(state.playback_mode, hibiki::SequencerPlaybackMode::PAT);

  // 3. Re-route channel to Insert 7 & add pattern://0 Playlist clip
  {
    hibiki::pb::commands::SequencerCmd seq;
    seq.set_action(
        hibiki::pb::commands::SequencerCmd::ACTION_SET_CHANNEL_ROUTE);
    seq.set_channel_index(0);
    seq.set_mixer_insert(7);
    hibiki::handleSequencerCmd(seq, state, history);
  }
  EXPECT_EQ(state.tracks[100]->output_track_index, 7);

  auto* lane1 = hibiki::GetOrCreateTrack(state, 1);
  lane1->AddTimelineClip("pattern://0", 0.0, state.bpm, 8.0);
  ASSERT_EQ(lane1->timeline_clips.size(), 1u);
  EXPECT_EQ(lane1->timeline_clips[0]->pattern_index, 0);

  // 4. SyncProjectToGui emits SequencerSync & pattern_index
  std::vector<hibiki::pb::notifications::Notification> captured;
  hibiki::g_ipc_enabled = true;
  hibiki::setNotificationHandler([&](const uint8_t* buf, size_t size) {
    hibiki::pb::notifications::Notification n;
    if (n.ParseFromArray(buf, static_cast<int>(size))) {
      captured.push_back(std::move(n));
    }
  });
  hibiki::SyncProjectToGui(state);
  hibiki::setNotificationHandler(nullptr);
  hibiki::g_ipc_enabled = false;

  bool saw_seq_sync = false;
  bool saw_pat_clip = false;
  for (const auto& n : captured) {
    if (n.has_sequencer_sync()) {
      saw_seq_sync = true;
      EXPECT_EQ(n.sequencer_sync().playback_mode(),
                hibiki::pb::core::PLAYBACK_MODE_PAT);
      EXPECT_FLOAT_EQ(n.sequencer_sync().swing_amount(), 0.45f);
      EXPECT_EQ(n.sequencer_sync().channels_size(), 1);
      EXPECT_EQ(n.sequencer_sync().patterns_size(), 1);
    }
    if (n.has_timeline_clip_info() &&
        n.timeline_clip_info().has_pattern_index()) {
      saw_pat_clip = (n.timeline_clip_info().pattern_index() == 0);
    }
  }
  EXPECT_TRUE(saw_seq_sync);
  EXPECT_TRUE(saw_pat_clip);
}

TEST_F(CommandsTest, TrackEqStereoSepAndPluginMixCommandsAndSync) {
  auto* t1 = hibiki::GetOrCreateTrack(state, 1);
  t1->track_type = hibiki::Track::TrackType::GROUP;
  ASSERT_GE(t1->LoadPlugin("builtin://eq", 0, 44100.0).index, 0);

  // 1. Set 3-band EQ
  {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_SET_EQ);
    cmd.mutable_target()->set_track_index(1);
    cmd.set_eq_low(0.8f);
    cmd.set_eq_mid(0.35f);
    cmd.set_eq_high(0.9f);
    hibiki::handleTrackCmd(cmd, state, history);
  }
  EXPECT_FLOAT_EQ(t1->eq_low, 0.8f);
  EXPECT_FLOAT_EQ(t1->eq_mid, 0.35f);
  EXPECT_FLOAT_EQ(t1->eq_high, 0.9f);

  // 2. Set Stereo Separation
  {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_SET_STEREO_SEP);
    cmd.mutable_target()->set_track_index(1);
    cmd.set_value(-0.6f);
    hibiki::handleTrackCmd(cmd, state, history);
  }
  EXPECT_FLOAT_EQ(t1->stereo_sep, -0.6f);

  // 3. Set Plugin Wet/Dry Mix
  {
    hibiki::pb::commands::PluginCmd cmd;
    cmd.set_action(hibiki::pb::commands::PluginCmd::ACTION_SET_MIX);
    cmd.mutable_target()->set_track_index(1);
    cmd.mutable_target()->set_plugin_index(0);
    cmd.set_param_value(0.42f);
    hibiki::handlePluginCmd(cmd, state, history);
  }
  EXPECT_FLOAT_EQ(t1->GetPluginMix(0), 0.42f);

  // 4. Setting routing preserves eq/sep and volume instead of resetting them
  {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_SET_OUTPUT_ROUTING);
    cmd.mutable_target()->set_track_index(1);
    cmd.set_target_track_index(0);
    hibiki::handleTrackCmd(cmd, state, history);
  }
  EXPECT_FLOAT_EQ(t1->eq_low, 0.8f);
  EXPECT_FLOAT_EQ(t1->stereo_sep, -0.6f);

  // 5. SyncProjectToGui emits TrackInfo EQ/StereoSep and ParamList Mix
  std::vector<hibiki::pb::notifications::Notification> captured;
  hibiki::g_ipc_enabled = true;
  hibiki::setNotificationHandler([&](const uint8_t* buf, size_t size) {
    hibiki::pb::notifications::Notification n;
    if (n.ParseFromArray(buf, static_cast<int>(size))) {
      captured.push_back(std::move(n));
    }
  });
  hibiki::SyncProjectToGui(state);
  hibiki::setNotificationHandler(nullptr);
  hibiki::g_ipc_enabled = false;

  bool saw_track_eq = false;
  bool saw_plugin_mix = false;
  for (const auto& n : captured) {
    if (n.has_track_info() && n.track_info().track_index() == 1) {
      saw_track_eq = true;
      EXPECT_FLOAT_EQ(n.track_info().eq_low(), 0.8f);
      EXPECT_FLOAT_EQ(n.track_info().eq_mid(), 0.35f);
      EXPECT_FLOAT_EQ(n.track_info().eq_high(), 0.9f);
      EXPECT_FLOAT_EQ(n.track_info().stereo_sep(), -0.6f);
    }
    if (n.has_param_list() && n.param_list().track_index() == 1 &&
        n.param_list().plugin_index() == 0) {
      saw_plugin_mix = true;
      EXPECT_FLOAT_EQ(n.param_list().mix(), 0.42f);
    }
  }
  EXPECT_TRUE(saw_track_eq);
  EXPECT_TRUE(saw_plugin_mix);
}

TEST_F(CommandsTest, MidiClipTimelineTargetNotShadowedByUnsetSessionSlot) {
  auto* t0 = hibiki::GetOrCreateTrack(state, 0);
  // Populate both session slot 0 and timeline clip 0; target timeline_clip(0)
  // explicitly without setting session_slot.
  t0->clips[0] = std::make_unique<hibiki::Clip>();
  t0->clips[0]->type = hibiki::Clip::Type::MIDI;
  {
    hibiki::MidiEvent slotEv{};
    slotEv.beats = 0.0;
    slotEv.type = 0x90;
    slotEv.channel = 0;
    slotEv.note = 36;
    slotEv.velocity = 100;
    t0->clips[0]->midi_events.push_back(slotEv);
  }
  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip = std::make_unique<hibiki::Clip>();
  tc->clip->type = hibiki::Clip::Type::MIDI;
  t0->timeline_clips.push_back(std::move(tc));

  hibiki::pb::commands::MidiCmd cmd;
  cmd.set_action(hibiki::pb::commands::MidiCmd::ACTION_UPDATE);
  cmd.mutable_target()->set_track_index(0);
  cmd.mutable_target()->set_timeline_clip(0);
  cmd.set_resolution(480);
  auto* ev = cmd.add_events();
  ev->set_tick(0);
  ev->set_pitch(72);
  ev->set_duration_ticks(240);
  ev->set_velocity(100);
  hibiki::handleMidiCmd(cmd, state, history);

  // Session slot 0 must stay untouched (note 36), while timeline clip 0 gets
  // note 72
  ASSERT_EQ(t0->clips[0]->midi_events.size(), 1u);
  EXPECT_EQ(t0->clips[0]->midi_events[0].note, 36);
  ASSERT_GE(t0->timeline_clips[0]->clip->midi_events.size(), 1u);
  EXPECT_EQ(t0->timeline_clips[0]->clip->midi_events[0].note, 72);
}

TEST_F(CommandsTest, SyncProjectToGuiSendsSequencerSyncBeforeChannelTracks) {
  hibiki::SequencerChannel ch;
  ch.channel_index = 0;
  ch.name = "Acid Bass";
  ch.uri = "builtin://acid_bass";
  ch.mixer_insert = 1;
  state.sequencer_channels.push_back(ch);

  auto* gen = hibiki::GetOrCreateTrack(state, 100);
  gen->track_type = hibiki::Track::TrackType::NORMAL;
  gen->output_track_index = 1;
  ASSERT_GE(gen->LoadPlugin("builtin://acid_bass", 0, state.sample_rate).index,
            0);
  gen->plugins[0]->setParameterValue(0, 0.25);

  std::vector<hibiki::pb::notifications::Notification> captured;
  hibiki::g_ipc_enabled = true;
  hibiki::setNotificationHandler([&](const uint8_t* buf, size_t size) {
    hibiki::pb::notifications::Notification n;
    if (n.ParseFromArray(buf, static_cast<int>(size))) {
      captured.push_back(std::move(n));
    }
  });
  hibiki::SyncProjectToGui(state);
  hibiki::setNotificationHandler(nullptr);
  hibiki::g_ipc_enabled = false;

  int seq_sync_idx = -1;
  int gen_param_list_idx = -1;
  for (int i = 0; i < static_cast<int>(captured.size()); ++i) {
    if (captured[i].has_sequencer_sync() && seq_sync_idx < 0) {
      seq_sync_idx = i;
    }
    if (captured[i].has_param_list() &&
        captured[i].param_list().track_index() == 100 &&
        gen_param_list_idx < 0) {
      gen_param_list_idx = i;
    }
  }
  ASSERT_GE(seq_sync_idx, 0) << "Expected SequencerSync notification";
  ASSERT_GE(gen_param_list_idx, 0)
      << "Expected ParamList for generator track 100";
  EXPECT_LT(seq_sync_idx, gen_param_list_idx)
      << "SequencerSync must precede track 100 ParamList so GUI channels exist "
         "before plugin params arrive";
}

TEST_F(CommandsTest, SequencerAddChannelEmitsParamListForGenerator) {
  std::vector<hibiki::pb::notifications::Notification> captured;
  hibiki::g_ipc_enabled = true;
  hibiki::setNotificationHandler([&](const uint8_t* buf, size_t size) {
    hibiki::pb::notifications::Notification n;
    if (n.ParseFromArray(buf, static_cast<int>(size))) {
      captured.push_back(std::move(n));
    }
  });

  hibiki::pb::commands::SequencerCmd cmd;
  cmd.set_action(hibiki::pb::commands::SequencerCmd::ACTION_ADD_CHANNEL);
  cmd.set_channel_index(0);
  cmd.set_name("Acid Bass");
  cmd.set_uri("builtin://acid_bass");
  cmd.set_mixer_insert(1);
  hibiki::handleSequencerCmd(cmd, state, history);

  hibiki::setNotificationHandler(nullptr);
  hibiki::g_ipc_enabled = false;

  bool saw_param_list = false;
  for (const auto& n : captured) {
    if (n.has_param_list() && n.param_list().track_index() == 100 &&
        n.param_list().plugin_index() == 0 &&
        n.param_list().params_size() > 0) {
      saw_param_list = true;
    }
  }
  EXPECT_TRUE(saw_param_list)
      << "ACTION_ADD_CHANNEL must emit ParamList so GUI wrapper gets real "
         "generator parameters";
}

TEST_F(CommandsTest, CollectFilesUsesCmdPathAndSaveCreatesParentDir) {
  namespace fs = std::filesystem;
  const fs::path base = fs::temp_directory_path() / "hibiki_collect_save_test";
  std::error_code ec;
  fs::remove_all(base, ec);

  auto* t1 = hibiki::GetOrCreateTrack(state, 1);
  t1->AddTimelineClip("testdata/loop140.wav", 0.0, state.bpm, 4.0,
                      state.sample_rate);
  ASSERT_EQ(t1->timeline_clips.size(), 1u);

  std::vector<hibiki::pb::notifications::Notification> captured;
  hibiki::g_ipc_enabled = true;
  hibiki::setNotificationHandler([&](const uint8_t* buf, size_t size) {
    hibiki::pb::notifications::Notification n;
    if (n.ParseFromArray(buf, static_cast<int>(size))) {
      captured.push_back(std::move(n));
    }
  });

  const fs::path collect_dir = base / "collected";
  {
    hibiki::pb::commands::ProjectCmd cmd;
    cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_COLLECT_FILES);
    cmd.set_path(collect_dir.string());
    hibiki::handleProjectCmd(cmd, state, history);
  }
  {
    hibiki::pb::commands::ProjectCmd cmd;
    cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_SAVE);
    cmd.set_path((base / "nested" / "sub" / "proj.hbk").string());
    hibiki::handleProjectCmd(cmd, state, history);
  }

  hibiki::setNotificationHandler(nullptr);
  hibiki::g_ipc_enabled = false;

  bool collect_ok = false;
  bool save_ok = false;
  for (const auto& n : captured) {
    if (n.has_acknowledge()) {
      if (n.acknowledge().command_type() == "COLLECT_FILES") {
        collect_ok = n.acknowledge().success();
      } else if (n.acknowledge().command_type() == "SAVE_PROJECT") {
        save_ok = n.acknowledge().success();
      }
    }
  }
  EXPECT_TRUE(collect_ok)
      << "ACTION_COLLECT_FILES should accept target dir from cmd.path()";
  EXPECT_TRUE(fs::exists(collect_dir / "audio" / "loop140.wav"))
      << "Collected audio file should be copied into target dir/audio";
  EXPECT_TRUE(save_ok)
      << "ACTION_SAVE should create missing parent directories automatically";
  EXPECT_TRUE(fs::exists(base / "nested" / "sub" / "proj.hbk"));

  fs::remove_all(base, ec);
}

TEST_F(CommandsTest, ApplyProjectStateDoesNotEmitSpuriousTrackInfo) {
  hibiki::GetOrCreateTrack(state, 1)->name = "Lead";
  auto snapshot = hibiki::CaptureProjectState(state);

  std::vector<hibiki::pb::notifications::Notification> captured;
  hibiki::g_ipc_enabled = true;
  hibiki::setNotificationHandler([&](const uint8_t* buf, size_t size) {
    hibiki::pb::notifications::Notification n;
    if (n.ParseFromArray(buf, static_cast<int>(size))) {
      captured.push_back(std::move(n));
    }
  });
  hibiki::ProjectState offscreen;
  offscreen.sample_rate = 44100.0;
  ASSERT_TRUE(hibiki::ApplyProjectState(offscreen, snapshot).ok());
  hibiki::setNotificationHandler(nullptr);
  hibiki::g_ipc_enabled = false;

  for (const auto& n : captured) {
    EXPECT_FALSE(n.has_track_info())
        << "ApplyProjectState (used by offline BounceProject) must not emit "
           "TrackInfo IPC notifications";
  }
}

TEST_F(CommandsTest, StopRecordingMidiSyncsActiveSequencerPatternAndChannel) {
  hibiki::SequencerChannel ch;
  ch.channel_index = 0;
  ch.name = "Acid Bass";
  ch.uri = "builtin://acid_bass";
  ch.mixer_insert = 1;
  state.sequencer_channels.push_back(ch);

  hibiki::SequencerPattern pat;
  pat.pattern_index = 0;
  pat.name = "Pattern 1";
  state.sequencer_patterns.push_back(pat);
  state.selected_pattern_index = 0;

  auto* gen = hibiki::GetOrCreateTrack(state, 100);
  gen->track_type = hibiki::Track::TrackType::NORMAL;
  gen->record_armed = true;
  gen->record_mode = hibiki::Track::RecordMode::RECORD_MIDI;

  state.is_recording = true;
  state.is_timeline_playing = true;
  state.bpm = 120.0;
  state.record_start_sec = 0.0;

  hibiki::Track::TimestampedMidiEvent note_on{};
  note_on.time_sec = 0.5;
  note_on.event.channel = 0;
  note_on.event.pitch = 60;
  note_on.event.velocity = 0.8f;
  note_on.event.isNoteOn = true;
  gen->midi_record_buffer.push_back(note_on);

  hibiki::Track::TimestampedMidiEvent note_off{};
  note_off.time_sec = 1.0;
  note_off.event.channel = 0;
  note_off.event.pitch = 60;
  note_off.event.velocity = 0.0f;
  note_off.event.isNoteOn = false;
  gen->midi_record_buffer.push_back(note_off);

  std::vector<hibiki::pb::notifications::Notification> captured;
  hibiki::g_ipc_enabled = true;
  hibiki::setNotificationHandler([&](const uint8_t* buf, size_t size) {
    hibiki::pb::notifications::Notification n;
    if (n.ParseFromArray(buf, static_cast<int>(size))) {
      captured.push_back(std::move(n));
    }
  });

  hibiki::pb::commands::TransportCmd stop;
  stop.set_action(hibiki::pb::commands::TransportCmd::ACTION_STOP);
  hibiki::handleTransportCmd(stop, state);

  hibiki::setNotificationHandler(nullptr);
  hibiki::g_ipc_enabled = false;

  ASSERT_FALSE(state.sequencer_patterns[0].channels[0].notes.empty())
      << "Recorded MIDI notes on track 100 must populate Pattern 0 channel 0";
  EXPECT_EQ(state.sequencer_patterns[0].channels[0].notes[0].pitch(), 60u);

  bool saw_seq_sync_note = false;
  for (const auto& n : captured) {
    if (n.has_sequencer_sync() && n.sequencer_sync().patterns_size() > 0) {
      for (const auto& cp : n.sequencer_sync().patterns(0).channels()) {
        if (cp.channel_index() == 0 && cp.notes_size() > 0 &&
            cp.notes(0).pitch() == 60u) {
          saw_seq_sync_note = true;
        }
      }
    }
  }
  EXPECT_TRUE(saw_seq_sync_note)
      << "ACTION_STOP must emit SequencerSync with recorded notes";
}

TEST_F(CommandsTest, SetBpmDoesNotEmitClearProject) {
  hibiki::SequencerChannel ch;
  ch.channel_index = 0;
  ch.name = "Kick";
  ch.uri = "builtin://sampler";
  ch.mixer_insert = 1;
  state.sequencer_channels.push_back(ch);

  auto* t1 = hibiki::GetOrCreateTrack(state, 1);
  t1->AddTimelineClip("testdata/loop140.wav", 1.0, state.bpm, 4.0,
                      state.sample_rate);

  std::vector<hibiki::pb::notifications::Notification> captured;
  hibiki::g_ipc_enabled = true;
  hibiki::setNotificationHandler([&](const uint8_t* buf, size_t size) {
    hibiki::pb::notifications::Notification n;
    if (n.ParseFromArray(buf, static_cast<int>(size))) {
      captured.push_back(std::move(n));
    }
  });

  hibiki::pb::commands::ProjectCmd cmd;
  cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_SET_BPM);
  cmd.set_bpm(140.0f);
  hibiki::handleProjectCmd(cmd, state, history);

  hibiki::setNotificationHandler(nullptr);
  hibiki::g_ipc_enabled = false;

  bool saw_clear = false;
  bool saw_clip = false;
  for (const auto& n : captured) {
    if (n.has_clear_project()) saw_clear = true;
    if (n.has_timeline_clip_info() &&
        n.timeline_clip_info().track_index() == 1) {
      saw_clip = true;
    }
  }
  EXPECT_FALSE(saw_clear)
      << "ACTION_SET_BPM must not emit ClearProject while dragging BPM";
  EXPECT_TRUE(saw_clip)
      << "ACTION_SET_BPM should update timeline clip durations";
}

TEST_F(CommandsTest, RejectsRoutingCyclesOnOutputGroupAndAux) {
  auto* t1 = hibiki::GetOrCreateTrack(state, 1);
  t1->track_type = hibiki::Track::TrackType::GROUP;
  auto* t2 = hibiki::GetOrCreateTrack(state, 2);
  t2->track_type = hibiki::Track::TrackType::GROUP;
  auto* t3 = hibiki::GetOrCreateTrack(state, 3);
  t3->track_type = hibiki::Track::TrackType::AUX;

  // Valid chain: 1 -> 2
  {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_SET_OUTPUT_ROUTING);
    cmd.mutable_target()->set_track_index(1);
    cmd.set_target_track_index(2);
    hibiki::handleTrackCmd(cmd, state, history);
    EXPECT_EQ(t1->output_track_index, 2);
  }

  // Self-cycle 1 -> 1 rejected
  {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_SET_OUTPUT_ROUTING);
    cmd.mutable_target()->set_track_index(1);
    cmd.set_target_track_index(1);
    hibiki::handleTrackCmd(cmd, state, history);
    EXPECT_EQ(t1->output_track_index, 2);
  }

  // Indirect cycle 2 -> 1 rejected
  {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_SET_OUTPUT_ROUTING);
    cmd.mutable_target()->set_track_index(2);
    cmd.set_target_track_index(1);
    hibiki::handleTrackCmd(cmd, state, history);
    EXPECT_EQ(t2->output_track_index, -1);
  }

  // Group parent cycle 2 -> 1 rejected
  {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_SET_GROUP_PARENT);
    cmd.mutable_target()->set_track_index(2);
    cmd.set_target_track_index(1);
    hibiki::handleTrackCmd(cmd, state, history);
    EXPECT_EQ(t2->group_parent_index, -1);
  }

  // Aux send cycle 2 -> 3 then 3 -> 2 rejected
  {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_SET_AUX_SEND);
    cmd.mutable_target()->set_track_index(2);
    cmd.set_aux_track_index(3);
    cmd.set_send_level(0.5f);
    hibiki::handleTrackCmd(cmd, state, history);
    ASSERT_EQ(t2->aux_sends.size(), 1u);

    hibiki::pb::commands::TrackCmd bad;
    bad.set_action(hibiki::pb::commands::TrackCmd::ACTION_SET_OUTPUT_ROUTING);
    bad.mutable_target()->set_track_index(3);
    bad.set_target_track_index(2);
    hibiki::handleTrackCmd(bad, state, history);
    EXPECT_EQ(t3->output_track_index, -1);
  }
}

TEST_F(CommandsTest, SequencerCmdUndoRedo32StepsAndClearHistory) {
  // 1. Set pattern length = 32 steps
  {
    hibiki::pb::commands::SequencerCmd cmd;
    cmd.set_action(
        hibiki::pb::commands::SequencerCmd::ACTION_SET_PATTERN_LENGTH);
    cmd.set_pattern_index(0);
    cmd.set_length_steps(32);
    hibiki::handleSequencerCmd(cmd, state, history);
    ASSERT_FALSE(state.sequencer_patterns.empty());
    EXPECT_EQ(state.sequencer_patterns[0].length_steps, 32);
  }

  // 2. Toggle step 24 ON
  {
    hibiki::pb::commands::SequencerCmd cmd;
    cmd.set_action(hibiki::pb::commands::SequencerCmd::ACTION_SET_STEP);
    cmd.set_pattern_index(0);
    cmd.set_channel_index(0);
    cmd.set_step_index(24);
    cmd.set_enabled(true);
    hibiki::handleSequencerCmd(cmd, state, history);
    EXPECT_TRUE(state.sequencer_patterns[0].channels[0].steps[24]);
  }

  // 3. Undo step 24 toggle -> false, then Redo -> true
  {
    hibiki::pb::commands::ProjectCmd undo_cmd;
    undo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_UNDO);
    hibiki::handleProjectCmd(undo_cmd, state, history);
    EXPECT_FALSE(state.sequencer_patterns[0].channels[0].steps[24]);

    hibiki::pb::commands::ProjectCmd redo_cmd;
    redo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_REDO);
    hibiki::handleProjectCmd(redo_cmd, state, history);
    EXPECT_TRUE(state.sequencer_patterns[0].channels[0].steps[24]);
  }

  // 4. Clear history -> Undo must no longer revert step 24
  {
    hibiki::pb::commands::ProjectCmd clr_cmd;
    clr_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_CLEAR_HISTORY);
    hibiki::handleProjectCmd(clr_cmd, state, history);

    hibiki::pb::commands::ProjectCmd undo_cmd;
    undo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_UNDO);
    hibiki::handleProjectCmd(undo_cmd, state, history);
    EXPECT_TRUE(state.sequencer_patterns[0].channels[0].steps[24]);
  }
}

TEST_F(CommandsTest, PluginSetBypassEmitsAck) {
  auto* t1 = hibiki::GetOrCreateTrack(state, 1);
  ASSERT_GE(t1->LoadPlugin("builtin://eq", 0, state.sample_rate).index, 0);

  std::vector<hibiki::pb::notifications::Notification> captured;
  hibiki::g_ipc_enabled = true;
  hibiki::setNotificationHandler([&](const uint8_t* buf, size_t size) {
    hibiki::pb::notifications::Notification n;
    if (n.ParseFromArray(buf, static_cast<int>(size))) {
      captured.push_back(std::move(n));
    }
  });

  // 1. Bypass plugin on existing track (flag=false -> bypassed)
  {
    hibiki::pb::commands::PluginCmd cmd;
    cmd.set_action(hibiki::pb::commands::PluginCmd::ACTION_SET_BYPASS);
    cmd.mutable_target()->set_track_index(1);
    cmd.mutable_target()->set_plugin_index(0);
    cmd.set_flag(false);
    hibiki::handlePluginCmd(cmd, state, history);
  }
  EXPECT_TRUE(t1->plugin_bypass.count(0) > 0);
  auto findAck = [&]() -> const hibiki::pb::notifications::Acknowledge* {
    for (const auto& n : captured) {
      if (n.has_acknowledge()) return &n.acknowledge();
    }
    return nullptr;
  };
  auto findStateSync = [&]() -> const hibiki::pb::notifications::StateSync* {
    for (const auto& n : captured) {
      if (n.has_state_sync()) return &n.state_sync();
    }
    return nullptr;
  };
  ASSERT_NE(findAck(), nullptr);
  EXPECT_EQ(findAck()->command_type(), "SET_PLUGIN_BYPASS");
  EXPECT_TRUE(findAck()->success());
  ASSERT_NE(findStateSync(), nullptr);
  EXPECT_FALSE(findStateSync()->is_full_snapshot());

  // 2. Re-enable plugin (flag=true -> not bypassed)
  captured.clear();
  {
    hibiki::pb::commands::PluginCmd cmd;
    cmd.set_action(hibiki::pb::commands::PluginCmd::ACTION_SET_BYPASS);
    cmd.mutable_target()->set_track_index(1);
    cmd.mutable_target()->set_plugin_index(0);
    cmd.set_flag(true);
    hibiki::handlePluginCmd(cmd, state, history);
  }
  EXPECT_EQ(t1->plugin_bypass.count(0), 0u);
  ASSERT_NE(findAck(), nullptr);
  EXPECT_EQ(findAck()->command_type(), "SET_PLUGIN_BYPASS");
  EXPECT_TRUE(findAck()->success());
  ASSERT_NE(findStateSync(), nullptr);

  // 3. Non-existent track -> ack with success=false and no StateSync
  captured.clear();
  {
    hibiki::pb::commands::PluginCmd cmd;
    cmd.set_action(hibiki::pb::commands::PluginCmd::ACTION_SET_BYPASS);
    cmd.mutable_target()->set_track_index(99);
    cmd.mutable_target()->set_plugin_index(0);
    cmd.set_flag(false);
    hibiki::handlePluginCmd(cmd, state, history);
  }
  ASSERT_EQ(captured.size(), 1u);
  ASSERT_TRUE(captured[0].has_acknowledge());
  EXPECT_EQ(captured[0].acknowledge().command_type(), "SET_PLUGIN_BYPASS");
  EXPECT_FALSE(captured[0].acknowledge().success());
  EXPECT_EQ(findStateSync(), nullptr);

  hibiki::setNotificationHandler(nullptr);
  hibiki::g_ipc_enabled = false;
}

TEST_F(CommandsTest, SetClipLoopTargetsSessionSlotZero) {
  auto* track = hibiki::GetOrCreateTrack(state, 0);
  auto audio_path = hibiki::find_test_file("testdata/loop140.wav");
  ASSERT_TRUE(track->LoadClip(0, audio_path, /*is_loop=*/false));
  track->AddTimelineClip("", 0.0, state.bpm, 4.0, state.sample_rate);
  ASSERT_FALSE(track->clips[0]->is_loop);
  ASSERT_FALSE(track->timeline_clips[0]->clip->is_loop);

  hibiki::pb::commands::TrackCmd cmd;
  cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_SET_CLIP_LOOP);
  cmd.mutable_target()->set_track_index(0);
  cmd.mutable_target()->set_session_slot(0);
  cmd.set_flag(true);
  hibiki::handleTrackCmd(cmd, state, history);

  EXPECT_TRUE(track->clips[0]->is_loop)
      << "session_slot=0 must toggle session clip loop, not timeline clip 0";
  EXPECT_FALSE(track->timeline_clips[0]->clip->is_loop)
      << "timeline clip 0 must remain untouched when session_slot=0 is "
         "targeted";
}

TEST_F(CommandsTest, NoHistoryPushOnInvalidCommandsAndSetBpmIsUndoable) {
  // Invalid / out-of-range commands must NOT push onto undo history.
  {
    hibiki::pb::commands::TrackCmd del;
    del.set_action(hibiki::pb::commands::TrackCmd::ACTION_DELETE_CLIP);
    del.mutable_target()->set_track_index(0);
    del.mutable_target()->set_session_slot(9);
    hibiki::handleTrackCmd(del, state, history);
  }
  {
    hibiki::pb::commands::TrackCmd rm;
    rm.set_action(hibiki::pb::commands::TrackCmd::ACTION_REMOVE_TIMELINE_CLIP);
    rm.mutable_target()->set_track_index(0);
    rm.mutable_target()->set_timeline_clip(5);
    hibiki::handleTrackCmd(rm, state, history);
  }
  {
    hibiki::pb::commands::PluginCmd rm_plug;
    rm_plug.set_action(hibiki::pb::commands::PluginCmd::ACTION_REMOVE);
    rm_plug.mutable_target()->set_track_index(0);
    rm_plug.mutable_target()->set_plugin_index(3);
    hibiki::handlePluginCmd(rm_plug, state, history);
  }
  {
    hibiki::pb::commands::PluginCmd bad_load;
    bad_load.set_action(hibiki::pb::commands::PluginCmd::ACTION_LOAD);
    bad_load.mutable_target()->set_track_index(0);
    bad_load.set_path("/nonexistent/plugin.vst3");
    hibiki::handlePluginCmd(bad_load, state, history);
  }
  {
    hibiki::pb::commands::AutomationCmd bad_auto;
    bad_auto.set_action(hibiki::pb::commands::AutomationCmd::ACTION_ADD_CLIP);
    bad_auto.mutable_target()->set_track_index(99);
    bad_auto.mutable_target()->set_lane_index(0);
    hibiki::handleAutomationCmd(bad_auto, state, history);
  }
  {
    hibiki::pb::commands::MidiCmd bad_midi;
    bad_midi.set_action(hibiki::pb::commands::MidiCmd::ACTION_UPDATE);
    bad_midi.mutable_target()->set_track_index(99);
    bad_midi.mutable_target()->set_timeline_clip(0);
    hibiki::handleMidiCmd(bad_midi, state, history);
  }
  {
    hibiki::pb::commands::ProjectCmd bad_proj_load;
    bad_proj_load.set_action(hibiki::pb::commands::ProjectCmd::ACTION_LOAD);
    bad_proj_load.set_path("/nonexistent/project.hbk");
    hibiki::handleProjectCmd(bad_proj_load, state, history);
  }
  EXPECT_FALSE(history.canUndo())
      << "Failed/no-op commands must not pollute undo history";

  // ACTION_SET_BPM must push history so Undo restores previous BPM.
  state.bpm = 120.0;
  hibiki::pb::commands::ProjectCmd bpm_cmd;
  bpm_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_SET_BPM);
  bpm_cmd.set_bpm(135.0f);
  hibiki::handleProjectCmd(bpm_cmd, state, history);
  EXPECT_DOUBLE_EQ(state.bpm, 135.0);

  hibiki::pb::commands::ProjectCmd undo_cmd;
  undo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_UNDO);
  hibiki::handleProjectCmd(undo_cmd, state, history);
  EXPECT_DOUBLE_EQ(state.bpm, 120.0);
}

TEST_F(CommandsTest, StateSyncMonotonicRevisionDiffsAndRequestFullSync) {
  std::vector<hibiki::pb::notifications::StateSync> syncs;
  hibiki::g_ipc_enabled = true;
  hibiki::setNotificationHandler([&](const uint8_t* buf, size_t size) {
    hibiki::pb::notifications::Notification n;
    if (n.ParseFromArray(buf, static_cast<int>(size)) && n.has_state_sync()) {
      syncs.push_back(n.state_sync());
    }
  });

  // 1. Track volume mutation -> rev 1, TrackDiff
  {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_SET_VOLUME);
    cmd.mutable_target()->set_track_index(1);
    cmd.set_value(0.75f);
    hibiki::handleTrackCmd(cmd, state, history);
  }
  ASSERT_EQ(syncs.size(), 1u);
  EXPECT_EQ(syncs.back().revision(), 1u);
  EXPECT_FALSE(syncs.back().is_full_snapshot());
  ASSERT_EQ(syncs.back().diff().track_diffs_size(), 1);
  EXPECT_GT(syncs.back().diff().track_diffs(0).track_id(), 0u);
  EXPECT_FLOAT_EQ(syncs.back().diff().track_diffs(0).track().volume(), 0.75f);

  // 2. Add sequencer channel -> rev 2, ChannelDiff + generator TrackDiff
  {
    hibiki::pb::commands::SequencerCmd cmd;
    cmd.set_action(hibiki::pb::commands::SequencerCmd::ACTION_ADD_CHANNEL);
    cmd.set_channel_index(0);
    cmd.set_name("3xOsc");
    cmd.set_uri("builtin://3xosc");
    cmd.set_mixer_insert(1);
    hibiki::handleSequencerCmd(cmd, state, history);
  }
  ASSERT_EQ(syncs.size(), 2u);
  EXPECT_EQ(syncs.back().revision(), 2u);
  ASSERT_EQ(syncs.back().diff().channel_diffs_size(), 1);
  EXPECT_GT(syncs.back().diff().channel_diffs(0).channel_id(), 0u);
  ASSERT_EQ(syncs.back().diff().track_diffs_size(), 1);
  EXPECT_EQ(syncs.back().diff().track_diffs(0).track_index(), 100u);

  // 3. Plugin param mutation -> rev 3, PluginParamDiff with stable plugin_id
  {
    hibiki::pb::commands::PluginCmd cmd;
    cmd.set_action(hibiki::pb::commands::PluginCmd::ACTION_SET_PARAM);
    cmd.mutable_target()->set_track_index(100);
    cmd.mutable_target()->set_plugin_index(0);
    cmd.set_param_id(0);
    cmd.set_param_value(0.42f);
    hibiki::handlePluginCmd(cmd, state, history);
  }
  ASSERT_EQ(syncs.size(), 3u);
  EXPECT_EQ(syncs.back().revision(), 3u);
  ASSERT_EQ(syncs.back().diff().plugin_param_diffs_size(), 1);
  EXPECT_GT(syncs.back().diff().plugin_param_diffs(0).plugin_id(), 0u);
  EXPECT_FLOAT_EQ(syncs.back().diff().plugin_param_diffs(0).value(), 0.42f);

  // 4. Add & remove timeline clip -> rev 4 & rev 5, ClipDiff with same clip_id
  {
    hibiki::pb::commands::TrackCmd add_clip;
    add_clip.set_action(
        hibiki::pb::commands::TrackCmd::ACTION_ADD_TIMELINE_CLIP);
    add_clip.mutable_target()->set_track_index(1);
    add_clip.set_value(2.0f);
    add_clip.mutable_clip_data()->set_duration_beats(4.0f);
    hibiki::handleTrackCmd(add_clip, state, history);
  }
  ASSERT_EQ(syncs.size(), 4u);
  EXPECT_EQ(syncs.back().revision(), 4u);
  ASSERT_EQ(syncs.back().diff().clip_diffs_size(), 1);
  const uint64_t clip_id = syncs.back().diff().clip_diffs(0).clip_id();
  EXPECT_GT(clip_id, 0u);
  EXPECT_FALSE(syncs.back().diff().clip_diffs(0).removed());

  {
    hibiki::pb::commands::TrackCmd rm_clip;
    rm_clip.set_action(
        hibiki::pb::commands::TrackCmd::ACTION_REMOVE_TIMELINE_CLIP);
    rm_clip.mutable_target()->set_track_index(1);
    rm_clip.mutable_target()->set_timeline_clip(0);
    hibiki::handleTrackCmd(rm_clip, state, history);
  }
  ASSERT_EQ(syncs.size(), 5u);
  EXPECT_EQ(syncs.back().revision(), 5u);
  ASSERT_EQ(syncs.back().diff().clip_diffs_size(), 1);
  EXPECT_EQ(syncs.back().diff().clip_diffs(0).clip_id(), clip_id);
  EXPECT_TRUE(syncs.back().diff().clip_diffs(0).removed());

  // 5. Undo -> rev 6, full snapshot restoring the removed clip
  {
    hibiki::pb::commands::ProjectCmd undo_cmd;
    undo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_UNDO);
    hibiki::handleProjectCmd(undo_cmd, state, history);
  }
  ASSERT_EQ(syncs.size(), 6u);
  EXPECT_EQ(syncs.back().revision(), 6u);
  EXPECT_TRUE(syncs.back().is_full_snapshot());
  EXPECT_EQ(syncs.back().full_snapshot().state_revision(), 6u);

  // 6. RequestFullSync via dispatchIpcCommand -> full snapshot at rev 6
  // without bumping revision
  {
    hibiki::pb::commands::Request req;
    req.mutable_request_full_sync()->set_last_applied_revision(2);
    std::string bytes;
    ASSERT_TRUE(req.SerializeToString(&bytes));
    ASSERT_TRUE(hibiki::dispatchIpcCommand(
        reinterpret_cast<const uint8_t*>(bytes.data()), bytes.size(), state,
        history));
  }
  ASSERT_EQ(syncs.size(), 7u);
  EXPECT_EQ(syncs.back().revision(), 6u);
  EXPECT_EQ(state.state_revision.load(), 6u);
  EXPECT_TRUE(syncs.back().is_full_snapshot());
  EXPECT_EQ(syncs.back().full_snapshot().channels_size(), 1);

  // 7. Rejected command (self-routing cycle) must NOT bump revision or emit
  // StateSync
  {
    hibiki::pb::commands::TrackCmd bad;
    bad.set_action(hibiki::pb::commands::TrackCmd::ACTION_SET_OUTPUT_ROUTING);
    bad.mutable_target()->set_track_index(1);
    bad.set_target_track_index(1);
    hibiki::handleTrackCmd(bad, state, history);
  }
  EXPECT_EQ(syncs.size(), 7u);
  EXPECT_EQ(state.state_revision.load(), 6u);

  hibiki::setNotificationHandler(nullptr);
  hibiki::g_ipc_enabled = false;
}

namespace {

// Compare two Project snapshots for structural/document equality (ignoring
// monotonic state_revision and next_entity_id watermarks).
void ExpectProjectSnapshotsEqual(const hibiki::pb::core::Project& a,
                                 const hibiki::pb::core::Project& b,
                                 const std::string& context = "") {
  hibiki::pb::core::Project norm_a = a;
  hibiki::pb::core::Project norm_b = b;
  norm_a.set_state_revision(0);
  norm_b.set_state_revision(0);
  norm_a.set_next_entity_id(0);
  norm_b.set_next_entity_id(0);
  std::string bytes_a, bytes_b;
  ASSERT_TRUE(norm_a.SerializeToString(&bytes_a));
  ASSERT_TRUE(norm_b.SerializeToString(&bytes_b));
  EXPECT_EQ(bytes_a, bytes_b)
      << "Project snapshot mismatch (" << context << ")\nExpected:\n"
      << norm_b.DebugString() << "\nActual:\n"
      << norm_a.DebugString();
}

}  // namespace

TEST_F(CommandsTest, DeltaRoundTrip_SetPluginParamAndCoalesce) {
  auto* t0 = hibiki::GetOrCreateTrack(state, 0);
  ASSERT_GE(t0->LoadPlugin("builtin://3xosc", 0, state.sample_rate).index, 0);
  t0->SetPluginId(0, state.allocEntityId());
  IPlugin* orig_plugin_ptr = t0->plugins[0].get();
  ASSERT_NE(orig_plugin_ptr, nullptr);

  orig_plugin_ptr->setParameterValue(0, 0.20);
  const auto state_before = hibiki::BuildProjectSnapshot(state);

  // Simulate 50 rapid parameter drag commands on param 0 (0.20 -> 0.85)
  for (int i = 1; i <= 50; ++i) {
    float val = 0.20f + (0.65f * static_cast<float>(i) / 50.0f);
    hibiki::pb::commands::PluginCmd cmd;
    cmd.set_action(hibiki::pb::commands::PluginCmd::ACTION_SET_PARAM);
    cmd.mutable_target()->set_track_index(0);
    cmd.mutable_target()->set_plugin_index(0);
    cmd.set_param_id(0);
    cmd.set_param_value(val);
    hibiki::handlePluginCmd(cmd, state, history);
  }

  EXPECT_EQ(history.undoCount(), 1u)
      << "50 rapid ACTION_SET_PARAM commands must coalesce into 1 transaction";
  const auto* node = history.getNode(history.currentNodeId());
  ASSERT_NE(node, nullptr);
  ASSERT_EQ(node->ops_size(), 1);
  ASSERT_TRUE(node->ops(0).has_set_plugin_param());
  EXPECT_NEAR(node->ops(0).set_plugin_param().old_value(), 0.20f, 1e-5f);
  EXPECT_NEAR(node->ops(0).set_plugin_param().new_value(), 0.85f, 1e-5f);

  const auto state_after = hibiki::BuildProjectSnapshot(state);

  // Undo -> state_before in O(1) without destroying live IPlugin instance
  {
    hibiki::pb::commands::ProjectCmd undo_cmd;
    undo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_UNDO);
    hibiki::handleProjectCmd(undo_cmd, state, history);
  }
  EXPECT_EQ(state.tracks[0]->plugins[0].get(), orig_plugin_ptr)
      << "O(1) SetPluginParamDelta undo must not reload/recreate IPlugin";
  EXPECT_NEAR(orig_plugin_ptr->getParameterValue(0), 0.20, 1e-5);
  ExpectProjectSnapshotsEqual(hibiki::BuildProjectSnapshot(state), state_before,
                              "SetPluginParamDelta undo");

  // Redo -> state_after in O(1)
  {
    hibiki::pb::commands::ProjectCmd redo_cmd;
    redo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_REDO);
    hibiki::handleProjectCmd(redo_cmd, state, history);
  }
  EXPECT_EQ(state.tracks[0]->plugins[0].get(), orig_plugin_ptr);
  EXPECT_NEAR(orig_plugin_ptr->getParameterValue(0), 0.85, 1e-5);
  ExpectProjectSnapshotsEqual(hibiki::BuildProjectSnapshot(state), state_after,
                              "SetPluginParamDelta redo");
}

TEST_F(CommandsTest, DeltaRoundTrip_SetTrackPropAllVariants) {
  auto* t1 = hibiki::GetOrCreateTrack(state, 1);
  t1->name = "Synth Bus";
  auto* t2 = hibiki::GetOrCreateTrack(state, 2);
  t2->track_type = hibiki::Track::TrackType::GROUP;
  auto* t3 = hibiki::GetOrCreateTrack(state, 3);
  t3->track_type = hibiki::Track::TrackType::AUX;
  ASSERT_GE(t1->LoadPlugin("builtin://eq", 0, state.sample_rate).index, 0);
  t1->SetPluginId(0, state.allocEntityId());
  Track* orig_t1_ptr = t1;

  // Disable coalescing so each distinct property edit is its own undo node
  history.setCoalesceWindowMs(0);

  auto verifyUndoRedoRoundTrip = [&](const std::string& label,
                                     auto&& mutateFn) {
    const auto before = hibiki::BuildProjectSnapshot(state);
    mutateFn();
    const auto after = hibiki::BuildProjectSnapshot(state);

    const auto* head = history.getNode(history.currentNodeId());
    ASSERT_NE(head, nullptr) << label;
    ASSERT_GT(head->ops_size(), 0) << label;
    EXPECT_TRUE(head->ops(0).has_set_track_prop())
        << label << " should record SetTrackPropDelta";

    hibiki::pb::commands::ProjectCmd undo_cmd;
    undo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_UNDO);
    hibiki::handleProjectCmd(undo_cmd, state, history);
    EXPECT_EQ(state.tracks[1].get(), orig_t1_ptr)
        << label << " O(1) undo must mutate Track in place";
    ExpectProjectSnapshotsEqual(hibiki::BuildProjectSnapshot(state), before,
                                label + " undo");

    hibiki::pb::commands::ProjectCmd redo_cmd;
    redo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_REDO);
    hibiki::handleProjectCmd(redo_cmd, state, history);
    EXPECT_EQ(state.tracks[1].get(), orig_t1_ptr)
        << label << " O(1) redo must mutate Track in place";
    ExpectProjectSnapshotsEqual(hibiki::BuildProjectSnapshot(state), after,
                                label + " redo");
  };

  verifyUndoRedoRoundTrip("SET_VOLUME", [&]() {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_SET_VOLUME);
    cmd.mutable_target()->set_track_index(1);
    cmd.set_value(0.82f);
    hibiki::handleTrackCmd(cmd, state, history);
  });

  verifyUndoRedoRoundTrip("SET_PAN", [&]() {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_SET_PAN);
    cmd.mutable_target()->set_track_index(1);
    cmd.set_value(-0.45f);
    hibiki::handleTrackCmd(cmd, state, history);
  });

  verifyUndoRedoRoundTrip("SET_MUTE", [&]() {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_SET_MUTE);
    cmd.mutable_target()->set_track_index(1);
    cmd.set_flag(true);
    hibiki::handleTrackCmd(cmd, state, history);
  });

  verifyUndoRedoRoundTrip("SET_SOLO", [&]() {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_SET_SOLO);
    cmd.mutable_target()->set_track_index(1);
    cmd.set_flag(true);
    hibiki::handleTrackCmd(cmd, state, history);
  });

  verifyUndoRedoRoundTrip("SET_EQ", [&]() {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_SET_EQ);
    cmd.mutable_target()->set_track_index(1);
    cmd.set_eq_low(0.75f);
    cmd.set_eq_mid(0.35f);
    cmd.set_eq_high(0.85f);
    hibiki::handleTrackCmd(cmd, state, history);
  });

  verifyUndoRedoRoundTrip("SET_STEREO_SEP", [&]() {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_SET_STEREO_SEP);
    cmd.mutable_target()->set_track_index(1);
    cmd.set_value(0.6f);
    hibiki::handleTrackCmd(cmd, state, history);
  });

  verifyUndoRedoRoundTrip("SET_OUTPUT_ROUTING", [&]() {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_SET_OUTPUT_ROUTING);
    cmd.mutable_target()->set_track_index(1);
    cmd.set_target_track_index(2);
    hibiki::handleTrackCmd(cmd, state, history);
  });

  verifyUndoRedoRoundTrip("SET_AUX_SEND", [&]() {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_SET_AUX_SEND);
    cmd.mutable_target()->set_track_index(1);
    cmd.set_aux_track_index(3);
    cmd.set_send_level(0.65f);
    cmd.set_pre_fader(true);
    hibiki::handleTrackCmd(cmd, state, history);
  });

  verifyUndoRedoRoundTrip("SET_GROUP_PARENT", [&]() {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_SET_GROUP_PARENT);
    cmd.mutable_target()->set_track_index(1);
    cmd.set_target_track_index(2);
    hibiki::handleTrackCmd(cmd, state, history);
  });

  verifyUndoRedoRoundTrip("ARM_RECORD", [&]() {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_ARM_RECORD);
    cmd.mutable_target()->set_track_index(1);
    hibiki::handleTrackCmd(cmd, state, history);
  });

  verifyUndoRedoRoundTrip("SET_PLUGIN_BYPASS", [&]() {
    hibiki::pb::commands::PluginCmd cmd;
    cmd.set_action(hibiki::pb::commands::PluginCmd::ACTION_SET_BYPASS);
    cmd.mutable_target()->set_track_index(1);
    cmd.mutable_target()->set_plugin_index(0);
    cmd.set_flag(false);  // flag=false -> bypassed=true
    hibiki::handlePluginCmd(cmd, state, history);
  });

  verifyUndoRedoRoundTrip("SET_PLUGIN_MIX", [&]() {
    hibiki::pb::commands::PluginCmd cmd;
    cmd.set_action(hibiki::pb::commands::PluginCmd::ACTION_SET_MIX);
    cmd.mutable_target()->set_track_index(1);
    cmd.mutable_target()->set_plugin_index(0);
    cmd.set_param_value(0.55f);
    hibiki::handlePluginCmd(cmd, state, history);
  });
}

TEST_F(CommandsTest, DeltaRoundTrip_MidiNoteDelta) {
  auto* t0 = hibiki::GetOrCreateTrack(state, 0);
  t0->AddTimelineClip("", 0.0, state.bpm, 4.0, state.sample_rate);
  ASSERT_EQ(t0->timeline_clips.size(), 1u);
  t0->timeline_clips[0]->clip_id = state.allocEntityId();
  Clip* orig_clip_ptr = t0->timeline_clips[0]->clip.get();

  // Seed initial note on timeline clip 0
  {
    hibiki::pb::commands::MidiCmd seed;
    seed.set_action(hibiki::pb::commands::MidiCmd::ACTION_UPDATE);
    seed.mutable_target()->set_track_index(0);
    seed.mutable_target()->set_timeline_clip(0);
    seed.set_resolution(480);
    auto* ev = seed.add_events();
    ev->set_tick(0);
    ev->set_pitch(60);
    ev->set_duration_ticks(480);
    ev->set_velocity(100);
    hibiki::handleMidiCmd(seed, state, history);
  }
  history.clear();

  const auto state_before = hibiki::BuildProjectSnapshot(state);

  // Apply MIDI note batch update (2 notes extending to 8 beats)
  {
    hibiki::pb::commands::MidiCmd cmd;
    cmd.set_action(hibiki::pb::commands::MidiCmd::ACTION_UPDATE);
    cmd.mutable_target()->set_track_index(0);
    cmd.mutable_target()->set_timeline_clip(0);
    cmd.set_resolution(480);
    auto* ev1 = cmd.add_events();
    ev1->set_tick(240);
    ev1->set_pitch(64);
    ev1->set_duration_ticks(240);
    ev1->set_velocity(110);
    auto* ev2 = cmd.add_events();
    ev2->set_tick(2880);  // beat 6.0
    ev2->set_pitch(67);
    ev2->set_duration_ticks(480);  // ends at beat 7.0
    ev2->set_velocity(95);
    hibiki::handleMidiCmd(cmd, state, history);
  }

  const auto* head = history.getNode(history.currentNodeId());
  ASSERT_NE(head, nullptr);
  ASSERT_EQ(head->ops_size(), 1);
  EXPECT_TRUE(head->ops(0).has_midi_note())
      << "MidiCmd::ACTION_UPDATE must record MidiNoteDelta";

  const auto state_after = hibiki::BuildProjectSnapshot(state);

  // Undo -> state_before in O(1) without recreating Clip
  {
    hibiki::pb::commands::ProjectCmd undo_cmd;
    undo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_UNDO);
    hibiki::handleProjectCmd(undo_cmd, state, history);
  }
  EXPECT_EQ(state.tracks[0]->timeline_clips[0]->clip.get(), orig_clip_ptr)
      << "MidiNoteDelta undo must mutate Clip in place";
  ExpectProjectSnapshotsEqual(hibiki::BuildProjectSnapshot(state), state_before,
                              "MidiNoteDelta undo");

  // Redo -> state_after in O(1)
  {
    hibiki::pb::commands::ProjectCmd redo_cmd;
    redo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_REDO);
    hibiki::handleProjectCmd(redo_cmd, state, history);
  }
  EXPECT_EQ(state.tracks[0]->timeline_clips[0]->clip.get(), orig_clip_ptr);
  ExpectProjectSnapshotsEqual(hibiki::BuildProjectSnapshot(state), state_after,
                              "MidiNoteDelta redo");
}

TEST_F(CommandsTest, DeltaRoundTrip_StepSequencerDelta) {
  history.setCoalesceWindowMs(0);

  auto verifySeqRoundTrip = [&](const std::string& label, auto&& mutateFn) {
    const auto before = hibiki::BuildProjectSnapshot(state);
    mutateFn();
    const auto after = hibiki::BuildProjectSnapshot(state);

    const auto* head = history.getNode(history.currentNodeId());
    ASSERT_NE(head, nullptr) << label;
    ASSERT_GT(head->ops_size(), 0) << label;
    EXPECT_TRUE(head->ops(0).has_step_seq())
        << label << " must record StepSequencerDelta";

    hibiki::pb::commands::ProjectCmd undo_cmd;
    undo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_UNDO);
    hibiki::handleProjectCmd(undo_cmd, state, history);
    ExpectProjectSnapshotsEqual(hibiki::BuildProjectSnapshot(state), before,
                                label + " undo");

    hibiki::pb::commands::ProjectCmd redo_cmd;
    redo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_REDO);
    hibiki::handleProjectCmd(redo_cmd, state, history);
    ExpectProjectSnapshotsEqual(hibiki::BuildProjectSnapshot(state), after,
                                label + " redo");
  };

  verifySeqRoundTrip("ADD_PATTERN", [&]() {
    hibiki::pb::commands::SequencerCmd cmd;
    cmd.set_action(hibiki::pb::commands::SequencerCmd::ACTION_ADD_PATTERN);
    cmd.set_pattern_index(0);
    cmd.set_name("Main Beat");
    cmd.set_length_steps(16);
    hibiki::handleSequencerCmd(cmd, state, history);
  });

  verifySeqRoundTrip("SET_PATTERN_LENGTH", [&]() {
    hibiki::pb::commands::SequencerCmd cmd;
    cmd.set_action(
        hibiki::pb::commands::SequencerCmd::ACTION_SET_PATTERN_LENGTH);
    cmd.set_pattern_index(0);
    cmd.set_length_steps(32);
    hibiki::handleSequencerCmd(cmd, state, history);
  });

  verifySeqRoundTrip("SET_STEP", [&]() {
    hibiki::pb::commands::SequencerCmd cmd;
    cmd.set_action(hibiki::pb::commands::SequencerCmd::ACTION_SET_STEP);
    cmd.set_pattern_index(0);
    cmd.set_channel_index(0);
    cmd.set_step_index(4);
    cmd.set_enabled(true);
    hibiki::handleSequencerCmd(cmd, state, history);
  });

  verifySeqRoundTrip("SET_STEP_GRAPH", [&]() {
    hibiki::pb::commands::SequencerCmd cmd;
    cmd.set_action(hibiki::pb::commands::SequencerCmd::ACTION_SET_STEP_GRAPH);
    cmd.set_pattern_index(0);
    cmd.set_channel_index(0);
    cmd.set_step_index(4);
    cmd.set_graph_param(0);  // velocity
    cmd.set_value(0.92f);
    hibiki::handleSequencerCmd(cmd, state, history);
  });

  verifySeqRoundTrip("SET_CHANNEL_NOTES", [&]() {
    hibiki::pb::commands::SequencerCmd cmd;
    cmd.set_action(
        hibiki::pb::commands::SequencerCmd::ACTION_SET_CHANNEL_NOTES);
    cmd.set_pattern_index(0);
    cmd.set_channel_index(0);
    auto* n = cmd.add_notes();
    n->set_tick(480);
    n->set_pitch(60);
    n->set_duration_ticks(240);
    n->set_velocity(105);
    hibiki::handleSequencerCmd(cmd, state, history);
  });
}

TEST_F(CommandsTest, DeltaRoundTrip_ClipTransformAndAutomationPointDelta) {
  history.setCoalesceWindowMs(0);

  auto* t0 = hibiki::GetOrCreateTrack(state, 0);
  auto* t1 = hibiki::GetOrCreateTrack(state, 1);
  t0->AddTimelineClip("", 1.0, state.bpm, 4.0, state.sample_rate);
  ASSERT_EQ(t0->timeline_clips.size(), 1u);
  t0->timeline_clips[0]->clip_id = state.allocEntityId();
  TimelineClip* orig_tc_ptr = t0->timeline_clips[0].get();

  // Also add an automation lane + clip on track 0
  t0->AddAutomationLane(0, 1);
  {
    auto atc = std::make_unique<TimelineClip>();
    atc->clip_id = state.allocEntityId();
    atc->start_time_sec = 0.0;
    atc->duration_beats = 4.0;
    atc->clip = std::make_unique<Clip>();
    atc->clip->type = Clip::Type::AUTOMATION;
    atc->clip->name = "Filter Curve";
    atc->clip->duration_beats = 4.0;
    pb::core::AutomationPoint p0;
    p0.set_time_beats(0.0f);
    p0.set_value(0.2f);
    atc->clip->automation_points.push_back(p0);
    t0->automation_lanes[0].clips.push_back(std::move(atc));
  }

  auto verifyClipTransformRoundTrip = [&](const std::string& label,
                                          auto&& mutateFn) {
    const auto before = hibiki::BuildProjectSnapshot(state);
    mutateFn();
    const auto after = hibiki::BuildProjectSnapshot(state);

    const auto* head = history.getNode(history.currentNodeId());
    ASSERT_NE(head, nullptr) << label;
    ASSERT_GT(head->ops_size(), 0) << label;
    EXPECT_TRUE(head->ops(0).has_clip_transform())
        << label << " must record ClipTransformDelta";

    hibiki::pb::commands::ProjectCmd undo_cmd;
    undo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_UNDO);
    hibiki::handleProjectCmd(undo_cmd, state, history);
    ExpectProjectSnapshotsEqual(hibiki::BuildProjectSnapshot(state), before,
                                label + " undo");

    hibiki::pb::commands::ProjectCmd redo_cmd;
    redo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_REDO);
    hibiki::handleProjectCmd(redo_cmd, state, history);
    ExpectProjectSnapshotsEqual(hibiki::BuildProjectSnapshot(state), after,
                                label + " redo");
  };

  verifyClipTransformRoundTrip("MOVE_TIMELINE_CLIP_SAME_TRACK", [&]() {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_MOVE_TIMELINE_CLIP);
    cmd.mutable_target()->set_track_index(0);
    cmd.mutable_target()->set_timeline_clip(0);
    cmd.set_target_track_index(0);
    cmd.set_value(3.5f);
    hibiki::handleTrackCmd(cmd, state, history);
  });
  EXPECT_EQ(t0->timeline_clips[0].get(), orig_tc_ptr);

  verifyClipTransformRoundTrip("RESIZE_AND_TRIM_TIMELINE_CLIP", [&]() {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_RESIZE_TIMELINE_CLIP);
    cmd.mutable_target()->set_track_index(0);
    cmd.mutable_target()->set_timeline_clip(0);
    cmd.mutable_clip_data()->set_duration_beats(8.0f);
    cmd.mutable_clip_data()->set_trim_start_beats(1.25f);
    hibiki::handleTrackCmd(cmd, state, history);
  });

  verifyClipTransformRoundTrip("SET_CLIP_FADE", [&]() {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_SET_CLIP_FADE);
    cmd.mutable_target()->set_track_index(0);
    cmd.mutable_target()->set_timeline_clip(0);
    cmd.set_value(0.25f);
    cmd.set_fade_out_sec(0.5f);
    hibiki::handleTrackCmd(cmd, state, history);
  });

  verifyClipTransformRoundTrip("SET_CLIP_LOOP", [&]() {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_SET_CLIP_LOOP);
    cmd.mutable_target()->set_track_index(0);
    cmd.mutable_target()->set_timeline_clip(0);
    cmd.set_flag(true);
    cmd.set_value(4.0f);
    hibiki::handleTrackCmd(cmd, state, history);
  });

  verifyClipTransformRoundTrip("SET_CLIP_MUTED", [&]() {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_SET_CLIP_MUTED);
    cmd.mutable_target()->set_track_index(0);
    cmd.mutable_target()->set_timeline_clip(0);
    cmd.set_flag(true);
    hibiki::handleTrackCmd(cmd, state, history);
  });

  verifyClipTransformRoundTrip("MOVE_TIMELINE_CLIP_CROSS_TRACK", [&]() {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_MOVE_TIMELINE_CLIP);
    cmd.mutable_target()->set_track_index(0);
    cmd.mutable_target()->set_timeline_clip(0);
    cmd.set_target_track_index(1);
    cmd.set_value(6.0f);
    hibiki::handleTrackCmd(cmd, state, history);
  });
  ASSERT_EQ(t1->timeline_clips.size(), 1u);
  EXPECT_EQ(t1->timeline_clips[0].get(), orig_tc_ptr)
      << "Cross-track ClipTransformDelta must transfer TimelineClip pointer in "
         "O(1)";

  verifyClipTransformRoundTrip("AUTOMATION_MOVE_CLIP", [&]() {
    hibiki::pb::commands::AutomationCmd cmd;
    cmd.set_action(hibiki::pb::commands::AutomationCmd::ACTION_MOVE_CLIP);
    cmd.mutable_target()->set_track_index(0);
    cmd.mutable_target()->set_lane_index(0);
    cmd.set_clip_index(0);
    cmd.set_start_time_sec(2.5f);
    hibiki::handleAutomationCmd(cmd, state, history);
  });

  verifyClipTransformRoundTrip("AUTOMATION_RESIZE_CLIP", [&]() {
    hibiki::pb::commands::AutomationCmd cmd;
    cmd.set_action(hibiki::pb::commands::AutomationCmd::ACTION_RESIZE_CLIP);
    cmd.mutable_target()->set_track_index(0);
    cmd.mutable_target()->set_lane_index(0);
    cmd.set_clip_index(0);
    cmd.set_duration_beats(12.0f);
    hibiki::handleAutomationCmd(cmd, state, history);
  });

  verifyClipTransformRoundTrip("AUTOMATION_RENAME_CLIP", [&]() {
    hibiki::pb::commands::AutomationCmd cmd;
    cmd.set_action(hibiki::pb::commands::AutomationCmd::ACTION_RENAME_CLIP);
    cmd.mutable_target()->set_track_index(0);
    cmd.mutable_target()->set_lane_index(0);
    cmd.set_clip_index(0);
    cmd.set_clip_name("Resonance Sweep");
    hibiki::handleAutomationCmd(cmd, state, history);
  });

  // Verify AutomationPointDelta round-trip
  {
    const auto before = hibiki::BuildProjectSnapshot(state);
    hibiki::pb::commands::AutomationCmd cmd;
    cmd.set_action(hibiki::pb::commands::AutomationCmd::ACTION_UPDATE_POINTS);
    cmd.mutable_target()->set_track_index(0);
    cmd.mutable_target()->set_lane_index(0);
    cmd.set_clip_index(0);
    auto* pt1 = cmd.add_points();
    pt1->set_time_beats(0.0f);
    pt1->set_value(0.1f);
    pt1->set_tension(0.0f);
    auto* pt2 = cmd.add_points();
    pt2->set_time_beats(4.0f);
    pt2->set_value(0.9f);
    pt2->set_tension(0.35f);
    hibiki::handleAutomationCmd(cmd, state, history);

    const auto* head = history.getNode(history.currentNodeId());
    ASSERT_NE(head, nullptr);
    ASSERT_EQ(head->ops_size(), 1);
    EXPECT_TRUE(head->ops(0).has_automation_point())
        << "AutomationCmd::ACTION_UPDATE_POINTS must record "
           "AutomationPointDelta";

    const auto after = hibiki::BuildProjectSnapshot(state);

    hibiki::pb::commands::ProjectCmd undo_cmd;
    undo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_UNDO);
    hibiki::handleProjectCmd(undo_cmd, state, history);
    ExpectProjectSnapshotsEqual(hibiki::BuildProjectSnapshot(state), before,
                                "AutomationPointDelta undo");

    hibiki::pb::commands::ProjectCmd redo_cmd;
    redo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_REDO);
    hibiki::handleProjectCmd(redo_cmd, state, history);
    ExpectProjectSnapshotsEqual(hibiki::BuildProjectSnapshot(state), after,
                                "AutomationPointDelta redo");
  }
}

TEST_F(CommandsTest, DeltaRoundTrip_PluginClipAndTrackEntityDeltas) {
  history.setCoalesceWindowMs(0);

  auto verifyStructuralRoundTrip = [&](const std::string& label,
                                       auto&& mutateFn, auto&& checkOpFn) {
    const auto before = hibiki::BuildProjectSnapshot(state);
    mutateFn();
    const auto after = hibiki::BuildProjectSnapshot(state);

    const auto* head = history.getNode(history.currentNodeId());
    ASSERT_NE(head, nullptr) << label;
    ASSERT_GT(head->ops_size(), 0) << label;
    checkOpFn(*head);

    hibiki::pb::commands::ProjectCmd undo_cmd;
    undo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_UNDO);
    hibiki::handleProjectCmd(undo_cmd, state, history);
    ExpectProjectSnapshotsEqual(hibiki::BuildProjectSnapshot(state), before,
                                label + " undo");

    hibiki::pb::commands::ProjectCmd redo_cmd;
    redo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_REDO);
    hibiki::handleProjectCmd(redo_cmd, state, history);
    ExpectProjectSnapshotsEqual(hibiki::BuildProjectSnapshot(state), after,
                                label + " redo");
  };

  auto hasOp = [](const hibiki::pb::history::UndoTransaction& tx,
                  hibiki::pb::history::DeltaOp::OpCase c) {
    for (const auto& op : tx.ops()) {
      if (op.op_case() == c) return true;
    }
    return false;
  };

  // 1. PluginCmd::ACTION_LOAD (insert instrument on new track 0 ->
  // TrackEntityDelta + PluginEntityDelta)
  verifyStructuralRoundTrip(
      "PLUGIN_LOAD_INSTRUMENT",
      [&]() {
        hibiki::pb::commands::PluginCmd cmd;
        cmd.set_action(hibiki::pb::commands::PluginCmd::ACTION_LOAD);
        cmd.mutable_target()->set_track_index(0);
        cmd.mutable_target()->set_plugin_index(0);
        cmd.set_path("builtin://3xosc");
        hibiki::handlePluginCmd(cmd, state, history);
      },
      [&](const auto& tx) {
        EXPECT_TRUE(hasOp(tx, hibiki::pb::history::DeltaOp::kPluginEntity));
      });

  // 2. PluginCmd::ACTION_LOAD (insert effect 1 & effect 2 on track 0)
  verifyStructuralRoundTrip(
      "PLUGIN_LOAD_FX1",
      [&]() {
        hibiki::pb::commands::PluginCmd cmd;
        cmd.set_action(hibiki::pb::commands::PluginCmd::ACTION_LOAD);
        cmd.mutable_target()->set_track_index(0);
        cmd.mutable_target()->set_plugin_index(1);
        cmd.set_path("builtin://eq");
        hibiki::handlePluginCmd(cmd, state, history);
      },
      [&](const auto& tx) {
        EXPECT_TRUE(hasOp(tx, hibiki::pb::history::DeltaOp::kPluginEntity));
      });

  verifyStructuralRoundTrip(
      "PLUGIN_LOAD_FX2",
      [&]() {
        hibiki::pb::commands::PluginCmd cmd;
        cmd.set_action(hibiki::pb::commands::PluginCmd::ACTION_LOAD);
        cmd.mutable_target()->set_track_index(0);
        cmd.mutable_target()->set_plugin_index(2);
        cmd.set_path("builtin://delay");
        hibiki::handlePluginCmd(cmd, state, history);
      },
      [&](const auto& tx) {
        EXPECT_TRUE(hasOp(tx, hibiki::pb::history::DeltaOp::kPluginEntity));
      });

  // 3. PluginCmd::ACTION_REORDER_PLUGIN (swap FX1 and FX2)
  verifyStructuralRoundTrip(
      "PLUGIN_REORDER",
      [&]() {
        hibiki::pb::commands::PluginCmd cmd;
        cmd.set_action(hibiki::pb::commands::PluginCmd::ACTION_REORDER_PLUGIN);
        cmd.mutable_target()->set_track_index(0);
        cmd.mutable_target()->set_plugin_index(1);
        cmd.set_target_plugin_index(2);
        hibiki::handlePluginCmd(cmd, state, history);
      },
      [&](const auto& tx) {
        EXPECT_TRUE(hasOp(tx, hibiki::pb::history::DeltaOp::kPluginEntity));
      });

  // 4. PluginCmd::ACTION_REMOVE (remove plugin at index 2)
  verifyStructuralRoundTrip(
      "PLUGIN_REMOVE",
      [&]() {
        hibiki::pb::commands::PluginCmd cmd;
        cmd.set_action(hibiki::pb::commands::PluginCmd::ACTION_REMOVE);
        cmd.mutable_target()->set_track_index(0);
        cmd.mutable_target()->set_plugin_index(2);
        hibiki::handlePluginCmd(cmd, state, history);
      },
      [&](const auto& tx) {
        EXPECT_TRUE(hasOp(tx, hibiki::pb::history::DeltaOp::kPluginEntity));
      });

  // 5. TrackCmd::ACTION_ADD_TIMELINE_CLIP, ACTION_COPY_TIMELINE_CLIP,
  // ACTION_REMOVE_TIMELINE_CLIP
  verifyStructuralRoundTrip(
      "ADD_TIMELINE_CLIP",
      [&]() {
        hibiki::pb::commands::TrackCmd cmd;
        cmd.set_action(
            hibiki::pb::commands::TrackCmd::ACTION_ADD_TIMELINE_CLIP);
        cmd.mutable_target()->set_track_index(0);
        cmd.set_value(2.0f);
        cmd.mutable_clip_data()->set_duration_beats(4.0f);
        hibiki::handleTrackCmd(cmd, state, history);
      },
      [&](const auto& tx) {
        EXPECT_TRUE(hasOp(tx, hibiki::pb::history::DeltaOp::kClipEntity));
      });

  verifyStructuralRoundTrip(
      "COPY_TIMELINE_CLIP",
      [&]() {
        hibiki::pb::commands::TrackCmd cmd;
        cmd.set_action(
            hibiki::pb::commands::TrackCmd::ACTION_COPY_TIMELINE_CLIP);
        cmd.mutable_target()->set_track_index(0);
        cmd.mutable_target()->set_timeline_clip(0);
        cmd.set_target_track_index(0);
        cmd.set_value(6.0f);
        cmd.set_flag(false);
        hibiki::handleTrackCmd(cmd, state, history);
      },
      [&](const auto& tx) {
        EXPECT_TRUE(hasOp(tx, hibiki::pb::history::DeltaOp::kClipEntity));
      });

  verifyStructuralRoundTrip(
      "REMOVE_TIMELINE_CLIP",
      [&]() {
        hibiki::pb::commands::TrackCmd cmd;
        cmd.set_action(
            hibiki::pb::commands::TrackCmd::ACTION_REMOVE_TIMELINE_CLIP);
        cmd.mutable_target()->set_track_index(0);
        cmd.mutable_target()->set_timeline_clip(1);
        hibiki::handleTrackCmd(cmd, state, history);
      },
      [&](const auto& tx) {
        EXPECT_TRUE(hasOp(tx, hibiki::pb::history::DeltaOp::kClipEntity));
      });

  // 6. Session clip LOAD_CLIP & DELETE_CLIP
  verifyStructuralRoundTrip(
      "LOAD_SESSION_CLIP",
      [&]() {
        hibiki::pb::commands::TrackCmd cmd;
        cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_LOAD_CLIP);
        cmd.mutable_target()->set_track_index(0);
        cmd.mutable_target()->set_session_slot(0);
        cmd.mutable_clip_data()->set_path(
            hibiki::find_test_file("testdata/test.mid"));
        cmd.mutable_clip_data()->set_is_loop(true);
        hibiki::handleTrackCmd(cmd, state, history);
      },
      [&](const auto& tx) {
        EXPECT_TRUE(hasOp(tx, hibiki::pb::history::DeltaOp::kClipEntity));
      });

  verifyStructuralRoundTrip(
      "DELETE_SESSION_CLIP",
      [&]() {
        hibiki::pb::commands::TrackCmd cmd;
        cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_DELETE_CLIP);
        cmd.mutable_target()->set_track_index(0);
        cmd.mutable_target()->set_session_slot(0);
        hibiki::handleTrackCmd(cmd, state, history);
      },
      [&](const auto& tx) {
        EXPECT_TRUE(hasOp(tx, hibiki::pb::history::DeltaOp::kClipEntity));
      });

  // 7. Automation lane ADD_LANE, ADD_CLIP, REMOVE_CLIP, REMOVE_LANE
  verifyStructuralRoundTrip(
      "AUTOMATION_ADD_LANE",
      [&]() {
        hibiki::pb::commands::AutomationCmd cmd;
        cmd.set_action(hibiki::pb::commands::AutomationCmd::ACTION_ADD_LANE);
        cmd.mutable_target()->set_track_index(0);
        cmd.mutable_target()->set_plugin_index(0);
        cmd.set_param_id(0);
        hibiki::handleAutomationCmd(cmd, state, history);
      },
      [&](const auto& tx) {
        EXPECT_TRUE(hasOp(tx, hibiki::pb::history::DeltaOp::kTrackEntity));
      });

  verifyStructuralRoundTrip(
      "AUTOMATION_ADD_CLIP",
      [&]() {
        hibiki::pb::commands::AutomationCmd cmd;
        cmd.set_action(hibiki::pb::commands::AutomationCmd::ACTION_ADD_CLIP);
        cmd.mutable_target()->set_track_index(0);
        cmd.mutable_target()->set_lane_index(0);
        cmd.set_start_time_sec(1.0f);
        cmd.set_duration_beats(4.0f);
        hibiki::handleAutomationCmd(cmd, state, history);
      },
      [&](const auto& tx) {
        EXPECT_TRUE(hasOp(tx, hibiki::pb::history::DeltaOp::kClipEntity));
      });

  verifyStructuralRoundTrip(
      "AUTOMATION_REMOVE_CLIP",
      [&]() {
        hibiki::pb::commands::AutomationCmd cmd;
        cmd.set_action(hibiki::pb::commands::AutomationCmd::ACTION_REMOVE_CLIP);
        cmd.mutable_target()->set_track_index(0);
        cmd.mutable_target()->set_lane_index(0);
        cmd.set_clip_index(0);
        hibiki::handleAutomationCmd(cmd, state, history);
      },
      [&](const auto& tx) {
        EXPECT_TRUE(hasOp(tx, hibiki::pb::history::DeltaOp::kClipEntity));
      });

  verifyStructuralRoundTrip(
      "AUTOMATION_REMOVE_LANE",
      [&]() {
        hibiki::pb::commands::AutomationCmd cmd;
        cmd.set_action(hibiki::pb::commands::AutomationCmd::ACTION_REMOVE_LANE);
        cmd.mutable_target()->set_track_index(0);
        cmd.mutable_target()->set_lane_index(0);
        hibiki::handleAutomationCmd(cmd, state, history);
      },
      [&](const auto& tx) {
        EXPECT_TRUE(hasOp(tx, hibiki::pb::history::DeltaOp::kTrackEntity));
      });

  // 8. SequencerCmd::ACTION_ADD_CHANNEL
  verifyStructuralRoundTrip(
      "SEQUENCER_ADD_CHANNEL",
      [&]() {
        hibiki::pb::commands::SequencerCmd cmd;
        cmd.set_action(hibiki::pb::commands::SequencerCmd::ACTION_ADD_CHANNEL);
        cmd.set_channel_index(0);
        cmd.set_name("Acid Lead");
        cmd.set_uri("builtin://acid_bass");
        cmd.set_category("Synths");
        cmd.set_mixer_insert(1);
        hibiki::handleSequencerCmd(cmd, state, history);
      },
      [&](const auto& tx) {
        EXPECT_TRUE(hasOp(tx, hibiki::pb::history::DeltaOp::kStepSeq));
        EXPECT_TRUE(hasOp(tx, hibiki::pb::history::DeltaOp::kTrackEntity));
      });
}

TEST_F(CommandsTest, HistoryIpc_ListHistoryBranchingRedoAndSwitchNode) {
  history.setCoalesceWindowMs(0);

  // Branch A: set BPM to 130
  {
    hibiki::pb::commands::ProjectCmd cmd;
    cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_SET_BPM);
    cmd.set_bpm(130.0f);
    hibiki::handleProjectCmd(cmd, state, history);
  }
  const uint64_t branch_a_node = history.currentNodeId();
  EXPECT_DOUBLE_EQ(state.bpm.load(), 130.0);

  // Undo back to root (BPM = 120)
  {
    hibiki::pb::commands::ProjectCmd undo_cmd;
    undo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_UNDO);
    hibiki::handleProjectCmd(undo_cmd, state, history);
  }
  EXPECT_DOUBLE_EQ(state.bpm.load(), 120.0);

  // Branch B: set BPM to 150 (creates sibling branch node!)
  {
    hibiki::pb::commands::ProjectCmd cmd;
    cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_SET_BPM);
    cmd.set_bpm(150.0f);
    hibiki::handleProjectCmd(cmd, state, history);
  }
  const uint64_t branch_b_node = history.currentNodeId();
  EXPECT_NE(branch_b_node, branch_a_node);
  EXPECT_DOUBLE_EQ(state.bpm.load(), 150.0);

  // Query history tree over IPC (ACTION_LIST_HISTORY)
  std::vector<hibiki::pb::notifications::HistoryTreeInfo> tree_infos;
  hibiki::g_ipc_enabled = true;
  hibiki::setNotificationHandler([&](const uint8_t* buf, size_t size) {
    hibiki::pb::notifications::Notification n;
    if (n.ParseFromArray(buf, static_cast<int>(size)) &&
        n.has_history_tree_info()) {
      tree_infos.push_back(n.history_tree_info());
    }
  });

  {
    hibiki::pb::commands::ProjectCmd list_cmd;
    list_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_LIST_HISTORY);
    hibiki::handleProjectCmd(list_cmd, state, history);
  }
  ASSERT_EQ(tree_infos.size(), 1u);
  EXPECT_EQ(tree_infos.back().current_node_id(), branch_b_node);
  ASSERT_EQ(tree_infos.back().nodes_size(),
            3);  // root(0), branchA(1), branchB(2)
  ASSERT_EQ(tree_infos.back().nodes(0).children_ids_size(), 2);

  // Jump directly from Branch B to sibling Branch A via
  // ACTION_SWITCH_HISTORY_NODE
  {
    hibiki::pb::commands::ProjectCmd switch_cmd;
    switch_cmd.set_action(
        hibiki::pb::commands::ProjectCmd::ACTION_SWITCH_HISTORY_NODE);
    switch_cmd.set_target_node_id(branch_a_node);
    hibiki::handleProjectCmd(switch_cmd, state, history);
  }
  EXPECT_DOUBLE_EQ(state.bpm.load(), 130.0);
  EXPECT_EQ(history.currentNodeId(), branch_a_node);

  // Undo to root, then ACTION_REDO selecting branch_index=1 (Branch B = 150)
  {
    hibiki::pb::commands::ProjectCmd undo_cmd;
    undo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_UNDO);
    hibiki::handleProjectCmd(undo_cmd, state, history);
    EXPECT_DOUBLE_EQ(state.bpm.load(), 120.0);

    hibiki::pb::commands::ProjectCmd redo_b;
    redo_b.set_action(hibiki::pb::commands::ProjectCmd::ACTION_REDO);
    redo_b.set_branch_index(1);
    hibiki::handleProjectCmd(redo_b, state, history);
    EXPECT_DOUBLE_EQ(state.bpm.load(), 150.0);
  }

  hibiki::setNotificationHandler(nullptr);
  hibiki::g_ipc_enabled = false;
}

// Phase 5.3 Test: Moving, duplicating, and undoing/redoing a TimelineClip
// moves/duplicates its clip-bound automation lanes together and renders
// accurately at the new timeline positions.
TEST_F(CommandsTest, ClipBoundAutomationMoveDuplicateUndoRedoAndRender) {
  state.bpm = 120.0;  // 2 beats/sec
  state.sample_rate = 48000.0;
  state.playback_mode = hibiki::SequencerPlaybackMode::SONG;

  auto* track = hibiki::GetOrCreateTrack(state, 1);
  track->track_id = state.allocEntityId();
  auto plug = std::make_unique<hibiki::MockPlugin>();
  plug->setParameterValue(0, 0.0);
  auto* plug_ptr = plug.get();
  track->plugins.push_back(std::move(plug));
  track->plugin_ids.push_back(state.allocEntityId());

  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip_id = state.allocEntityId();
  tc->clip = std::make_unique<hibiki::Clip>();
  tc->clip->type = hibiki::Clip::Type::MIDI;
  tc->clip->name = "Synth Clip";
  tc->start_time_sec = 0.0;  // Beats 0..4
  tc->duration_beats = 4.0;
  track->timeline_clips.push_back(std::move(tc));

  // 1. Attach clip-bound automation curve [0.0 -> 0.2, 4.0 -> 1.0] via command
  {
    hibiki::pb::commands::AutomationCmd acmd;
    acmd.set_action(
        hibiki::pb::commands::AutomationCmd::ACTION_SET_CLIP_AUTOMATION);
    acmd.mutable_target()->set_track_index(1);
    acmd.mutable_target()->set_plugin_index(0);
    acmd.set_clip_index(0);
    acmd.set_param_id(0);
    auto* p0 = acmd.add_points();
    p0->set_time_beats(0.0f);
    p0->set_value(0.2f);
    auto* p1 = acmd.add_points();
    p1->set_time_beats(4.0f);
    p1->set_value(1.0f);
    hibiki::handleAutomationCmd(acmd, state, history);
  }
  ASSERT_EQ(track->timeline_clips[0]->clip_automation_lanes.size(), 1u);

  // 2. Move clip from t = 0.0s to t = 4.0s (beats 8..12)
  {
    hibiki::pb::commands::TrackCmd mcmd;
    mcmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_MOVE_TIMELINE_CLIP);
    mcmd.mutable_target()->set_track_index(1);
    mcmd.mutable_target()->set_timeline_clip(0);
    mcmd.set_value(4.0f);
    mcmd.set_target_track_index(1);
    hibiki::handleTrackCmd(mcmd, state, history);
  }
  EXPECT_NEAR(track->timeline_clips[0]->start_time_sec, 4.0, 1e-5);
  ASSERT_EQ(track->timeline_clips[0]->clip_automation_lanes.size(), 1u);

  // 3. Duplicate moved clip to t = 8.0s (beats 16..20)
  {
    hibiki::pb::commands::TrackCmd ccmd;
    ccmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_COPY_TIMELINE_CLIP);
    ccmd.mutable_target()->set_track_index(1);
    ccmd.mutable_target()->set_timeline_clip(0);
    ccmd.set_value(8.0f);
    ccmd.set_target_track_index(1);
    ccmd.set_flag(false);  // deep copy
    hibiki::handleTrackCmd(ccmd, state, history);
  }
  ASSERT_EQ(track->timeline_clips.size(), 2u);
  EXPECT_NEAR(track->timeline_clips[1]->start_time_sec, 8.0, 1e-5);
  ASSERT_EQ(track->timeline_clips[1]->clip_automation_lanes.size(), 1u);
  EXPECT_EQ(track->timeline_clips[1]->clip_automation_lanes[0].points.size(),
            2u);

  // Render midpoint of the duplicated clip (t = 9.0s -> local beat 2.0 -> 0.6)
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
  opts.cur_playhead_sec = 9.0;
  hibiki::RenderProjectAudioBlock(state, ctx, ws, bs, opts);
  EXPECT_NEAR(plug_ptr->getParameterValue(0), 0.6, 0.02);

  // 4. Undo duplicate -> 1 clip remains at t = 4.0s with its automation lane
  hibiki::pb::commands::ProjectCmd undo_cmd;
  undo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_UNDO);
  hibiki::handleProjectCmd(undo_cmd, state, history);
  ASSERT_EQ(track->timeline_clips.size(), 1u);
  EXPECT_NEAR(track->timeline_clips[0]->start_time_sec, 4.0, 1e-5);
  ASSERT_EQ(track->timeline_clips[0]->clip_automation_lanes.size(), 1u);

  // 5. Undo move -> clip back at t = 0.0s with its automation lane
  hibiki::handleProjectCmd(undo_cmd, state, history);
  ASSERT_EQ(track->timeline_clips.size(), 1u);
  EXPECT_NEAR(track->timeline_clips[0]->start_time_sec, 0.0, 1e-5);
  ASSERT_EQ(track->timeline_clips[0]->clip_automation_lanes.size(), 1u);

  // 6. Redo move & redo duplicate -> both clips and automation lanes restored!
  hibiki::pb::commands::ProjectCmd redo_cmd;
  redo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_REDO);
  hibiki::handleProjectCmd(redo_cmd, state, history);
  hibiki::handleProjectCmd(redo_cmd, state, history);
  ASSERT_EQ(track->timeline_clips.size(), 2u);
  EXPECT_NEAR(track->timeline_clips[0]->start_time_sec, 4.0, 1e-5);
  EXPECT_NEAR(track->timeline_clips[1]->start_time_sec, 8.0, 1e-5);
  ASSERT_EQ(track->timeline_clips[1]->clip_automation_lanes.size(), 1u);

  // Render midpoint of clip 0 at t = 5.0s -> local beat 2.0 -> value 0.6
  plug_ptr->setParameterValue(0, 0.0);
  opts.cur_playhead_sec = 5.0;
  hibiki::RenderProjectAudioBlock(state, ctx, ws, bs, opts);
  EXPECT_NEAR(plug_ptr->getParameterValue(0), 0.6, 0.02);
}

TEST_F(CommandsTest, FreezeAndUnfreezeTrackCommand) {
  auto* tr = hibiki::GetOrCreateTrack(state, 1);
  ASSERT_GE(tr->LoadPlugin("builtin://sylph", 0, 44100.0).index, 0);
  tr->SetPluginId(0, state.allocEntityId());
  tr->AddTimelineClip("", 0.0, 120.0, 2.0, 44100.0);
  ASSERT_FALSE(tr->timeline_clips.empty());
  hibiki::MidiEvent on{};
  on.beats = 0.0;
  on.type = 0x90;
  on.note = 60;
  on.velocity = 100;
  hibiki::MidiEvent off{};
  off.beats = 1.0;
  off.type = 0x80;
  off.note = 60;
  off.velocity = 0;
  tr->timeline_clips[0]->clip->midi_events.push_back(on);
  tr->timeline_clips[0]->clip->midi_events.push_back(off);

  const char* tmp = std::getenv("TEST_TMPDIR");
  std::string cache_dir = tmp ? std::string(tmp) + "/cmd_freeze_cache"
                              : "/tmp/hibiki_cmd_freeze_cache";

  hibiki::pb::commands::TrackCmd fcmd;
  fcmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_FREEZE_TRACK);
  fcmd.mutable_target()->set_track_index(1);
  fcmd.set_cache_dir(cache_dir);
  fcmd.set_bounce_tail_sec(0.2f);
  hibiki::handleTrackCmd(fcmd, state, history);

  EXPECT_TRUE(tr->freeze_state.is_frozen);
  EXPECT_FALSE(tr->freeze_state.frozen_wav_path.empty());

  hibiki::pb::commands::TrackCmd ucmd;
  ucmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_UNFREEZE_TRACK);
  ucmd.mutable_target()->set_track_index(1);
  hibiki::handleTrackCmd(ucmd, state, history);

  EXPECT_FALSE(tr->freeze_state.is_frozen);
}

TEST_F(CommandsTest, BounceTrackInPlaceUndoRedo) {
  auto* tr = hibiki::GetOrCreateTrack(state, 1);
  tr->name = "SynthTrack";
  ASSERT_GE(tr->LoadPlugin("builtin://3xosc", 0, 44100.0).index, 0);
  tr->SetPluginId(0, state.allocEntityId());
  tr->AddTimelineClip("", 0.0, 120.0, 2.0, 44100.0);
  ASSERT_EQ(tr->timeline_clips.size(), 1u);
  hibiki::MidiEvent on{};
  on.beats = 0.0;
  on.type = 0x90;
  on.note = 60;
  on.velocity = 110;
  hibiki::MidiEvent off{};
  off.beats = 1.0;
  off.type = 0x80;
  off.note = 60;
  off.velocity = 0;
  tr->timeline_clips[0]->clip->midi_events.push_back(on);
  tr->timeline_clips[0]->clip->midi_events.push_back(off);

  const char* tmp = std::getenv("TEST_TMPDIR");
  std::string cache_dir = tmp ? std::string(tmp) + "/cmd_bounce_track_cache"
                              : "/tmp/hibiki_cmd_bounce_track_cache";

  hibiki::pb::commands::TrackCmd bcmd;
  bcmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_BOUNCE_TRACK_IN_PLACE);
  bcmd.mutable_target()->set_track_index(1);
  bcmd.set_cache_dir(cache_dir);
  bcmd.set_bounce_tail_sec(0.2f);
  hibiki::handleTrackCmd(bcmd, state, history);

  // Source clip muted, new bounced audio track created at index 2.
  EXPECT_TRUE(tr->timeline_clips[0]->muted);
  ASSERT_EQ(state.tracks.count(2), 1u);
  ASSERT_EQ(state.tracks[2]->timeline_clips.size(), 1u);
  EXPECT_EQ(state.tracks[2]->timeline_clips[0]->clip->type,
            hibiki::Clip::Type::AUDIO);

  // Undo reverts Bounce in Place cleanly: removes track 2 and unmutes source.
  hibiki::pb::commands::ProjectCmd undo_cmd;
  undo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_UNDO);
  hibiki::handleProjectCmd(undo_cmd, state, history);
  EXPECT_FALSE(tr->timeline_clips[0]->muted);
  EXPECT_EQ(state.tracks.count(2), 0u);

  // Redo reapplies Bounce in Place cleanly.
  hibiki::pb::commands::ProjectCmd redo_cmd;
  redo_cmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_REDO);
  hibiki::handleProjectCmd(redo_cmd, state, history);
  EXPECT_TRUE(tr->timeline_clips[0]->muted);
  ASSERT_EQ(state.tracks.count(2), 1u);
  ASSERT_EQ(state.tracks[2]->timeline_clips.size(), 1u);
}

TEST_F(CommandsTest, ExportStemsCommand) {
  auto* t1 = hibiki::GetOrCreateTrack(state, 1);
  t1->name = "Kick";
  ASSERT_GE(t1->LoadPlugin("builtin://3xosc", 0, 44100.0).index, 0);
  t1->SetPluginId(0, state.allocEntityId());
  t1->AddTimelineClip("", 0.0, 120.0, 1.0, 44100.0);
  hibiki::MidiEvent on{};
  on.beats = 0.0;
  on.type = 0x90;
  on.note = 48;
  on.velocity = 110;
  hibiki::MidiEvent off{};
  off.beats = 0.5;
  off.type = 0x80;
  off.note = 48;
  off.velocity = 0;
  t1->timeline_clips[0]->clip->midi_events.push_back(on);
  t1->timeline_clips[0]->clip->midi_events.push_back(off);

  const char* tmp = std::getenv("TEST_TMPDIR");
  std::string out_dir = tmp ? std::string(tmp) + "/cmd_export_stems"
                            : "/tmp/hibiki_cmd_export_stems";

  hibiki::pb::commands::ProjectCmd scmd;
  scmd.set_action(hibiki::pb::commands::ProjectCmd::ACTION_EXPORT_STEMS);
  scmd.set_path(out_dir);
  scmd.set_export_float32(true);
  scmd.set_tail_sec(0.1f);
  hibiki::handleProjectCmd(scmd, state, history);

  EXPECT_TRUE(std::filesystem::exists(out_dir + "/master.wav"));
}

// ─── Modulation commands (Phase 5/6 coverage & bug-fix tests) ───────

TEST_F(CommandsTest, ModulationCmdPerPluginLifecycle) {
  auto* tr = hibiki::GetOrCreateTrack(state, 1);
  auto mock = std::make_unique<hibiki::MockPlugin>();
  auto* mock_ptr = mock.get();
  mock_ptr->setParameterValue(0, 0.4);
  tr->plugins.push_back(std::move(mock));
  tr->plugin_ids.push_back(state.allocEntityId());

  // 1. ACTION_ADD on slot 0 with out-of-range depth/waveform (must clamp)
  {
    hibiki::pb::commands::ModulationCmd cmd;
    cmd.set_action(hibiki::pb::commands::ModulationCmd::ACTION_ADD);
    cmd.mutable_target()->set_track_index(1);
    cmd.mutable_target()->set_plugin_index(0);
    cmd.set_slot_index(0);
    cmd.set_waveform(99);
    cmd.set_rate_hz(2.5f);
    cmd.set_depth(2.0f);
    cmd.set_sync_to_tempo(true);
    hibiki::handleModulationCmd(cmd, state);
  }
  ASSERT_EQ(tr->modulations.count(0), 1u);
  const auto& m0 = tr->modulations[0].slots[0];
  EXPECT_EQ(m0.waveform, hibiki::Modulator::Waveform::RANDOM_SMOOTH);
  EXPECT_FLOAT_EQ(m0.rate_hz, 2.5f);
  EXPECT_FLOAT_EQ(m0.depth, 1.0f);
  EXPECT_TRUE(m0.sync_to_tempo);

  // 2. ACTION_CONFIGURE updates rate/depth/waveform/sync
  {
    hibiki::pb::commands::ModulationCmd cmd;
    cmd.set_action(hibiki::pb::commands::ModulationCmd::ACTION_CONFIGURE);
    cmd.mutable_target()->set_track_index(1);
    cmd.mutable_target()->set_plugin_index(0);
    cmd.set_slot_index(0);
    cmd.set_waveform(static_cast<int>(hibiki::Modulator::Waveform::SAW));
    cmd.set_rate_hz(4.0f);
    cmd.set_depth(-0.5f);
    cmd.set_sync_to_tempo(false);
    hibiki::handleModulationCmd(cmd, state);
  }
  EXPECT_EQ(tr->modulations[0].slots[0].waveform,
            hibiki::Modulator::Waveform::SAW);
  EXPECT_FLOAT_EQ(tr->modulations[0].slots[0].rate_hz, 4.0f);
  EXPECT_FLOAT_EQ(tr->modulations[0].slots[0].depth, -0.5f);
  EXPECT_FALSE(tr->modulations[0].slots[0].sync_to_tempo);

  // 3. ACTION_ASSIGN binds param 0, captures base value 0.4, looks up name
  {
    hibiki::pb::commands::ModulationCmd cmd;
    cmd.set_action(hibiki::pb::commands::ModulationCmd::ACTION_ASSIGN);
    cmd.mutable_target()->set_track_index(1);
    cmd.mutable_target()->set_plugin_index(0);
    cmd.set_slot_index(0);
    cmd.set_target_param_id(0);
    hibiki::handleModulationCmd(cmd, state);
  }
  EXPECT_TRUE(tr->modulations[0].slots[0].assigned);
  EXPECT_EQ(tr->modulations[0].slots[0].param_id, 0u);
  EXPECT_FALSE(tr->modulations[0].slots[0].param_name.empty());

  // Simulate modulation altering live parameter value, then ACTION_REMOVE
  // should restore base parameter value (0.4) and clear the slot.
  mock_ptr->setParameterValue(0, 0.9);
  {
    hibiki::pb::commands::ModulationCmd cmd;
    cmd.set_action(hibiki::pb::commands::ModulationCmd::ACTION_REMOVE);
    cmd.mutable_target()->set_track_index(1);
    cmd.mutable_target()->set_plugin_index(0);
    cmd.set_slot_index(0);
    hibiki::handleModulationCmd(cmd, state);
  }
  EXPECT_FALSE(tr->modulations[0].slots[0].assigned);
  EXPECT_DOUBLE_EQ(mock_ptr->getParameterValue(0), 0.4);

  // 4. Null plugin slot safety in ACTION_ASSIGN (must not crash)
  tr->plugins.push_back(nullptr);
  {
    hibiki::pb::commands::ModulationCmd cmd;
    cmd.set_action(hibiki::pb::commands::ModulationCmd::ACTION_ASSIGN);
    cmd.mutable_target()->set_track_index(1);
    cmd.mutable_target()->set_plugin_index(1);
    cmd.set_slot_index(0);
    cmd.set_target_param_id(0);
    hibiki::handleModulationCmd(cmd, state);
  }
}

TEST_F(CommandsTest, ModulationCmdGlobalLifecycleAndConfigurePreservesFields) {
  // 1. ACTION_ADD_GLOBAL
  {
    hibiki::pb::commands::ModulationCmd cmd;
    cmd.set_action(hibiki::pb::commands::ModulationCmd::ACTION_ADD_GLOBAL);
    auto* gm = cmd.mutable_global_modulator();
    gm->set_type(hibiki::pb::core::MOD_TYPE_LFO);
    gm->set_enabled(true);
    gm->set_rate_hz(3.0f);
    hibiki::handleModulationCmd(cmd, state);
  }
  ASSERT_EQ(state.global_modulators.size(), 1u);
  const uint64_t mid = state.global_modulators[0].modifier_id;
  EXPECT_GT(mid, 0u);
  EXPECT_EQ(state.global_modulators[0].name, "Modifier 1");

  // 2. ACTION_ADD_DESTINATION (clamps depth)
  {
    hibiki::pb::commands::ModulationCmd cmd;
    cmd.set_action(hibiki::pb::commands::ModulationCmd::ACTION_ADD_DESTINATION);
    cmd.set_modifier_id(mid);
    auto* dst = cmd.mutable_destination();
    dst->set_track_index(1);
    dst->set_plugin_index(0);
    dst->set_param_id(4);
    dst->set_depth(1.75f);
    dst->set_bipolar(true);
    dst->set_param_name("Cutoff");
    hibiki::handleModulationCmd(cmd, state);
  }
  ASSERT_EQ(state.global_modulators[0].destinations.size(), 1u);
  EXPECT_FLOAT_EQ(state.global_modulators[0].destinations[0].depth, 1.0f);

  // 3. ACTION_CONFIGURE_GLOBAL updating rate without resending name/dests
  //    must preserve existing name and destinations!
  {
    hibiki::pb::commands::ModulationCmd cmd;
    cmd.set_action(
        hibiki::pb::commands::ModulationCmd::ACTION_CONFIGURE_GLOBAL);
    cmd.set_modifier_id(mid);
    auto* gm = cmd.mutable_global_modulator();
    gm->set_type(hibiki::pb::core::MOD_TYPE_LFO);
    gm->set_enabled(true);
    gm->set_rate_hz(6.0f);
    hibiki::handleModulationCmd(cmd, state);
  }
  EXPECT_FLOAT_EQ(state.global_modulators[0].rate_hz, 6.0f);
  EXPECT_EQ(state.global_modulators[0].name, "Modifier 1");
  ASSERT_EQ(state.global_modulators[0].destinations.size(), 1u);

  // 4. ACTION_REMOVE_DESTINATION (out-of-range is rejected, valid succeeds)
  {
    hibiki::pb::commands::ModulationCmd cmd;
    cmd.set_action(
        hibiki::pb::commands::ModulationCmd::ACTION_REMOVE_DESTINATION);
    cmd.set_modifier_id(mid);
    cmd.set_destination_index(99);
    hibiki::handleModulationCmd(cmd, state);
  }
  EXPECT_EQ(state.global_modulators[0].destinations.size(), 1u);
  {
    hibiki::pb::commands::ModulationCmd cmd;
    cmd.set_action(
        hibiki::pb::commands::ModulationCmd::ACTION_REMOVE_DESTINATION);
    cmd.set_modifier_id(mid);
    cmd.set_destination_index(0);
    hibiki::handleModulationCmd(cmd, state);
  }
  EXPECT_TRUE(state.global_modulators[0].destinations.empty());

  // 5. ACTION_REMOVE_GLOBAL (missing id is no-op, valid removes)
  {
    hibiki::pb::commands::ModulationCmd cmd;
    cmd.set_action(hibiki::pb::commands::ModulationCmd::ACTION_REMOVE_GLOBAL);
    cmd.set_modifier_id(999999);
    hibiki::handleModulationCmd(cmd, state);
  }
  EXPECT_EQ(state.global_modulators.size(), 1u);
  {
    hibiki::pb::commands::ModulationCmd cmd;
    cmd.set_action(hibiki::pb::commands::ModulationCmd::ACTION_REMOVE_GLOBAL);
    cmd.set_modifier_id(mid);
    hibiki::handleModulationCmd(cmd, state);
  }
  EXPECT_TRUE(state.global_modulators.empty());
}

TEST_F(CommandsTest, PluginListDirectoryExpandsNestedVst3Bundles) {
  namespace fs = std::filesystem;
  const char* tmp = std::getenv("TEST_TMPDIR");
  fs::path root = tmp ? fs::path(tmp) / "cmd_plugin_list_dir_test"
                      : fs::temp_directory_path() / "cmd_plugin_list_dir_test";
  std::error_code ec;
  fs::remove_all(root, ec);
  fs::create_directories(root / "Alpha.vst3" / "Contents", ec);
  fs::create_directories(root / "Vendor" / "Beta.vst3" / "Contents", ec);
  fs::create_directories(root / "Alpha.vst3" / "Contents" / "Inner.vst3", ec);

  auto hasPathEnding = [](const std::vector<std::string>& paths,
                          const std::string& suffix) {
    return std::any_of(paths.begin(), paths.end(), [&](const std::string& p) {
      return p.size() >= suffix.size() &&
             p.compare(p.size() - suffix.size(), suffix.size(), suffix) == 0;
    });
  };

  // 1. Single directory path expands nested .vst3 bundles without descending
  //    into .vst3/Contents/.
  {
    hibiki::pb::commands::PluginCmd cmd;
    cmd.set_action(hibiki::pb::commands::PluginCmd::ACTION_LIST);
    cmd.set_path(root.string());
    auto targets = hibiki::resolvePluginListTargets(cmd);
    EXPECT_EQ(targets.size(), 2u);
    EXPECT_TRUE(hasPathEnding(targets, "Alpha.vst3"));
    EXPECT_TRUE(hasPathEnding(targets, "Beta.vst3"));
    EXPECT_FALSE(hasPathEnding(targets, "Inner.vst3"));
  }

  // 2. Batch paths_size() > 0 expands directory entries and deduplicates
  //    explicit bundle paths.
  {
    hibiki::pb::commands::PluginCmd cmd;
    cmd.set_action(hibiki::pb::commands::PluginCmd::ACTION_LIST);
    cmd.add_paths(root.string());
    cmd.add_paths((root / "Alpha.vst3").string());
    auto targets = hibiki::resolvePluginListTargets(cmd);
    EXPECT_EQ(targets.size(), 2u);
    EXPECT_TRUE(hasPathEnding(targets, "Alpha.vst3"));
    EXPECT_TRUE(hasPathEnding(targets, "Beta.vst3"));
  }

  // 3. Single .vst3 bundle path passes through directly.
  {
    hibiki::pb::commands::PluginCmd cmd;
    cmd.set_action(hibiki::pb::commands::PluginCmd::ACTION_LIST);
    cmd.set_path((root / "Alpha.vst3").string());
    auto targets = hibiki::resolvePluginListTargets(cmd);
    ASSERT_EQ(targets.size(), 1u);
    EXPECT_TRUE(hasPathEnding(targets, "Alpha.vst3"));
  }

  fs::remove_all(root, ec);
}

TEST_F(CommandsTest, MidiFxAddSetParamBypassRemoveAndUndoRedo) {
  hibiki::GetOrCreateTrack(state, 0);
  auto sendMidiFx = [&](const hibiki::pb::commands::MidiFxCmd& mcmd) {
    hibiki::pb::commands::Request req;
    *req.mutable_midi_fx() = mcmd;
    std::string bytes;
    ASSERT_TRUE(req.SerializeToString(&bytes));
    ASSERT_TRUE(hibiki::dispatchIpcCommand(
        reinterpret_cast<const uint8_t*>(bytes.data()), bytes.size(), state,
        history));
  };

  // 1. Add ArpGen
  {
    hibiki::pb::commands::MidiFxCmd cmd;
    cmd.set_action(hibiki::pb::commands::MidiFxCmd::ACTION_ADD);
    cmd.mutable_target()->set_track_index(0);
    cmd.set_path("midi://arp");
    sendMidiFx(cmd);
  }
  ASSERT_EQ(state.tracks[0]->midi_effects.size(), 1u);
  EXPECT_EQ(state.tracks[0]->midi_effects[0].effect->getPath(), "midi://arp");
  EXPECT_FALSE(state.tracks[0]->midi_effects[0].bypassed);

  // 2. Set param 1 (Octaves) = 0.75
  {
    hibiki::pb::commands::MidiFxCmd cmd;
    cmd.set_action(hibiki::pb::commands::MidiFxCmd::ACTION_SET_PARAM);
    cmd.mutable_target()->set_track_index(0);
    cmd.mutable_target()->set_plugin_index(0);
    cmd.set_param_id(1);
    cmd.set_param_value(0.75f);
    sendMidiFx(cmd);
  }
  EXPECT_NEAR(state.tracks[0]->midi_effects[0].effect->getParameterValue(1),
              0.75, 1e-5);

  // 3. Set bypass = true
  {
    hibiki::pb::commands::MidiFxCmd cmd;
    cmd.set_action(hibiki::pb::commands::MidiFxCmd::ACTION_SET_BYPASS);
    cmd.mutable_target()->set_track_index(0);
    cmd.mutable_target()->set_plugin_index(0);
    cmd.set_flag(true);
    sendMidiFx(cmd);
  }
  EXPECT_TRUE(state.tracks[0]->midi_effects[0].bypassed);

  // 4. Undo bypass -> false; Undo param -> 0.0; Undo add -> empty
  ASSERT_TRUE(hibiki::undoProjectTransaction(state, history));
  EXPECT_FALSE(state.tracks[0]->midi_effects[0].bypassed);
  ASSERT_TRUE(hibiki::undoProjectTransaction(state, history));
  EXPECT_NEAR(state.tracks[0]->midi_effects[0].effect->getParameterValue(1),
              0.0, 1e-5);
  ASSERT_TRUE(hibiki::undoProjectTransaction(state, history));
  EXPECT_TRUE(state.tracks[0]->midi_effects.empty());

  // 5. Redo add & param, then ACTION_REMOVE
  ASSERT_TRUE(hibiki::redoProjectTransaction(state, history));
  ASSERT_EQ(state.tracks[0]->midi_effects.size(), 1u);
  ASSERT_TRUE(hibiki::redoProjectTransaction(state, history));
  EXPECT_NEAR(state.tracks[0]->midi_effects[0].effect->getParameterValue(1),
              0.75, 1e-5);

  {
    hibiki::pb::commands::MidiFxCmd cmd;
    cmd.set_action(hibiki::pb::commands::MidiFxCmd::ACTION_REMOVE);
    cmd.mutable_target()->set_track_index(0);
    cmd.mutable_target()->set_plugin_index(0);
    sendMidiFx(cmd);
  }
  EXPECT_TRUE(state.tracks[0]->midi_effects.empty());
}

TEST_F(CommandsTest, AutoWarpClipDetectsTempoAndPopulatesMarkers) {
  state.sample_rate = 44100.0;
  state.bpm = 120.0;

  auto* track = hibiki::GetOrCreateTrack(state, 1);
  track->track_id = state.allocEntityId();
  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip_id = state.allocEntityId();
  tc->clip = std::make_unique<hibiki::Clip>();
  tc->clip->type = hibiki::Clip::Type::AUDIO;
  tc->clip->name = "Drums128.wav";
  tc->clip->num_channels = 2;
  tc->start_time_sec = 0.0;
  tc->duration_sec = 8.0;

  // Synthesize an exact 128 BPM stereo drum pattern (8 seconds).
  const size_t frames = 44100 * 8;
  tc->clip->audio_data.assign(frames * 2, 0.0f);
  const double beat_sec = 60.0 / 128.0;
  for (int b = 0;; ++b) {
    size_t start_f = static_cast<size_t>(std::round(b * beat_sec * 44100.0));
    if (start_f >= frames) break;
    size_t hit_len = static_cast<size_t>(0.08 * 44100.0);
    for (size_t s = 0; s < hit_len && start_f + s < frames; ++s) {
      double dt = static_cast<double>(s) / 44100.0;
      double env = std::exp(-dt * 40.0);
      double freq = 50.0 + 90.0 * std::exp(-dt * 45.0);
      float sig =
          static_cast<float>(0.85 * env * std::sin(6.2831853 * freq * dt));
      tc->clip->audio_data[(start_f + s) * 2] += sig;
      tc->clip->audio_data[(start_f + s) * 2 + 1] += sig;
    }
  }
  track->timeline_clips.push_back(std::move(tc));

  hibiki::pb::commands::TrackCmd cmd;
  cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_AUTO_WARP_CLIP);
  cmd.mutable_target()->set_track_index(1);
  cmd.mutable_target()->set_timeline_clip(0);
  cmd.set_warp_mode(hibiki::pb::core::WARP_MODE_BEATS_TRANSIENT);
  cmd.set_flag(true);
  cmd.set_value(4.0f);
  hibiki::handleTrackCmd(cmd, state, history);

  ASSERT_EQ(track->timeline_clips.size(), 1u);
  EXPECT_EQ(track->timeline_clips[0]->warp_mode,
            hibiki::WarpModeCode::BEATS_TRANSIENT);
  EXPECT_NEAR(track->timeline_clips[0]->original_bpm, 128.0, 1.0);
  EXPECT_GE(track->timeline_clips[0]->warp_markers.size(), 3u);

  // Undo restores unwarped state.
  ASSERT_TRUE(hibiki::undoProjectTransaction(state, history));
  EXPECT_EQ(track->timeline_clips[0]->warp_mode, hibiki::WarpModeCode::OFF);
  EXPECT_TRUE(track->timeline_clips[0]->warp_markers.empty());
}

TEST_F(CommandsTest, AudioToMidiConvertsMelodyClipToUndoableMidiTrack) {
  state.sample_rate = 44100.0;
  state.bpm = 120.0;

  auto* track = hibiki::GetOrCreateTrack(state, 1);
  track->name = "Vocal";
  track->track_id = state.allocEntityId();
  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip_id = state.allocEntityId();
  tc->clip = std::make_unique<hibiki::Clip>();
  tc->clip->type = hibiki::Clip::Type::AUDIO;
  tc->clip->name = "Lead.wav";
  tc->clip->num_channels = 2;
  tc->start_time_sec = 0.0;
  tc->duration_sec = 1.5;

  // Synthesize A4 (440 Hz -> MIDI 69) followed by E5 (659.25 Hz -> MIDI 76).
  const size_t frames = static_cast<size_t>(1.5 * 44100.0);
  tc->clip->audio_data.assign(frames * 2, 0.0f);
  auto writeTone = [&](double t0, double dur, double hz) {
    size_t st = static_cast<size_t>(t0 * 44100.0);
    size_t len = static_cast<size_t>(dur * 44100.0);
    for (size_t s = 0; s < len && st + s < frames; ++s) {
      float v = static_cast<float>(
          0.6 * std::sin(2.0 * 3.14159265358979323846 * hz * s / 44100.0));
      tc->clip->audio_data[(st + s) * 2] = v;
      tc->clip->audio_data[(st + s) * 2 + 1] = v;
    }
  };
  writeTone(0.05, 0.55, 440.0);
  writeTone(0.75, 0.55, 659.255);
  track->timeline_clips.push_back(std::move(tc));

  hibiki::pb::commands::TrackCmd cmd;
  cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_AUDIO_TO_MIDI);
  cmd.mutable_target()->set_track_index(1);
  cmd.mutable_target()->set_timeline_clip(0);
  cmd.set_flag(true);  // melody mode
  hibiki::handleTrackCmd(cmd, state, history);

  ASSERT_NE(state.tracks.find(2), state.tracks.end());
  auto* midi_trk = state.tracks[2].get();
  ASSERT_EQ(midi_trk->timeline_clips.size(), 1u);
  const auto& evs = midi_trk->timeline_clips[0]->clip->midi_events;
  std::vector<int> note_ons;
  for (const auto& e : evs) {
    if (hibiki::isNoteOn(e)) {
      note_ons.push_back(e.note);
    }
  }
  ASSERT_EQ(note_ons.size(), 2u);
  EXPECT_EQ(note_ons[0], 69);
  EXPECT_EQ(note_ons[1], 76);

  // Undo removes the newly created MIDI track cleanly.
  ASSERT_TRUE(hibiki::undoProjectTransaction(state, history));
  EXPECT_EQ(state.tracks.find(2), state.tracks.end());
}

TEST_F(CommandsTest, FreezePreFxAndBounceModesReplaceAndNormalize) {
  state.sample_rate = 44100.0;
  state.bpm = 120.0;

  auto* track = hibiki::GetOrCreateTrack(state, 1);
  track->name = "Lead";
  track->track_id = state.allocEntityId();
  // Slot 0 = generator, Slot 1 = insert FX
  track->plugins.push_back(std::make_unique<hibiki::MockPlugin>());
  track->plugin_ids.push_back(state.allocEntityId());
  track->plugins.push_back(std::make_unique<hibiki::MockPlugin>());
  track->plugin_ids.push_back(state.allocEntityId());

  const std::string cache_dir =
      (std::filesystem::temp_directory_path() / "hibiki_freeze_modes_test")
          .string();
  std::filesystem::create_directories(cache_dir);
  const std::string src_wav =
      (std::filesystem::path(cache_dir) / "quiet_tone.wav").string();
  const size_t frames = 22050;
  std::vector<float> quiet_pcm(frames * 2, 0.0f);
  for (size_t s = 0; s < frames; ++s) {
    float v = static_cast<float>(
        0.25 * std::sin(2.0 * 3.14159265 * 440.0 * s / 44100.0));
    quiet_pcm[s * 2] = v;
    quiet_pcm[s * 2 + 1] = v;
  }
  ASSERT_TRUE(hibiki::SaveWavFloat32(src_wav, quiet_pcm, 2, 44100).ok());
  auto loaded = hibiki::LoadClip(src_wav, false, 44100.0);
  ASSERT_TRUE(loaded.ok());

  auto tc = std::make_unique<hibiki::TimelineClip>();
  tc->clip_id = state.allocEntityId();
  tc->clip = std::make_unique<hibiki::Clip>(std::move(*loaded));
  tc->start_time_sec = 0.0;
  tc->duration_sec = 0.5;
  track->timeline_clips.push_back(std::move(tc));

  // 1. FREEZE_PRE_FX: slot 0 bypassed, insert slot 1 stays live!
  {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_FREEZE_TRACK);
    cmd.mutable_target()->set_track_index(1);
    cmd.set_freeze_mode(hibiki::pb::core::FREEZE_PRE_FX);
    cmd.set_cache_dir(cache_dir);
    hibiki::handleTrackCmd(cmd, state, history);
  }
  ASSERT_TRUE(track->freeze_state.is_frozen);
  EXPECT_TRUE(track->plugin_bypass[0]);
  EXPECT_FALSE(track->plugin_bypass[1]);

  // Unfreeze restores live state.
  {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(hibiki::pb::commands::TrackCmd::ACTION_UNFREEZE_TRACK);
    cmd.mutable_target()->set_track_index(1);
    hibiki::handleTrackCmd(cmd, state, history);
  }
  EXPECT_FALSE(track->freeze_state.is_frozen);
  EXPECT_FALSE(track->plugin_bypass[0]);

  // Bypass stub MockPlugins (which zero their output buffers) before testing
  // Bounce audio normalization so the quiet sine clip renders through cleanly.
  track->plugin_bypass[0] = true;
  track->plugin_bypass[1] = true;

  // 2. BOUNCE_NORMALIZE: creates track 2 normalized to ~0.944 with spectrogram
  // summary!
  {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(
        hibiki::pb::commands::TrackCmd::ACTION_BOUNCE_TRACK_IN_PLACE);
    cmd.mutable_target()->set_track_index(1);
    cmd.set_bounce_mode(hibiki::pb::core::BOUNCE_NORMALIZE);
    cmd.set_cache_dir(cache_dir);
    hibiki::handleTrackCmd(cmd, state, history);
  }
  ASSERT_NE(state.tracks.find(2), state.tracks.end());
  ASSERT_EQ(state.tracks[2]->timeline_clips.size(), 1u);
  const auto& norm_clip = *state.tracks[2]->timeline_clips[0]->clip;
  float peak = 0.0f;
  for (float s : norm_clip.audio_data) peak = std::max(peak, std::abs(s));
  EXPECT_NEAR(peak, 0.94406f, 0.02f);
  EXPECT_EQ(norm_clip.spectrogram_summary.size(), 64u * 16u);

  // Undo normalize bounce before testing REPLACE_IN_PLACE.
  ASSERT_TRUE(hibiki::undoProjectTransaction(state, history));
  EXPECT_EQ(state.tracks.find(2), state.tracks.end());

  // 3. BOUNCE_REPLACE_IN_PLACE: replaces clips on track 1 directly & bypasses
  // FX (undoable).
  track->plugin_bypass[0] = false;
  track->plugin_bypass[1] = false;
  {
    hibiki::pb::commands::TrackCmd cmd;
    cmd.set_action(
        hibiki::pb::commands::TrackCmd::ACTION_BOUNCE_TRACK_IN_PLACE);
    cmd.mutable_target()->set_track_index(1);
    cmd.set_bounce_mode(hibiki::pb::core::BOUNCE_REPLACE_IN_PLACE);
    cmd.set_cache_dir(cache_dir);
    hibiki::handleTrackCmd(cmd, state, history);
  }
  EXPECT_EQ(state.tracks.find(2), state.tracks.end());
  ASSERT_EQ(track->timeline_clips.size(), 1u);
  EXPECT_TRUE(track->plugin_bypass[0]);
  EXPECT_TRUE(track->plugin_bypass[1]);
  ASSERT_TRUE(hibiki::undoProjectTransaction(state, history));
  EXPECT_FALSE(track->plugin_bypass[0]);
}

}  // namespace hibiki
