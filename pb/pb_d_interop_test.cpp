#include <gtest/gtest.h>

#include <cstdint>
#include <cstring>
#include <string>
#include <vector>

#include "pb/commands.pb.h"
#include "pb/core.pb.h"
#include "pb/history.pb.h"
#include "pb/notifications.pb.h"
#include "pb/plugin_worker.pb.h"

extern int hibiki_d_rt_init();
extern int hibiki_d_rt_term();
extern int d_roundtrip_project(const uint8_t* inData, int inLen,
                               uint8_t* outBuf, int outCapacity);
extern int d_roundtrip_request(const uint8_t* inData, int inLen,
                               uint8_t* outBuf, int outCapacity);
extern int d_roundtrip_notification(const uint8_t* inData, int inLen,
                                    uint8_t* outBuf, int outCapacity);
extern int d_roundtrip_undo_transaction(const uint8_t* inData, int inLen,
                                        uint8_t* outBuf, int outCapacity);
extern int d_encode_realtime_process_audio(int numSamples, double sampleRate,
                                           double tempo, const float* samples,
                                           int sampleCount, uint8_t* outBuf,
                                           int outCapacity);

class PbDInteropTest : public ::testing::Test {
 protected:
  static void SetUpTestSuite() { ASSERT_NE(hibiki_d_rt_init(), 0); }
  static void TearDownTestSuite() { hibiki_d_rt_term(); }
};

TEST_F(PbDInteropTest, ProjectWireCompatibilityBetweenCppAndD) {
  hibiki::pb::core::Project orig;
  orig.set_bpm(128.0f);
  orig.set_playhead_sec(16.5f);
  orig.set_transport_state(hibiki::pb::core::TRANSPORT_STATE_PLAYING);

  auto* trk = orig.add_tracks();
  trk->set_track_index(0);
  trk->set_name("Synth Bass");
  trk->set_output_track_index(-1);
  trk->set_group_parent_index(-1);

  auto* plug = trk->add_plugins();
  plug->set_plugin_index(0);
  plug->set_path("builtin://acid_bass");
  plug->set_name("Acid Bass");
  plug->set_is_instrument(true);
  plug->set_sidechain_track_index(0);  // explicit 0 optional presence
  plug->set_state("\x01\x02\x03\x04", 4);

  auto* tclip = trk->add_timeline_clips();
  tclip->set_clip_index(0);
  tclip->set_start_time_sec(4.0f);
  tclip->set_alias_source(-1);
  auto* clip = tclip->mutable_clip();
  clip->set_type(hibiki::pb::core::CLIP_TYPE_MIDI);
  clip->set_name("Bassline");
  clip->set_resolution(480);
  clip->add_waveform_summary(-0.75f);
  clip->add_waveform_summary(0.25f);
  clip->add_waveform_summary(0.95f);

  auto* ev = clip->add_midi_events();
  ev->set_tick(960);
  ev->set_pitch(48);
  ev->set_duration_ticks(240);
  ev->set_velocity(110);
  ev->set_cc_number(128);
  ev->set_cc_value(-8192);  // negative int32 10-byte varint test

  std::string cppBytes;
  ASSERT_TRUE(orig.SerializeToString(&cppBytes));

  std::vector<uint8_t> outBuf(4096, 0);
  int dLen =
      d_roundtrip_project(reinterpret_cast<const uint8_t*>(cppBytes.data()),
                          static_cast<int>(cppBytes.size()), outBuf.data(),
                          static_cast<int>(outBuf.size()));
  ASSERT_GT(dLen, 0);

  hibiki::pb::core::Project restored;
  ASSERT_TRUE(restored.ParseFromArray(outBuf.data(), dLen));
  EXPECT_FLOAT_EQ(restored.bpm(), 128.0f);
  EXPECT_FLOAT_EQ(restored.playhead_sec(), 16.5f);
  EXPECT_EQ(restored.transport_state(),
            hibiki::pb::core::TRANSPORT_STATE_PLAYING);
  ASSERT_EQ(restored.tracks_size(), 1);
  EXPECT_EQ(restored.tracks(0).name(), "Synth Bass");
  EXPECT_EQ(restored.tracks(0).output_track_index(), -1);
  ASSERT_EQ(restored.tracks(0).plugins_size(), 1);
  EXPECT_TRUE(restored.tracks(0).plugins(0).has_sidechain_track_index());
  EXPECT_EQ(restored.tracks(0).plugins(0).sidechain_track_index(), 0);
  EXPECT_EQ(restored.tracks(0).plugins(0).state(),
            std::string("\x01\x02\x03\x04", 4));
  ASSERT_EQ(restored.tracks(0).timeline_clips_size(), 1);
  const auto& rclip = restored.tracks(0).timeline_clips(0).clip();
  ASSERT_EQ(rclip.waveform_summary_size(), 3);
  EXPECT_FLOAT_EQ(rclip.waveform_summary(0), -0.75f);
  EXPECT_FLOAT_EQ(rclip.waveform_summary(1), 0.25f);
  EXPECT_FLOAT_EQ(rclip.waveform_summary(2), 0.95f);
  ASSERT_EQ(rclip.midi_events_size(), 1);
  EXPECT_EQ(rclip.midi_events(0).cc_value(), -8192);
}

