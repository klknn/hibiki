module pb.proto_bench_d;

import core.runtime : rt_init, rt_term;
import pb.core : Clip, ClipType, MidiEvent, Project, TimelineClip, Track;
import pb.dproto : Arena, decodeProto, encodeProto;
import std.datetime.stopwatch : AutoStart, StopWatch;
import std.stdio : writefln;

extern (C) void d_proto_bench(const(ubyte)* wirePtr, int wireLen) {
  rt_init();
  scope (exit)
    rt_term();

  const(ubyte)[] wire = wirePtr[0 .. wireLen];
  ubyte[128 * 1024] arenaMem;
  ubyte[16 * 1024] outBuf;

  // Decode once to get canonical Project struct for encode bench
  Arena initArena = Arena(arenaMem[]);
  Project proj;
  const bool ok = decodeProto(wire, proj, initArena);
  if (!ok) {
    writefln("D dproto decode failed!");
    return;
  }

  enum int WARMUP = 2000;
  enum int ITERS = 20000;
  size_t sink = 0;

  foreach (_; 0 .. WARMUP) {
    sink += encodeProto(proj, outBuf[]);
    Arena a = Arena(arenaMem[]);
    Project tmp;
    decodeProto(wire, tmp, a);
    sink += tmp.tracks.length;
  }

  auto sw = StopWatch(AutoStart.yes);
  foreach (_; 0 .. ITERS) {
    sink += encodeProto(proj, outBuf[]);
  }
  const double encUs = cast(double)sw.peek.total!"nsecs" / 1000.0 / ITERS;

  sw.reset();
  sw.start();
  foreach (_; 0 .. ITERS) {
    Arena a = Arena(arenaMem[]);
    Project tmp;
    decodeProto(wire, tmp, a);
    sink += tmp.tracks.length;
  }
  const double decUs = cast(double)sw.peek.total!"nsecs" / 1000.0 / ITERS;

  writefln("D dproto (Arena @nogc, %d bytes): encode = %.2f us (%.1f MB/s), decode = %.2f us (%.1f MB/s) [sink=%d]",
      wireLen, encUs, cast(double)wireLen / encUs, decUs, cast(double)wireLen / decUs,
      sink);
}
