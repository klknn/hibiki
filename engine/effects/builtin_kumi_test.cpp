#include "engine/effects/builtin_kumi.hpp"

#include <gtest/gtest.h>

#include <cmath>
#include <cstring>
#include <memory>
#include <vector>

namespace hibiki {
namespace {

constexpr double kSampleRate = 48000.0;
constexpr double kPi = 3.14159265358979323846;

HostProcessContext makeContext(int64_t time_samples = 0) {
  HostProcessContext ctx{};
  ctx.sampleRate = kSampleRate;
  ctx.tempo = 120.0;
  ctx.timeSigNumerator = 4;
  ctx.timeSigDenominator = 4;
  ctx.continuousTimeSamples = time_samples;
  ctx.projectTimeMusic = static_cast<double>(time_samples) / kSampleRate * 2.0;
  return ctx;
}

/// Mock plugin that introduces an exact N-sample delay (reported via
/// getLatencySamples()) and optional polarity inversion + gain.
class MockLatencyInvertPlugin : public IPlugin {
 public:
  MockLatencyInvertPlugin(int latency_samples, float gain = 1.0f)
      : latency_(latency_samples),
        gain_(gain),
        buf_l_(static_cast<size_t>(latency_samples + 1), 0.0f),
        buf_r_(static_cast<size_t>(latency_samples + 1), 0.0f) {}

  bool load(const std::string&, int = 0, double = 44100.0) override {
    std::fill(buf_l_.begin(), buf_l_.end(), 0.0f);
    std::fill(buf_r_.begin(), buf_r_.end(), 0.0f);
    pos_ = 0;
    return true;
  }
  void showEditor() override {}
  void stopEditor() override {}
  void process(float** inputs, float** outputs, int num_samples,
               const HostProcessContext&, const std::vector<MidiNoteEvent>&,
               float** = nullptr) override {
    const size_t n = buf_l_.size();
    for (int i = 0; i < num_samples; ++i) {
      float in_l = inputs[0][i];
      float in_r = inputs[1][i];
      if (latency_ == 0) {
        outputs[0][i] = in_l * gain_;
        outputs[1][i] = in_r * gain_;
      } else {
        buf_l_[pos_] = in_l;
        buf_r_[pos_] = in_r;
        size_t read_pos = (pos_ + n - static_cast<size_t>(latency_)) % n;
        outputs[0][i] = buf_l_[read_pos] * gain_;
        outputs[1][i] = buf_r_[read_pos] * gain_;
        pos_ = (pos_ + 1) % n;
      }
    }
  }
  int getParameterCount() const override { return 2; }
  bool getParameterInfo(int index, VstParamInfo& info) const override {
    if (index < 0 || index >= 2) return false;
    info.id = static_cast<uint32_t>(index);
    info.name = index == 0 ? "Param0" : "Param1";
    info.defaultValue = 0.5;
    return true;
  }
  void setParameterValue(uint32_t id, double val) override {
    if (id < 2) params_[id] = val;
  }
  double getParameterValue(uint32_t id) const override {
    return id < 2 ? params_[id] : 0.0;
  }
  const std::string& getName() const override { return name_; }
  const std::string& getPath() const override { return path_; }
  int getPluginIndex() const override { return 0; }
  bool isInstrument() const override { return false; }
  int getLatencySamples() const override { return latency_; }

