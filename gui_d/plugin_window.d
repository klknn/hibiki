module gui_d.plugin_window;

import core.stdc.math : cosf, expf;
import dlangui;
import dlangui.graphics.drawbuf : ColorDrawBuf, DrawBuf;
import dlangui.graphics.fonts : FontWeight;
import dlangui.widgets.widget : Visibility, Widget;
import gui_d.device_panels : applyBuiltinDevicePreset, buildBuiltinDeviceLayout,
  BuiltinDeviceUiState,
  deleteUserDevicePreset, drawBuiltinDevicePanel, handleBuiltinDeviceMouse,
  hasCustomBuiltinDeviceUi,
  listUserDevicePresets, loadUserDevicePreset,
  preferredDeviceBodySize, resolveBuiltinDeviceKind, saveUserDevicePreset;
import gui_d.icons : DawIcon, drawDawIcon;
import gui_d.theme : adjustColorBrightness, dp, dpf, drawCard, drawCenteredText,
  drawRotaryKnob, drawThemeCard, drawThickLine,
  drawVCenteredText, FlPalette,
  getDawFont, getDawMonoFont, getFlPalette, safeWidgetFont, ScopedRetroAntialias, truncateLabel;
import gui_d.transport_model : DrumPadSlotState, MidiEffectSlotState,
  ParamItemState, PluginSlotState, TransportModel;
import gui_d.workspace : activateParentWindow;
import std.algorithm : canFind, startsWith;
import std.format : format;
import std.string : toLower;
import std.utf : toUTF32;

/// Target source shown inside the Fruity Wrapper window (Channel Generator vs Mixer FX Slot).
enum WrapperTargetKind {
  CHANNEL_GENERATOR,
  MIXER_FX,
}

private enum int WRAP_HDR_H = 32;
private enum int MIDI_FX_STRIP_H = 26;
private enum int MIDI_FX_PANEL_H = 76;
private enum int SCOPE_H = 74;

struct PluginWrapperMetrics {
  int hdrH;
  int midiFxStripH;
  int midiFxPanelH;
  int scopeH;
  Rect hdrRc;
  Rect midiFxStripRc;
  Rect midiFxPanelRc;
  Rect bodyRc;
  Rect prevRc;
  Rect presRc;
  Rect nextRc;
  Rect abRc;
  Rect scRc;
  Rect midiRc;
  Rect guiRc;
  Rect bypRc;
  Rect scopeRc;
  Rect sampleLoadRc;
  Rect editorDstRc;
  int gridTop;
  int gridH;
}

PluginWrapperMetrics computePluginWrapperMetrics(Rect rc,
    bool showRouting = false, bool showMidiFxStrip = false, bool midiFxPanelOpen = false) nothrow @safe {
  PluginWrapperMetrics m;
  m.hdrH = dp(WRAP_HDR_H);
  m.midiFxStripH = showMidiFxStrip ? dp(MIDI_FX_STRIP_H) : 0;
  m.midiFxPanelH = (showMidiFxStrip && midiFxPanelOpen) ? dp(MIDI_FX_PANEL_H) : 0;
  m.scopeH = dp(SCOPE_H);
  m.hdrRc = Rect(rc.left, rc.top, rc.right, rc.top + m.hdrH);
  m.midiFxStripRc = Rect(rc.left, m.hdrRc.bottom, rc.right, m.hdrRc.bottom + m
      .midiFxStripH);
  m.midiFxPanelRc = Rect(rc.left, m.midiFxStripRc.bottom, rc.right,
      m.midiFxStripRc.bottom + m.midiFxPanelH);
  const int bodyTop = m.midiFxPanelRc.bottom;
  m.bodyRc = Rect(rc.left, bodyTop, rc.right, rc.bottom);
  m.guiRc = Rect(m.hdrRc.right - dp(86), m.hdrRc.top + dp(5),
      m.hdrRc.right - dp(28), m.hdrRc.bottom - dp(5));
  m.bypRc = Rect(m.hdrRc.right - dp(28), m.hdrRc.top + dp(5),
      m.hdrRc.right - dp(8), m.hdrRc.bottom - dp(5));
  m.midiRc = Rect(m.guiRc.left - dp(44), m.hdrRc.top + dp(5),
      m.guiRc.left - dp(4), m.hdrRc.bottom - dp(5));
  m.scRc = Rect(m.midiRc.left - dp(42), m.hdrRc.top + dp(5),
      m.midiRc.left - dp(2), m.hdrRc.bottom - dp(5));
  if (!showRouting) {
    if (rc.width >= dp(410)) {
      m.prevRc = Rect(m.hdrRc.left + dp(150), m.hdrRc.top + dp(5),
          m.hdrRc.left + dp(172), m.hdrRc.bottom - dp(5));
      m.presRc = Rect(m.hdrRc.left + dp(172), m.hdrRc.top + dp(5),
          m.hdrRc.left + dp(288), m.hdrRc.bottom - dp(5));
      m.nextRc = Rect(m.hdrRc.left + dp(288), m.hdrRc.top + dp(5),
          m.hdrRc.left + dp(310), m.hdrRc.bottom - dp(5));
      if (m.nextRc.right + dp(34) < m.guiRc.left) {
        m.abRc = Rect(m.nextRc.right + dp(6), m.hdrRc.top + dp(5),
            m.nextRc.right + dp(34), m.hdrRc.bottom - dp(5));
      }
    } else {
      const int nextR = m.guiRc.left - dp(6);
      const int btnW = dp(18);
      const int presW = (rc.width >= dp(300)) ? dp(76) : dp(48);
      m.nextRc = Rect(nextR - btnW, m.hdrRc.top + dp(5), nextR, m.hdrRc.bottom - dp(
          5));
      m.presRc = Rect(m.nextRc.left - presW, m.hdrRc.top + dp(5), m.nextRc.left,
          m.hdrRc.bottom - dp(5));
      m.prevRc = Rect(m.presRc.left - btnW, m.hdrRc.top + dp(5), m.presRc.left,
          m.hdrRc.bottom - dp(5));
    }
  } else if (rc.width >= dp(410)) {
    m.prevRc = Rect(m.hdrRc.left + dp(148), m.hdrRc.top + dp(5),
        m.hdrRc.left + dp(166), m.hdrRc.bottom - dp(5));
    const int presRight = m.scRc.left - dp(56);
    const int safePresRight = (presRight > m.prevRc.right + dp(40)) ? presRight : m
      .prevRc.right + dp(80);
    m.presRc = Rect(m.prevRc.right, m.hdrRc.top + dp(5), safePresRight, m.hdrRc
        .bottom - dp(5));
    m.nextRc = Rect(m.presRc.right, m.hdrRc.top + dp(5), m.presRc.right + dp(18),
        m.hdrRc.bottom - dp(5));
    if (m.nextRc.right + dp(32) < m.scRc.left) {
      m.abRc = Rect(m.nextRc.right + dp(4), m.hdrRc.top + dp(5),
          m.nextRc.right + dp(30), m.hdrRc.bottom - dp(5));
    }
  } else {
    const int nextR = m.scRc.left - dp(4);
    const int btnW = dp(16);
    const int presW = (rc.width >= dp(320)) ? dp(58) : dp(38);
    m.nextRc = Rect(nextR - btnW, m.hdrRc.top + dp(5), nextR, m.hdrRc.bottom - dp(
        5));
    m.presRc = Rect(m.nextRc.left - presW, m.hdrRc.top + dp(5), m.nextRc.left,
        m.hdrRc.bottom - dp(5));
    m.prevRc = Rect(m.presRc.left - btnW, m.hdrRc.top + dp(5), m.presRc.left,
        m.hdrRc.bottom - dp(5));
  }
  m.scopeRc = Rect(rc.left + dp(10), bodyTop + dp(8), rc.right - dp(10), bodyTop + dp(
      8) + m.scopeH);
  m.sampleLoadRc = Rect(m.scopeRc.right - dp(86), m.scopeRc.top + dp(4),
      m.scopeRc.right - dp(4), m.scopeRc.top + dp(22));
  m.editorDstRc = Rect(rc.left + dp(8), bodyTop + dp(6), rc.right - dp(8), rc
      .bottom - dp(8));
  m.gridTop = m.scopeRc.bottom + dp(10);
  m.gridH = rc.bottom - m.gridTop - dp(8);
  return m;
}

/// Returns preferred client size `(width, height)` in device pixels for `plug`'s Fruity Wrapper body+header.
Point preferredPluginWrapperSize(const(PluginSlotState)* plug, bool showRawParams = false) nothrow @safe {
  const int hdrH = dp(WRAP_HDR_H) + ((plug && plug.isInstrument) ? dp(MIDI_FX_STRIP_H) : 0);
  if (plug && plug.remoteEditorOpen && plug.editorW > 0 && plug.editorH > 0) {
    int ew = plug.editorW + dp(16);
    int eh = plug.editorH + hdrH + dp(14);
    if (ew < dp(320))
      ew = dp(320);
    if (ew > dp(1040))
      ew = dp(1040);
    if (eh < dp(220))
      eh = dp(220);
    if (eh > dp(740))
      eh = dp(740);
    return Point(ew, eh);
  }
  if (!showRawParams && hasCustomBuiltinDeviceUi(plug)) {
    const sz = preferredDeviceBodySize(resolveBuiltinDeviceKind(plug));
    return Point(dp(sz.width), hdrH + dp(sz.height));
  }
  return Point(dp(430), hdrH + dp(240));
}

/// Computes aspect-fit destination rectangle for a remote VST3 framebuffer inside `availRc`.
Rect computeRemoteEditorFitRect(Rect availRc, int srcW, int srcH) nothrow @safe {
  if (srcW <= 0 || srcH <= 0 || availRc.width <= 0 || availRc.height <= 0)
    return availRc;
  const double sx = cast(double)availRc.width / cast(double)srcW;
  const double sy = cast(double)availRc.height / cast(double)srcH;
  const double s = sx < sy ? sx : sy;
  const int dw = cast(int)(srcW * s);
  const int dh = cast(int)(srcH * s);
  const int x0 = availRc.left + (availRc.width - dw) / 2;
  const int y0 = availRc.top + (availRc.height - dh) / 2;
  return Rect(x0, y0, x0 + dw, y0 + dh);
}

/// Applies a deterministic preset parameter snapshot when cycling Presets `< >`.
void applyPluginPresetValues(ref PluginSlotState plug, int presetIdx) @safe {
  if (plug.params.length == 0)
    return;
  const int pMod = ((presetIdx % 5) + 5) % 5;
  foreach (i, ref pm; plug.params) {
    final switch (pMod) {
    case 0: // Default
      pm.currentValue = pm.defaultValue;
      break;
    case 1: // Warm Analog
      pm.currentValue = (i % 2 == 0) ? 0.38f : 0.62f;
      break;
    case 2: // Punchy Club
      pm.currentValue = (i % 2 == 0) ? 0.78f : 0.48f;
      break;
    case 3: // Wide Stereo
      pm.currentValue = (i % 3 == 0) ? 0.85f : 0.55f;
      break;
    case 4: // Init
      pm.currentValue = 0.50f;
      break;
    }
  }
}

private bool isSamplerPlugin(const(PluginSlotState)* plug) pure nothrow @safe {
  if (!plug)
    return false;
  foreach (c; ["sampler", "Sampler"]) {
    if (plug.uri.length > 0 && canFind(plug.uri, c))
      return true;
    if (plug.name.length > 0 && canFind(plug.name, c))
      return true;
  }
  return false;
}

private bool isDrumPlugin(const(PluginSlotState)* plug) pure nothrow @safe {
  if (!plug)
    return false;
  if (plug.drumPads.length > 0)
    return true;
  return canFind(plug.uri, "drum_machine") || canFind(plug.name, "Drum");
}

/// Resolves the active `PluginSlotState*` being edited by the Plugin Wrapper.
PluginSlotState* resolveActiveWrapperPlugin(TransportModel* model,
    WrapperTargetKind kind, int trackOrChannelIdx, int fxSlotIdx) @trusted {
  if (!model)
    return null;
  if (kind == WrapperTargetKind.CHANNEL_GENERATOR) {
    foreach (ref ch; model.channels) {
      if (ch.index == trackOrChannelIdx)
        return &ch.generatorPlugin;
    }
    if (model.channels.length > 0)
      return &model.channels[0].generatorPlugin;
    return null;
  }
  foreach (ref t; model.tracks) {
    if (t.index == trackOrChannelIdx) {
      foreach (ref p; t.plugins) {
        if (p.pluginIndex == fxSlotIdx)
          return &p;
      }
      if (t.plugins.length > 0)
        return &t.plugins[0];
    }
  }
  return null;
}

