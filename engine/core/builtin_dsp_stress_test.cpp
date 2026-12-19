#include <gtest/gtest.h>

#include <cmath>
#include <limits>
#include <memory>
#include <string>
#include <vector>

#include "engine/core/track.hpp"
#include "engine/plugin/iplugin.hpp"

namespace hibiki {
namespace {

const std::vector<std::string>& AllBuiltinPluginUris() {
  static const std::vector<std::string> kUris = {
      // Effects
      "builtin://eq",
      "builtin://compressor",
      "builtin://limiter",
      "builtin://hott",
      "builtin://maxim",
      "builtin://delay",
      "builtin://reverb",
      "builtin://phaser",
      "builtin://chorus",
      "builtin://bitcrusher",
      "builtin://envelope_shaper",
      "builtin://convolver",
      "builtin://vocodey",
      "builtin://stereo_width",
      "builtin://aux",
      "builtin://flare",
      "builtin://velofilter",
      "builtin://gator",
      "builtin://trim",
      "builtin://spectra",
      "builtin://chroma",
      "builtin://chronocut",
      "builtin://aetherverb",
      "builtin://kasset",
      "builtin://driftshift",
      "builtin://kumi",
      // Instruments
      "builtin://acid_bass",
      "builtin://3xosc",
      "builtin://sampler",
      "builtin://kizami",
      "builtin://epiano",
      "builtin://organ",
      "builtin://drum_machine",
      "builtin://dr8_kick",
      "builtin://film",
      "builtin://sylph",
      "builtin://prism_wt",
      "builtin://nebula",
      "builtin://resona",
      "builtin://harmonia",
  };
  return kUris;
}

void AssertFiniteOutput(const std::string& uri, const char* phase,
                        const std::vector<float>& out_l,
                        const std::vector<float>& out_r) {
  // 8 cascaded +24 dB static + 24 dB dynamic EQ bands can legitimately reach
  // ~1e7 linear.
  const float max_abs = (uri == "builtin://eq") ? 1e8f : 1e4f;
  for (size_t i = 0; i < out_l.size(); ++i) {
    ASSERT_TRUE(std::isfinite(out_l[i]))
        << uri << " (" << phase << ") produced non-finite L at " << i;
    ASSERT_TRUE(std::isfinite(out_r[i]))
        << uri << " (" << phase << ") produced non-finite R at " << i;
    ASSERT_LT(std::abs(out_l[i]), max_abs)
        << uri << " (" << phase << ") blew up L=" << out_l[i] << " at " << i;
    ASSERT_LT(std::abs(out_r[i]), max_abs)
        << uri << " (" << phase << ") blew up R=" << out_r[i] << " at " << i;
  }
}

TEST(BuiltinDspStressTest, ZeroFrameAndSampleRatesAndExtremeParamsStayFinite) {
  constexpr int kBlock = 256;
  const double kSampleRates[] = {44100.0, 48000.0, 96000.0, 192000.0};

  std::vector<float> in_l(kBlock), in_r(kBlock);
  std::vector<float> out_l(kBlock), out_r(kBlock);
  std::vector<float> sc_l(kBlock, 0.25f), sc_r(kBlock, 0.25f);

  for (int i = 0; i < kBlock; ++i) {
    float s = 0.5f * std::sin(2.0f * 3.14159265f * 440.0f * i / 48000.0f);
    if (i == 0) s = 1.0f;     // impulse
    if (i == 17) s = 1e-38f;  // subnormal
    in_l[i] = s;
    in_r[i] = -s;
  }

  std::vector<MidiNoteEvent> notes = {
      {0, 0, 60, 0.9f, true, 0.0f},   {4, 0, 0, 1.0f, true, -1.0f},
      {8, 0, 127, 0.5f, true, 1.0f},  {128, 0, 60, 0.0f, false, 0.0f},
      {128, 0, 0, 0.0f, false, 0.0f}, {128, 0, 127, 0.0f, false, 0.0f},
  };

  for (const std::string& uri : AllBuiltinPluginUris()) {
    SCOPED_TRACE(uri);

    // 1. Sample rate sweep + 0-frame + 1-frame + normal block
    for (double sr : kSampleRates) {
      auto plug = Track::CreateAndLoadPlugin(uri, 0, 0, sr);
      ASSERT_NE(plug, nullptr) << "Failed to load " << uri << " at sr=" << sr;

      HostProcessContext ctx{};
      ctx.sampleRate = sr;
      ctx.tempo = 128.0;
      ctx.timeSigNumerator = 4;
      ctx.timeSigDenominator = 4;

      float* ins[2] = {in_l.data(), in_r.data()};
      float* outs[2] = {out_l.data(), out_r.data()};
      float* scs[2] = {sc_l.data(), sc_r.data()};

      // Zero-frame call must be a safe no-op
      plug->process(ins, outs, 0, ctx, {}, scs);

      // Single-sample call
      std::fill(out_l.begin(), out_l.end(), 0.0f);
      std::fill(out_r.begin(), out_r.end(), 0.0f);
      plug->process(ins, outs, 1, ctx, {}, scs);
      ASSERT_TRUE(std::isfinite(out_l[0]) && std::isfinite(out_r[0]))
          << uri << " single-sample non-finite at sr=" << sr;

      // Full block with MIDI + audio + sidechain
      std::fill(out_l.begin(), out_l.end(), 0.0f);
      std::fill(out_r.begin(), out_r.end(), 0.0f);
      plug->process(ins, outs, kBlock, ctx, notes, scs);
      AssertFiniteOutput(uri, "default_params", out_l, out_r);
    }

    // 2. Extreme parameter sweep (0.0, 1.0, out-of-range -0.5, 2.0) at 48kHz
    auto plug = Track::CreateAndLoadPlugin(uri, 0, 0, 48000.0);
    ASSERT_NE(plug, nullptr);
    const int nparams = plug->getParameterCount();
    const double extremes[] = {0.0, 1.0, -0.5, 2.0};
    HostProcessContext ctx{};
    ctx.sampleRate = 48000.0;
    ctx.tempo = 120.0;
    ctx.timeSigNumerator = 4;
    ctx.timeSigDenominator = 4;
    float* ins[2] = {in_l.data(), in_r.data()};
    float* outs[2] = {out_l.data(), out_r.data()};
    float* scs[2] = {sc_l.data(), sc_r.data()};

    for (double v : extremes) {
      for (int p = 0; p < nparams; ++p) {
        VstParamInfo info{};
        if (plug->getParameterInfo(p, info)) {
          plug->setParameterValue(info.id, v);
        }
      }
      std::fill(out_l.begin(), out_l.end(), 0.0f);
      std::fill(out_r.begin(), out_r.end(), 0.0f);
      plug->process(ins, outs, kBlock, ctx, notes, scs);
      AssertFiniteOutput(uri, "extreme_params", out_l, out_r);
    }
  }
}

}  // namespace
}  // namespace hibiki
