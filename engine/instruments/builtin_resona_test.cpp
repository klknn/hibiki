#include "engine/instruments/builtin_resona.hpp"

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

/// Computes DFT magnitude at a given frequency (Hann-windowed) for precise
/// pitch / partial peak estimation.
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

/// Finds the peak frequency in [min_hz, max_hz] using coarse + fine DFT scan.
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
  // Fine scan ±2.5 Hz in 0.1 Hz steps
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
TEST(BuiltinResonaTest, RegistryCreatesResona) {
  auto plugin = createBuiltinInstrument(BuiltinResona::kPath);
  ASSERT_NE(plugin, nullptr);
  EXPECT_EQ(plugin->getName(), "Resona");
  EXPECT_TRUE(plugin->isInstrument());
}

// 2. Mandatory FFT Pitch Accuracy Test: MIDI A4 (69) fundamental matches 440 Hz
//    within < 5 cents in BOTH String (Karplus-Strong) and Modal modes.
TEST(BuiltinResonaTest, PitchAccuracyA4StringAndModal) {
  for (int mode = 0; mode < 2; ++mode) {
    BuiltinResona resona;
    ASSERT_TRUE(resona.load(BuiltinResona::kPath, 0, kSampleRate));
    resona.setParameterValue(BuiltinResona::P_RESONATOR_MODE,
                             static_cast<double>(mode));
    resona.setParameterValue(BuiltinResona::P_EXCITER_TYPE,
                             1.0 / 3.0);  // Pick
    resona.setParameterValue(BuiltinResona::P_DECAY, 0.8);
    resona.setParameterValue(BuiltinResona::P_DAMPING, 0.2);
    resona.setParameterValue(BuiltinResona::P_INHARMONICITY, 0.0);

    constexpr int kTotal = 8192;
    std::vector<float> out_l(kTotal, 0.0f), out_r(kTotal, 0.0f);
    float* out_ptrs[2] = {out_l.data(), out_r.data()};

    MidiNoteEvent note_on{};
    note_on.sampleOffset = 0;
    note_on.pitch = 69;  // A4 = 440 Hz
    note_on.velocity = 1.0f;
    note_on.isNoteOn = true;

    resona.process(nullptr, out_ptrs, kTotal, makeContext(), {note_on});

    double peak_hz =
        findPeakFreqHz(out_l, 1024, 4096, 380.0, 500.0, kSampleRate);
    double cents_err = std::fabs(1200.0 * std::log2(peak_hz / 440.0));
    EXPECT_LT(cents_err, 5.0) << "Mode " << mode << " peaked at " << peak_hz
                              << " Hz (" << cents_err << " cents error)";
  }
}

// 3. All 4 Exciter Types produce distinct expected envelopes/spectra
TEST(BuiltinResonaTest, AllFourExcitersProduceExpectedBehavior) {
  constexpr int kTotal = 16384;
  double tail_rms[4] = {};
  double early_peak[4] = {};

  for (int exc = 0; exc < 4; ++exc) {
    BuiltinResona resona;
    ASSERT_TRUE(resona.load(BuiltinResona::kPath, 0, kSampleRate));
    resona.setParameterValue(BuiltinResona::P_RESONATOR_MODE, 0.0);  // String
    resona.setParameterValue(BuiltinResona::P_EXCITER_TYPE,
                             static_cast<double>(exc) / 3.0);
    resona.setParameterValue(BuiltinResona::P_DECAY, 0.4);
    resona.setParameterValue(BuiltinResona::P_DAMPING, 0.4);

    std::vector<float> out_l(kTotal, 0.0f), out_r(kTotal, 0.0f);
    float* out_ptrs[2] = {out_l.data(), out_r.data()};

    MidiNoteEvent note_on{};
    note_on.sampleOffset = 0;
    note_on.pitch = 60;
    note_on.velocity = 0.9f;
    note_on.isNoteOn = true;
    resona.process(nullptr, out_ptrs, kTotal, makeContext(), {note_on});

    for (int i = 0; i < 4096; ++i) {
      early_peak[exc] =
          std::max(early_peak[exc], static_cast<double>(std::fabs(out_l[i])));
    }
    double sum_sq = 0.0;
    for (int i = 12288; i < kTotal; ++i) {
      sum_sq += static_cast<double>(out_l[i]) * out_l[i];
    }
    tail_rms[exc] = std::sqrt(sum_sq / (kTotal - 12288));
    EXPECT_GT(early_peak[exc], 0.01)
        << "Exciter " << exc << " produced silence";
  }

  // Bow (exciter 3) continuously excites while note is held, so its sustained
  // tail energy should be clearly higher than a decaying Pick impulse.
  EXPECT_GT(tail_rms[3], tail_rms[1] * 1.2);
}

