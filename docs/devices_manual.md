# Hibiki Built-in Devices Manual (Instruments & Effects)

Reference manual for all **40 built-in instruments and audio effects** bundled with Hibiki DAW (plus 9 DR-8 analog drum modules and 4 native MIDI FX).  
Every screenshot below is rendered directly from the live `gui_d` (`dlangui`) UI via the headless snapshot tool.

```bash
# Regenerate all 40 device screenshots
bazel run -c opt //gui_d:device_snapshots -- docs/images/devices
```

---

## Common Controls (`PluginWrapper` Header)

All built-in devices and hosted VST3 plugins share a unified `PluginWrapper` header bar:

- **Preset Selector (`<` / Preset Name / `>`)**: Browse factory presets, or open the dropdown to **`+ Save User Preset`** (stored as JSON in `~/.hibiki/presets/<device>/*.json`), load `★` user presets, or remove them via **`Delete User Preset`**.
- **`A` / `B` Compare**: Left-click toggles between parameter snapshots A and B. Right-click copies the active slot into the alternate slot.
- **`SC` / `MIDI`**: Select a sidechain audio source track or MIDI-to-FX source track (effects).
- **`PARAMS` / Bypass LED**: Toggle between the custom device panel and the raw parameter grid; click the green LED to bypass/enable processing.
- **Knobs**: Drag vertically to adjust; double-click to reset to default.

---

## Quick Index

