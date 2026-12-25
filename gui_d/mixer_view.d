module gui_d.mixer_view;

import core.stdc.math : cosf;
import dlangui;
import dlangui.graphics.drawbuf : DrawBuf;
import dlangui.graphics.fonts : FontWeight;
import dlangui.widgets.widget : Visibility, Widget;
import gui_d.icons : DawIcon, drawDawIcon;
import gui_d.theme : adjustColorBrightness, dp, dpf, drawBeveledTrackCard,
  drawCard, drawCenteredText, drawFilledCircle, drawLevelMeter,
  drawRotaryKnob, drawThemeCard,
  drawThickLine, drawVCenteredText, FlPalette, getDawFont, getFlPalette,
  safeWidgetFont, ScopedRetroAntialias, truncateLabel;
import gui_d.transport_model : GlobalModifierState, ModDestState,
  PluginSlotState, TrackStripState, TransportModel;
import gui_d.workspace : activateParentWindow;
import std.conv : to;
import std.format : format;
import std.math : cbrt, log10;
import std.utf : toUTF32;

private enum int FX_SLOT_COUNT = 10;

/// Maps normalized FL Studio fader position `[0..1]` to linear gain (`0.8 -> 1.0 / 0 dB`, `1.0 -> ~1.95 / +5.8 dB`).
float flFaderToLinear(float norm) pure nothrow @safe {
  if (norm <= 0.0f)
    return 0.0f;
  if (norm > 1.0f)
    norm = 1.0f;
  const float ratio = norm / 0.8f;
  return ratio * ratio * ratio;
}

/// Inverse of `flFaderToLinear`: converts linear gain `[0..1.95]` to normalized FL fader thumb `[0..1]`.
float linearToFlFader(float linear) nothrow @safe {
  if (linear <= 0.0f)
    return 0.0f;
  float norm = 0.8f * cast(float)cbrt(linear);
  if (norm > 1.0f)
    norm = 1.0f;
  return norm;
}

/// Converts linear amplitude gain to decibels (clamped at `-99.0 dB` near zero).
float linearGainToDb(float linear) nothrow @safe {
  if (linear <= 1e-6f)
    return -99.0f;
  return 20.0f * cast(float)log10(linear);
}

/// DPI-scaled layout geometry shared between `drawMixerCanvas` and `MixerCanvasWidget.onMouseEvent`.
struct MixerMetrics {
  int toolbarH;
  int stripW;
  int currentW;
  int fxRackW;
  int stripGap;
  int bodyTop;
  int bodyBot;
  bool showFx;
  int stripsRight;
  Rect modsToggleRc;
  Rect scrLeftRc;
  Rect scrRightRc;
  Rect fxToggleRc;
  Rect curRc;
  Rect masterRc;
  int insStartX;
  Rect fxRc;
  int eqH;
  int slotsTop;
  int slotsBot;
  int slotH;
  int modDrawerH;
  Rect modDrawerRc;
  Rect[5] modAddBtns;
}

MixerMetrics computeMixerMetrics(Rect rc, const(TransportModel)* model) nothrow @safe {
  MixerMetrics m;
  m.toolbarH = dp(26);
  m.stripW = dp(66);
  m.currentW = dp(48);
  m.fxRackW = dp(222);
  m.stripGap = 0;
  m.modDrawerH = (model && model.showGlobalModDrawer) ? dp(86) : 0;
  m.bodyTop = rc.top + m.toolbarH + dp(4);
  m.bodyBot = rc.bottom - dp(4) - m.modDrawerH;
  m.modDrawerRc = Rect(rc.left + dp(4), m.bodyBot + dp(2), rc.right - dp(4), rc
      .bottom - dp(4));
  foreach (i; 0 .. 5) {
    const int bx = m.modDrawerRc.left + dp(122) + cast(int)i * dp(44);
    m.modAddBtns[i] = Rect(bx, m.modDrawerRc.top + dp(3), bx + dp(40), m
        .modDrawerRc.top + dp(19));
  }
  m.showFx = (model ? model.showMixerFxRack : true) && rc.width > m.fxRackW + dp(
      280);
  m.stripsRight = m.showFx ? (rc.right - m.fxRackW) : (rc.right - dp(4));
  m.modsToggleRc = Rect(rc.right - dp(178), rc.top + dp(4), rc.right - dp(130),
      rc.top + m.toolbarH - dp(4));
  m.scrLeftRc = Rect(rc.right - dp(126), rc.top + dp(4), rc.right - dp(100),
      rc.top + m.toolbarH - dp(4));
  m.scrRightRc = Rect(rc.right - dp(100), rc.top + dp(4), rc.right - dp(74),
      rc.top + m.toolbarH - dp(4));
  m.fxToggleRc = Rect(rc.right - dp(74), rc.top + dp(4), rc.right - dp(8),
      rc.top + m.toolbarH - dp(4));
  m.curRc = Rect(rc.left + dp(4), m.bodyTop, rc.left + dp(4) + m.currentW, m
      .bodyBot);
  m.masterRc = Rect(m.curRc.right + dp(4), m.bodyTop, m.curRc.right + dp(4) + m
      .stripW, m.bodyBot);
  m.insStartX = m.masterRc.right + dp(8);
  m.fxRc = Rect(m.stripsRight + dp(2), m.bodyTop, rc.right - dp(4), m.bodyBot);
  m.eqH = dp(92);
  m.slotsTop = m.fxRc.top + dp(26);
  m.slotsBot = m.fxRc.bottom - m.eqH - dp(4);
  m.slotH = (m.slotsBot - m.slotsTop) / FX_SLOT_COUNT;
  return m;
}

struct StripMetrics {
  Rect muteRc;
  Rect soloRc;
  Rect armRc;
  int panX;
  int sepX;
  int knobY;
  int knobBandTop;
  int knobBandBot;
  int faderTop;
  int faderBot;
  Rect meterRc;
  Rect grooveRc;
  Rect routeRc;
}

StripMetrics computeStripMetrics(Rect stripRc) nothrow @safe {
  StripMetrics sm;
  sm.muteRc = Rect(stripRc.left + dp(6), stripRc.top + dp(38),
      stripRc.left + dp(24), stripRc.top + dp(50));
  sm.soloRc = Rect(stripRc.left + dp(24), stripRc.top + dp(38),
      stripRc.left + dp(41), stripRc.top + dp(50));
  sm.armRc = Rect(stripRc.left + dp(41), stripRc.top + dp(38),
      stripRc.left + dp(58), stripRc.top + dp(50));
  sm.panX = stripRc.left + dp(18);
  sm.sepX = stripRc.left + dp(46);
  sm.knobY = stripRc.top + dp(66);
  sm.knobBandTop = stripRc.top + dp(52);
  sm.knobBandBot = stripRc.top + dp(80);
  sm.faderTop = stripRc.top + dp(84);
  sm.faderBot = stripRc.bottom - dp(24);
  sm.meterRc = Rect(stripRc.right - dp(22), sm.faderTop, stripRc.right - dp(6), sm
      .faderBot);
  sm.grooveRc = Rect(stripRc.left + dp(17), sm.faderTop + dp(4),
      stripRc.left + dp(23), sm.faderBot - dp(4));
  sm.routeRc = Rect(stripRc.left + dp(6), stripRc.bottom - dp(20),
      stripRc.right - dp(6), stripRc.bottom - dp(4));
  return sm;
}

