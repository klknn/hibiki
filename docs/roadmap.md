# Hibiki DAW Development Roadmap (v2.3 — Stability, Testing & Built-in Device UI)

**Primary GUI**: `gui_d/` (`dlangui` + LDC2, 1280×820 workspace @ 450+ FPS).  
(`gui_dplug/` remains in-repo as a reference/experimental prototype; rendering & UX ideas such as metallic knobs, SVG vector icons, and draw caches are backported into `gui_d/`.)

```
[Phase 1] Coverage & Test Infrastructure        [DONE]
    │  LDC2 --cov -> Bazel LCOV / tools/coverage.sh
    ▼
[Phase 2] Integration Tests & Stability         [DONE]
    │  IPC E2E / gui_d headless UI / MIDI & 40-plugin DSP stress + NaN fixes
    ▼
[Phase 3] Built-in Device UI Refactor & Polish  [DONE]
    │  Split 7,282-line device_panels.d / Swing-ref UI polish / A/B compare / PNG snapshots
    ▼
[Phase 4] Core Architecture Hardening (v2.md)   [DONE]
    │  Delta Undo audit / Sidechain Auto-PDC test / Save-Restart-Load E2E / SSOT guards
    ▼
[Phase 5] Next Horizon (v2.4)                   [DONE]
    │  CI Gate / Piano Roll SSOT / Live DSP Telemetry / User Preset Persistence
    ▼
[Phase 6] Polish, Resilience & Coverage Lift    [DONE]
       Remaining 10 Devices / IPC Resilience / Preset Delete UX / 82.2% Coverage (0 LOW files)
```

---

## Commands

```bash
# Run all tests (opt mode)
bazel test //... -c opt

# Run unified coverage report (gui_d, engine, pb, dproto)
./tools/coverage.sh

# Run coverage on a specific package
./tools/coverage.sh //gui_d:all

# Format all C++, Java, D, BUILD, and proto files
./tools/format.sh
```

---

## Phase 1: Coverage & Test Infrastructure — DONE

- [x] Native Bazel `bazel coverage` integration for D (`tools/d_rules/defs.bzl`):
  - Instruments workspace D targets with LDC2 `--cov` when `coverage_enabled` is active.
  - Wraps `d_test` binaries to collect `.lst` files (including child `d_binary` subprocesses like `engine/hbk-play`) and emit LCOV into `$COVERAGE_OUTPUT_FILE`.
  - Links C++ gcov runtime (`-Xcc=--coverage`) when D executables link instrumented C++ libraries.
- [x] Added `tools/coverage.sh` for package-level and per-file sorted coverage summaries (plus optional `--html` via `genhtml`).
- [x] Verified baseline (`beaf21e`, 95/95 tests passing):

| Package | Hit | Total | Baseline Coverage |
|---|---:|---:|---:|
| `dproto` | 128 | 128 | 100.0% |
| `engine` (D) | 3,275 | 4,414 | 74.2% |
| `gui_d` | 13,041 | 16,346 | 79.8% |
| `pb` | 141 | 226 | 62.4% |
| **TOTAL** | **16,585** | **21,114** | **78.5%** |

### Identified Baseline Weak Spots
- `engine/core/midi.d`: 0.0% (0/101)
- `gui_d/workspace.d`: 53.3% (284/533)
- `gui_d/piano_roll.d`: 57.8% (379/656)
- `gui_d/channel_rack.d`: 58.0% (298/514)
- `gui_d/toolbar.d`: 64.5% (260/403)
- `gui_d/plugin_window.d`: 68.6% (818/1192)

---

## Phase 2: Integration Tests & Stability Hardening — DONE

