#include "engine/effects/builtin_gator.hpp"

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

float MeasureRms(const std::vector<float>& x, int start, int count) {
  double sum = 0.0;
  for (int i = start; i < start + count; ++i) {
    sum += static_cast<double>(x[i]) * x[i];
  }
  return static_cast<float>(std::sqrt(sum / count));
}

TEST(BuiltinGatorTest, AttenuatesQuietSignalAndPassesLoudSignal) {
  constexpr double kSr = 44100.0;
  constexpr int N = 4096;
  BuiltinGator gate;
  gate.load("", 0, kSr);
  gate.setParameterValue(BuiltinGator::PARAM_THRESHOLD,
                         BuiltinGator::thresholdDbToNorm(-20.0f));
  gate.setParameterValue(BuiltinGator::PARAM_RETURN,
                         BuiltinGator::returnDbToNorm(4.0f));
  gate.setParameterValue(BuiltinGator::PARAM_FLOOR,
                         BuiltinGator::floorDbToNorm(-60.0f));
  gate.setParameterValue(BuiltinGator::PARAM_ATTACK, 0.05);
  gate.setParameterValue(BuiltinGator::PARAM_HOLD, 0.0);
  gate.setParameterValue(BuiltinGator::PARAM_RELEASE, 0.05);

  std::vector<MidiNoteEvent> midi;

  // Quiet signal (-40 dBFS = 0.01) -> should be heavily attenuated
  std::vector<float> quiet_l(N, 0.01f), quiet_r(N, 0.01f), out_l(N), out_r(N);
  float* ins_q[2] = {quiet_l.data(), quiet_r.data()};
  float* outs[2] = {out_l.data(), out_r.data()};
  gate.process(ins_q, outs, N, MakeCtx(kSr), midi);
  float quiet_rms = MeasureRms(out_l, N / 2, N / 2);
  EXPECT_LT(quiet_rms, 0.0005f) << "Gate should attenuate quiet signal";

  // Loud signal (-6 dBFS = 0.5) -> should open and pass near unity
  std::vector<float> loud_l(N, 0.5f), loud_r(N, 0.5f);
  float* ins_l[2] = {loud_l.data(), loud_r.data()};
  gate.process(ins_l, outs, N, MakeCtx(kSr), midi);
  float loud_rms = MeasureRms(out_l, N / 2, N / 2);
  EXPECT_NEAR(loud_rms, 0.5f, 0.05f);
}

TEST(BuiltinGatorTest, HysteresisReturnKeepsGateOpenBelowOpenThreshold) {
  constexpr double kSr = 44100.0;
  constexpr int N = 2048;
  BuiltinGator gate;
  gate.load("", 0, kSr);
  // Open at -20 dB (0.1), Return = 12 dB -> Close at -32 dB (~0.025)
  gate.setParameterValue(BuiltinGator::PARAM_THRESHOLD,
                         BuiltinGator::thresholdDbToNorm(-20.0f));
  gate.setParameterValue(BuiltinGator::PARAM_RETURN,
                         BuiltinGator::returnDbToNorm(12.0f));
  gate.setParameterValue(BuiltinGator::PARAM_FLOOR,
                         BuiltinGator::floorDbToNorm(-60.0f));
  gate.setParameterValue(BuiltinGator::PARAM_ATTACK, 0.02);
  gate.setParameterValue(BuiltinGator::PARAM_HOLD, 0.0);
  gate.setParameterValue(BuiltinGator::PARAM_RELEASE, 0.05);

  std::vector<MidiNoteEvent> midi;
  std::vector<float> out_l(N), out_r(N);
  float* outs[2] = {out_l.data(), out_r.data()};

  // Step 1: Open with -12 dB (0.25)
  std::vector<float> loud(N, 0.25f);
  float* ins1[2] = {loud.data(), loud.data()};
  gate.process(ins1, outs, N, MakeCtx(kSr), midi);

  // Step 2: Drop to -26 dB (0.05): below open (-20 dB), above close (-32 dB)
  // Gate must STAY OPEN!
  std::vector<float> mid(N, 0.05f);
  float* ins2[2] = {mid.data(), mid.data()};
  gate.process(ins2, outs, N, MakeCtx(kSr), midi);
  EXPECT_NEAR(MeasureRms(out_l, N / 2, N / 2), 0.05f, 0.005f);

  // Step 3: Drop to -40 dB (0.01): below close (-32 dB) -> must close
  std::vector<float> low(N, 0.01f);
  float* ins3[2] = {low.data(), low.data()};
  gate.process(ins3, outs, N, MakeCtx(kSr), midi);
  EXPECT_LT(MeasureRms(out_l, N / 2, N / 2), 0.001f);
}

