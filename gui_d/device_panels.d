module gui_d.device_panels;

public import gui_d.devices.common;
public import gui_d.devices.input;
public import gui_d.devices.layout;
public import gui_d.devices.presets;
public import gui_d.devices.render;

import core.stdc.math : atanf, cosf, expf, log10f, logf, powf, sinf, tanhf;
import dlangui.core.events : MouseAction, MouseButton, MouseEvent, MouseFlag;
import dlangui.core.types : Rect;
import dlangui.graphics.colors : COLOR_TRANSPARENT;
import dlangui.graphics.drawbuf : DrawBuf;
import dlangui.graphics.fonts : FontRef, FontWeight;
import gui_d.theme : adjustColorBrightness, contrastTextColor, dp, dpf,
  drawCenteredText, drawFilledCircle, drawOpenArc,
  drawRotaryKnob, drawThemeCard, drawThickLine,
  drawVCenteredText, FlPalette, FlThemeId, getDawFont, getDawMonoFont,
  getFlPalette, ScopedRetroAntialias, truncateLabel;
import gui_d.transport_model : ParamItemState, PluginSlotState, TransportModel;
import std.algorithm : canFind;
import std.format : format;
import std.string : toLower;
import std.utf : toUTF32;

/// Identifies which custom builtin device UI should be rendered inside the Fruity Wrapper.