- [x] **MIDI parser unit tests** (`engine/core/core_d_test.d`): `engine/core/midi.d` coverage **0.0% → 94.1%** (SMF multi-track, running status, VLQ, meta/sysex skipping, malformed/truncated inputs).
- [x] **Headless `gui_d` UI integration test** (`//gui_d:gui_headless_ui_test`, runs in 0.2s):
  - Headless `dlangui` FreeType + `DrawableCache` + `createDefaultTheme` harness.
  - Full workspace layout presets (`DEFAULT_FL`, `TILE_ALL`, `PRODUCTION`, `MIXING`, `FOCUS_PLAYLIST`) × 3 viewports, floating window Z-order/drag/resize/toggle.
  - Synthetic mouse/keyboard event flows for `Toolbar`, `ChannelRack`, `PianoRoll`, `Timeline`, `Mixer`, `Browser`, `PluginWrapper`.
  - Render + knob-drag + pill-click + preset smoke test across all 41 `BuiltinDeviceKind` panels.
  - Coverage gains: `gui_d` **79.8% → 82.6%** (`workspace.d` 53.3% → 74.5%, `toolbar.d` 64.5% → 81.1%, `piano_roll.d` 57.8% → 70.7%, `device_panels.d` 84.9% → 86.6%).
- [x] **40-plugin DSP stress test & NaN/Inf fixes** (`//engine/core:builtin_dsp_stress_test`, runs in 0.2s):
  - Verified all 40 built-in synths and FX against 0-frame, 1-sample, 44.1k–192kHz sample rates, subnormal/impulse inputs, and extreme/out-of-range parameter sweeps.
  - Fixed real DSP bugs uncovered by the stress test:
    - `engine/effects/builtin_phaser.d`: clamped allpass frequency to `0.45 * sample_rate` (previously exceeded Nyquist and went unstable → NaN/Inf).
    - `engine/instruments/builtin_film.cpp`: bounded RM feedback factor (`[-4, 4]`) to prevent exponential divergence → NaN/Inf.
    - `engine/effects/builtin_eq.d`, `builtin_hott.d`, `builtin_phaser.d`, `engine/instruments/builtin_epiano.cpp`, `builtin_film.cpp`: clamped `setParameterValue` inputs and guarded against NaN.

---

## Phase 3: Built-in Device UI Refactor & Visual Upgrade — DONE

- [x] Split monolithic `gui_d/device_panels.d` (7,282 lines) into modular `gui_d/devices/`:
  - `common.d` (types, `BuiltinDeviceKind`, `DeviceLayout`, DSP/EQ math, formatters, shared draw helpers)
  - `presets.d` (factory presets & `applyBuiltinDevicePreset`)
  - `layout.d` (`buildBuiltinDeviceLayout`)
  - `render.d` (`drawBuiltinDevicePanel`)
  - `input.d` (`handleBuiltinDeviceMouse`)
  - `gui_d/device_panels.d` kept as a backwards-compatible public re-export facade + unit tests.
- [x] Added zero-dependency headless PNG snapshot generator (`//gui_d:device_snapshots` in `gui_d/device_snapshots.d`) for visual review & regression checking.
- [x] Upgraded shared device UI visuals (first visual pass):
  - `gui_d/theme.d` (`drawRotaryKnob`): machined metallic dual-ring cap, recessed shadow well, radial tick dots, glowing accent arc halo, luminous pointer tip across all 40+ built-in devices.
  - `gui_d/devices/render.d` & `gui_d/devices/layout.d`: translucent curve fills & glowing halos for EQ and Compressor/Limiter, threshold crosshair, widened EQ inspector (`Freq / Gain / Q` no longer collide), replaced missing HOTT Unicode glyph with drawn cyan LED badge, fixed Sylph `SUB · KICK · MOD` header clipping.
