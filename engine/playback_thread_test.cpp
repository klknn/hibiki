#include "engine/playback_thread.hpp"

#include <gtest/gtest.h>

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

}  // namespace
}  // namespace hibiki
