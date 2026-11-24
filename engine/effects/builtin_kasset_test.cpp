#include "engine/effects/builtin_kasset.hpp"

#include <gtest/gtest.h>

#include <cmath>
#include <vector>

namespace hibiki {
namespace {

constexpr double kSampleRate = 48000.0;
constexpr double kTempo = 120.0;  // 0.5 s / beat = 24000 samples / beat
constexpr double kPi = 3.14159265358979323846;

void runBlocks(BuiltinKasset& fx, const std::vector<float>& in_l,
               const std::vector<float>& in_r, std::vector<float>& out_l,
               std::vector<float>& out_r, double sr = kSampleRate,
               double tempo = kTempo) {
  int total = static_cast<int>(in_l.size());
  out_l.assign(total, 0.0f);
  out_r.assign(total, 0.0f);
  const int block = 256;
  for (int pos = 0; pos < total; pos += block) {
    int n = std::min(block, total - pos);
    float* ins[2] = {const_cast<float*>(in_l.data() + pos),
                     const_cast<float*>(in_r.data() + pos)};
    float* outs[2] = {out_l.data() + pos, out_r.data() + pos};
    HostProcessContext ctx{};
    ctx.sampleRate = sr;
    ctx.tempo = tempo;
    fx.process(ins, outs, n, ctx, {});
  }
}

double measureFreqMagnitude(const std::vector<float>& buf, int start, int len,
                            double sr, double freq_hz) {
  double re = 0.0, im = 0.0;
  for (int i = 0; i < len; ++i) {
    double w = 0.5 * (1.0 - std::cos(2.0 * kPi * i / len));
    double ang = 2.0 * kPi * freq_hz * i / sr;
    re += buf[start + i] * w * std::cos(ang);
    im -= buf[start + i] * w * std::sin(ang);
  }
  return std::sqrt(re * re + im * im) / len;
}

TEST(BuiltinKassetTest, TempoSyncedDelayTapTiming) {
  BuiltinKasset fx;
  fx.load(BuiltinKasset::kPath, 0, kSampleRate);
  fx.setParameterValue(BuiltinKasset::PARAM_MODE,
                       BuiltinKasset::modeToNorm(BuiltinKasset::MODE_STEREO));
  fx.setParameterValue(BuiltinKasset::PARAM_SYNC, 1.0);
  // Index 4 / 15 = 1/16 note = 0.25 beats = 6000 samples @ 120 BPM, 48 kHz
  fx.setParameterValue(BuiltinKasset::PARAM_TIME_L, 4.0 / 15.0);
  fx.setParameterValue(BuiltinKasset::PARAM_TIME_R, 4.0 / 15.0);
  fx.setParameterValue(BuiltinKasset::PARAM_FEEDBACK, 0.0);
  fx.setParameterValue(BuiltinKasset::PARAM_SATURATION, 0.0);
  fx.setParameterValue(BuiltinKasset::PARAM_WOW, 0.0);
  fx.setParameterValue(BuiltinKasset::PARAM_FLUTTER, 0.0);
  fx.setParameterValue(BuiltinKasset::PARAM_DIFFUSION, 0.0);
  fx.setParameterValue(BuiltinKasset::PARAM_HP_FREQ, 0.0);
  fx.setParameterValue(BuiltinKasset::PARAM_LP_FREQ, 1.0);
  fx.setParameterValue(BuiltinKasset::PARAM_MIX, 1.0);

  std::vector<float> in_l(12000, 0.0f), in_r(12000, 0.0f);
  in_l[0] = 1.0f;
  in_r[0] = 1.0f;
  std::vector<float> out_l, out_r;
  runBlocks(fx, in_l, in_r, out_l, out_r);

  int peak_idx = 0;
  float peak_val = 0.0f;
  for (int i = 100; i < 12000; ++i) {
    if (std::fabs(out_l[i]) > peak_val) {
      peak_val = std::fabs(out_l[i]);
      peak_idx = i;
    }
  }
  EXPECT_GT(peak_val, 0.5f);
  EXPECT_NEAR(peak_idx, 6000, 8);
}

TEST(BuiltinKassetTest, PingPongStereoAlternation) {
  BuiltinKasset fx;
  fx.load(BuiltinKasset::kPath, 0, kSampleRate);
  fx.setParameterValue(
      BuiltinKasset::PARAM_MODE,
      BuiltinKasset::modeToNorm(BuiltinKasset::MODE_PING_PONG));
  fx.setParameterValue(BuiltinKasset::PARAM_SYNC, 1.0);
  // 1/16 note = 6000 samples
  fx.setParameterValue(BuiltinKasset::PARAM_TIME_L, 4.0 / 15.0);
  fx.setParameterValue(BuiltinKasset::PARAM_TIME_R, 4.0 / 15.0);
  fx.setParameterValue(BuiltinKasset::PARAM_FEEDBACK, 0.7);
  fx.setParameterValue(BuiltinKasset::PARAM_SATURATION, 0.0);
  fx.setParameterValue(BuiltinKasset::PARAM_WOW, 0.0);
  fx.setParameterValue(BuiltinKasset::PARAM_FLUTTER, 0.0);
  fx.setParameterValue(BuiltinKasset::PARAM_DIFFUSION, 0.0);
  fx.setParameterValue(BuiltinKasset::PARAM_HP_FREQ, 0.0);
  fx.setParameterValue(BuiltinKasset::PARAM_LP_FREQ, 1.0);
  fx.setParameterValue(BuiltinKasset::PARAM_MIX, 1.0);

  // Impulse on left channel only -> tap 1 at ~6000 on L, tap 2 at ~12000 on R
  std::vector<float> in_l(16000, 0.0f), in_r(16000, 0.0f);
  in_l[0] = 1.0f;
  std::vector<float> out_l, out_r;
  runBlocks(fx, in_l, in_r, out_l, out_r);

  float tap1_l = 0.0f, tap1_r = 0.0f;
  for (int i = 5950; i <= 6050; ++i) {
    tap1_l = std::max(tap1_l, std::fabs(out_l[i]));
    tap1_r = std::max(tap1_r, std::fabs(out_r[i]));
  }
  float tap2_l = 0.0f, tap2_r = 0.0f;
  for (int i = 11950; i <= 12050; ++i) {
    tap2_l = std::max(tap2_l, std::fabs(out_l[i]));
    tap2_r = std::max(tap2_r, std::fabs(out_r[i]));
  }

  EXPECT_GT(tap1_l, 0.4f);
  EXPECT_LT(tap1_r, 0.1f);
  EXPECT_GT(tap2_r, 0.25f);
  EXPECT_LT(tap2_l, 0.1f);
}

TEST(BuiltinKassetTest, TapeSaturationGeneratesHarmonics) {
  BuiltinKasset fx;
  fx.load(BuiltinKasset::kPath, 0, kSampleRate);
  fx.setParameterValue(BuiltinKasset::PARAM_MODE,
                       BuiltinKasset::modeToNorm(BuiltinKasset::MODE_STEREO));
  fx.setParameterValue(BuiltinKasset::PARAM_SYNC, 0.0);
  fx.setParameterValue(BuiltinKasset::PARAM_TIME_L, 0.1);  // short delay
  fx.setParameterValue(BuiltinKasset::PARAM_TIME_R, 0.1);
  fx.setParameterValue(BuiltinKasset::PARAM_FEEDBACK, 0.0);
  fx.setParameterValue(BuiltinKasset::PARAM_SATURATION, 1.0);
  fx.setParameterValue(BuiltinKasset::PARAM_WOW, 0.0);
  fx.setParameterValue(BuiltinKasset::PARAM_FLUTTER, 0.0);
  fx.setParameterValue(BuiltinKasset::PARAM_DIFFUSION, 0.0);
  fx.setParameterValue(BuiltinKasset::PARAM_HP_FREQ, 0.0);
  fx.setParameterValue(BuiltinKasset::PARAM_LP_FREQ, 1.0);
  fx.setParameterValue(BuiltinKasset::PARAM_MIX, 1.0);

  const int len = 16384;
  std::vector<float> in_l(len), in_r(len);
  for (int i = 0; i < len; ++i) {
    float s =
        static_cast<float>(0.8 * std::sin(2.0 * kPi * 440.0 * i / kSampleRate));
    in_l[i] = s;
    in_r[i] = s;
  }
  std::vector<float> out_l, out_r;
  runBlocks(fx, in_l, in_r, out_l, out_r);

  // 3rd harmonic (1320 Hz) should be clearly present from tape saturation
  double h3 = measureFreqMagnitude(out_l, 4096, 8192, kSampleRate, 1320.0);
  EXPECT_GT(h3, 0.01);
}

TEST(BuiltinKassetTest, WowFlutterModulatesPitchAndDuckingAttenuates) {
  auto runSine = [](double wow, double flutter, double duck) {
    BuiltinKasset fx;
    fx.load(BuiltinKasset::kPath, 0, kSampleRate);
    fx.setParameterValue(BuiltinKasset::PARAM_SYNC, 0.0);
    fx.setParameterValue(BuiltinKasset::PARAM_TIME_L, 0.3);
    fx.setParameterValue(BuiltinKasset::PARAM_TIME_R, 0.3);
    fx.setParameterValue(BuiltinKasset::PARAM_FEEDBACK, 0.0);
    fx.setParameterValue(BuiltinKasset::PARAM_SATURATION, 0.0);
    fx.setParameterValue(BuiltinKasset::PARAM_WOW, wow);
    fx.setParameterValue(BuiltinKasset::PARAM_FLUTTER, flutter);
    fx.setParameterValue(BuiltinKasset::PARAM_DIFFUSION, 0.0);
    fx.setParameterValue(BuiltinKasset::PARAM_HP_FREQ, 0.0);
    fx.setParameterValue(BuiltinKasset::PARAM_LP_FREQ, 1.0);
    fx.setParameterValue(BuiltinKasset::PARAM_DUCKING, duck);
    fx.setParameterValue(BuiltinKasset::PARAM_MIX, 1.0);

    const int len = 24576;
    std::vector<float> in_l(len), in_r(len);
    for (int i = 0; i < len; ++i) {
      float s = static_cast<float>(
          0.7 * std::sin(2.0 * kPi * 1000.0 * i / kSampleRate));
      in_l[i] = s;
      in_r[i] = s;
    }
    std::vector<float> out_l, out_r;
    runBlocks(fx, in_l, in_r, out_l, out_r);
    return out_l;
  };

  auto clean = runSine(0.0, 0.0, 0.0);
  auto modulated = runSine(0.8, 0.8, 0.0);
  auto ducked = runSine(0.0, 0.0, 1.0);

  // Wow/flutter spreads energy off 1000 Hz into sidebands -> lower pure 1000 Hz
  // carrier
  double clean_carrier =
      measureFreqMagnitude(clean, 8192, 8192, kSampleRate, 1000.0);
  double mod_carrier =
      measureFreqMagnitude(modulated, 8192, 8192, kSampleRate, 1000.0);
  EXPECT_GT(clean_carrier, 0.1);
  EXPECT_LT(mod_carrier, clean_carrier * 0.8);

  // Ducking attenuates wet output when dry signal is active
  double clean_rms = 0.0, duck_rms = 0.0;
  for (int i = 8192; i < 16384; ++i) {
    clean_rms += clean[i] * clean[i];
    duck_rms += ducked[i] * ducked[i];
  }
  EXPECT_LT(std::sqrt(duck_rms / 8192.0), std::sqrt(clean_rms / 8192.0) * 0.5);
}

}  // namespace
}  // namespace hibiki
