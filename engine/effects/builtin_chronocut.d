module engine.effects.builtin_chronocut;

import core.stdc.math : cos, fabs, floor;
import core.stdc.stdlib : calloc, free;
import engine.core.math : clampVal, pi;

extern (C++,"hibiki") {

  enum kChronoCutTotalParams = 8;
  enum kChronoCutNumSlots = 12;
  enum kChronoCutMaxPoints = 32;
  enum kChronoCutBufSize = 524288; // ~10.9s @ 48kHz, power of 2
  enum kChronoCutBufMask = kChronoCutBufSize - 1;

  enum ChronoCutParamId {
    PARAM_TIME_SLOT = 0,
    PARAM_VOL_SLOT = 1,
    PARAM_TIME_MIX = 2,
    PARAM_VOL_MIX = 3,
    PARAM_CYCLE_BARS = 4,
    PARAM_SMOOTH_MS = 5,
    PARAM_DRY_WET = 6,
    PARAM_ENABLE = 7,
  }

  struct ChronoCutMidiEvent {
    int sample_offset;
    int pitch;
    float velocity;
    bool is_note_on;
  }

  struct ChronoCutPoint {
    float x;
    float y;
  }

  struct ChronoCutEnvelope {
    ChronoCutPoint[kChronoCutMaxPoints] pts;
    int count = 0;
    bool custom = false;
  }

  __gshared immutable double[kChronoCutTotalParams] kDefaultChronoCutParams = [
    0.0, 0.0, 1.0, 1.0, 1.0, 0.2, 1.0, 1.0
  ];

  __gshared immutable ubyte[16] kSyncopatedGate = [
    1, 0, 1, 1, 0, 1, 1, 0, 1, 0, 1, 0, 1, 1, 0, 1
  ];

  struct ChronoCutDspState {
    double[kChronoCutTotalParams] params = 0.0;
    double sample_rate = 44100.0;
    bool enabled = true;

    int active_time_slot = 0;
    int active_vol_slot = 0;

    float* buf_l = null;
    float* buf_r = null;
    int write_pos = 0;

    ChronoCutEnvelope[kChronoCutNumSlots] time_envs;
    ChronoCutEnvelope[kChronoCutNumSlots] vol_envs;

    // De-click crossfade state
    bool has_prev_sample = false;
    double last_offset_samples = 0.0;
    double last_offset_slope = 0.0;
    double xfade_old_offset = 0.0;
    double xfade_old_slope = 0.0;
    int xfade_pos = 0;
    int xfade_len = 0;

    // Volume smoother
    float smoothed_vol = 1.0f;

    // Fallback internal beat counter if host doesn't advance projectTimeMusic
    double fallback_beats = 0.0;
    double last_host_beats = -1.0;

    void reset() nothrow @nogc @trusted {
      if (buf_l !is null) {
        foreach (i; 0 .. kChronoCutBufSize)
          buf_l[i] = 0.0f;
      }
      if (buf_r !is null) {
        foreach (i; 0 .. kChronoCutBufSize)
          buf_r[i] = 0.0f;
      }
      write_pos = 0;
      has_prev_sample = false;
      last_offset_samples = 0.0;
      last_offset_slope = 0.0;
      xfade_old_offset = 0.0;
      xfade_old_slope = 0.0;
      xfade_pos = 0;
      xfade_len = 0;
      smoothed_vol = 1.0f;
      fallback_beats = 0.0;
      last_host_beats = -1.0;
    }
  }

  private float evalCustomEnv(const ref ChronoCutEnvelope env, float phase) nothrow @nogc @safe {
    if (env.count <= 0)
      return 0.0f;
    if (env.count == 1 || phase <= env.pts[0].x)
      return env.pts[0].y;
    if (phase >= env.pts[env.count - 1].x)
      return env.pts[env.count - 1].y;
    for (int i = 0; i + 1 < env.count; ++i) {
      float x0 = env.pts[i].x;
      float x1 = env.pts[i + 1].x;
      if (phase >= x0 && phase <= x1) {
        float dx = x1 - x0;
        if (dx <= 1e-6f)
          return env.pts[i + 1].y;
        float t = (phase - x0) / dx;
        return env.pts[i].y + t * (env.pts[i + 1].y - env.pts[i].y);
      }
    }
    return env.pts[env.count - 1].y;
  }

  private float evalTimeOffsetBeats(const ref ChronoCutDspState state, int slot,
      float phase, float cycle_beats) nothrow @nogc @trusted {
    if (slot < 0)
      slot = 0;
    if (slot >= kChronoCutNumSlots)
      slot = kChronoCutNumSlots - 1;

    if (state.time_envs[slot].custom && state.time_envs[slot].count > 0) {
      float v = evalCustomEnv(state.time_envs[slot], phase);
      return v < 0.0f ? 0.0f : v;
    }

    float t_beats = phase * cycle_beats;
    switch (slot) {
    case 0: // Bypass
      return 0.0f;
    case 1: // Half-Time (0.5x)
      return 0.5f * t_beats;
    case 2: { // 1/2 Beat Stutter
        float slice = 0.5f;
        float k = cast(float)floor(t_beats / slice);
        return k * slice;
      }
    case 3: { // Reverse (1-beat slices)
        float local = t_beats - cast(float)floor(t_beats);
        return 2.0f * local;
      }
    case 4: // Tape Stop (1x -> 0x over cycle)
      return 0.5f * cycle_beats * phase * phase;
    case 5: // Vinyl Scratch
      return 0.25f * (1.0f - cast(float)cos(2.0 * pi * cast(double)phase * 4.0));
    case 6: // Quarter-Time (0.25x)
      return 0.75f * t_beats;
    case 7: { // 1/4 Beat Stutter
        float slice = 0.25f;
        float k = cast(float)floor(t_beats / slice);
        return k * slice;
      }
    case 8: { // 1/8 Beat Glitch Roll
        float slice = 0.125f;
        float k = cast(float)floor(t_beats / slice);
        return k * slice;
      }
    case 9: { // Reverse Half-Time (2-beat slices)
        float local = t_beats - cast(float)floor(t_beats * 0.5f) * 2.0f;
        return 1.5f * local;
      }
    case 10: { // Fast Tape Stop (2-beat)
        float u = (t_beats - cast(float)floor(t_beats * 0.5f) * 2.0f) * 0.5f;
        return u * u;
      }
    case 11: // 2x Speed / Catch-up
      return (1.0f - phase) * cycle_beats;
    default:
      return 0.0f;
    }
  }

  private float evalVolGain(const ref ChronoCutDspState state, int slot,
      float phase, float cycle_beats) nothrow @nogc @safe {
    if (slot < 0)
      slot = 0;
    if (slot >= kChronoCutNumSlots)
      slot = kChronoCutNumSlots - 1;

    if (state.vol_envs[slot].custom && state.vol_envs[slot].count > 0) {
      return clampVal(evalCustomEnv(state.vol_envs[slot], phase), 0.0f, 1.0f);
    }

    float t_beats = phase * cycle_beats;
    switch (slot) {
    case 0: // Flat
      return 1.0f;
    case 1: { // 1/4 Sidechain Pump
        float b = t_beats - cast(float)floor(t_beats);
        float g = clampVal(b * 1.4f, 0.0f, 1.0f);
        return g * g;
      }
    case 2: { // 1/8 Trance Gate
        float s = (t_beats * 2.0f) - cast(float)floor(t_beats * 2.0f);
        return s < 0.5f ? 1.0f : 0.0f;
      }
    case 3: { // 1/16 Trance Gate
        float s = (t_beats * 4.0f) - cast(float)floor(t_beats * 4.0f);
        return s < 0.5f ? 1.0f : 0.0f;
      }
    case 4: { // Syncopated Trance Gate
        int idx = cast(int)floor(t_beats * 4.0f) & 15;
        return kSyncopatedGate[idx] ? 1.0f : 0.0f;
      }
    case 5: { // Half-Bar Swell
        return (t_beats * 0.5f) - cast(float)floor(t_beats * 0.5f);
      }
    case 6: { // 1/8 Stutter Chop
        float s = (t_beats * 2.0f) - cast(float)floor(t_beats * 2.0f);
        return s < 0.5f ? 1.0f : 0.0f;
      }
    case 7: { // 1/16 Stutter Chop (25% duty)
        float s = (t_beats * 4.0f) - cast(float)floor(t_beats * 4.0f);
        return s < 0.25f ? 1.0f : 0.0f;
      }
    case 8: { // Offbeat Duck
        float b = (t_beats + 0.5f) - cast(float)floor(t_beats + 0.5f);
        return clampVal(b * 1.6f, 0.0f, 1.0f);
      }
    case 9: { // Triplet Gate
        float s = (t_beats * 3.0f) - cast(float)floor(t_beats * 3.0f);
        return s < 0.5f ? 1.0f : 0.0f;
      }
    case 10: // Bar Fade-Out
      return 1.0f - phase;
    case 11: // Mute
      return 0.0f;
    default:
      return 1.0f;
    }
  }

  /// 4-point cubic Hermite interpolation from power-of-two circular buffer.
  private float readRingHermite(const(float)* buf, int write_pos, double offset) nothrow @nogc @trusted {
    if (offset < 0.0)
      offset = 0.0;
    double max_off = cast(double)(kChronoCutBufSize - 4);
    if (offset > max_off)
      offset = max_off;

    double read_f = cast(double)write_pos - offset;
    int i1 = cast(int)floor(read_f);
    float frac = cast(float)(read_f - cast(double)i1);

    float y0 = buf[(i1 - 1) & kChronoCutBufMask];
    float y1 = buf[i1 & kChronoCutBufMask];
    float y2 = buf[(i1 + 1) & kChronoCutBufMask];
    float y3 = buf[(i1 + 2) & kChronoCutBufMask];

    float c0 = y1;
    float c1 = 0.5f * (y2 - y0);
    float c2 = y0 - 2.5f * y1 + 2.0f * y2 - 0.5f * y3;
    float c3 = 0.5f * (y3 - y0) + 1.5f * (y1 - y2);
    return ((c3 * frac + c2) * frac + c1) * frac + c0;
  }

  ChronoCutDspState* d_chronocut_create(double sample_rate) nothrow @nogc @trusted {
    auto s = cast(ChronoCutDspState*)calloc(1, ChronoCutDspState.sizeof);
    if (s is null)
      return null;
    s.sample_rate = sample_rate > 0.0 ? sample_rate : 44100.0;
    s.buf_l = cast(float*)calloc(kChronoCutBufSize, float.sizeof);
    s.buf_r = cast(float*)calloc(kChronoCutBufSize, float.sizeof);
    foreach (i; 0 .. kChronoCutTotalParams) {
      s.params[i] = kDefaultChronoCutParams[i];
    }
    s.enabled = true;
    s.smoothed_vol = 1.0f;
    s.last_host_beats = -1.0;
    return s;
  }

  void d_chronocut_destroy(ChronoCutDspState* state) nothrow @nogc @trusted {
    if (state !is null) {
      if (state.buf_l !is null)
        free(state.buf_l);
      if (state.buf_r !is null)
        free(state.buf_r);
      free(state);
    }
  }

  void d_chronocut_reset(ChronoCutDspState* state) nothrow @nogc @trusted {
    if (state !is null)
      state.reset();
  }

  void d_chronocut_set_parameter(ChronoCutDspState* state, uint id, double value) nothrow @nogc @safe {
    if (state is null || id >= kChronoCutTotalParams)
      return;
    state.params[id] = clampVal(value, 0.0, 1.0);
    if (id == ChronoCutParamId.PARAM_ENABLE) {
      state.enabled = (value >= 0.5);
    } else if (id == ChronoCutParamId.PARAM_TIME_SLOT) {
      int slot = cast(int)(state.params[id] * cast(double)(kChronoCutNumSlots - 1) + 0.5);
      state.active_time_slot = clampVal(slot, 0, kChronoCutNumSlots - 1);
    } else if (id == ChronoCutParamId.PARAM_VOL_SLOT) {
      int slot = cast(int)(state.params[id] * cast(double)(kChronoCutNumSlots - 1) + 0.5);
      state.active_vol_slot = clampVal(slot, 0, kChronoCutNumSlots - 1);
    }
  }

  double d_chronocut_get_parameter(const ChronoCutDspState* state, uint id) nothrow @nogc @safe {
    if (state !is null && id < kChronoCutTotalParams)
      return state.params[id];
    return 0.0;
  }

  int d_chronocut_get_active_time_slot(const ChronoCutDspState* state) nothrow @nogc @safe {
    return state !is null ? state.active_time_slot : 0;
  }

  int d_chronocut_get_active_vol_slot(const ChronoCutDspState* state) nothrow @nogc @safe {
    return state !is null ? state.active_vol_slot : 0;
  }

  void d_chronocut_set_time_envelope(ChronoCutDspState* state, int slot,
      const(ChronoCutPoint)* pts, int count) nothrow @nogc @trusted {
    if (state is null || slot < 0 || slot >= kChronoCutNumSlots)
      return;
    if (pts is null || count <= 0) {
      state.time_envs[slot].custom = false;
      state.time_envs[slot].count = 0;
      return;
    }
    int n = count > kChronoCutMaxPoints ? kChronoCutMaxPoints : count;
    foreach (i; 0 .. n) {
      state.time_envs[slot].pts[i] = pts[i];
    }
    state.time_envs[slot].count = n;
    state.time_envs[slot].custom = true;
  }

  void d_chronocut_set_vol_envelope(ChronoCutDspState* state, int slot,
      const(ChronoCutPoint)* pts, int count) nothrow @nogc @trusted {
    if (state is null || slot < 0 || slot >= kChronoCutNumSlots)
      return;
    if (pts is null || count <= 0) {
      state.vol_envs[slot].custom = false;
      state.vol_envs[slot].count = 0;
      return;
    }
    int n = count > kChronoCutMaxPoints ? kChronoCutMaxPoints : count;
    foreach (i; 0 .. n) {
      state.vol_envs[slot].pts[i] = pts[i];
    }
    state.vol_envs[slot].count = n;
    state.vol_envs[slot].custom = true;
  }

  void d_chronocut_process(ChronoCutDspState* state, const(float)* in_l, const(
      float)* in_r, float* out_l, float* out_r, int num_samples,
      double sample_rate, double tempo, double project_time_music,
      const(ChronoCutMidiEvent)* events, int num_events) nothrow @nogc @trusted {
    if (state is null || num_samples <= 0)
      return;

    if (!state.enabled || state.buf_l is null || state.buf_r is null) {
      foreach (i; 0 .. num_samples) {
        out_l[i] = in_l !is null ? in_l[i] : 0.0f;
        out_r[i] = in_r !is null ? in_r[i] : 0.0f;
      }
      return;
    }

    double sr = sample_rate > 0.0 ? sample_rate : state.sample_rate;
    state.sample_rate = sr;
    double bpm = tempo > 1.0 ? tempo : 120.0;
    double samples_per_beat = sr * 60.0 / bpm;
    double beats_per_sample = bpm / (60.0 * sr);

    float cycle_beats = state.params[ChronoCutParamId.PARAM_CYCLE_BARS] >= 0.5 ? 8.0f : 4.0f;
    float time_mix = cast(float)state.params[ChronoCutParamId.PARAM_TIME_MIX];
    float vol_mix = cast(float)state.params[ChronoCutParamId.PARAM_VOL_MIX];
    float dry_wet = cast(float)state.params[ChronoCutParamId.PARAM_DRY_WET];
    float smooth_ms = 0.5f + cast(float)state.params[ChronoCutParamId
        .PARAM_SMOOTH_MS] * 19.5f;
    int xfade_samples = clampVal(cast(int)(smooth_ms * 0.001 * sr), 16, 2048);

    // One-pole volume smoother (~1.5 ms)
    float vol_alpha = 1.0f - cast(float)(1.0 / (1.0 + 0.0015 * sr));
    // Actually standard 1-pole coeff: 1 - exp(-1 / (tau * sr)) ~ 1 / (tau * sr)
    vol_alpha = cast(float)(1.0 / (0.0015 * sr + 1.0));

    // Determine beat start for this block
    double block_start_beats = project_time_music;
    if (project_time_music == state.last_host_beats) {
      block_start_beats = state.fallback_beats;
    } else {
      state.last_host_beats = project_time_music;
      state.fallback_beats = project_time_music;
    }

    int ev_idx = 0;

    foreach (i; 0 .. num_samples) {
      // Process MIDI preset switches at this sample
      while (events !is null && ev_idx < num_events && events[ev_idx]
          .sample_offset <= i) {
        auto ev = events[ev_idx];
        if (ev.is_note_on && ev.velocity > 0.0f) {
          if (ev.pitch >= 60 && ev.pitch < 60 + kChronoCutNumSlots) {
            state.active_time_slot = ev.pitch - 60;
          } else if (ev.pitch >= 48 && ev.pitch < 48 + kChronoCutNumSlots) {
            state.active_time_slot = ev.pitch - 48;
          } else if (ev.pitch >= 72 && ev.pitch < 72 + kChronoCutNumSlots) {
            state.active_vol_slot = ev.pitch - 72;
          }
        }
        ev_idx++;
      }

      float dry_l = in_l !is null ? in_l[i] : 0.0f;
      float dry_r = in_r !is null ? in_r[i] : 0.0f;

      // Write live input into circular buffer
      state.buf_l[state.write_pos] = dry_l;
      state.buf_r[state.write_pos] = dry_r;

      double cur_beats = block_start_beats + cast(double)i * beats_per_sample;
      double wrapped = cur_beats - floor(
          cur_beats / cast(double)cycle_beats) * cast(double)cycle_beats;
      float phase = cast(float)(wrapped / cast(double)cycle_beats);
      if (phase < 0.0f)
        phase += 1.0f;
      if (phase >= 1.0f)
        phase = 0.0f;

      float offset_beats = evalTimeOffsetBeats(*state, state.active_time_slot, phase,
          cycle_beats);
      double target_offset = cast(double)offset_beats * samples_per_beat;
      double max_off = cast(double)(kChronoCutBufSize - 4);
      if (target_offset < 0.0)
        target_offset = 0.0;
      if (target_offset > max_off)
        target_offset = max_off;

      // Detect discontinuous jump (wrap or slot switch) and trigger de-click crossfade
      if (state.has_prev_sample) {
        double delta = target_offset - state.last_offset_samples;
        if (fabs(delta) > 8.0) {
          state.xfade_old_offset = state.last_offset_samples;
          state.xfade_old_slope = state.last_offset_slope;
          state.xfade_pos = 0;
          state.xfade_len = xfade_samples;
        } else {
          state.last_offset_slope = clampVal(delta, -4.0, 4.0);
        }
      }
      state.last_offset_samples = target_offset;
      state.has_prev_sample = true;

      float time_l = readRingHermite(state.buf_l, state.write_pos, target_offset);
      float time_r = readRingHermite(state.buf_r, state.write_pos, target_offset);

      if (state.xfade_len > 0 && state.xfade_pos < state.xfade_len) {
        state.xfade_old_offset += state.xfade_old_slope;
        if (state.xfade_old_offset < 0.0)
          state.xfade_old_offset = 0.0;
        if (state.xfade_old_offset > max_off)
          state.xfade_old_offset = max_off;

        float old_l = readRingHermite(state.buf_l, state.write_pos, state
            .xfade_old_offset);
        float old_r = readRingHermite(state.buf_r, state.write_pos, state
            .xfade_old_offset);
        double t = (cast(double)state.xfade_pos + 0.5) / cast(double)state
          .xfade_len;
        float fade = cast(float)(0.5 * (1.0 - cos(pi * t)));
        time_l = old_l * (1.0f - fade) + time_l * fade;
        time_r = old_r * (1.0f - fade) + time_r * fade;
        state.xfade_pos++;
      }

      float wet_l = dry_l * (1.0f - time_mix) + time_l * time_mix;
      float wet_r = dry_r * (1.0f - time_mix) + time_r * time_mix;

      // Volume envelope with smooth slew
      float target_vol = evalVolGain(*state, state.active_vol_slot, phase, cycle_beats);
      state.smoothed_vol += vol_alpha * (target_vol - state.smoothed_vol);
      float vol_gain = (1.0f - vol_mix) + state.smoothed_vol * vol_mix;

      wet_l *= vol_gain;
      wet_r *= vol_gain;

      out_l[i] = dry_l * (1.0f - dry_wet) + wet_l * dry_wet;
      out_r[i] = dry_r * (1.0f - dry_wet) + wet_r * dry_wet;

      state.write_pos = (state.write_pos + 1) & kChronoCutBufMask;
    }

    state.fallback_beats = block_start_beats + cast(double)num_samples * beats_per_sample;
  }

}
