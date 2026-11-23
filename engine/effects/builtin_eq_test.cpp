#include "engine/effects/builtin_eq.hpp"

#include <gtest/gtest.h>

#include <cmath>
#include <numbers>
#include <vector>

namespace hibiki {
namespace {

// Helper: create a HostProcessContext
HostProcessContext MakeContext(double sr = 44100.0) {
  HostProcessContext ctx;
  ctx.sampleRate = sr;
  return ctx;
}

// --- Parameter mapping tests ---

TEST(BuiltinEqTest, NormToFreqRange) {
  // norm=0 -> 20 Hz, norm=1 -> 20 kHz
  EXPECT_NEAR(BuiltinEq::normToFreq(0.0), 20.0f, 0.1f);
  EXPECT_NEAR(BuiltinEq::normToFreq(1.0), 20000.0f, 10.0f);
}

TEST(BuiltinEqTest, FreqToNormRoundTrip) {
  float freq = 1000.0f;
  double norm = BuiltinEq::freqToNorm(freq);
  float back = BuiltinEq::normToFreq(norm);
  EXPECT_NEAR(back, freq, 1.0f);
}

TEST(BuiltinEqTest, NormToQRange) {
  EXPECT_NEAR(BuiltinEq::normToQ(0.0), 0.1f, 0.01f);
  EXPECT_GT(BuiltinEq::normToQ(1.0), 10.0f);
}

TEST(BuiltinEqTest, QToNormRoundTrip) {
  float q = 0.707f;
  double norm = BuiltinEq::qToNorm(q);
  float back = BuiltinEq::normToQ(norm);
  EXPECT_NEAR(back, q, 0.01f);
}

// --- Processing tests ---

TEST(BuiltinEqTest, BypassPassthrough) {
  BuiltinEq eq;
  eq.load("", 0, 44100.0);

  // All bands OFF by default, so signal should pass through unchanged
  constexpr int N = 64;
  float inL[N], inR[N], outL[N], outR[N];
  for (int i = 0; i < N; ++i) {
    inL[i] = outL[i] =
        std::sin(2.0 * std::numbers::pi_v<float> * 440.0 * i / 44100.0);
    inR[i] = outR[i] = inL[i];
  }

  float* ins[2] = {outL, outR};
  float* outs[2] = {outL, outR};
  auto ctx = MakeContext();
  std::vector<MidiNoteEvent> events;
  eq.process(ins, outs, N, ctx, events);

  for (int i = 0; i < N; ++i) {
    EXPECT_NEAR(outL[i], inL[i], 1e-5f);
    EXPECT_NEAR(outR[i], inR[i], 1e-5f);
  }
}

TEST(BuiltinEqTest, BellBoostIncreasesLevel) {
  BuiltinEq eq;
  eq.load("", 0, 44100.0);

  // Enable band 0 as Bell, boost at 440 Hz
  eq.setParameterValue(0, 1.0);  // Band 0 type = BELL (norm >= 0.9)
  eq.setParameterValue(8, BuiltinEq::freqToNorm(440.0f));  // Freq
  eq.setParameterValue(16, 0.75);                          // Gain = +12 dB
  eq.setParameterValue(24, BuiltinEq::qToNorm(1.0f));      // Q

  constexpr int N = 1024;
  float outL[N], outR[N];
  for (int i = 0; i < N; ++i) {
    outL[i] = outR[i] =
        std::sin(2.0 * std::numbers::pi_v<float> * 440.0 * i / 44100.0) * 0.5f;
  }

  float* outs[2] = {outL, outR};
  auto ctx = MakeContext();
  std::vector<MidiNoteEvent> events;
  eq.process(outs, outs, N, ctx, events);

  // After boost, peak should be larger than original 0.5
  float peak = 0;
  for (int i = N / 2; i < N; ++i) {
    peak = std::max(peak, std::abs(outL[i]));
  }
  EXPECT_GT(peak, 0.6f) << "Bell boost at 440 Hz should increase signal level";
}

TEST(BuiltinEqTest, DisableBypass) {
  BuiltinEq eq;
  eq.load("", 0, 44100.0);

  // Set a bell boost
  eq.setParameterValue(0, 1.0);
  eq.setParameterValue(16, 0.75);

  // Disable the EQ
  eq.setParameterValue(BuiltinEq::kNumBands * BuiltinEq::kParamsPerBand, 0.0);

  // getMagnitudeDb should return 0 when disabled
  EXPECT_NEAR(eq.getMagnitudeDb(1000.0f), 0.0f, 1e-5f);
}

TEST(BuiltinEqTest, ParameterCount) {
  BuiltinEq eq;
  EXPECT_EQ(eq.getParameterCount(), BuiltinEq::kTotalParams);
}

TEST(BuiltinEqTest, NameAndPath) {
  BuiltinEq eq;
  EXPECT_EQ(eq.getName(), "EQ Eight");
  EXPECT_EQ(eq.getPath(), "builtin://eq");
  EXPECT_FALSE(eq.isInstrument());
}

TEST(BuiltinEqTest, DynamicEqReducesLoudBandAndPassesQuietBand) {
  constexpr double kSr = 44100.0;
  constexpr int N = 4096;
  BuiltinEq eq;
  eq.load("", 0, kSr);

  // Band 4: Bell at 6500 Hz, static gain 0 dB, Q=2.0, DynThresh=-24 dB,
  // DynRange=-12 dB (downward cut)
  constexpr int b = 4;
  eq.setParameterValue(b, 1.0);  // BELL
  eq.setParameterValue(b + BuiltinEq::kNumBands,
                       BuiltinEq::freqToNorm(6500.0f));
  eq.setParameterValue(b + BuiltinEq::kNumBands * 2, 0.5);  // 0 dB static
  eq.setParameterValue(b + BuiltinEq::kNumBands * 3, BuiltinEq::qToNorm(2.0f));
  eq.setParameterValue(BuiltinEq::kDynThreshOffset + b,
                       BuiltinEq::dynThresholdDbToNorm(-24.0f));
  eq.setParameterValue(BuiltinEq::kDynRangeOffset + b,
                       BuiltinEq::dynRangeDbToNorm(-12.0f));

  auto run_amp = [&](float amp) {
    std::vector<float> outL(N), outR(N);
    for (int i = 0; i < N; ++i) {
      outL[i] = outR[i] = amp * std::sin(2.0f * std::numbers::pi_v<float> *
                                         6500.0f * i / static_cast<float>(kSr));
    }
    float* outs[2] = {outL.data(), outR.data()};
    std::vector<MidiNoteEvent> events;
    eq.process(outs, outs, N, MakeContext(kSr), events);
    double sum = 0.0;
    for (int i = N / 2; i < N; ++i) sum += outL[i] * outL[i];
    return static_cast<float>(std::sqrt(sum / (N / 2)));
  };

  // Quiet signal (-40 dBFS, amp=0.01): below -24 dB threshold -> near unity
  float quiet_rms = run_amp(0.01f);
  float quiet_ratio = quiet_rms / (0.01f * 0.7071f);
  EXPECT_NEAR(quiet_ratio, 1.0f, 0.12f);

  // Loud signal (-6 dBFS, amp=0.5): well above -24 dB threshold -> cut by > 6
  // dB
  float loud_rms = run_amp(0.5f);
  float loud_ratio = loud_rms / (0.5f * 0.7071f);
  EXPECT_LT(loud_ratio, 0.55f) << "Dynamic EQ must attenuate loud 6.5 kHz band";
}

TEST(BuiltinEqTest, DeEsserPresetAttenuatesLoudSibilance) {
  constexpr double kSr = 44100.0;
  constexpr int N = 4096;
  BuiltinEq eq;
  eq.load("", 0, kSr);
  eq.loadDeEsserPreset();

  std::vector<float> outL(N), outR(N);
  for (int i = 0; i < N; ++i) {
    outL[i] = outR[i] = 0.5f * std::sin(2.0f * std::numbers::pi_v<float> *
                                        6500.0f * i / static_cast<float>(kSr));
  }
  float* outs[2] = {outL.data(), outR.data()};
  std::vector<MidiNoteEvent> events;
  eq.process(outs, outs, N, MakeContext(kSr), events);

  double sum = 0.0;
  for (int i = N / 2; i < N; ++i) sum += outL[i] * outL[i];
  float rms = static_cast<float>(std::sqrt(sum / (N / 2)));
  EXPECT_LT(rms / (0.5f * 0.7071f), 0.6f);
}

}  // namespace
}  // namespace hibiki
