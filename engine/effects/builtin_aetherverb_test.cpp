#include "engine/effects/builtin_aetherverb.hpp"

#include <gtest/gtest.h>

#include <cmath>
#include <vector>

namespace hibiki {
namespace {

constexpr double kSampleRate = 48000.0;
constexpr double kPi = 3.14159265358979323846;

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

double computeRms(const std::vector<float>& buf, int start, int len) {
  double sum = 0.0;
  for (int i = start; i < start + len; ++i) sum += buf[i] * buf[i];
  return std::sqrt(sum / len);
}

void runBlocks(BuiltinAetherVerb& verb, const std::vector<float>& in_l,
               const std::vector<float>& in_r, std::vector<float>& out_l,
               std::vector<float>& out_r, double sr = kSampleRate,
               double tempo = 120.0) {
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
    verb.process(ins, outs, n, ctx, {});
  }
}

TEST(BuiltinAetherVerbTest, ShimmerProducesOctaveUpEnergyInTail) {
  BuiltinAetherVerb verb;
  verb.load(BuiltinAetherVerb::kPath, 0, kSampleRate);
  verb.setParameterValue(
      BuiltinAetherVerb::PARAM_MODE,
      BuiltinAetherVerb::modeToNorm(BuiltinAetherVerb::MODE_ALGO_ONLY));
  verb.setParameterValue(BuiltinAetherVerb::PARAM_DECAY, 0.85);
  verb.setParameterValue(BuiltinAetherVerb::PARAM_DAMPING, 0.05);
  verb.setParameterValue(BuiltinAetherVerb::PARAM_SHIMMER, 0.75);
  verb.setParameterValue(BuiltinAetherVerb::PARAM_SHIMMER_PITCH,
                         1.0);  // +12 st
  verb.setParameterValue(BuiltinAetherVerb::PARAM_MOD_DEPTH, 0.0);
  verb.setParameterValue(BuiltinAetherVerb::PARAM_PRE_DELAY, 0.0);
  verb.setParameterValue(BuiltinAetherVerb::PARAM_MIX, 1.0);

  // Feed a 440 Hz sine burst for 0.3s, then silence for 0.7s to inspect tail
  const int burst_len = static_cast<int>(0.3 * kSampleRate);
  const int total_len = static_cast<int>(1.0 * kSampleRate);
  std::vector<float> in_l(total_len, 0.0f), in_r(total_len, 0.0f);
  for (int i = 0; i < burst_len; ++i) {
    float s =
        static_cast<float>(0.5 * std::sin(2.0 * kPi * 440.0 * i / kSampleRate));
    in_l[i] = s;
    in_r[i] = s;
  }

  std::vector<float> out_l, out_r;
  runBlocks(verb, in_l, in_r, out_l, out_r);

  // Inspect tail well after burst ends: +1 octave (880 Hz band) must have clear
  // peak energy compared to an off-harmonic band (660 Hz).
  int tail_start = burst_len + 4096;
  double peak_880 = 0.0;
  double peak_660 = 0.0;
  for (double f = 860.0; f <= 900.0; f += 4.0) {
    peak_880 = std::max(peak_880, measureFreqMagnitude(out_l, tail_start, 8192,
                                                       kSampleRate, f));
  }
  for (double f = 640.0; f <= 680.0; f += 4.0) {
    peak_660 = std::max(peak_660, measureFreqMagnitude(out_l, tail_start, 8192,
                                                       kSampleRate, f));
  }

  EXPECT_GT(peak_880, 0.005);
  EXPECT_GT(peak_880, peak_660 * 3.0);
}

TEST(BuiltinAetherVerbTest, FreezeInfiniteSustainPreservesEnergy) {
  BuiltinAetherVerb verb;
  verb.load(BuiltinAetherVerb::kPath, 0, kSampleRate);
  verb.setParameterValue(
      BuiltinAetherVerb::PARAM_MODE,
      BuiltinAetherVerb::modeToNorm(BuiltinAetherVerb::MODE_ALGO_ONLY));
  verb.setParameterValue(BuiltinAetherVerb::PARAM_DECAY, 0.8);
  verb.setParameterValue(BuiltinAetherVerb::PARAM_DAMPING, 0.1);
  verb.setParameterValue(BuiltinAetherVerb::PARAM_SHIMMER, 0.0);
  verb.setParameterValue(BuiltinAetherVerb::PARAM_MIX, 1.0);
  verb.setParameterValue(BuiltinAetherVerb::PARAM_PRE_DELAY, 0.0);

  // Excite the FDN for 0.2s
  const int excite_len = static_cast<int>(0.2 * kSampleRate);
  std::vector<float> exc_l(excite_len), exc_r(excite_len);
  for (int i = 0; i < excite_len; ++i) {
    float s =
        static_cast<float>(0.4 * std::sin(2.0 * kPi * 330.0 * i / kSampleRate));
    exc_l[i] = s;
    exc_r[i] = s;
  }
  std::vector<float> out_l, out_r;
  runBlocks(verb, exc_l, exc_r, out_l, out_r);

  // Engage Freeze and feed 1.0s of silence
  verb.setParameterValue(BuiltinAetherVerb::PARAM_FREEZE, 1.0);
  const int silent_len = static_cast<int>(1.0 * kSampleRate);
  std::vector<float> sil_l(silent_len, 0.0f), sil_r(silent_len, 0.0f);
  runBlocks(verb, sil_l, sil_r, out_l, out_r);

  double early_rms = computeRms(out_l, 4096, 4096);
  double late_rms = computeRms(out_l, silent_len - 8192, 4096);

  EXPECT_GT(early_rms, 0.02);
  EXPECT_GT(late_rms, early_rms * 0.7) << "Freeze tail decayed too quickly";
}

TEST(BuiltinAetherVerbTest, DuckingAttenuatesWetDuringDrySignal) {
  auto runWithDucking = [](double duck_amt) {
    BuiltinAetherVerb verb;
    verb.load(BuiltinAetherVerb::kPath, 0, kSampleRate);
    verb.setParameterValue(
        BuiltinAetherVerb::PARAM_MODE,
        BuiltinAetherVerb::modeToNorm(BuiltinAetherVerb::MODE_ALGO_ONLY));
    verb.setParameterValue(BuiltinAetherVerb::PARAM_DECAY, 0.8);
    verb.setParameterValue(BuiltinAetherVerb::PARAM_MIX, 1.0);
    verb.setParameterValue(BuiltinAetherVerb::PARAM_PRE_DELAY, 0.0);
    verb.setParameterValue(BuiltinAetherVerb::PARAM_DUCKING, duck_amt);

    const int len = static_cast<int>(0.5 * kSampleRate);
    std::vector<float> in_l(len), in_r(len);
    for (int i = 0; i < len; ++i) {
      float s = static_cast<float>(
          0.8 * std::sin(2.0 * kPi * 220.0 * i / kSampleRate));
      in_l[i] = s;
      in_r[i] = s;
    }
    std::vector<float> out_l, out_r;
    runBlocks(verb, in_l, in_r, out_l, out_r);
    return computeRms(out_l, len / 2, len / 4);
  };

  double rms_no_duck = runWithDucking(0.0);
  double rms_full_duck = runWithDucking(1.0);
  EXPECT_GT(rms_no_duck, 0.05);
  EXPECT_LT(rms_full_duck, rms_no_duck * 0.5);
}

TEST(BuiltinAetherVerbTest, AllFourRoutingModesProduceOutput) {
  BuiltinAetherVerb::RoutingMode modes[4] = {
      BuiltinAetherVerb::MODE_SERIAL,
      BuiltinAetherVerb::MODE_PARALLEL,
      BuiltinAetherVerb::MODE_ALGO_ONLY,
      BuiltinAetherVerb::MODE_CONV_ONLY,
  };

  for (auto mode : modes) {
    BuiltinAetherVerb verb;
    verb.load(BuiltinAetherVerb::kPath, 0, kSampleRate);
    verb.setParameterValue(BuiltinAetherVerb::PARAM_MODE,
                           BuiltinAetherVerb::modeToNorm(mode));
    verb.setParameterValue(BuiltinAetherVerb::PARAM_DECAY, 0.7);
    verb.setParameterValue(BuiltinAetherVerb::PARAM_MIX, 1.0);
    verb.setParameterValue(BuiltinAetherVerb::PARAM_PRE_DELAY, 0.0);

    const int len = 16384;
    std::vector<float> in_l(len, 0.0f), in_r(len, 0.0f);
    in_l[0] = 1.0f;
    in_r[0] = 1.0f;
    std::vector<float> out_l, out_r;
    runBlocks(verb, in_l, in_r, out_l, out_r);

    // Must produce reverb tail energy after the initial impulse
    double tail_rms = computeRms(out_l, 512, 4096);
    EXPECT_GT(tail_rms, 1e-4)
        << "Mode " << static_cast<int>(mode) << " produced no tail";
  }
}

}  // namespace
}  // namespace hibiki
