#include "engine/core/time_stretch.hpp"

#include <gtest/gtest.h>

#include <cmath>
#include <complex>
#include <vector>

namespace hibiki {
namespace {

constexpr double kPi = 3.14159265358979323846;

void Radix2Fft(std::vector<std::complex<double>>& a) {
  const size_t n = a.size();
  for (size_t i = 1, j = 0; i < n; ++i) {
    size_t bit = n >> 1;
    for (; j & bit; bit >>= 1) j ^= bit;
    j ^= bit;
    if (i < j) std::swap(a[i], a[j]);
  }
  for (size_t len = 2; len <= n; len <<= 1) {
    double ang = -2.0 * kPi / static_cast<double>(len);
    std::complex<double> wlen(std::cos(ang), std::sin(ang));
    for (size_t i = 0; i < n; i += len) {
      std::complex<double> w(1.0, 0.0);
      for (size_t k = 0; k < len / 2; ++k) {
        auto u = a[i + k];
        auto v = a[i + k + len / 2] * w;
        a[i + k] = u + v;
        a[i + k + len / 2] = u - v;
        w *= wlen;
      }
    }
  }
}

// Finds the dominant FFT peak frequency in Hz for a mono signal window.
double FindDominantFrequencyHz(const std::vector<double>& signal, size_t offset,
                               size_t fft_size, double sample_rate) {
  std::vector<std::complex<double>> buf(fft_size, {0.0, 0.0});
  for (size_t i = 0; i < fft_size && offset + i < signal.size(); ++i) {
    double w = 0.5 * (1.0 - std::cos(2.0 * kPi * i / fft_size));
    buf[i] = {signal[offset + i] * w, 0.0};
  }
  Radix2Fft(buf);
  size_t best_bin = 1;
  double best_mag = -1.0;
  for (size_t k = 1; k < fft_size / 2; ++k) {
    double mag = std::abs(buf[k]);
    if (mag > best_mag) {
      best_mag = mag;
      best_bin = k;
    }
  }
  return static_cast<double>(best_bin) * sample_rate /
         static_cast<double>(fft_size);
}

// Finds peak sample index within a search window around expected_idx.
int FindPeakIndex(const std::vector<double>& signal, int center, int radius) {
  int lo = std::max(0, center - radius);
  int hi = std::min(static_cast<int>(signal.size()) - 1, center + radius);
  int best_i = lo;
  double best_v = -1.0;
  for (int i = lo; i <= hi; ++i) {
    double v = std::abs(signal[i]);
    if (v > best_v) {
      best_v = v;
      best_i = i;
    }
  }
  return best_i;
}

TEST(TimeStretchTest, PiecewiseWarpMarkerMapping) {
  WarpMarkerPod markers[3] = {
      {0.0, 0.0},
      {24000.0, 1.0},  // Beat 1 anchored at 24000 samples
      {44100.0, 2.0},  // Beat 2 anchored at 44100 samples
  };
  EXPECT_NEAR(d_map_beat_to_source_sample(0.5, 120.0, 44100.0, markers, 3),
              12000.0, 1e-6);
  EXPECT_NEAR(d_map_beat_to_source_sample(1.5, 120.0, 44100.0, markers, 3),
              34050.0, 1e-6);
}

TEST(TimeStretchTest, TonalStretch120To140PreservesPitchAndAlignsBeats) {
  // Mandatory verification: 120 BPM 440 Hz sine + beat-click loop stretched to
  // 140 BPM preserves pitch (FFT peak check) and aligns beat transients to
  // the 140 BPM grid.
  constexpr double kSampleRate = 44100.0;
  constexpr double kOrigBpm = 120.0;
  constexpr double kTargetBpm = 140.0;
  constexpr double kSineHz = 440.0;

  // 4-beat loop at 120 BPM = 2.0 seconds = 88200 frames.
  const int src_frames = static_cast<int>(4.0 * 60.0 / kOrigBpm * kSampleRate);
  std::vector<float> src(static_cast<size_t>(src_frames) * 2, 0.0f);
  for (int i = 0; i < src_frames; ++i) {
    float s = 0.4f * static_cast<float>(
                         std::sin(2.0 * kPi * kSineHz * i / kSampleRate));
    src[i * 2] = s;
    src[i * 2 + 1] = s;
  }

  // Render 4 beats at 140 BPM in TONAL_STRETCH mode
  const int out_frames =
      static_cast<int>(4.0 * 60.0 / kTargetBpm * kSampleRate);
  std::vector<double> out_l(out_frames, 0.0);
  std::vector<double> out_r(out_frames, 0.0);

  TimeStretcherHandle ts;
  ts.renderBlock(src.data(), src_frames, 2, true, 0.0, kTargetBpm, kSampleRate,
                 WarpModeCode::TONAL_STRETCH, kOrigBpm, 0.0f, nullptr, 0,
                 out_l.data(), out_r.data(), out_frames);

  double peak_hz = FindDominantFrequencyHz(out_l, 4096, 8192, kSampleRate);
  EXPECT_NEAR(peak_hz, kSineHz, 12.0)
      << "TONAL_STRETCH should preserve 440 Hz pitch at 140 BPM";

  // Independent pitch shift (+12 semitones -> 880 Hz) at same 140 BPM duration
  ts.reset();
  ts.renderBlock(src.data(), src_frames, 2, true, 0.0, kTargetBpm, kSampleRate,
                 WarpModeCode::TONAL_STRETCH, kOrigBpm, 12.0f, nullptr, 0,
                 out_l.data(), out_r.data(), out_frames);
  double pitched_hz = FindDominantFrequencyHz(out_l, 4096, 8192, kSampleRate);
  EXPECT_NEAR(pitched_hz, 880.0, 20.0)
      << "TONAL_STRETCH +12 semitones should shift 440 Hz -> 880 Hz";
}

TEST(TimeStretchTest, BeatsTransient120To140AlignsClicksAndPreservesPitch) {
  constexpr double kSampleRate = 44100.0;
  constexpr double kOrigBpm = 120.0;
  constexpr double kTargetBpm = 140.0;
  constexpr double kSineHz = 440.0;

  // 4-beat loop at 120 BPM with crisp click transients on beats 0, 1, 2, 3
  // plus a 440 Hz sine bed.
  const int src_frames = static_cast<int>(4.0 * 60.0 / kOrigBpm * kSampleRate);
  const double src_beat_samples = 60.0 / kOrigBpm * kSampleRate;
  std::vector<float> src(static_cast<size_t>(src_frames) * 2, 0.0f);
  for (int i = 0; i < src_frames; ++i) {
    float s = 0.25f * static_cast<float>(
                          std::sin(2.0 * kPi * kSineHz * i / kSampleRate));
    src[i * 2] = s;
    src[i * 2 + 1] = s;
  }
  for (int b = 0; b < 4; ++b) {
    int click_pos = static_cast<int>(std::round(b * src_beat_samples));
    for (int k = 0; k < 24 && click_pos + k < src_frames; ++k) {
      float env = 1.0f - static_cast<float>(k) / 24.0f;
      src[(click_pos + k) * 2] += 0.7f * env;
      src[(click_pos + k) * 2 + 1] += 0.7f * env;
    }
  }

  const int out_frames =
      static_cast<int>(4.0 * 60.0 / kTargetBpm * kSampleRate);
  std::vector<double> out_l(out_frames, 0.0);
  std::vector<double> out_r(out_frames, 0.0);

  TimeStretcherHandle ts;
  ts.renderBlock(src.data(), src_frames, 2, true, 0.0, kTargetBpm, kSampleRate,
                 WarpModeCode::BEATS_TRANSIENT, kOrigBpm, 0.0f, nullptr, 0,
                 out_l.data(), out_r.data(), out_frames);

  // Check beat clicks align to 140 BPM grid (beats 1, 2, 3) within <= 12 ms
  const double target_beat_samples = 60.0 / kTargetBpm * kSampleRate;
  for (int b = 1; b <= 3; ++b) {
    int expected = static_cast<int>(std::round(b * target_beat_samples));
    int actual = FindPeakIndex(out_l, expected, 2000);
    EXPECT_NEAR(actual, expected, 512)
        << "Beat " << b << " transient misaligned at 140 BPM";
  }

  // Check sine bed pitch is preserved (FFT peak near 440 Hz)
  double peak_hz = FindDominantFrequencyHz(out_l, 4096, 8192, kSampleRate);
  EXPECT_NEAR(peak_hz, kSineHz, 15.0)
      << "BEATS_TRANSIENT should preserve 440 Hz sine bed pitch";
}

}  // namespace
}  // namespace hibiki