TEST_F(PbDInteropTest, RequestAndNotificationOneofRoundtrip) {
  hibiki::pb::commands::Request req;
  auto* trkCmd = req.mutable_track();
  trkCmd->set_action(hibiki::pb::commands::TrackCmd::ACTION_PLAY_SLOT);
  trkCmd->mutable_target()->set_track_index(3);
  trkCmd->mutable_target()->set_session_slot(0);  // 0-valued oneof variant
  trkCmd->set_target_track_index(-1);

  std::string reqBytes;
  ASSERT_TRUE(req.SerializeToString(&reqBytes));

  std::vector<uint8_t> outBuf(4096, 0);
  int dLen =
      d_roundtrip_request(reinterpret_cast<const uint8_t*>(reqBytes.data()),
                          static_cast<int>(reqBytes.size()), outBuf.data(),
                          static_cast<int>(outBuf.size()));
  ASSERT_GT(dLen, 0);

  hibiki::pb::commands::Request restoredReq;
  ASSERT_TRUE(restoredReq.ParseFromArray(outBuf.data(), dLen));
  ASSERT_TRUE(restoredReq.has_track());
  EXPECT_EQ(restoredReq.track().action(),
            hibiki::pb::commands::TrackCmd::ACTION_PLAY_SLOT);
  EXPECT_EQ(restoredReq.track().target().track_index(), 3u);
  EXPECT_TRUE(restoredReq.track().target().has_session_slot());
  EXPECT_EQ(restoredReq.track().target().session_slot(), 0u);
  EXPECT_EQ(restoredReq.track().target_track_index(), -1);

  // Notification with empty ClearProject message inside oneof
  hibiki::pb::notifications::Notification notif;
  notif.mutable_clear_project();
  std::string notifBytes;
  ASSERT_TRUE(notif.SerializeToString(&notifBytes));

  int nLen = d_roundtrip_notification(
      reinterpret_cast<const uint8_t*>(notifBytes.data()),
      static_cast<int>(notifBytes.size()), outBuf.data(),
      static_cast<int>(outBuf.size()));
  ASSERT_GT(nLen, 0);

  hibiki::pb::notifications::Notification restoredNotif;
  ASSERT_TRUE(restoredNotif.ParseFromArray(outBuf.data(), nLen));
  EXPECT_TRUE(restoredNotif.has_clear_project());
}

