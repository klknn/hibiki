#include <chrono>
#include <cstdint>
#include <cstdio>
#include <string>

#include "google/protobuf/arena.h"
#include "pb/core.pb.h"

extern "C" void d_proto_bench(const uint8_t* wirePtr, int wireLen);

int main() {
  hibiki::pb::core::Project proj;
  proj.set_bpm(140.0f);
  proj.set_master_volume(0.82f);
  for (int t = 0; t < 8; ++t) {
    auto* tr = proj.add_tracks();
    tr->set_track_index(t);
    tr->set_name("Track " + std::to_string(t));
    tr->set_peak_l(0.45f);
    tr->set_peak_r(0.42f);
    for (int c = 0; c < 4; ++c) {
      auto* tc = tr->add_timeline_clips();
      tc->set_clip_index(c);
      tc->set_start_time_sec(c * 2.0f);
      tc->set_duration_beats(4.0f);
      auto* cl = tc->mutable_clip();
      cl->set_type(hibiki::pb::core::CLIP_TYPE_MIDI);
      cl->set_name("Pattern " + std::to_string(c + 1));
      cl->set_resolution(480);
      cl->set_duration_beats(4.0f);
      cl->set_duration_sec(1.714f);
      for (int n = 0; n < 16; ++n) {
        auto* ev = cl->add_midi_events();
        ev->set_tick(n * 120);
        ev->set_pitch(60 + (n % 12));
        ev->set_duration_ticks(120);
        ev->set_velocity(100);
      }
    }
  }

  std::string wire;
  proj.SerializeToString(&wire);

  constexpr int WARMUP = 2000;
  constexpr int ITERS = 20000;
  size_t sink = 0;
  std::string outBuf;
  outBuf.reserve(16384);

  for (int i = 0; i < WARMUP; ++i) {
    proj.SerializeToString(&outBuf);
    sink += outBuf.size();
    hibiki::pb::core::Project tmp;
    tmp.ParseFromArray(wire.data(), static_cast<int>(wire.size()));
    sink += tmp.tracks_size();
  }

  using Clock = std::chrono::steady_clock;
  auto t0 = Clock::now();
  for (int i = 0; i < ITERS; ++i) {
    proj.SerializeToString(&outBuf);
    sink += outBuf.size();
  }
  auto t1 = Clock::now();
  for (int i = 0; i < ITERS; ++i) {
    hibiki::pb::core::Project tmp;
    tmp.ParseFromArray(wire.data(), static_cast<int>(wire.size()));
    sink += tmp.tracks_size();
  }
  auto t2 = Clock::now();
  for (int i = 0; i < ITERS; ++i) {
    google::protobuf::Arena arena;
    auto* tmp =
        google::protobuf::Arena::Create<hibiki::pb::core::Project>(&arena);
    tmp->ParseFromArray(wire.data(), static_cast<int>(wire.size()));
    sink += tmp->tracks_size();
  }
  auto t3 = Clock::now();

  double encUs =
      std::chrono::duration<double, std::micro>(t1 - t0).count() / ITERS;
  double decUs =
      std::chrono::duration<double, std::micro>(t2 - t1).count() / ITERS;
  double decArenaUs =
      std::chrono::duration<double, std::micro>(t3 - t2).count() / ITERS;

  std::printf(
      "C++ libprotobuf (%zu bytes): encode = %.2f us (%.1f MB/s), decode = "
      "%.2f us (%.1f MB/s), decode(Arena) = %.2f us (%.1f MB/s) [sink=%zu]\n",
      wire.size(), encUs, wire.size() / encUs, decUs, wire.size() / decUs,
      decArenaUs, wire.size() / decArenaUs, sink);

  d_proto_bench(reinterpret_cast<const uint8_t*>(wire.data()),
                static_cast<int>(wire.size()));
  return 0;
}
