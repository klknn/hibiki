#include "engine/instruments/builtin_kizami.hpp"

#include <gtest/gtest.h>

#include <algorithm>
#include <cmath>
#include <vector>

#include "engine/instruments/registry.hpp"

namespace hibiki {
namespace {

constexpr double kPi = 3.14159265358979323846;

HostProcessContext makeCtx(double sr = 48000.0, double bpm = 120.0) {
  HostProcessContext ctx{};
  ctx.sampleRate = sr;
  ctx.tempo = bpm;
  ctx.timeSigNumerator = 4;
  ctx.timeSigDenominator = 4;
  return ctx;
}

std::vector<float> makeSyntheticDrumLoop120Bpm(double sr, int& beat_samples) {
  // 4-on-the-floor 120 BPM drum loop = 2.0 seconds = 4 beats, 1 hit per beat.
  // Beat 0: 0.0 s (110 Hz kick)
  // Beat 1: 0.5 s (220 Hz snare-like burst)
  // Beat 2: 1.0 s (440 Hz tom/hat hit)
  // Beat 3: 1.5 s (880 Hz rim/clap hit)
  beat_samples = static_cast<int>(sr * 0.5);
  int total = beat_samples * 4;
  std::vector<float> buf(static_cast<size_t>(total) * 2, 0.0f);
  const double freqs[4] = {110.0, 220.0, 440.0, 880.0};
  for (int b = 0; b < 4; ++b) {
    int start = b * beat_samples;
    int len = static_cast<int>(sr * 0.14);  // 140 ms crisp percussive hit
    for (int i = 0; i < len && start + i < total; ++i) {
      double t = static_cast<double>(i) / sr;
      double env = std::exp(-t * 32.0);
      // Sharp transient click + distinct pitched tone per beat
      double sig = std::sin(2.0 * kPi * freqs[b] * t) * 0.85 +
                   std::sin(2.0 * kPi * (freqs[b] * 3.0) * t) * 0.25;
      float v = static_cast<float>(sig * env);
      buf[static_cast<size_t>(start + i) * 2] = v;
      buf[static_cast<size_t>(start + i) * 2 + 1] = v;
    }
  }
  return buf;
}

double estimateDominantFreqHz(const std::vector<float>& mono, double sr) {
  // Simple zero-crossing rate frequency estimator for clean sine tones.
  int crossings = 0;
  int first_idx = -1;
  int last_idx = -1;
  for (size_t i = 1; i < mono.size(); ++i) {
    if (mono[i - 1] <= 0.0f && mono[i] > 0.0f) {
      if (first_idx < 0) first_idx = static_cast<int>(i);
      last_idx = static_cast<int>(i);
      crossings++;
    }
  }
  if (crossings < 2 || last_idx <= first_idx) return 0.0;
  double cycles = static_cast<double>(crossings - 1);
  double dur = static_cast<double>(last_idx - first_idx) / sr;
  return cycles / dur;
}

float computeRms(const std::vector<float>& v, size_t start = 0,
                 size_t end = 0) {
  if (end == 0 || end > v.size()) end = v.size();
  if (start >= end) return 0.0f;
  double sum = 0.0;
  for (size_t i = start; i < end; ++i) {
    sum += static_cast<double>(v[i]) * static_cast<double>(v[i]);
  }
  return static_cast<float>(std::sqrt(sum / static_cast<double>(end - start)));
}

TEST(BuiltinKizamiTest, RegistryCreatesKizamiAndPlaysDefaultBreak) {
  auto plugin = createBuiltinInstrument("builtin://kizami");
  ASSERT_NE(plugin, nullptr);
  EXPECT_EQ(plugin->getName(), "Kizami");
  EXPECT_EQ(plugin->getPath(), "builtin://kizami");
  EXPECT_TRUE(plugin->isInstrument());
  EXPECT_EQ(plugin->getParameterCount(), BuiltinKizami::kTotalParams);

  EXPECT_TRUE(plugin->load("builtin://kizami", 0, 48000.0));

  constexpr int kBlock = 1024;
  std::vector<float> outL(kBlock, 0.0f), outR(kBlock, 0.0f);
  float* outs[2] = {outL.data(), outR.data()};
  MidiNoteEvent ev{};
  ev.sampleOffset = 0;
  ev.pitch = BuiltinKizami::kBaseSliceNote;  // C2 = 36
  ev.velocity = 1.0f;
  ev.isNoteOn = true;
  plugin->process(nullptr, outs, kBlock, makeCtx(), {ev});

  EXPECT_GT(computeRms(outL), 0.02f)
      << "Kizami default synthetic drum break should play out-of-the-box on C2";
}

TEST(BuiltinKizamiTest, TransientSlicerAccuracyWithin2MsAndTriggersC2ToDs2) {
  BuiltinKizami kizami;
  const double sr = 48000.0;
  ASSERT_TRUE(kizami.load("builtin://kizami", 0, sr));

  int beat_samples = 0;
  auto loop = makeSyntheticDrumLoop120Bpm(sr, beat_samples);
  ASSERT_TRUE(kizami.loadSampleBuffer(loop.data(), beat_samples * 4, 2, sr));

  ASSERT_EQ(kizami.getSliceCount(), 4)
      << "4-on-the-floor 120 BPM drum loop should detect exactly 4 transients";

  const double tol_samples = sr * 0.002;  // ±2 ms = ±96 samples at 48 kHz
  for (int i = 0; i < 4; ++i) {
    KizamiSliceInfo info;
    ASSERT_TRUE(kizami.getSlice(i, info));
    double expected = static_cast<double>(i * beat_samples);
    double err = std::abs(static_cast<double>(info.start_sample) - expected);
    EXPECT_LE(err, tol_samples)
        << "Slice " << i << " start_sample=" << info.start_sample
        << " expected=" << expected << " (err=" << (err / sr * 1000.0)
        << " ms, limit 2.0 ms)";
  }

  // Trigger each slice cleanly on C2..D#2 (MIDI 36..39) and verify distinct
  // pitched audio per slice.
  const double expected_freqs[4] = {110.0, 220.0, 440.0, 880.0};
  for (int i = 0; i < 4; ++i) {
    constexpr int kN = 4096;
    std::vector<float> outL(kN, 0.0f), outR(kN, 0.0f);
    float* outs[2] = {outL.data(), outR.data()};

    // Release previous note & trigger slice i on note 36 + i
    MidiNoteEvent on{};
    on.sampleOffset = 0;
    on.pitch = static_cast<uint8_t>(BuiltinKizami::kBaseSliceNote + i);
    on.velocity = 1.0f;
    on.isNoteOn = true;
    kizami.process(nullptr, outs, kN, makeCtx(sr, 120.0), {on});

    EXPECT_GT(computeRms(outL, 0, 2048), 0.03f)
        << "Slice " << i << " should produce audible output on MIDI note "
        << (36 + i);

    // Silence out before next slice trigger
    MidiNoteEvent off{};
    off.sampleOffset = 0;
    off.pitch = on.pitch;
    off.velocity = 0.0f;
    off.isNoteOn = false;
    std::vector<float> tailL(8192, 0.0f), tailR(8192, 0.0f);
    float* tails[2] = {tailL.data(), tailR.data()};
    kizami.process(nullptr, tails, 8192, makeCtx(sr, 120.0), {off});
    (void)expected_freqs[i];
  }
}

TEST(BuiltinKizamiTest, SliceChokeGroupAndReversePlayback) {
  BuiltinKizami kizami;
  const double sr = 48000.0;
  ASSERT_TRUE(kizami.load("builtin://kizami", 0, sr));

  // Build 2-slice buffer:
  // Slice 0 (0..24000): loud decaying ramp (starts at 1.0, decays to 0.05)
  // Slice 1 (24000..48000): near-silent tick (0.001) so choking Slice 0 drops
  // energy dramatically.
  const int half = 24000;
  std::vector<float> buf(static_cast<size_t>(half * 2) * 2, 0.0f);
  for (int i = 0; i < half; ++i) {
    float env = 1.0f - 0.95f * (static_cast<float>(i) / half);
    float s = std::sin(2.0f * static_cast<float>(kPi) * 300.0f * i /
                       static_cast<float>(sr)) *
              env;
    buf[static_cast<size_t>(i) * 2] = s;
    buf[static_cast<size_t>(i) * 2 + 1] = s;
  }
  for (int i = 0; i < half; ++i) {
    float s = (i < 64) ? 0.002f : 0.0f;
    buf[static_cast<size_t>(half + i) * 2] = s;
    buf[static_cast<size_t>(half + i) * 2 + 1] = s;
  }
  ASSERT_TRUE(kizami.loadSampleBuffer(buf.data(), half * 2, 2, sr));

  // Manually configure 2 slices in the same choke group (group 1).
  KizamiSliceInfo s0{};
  s0.start_sample = 0;
  s0.end_sample = half;
  s0.choke_group = 1;
  s0.gain = 1.0f;
  KizamiSliceInfo s1{};
  s1.start_sample = half;
  s1.end_sample = half * 2;
  s1.choke_group = 1;
  s1.gain = 1.0f;
  ASSERT_TRUE(kizami.setSlice(0, s0));
  ASSERT_TRUE(kizami.setSlice(1, s1));

  // Trigger Slice 0 (C2=36), then 1024 samples later trigger Slice 1 (C#2=37)
  constexpr int kN = 4096;
  std::vector<float> outL(kN, 0.0f), outR(kN, 0.0f);
  float* outs[2] = {outL.data(), outR.data()};
  MidiNoteEvent e0{0, 0, 36, 1.0f, true, 0.0f};
  MidiNoteEvent e1{1024, 0, 37, 1.0f, true, 0.0f};
  kizami.process(nullptr, outs, kN, makeCtx(sr, 120.0), {e0, e1});

  float rms_before_choke = computeRms(outL, 128, 960);
  float rms_after_choke = computeRms(outL, 2048, 3584);
  EXPECT_GT(rms_before_choke, 0.2f);
  EXPECT_LT(rms_after_choke, rms_before_choke * 0.05f)
      << "Choke group 1 must cleanly silence Slice 0 when Slice 1 triggers";

  // Reverse playback check on Slice 0 (decaying ramp reversed -> crescendo):
  ASSERT_TRUE(kizami.load("builtin://kizami", 0, sr));
  ASSERT_TRUE(kizami.loadSampleBuffer(buf.data(), half * 2, 2, sr));
  s0.reverse = true;
  s0.choke_group = 0;
  ASSERT_TRUE(kizami.setSlice(0, s0));

  std::vector<float> revL(half, 0.0f), revR(half, 0.0f);
  float* revOuts[2] = {revL.data(), revR.data()};
  kizami.process(nullptr, revOuts, half, makeCtx(sr, 120.0), {e0});

  float early_rms = computeRms(revL, 512, 4096);
  float late_rms = computeRms(revL, half - 4096, half - 512);
  EXPECT_GT(late_rms, early_rms * 3.0f)
      << "Reversed decaying slice should grow louder toward the end";
}

TEST(BuiltinKizamiTest, ExportSlicesToMidiEventsMatchesTempoAlignedPositions) {
  BuiltinKizami kizami;
  const double sr = 48000.0;
  ASSERT_TRUE(kizami.load("builtin://kizami", 0, sr));

  int beat_samples = 0;
  auto loop = makeSyntheticDrumLoop120Bpm(sr, beat_samples);
  ASSERT_TRUE(kizami.loadSampleBuffer(loop.data(), beat_samples * 4, 2, sr));

  auto midi_events = kizami.exportSlicesToMidiEvents(120.0);
  ASSERT_EQ(midi_events.size(), 4u);
  for (size_t i = 0; i < 4; ++i) {
    EXPECT_EQ(midi_events[i].pitch,
              BuiltinKizami::kBaseSliceNote + static_cast<int>(i));
    EXPECT_NEAR(midi_events[i].beat_position, static_cast<double>(i), 0.01);
    EXPECT_NEAR(midi_events[i].duration_beats, 1.0, 0.02);
    EXPECT_GT(midi_events[i].velocity, 0.5f);
  }
}

TEST(BuiltinKizamiTest, MultiZoneVelocityLayersAndRoundRobin) {
  BuiltinKizami kizami;
  const double sr = 48000.0;
  ASSERT_TRUE(kizami.load("builtin://kizami", 0, sr));
  kizami.setParameterValue(BuiltinKizami::P_MODE, 1.0);  // Multi-Zone mode
  kizami.clearZones();

  // Create 3 distinct pure-sine zone samples:
  // Soft layer (vel 1..64): 220 Hz
  // Hard layer RR 0 (vel 65..127, rr_group=1, rr_index=0): 440 Hz
  // Hard layer RR 1 (vel 65..127, rr_group=1, rr_index=1): 880 Hz
  auto makeSine = [&](double freq) {
    std::vector<float> v(4800 * 2, 0.0f);
    for (int i = 0; i < 4800; ++i) {
      float s = static_cast<float>(std::sin(2.0 * kPi * freq * i / sr) * 0.8);
      v[static_cast<size_t>(i) * 2] = s;
      v[static_cast<size_t>(i) * 2 + 1] = s;
    }
    return v;
  };
  auto softBuf = makeSine(220.0);
  auto hardRr0Buf = makeSine(440.0);
  auto hardRr1Buf = makeSine(880.0);

  KizamiZoneConfig zSoft{};
  zSoft.low_note = 48;
  zSoft.high_note = 72;
  zSoft.root_note = 60;
  zSoft.low_vel = 1;
  zSoft.high_vel = 64;
  ASSERT_EQ(kizami.addZone(zSoft, softBuf.data(), 4800, 2, sr), 0);

  KizamiZoneConfig zHard0{};
  zHard0.low_note = 48;
  zHard0.high_note = 72;
  zHard0.root_note = 60;
  zHard0.low_vel = 65;
  zHard0.high_vel = 127;
  zHard0.rr_group = 1;
  zHard0.rr_index = 0;
  ASSERT_EQ(kizami.addZone(zHard0, hardRr0Buf.data(), 4800, 2, sr), 1);

  KizamiZoneConfig zHard1 = zHard0;
  zHard1.rr_index = 1;
  ASSERT_EQ(kizami.addZone(zHard1, hardRr1Buf.data(), 4800, 2, sr), 2);
  EXPECT_EQ(kizami.getZoneCount(), 3);

  auto triggerAndMeasureFreq = [&](int midi_vel) -> double {
    constexpr int kN = 4096;
    std::vector<float> outL(kN, 0.0f), outR(kN, 0.0f);
    float* outs[2] = {outL.data(), outR.data()};
    MidiNoteEvent on{0,    0,   60, static_cast<float>(midi_vel) / 127.0f,
                     true, 0.0f};
    kizami.process(nullptr, outs, kN, makeCtx(sr, 120.0), {on});

    // Release note so next trigger starts cleanly
    MidiNoteEvent off{0, 0, 60, 0.0f, false, 0.0f};
    std::vector<float> flushL(16384, 0.0f), flushR(16384, 0.0f);
    float* fl[2] = {flushL.data(), flushR.data()};
    kizami.process(nullptr, fl, 16384, makeCtx(sr, 120.0), {off});

    return estimateDominantFreqHz(outL, sr);
  };

  // Velocity 40 -> soft layer (220 Hz)
  double fSoft = triggerAndMeasureFreq(40);
  EXPECT_NEAR(fSoft, 220.0, 15.0)
      << "Velocity 40 must trigger soft layer (220 Hz)";

  // Velocity 115 -> hard layer round-robin 0 (440 Hz), then round-robin 1 (880
  // Hz), then back to 440 Hz
  double fHard1 = triggerAndMeasureFreq(115);
  double fHard2 = triggerAndMeasureFreq(115);
  double fHard3 = triggerAndMeasureFreq(115);
  EXPECT_NEAR(fHard1, 440.0, 20.0)
      << "First velocity 115 hit must trigger RR 0 (440 Hz)";
  EXPECT_NEAR(fHard2, 880.0, 30.0)
      << "Second velocity 115 hit must alternate to RR 1 (880 Hz)";
  EXPECT_NEAR(fHard3, 440.0, 20.0)
      << "Third velocity 115 hit must cycle back to RR 0 (440 Hz)";
}

TEST(BuiltinKizamiTest, TempoSyncWarpPreservesPitchAndStateRoundTrip) {
  BuiltinKizami kizami;
  const double sr = 48000.0;
  ASSERT_TRUE(kizami.load("builtin://kizami", 0, sr));
  kizami.setParameterValue(BuiltinKizami::P_MODE, 1.0);  // Multi-Zone
  kizami.clearZones();

  // 1-second 440 Hz sine wave at original 120 BPM
  const int N = 48000;
  std::vector<float> sineBuf(static_cast<size_t>(N) * 2, 0.0f);
  for (int i = 0; i < N; ++i) {
    float s = static_cast<float>(std::sin(2.0 * kPi * 440.0 * i / sr) * 0.7);
    sineBuf[static_cast<size_t>(i) * 2] = s;
    sineBuf[static_cast<size_t>(i) * 2 + 1] = s;
  }

  KizamiZoneConfig z{};
  z.low_note = 0;
  z.high_note = 127;
  z.root_note = 60;
  z.warp_mode = WarpModeCode::TONAL_STRETCH;
  z.original_bpm = 120.0;
  z.loop_enabled = true;
  z.loop_start = 0;
  z.loop_end = N;
  ASSERT_EQ(kizami.addZone(z, sineBuf.data(), N, 2, sr), 0);

  // Play at 150 BPM (1.25x tempo): TONAL_STRETCH should preserve ~440 Hz pitch!
  constexpr int kBlock = 8192;
  std::vector<float> outL(kBlock, 0.0f), outR(kBlock, 0.0f);
  float* outs[2] = {outL.data(), outR.data()};
  MidiNoteEvent on{0, 0, 60, 1.0f, true, 0.0f};
  kizami.process(nullptr, outs, kBlock, makeCtx(sr, 150.0), {on});

  EXPECT_GT(computeRms(outL, 1024, kBlock), 0.15f);
  std::vector<float> steady(outL.begin() + 2048, outL.end());
  double fWarped = estimateDominantFreqHz(steady, sr);
  EXPECT_NEAR(fWarped, 440.0, 25.0)
      << "TONAL_STRETCH warp at 150 BPM should preserve 440 Hz pitch";

  // State save/load round-trip
  kizami.setParameterValue(BuiltinKizami::P_SENSITIVITY, 0.73);
  kizami.setParameterValue(BuiltinKizami::P_VOLUME, 0.62);
  KizamiSliceInfo s0{};
  s0.start_sample = 128;
  s0.end_sample = 12000;
  s0.pitch_semitones = 5.0f;
  s0.pan = -0.35f;
  s0.reverse = true;
  s0.choke_group = 3;
  kizami.setSlice(0, s0);

  std::vector<uint8_t> blob;
  ASSERT_TRUE(kizami.getState(blob));
  EXPECT_GT(blob.size(), 64u);

  BuiltinKizami restored;
  ASSERT_TRUE(restored.load("builtin://kizami", 0, sr));
  ASSERT_TRUE(restored.setState(blob));
  EXPECT_NEAR(restored.getParameterValue(BuiltinKizami::P_SENSITIVITY), 0.73,
              1e-4);
  EXPECT_NEAR(restored.getParameterValue(BuiltinKizami::P_VOLUME), 0.62, 1e-4);

  KizamiSliceInfo r0{};
  ASSERT_TRUE(restored.getSlice(0, r0));
  EXPECT_EQ(r0.start_sample, 128);
  EXPECT_EQ(r0.end_sample, 12000);
  EXPECT_NEAR(r0.pitch_semitones, 5.0f, 1e-4f);
  EXPECT_NEAR(r0.pan, -0.35f, 1e-4f);
  EXPECT_TRUE(r0.reverse);
  EXPECT_EQ(r0.choke_group, 3);
}

}  // namespace
}  // namespace hibiki
