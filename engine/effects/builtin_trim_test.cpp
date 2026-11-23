#include "engine/effects/builtin_trim.hpp"

#include <gtest/gtest.h>

#include <cmath>
#include <numbers>
#include <vector>

namespace hibiki {
namespace {

HostProcessContext MakeCtx(double sr = 44100.0) {
  HostProcessContext ctx{};
  ctx.sampleRate = sr;
  ctx.tempo = 120.0;
  return ctx;
}

TEST(BuiltinTrimTest, PhaseInvertNullTest) {
  constexpr double kSr = 44100.0;
  constexpr int N = 512;
  std::vector<float> in_l(N), in_r(N), out_l(N), out_r(N);
  for (int i = 0; i < N; ++i) {
    in_l[i] = 0.6f * std::sin(2.0f * std::numbers::pi_v<float> * 440.0f * i /
                              static_cast<float>(kSr));
    in_r[i] = 0.4f * std::cos(2.0f * std::numbers::pi_v<float> * 660.0f * i /
                              static_cast<float>(kSr));
  }

  BuiltinTrim trim;
  trim.load("", 0, kSr);
  trim.setParameterValue(BuiltinTrim::PARAM_INVERT_L, 1.0);
  trim.setParameterValue(BuiltinTrim::PARAM_INVERT_R, 1.0);

  float* ins[2] = {in_l.data(), in_r.data()};
  float* outs[2] = {out_l.data(), out_r.data()};
  std::vector<MidiNoteEvent> midi;
  trim.process(ins, outs, N, MakeCtx(kSr), midi);

  for (int i = 0; i < N; ++i) {
    EXPECT_NEAR(in_l[i] + out_l[i], 0.0f, 1e-6f);
    EXPECT_NEAR(in_r[i] + out_r[i], 0.0f, 1e-6f);
  }
}

TEST(BuiltinTrimTest, BassMonoCollapsesLowFrequenciesAndPreservesHighStereo) {
  constexpr double kSr = 44100.0;
  constexpr int N = 4096;
  std::vector<MidiNoteEvent> midi;

  auto run_freq = [&](float freq_hz) {
    // Hard-panned stereo signal (L = +sine, R = -sine -> pure Side)
    std::vector<float> in_l(N), in_r(N), out_l(N), out_r(N);
    for (int i = 0; i < N; ++i) {
      float s = 0.5f * std::sin(2.0f * std::numbers::pi_v<float> * freq_hz * i /
                                static_cast<float>(kSr));
      in_l[i] = s;
      in_r[i] = -s;
    }
    BuiltinTrim trim;
    trim.load("", 0, kSr);
    trim.setParameterValue(BuiltinTrim::PARAM_BASS_MONO_ON, 1.0);
    trim.setParameterValue(BuiltinTrim::PARAM_BASS_MONO_FREQ, 0.6);  // ~140 Hz

    float* ins[2] = {in_l.data(), in_r.data()};
    float* outs[2] = {out_l.data(), out_r.data()};
    trim.process(ins, outs, N, MakeCtx(kSr), midi);

    double side_sq = 0.0;
    for (int i = N / 2; i < N; ++i) {
      double s = (out_l[i] - out_r[i]) * 0.5;
      side_sq += s * s;
    }
    return static_cast<float>(std::sqrt(side_sq / (N / 2)));
  };

  float low_side = run_freq(50.0f);
  float high_side = run_freq(2000.0f);
  EXPECT_LT(low_side, 0.05f) << "50 Hz side energy should be collapsed to mono";
  EXPECT_GT(high_side, 0.3f) << "2 kHz stereo width should be preserved";
}

TEST(BuiltinTrimTest, ChannelSwapAndDcFilter) {
  constexpr double kSr = 44100.0;
  constexpr int N = 2048;
  std::vector<float> in_l(N, 0.5f), in_r(N, -0.25f), out_l(N), out_r(N);
  std::vector<MidiNoteEvent> midi;

  BuiltinTrim trim;
  trim.load("", 0, kSr);
  trim.setParameterValue(BuiltinTrim::PARAM_CHANNEL_MODE,
                         BuiltinTrim::channelModeToNorm(BuiltinTrim::CH_SWAP));
  float* ins[2] = {in_l.data(), in_r.data()};
  float* outs[2] = {out_l.data(), out_r.data()};
  trim.process(ins, outs, N, MakeCtx(kSr), midi);
  EXPECT_NEAR(out_l[10], -0.25f, 1e-5f);
  EXPECT_NEAR(out_r[10], 0.5f, 1e-5f);

  // DC filter should attenuate constant DC offset
  trim.setParameterValue(BuiltinTrim::PARAM_CHANNEL_MODE, 0.0);
  trim.setParameterValue(BuiltinTrim::PARAM_DC_FILTER, 1.0);
  for (int b = 0; b < 8; ++b) {
    trim.process(ins, outs, N, MakeCtx(kSr), midi);
  }
  EXPECT_LT(std::abs(out_l[N - 1]), 0.05f);
}

}  // namespace
}  // namespace hibiki