/// Renders a single FL Studio Mixer Insert strip inside `stripRc`.
private void drawMixerStrip(DrawBuf buf, Rect stripRc,
    const(TrackStripState)* trk, int displayIdx,
    bool isMaster, bool isSelected, const ref FlPalette pal, FontRef numFnt,
    FontRef lblFnt, FontRef smallFnt) {
  const uint bg = isSelected ? pal.bgControl : ((displayIdx % 2 == 1) || isMaster ?
      pal.bgPanelAlt : pal.bgPanel);
  drawBeveledTrackCard(buf, stripRc, bg, pal.bgToolbarWell, 3.0f, pal.retroBevel);
  if (isSelected) {
    buf.fillRect(Rect(stripRc.left, stripRc.top, stripRc.right - dp(3), stripRc
        .top + dp(2)), pal.accentOrange);
  }

  const uint trkCol = trk ? trk.color : pal.clipPattern;
  buf.fillRect(Rect(stripRc.left + dp(2), stripRc.top + dp(2),
      stripRc.right - dp(2), stripRc.top + dp(6)), trkCol);

  const string label = trk ? trk.name : (isMaster ? "Master" : format("Ins %d", displayIdx));
  const string numStr = isMaster ? "M" : format("%d", displayIdx);
  drawVCenteredText(buf, numFnt, stripRc.left + dp(5), Rect(stripRc.left,
      stripRc.top + dp(7), stripRc.right, stripRc.top + dp(21)),
      toUTF32(numStr), isSelected ? pal.accentOrange : pal.fgMuted);
  if (trk && trk.isFrozen) {
    Rect frzInd = Rect(stripRc.right - dp(26), stripRc.top + dp(8),
        stripRc.right - dp(4), stripRc.top + dp(19));
    drawThemeCard(buf, frzInd, (pal.accentCyan & 0x00FFFFFF) | 0x40000000,
        pal.accentCyan, pal, 1.5f, false);
    drawCenteredText(buf, smallFnt, frzInd, "FRZ"d, pal.accentCyan);
  }
  drawVCenteredText(buf, lblFnt, stripRc.left + dp(4), Rect(stripRc.left,
      stripRc.top + dp(21), stripRc.right, stripRc.top + dp(35)),
      toUTF32(truncateLabel(label, 8)), pal.fgText);

  const bool muted = trk ? trk.muted : false;
  const bool soloed = trk ? trk.soloed : false;
  const bool armed = trk ? trk.recordArmed : false;
  const sm = computeStripMetrics(stripRc);

  // Mute LED, Solo LED & Record Arm LED
  drawThemeCard(buf, sm.muteRc, muted ? pal.ledOff : pal.accentGreen,
      COLOR_TRANSPARENT, pal, 1.5f, false);
  drawThemeCard(buf, sm.soloRc, soloed ? pal.accentAmber : pal.bgControl,
      COLOR_TRANSPARENT, pal, 1.5f, soloed && pal.retroBevel);
  drawCenteredText(buf, smallFnt, sm.soloRc, "S"d, soloed ? pal.bgLcd : pal
      .fgMuted);
  drawThemeCard(buf, sm.armRc, armed ? pal.accentRed : pal.bgControl,
      COLOR_TRANSPARENT, pal, 1.5f, armed && pal.retroBevel);
  drawCenteredText(buf, smallFnt, sm.armRc, "R"d, armed ? pal.bgLcd : pal.fgMuted);

  // Pan knob (left) & Stereo Separation knob (right)
  const float pan = trk ? trk.pan : 0.0f;
  const float sep = trk ? trk.stereoSep : 0.0f;
  drawRotaryKnob(buf, sm.panX, sm.knobY, dp(9), (pan + 1.0f) * 0.5f, pal.bgLcd,
      pal.accentCyan, pal.bgControl, pal.borderSubtle, true);
  drawRotaryKnob(buf, sm.sepX, sm.knobY, dp(9), (sep + 1.0f) * 0.5f, pal.bgLcd,
      pal.accentPurple, pal.bgControl, pal.borderSubtle, true);

  // Fader groove (left) & Stereo Meter (right)
  if (sm.faderBot - sm.faderTop > dp(36)) {
    const float pL = trk ? trk.peakL : 0.0f;
    const float pR = trk ? trk.peakR : 0.0f;
    drawLevelMeter(buf, sm.meterRc, pL, pR, pal, 16);

    drawThemeCard(buf, sm.grooveRc, pal.bgLcd, COLOR_TRANSPARENT, pal, 1.5f, true);

    const int capH = dp(16);
    const int capHalf = dp(8);
    const int trackTravel = sm.grooveRc.height - capH;
    // Subtle FL Studio dB scale ticks along fader track (unity 0 dB at 0.80 highlighted)
    static immutable float[5] TICK_POS = [0.95f, 0.80f, 0.60f, 0.40f, 0.20f];
    foreach (ti, normT; TICK_POS) {
      const int ty = sm.grooveRc.bottom - capHalf - cast(int)(normT * trackTravel);
      const bool isUnity = (ti == 1);
      const int tSpan = isUnity ? dp(10) : dp(7);
      const uint tickCol = isUnity ? pal.fgMuted : pal.borderSubtle;
      buf.fillRect(Rect(sm.grooveRc.left - tSpan, ty, sm.grooveRc.left - dp(1), ty + dp(
          1)), tickCol);
      buf.fillRect(Rect(sm.grooveRc.right + dp(1), ty, sm.grooveRc.right + tSpan, ty + dp(
          1)), tickCol);
    }

    float vol = linearToFlFader(trk ? trk.volume : 1.0f);
    if (vol < 0.0f)
      vol = 0.0f;
    if (vol > 1.0f)
      vol = 1.0f;
    const int capY = sm.grooveRc.bottom - cast(int)(vol * trackTravel) - capH;
    Rect capRc = Rect(stripRc.left + dp(10), capY, stripRc.left + dp(30), capY + capH);
    const uint capBase = 0x008A94A3;
    drawThemeCard(buf, capRc, capBase, pal.borderStrong, pal, 2.0f, false);
    if (capRc.height >= dp(8)) {
      buf.fillRect(Rect(capRc.left + dp(2), capRc.top + dp(1),
          capRc.right - dp(2), capRc.top + dp(3)), adjustColorBrightness(capBase, 22));
      buf.fillRect(Rect(capRc.left + dp(2), capRc.middley - dp(1),
          capRc.right - dp(2), capRc.middley + dp(2)), pal.bgLcd);
      buf.fillRect(Rect(capRc.left + dp(3), capRc.middley,
          capRc.right - dp(3), capRc.middley + dp(1)), isSelected ? pal
          .accentOrange : pal.fgText);
      buf.fillRect(Rect(capRc.left + dp(2), capRc.bottom - dp(3),
          capRc.right - dp(2), capRc.bottom - dp(1)), adjustColorBrightness(capBase,
          -20));
    }
  }

  // Bottom routing badge + subtle active status dot
  drawThemeCard(buf, sm.routeRc, pal.bgLcd, COLOR_TRANSPARENT, pal, 1.5f, true);
  drawFilledCircle(buf, sm.routeRc.left + dpf(7.5f),
      cast(float)sm.routeRc.middley + 0.5f, dpf(2.2f), isMaster ? pal.accentCyan : pal
        .accentOrange);
  dstring routeLbl = isMaster ? "OUT"d : ((trk && trk.routedTo > 0) ?
      to!dstring(format("-> %d", trk.routedTo)) : "-> M"d);
  drawCenteredText(buf, smallFnt, sm.routeRc, routeLbl, pal.accentOrange);
}

