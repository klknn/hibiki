module engine.effects.builtin_driftshift;

import core.stdc.math : atan2, cos, fabs, floor, pow, sin, sqrt;
import core.stdc.stdlib : calloc, free;
import engine.core.math : clampVal, pi;

extern (C++,"hibiki") {

  enum kDriftTotalParams = 9;
  enum kPvFft = 1024;
  enum kPvMask = kPvFft - 1;
  enum kPvHop = 256;
  enum kPvBins = kPvFft / 2 + 1;
  enum double kTwoPi = 6.28318530717958647692;

  enum DriftShiftParamId {
    PARAM_MODE = 0,
    PARAM_SEMITONES = 1,
    PARAM_FINE_CENTS = 2,
    PARAM_FORMANT = 3,
    PARAM_FREQ_HZ = 4,
    PARAM_MIDI_TRACK = 5,
    PARAM_FEEDBACK = 6,
    PARAM_MIX = 7,
    PARAM_ENABLE = 8,
  }

  struct DriftShiftMidiEvent {
    int sample_offset;
    int pitch;
    float velocity;
    bool is_note_on;
  }

  __gshared immutable double[kDriftTotalParams] kDefaultDriftParams = [
    0.0, 0.5, 0.5, 0.0, 0.5, 0.0, 0.0, 1.0, 1.0
  ];

  // Olli Niemitalo 12-pole Hilbert transformer allpass coefficients (a^2)
  __gshared immutable double[4] kHilbertA = [
    0.6923878, 0.9360654322959, 0.9882295226860, 0.9987488452737
  ];
  __gshared immutable double[4] kHilbertB = [
    0.4021921162426, 0.8561710882420, 0.9722909545651, 0.9952884791278
  ];

  private double wrapPhaseD(double x) nothrow @nogc @safe {
    return x - kTwoPi * floor((x + pi) / kTwoPi);
  }

  private void fftRadix2D(double* re, double* im, int n, bool inverse) nothrow @nogc @trusted {
    int j = 0;
    for (int i = 1; i < n; ++i) {
      int bit = n >> 1;
      while ((j & bit) != 0) {
        j ^= bit;
        bit >>= 1;
      }
      j ^= bit;
      if (i < j) {
        double tr = re[i];
        re[i] = re[j];
        re[j] = tr;
        double ti = im[i];
        im[i] = im[j];
        im[j] = ti;
      }
    }

    for (int len = 2; len <= n; len <<= 1) {
      double ang = (inverse ? kTwoPi : -kTwoPi) / cast(double)len;
      double wlen_re = cos(ang);
      double wlen_im = sin(ang);
      int half = len >> 1;
      for (int i = 0; i < n; i += len) {
        double w_re = 1.0;
        double w_im = 0.0;
        for (int k = 0; k < half; ++k) {
          int u = i + k;
          int v = u + half;
          double u_re = re[u];
          double u_im = im[u];
          double v_re = re[v] * w_re - im[v] * w_im;
          double v_im = re[v] * w_im + im[v] * w_re;
          re[u] = u_re + v_re;
          im[u] = u_im + v_im;
          re[v] = u_re - v_re;
          im[v] = u_im - v_im;
          double nw_re = w_re * wlen_re - w_im * wlen_im;
          w_im = w_re * wlen_im + w_im * wlen_re;
          w_re = nw_re;
        }
      }
    }

    if (inverse) {
      double inv_n = 1.0 / cast(double)n;
      for (int i = 0; i < n; ++i) {
        re[i] *= inv_n;
        im[i] *= inv_n;
      }
    }
  }

  struct HilbertStage {
    double x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0;

    void reset() nothrow @nogc @safe {
      x1 = 0.0;
      x2 = 0.0;
      y1 = 0.0;
      y2 = 0.0;
    }

    double process(double x, double a2) nothrow @nogc @safe {
      double y = a2 * (x + y2) - x2;
      x2 = x1;
      x1 = x;
      y2 = y1;
      y1 = y;
      return y;
    }
  }

  struct HilbertChannel {
    HilbertStage[4] branch_a;
    HilbertStage[4] branch_b;
    double prev_a = 0.0;

    void reset() nothrow @nogc @safe {
      foreach (i; 0 .. 4) {
        branch_a[i].reset();
        branch_b[i].reset();
      }
      prev_a = 0.0;
    }

    void process(double x, out double out_i, out double out_q) nothrow @nogc @safe {
      double a = x;
      double b = x;
      foreach (i; 0 .. 4) {
        a = branch_a[i].process(a, kHilbertA[i]);
        b = branch_b[i].process(b, kHilbertB[i]);
      }
      out_i = b;
      out_q = prev_a;
      prev_a = a;
    }
  }

  struct PvChannel {
    float[kPvFft] in_ring = 0.0f;
    float[kPvFft] out_ring = 0.0f;
    double[kPvBins] prev_phase = 0.0;
    double[kPvBins] syn_phase = 0.0;
    int ring_pos = 0;
    int hop_count = 0;

    // Scratch arrays (zero allocation in process)
    double[kPvFft] fft_re = 0.0;
    double[kPvFft] fft_im = 0.0;
    double[kPvBins] ana_mag = 0.0;
    double[kPvBins] ana_freq = 0.0;
    double[kPvBins] env_buf = 0.0;
    double[kPvBins] syn_mag = 0.0;
    double[kPvBins] syn_freq = 0.0;
    double[kPvBins] syn_max_mag = 0.0;

    void reset() nothrow @nogc @safe {
      foreach (i; 0 .. kPvFft) {
        in_ring[i] = 0.0f;
        out_ring[i] = 0.0f;
      }
      foreach (i; 0 .. kPvBins) {
        prev_phase[i] = 0.0;
        syn_phase[i] = 0.0;
      }
      ring_pos = 0;
      hop_count = 0;
    }

    void processFrame(const(double)* win, double pitch_ratio, double formant) nothrow @nogc @trusted {
      // Load last kPvFft samples ending at ring_pos
      int start = (ring_pos - kPvFft) & kPvMask;
      foreach (n; 0 .. kPvFft) {
        fft_re[n] = cast(double)in_ring[(start + n) & kPvMask] * win[n];
        fft_im[n] = 0.0;
      }

      fftRadix2D(fft_re.ptr, fft_im.ptr, kPvFft, false);

      enum double kExpPhaseScale = kTwoPi * cast(double)kPvHop / cast(double)kPvFft;
      enum double kBinScale = cast(double)kPvFft / (kTwoPi * cast(double)kPvHop);

      foreach (k; 0 .. kPvBins) {
        double re = fft_re[k];
        double im = fft_im[k];
        double mag = sqrt(re * re + im * im);
        double phi = atan2(im, re);
        double dphi = wrapPhaseD(phi - prev_phase[k] - cast(double)k * kExpPhaseScale);
        prev_phase[k] = phi;
        ana_mag[k] = mag;
        ana_freq[k] = cast(double)k + dphi * kBinScale;
      }

      // Optional spectral envelope for formant preservation
      if (formant > 0.01) {
        foreach (k; 0 .. kPvBins) {
          int lo = k > 8 ? k - 8 : 0;
          int hi = k + 8 < kPvBins ? k + 8 : kPvBins - 1;
          double sum = 0.0;
          for (int j = lo; j <= hi; ++j)
            sum += ana_mag[j];
          env_buf[k] = sum / cast(double)(hi - lo + 1);
        }
      }

      foreach (k; 0 .. kPvBins) {
        syn_mag[k] = 0.0;
        syn_freq[k] = cast(double)k;
        syn_max_mag[k] = 0.0;
      }

      for (int k = 1; k < kPvBins - 1; ++k) {
        int dest = cast(int)(cast(double)k * pitch_ratio + 0.5);
        if (dest >= 1 && dest < kPvBins - 1) {
          double m = ana_mag[k];
          if (formant > 0.01) {
            double ratio_env = env_buf[dest] / (env_buf[k] + 1e-6);
            ratio_env = clampVal(ratio_env, 0.1, 4.0);
            m *= (1.0 - formant) + formant * ratio_env;
          }
          syn_mag[dest] += m;
          if (m > syn_max_mag[dest]) {
            syn_max_mag[dest] = m;
            syn_freq[dest] = ana_freq[k] * pitch_ratio;
          }
        }
      }

      // Synthesize phases & reconstruct Hermitian symmetric spectrum
      fft_re[0] = 0.0;
      fft_im[0] = 0.0;
      fft_re[kPvFft / 2] = 0.0;
      fft_im[kPvFft / 2] = 0.0;

      for (int k = 1; k < kPvFft / 2; ++k) {
        syn_phase[k] = wrapPhaseD(syn_phase[k] + syn_freq[k] * kExpPhaseScale);
        double re = syn_mag[k] * cos(syn_phase[k]);
        double im = syn_mag[k] * sin(syn_phase[k]);
        fft_re[k] = re;
        fft_im[k] = im;
        fft_re[kPvFft - k] = re;
        fft_im[kPvFft - k] = -im;
      }

      fftRadix2D(fft_re.ptr, fft_im.ptr, kPvFft, true);

      // Overlap-add into output ring buffer (4x Hann^2 COLA norm = 1.5)
      enum double kInvCola = 1.0 / 1.5;
      foreach (n; 0 .. kPvFft) {
        int idx = (ring_pos + n) & kPvMask;
        out_ring[idx] += cast(float)(fft_re[n] * win[n] * kInvCola);
      }
    }

    float processSample(float x, const(double)* win, double pitch_ratio, double formant) nothrow @nogc @trusted {
      in_ring[ring_pos] = x;
      float y = out_ring[ring_pos];
      out_ring[ring_pos] = 0.0f;
      ring_pos = (ring_pos + 1) & kPvMask;
      hop_count++;
      if (hop_count >= kPvHop) {
        hop_count = 0;
        processFrame(win, pitch_ratio, formant);
      }
      return y;
    }
  }

  struct DriftShiftDspState {
    double[kDriftTotalParams] params = 0.0;
    double sample_rate = 44100.0;
    bool enabled = true;

    double[kPvFft] hann_win = 0.0;
    PvChannel* pv_l = null;
    PvChannel* pv_r = null;

    HilbertChannel hilbert_l;
    HilbertChannel hilbert_r;

    double osc_phase = 0.0;
    double midi_freq_hz = 440.0;
    bool has_midi_note = false;
    float last_wet_l = 0.0f;
    float last_wet_r = 0.0f;

    void reset() nothrow @nogc @trusted {
      if (pv_l !is null)
        pv_l.reset();
      if (pv_r !is null)
        pv_r.reset();
      hilbert_l.reset();
      hilbert_r.reset();
      osc_phase = 0.0;
      has_midi_note = false;
      midi_freq_hz = 440.0;
      last_wet_l = 0.0f;
      last_wet_r = 0.0f;
    }
  }

  DriftShiftDspState* d_driftshift_create(double sample_rate) nothrow @nogc @trusted {
    auto s = cast(DriftShiftDspState*)calloc(1, DriftShiftDspState.sizeof);
    if (s is null)
      return null;
    s.sample_rate = sample_rate > 0.0 ? sample_rate : 44100.0;
    foreach (i; 0 .. kDriftTotalParams)
      s.params[i] = kDefaultDriftParams[i];
    s.enabled = true;
    foreach (n; 0 .. kPvFft) {
      s.hann_win[n] = 0.5 * (1.0 - cos(kTwoPi * cast(double)n / cast(double)kPvFft));
    }
    s.pv_l = cast(PvChannel*)calloc(1, PvChannel.sizeof);
    s.pv_r = cast(PvChannel*)calloc(1, PvChannel.sizeof);
    s.midi_freq_hz = 440.0;
    return s;
  }

  void d_driftshift_destroy(DriftShiftDspState* state) nothrow @nogc @trusted {
    if (state is null)
      return;
    if (state.pv_l !is null)
      free(state.pv_l);
    if (state.pv_r !is null)
      free(state.pv_r);
    free(state);
  }

  void d_driftshift_reset(DriftShiftDspState* state) nothrow @nogc @trusted {
    if (state !is null)
      state.reset();
  }

  void d_driftshift_set_parameter(DriftShiftDspState* state, uint id, double value) nothrow @nogc @safe {
    if (state is null || id >= kDriftTotalParams)
      return;
    state.params[id] = clampVal(value, 0.0, 1.0);
    if (id == DriftShiftParamId.PARAM_ENABLE)
      state.enabled = (value >= 0.5);
  }

  double d_driftshift_get_parameter(const DriftShiftDspState* state, uint id) nothrow @nogc @safe {
    return (state !is null && id < kDriftTotalParams) ? state.params[id] : 0.0;
  }

  int d_driftshift_get_latency_samples(const DriftShiftDspState* state) nothrow @nogc @safe {
    if (state is null)
      return 0;
    int mode = clampVal(cast(int)(state.params[DriftShiftParamId.PARAM_MODE] * 2.0 + 0.5),
        0, 2);
    return mode == 0 ? kPvFft : 0;
  }

  void d_driftshift_process(DriftShiftDspState* state, const(float)* in_l,
      const(float)* in_r,
      float* out_l, float* out_r, int num_samples, double sample_rate,
      const(DriftShiftMidiEvent)* events, int num_events) nothrow @nogc @trusted {
    if (state is null || num_samples <= 0)
      return;

    if (!state.enabled) {
      foreach (i; 0 .. num_samples) {
        out_l[i] = in_l !is null ? in_l[i] : 0.0f;
        out_r[i] = in_r !is null ? in_r[i] : 0.0f;
      }
      return;
    }

    double sr = sample_rate > 0.0 ? sample_rate : state.sample_rate;
    state.sample_rate = sr;

    int mode = clampVal(cast(int)(state.params[DriftShiftParamId.PARAM_MODE] * 2.0 + 0.5),
        0, 2);
    double semitones = (state.params[DriftShiftParamId.PARAM_SEMITONES] - 0.5) * 48.0;
    double fine_cents = (state.params[DriftShiftParamId.PARAM_FINE_CENTS] - 0.5) * 200.0;
    double formant = state.params[DriftShiftParamId.PARAM_FORMANT];
    double freq_norm = state.params[DriftShiftParamId.PARAM_FREQ_HZ];
    bool midi_track = state.params[DriftShiftParamId.PARAM_MIDI_TRACK] >= 0.5;
    float feedback = clampVal(cast(
        float)state.params[DriftShiftParamId.PARAM_FEEDBACK] * 0.85f, 0.0f, 0.85f);
    float mix = cast(float)state.params[DriftShiftParamId.PARAM_MIX];

    double pitch_ratio = pow(2.0, (semitones + fine_cents * 0.01) / 12.0);
    double freq_shift_hz = (freq_norm - 0.5) * 2000.0;
    double ring_freq_hz = freq_norm * 2000.0;

    int ev_idx = 0;

    foreach (i; 0 .. num_samples) {
      while (events !is null && ev_idx < num_events && events[ev_idx]
          .sample_offset <= i) {
        auto ev = events[ev_idx];
        if (ev.is_note_on && ev.velocity > 0.0f) {
          state.midi_freq_hz = 440.0 * pow(2.0, (cast(double)ev.pitch - 69.0) / 12.0);
          state.has_midi_note = true;
        }
        ev_idx++;
      }

      float dry_l = in_l !is null ? in_l[i] : 0.0f;
      float dry_r = in_r !is null ? in_r[i] : 0.0f;
      float src_l = dry_l + state.last_wet_l * feedback;
      float src_r = dry_r + state.last_wet_r * feedback;

      float wet_l = dry_l;
      float wet_r = dry_r;

      if (mode == 0) {
        // Pitch Mode (Phase Vocoder + Formant Preservation)
        if (state.pv_l !is null && state.pv_r !is null) {
          wet_l = state.pv_l.processSample(src_l, state.hann_win.ptr, pitch_ratio,
              formant);
          wet_r = state.pv_r.processSample(src_r, state.hann_win.ptr, pitch_ratio,
              formant);
        }
      } else if (mode == 1) {
        // Freq Mode (Hilbert-transform SSB frequency shifter)
        double il, ql, ir, qr;
        state.hilbert_l.process(cast(double)src_l, il, ql);
        state.hilbert_r.process(cast(double)src_r, ir, qr);

        double c = cos(kTwoPi * state.osc_phase);
        double s = sin(kTwoPi * state.osc_phase);
        wet_l = cast(float)(il * c - ql * s);
        wet_r = cast(float)(ir * c - qr * s);

        state.osc_phase += freq_shift_hz / sr;
        state.osc_phase -= floor(state.osc_phase);
      } else {
        // Ring Mode (internal or MIDI-tracked oscillator)
        double mod_hz = (midi_track && state.has_midi_note) ? state.midi_freq_hz : ring_freq_hz;
        float carrier = cast(float)sin(kTwoPi * state.osc_phase);
        wet_l = src_l * carrier;
        wet_r = src_r * carrier;

        state.osc_phase += mod_hz / sr;
        state.osc_phase -= floor(state.osc_phase);
      }

      state.last_wet_l = wet_l;
      state.last_wet_r = wet_r;

      out_l[i] = dry_l * (1.0f - mix) + wet_l * mix;
      out_r[i] = dry_r * (1.0f - mix) + wet_r * mix;
    }
  }

}
