#include <gtest/gtest.h>

#include <cmath>
#include <set>
#include <vector>

#include "engine/midi_fx/imidi_effect.hpp"

namespace hibiki {
namespace {

HostProcessContext makeContext(double sr = 48000.0, double tempo = 120.0) {
  HostProcessContext ctx{};
  ctx.sampleRate = sr;
  ctx.tempo = tempo;
  ctx.timeSigNumerator = 4;
  ctx.timeSigDenominator = 4;
  return ctx;
}

MidiNoteEvent makeNote(int offset, int pitch, float vel, bool on) {
  MidiNoteEvent e{};
  e.sampleOffset = offset;
  e.channel = 0;
  e.pitch = pitch;
  e.velocity = vel;
  e.isNoteOn = on;
  return e;
}

TEST(MidiFxTest, ArpGenExpandsHeldTriadIntoTempoLocked16thNotes) {
  auto arp = CreateBuiltinMidiEffect("midi://arp");
  ASSERT_NE(arp, nullptr);
  EXPECT_EQ(arp->getName(), "ArpGen");
  EXPECT_EQ(arp->getPath(), "midi://arp");

  // Up mode (0), 1 octave (0), 1/16 rate (4/7), 50% gate, 0 swing
  arp->setParameterValue(0, 0.0);
  arp->setParameterValue(1, 0.0);
  arp->setParameterValue(2, 4.0 / 7.0);
  arp->setParameterValue(3, 0.5);
  arp->setParameterValue(4, 0.0);

  // At 120 BPM, 1/16 note = 0.25 beats = 0.125 s = 6000 samples at 48 kHz.
  const auto ctx = makeContext(48000.0, 120.0);
  const int bs = 1000;
  std::vector<MidiNoteEvent> all_note_ons;
  std::vector<int> onset_samples;

  for (int blk = 0; blk < 24; ++blk) {
    std::vector<MidiNoteEvent> in;
    if (blk == 0) {
      // Hold C-minor triad: C4 (60), Eb4 (63), G4 (67)
      in.push_back(makeNote(0, 60, 0.9f, true));
      in.push_back(makeNote(0, 63, 0.9f, true));
      in.push_back(makeNote(0, 67, 0.9f, true));
    }
    std::vector<MidiNoteEvent> out;
    arp->processMidi(in, out, ctx, bs);
    for (const auto& ev : out) {
      if (ev.isNoteOn) {
        all_note_ons.push_back(ev);
        onset_samples.push_back(blk * bs + ev.sampleOffset);
      }
    }
  }

  ASSERT_EQ(all_note_ons.size(), 4u)
      << "24000 samples (0.5 s at 120 BPM) must produce 4 sixteenth notes";
  EXPECT_EQ(all_note_ons[0].pitch, 60);
  EXPECT_EQ(all_note_ons[1].pitch, 63);
  EXPECT_EQ(all_note_ons[2].pitch, 67);
  EXPECT_EQ(all_note_ons[3].pitch, 60);

  EXPECT_EQ(onset_samples[0], 0);
  EXPECT_EQ(onset_samples[1], 6000);
  EXPECT_EQ(onset_samples[2], 12000);
  EXPECT_EQ(onset_samples[3], 18000);
}

TEST(MidiFxTest, ScaleLockSnapAndFilterModes) {
  auto scale = CreateBuiltinMidiEffect("midi://scale");
  ASSERT_NE(scale, nullptr);
  const auto ctx = makeContext();

  // C Major (Root=0, Scale=0), Snap mode (0)
  scale->setParameterValue(0, 0.0);
  scale->setParameterValue(1, 0.0);
  scale->setParameterValue(2, 0.0);

  std::vector<MidiNoteEvent> in = {
      makeNote(0, 61, 0.8f, true),    // C#4 -> snaps to C4 (60)
      makeNote(10, 61, 0.0f, false),  // Note off must match 60
  };
  std::vector<MidiNoteEvent> out;
  scale->processMidi(in, out, ctx, 256);
  ASSERT_EQ(out.size(), 2u);
  EXPECT_EQ(out[0].pitch, 60);
  EXPECT_TRUE(out[0].isNoteOn);
  EXPECT_EQ(out[1].pitch, 60);
  EXPECT_FALSE(out[1].isNoteOn);

  // Filter mode (1): out-of-scale C#4 dropped, in-scale E4 (64) passes
  scale->reset();
  scale->setParameterValue(2, 1.0);
  in = {
      makeNote(0, 61, 0.8f, true),
      makeNote(5, 64, 0.8f, true),
      makeNote(20, 61, 0.0f, false),
      makeNote(25, 64, 0.0f, false),
  };
  scale->processMidi(in, out, ctx, 256);
  ASSERT_EQ(out.size(), 2u);
  EXPECT_EQ(out[0].pitch, 64);
  EXPECT_TRUE(out[0].isNoteOn);
  EXPECT_EQ(out[1].pitch, 64);
  EXPECT_FALSE(out[1].isNoteOn);
}

TEST(MidiFxTest, ArpGenToScaleLockChainExpandsHeldCMinorTriadInScale) {
  auto arp = CreateBuiltinMidiEffect("midi://arp");
  auto scale = CreateBuiltinMidiEffect("midi://scale");
  ASSERT_NE(arp, nullptr);
  ASSERT_NE(scale, nullptr);

  // ArpGen: Up, 2 octaves, 1/16 rate
  arp->setParameterValue(0, 0.0);
  arp->setParameterValue(1, 1.0 / 3.0);  // 2 octaves
  arp->setParameterValue(2, 4.0 / 7.0);  // 1/16
  arp->setParameterValue(3, 0.5);

  // ScaleLock: C Natural Minor (Root=0, Scale=1/14, Snap=0)
  scale->setParameterValue(0, 0.0);
  scale->setParameterValue(1, 1.0 / 14.0);
  scale->setParameterValue(2, 0.0);

  const auto ctx = makeContext(48000.0, 120.0);
  const int bs = 1000;
  // C Natural Minor pitch classes: C(0), D(2), Eb(3), F(5), G(7), Ab(8), Bb(10)
  const std::set<int> c_minor_pcs = {0, 2, 3, 5, 7, 8, 10};

  std::vector<int> pitches;
  for (int blk = 0; blk < 36; ++blk) {
    std::vector<MidiNoteEvent> in;
    if (blk == 0) {
      in.push_back(makeNote(0, 60, 0.85f, true));  // C4
      in.push_back(makeNote(0, 63, 0.85f, true));  // Eb4
      in.push_back(makeNote(0, 67, 0.85f, true));  // G4
    }
    std::vector<MidiNoteEvent> mid, out;
    arp->processMidi(in, mid, ctx, bs);
    scale->processMidi(mid, out, ctx, bs);
    for (const auto& ev : out) {
      if (ev.isNoteOn) pitches.push_back(ev.pitch);
    }
  }

  ASSERT_EQ(pitches.size(), 6u);
  const std::vector<int> expected = {60, 63, 67, 72, 75, 79};
  EXPECT_EQ(pitches, expected);
  for (int p : pitches) {
    EXPECT_TRUE(c_minor_pcs.count(p % 12) > 0)
        << "Pitch " << p << " must be in C Natural Minor";
  }
}

TEST(MidiFxTest, ChordifyTriadInversionAndStrumDelay) {
  auto chord = CreateBuiltinMidiEffect("midi://chord");
  ASSERT_NE(chord, nullptr);
  const auto ctx = makeContext(48000.0, 120.0);

  // Default major triad [0, +4, +7], 1st inversion (+12 on root -> E4, G4, C5),
  // 10 ms strum (0.1 -> 480 samples)
  chord->setParameterValue(6, 0.1);        // 10 ms strum
  chord->setParameterValue(7, 1.0 / 3.0);  // Inversion 1

  std::vector<MidiNoteEvent> out0, out1;
  chord->processMidi({makeNote(0, 60, 0.9f, true)}, out0, ctx, 512);
  chord->processMidi({}, out1, ctx, 512);

  // Voice 0 (64) at 0, Voice 1 (67) at 480, Voice 2 (72) at 960 (448 in blk 1)
  ASSERT_EQ(out0.size(), 2u);
  EXPECT_EQ(out0[0].pitch, 64);
  EXPECT_EQ(out0[0].sampleOffset, 0);
  EXPECT_EQ(out0[1].pitch, 67);
  EXPECT_EQ(out0[1].sampleOffset, 480);

  ASSERT_EQ(out1.size(), 1u);
  EXPECT_EQ(out1[0].pitch, 72);
  EXPECT_EQ(out1[0].sampleOffset, 448);

  // Note-off releases all 3 voices
  std::vector<MidiNoteEvent> offs;
  chord->processMidi({makeNote(0, 60, 0.0f, false)}, offs, ctx, 512);
  ASSERT_EQ(offs.size(), 3u);
  for (const auto& ev : offs) {
    EXPECT_FALSE(ev.isNoteOn);
  }
}

TEST(MidiFxTest, HumanizeVelocityLimitAndDeterministicJitterAndTiming) {
  auto hum1 = CreateBuiltinMidiEffect("midi://velocity");
  auto hum2 = CreateBuiltinMidiEffect("midi://velocity");
  ASSERT_NE(hum1, nullptr);
  ASSERT_NE(hum2, nullptr);
  const auto ctx = makeContext(48000.0, 120.0);

  for (auto* h : {hum1.get(), hum2.get()}) {
    h->setParameterValue(2, 0.3);   // Vel Min
    h->setParameterValue(3, 0.8);   // Vel Max
    h->setParameterValue(4, 0.5);   // Vel Jitter
    h->setParameterValue(5, 0.2);   // 10 ms max micro-timing
    h->setParameterValue(6, 0.42);  // Deterministic seed
  }

  std::vector<MidiNoteEvent> in;
  for (int i = 0; i < 8; ++i) {
    in.push_back(makeNote(i * 10, 60 + i, 0.5f, true));
  }

  std::vector<MidiNoteEvent> out1, out2;
  hum1->processMidi(in, out1, ctx, 2048);
  hum2->processMidi(in, out2, ctx, 2048);

  ASSERT_EQ(out1.size(), 8u);
  ASSERT_EQ(out2.size(), 8u);
  bool any_vel_diff = false;
  bool any_time_shift = false;
  for (size_t i = 0; i < out1.size(); ++i) {
    EXPECT_GE(out1[i].velocity, 0.3f - 1e-5f);
    EXPECT_LE(out1[i].velocity, 0.8f + 1e-5f);
    // Deterministic across identical seeds
    EXPECT_FLOAT_EQ(out1[i].velocity, out2[i].velocity);
    EXPECT_EQ(out1[i].sampleOffset, out2[i].sampleOffset);
    if (std::abs(out1[i].velocity - 0.5f) > 1e-4f) any_vel_diff = true;
    if (out1[i].sampleOffset > static_cast<int>(i * 10)) any_time_shift = true;
  }
  EXPECT_TRUE(any_vel_diff);
  EXPECT_TRUE(any_time_shift);
}

}  // namespace
}  // namespace hibiki