 private:
  int latency_ = 0;
  float gain_ = 1.0f;
  std::vector<float> buf_l_, buf_r_;
  size_t pos_ = 0;
  double params_[2] = {0.5, 0.5};
  std::string name_ = "MockLatencyInvert";
  std::string path_ = "mock://latency_invert";
};

// 1. Mandatory Parallel PDC Null-Cancellation Test
TEST(BuiltinKumiTest, ParallelPdcNullCancellation) {
  BuiltinKumi kumi;
  ASSERT_TRUE(kumi.load(BuiltinKumi::kPath, 0, kSampleRate));
  kumi.setRoutingMode(BuiltinKumi::ROUTE_PARALLEL);

  // Chain 0: dry (0-sample latency)
  int c0 = kumi.addChain("Dry");
  ASSERT_EQ(c0, 0);

  // Chain 1: 256-sample latency, phase-inverted (-1.0)
  int c1 = kumi.addChain("DelayedInvert");
  ASSERT_EQ(c1, 1);
  ASSERT_EQ(kumi.addPluginToChain(
                c1, std::make_unique<MockLatencyInvertPlugin>(256, -1.0f)),
            0);

  EXPECT_EQ(kumi.getLatencySamples(), 256);

  constexpr int kBlock = 512;
  std::vector<float> in_l(kBlock), in_r(kBlock), out_l(kBlock), out_r(kBlock);
  float* in_ptrs[2] = {in_l.data(), in_r.data()};
  float* out_ptrs[2] = {out_l.data(), out_r.data()};

  float max_residual = 0.0f;
  for (int blk = 0; blk < 4; ++blk) {
    for (int i = 0; i < kBlock; ++i) {
      double t = static_cast<double>(blk * kBlock + i) / kSampleRate;
      in_l[i] = static_cast<float>(0.6 * std::sin(2.0 * kPi * 440.0 * t) +
                                   0.3 * std::sin(2.0 * kPi * 1234.5 * t));
      in_r[i] = static_cast<float>(0.5 * std::cos(2.0 * kPi * 330.0 * t));
    }
    kumi.process(in_ptrs, out_ptrs, kBlock, makeContext(blk * kBlock), {});
    for (int i = 0; i < kBlock; ++i) {
      max_residual = std::max(max_residual, std::fabs(out_l[i]));
      max_residual = std::max(max_residual, std::fabs(out_r[i]));
    }
  }
  EXPECT_LT(max_residual, 1e-6f);
}

// 2. Mandatory Macro Knob Test: sweeping Macro 1 updates 2 nested parameters
//    along distinct [min, max] curves simultaneously
TEST(BuiltinKumiTest, MacroKnobMultiTargetCurves) {
  BuiltinKumi kumi;
  ASSERT_TRUE(kumi.load(BuiltinKumi::kPath, 0, kSampleRate));

  int c0 = kumi.addChain("ChainA");
  int c1 = kumi.addChain("ChainB");
  ASSERT_EQ(kumi.addPluginToChain(
                c0, std::make_unique<MockLatencyInvertPlugin>(0, 1.0f)),
            0);
  ASSERT_EQ(kumi.addPluginToChain(
                c1, std::make_unique<MockLatencyInvertPlugin>(0, 1.0f)),
            0);

  // Target 1: Linear [0.2, 0.8] on Chain 0 Plugin 0 Param 0
  BuiltinKumi::MacroTarget t1;
  t1.macro_index = 0;
  t1.chain_index = c0;
  t1.plugin_index = 0;
  t1.param_id = 0;
  t1.min_val = 0.2f;
  t1.max_val = 0.8f;
  t1.curve = BuiltinKumi::MacroCurve::LINEAR;
  kumi.addMacroMapping(t1);

  // Target 2: Exponential [0.9, 0.1] (inverted range) on Chain 1 Plugin 0
  // Param 1
  BuiltinKumi::MacroTarget t2;
  t2.macro_index = 0;
  t2.chain_index = c1;
  t2.plugin_index = 0;
  t2.param_id = 1;
  t2.min_val = 0.9f;
  t2.max_val = 0.1f;
  t2.curve = BuiltinKumi::MacroCurve::EXPONENTIAL;
  kumi.addMacroMapping(t2);

  IPlugin* p0 = kumi.getPlugin(c0, 0);
  IPlugin* p1 = kumi.getPlugin(c1, 0);
  ASSERT_NE(p0, nullptr);
  ASSERT_NE(p1, nullptr);

  // Sweep Macro 1 to 0.0
  kumi.setParameterValue(BuiltinKumi::P_MACRO_1, 0.0);
  EXPECT_NEAR(p0->getParameterValue(0), 0.2, 1e-5);
  EXPECT_NEAR(p1->getParameterValue(1), 0.9, 1e-5);

  // Sweep Macro 1 to 0.5 -> Linear = 0.5, Exp = 0.25 => 0.9 + (0.1 - 0.9)*0.25
  // = 0.7
  kumi.setParameterValue(BuiltinKumi::P_MACRO_1, 0.5);
  EXPECT_NEAR(p0->getParameterValue(0), 0.5, 1e-5);
  EXPECT_NEAR(p1->getParameterValue(1), 0.7, 1e-5);

  // Sweep Macro 1 to 1.0
  kumi.setParameterValue(BuiltinKumi::P_MACRO_1, 1.0);
  EXPECT_NEAR(p0->getParameterValue(0), 0.8, 1e-5);
  EXPECT_NEAR(p1->getParameterValue(1), 0.1, 1e-5);
}

// 3. 3-Band LR4 Splitter Flat-Sum Test
TEST(BuiltinKumiTest, MultibandLr4FlatSum) {
  BuiltinKumi kumi;
  ASSERT_TRUE(kumi.load(BuiltinKumi::kPath, 0, kSampleRate));
  kumi.setRoutingMode(BuiltinKumi::ROUTE_MULTIBAND_3);
  kumi.addChain("Low");
  kumi.addChain("Mid");
  kumi.addChain("High");

  // Test across Low (80 Hz), Crossover1 (250 Hz), Mid (800 Hz), Crossover2
  // (2500 Hz), High (7000 Hz)
  const double test_freqs[] = {80.0, 250.0, 800.0, 2500.0, 7000.0};
  constexpr int kTotal = 8192;
  constexpr int kSettle = 4096;

  for (double freq : test_freqs) {
    ASSERT_TRUE(kumi.load(BuiltinKumi::kPath, 0, kSampleRate));
    kumi.setRoutingMode(BuiltinKumi::ROUTE_MULTIBAND_3);

    std::vector<float> in_l(kTotal), in_r(kTotal), out_l(kTotal), out_r(kTotal);
    for (int i = 0; i < kTotal; ++i) {
      float s = static_cast<float>(
          std::sin(2.0 * kPi * freq * static_cast<double>(i) / kSampleRate));
      in_l[i] = s;
      in_r[i] = s;
    }
    float* in_ptrs[2] = {in_l.data(), in_r.data()};
    float* out_ptrs[2] = {out_l.data(), out_r.data()};
    kumi.process(in_ptrs, out_ptrs, kTotal, makeContext(), {});

    double in_rms = 0.0;
    double out_rms = 0.0;
    for (int i = kSettle; i < kTotal; ++i) {
      in_rms += static_cast<double>(in_l[i]) * in_l[i];
      out_rms += static_cast<double>(out_l[i]) * out_l[i];
    }
    in_rms = std::sqrt(in_rms / (kTotal - kSettle));
    out_rms = std::sqrt(out_rms / (kTotal - kSettle));
    double gain_db = 20.0 * std::log10((out_rms + 1e-12) / (in_rms + 1e-12));
    EXPECT_NEAR(gain_db, 0.0, 0.25)
        << "LR4 3-band flat sum failed at " << freq << " Hz";
  }
}

// 4. Per-Chain Solo / Mute & State Save/Load Round-Trip
TEST(BuiltinKumiTest, ChainSoloMuteAndStateRoundTrip) {
  BuiltinKumi kumi;
  ASSERT_TRUE(kumi.load(BuiltinKumi::kPath, 0, kSampleRate));
  kumi.setRoutingMode(BuiltinKumi::ROUTE_PARALLEL);

  int c0 = kumi.addChain("LowGain");
  int c1 = kumi.addChain("HighGain");
  kumi.setChainGain(c0, 0.25f);
  kumi.setChainGain(c1, 0.75f);
  ASSERT_EQ(kumi.addBuiltinPluginToChain(c0, "builtin://trim"), 0);
  ASSERT_EQ(kumi.addBuiltinPluginToChain(c1, "builtin://trim"), 0);

  constexpr int kN = 128;
  std::vector<float> in_l(kN, 1.0f), in_r(kN, 1.0f), out_l(kN), out_r(kN);
  float* in_ptrs[2] = {in_l.data(), in_r.data()};
  float* out_ptrs[2] = {out_l.data(), out_r.data()};

  // Both active: 0.25 + 0.75 = 1.0
  kumi.process(in_ptrs, out_ptrs, kN, makeContext(), {});
  EXPECT_NEAR(out_l[kN - 1], 1.0f, 0.05f);

  // Mute chain 1 -> only 0.25
  kumi.setChainMute(c1, true);
  kumi.process(in_ptrs, out_ptrs, kN, makeContext(), {});
  EXPECT_NEAR(out_l[kN - 1], 0.25f, 0.05f);

  // Unmute chain 1, Solo chain 1 -> only 0.75
  kumi.setChainMute(c1, false);
  kumi.setChainSolo(c1, true);
  kumi.process(in_ptrs, out_ptrs, kN, makeContext(), {});
  EXPECT_NEAR(out_l[kN - 1], 0.75f, 0.05f);

  // Add macro mapping & tweak macro
  BuiltinKumi::MacroTarget mt;
  mt.macro_index = 2;
  mt.chain_index = c0;
  mt.plugin_index = 0;
  mt.param_id = 0;
  mt.min_val = 0.1f;
  mt.max_val = 0.9f;
  mt.curve = BuiltinKumi::MacroCurve::S_CURVE;
  kumi.addMacroMapping(mt);
  kumi.setParameterValue(BuiltinKumi::P_MACRO_3, 0.65);

  std::vector<uint8_t> state;
  ASSERT_TRUE(kumi.getState(state));
  ASSERT_GT(state.size(), 16u);

  BuiltinKumi restored;
  ASSERT_TRUE(restored.load(BuiltinKumi::kPath, 0, kSampleRate));
  ASSERT_TRUE(restored.setState(state));

  EXPECT_EQ(restored.getChainCount(), 2);
  EXPECT_NEAR(restored.getChainGain(0), 0.25f, 1e-5f);
  EXPECT_NEAR(restored.getChainGain(1), 0.75f, 1e-5f);
  EXPECT_TRUE(restored.isChainSolo(1));
  EXPECT_FALSE(restored.isChainMuted(1));
  EXPECT_EQ(restored.getChainPluginCount(0), 1);
  EXPECT_EQ(restored.getChainPluginCount(1), 1);
  EXPECT_EQ(restored.getMacroMappings().size(), 1u);
  EXPECT_NEAR(restored.getParameterValue(BuiltinKumi::P_MACRO_3), 0.65, 1e-5);
}

}  // namespace
}  // namespace hibiki