/// Maps `dB` value into normalized `[0..1]` range across `[minDb .. maxDb]`.
private float normalizeDb(float db, float minDb, float maxDb) pure nothrow @safe {
  if (maxDb <= minDb)
    return 0.0f;
  float n = (db - minDb) / (maxDb - minDb);
  if (n < 0.0f)
    n = 0.0f;
  if (n > 1.0f)
    n = 1.0f;
  return n;
}

private void drawSpectrumCurve(DrawBuf buf, Rect scopeRc, int pad, const(float)[] mags,
    uint col) {
  if (mags.length < 2)
    return;
  const int sw = scopeRc.width - pad * 2;
  const int sh = scopeRc.height - pad * 2;
  if (sw <= dp(8) || sh <= dp(8))
    return;
  float prevX = scopeRc.left + pad;
  float prevY = scopeRc.bottom - pad - normalizeDb(mags[0], -60.0f, 12.0f) * sh;
  foreach (i; 1 .. mags.length) {
    const float t = cast(float)i / cast(float)(mags.length - 1);
    const float x = scopeRc.left + pad + t * sw;
    const float y = scopeRc.bottom - pad - normalizeDb(mags[i], -60.0f, 12.0f) * sh;
    drawThickLine(buf, prevX, prevY, x, y, dpf(1.75f), col);
    prevX = x;
    prevY = y;
  }
}

/// Renders the FL Studio 2026 Fruity Wrapper Plugin Editor canvas.
private bool hasActiveRemoteEditorFrame(const(PluginSlotState)* plug) pure nothrow @safe {
  return plug !is null && plug.remoteEditorOpen && plug.editorW > 0 &&
    plug.editorH > 0 && plug.editorRgba.length >= cast(size_t)(plug.editorW * plug
        .editorH * 4);
}

/// Layout of one MIDI FX chip in the pre-generator MIDI FX strip.
struct MidiFxChipLayout {
  int slotIdx = -1;
  Rect chipRc;
  Rect ledRc;
  Rect closeRc;
}

/// Complete geometry for the pre-generator MIDI FX strip bar.
struct MidiFxStripLayout {
  MidiFxChipLayout[] chips;
  Rect addBtnRc;
}

/// Computes deterministic chip + `[+]` add button geometry inside `stripRc`.
MidiFxStripLayout buildMidiFxStripLayout(Rect stripRc, const(MidiEffectSlotState)[] midiEffects) nothrow @safe {
  MidiFxStripLayout lay;
  const int addW = dp(46);
  lay.addBtnRc = Rect(stripRc.right - addW - dp(6), stripRc.top + dp(3),
      stripRc.right - dp(6), stripRc.bottom - dp(3));
  int x = stripRc.left + dp(56);
  const int maxX = lay.addBtnRc.left - dp(6);
  const int chipH = stripRc.height - dp(6);
  const int chipW = dp(86);
  const int gap = dp(4);
  foreach (i, const ref fx; midiEffects) {
    if (x + dp(54) > maxX)
      break;
    int w = chipW;
    if (x + w > maxX)
      w = maxX - x;
    MidiFxChipLayout c;
    c.slotIdx = cast(int)i;
    c.chipRc = Rect(x, stripRc.top + dp(3), x + w, stripRc.top + dp(3) + chipH);
    c.ledRc = Rect(c.chipRc.left + dp(3), c.chipRc.top + dp(4),
        c.chipRc.left + dp(13), c.chipRc.bottom - dp(4));
    c.closeRc = Rect(c.chipRc.right - dp(15), c.chipRc.top + dp(2),
        c.chipRc.right - dp(2), c.chipRc.bottom - dp(2));
    lay.chips ~= c;
    x += w + gap;
  }
  return lay;
}

/// Interactive control inside a dedicated MIDI FX mini-panel (segmented button or rotary knob).
struct MidiFxMiniCtrl {
  uint paramId = 0;
  string label;
  string valueText;
  Rect rc;
  int cx = 0;
  int cy = 0;
  int radius = 0;
  bool isButton = false;
  float clickValue = 0.0f;
  float currentValue = 0.0f;
  bool active = false;
}

/// Computed layout for the expanded MIDI FX mini-panel (`ArpGen`, `ScaleLock`, `Chordify`, `Humanize`).
struct MidiFxMiniLayout {
  MidiFxMiniCtrl[] ctrls;
  ushort scaleMask = 0;
  int scaleRoot = 0;
  bool showScaleBar = false;
  Rect scaleBarRc;
}

private float midiFxParamVal(const ref MidiEffectSlotState fx, uint paramId, float fallback = 0.0f) pure nothrow @safe {
  foreach (const ref pm; fx.params) {
    if (pm.id == paramId)
      return pm.currentValue;
  }
  return fallback;
}

private static immutable string[5] ARP_MODE_LBLS = [
  "Up", "Dn", "U/D", "Rnd", "Chd"
];
private static immutable string[8] ARP_RATE_LBLS = [
  "1/4", "1/4T", "1/8", "1/8T", "1/16", "1/16T", "1/32", "1/32T"
];
private static immutable string[12] NOTE_NAMES = [
  "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"
];
private static immutable string[15] SCALE_NAMES = [
  "Major", "Minor", "HarmMin", "MelMin", "Dorian", "Phryg", "Lydian", "Mixo",
  "Locrian", "MajPent", "MinPent", "Blues", "Whole", "Dim", "Chrom"
];
private static immutable ushort[15] SCALE_MASKS = [
  0b101010110101, 0b010110101101, 0b100110101101, 0b101010101101,
  0b011010101101, 0b010110101011, 0b101011010101, 0b011010110101,
  0b010101101011, 0b001010010101, 0b010010101001,
  0b010011101001, 0b010101010101, 0b011011011011, 0b111111111111,
];

/// Builds dedicated mini-panel controls for `ArpGen`, `ScaleLock`, `Chordify`, or `Humanize`.
MidiFxMiniLayout buildMidiFxMiniLayout(Rect panelRc, const ref MidiEffectSlotState fx) @safe {
  MidiFxMiniLayout lay;
  const int padX = dp(8);
  const int topY = panelRc.top + dp(18);
  const int botY = panelRc.bottom - dp(4);
  const int innerW = panelRc.width - padX * 2;
  if (innerW <= dp(60) || botY <= topY)
    return lay;

  if (fx.path == "midi://arp") {
    // Left: Mode segmented buttons (5) + Octaves segmented buttons (4)
    const int modeVal = cast(int)(midiFxParamVal(fx, 0, 0.0f) * 4.0f + 0.5f);
    const int octVal = cast(int)(midiFxParamVal(fx, 1, 0.0f) * 3.0f + 0.5f);
    const int leftW = innerW * 50 / 100;
    const int btnH = dp(20);
    const int mBtnW = leftW / 5;
    foreach (i; 0 .. 5) {
      MidiFxMiniCtrl c;
      c.paramId = 0;
      c.label = ARP_MODE_LBLS[i];
      c.rc = Rect(panelRc.left + padX + i * mBtnW, topY,
          panelRc.left + padX + (i + 1) * mBtnW - dp(2), topY + btnH);
      c.isButton = true;
      c.clickValue = cast(float)i / 4.0f;
      c.active = (i == modeVal);
      lay.ctrls ~= c;
    }
    const int oBtnW = leftW / 4;
    const int octTop = topY + btnH + dp(6);
    foreach (i; 0 .. 4) {
      MidiFxMiniCtrl c;
      c.paramId = 1;
      c.label = format("%d Oct", i + 1);
      c.rc = Rect(panelRc.left + padX + i * oBtnW, octTop,
          panelRc.left + padX + (i + 1) * oBtnW - dp(2), octTop + btnH);
      c.isButton = true;
      c.clickValue = cast(float)i / 3.0f;
      c.active = (i == octVal);
      lay.ctrls ~= c;
    }
    // Right: Rate, Gate, Swing knobs
    const int rightX = panelRc.left + padX + leftW + dp(8);
    const int rightW = panelRc.right - padX - rightX;
    const int colW = rightW / 3;
    const int cy = (topY + botY) / 2 - dp(4);
    const int kr = dp(13);
    const float rateV = midiFxParamVal(fx, 2, 4.0f / 7.0f);
    int rIdx = cast(int)(rateV * 7.0f + 0.5f);
    if (rIdx < 0)
      rIdx = 0;
    else if (rIdx > 7)
      rIdx = 7;
    const float gateV = midiFxParamVal(fx, 3, 0.5f);
    const float swingV = midiFxParamVal(fx, 4, 0.0f);
    string[3] kLbls = ["Rate", "Gate", "Swing"];
    string[3] kVals = [
      ARP_RATE_LBLS[rIdx],
      format("%d%%", cast(int)((0.05f + gateV * 0.95f) * 100.0f + 0.5f)),
      format("%d%%", cast(int)(swingV * 50.0f + 0.5f)),
    ];
    uint[3] kIds = [2, 3, 4];
    float[3] kCur = [rateV, gateV, swingV];
    foreach (k; 0 .. 3) {
      MidiFxMiniCtrl c;
      c.paramId = kIds[k];
      c.label = kLbls[k];
      c.valueText = kVals[k];
      c.cx = rightX + k * colW + colW / 2;
      c.cy = cy;
      c.radius = kr;
      c.rc = Rect(rightX + k * colW, topY, rightX + (k + 1) * colW, botY);
      c.currentValue = kCur[k];
      lay.ctrls ~= c;
    }
  } else if (fx.path == "midi://scale") {
    const float rootV = midiFxParamVal(fx, 0, 0.0f);
    const float scaleV = midiFxParamVal(fx, 1, 0.0f);
    const float modeV = midiFxParamVal(fx, 2, 0.0f);
    int rootIdx = cast(int)(rootV * 11.0f + 0.5f);
    if (rootIdx < 0)
      rootIdx = 0;
    else if (rootIdx > 11)
      rootIdx = 11;
    int scaleIdx = cast(int)(scaleV * 14.0f + 0.5f);
    if (scaleIdx < 0)
      scaleIdx = 0;
    else if (scaleIdx > 14)
      scaleIdx = 14;
    const bool filterMode = modeV >= 0.5f;

    lay.showScaleBar = true;
    lay.scaleRoot = rootIdx;
    lay.scaleMask = SCALE_MASKS[scaleIdx];

    const int knobSecW = innerW * 42 / 100;
    const int colW = knobSecW / 2;
    const int cy = (topY + botY) / 2 - dp(4);
    const int kr = dp(13);
    // Root knob
    {
      MidiFxMiniCtrl c;
      c.paramId = 0;
      c.label = "Root";
      c.valueText = NOTE_NAMES[rootIdx];
      c.cx = panelRc.left + padX + colW / 2;
      c.cy = cy;
      c.radius = kr;
      c.rc = Rect(panelRc.left + padX, topY, panelRc.left + padX + colW, botY);
      c.currentValue = rootV;
      lay.ctrls ~= c;
    }
    // Scale knob
    {
      MidiFxMiniCtrl c;
      c.paramId = 1;
      c.label = "Scale";
      c.valueText = SCALE_NAMES[scaleIdx];
      c.cx = panelRc.left + padX + colW + colW / 2;
      c.cy = cy;
      c.radius = kr;
      c.rc = Rect(panelRc.left + padX + colW, topY, panelRc.left + padX + knobSecW,
          botY);
      c.currentValue = scaleV;
      lay.ctrls ~= c;
    }
    // Right: Snap / Filter buttons + 12-semitone scale mask LED bar
    const int rx = panelRc.left + padX + knobSecW + dp(8);
    const int rw = panelRc.right - padX - rx;
    const int bw = rw / 2;
    MidiFxMiniCtrl bSnap;
    bSnap.paramId = 2;
    bSnap.label = "Snap";
    bSnap.rc = Rect(rx, topY, rx + bw - dp(2), topY + dp(20));
    bSnap.isButton = true;
    bSnap.clickValue = 0.0f;
    bSnap.active = !filterMode;
    lay.ctrls ~= bSnap;

    MidiFxMiniCtrl bFilt;
    bFilt.paramId = 2;
    bFilt.label = "Filter";
    bFilt.rc = Rect(rx + bw + dp(2), topY, rx + rw, topY + dp(20));
    bFilt.isButton = true;
    bFilt.clickValue = 1.0f;
    bFilt.active = filterMode;
    lay.ctrls ~= bFilt;

    lay.scaleBarRc = Rect(rx, topY + dp(26), rx + rw, botY - dp(2));
  } else if (fx.path == "midi://chord") {
    // 8 compact knobs: I1..I6 (-24..+24 st), Strum (0..100ms), Inv (0..3)
    const int colW = innerW / 8;
    const int cy = (topY + botY) / 2 - dp(4);
    const int kr = dp(11);
    foreach (k; 0 .. 8) {
      const float v = midiFxParamVal(fx, cast(uint)k, k == 1 ?
          28.0f / 48.0f : (k == 2 ? 31.0f / 48.0f : (k < 6 ? 0.5f : 0.0f)));
      MidiFxMiniCtrl c;
      c.paramId = cast(uint)k;
      c.cx = panelRc.left + padX + k * colW + colW / 2;
      c.cy = cy;
      c.radius = kr;
      c.rc = Rect(panelRc.left + padX + k * colW, topY, panelRc.left + padX + (k + 1) * colW,
          botY);
      c.currentValue = v;
      if (k < 6) {
        const int st = cast(int)(v * 48.0f + 0.5f) - 24;
        c.label = format("Int %d", k + 1);
        c.valueText = (k > 0 && st == 0) ? "OFF" : format("%+dst", st);
      } else if (k == 6) {
        c.label = "Strum";
        c.valueText = format("%dms", cast(int)(v * 100.0f + 0.5f));
      } else {
        c.label = "Inv";
        c.valueText = format("%d", cast(int)(v * 3.0f + 0.5f));
      }
      lay.ctrls ~= c;
    }
  } else if (fx.path == "midi://velocity") {
    // 7 compact knobs: Curve, Comp, Min, Max, Jitter, Timing, Seed
    const int colW = innerW / 7;
    const int cy = (topY + botY) / 2 - dp(4);
    const int kr = dp(11);
    static immutable string[7] H_LBLS = [
      "Curve", "Comp", "Min", "Max", "Jitter", "Time", "Seed"
    ];
    static immutable float[7] H_DEF = [0.5f, 0.0f, 0.0f, 1.0f, 0.0f, 0.0f, 0.0f];
    foreach (k; 0 .. 7) {
      const float v = midiFxParamVal(fx, cast(uint)k, H_DEF[k]);
      MidiFxMiniCtrl c;
      c.paramId = cast(uint)k;
      c.label = H_LBLS[k];
      c.cx = panelRc.left + padX + k * colW + colW / 2;
      c.cy = cy;
      c.radius = kr;
      c.rc = Rect(panelRc.left + padX + k * colW, topY, panelRc.left + padX + (k + 1) * colW,
          botY);
      c.currentValue = v;
      if (k == 0)
        c.valueText = format("%+d%%", cast(int)((v - 0.5f) * 200.0f));
      else if (k == 2 || k == 3)
        c.valueText = format("%d", cast(int)(v * 127.0f + 0.5f));
      else if (k == 5)
        c.valueText = format("%.0fms", v * 50.0f);
      else if (k == 6)
        c.valueText = format("#%d", cast(int)(v * 99.0f + 0.5f));
      else
        c.valueText = format("%d%%", cast(int)(v * 100.0f + 0.5f));
      lay.ctrls ~= c;
    }
  }
  return lay;
}

