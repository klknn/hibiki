#include "engine/audio/disk_streamer.hpp"

#include <gtest/gtest.h>

#include <cmath>
#include <cstdint>
#include <cstdio>
#include <fstream>
#include <string>
#include <vector>

namespace hibiki {
namespace {

// Helper to write a synthetic 16-bit stereo PCM WAV directly to disk in chunks
// (so even a 5-minute ~53 MB WAV is fast to generate and never holds huge RAM).
void WriteSyntheticWav(const std::string& path, int sample_rate,
                       int64_t total_frames) {
  std::ofstream out(path, std::ios::binary);
  ASSERT_TRUE(out.is_open());

  const uint16_t channels = 2;
  const uint16_t bits = 16;
  const uint32_t data_bytes =
      static_cast<uint32_t>(total_frames * channels * (bits / 8));
  const uint32_t riff_size = 36 + data_bytes;
  const uint32_t byte_rate = sample_rate * channels * (bits / 8);
  const uint16_t block_align = channels * (bits / 8);

  auto write16 = [&](uint16_t v) {
    char b[2] = {static_cast<char>(v & 0xFF),
                 static_cast<char>((v >> 8) & 0xFF)};
    out.write(b, 2);
  };
  auto write32 = [&](uint32_t v) {
    char b[4] = {static_cast<char>(v & 0xFF),
                 static_cast<char>((v >> 8) & 0xFF),
                 static_cast<char>((v >> 16) & 0xFF),
                 static_cast<char>((v >> 24) & 0xFF)};
    out.write(b, 4);
  };

  out.write("RIFF", 4);
  write32(riff_size);
  out.write("WAVE", 4);
  out.write("fmt ", 4);
  write32(16);
  write16(1);
  write16(channels);
  write32(static_cast<uint32_t>(sample_rate));
  write32(byte_rate);
  write16(block_align);
  write16(bits);
  out.write("data", 4);
  write32(data_bytes);

  // Encode a deterministic ramp/sine per frame so we can verify exact frame
  // alignment across loop wraps and seeks.
  constexpr int64_t kChunkFrames = 65536;
  std::vector<int16_t> chunk(static_cast<size_t>(kChunkFrames * 2));
  int64_t written = 0;
  while (written < total_frames) {
    const int64_t n = std::min(kChunkFrames, total_frames - written);
    for (int64_t i = 0; i < n; ++i) {
      const int64_t frame = written + i;
      // Left: periodic sawtooth with period 1024 frames; Right: negated.
      const int16_t val = static_cast<int16_t>(((frame % 1024) - 512) * 32);
      chunk[static_cast<size_t>(i * 2)] = val;
      chunk[static_cast<size_t>(i * 2 + 1)] = static_cast<int16_t>(-val);
    }
    out.write(reinterpret_cast<const char*>(chunk.data()),
              static_cast<std::streamsize>(n * 2 * sizeof(int16_t)));
    written += n;
  }
}

TEST(DiskStreamerTest, ShortFileStaysResidentInRam) {
  const std::string path = "/tmp/hibiki_short_ram_test.wav";
  WriteSyntheticWav(path, 44100, 4096);  // 16 KB << 4 MB

  DiskStreamerHandle streamer;
  ASSERT_TRUE(streamer.open(path, 2.0, false));
  EXPECT_TRUE(streamer.isRamResident());
  EXPECT_EQ(streamer.sampleRate(), 44100);
  EXPECT_EQ(streamer.totalFrames(), 4096);

  float out_l[512];
  float out_r[512];
  ASSERT_TRUE(streamer.readStereo(out_l, out_r, 512));
  EXPECT_EQ(streamer.underrunCount(), 0u);
  // Frame 0 value is (-512 * 32) / 32768.0f = -0.5f
  EXPECT_NEAR(out_l[0], -0.5f, 1e-4f);
  EXPECT_NEAR(out_r[0], 0.5f, 1e-4f);

  streamer.close();
  std::remove(path.c_str());
}

TEST(DiskStreamerTest, FiveMinuteWavLoopAndSeekZeroDropouts) {
  // Mandatory verification: 5-minute synthetic WAV (~52.9 MB >> 4 MB threshold)
  // streamed across a 512-sample audio callback with loop wrap and seek jump.
  constexpr int kSampleRate = 44100;
  constexpr int64_t kFiveMinutesFrames = 5LL * 60LL * kSampleRate;
  const std::string path = "/tmp/hibiki_five_min_stream_test.wav";
  WriteSyntheticWav(path, kSampleRate, kFiveMinutesFrames);

  DiskStreamerHandle streamer;
  ASSERT_TRUE(streamer.open(path, 3.0, false));
  EXPECT_FALSE(streamer.isRamResident());
  EXPECT_EQ(streamer.sampleRate(), kSampleRate);
  EXPECT_EQ(streamer.totalFrames(), kFiveMinutesFrames);

  // Set loop near the end of the 5-minute file so we exercise long seek + wrap:
  // Loop [loop_start, loop_end) = 16384 frames (32 blocks of 512 samples).
  const int64_t loop_start = kFiveMinutesFrames - 16384;
  const int64_t loop_end = kFiveMinutesFrames;
  streamer.setLoop(true, loop_start, loop_end);
  streamer.seekAndPrefetch(loop_start, 8192);

  // Simulate 200 consecutive 512-sample audio callbacks (> 6 full loop wraps).
  float out_l[512];
  float out_r[512];
  int64_t expected_frame = loop_start;
  for (int blk = 0; blk < 200; ++blk) {
    ASSERT_TRUE(streamer.readStereo(out_l, out_r, 512))
        << "Underrun at callback block " << blk;
    for (int i = 0; i < 512; ++i) {
      const float expected_l =
          static_cast<float>(((expected_frame % 1024) - 512) * 32) / 32768.0f;
      ASSERT_NEAR(out_l[i], expected_l, 1e-4f)
          << "Mismatch at block " << blk << " sample " << i;
      ASSERT_NEAR(out_r[i], -expected_l, 1e-4f);
      ++expected_frame;
      if (expected_frame >= loop_end) {
        expected_frame = loop_start;
      }
    }
  }

  // Transport jump back to 1 minute mark and verify immediate zero-dropout read
  const int64_t jump_frame = 60LL * kSampleRate;
  streamer.setLoop(false, 0, kFiveMinutesFrames);
  streamer.seekAndPrefetch(jump_frame, 8192);
  expected_frame = jump_frame;
  for (int blk = 0; blk < 32; ++blk) {
    ASSERT_TRUE(streamer.readStereo(out_l, out_r, 512));
    for (int i = 0; i < 512; ++i) {
      const float expected_l =
          static_cast<float>(((expected_frame % 1024) - 512) * 32) / 32768.0f;
      ASSERT_NEAR(out_l[i], expected_l, 1e-4f);
      ++expected_frame;
    }
  }

  EXPECT_EQ(streamer.underrunCount(), 0u);
  streamer.close();
  std::remove(path.c_str());
}

}  // namespace
}  // namespace hibiki
