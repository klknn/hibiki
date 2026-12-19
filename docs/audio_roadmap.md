# Hibiki Audio Engine Expansion Roadmap (v2.6 — Tempo Detection, Time-Stretching & Crossfades)

This roadmap expands Hibiki's audio processing, warping, and non-destructive timeline editing capabilities on top of the existing `@nogc` D time-stretching foundation (`engine/core/time_stretch.d`), `@pocketfft`, `AudioEditor`, and `gui_d` (`TimelineCanvasWidget`).

```
[Phase A] Tempo Detection, Onset Detection & Auto-Warp       [IN PROGRESS]
    │  Multi-band onset strength -> Autocorrelation BPM -> Auto WarpMarkers
    ▼
[Phase B] High-Quality Time-Stretching & Independent Pitch   [PLANNED]
    │  Phase-Locked Vocoder (Complex / Formant) + Transient Beats + Pitch (st/ct)
    ▼
[Phase C] Non-Destructive Fades, Auto-Crossfades & Clip DSP  [PLANNED]
    │  Equal-Power/Linear/S-Curve Fades & Overlap Crossfades + Clip Gain/Reverse
    ▼
[Phase D] Edison-Style AudioEditor GUI & Audio-to-MIDI       [PLANNED]
    │  gui_d Spectrogram/Waveform Editor + Drum & Monophonic Melody Extraction
    ▼
[Phase E] Audio Recording & Take Comping                     [PLANNED]
       miniaudio Capture + Latency Compensation + Loop Take Lanes
```

---

## Phase A: Tempo Detection, Onset Detection & Auto-Warp — IN PROGRESS

Zero-dependency `@nogc` D analysis module (`engine/core/audio_analysis.d`) shared by Timeline auto-warp, `BEATS_TRANSIENT` stretching, and `Kizami` slicing:

- [ ] **Onset / Transient Detector** (`detectOnsets`):
  - Frame-based multi-band log-energy flux (low / mid / high split) with half-wave rectification and adaptive median-offset peak picking.
  - Minimum inter-onset interval (IOI) debouncing to avoid double triggers.
- [ ] **BPM Estimator** (`detectTempoBpm`):
  - Autocorrelation of the onset strength function (OSF) weighted with a musical tempo prior (60–180 BPM), parabolic peak interpolation, half/double-time disambiguation, and normalized confidence score (`[0.0 .. 1.0]`).
- [ ] **Downbeat Alignment & Auto-Warp Markers** (`buildAutoWarpMarkers`):
  - Estimates first-beat phase offset and generates evenly or beat-tracked `WarpMarker[]` anchors snapping audio clips to the project grid.
- [ ] **Engine & GUI Integration**:
  - Add `Detect BPM` / `Auto-Warp to Project` / `Match Project Tempo` actions to audio clips in `gui_d/timeline_view.d` and `engine/commands/`.
  - Render subtle transient markers on warped audio clip waveforms.

---

## Phase B: High-Quality Time-Stretching & Independent Pitch Shifting — PLANNED

Upgrade `engine/core/time_stretch.d` and `pb/core.proto`:

| Mode | Algorithm | Best For |
|---|---|---|
| `RESAMPLE` | Cubic Hermite / windowed-sinc interpolation | Tape-style pitch-coupled speed changes |
| `BEATS_TRANSIENT` | Onset-locked transient preservation + decay/loop fill | Drum loops & percussive stems |
| `TONAL_STRETCH` | Cross-correlation WSOLA | Monophonic instruments, bass, vocals |
| `COMPLEX` / `COMPLEX_PRO` | `@pocketfft` Phase-Locked Phase Vocoder + cepstral formant preservation | Polyphonic mixes, pads, large stretches & formant-clean vocal pitch shifts |

- [ ] Per-clip non-destructive `pitch_semitones` (`-24 .. +24`), `pitch_cents` (`-50 .. +50`), and `preserve_formants` flag.

---

## Phase C: Non-Destructive Clip Fades, Automatic Crossfades & Clip DSP — PLANNED

- [ ] **Per-Clip Non-Destructive Fades** (`pb/core.proto`, `engine/core/clip.hpp`, `engine/core/project.cpp`):
  - `fade_in_sec`, `fade_out_sec`, and `FadeCurveType` (`LINEAR`, `EQUAL_POWER` sin/cos, `S_CURVE`, `LOG_EXP`).
  - Zero-allocation sample-accurate envelope evaluation in the real-time audio render loop.
- [ ] **Automatic & Manual Crossfades**:
  - Automatically detect overlapping audio clips on the same track and apply complementary equal-power (`cos`/`sin`) crossfade gains across the overlap region (eliminating clicks/pops without extra tracks).
  - Support manual crossfade curve adjustment and crossfade region dragging in `gui_d/timeline_view.d`, with clear X-fade curve visualization overlaid on overlapping clips.
- [ ] **Per-Clip Gain, Reverse & Full Warp-Mode Selector**:
  - Draggable clip gain line (`-24 dB .. +24 dB`) scaling the waveform preview live, one-click non-destructive `REV`, and full warp-mode menu (`OFF / Resample / Beats / Tonal / Complex`).

---

## Phase D: AudioEditor (`Edison`-Style) GUI & Audio-to-MIDI — PLANNED

- [ ] Expose existing C++ `AudioEditor` (`engine/core/audio_editor.hpp`: Normalize, Reverse, Fade, Trim, Gain, Convolve, Blur, Spectrogram) inside a floating `gui_d` editor window.
- [ ] **Audio-to-MIDI**:
  - Drum-to-MIDI extraction using Phase A onset detection + band energy classification (Kick / Snare / Hat).
  - Monophonic melody-to-MIDI extraction using YIN pitch tracking.

---

## Phase E: Audio Recording & Take Comping — PLANNED

- [ ] Live audio capture via `miniaudio` input device with input monitoring and automatic round-trip latency compensation.
- [ ] Punch-in / punch-out and loop-record take lanes with quick-swipe comping (reusing Phase C automatic crossfades at comp boundaries).