/// Renders the compact pre-generator MIDI FX Chain Strip bar.
void drawMidiFxStrip(DrawBuf buf, Rect stripRc, const(TransportModel)* model,
    const(MidiEffectSlotState)[] midiEffects, int selectedSlot, FontRef fnt) {
  const pal = model ? model.palette() : getFlPalette();
  FontRef uiFnt = getDawFont(10, fnt, FontWeight.Normal);
  FontRef monoFnt = getDawMonoFont(9, fnt, FontWeight.Normal);

  buf.fillRect(stripRc, pal.bgPanel);
  buf.fillRect(Rect(stripRc.left, stripRc.bottom - dp(1), stripRc.right,
      stripRc.bottom), pal.borderSubtle);
  drawVCenteredText(buf, monoFnt, stripRc.left + dp(8), stripRc, "MIDI FX"d, pal
      .fgMuted);

  const lay = buildMidiFxStripLayout(stripRc, midiEffects);
  if (midiEffects.length == 0) {
    drawVCenteredText(buf, uiFnt, stripRc.left + dp(58), stripRc,
        "No MIDI FX — click + Add"d, pal.fgMuted);
  } else {
    foreach (const ref c; lay.chips) {
      const fx = midiEffects[c.slotIdx];
      const bool isSel = (c.slotIdx == selectedSlot);
      const uint bg = isSel ? pal.accentOrange : (fx.bypassed ? pal.bgWindow : pal
          .bgControl);
      const uint brd = isSel ? pal.accentAmber : pal.borderSubtle;
      const uint fg = isSel ? pal.bgWindow : (fx.bypassed ? pal.fgMuted : pal
          .fgText);
      drawThemeCard(buf, c.chipRc, bg, brd, pal, 2.0f, false);
      // Bypass LED
      buf.fillRect(c.ledRc, fx.bypassed ? pal.ledOff : pal.accentGreen);
      // Name
      Rect txtRc = Rect(c.ledRc.right + dp(3), c.chipRc.top, c.closeRc.left, c
          .chipRc.bottom);
      drawVCenteredText(buf, uiFnt, txtRc.left, txtRc, toUTF32(truncateLabel(fx
          .name, 9)), fg);
      // Remove [x]
      drawCenteredText(buf, monoFnt, c.closeRc, "×"d, fg);
    }
  }

  // [+ Add] button
  drawThemeCard(buf, lay.addBtnRc, pal.bgControl, pal.borderSubtle, pal, 1.5f, false);
  drawCenteredText(buf, uiFnt, lay.addBtnRc, "+ Add"d, pal.accentCyan);
}

/// Renders the dedicated mini-panel for the selected MIDI FX (`ArpGen`, `ScaleLock`, `Chordify`, `Humanize`).
void drawMidiFxMiniPanel(DrawBuf buf, Rect panelRc, const(TransportModel)* model,
    const ref MidiEffectSlotState fx, FontRef fnt) {
  const pal = model ? model.palette() : getFlPalette();
  FontRef uiFnt = getDawFont(9, fnt, FontWeight.Normal);
  FontRef monoFnt = getDawMonoFont(9, fnt, FontWeight.Normal);

  buf.fillRect(panelRc, pal.bgLcd);
  buf.fillRect(Rect(panelRc.left, panelRc.bottom - dp(1), panelRc.right,
      panelRc.bottom), pal.borderStrong);

  const string hdrTxt = format("%s  [%s]", fx.name, fx.bypassed ? "BYPASSED" : "ACTIVE");
  drawVCenteredText(buf, monoFnt, panelRc.left + dp(8), Rect(panelRc.left,
      panelRc.top + dp(1), panelRc.right, panelRc.top + dp(16)),
      toUTF32(hdrTxt), fx.bypassed ? pal.fgMuted : pal.accentCyan);

  const lay = buildMidiFxMiniLayout(panelRc, fx);
  foreach (i, const ref c; lay.ctrls) {
    if (c.isButton) {
      drawThemeCard(buf, c.rc, c.active ? pal.accentOrange : pal.bgControl,
          c.active ? pal.accentAmber : pal.borderSubtle, pal, 1.5f, false);
      drawCenteredText(buf, uiFnt, c.rc, toUTF32(c.label), c.active ? pal
          .bgWindow : pal.fgText);
    } else {
      const uint arcCol = (i % 2 == 0) ? pal.accentCyan : pal.accentOrange;
      drawRotaryKnob(buf, c.cx, c.cy, c.radius, c.currentValue, pal.bgWindow,
          arcCol, pal.bgControl, pal.borderSubtle, false);
      drawCenteredText(buf, monoFnt, Rect(c.rc.left, c.cy + c.radius + dp(1),
          c.rc.right, c.cy + c.radius + dp(13)), toUTF32(c.valueText), pal.fgText);
      drawCenteredText(buf, uiFnt, Rect(c.rc.left, c.rc.bottom - dp(11), c.rc
          .right, c.rc.bottom), toUTF32(c.label), pal.fgMuted);
    }
  }

  if (lay.showScaleBar && lay.scaleBarRc.width >= dp(48)) {
    const int keyW = lay.scaleBarRc.width / 12;
    foreach (deg; 0 .. 12) {
      const bool inScale = ((lay.scaleMask >> deg) & 1) != 0;
      const int noteIdx = (lay.scaleRoot + deg) % 12;
      Rect kRc = Rect(lay.scaleBarRc.left + deg * keyW, lay.scaleBarRc.top,
          lay.scaleBarRc.left + (deg + 1) * keyW - dp(1), lay.scaleBarRc.bottom);
      buf.fillRect(kRc, deg == 0 ? pal.accentOrange : (inScale ? pal.accentCyan : pal
          .bgControl));
      drawCenteredText(buf, monoFnt, kRc, toUTF32(NOTE_NAMES[noteIdx]),
          (deg == 0 || inScale) ? pal.bgWindow : pal.fgMuted);
    }
  }
}

