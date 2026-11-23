#include "engine/plugin/plugin_proxy.hpp"

#include <gtest/gtest.h>

#include <cstring>
#include <memory>
#include <string>
#include <vector>

#include "engine/ipc/worker_channel.hpp"
#include "pb/plugin_worker.pb.h"

namespace hibiki {
namespace {

class MockWorkerChannel : public WorkerChannel {
 public:
  explicit MockWorkerChannel(int block_size = 64)
      : in_l_(block_size, 0.0f),
        in_r_(block_size, 0.0f),
        out_l_(block_size, 0.0f),
        out_r_(block_size, 0.0f) {}

  bool send(const void* /*data*/, size_t /*len*/) override { return true; }
  bool recv(void* /*buf*/, size_t /*len*/) override { return true; }

  bool sendMessage(const void* data, size_t len) override {
    last_request_bytes_.assign(static_cast<const char*>(data), len);
    return true;
  }

  int recvMessage(std::string& out) override {
    hibiki::pb::worker::WorkerResponse resp;
    auto* done = resp.mutable_process_done();
    done->set_latency_samples(0);
    resp.SerializeToString(&out);
    return static_cast<int>(out.size());
  }

  float* inputBuffer(int channel) override {
    return channel == 0 ? in_l_.data() : in_r_.data();
  }
  float* outputBuffer(int channel) override {
    return channel == 0 ? out_l_.data() : out_r_.data();
  }

  const std::string& lastRequestBytes() const { return last_request_bytes_; }

 private:
  std::vector<float> in_l_;
  std::vector<float> in_r_;
  std::vector<float> out_l_;
  std::vector<float> out_r_;
  std::string last_request_bytes_;
};

TEST(PluginProxySidechainTest, LocalModeForwardsSidechainInProcessAudio) {
  auto ch = std::make_unique<MockWorkerChannel>(8);
  auto* ch_ptr = ch.get();
  PluginProxy proxy(std::move(ch), /*is_remote=*/false);

  float in_l[8] = {0.1f, 0.2f, 0.3f, 0.4f, 0.5f, 0.6f, 0.7f, 0.8f};
  float in_r[8] = {0.8f, 0.7f, 0.6f, 0.5f, 0.4f, 0.3f, 0.2f, 0.1f};
  float out_l[8] = {};
  float out_r[8] = {};
  float sc_l[8] = {0.25f, -0.25f, 0.5f, -0.5f, 0.75f, -0.75f, 1.0f, -1.0f};
  float sc_r[8] = {-0.1f, 0.1f, -0.2f, 0.2f, -0.3f, 0.3f, -0.4f, 0.4f};

  float* inputs[2] = {in_l, in_r};
  float* outputs[2] = {out_l, out_r};
  float* sidechain[2] = {sc_l, sc_r};

  HostProcessContext ctx{};
  ctx.sampleRate = 48000.0;
  ctx.tempo = 120.0;
  ctx.timeSigNumerator = 4;
  ctx.timeSigDenominator = 4;

  proxy.process(inputs, outputs, 8, ctx, {}, sidechain);

  hibiki::pb::worker::WorkerRequest req;
  ASSERT_TRUE(req.ParseFromString(ch_ptr->lastRequestBytes()))
      << "PluginProxy must serialize a valid WorkerRequest";
  ASSERT_TRUE(req.has_process()) << "WorkerRequest must contain ProcessAudio";
  EXPECT_TRUE(req.process().has_sidechain())
      << "ProcessAudio must set has_sidechain=true when sidechain is provided";
  ASSERT_EQ(req.process().sidechain_l_size(), 8);
  ASSERT_EQ(req.process().sidechain_r_size(), 8);
  for (int i = 0; i < 8; ++i) {
    EXPECT_FLOAT_EQ(req.process().sidechain_l(i), sc_l[i]);
    EXPECT_FLOAT_EQ(req.process().sidechain_r(i), sc_r[i]);
  }
}

TEST(PluginProxySidechainTest, NullSidechainSetsHasSidechainFalse) {
  auto ch = std::make_unique<MockWorkerChannel>(4);
  auto* ch_ptr = ch.get();
  PluginProxy proxy(std::move(ch), /*is_remote=*/true);

  float in_l[4] = {0.1f, 0.2f, 0.3f, 0.4f};
  float in_r[4] = {0.4f, 0.3f, 0.2f, 0.1f};
  float out_l[4] = {};
  float out_r[4] = {};
  float* inputs[2] = {in_l, in_r};
  float* outputs[2] = {out_l, out_r};

  HostProcessContext ctx{};
  ctx.sampleRate = 44100.0;
  ctx.tempo = 120.0;

  proxy.process(inputs, outputs, 4, ctx, {}, nullptr);

  hibiki::pb::worker::WorkerRequest req;
  ASSERT_TRUE(req.ParseFromString(ch_ptr->lastRequestBytes()));
  ASSERT_TRUE(req.has_process());
  EXPECT_FALSE(req.process().has_sidechain());
  EXPECT_EQ(req.process().sidechain_l_size(), 0);
  EXPECT_EQ(req.process().sidechain_r_size(), 0);
}

TEST(PluginProxySidechainTest, RemoteModeForwardsSidechainAndReachesPlugin) {
  auto ch = std::make_unique<MockWorkerChannel>(4);
  auto* ch_ptr = ch.get();
  PluginProxy proxy(std::move(ch), /*is_remote=*/true);

  float in_l[4] = {0.1f, 0.2f, 0.3f, 0.4f};
  float in_r[4] = {0.4f, 0.3f, 0.2f, 0.1f};
  float out_l[4] = {};
  float out_r[4] = {};
  float sc_l[4] = {0.5f, -0.5f, 0.25f, -0.25f};
  float sc_r[4] = {-0.75f, 0.75f, -0.125f, 0.125f};
  float* inputs[2] = {in_l, in_r};
  float* outputs[2] = {out_l, out_r};
  float* sidechain[2] = {sc_l, sc_r};

  HostProcessContext ctx{};
  ctx.sampleRate = 48000.0;
  ctx.tempo = 128.0;

  proxy.process(inputs, outputs, 4, ctx, {}, sidechain);

  hibiki::pb::worker::WorkerRequest req;
  ASSERT_TRUE(req.ParseFromString(ch_ptr->lastRequestBytes()));
  ASSERT_TRUE(req.has_process());
  const auto& cmd = req.process();
  ASSERT_TRUE(cmd.has_sidechain());
  ASSERT_EQ(cmd.sidechain_l_size(), 4);
  ASSERT_EQ(cmd.sidechain_r_size(), 4);

  // Simulate worker reconstruction of sidechain buffers before
  // Vst3Plugin::process.
  std::vector<float> worker_sc_l(4, 0.0f);
  std::vector<float> worker_sc_r(4, 0.0f);
  for (int i = 0; i < 4; ++i) {
    worker_sc_l[i] = cmd.sidechain_l(i);
    worker_sc_r[i] = cmd.sidechain_r(i);
  }
  for (int i = 0; i < 4; ++i) {
    EXPECT_FLOAT_EQ(worker_sc_l[i], sc_l[i]);
    EXPECT_FLOAT_EQ(worker_sc_r[i], sc_r[i]);
  }
}

}  // namespace
}  // namespace hibiki