unittest {
  import dlangui.graphics.drawbuf : ColorDrawBuf;
  import gui_d.transport_model : DrumPadSlotState;

  TransportModel model;
  model.initDefaultTemplate();
  auto buf = new ColorDrawBuf(440, 260);
  Rect bodyRc = Rect(0, 32, 440, 260);

  // 1. Test every builtin URI maps to non-GENERIC device UI & renders cleanly across modern & WIN95 themes
  static immutable string[24] URIS = [
    "builtin://eq", "builtin://compressor", "builtin://limiter", "builtin://hott",
    "builtin://maxim", "builtin://delay", "builtin://reverb",
    "builtin://phaser", "builtin://chorus", "builtin://bitcrusher",
    "builtin://envelope_shaper", "builtin://convolver", "builtin://vocodey",
    "builtin://stereo_width", "builtin://acid_bass", "builtin://3xosc",
    "builtin://sampler", "builtin://kizami", "builtin://epiano",
    "builtin://organ",
    "builtin://dr8_kick", "builtin://film", "builtin://sylph", "builtin://aux"
  ];
  foreach (u; URIS) {
    PluginSlotState slot;
    slot.uri = u;
    slot.name = u;
    assert(hasCustomBuiltinDeviceUi(&slot), "Expected custom Swing-ported UI for " ~ u);
    BuiltinDeviceUiState ui;
    drawBuiltinDevicePanel(buf, bodyRc, &model, &slot, ui, FontRef.init);
  }

  // Verify per-device preferred dimensions differ meaningfully (no uniform-box distortion)
  const limSz = preferredDeviceBodySize(BuiltinDeviceKind.LIMITER);
  const acidSz = preferredDeviceBodySize(BuiltinDeviceKind.ACID_BASS);
  const sampSz = preferredDeviceBodySize(BuiltinDeviceKind.SAMPLER);
  const filmSz = preferredDeviceBodySize(BuiltinDeviceKind.FILM);
  assert(limSz.width < acidSz.width && acidSz.height < sampSz.height &&
      filmSz.width > acidSz.width,
      "Expected distinct device proportions per Swing device panel");
  const fittedLim = fitDeviceBodyRect(Rect(0, 0, 800, 600), BuiltinDeviceKind
      .LIMITER);
  assert(fittedLim.width < 500 && fittedLim.height < 350,
      "Expected oversized window not to stretch compact Limiter device");

  // Also test DrumMachine + WIN95 retro theme
  model.themeId = FlThemeId.WIN95;
  PluginSlotState dm;
  dm.uri = "builtin://drum_machine";
  dm.name = "Drum Machine";
  dm.drumPads = [
    DrumPadSlotState(0, "Kick", "bd.wav"), DrumPadSlotState(1, "Snare", "sd.wav")
  ];
  assert(hasCustomBuiltinDeviceUi(&dm));
  BuiltinDeviceUiState dmUi;
  drawBuiltinDevicePanel(buf, bodyRc, &model, &dm, dmUi, FontRef.init);

  // 2. Test interactive EQ band knob / pill & Acid Bass virtual key click
  model.themeId = FlThemeId.DEFAULT_DARK;
  PluginSlotState eqSlot;
  eqSlot.uri = "builtin://eq";
  eqSlot.name = "Parametric EQ";
  BuiltinDeviceUiState eqUi;
  int lastPid = -1;
  float lastVal = -1.0f;
  const dlEq = buildBuiltinDeviceLayout(bodyRc, &eqSlot, eqUi, model.palette());
  assert(dlEq.knobs.length == 5 && dlEq.pills.length >= 10);
  auto k0 = dlEq.knobs[0];
  handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
      MouseButton.Left, MouseFlag.LButton, cast(short)k0.cx, cast(short)k0.cy),
      bodyRc, &model, &eqSlot, eqUi, 1, (int t, int p, uint pid, float v) {
    lastPid = cast(int)pid;
    lastVal = v;
  }, null, null, null, null);
  handleBuiltinDeviceMouse(new MouseEvent(MouseAction.Move, MouseButton.None,
      MouseFlag.LButton, cast(short)k0.cx, cast(short)(k0.cy - 22)), bodyRc,
      &model, &eqSlot, eqUi, 1, (int t, int p, uint pid, float v) {
    lastPid = cast(int)pid;
    lastVal = v;
  }, null, null, null, null);
  assert(lastPid == 8 && lastVal > 0.0f, "Expected EQ Freq knob drag to emit param 8");

  PluginSlotState acidSlot;
  acidSlot.uri = "builtin://acid_bass";
  acidSlot.name = "Acid Bass";
  BuiltinDeviceUiState acidUi;
  const dlAcid = buildBuiltinDeviceLayout(bodyRc, &acidSlot, acidUi, model
      .palette());
  assert(dlAcid.knobs.length == 7 && dlAcid.pills.length == 17);
  uint triggeredNote = 0;
  // Pill index 8 in TB-303 Acid Bass is lower key 'C' (offset 0, C3 at default octave 3 = MIDI note 60)
  const auto c3Pill = dlAcid.pills[8];
  handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
      MouseButton.Left,
      MouseFlag.LButton, cast(short)c3Pill.rc.middlex, cast(short)c3Pill.rc
      .middley), bodyRc, &model, &acidSlot, acidUi, 103, null, (int t, uint note) {
    triggeredNote = note;
  }, null, null, null);
  assert(triggeredNote == 60 && acidUi.acidActiveNote == 0, "Expected TB-303 Acid Bass C key click to trigger MIDI note 60 and light its LED");

  // 3. Test HOTT (OTT) interactive band threshold bar drag in center BandMeterPanel
  PluginSlotState hottSlot;
  hottSlot.uri = "builtin://hott";
  hottSlot.name = "Hott";
  BuiltinDeviceUiState hottUi;
  const dlHott = buildBuiltinDeviceLayout(Rect(0, 32, 520, 290), &hottSlot,
      hottUi, model.palette());
  assert(dlHott.knobs.length == 8);
  int hottPid = -1;
  handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
      MouseButton.Left,
      MouseFlag.LButton, cast(short)dlHott.hottBarRcs[0].middlex,
      cast(short)dlHott.hottBarRcs[0].middley), Rect(0, 32, 520, 290), &model,
      &hottSlot, hottUi, 4, (int t, int p, uint pid, float v) {
    hottPid = cast(int)pid;
  }, null, null, null, null);
  assert(hottPid == 11 || hottPid == 14,
      "Expected OTT High band bar click to adjust High Down/Up threshold param");

  // 4. Test FilM (FM Synth) tabs & 6x12 modulation matrix vertical drag
  PluginSlotState filmSlot;
  filmSlot.uri = "builtin://film";
  filmSlot.name = "FilM";
  BuiltinDeviceUiState filmUi;
  Rect filmRc = Rect(0, 32, 740, 412);
  auto filmBuf = new ColorDrawBuf(740, 420);
  drawBuiltinDevicePanel(filmBuf, filmRc, &model, &filmSlot, filmUi, FontRef.init);
  const dlFilm = buildBuiltinDeviceLayout(filmRc, &filmSlot, filmUi, model
      .palette());
  int filmPid = -1;
  const auto cell0 = dlFilm.filmMatrixCells[0];
  handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
      MouseButton.Left,
      MouseFlag.LButton, cast(short)cell0.middlex, cast(short)cell0.middley),
      filmRc, &model, &filmSlot, filmUi, 100, (int t, int p, uint pid, float v) {
    filmPid = cast(int)pid;
  }, null, null, null, null);
  handleBuiltinDeviceMouse(new MouseEvent(MouseAction.Move, MouseButton.None,
      MouseFlag.LButton, cast(short)cell0.middlex, cast(short)(cell0.middley - 20)),
      filmRc, &model, &filmSlot, filmUi, 100, (int t, int p, uint pid, float v) {
    filmPid = cast(int)pid;
  }, null, null, null, null);
  assert(filmPid == 272, "Expected FilM matrix cell[0,0] drag to emit param 272");

  // 5. Test Sylph v2 UI: dual Filter A/B, 16 ADSR fader bars, Serial FX Chain LCD selection & ON/OFF, applyBuiltinDevicePreset
  PluginSlotState sylphSlot;
  sylphSlot.uri = "builtin://sylph";
  sylphSlot.name = "Sylph";
  BuiltinDeviceUiState sylphUi;
  Rect sylphRc = Rect(0, 32, 860, 488);
  auto sylphBuf = new ColorDrawBuf(860, 500);
  drawBuiltinDevicePanel(sylphBuf, sylphRc, &model, &sylphSlot, sylphUi, FontRef
      .init);
  const dlSylph = buildBuiltinDeviceLayout(sylphRc, &sylphSlot, sylphUi, model
      .palette());
  assert(dlSylph.knobs.length == 33 && dlSylph.sliders.length == 16, "Expected 33 rotary controls (incl Filter A/B + selected FX) and 16 visual ADSR fader bars");
  assert(applyBuiltinDevicePreset(&sylphSlot, sylphUi, 1) && sylphUi
      .sylphPresetIdx == 1, "Expected HARD KICK preset to apply cleanly without duplicate inline preset strip");
  assert(readPlugParam(&sylphSlot, 6, 0.0f) >= 0.5f && readPlugParam(
      &sylphSlot, 46, 0.5f) > 0.85f && readPlugParam(&sylphSlot, 55, 0.0f) >= 0.5f,
      "Expected HARD KICK preset to enable OscA Retrig, high Pitch Snap, and Dist FX");

  // Click DELAY block in serial FX Chain LCD -> switches selected FX controls to DELAY
  const auto delayBlk = dlSylph.sylphFxBlockRcs[2];
  handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
      MouseButton.Left,
      MouseFlag.LButton, cast(short)(delayBlk.left + 4), cast(short)(delayBlk
      .bottom - 6)), sylphRc, &model, &sylphSlot, sylphUi, 100, null, null, null, null,
      null);
  assert(sylphUi.sylphFxTab == 2, "Expected FX Chain LCD click to select DELAY block");

  // Drag first visual ADSR fader bar (Amp A Attack, paramId 13)
  int sliderPid = -1;
  const auto envBar0 = dlSylph.sliders[0];
  handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
      MouseButton.Left,
      MouseFlag.LButton, cast(short)envBar0.rc.middlex, cast(short)envBar0.rc
      .middley), sylphRc, &model, &sylphSlot, sylphUi, 100, (int t, int p, uint pid,
      float v) { sliderPid = cast(int)pid; }, null, null, null, null);
  assert(sliderPid == 13,
      "Expected visual ADSR fader bar click/drag to emit AmpA Attack (param 13)");

  // 6. Test Kizami Slicer UI: waveform with slice markers & interactive marker dragging
  PluginSlotState kizamiSlot;
  kizamiSlot.uri = "builtin://kizami";
  kizamiSlot.name = "Kizami";
  kizamiSlot.sampleName = "break_120.wav";
  kizamiSlot.sampleDurationSec = 2.0f;
  writePlugParam(&kizamiSlot, 24, 0.0f, 0.0f, "Marker 1");
  writePlugParam(&kizamiSlot, 25, 0.25f, 0.25f, "Marker 2");
  writePlugParam(&kizamiSlot, 26, 0.50f, 0.50f, "Marker 3");
  writePlugParam(&kizamiSlot, 27, 0.75f, 0.75f, "Marker 4");
  assert(hasCustomBuiltinDeviceUi(&kizamiSlot), "Expected custom Kizami slicer device UI");
  BuiltinDeviceUiState kizamiUi;
  Rect kizRc = Rect(0, 32, 540, 352);
  auto kizBuf = new ColorDrawBuf(540, 360);
  drawBuiltinDevicePanel(kizBuf, kizRc, &model, &kizamiSlot, kizamiUi, FontRef
      .init);
  const dlKiz = buildBuiltinDeviceLayout(kizRc, &kizamiSlot, kizamiUi, model
      .palette());
  const int kPad = dp(6);
  const int kSw = dlKiz.canvasRc.width - kPad * 2;
  const int m1X = dlKiz.canvasRc.left + kPad + cast(int)(0.25f * kSw);
  const int m1Y = dlKiz.canvasRc.middley;
  int kizPid = -1;
  float kizVal = -1.0f;
  handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
      MouseButton.Left,
      MouseFlag.LButton, cast(short)m1X, cast(short)m1Y), kizRc, &model,
      &kizamiSlot, kizamiUi, 100, (int t, int p, uint pid, float v) {
    kizPid = cast(int)pid;
    kizVal = v;
  }, null, null, null, null);
  handleBuiltinDeviceMouse(new MouseEvent(MouseAction.Move, MouseButton.None,
      MouseFlag.LButton, cast(short)(m1X + 40), cast(short)m1Y), kizRc,
      &model, &kizamiSlot, kizamiUi, 100, (int t, int p, uint pid, float v) {
    kizPid = cast(int)pid;
    kizVal = v;
  }, null, null, null, null);
  assert(kizPid == 25 && kizVal > 0.30f, "Expected dragging Kizami slice marker 2 right to emit param 25 with increased value");

  // 7. v2.2 Phase 1: Flare custom panel (3-stage cards, routing pills, 1x/2x/4x oversampling)
  {
    PluginSlotState flareSlot;
    flareSlot.uri = "builtin://flare";
    flareSlot.name = "Flare";
    assert(hasCustomBuiltinDeviceUi(&flareSlot), "Expected custom Flare device UI");
    BuiltinDeviceUiState flareUi;
    Rect flareRc = Rect(0, 32, 560, 322);
    auto flareBuf = new ColorDrawBuf(560, 330);
    drawBuiltinDevicePanel(flareBuf, flareRc, &model, &flareSlot, flareUi, FontRef
        .init);
    const dlFlare = buildBuiltinDeviceLayout(flareRc, &flareSlot, flareUi, model
        .palette());
    assert(dlFlare.pills.length >= 12, "Expected 6 routing + 3 oversample + 3 stage curve pills");
    assert(dlFlare.knobs.length >= 11, "Expected 9 stage knobs + global output/mix knobs");
    int flarePid = -1;
    float flareVal = -1.0f;
    // Click '3-Band' routing pill (index 3 -> param 0 = 0.6)
    const auto band3Pill = dlFlare.pills[3];
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left,
        MouseFlag.LButton, cast(short)band3Pill.rc.middlex, cast(short)band3Pill
        .rc.middley), flareRc, &model, &flareSlot, flareUi, 1, (int t, int p, uint pid,
        float v) { flarePid = cast(int)pid; flareVal = v; }, null, null, null, null);
    assert(flarePid == 0 && flareVal > 0.55f && flareVal < 0.65f,
        "Expected 3-Band routing pill to emit param 0 = 0.6");
    // Click '4x' oversampling pill (index 8 -> param 1 = 1.0)
    const auto os4Pill = dlFlare.pills[8];
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left,
        MouseFlag.LButton, cast(short)os4Pill.rc.middlex, cast(short)os4Pill.rc
        .middley), flareRc, &model, &flareSlot, flareUi, 1, (int t, int p, uint pid,
        float v) { flarePid = cast(int)pid; flareVal = v; }, null, null, null, null);
    assert(flarePid == 1 && flareVal > 0.95f, "Expected 4x oversample pill to emit param 1 = 1.0");
  }

  // 8. v2.2 Phase 1: VeloFilter custom panel (mode pills, live curve + env telemetry, LFO/Env knobs)
  {
    PluginSlotState vfSlot;
    vfSlot.uri = "builtin://velofilter";
    vfSlot.name = "VeloFilter";
    vfSlot.telemetry.hasTelemetry = true;
    vfSlot.telemetry.envLevel = 0.65f;
    assert(hasCustomBuiltinDeviceUi(&vfSlot), "Expected custom VeloFilter device UI");
    BuiltinDeviceUiState vfUi;
    Rect vfRc = Rect(0, 32, 500, 307);
    auto vfBuf = new ColorDrawBuf(500, 315);
    drawBuiltinDevicePanel(vfBuf, vfRc, &model, &vfSlot, vfUi, FontRef.init);
    const dlVf = buildBuiltinDeviceLayout(vfRc, &vfSlot, vfUi, model.palette());
    assert(dlVf.pills.length >= 10, "Expected 9 filter mode pills + LFO Sync toggle");
    assert(dlVf.knobs.length >= 10, "Expected filter core + LFO + Env knobs");
    int vfPid = -1;
    float vfVal = -1.0f;
    // Click 'Comb' mode pill (index 7 -> param 0 = 7/8 = 0.875)
    const auto combPill = dlVf.pills[7];
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left,
        MouseFlag.LButton, cast(short)combPill.rc.middlex, cast(short)combPill.rc
        .middley), vfRc, &model, &vfSlot, vfUi, 1, (int t, int p, uint pid, float v) {
      vfPid = cast(int)pid;
      vfVal = v;
    }, null, null, null, null);
    assert(vfPid == 0 && vfVal > 0.85f && vfVal < 0.90f,
        "Expected Comb mode pill to emit param 0 = 0.875");
  }

  // 9. v2.2 Phase 1: Gator custom panel (hysteresis meter, gate LED + GR telemetry, Flip/LA toggles)
  {
    PluginSlotState gatorSlot;
    gatorSlot.uri = "builtin://gator";
    gatorSlot.name = "Gator";
    gatorSlot.telemetry.hasTelemetry = true;
    gatorSlot.telemetry.gateOpen = true;
    gatorSlot.telemetry.gainReductionDb = -12.0f;
    assert(hasCustomBuiltinDeviceUi(&gatorSlot), "Expected custom Gator device UI");
    BuiltinDeviceUiState gatorUi;
    Rect gatorRc = Rect(0, 32, 440, 277);
    auto gatorBuf = new ColorDrawBuf(440, 285);
    drawBuiltinDevicePanel(gatorBuf, gatorRc, &model, &gatorSlot, gatorUi, FontRef
        .init);
    const dlGator = buildBuiltinDeviceLayout(gatorRc, &gatorSlot, gatorUi, model
        .palette());
    assert(dlGator.pills.length >= 2, "Expected Flip & Lookahead toggle pills");
    assert(dlGator.knobs.length >= 10, "Expected dynamics + timing + SC HPF/LPF knobs");
    int gatorPid = -1;
    float gatorVal = -1.0f;
    const auto flipPill = dlGator.pills[0];
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left,
        MouseFlag.LButton, cast(short)flipPill.rc.middlex, cast(short)flipPill.rc
        .middley), gatorRc, &model, &gatorSlot, gatorUi, 1, (int t, int p, uint pid,
        float v) { gatorPid = cast(int)pid; gatorVal = v; }, null, null, null, null);
    assert(gatorPid == 8 && gatorVal > 0.5f, "Expected Flip pill click to toggle param 8 on");
  }

  // 10. v2.2 Phase 1: Dynamic EQ Eight De-Esser preset button + dynamic threshold/range indicators
  {
    PluginSlotState dynEqSlot;
    dynEqSlot.uri = "builtin://eq";
    dynEqSlot.name = "EQ Eight";
    BuiltinDeviceUiState dynEqUi;
    Rect dynEqRc = Rect(0, 32, 460, 287);
    auto dynEqBuf = new ColorDrawBuf(460, 295);
    const dlDynEq = buildBuiltinDeviceLayout(dynEqRc, &dynEqSlot, dynEqUi, model
        .palette());
    bool clickedDeEsser = false;
    int emittedCount = 0;
    foreach (const ref pl; dlDynEq.pills) {
      if (pl.label == "De-Esser") {
        clickedDeEsser = true;
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            dynEqRc, &model, &dynEqSlot, dynEqUi, 1, (int t, int p, uint pid, float v) {
          ++emittedCount;
        }, null, null, null, null);
        break;
      }
    }
    assert(clickedDeEsser && emittedCount >= 6, "Expected De-Esser preset button to exist and emit dynamic EQ band parameters");
    assert(dynEqUi.eqSelectedBand == 5, "Expected De-Esser preset to select Band 6 (index 5)");
    assert(readPlugParam(&dynEqSlot, 5, 0.0f) > 0.9f, "Expected Band 6 type = Bell");
    assert(readPlugParam(&dynEqSlot, 46, 0.5f) < 0.30f, "Expected Band 6 Dyn Range (param 46) set to downward attenuation (-12 dB)");
    drawBuiltinDevicePanel(dynEqBuf, dynEqRc, &model, &dynEqSlot, dynEqUi, FontRef
        .init);
  }

  // 11. v2.2 Phase 1: Trim custom panel (utility strip, phase invert, channel mode, width, bass mono, DC HPF)
  {
    PluginSlotState trimSlot;
    trimSlot.uri = "builtin://trim";
    trimSlot.name = "Trim";
    assert(hasCustomBuiltinDeviceUi(&trimSlot), "Expected custom Trim device UI");
    BuiltinDeviceUiState trimUi;
    Rect trimRc = Rect(0, 32, 360, 242);
    auto trimBuf = new ColorDrawBuf(360, 250);
    drawBuiltinDevicePanel(trimBuf, trimRc, &model, &trimSlot, trimUi, FontRef
        .init);
    const dlTrim = buildBuiltinDeviceLayout(trimRc, &trimSlot, trimUi, model
        .palette());
    assert(dlTrim.pills.length >= 8, "Expected 4 channel mode + 2 phase + Bass Mono + DC HPF pills");
    assert(dlTrim.knobs.length == 3, "Expected Gain, Width, Bass Mono Hz knobs");
    int trimPid = -1;
    float trimVal = -1.0f;
    // Click 'Ø L' phase invert pill (index 4 -> param 1)
    const auto invLPill = dlTrim.pills[4];
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left,
        MouseFlag.LButton, cast(short)invLPill.rc.middlex, cast(short)invLPill.rc
        .middley), trimRc, &model, &trimSlot, trimUi, 1, (int t, int p, uint pid, float v) {
      trimPid = cast(int)pid;
      trimVal = v;
    }, null, null, null, null);
    assert(trimPid == 1 && trimVal > 0.5f, "Expected Ø L pill click to toggle param 1");
  }

  // 12. v2.2 Phase 1: Spectra custom panel (FFT analyzer + LUFS/True-Peak telemetry + Freeze/Reset)
  {
    PluginSlotState specSlot;
    specSlot.uri = "builtin://spectra";
    specSlot.name = "Spectra";
    specSlot.telemetry.hasTelemetry = true;
    specSlot.telemetry.pluginUri = "builtin://spectra";
    specSlot.telemetry.spectrumBins = new float[64];
    foreach (i; 0 .. 64)
      specSlot.telemetry.spectrumBins[i] = -60.0f + cast(float)i * 0.7f;
    specSlot.telemetry.lufsMomentary = -14.2f;
    specSlot.telemetry.lufsShortTerm = -15.0f;
    specSlot.telemetry.lufsIntegrated = -16.1f;
    specSlot.telemetry.truePeakDb = -0.8f;
    assert(hasCustomBuiltinDeviceUi(&specSlot), "Expected custom Spectra device UI");
    BuiltinDeviceUiState specUi;
    Rect specRc = Rect(0, 32, 520, 287);
    auto specBuf = new ColorDrawBuf(520, 295);
    drawBuiltinDevicePanel(specBuf, specRc, &model, &specSlot, specUi, FontRef
        .init);
    const dlSpec = buildBuiltinDeviceLayout(specRc, &specSlot, specUi, model
        .palette());
    assert(dlSpec.pills.length >= 2, "Expected Freeze & Reset pills");
    int specPid = -1;
    float specVal = -1.0f;
    const auto freezePill = dlSpec.pills[0];
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left, MouseFlag.LButton,
        cast(short)freezePill.rc.middlex, cast(short)freezePill.rc.middley),
        specRc, &model, &specSlot, specUi, 1, (int t, int p, uint pid, float v) {
      specPid = cast(int)pid;
      specVal = v;
    }, null, null, null, null);
    assert(specPid == 0 && specVal > 0.5f, "Expected Freeze pill click to toggle param 0");
  }

  // 13. v2.2 Phase 1: Chroma custom panel (chromatic note LCD + cent-deviation needle + Hz telemetry)
  {
    PluginSlotState chSlot;
    chSlot.uri = "builtin://chroma";
    chSlot.name = "Chroma";
    chSlot.telemetry.hasTelemetry = true;
    chSlot.telemetry.pluginUri = "builtin://chroma";
    chSlot.telemetry.pitchValid = true;
    chSlot.telemetry.pitchHz = 440.0f;
    chSlot.telemetry.pitchMidiNote = 69;
    chSlot.telemetry.pitchCents = 3.2f;
    assert(hasCustomBuiltinDeviceUi(&chSlot), "Expected custom Chroma device UI");
    BuiltinDeviceUiState chUi;
    Rect chRc = Rect(0, 32, 360, 257);
    auto chBuf = new ColorDrawBuf(360, 265);
    drawBuiltinDevicePanel(chBuf, chRc, &model, &chSlot, chUi, FontRef.init);
    const dlCh = buildBuiltinDeviceLayout(chRc, &chSlot, chUi, model.palette());
    assert(dlCh.knobs.length >= 1 && dlCh.pills.length >= 1,
        "Expected Ref A4 knob and 440Hz reset pill");
    int chPid = -1;
    float chVal = -1.0f;
    const auto refPill = dlCh.pills[0];
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left,
        MouseFlag.LButton, cast(short)refPill.rc.middlex, cast(short)refPill.rc
        .middley), chRc, &model, &chSlot, chUi, 1, (int t, int p, uint pid, float v) {
      chPid = cast(int)pid;
      chVal = v;
    }, null, null, null, null);
    assert(chPid == 0 && chVal > 0.45f && chVal < 0.55f,
        "Expected 440Hz pill to set Ref A4 param 0 to 0.5");
  }

  // 14. v2.2 Phase 2: ChronoCut custom panel (2-bar breakpoint curve editor + 12-slot preset pads + playhead)
  {
    PluginSlotState ccSlot;
    ccSlot.uri = "builtin://chronocut";
    ccSlot.name = "ChronoCut";
    assert(hasCustomBuiltinDeviceUi(&ccSlot), "Expected custom ChronoCut device UI");
    model.bpm = 120.0;
    model.playheadPosSec = 1.25;
    BuiltinDeviceUiState ccUi;
    Rect ccRc = Rect(0, 32, 560, 352);
    auto ccBuf = new ColorDrawBuf(560, 360);
    drawBuiltinDevicePanel(ccBuf, ccRc, &model, &ccSlot, ccUi, FontRef.init);
    const dlCc = buildBuiltinDeviceLayout(ccRc, &ccSlot, ccUi, model.palette());
    assert(dlCc.pills.length >= 16, "Expected Time/Vol curve tabs, 1/2 Bar sync toggles, and 12 preset trigger pads");
    assert(dlCc.knobs.length == 4, "Expected Time Mix, Vol Mix, Smooth, Dry/Wet knobs");

    // Click 'Half-Time' Time preset pad (slot 1 -> param 0 = 1/11)
    int ccPid = -1;
    float ccVal = -1.0f;
    bool clickedHalfTime = false;
    foreach (const ref pl; dlCc.pills) {
      if (pl.label == "Half-Time") {
        clickedHalfTime = true;
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            ccRc, &model, &ccSlot, ccUi, 1, (int t, int p, uint pid, float v) {
          ccPid = cast(int)pid;
          ccVal = v;
        }, null, null, null, null);
        break;
      }
    }
    assert(clickedHalfTime && ccPid == 0 && ccVal > 0.08f && ccVal < 0.10f,
        "Expected Half-Time pad click to emit param 0 = 1/11");

    // Switch to Vol Curve tab and click 'Sidechain' Vol preset pad (slot 1 -> param 1 = 1/11)
    foreach (const ref pl; dlCc.pills) {
      if (pl.label == "Vol Curve") {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            ccRc, &model, &ccSlot, ccUi, 1, null, null, null, null, null);
        break;
      }
    }
    assert(ccUi.chronoCurveTab == 1, "Expected Vol Curve tab click to switch chronoCurveTab to 1");
    const dlCcVol = buildBuiltinDeviceLayout(ccRc, &ccSlot, ccUi, model.palette());
    ccPid = -1;
    ccVal = -1.0f;
    bool clickedSc = false;
    foreach (const ref pl; dlCcVol.pills) {
      if (pl.label == "Sidechain") {
        clickedSc = true;
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            ccRc, &model, &ccSlot, ccUi, 1, (int t, int p, uint pid, float v) {
          ccPid = cast(int)pid;
          ccVal = v;
        }, null, null, null, null);
        break;
      }
    }
    assert(clickedSc && ccPid == 1 && ccVal > 0.08f && ccVal < 0.10f,
        "Expected Sidechain pad click to emit param 1 = 1/11");

    // Click and drag a breakpoint on the 2-bar curve canvas
    const int dragX = dlCcVol.canvasRc.middlex;
    const int dragY0 = dlCcVol.canvasRc.top + dp(14);
    const int dragY1 = dlCcVol.canvasRc.bottom - dp(16);
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left,
        MouseFlag.LButton, cast(short)dragX, cast(short)dragY0), ccRc, &model,
        &ccSlot, ccUi, 1, null, null, null, null, null);
    assert(ccUi.chronoDragPoint >= 0 && ccUi.chronoDragPoint < 9,
        "Expected canvas click to grab nearest breakpoint");
    const int grabbedIdx = ccUi.chronoDragPoint;
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.Move, MouseButton.None,
        MouseFlag.LButton, cast(short)dragX, cast(short)dragY1), ccRc, &model,
        &ccSlot, ccUi, 1, null, null, null, null, null);
    assert(ccUi.chronoVolPts[grabbedIdx] < 0.35f,
        "Expected dragging breakpoint downward to lower curve point Y value");
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonUp,
        MouseButton.Left, 0, cast(short)dragX, cast(short)dragY1), ccRc,
        &model, &ccSlot, ccUi, 1, null, null, null, null, null);
    assert(ccUi.chronoDragPoint == -1, "Expected ButtonUp to release breakpoint drag");
    drawBuiltinDevicePanel(ccBuf, ccRc, &model, &ccSlot, ccUi, FontRef.init);
  }

  // 15. v2.2 Phase 2: AetherVerb custom panel (routing selector, IR/FDN blend fader, Shimmer/Freeze/PD Sync)
  {
    PluginSlotState avSlot;
    avSlot.uri = "builtin://aetherverb";
    avSlot.name = "AetherVerb";
    assert(hasCustomBuiltinDeviceUi(&avSlot), "Expected custom AetherVerb device UI");
    BuiltinDeviceUiState avUi;
    Rect avRc = Rect(0, 32, 520, 322);
    auto avBuf = new ColorDrawBuf(520, 330);
    drawBuiltinDevicePanel(avBuf, avRc, &model, &avSlot, avUi, FontRef.init);
    const dlAv = buildBuiltinDeviceLayout(avRc, &avSlot, avUi, model.palette());
    assert(dlAv.pills.length >= 7,
        "Expected 4 routing pills + Freeze + Shimmer Pitch + PD Sync pills");
    assert(dlAv.sliders.length >= 1, "Expected IR/FDN vertical Blend fader");
    assert(dlAv.knobs.length >= 7, "Expected Decay/Damping/Shimmer/Mod/Pre-Delay/Ducking/Mix knobs");

    // Click 'Parallel' routing pill (index 1 -> param 0 = 1/3)
    int avPid = -1;
    float avVal = -1.0f;
    const auto parPill = dlAv.pills[1];
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left,
        MouseFlag.LButton, cast(short)parPill.rc.middlex, cast(short)parPill.rc
        .middley), avRc, &model, &avSlot, avUi, 1, (int t, int p, uint pid, float v) {
      avPid = cast(int)pid;
      avVal = v;
    }, null, null, null, null);
    assert(avPid == 0 && avVal > 0.30f && avVal < 0.36f,
        "Expected Parallel pill click to emit param 0 = 1/3");

    // Click Freeze toggle pill (param 6)
    avPid = -1;
    avVal = -1.0f;
    foreach (const ref pl; dlAv.pills) {
      if (pl.label == "Freeze") {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            avRc, &model, &avSlot, avUi, 1, (int t, int p, uint pid, float v) {
          avPid = cast(int)pid;
          avVal = v;
        }, null, null, null, null);
        break;
      }
    }
    assert(avPid == 6 && avVal > 0.5f, "Expected Freeze pill click to toggle param 6 on");

    // Drag IR/FDN Blend fader (param 1)
    avPid = -1;
    const auto blendSl = dlAv.sliders[0];
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left,
        MouseFlag.LButton, cast(short)blendSl.rc.middlex, cast(short)(blendSl.rc
        .top + dp(4))), avRc, &model, &avSlot, avUi, 1, (int t, int p, uint pid, float v) {
      avPid = cast(int)pid;
      avVal = v;
    }, null, null, null, null);
    assert(avPid == 1 && avVal > 0.7f, "Expected Blend fader click near top to emit param 1 > 0.7");
    drawBuiltinDevicePanel(avBuf, avRc, &model, &avSlot, avUi, FontRef.init);
  }

  // 16. v2.2 Phase 2: Kasset custom panel (tape deck aesthetic, Dual/Ping-Pong/M-S, Sync, 12 knobs)
  {
    PluginSlotState ksSlot;
    ksSlot.uri = "builtin://kasset";
    ksSlot.name = "Kasset";
    assert(hasCustomBuiltinDeviceUi(&ksSlot), "Expected custom Kasset device UI");
    BuiltinDeviceUiState ksUi;
    Rect ksRc = Rect(0, 32, 540, 332);
    auto ksBuf = new ColorDrawBuf(540, 340);
    drawBuiltinDevicePanel(ksBuf, ksRc, &model, &ksSlot, ksUi, FontRef.init);
    const dlKs = buildBuiltinDeviceLayout(ksRc, &ksSlot, ksUi, model.palette());
    assert(dlKs.pills.length >= 4, "Expected Dual/Ping-Pong/M-S routing pills + Sync toggle");
    assert(dlKs.knobs.length == 12, "Expected 12 Kasset knobs (Time L/R, FB, Sat, Wow, Flut, Diff, HP, LP, Res, Duck, Mix)");

    // Click 'Ping-Pong' pill (index 1 -> param 0 = 0.5)
    int ksPid = -1;
    float ksVal = -1.0f;
    const auto ppPill = dlKs.pills[1];
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left,
        MouseFlag.LButton, cast(short)ppPill.rc.middlex, cast(short)ppPill.rc
        .middley), ksRc, &model, &ksSlot, ksUi, 1, (int t, int p, uint pid, float v) {
      ksPid = cast(int)pid;
      ksVal = v;
    }, null, null, null, null);
    assert(ksPid == 0 && ksVal > 0.45f && ksVal < 0.55f,
        "Expected Ping-Pong pill click to emit param 0 = 0.5");

    // Click 'Sync' toggle pill (param 1)
    ksPid = -1;
    foreach (const ref pl; dlKs.pills) {
      if (pl.label == "Sync") {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            ksRc, &model, &ksSlot, ksUi, 1, (int t, int p, uint pid, float v) {
          ksPid = cast(int)pid;
          ksVal = v;
        }, null, null, null, null);
        break;
      }
    }
    assert(ksPid == 1 && ksVal < 0.5f, "Expected Sync pill click to toggle param 1 off");
    drawBuiltinDevicePanel(ksBuf, ksRc, &model, &ksSlot, ksUi, FontRef.init);
  }

  // 17. v2.2 Phase 2: DriftShift custom panel (Pitch/Freq/Ring tabs, LCD readout, MIDI Track, 6 knobs)
  {
    PluginSlotState dsSlot;
    dsSlot.uri = "builtin://driftshift";
    dsSlot.name = "DriftShift";
    assert(hasCustomBuiltinDeviceUi(&dsSlot), "Expected custom DriftShift device UI");
    BuiltinDeviceUiState dsUi;
    Rect dsRc = Rect(0, 32, 440, 292);
    auto dsBuf = new ColorDrawBuf(440, 300);
    drawBuiltinDevicePanel(dsBuf, dsRc, &model, &dsSlot, dsUi, FontRef.init);
    const dlDs = buildBuiltinDeviceLayout(dsRc, &dsSlot, dsUi, model.palette());
    assert(dlDs.pills.length >= 4, "Expected Pitch/Freq/Ring mode tabs + MIDI Track toggle");
    assert(dlDs.knobs.length == 6,
        "Expected Semitones, Fine, Formant, Freq Hz, Feedback, Mix knobs");

    // Click 'Ring' mode tab (index 2 -> param 0 = 1.0)
    int dsPid = -1;
    float dsVal = -1.0f;
    const auto ringPill = dlDs.pills[2];
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left,
        MouseFlag.LButton, cast(short)ringPill.rc.middlex, cast(short)ringPill.rc
        .middley), dsRc, &model, &dsSlot, dsUi, 1, (int t, int p, uint pid, float v) {
      dsPid = cast(int)pid;
      dsVal = v;
    }, null, null, null, null);
    assert(dsPid == 0 && dsVal > 0.95f, "Expected Ring mode tab click to emit param 0 = 1.0");

    // Click 'MIDI Track' toggle pill (param 5)
    dsPid = -1;
    dsVal = -1.0f;
    foreach (const ref pl; dlDs.pills) {
      if (pl.label == "MIDI Track") {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            dsRc, &model, &dsSlot, dsUi, 1, (int t, int p, uint pid, float v) {
          dsPid = cast(int)pid;
          dsVal = v;
        }, null, null, null, null);
        break;
      }
    }
    assert(dsPid == 5 && dsVal > 0.5f, "Expected MIDI Track pill click to toggle param 5 on");
    drawBuiltinDevicePanel(dsBuf, dsRc, &model, &dsSlot, dsUi, FontRef.init);
  }

  // 18. v2.2 Phase 3: PrismWT custom panel (dual WT canvases, Unison bar, Dual ZDF Filter A/B, 3 ADSR, 8-slot Mod Matrix)
  {
    PluginSlotState pwSlot;
    pwSlot.uri = "builtin://prism_wt";
    pwSlot.name = "PrismWT";
    assert(hasCustomBuiltinDeviceUi(&pwSlot), "Expected custom PrismWT device UI");
    BuiltinDeviceUiState pwUi;
    Rect pwRc = Rect(0, 32, 780, 472);
    auto pwBuf = new ColorDrawBuf(780, 480);
    drawBuiltinDevicePanel(pwBuf, pwRc, &model, &pwSlot, pwUi, FontRef.init);
    const dlPw = buildBuiltinDeviceLayout(pwRc, &pwSlot, pwUi, model.palette());
    assert(dlPw.pills.length >= 10, "Expected Osc A/B bank & warp pills, Filter routing pills, and Env 1/2/3 tab pills");
    assert(dlPw.knobs.length >= 16, "Expected Osc A/B, Unison, Dual Filter A/B, and ADSR knobs");

    // Click 'Analog' bank pill for Osc A (param 0 = 1/5 = 0.2)
    int pwPid = -1;
    float pwVal = -1.0f;
    foreach (const ref pl; dlPw.pills) {
      if (pl.label == "Analog" && pl.paramId == 0u) {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            pwRc, &model, &pwSlot, pwUi, 1, (int t, int p, uint pid, float v) {
          pwPid = cast(int)pid;
          pwVal = v;
        }, null, null, null, null);
        break;
      }
    }
    assert(pwPid == 0 && pwVal > 0.15f && pwVal < 0.25f,
        "Expected PrismWT Osc A Analog bank pill to emit param 0 = 0.2");

    // Click 'Parallel' filter routing pill (param 35 = 0.5)
    pwPid = -1;
    pwVal = -1.0f;
    foreach (const ref pl; dlPw.pills) {
      if (pl.label == "Parallel" && pl.paramId == 35u) {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            pwRc, &model, &pwSlot, pwUi, 1, (int t, int p, uint pid, float v) {
          pwPid = cast(int)pid;
          pwVal = v;
        }, null, null, null, null);
        break;
      }
    }
    assert(pwPid == 35 && pwVal > 0.45f && pwVal < 0.55f,
        "Expected PrismWT Parallel routing pill to emit param 35 = 0.5");

    // Switch ADSR envelope tab to Env 2
    foreach (const ref pl; dlPw.pills) {
      if (pl.label == "Env 2") {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            pwRc, &model, &pwSlot, pwUi, 1, null, null, null, null, null);
        break;
      }
    }
    assert(pwUi.prismEnvTab == 1, "Expected Env 2 pill click to switch prismEnvTab to 1");
    drawBuiltinDevicePanel(pwBuf, pwRc, &model, &pwSlot, pwUi, FontRef.init);
  }

  // 19. v2.2 Phase 3: Nebula custom panel (waveform + grain pos/spray overlay, Classic/Loop/Cloud, Live Capture)
  {
    PluginSlotState nbSlot;
    nbSlot.uri = "builtin://nebula";
    nbSlot.name = "Nebula";
    assert(hasCustomBuiltinDeviceUi(&nbSlot), "Expected custom Nebula device UI");
    BuiltinDeviceUiState nbUi;
    Rect nbRc = Rect(0, 32, 560, 352);
    auto nbBuf = new ColorDrawBuf(560, 360);
    drawBuiltinDevicePanel(nbBuf, nbRc, &model, &nbSlot, nbUi, FontRef.init);
    const dlNb = buildBuiltinDeviceLayout(nbRc, &nbSlot, nbUi, model.palette());
    assert(dlNb.pills.length >= 8, "Expected Classic/Loop/Cloud mode tabs, Hann/Tukey/Tri/Perc window pills, and Live Capture arm button");
    assert(dlNb.knobs.length >= 10,
        "Expected Position/Spray/Size/Density/Pitch/Pan Spread/Filter/Amp knobs");

    // Click 'Cloud' mode tab (param 0 = 1.0)
    int nbPid = -1;
    float nbVal = -1.0f;
    foreach (const ref pl; dlNb.pills) {
      if (pl.label == "Cloud") {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            nbRc, &model, &nbSlot, nbUi, 1, (int t, int p, uint pid, float v) {
          nbPid = cast(int)pid;
          nbVal = v;
        }, null, null, null, null);
        break;
      }
    }
    assert(nbPid == 0 && nbVal > 0.95f, "Expected Nebula Cloud tab click to emit param 0 = 1.0");

    // Click 'Live Cap' arm button (param 9 toggle)
    nbPid = -1;
    nbVal = -1.0f;
    foreach (const ref pl; dlNb.pills) {
      if (pl.label == "Live Cap") {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            nbRc, &model, &nbSlot, nbUi, 1, (int t, int p, uint pid, float v) {
          nbPid = cast(int)pid;
          nbVal = v;
        }, null, null, null, null);
        break;
      }
    }
    assert(nbPid == 9 && nbVal > 0.5f, "Expected Nebula Live Cap click to toggle param 9 on");
    drawBuiltinDevicePanel(nbBuf, nbRc, &model, &nbSlot, nbUi, FontRef.init);
  }

  // 20. v2.2 Phase 3: Resona custom panel (Exciter selector, String vs 16-Mode Modal, 16-mode bargraph)
  {
    PluginSlotState rsSlot;
    rsSlot.uri = "builtin://resona";
    rsSlot.name = "Resona";
    assert(hasCustomBuiltinDeviceUi(&rsSlot), "Expected custom Resona device UI");
    BuiltinDeviceUiState rsUi;
    Rect rsRc = Rect(0, 32, 560, 342);
    auto rsBuf = new ColorDrawBuf(560, 350);
    drawBuiltinDevicePanel(rsBuf, rsRc, &model, &rsSlot, rsUi, FontRef.init);
    const dlRs = buildBuiltinDeviceLayout(rsRc, &rsSlot, rsUi, model.palette());
    assert(dlRs.pills.length >= 10, "Expected String/16-Mode Modal toggle, Mallet/Pick/Noise/Bow exciters, and 4 Material pills");
    assert(dlRs.knobs.length >= 10, "Expected Exciter, Damping, Brightness, Decay, Inharmonicity, Spread, Width, Volume knobs");

    // Click '16-Mode' toggle pill (param 0 = 1.0)
    int rsPid = -1;
    float rsVal = -1.0f;
    foreach (const ref pl; dlRs.pills) {
      if (pl.label == "16-Mode") {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            rsRc, &model, &rsSlot, rsUi, 1, (int t, int p, uint pid, float v) {
          rsPid = cast(int)pid;
          rsVal = v;
        }, null, null, null, null);
        break;
      }
    }
    assert(rsPid == 0 && rsVal > 0.95f, "Expected Resona 16-Mode pill to emit param 0 = 1.0");

    // Click 'Bow' exciter pill (param 1 = 1.0)
    rsPid = -1;
    rsVal = -1.0f;
    foreach (const ref pl; dlRs.pills) {
      if (pl.label == "Bow") {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            rsRc, &model, &rsSlot, rsUi, 1, (int t, int p, uint pid, float v) {
          rsPid = cast(int)pid;
          rsVal = v;
        }, null, null, null, null);
        break;
      }
    }
    assert(rsPid == 1 && rsVal > 0.95f, "Expected Resona Bow pill to emit param 1 = 1.0");
    drawBuiltinDevicePanel(rsBuf, rsRc, &model, &rsSlot, rsUi, FontRef.init);
  }

  // 21. v2.2 Phase 3: Harmonia custom panel (128-partial spectrum bargraph, Spectral Filter curve, Prism/Harmonizer/Blur, Resynthesize)
  {
    PluginSlotState hmSlot;
    hmSlot.uri = "builtin://harmonia";
    hmSlot.name = "Harmonia";
    assert(hasCustomBuiltinDeviceUi(&hmSlot), "Expected custom Harmonia device UI");
    BuiltinDeviceUiState hmUi;
    Rect hmRc = Rect(0, 32, 580, 362);
    auto hmBuf = new ColorDrawBuf(580, 370);
    drawBuiltinDevicePanel(hmBuf, hmRc, &model, &hmSlot, hmUi, FontRef.init);
    const dlHm = buildBuiltinDeviceLayout(hmRc, &hmSlot, hmUi, model.palette());
    assert(dlHm.pills.length >= 1, "Expected Resynthesize action button pill");
    assert(dlHm.knobs.length >= 12,
        "Expected Spectral Filter, Prism, Harmonizer, Blur, Tilt, and Env knobs");

    // Click 'Resynthesize' action button (actionKind == 4 -> onLoadSample)
    bool resynthCalled = false;
    foreach (const ref pl; dlHm.pills) {
      if (pl.label == "Resynthesize") {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            hmRc, &model, &hmSlot, hmUi, 1, null, null, null, (int t, int p) {
          resynthCalled = true;
        }, null);
        break;
      }
    }
    assert(resynthCalled, "Expected Harmonia Resynthesize button to invoke onLoadSample hook");
    drawBuiltinDevicePanel(hmBuf, hmRc, &model, &hmSlot, hmUi, FontRef.init);
  }

  // 22. v2.2 Phase 4: Kumi Modular Rack custom panel (8 Macros, Parallel/Serial/3-Band routing, crossovers, chain solo/mute/gain/pan/PDC)
  {
    PluginSlotState kmSlot;
    kmSlot.uri = "builtin://kumi";
    kmSlot.name = "Kumi";
    assert(hasCustomBuiltinDeviceUi(&kmSlot), "Expected custom Kumi device UI");
    assert(resolveBuiltinDeviceKind(&kmSlot) == BuiltinDeviceKind.KUMI);
    BuiltinDeviceUiState kmUi;
    Rect kmRc = Rect(0, 32, 640, 392);
    auto kmBuf = new ColorDrawBuf(640, 400);
    drawBuiltinDevicePanel(kmBuf, kmRc, &model, &kmSlot, kmUi, FontRef.init);
    const dlKm = buildBuiltinDeviceLayout(kmRc, &kmSlot, kmUi, model.palette());
    assert(dlKm.knobs.length >= 12, "Expected 8 Macro knobs + Low-Mid/Mid-High crossover + Dry/Wet + Output Gain knobs");
    assert(dlKm.pills.length >= 10, "Expected Parallel/Serial/3-Band Split routing tabs, Enable, and per-chain Solo/Mute pills");

    // Sweep Macro 1 knob (param 0) via vertical mouse drag
    int kmPid = -1;
    float kmVal = -1.0f;
    const auto m1 = dlKm.knobs[0];
    assert(m1.paramId == 0u, "Expected first Kumi knob to be Macro 1 (param 0)");
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left, MouseFlag.LButton, cast(short)m1.cx, cast(short)m1.cy), kmRc,
        &model, &kmSlot, kmUi, 1, (int t, int p, uint pid, float v) {
      kmPid = cast(int)pid;
      kmVal = v;
    }, null, null, null, null);
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.Move, MouseButton.None,
        MouseFlag.LButton, cast(short)m1.cx, cast(short)(m1.cy - 40)), kmRc,
        &model, &kmSlot, kmUi, 1, (int t, int p, uint pid, float v) {
      kmPid = cast(int)pid;
      kmVal = v;
    }, null, null, null, null);
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonUp,
        MouseButton.Left, 0, cast(short)m1.cx, cast(short)(m1.cy - 40)), kmRc,
        &model, &kmSlot, kmUi, 1, null, null, null, null, null);
    assert(kmPid == 0 && kmVal > 0.25f,
        "Expected dragging Kumi Macro 1 knob to emit param 0 > 0.25");

    // Click '3-Band Split' routing mode tab (param 8 = 1.0)
    kmPid = -1;
    kmVal = -1.0f;
    foreach (const ref pl; dlKm.pills) {
      if (pl.label == "3-Band Split") {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            kmRc, &model, &kmSlot, kmUi, 1, (int t, int p, uint pid, float v) {
          kmPid = cast(int)pid;
          kmVal = v;
        }, null, null, null, null);
        break;
      }
    }
    assert(kmPid == 8 && kmVal > 0.95f, "Expected clicking 3-Band Split tab to emit P_ROUTING_MODE (param 8) = 1.0");

    // Toggle Chain 1 Solo ('S') and Chain 2 Mute ('M')
    bool clickedSolo = false;
    bool clickedMute = false;
    foreach (const ref pl; dlKm.pills) {
      if (!clickedSolo && pl.label == "S" && pl.uiTabVal == 0) {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            kmRc, &model, &kmSlot, kmUi, 1, null, null, null, null, null);
        clickedSolo = true;
      } else if (!clickedMute && pl.label == "M" && pl.uiTabVal == 1) {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            kmRc, &model, &kmSlot, kmUi, 1, null, null, null, null, null);
        clickedMute = true;
      }
    }
    assert(clickedSolo && kmUi.kumiChainSolo[0],
        "Expected clicking Chain 1 Solo pill to toggle kumiChainSolo[0]");
    assert(clickedMute && kmUi.kumiChainMute[1],
        "Expected clicking Chain 2 Mute pill to toggle kumiChainMute[1]");
    drawBuiltinDevicePanel(kmBuf, kmRc, &model, &kmSlot, kmUi, FontRef.init);
  }
}