TEST_F(PbDInteropTest, RealtimeNogcProcessAudioDecodedByCppProtobuf) {
  const float samples[4] = {0.125f, -0.25f, 0.5f, -0.875f};
  std::vector<uint8_t> outBuf(512, 0);

  int written = d_encode_realtime_process_audio(
      2, 48000.0, 125.0, samples, 4, outBuf.data(),
      static_cast<int>(outBuf.size()));
  ASSERT_GT(written, 0);

  hibiki::pb::worker::ProcessAudio msg;
  ASSERT_TRUE(msg.ParseFromArray(outBuf.data(), written));
  EXPECT_EQ(msg.num_samples(), 2);
  EXPECT_DOUBLE_EQ(msg.sample_rate(), 48000.0);
  EXPECT_DOUBLE_EQ(msg.tempo(), 125.0);
  EXPECT_EQ(msg.time_sig_numerator(), 4);
  EXPECT_EQ(msg.time_sig_denominator(), 4);
  EXPECT_EQ(msg.continuous_time_samples(), 2048);
  EXPECT_DOUBLE_EQ(msg.project_time_music(), 4.0);
  EXPECT_TRUE(msg.has_inputs());
  ASSERT_EQ(msg.input_audio().size(), sizeof(samples));
  float decodedSamples[4] = {};
  std::memcpy(decodedSamples, msg.input_audio().data(), sizeof(samples));
  for (int i = 0; i < 4; ++i) {
    EXPECT_FLOAT_EQ(decodedSamples[i], samples[i]);
  }
}