/// Renders the complete FL Studio 2026 Mixer (Current, Master, Insert Strips, 10-Slot FX Rack, 3-Band EQ).
void drawMixerCanvas(DrawBuf buf, Rect rc, const(TransportModel)* model,
    FontRef fnt = FontRef.init, int scrollInsert = 0) {
  const pal = model ? model.palette() : getFlPalette();
  auto aaGuard = ScopedRetroAntialias(pal.retroBevel);
  buf.fillRect(rc, pal.bgWindow);
  if (rc.width < dp(260) || rc.height < dp(140))
    return;

  const m = computeMixerMetrics(rc, model);
  FontRef hdrFnt = getDawFont(11, fnt, FontWeight.Normal);
  FontRef lblFnt = getDawFont(10, fnt, FontWeight.Normal);
  FontRef smallFnt = getDawFont(10, fnt, FontWeight.Normal);

  // 1. Top Mixer Toolbar
  Rect tbRc = Rect(rc.left, rc.top, rc.right, rc.top + m.toolbarH);
  buf.fillRect(tbRc, pal.bgPanelAlt);
  buf.fillRect(Rect(tbRc.left, tbRc.bottom - dp(1), tbRc.right, tbRc.bottom), pal
      .borderStrong);

  const int selIns = model ? model.selectedMixerInsert : 1;
  string selName = format("Insert %d", selIns);
  if (model) {
    foreach (const ref t; model.tracks) {
      if (t.index == selIns) {
        selName = (selIns == 0) ? "Master" : format("Insert %d: %s", selIns, t
            .name);
        break;
      }
    }
  }
  drawVCenteredText(buf, hdrFnt, tbRc.left + dp(10), tbRc,
      toUTF32("MIXER  |  " ~ selName), pal.accentOrange);

  // Unified flush scroll (< >) + FX Rack toggle strip
  const bool showFx = model ? model.showMixerFxRack : true;
  Rect mxToolStrip = Rect(m.scrLeftRc.left, m.scrLeftRc.top,
      m.fxToggleRc.right, m.fxToggleRc.bottom);
  drawThemeCard(buf, mxToolStrip, pal.bgControl, COLOR_TRANSPARENT, pal, 1.5f, false);
  drawDawIcon(buf, Rect(m.scrLeftRc.left + dp(4), m.scrLeftRc.top + dp(2),
      m.scrLeftRc.right - dp(4), m.scrLeftRc.bottom - dp(2)), DawIcon
      .CHEVRON_LEFT, pal.fgText);
  drawDawIcon(buf, Rect(m.scrRightRc.left + dp(4), m.scrRightRc.top + dp(2),
      m.scrRightRc.right - dp(4), m.scrRightRc.bottom - dp(2)), DawIcon
      .CHEVRON_RIGHT, pal.fgText);
  if (showFx) {
    drawThemeCard(buf, m.fxToggleRc, pal.accentOrange, COLOR_TRANSPARENT,
        pal, 1.5f, pal.retroBevel);
  }
  Rect fxIconRc = Rect(m.fxToggleRc.left + dp(4), m.fxToggleRc.top + dp(2),
      m.fxToggleRc.left + dp(20), m.fxToggleRc.bottom - dp(2));
  // Global Modifiers drawer toggle button in Mixer toolbar
  const bool showMods = model && model.showGlobalModDrawer;
  drawThemeCard(buf, m.modsToggleRc, showMods ? pal.accentCyan : pal.bgControl,
      COLOR_TRANSPARENT, pal, 1.5f, showMods && pal.retroBevel);
  drawCenteredText(buf, smallFnt, m.modsToggleRc, "MODS"d, showMods ? pal.bgLcd : pal
      .fgText);

  drawDawIcon(buf, fxIconRc, DawIcon.FX_RACK, showFx ? pal.bgLcd : pal.fgText);
  drawVCenteredText(buf, smallFnt, fxIconRc.right + dp(3), m.fxToggleRc,
      "RACK"d, showFx ? pal.bgLcd : pal.fgText);

  // Find selected insert pointer & master pointer
  const(TrackStripState)* masterTrk = null;
  const(TrackStripState)* selTrk = null;
  size_t[] insTrackIndices;
  if (model) {
    foreach (idx, const ref t; model.tracks) {
      if (t.index == 0)
        masterTrk = &t;
      else
        insTrackIndices ~= idx;
      if (t.index == selIns)
        selTrk = &t;
    }
    if (selTrk is null)
      selTrk = masterTrk;
  }

  // 2. Left Docked "C" (Current) big meter + "M" (Master) strip
  drawCard(buf, m.curRc, pal.bgPanelAlt, pal.borderSubtle, 2.0f);
  drawCenteredText(buf, hdrFnt, Rect(m.curRc.left, m.curRc.top + dp(4),
      m.curRc.right, m.curRc.top + dp(22)), "C"d, pal.accentOrange);
  if (m.curRc.height > dp(60)) {
    const int lufsH = m.curRc.height > dp(120) ? dp(32) : 0;
    drawLevelMeter(buf, Rect(m.curRc.left + dp(8), m.curRc.top + dp(28),
        m.curRc.right - dp(8), m.curRc.bottom - dp(10) - lufsH), selTrk ?
        selTrk.peakL : 0.0f, selTrk ? selTrk.peakR : 0.0f, pal, 24);
    if (lufsH > 0) {
      Rect lcdRc = Rect(m.curRc.left + dp(3), m.curRc.bottom - lufsH - dp(4),
          m.curRc.right - dp(3), m.curRc.bottom - dp(4));
      drawThemeCard(buf, lcdRc, pal.bgLcd, pal.borderSubtle, pal, 1.5f, false);
      const float lufsS = model ? model.masterLufsS : -70.0f;
      const float tpDb = model ? model.masterTruePeakDb : -96.0f;
      dstring luStr = (lufsS <= -69.5f) ? "--.-"d : to!dstring(format("%.1f", lufsS));
      dstring tpStr = (tpDb <= -95.0f) ? "TP --"d : to!dstring(format("%.1f", tpDb));
      const uint luCol = (lufsS > -8.0f) ? pal.accentOrange : (lufsS > -16.0f ?
          pal.accentGreen : pal.accentCyan);
      const uint tpCol = (tpDb > -0.3f) ? pal.accentRed : pal.fgDim;
      FontRef tinyF = getDawFont(8, fnt, FontWeight.Bold);
      drawCenteredText(buf, tinyF, Rect(lcdRc.left, lcdRc.top + dp(2),
          lcdRc.right, lcdRc.top + dp(15)), luStr, luCol);
      drawCenteredText(buf, tinyF, Rect(lcdRc.left, lcdRc.top + dp(15),
          lcdRc.right, lcdRc.bottom - dp(2)), tpStr, tpCol);
    }
  }

  drawMixerStrip(buf, m.masterRc, masterTrk, 0, true, selIns == 0, pal, hdrFnt, lblFnt,
      smallFnt);

  // Dock divider
  const int divX = m.masterRc.right + dp(4);
  buf.fillRect(Rect(divX, m.bodyTop, divX + dp(2), m.bodyBot), pal.borderSubtle);

  // 3. Insert Strips (scrolled starting from scrollInsert)
  const int insCount = (insTrackIndices.length > 0) ? cast(int)insTrackIndices
    .length : 8;
  int startIns = scrollInsert < 0 ? 0 : scrollInsert;
  if (startIns >= insCount)
    startIns = insCount > 0 ? insCount - 1 : 0;
  int visCol = 0;
  for (int i = startIns; i < insCount; ++i, ++visCol) {
    const int x0 = m.insStartX + visCol * (m.stripW + m.stripGap);
    const int x1 = x0 + m.stripW;
    if (x1 > m.stripsRight - dp(2))
      break;
    const(TrackStripState)* tPtr = (model && i < cast(int)insTrackIndices.length) ? &model
      .tracks[insTrackIndices[i]] : null;
    const int tIdx = tPtr ? tPtr.index : (i + 1);
    drawMixerStrip(buf, Rect(x0, m.bodyTop, x1, m.bodyBot), tPtr, tIdx, false,
        selIns == tIdx, pal, hdrFnt, lblFnt, smallFnt);
  }

  // 4. Right Docked 10-Slot FX Rack + 3-Band EQ
  if (m.showFx) {
    Rect fxRc = m.fxRc;
    drawThemeCard(buf, fxRc, pal.bgPanelAlt, pal.borderSubtle, pal, 2.0f, false);
    drawVCenteredText(buf, hdrFnt, fxRc.left + dp(8), Rect(fxRc.left,
        fxRc.top + dp(2), fxRc.right, fxRc.top + dp(24)),
        toUTF32(format("FX SLOTS - %s",
          truncateLabel(selTrk ? selTrk.name : "Insert", 12))), pal.accentOrange);

    if (m.slotH >= dp(14)) {
      foreach (s; 0 .. FX_SLOT_COUNT) {
        const int sy0 = m.slotsTop + s * m.slotH;
        const int sy1 = sy0 + m.slotH - dp(2);
        Rect sRc = Rect(fxRc.left + dp(6), sy0, fxRc.right - dp(6), sy1);

        const(PluginSlotState)* plug = null;
        if (selTrk) {
          foreach (const ref p; selTrk.plugins) {
            if (p.pluginIndex == s) {
              plug = &p;
              break;
            }
          }
        }
        const bool hasPlug = plug !is null;
        const bool selSlot = model && model.selectedFxSlot == s;
        drawThemeCard(buf, sRc, hasPlug ? pal.bgControl : pal.bgLcd, selSlot ?
            pal.borderAccent : COLOR_TRANSPARENT, pal, 1.5f, !hasPlug);

        // Slot index & name
        const string sLbl = hasPlug ? format("%d  %s", s + 1, truncateLabel(plug
            .name, 14)) : format("%d  (empty)", s + 1);
        drawVCenteredText(buf, lblFnt, sRc.left + dp(6), sRc, toUTF32(sLbl),
            hasPlug ? pal.fgText : pal.fgDim);

        // Mix knob & Enable LED on right of slot
        if (hasPlug) {
          drawRotaryKnob(buf, sRc.right - dp(28), sRc.middley, dp(6), plug.mix,
              pal.bgLcd, pal.accentCyan, pal.bgPanel, pal.borderSubtle);
          Rect enLed = Rect(sRc.right - dp(14), sRc.top + dp(4),
              sRc.right - dp(4), sRc.bottom - dp(4));
          drawCard(buf, enLed, plug.enabled ? pal.accentGreen : pal.ledOff, COLOR_TRANSPARENT,
              1.5f);
        }
      }
    }

    // 3-Band Insert EQ Panel at bottom of FX Rack
    if (fxRc.height > dp(150)) {
      Rect eqRc = Rect(fxRc.left + dp(6), fxRc.bottom - m.eqH,
          fxRc.right - dp(6), fxRc.bottom - dp(6));
      drawThemeCard(buf, eqRc, pal.bgLcd, pal.borderSubtle, pal, 2.0f, true);
      const float low = selTrk ? selTrk.eqLow : 0.5f;
      const float mid = selTrk ? selTrk.eqMid : 0.5f;
      const float high = selTrk ? selTrk.eqHigh : 0.5f;

      // Smooth cosine-interpolated Parametric 3-Band EQ curve + translucent area fill
      const int cy = eqRc.top + dp(25);
      const float ampPx = dpf(24.0f);
      const float xL = eqRc.left + dpf(10.0f);
      const float xM = cast(float)eqRc.middlex;
      const float xH = eqRc.right - dpf(10.0f);
      const float yL = cy + (0.5f - low) * ampPx;
      const float yM = cy + (0.5f - mid) * ampPx;
      const float yH = cy + (0.5f - high) * ampPx;

      // Subtle +/- dB and center grid lines
      const uint gridCol = (pal.borderSubtle & 0x00FFFFFF) | 0x80000000;
      buf.fillRect(Rect(eqRc.left + dp(6), cy - dp(12), eqRc.right - dp(6), cy - dp(
          11)), gridCol);
      buf.fillRect(Rect(eqRc.left + dp(6), cy + dp(12), eqRc.right - dp(6), cy + dp(
          13)), gridCol);
      buf.fillRect(Rect(eqRc.left + dp(6), cy, eqRc.right - dp(6), cy + dp(1)), pal
          .borderSubtle);
      buf.fillRect(Rect(eqRc.middlex, eqRc.top + dp(6), eqRc.middlex + dp(1), cy + dp(
          16)), gridCol);

      enum int EQ_STEPS = 24;
      float evalEqY(float tNorm) {
        if (tNorm <= 0.5f) {
          const float u = tNorm * 2.0f;
          const float ease = 0.5f - 0.5f * cosf(u * 3.14159265f);
          return yL + (yM - yL) * ease;
        }
        const float u = (tNorm - 0.5f) * 2.0f;
        const float ease = 0.5f - 0.5f * cosf(u * 3.14159265f);
        return yM + (yH - yM) * ease;
      }

      float prevEx = xL;
      float prevEy = evalEqY(0.0f);
      foreach (s; 1 .. EQ_STEPS + 1) {
        const float tNorm = cast(float)s / cast(float)EQ_STEPS;
        const float ex = xL + tNorm * (xH - xL);
        const float ey = evalEqY(tNorm);
        const uint segCol = (tNorm <= 0.38f) ? pal.accentCyan : (tNorm <= 0.66f ?
            pal.accentGreen : pal.accentOrange);
        const uint areaCol = (segCol & 0x00FFFFFF) | 0xC6000000;
        const int ix0 = cast(int)prevEx;
        const int ix1 = cast(int)(ex + 0.5f);
        const int iyMid = cast(int)((prevEy + ey) * 0.5f + 0.5f);
        if (ix1 > ix0) {
          const int fTop = iyMid < cy ? iyMid : cy;
          const int fBot = iyMid > cy ? iyMid : cy + 1;
          if (fBot > fTop) {
            buf.fillRect(Rect(ix0, fTop, ix1, fBot), areaCol);
          }
        }
        drawThickLine(buf, prevEx, prevEy, ex, ey, dpf(1.8f), segCol);
        prevEx = ex;
        prevEy = ey;
      }
      drawFilledCircle(buf, xL, yL, dpf(2.8f), pal.accentCyan, pal.bgLcd);
      drawFilledCircle(buf, xM, yM, dpf(2.8f), pal.accentGreen, pal.bgLcd);
      drawFilledCircle(buf, xH, yH, dpf(2.8f), pal.accentOrange, pal.bgLcd);

      // Low / Mid / High rotary knobs
      drawRotaryKnob(buf, eqRc.left + dp(34), eqRc.bottom - dp(20), dp(10),
          low, pal.bgPanelAlt, pal.accentCyan, pal.bgControl, pal.borderSubtle, true);
      drawRotaryKnob(buf, eqRc.middlex, eqRc.bottom - dp(20), dp(10), mid,
          pal.bgPanelAlt, pal.accentGreen, pal.bgControl, pal.borderSubtle, true);
      drawRotaryKnob(buf, eqRc.right - dp(34), eqRc.bottom - dp(20), dp(10),
          high, pal.bgPanelAlt, pal.accentOrange, pal.bgControl, pal.borderSubtle,
          true);
    }
  }

  // 5. Collapsible Global Modifiers Drawer along bottom of Mixer
  if (m.modDrawerH > 0 && model) {
    Rect dRc = m.modDrawerRc;
    drawThemeCard(buf, dRc, pal.bgPanelAlt, pal.borderStrong, pal, 2.0f, false);
    drawVCenteredText(buf, hdrFnt, dRc.left + dp(8), Rect(dRc.left,
        dRc.top + dp(2), dRc.left + dp(120), dRc.top + dp(20)), "GLOBAL MODIFIERS"d,
        pal.accentCyan);
    static immutable string[5] ADD_LBLS = [
      "+LFO", "+ENV", "+STEP", "+RND", "+MAC"
    ];
    foreach (i; 0 .. 5) {
      drawThemeCard(buf, m.modAddBtns[i], pal.bgControl, COLOR_TRANSPARENT, pal, 1.5f,
          false);
      drawCenteredText(buf, smallFnt, m.modAddBtns[i], toUTF32(ADD_LBLS[i]),
          i == 4 ? pal.accentCyan : pal.accentOrange);
    }

    static immutable string[5] TYPE_TAGS = ["LFO", "ENV", "STEP", "RND", "MAC"];
    const int cardW = dp(138);
    const int cardGap = dp(4);
    const int cardTop = dRc.top + dp(23);
    const int cardBot = dRc.bottom - dp(4);
    foreach (mi, const ref gm; model.globalModifiers) {
      const int cx0 = dRc.left + dp(6) + cast(int)mi * (cardW + cardGap);
      if (cx0 + cardW > dRc.right - dp(4))
        break;
      Rect cRc = Rect(cx0, cardTop, cx0 + cardW, cardBot);
      const uint cardBorder = gm.enabled ? (gm.type == 4 ? pal.accentAmber
          : pal.accentCyan) : pal.borderSubtle;
      drawThemeCard(buf, cRc, pal.bgControl, cardBorder, pal, 1.5f, false);
      const string tag = (gm.type >= 0 && gm.type < 5) ? TYPE_TAGS[gm.type] : "MOD";
      drawVCenteredText(buf, smallFnt, cRc.left + dp(5), Rect(cRc.left,
          cRc.top + dp(2), cRc.right - dp(20), cRc.top + dp(18)),
          toUTF32(format("[%s] %s",
            tag, truncateLabel(gm.name, 9))), pal.fgText);
      Rect remRc = Rect(cRc.right - dp(16), cRc.top + dp(2), cRc.right - dp(2), cRc
          .top + dp(16));
      drawThemeCard(buf, remRc, pal.bgLcd, COLOR_TRANSPARENT, pal, 1.0f, false);
      drawCenteredText(buf, smallFnt, remRc, "X"d, pal.accentRed);

      const string dstTxt = gm.destinations.length > 0 ?
        format("-> T%d:P%d (%d)", gm.destinations[0].trackIndex,
            gm.destinations[0].paramId, gm.destinations.length) : "Unassigned";
      if (gm.type == 4) {
        // Macro Knob card: rotary knob + % value + destination summary
        const int kCx = cRc.left + dp(18);
        const int kCy = cRc.top + dp(30);
        drawRotaryKnob(buf, kCx, kCy, dp(10), gm.macroValue, pal.bgLcd,
            pal.accentAmber, pal.bgControl, pal.borderStrong, false);
        drawVCenteredText(buf, smallFnt, cRc.left + dp(34),
            Rect(cRc.left + dp(34), cRc.top + dp(19), cRc.right - dp(4), cRc.top + dp(
              38)), toUTF32(format("%d%% %s",
              cast(int)(gm.macroValue * 100.0f + 0.5f),
              truncateLabel(dstTxt, 11))), pal.accentAmber);
      } else {
        drawVCenteredText(buf, smallFnt, cRc.left + dp(5), Rect(cRc.left,
            cRc.top + dp(19), cRc.right - dp(4), cRc.top + dp(35)),
            toUTF32(format("%.1fHz  %s", gm.rateHz, dstTxt)), pal.fgMuted);
      }

      Rect rMinus = Rect(cRc.left + dp(4), cRc.bottom - dp(18),
          cRc.left + dp(34), cRc.bottom - dp(3));
      Rect rPlus = Rect(cRc.left + dp(38), cRc.bottom - dp(18),
          cRc.left + dp(68), cRc.bottom - dp(3));
      Rect dstBtn = Rect(cRc.left + dp(74), cRc.bottom - dp(18),
          cRc.right - dp(4), cRc.bottom - dp(3));
      drawThemeCard(buf, rMinus, pal.bgLcd, COLOR_TRANSPARENT, pal, 1.0f, false);
      drawCenteredText(buf, smallFnt, rMinus, gm.type == 4 ? "-10"d : "-Hz"d, pal
          .fgText);
      drawThemeCard(buf, rPlus, pal.bgLcd, COLOR_TRANSPARENT, pal, 1.0f, false);
      drawCenteredText(buf, smallFnt, rPlus, gm.type == 4 ? "+10"d : "+Hz"d, pal
          .fgText);
      drawThemeCard(buf, dstBtn, pal.accentOrange, COLOR_TRANSPARENT, pal, 1.0f, false);
      drawCenteredText(buf, smallFnt, dstBtn, "+DST"d, pal.bgLcd);
    }
  }
}