void drawPluginWrapperCanvas(DrawBuf buf, Rect rc, const(TransportModel)* model,
    const(PluginSlotState)* plug,
    FontRef fnt = FontRef.init, DrawBuf remoteFrameBuf = null,
    const(BuiltinDeviceUiState)* builtinUi = null,
    bool showRawParams = false, const(MidiEffectSlotState)[] midiEffects = null,
    int selectedMidiFxSlot = -1, bool showMidiFxStrip = false, bool abSlotB = false) {
  const pal = model ? model.palette() : getFlPalette();
  auto aaGuard = ScopedRetroAntialias(pal.retroBevel);
  buf.fillRect(rc, pal.bgWindow);
  if (rc.width < dp(180) || rc.height < dp(140))
    return;

  const bool midiPanelOpen = showMidiFxStrip && selectedMidiFxSlot >= 0 &&
    selectedMidiFxSlot < cast(int)midiEffects.length;
  const m = computePluginWrapperMetrics(rc, plug !is null && !plug.isInstrument,
      showMidiFxStrip, midiPanelOpen);
  FontRef boldFnt = getDawFont(11, fnt, FontWeight.Normal);
  FontRef uiFnt = getDawFont(10, fnt, FontWeight.Normal);
  FontRef valFnt = getDawMonoFont(10, fnt, FontWeight.Normal);

  // 1. Wrapper Header Bar (< Preset >, EDITOR toggle, Bypass)
  buf.fillRect(m.hdrRc, pal.bgPanelAlt);
  buf.fillRect(Rect(m.hdrRc.left, m.hdrRc.bottom - dp(1), m.hdrRc.right, m.hdrRc
      .bottom), pal.borderStrong);

  const int maxTitleChars = (m.prevRc.left - m.hdrRc.left >= dp(140)) ? 18 : 11;
  const string plugTitle = plug ? plug.name : "No Plugin Loaded";
  drawVCenteredText(buf, boldFnt, m.hdrRc.left + dp(10), m.hdrRc,
      toUTF32(truncateLabel(plugTitle, maxTitleChars)), pal.accentOrange);

  // Unified flush Preset selector < Preset >
  drawThemeCard(buf, Rect(m.prevRc.left, m.prevRc.top, m.nextRc.right,
      m.nextRc.bottom), pal.bgControl, COLOR_TRANSPARENT, pal, 1.5f, false);
  drawThemeCard(buf, m.presRc, pal.bgLcd, COLOR_TRANSPARENT, pal, 0.0f, true);

  string presetName = "Default";
  if (plug && plug.presets.length > 0) {
    const size_t pi = ((plug.presetIndex % cast(int)plug.presets.length) + cast(
        int)plug.presets.length) % cast(int)plug.presets.length;
    presetName = plug.presets[pi];
  }
  drawDawIcon(buf, Rect(m.prevRc.left + dp(3), m.prevRc.top + dp(3),
      m.prevRc.right - dp(3), m.prevRc.bottom - dp(3)), DawIcon.CHEVRON_LEFT, pal
      .fgText);
  drawVCenteredText(buf, uiFnt, m.presRc.left + dp(6), Rect(m.presRc.left,
      m.presRc.top, m.presRc.right - dp(14), m.presRc.bottom),
      toUTF32(truncateLabel(presetName, 14)), pal.accentCyan);
  drawCenteredText(buf, uiFnt, Rect(m.presRc.right - dp(14), m.presRc.top,
      m.presRc.right - dp(2), m.presRc.bottom), "▾"d, pal.fgMuted);
  drawDawIcon(buf, Rect(m.nextRc.left + dp(3), m.nextRc.top + dp(3),
      m.nextRc.right - dp(3), m.nextRc.bottom - dp(3)), DawIcon.CHEVRON_RIGHT, pal
      .fgText);

  // Sidechain (SC) and MIDI-to-FX (MIDI) source selectors for insert FX plugins
  if (plug && !plug.isInstrument) {
    const bool scActive = plug.sidechainTrackIndex >= 0;
    const string scLbl = scActive ? format("SC:%d", plug.sidechainTrackIndex) : "SC:--";
    drawThemeCard(buf, m.scRc, scActive ? pal.accentCyan : pal.bgControl,
        COLOR_TRANSPARENT, pal, 1.5f, false);
    drawCenteredText(buf, uiFnt, m.scRc, toUTF32(scLbl), scActive ? pal.bgWindow : pal
        .fgMuted);

    const bool midiActive = plug.midiSourceTrackIndex >= 0;
    const string midiLbl = midiActive ? format("M:%d", plug.midiSourceTrackIndex) : "M:In";
    drawThemeCard(buf, m.midiRc, midiActive ? pal.accentGreen : pal.bgControl,
        COLOR_TRANSPARENT, pal, 1.5f, false);
    drawCenteredText(buf, uiFnt, m.midiRc, toUTF32(midiLbl), midiActive ?
        pal.bgWindow : pal.fgMuted);
  }

  // Unified flush VST3 EDITOR / PARAMS + Bypass strip
  const bool customBuiltin = hasCustomBuiltinDeviceUi(plug);
  if (m.abRc.width > 0 && m.abRc.height > 0) {
    const uint abBg = abSlotB ? pal.accentAmber : pal.accentCyan;
    drawThemeCard(buf, m.abRc, abBg, COLOR_TRANSPARENT, pal, 1.5f, false);
    drawCenteredText(buf, uiFnt, m.abRc, abSlotB ? "B"d : "A"d, pal.bgWindow);
  }
  const bool edOpen = plug && plug.remoteEditorOpen;
  const bool toggleLit = customBuiltin ? showRawParams : edOpen;
  dstring guiBtnLbl = customBuiltin ? "PARAMS"d : "EDITOR"d;
  drawThemeCard(buf, Rect(m.guiRc.left, m.guiRc.top, m.bypRc.right,
      m.bypRc.bottom), toggleLit ? pal.accentOrange : pal.bgControl,
      COLOR_TRANSPARENT, pal, 1.5f, false);
  drawThemeCard(buf, m.bypRc, (plug && plug.enabled) ? pal.accentGreen
      : pal.ledOff, COLOR_TRANSPARENT, pal, 1.5f, pal.retroBevel);
  drawCenteredText(buf, uiFnt, m.guiRc, guiBtnLbl, toggleLit ? pal.bgWindow : pal
      .fgText);

  if (!plug)
    return;

  // 1a. Pre-Generator MIDI FX Chain Strip & Dedicated Mini-Panel
  if (showMidiFxStrip) {
    drawMidiFxStrip(buf, m.midiFxStripRc, model, midiEffects, selectedMidiFxSlot, fnt);
    if (midiPanelOpen) {
      drawMidiFxMiniPanel(buf, m.midiFxPanelRc, model, midiEffects[selectedMidiFxSlot],
          fnt);
    }
  }

  // 1b. Remote VST3 Offscreen Editor Framebuffer mode
  if (hasActiveRemoteEditorFrame(plug)) {
    drawThemeCard(buf, m.editorDstRc, pal.bgLcd, pal.borderSubtle, pal, 2.0f, true);
    if (remoteFrameBuf !is null) {
      const dstFit = computeRemoteEditorFitRect(m.editorDstRc, plug.editorW, plug
          .editorH);
      buf.drawRescaled(dstFit, remoteFrameBuf, Rect(0, 0, plug.editorW, plug
          .editorH));
    }
    return;
  }

  // 1c. Builtin Swing-ported custom device UI (shown directly without extra EDITOR click)
  if (customBuiltin && !showRawParams) {
    BuiltinDeviceUiState fallbackUi;
    const auto uiPtr = builtinUi ? builtinUi : &fallbackUi;
    drawBuiltinDevicePanel(buf, m.bodyRc, model, plug, *uiPtr, fnt);
    return;
  }

  // 2. DSP Visual Response / Telemetry Box
  Rect scopeRc = m.scopeRc;
  drawThemeCard(buf, scopeRc, pal.bgLcd, pal.borderSubtle, pal, 2.0f, true);

  const int scopePad = dp(8);
  const int sw = scopeRc.width - scopePad * 2;
  const int sh = scopeRc.height - scopePad * 2;

  if (plug.specOutDb.length > 1 || plug.specInDb.length > 1) {
    if (plug.specInDb.length > 1) {
      drawSpectrumCurve(buf, scopeRc, scopePad, plug.specInDb, pal.fgMuted);
    }
    if (plug.specOutDb.length > 1) {
      drawSpectrumCurve(buf, scopeRc, scopePad, plug.specOutDb, pal.accentCyan);
    }
    drawVCenteredText(buf, uiFnt, scopeRc.left + dp(8), Rect(scopeRc.left,
        scopeRc.top + dp(2), scopeRc.left + dp(120), scopeRc.top + dp(16)),
        "FFT SPECTRUM"d, pal.fgMuted);
  } else if (plug.scopeL.length > 1 && plug.scopeR.length > 1) {
    const size_t n = plug.scopeL.length < plug.scopeR.length ?
      plug.scopeL.length : plug.scopeR.length;
    const float midY = scopeRc.top + scopePad + sh * 0.5f;
    foreach (i; 1 .. n) {
      const float x0 = scopeRc.left + scopePad + cast(float)(i - 1) / cast(float)(
          n - 1) * sw;
      const float x1 = scopeRc.left + scopePad + cast(float)i / cast(float)(n - 1) * sw;
      float l0 = plug.scopeL[i - 1];
      float l1 = plug.scopeL[i];
      if (l0 < -1.0f)
        l0 = -1.0f;
      else if (l0 > 1.0f)
        l0 = 1.0f;
      if (l1 < -1.0f)
        l1 = -1.0f;
      else if (l1 > 1.0f)
        l1 = 1.0f;
      drawThickLine(buf, x0, midY - l0 * sh * 0.44f, x1, midY - l1 * sh * 0.44f,
          dpf(1.5f), pal.accentCyan);
      float r0 = plug.scopeR[i - 1];
      float r1 = plug.scopeR[i];
      if (r0 < -1.0f)
        r0 = -1.0f;
      else if (r0 > 1.0f)
        r0 = 1.0f;
      if (r1 < -1.0f)
        r1 = -1.0f;
      else if (r1 > 1.0f)
        r1 = 1.0f;
      drawThickLine(buf, x0, midY - r0 * sh * 0.44f, x1, midY - r1 * sh * 0.44f,
          dpf(1.2f), pal.accentOrange);
    }
  } else if (isSamplerPlugin(plug)) {
    // Real Sampler waveform + [LOAD WAV] button
    if (plug.sampleWaveform.length > 0 && sw > dp(16)) {
      const int midY = scopeRc.top + scopeRc.height / 2;
      const int halfH = sh / 2;
      foreach (i, amp; plug.sampleWaveform) {
        const int px = scopeRc.left + scopePad + cast(int)(
            cast(double)i / plug.sampleWaveform.length * sw);
        float a = amp < 0.0f ? -amp : amp;
        if (a > 1.0f)
          a = 1.0f;
        int bh = cast(int)(a * halfH);
        if (bh < 1)
          bh = 1;
        buf.fillRect(Rect(px, midY - bh, px + dp(2), midY + bh), pal.accentCyan);
      }
    }
    const string sLbl = plug.sampleName.length > 0 ? format("%s (%.2fs)",
        plug.sampleName,
        plug.sampleDurationSec) : "No Sample Loaded — Click LOAD WAV";
    drawVCenteredText(buf, uiFnt, scopeRc.left + dp(8), Rect(scopeRc.left,
        scopeRc.top + dp(2), scopeRc.right - dp(92), scopeRc.top + dp(20)),
        toUTF32(truncateLabel(sLbl, 28)), pal.fgText);
    drawThemeCard(buf, m.sampleLoadRc, pal.accentOrange, pal.borderSubtle, pal, 1.5f,
        false);
    drawCenteredText(buf, uiFnt, m.sampleLoadRc, "LOAD WAV"d, pal.bgWindow);
  } else if (isDrumPlugin(plug)) {
    // 8-pad trigger strip directly inside scopeRc
    const int padCount = 8;
    const int pGap = dp(4);
    const int pw = (sw - (padCount - 1) * pGap) / padCount;
    foreach (pi; 0 .. padCount) {
      const int px0 = scopeRc.left + scopePad + pi * (pw + pGap);
      Rect prc = Rect(px0, scopeRc.top + scopePad, px0 + pw, scopeRc.bottom - scopePad);
      bool active = false;
      string pName = format("P%d", pi + 1);
      if (pi < cast(int)plug.drumPads.length) {
        active = plug.drumPads[pi].activeFlash;
        if (plug.drumPads[pi].sampleName.length > 0) {
          pName = truncateLabel(plug.drumPads[pi].sampleName, 5);
        }
      }
      drawThemeCard(buf, prc, active ? pal.accentOrange : pal.bgControl,
          pal.borderSubtle, pal, 2.0f, pal.retroBevel);
      drawCenteredText(buf, uiFnt, prc, toUTF32(pName), active ? pal.bgWindow : pal
          .fgText);
    }
  } else if (plug.hasMetering) {
    // Compressor / Limiter / HOTT live dB meters (IN, OUT, GR)
    const float inNorm = normalizeDb(plug.meterInDb, -60.0f, 0.0f);
    const float outNorm = normalizeDb(plug.meterOutDb, -60.0f, 0.0f);
    const float grNorm = normalizeDb(-plug.meterGrDb, 0.0f, 24.0f);
    const int barX = scopeRc.left + dp(44);
    const int barW = scopeRc.width - dp(104);
    const int rowH = (scopeRc.height - dp(12)) / 3;
    static immutable string[3] LBLS = ["IN", "OUT", "GR"];
    float[3] vals = [inNorm, outNorm, grNorm];
    float[3] dbs = [plug.meterInDb, plug.meterOutDb, plug.meterGrDb];
    uint[3] cols = [pal.accentCyan, pal.accentGreen, pal.accentOrange];
    foreach (ri; 0 .. 3) {
      const int y0 = scopeRc.top + dp(6) + ri * rowH;
      Rect lblR = Rect(scopeRc.left + dp(8), y0, barX, y0 + rowH - dp(2));
      Rect trkR = Rect(barX, y0 + dp(3), barX + barW, y0 + rowH - dp(5));
      Rect valR = Rect(barX + barW + dp(6), y0, scopeRc.right - dp(6), y0 + rowH - dp(
          2));
      drawVCenteredText(buf, valFnt, lblR.left, lblR, toUTF32(LBLS[ri]), pal
          .fgMuted);
      buf.fillRect(trkR, pal.bgWindow);
      const int fillW = cast(int)(vals[ri] * trkR.width);
      if (fillW > 0)
        buf.fillRect(Rect(trkR.left, trkR.top, trkR.left + fillW, trkR.bottom), cols[ri]);
      drawVCenteredText(buf, valFnt, valR.left, valR, toUTF32(format("%.1fdB",
          dbs[ri])), pal.fgText);
    }
  } else if (sw > dp(24) && sh > dp(16)) {
    const float p0 = (plug.params.length > 0) ? plug.params[0].currentValue : 0.65f;
    const float p1 = (plug.params.length > 1) ? plug.params[1].currentValue : 0.35f;
    const float p2 = (plug.params.length > 2) ? plug.params[2].currentValue : 0.50f;
    const float cutoffX = scopeRc.left + scopePad + p0 * sw;
    float prevX = scopeRc.left + scopePad;
    float prevY = scopeRc.bottom - scopePad - sh * 0.55f;
    enum int STEPS = 48;
    foreach (i; 1 .. STEPS + 1) {
      const float t = cast(float)i / cast(float)STEPS;
      const float x = scopeRc.left + scopePad + t * sw;
      float resp;
      if (plug.isInstrument) {
        const float dist = (x - cutoffX) / (sw * 0.14f);
        const float pass = (t < p0) ? 0.55f : 0.55f * expf(-(t - p0) * 7.5f);
        const float resPeak = p1 * 0.42f * expf(-dist * dist);
        resp = pass + resPeak;
      } else {
        resp = 0.48f + (p0 - 0.5f) * 0.35f * cosf(t * 4.5f + p1 * 3.14f) + (p2 - 0.5f) * 0.2f;
      }
      if (resp < 0.04f)
        resp = 0.04f;
      if (resp > 0.96f)
        resp = 0.96f;
      const float y = scopeRc.bottom - scopePad - resp * sh;
      drawThickLine(buf, prevX, prevY, x, y, dpf(2.0f), plug.isInstrument ?
          pal.accentOrange : pal.accentCyan);
      prevX = x;
      prevY = y;
    }
  }

  // 3. Interactive Rotary Knob Grid (up to 8 params in 2 rows x 4 cols)
  const int cols = 4;
  const int cellW = (rc.width - dp(20)) / cols;
  const int cellH = m.gridH / 2;
  const size_t count = plug.params.length > 8 ? 8 : plug.params.length;
  const int knobR = (cellH >= dp(68)) ? dp(17) : ((cellH - dp(26)) / 2 > dp(10) ?
      (cellH - dp(26)) / 2 : dp(10));

  foreach (i; 0 .. count) {
    const int col = cast(int)i % cols;
    const int row = cast(int)i / cols;
    const int cellLeft = rc.left + dp(10) + col * cellW;
    const int cx = cellLeft + cellW / 2;
    const int cy = m.gridTop + row * cellH + cellH / 2 - (cellH >= dp(68) ? dp(2) : dp(
        5));
    const auto pm = plug.params[i];
    const uint arcCol = (i % 2 == 0) ? pal.accentOrange : pal.accentCyan;

    drawRotaryKnob(buf, cx, cy, knobR, pm.currentValue, pal.bgLcd, arcCol,
        pal.bgControl, pal.borderSubtle, false);

    const string lbl = truncateLabel(pm.name, 11);
    const string valStr = format("%d%%", cast(int)(pm.currentValue * 100.0f + 0.5f));
    Rect lblRc = Rect(cellLeft, cy + knobR + dp(2), cellLeft + cellW, cy + knobR + dp(
        18));
    drawCenteredText(buf, uiFnt, lblRc, toUTF32(lbl), pal.fgText);
    if (cellH >= dp(68)) {
      Rect valRc = Rect(cellLeft, cy - knobR - dp(16), cellLeft + cellW, cy - knobR - dp(
          1));
      drawCenteredText(buf, valFnt, valRc, toUTF32(valStr), pal.fgMuted);
    } else {
      Rect valRc = Rect(cx + knobR + dp(3), cy - dp(8), cellLeft + cellW, cy + dp(
          8));
      drawVCenteredText(buf, valFnt, cx + knobR + dp(3), valRc, toUTF32(valStr), pal
          .fgMuted);
    }
  }
}

