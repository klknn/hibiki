#include "engine/effects/builtin_flare.hpp"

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

// Compute DFT power at a set of frequencies (in Hz) over a Hann-windowed signal
// slice.
double MeasureDftPower(const std::vector<float>& x, int start, int len,
                       double sr, double freq_hz) {
  double re = 0.0;
  double im = 0.0;
  const double two_pi = 2.0 * std::numbers::pi;
  for (int i = 0; i < len; ++i) {
    double w = 0.5 * (1.0 - std::cos(two_pi * i / (len - 1)));
    double s = x[start + i] * w;
    double ph = two_pi * freq_hz * i / sr;
    re += s * std::cos(ph);
    im -= s * std::sin(ph);
  }
  return (re * re + im * im) / (static_cast<double>(len) * len);
}

TEST(BuiltinFlareTest, Oversampling4xReducesAliasingByOver20dB) {
  constexpr double kSr = 44100.0;
  constexpr double kFreq = 10000.0;
  constexpr int kTotal = 8192;
  constexpr int kSettle = 1024;
  constexpr int kWin = 4096;

  std::vector<float> in_l(kTotal), in_r(kTotal);
  for (int i = 0; i < kTotal; ++i) {
    float s = static_cast<float>(
        0.8 * std::sin(2.0 * std::numbers::pi * kFreq * i / kSr));
    in_l[i] = s;
    in_r[i] = s;
  }

  auto run_with_os = [&](int os_factor) {
    BuiltinFlare flare;
    flare.load("", 0, kSr);
    flare.setParameterValue(
        BuiltinFlare::PARAM_ROUTING,
        BuiltinFlare::routingToNorm(BuiltinFlare::ROUTING_SINGLE));
    flare.setParameterValue(BuiltinFlare::PARAM_OVERSAMPLE,
                            BuiltinFlare::oversampleToNorm(os_factor));
    flare.setParameterValue(
        BuiltinFlare::PARAM_STAGE1_TYPE,
        BuiltinFlare::curveToNorm(BuiltinFlare::CURVE_HARD_CLIP));
    flare.setParameterValue(BuiltinFlare::PARAM_STAGE1_DRIVE, 0.75);  // +27 dB
    flare.setParameterValue(BuiltinFlare::PARAM_STAGE1_MIX, 1.0);
    flare.setParameterValue(BuiltinFlare::PARAM_DRY_WET, 1.0);

    std::vector<float> out_l(kTotal, 0.0f), out_r(kTotal, 0.0f);
    float* ins[2] = {in_l.data(), in_r.data()};
    float* outs[2] = {out_l.data(), out_r.data()};
    std::vector<MidiNoteEvent> midi;
    flare.process(ins, outs, kTotal, MakeCtx(kSr), midi);
    return out_l;
  };

  auto out_1x = run_with_os(1);
  auto out_4x = run_with_os(4);

  // For a 10 kHz sine at 44.1 kHz, odd harmonics fold back to:
  // 3rd (30 kHz -> 14.1 kHz), 5th (50 kHz -> 5.9 kHz), 7th (70 kHz -> 18.2 kHz)
  const double alias_freqs[] = {14100.0, 5900.0, 18200.0};
  double alias_power_1x = 0.0;
  double alias_power_4x = 0.0;
  for (double f : alias_freqs) {
    alias_power_1x += MeasureDftPower(out_1x, kSettle, kWin, kSr, f);
    alias_power_4x += MeasureDftPower(out_4x, kSettle, kWin, kSr, f);
  }
  double fund_4x = MeasureDftPower(out_4x, kSettle, kWin, kSr, kFreq);
  EXPECT_GT(fund_4x, 1e-3) << "Fundamental 10 kHz should remain strong at 4x";
  EXPECT_GT(alias_power_1x, 1e-5) << "1x hard clip should generate aliasing";

  double reduction_db =
      10.0 * std::log10((alias_power_1x + 1e-18) / (alias_power_4x + 1e-18));
  EXPECT_GT(reduction_db, 20.0)
      << "4x oversampling must reduce 10 kHz harmonic foldback by > 20 dB (got "
      << reduction_db << " dB)";
}

TEST(BuiltinFlareTest, LatencyReportedMatchesOversamplingFactor) {
  BuiltinFlare flare;
  flare.load("", 0, 44100.0);

  flare.setParameterValue(BuiltinFlare::PARAM_OVERSAMPLE,
                          BuiltinFlare::oversampleToNorm(1));
  EXPECT_EQ(flare.getLatencySamples(), 0);

  flare.setParameterValue(BuiltinFlare::PARAM_OVERSAMPLE,
                          BuiltinFlare::oversampleToNorm(2));
  int lat2x = flare.getLatencySamples();
  EXPECT_GT(lat2x, 0);

  flare.setParameterValue(BuiltinFlare::PARAM_OVERSAMPLE,
                          BuiltinFlare::oversampleToNorm(4));
  int lat4x = flare.getLatencySamples();
  EXPECT_GT(lat4x, lat2x);

  // Disabled -> 0 latency
  flare.setParameterValue(BuiltinFlare::PARAM_ENABLE, 0.0);
  EXPECT_EQ(flare.getLatencySamples(), 0);
}

