#include "engine/effects/builtin_driftshift.hpp"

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

double findDominantFreq(const std::vector<float>& buf, int start, int len,
                        double sr, double f_min, double f_max, double step_hz) {
  double best_f = f_min;
  double best_mag = -1.0;
  for (double f = f_min; f <= f_max; f += step_hz) {
    double mag = measureFreqMagnitude(buf, start, len, sr, f);
    if (mag > best_mag) {
      best_mag = mag;
      best_f = f;
    }
  }
  return best_f;
}

void runBlocks(BuiltinDriftShift& fx, const std::vector<float>& in_l,
               const std::vector<float>& in_r, std::vector<float>& out_l,
               std::vector<float>& out_r,
               const std::vector<MidiNoteEvent>& first_block_events = {}) {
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
    ctx.sampleRate = kSampleRate;
    ctx.tempo = 120.0;
    fx.process(ins, outs, n, ctx,
               pos == 0 ? first_block_events : std::vector<MidiNoteEvent>{});
  }
}

TEST(BuiltinDriftShiftTest, PitchModePlusSevenSemitonesPeaksAt659Hz) {
  BuiltinDriftShift fx;
  fx.load(BuiltinDriftShift::kPath, 0, kSampleRate);
  fx.setParameterValue(
      BuiltinDriftShift::PARAM_MODE,
      BuiltinDriftShift::modeToNorm(BuiltinDriftShift::MODE_PITCH));
  fx.setParameterValue(BuiltinDriftShift::PARAM_SEMITONES,
                       BuiltinDriftShift::semitonesToNorm(7.0));
  fx.setParameterValue(BuiltinDriftShift::PARAM_FINE_CENTS, 0.5);
  fx.setParameterValue(BuiltinDriftShift::PARAM_MIX, 1.0);

  const int len = 24576;
  std::vector<float> in_l(len), in_r(len);
  for (int i = 0; i < len; ++i) {
    float s =
        static_cast<float>(0.5 * std::sin(2.0 * kPi * 440.0 * i / kSampleRate));
    in_l[i] = s;
    in_r[i] = s;
  }

  std::vector<float> out_l, out_r;
  runBlocks(fx, in_l, in_r, out_l, out_r);

  // 440 * 2^(7/12) = 659.255 Hz
  double peak =
      findDominantFreq(out_l, 8192, 8192, kSampleRate, 350.0, 900.0, 1.0);
  EXPECT_NEAR(peak, 659.25, 8.0);
}

TEST(BuiltinDriftShiftTest, FreqModePlus100HzPeaksAt540Hz) {
  BuiltinDriftShift fx;
  fx.load(BuiltinDriftShift::kPath, 0, kSampleRate);
  fx.setParameterValue(
      BuiltinDriftShift::PARAM_MODE,
      BuiltinDriftShift::modeToNorm(BuiltinDriftShift::MODE_FREQ));
  fx.setParameterValue(BuiltinDriftShift::PARAM_FREQ_HZ,
                       BuiltinDriftShift::freqShiftHzToNorm(100.0));
  fx.setParameterValue(BuiltinDriftShift::PARAM_MIX, 1.0);

  const int len = 16384;
  std::vector<float> in_l(len), in_r(len);
  for (int i = 0; i < len; ++i) {
    float s =
        static_cast<float>(0.5 * std::sin(2.0 * kPi * 440.0 * i / kSampleRate));
    in_l[i] = s;
    in_r[i] = s;
  }

  std::vector<float> out_l, out_r;
  runBlocks(fx, in_l, in_r, out_l, out_r);

  double peak =
      findDominantFreq(out_l, 4096, 8192, kSampleRate, 250.0, 750.0, 1.0);
  EXPECT_NEAR(peak, 540.0, 5.0);

  // Verify single-sideband suppression: lower sideband (340 Hz) must be
  // strongly suppressed
  double mag_540 = measureFreqMagnitude(out_l, 4096, 8192, kSampleRate, 540.0);
  double mag_340 = measureFreqMagnitude(out_l, 4096, 8192, kSampleRate, 340.0);
  EXPECT_GT(mag_540, mag_340 * 10.0);
}

TEST(BuiltinDriftShiftTest, RingModeGeneratesUpperAndLowerSidebands) {
  BuiltinDriftShift fx;
  fx.load(BuiltinDriftShift::kPath, 0, kSampleRate);
  fx.setParameterValue(
      BuiltinDriftShift::PARAM_MODE,
      BuiltinDriftShift::modeToNorm(BuiltinDriftShift::MODE_RING));
  fx.setParameterValue(BuiltinDriftShift::PARAM_FREQ_HZ,
                       BuiltinDriftShift::ringHzToNorm(100.0));
  fx.setParameterValue(BuiltinDriftShift::PARAM_MIX, 1.0);

  const int len = 16384;
  std::vector<float> in_l(len), in_r(len);
  for (int i = 0; i < len; ++i) {
    float s =
        static_cast<float>(0.5 * std::sin(2.0 * kPi * 440.0 * i / kSampleRate));
    in_l[i] = s;
    in_r[i] = s;
  }

  std::vector<float> out_l, out_r;
  runBlocks(fx, in_l, in_r, out_l, out_r);

  // 440 Hz ring-modulated by 100 Hz -> sidebands at 340 Hz and 540 Hz, carrier
  // 440 Hz suppressed
  double mag_340 = measureFreqMagnitude(out_l, 4096, 8192, kSampleRate, 340.0);
  double mag_540 = measureFreqMagnitude(out_l, 4096, 8192, kSampleRate, 540.0);
  double mag_440 = measureFreqMagnitude(out_l, 4096, 8192, kSampleRate, 440.0);

  EXPECT_GT(mag_340, 0.04);
  EXPECT_GT(mag_540, 0.04);
  EXPECT_LT(mag_440, mag_540 * 0.1);
}

}  // namespace
}  // namespace hibiki