- [x] Upgraded flagship & Swing-era classic device UIs (second visual pass, referencing `src/main/java/hibiki/ui/panels/devices/*.java`):
  - **PluginWrapper A/B Compare** (`gui_d/plugin_window.d`): unified `A`/`B` state compare button in the plugin header (L-click toggles A/B parameter snapshots; R-click copies active slot to alternate slot) across all 40+ built-in devices and VST3 plugins.
  - **Prism WT / Nebula / ChronoCut / Kumi**: fixed Prism WT `OSC A/B` title overlap with bank pills, added shaded glowing wavetable & ADSR curves, Nebula grain glow halos & playhead beam, ChronoCut smooth column-interpolated fill & clean header padding, Kumi per-chain colored accent stripes & serial signal-flow arrows.
  - **Swing Classics (`Maxim`, `FilM`, `Drum Machine`, `Delay`, `Reverb`, `DR-8`, `Acid Bass`)**: Maxim knee/ratio/ceiling transfer curve + 4-band L/M/H/M meter strip, FilM shaded ADSR + crisp 6×12 FM/RM matrix dividers/caps, Drum Machine MPC color-coded pads + MIDI note badges + trigger LEDs, Delay stereo L/R glow taps + decay envelope, Reverb pre-delay gap + early-reflection ticks + shaded decay tail, DR-8 authentic TR-808 per-drum color scheme & module badge, Acid Bass `SLIDE`/`ACC` label spacing fix.
  - Expanded `//gui_d:device_snapshots` with `swing_classics_sheet.png` and `swing_remaining_sheet.png` contact sheets.
- [x] Upgraded remaining Swing-ported devices (third visual pass):
  - **Vocodey**: dedicated 16-band formant filterbank bargraph (cyan-to-orange gradient + peak caps).
  - **Phaser & Chorus**: dual stereo phase-offset L/R modulation curves with shaded fills & glow halos.
  - **StereoWidth & EPiano & Bitcrusher**: dedicated Lissajous vectorscope, Rhodes tine/bark damped bell waveform, and shaded quantized staircase visualizer.
  - **Envelope Shaper, 3xOsc, Sampler, Organ**: smooth column-interpolated fills, glowing nodes, Sampler ghost waveform + `S`/`E` grab flags, and Hammond drawbar handle caps.

---

## Phase 4: Core Architecture Hardening (`docs/v2.md`) — DONE

- [x] **Delta Transaction Log Audit**: Verified 100% of `engine/commands/` uses `UndoTransaction` + `DeltaOp` (`pushTransaction`), with zero remaining full-snapshot `pushState`/`captureState` calls.
- [x] **Engine SSOT Tightening** (`gui_d/plugin_window.d`): Guarded `toggleAbCompare` local parameter writes with `!model_.engineConnected` so connected sessions strictly apply via Engine `StateSync`.
- [x] **Sidechain Auto-PDC Exact Sample-Alignment Test** (`engine/core/project_test.cpp` — `PdcAlignsSidechainInputWithDelayedMainTrack`): Verified Auto-PDC delays a 0-latency sidechain source by exactly 256 samples to phase-align with a 256-sample delayed main track (`max_diff < 1e-6`).
- [x] **Save → Engine Restart → Load E2E Round-Trip** (`gui_d/e2e_ipc_test.d`): Persists live project to `.hbk`, terminates `hbk-play`, spawns a fresh `hbk-play` process, loads `.hbk`, and verifies full `TransportModel` ⇄ Engine `Project` snapshot parity.

---

## Phase 5: Next Horizon (v2.4) — DONE

