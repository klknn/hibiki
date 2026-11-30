#include <gtest/gtest.h>

#include <algorithm>
#include <cmath>
#include <set>
#include <string>
#include <vector>

#include "engine/effects/builtin_aetherverb.hpp"
#include "engine/effects/builtin_chronocut.hpp"
#include "engine/effects/builtin_flare.hpp"
#include "engine/effects/builtin_kasset.hpp"

namespace hibiki {
namespace {

void verifyAllFxPresets(IPlugin& fx, const char* label) {
  constexpr double kSampleRate = 44100.0;
  constexpr int kBlockSize = 512;
  constexpr int kNumBlocks = 16;  // ~185 ms
  constexpr double kTwoPi = 6.283185307179586;

  ASSERT_TRUE(fx.load(fx.getPath(), 0, kSampleRate)) << label;

  const int count = fx.getProgramCount();
  ASSERT_GE(count, 6) << label << " must provide at least 6 factory presets";

  EXPECT_FALSE(fx.setProgram(-1)) << label;
  EXPECT_FALSE(fx.setProgram(count)) << label;

  std::set<std::string> seen_names;
  for (int p = 0; p < count; ++p) {
    std::string name = fx.getProgramName(p);
    EXPECT_FALSE(name.empty()) << label << " preset " << p;
    EXPECT_TRUE(seen_names.insert(name).second)
        << label << " duplicate preset name: " << name;

    ASSERT_TRUE(fx.load(fx.getPath(), 0, kSampleRate));
    ASSERT_TRUE(fx.setProgram(p)) << label << " preset " << p;
    EXPECT_EQ(fx.getCurrentProgram(), p) << label << " preset " << p;

    HostProcessContext ctx{};
    ctx.sampleRate = kSampleRate;
    ctx.tempo = 120.0;
    ctx.timeSigNumerator = 4;
    ctx.timeSigDenominator = 4;
    ctx.continuousTimeSamples = 0;
    ctx.projectTimeMusic = 0.0;

    std::vector<float> in_l(kBlockSize, 0.0f);
    std::vector<float> in_r(kBlockSize, 0.0f);
    std::vector<float> out_l(kBlockSize, 0.0f);
    std::vector<float> out_r(kBlockSize, 0.0f);
    float* ins[2] = {in_l.data(), in_r.data()};
    float* outs[2] = {out_l.data(), out_r.data()};
    const std::vector<MidiNoteEvent> no_events;

    float peak = 0.0f;
    double sum_sq = 0.0;
    int64_t sample_idx = 0;
    for (int blk = 0; blk < kNumBlocks; ++blk) {
      for (int i = 0; i < kBlockSize; ++i) {
        const double t = static_cast<double>(sample_idx++) / kSampleRate;
        const float impulse = (blk == 0 && i == 0) ? 0.5f : 0.0f;
        const float sine =
            0.35f * static_cast<float>(std::sin(kTwoPi * 440.0 * t));
        in_l[i] = sine + impulse;
        in_r[i] = sine * 0.9f + impulse;
        out_l[i] = 0.0f;
        out_r[i] = 0.0f;
      }
      fx.process(ins, outs, kBlockSize, ctx, no_events);
      ctx.continuousTimeSamples += kBlockSize;
      ctx.projectTimeMusic +=
          (static_cast<double>(kBlockSize) / kSampleRate) * (ctx.tempo / 60.0);

      for (int i = 0; i < kBlockSize; ++i) {
        ASSERT_TRUE(std::isfinite(out_l[i]))
            << label << " preset '" << name << "' produced NaN/Inf L";
        ASSERT_TRUE(std::isfinite(out_r[i]))
            << label << " preset '" << name << "' produced NaN/Inf R";
        peak = std::max(peak, std::max(std::abs(out_l[i]), std::abs(out_r[i])));
        sum_sq += static_cast<double>(out_l[i]) * out_l[i] +
                  static_cast<double>(out_r[i]) * out_r[i];
      }
    }
    const double rms = std::sqrt(sum_sq / (2.0 * kBlockSize * kNumBlocks));
    EXPECT_GT(peak, 1e-4f) << label << " preset '" << name << "' is silent";
    EXPECT_GT(rms, 1e-5) << label << " preset '" << name << "' has zero RMS";
  }
}

TEST(FxFactoryPresetsTest, FlareAllPresetsFiniteAndNonSilent) {
  BuiltinFlare fx;
  verifyAllFxPresets(fx, "Flare");
}

TEST(FxFactoryPresetsTest, ChronoCutAllPresetsFiniteAndNonSilent) {
  BuiltinChronoCut fx;
  verifyAllFxPresets(fx, "ChronoCut");
}

TEST(FxFactoryPresetsTest, AetherVerbAllPresetsFiniteAndNonSilent) {
  BuiltinAetherVerb fx;
  verifyAllFxPresets(fx, "AetherVerb");
}

TEST(FxFactoryPresetsTest, KassetAllPresetsFiniteAndNonSilent) {
  BuiltinKasset fx;
  verifyAllFxPresets(fx, "Kasset");
}

}  // namespace
}  // namespace hibiki
