#include "engine/instruments/builtin_nebula.hpp"

#include <gtest/gtest.h>

#include <algorithm>
#include <cmath>
#include <vector>

#include "engine/instruments/registry.hpp"

namespace hibiki {
namespace {

constexpr double kPi = 3.14159265358979323846;

TEST(BuiltinNebulaTest, RegistryMetadataAndParameters) {
  auto plugin = createBuiltinInstrument(BuiltinNebula::kPath);
  ASSERT_NE(plugin, nullptr);
  EXPECT_EQ(plugin->getName(), "Nebula");
  EXPECT_EQ(plugin->getPath(), "builtin://nebula");
  EXPECT_TRUE(plugin->isInstrument());
  EXPECT_EQ(plugin->getParameterCount(), BuiltinNebula::kTotalParams);

  VstParamInfo info;
  for (int i = 0; i < BuiltinNebula::kTotalParams; ++i) {
    EXPECT_TRUE(plugin->getParameterInfo(i, info)) << "Param index " << i;
    EXPECT_FALSE(info.name.empty()) << "Empty name for param " << i;
    EXPECT_GE(info.defaultValue, 0.0);
    EXPECT_LE(info.defaultValue, 1.0);
  }
  EXPECT_FALSE(plugin->getParameterInfo(BuiltinNebula::kTotalParams, info));
}

TEST(BuiltinNebulaTest, GrainEnvelopeContinuityAcross64OverlappingGrains) {
  const double sr = 48000.0;
  HostProcessContext ctx{};
  ctx.sampleRate = sr;

  // Test all 4 window shapes (Hann, Tukey, Triangle, Percussive) with 64
  // overlapping grains on a smooth 220 Hz sine sample buffer.
  constexpr int kSampleFrames = 48000;
  std::vector<float> sineBuf(kSampleFrames);
  for (int i = 0; i < kSampleFrames; ++i) {
    sineBuf[i] = static_cast<float>(0.8 * std::sin(2.0 * kPi * 220.0 * i / sr));
  }

  for (int win = 0; win < 4; ++win) {
    BuiltinNebula synth;
    ASSERT_TRUE(synth.load(BuiltinNebula::kPath, 0, sr));
    ASSERT_TRUE(synth.loadSampleBuffer(sineBuf.data(), kSampleFrames, 1, sr));

    synth.setParameterValue(BuiltinNebula::P_MODE, 0.0);  // Classic
    synth.setParameterValue(BuiltinNebula::P_POSITION, 0.25);
    synth.setParameterValue(BuiltinNebula::P_SPRAY, 0.20);
    synth.setParameterValue(BuiltinNebula::P_GRAIN_SIZE, 0.55);  // ~63 ms
    synth.setParameterValue(BuiltinNebula::P_DENSITY, 1.0);      // 64 overlap
    synth.setParameterValue(BuiltinNebula::P_WINDOW,
                            static_cast<double>(win) / 3.0);
    synth.setParameterValue(BuiltinNebula::P_PAN_SPREAD, 0.5);
    synth.setParameterValue(BuiltinNebula::P_AMP_A, 0.05);
    synth.setParameterValue(BuiltinNebula::P_AMP_S, 1.0);
    synth.setParameterValue(BuiltinNebula::P_FILT_CUT, 1.0);
    synth.setParameterValue(BuiltinNebula::P_VOLUME, 0.8);

    constexpr int kBlock = 1024;
    std::vector<float> l(kBlock, 0.0f), r(kBlock, 0.0f);
    float* outs[2] = {l.data(), r.data()};

    std::vector<MidiNoteEvent> on = {MidiNoteEvent{0, 0, 60, 1.0f, true}};
    synth.process(nullptr, outs, kBlock, ctx, on);

    int maxActiveGrains = synth.getActiveGrainCount();
    double totalEnergy = 0.0;
    float maxDeriv = 0.0f;
    float prevL = l[kBlock - 1];
    float prevR = r[kBlock - 1];

    // Process ~0.4s so all 64 grain slots fill and recycle continuously
    for (int b = 0; b < 18; ++b) {
      synth.process(nullptr, outs, kBlock, ctx, {});
      maxActiveGrains = std::max(maxActiveGrains, synth.getActiveGrainCount());
      for (int i = 0; i < kBlock; ++i) {
        ASSERT_TRUE(std::isfinite(l[i]));
        ASSERT_TRUE(std::isfinite(r[i]));
        totalEnergy += l[i] * l[i] + r[i] * r[i];
        float dL = std::abs(l[i] - prevL);
        float dR = std::abs(r[i] - prevR);
        maxDeriv = std::max(maxDeriv, std::max(dL, dR));
        prevL = l[i];
        prevR = r[i];
      }
    }

    EXPECT_GT(totalEnergy, 1.0)
        << "Window " << win << " must produce strong granular output";
    EXPECT_GE(maxActiveGrains, 32)
        << "High density should fill many simultaneous grains (got "
        << maxActiveGrains << ")";
    EXPECT_LT(maxDeriv, 0.12f)
        << "Window " << win
        << " must maintain smooth continuity with zero clicks across 64 "
           "overlapping grains (maxDeriv="
        << maxDeriv << ")";
  }
}

TEST(BuiltinNebulaTest, ClassicLoopCloudModesAndStereoPanSpread) {
  const double sr = 48000.0;
  constexpr int kN = 8192;
  HostProcessContext ctx{};
  ctx.sampleRate = sr;

  // Test all 3 modes with built-in default sample buffer (plays out of the box)
  std::vector<std::vector<float>> modeOutputs(3);
  for (int mode = 0; mode < 3; ++mode) {
    BuiltinNebula synth;
    ASSERT_TRUE(synth.load(BuiltinNebula::kPath, 0, sr));
    synth.setParameterValue(BuiltinNebula::P_MODE,
                            static_cast<double>(mode) / 2.0);
    synth.setParameterValue(BuiltinNebula::P_POSITION, 0.2);
    synth.setParameterValue(BuiltinNebula::P_SPRAY, 0.35);
    synth.setParameterValue(BuiltinNebula::P_GRAIN_SIZE, 0.45);
    synth.setParameterValue(BuiltinNebula::P_DENSITY, 0.65);
    synth.setParameterValue(BuiltinNebula::P_PAN_SPREAD, 1.0);
    synth.setParameterValue(BuiltinNebula::P_AMP_A, 0.02);
    synth.setParameterValue(BuiltinNebula::P_AMP_S, 1.0);

    std::vector<float> l(kN, 0.0f), r(kN, 0.0f);
    float* outs[2] = {l.data(), r.data()};
    std::vector<MidiNoteEvent> ev = {MidiNoteEvent{0, 0, 60, 1.0f, true}};
    synth.process(nullptr, outs, kN, ctx, ev);

    double energyL = 0.0, stereoDiff = 0.0;
    for (int i = 0; i < kN; ++i) {
      ASSERT_TRUE(std::isfinite(l[i]));
      ASSERT_TRUE(std::isfinite(r[i]));
      energyL += l[i] * l[i];
      stereoDiff += std::abs(l[i] - r[i]);
    }
    EXPECT_GT(energyL, 0.5)
        << "Mode " << mode << " must play out-of-the-box with default buffer";
    EXPECT_GT(stereoDiff, 1.0)
        << "Mode " << mode << " with full Pan Spread must be wide stereo";
    modeOutputs[mode] = std::move(l);
  }

  // Verify Classic, Loop, and Cloud produce distinct waveforms
  auto rmsDiff = [](const std::vector<float>& a, const std::vector<float>& b) {
    double s = 0.0;
    for (size_t i = 0; i < a.size(); ++i) {
      double d = a[i] - b[i];
      s += d * d;
    }
    return std::sqrt(s / a.size());
  };
  EXPECT_GT(rmsDiff(modeOutputs[0], modeOutputs[1]), 0.01)
      << "Classic and Loop modes should differ";
  EXPECT_GT(rmsDiff(modeOutputs[0], modeOutputs[2]), 0.01)
      << "Classic and Cloud modes should differ";
}

TEST(BuiltinNebulaTest, LiveCaptureFromSidechainAndPlayback) {
  const double sr = 48000.0;
  HostProcessContext ctx{};
  ctx.sampleRate = sr;

  BuiltinNebula synth;
  ASSERT_TRUE(synth.load(BuiltinNebula::kPath, 0, sr));

  // Feed a 880 Hz stereo sine into sidechain while Live Capture is enabled
  constexpr int kCapLen = 16384;
  std::vector<float> scL(kCapLen), scR(kCapLen);
  for (int i = 0; i < kCapLen; ++i) {
    float v = static_cast<float>(0.9 * std::sin(2.0 * kPi * 880.0 * i / sr));
    scL[i] = v;
    scR[i] = v;
  }
  std::vector<float> outL(kCapLen, 0.0f), outR(kCapLen, 0.0f);
  float* sc[2] = {scL.data(), scR.data()};
  float* outs[2] = {outL.data(), outR.data()};

  synth.setParameterValue(BuiltinNebula::P_LIVE_CAPTURE, 1.0);
  synth.process(nullptr, outs, kCapLen, ctx, {}, sc);

  // Freeze capture (turn off recording) and trigger MIDI note C4 (root note)
  synth.setParameterValue(BuiltinNebula::P_LIVE_CAPTURE, 0.0);
  synth.setParameterValue(BuiltinNebula::P_POSITION, 0.1);
  synth.setParameterValue(BuiltinNebula::P_SPRAY, 0.0);
  synth.setParameterValue(BuiltinNebula::P_PITCH_RAND, 0.0);
  synth.setParameterValue(BuiltinNebula::P_GRAIN_SIZE, 0.5);
  synth.setParameterValue(BuiltinNebula::P_DENSITY, 0.6);
  synth.setParameterValue(BuiltinNebula::P_AMP_A, 0.0);
  synth.setParameterValue(BuiltinNebula::P_AMP_S, 1.0);
  synth.setParameterValue(BuiltinNebula::P_FILT_CUT, 1.0);

  constexpr int kPlayLen = 8192;
  std::vector<float> playL(kPlayLen, 0.0f), playR(kPlayLen, 0.0f);
  float* playOuts[2] = {playL.data(), playR.data()};
  std::vector<MidiNoteEvent> on = {MidiNoteEvent{0, 0, 60, 1.0f, true}};
  synth.process(nullptr, playOuts, kPlayLen, ctx, on, nullptr);

  // Verify strong output and that dominant zero-crossing rate matches ~880 Hz
  double energy = 0.0;
  int zeroCrossings = 0;
  for (int i = 1024; i < kPlayLen; ++i) {
    energy += playL[i] * playL[i];
    if (playL[i - 1] <= 0.0f && playL[i] > 0.0f) {
      zeroCrossings++;
    }
  }
  EXPECT_GT(energy, 1.0) << "Captured sidechain audio must play back cleanly";
  double estFreq = static_cast<double>(zeroCrossings) * sr /
                   static_cast<double>(kPlayLen - 1024);
  EXPECT_NEAR(estFreq, 880.0, 90.0)
      << "Granulated live capture should preserve ~880 Hz pitch";
}

TEST(BuiltinNebulaTest, StateSaveLoadRoundTrip) {
  const double sr = 48000.0;
  BuiltinNebula synth;
  ASSERT_TRUE(synth.load(BuiltinNebula::kPath, 0, sr));

  synth.setParameterValue(BuiltinNebula::P_MODE, 1.0);  // Cloud
  synth.setParameterValue(BuiltinNebula::P_POSITION, 0.42);
  synth.setParameterValue(BuiltinNebula::P_SPRAY, 0.63);
  synth.setParameterValue(BuiltinNebula::P_GRAIN_SIZE, 0.71);
  synth.setParameterValue(BuiltinNebula::P_DENSITY, 0.84);
  synth.setParameterValue(BuiltinNebula::P_PITCH, 0.625);
  synth.setParameterValue(BuiltinNebula::P_PITCH_RAND, 0.25);
  synth.setParameterValue(BuiltinNebula::P_WINDOW, 0.67);
  synth.setParameterValue(BuiltinNebula::P_PAN_SPREAD, 0.91);

  std::vector<uint8_t> saved;
  ASSERT_TRUE(synth.getState(saved));
  ASSERT_GT(saved.size(), 16u);

  BuiltinNebula restored;
  ASSERT_TRUE(restored.load(BuiltinNebula::kPath, 0, sr));
  ASSERT_TRUE(restored.setState(saved));

  for (int i = 0; i < BuiltinNebula::kTotalParams; ++i) {
    EXPECT_NEAR(restored.getParameterValue(i), synth.getParameterValue(i), 1e-5)
        << "Param mismatch after state round-trip at index " << i;
  }

  std::vector<uint8_t> bad = {'B', 'A', 'D'};
  EXPECT_FALSE(restored.setState(bad));
}

}  // namespace
}  // namespace hibiki