TEST_F(PbDInteropTest, StateSyncDiffAndStableIdsWireCompatibility) {
  hibiki::pb::notifications::Notification notif;
  auto* ss = notif.mutable_state_sync();
  ss->set_revision(42);
  ss->set_is_full_snapshot(false);

  auto* diff = ss->mutable_diff();
  auto* meta = diff->mutable_project_meta();
  meta->set_bpm(138.0f);
  meta->set_playback_mode(hibiki::pb::core::PLAYBACK_MODE_SONG);
  meta->set_swing_amount(0.25f);
  meta->set_selected_pattern_index(2);
  meta->set_selected_pattern_id(9002);
  meta->set_metronome_enabled(true);
  meta->set_master_volume(0.85f);
  meta->set_loop_enabled(true);
  meta->set_loop_start_sec(1.5);
  meta->set_loop_end_sec(9.5);

  auto* tdiff = diff->add_track_diffs();
  tdiff->set_track_id(1001);
  tdiff->set_track_index(1);
  tdiff->set_removed(false);
  auto* trk = tdiff->mutable_track();
  trk->set_track_id(1001);
  trk->set_track_index(1);
  trk->set_name("Lead Bus");
  auto* plug = trk->add_plugins();
  plug->set_plugin_id(2001);
  plug->set_plugin_index(0);
  plug->set_name("Sylph");

  auto* cdiff = diff->add_channel_diffs();
  cdiff->set_channel_id(3001);
  cdiff->set_channel_index(0);
  auto* ch = cdiff->mutable_channel();
  ch->set_channel_id(3001);
  ch->set_channel_index(0);
  ch->set_name("Kick");
  ch->set_mixer_insert(1);

  auto* pdiff = diff->add_pattern_diffs();
  pdiff->set_pattern_id(4001);
  pdiff->set_pattern_index(0);
  auto* pat = pdiff->mutable_pattern();
  pat->set_pattern_id(4001);
  pat->set_pattern_index(0);
  pat->set_name("Intro");
  pat->set_length_steps(32);
  auto* cpd = pat->add_channels();
  cpd->set_channel_index(0);
  cpd->set_channel_id(3001);
  cpd->add_steps(true);

  auto* cldiff = diff->add_clip_diffs();
  cldiff->set_track_id(1001);
  cldiff->set_track_index(1);
  cldiff->set_clip_id(5001);
  cldiff->set_clip_index(0);
  auto* tc = cldiff->mutable_clip();
  tc->set_clip_id(5001);
  tc->set_clip_index(0);
  tc->set_pattern_index(0);
  tc->set_pattern_id(4001);
  tc->set_start_time_sec(2.0f);

  auto* ppdiff = diff->add_plugin_param_diffs();
  ppdiff->set_track_id(1001);
  ppdiff->set_track_index(1);
  ppdiff->set_plugin_id(2001);
  ppdiff->set_plugin_index(0);
  ppdiff->set_param_id(9);
  ppdiff->set_value(0.73f);

  std::string notifBytes;
  ASSERT_TRUE(notif.SerializeToString(&notifBytes));

  std::vector<uint8_t> outBuf(8192, 0);
  int nLen = d_roundtrip_notification(
      reinterpret_cast<const uint8_t*>(notifBytes.data()),
      static_cast<int>(notifBytes.size()), outBuf.data(),
      static_cast<int>(outBuf.size()));
  ASSERT_GT(nLen, 0);

  hibiki::pb::notifications::Notification restored;
  ASSERT_TRUE(restored.ParseFromArray(outBuf.data(), nLen));
  ASSERT_TRUE(restored.has_state_sync());
  const auto& rss = restored.state_sync();
  EXPECT_EQ(rss.revision(), 42u);
  EXPECT_FALSE(rss.is_full_snapshot());
  ASSERT_TRUE(rss.has_diff());

  const auto& rmeta = rss.diff().project_meta();
  EXPECT_TRUE(rmeta.has_bpm());
  EXPECT_FLOAT_EQ(rmeta.bpm(), 138.0f);
  EXPECT_EQ(rmeta.playback_mode(), hibiki::pb::core::PLAYBACK_MODE_SONG);
  EXPECT_EQ(rmeta.selected_pattern_id(), 9002u);
  EXPECT_DOUBLE_EQ(rmeta.loop_end_sec(), 9.5);

  ASSERT_EQ(rss.diff().track_diffs_size(), 1);
  EXPECT_EQ(rss.diff().track_diffs(0).track_id(), 1001u);
  EXPECT_EQ(rss.diff().track_diffs(0).track().plugins(0).plugin_id(), 2001u);

  ASSERT_EQ(rss.diff().channel_diffs_size(), 1);
  EXPECT_EQ(rss.diff().channel_diffs(0).channel_id(), 3001u);
  EXPECT_EQ(rss.diff().channel_diffs(0).channel().channel_id(), 3001u);

  ASSERT_EQ(rss.diff().pattern_diffs_size(), 1);
  EXPECT_EQ(rss.diff().pattern_diffs(0).pattern().pattern_id(), 4001u);
  EXPECT_EQ(rss.diff().pattern_diffs(0).pattern().channels(0).channel_id(),
            3001u);

  ASSERT_EQ(rss.diff().clip_diffs_size(), 1);
  EXPECT_EQ(rss.diff().clip_diffs(0).clip_id(), 5001u);
  EXPECT_EQ(rss.diff().clip_diffs(0).clip().pattern_id(), 4001u);

  ASSERT_EQ(rss.diff().plugin_param_diffs_size(), 1);
  EXPECT_EQ(rss.diff().plugin_param_diffs(0).plugin_id(), 2001u);
  EXPECT_EQ(rss.diff().plugin_param_diffs(0).param_id(), 9u);
  EXPECT_FLOAT_EQ(rss.diff().plugin_param_diffs(0).value(), 0.73f);
}

