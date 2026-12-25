#include <gtest/gtest.h>

#include <algorithm>
#include <cmath>
#include <set>
#include <string>
#include <vector>

#include "engine/instruments/builtin_film.hpp"
#include "engine/instruments/builtin_harmonia.hpp"
#include "engine/instruments/builtin_nebula.hpp"
#include "engine/instruments/builtin_prism_wt.hpp"
#include "engine/instruments/builtin_resona.hpp"
#include "engine/instruments/builtin_sylph.hpp"

namespace hibiki {
namespace {

void verifyAllSynthPresets(IPlugin& synth, const char* label) {
  constexpr double kSampleRate = 44100.0;
  constexpr int kBlockSize = 512;
  constexpr int kNumBlocks = 16;  // ~185 ms

  ASSERT_TRUE(synth.load(synth.getPath(), 0, kSampleRate)) << label;

  const int count = synth.getProgramCount();
  ASSERT_GE(count, 6) << label << " must provide at least 6 factory presets";

  EXPECT_FALSE(synth.setProgram(-1)) << label;
  EXPECT_FALSE(synth.setProgram(count)) << label;

  std::set<std::string> seen_names;
  for (int p = 0; p < count; ++p) {
    std::string name = synth.getProgramName(p);
    EXPECT_FALSE(name.empty()) << label << " preset " << p;
    EXPECT_TRUE(seen_names.insert(name).second)
        << label << " duplicate preset name: " << name;

    ASSERT_TRUE(synth.load(synth.getPath(), 0, kSampleRate));
    ASSERT_TRUE(synth.setProgram(p)) << label << " preset " << p;
    EXPECT_EQ(synth.getCurrentProgram(), p) << label << " preset " << p;

    HostProcessContext ctx{};
    ctx.sampleRate = kSampleRate;
    ctx.tempo = 120.0;
    ctx.timeSigNumerator = 4;
    ctx.timeSigDenominator = 4;
    ctx.continuousTimeSamples = 0;
    ctx.projectTimeMusic = 0.0;

    std::vector<float> out_l(kBlockSize, 0.0f);
    std::vector<float> out_r(kBlockSize, 0.0f);
    float* outs[2] = {out_l.data(), out_r.data()};

    float peak = 0.0f;
    double sum_sq = 0.0;
    for (int blk = 0; blk < kNumBlocks; ++blk) {
      std::fill(out_l.begin(), out_l.end(), 0.0f);
      std::fill(out_r.begin(), out_r.end(), 0.0f);
      std::vector<MidiNoteEvent> events;
      if (blk == 0) {
        MidiNoteEvent on{};
        on.sampleOffset = 0;
        on.channel = 0;
        on.pitch = 60;
        on.velocity = 0.85f;
        on.isNoteOn = true;
        events.push_back(on);
      }
      synth.process(nullptr, outs, kBlockSize, ctx, events);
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

TEST(SynthFactoryPresetsTest, PrismWtAllPresetsFiniteAndNonSilent) {
  BuiltinPrismWT synth;
  verifyAllSynthPresets(synth, "PrismWT");
}

TEST(SynthFactoryPresetsTest, NebulaAllPresetsFiniteAndNonSilent) {
  BuiltinNebula synth;
  verifyAllSynthPresets(synth, "Nebula");
}

TEST(SynthFactoryPresetsTest, ResonaAllPresetsFiniteAndNonSilent) {
  BuiltinResona synth;
  verifyAllSynthPresets(synth, "Resona");
}

TEST(SynthFactoryPresetsTest, HarmoniaAllPresetsFiniteAndNonSilent) {
  BuiltinHarmonia synth;
  verifyAllSynthPresets(synth, "Harmonia");
}

TEST(SynthFactoryPresetsTest, SylphAllPresetsFiniteAndNonSilent) {
  BuiltinSylph synth;
  verifyAllSynthPresets(synth, "Sylph");
}

TEST(SynthFactoryPresetsTest, FilmAllPresetsFiniteAndNonSilent) {
  BuiltinFilm synth;
  verifyAllSynthPresets(synth, "FilM");
}

}  // namespace
}  // namespace hibiki