TEST(BuiltinFlareTest, AllRoutingModesAndCurvesProduceFiniteAudio) {
  constexpr double kSr = 44100.0;
  constexpr int N = 512;
  std::vector<float> in_l(N), in_r(N), out_l(N), out_r(N);
  for (int i = 0; i < N; ++i) {
    in_l[i] = static_cast<float>(
        0.5 * std::sin(2.0 * std::numbers::pi * 440.0 * i / kSr));
    in_r[i] = static_cast<float>(
        0.5 * std::sin(2.0 * std::numbers::pi * 660.0 * i / kSr));
  }
  float* ins[2] = {in_l.data(), in_r.data()};
  float* outs[2] = {out_l.data(), out_r.data()};
  std::vector<MidiNoteEvent> midi;

  for (int r = 0; r <= 5; ++r) {
    for (int c = 0; c <= 6; ++c) {
      BuiltinFlare flare;
      flare.load("", 0, kSr);
      flare.setParameterValue(BuiltinFlare::PARAM_ROUTING,
                              BuiltinFlare::routingToNorm(
                                  static_cast<BuiltinFlare::RoutingMode>(r)));
      flare.setParameterValue(
          BuiltinFlare::PARAM_STAGE1_TYPE,
          BuiltinFlare::curveToNorm(static_cast<BuiltinFlare::CurveType>(c)));
      flare.setParameterValue(BuiltinFlare::PARAM_STAGE1_DRIVE, 0.6);
      flare.setParameterValue(BuiltinFlare::PARAM_STAGE2_DRIVE, 0.5);
      flare.setParameterValue(BuiltinFlare::PARAM_STAGE2_MIX, 0.8);
      flare.setParameterValue(BuiltinFlare::PARAM_STAGE3_DRIVE, 0.5);
      flare.setParameterValue(BuiltinFlare::PARAM_STAGE3_MIX, 0.8);
      flare.setParameterValue(BuiltinFlare::PARAM_FEEDBACK, 0.4);

      flare.process(ins, outs, N, MakeCtx(kSr), midi);
      float peak = 0.0f;
      for (int i = 0; i < N; ++i) {
        ASSERT_TRUE(std::isfinite(out_l[i]));
        ASSERT_TRUE(std::isfinite(out_r[i]));
        peak = std::max(peak, std::abs(out_l[i]));
      }
      EXPECT_GT(peak, 0.05f) << "routing=" << r << " curve=" << c;
    }
  }
}

TEST(BuiltinFlareTest, MidSideRoutingProcessesMidAndSideIndependently) {
  constexpr double kSr = 44100.0;
  constexpr int N = 256;
  // Pure Mid signal (L == R): driving Side stage heavily shouldn't alter output
  // when Mid stage is dry (mix = 0).
  std::vector<float> in_l(N), in_r(N), out_l(N), out_r(N);
  for (int i = 0; i < N; ++i) {
    float s = 0.4f * std::sin(2.0f * std::numbers::pi_v<float> * 440.0f * i /
                              static_cast<float>(kSr));
    in_l[i] = s;
    in_r[i] = s;
  }
  BuiltinFlare flare;
  flare.load("", 0, kSr);
  flare.setParameterValue(
      BuiltinFlare::PARAM_ROUTING,
      BuiltinFlare::routingToNorm(BuiltinFlare::ROUTING_MID_SIDE));
  flare.setParameterValue(BuiltinFlare::PARAM_STAGE1_MIX, 0.0);    // Mid clean
  flare.setParameterValue(BuiltinFlare::PARAM_STAGE2_DRIVE, 1.0);  // Side hot
  flare.setParameterValue(BuiltinFlare::PARAM_STAGE2_MIX, 1.0);
  flare.setParameterValue(BuiltinFlare::PARAM_STAGE3_MIX, 0.0);

  float* ins[2] = {in_l.data(), in_r.data()};
  float* outs[2] = {out_l.data(), out_r.data()};
  std::vector<MidiNoteEvent> midi;
  flare.process(ins, outs, N, MakeCtx(kSr), midi);

  for (int i = 0; i < N; ++i) {
    EXPECT_NEAR(out_l[i], out_r[i], 1e-5f);
    EXPECT_NEAR(out_l[i], in_l[i], 1e-4f);
  }
}

}  // namespace
}  // namespace hibiki