- [x] **CI Coverage & Regression Gate** (`.github/workflows/ci.yml`): Updated GitHub Actions CI for `gui_d` + `engine` + `pb` + `dproto` on macOS & Linux (`bazel build/test -c opt`, `./tools/coverage.sh` summary to `$GITHUB_STEP_SUMMARY`, Codecov upload, plus legacy Java matrix).
- [x] **Piano Roll Engine SSOT** (`gui_d/piano_roll.d`): Guarded `syncActiveNotesToChannel()` and discrete note edits (`DELETE`, `SLICE`, `KeyCode.DEL/BACK`) with `!model_.engineConnected` so connected sessions strictly apply via Engine `StateSync` (covered by unit test).
- [x] **Live DSP Telemetry in Device UIs** (`gui_d/devices/render.d` + `gui_d/headless_ui_test.d`): Wired real-time per-band `meterLowInDb`/`meterMidInDb`/`meterHighInDb`/`meterOutDb`, red Gain-Reduction drop-down bars, and bouncing transfer-curve dot into `Maxim`, and live 16-band `specOutDb`/`telemetry.spectrumBins` into `Vocodey` (verified in `gui_headless_ui_test`).
- [x] **Per-Device User Preset Save/Load** (`gui_d/devices/presets.d` + `gui_d/plugin_window.d`): Added JSON user preset persistence (`~/.hibiki/presets/<device>/*.json`) integrated into `PluginWrapperWidget`'s preset dropdown (`★` user presets + `+ Save User Preset`), with Engine SSOT support and round-trip unit test in `gui_headless_ui_test.d`.

---

## Phase 6: Remaining Device Polish, IPC Resilience & Coverage Lift (v2.5) — DONE

- [x] **Remaining 10 v2.1/v2.2 Device UIs + EQ Live FFT Check** (`gui_d/devices/render.d`, `gui_d/device_snapshots.d`):
  - Added all 10 remaining devices (`Flare`, `VeloFilter`, `Gator`, `Spectra`, `Chroma`, `Kasset`, `DriftShift`, `Resona`, `Harmonia`, `Kizami`) and `v2_devices_sheet.png` to `//gui_d:device_snapshots`.
  - Verified `EQ` live `specInDb`/`specOutDb` FFT shaded overlay is wired, and polished `Kizami` (dark LCD, grid, zero-axis hairline, clean header).
- [x] **IPC Resilience & Low-Coverage Hardening** (`engine/ipc/ipc.d`, `gui_d/e2e_ipc_test.d`, `gui_d/headless_ui_test.d`):
  - Added full `@nogc` C-ABI notification encoder & null/zero-cap error tests in `engine/ipc/ipc.d` (**56.1% → 100.0%**).
  - Added post-disconnect `sendRequest()` resilience verification in `gui_d/e2e_ipc_test.d`.
  - Expanded `ChannelRackWidget` coverage in `gui_d/headless_ui_test.d` (**58.0% → 67.5%**: Graph Editor modes/drag, right-click step erase, header controls).
- [x] **User Preset Delete Management UX** (`gui_d/devices/presets.d`, `gui_d/plugin_window.d`):
  - Added `deleteUserDevicePreset` + `Delete User Preset` submenu (`✕ <name>`) in `PluginWrapperWidget` preset dropdown + unit test.
- [x] **Phase 6 Coverage Re-Baseline** (zero `[LOW]` files remaining across all D packages):

| Package | Hit | Total | Baseline (`beaf21e`) | Phase 6 |
|---|---:|---:|---:|---:|
| `dproto` | 128 | 128 | 100.0% | **100.0%** |
| `engine` (D) | 3,002 | 3,794 | 74.2% | **79.1%** (+4.9%) |
| `gui_d` | 14,353 | 17,292 | 79.8% | **83.0%** (+3.2%) |
| `pb` | 141 | 226 | 62.4% | **62.4%** |
| **TOTAL** | **17,624** | **21,440** | **78.5%** | **82.2%** (+3.7%) |

---

## Explicit Non-Goals / Deferred Decisions

- **CLAP plugin hosting**: Out of scope; focus on VST3 + 40+ native built-in devices.
- **`gui_dplug/` (`dplug:canvas`) as primary GUI**: Kept as an experimental/reference package; `gui_d/` (`dlangui`) is the primary desktop GUI.
- **Removing Java Swing (`src/main/java/`) or Android (`android/`)**: Retained for legacy compatibility, benchmarks, and UI reference.
- **Full C++ engine rewrite in D**: Hybrid D (core/DSP/proto/GUI) + C++ (VST3 host / `miniaudio` / `pocketfft` / select plugins) is retained intentionally.
