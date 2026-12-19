# Hibiki Audio Engine Expansion Roadmap (v2.6 — Tempo Detection, Time-Stretching & Crossfades)

This roadmap expands Hibiki's audio processing, warping, and non-destructive timeline editing capabilities on top of the existing `@nogc` D time-stretching foundation (`engine/core/time_stretch.d`), `@pocketfft`, `AudioEditor`, and `gui_d` (`TimelineCanvasWidget`).

```
[Phase A] Tempo Detection, Onset Detection & Auto-Warp       [DONE]
    │  Multi-band onset strength -> Autocorrelation BPM -> Auto WarpMarkers
    ▼
[Phase B] High-Quality Time-Stretching & Independent Pitch   [DONE]
    │  Phase-Locked Vocoder (Complex / Formant) + Transient Beats + Pitch (st/ct)
    ▼
[Phase C] Non-Destructive Fades, Auto-Crossfades & Clip DSP  [DONE]
    │  Equal-Power/Linear/S-Curve Fades & Overlap Crossfades + Clip Gain/Reverse
    ▼
[Phase D] Edison-Style AudioEditor GUI & Audio-to-MIDI       [IN PROGRESS]
    │  gui_d Spectrogram/Waveform Editor + Drum & Monophonic Melody Extraction
    ▼
[Phase E] Audio Recording & Take Comping                     [PLANNED]
       miniaudio Capture + Latency Compensation + Loop Take Lanes
```

---

## Phase A: Tempo Detection, Onset Detection & Auto-Warp — DONE

Zero-dependency `@nogc` D analysis module (`engine/core/audio_analysis.d`) shared by Timeline auto-warp, `BEATS_TRANSIENT` stretching, and `Kizami` slicing:

- [x] **Onset / Transient Detector** (`detectOnsets`):
  - Frame-based multi-band log-energy flux (low / mid / high split) with half-wave rectification and adaptive median-offset peak picking.
  - Minimum inter-onset interval (IOI) debouncing to avoid double triggers.
- [x] **BPM Estimator** (`detectTempoBpm`):
  - Autocorrelation of the onset strength function (OSF) weighted with a musical tempo prior (60–180 BPM), parabolic peak interpolation, half/double-time disambiguation, and normalized confidence score (`[0.0 .. 1.0]`).
- [x] **Downbeat Alignment & Auto-Warp Markers** (`buildAutoWarpMarkers`):
  - Estimates first-beat phase offset and generates evenly or beat-tracked `WarpMarker[]` anchors snapping audio clips to the project grid.
- [x] **Engine & GUI Integration**:
  - Add `Detect BPM` / `Auto-Warp to Project` / `Match Project Tempo` actions to audio clips in `gui_d/timeline_view.d` and `engine/commands/`.
  - Render subtle transient markers on warped audio clip waveforms.

---

## Phase B: High-Quality Time-Stretching & Independent Pitch Shifting — DONE

Upgraded `engine/core/time_stretch.d`, `engine/core/time_stretch.hpp`, `pb/core.proto`, and `gui_d/timeline_view.d`:

| Mode | Algorithm | Best For |
|---|---|---|
| `RESAMPLE` | 4-point Catmull-Rom cubic Hermite interpolation | Tape-style pitch-coupled speed changes |
| `BEATS_TRANSIENT` | Crest-gated transient-preserving WSOLA | Drum loops & percussive stems |
| `TONAL_STRETCH` | 1024-pt low-latency Phase Vocoder | Monophonic instruments, bass, vocals |
| `COMPLEX` | 2048-pt Laroche-Dolson Identity Phase-Locked Phase Vocoder + spectral-flux transient phase reset | Polyphonic mixes, chords, pads & large stretches |

- [x] Per-clip non-destructive `pitch_semitones` (`-24 .. +24`) with cubic Hermite resampling and full 5-mode Alt-click selector (`OFF / RSP / BTS / TNL / CPX`) on Timeline audio clips.

---

## Phase C: Non-Destructive Clip Fades, Automatic Crossfades & Clip DSP — DONE

- [x] **Per-Clip Non-Destructive Fades** (`pb/core.proto`, `engine/core/track.hpp`, `engine/playback_mixer.d`, `engine/core/project.cpp`):
  - `fade_in_sec`, `fade_out_sec`, and `FadeCurveType` (`LINEAR`, `EQUAL_POWER` sin/cos, `S_CURVE`, `LOG_EXP`).
  - Zero-allocation sample-accurate envelope evaluation in the real-time audio render loop.
- [x] **Automatic & Manual Crossfades**:
  - Automatically detect overlapping audio clips on the same track and apply complementary equal-power (`cos`/`sin`) crossfade gains across the overlap region (eliminating clicks/pops without extra tracks).
  - Support interactive corner fade-handle dragging and clear X-fade curve + `XF` badge visualization overlaid on overlapping clips in `gui_d/timeline_view.d`.
- [x] **Per-Clip Gain, Reverse & Full Warp-Mode Selector**:
  - Non-destructive per-clip gain (`-24 dB .. +24 dB`) and one-click `REV` toggle pill in `gui_d/timeline_view.d` (`ACTION_SET_CLIP_DSP`, undoable).

---

## Phase D: AudioEditor (`Edison`-Style) GUI & Audio-to-MIDI — IN PROGRESS

- [ ] Expose existing C++ `AudioEditor` (`engine/core/audio_editor.hpp`: Normalize, Reverse, Fade, Trim, Gain, Convolve, Blur, Spectrogram) inside a floating `gui_d` editor window.
- [x] **Audio-to-MIDI** (`engine/core/audio_analysis.d`, `ACTION_AUDIO_TO_MIDI`):
  - Drum-to-MIDI extraction (`d_extract_drums_to_midi`) using Phase A onset detection + 3-band energy classification (GM Kick 36 / Snare 38 / Hi-Hat 42).
  - Monophonic melody-to-MIDI extraction (`d_extract_melody_to_midi`) using YIN pitch tracking (`estimatePitchYin`) with note-duration merging and undoable MIDI track creation.

---

## Phase E: Audio Recording & Take Comping — PLANNED

- [ ] Live audio capture via `miniaudio` input device with input monitoring and automatic round-trip latency compensation.
- [ ] Punch-in / punch-out and loop-record take lanes with quick-swipe comping (reusing Phase C automatic crossfades at comp boundaries).