TEST_F(PbDInteropTest, StateSyncFullSnapshotAndRequestFullSyncRoundtrip) {
  hibiki::pb::commands::Request req;
  req.mutable_request_full_sync()->set_last_applied_revision(17);

  std::string reqBytes;
  ASSERT_TRUE(req.SerializeToString(&reqBytes));
  std::vector<uint8_t> outBuf(4096, 0);
  int rLen =
      d_roundtrip_request(reinterpret_cast<const uint8_t*>(reqBytes.data()),
                          static_cast<int>(reqBytes.size()), outBuf.data(),
                          static_cast<int>(outBuf.size()));
  ASSERT_GT(rLen, 0);

  hibiki::pb::commands::Request restoredReq;
  ASSERT_TRUE(restoredReq.ParseFromArray(outBuf.data(), rLen));
  ASSERT_TRUE(restoredReq.has_request_full_sync());
  EXPECT_EQ(restoredReq.request_full_sync().last_applied_revision(), 17u);

  hibiki::pb::notifications::Notification notif;
  auto* ss = notif.mutable_state_sync();
  ss->set_revision(25);
  ss->set_is_full_snapshot(true);
  auto* snap = ss->mutable_full_snapshot();
  snap->set_bpm(140.0f);
  snap->set_state_revision(25);
  snap->set_next_entity_id(100);

  std::string notifBytes;
  ASSERT_TRUE(notif.SerializeToString(&notifBytes));
  int nLen = d_roundtrip_notification(
      reinterpret_cast<const uint8_t*>(notifBytes.data()),
      static_cast<int>(notifBytes.size()), outBuf.data(),
      static_cast<int>(outBuf.size()));
  ASSERT_GT(nLen, 0);

  hibiki::pb::notifications::Notification restoredNotif;
  ASSERT_TRUE(restoredNotif.ParseFromArray(outBuf.data(), nLen));
  ASSERT_TRUE(restoredNotif.has_state_sync());
  EXPECT_EQ(restoredNotif.state_sync().revision(), 25u);
  EXPECT_TRUE(restoredNotif.state_sync().is_full_snapshot());
  ASSERT_TRUE(restoredNotif.state_sync().has_full_snapshot());
  EXPECT_EQ(restoredNotif.state_sync().full_snapshot().state_revision(), 25u);
  EXPECT_EQ(restoredNotif.state_sync().full_snapshot().next_entity_id(), 100u);
}

TEST_F(PbDInteropTest, UndoTransactionAndDeltaOpRoundtrip) {
  hibiki::pb::history::UndoTransaction tx;
  tx.set_node_id(7);
  tx.set_parent_id(3);
  tx.set_label("Sylph Cutoff");
  tx.set_timestamp_ms(1700000123456LL);
  tx.set_coalesce_key("param:100:0:9");
  tx.add_children_ids(8);
  tx.add_children_ids(9);

  auto* op1 = tx.add_ops();
  auto* spp = op1->mutable_set_plugin_param();
  spp->set_track_index(100);
  spp->set_track_id(1001);
  spp->set_plugin_index(0);
  spp->set_plugin_id(2001);
  spp->set_param_id(9);
  spp->set_old_value(0.25f);
  spp->set_new_value(0.75f);

  auto* op2 = tx.add_ops();
  auto* stp = op2->mutable_set_track_prop();
  stp->set_track_index(1);
  stp->set_track_id(1002);
  stp->set_track_existed_before(true);
  stp->mutable_old_state()->set_volume(0.5f);
  stp->mutable_new_state()->set_volume(0.8f);
  stp->set_old_value(0.5f);
  stp->set_new_value(0.8f);

  std::string txBytes;
  ASSERT_TRUE(tx.SerializeToString(&txBytes));
  std::vector<uint8_t> outBuf(4096, 0);
  int dLen = d_roundtrip_undo_transaction(
      reinterpret_cast<const uint8_t*>(txBytes.data()),
      static_cast<int>(txBytes.size()), outBuf.data(),
      static_cast<int>(outBuf.size()));
  ASSERT_GT(dLen, 0);

  hibiki::pb::history::UndoTransaction restored;
  ASSERT_TRUE(restored.ParseFromArray(outBuf.data(), dLen));
  EXPECT_EQ(restored.node_id(), 7u);
  EXPECT_EQ(restored.parent_id(), 3u);
  EXPECT_EQ(restored.label(), "Sylph Cutoff");
  EXPECT_EQ(restored.timestamp_ms(), 1700000123456LL);
  EXPECT_EQ(restored.coalesce_key(), "param:100:0:9");
  ASSERT_EQ(restored.children_ids_size(), 2);
  EXPECT_EQ(restored.children_ids(0), 8u);
  EXPECT_EQ(restored.children_ids(1), 9u);
  ASSERT_EQ(restored.ops_size(), 2);
  ASSERT_TRUE(restored.ops(0).has_set_plugin_param());
  EXPECT_FLOAT_EQ(restored.ops(0).set_plugin_param().old_value(), 0.25f);
  EXPECT_FLOAT_EQ(restored.ops(0).set_plugin_param().new_value(), 0.75f);
  ASSERT_TRUE(restored.ops(1).has_set_track_prop());
  EXPECT_FLOAT_EQ(restored.ops(1).set_track_prop().old_state().volume(), 0.5f);
  EXPECT_FLOAT_EQ(restored.ops(1).set_track_prop().new_state().volume(), 0.8f);
}