/// Interactive Floating FL Studio Fruity Wrapper Window Widget.
class PluginWrapperWidget : Widget {
  private TransportModel* model_;
  WrapperTargetKind targetKind = WrapperTargetKind.CHANNEL_GENERATOR;
  int targetIndex = 3; // Acid Bass by default
  int targetFxSlot = 0;

  private int dragParamIdx_ = -1;
  private int dragStartY_ = 0;
  private float dragStartVal_ = 0.0f;
  private int selectedMidiFxSlot_ = -1;
  private int dragMidiFxParamId_ = -1;
  private int dragMidiFxStartY_ = 0;
  private float dragMidiFxStartVal_ = 0.0f;
  private BuiltinDeviceUiState builtinUi_;
  private bool showRawParams_ = false;
  private bool abSlotB_ = false;
  private float[uint] abSavedA_;
  private float[uint] abSavedB_;
  private ColorDrawBuf remoteBuf_;
  private const(PluginSlotState)* lastSyncedPlug_ = null;
  private uint lastSyncedRevision_ = 0;

  void delegate(int trackIdx, int pluginIdx, uint paramId, float value) onSetParam;
  void delegate(int trackIdx, int pluginIdx, bool enabled) onSetBypass;
  void delegate(int trackIdx, int pluginIdx, int sidechainTrackIdx) onSetSidechain;
  void delegate(int trackIdx, int pluginIdx, int midiSourceTrackIdx) onSetMidiSource;
  void delegate(int trackIdx, int pluginIdx) onShowNativeGui;
  void delegate(int trackIdx, int pluginIdx, bool open) onToggleRemoteEditor;
  void delegate(int trackIdx, int pluginIdx, int inputType, int x, int y, int btn,
      int key, int delta) onEditorInput;
  void delegate(int trackIdx, int pluginIdx) onLoadSample;
  void delegate(int trackIdx, uint notePitch) onTriggerPad;
  void delegate(int trackIdx, int pluginIdx, int padIdx) onPromptPadSample;
  void delegate(int trackIdx, string uri) onAddMidiFx;
  void delegate(int trackIdx, int slotIdx) onRemoveMidiFx;
  void delegate(int trackIdx, int slotIdx, bool bypassed) onSetMidiFxBypass;
  void delegate(int trackIdx, int slotIdx, uint paramId, float value) onSetMidiFxParam;

  this(string id, TransportModel* model) {
    super(id);
    model_ = model;
    focusable = true;
    layoutWidth = FILL_PARENT;
    layoutHeight = FILL_PARENT;
  }

  void setTargetChannel(int channelIdx) {
    if (targetKind != WrapperTargetKind.CHANNEL_GENERATOR || targetIndex != channelIdx) {
      builtinUi_ = BuiltinDeviceUiState.init;
      showRawParams_ = false;
      abSlotB_ = false;
      abSavedA_.clear();
      abSavedB_.clear();
      dragParamIdx_ = -1;
      selectedMidiFxSlot_ = -1;
      dragMidiFxParamId_ = -1;
    }
    targetKind = WrapperTargetKind.CHANNEL_GENERATOR;
    targetIndex = channelIdx;
    invalidate();
  }

  void setTargetMixerFx(int mixerInsert, int slotIdx) {
    if (targetKind != WrapperTargetKind.MIXER_FX || targetIndex != mixerInsert ||
        targetFxSlot != slotIdx) {
      builtinUi_ = BuiltinDeviceUiState.init;
      showRawParams_ = false;
      abSlotB_ = false;
      abSavedA_.clear();
      abSavedB_.clear();
      dragParamIdx_ = -1;
      selectedMidiFxSlot_ = -1;
      dragMidiFxParamId_ = -1;
    }
    targetKind = WrapperTargetKind.MIXER_FX;
    targetIndex = mixerInsert;
    targetFxSlot = slotIdx;
    invalidate();
  }

  private const(MidiEffectSlotState)[] activeMidiEffects() const nothrow @safe {
    if (!model_ || targetKind != WrapperTargetKind.CHANNEL_GENERATOR)
      return null;
    foreach (const ref ch; model_.channels) {
      if (ch.index == targetIndex)
        return ch.midiEffects;
    }
    if (model_.channels.length > 0)
      return model_.channels[0].midiEffects;
    return null;
  }

  int resolvedTrackIndex() const nothrow @safe {
    return resolveTargetMixerTrack();
  }

  private int resolveTargetMixerTrack() const nothrow @safe {
    if (!model_)
      return 0;
    if (targetKind == WrapperTargetKind.MIXER_FX) {
      return targetIndex;
    }
    if (targetIndex >= 0 && targetIndex < cast(int)model_.channels.length) {
      return 100 + targetIndex;
    }
    return model_.selectedTrack;
  }

  private void syncRemoteFrameBuffer(const(PluginSlotState)* plug) {
    if (!plug || !plug.remoteEditorOpen || plug.editorW <= 0 ||
        plug.editorH <= 0 || plug.editorRgba.length < cast(size_t)(plug.editorW * plug
          .editorH * 4)) {
      return;
    }
    if (lastSyncedPlug_ == plug && lastSyncedRevision_ == plug.editorRevision &&
        remoteBuf_ !is null &&
        remoteBuf_.width == plug.editorW && remoteBuf_.height == plug.editorH) {
      return;
    }
    if (remoteBuf_ is null || remoteBuf_.width != plug.editorW || remoteBuf_
        .height != plug.editorH) {
      if (remoteBuf_ !is null)
        destroy(remoteBuf_);
      remoteBuf_ = new ColorDrawBuf(plug.editorW, plug.editorH);
    }
    foreach (y; 0 .. plug.editorH) {
      uint* row = remoteBuf_.scanLine(y);
      const size_t base = cast(size_t)y * cast(size_t)plug.editorW * 4;
      foreach (x; 0 .. plug.editorW) {
        const size_t off = base + cast(size_t)x * 4;
        const uint r = plug.editorRgba[off];
        const uint g = plug.editorRgba[off + 1];
        const uint b = plug.editorRgba[off + 2];
        row[x] = (r << 16) | (g << 8) | b;
      }
    }
    lastSyncedPlug_ = plug;
    lastSyncedRevision_ = plug.editorRevision;
  }

  override void onDraw(DrawBuf buf) {
    if (visibility != Visibility.Visible)
      return;
    auto plug = resolveActiveWrapperPlugin(model_, targetKind, targetIndex, targetFxSlot);
    syncRemoteFrameBuffer(plug);
    const bool showStrip = (targetKind == WrapperTargetKind.CHANNEL_GENERATOR);
    const auto midiFx = activeMidiEffects();
    if (selectedMidiFxSlot_ >= cast(int)midiFx.length)
      selectedMidiFxSlot_ = cast(int)midiFx.length - 1;
    drawPluginWrapperCanvas(buf, _pos, model_, plug, safeWidgetFont(this),
        remoteBuf_, &builtinUi_,
        showRawParams_, midiFx, selectedMidiFxSlot_, showStrip, abSlotB_);
  }

  private void forwardEditorMouse(const(PluginSlotState)* plug, int inputType,
      int wx, int wy, int btn, int delta) {
    if (!plug || plug.editorW <= 0 || plug.editorH <= 0 || onEditorInput is null)
      return;
    const m = computePluginWrapperMetrics(_pos, plug !is null && !plug
        .isInstrument);
    const dstFit = computeRemoteEditorFitRect(m.editorDstRc, plug.editorW, plug
        .editorH);
    if (dstFit.width <= 0 || dstFit.height <= 0)
      return;
    int rx = (wx - dstFit.left) * plug.editorW / dstFit.width;
    int ry = (wy - dstFit.top) * plug.editorH / dstFit.height;
    if (rx < 0)
      rx = 0;
    else if (rx >= plug.editorW)
      rx = plug.editorW - 1;
    if (ry < 0)
      ry = 0;
    else if (ry >= plug.editorH)
      ry = plug.editorH - 1;
    onEditorInput(resolveTargetMixerTrack(), plug.pluginIndex, inputType, rx, ry, btn,
        0, delta);
  }

  override bool onKeyEvent(KeyEvent event) {
    if (!model_)
      return super.onKeyEvent(event);
    auto plug = resolveActiveWrapperPlugin(model_, targetKind, targetIndex, targetFxSlot);
    if (plug && plug.remoteEditorOpen && onEditorInput !is null) {
      const int it = (event.action == KeyAction.KeyDown) ? 3 : (
          (event.action == KeyAction.KeyUp) ? 4 : -1);
      if (it >= 0) {
        onEditorInput(resolveTargetMixerTrack(), plug.pluginIndex, it, 0, 0, 0,
            cast(int)event.keyCode, 0);
        return true;
      }
    }
    return super.onKeyEvent(event);
  }

  private void applySelectedPreset(PluginSlotState* plug, int trk, int presetIdx) {
    if (!plug || plug.presets.length == 0)
      return;
    const int n = cast(int)plug.presets.length;
    const int idx = ((presetIdx % n) + n) % n;
    plug.presetIndex = idx;
    if (!applyBuiltinDevicePreset(plug, builtinUi_, idx)) {
      applyPluginPresetValues(*plug, idx);
    }
    if (onSetParam !is null) {
      foreach (const ref pm; plug.params) {
        onSetParam(trk, plug.pluginIndex, pm.id, pm.currentValue);
      }
    }
    if (model_)
      model_.hintText = format("%s Preset: %s", plug.name, plug.presets[idx]);
    invalidate();
  }

  private void toggleAbCompare(PluginSlotState* plug, int trk, bool copyOnly) {
    if (!plug)
      return;
    // Capture current params into active slot
    float[uint] curSnap;
    foreach (const ref pm; plug.params) {
      curSnap[pm.id] = pm.currentValue;
    }
    if (copyOnly) {
      if (abSlotB_) {
        abSavedA_ = curSnap;
        if (model_)
          model_.hintText = format("%s: Copied B → A", plug.name);
      } else {
        abSavedB_ = curSnap;
        if (model_)
          model_.hintText = format("%s: Copied A → B", plug.name);
      }
      invalidate();
      return;
    }
    const bool applyLocal = (!model_ || !model_.engineConnected);
    if (abSlotB_) {
      abSavedB_ = curSnap;
      abSlotB_ = false;
      if (abSavedA_.length == 0)
        abSavedA_ = curSnap;
      foreach (ref pm; plug.params) {
        if (auto v = pm.id in abSavedA_) {
          if (applyLocal)
            pm.currentValue = *v;
          if (onSetParam !is null)
            onSetParam(trk, plug.pluginIndex, pm.id, *v);
        }
      }
    } else {
      abSavedA_ = curSnap;
      abSlotB_ = true;
      if (abSavedB_.length == 0)
        abSavedB_ = curSnap;
      foreach (ref pm; plug.params) {
        if (auto v = pm.id in abSavedB_) {
          if (applyLocal)
            pm.currentValue = *v;
          if (onSetParam !is null)
            onSetParam(trk, plug.pluginIndex, pm.id, *v);
        }
      }
    }
    if (model_)
      model_.hintText = format("%s: Active Compare Slot %s (R-Click to copy)",
          plug.name, abSlotB_ ? "B" : "A");
    invalidate();
  }