/// Interactive FL Studio 2026 Mixer Widget (Faders, Pan/Stereo Sep Knobs, M/S, 10-Slot FX Rack, 3-Band EQ).
class MixerCanvasWidget : Widget {
  private TransportModel* model_;

  private enum DragMode {
    NONE,
    FADER,
    PAN,
    STEREO_SEP,
    EQ_LOW,
    EQ_MID,
    EQ_HIGH,
    FX_MIX
  }

  private DragMode dragMode_ = DragMode.NONE;
  private int dragTrackIdx_ = 0;
  private int dragSlotIdx_ = 0;
  private int dragStartY_ = 0;
  private float dragStartVal_ = 0.0f;
  int scrollInsert = 0;

  void delegate(int trackIdx, float volume) onVolumeChange;
  void delegate(int trackIdx, float pan) onPanChange;
  void delegate(int trackIdx, bool muted) onMuteToggle;
  void delegate(int trackIdx, bool soloed) onSoloToggle;
  void delegate(int trackIdx, bool armed) onArmToggle;
  void delegate(int trackIdx, int slotIdx, bool enabled) onFxBypass;
  void delegate(int trackIdx, int slotIdx, string uri) onLoadFxSlot;
  void delegate(int trackIdx, int slotIdx) onPromptLoadFx;
  void delegate(int trackIdx, int slotIdx) onRemoveFxSlot;
  void delegate(int trackIdx, int slotIdx) onOpenFxPlugin;
  void delegate(int trackIdx, float low, float mid, float high) onEqChange;
  void delegate(int trackIdx, float stereoSep) onStereoSepChange;
  void delegate(int trackIdx, int slotIdx, float mix) onFxMixChange;
  void delegate(int trackIdx, int outputTrackIdx) onRouteChange;
  void delegate(string name, int modType, float rateHz) onAddGlobalModifier;
  void delegate(ulong modifierId) onRemoveGlobalModifier;
  void delegate(ulong modifierId, int modType, float rateHz, bool syncToTempo, float macroValue) onConfigureGlobalModifier;
  void delegate(ulong modifierId, int trackIdx, int pluginIdx, uint paramId, float depth) onAssignGlobalModifierDest;

