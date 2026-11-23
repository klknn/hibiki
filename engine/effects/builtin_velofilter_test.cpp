#include "engine/effects/builtin_velofilter.hpp"

#include <gtest/gtest.h>

#include <cmath>
#include <numbers>
#include <vector>

namespace hibiki {
namespace {

HostProcessContext MakeCtx(double sr = 44100.0, double tempo = 120.0) {
  HostProcessContext ctx{};
  ctx.sampleRate = sr;
  ctx.tempo = tempo;
  return ctx;
}

float MeasureRms(const std::vector<float>& x, int start, int count) {
  double sum = 0.0;
  for (int i = start; i < start + count; ++i) {
    sum += static_cast<double>(x[i]) * x[i];
  }
  return static_cast<float>(std::sqrt(sum / count));
}

std::vector<float> MakeSine(double freq, int n, double sr = 44100.0,
                            float amp = 0.5f) {
  std::vector<float> v(n);
  for (int i = 0; i < n; ++i) {
    v[i] = amp *
           std::sin(static_cast<float>(2.0 * std::numbers::pi * freq * i / sr));
  }
  return v;
}

TEST(BuiltinVeloFilterTest, LowpassHighpassBandpassNotchFrequencyResponse) {
  constexpr double kSr = 44100.0;
  constexpr int N = 4096;
  auto low_sine = MakeSine(150.0, N, kSr);
  auto mid_sine = MakeSine(1000.0, N, kSr);
  auto hi_sine = MakeSine(8000.0, N, kSr);
  std::vector<MidiNoteEvent> midi;

  auto run_mode = [&](BuiltinVeloFilter::FilterMode mode,
                      const std::vector<float>& sig) {
    BuiltinVeloFilter vf;
    vf.load("", 0, kSr);
    vf.setParameterValue(BuiltinVeloFilter::PARAM_MODE,
                         BuiltinVeloFilter::modeToNorm(mode));
    vf.setParameterValue(BuiltinVeloFilter::PARAM_CUTOFF,
                         BuiltinVeloFilter::cutoffToNorm(1000.0f));
    vf.setParameterValue(BuiltinVeloFilter::PARAM_RESONANCE, 0.15);
    std::vector<float> in_l = sig, in_r = sig, out_l(N), out_r(N);
    float* ins[2] = {in_l.data(), in_r.data()};
    float* outs[2] = {out_l.data(), out_r.data()};
    vf.process(ins, outs, N, MakeCtx(kSr), midi);
    return MeasureRms(out_l, N / 2, N / 2);
  };

  // LP24 at 1 kHz: passes 150 Hz, strongly attenuates 8 kHz
  float lp_lo = run_mode(BuiltinVeloFilter::MODE_LP24, low_sine);
  float lp_hi = run_mode(BuiltinVeloFilter::MODE_LP24, hi_sine);
  EXPECT_GT(lp_lo, 0.25f);
  EXPECT_LT(lp_hi, lp_lo * 0.05f);

  // HP24 at 1 kHz: passes 8 kHz, strongly attenuates 150 Hz
  float hp_lo = run_mode(BuiltinVeloFilter::MODE_HP24, low_sine);
  float hp_hi = run_mode(BuiltinVeloFilter::MODE_HP24, hi_sine);
  EXPECT_GT(hp_hi, 0.25f);
  EXPECT_LT(hp_lo, hp_hi * 0.05f);

  // BP12 at 1 kHz: passes 1 kHz, attenuates 150 Hz and 8 kHz
  float bp_mid = run_mode(BuiltinVeloFilter::MODE_BP12, mid_sine);
  float bp_lo = run_mode(BuiltinVeloFilter::MODE_BP12, low_sine);
  float bp_hi = run_mode(BuiltinVeloFilter::MODE_BP12, hi_sine);
  EXPECT_GT(bp_mid, bp_lo * 2.0f);
  EXPECT_GT(bp_mid, bp_hi * 2.0f);

  // Notch at 1 kHz: strongly attenuates 1 kHz, passes 150 Hz and 8 kHz
  float notch_mid = run_mode(BuiltinVeloFilter::MODE_NOTCH, mid_sine);
  float notch_lo = run_mode(BuiltinVeloFilter::MODE_NOTCH, low_sine);
  float notch_hi = run_mode(BuiltinVeloFilter::MODE_NOTCH, hi_sine);
  EXPECT_LT(notch_mid, notch_lo * 0.15f);
  EXPECT_LT(notch_mid, notch_hi * 0.15f);
}

TEST(BuiltinVeloFilterTest, LfoModulationAndStereoPhaseOffset) {
  constexpr double kSr = 44100.0;
  constexpr int N = 8192;
  auto hi_sine = MakeSine(4000.0, N, kSr);
  std::vector<float> out_l(N), out_r(N);
  std::vector<MidiNoteEvent> midi;

  BuiltinVeloFilter vf;
  vf.load("", 0, kSr);
  vf.setParameterValue(
      BuiltinVeloFilter::PARAM_MODE,
      BuiltinVeloFilter::modeToNorm(BuiltinVeloFilter::MODE_LP24));
  vf.setParameterValue(BuiltinVeloFilter::PARAM_CUTOFF,
                       BuiltinVeloFilter::cutoffToNorm(600.0f));
  vf.setParameterValue(BuiltinVeloFilter::PARAM_LFO_RATE, 0.8);  // ~6 Hz
  vf.setParameterValue(BuiltinVeloFilter::PARAM_LFO_AMOUNT, 0.95);
  vf.setParameterValue(BuiltinVeloFilter::PARAM_LFO_PHASE, 0.5);  // 180 deg

  float* ins[2] = {hi_sine.data(), hi_sine.data()};
  float* outs[2] = {out_l.data(), out_r.data()};
  vf.process(ins, outs, N, MakeCtx(kSr), midi);

  // With 180-deg stereo LFO phase offset on identical L/R input, L and R
  // envelopes must diverge significantly.
  double diff_energy = 0.0;
  for (int i = 512; i < N; ++i) {
    double d = out_l[i] - out_r[i];
    diff_energy += d * d;
  }
  EXPECT_GT(std::sqrt(diff_energy / (N - 512)), 0.05);
}

TEST(BuiltinVeloFilterTest, ExternalSidechainEnvelopeOpensFilter) {
  constexpr double kSr = 44100.0;
  constexpr int N = 4096;
  auto hi_sine = MakeSine(4000.0, N, kSr, 0.4f);
  std::vector<float> sc_silent(N, 0.0f);
  std::vector<float> sc_loud(N, 0.9f);
  std::vector<MidiNoteEvent> midi;

  auto run_sc = [&](std::vector<float>& sc) {
    BuiltinVeloFilter vf;
    vf.load("", 0, kSr);
    vf.setParameterValue(
        BuiltinVeloFilter::PARAM_MODE,
        BuiltinVeloFilter::modeToNorm(BuiltinVeloFilter::MODE_LP24));
    vf.setParameterValue(BuiltinVeloFilter::PARAM_CUTOFF,
                         BuiltinVeloFilter::cutoffToNorm(250.0f));
    vf.setParameterValue(BuiltinVeloFilter::PARAM_ENV_AMOUNT, 1.0);  // +5 oct
    vf.setParameterValue(BuiltinVeloFilter::PARAM_ENV_ATTACK, 0.05);
    vf.setParameterValue(BuiltinVeloFilter::PARAM_ENV_RELEASE, 0.2);

    std::vector<float> out_l(N), out_r(N);
    float* ins[2] = {hi_sine.data(), hi_sine.data()};
    float* outs[2] = {out_l.data(), out_r.data()};
    float* scs[2] = {sc.data(), sc.data()};
    vf.process(ins, outs, N, MakeCtx(kSr), midi, scs);
    return MeasureRms(out_l, N / 2, N / 2);
  };

  float rms_closed = run_sc(sc_silent);
  float rms_open = run_sc(sc_loud);
  EXPECT_GT(rms_open, rms_closed * 5.0f)
      << "Loud external sidechain must open LP cutoff via envelope follower";
}

TEST(BuiltinVeloFilterTest, CombAndMorphModesProduceFiniteOutput) {
  constexpr double kSr = 44100.0;
  constexpr int N = 1024;
  auto sig = MakeSine(500.0, N, kSr, 0.5f);
  std::vector<MidiNoteEvent> midi;

  for (auto mode :
       {BuiltinVeloFilter::MODE_COMB, BuiltinVeloFilter::MODE_MORPH}) {
    BuiltinVeloFilter vf;
    vf.load("", 0, kSr);
    vf.setParameterValue(BuiltinVeloFilter::PARAM_MODE,
                         BuiltinVeloFilter::modeToNorm(mode));
    vf.setParameterValue(BuiltinVeloFilter::PARAM_CUTOFF,
                         BuiltinVeloFilter::cutoffToNorm(500.0f));
    vf.setParameterValue(BuiltinVeloFilter::PARAM_RESONANCE, 0.5);
    vf.setParameterValue(BuiltinVeloFilter::PARAM_MORPH, 0.5);
    vf.setParameterValue(BuiltinVeloFilter::PARAM_DRIVE, 0.4);
    std::vector<float> out_l(N), out_r(N);
    float* ins[2] = {sig.data(), sig.data()};
    float* outs[2] = {out_l.data(), out_r.data()};
    vf.process(ins, outs, N, MakeCtx(kSr), midi);
    float peak = 0.0f;
    for (int i = 0; i < N; ++i) {
      ASSERT_TRUE(std::isfinite(out_l[i]));
      peak = std::max(peak, std::abs(out_l[i]));
    }
    EXPECT_GT(peak, 0.05f);
  }
}

}  // namespace
}  // namespace hibiki