  override bool onMouseEvent(MouseEvent event) {
    const bool hasCustomDrag = builtinUi_.activeDragParamId >= 0 ||
      builtinUi_.eqDragBand >= 0 ||
      builtinUi_.hottDragBand >= 0 || builtinUi_.envDragPoint >= 0;
    if (event.action == MouseAction.FocusOut) {
      return dragParamIdx_ >= 0 || dragMidiFxParamId_ >= 0 || hasCustomDrag;
    }
    if (!model_)
      return super.onMouseEvent(event);
    auto plug = resolveActiveWrapperPlugin(model_, targetKind, targetIndex, targetFxSlot);
    if (!plug)
      return super.onMouseEvent(event);

    const bool showStrip = (targetKind == WrapperTargetKind.CHANNEL_GENERATOR);
    const auto midiFx = activeMidiEffects();
    if (selectedMidiFxSlot_ >= cast(int)midiFx.length)
      selectedMidiFxSlot_ = cast(int)midiFx.length - 1;
    const bool midiPanelOpen = showStrip && selectedMidiFxSlot_ >= 0 &&
      selectedMidiFxSlot_ < cast(int)midiFx.length;
    const m = computePluginWrapperMetrics(_pos, plug !is null &&
        !plug.isInstrument, showStrip, midiPanelOpen);

    // Handle ongoing MIDI FX mini-panel knob drag
    if (dragMidiFxParamId_ >= 0) {
      if (event.action == MouseAction.Move && midiPanelOpen) {
        const float delta = cast(float)(dragMidiFxStartY_ - event.y) / dpf(90.0f);
        float v = dragMidiFxStartVal_ + delta;
        if (v < 0.0f)
          v = 0.0f;
        else if (v > 1.0f)
          v = 1.0f;
        const int trk = resolveTargetMixerTrack();
        if (!model_.engineConnected)
          model_.setMidiEffectParamLocal(trk, selectedMidiFxSlot_,
              cast(uint)dragMidiFxParamId_, v);
        if (onSetMidiFxParam !is null)
          onSetMidiFxParam(trk, selectedMidiFxSlot_, cast(uint)dragMidiFxParamId_,
              v);
        invalidate();
        return true;
      }
      if (event.action == MouseAction.ButtonUp || event.action == MouseAction
          .Cancel) {
        dragMidiFxParamId_ = -1;
        return true;
      }
    }

    if (event.action == MouseAction.ButtonDown) {
      activateParentWindow(this);

      // Header bar buttons
      if (event.y >= m.hdrRc.top && event.y < m.hdrRc.bottom) {
        const int trk = resolveTargetMixerTrack();
        if (m.prevRc.isPointInside(event.x, event.y) && plug.presets.length > 0) {
          applySelectedPreset(plug, trk, plug.presetIndex - 1);
          return true;
        }
        if (m.nextRc.isPointInside(event.x, event.y) && plug.presets.length > 0) {
          applySelectedPreset(plug, trk, plug.presetIndex + 1);
          return true;
        }
        if (m.abRc.width > 0 && m.abRc.isPointInside(event.x, event.y)) {
          toggleAbCompare(plug, trk, event.button == MouseButton.Right);
          return true;
        }
        if (m.presRc.isPointInside(event.x, event.y)) {
          if (window !is null) {
            auto rootItem = new MenuItem();
            foreach (i, pname; plug.presets) {
              const string itemLbl = (cast(int)i == plug.presetIndex) ? ("● " ~ pname) : (
                  "  " ~ pname);
              rootItem.add(new Action(1200 + cast(int)i, toUTF32(itemLbl)));
            }
            const string[] userPresets = listUserDevicePresets(plug.uri);
            if (userPresets.length > 0) {
              rootItem.addSeparator();
              foreach (ui, uname; userPresets) {
                rootItem.add(new Action(1400 + cast(int)ui, toUTF32("★ " ~ uname)));
              }
            }
            rootItem.addSeparator();
            rootItem.add(new Action(1500, "+ Save User Preset"d));
            if (userPresets.length > 0) {
              auto delSub = new MenuItem(new Action(1599, "Delete User Preset"d));
              foreach (ui, uname; userPresets) {
                delSub.add(new Action(1600 + cast(int)ui, toUTF32("✕ " ~ uname)));
              }
              rootItem.add(delSub);
            }
            auto pop = new PopupMenu(rootItem);
            pop.menuItemClick = delegate(MenuItem item) {
              if (item.id == 1500) {
                const string nextName = format("User %d", cast(int)userPresets
                    .length + 1);
                if (saveUserDevicePreset(plug, nextName) && model_) {
                  model_.hintText = format("%s: Saved User Preset '%s'", plug
                      .name, nextName);
                }
                invalidate();
                return true;
              }
              if (item.id >= 1600 && item.id < 1700) {
                const int uidx = item.id - 1600;
                if (uidx >= 0 && uidx < cast(int)userPresets.length) {
                  if (deleteUserDevicePreset(plug.uri, userPresets[uidx]) && model_) {
                    model_.hintText = format("%s: Deleted User Preset '%s'",
                        plug.name, userPresets[uidx]);
                  }
                  invalidate();
                }
                return true;
              }
              if (item.id >= 1400 && item.id < 1500) {
                const int uidx = item.id - 1400;
                if (uidx >= 0 && uidx < cast(int)userPresets.length) {
                  const bool applyLocal = (!model_ || !model_.engineConnected);
                  loadUserDevicePreset(plug, userPresets[uidx], applyLocal,
                      delegate void(uint pid, float val) {
                    if (onSetParam !is null)
                      onSetParam(trk, plug.pluginIndex, pid, val);
                  });
                  if (model_)
                    model_.hintText = format("%s: Loaded User Preset '%s'",
                        plug.name, userPresets[uidx]);
                  invalidate();
                }
                return true;
              }
              const int chosen = item.id - 1200;
              if (chosen >= 0 && chosen < cast(int)plug.presets.length) {
                applySelectedPreset(plug, trk, chosen);
              }
              return true;
            };
            auto pw = window.showPopup(pop, this,
                PopupAlign.Point | PopupAlign.Right,
                m.presRc.left, m.presRc.bottom);
            pw.flags = PopupFlags.CloseOnClickOutside;
          } else if (plug.presets.length > 0) {
            applySelectedPreset(plug, trk, plug.presetIndex + 1);
          }
          return true;
        }
        if (m.guiRc.isPointInside(event.x, event.y)) {
          if (hasCustomBuiltinDeviceUi(plug)) {
            if (plug.remoteEditorOpen) {
              plug.remoteEditorOpen = false;
              if (onToggleRemoteEditor !is null) {
                onToggleRemoteEditor(trk, plug.pluginIndex, false);
              }
              showRawParams_ = false;
            } else {
              showRawParams_ = !showRawParams_;
            }
            dragParamIdx_ = -1;
            builtinUi_.activeDragParamId = -1;
            builtinUi_.eqDragBand = -1;
            builtinUi_.hottDragBand = -1;
            builtinUi_.envDragPoint = -1;
            model_.hintText = showRawParams_ ? format("%s: Raw parameter knobs",
                plug.name) : format("%s: Custom device UI", plug.name);
            invalidate();
            return true;
          }
          if (plug.uri.startsWith("builtin://") || plug.uri.length == 0) {
            if (plug.remoteEditorOpen) {
              plug.remoteEditorOpen = false;
              if (onToggleRemoteEditor !is null) {
                onToggleRemoteEditor(trk, plug.pluginIndex, false);
              }
            } else {
              model_.hintText = "Built-in plugin uses inline knobs";
            }
            invalidate();
            return true;
          }
          const bool nextOpen = !plug.remoteEditorOpen;
          plug.remoteEditorOpen = nextOpen;
          if (onToggleRemoteEditor !is null) {
            onToggleRemoteEditor(trk, plug.pluginIndex, nextOpen);
          } else if (nextOpen && onShowNativeGui !is null) {
            onShowNativeGui(trk, plug.pluginIndex);
          }
          invalidate();
          return true;
        }
        if (!plug.isInstrument && m.scRc.isPointInside(event.x, event.y)) {
          int nextSc = -1;
          if (event.button != MouseButton.Right && model_.tracks.length > 0) {
            if (plug.sidechainTrackIndex < 0) {
              nextSc = model_.tracks[0].index;
            } else {
              bool foundCur = false;
              foreach (const ref t; model_.tracks) {
                if (foundCur) {
                  nextSc = t.index;
                  break;
                }
                if (t.index == plug.sidechainTrackIndex)
                  foundCur = true;
              }
            }
          }
          if (!model_.engineConnected)
            plug.sidechainTrackIndex = nextSc;
          if (onSetSidechain !is null)
            onSetSidechain(trk, plug.pluginIndex, nextSc);
          model_.hintText = (nextSc >= 0) ? format("%s Sidechain: Track %d",
              plug.name, nextSc) : format("%s Sidechain: Off", plug.name);
          invalidate();
          return true;
        }
        if (!plug.isInstrument && m.midiRc.isPointInside(event.x, event.y)) {
          int nextMidi = -1;
          if (event.button != MouseButton.Right && model_.tracks.length > 0) {
            if (plug.midiSourceTrackIndex < 0) {
              nextMidi = model_.tracks[0].index;
            } else {
              bool foundCur = false;
              foreach (const ref t; model_.tracks) {
                if (foundCur) {
                  nextMidi = t.index;
                  break;
                }
                if (t.index == plug.midiSourceTrackIndex)
                  foundCur = true;
              }
            }
          }
          if (!model_.engineConnected)
            plug.midiSourceTrackIndex = nextMidi;
          if (onSetMidiSource !is null)
            onSetMidiSource(trk, plug.pluginIndex, nextMidi);
          model_.hintText = (nextMidi >= 0) ? format("%s MIDI In: Track %d",
              plug.name, nextMidi) : format("%s MIDI In: Own Track", plug.name);
          invalidate();
          return true;
        }
        if (m.bypRc.isPointInside(event.x, event.y)) {
          const bool nextEn = !plug.enabled;
          if (!model_.engineConnected)
            plug.enabled = nextEn;
          if (onSetBypass !is null)
            onSetBypass(trk, plug.pluginIndex, nextEn);
          invalidate();
          return true;
        }
        return true;
      }

      // Pre-generator MIDI FX Chain Strip clicks
      if (showStrip && event.y >= m.midiFxStripRc.top && event.y < m
          .midiFxStripRc.bottom) {
        const int trk = resolveTargetMixerTrack();
        const stripLay = buildMidiFxStripLayout(m.midiFxStripRc, midiFx);
        if (stripLay.addBtnRc.isPointInside(event.x, event.y)) {
          static immutable string[4] MIDI_FX_URIS = [
            "midi://arp", "midi://scale", "midi://chord", "midi://velocity"
          ];
          static immutable string[4] MIDI_FX_NAMES = [
            "ArpGen (Arpeggiator)", "ScaleLock (Scale Quantizer)",
            "Chordify (Chord Generator)", "Humanize (Velocity/Timing)"
          ];
          if (window !is null) {
            auto rootItem = new MenuItem();
            foreach (i, lbl; MIDI_FX_NAMES) {
              rootItem.add(new Action(1300 + cast(int)i, toUTF32(lbl)));
            }
            auto pop = new PopupMenu(rootItem);
            pop.menuItemClick = delegate(MenuItem item) {
              const int chosen = item.id - 1300;
              if (chosen >= 0 && chosen < 4) {
                if (!model_.engineConnected)
                  model_.addMidiEffectLocal(trk, MIDI_FX_URIS[chosen]);
                selectedMidiFxSlot_ = cast(int)activeMidiEffects().length - 1;
                if (onAddMidiFx !is null)
                  onAddMidiFx(trk, MIDI_FX_URIS[chosen]);
                model_.hintText = format("Added MIDI FX: %s", MIDI_FX_NAMES[chosen]);
                invalidate();
              }
              return true;
            };
            auto pw = window.showPopup(pop, this,
                PopupAlign.Point | PopupAlign.Right,
                stripLay.addBtnRc.left, stripLay.addBtnRc.bottom);
            pw.flags = PopupFlags.CloseOnClickOutside;
          } else {
            const string nextUri = MIDI_FX_URIS[midiFx.length % 4];
            if (!model_.engineConnected)
              model_.addMidiEffectLocal(trk, nextUri);
            selectedMidiFxSlot_ = cast(int)activeMidiEffects().length - 1;
            if (onAddMidiFx !is null)
              onAddMidiFx(trk, nextUri);
            invalidate();
          }
          return true;
        }
        foreach (const ref c; stripLay.chips) {
          if (!c.chipRc.isPointInside(event.x, event.y))
            continue;
          if (c.ledRc.isPointInside(event.x, event.y)) {
            const bool nextByp = !midiFx[c.slotIdx].bypassed;
            if (!model_.engineConnected)
              model_.setMidiEffectBypassLocal(trk, c.slotIdx, nextByp);
            if (onSetMidiFxBypass !is null)
              onSetMidiFxBypass(trk, c.slotIdx, nextByp);
            model_.hintText = format("%s: %s", midiFx[c.slotIdx].name, nextByp ?
                "Bypassed" : "Active");
            invalidate();
            return true;
          }
          if (c.closeRc.isPointInside(event.x, event.y)) {
            if (!model_.engineConnected)
              model_.removeMidiEffectLocal(trk, c.slotIdx);
            if (selectedMidiFxSlot_ == c.slotIdx)
              selectedMidiFxSlot_ = -1;
            else if (selectedMidiFxSlot_ > c.slotIdx)
              --selectedMidiFxSlot_;
            if (onRemoveMidiFx !is null)
              onRemoveMidiFx(trk, c.slotIdx);
            invalidate();
            return true;
          }
          selectedMidiFxSlot_ = (selectedMidiFxSlot_ == c.slotIdx) ? -1 : c
            .slotIdx;
          invalidate();
          return true;
        }
        return true;
      }

      // Expanded MIDI FX Mini-Panel interactions
      if (midiPanelOpen && event.y >= m.midiFxPanelRc.top && event.y < m
          .midiFxPanelRc.bottom) {
        const int trk = resolveTargetMixerTrack();
        const miniLay = buildMidiFxMiniLayout(m.midiFxPanelRc, midiFx[selectedMidiFxSlot_]);
        foreach (const ref c; miniLay.ctrls) {
          if (!c.rc.isPointInside(event.x, event.y))
            continue;
          if (c.isButton) {
            if (!model_.engineConnected)
              model_.setMidiEffectParamLocal(trk, selectedMidiFxSlot_, c.paramId, c
                  .clickValue);
            if (onSetMidiFxParam !is null)
              onSetMidiFxParam(trk, selectedMidiFxSlot_, c.paramId, c.clickValue);
            model_.hintText = format("%s: %s", midiFx[selectedMidiFxSlot_].name, c
                .label);
            invalidate();
            return true;
          } else {
            dragMidiFxParamId_ = cast(int)c.paramId;
            dragMidiFxStartY_ = event.y;
            dragMidiFxStartVal_ = c.currentValue;
            return true;
          }
        }
        return true;
      }

      // Remote VST3 editor framebuffer mouse down forwarding
      if (hasActiveRemoteEditorFrame(plug) && event.y >= m.bodyRc.top) {
        const int btn = (event.button == MouseButton.Right) ? 1 : 0;
        forwardEditorMouse(plug, 1, event.x, event.y, btn, 0);
        return true;
      }
    }

    // Builtin Swing-ported custom device UI mouse interactions
    if (!hasActiveRemoteEditorFrame(plug) && hasCustomBuiltinDeviceUi(plug) &&
        !showRawParams_ && (event.y >= m.bodyRc.top || hasCustomDrag)) {
      Rect bodyRc = m.bodyRc;
      const int trk = resolveTargetMixerTrack();
      const bool handled = handleBuiltinDeviceMouse(event, bodyRc, model_,
          plug, builtinUi_, trk,
          onSetParam, onTriggerPad, onPromptPadSample, onLoadSample, (string msg) {
        model_.hintText = msg;
      });
      if (handled) {
        invalidate();
        return true;
      }
      if (event.action == MouseAction.ButtonDown) {
        return true;
      }
    }

    if (event.action == MouseAction.ButtonDown) {
      // Sampler [LOAD WAV] button hit test
      if (isSamplerPlugin(plug) && m.sampleLoadRc.isPointInside(event.x, event.y)) {
        if (onLoadSample !is null)
          onLoadSample(resolveTargetMixerTrack(), plug.pluginIndex);
        return true;
      }

      // Drum Machine 8-pad trigger (left-click) / load sample (right-click) hit test inside scopeRc
      if (isDrumPlugin(plug) && m.scopeRc.isPointInside(event.x, event.y)) {
        const int scopePad = dp(8);
        const int sw = m.scopeRc.width - scopePad * 2;
        if (sw > 0) {
          const int pIdx = (event.x - (m.scopeRc.left + scopePad)) * 8 / sw;
          if (pIdx >= 0 && pIdx < 8) {
            if (event.button == MouseButton.Right) {
              if (onPromptPadSample !is null) {
                onPromptPadSample(resolveTargetMixerTrack(), plug.pluginIndex, pIdx);
              }
            } else {
              uint notePitch = cast(uint)(36 + pIdx);
              if (pIdx < cast(int)plug.drumPads.length) {
                plug.drumPads[pIdx].activeFlash = true;
                if (plug.drumPads[pIdx].triggerNote > 0)
                  notePitch = plug.drumPads[pIdx].triggerNote;
              }
              if (onTriggerPad !is null)
                onTriggerPad(resolveTargetMixerTrack(), notePitch);
            }
            invalidate();
            return true;
          }
        }
      }

      // Knob grid hit test
      if (event.y >= m.gridTop && m.gridH > dp(40) && _pos.width > dp(20)) {
        const int col = (event.x - (_pos.left + dp(10))) * 4 / (_pos.width - dp(20));
        const int row = (event.y - m.gridTop) * 2 / m.gridH;
        const int idx = row * 4 + col;
        if (col >= 0 && col < 4 && row >= 0 && row < 2 && idx < cast(int)plug
            .params.length) {
          if (event.button == MouseButton.Right) {
            plug.params[idx].currentValue = plug.params[idx].defaultValue;
            const int trk = resolveTargetMixerTrack();
            if (onSetParam !is null) {
              onSetParam(trk, plug.pluginIndex, plug.params[idx].id,
                  plug.params[idx].currentValue);
            }
            invalidate();
          } else {
            dragParamIdx_ = idx;
            dragStartY_ = event.y;
            dragStartVal_ = plug.params[idx].currentValue;
          }
          return true;
        }
      }
      return true;
    }

    if (hasActiveRemoteEditorFrame(plug) && event.y >= m.hdrRc.bottom) {
      if (event.action == MouseAction.Move) {
        forwardEditorMouse(plug, 0, event.x, event.y, 0, 0);
        return true;
      }
      if (event.action == MouseAction.ButtonUp) {
        const int btn = (event.button == MouseButton.Right) ? 1 : 0;
        forwardEditorMouse(plug, 2, event.x, event.y, btn, 0);
        return true;
      }
      if (event.action == MouseAction.Wheel) {
        forwardEditorMouse(plug, 5, event.x, event.y, 0, event.wheelDelta);
        return true;
      }
    }

    if (event.action == MouseAction.Move && dragParamIdx_ >= 0 &&
        dragParamIdx_ < cast(int)plug.params.length) {
      const float delta = cast(float)(dragStartY_ - event.y) / dpf(110.0f);
      float v = dragStartVal_ + delta;
      if (v < 0.0f)
        v = 0.0f;
      if (v > 1.0f)
        v = 1.0f;
      if (!model_.engineConnected)
        plug.params[dragParamIdx_].currentValue = v;
      model_.hintText = format("%s — %s: %d%%", plug.name,
          plug.params[dragParamIdx_].name, cast(int)(v * 100.0f + 0.5f));
      const int trk = resolveTargetMixerTrack();
      if (onSetParam !is null) {
        onSetParam(trk, plug.pluginIndex, plug.params[dragParamIdx_].id, v);
      }
      invalidate();
      return true;
    }

    if ((event.action == MouseAction.ButtonUp ||
        event.action == MouseAction.Cancel) && dragParamIdx_ >= 0) {
      dragParamIdx_ = -1;
      return true;
    }

    return super.onMouseEvent(event);
  }
}