// 4. Inharmonicity shifts upper modal ratios upward
TEST(BuiltinResonaTest, InharmonicityShiftsUpperModalRatios) {
  auto measureSecondPartial = [](double inharm) {
    BuiltinResona resona;
    resona.load(BuiltinResona::kPath, 0, kSampleRate);
    resona.setParameterValue(BuiltinResona::P_RESONATOR_MODE, 1.0);  // Modal
    resona.setParameterValue(BuiltinResona::P_EXCITER_TYPE, 1.0 / 3.0);
    resona.setParameterValue(BuiltinResona::P_MATERIAL, 0.0);  // Harmonic base
    resona.setParameterValue(BuiltinResona::P_INHARMONICITY, inharm);
    resona.setParameterValue(BuiltinResona::P_DECAY, 0.8);
    resona.setParameterValue(BuiltinResona::P_DAMPING, 0.1);

    constexpr int kTotal = 8192;
    std::vector<float> out_l(kTotal, 0.0f), out_r(kTotal, 0.0f);
    float* out_ptrs[2] = {out_l.data(), out_r.data()};

    MidiNoteEvent note_on{};
    note_on.sampleOffset = 0;
    note_on.pitch = 69;  // 440 Hz -> 2nd harmonic = 880 Hz when inharm=0
    note_on.velocity = 1.0f;
    note_on.isNoteOn = true;
    resona.process(nullptr, out_ptrs, kTotal, makeContext(), {note_on});

    return findPeakFreqHz(out_l, 512, 4096, 800.0, 1200.0, kSampleRate);
  };

  double f2_harm = measureSecondPartial(0.0);
  double f2_inharm = measureSecondPartial(1.0);
  EXPECT_NEAR(f2_harm, 880.0, 10.0);
  EXPECT_GT(f2_inharm, f2_harm + 25.0);
}

// 5. State Round-Trip
TEST(BuiltinResonaTest, StateRoundTrip) {
  BuiltinResona resona;
  ASSERT_TRUE(resona.load(BuiltinResona::kPath, 0, kSampleRate));
  resona.setParameterValue(BuiltinResona::P_RESONATOR_MODE, 1.0);
  resona.setParameterValue(BuiltinResona::P_EXCITER_TYPE, 2.0 / 3.0);
  resona.setParameterValue(BuiltinResona::P_INHARMONICITY, 0.73);
  resona.setParameterValue(BuiltinResona::P_DECAY, 0.42);

  std::vector<uint8_t> state;
  ASSERT_TRUE(resona.getState(state));

  BuiltinResona restored;
  ASSERT_TRUE(restored.load(BuiltinResona::kPath, 0, kSampleRate));
  ASSERT_TRUE(restored.setState(state));
  EXPECT_NEAR(restored.getParameterValue(BuiltinResona::P_RESONATOR_MODE), 1.0,
              1e-5);
  EXPECT_NEAR(restored.getParameterValue(BuiltinResona::P_EXCITER_TYPE),
              2.0 / 3.0, 1e-5);
  EXPECT_NEAR(restored.getParameterValue(BuiltinResona::P_INHARMONICITY), 0.73,
              1e-5);
  EXPECT_NEAR(restored.getParameterValue(BuiltinResona::P_DECAY), 0.42, 1e-5);
}

}  // namespace
}  // namespace hibiki
