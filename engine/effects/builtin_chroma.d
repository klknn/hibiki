module engine.effects.builtin_chroma;

import core.stdc.math : floorf, log2f;
import engine.core.math : clampVal;

extern (C++,"hibiki") {

  enum kChromaTotalParams = 2;
  enum kChromaBufSize = 2048;
  enum kChromaHalfWin = 1024;
  enum kChromaHopSize = 512;

  enum ChromaParamId : uint {
    PARAM_REF_A4 = 0,
    PARAM_ENABLE = 1,
  }

  struct ChromaDspState {
    double[kChromaTotalParams] params = 0.0;
    bool enabled = true;

    float[kChromaBufSize] ring = 0.0f;
    float[kChromaBufSize] frame = 0.0f;
    float[kChromaHalfWin] cmnd = 0.0f;
    int ring_pos = 0;
    int hop_count = 0;
    int total_samples = 0;

    float detected_hz = 0.0f;
    int midi_note = 0;
    float cents_offset = 0.0f;
    float confidence = 0.0f;

    void reset() nothrow @nogc @safe {
      params[ChromaParamId.PARAM_REF_A4] = 0.5; // 440.0 Hz (415..465 Hz)
      params[ChromaParamId.PARAM_ENABLE] = 1.0;
      enabled = true;
      foreach (i; 0 .. kChromaBufSize) {
        ring[i] = 0.0f;
        frame[i] = 0.0f;
      }
      foreach (i; 0 .. kChromaHalfWin)
        cmnd[i] = 1.0f;
      ring_pos = 0;
      hop_count = 0;
      total_samples = 0;
      detected_hz = 0.0f;
      midi_note = 0;
      cents_offset = 0.0f;
      confidence = 0.0f;
    }

    void analyzeYin(double sample_rate) nothrow @nogc @trusted {
      // Linearize ring buffer oldest -> newest into frame[]
      foreach (i; 0 .. kChromaBufSize) {
        int idx = (ring_pos + i) & (kChromaBufSize - 1);
        frame[i] = ring[idx];
      }

      // Check RMS gate to ignore silence
      double energy = 0.0;
      foreach (i; 0 .. kChromaHalfWin) {
        energy += cast(double)frame[i] * frame[i];
      }
      if (energy / kChromaHalfWin < 1e-6) {
        confidence = 0.0f;
        return;
      }

      // YIN Step 1 & 2: Difference function + Cumulative Mean Normalized Difference
      cmnd[0] = 1.0f;
      double running_sum = 0.0;
      const int min_tau = 16; // ~2756 Hz @ 44.1 kHz
      const int max_tau = kChromaHalfWin - 2; // ~43 Hz @ 44.1 kHz

      foreach (tau; 1 .. max_tau + 1) {
        double diff = 0.0;
        foreach (j; 0 .. kChromaHalfWin) {
          double d = cast(double)frame[j] - cast(double)frame[j + tau];
          diff += d * d;
        }
        running_sum += diff;
        if (running_sum > 1e-12) {
          cmnd[tau] = cast(float)(diff * tau / running_sum);
        } else {
          cmnd[tau] = 1.0f;
        }
      }

      // YIN Step 3: Absolute threshold search (0.15)
      const float threshold = 0.15f;
      int tau_est = -1;
      for (int tau = min_tau; tau < max_tau; ++tau) {
        if (cmnd[tau] < threshold) {
          while (tau + 1 < max_tau && cmnd[tau + 1] < cmnd[tau]) {
            tau += 1;
          }
          tau_est = tau;
          break;
        }
      }

      // Fallback: global minimum
      if (tau_est < 0) {
        float best = 1e9f;
        for (int tau = min_tau; tau < max_tau; ++tau) {
          if (cmnd[tau] < best) {
            best = cmnd[tau];
            tau_est = tau;
          }
        }
      }

      if (tau_est < min_tau || tau_est >= max_tau) {
        confidence = 0.0f;
        return;
      }

      // YIN Step 4: Parabolic interpolation for sub-sample precision
      const float s0 = cmnd[tau_est - 1];
      const float s1 = cmnd[tau_est];
      const float s2 = cmnd[tau_est + 1];
      const float denom = 2.0f * (2.0f * s1 - s2 - s0);
      float better_tau = cast(float)tau_est;
      if (denom > 1e-9f || denom < -1e-9f) {
        float delta = (s2 - s0) / denom;
        better_tau += clampVal(delta, -0.5f, 0.5f);
      }

      const float sr = cast(float)(sample_rate > 1000.0 ? sample_rate : 44100.0);
      const float hz = sr / better_tau;
      const float conf = clampVal(1.0f - s1, 0.0f, 1.0f);

      if (hz >= 20.0f && hz <= 4000.0f && conf > 0.5f) {
        detected_hz = hz;
        confidence = conf;
        const float ref_a4 = 415.0f + cast(float)(params[ChromaParamId
            .PARAM_REF_A4] * 50.0);
        const float midi_f = 69.0f + 12.0f * log2f(hz / ref_a4);
        const int note = cast(int)floorf(midi_f + 0.5f);
        midi_note = clampVal(note, 0, 127);
        cents_offset = (midi_f - cast(float)note) * 100.0f;
      } else {
        confidence = conf;
      }
    }
  }

  ChromaDspState* d_chroma_create() nothrow @nogc @trusted {
    import core.stdc.stdlib : malloc;

    auto s = cast(ChromaDspState*)malloc(ChromaDspState.sizeof);
    if (s !is null) {
      *s = ChromaDspState.init;
      s.reset();
    }
    return s;
  }

  void d_chroma_destroy(ChromaDspState* state) nothrow @nogc @trusted {
    import core.stdc.stdlib : free;

    if (state !is null)
      free(state);
  }

  void d_chroma_reset(ChromaDspState* state) nothrow @nogc @safe {
    if (state !is null)
      state.reset();
  }

  void d_chroma_set_parameter(ChromaDspState* state, uint id, double value) nothrow @nogc @safe {
    if (state is null || id >= kChromaTotalParams)
      return;
    state.params[id] = clampVal(value, 0.0, 1.0);
    if (id == ChromaParamId.PARAM_ENABLE)
      state.enabled = state.params[id] >= 0.5;
  }

  double d_chroma_get_parameter(const(ChromaDspState)* state, uint id) nothrow @nogc @safe {
    if (state is null || id >= kChromaTotalParams)
      return 0.0;
    return state.params[id];
  }

  float d_chroma_get_detected_hz(const(ChromaDspState)* state) nothrow @nogc @safe {
    return state !is null ? state.detected_hz : 0.0f;
  }

  int d_chroma_get_midi_note(const(ChromaDspState)* state) nothrow @nogc @safe {
    return state !is null ? state.midi_note : 0;
  }

  float d_chroma_get_cents_offset(const(ChromaDspState)* state) nothrow @nogc @safe {
    return state !is null ? state.cents_offset : 0.0f;
  }

  float d_chroma_get_confidence(const(ChromaDspState)* state) nothrow @nogc @safe {
    return state !is null ? state.confidence : 0.0f;
  }

  void d_chroma_process(ChromaDspState* state, const(float)* in_l, const(
      float)* in_r, float* out_l, float* out_r, int num_samples, double sample_rate) nothrow @nogc @trusted {
    if (state is null || out_l is null || out_r is null || num_samples <= 0)
      return;

    // Bit-exact audio passthrough
    if (in_l !is null && in_l !is out_l)
      out_l[0 .. num_samples] = in_l[0 .. num_samples];
    if (in_r !is null && in_r !is out_r)
      out_r[0 .. num_samples] = in_r[0 .. num_samples];

    if (!state.enabled)
      return;

    foreach (i; 0 .. num_samples) {
      const float mono = 0.5f * (out_l[i] + out_r[i]);
      state.ring[state.ring_pos] = mono;
      state.ring_pos = (state.ring_pos + 1) & (kChromaBufSize - 1);
      state.total_samples += 1;
      state.hop_count += 1;
      if (state.total_samples >= kChromaBufSize && state.hop_count >= kChromaHopSize) {
        state.hop_count = 0;
        state.analyzeYin(sample_rate);
      }
    }
  }
}