### Instruments (14)
| Device | URI | Category | Summary |
|---|---|---|---|
| [Sylph](#sylph) | `builtin://sylph` | Flagship Synth | Dual-oscillator polysynth with 4-stage serial FX & kick punch |
| [Prism WT](#prism-wt) | `builtin://prism_wt` | Wavetable | Dual wavetable synth with dual ZDF filters & 8-slot mod matrix |
| [Nebula](#nebula) | `builtin://nebula` | Granular | Granular synthesizer & live-capture cloud processor |
| [Resona](#resona) | `builtin://resona` | Physical | 16-mode modal resonator & physical string synthesizer |
| [Harmonia](#harmonia) | `builtin://harmonia` | Additive | 128-partial additive synthesizer & spectral filter |
| [FilM](#film) | `builtin://film` | FM Synth | Sytrus-inspired 6-operator FM / RM matrix synthesizer |
| [Acid Bass](#acid-bass) | `builtin://acid_bass` | Bassline | Roland TB-303-style monophonic acid bassline synthesizer |
| [3xOsc](#3xosc) | `builtin://3xosc` | Subtractive | Lightweight 3-oscillator subtractive synthesizer |
| [Electric Piano](#electric-piano) | `builtin://epiano` | Keys | Rhodes-style tine & bark electric piano |
| [Organ](#organ) | `builtin://organ` | Keys | 9-drawbar tonewheel Hammond organ |
| [Sampler](#sampler) | `builtin://sampler` | Sampler | WAV one-shot / pitched sampler with ADSR & filter |
| [Kizami](#kizami) | `builtin://kizami` | Slicer | 8-slice transient-detecting beat slicer |
| [Drum Machine](#drum-machine) | `builtin://drum_machine` | Drums | MPC-style color-coded WAV pad sampler |
| [DR-8 Modules](#dr-8-analog-drum-modules) | `builtin://dr8_*` | Analog Drums | 9 TR-808-style synthesized drum modules (Kick through Conga) |

### Audio Effects (26)
| Device | URI | Category | Summary |
|---|---|---|---|
| [EQ Eight](#eq-eight) | `builtin://eq` | EQ / Spectral | 8-band parametric + dynamic EQ with live FFT analyzer |
| [Spectra](#spectra) | `builtin://spectra` | EQ / Spectral | Real-time FFT spectrum analyzer |
| [Chroma](#chroma) | `builtin://chroma` | EQ / Spectral | Chromatic pitch tuner & cents meter |
| [Compressor](#compressor) | `builtin://compressor` | Dynamics | Stereo compressor with knee, sidechain & upward compression |
| [Limiter](#limiter) | `builtin://limiter` | Dynamics | Lookahead brickwall peak limiter |
| [HOTT](#hott) | `builtin://hott` | Dynamics | Xfer OTT-inspired 3-band upward/downward multiband compressor |
| [Maxim](#maxim) | `builtin://maxim` | Dynamics | 3-band + master mastering maximizer with 4-band metering |
| [Gator](#gator) | `builtin://gator` | Dynamics | Noise gate with hysteresis, lookahead, SC filters & flip duck |
| [Envelope Shaper](#envelope-shaper) | `builtin://envelope_shaper` | Dynamics | Tempo-synced 2–16 point curve envelope shaper |
| [Flare](#flare) | `builtin://flare` | Distortion | 3-stage / multiband waveshaper & saturation with 1x–4x OS |
| [VeloFilter](#velofilter) | `builtin://velofilter` | Filter | 9-mode modulated filter with tempo-synced LFO & envelope follower |
| [Bitcrusher](#bitcrusher) | `builtin://bitcrusher` | Distortion | Bit-depth quantization & sample-rate reduction |
| [Delay](#delay) | `builtin://delay` | Time / Space | Tempo-synced stereo delay with cross-feedback & filter |
| [Kasset](#kasset) | `builtin://kasset` | Time / Space | Analog tape & BBD echo with saturation, wow & flutter |
| [Reverb](#reverb) | `builtin://reverb` | Time / Space | Algorithmic stereo reverb with pre-delay & damping |
| [AetherVerb](#aetherverb) | `builtin://aetherverb` | Time / Space | Hybrid FDN + convolution shimmer reverb with freeze & ducking |
| [Convolver](#convolver) | `builtin://convolver` | Time / Space | Partitioned FFT impulse-response convolution reverb |
| [ChronoCut](#chronocut) | `builtin://chronocut` | Time / Glitch | Gross Beat-style 1–2 bar time & volume glitch processor |
| [DriftShift](#driftshift) | `builtin://driftshift` | Pitch / Time | Real-time pitch & formant shifter |
| [Phaser](#phaser) | `builtin://phaser` | Modulation | Multi-stage stereo phaser / flanger / ring-mod / disperser |
| [Chorus](#chorus) | `builtin://chorus` | Modulation | Quadrature L/R stereo LFO chorus |
| [Vocodey](#vocodey) | `builtin://vocodey` | Modulation | 16-band formant filterbank vocoder with live spectrum |
| [Trim](#trim) | `builtin://trim` | Utility | Precision gain, pan, L/R swap, phase invert & mono check |
| [Stereo Width](#stereo-width) | `builtin://stereo_width` | Utility | Mid/Side stereo width control with Lissajous vectorscope |
| [Aux Send](#aux-send) | `builtin://aux` | Utility | Pre/post-fader inline aux bus send |
| [Kumi](#kumi) | `builtin://kumi` | Modular Rack | 8-macro, 3-chain (Parallel / Serial / 3-Band LR4) rack with auto-PDC |

---

## Instruments

### Sylph
- **URI**: `builtin://sylph`
- **Overview**: Flagship dual-oscillator polysynth featuring Supersaw / Harmonic / Tri / Sub oscillators, dual independent filters, four ADSR faders, a dedicated kick-punch pitch envelope, and a 4-stage serial master FX chain (Distortion → Chorus → Delay → Reverb). Includes 6 curated factory patches.
- **Key Controls**: Osc A/B waveform, unison & detune; Filter A/B cutoff, resonance, drive & env; serial FX chain power switches & parameters; Sub / Kick Punch / LFO / Glide.

![Sylph](images/devices/sylph.png)

### Prism WT
- **URI**: `builtin://prism_wt`
- **Overview**: Dual wavetable synthesizer with 6 banks (Basic, Analog, Digital, Vocal, FM, Custom), phase/amplitude warp modes (Sync, Fold, Bend, PWM, FM), dual ZDF filters (Serial / Parallel / Split), 3 envelopes, and an 8-slot modulation matrix.
- **Key Controls**: Per-oscillator bank selector, Morph, Warp, Warp Amount & Level; Filter A/B routing & cutoff/res/drive; Env 1–3 tabs; unison voices, detune & spread.

![Prism WT](images/devices/prism_wt.png)

### Nebula
- **URI**: `builtin://nebula`
- **Overview**: Granular synthesizer supporting both loaded samples and real-time Live Capture. Switch between Classic, Loop, and Cloud playback modes with 4 grain window shapes (Hann, Tukey, Tri, Perc).
- **Key Controls**: Position, Spray, Grain Size, Density, Pitch, Pitch Randomization, Pan Spread, Filter Cutoff & Resonance.

![Nebula](images/devices/nebula.png)

### Resona
- **URI**: `builtin://resona`
- **Overview**: Physical modeling synthesizer combining a 16-mode modal resonator bank and a physical string model, with selectable exciters (Mallet, Pick, Noise, Bow) and resonant materials (Harmonic, Marimba, Bell, Plate).
- **Key Controls**: Exciter Level / Hardness / Time, Damping, Brightness, Decay, Inharmonicity, Spread, Width & Tune.

![Resona](images/devices/resona.png)

### Harmonia
- **URI**: `builtin://harmonia`
- **Overview**: Real-time 128-partial additive synthesizer with a continuous spectral filter envelope, harmonic prism stretching, even/odd partial balance, and spectral blur.
- **Key Controls**: Cutoff, Resonance, Width, Slope, Tilt, Blur Attack/Release, Prism, Harmonic Mix & Even-Odd balance.

![Harmonia](images/devices/harmonia.png)

### FilM
- **URI**: `builtin://film`
- **Overview**: Sytrus-inspired 6-operator FM / RM synthesizer with 3 filters and a 6×12 modulation matrix. Each operator features independent waveform shaping, frequency ratio/offset, and articulation envelopes.
- **Key Controls**: MAIN / OP1–6 / F1–3 tabs, FM/RM toggle, 6×12 bipolar modulation matrix dials, and ADSR envelope view.

![FilM](images/devices/film.png)

### Acid Bass
- **URI**: `builtin://acid_bass`
- **Overview**: Roland TB-303-styled monophonic acid bassline synthesizer with brushed silver faceplate, red LEDs, Saw/Square switch, resonant diode-style lowpass filter, overdrive, 12-key audition keyboard, Slide, and Accent.
- **Key Controls**: Waveform (SAW/SQR), Cutoff, Resonance, Env Mod, Decay, Accent, Overdrive, Volume, Octave & trigger keyboard.

![Acid Bass](images/devices/acid_bass.png)

### 3xOsc
- **URI**: `builtin://3xosc`
- **Overview**: Fast, lightweight 3-oscillator subtractive synthesizer (Sine, Saw, Square, Triangle) ideal for subs, leads, and classic layered synth tones.
- **Key Controls**: O1–O3 waveform, Coarse, Fine, Volume & Pan; global ADSR, Cutoff, Resonance & Volume.

![3xOsc](images/devices/3xosc.png)

### Electric Piano
- **URI**: `builtin://epiano`
- **Overview**: Rhodes-inspired electric piano blending metallic tine overtones with warm key-strike bark.

![Electric Piano](images/devices/epiano.png)

### Organ
- **URI**: `builtin://organ`
- **Overview**: 9-drawbar tonewheel Hammond organ (`16'` through `1'`). Drag each drawbar vertically to sculpt harmonic registrations.

![Organ](images/devices/organ.png)

### Sampler
- **URI**: `builtin://sampler`
- **Overview**: Pitched WAV sample player with visual Start (`S`) and End (`E`) trim flags, ADSR amplitude envelope, and resonant filter.
- **Key Controls**: `LOAD WAV`, Start, End, Attack, Decay, Release, Cutoff, Resonance & Volume.

![Sampler](images/devices/sampler.png)

### Kizami
- **URI**: `builtin://kizami`
- **Overview**: Transient-detecting beat slicer supporting up to 8 interactive slices (`S1`–`S8`) mapped across the keyboard, with per-slice pitch, pan, LPF, choke groups, and reverse playback.
- **Key Controls**: `LOAD WAV`, `REV`, `ZONES`, draggable `S1..S8` markers, Sensitivity, MinMs, Warp, Slice Pitch/Pan/LP & Choke.

![Kizami](images/devices/kizami.png)

### Drum Machine
- **URI**: `builtin://drum_machine`
- **Overview**: MPC-style color-coded pad sampler with per-pad WAV loading, MIDI note badges (`C2`–`G2`), and trigger flash LEDs. Left-click triggers a pad; right-click loads a `.wav` sample.

![Drum Machine](images/devices/drum_machine.png)

### DR-8 Analog Drum Modules
- **URI**: `builtin://dr8_kick`, `builtin://dr8_snare`, `builtin://dr8_hat`, `builtin://dr8_tom`, `builtin://dr8_clap`, `builtin://dr8_cowbell`, `builtin://dr8_crash`, `builtin://dr8_rimshot`, `builtin://dr8_conga`
- **Overview**: Suite of 9 TR-808-inspired analog drum synthesizers, each color-coded to match classic TR-808 hardware accents (Kick crimson, Snare orange-red, Hi-Hat yellow, Tom orange, etc.) with a one-shot waveform scope and `HIT` audition button.

![DR-8 Kick](images/devices/dr8_kick.png)

---

## Audio Effects

### EQ & Spectral

#### EQ Eight
- **URI**: `builtin://eq`
- **Overview**: 8-band parametric + dynamic equalizer supporting Off, LP, HP, LS, HS, and Bell filters per band, with live input/output FFT spectrum overlay and per-band dynamic threshold/range (e.g., De-Esser).

![EQ Eight](images/devices/eq.png)

#### Spectra
- **URI**: `builtin://spectra`
- **Overview**: Real-time FFT spectrum analyzer with peak hold, smoothing, and tilt/slope controls.

![Spectra](images/devices/spectra.png)

#### Chroma
- **URI**: `builtin://chroma`
- **Overview**: Chromatic pitch tuner displaying detected note name, octave, and ±50-cent deviation meter.

![Chroma](images/devices/chroma.png)

---

### Dynamics

#### Compressor
- **URI**: `builtin://compressor`
- **Overview**: Stereo dynamics processor with soft knee, sidechain input, upward compression (`UpThr` / `UpRat`), live transfer-curve operating dot, and vertical gain-reduction meter.

![Compressor](images/devices/compressor.png)

#### Limiter
- **URI**: `builtin://limiter`
- **Overview**: Lookahead brickwall peak limiter with ceiling, release, and real-time gain-reduction display.

![Limiter](images/devices/limiter.png)

#### HOTT
- **URI**: `builtin://hott`
- **Overview**: Xfer OTT-inspired 3-band (High / Mid / Low) upward and downward multiband compressor with Soft Knee, RMS detection, crossover splits (`HiFreq` / `LoFreq`), per-band output gains, Time, and global Amount.

![HOTT](images/devices/hott.png)

#### Maxim
- **URI**: `builtin://maxim`
- **Overview**: 3-band + Master mastering maximizer with dedicated `LOW` / `MID` / `HIGH` / `MASTER` / `XOVER` tabs, knee/ratio/ceiling transfer curve with live operating dot, and a 4-band real-time L/M/H/M input + red gain-reduction meter strip.

![Maxim](images/devices/maxim.png)

#### Gator
- **URI**: `builtin://gator`
- **Overview**: Hysteresis noise gate with independent Threshold/Return, Floor, Attack/Hold/Release, Lookahead, sidechain HPF/LPF, and Flip Duck mode.

![Gator](images/devices/gator.png)

#### Envelope Shaper
- **URI**: `builtin://envelope_shaper`
- **Overview**: Tempo-synced 2–16 point multi-segment envelope shaper for rhythmic volume ducking, gating, or filter modulation.

![Envelope Shaper](images/devices/envelope_shaper.png)

---

### Distortion & Filter

#### Flare
- **URI**: `builtin://flare`
- **Overview**: 3-stage waveshaper and multiband saturator supporting Single, Serial, Parallel, 3-Band, Mid/Side, and Feedback routing with 1x / 2x / 4x oversampling.

![Flare](images/devices/flare.png)

#### VeloFilter
- **URI**: `builtin://velofilter`
- **Overview**: 9-mode modulated filter (`LP12`, `LP24`, `HP12`, `HP24`, `BP12`, `BP24`, `Notch`, `Comb`, `Morph`) driven by a tempo-synced LFO and envelope follower.

![VeloFilter](images/devices/velofilter.png)

#### Bitcrusher
- **URI**: `builtin://bitcrusher`
- **Overview**: Bit-depth quantization and sample-rate reduction effect with live staircase transfer visualization.

![Bitcrusher](images/devices/bitcrusher.png)

---

### Delay, Reverb & Time / Glitch

#### Delay
- **URI**: `builtin://delay`
- **Overview**: Tempo-synced (`SYNC`) stereo delay with independent L/R times, feedback, HPF/LPF tone shaping, cross-feedback (`X-Talk`), and stereo echo-tap decay visualization.

![Delay](images/devices/delay.png)

#### Kasset
- **URI**: `builtin://kasset`
- **Overview**: Analog tape & BBD echo (`Dual`, `Ping-Pong`, `M-S`) featuring tape saturation, wow, flutter, diffusion, and ducking.

![Kasset](images/devices/kasset.png)

#### Reverb
- **URI**: `builtin://reverb`
- **Overview**: Algorithmic stereo reverb with pre-delay, room size, high-frequency damping, HPF/LPF, stereo width, and shaded decay-tail + early-reflection visualization.

![Reverb](images/devices/reverb.png)

#### AetherVerb
- **URI**: `builtin://aetherverb`
- **Overview**: Hybrid FDN + convolution shimmer reverb (`Serial`, `Parallel`, `Algo`, `Conv`) with Freeze, `+12 st` shimmer pitch shift, tempo-synced pre-delay, and ducking.

![AetherVerb](images/devices/aetherverb.png)

#### Convolver
- **URI**: `builtin://convolver`
- **Overview**: Partitioned FFT convolution reverb for realistic acoustic spaces and creative impulse responses.

![Convolver](images/devices/convolver.png)

#### ChronoCut
- **URI**: `builtin://chronocut`
- **Overview**: Gross Beat-inspired 1-bar / 2-bar time and volume glitch processor with 12 instant trigger slots (`Half-Time`, `1/2 Stut`, `Reverse`, `Tape Stop`, `Scratch`, `1/8 Glitch`, etc.) and an editable 9-point breakpoint curve.

![ChronoCut](images/devices/chronocut.png)

#### DriftShift
- **URI**: `builtin://driftshift`
- **Overview**: Real-time pitch and formant shifter effect.

![DriftShift](images/devices/driftshift.png)

---

### Modulation & Vocoder

#### Phaser
- **URI**: `builtin://phaser`
- **Overview**: 2–12 stage allpass stereo phaser supporting Phaser, Chorus, Flanger, RingMod, and Disperser modes with tempo sync and dual-channel L/R LFO display.

![Phaser](images/devices/phaser.png)

#### Chorus
- **URI**: `builtin://chorus`
- **Overview**: Rich quadrature (90° phase-offset) L/R stereo LFO chorus.

![Chorus](images/devices/chorus.png)

#### Vocodey
- **URI**: `builtin://vocodey`
- **Overview**: 16-band formant filterbank vocoder with sidechain modulator input and live 16-band spectrum display.

![Vocodey](images/devices/vocodey.png)

---

### Utility & Modular Rack

#### Trim
- **URI**: `builtin://trim`
- **Overview**: Clean utility processor for gain staging, panning, L/R swap, phase inversion, and mono compatibility checking.

![Trim](images/devices/trim.png)

#### Stereo Width
- **URI**: `builtin://stereo_width`
- **Overview**: Mid/Side stereo width adjustment paired with a Lissajous goniometer vectorscope.

![Stereo Width](images/devices/stereo_width.png)

#### Aux Send
- **URI**: `builtin://aux`
- **Overview**: Inline pre/post-fader auxiliary send utility for routing from any point in an FX chain to an Aux bus.

![Aux Send](images/devices/aux.png)

#### Kumi
- **URI**: `builtin://kumi`
- **Overview**: Modular effect rack combining 8 macro knobs (with active assignment count badges) and 3 independent chains routed in Parallel, Serial, or 3-Band LR4 Split mode, with per-chain Solo/Mute/Gain/Pan/Dry-Wet and automatic PDC latency readout.

![Kumi](images/devices/kumi.png)

---

## Pre-Generator Native MIDI Effects (`engine/midi_fx/`)

Native MIDI FX can be chained ahead of any channel instrument via the **MIDI FX strip** (`+ Add`) at the top of `PluginWrapper`:

| MIDI FX | URI | Features |
|---|---|---|
| **Arpeggiator** | `midi://arp` | Up / Down / Up-Down / Random modes, octave range, tempo-synced rate, gate length |
| **Scale Quantizer** | `midi://scale` | Root note + scale selection with Snap or Filter mode |
| **Chord Generator** | `midi://chord` | Up to 6 semitone intervals (±24 st), strum delay (0–100 ms), inversions |
| **Velocity / Humanizer** | `midi://velocity` | Velocity curve, compression, Min/Max clamp, random jitter & timing humanization |