  this(string id, TransportModel* model) {
    super(id);
    model_ = model;
    layoutWidth = FILL_PARENT;
    layoutHeight = FILL_PARENT;
  }

  override void onDraw(DrawBuf buf) {
    if (visibility != Visibility.Visible)
      return;
    drawMixerCanvas(buf, _pos, model_, safeWidgetFont(this), scrollInsert);
  }

  private size_t[] collectInsertIndices() const @safe {
    size_t[] insTrackIndices;
    if (!model_)
      return insTrackIndices;
    foreach (idx, const ref t; model_.tracks) {
      if (t.index != 0)
        insTrackIndices ~= idx;
    }
    return insTrackIndices;
  }

  override bool onMouseEvent(MouseEvent event) {
    if (event.action == MouseAction.FocusOut) {
      return dragMode_ != DragMode.NONE;
    }
    if (!model_)
      return super.onMouseEvent(event);

    const m = computeMixerMetrics(_pos, model_);
    const auto insTrackIndices = collectInsertIndices();
    const int insCount = (insTrackIndices.length > 0) ? cast(int)insTrackIndices
      .length : 8;

    if (event.action == MouseAction.Wheel) {
      scrollInsert -= (event.wheelDelta > 0) ? 1 : -1;
      if (scrollInsert < 0)
        scrollInsert = 0;
      if (scrollInsert >= insCount)
        scrollInsert = insCount > 0 ? insCount - 1 : 0;
      invalidate();
      return true;
    }

    if (event.action == MouseAction.ButtonDown) {
      activateParentWindow(this);

      // 1. Toolbar scroll (< >), MODS drawer toggle & FX Rack toggle
      if (event.y >= _pos.top && event.y < _pos.top + m.toolbarH) {
        if (m.modsToggleRc.isPointInside(event.x, event.y)) {
          model_.showGlobalModDrawer = !model_.showGlobalModDrawer;
          invalidate();
        } else if (m.scrLeftRc.isPointInside(event.x, event.y)) {
          if (scrollInsert > 0)
            scrollInsert--;
          invalidate();
        } else if (m.scrRightRc.isPointInside(event.x, event.y)) {
          if (scrollInsert + 1 < insCount)
            scrollInsert++;
          invalidate();
        } else if (m.fxToggleRc.isPointInside(event.x, event.y)) {
          model_.showMixerFxRack = !model_.showMixerFxRack;
          invalidate();
        }
        return true;
      }

      // 1b. Collapsible Global Modifiers Drawer clicks
      if (m.modDrawerH > 0 && m.modDrawerRc.isPointInside(event.x, event.y)) {
        static immutable string[5] DEF_NAMES = [
          "LFO", "EnvFollow", "StepMod", "RandSmooth", "Macro"
        ];
        foreach (i; 0 .. 5) {
          if (m.modAddBtns[i].isPointInside(event.x, event.y)) {
            const string nm = format("%s %d", DEF_NAMES[i],
                cast(int)model_.globalModifiers.length + 1);
            if (!model_.engineConnected) {
              const ulong nextId = cast(ulong)model_.globalModifiers.length + 1;
              model_.globalModifiers ~= GlobalModifierState(nextId, nm,
                  cast(int)i,
                  true, 0, 1.0f, false, model_.selectedMixerInsert, null, 0.5f);
            }
            if (onAddGlobalModifier !is null)
              onAddGlobalModifier(nm, cast(int)i, 1.0f);
            invalidate();
            return true;
          }
        }
        const int cardW = dp(138);
        const int cardGap = dp(4);
        const int cardTop = m.modDrawerRc.top + dp(23);
        const int cardBot = m.modDrawerRc.bottom - dp(4);
        foreach (mi, ref gm; model_.globalModifiers) {
          const int cx0 = m.modDrawerRc.left + dp(6) + cast(int)mi * (cardW + cardGap);
          Rect cRc = Rect(cx0, cardTop, cx0 + cardW, cardBot);
          if (!cRc.isPointInside(event.x, event.y))
            continue;
          Rect remRc = Rect(cRc.right - dp(16), cRc.top + dp(2), cRc.right - dp(2),
              cRc.top + dp(16));
          Rect rMinus = Rect(cRc.left + dp(4), cRc.bottom - dp(18),
              cRc.left + dp(34), cRc.bottom - dp(3));
          Rect rPlus = Rect(cRc.left + dp(38), cRc.bottom - dp(18),
              cRc.left + dp(68), cRc.bottom - dp(3));
          Rect dstBtn = Rect(cRc.left + dp(74), cRc.bottom - dp(18),
              cRc.right - dp(4), cRc.bottom - dp(3));
          const ulong mid = gm.modifierId;
          if (remRc.isPointInside(event.x, event.y)) {
            if (!model_.engineConnected) {
              model_.globalModifiers = model_.globalModifiers[0 .. mi] ~
                model_.globalModifiers[mi + 1 .. $];
            }
            if (onRemoveGlobalModifier !is null)
              onRemoveGlobalModifier(mid);
          } else if (rMinus.isPointInside(event.x, event.y)) {
            if (gm.type == 4) {
              float nv = gm.macroValue - 0.1f;
              if (nv < 0.0f)
                nv = 0.0f;
              if (!model_.engineConnected)
                gm.macroValue = nv;
              if (onConfigureGlobalModifier !is null)
                onConfigureGlobalModifier(mid, gm.type, gm.rateHz, gm.syncToTempo,
                    nv);
            } else {
              float nr = gm.rateHz * 0.5f;
              if (nr < 0.1f)
                nr = 0.1f;
              if (!model_.engineConnected)
                gm.rateHz = nr;
              if (onConfigureGlobalModifier !is null)
                onConfigureGlobalModifier(mid, gm.type, nr, gm.syncToTempo, gm
                    .macroValue);
            }
          } else if (rPlus.isPointInside(event.x, event.y)) {
            if (gm.type == 4) {
              float nv = gm.macroValue + 0.1f;
              if (nv > 1.0f)
                nv = 1.0f;
              if (!model_.engineConnected)
                gm.macroValue = nv;
              if (onConfigureGlobalModifier !is null)
                onConfigureGlobalModifier(mid, gm.type, gm.rateHz, gm.syncToTempo,
                    nv);
            } else {
              float nr = gm.rateHz * 2.0f;
              if (nr > 20.0f)
                nr = 20.0f;
              if (!model_.engineConnected)
                gm.rateHz = nr;
              if (onConfigureGlobalModifier !is null)
                onConfigureGlobalModifier(mid, gm.type, nr, gm.syncToTempo, gm
                    .macroValue);
            }
          } else if (dstBtn.isPointInside(event.x, event.y)) {
            const int tgtTrk = model_.selectedMixerInsert;
            const int tgtSlot = model_.selectedFxSlot;
            if (!model_.engineConnected) {
              gm.destinations ~= ModDestState(tgtTrk, tgtSlot, 0, 0.25f, true, "Param 0");
            }
            if (onAssignGlobalModifierDest !is null)
              onAssignGlobalModifierDest(mid, tgtTrk, tgtSlot, 0, 0.25f);
          }
          invalidate();
          return true;
        }
        return true;
      }

      // 2. Right FX Rack & 3-Band EQ clicks
      if (m.showFx && event.x >= m.stripsRight + dp(2)) {
        Rect fxRc = m.fxRc;

        // 3-Band EQ knobs
        if (event.y >= fxRc.bottom - m.eqH) {
          const size_t tArr = model_.ensureTrackIndex(model_.selectedMixerInsert);
          auto trk = &model_.tracks[tArr];
          const int midX = fxRc.middlex;
          if (event.x < midX - dp(24)) {
            if (event.button == MouseButton.Right) {
              trk.eqLow = 0.5f;
              if (onEqChange !is null)
                onEqChange(model_.selectedMixerInsert, trk.eqLow, trk.eqMid, trk
                    .eqHigh);
            } else {
              dragMode_ = DragMode.EQ_LOW;
              dragStartVal_ = trk.eqLow;
            }
          } else if (event.x > midX + dp(24)) {
            if (event.button == MouseButton.Right) {
              trk.eqHigh = 0.5f;
              if (onEqChange !is null)
                onEqChange(model_.selectedMixerInsert, trk.eqLow, trk.eqMid, trk
                    .eqHigh);
            } else {
              dragMode_ = DragMode.EQ_HIGH;
              dragStartVal_ = trk.eqHigh;
            }
          } else {
            if (event.button == MouseButton.Right) {
              trk.eqMid = 0.5f;
              if (onEqChange !is null)
                onEqChange(model_.selectedMixerInsert, trk.eqLow, trk.eqMid, trk
                    .eqHigh);
            } else {
              dragMode_ = DragMode.EQ_MID;
              dragStartVal_ = trk.eqMid;
            }
          }
          dragTrackIdx_ = model_.selectedMixerInsert;
          dragStartY_ = event.y;
          invalidate();
          return true;
        }

        // 10 FX Slots
        if (m.slotH >= dp(14) && event.y >= m.slotsTop && event.y < m.slotsBot) {
          const int slotIdx = (event.y - m.slotsTop) / m.slotH;
          if (slotIdx >= 0 && slotIdx < FX_SLOT_COUNT) {
            model_.selectedFxSlot = slotIdx;
            const size_t tArr = model_.ensureTrackIndex(model_
                .selectedMixerInsert);
            auto trk = &model_.tracks[tArr];
            ptrdiff_t plugArrIdx = -1;
            foreach (pi, const ref p; trk.plugins) {
              if (p.pluginIndex == slotIdx) {
                plugArrIdx = cast(ptrdiff_t)pi;
                break;
              }
            }
            if (plugArrIdx >= 0) {
              auto plug = &trk.plugins[plugArrIdx];
              if (event.button == MouseButton.Right) {
                const string rName = plug.name;
                const int removedPlugIdx = plug.pluginIndex;
                if (!model_.engineConnected) {
                  trk.plugins = trk.plugins[0 .. plugArrIdx] ~ trk.plugins[plugArrIdx + 1 .. $];
                  foreach (ref rem; trk.plugins) {
                    if (rem.pluginIndex > removedPlugIdx)
                      rem.pluginIndex -= 1;
                  }
                }
                model_.hintText = format("Removed FX slot %d (%s)", slotIdx + 1, rName);
                if (onRemoveFxSlot !is null)
                  onRemoveFxSlot(model_.selectedMixerInsert, removedPlugIdx);
              } else if (event.x >= fxRc.right - dp(22)) {
                const bool nextEn = !plug.enabled;
                if (!model_.engineConnected)
                  plug.enabled = nextEn;
                model_.hintText = format("%s: %s", plug.name, nextEn ? "Active" : "Bypassed");
                if (onFxBypass !is null)
                  onFxBypass(model_.selectedMixerInsert, slotIdx, nextEn);
              } else if (event.x >= fxRc.right - dp(44)) {
                dragMode_ = DragMode.FX_MIX;
                dragTrackIdx_ = model_.selectedMixerInsert;
                dragSlotIdx_ = slotIdx;
                dragStartY_ = event.y;
                dragStartVal_ = plug.mix;
              } else {
                if (onOpenFxPlugin !is null)
                  onOpenFxPlugin(model_.selectedMixerInsert, slotIdx);
              }
            } else {
              if (onPromptLoadFx !is null) {
                onPromptLoadFx(model_.selectedMixerInsert, slotIdx);
              } else {
                const int appendSlot = cast(int)trk.plugins.length;
                static immutable string[6] QUICK_URIS = [
                  "builtin://eq", "builtin://compressor", "builtin://reverb",
                  "builtin://delay", "builtin://hott", "builtin://limiter"
                ];
                static immutable string[6] QUICK_NAMES = [
                  "Parametric EQ", "Compressor", "Stereo Reverb",
                  "Ping-Pong Delay", "HOTT Multiband", "Fruity Limiter"
                ];
                const size_t q = slotIdx % QUICK_URIS.length;
                auto newPlug = TransportModel.makeDefaultPluginSlot(
                    QUICK_NAMES[q], QUICK_URIS[q], false, appendSlot);
                trk.plugins ~= newPlug;
                if (onLoadFxSlot !is null)
                  onLoadFxSlot(model_.selectedMixerInsert, appendSlot, QUICK_URIS[q]);
                if (onOpenFxPlugin !is null)
                  onOpenFxPlugin(model_.selectedMixerInsert, appendSlot);
              }
            }
            invalidate();
          }
          return true;
        }
        return true;
      }

      // 3. Master & Insert Strips hit-test
      bool handleStripClick(Rect stripRc, int trackIdx) {
        if (!stripRc.isPointInside(event.x, event.y))
          return false;
        model_.selectedMixerInsert = trackIdx;
        const size_t arrIdx = model_.ensureTrackIndex(trackIdx);
        auto trk = &model_.tracks[arrIdx];
        const sm = computeStripMetrics(stripRc);

        if (sm.muteRc.isPointInside(event.x, event.y)) {
          const bool nextMute = !trk.muted;
          if (!model_.engineConnected)
            trk.muted = nextMute;
          if (onMuteToggle !is null)
            onMuteToggle(trackIdx, nextMute);
          invalidate();
          return true;
        }
        if (sm.soloRc.isPointInside(event.x, event.y)) {
          const bool nextSolo = !trk.soloed;
          if (!model_.engineConnected)
            trk.soloed = nextSolo;
          if (onSoloToggle !is null)
            onSoloToggle(trackIdx, nextSolo);
          invalidate();
          return true;
        }
        if (sm.armRc.isPointInside(event.x, event.y)) {
          const bool nextArm = !trk.recordArmed;
          if (!model_.engineConnected)
            trk.recordArmed = nextArm;
          if (onArmToggle !is null)
            onArmToggle(trackIdx, nextArm);
          invalidate();
          return true;
        }

        // Bottom routing badge click: cycle output bus (Master 0 <-> Inserts)
        if (sm.routeRc.isPointInside(event.x, event.y)) {
          if (trackIdx > 0) {
            if (event.button == MouseButton.Right) {
              trk.routedTo = 0;
            } else {
              int[] targets = [0];
              foreach (const ref candidate; model_.tracks) {
                if (candidate.index > 0 && candidate.index != trackIdx) {
                  targets ~= candidate.index;
                }
              }
              size_t curPos = 0;
              foreach (ti, val; targets) {
                if (val == trk.routedTo) {
                  curPos = ti;
                  break;
                }
              }
              trk.routedTo = targets[(curPos + 1) % targets.length];
            }
            model_.hintText = (trk.routedTo == 0) ? format("%s routed -> Master",
                trk.name) : format("%s routed -> Insert %d",
                trk.name, trk.routedTo);
            if (onRouteChange !is null)
              onRouteChange(trackIdx, trk.routedTo);
          }
          invalidate();
          return true;
        }

        // Pan / Stereo Separation knobs
        if (event.y >= sm.knobBandTop && event.y <= sm.knobBandBot) {
          dragTrackIdx_ = trackIdx;
          dragStartY_ = event.y;
          if (event.x < stripRc.middlex) {
            if (event.button == MouseButton.Right) {
              trk.pan = 0.0f;
              model_.hintText = format("%s Pan: Center", trk.name);
              if (onPanChange !is null)
                onPanChange(trackIdx, 0.0f);
            } else {
              dragMode_ = DragMode.PAN;
              dragStartVal_ = trk.pan;
            }
          } else {
            if (event.button == MouseButton.Right) {
              trk.stereoSep = 0.0f;
              model_.hintText = format("%s Stereo Sep: 0%%", trk.name);
              if (onStereoSepChange !is null)
                onStereoSepChange(trackIdx, 0.0f);
            } else {
              dragMode_ = DragMode.STEREO_SEP;
              dragStartVal_ = trk.stereoSep;
            }
          }
          invalidate();
          return true;
        }

        // Fader groove region
        if (event.y >= sm.faderTop && event.y <= sm.faderBot && event.x < stripRc
            .right - dp(22)) {
          if (event.button == MouseButton.Right) {
            trk.volume = 1.0f;
            model_.hintText = format("%s Fader: 0.0 dB (Unity)", trk.name);
            if (onVolumeChange !is null)
              onVolumeChange(trackIdx, trk.volume);
          } else {
            dragMode_ = DragMode.FADER;
            dragTrackIdx_ = trackIdx;
            updateFaderFromY(trackIdx, event.y, sm.grooveRc.top, sm.grooveRc
                .bottom);
          }
          invalidate();
          return true;
        }
        invalidate();
        return true;
      }

      if (handleStripClick(m.masterRc, 0))
        return true;

      int startIns = scrollInsert < 0 ? 0 : scrollInsert;
      if (startIns >= insCount)
        startIns = insCount > 0 ? insCount - 1 : 0;
      int visCol = 0;
      for (int i = startIns; i < insCount; ++i, ++visCol) {
        const int x0 = m.insStartX + visCol * (m.stripW + m.stripGap);
        const int x1 = x0 + m.stripW;
        if (x1 > m.stripsRight - dp(2))
          break;
        const int tIdx = (i < cast(int)insTrackIndices.length) ? model_
          .tracks[insTrackIndices[i]].index : (i + 1);
        if (handleStripClick(Rect(x0, m.bodyTop, x1, m.bodyBot), tIdx))
          return true;
      }
      return true;
    }

    if (event.action == MouseAction.Move && dragMode_ != DragMode.NONE) {
      const float delta = cast(float)(dragStartY_ - event.y) / dpf(90.0f);
      const size_t arrIdx = model_.ensureTrackIndex(dragTrackIdx_);
      auto trk = &model_.tracks[arrIdx];
      const sm = computeStripMetrics(m.masterRc);

      final switch (dragMode_) {
      case DragMode.NONE:
        break;
      case DragMode.FADER:
        updateFaderFromY(dragTrackIdx_, event.y,
            sm.grooveRc.top, sm.grooveRc.bottom);
        break;
      case DragMode.PAN:
        float p = dragStartVal_ + delta * 2.0f;
        if (p < -1.0f)
          p = -1.0f;
        if (p > 1.0f)
          p = 1.0f;
        if (!model_.engineConnected)
          trk.pan = p;
        model_.hintText = format("%s Pan: %+d%%", trk.name, cast(int)(p * 100.0f));
        if (onPanChange !is null)
          onPanChange(dragTrackIdx_, p);
        break;
      case DragMode.STEREO_SEP:
        float sp = dragStartVal_ + delta * 2.0f;
        if (sp < -1.0f)
          sp = -1.0f;
        if (sp > 1.0f)
          sp = 1.0f;
        if (!model_.engineConnected)
          trk.stereoSep = sp;
        model_.hintText = format("%s Stereo Sep: %+d%%", trk.name, cast(int)(sp * 100.0f));
        if (onStereoSepChange !is null)
          onStereoSepChange(dragTrackIdx_, sp);
        break;
      case DragMode.EQ_LOW:
        float vL = dragStartVal_ + delta;
        const float clampedL = vL < 0.0f ? 0.0f : (vL > 1.0f ? 1.0f : vL);
        if (!model_.engineConnected)
          trk.eqLow = clampedL;
        model_.hintText = format("%s EQ Low: %d%%", trk.name, cast(int)(clampedL * 100.0f + 0.5f));
        if (onEqChange !is null)
          onEqChange(dragTrackIdx_, clampedL, trk.eqMid, trk.eqHigh);
        break;
      case DragMode.EQ_MID:
        float vM = dragStartVal_ + delta;
        const float clampedM = vM < 0.0f ? 0.0f : (vM > 1.0f ? 1.0f : vM);
        if (!model_.engineConnected)
          trk.eqMid = clampedM;
        model_.hintText = format("%s EQ Mid: %d%%", trk.name, cast(int)(clampedM * 100.0f + 0.5f));
        if (onEqChange !is null)
          onEqChange(dragTrackIdx_, trk.eqLow, clampedM, trk.eqHigh);
        break;
      case DragMode.EQ_HIGH:
        float vH = dragStartVal_ + delta;
        const float clampedH = vH < 0.0f ? 0.0f : (vH > 1.0f ? 1.0f : vH);
        if (!model_.engineConnected)
          trk.eqHigh = clampedH;
        model_.hintText = format("%s EQ High: %d%%", trk.name, cast(int)(clampedH * 100.0f + 0.5f));
        if (onEqChange !is null)
          onEqChange(dragTrackIdx_, trk.eqLow, trk.eqMid, clampedH);
        break;
      case DragMode.FX_MIX:
        foreach (ref plug; trk.plugins) {
          if (plug.pluginIndex == dragSlotIdx_) {
            float mx = dragStartVal_ + delta;
            const float clampedMx = mx < 0.0f ? 0.0f : (mx > 1.0f ? 1.0f : mx);
            if (!model_.engineConnected)
              plug.mix = clampedMx;
            model_.hintText = format("%s Mix: %d%%", plug.name,
                cast(int)(clampedMx * 100.0f + 0.5f));
            if (onFxMixChange !is null)
              onFxMixChange(dragTrackIdx_, dragSlotIdx_, clampedMx);
            break;
          }
        }
        break;
      }
      invalidate();
      return true;
    }

    if ((event.action == MouseAction.ButtonUp ||
        event.action == MouseAction.Cancel) && dragMode_ != DragMode.NONE) {
      dragMode_ = DragMode.NONE;
      return true;
    }

    return super.onMouseEvent(event);
  }

