#include "engine/effects/builtin_chroma.hpp"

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

TEST(BuiltinChromaTest, Detects440HzA4WithinOneCent) {
  constexpr double kSr = 44100.0;
  constexpr int N = 4096;
  std::vector<float> in_l(N), in_r(N), out_l(N), out_r(N);
  for (int i = 0; i < N; ++i) {
    float s =
        0.5f *
        std::sin(static_cast<float>(2.0 * std::numbers::pi * 440.0 * i / kSr));
    in_l[i] = s;
    in_r[i] = s;
  }

  BuiltinChroma chroma;
  chroma.load("", 0, kSr);
  float* ins[2] = {in_l.data(), in_r.data()};
  float* outs[2] = {out_l.data(), out_r.data()};
  std::vector<MidiNoteEvent> midi;
  chroma.process(ins, outs, N, MakeCtx(kSr), midi);

  // Audio passthrough
  EXPECT_FLOAT_EQ(out_l[100], in_l[100]);

  EXPECT_EQ(chroma.getMidiNote(), 69);  // A4
  EXPECT_NEAR(chroma.getDetectedHz(), 440.0f, 0.25f);
  EXPECT_LT(std::abs(chroma.getCentsOffset()), 1.0f)
      << "440 Hz A4 pitch error must be < 1 cent (got "
      << chroma.getCentsOffset() << " cents)";
  EXPECT_GT(chroma.getConfidence(), 0.9f);
}

TEST(BuiltinChromaTest, DetectsLowE2AndHighC5) {
  constexpr double kSr = 44100.0;
  constexpr int N = 4096;
  std::vector<MidiNoteEvent> midi;

  auto test_pitch = [&](double hz, int expected_midi) {
    std::vector<float> in_l(N), in_r(N), out_l(N), out_r(N);
    for (int i = 0; i < N; ++i) {
      in_l[i] = in_r[i] =
          0.5f *
          std::sin(static_cast<float>(2.0 * std::numbers::pi * hz * i / kSr));
    }
    BuiltinChroma chroma;
    chroma.load("", 0, kSr);
    float* ins[2] = {in_l.data(), in_r.data()};
    float* outs[2] = {out_l.data(), out_r.data()};
    chroma.process(ins, outs, N, MakeCtx(kSr), midi);
    EXPECT_EQ(chroma.getMidiNote(), expected_midi);
    EXPECT_LT(std::abs(chroma.getCentsOffset()), 2.0f);
  };

  test_pitch(82.4069, 40);   // E2
  test_pitch(523.2511, 72);  // C5
}

}  // namespace
}  // namespace hibiki
