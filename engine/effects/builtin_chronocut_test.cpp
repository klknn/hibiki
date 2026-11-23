#include "engine/effects/builtin_chronocut.hpp"

#include <gtest/gtest.h>

#include <cmath>
#include <vector>

namespace hibiki {
namespace {

constexpr double kSampleRate = 48000.0;
constexpr double kTempo = 120.0;  // 0.5 s / beat = 24000 samples / beat
constexpr double kPi = 3.14159265358979323846;

// Helper: compute dominant frequency via DFT over a slice.
double measureDominantFreq(const std::vector<float>& buf, int start, int len,
                           double sr, double f_min, double f_max,
                           double step_hz) {
  double best_f = f_min;
  double best_mag = -1.0;
  for (double f = f_min; f <= f_max; f += step_hz) {
    double re = 0.0, im = 0.0;
    for (int i = 0; i < len; ++i) {
      double w = 0.5 * (1.0 - std::cos(2.0 * kPi * i / len));
      double ang = 2.0 * kPi * f * i / sr;
      re += buf[start + i] * w * std::cos(ang);
      im -= buf[start + i] * w * std::sin(ang);
    }
    double mag = std::sqrt(re * re + im * im);
    if (mag > best_mag) {
      best_mag = mag;
      best_f = f;
    }
  }
  return best_f;
}

TEST(BuiltinChronoCutTest, HalfTimeContinuityAndZeroClicksAtWrap) {
  BuiltinChronoCut cc;
  cc.load(BuiltinChronoCut::kPath, 0, kSampleRate);
  cc.setParameterValue(
      BuiltinChronoCut::PARAM_TIME_SLOT,
      BuiltinChronoCut::slotToNorm(BuiltinChronoCut::TIME_HALF_TIME));
  cc.setParameterValue(BuiltinChronoCut::PARAM_CYCLE_BARS,
                       0.0);  // 1 bar = 4 beats
  cc.setParameterValue(BuiltinChronoCut::PARAM_DRY_WET, 1.0);
  cc.setParameterValue(BuiltinChronoCut::PARAM_TIME_MIX, 1.0);

  // Feed a continuous 440 Hz sine for 6 beats (1.5 bars = 144,000 samples),
  // crossing the 4-beat wrap boundary at sample 96,000.
  const int samples_per_beat = static_cast<int>(kSampleRate * 60.0 / kTempo);
  const int total_samples = samples_per_beat * 6;
  std::vector<float> in_l(total_samples), in_r(total_samples);
  for (int i = 0; i < total_samples; ++i) {
    float s =
        static_cast<float>(0.5 * std::sin(2.0 * kPi * 440.0 * i / kSampleRate));
    in_l[i] = s;
    in_r[i] = s;
  }

  std::vector<float> out_l(total_samples, 0.0f), out_r(total_samples, 0.0f);
  const int block = 256;
  for (int pos = 0; pos < total_samples; pos += block) {
    int n = std::min(block, total_samples - pos);
    float* ins[2] = {in_l.data() + pos, in_r.data() + pos};
    float* outs[2] = {out_l.data() + pos, out_r.data() + pos};
    HostProcessContext ctx{};
    ctx.sampleRate = kSampleRate;
    ctx.tempo = kTempo;
    ctx.timeSigNumerator = 4;
    ctx.timeSigDenominator = 4;
    ctx.continuousTimeSamples = pos;
    ctx.projectTimeMusic = static_cast<double>(pos) / samples_per_beat;
    cc.process(ins, outs, n, ctx, {});
  }

  // 1. Verify half-time pitch: 440 Hz input must play back at ~220 Hz during
  // output beats 0..2 (mapping input beat 0..1 cleanly to output beat 0..2).
  double freq_first_half =
      measureDominantFreq(out_l, 4096, 8192, kSampleRate, 180.0, 500.0, 2.0);
  EXPECT_NEAR(freq_first_half, 220.0, 6.0);

  // 2. Verify zero clicks at the 4-beat wrap boundary (sample 96000):
  // Max sample-to-sample delta around wrap must remain bounded (smooth
  // crossfade, no hard discontinuity). A 440 Hz sine at 0.5 amp has max slope
  // ~0.029/sample.
  const int wrap_sample = samples_per_beat * 4;
  float max_delta = 0.0f;
  for (int i = wrap_sample - 512; i < wrap_sample + 512; ++i) {
    float d = std::fabs(out_l[i] - out_l[i - 1]);
    if (d > max_delta) max_delta = d;
  }
  EXPECT_LT(max_delta, 0.08f) << "Click detected at wrap boundary";
}

TEST(BuiltinChronoCutTest, VolumeGateAttenuation) {
  BuiltinChronoCut cc;
  cc.load(BuiltinChronoCut::kPath, 0, kSampleRate);
  cc.setParameterValue(
      BuiltinChronoCut::PARAM_TIME_SLOT,
      BuiltinChronoCut::slotToNorm(BuiltinChronoCut::TIME_BYPASS));
  cc.setParameterValue(
      BuiltinChronoCut::PARAM_VOL_SLOT,
      BuiltinChronoCut::slotToNorm(BuiltinChronoCut::VOL_TRANCE_GATE_8));
  cc.setParameterValue(BuiltinChronoCut::PARAM_CYCLE_BARS,
                       0.0);  // 1 bar = 4 beats
  cc.setParameterValue(BuiltinChronoCut::PARAM_VOL_MIX, 1.0);
  cc.setParameterValue(BuiltinChronoCut::PARAM_DRY_WET, 1.0);

  // 1 beat = 24000 samples. 1/8 note = 12000 samples.
  // Trance gate 8: open on first half of each 1/8 note (0..6000), closed on
  // second half (6000..12000).
  const int samples_per_beat = static_cast<int>(kSampleRate * 60.0 / kTempo);
  const int total_samples = samples_per_beat;
  std::vector<float> in_l(total_samples, 0.5f), in_r(total_samples, 0.5f);
  std::vector<float> out_l(total_samples, 0.0f), out_r(total_samples, 0.0f);

  const int block = 256;
  for (int pos = 0; pos < total_samples; pos += block) {
    int n = std::min(block, total_samples - pos);
    float* ins[2] = {in_l.data() + pos, in_r.data() + pos};
    float* outs[2] = {out_l.data() + pos, out_r.data() + pos};
    HostProcessContext ctx{};
    ctx.sampleRate = kSampleRate;
    ctx.tempo = kTempo;
    ctx.continuousTimeSamples = pos;
    ctx.projectTimeMusic = static_cast<double>(pos) / samples_per_beat;
    cc.process(ins, outs, n, ctx, {});
  }

  // Open window (around sample 2000..4000) should pass signal near 0.5
  double open_rms = 0.0;
  for (int i = 2000; i < 4000; ++i) open_rms += out_l[i] * out_l[i];
  open_rms = std::sqrt(open_rms / 2000.0);

  // Closed window (around sample 8000..10000) should be heavily attenuated
  double closed_rms = 0.0;
  for (int i = 8000; i < 10000; ++i) closed_rms += out_l[i] * out_l[i];
  closed_rms = std::sqrt(closed_rms / 2000.0);

  EXPECT_GT(open_rms, 0.4);
  EXPECT_LT(closed_rms, 0.05);
}

TEST(BuiltinChronoCutTest, MidiNotePresetSwitching) {
  BuiltinChronoCut cc;
  cc.load(BuiltinChronoCut::kPath, 0, kSampleRate);
  EXPECT_EQ(cc.getActiveTimeSlot(), 0);
  EXPECT_EQ(cc.getActiveVolSlot(), 0);

  std::vector<float> in_l(256, 0.25f), in_r(256, 0.25f);
  std::vector<float> out_l(256, 0.0f), out_r(256, 0.0f);
  float* ins[2] = {in_l.data(), in_r.data()};
  float* outs[2] = {out_l.data(), out_r.data()};
  HostProcessContext ctx{};
  ctx.sampleRate = kSampleRate;
  ctx.tempo = kTempo;
  ctx.projectTimeMusic = 0.0;

  // Note 63 (D#4 = 60 + 3) -> Time slot 3 (Reverse)
  MidiNoteEvent ev_time{};
  ev_time.sampleOffset = 0;
  ev_time.pitch = 63;
  ev_time.velocity = 1.0f;
  ev_time.isNoteOn = true;
  cc.process(ins, outs, 256, ctx, {ev_time});
  EXPECT_EQ(cc.getActiveTimeSlot(), 3);

  // Note 74 (D5 = 72 + 2) -> Volume slot 2 (Trance Gate 1/8)
  MidiNoteEvent ev_vol{};
  ev_vol.sampleOffset = 0;
  ev_vol.pitch = 74;
  ev_vol.velocity = 1.0f;
  ev_vol.isNoteOn = true;
  cc.process(ins, outs, 256, ctx, {ev_vol});
  EXPECT_EQ(cc.getActiveVolSlot(), 2);

  // Note 71 (B4 = 60 + 11) -> Time slot 11
  ev_time.pitch = 71;
  cc.process(ins, outs, 256, ctx, {ev_time});
  EXPECT_EQ(cc.getActiveTimeSlot(), 11);
}

}  // namespace
}  // namespace hibiki
