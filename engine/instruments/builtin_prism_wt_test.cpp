#include "engine/instruments/builtin_prism_wt.hpp"

#include <gtest/gtest.h>

#include <algorithm>
#include <cmath>
#include <complex>
#include <vector>

#include "engine/instruments/registry.hpp"

namespace hibiki {
namespace {

constexpr double kPi = 3.14159265358979323846;

// Computes magnitude spectrum of a real Hann-windowed signal using radix-2 FFT.
std::vector<double> computeMagnitudeDb(const std::vector<float>& x) {
  const size_t N = x.size();
  std::vector<std::complex<double>> a(N);
  for (size_t i = 0; i < N; ++i) {
    double w = 0.5 * (1.0 - std::cos(2.0 * kPi * i / (N - 1)));
    a[i] = std::complex<double>(x[i] * w, 0.0);
  }
  for (size_t i = 1, j = 0; i < N; ++i) {
    size_t bit = N >> 1;
    for (; j & bit; bit >>= 1) j ^= bit;
    j ^= bit;
    if (i < j) std::swap(a[i], a[j]);
  }
  for (size_t len = 2; len <= N; len <<= 1) {
    double ang = -2.0 * kPi / static_cast<double>(len);
    std::complex<double> wlen(std::cos(ang), std::sin(ang));
    for (size_t i = 0; i < N; i += len) {
      std::complex<double> w(1.0, 0.0);
      for (size_t j = 0; j < len / 2; ++j) {
        auto u = a[i + j];
        auto v = a[i + j + len / 2] * w;
        a[i + j] = u + v;
        a[i + j + len / 2] = u - v;
        w *= wlen;
      }
    }
  }
  std::vector<double> db(N / 2 + 1);
  for (size_t k = 0; k <= N / 2; ++k) {
    double mag = std::abs(a[k]) / (N * 0.5);
    db[k] = 20.0 * std::log10(std::max(mag, 1e-12));
  }
  return db;
}

// Measures worst-case non-harmonic aliasing peak (dB relative to fundamental)
// for a periodic waveform at fundamental frequency f0.
double measureAliasingRatioDb(const std::vector<float>& sig, double f0,
                              double sr) {
  auto spec = computeMagnitudeDb(sig);
  const size_t N = sig.size();
  const double binHz = sr / static_cast<double>(N);

  auto peakAroundBin = [&](int centerBin, int radius) {
    double best = -200.0;
    int lo = std::max(1, centerBin - radius);
    int hi =
        std::min<int>(static_cast<int>(spec.size()) - 1, centerBin + radius);
    for (int b = lo; b <= hi; ++b) {
      best = std::max(best, spec[b]);
    }
    return best;
  };

  int f0Bin = static_cast<int>(std::round(f0 / binHz));
  double fundDb = peakAroundBin(f0Bin, 3);

  // Mark bins belonging to valid harmonics (k * f0 < Nyquist)
  std::vector<bool> isHarmonic(spec.size(), false);
  for (int b = 0; b <= 3 && b < static_cast<int>(spec.size()); ++b) {
    isHarmonic[b] = true;  // DC
  }
  for (int h = 1; h * f0 < sr * 0.5; ++h) {
    int hBin = static_cast<int>(std::round(h * f0 / binHz));
    for (int b = std::max(0, hBin - 4);
         b <= std::min<int>(static_cast<int>(spec.size()) - 1, hBin + 4); ++b) {
      isHarmonic[b] = true;
    }
  }

  double worstAliasDb = -200.0;
  for (size_t b = 4; b < spec.size(); ++b) {
    if (!isHarmonic[b]) {
      worstAliasDb = std::max(worstAliasDb, spec[b]);
    }
  }
  return worstAliasDb - fundDb;
}

TEST(BuiltinPrismWTTest, RegistryMetadataAndParameters) {
  auto plugin = createBuiltinInstrument(BuiltinPrismWT::kPath);
  ASSERT_NE(plugin, nullptr);
  EXPECT_EQ(plugin->getName(), "PrismWT");
  EXPECT_EQ(plugin->getPath(), "builtin://prism_wt");
  EXPECT_TRUE(plugin->isInstrument());
  EXPECT_EQ(plugin->getParameterCount(), BuiltinPrismWT::kTotalParams);

  VstParamInfo info;
  for (int i = 0; i < BuiltinPrismWT::kTotalParams; ++i) {
    EXPECT_TRUE(plugin->getParameterInfo(i, info)) << "Param index " << i;
    EXPECT_FALSE(info.name.empty()) << "Empty name for param " << i;
    EXPECT_GE(info.defaultValue, 0.0);
    EXPECT_LE(info.defaultValue, 1.0);
  }
  EXPECT_FALSE(plugin->getParameterInfo(BuiltinPrismWT::kTotalParams, info));
}

TEST(BuiltinPrismWTTest, BandLimitedMipmapAntiAliasingAtC7) {
  BuiltinPrismWT synth;
  const double sr = 48000.0;
  ASSERT_TRUE(synth.load(BuiltinPrismWT::kPath, 0, sr));

  // Configure Osc A as Basic bank Sawtooth (pos = 10/15 = 0.6667), Osc B off,
  // 1 unison voice, filter wide open, zero attack, full sustain.
  synth.setParameterValue(BuiltinPrismWT::P_OSCA_BANK, 0.0);
  synth.setParameterValue(BuiltinPrismWT::P_OSCA_POS, 10.0 / 15.0);
  synth.setParameterValue(BuiltinPrismWT::P_OSCA_WARP_MODE, 0.0);
  synth.setParameterValue(BuiltinPrismWT::P_OSCA_WARP_AMT, 0.0);
  synth.setParameterValue(BuiltinPrismWT::P_OSCA_LEVEL, 1.0);
  synth.setParameterValue(BuiltinPrismWT::P_OSCB_LEVEL, 0.0);
  synth.setParameterValue(BuiltinPrismWT::P_SUB_LEVEL, 0.0);
  synth.setParameterValue(BuiltinPrismWT::P_NOISE_LEVEL, 0.0);
  synth.setParameterValue(BuiltinPrismWT::P_UNISON_VOICES, 0.0);  // 1 voice
  synth.setParameterValue(BuiltinPrismWT::P_FILT1_CUT, 1.0);
  synth.setParameterValue(BuiltinPrismWT::P_FILT1_RES, 0.0);
  synth.setParameterValue(BuiltinPrismWT::P_FILT2_CUT, 1.0);
  synth.setParameterValue(BuiltinPrismWT::P_FILT2_RES, 0.0);
  synth.setParameterValue(BuiltinPrismWT::P_ENV1_A, 0.0);
  synth.setParameterValue(BuiltinPrismWT::P_ENV1_S, 1.0);
  synth.setParameterValue(BuiltinPrismWT::P_VOLUME, 0.8);

  // C7 = MIDI 96 (~2093.0045 Hz)
  const double c7Hz = 440.0 * std::pow(2.0, (96.0 - 69.0) / 12.0);
  constexpr int kWarmup = 1024;
  constexpr int kFftSize = 4096;
  std::vector<float> outL(kWarmup + kFftSize, 0.0f);
  std::vector<float> outR(kWarmup + kFftSize, 0.0f);
  float* outs[2] = {outL.data(), outR.data()};
  HostProcessContext ctx{};
  ctx.sampleRate = sr;

  std::vector<MidiNoteEvent> ev = {MidiNoteEvent{0, 0, 96, 1.0f, true}};
  synth.process(nullptr, outs, kWarmup + kFftSize, ctx, ev);

  std::vector<float> prismSlice(outL.begin() + kWarmup, outL.end());

  // Verify non-silent output
  double rms = 0.0;
  for (float s : prismSlice) {
    ASSERT_TRUE(std::isfinite(s));
    rms += s * s;
  }
  rms = std::sqrt(rms / kFftSize);
  EXPECT_GT(rms, 0.05) << "PrismWT must produce strong sawtooth at C7";

  // Compare against naive (non-band-limited) sawtooth at C7
  std::vector<float> naiveSaw(kFftSize);
  double phase = 0.0;
  const double inc = c7Hz / sr;
  for (int i = 0; i < kFftSize; ++i) {
    naiveSaw[i] = static_cast<float>(2.0 * phase - 1.0);
    phase += inc;
    if (phase >= 1.0) phase -= 1.0;
  }

  double prismAliasDb = measureAliasingRatioDb(prismSlice, c7Hz, sr);
  double naiveAliasDb = measureAliasingRatioDb(naiveSaw, c7Hz, sr);

  EXPECT_LT(prismAliasDb, -45.0)
      << "Mipmapped PrismWT sawtooth at C7 must keep aliasing below -45 dB "
         "(got "
      << prismAliasDb << " dB, naive saw is " << naiveAliasDb << " dB)";
  EXPECT_LT(prismAliasDb, naiveAliasDb - 20.0)
      << "PrismWT must beat naive sawtooth aliasing by > 20 dB";
}

TEST(BuiltinPrismWTTest, FrameMorphingAndWarpModesAlterTimbre) {
  const double sr = 48000.0;
  constexpr int kN = 2048;
  HostProcessContext ctx{};
  ctx.sampleRate = sr;

  auto renderConfig = [&](double pos, int warpMode, double warpAmt,
                          double oscBLevel) {
    BuiltinPrismWT synth;
    synth.load(BuiltinPrismWT::kPath, 0, sr);
    synth.setParameterValue(BuiltinPrismWT::P_OSCA_BANK, 0.0);
    synth.setParameterValue(BuiltinPrismWT::P_OSCA_POS, pos);
    synth.setParameterValue(BuiltinPrismWT::P_OSCA_WARP_MODE,
                            static_cast<double>(warpMode) / 5.0);
    synth.setParameterValue(BuiltinPrismWT::P_OSCA_WARP_AMT, warpAmt);
    synth.setParameterValue(BuiltinPrismWT::P_OSCA_LEVEL, 1.0);
    synth.setParameterValue(BuiltinPrismWT::P_OSCB_LEVEL, oscBLevel);
    synth.setParameterValue(BuiltinPrismWT::P_SUB_LEVEL, 0.0);
    synth.setParameterValue(BuiltinPrismWT::P_NOISE_LEVEL, 0.0);
    synth.setParameterValue(BuiltinPrismWT::P_UNISON_VOICES, 0.0);
    synth.setParameterValue(BuiltinPrismWT::P_FILT1_CUT, 1.0);
    synth.setParameterValue(BuiltinPrismWT::P_FILT2_CUT, 1.0);
    synth.setParameterValue(BuiltinPrismWT::P_ENV1_A, 0.0);
    synth.setParameterValue(BuiltinPrismWT::P_ENV1_S, 1.0);
    std::vector<float> l(kN, 0.0f), r(kN, 0.0f);
    float* outs[2] = {l.data(), r.data()};
    std::vector<MidiNoteEvent> ev = {MidiNoteEvent{0, 0, 60, 1.0f, true}};
    synth.process(nullptr, outs, kN, ctx, ev);
    return l;
  };

  auto diffRms = [](const std::vector<float>& a, const std::vector<float>& b) {
    double sum = 0.0;
    for (size_t i = 0; i < a.size(); ++i) {
      double d = a[i] - b[i];
      sum += d * d;
    }
    return std::sqrt(sum / a.size());
  };

  auto sineFrame = renderConfig(0.0, BuiltinPrismWT::WARP_NONE, 0.0, 0.0);
  auto sawFrame =
      renderConfig(10.0 / 15.0, BuiltinPrismWT::WARP_NONE, 0.0, 0.0);
  EXPECT_GT(diffRms(sineFrame, sawFrame), 0.05)
      << "Morphing wavetable frame from Sine to Saw must change waveform";

  // Verify every warp mode alters output meaningfully
  for (int wm : {BuiltinPrismWT::WARP_SYNC, BuiltinPrismWT::WARP_FOLD,
                 BuiltinPrismWT::WARP_BEND, BuiltinPrismWT::WARP_PWM,
                 BuiltinPrismWT::WARP_FM}) {
    auto base = renderConfig(0.5, BuiltinPrismWT::WARP_NONE, 0.0,
                             wm == BuiltinPrismWT::WARP_FM ? 0.8 : 0.0);
    auto warped =
        renderConfig(0.5, wm, 0.75, wm == BuiltinPrismWT::WARP_FM ? 0.8 : 0.0);
    EXPECT_GT(diffRms(base, warped), 0.02)
        << "Warp mode " << wm << " must audibly transform waveform";
  }
}

TEST(BuiltinPrismWTTest, UnisonStereoDecorrelation) {
  const double sr = 48000.0;
  constexpr int kN = 4096;
  HostProcessContext ctx{};
  ctx.sampleRate = sr;

  for (int mode = 0; mode < 4; ++mode) {
    BuiltinPrismWT synth;
    ASSERT_TRUE(synth.load(BuiltinPrismWT::kPath, 0, sr));
    synth.setParameterValue(BuiltinPrismWT::P_OSCA_BANK, 0.0);
    synth.setParameterValue(BuiltinPrismWT::P_OSCA_POS, 10.0 / 15.0);
    synth.setParameterValue(BuiltinPrismWT::P_OSCA_LEVEL, 1.0);
    synth.setParameterValue(BuiltinPrismWT::P_OSCB_LEVEL, 0.0);
    synth.setParameterValue(BuiltinPrismWT::P_UNISON_VOICES, 1.0);  // 8 voices
    synth.setParameterValue(BuiltinPrismWT::P_UNISON_MODE,
                            static_cast<double>(mode) / 3.0);
    synth.setParameterValue(BuiltinPrismWT::P_UNISON_DETUNE, 0.6);
    synth.setParameterValue(BuiltinPrismWT::P_UNISON_SPREAD, 1.0);
    synth.setParameterValue(BuiltinPrismWT::P_FILT1_CUT, 1.0);
    synth.setParameterValue(BuiltinPrismWT::P_FILT2_CUT, 1.0);
    synth.setParameterValue(BuiltinPrismWT::P_ENV1_A, 0.0);
    synth.setParameterValue(BuiltinPrismWT::P_ENV1_S, 1.0);

    std::vector<float> l(kN, 0.0f), r(kN, 0.0f);
    float* outs[2] = {l.data(), r.data()};
    std::vector<MidiNoteEvent> ev = {MidiNoteEvent{0, 0, 60, 1.0f, true}};
    synth.process(nullptr, outs, kN, ctx, ev);

    double dot = 0.0, normL = 0.0, normR = 0.0;
    for (int i = 512; i < kN; ++i) {
      ASSERT_TRUE(std::isfinite(l[i]));
      ASSERT_TRUE(std::isfinite(r[i]));
      dot += l[i] * r[i];
      normL += l[i] * l[i];
      normR += r[i] * r[i];
    }
    EXPECT_GT(normL, 1.0);
    EXPECT_GT(normR, 1.0);
    double corr = dot / std::sqrt(normL * normR + 1e-12);
    EXPECT_LT(corr, 0.85) << "8-voice unison mode " << mode
                          << " must decorrelate L/R stereo channels (corr="
                          << corr << ")";
  }
}

TEST(BuiltinPrismWTTest, DualFilterRoutingSerialParallelSplit) {
  const double sr = 48000.0;
  constexpr int kN = 4096;
  HostProcessContext ctx{};
  ctx.sampleRate = sr;

  // Test Split vs Serial: Osc A = low pitch, Osc B = high pitch.
  // Filter 1 = lowpass at low cutoff, Filter 2 = highpass at high cutoff.
  // In Serial mode (LP -> HP), signal should be heavily attenuated!
  // In Split mode (OscA -> LP, OscB -> HP), both survive!
  auto runRouting = [&](int routing) {
    BuiltinPrismWT synth;
    synth.load(BuiltinPrismWT::kPath, 0, sr);
    synth.setParameterValue(BuiltinPrismWT::P_OSCA_BANK, 0.0);
    synth.setParameterValue(BuiltinPrismWT::P_OSCA_POS, 0.0);   // Sine
    synth.setParameterValue(BuiltinPrismWT::P_OSCA_OCT, 0.25);  // -1 oct
    synth.setParameterValue(BuiltinPrismWT::P_OSCA_LEVEL, 0.8);
    synth.setParameterValue(BuiltinPrismWT::P_OSCB_BANK, 0.0);
    synth.setParameterValue(BuiltinPrismWT::P_OSCB_POS, 0.0);  // Sine
    synth.setParameterValue(BuiltinPrismWT::P_OSCB_OCT, 1.0);  // +2 oct
    synth.setParameterValue(BuiltinPrismWT::P_OSCB_LEVEL, 0.8);
    synth.setParameterValue(BuiltinPrismWT::P_UNISON_VOICES, 0.0);
    synth.setParameterValue(BuiltinPrismWT::P_FILT1_TYPE, 0.0);   // LP12
    synth.setParameterValue(BuiltinPrismWT::P_FILT1_CUT, 0.30);   // ~300 Hz
    synth.setParameterValue(BuiltinPrismWT::P_FILT2_TYPE, 0.50);  // HP12
    synth.setParameterValue(BuiltinPrismWT::P_FILT2_CUT, 0.70);   // ~3 kHz
    synth.setParameterValue(BuiltinPrismWT::P_FILT_ROUTING,
                            static_cast<double>(routing) / 2.0);
    synth.setParameterValue(BuiltinPrismWT::P_ENV1_A, 0.0);
    synth.setParameterValue(BuiltinPrismWT::P_ENV1_S, 1.0);

    std::vector<float> l(kN, 0.0f), r(kN, 0.0f);
    float* outs[2] = {l.data(), r.data()};
    std::vector<MidiNoteEvent> ev = {MidiNoteEvent{0, 0, 69, 1.0f, true}};
    synth.process(nullptr, outs, kN, ctx, ev);

    double energy = 0.0;
    for (int i = 512; i < kN; ++i) energy += l[i] * l[i];
    return std::sqrt(energy / (kN - 512));
  };

  double rmsSerial = runRouting(BuiltinPrismWT::ROUTE_SERIAL);
  double rmsParallel = runRouting(BuiltinPrismWT::ROUTE_PARALLEL);
  double rmsSplit = runRouting(BuiltinPrismWT::ROUTE_SPLIT);

  EXPECT_GT(rmsParallel, rmsSerial * 2.0)
      << "Parallel LP+HP must pass much more energy than Serial LP->HP";
  EXPECT_GT(rmsSplit, rmsSerial * 2.0)
      << "Split (OscA->LP, OscB->HP) must pass much more energy than Serial";
}

TEST(BuiltinPrismWTTest, ModMatrixCustomWavetableAndStateRoundTrip) {
  const double sr = 48000.0;
  constexpr int kN = 2048;
  HostProcessContext ctx{};
  ctx.sampleRate = sr;

  BuiltinPrismWT synth;
  ASSERT_TRUE(synth.load(BuiltinPrismWT::kPath, 0, sr));

  // Load a custom 2-frame wavetable (frame 0 = pure sine, frame 1 = 3rd
  // harmonic)
  constexpr int kFrame = 2048;
  std::vector<float> custom(kFrame * 2);
  for (int i = 0; i < kFrame; ++i) {
    double ph = 2.0 * kPi * i / kFrame;
    custom[i] = static_cast<float>(std::sin(ph));
    custom[kFrame + i] = static_cast<float>(std::sin(3.0 * ph));
  }
  ASSERT_TRUE(synth.loadWavetableSamples(
      0, custom.data(), static_cast<int>(custom.size()), kFrame));

  // Route LFO1 -> Filter 1 Cutoff via Mod Matrix slot 0
  synth.setParameterValue(BuiltinPrismWT::P_FILT1_CUT, 0.35);
  synth.setParameterValue(BuiltinPrismWT::P_LFO1_RATE, 0.6);
  synth.setModSlot(0, BuiltinPrismWT::MOD_SRC_LFO1,
                   BuiltinPrismWT::MOD_DST_FILT1_CUT, 0.8f);
  synth.setParameterValue(BuiltinPrismWT::P_OSCA_POS, 0.75);

  std::vector<float> l1(kN, 0.0f), r1(kN, 0.0f);
  float* outs1[2] = {l1.data(), r1.data()};
  std::vector<MidiNoteEvent> ev = {MidiNoteEvent{0, 0, 60, 1.0f, true}};
  synth.process(nullptr, outs1, kN, ctx, ev);

  double energy = 0.0;
  for (float s : l1) energy += s * s;
  EXPECT_GT(energy, 0.1) << "Custom wavetable + mod matrix must produce audio";

  // State save / load round-trip
  std::vector<uint8_t> saved;
  ASSERT_TRUE(synth.getState(saved));
  ASSERT_GT(saved.size(), 16u);

  BuiltinPrismWT restored;
  ASSERT_TRUE(restored.load(BuiltinPrismWT::kPath, 0, sr));
  ASSERT_TRUE(restored.setState(saved));

  for (int i = 0; i < BuiltinPrismWT::kTotalParams; ++i) {
    EXPECT_NEAR(restored.getParameterValue(i), synth.getParameterValue(i), 1e-5)
        << "Param mismatch after state round-trip at index " << i;
  }

  // Verify invalid state rejected
  std::vector<uint8_t> bad = {0x01, 0x02, 0x03};
  EXPECT_FALSE(restored.setState(bad));
}

}  // namespace
}  // namespace hibiki