TEST(BuiltinGatorTest, FlipModeDucksLoudSignal) {
  constexpr double kSr = 44100.0;
  constexpr int N = 4096;
  BuiltinGator gate;
  gate.load("", 0, kSr);
  gate.setParameterValue(BuiltinGator::PARAM_THRESHOLD,
                         BuiltinGator::thresholdDbToNorm(-20.0f));
  gate.setParameterValue(BuiltinGator::PARAM_FLOOR,
                         BuiltinGator::floorDbToNorm(-40.0f));
  gate.setParameterValue(BuiltinGator::PARAM_FLIP, 1.0);
  gate.setParameterValue(BuiltinGator::PARAM_ATTACK, 0.02);
  gate.setParameterValue(BuiltinGator::PARAM_HOLD, 0.0);
  gate.setParameterValue(BuiltinGator::PARAM_RELEASE, 0.05);

  std::vector<MidiNoteEvent> midi;
  std::vector<float> sig(N, 0.5f), sc_loud(N, 0.5f), sc_quiet(N, 0.001f);
  std::vector<float> out_l(N), out_r(N);
  float* ins[2] = {sig.data(), sig.data()};
  float* outs[2] = {out_l.data(), out_r.data()};

  // Loud sidechain -> flip mode ducks main signal
  float* sc1[2] = {sc_loud.data(), sc_loud.data()};
  gate.process(ins, outs, N, MakeCtx(kSr), midi, sc1);
  float ducked_rms = MeasureRms(out_l, N / 2, N / 2);
  EXPECT_LT(ducked_rms, 0.05f);

  // Quiet sidechain -> flip mode passes main signal near unity
  float* sc2[2] = {sc_quiet.data(), sc_quiet.data()};
  gate.process(ins, outs, N, MakeCtx(kSr), midi, sc2);
  float open_rms = MeasureRms(out_l, N / 2, N / 2);
  EXPECT_NEAR(open_rms, 0.5f, 0.05f);
}

TEST(BuiltinGatorTest, LookaheadPdcAlignmentNullTest) {
  constexpr double kSr = 48000.0;
  constexpr int N = 1024;
  BuiltinGator gate;
  gate.load("", 0, kSr);
  // Set threshold to -80 dB (always open, unity gain) + 5 ms lookahead = 240
  // samples at 48 kHz
  gate.setParameterValue(BuiltinGator::PARAM_THRESHOLD, 0.0);
  gate.setParameterValue(BuiltinGator::PARAM_LOOKAHEAD,
                         BuiltinGator::lookaheadMsToNorm(5.0f));
  gate.setParameterValue(BuiltinGator::PARAM_ATTACK, 0.0);

  int lat = gate.getLatencySamples();
  EXPECT_EQ(lat, 240);

  std::vector<float> in_l(N), in_r(N), out_l(N), out_r(N);
  for (int i = 0; i < N; ++i) {
    in_l[i] = in_r[i] = 0.5f * std::sin(2.0f * std::numbers::pi_v<float> *
                                        440.0f * i / static_cast<float>(kSr));
  }
  float* ins[2] = {in_l.data(), in_r.data()};
  float* outs[2] = {out_l.data(), out_r.data()};
  std::vector<MidiNoteEvent> midi;
  gate.process(ins, outs, N, MakeCtx(kSr), midi);

  // After latency + brief settle, out_l[i] must exactly match in_l[i - lat]
  for (int i = lat + 64; i < N; ++i) {
    EXPECT_NEAR(out_l[i], in_l[i - lat], 1e-4f);
  }
}

}  // namespace
}  // namespace hibiki