TEST_F(PbDInteropTest, DeviceTelemetryWireCompatibilityBetweenCppAndD) {
  hibiki::pb::notifications::Notification orig;
  auto* dt = orig.mutable_device_telemetry();
  dt->set_track_index(2);
  dt->set_plugin_index(1);
  dt->set_plugin_uri("builtin://spectra");
  dt->add_spectrum_bins(-48.5f);
  dt->add_spectrum_bins(-12.25f);
  dt->add_spectrum_bins(-3.0f);
  dt->set_lufs_momentary(-14.2f);
  dt->set_lufs_short_term(-15.1f);
  dt->set_lufs_integrated(-16.0f);
  dt->set_true_peak_db(-1.25f);
  dt->set_pitch_hz(440.5f);
  dt->set_pitch_midi_note(69);
  dt->set_pitch_cents(1.96f);
  dt->set_pitch_valid(true);
  dt->set_gain_reduction_db(-9.5f);
  dt->set_gate_open(true);
  dt->set_env_level(0.42f);

  std::string bytes;
  ASSERT_TRUE(orig.SerializeToString(&bytes));

  std::vector<uint8_t> outBuf(4096, 0);
  int dLen =
      d_roundtrip_notification(reinterpret_cast<const uint8_t*>(bytes.data()),
                               static_cast<int>(bytes.size()), outBuf.data(),
                               static_cast<int>(outBuf.size()));
  ASSERT_GT(dLen, 0);

  hibiki::pb::notifications::Notification restored;
  ASSERT_TRUE(restored.ParseFromArray(outBuf.data(), dLen));
  ASSERT_TRUE(restored.has_device_telemetry());
  const auto& rdt = restored.device_telemetry();
  EXPECT_EQ(rdt.track_index(), 2u);
  EXPECT_EQ(rdt.plugin_index(), 1u);
  EXPECT_EQ(rdt.plugin_uri(), "builtin://spectra");
  ASSERT_EQ(rdt.spectrum_bins_size(), 3);
  EXPECT_FLOAT_EQ(rdt.spectrum_bins(0), -48.5f);
  EXPECT_FLOAT_EQ(rdt.spectrum_bins(1), -12.25f);
  EXPECT_FLOAT_EQ(rdt.spectrum_bins(2), -3.0f);
  EXPECT_FLOAT_EQ(rdt.lufs_momentary(), -14.2f);
  EXPECT_FLOAT_EQ(rdt.lufs_short_term(), -15.1f);
  EXPECT_FLOAT_EQ(rdt.lufs_integrated(), -16.0f);
  EXPECT_FLOAT_EQ(rdt.true_peak_db(), -1.25f);
  EXPECT_FLOAT_EQ(rdt.pitch_hz(), 440.5f);
  EXPECT_EQ(rdt.pitch_midi_note(), 69);
  EXPECT_FLOAT_EQ(rdt.pitch_cents(), 1.96f);
  EXPECT_TRUE(rdt.pitch_valid());
  EXPECT_FLOAT_EQ(rdt.gain_reduction_db(), -9.5f);
  EXPECT_TRUE(rdt.gate_open());
  EXPECT_FLOAT_EQ(rdt.env_level(), 0.42f);
}
