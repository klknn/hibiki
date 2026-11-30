#include "engine/playback_thread.hpp"

#include <gtest/gtest.h>

#include <cmath>
#include <vector>

#include "engine/ipc/ipc.hpp"
#include "pb/commands.pb.h"
#include "pb/notifications.pb.h"

namespace hibiki {
namespace {

TEST(PlaybackThreadTest, SendInitialConfigIncludesUseDoublePrecision) {
  ProjectState state;
  state.plugin_host_mode = PluginHostMode::LOCAL_SANDBOX;
  state.remote_hosts = {"127.0.0.1:9100"};
  state.buffer_latency_ms = 64;
  state.use_double_precision = true;

  std::vector<pb::notifications::Notification> captured;
  g_ipc_enabled = true;
  setNotificationHandler([&](const uint8_t* buf, size_t size) {
    pb::notifications::Notification n;
    if (n.ParseFromArray(buf, static_cast<int>(size))) {
      captured.push_back(std::move(n));
    }
  });

  sendInitialConfig(state);

  setNotificationHandler(nullptr);
  g_ipc_enabled = false;

  ASSERT_EQ(captured.size(), 1u);
  ASSERT_TRUE(captured[0].has_config());
  const auto& cfg = captured[0].config();
  EXPECT_EQ(cfg.plugin_host_mode(), pb::commands::PLUGIN_HOST_LOCAL_SANDBOX);
  ASSERT_EQ(cfg.remote_hosts_size(), 1);
  EXPECT_EQ(cfg.remote_hosts(0), "127.0.0.1:9100");
  EXPECT_EQ(cfg.buffer_latency_ms(), 64);
  EXPECT_TRUE(cfg.use_double_precision());
}

TEST(PlaybackThreadTest, RtControlQueueAppliesParamsTransportAndLiveMidi) {
  ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;
  auto* t0 = GetOrCreateTrack(state, 0);
  ASSERT_GE(t0->LoadPlugin("builtin://3xosc", 0, 44100.0).index, 0);

  // Push parameter update, transport BPM change, and live MIDI note over SPSC
  // wait-free control queue without acquiring tracks_mutex.
  EXPECT_TRUE(state.rt_control_queue.pushParamUpdate(0, 0, 0, 0.25));
  EXPECT_TRUE(state.rt_control_queue.pushTransportCmd(
      RtTransportAction::SET_BPM, 150.0));
  EXPECT_TRUE(state.rt_control_queue.pushTransportCmd(RtTransportAction::PLAY));
  EXPECT_TRUE(state.rt_control_queue.pushLiveMidiNote(0, 0, 60, 0.9f, true));
  EXPECT_EQ(state.rt_control_queue.availableRead(), 4u);

  RenderProjectWorkspace ws;
  ws.reserve(128);
  HostProcessContext ctx{44100.0, 120.0, 4, 4, 0, 0.0};
  RenderBlockOptions opts;
  opts.capture_live_inputs = true;
  opts.cur_bpm = 150.0;
  opts.sample_rate = 44100.0f;
  opts.cur_playing = true;

  RenderProjectAudioBlock(state, ctx, ws, 128, opts);

  EXPECT_EQ(state.rt_control_queue.availableRead(), 0u);
  EXPECT_DOUBLE_EQ(state.bpm.load(), 150.0);
  EXPECT_TRUE(state.is_timeline_playing.load());
  EXPECT_NEAR(t0->plugins[0]->getParameterValue(0), 0.25, 1e-5);

  float peak = 0.0f;
  for (int i = 0; i < 128; ++i) {
    peak = std::max(peak, static_cast<float>(std::abs(ws.mixBufferL[i])));
  }
  EXPECT_GT(peak, 0.001f)
      << "Live MIDI note pushed via SPSC RtControlQueue must trigger synth";
}

TEST(PlaybackThreadTest, EmitDeviceTelemetryForProjectCoversMixingAndMetering) {
  ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 44100.0;
  auto* t0 = GetOrCreateTrack(state, 0);
  ASSERT_GE(t0->LoadPlugin("builtin://spectra", 0, 44100.0).index, 0);
  ASSERT_GE(t0->LoadPlugin("builtin://chroma", 1, 44100.0).index, 0);
  ASSERT_GE(t0->LoadPlugin("builtin://gator", 2, 44100.0).index, 0);
  ASSERT_GE(t0->LoadPlugin("builtin://velofilter", 3, 44100.0).index, 0);

  // Feed 4096 samples of 440 Hz sine through each plugin so Spectra, Chroma,
  // Gator, and VeloFilter populate live telemetry state.
  constexpr int kBlock = 512;
  constexpr int kBlocks = 10;
  std::vector<float> inL(kBlock), inR(kBlock), outL(kBlock), outR(kBlock);
  float* ins[2] = {inL.data(), inR.data()};
  float* outs[2] = {outL.data(), outR.data()};
  HostProcessContext ctx{44100.0, 120.0, 4, 4, 0, 0.0};
  std::vector<MidiNoteEvent> noMidi;
  for (int b = 0; b < kBlocks; ++b) {
    for (int i = 0; i < kBlock; ++i) {
      float s = 0.5f * std::sin(2.0f * 3.14159265f * 440.0f *
                                static_cast<float>(b * kBlock + i) / 44100.0f);
      inL[i] = s;
      inR[i] = s;
    }
    for (auto& plug : t0->plugins) {
      plug->process(ins, outs, kBlock, ctx, noMidi);
    }
  }

  std::vector<pb::notifications::DeviceTelemetry> captured;
  g_ipc_enabled = true;
  setNotificationHandler([&](const uint8_t* buf, size_t size) {
    pb::notifications::Notification n;
    if (n.ParseFromArray(buf, static_cast<int>(size)) &&
        n.has_device_telemetry()) {
      captured.push_back(n.device_telemetry());
    }
  });

  emitDeviceTelemetryForProject(state);

  setNotificationHandler(nullptr);
  g_ipc_enabled = false;

  ASSERT_EQ(captured.size(), 4u);

  // Spectra (slot 0)
  EXPECT_EQ(captured[0].track_index(), 0u);
  EXPECT_EQ(captured[0].plugin_index(), 0u);
  EXPECT_EQ(captured[0].plugin_uri(), "builtin://spectra");
  EXPECT_EQ(captured[0].spectrum_bins_size(), 64);
  EXPECT_GT(captured[0].true_peak_db(), -20.0f);
  EXPECT_GT(captured[0].lufs_momentary(), -60.0f);

  // Chroma (slot 1)
  EXPECT_EQ(captured[1].track_index(), 0u);
  EXPECT_EQ(captured[1].plugin_index(), 1u);
  EXPECT_EQ(captured[1].plugin_uri(), "builtin://chroma");
  EXPECT_TRUE(captured[1].pitch_valid());
  EXPECT_EQ(captured[1].pitch_midi_note(), 69);
  EXPECT_NEAR(captured[1].pitch_hz(), 440.0f, 5.0f);

  // Gator (slot 2)
  EXPECT_EQ(captured[2].track_index(), 0u);
  EXPECT_EQ(captured[2].plugin_index(), 2u);
  EXPECT_EQ(captured[2].plugin_uri(), "builtin://gator");
  EXPECT_TRUE(captured[2].gate_open());

  // VeloFilter (slot 3)
  EXPECT_EQ(captured[3].track_index(), 0u);
  EXPECT_EQ(captured[3].plugin_index(), 3u);
  EXPECT_EQ(captured[3].plugin_uri(), "builtin://velofilter");
  EXPECT_GT(captured[3].env_level(), 0.05f);
}

}  // namespace
}  // namespace hibiki
