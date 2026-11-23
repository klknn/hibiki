#include "engine/core/tempo_sequence.hpp"

#include <gtest/gtest.h>

#include <cmath>
#include <type_traits>

#include "engine/core/project.hpp"

namespace hibiki {
namespace {

TEST(TempoSequenceTest, StrongTimeTypesAreDistinct) {
  static_assert(!std::is_convertible_v<BeatPos, SamplePos>);
  static_assert(!std::is_convertible_v<BeatPos, Seconds>);
  static_assert(!std::is_convertible_v<SamplePos, Seconds>);
  static_assert(!std::is_convertible_v<BeatDuration, BeatPos>);

  BeatPos b1(4.0);
  BeatPos b2 = b1 + BeatDuration(2.5);
  EXPECT_DOUBLE_EQ(b2.value, 6.5);
  EXPECT_DOUBLE_EQ((b2 - b1).value, 2.5);
}

TEST(TempoSequenceTest, SteppedAndRampedRoundTripUnderOneMicroBeat) {
  TempoSequenceHandle seq(120.0, 3, 4);
  ASSERT_TRUE(seq.addTempoEvent(BeatPos(4.0), 140.0, false));
  ASSERT_TRUE(seq.addTempoEvent(BeatPos(8.0), 140.0, true));
  ASSERT_TRUE(seq.addTempoEvent(BeatPos(16.0), 90.0, true));
  ASSERT_TRUE(seq.addTempoEvent(BeatPos(24.0), 180.0, false));
  ASSERT_TRUE(seq.addTempoEvent(BeatPos(30.0), 110.0, false));

  constexpr double kSampleRate = 48000.0;
  for (int i = 0; i <= 400; ++i) {
    BeatPos b(i * 0.1);
    SamplePos s = seq.beatToSample(b, kSampleRate);
    BeatPos rt = seq.sampleToBeat(s, kSampleRate);
    EXPECT_NEAR(rt.value, b.value, 1e-6) << "at beat " << b.value;
  }

  // Analytical check on stepped segment [0, 4) at 120 BPM: 4 beats = 2.0 sec
  EXPECT_NEAR(seq.beatToSeconds(BeatPos(4.0)).value, 2.0, 1e-9);
  // Stepped segment [4, 8) at 140 BPM: 4 beats = 4 * 60 / 140 sec
  double t8 = 2.0 + 4.0 * 60.0 / 140.0;
  EXPECT_NEAR(seq.beatToSeconds(BeatPos(8.0)).value, t8, 1e-9);
  // Linear ramp [8, 16) from 140 -> 90 BPM:
  // dt = (60 * 8 / (90 - 140)) * ln(90 / 140)
  double dt_ramp = (60.0 * 8.0 / (90.0 - 140.0)) * std::log(90.0 / 140.0);
  EXPECT_NEAR(seq.beatToSeconds(BeatPos(16.0)).value, t8 + dt_ramp, 1e-9);
  // Midpoint BPM on linear ramp [8, 16) is (140 + 90) / 2 = 115 BPM
  EXPECT_NEAR(seq.bpmAtBeat(BeatPos(12.0)), 115.0, 1e-9);
}

TEST(TempoSequenceTest, TimeSignatureTransitions34To44To78) {
  TempoSequenceHandle seq(120.0, 3, 4);
  ASSERT_TRUE(seq.addTimeSigEvent(BeatPos(3.0), 4, 4));
  ASSERT_TRUE(seq.addTimeSigEvent(BeatPos(7.0), 7, 8));

  // Bar 1 (3/4): beats [0, 3)
  auto bb0 = seq.beatToBarBeat(BeatPos(0.0));
  EXPECT_EQ(bb0.bar, 1);
  EXPECT_NEAR(bb0.beat_in_bar, 0.0, 1e-9);
  EXPECT_EQ(bb0.num, 3);
  EXPECT_EQ(bb0.denom, 4);

  // Bar 2 (4/4): beats [3, 7)
  auto bb3 = seq.beatToBarBeat(BeatPos(3.0));
  EXPECT_EQ(bb3.bar, 2);
  EXPECT_NEAR(bb3.beat_in_bar, 0.0, 1e-9);
  EXPECT_EQ(bb3.num, 4);
  EXPECT_EQ(bb3.denom, 4);

  // Bar 3 (7/8): beats [7, 10.5) -> 7 eighth notes = 3.5 quarter-note beats
  auto bb7 = seq.beatToBarBeat(BeatPos(7.0));
  EXPECT_EQ(bb7.bar, 3);
  EXPECT_NEAR(bb7.beat_in_bar, 0.0, 1e-9);
  EXPECT_EQ(bb7.num, 7);
  EXPECT_EQ(bb7.denom, 8);

  auto bb10 = seq.beatToBarBeat(BeatPos(10.0));
  EXPECT_EQ(bb10.bar, 3);
  EXPECT_NEAR(bb10.beat_in_bar, 6.0, 1e-9);

  // Bar 4 (7/8): beats [10.5, 14.0)
  auto bb105 = seq.beatToBarBeat(BeatPos(10.5));
  EXPECT_EQ(bb105.bar, 4);
  EXPECT_NEAR(bb105.beat_in_bar, 0.0, 1e-9);

  // Round-trip bar/beat -> beat -> bar/beat
  for (int bar = 1; bar <= 6; ++bar) {
    BeatPos b = seq.barBeatToBeat(bar, 0.0);
    auto rt = seq.beatToBarBeat(b);
    EXPECT_EQ(rt.bar, bar);
    EXPECT_NEAR(rt.beat_in_bar, 0.0, 1e-6);
  }
}

TEST(TempoSequenceTest, ProjectStateProtoRoundTrip) {
  ProjectState state;
  state.bpm = 120.0;
  state.sample_rate = 48000.0;
  state.tempo_sequence.reset(120.0, 3, 4);
  ASSERT_TRUE(state.tempo_sequence.addTempoEvent(BeatPos(4.0), 150.0, true));
  ASSERT_TRUE(state.tempo_sequence.addTempoEvent(BeatPos(12.0), 95.0, false));
  ASSERT_TRUE(state.tempo_sequence.addTimeSigEvent(BeatPos(3.0), 4, 4));
  ASSERT_TRUE(state.tempo_sequence.addTimeSigEvent(BeatPos(7.0), 7, 8));

  auto bytes = CaptureProjectState(state);
  ASSERT_FALSE(bytes.empty());

  ProjectState restored;
  restored.bpm = 120.0;
  restored.sample_rate = 48000.0;
  ASSERT_TRUE(ApplyProjectState(restored, bytes).ok());

  EXPECT_EQ(restored.tempo_sequence.tempoCount(), 3u);
  EXPECT_EQ(restored.tempo_sequence.timeSigCount(), 3u);

  for (int i = 0; i <= 200; ++i) {
    BeatPos b(i * 0.1);
    EXPECT_NEAR(restored.beatToSample(b).value, state.beatToSample(b).value,
                1e-6);
    EXPECT_NEAR(restored.sampleToBeat(restored.beatToSample(b)).value, b.value,
                1e-6);
  }
}

}  // namespace
}  // namespace hibiki