  private void updateFaderFromY(int trackIdx, int y, int grooveTop, int grooveBot) {
    const int capH = dp(16);
    const int capHalf = dp(8);
    if (grooveBot - grooveTop <= capH)
      return;
    const size_t idx = model_.ensureTrackIndex(trackIdx);
    float norm = cast(float)(grooveBot - capHalf - y) / cast(float)(grooveBot - grooveTop - capH);
    if (norm < 0.0f)
      norm = 0.0f;
    if (norm > 1.0f)
      norm = 1.0f;
    const float lin = flFaderToLinear(norm);
    if (!model_.engineConnected)
      model_.tracks[idx].volume = lin;
    model_.hintText = format("%s Fader: %.1f dB (%d%%)",
        model_.tracks[idx].name,
        linearGainToDb(lin), cast(int)(norm * 100.0f + 0.5f));
    if (onVolumeChange !is null)
      onVolumeChange(trackIdx, lin);
  }
}

unittest {
  import dlangui.graphics.drawbuf : ColorDrawBuf;

  TransportModel model;
  model.initDefaultTemplate();
  model.tracks[0].peakL = 0.9f;
  model.tracks[1].peakL = 0.7f;

  auto buf = new ColorDrawBuf(820, 320);
  drawMixerCanvas(buf, Rect(0, 0, 820, 320), &model);

  const pal = model.palette();
  // FX rack should render on the right side
  assert(buf.scanLine(40)[700] != 0, "Expected Mixer FX Rack to render cleanly");
  assert(pal.bgWindow != 0);

  // Regression 1: Horizontal wheel scroll & toolbar > button allow selecting higher inserts
  import dlangui.widgets.styles : currentTheme, createDefaultTheme;
  import gui_d.theme : destroyWidgetTree;

  if (currentTheme is null)
    currentTheme = createDefaultTheme();
  auto mx = new MixerCanvasWidget("mx", &model);
  scope (exit)
    destroyWidgetTree(mx);
  mx.measure(560, 320);
  mx.layout(Rect(0, 0, 560, 320));
  foreach (_; 0 .. 12) {
    auto wh = new MouseEvent(MouseAction.Wheel, MouseButton.None, 0, 200, 150, -1);
    mx.onMouseEvent(wh);
  }
  // Click first visible insert strip after Master (x ~ 160) -> should no longer be Insert 1
  mx.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, 160, 150));
  assert(model.selectedMixerInsert > 1, "Expected horizontal scroll in Mixer to advance visible inserts past Insert 1");

  // Clicking < toolbar button scrolls back left cleanly
  mx.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, 560 - 118, 14));
  assert(mx.scrollInsert < cast(int)model.tracks.length - 1);

  // Regression 2: Pan drag fires onPanChange and MouseAction.Cancel ends drag
  int panTrack = -1;
  mx.onPanChange = (int t, float p) { panTrack = t; };
  mx.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, 68, 95));
  mx.onMouseEvent(new MouseEvent(MouseAction.Move, MouseButton.None, MouseFlag
      .LButton, 68, 70));
  assert(panTrack == 0, "Expected Master Pan drag to trigger onPanChange");
  mx.onMouseEvent(new MouseEvent(MouseAction.Cancel, MouseButton.None, 0, 68, 70));
  panTrack = -1;
  mx.onMouseEvent(new MouseEvent(MouseAction.Move, MouseButton.None, 0, 68, 40));
  assert(panTrack == -1, "Expected MouseAction.Cancel to clear Pan drag");

  // Regression 3: FL fader cubic curve round-trips (0.8 -> 1.0 linear / 0 dB)
  assert(flFaderToLinear(0.8f) > 0.999f && flFaderToLinear(0.8f) < 1.001f);
  assert(linearToFlFader(1.0f) > 0.799f && linearToFlFader(1.0f) < 0.801f);
  assert(linearGainToDb(1.0f) > -0.01f && linearGainToDb(1.0f) < 0.01f);

  // Regression 4: Output routing badge click cycles & right-click resets to Master (0)
  int routedTrack = -1;
  int routedTarget = -1;
  mx.scrollInsert = 0;
  model.selectedMixerInsert = 1;
  mx.onRouteChange = (int t, int dst) { routedTrack = t; routedTarget = dst; };
  const mm = computeMixerMetrics(Rect(0, 0, 560, 320), &model);
  const ins1Rc = Rect(mm.insStartX, mm.bodyTop, mm.insStartX + mm.stripW, mm
      .bodyBot);
  const sm1 = computeStripMetrics(ins1Rc);
  mx.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, cast(short)(ins1Rc.left + 20), cast(short)(sm1.routeRc
      .top + 4)));
  assert(routedTrack == 1 && routedTarget != 0, "Expected Insert 1 route click to cycle target");
  mx.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Right,
      MouseFlag.RButton, cast(short)(ins1Rc.left + 20), cast(short)(sm1.routeRc
      .top + 4)));
  assert(routedTrack == 1 && routedTarget == 0,
      "Expected Right-click on route badge to reset to Master");

  // Regression 5: 3-Band EQ knob right-click reset fires onEqChange
  int eqTrack = -1;
  model.tracks[1].eqLow = 0.9f;
  mx.onEqChange = (int t, float l, float m, float h) { eqTrack = t; };
  mx.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Right,
      MouseFlag.RButton, cast(short)(mm.fxRc.left + 20), cast(short)(mm.fxRc
      .bottom - 10)));
  assert(eqTrack == 1 && model.tracks[1].eqLow == 0.5f,
      "Expected right-click on Low EQ knob to reset to 0.5 and fire onEqChange");

  // Regression 6: Right-click removing slot 0 on Insert 1 shifts remaining slot 1 -> pluginIndex=0
  model.selectedMixerInsert = 1;
  assert(model.tracks[1].plugins.length == 2);
  mx.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Right,
      MouseFlag.RButton, cast(short)(mm.fxRc.left + 30), cast(short)(mm.slotsTop + 4)));
  assert(model.tracks[1].plugins.length == 1);
  assert(model.tracks[1].plugins[0].pluginIndex == 0,
      "Expected remaining FX slot after removing slot 0 to shift to pluginIndex 0");

  // Regression 7: Clicking Record Arm button toggles recordArmed and emits onArmToggle
  int armTrk = -1;
  bool armState = false;
  mx.onArmToggle = (int t, bool a) { armTrk = t; armState = a; };
  mx.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, cast(short)sm1.armRc.middlex, cast(short)sm1.armRc
      .middley));
  assert(armTrk == 1 && armState && model.tracks[1].recordArmed, "Expected Record Arm button click on Insert 1 to arm track and emit onArmToggle");

  // Regression 8 (v2.2 Phase 5): Collapsible Global Modifiers drawer toggle, add, assign, remove
  int addedModType = -1;
  ulong assignedModId = 0;
  ulong removedModId = 0;
  mx.onAddGlobalModifier = (string name, int mtype, float rate) {
    addedModType = mtype;
  };
  mx.onAssignGlobalModifierDest = (ulong mid, int trk, int plg, uint pid, float d) {
    assignedModId = mid;
  };
  mx.onRemoveGlobalModifier = (ulong mid) { removedModId = mid; };
  const mmMods0 = computeMixerMetrics(Rect(0, 0, 560, 320), &model);
  assert(!model.showGlobalModDrawer);
  mx.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, cast(short)mmMods0.modsToggleRc.middlex,
      cast(short)mmMods0.modsToggleRc.middley));
  assert(model.showGlobalModDrawer, "Expected MODS button to expand Global Modifiers drawer");

  const mmMods1 = computeMixerMetrics(Rect(0, 0, 560, 320), &model);
  assert(mmMods1.modDrawerH > 0);
  // Click +LFO button inside drawer
  mx.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, cast(short)mmMods1.modAddBtns[0].middlex,
      cast(short)mmMods1.modAddBtns[0].middley));
  assert(addedModType == 0 && model.globalModifiers.length == 1,
      "Expected +LFO button to add global modifier");
  // Offscreen render with Global Modifiers drawer expanded
  auto modBuf = new ColorDrawBuf(560, 320);
  drawMixerCanvas(modBuf, Rect(0, 0, 560, 320), &model);
}
