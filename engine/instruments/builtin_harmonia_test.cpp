#include "engine/instruments/builtin_harmonia.hpp"

#include <gtest/gtest.h>

#include <algorithm>
#include <cmath>
#include <vector>

#include "engine/instruments/registry.hpp"

namespace hibiki {
namespace {

constexpr double kSampleRate = 48000.0;
constexpr double kPi = 3.14159265358979323846;

HostProcessContext makeContext(int64_t time_samples = 0) {
  HostProcessContext ctx{};
  ctx.sampleRate = kSampleRate;
  ctx.tempo = 120.0;
  ctx.timeSigNumerator = 4;
  ctx.timeSigDenominator = 4;
  ctx.continuousTimeSamples = time_samples;
  ctx.projectTimeMusic = static_cast<double>(time_samples) / kSampleRate * 2.0;
  return ctx;
}

double dftMagnitudeAtHz(const std::vector<float>& x, int start, int len,
                        double freq_hz, double sr) {
  double re = 0.0, im = 0.0;
  const double w = 2.0 * kPi * freq_hz / sr;
  for (int i = 0; i < len; ++i) {
    double win = 0.5 - 0.5 * std::cos(2.0 * kPi * i / (len - 1));
    double v = static_cast<double>(x[start + i]) * win;
    re += v * std::cos(w * i);
    im -= v * std::sin(w * i);
  }
  return std::sqrt(re * re + im * im) * 2.0 / len;
}

double findPeakFreqHz(const std::vector<float>& x, int start, int len,
                      double min_hz, double max_hz, double sr) {
  double best_hz = min_hz;
  double best_mag = -1.0;
  for (double f = min_hz; f <= max_hz; f += 2.0) {
    double m = dftMagnitudeAtHz(x, start, len, f, sr);
    if (m > best_mag) {
      best_mag = m;
      best_hz = f;
    }
  }
  double f0 = std::max(min_hz, best_hz - 2.5);
  double f1 = std::min(max_hz, best_hz + 2.5);
  for (double f = f0; f <= f1; f += 0.1) {
    double m = dftMagnitudeAtHz(x, start, len, f, sr);
    if (m > best_mag) {
      best_mag = m;
      best_hz = f;
    }
  }
  return best_hz;
}

// 1. Registry check
TEST(BuiltinHarmoniaTest, RegistryCreatesHarmonia) {
  auto plugin = createBuiltinInstrument(BuiltinHarmonia::kPath);
  ASSERT_NE(plugin, nullptr);
  EXPECT_EQ(plugin->getName(), "Harmonia");
  EXPECT_TRUE(plugin->isInstrument());
}

// 2. Partial Spectrum FFT Check: fundamental + harmonics at exact multiples
TEST(BuiltinHarmoniaTest, HarmonicPartialsAtExactMultiples) {
  BuiltinHarmonia harmonia;
  ASSERT_TRUE(harmonia.load(BuiltinHarmonia::kPath, 0, kSampleRate));
  harmonia.setParameterValue(BuiltinHarmonia::P_FILTER_CUTOFF, 1.0);
  harmonia.setParameterValue(BuiltinHarmonia::P_PRISM, 0.5);  // 0 shift
  harmonia.setParameterValue(BuiltinHarmonia::P_STEREO_SPREAD, 0.0);

  constexpr int kTotal = 8192;
  std::vector<float> out_l(kTotal, 0.0f), out_r(kTotal, 0.0f);
  float* out_ptrs[2] = {out_l.data(), out_r.data()};

  MidiNoteEvent note_on{};
  note_on.sampleOffset = 0;
  note_on.pitch = 69;  // A4 = 440 Hz
  note_on.velocity = 1.0f;
  note_on.isNoteOn = true;
  harmonia.process(nullptr, out_ptrs, kTotal, makeContext(), {note_on});

  // Check fundamental (440 Hz), 2nd (880 Hz), and 3rd (1320 Hz) harmonics
  double f1 = findPeakFreqHz(out_l, 2048, 4096, 410.0, 470.0, kSampleRate);
  double f2 = findPeakFreqHz(out_l, 2048, 4096, 850.0, 910.0, kSampleRate);
  double f3 = findPeakFreqHz(out_l, 2048, 4096, 1290.0, 1350.0, kSampleRate);

  EXPECT_NEAR(f1, 440.0, 1.5);
  EXPECT_NEAR(f2, 880.0, 2.0);
  EXPECT_NEAR(f3, 1320.0, 2.5);

  double m1 = dftMagnitudeAtHz(out_l, 2048, 4096, 440.0, kSampleRate);
  double m2 = dftMagnitudeAtHz(out_l, 2048, 4096, 880.0, kSampleRate);
  double m3 = dftMagnitudeAtHz(out_l, 2048, 4096, 1320.0, kSampleRate);
  EXPECT_GT(m1, 0.05);
  EXPECT_GT(m2, 0.02);
  EXPECT_GT(m3, 0.01);
}

// 3. Prism shifts upper partials inharmonically while keeping fundamental
// locked
TEST(BuiltinHarmoniaTest, PrismShiftsUpperPartials) {
  BuiltinHarmonia harmonia;
  ASSERT_TRUE(harmonia.load(BuiltinHarmonia::kPath, 0, kSampleRate));
  harmonia.setParameterValue(BuiltinHarmonia::P_FILTER_CUTOFF, 1.0);
  harmonia.setParameterValue(BuiltinHarmonia::P_PRISM, 1.0);  // +max stretch
  harmonia.setParameterValue(BuiltinHarmonia::P_STEREO_SPREAD, 0.0);

  constexpr int kTotal = 8192;
  std::vector<float> out_l(kTotal, 0.0f), out_r(kTotal, 0.0f);
  float* out_ptrs[2] = {out_l.data(), out_r.data()};

  MidiNoteEvent note_on{};
  note_on.sampleOffset = 0;
  note_on.pitch = 69;  // 440 Hz
  note_on.velocity = 1.0f;
  note_on.isNoteOn = true;
  harmonia.process(nullptr, out_ptrs, kTotal, makeContext(), {note_on});

  double f1 = findPeakFreqHz(out_l, 2048, 4096, 410.0, 470.0, kSampleRate);
  double f2 = findPeakFreqHz(out_l, 2048, 4096, 850.0, 1250.0, kSampleRate);

  EXPECT_NEAR(f1, 440.0, 2.0);
  EXPECT_GT(f2, 950.0);  // Shifted clearly above harmonic 880 Hz
}

// 4. Spectral Filter attenuates high partials
TEST(BuiltinHarmoniaTest, SpectralFilterAttenuatesHighPartials) {
  auto measureHighRatio = [](double cutoff_norm) {
    BuiltinHarmonia harmonia;
    harmonia.load(BuiltinHarmonia::kPath, 0, kSampleRate);
    harmonia.setParameterValue(BuiltinHarmonia::P_FILTER_CUTOFF, cutoff_norm);
    harmonia.setParameterValue(BuiltinHarmonia::P_FILTER_SLOPE, 0.8);
    harmonia.setParameterValue(BuiltinHarmonia::P_STEREO_SPREAD, 0.0);

    constexpr int kTotal = 8192;
    std::vector<float> out_l(kTotal, 0.0f), out_r(kTotal, 0.0f);
    float* out_ptrs[2] = {out_l.data(), out_r.data()};

    MidiNoteEvent note_on{};
    note_on.sampleOffset = 0;
    note_on.pitch = 69;  // 440 Hz
    note_on.velocity = 1.0f;
    note_on.isNoteOn = true;
    harmonia.process(nullptr, out_ptrs, kTotal, makeContext(), {note_on});

    double m1 = dftMagnitudeAtHz(out_l, 2048, 4096, 440.0, kSampleRate);
    double m8 = dftMagnitudeAtHz(out_l, 2048, 4096, 440.0 * 8.0, kSampleRate);
    return m8 / (m1 + 1e-9);
  };

  double ratio_open = measureHighRatio(1.0);
  double ratio_closed = measureHighRatio(0.45);  // ~500-600 Hz cutoff
  EXPECT_GT(ratio_open, 0.05);
  EXPECT_LT(ratio_closed, ratio_open * 0.2);
}

// 5. Offline FFT analyzeSampleToPartials resynthesizes a 2-sine input
// accurately
TEST(BuiltinHarmoniaTest, AnalyzeSampleToPartialsResynthesizesTwoSines) {
  constexpr int kAnaLen = 4096;
  std::vector<float> sample(kAnaLen);
  const double f0 = 440.0;
  for (int i = 0; i < kAnaLen; ++i) {
    double t = static_cast<double>(i) / kSampleRate;
    // Fundamental (1x) + 3rd harmonic (3x, 0.5 amp), zero 2nd & 4th harmonics
    sample[i] = static_cast<float>(std::sin(2.0 * kPi * f0 * t) +
                                   0.5 * std::sin(2.0 * kPi * (3.0 * f0) * t));
  }

  BuiltinHarmonia harmonia;
  ASSERT_TRUE(harmonia.load(BuiltinHarmonia::kPath, 0, kSampleRate));
  ASSERT_TRUE(
      harmonia.analyzeSampleToPartials(sample.data(), kAnaLen, kSampleRate));

  auto partials = harmonia.getPartialAmplitudes();
  ASSERT_EQ(partials.size(),
            static_cast<size_t>(BuiltinHarmonia::kNumPartials));
  EXPECT_GT(partials[0], 0.8f);          // 1st harmonic ~1.0
  EXPECT_LT(partials[1], 0.08f);         // 2nd harmonic ~0.0
  EXPECT_NEAR(partials[2], 0.5f, 0.1f);  // 3rd harmonic ~0.5
  EXPECT_LT(partials[3], 0.08f);         // 4th harmonic ~0.0

  // Resynthesize A4 and verify output spectrum matches 1st + 3rd harmonics
  harmonia.setParameterValue(BuiltinHarmonia::P_FILTER_CUTOFF, 1.0);
  harmonia.setParameterValue(BuiltinHarmonia::P_STEREO_SPREAD, 0.0);

  constexpr int kTotal = 8192;
  std::vector<float> out_l(kTotal, 0.0f), out_r(kTotal, 0.0f);
  float* out_ptrs[2] = {out_l.data(), out_r.data()};

  MidiNoteEvent note_on{};
  note_on.sampleOffset = 0;
  note_on.pitch = 69;
  note_on.velocity = 1.0f;
  note_on.isNoteOn = true;
  harmonia.process(nullptr, out_ptrs, kTotal, makeContext(), {note_on});

  double m1 = dftMagnitudeAtHz(out_l, 2048, 4096, 440.0, kSampleRate);
  double m2 = dftMagnitudeAtHz(out_l, 2048, 4096, 880.0, kSampleRate);
  double m3 = dftMagnitudeAtHz(out_l, 2048, 4096, 1320.0, kSampleRate);
  EXPECT_GT(m1, 0.1);
  EXPECT_GT(m3, m1 * 0.35);
  EXPECT_LT(m2, m1 * 0.1);
}

// 6. State Round-Trip
TEST(BuiltinHarmoniaTest, StateRoundTrip) {
  BuiltinHarmonia harmonia;
  ASSERT_TRUE(harmonia.load(BuiltinHarmonia::kPath, 0, kSampleRate));
  harmonia.setParameterValue(BuiltinHarmonia::P_PRISM, 0.82);
  harmonia.setParameterValue(BuiltinHarmonia::P_FILTER_CUTOFF, 0.61);
  harmonia.setParameterValue(BuiltinHarmonia::P_BLUR_ATTACK, 0.44);

  std::vector<float> custom_p(BuiltinHarmonia::kNumPartials, 0.0f);
  custom_p[0] = 1.0f;
  custom_p[4] = 0.77f;
  harmonia.setPartialAmplitudes(custom_p.data(),
                                static_cast<int>(custom_p.size()));

  std::vector<uint8_t> state;
  ASSERT_TRUE(harmonia.getState(state));

  BuiltinHarmonia restored;
  ASSERT_TRUE(restored.load(BuiltinHarmonia::kPath, 0, kSampleRate));
  ASSERT_TRUE(restored.setState(state));

  EXPECT_NEAR(restored.getParameterValue(BuiltinHarmonia::P_PRISM), 0.82, 1e-5);
  EXPECT_NEAR(restored.getParameterValue(BuiltinHarmonia::P_FILTER_CUTOFF),
              0.61, 1e-5);
  EXPECT_NEAR(restored.getParameterValue(BuiltinHarmonia::P_BLUR_ATTACK), 0.44,
              1e-5);
  auto rp = restored.getPartialAmplitudes();
  ASSERT_EQ(rp.size(), static_cast<size_t>(BuiltinHarmonia::kNumPartials));
  EXPECT_NEAR(rp[0], 1.0f, 1e-5f);
  EXPECT_NEAR(rp[4], 0.77f, 1e-5f);
}

}  // namespace
}  // namespace hibiki