unittest {
  import dlangui.graphics.drawbuf : ColorDrawBuf;
  import pb.notifications : DrumPadNotification, EditorFrameData, Notification,
    PluginMeteringData, PluginSampleData, PluginScopeData, PluginSpectrumData;

  TransportModel model;
  model.initDefaultTemplate();
  auto plug = resolveActiveWrapperPlugin(&model, WrapperTargetKind
      .CHANNEL_GENERATOR, 3, 0);
  assert(plug !is null && plug.name == "Acid Bass");

  auto buf = new ColorDrawBuf(440, 260);
  drawPluginWrapperCanvas(buf, Rect(0, 0, 440, 260), &model, plug);
  assert(buf.scanLine(12)[200] == model.palette().bgLcd);

  // Regression: CHANNEL_GENERATOR param edits must target generator track (100 + chIdx = 103), not model.selectedTrack (0)
  import dlangui.widgets.styles : currentTheme, createDefaultTheme;
  import gui_d.theme : destroyWidgetTree;

  if (currentTheme is null)
    currentTheme = createDefaultTheme();

  model.selectedTrack = 0; // Master
  auto pw = new PluginWrapperWidget("pw", &model);
  scope (exit)
    destroyWidgetTree(pw);
  pw.setTargetChannel(3); // Acid Bass -> engine track 103 (routed to Insert 4)
  pw.measure(440, 280);
  pw.layout(Rect(0, 0, 440, 280));
  int sentTrack = -1;
  int paramUpdates = 0;
  pw.onSetParam = (int trkIdx, int plugIdx, uint pid, float v) {
    sentTrack = trkIdx;
    ++paramUpdates;
  };
  // Phase 15: Builtin plugin opens custom Swing-ported UI directly without extra EDITOR click
  assert(!pw.showRawParams_ && hasCustomBuiltinDeviceUi(plug));
  const auto mGenAcid = computePluginWrapperMetrics(Rect(0, 0, 440, 280), false, true,
      false);
  const dlAcid = buildBuiltinDeviceLayout(mGenAcid.bodyRc, plug, pw.builtinUi_, model
      .palette());
  assert(dlAcid.knobs.length >= 1);
  const short acKx = cast(short)dlAcid.knobs[0].cx;
  const short acKy = cast(short)dlAcid.knobs[0].cy;
  pw.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, acKx, acKy));
  pw.onMouseEvent(new MouseEvent(MouseAction.Move, MouseButton.None,
      MouseFlag.LButton, acKx, cast(short)(acKy - 18)));
  assert(sentTrack == 103, "Expected custom Acid Bass knob change to target generator track 103");
  pw.onMouseEvent(new MouseEvent(MouseAction.Cancel, MouseButton.None, 0, acKx,
      cast(short)(acKy - 18)));
  sentTrack = -1;
  pw.onMouseEvent(new MouseEvent(MouseAction.Move, MouseButton.None, 0, acKx,
      cast(short)(acKy + 25)));
  assert(sentTrack == -1, "Expected MouseAction.Cancel to clear custom builtin knob drag");

  // Toggle PARAMS button to verify raw knob fallback & reset behavior
  pw.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, cast(short)(440 - 50), cast(short)16));
  assert(pw.showRawParams_ && !plug.remoteEditorOpen,
      "Expected PARAMS click on builtin plugin to show raw parameter knobs");

  // Click and drag param 0 knob in raw param view
  const int gridTop = mGenAcid.gridTop;
  pw.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, cast(short)60, cast(short)(gridTop + 20)));
  pw.onMouseEvent(new MouseEvent(MouseAction.Move, MouseButton.None,
      MouseFlag.LButton, cast(short)60, cast(short)(gridTop + 5)));
  assert(sentTrack == 103, "Expected CHANNEL_GENERATOR param change to target generator track 103");

  // Cancel ends knob drag cleanly
  pw.onMouseEvent(new MouseEvent(MouseAction.Cancel, MouseButton.None, 0,
      cast(short)60, cast(short)(gridTop + 5)));
  sentTrack = -1;
  pw.onMouseEvent(new MouseEvent(MouseAction.Move, MouseButton.None, 0,
      cast(short)60, cast(short)(gridTop + 40)));
  assert(sentTrack == -1, "Expected MouseAction.Cancel to clear knob drag");

  // Toggle back to custom UI
  pw.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, cast(short)(440 - 50), cast(short)16));
  assert(!pw.showRawParams_, "Expected second PARAMS click to return to custom device UI");

  // Phase 4: Preset '>' selector updates presetIndex & syncs params via onSetParam
  const int prevPreset = plug.presetIndex;
  paramUpdates = 0;
  pw.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, cast(short)298, cast(short)16));
  assert(plug.presetIndex == prevPreset + 1 &&
      paramUpdates == cast(int)plug.params.length,
      "Expected Preset '>' click to advance preset and emit param updates");

  // Phase 4: Spectrum, Metering, Scope, Sampler, DrumPad & Remote Editor Framebuffer telemetry
  Notification nSpec;
  PluginSpectrumData psd;
  psd.track_index = 103;
  psd.plugin_index = 0;
  psd.input_magnitudes = [-30.0f, -12.0f, -6.0f, -24.0f];
  psd.output_magnitudes = [-20.0f, -4.0f, -3.0f, -18.0f];
  nSpec.plugin_spectrum.set(psd);
  model.applyNotification(nSpec);
  assert(plug.specOutDb.length == 4);
  drawPluginWrapperCanvas(buf, Rect(0, 0, 440, 260), &model, plug);

  Notification nEf;
  EditorFrameData efd;
  efd.track_index = 103;
  efd.plugin_index = 0;
  efd.width = 4;
  efd.height = 4;
  efd.image_data = new ubyte[4 * 4 * 4];
  efd.image_data[] = 200;
  nEf.editor_frame_data.set(efd);
  model.applyNotification(nEf);
  assert(plug.remoteEditorOpen && plug.editorW == 4);
  int edInputs = 0;
  pw.onEditorInput = (int t, int p, int it, int x, int y, int b, int k, int d) {
    ++edInputs;
  };
  pw.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, cast(short)120, cast(short)80));
  assert(edInputs == 1, "Expected mouse click over open remote editor to forward input");

  // Turn off remote editor via EDITOR button
  bool edState = true;
  pw.onToggleRemoteEditor = (int t, int p, bool open) { edState = open; };
  pw.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, cast(short)(440 - 50), cast(short)16));
  assert(!edState && !plug.remoteEditorOpen, "Expected EDITOR click to toggle remote editor off");

  // Regression: Clicking PARAMS/EDITOR on a built-in plugin (builtin://...) must NOT activate remoteEditorOpen polling
  assert(plug.uri == "builtin://acid_bass");
  edState = false;
  pw.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, cast(short)(440 - 50), cast(short)16));
  assert(!plug.remoteEditorOpen && !edState, "Expected PARAMS button on builtin:// plugin not to enter remoteEditorOpen polling state");
  pw.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, cast(short)(440 - 50), cast(short)16));
  assert(!pw.showRawParams_);

  // External headless/GUI-less plugin falls back cleanly when remoteEditorOpen is off or editorW == 0
  PluginSlotState extPlug;
  extPlug.uri = "vst3://external-headless";
  extPlug.name = "Headless VST3";
  assert(!hasCustomBuiltinDeviceUi(&extPlug));
  drawPluginWrapperCanvas(buf, Rect(0, 0, 440, 260), &model, &extPlug);

  // Regression: syncRemoteFrameBuffer caches ColorDrawBuf across identical editorRevision frames
  plug.remoteEditorOpen = true;
  const uint revBefore = plug.editorRevision;
  pw.syncRemoteFrameBuffer(plug);
  auto firstBuf = pw.remoteBuf_;
  assert(firstBuf !is null && pw.lastSyncedRevision_ == revBefore);
  pw.syncRemoteFrameBuffer(plug);
  assert(pw.remoteBuf_ is firstBuf && pw.lastSyncedRevision_ == revBefore);
  model.applyNotification(nEf);
  assert(plug.editorRevision == revBefore + 1);
  pw.syncRemoteFrameBuffer(plug);
  assert(pw.lastSyncedRevision_ == revBefore + 1);

  // Unified wrapper header preset selector drives Sylph's 71 parameters cleanly without a duplicate bar
  auto sylphSlot = TransportModel.makeDefaultPluginSlot("Sylph", "builtin://sylph",
      true, 0);
  assert(sylphSlot.presets.length == 6 && sylphSlot.presets[1] == "Hard Kick");
  int sylphUpdates = 0;
  pw.onSetParam = (int t, int p, uint pid, float v) { ++sylphUpdates; };
  pw.applySelectedPreset(&sylphSlot, 100, 1);
  assert(sylphSlot.presetIndex == 1 && sylphUpdates == 71, "Expected unified wrapper preset selector to apply all 71 Sylph preset parameters");

  // v2.1 Phase 1: Sidechain (SC) and MIDI-to-FX (M) selectors on Mixer FX slot
  model.engineConnected = false;
  auto fxSlot = TransportModel.makeDefaultPluginSlot("Vocodey", "builtin://vocodey",
      false, 0);
  model.tracks[1].plugins = [fxSlot];
  pw.setTargetMixerFx(model.tracks[1].index, 0);
  const auto mFx = computePluginWrapperMetrics(Rect(0, 0, 440, 280));
  int lastScTrack = -99;
  int lastMidiTrack = -99;
  pw.onSetSidechain = (int trkIdx, int pIdx, int scIdx) { lastScTrack = scIdx; };
  pw.onSetMidiSource = (int trkIdx, int pIdx, int midiIdx) {
    lastMidiTrack = midiIdx;
  };

  // Left-click SC cycles from -1 to first track index; right-click resets to -1
  const short scX = cast(short)((mFx.scRc.left + mFx.scRc.right) / 2);
  const short scY = cast(short)((mFx.scRc.top + mFx.scRc.bottom) / 2);
  pw.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, scX, scY));
  assert(lastScTrack == model.tracks[0].index &&
      model.tracks[1].plugins[0].sidechainTrackIndex == model.tracks[0].index);
  pw.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Right,
      MouseFlag.RButton, scX, scY));
  assert(lastScTrack == -1 && model.tracks[1].plugins[0].sidechainTrackIndex == -1);

  // Left-click MIDI cycles from -1 to first track index; right-click resets to -1
  const short miX = cast(short)((mFx.midiRc.left + mFx.midiRc.right) / 2);
  const short miY = cast(short)((mFx.midiRc.top + mFx.midiRc.bottom) / 2);
  pw.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, miX, miY));
  assert(lastMidiTrack == model.tracks[0].index &&
      model.tracks[1].plugins[0].midiSourceTrackIndex == model.tracks[0].index);
  pw.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Right,
      MouseFlag.RButton, miX, miY));
  assert(lastMidiTrack == -1 && model.tracks[1].plugins[0].midiSourceTrackIndex == -1);

  // v2.2 Phase 3: Unified factory preset dropdown for 4 flagship synths + 4 key FX
  struct PresetExpect {
    string name;
    string uri;
    bool isInst;
    string secondPresetName;
    int expectedParamCount;
  }

  static immutable PresetExpect[8] PHASE3_PRESETS = [
    PresetExpect("PrismWT", "builtin://prism_wt", true, "Warm Analog Pad", 80),
    PresetExpect("Nebula", "builtin://nebula", true, "Frozen Pad", 19),
    PresetExpect("Resona", "builtin://resona", true, "Concert Marimba", 16),
    PresetExpect("Harmonia", "builtin://harmonia", true, "Glass Prism Pad",
        18),
    PresetExpect("Flare", "builtin://flare", false, "Tape Saturation", 22),
    PresetExpect("ChronoCut", "builtin://chronocut", false,
        "Trance Gate 1/8", 8),
    PresetExpect("AetherVerb", "builtin://aetherverb", false,
        "Angel Shimmer", 13),
    PresetExpect("Kasset", "builtin://kasset", false, "Ping-Pong 1/8D", 15),
  ];
  foreach (const ref pe; PHASE3_PRESETS) {
    auto slot = TransportModel.makeDefaultPluginSlot(pe.name, pe.uri, pe.isInst, 0);
    assert(slot.presets.length == 6 && slot.presets[1] == pe.secondPresetName,
        "Expected 6 curated factory presets for " ~ pe.name);
    int emitted = 0;
    pw.onSetParam = (int t, int p, uint pid, float v) { ++emitted; };
    pw.applySelectedPreset(&slot, 100, 1);
    assert(slot.presetIndex == 1 && emitted == pe.expectedParamCount,
        "Expected unified preset dropdown to emit all curated parameters for " ~
        pe.name);
  }

  // v2.2 Phase 4: Pre-generator MIDI FX Chain Strip + 4 Dedicated Mini-Panels (render + interactions)
  {
    model.engineConnected = false;
    pw.setTargetChannel(3); // Acid Bass -> track 103
    pw.measure(520, 380);
    pw.layout(Rect(0, 0, 520, 380));

    string[] addedUris;
    int removedSlot = -1;
    bool lastBypVal = false;
    int lastBypSlot = -1;
    uint lastMfParamId = 999;
    float lastMfParamVal = -1.0f;

    pw.onAddMidiFx = (int trk, string uri) { assert(trk == 103); addedUris ~= uri; };
    pw.onRemoveMidiFx = (int trk, int slotIdx) {
      assert(trk == 103);
      removedSlot = slotIdx;
    };
    pw.onSetMidiFxBypass = (int trk, int slotIdx, bool byp) {
      assert(trk == 103);
      lastBypSlot = slotIdx;
      lastBypVal = byp;
    };
    pw.onSetMidiFxParam = (int trk, int slotIdx, uint pid, float val) {
      assert(trk == 103);
      lastMfParamId = pid;
      lastMfParamVal = val;
    };

    // 1. Click [+ Add] twice in headless mode -> adds ArpGen then ScaleLock
    const mEmpty = computePluginWrapperMetrics(Rect(0, 0, 520, 380), false, true, false);
    const stripEmpty = buildMidiFxStripLayout(mEmpty.midiFxStripRc, null);
    const short addX = cast(short)stripEmpty.addBtnRc.middlex;
    const short addY = cast(short)stripEmpty.addBtnRc.middley;
    pw.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
        MouseFlag.LButton, addX, addY));
    pw.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
        MouseFlag.LButton, addX, addY));
    assert(addedUris.length == 2 && addedUris[0] == "midi://arp" &&
        addedUris[1] == "midi://scale",
        "Expected + Add clicks to add ArpGen then ScaleLock");
    assert(model.channels[3].midiEffects.length == 2);
    assert(pw.selectedMidiFxSlot_ == 1);

    // 2. Render all 4 MIDI FX mini-panels offscreen onto ColorDrawBuf
    auto mfBuf = new ColorDrawBuf(520, 380);
    model.addMidiEffectLocal(103, "midi://chord");
    model.addMidiEffectLocal(103, "midi://velocity");
    assert(model.channels[3].midiEffects.length == 4);
    foreach (si; 0 .. 4) {
      drawPluginWrapperCanvas(mfBuf, Rect(0, 0, 520, 380), &model, plug,
          FontRef.init, null, &pw.builtinUi_, false, model.channels[3]
            .midiEffects, si, true);
    }

    // 3. Click ArpGen chip to select it, then click Mode="Dn" button & drag Gate knob
    const mOpen = computePluginWrapperMetrics(Rect(0, 0, 520, 380), false, true, true);
    const stripLay = buildMidiFxStripLayout(mOpen.midiFxStripRc, model.channels[3]
        .midiEffects);
    pw.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
        MouseFlag.LButton, cast(short)stripLay.chips[0].chipRc.middlex,
        cast(short)stripLay.chips[0].chipRc.middley));
    assert(pw.selectedMidiFxSlot_ == 0, "Expected clicking ArpGen chip to select slot 0");

    const arpLay = buildMidiFxMiniLayout(mOpen.midiFxPanelRc, model.channels[3]
        .midiEffects[0]);
    // Button index 1 is "Dn" (Mode = 0.25)
    pw.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
        MouseFlag.LButton, cast(short)arpLay.ctrls[1].rc.middlex,
        cast(short)arpLay.ctrls[1].rc.middley));
    assert(lastMfParamId == 0 && lastMfParamVal > 0.24f && lastMfParamVal < 0.26f,
        "Expected clicking ArpGen 'Dn' button to emit param 0 = 0.25");

    // 4. Click Bypass LED on slot 1 (ScaleLock)
    pw.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
        MouseFlag.LButton, cast(short)stripLay.chips[1].ledRc.middlex,
        cast(short)stripLay.chips[1].ledRc.middley));
    assert(lastBypSlot == 1 && lastBypVal &&
        model.channels[3].midiEffects[1].bypassed,
        "Expected clicking ScaleLock bypass LED to bypass slot 1");

    // 5. Click [x] on slot 3 (Humanize) to remove it
    pw.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
        MouseFlag.LButton, cast(short)stripLay.chips[3].closeRc.middlex,
        cast(short)stripLay.chips[3].closeRc.middley));
    assert(removedSlot == 3 && model.channels[3].midiEffects.length == 3,
        "Expected clicking remove [x] to remove slot 3");
  }
}
