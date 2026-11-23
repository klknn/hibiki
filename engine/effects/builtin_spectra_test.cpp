#include "engine/effects/builtin_spectra.hpp"

#include <gtest/gtest.h>

#include <cmath>
#include <numbers>
#include <vector>

namespace hibiki {
namespace {

HostProcessContext MakeCtx(double sr = 48000.0) {
  HostProcessContext ctx{};
  ctx.sampleRate = sr;
  ctx.tempo = 120.0;
  return ctx;
}

TEST(BuiltinSpectraTest, LufsCalibrationOnMinus18Dbfs1kHzSine) {
  constexpr double kSr = 48000.0;
  constexpr int kBlock = 1024;
  // Process 4 seconds (> 3s short-term window) of -18 dBFS peak 1 kHz stereo
  // sine. Per ITU-R BS.1770-4, the K-weighting pre-filter adds ~+0.69 dB at
  // 1 kHz, which cancels the -0.691 offset so a -18 dBFS peak stereo 1 kHz
  // sine calibrates to -18.0 LUFS.
  const float amp = std::pow(10.0f, -18.0f / 20.0f);
  BuiltinSpectra spectra;
  spectra.load("", 0, kSr);

  std::vector<float> in_l(kBlock), in_r(kBlock), out_l(kBlock), out_r(kBlock);
  std::vector<MidiNoteEvent> midi;
  int64_t sample_idx = 0;
  for (int b = 0; b < 200; ++b) {
    for (int i = 0; i < kBlock; ++i) {
      float s = amp * std::sin(static_cast<float>(2.0 * std::numbers::pi *
                                                  1000.0 * sample_idx / kSr));
      in_l[i] = s;
      in_r[i] = s;
      ++sample_idx;
    }
    float* ins[2] = {in_l.data(), in_r.data()};
    float* outs[2] = {out_l.data(), out_r.data()};
    spectra.process(ins, outs, kBlock, MakeCtx(kSr), midi);
  }

  // Audio passthrough must be bit-exact
  EXPECT_FLOAT_EQ(out_l[0], in_l[0]);
  EXPECT_FLOAT_EQ(out_r[0], in_r[0]);

  EXPECT_NEAR(spectra.getMomentaryLufs(), -18.0f, 0.2f);
  EXPECT_NEAR(spectra.getShortTermLufs(), -18.0f, 0.2f);
  EXPECT_NEAR(spectra.getIntegratedLufs(), -18.0f, 0.2f);
  EXPECT_NEAR(spectra.getTruePeakDb(), -18.0f, 0.3f);

  // Spectrum bins should show strong energy at 1 kHz
  auto spec = spectra.getSpectrumData();
  float max_bin = -120.0f;
  for (int i = 0; i < BuiltinSpectra::kSpectrumBins; ++i) {
    max_bin = std::max(max_bin, spec.bins_db[i]);
  }
  EXPECT_GT(max_bin, -40.0f);
}

}  // namespace
}  // namespace hibiki
