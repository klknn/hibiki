module gui_d.devices.layout;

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
import gui_d.devices.common;
import gui_d.devices.presets : SYLPH_PRESET_NAMES;

private void appendKnobRow(ref DeviceKnobSpec[] dst, Rect area,
    const(PluginSlotState)* plug, const(uint)[] paramIds, const(string)[] labels,
    const(float)[] defaults, const(string)[] formattedVals, const(
      uint)[] accents, const ref FlPalette pal, int knobStyle = 0, bool lightBg = false) @safe {
  const size_t n = paramIds.length;
  if (n == 0 || area.width < dp(24) || area.height < dp(24))
    return;
  const int cw = area.width / cast(int)n;
  const int maxR = (area.height - dp(24)) / 2;
  int r = (cw - dp(12)) / 2;
  if (maxR < r)
    r = maxR;
  if (r > dp(16))
    r = dp(16);
  if (r < dp(8))
    r = dp(8);
  const int cy = area.top + dp(11) + r;
  foreach (i; 0 .. n) {
    const int x0 = area.left + cast(int)i * cw;
    const int cx = x0 + cw / 2;
    const uint col = (i < accents.length) ? accents[i] : ((i % 2 == 0) ?
        pal.accentOrange : pal.accentCyan);
    const float dv = (i < defaults.length) ? defaults[i] : 0.5f;
    const string fv = (i < formattedVals.length && formattedVals[i].length > 0) ? formattedVals[i] : formatPercent(
        readPlugParam(plug, paramIds[i], dv));
    dst ~= DeviceKnobSpec(paramIds[i], labels[i], dv, col, Rect(x0, area.top,
        x0 + cw, area.bottom), cx, cy, r, fv, knobStyle, lightBg);
  }
}

/// Computes widget sub-rectangles, knob specs, and interactive pills inside `bodyRc`.
DeviceLayout buildBuiltinDeviceLayout(Rect bodyRc, const(PluginSlotState)* plug,
    const ref BuiltinDeviceUiState ui, const FlPalette pal) @safe {
  DeviceLayout dl;
  dl.kind = resolveBuiltinDeviceKind(plug);
  if (bodyRc.width < dp(160) || bodyRc.height < dp(120))
    return dl;

  Rect fitted = fitDeviceBodyRect(bodyRc, dl.kind);
  dl.panelRc = fitted;
  const int pad = dp(8);
  Rect inner = Rect(fitted.left + pad, fitted.top + dp(5), fitted.right - pad,
      fitted.bottom - dp(5));

  switch (dl.kind) {
  case BuiltinDeviceKind.EQ: {
      static immutable uint[8] BAND_COLS = [
        0x00E04040, 0x00E07020, 0x00D0C020, 0x0040B040, 0x0030A0A0, 0x004080E0,
        0x008060D0, 0x00C050A0,
      ];
      static immutable string[6] TYPE_NAMES = [
        "Off", "LP", "HP", "LS", "HS", "Bell"
      ];
      static immutable float[8] DEF_FREQS = [
        30, 80, 250, 700, 2000, 5000, 10000, 16000
      ];

      const int botH = dp(40);
      const int inspW = (inner.width > dp(340)) ? dp(124) : dp(96);
      Rect topRc = Rect(inner.left, inner.top, inner.right, inner.bottom - botH - dp(
          4));
      dl.canvasRc = Rect(topRc.left, topRc.top, topRc.right - inspW - dp(5), topRc
          .bottom);
      dl.auxRc = Rect(dl.canvasRc.right + dp(5), topRc.top, topRc.right, topRc
          .bottom);
      dl.footerRc = Rect(inner.left, topRc.bottom + dp(4), inner.right, inner
          .bottom);

      // Bottom 8 rainbow band strip columns (rendered cleanly like EqDevicePanel.java)
      const int bw = dl.footerRc.width / 8;
      foreach (b; 0 .. 8) {
        const int bx = dl.footerRc.left + b * bw;
        const int ti = eqNormToTypeIdx(readPlugParam(plug, cast(uint)b, 0.0f));
        const bool sel = (ui.eqSelectedBand == b);
        dl.pills ~= DevicePillSpec(Rect(bx + dp(1), dl.footerRc.top,
            bx + bw - dp(1), dl.footerRc.bottom), TYPE_NAMES[ti], sel || ti > 0,
            sel ? BAND_COLS[b] : adjustColorBrightness(BAND_COLS[b], -24), 2,
            cast(uint)b, 0.0f, b, false);
      }

      // Right selected-band inspector: Type cycler pill + De-Esser preset + 5 knobs (Freq, Gain, Q, Dyn Thr, Dyn Rng)
      const int sb = (ui.eqSelectedBand >= 0 && ui.eqSelectedBand < 8) ? ui
        .eqSelectedBand : 0;
      const int curType = eqNormToTypeIdx(readPlugParam(plug, cast(uint)sb, 0.0f));
      dl.pills ~= DevicePillSpec(Rect(dl.auxRc.left + dp(3),
          dl.auxRc.top + dp(18), dl.auxRc.right - dp(3), dl.auxRc.top + dp(34)), "Type: " ~ TYPE_NAMES[curType],
          curType > 0, BAND_COLS[sb], 0, cast(uint)sb, eqTypeIdxToNorm((curType + 1) % 6),
          sb, true);
      dl.pills ~= DevicePillSpec(Rect(dl.auxRc.left + dp(3),
          dl.auxRc.top + dp(36), dl.auxRc.right - dp(3), dl.auxRc.top + dp(51)), "De-Esser",
          false, pal.accentOrange, 7, 0u, 0.0f, 0, true);

      const float fNorm = readPlugParam(plug, cast(uint)(8 + sb), eqFreqToNorm(DEF_FREQS[sb]));
      const float gNorm = readPlugParam(plug, cast(uint)(16 + sb), 0.5f);
      const float qNorm = readPlugParam(plug, cast(uint)(24 + sb), 0.425f);
      const float dynThrNorm = readPlugParam(plug, cast(uint)(33 + sb), 1.0f);
      const float dynRngNorm = readPlugParam(plug, cast(uint)(41 + sb), 0.5f);
      Rect kZone = Rect(dl.auxRc.left + dp(2), dl.auxRc.top + dp(53),
          dl.auxRc.right - dp(2), dl.auxRc.bottom);
      const uint[5] pids = [
        cast(uint)(8 + sb), cast(uint)(16 + sb), cast(uint)(24 + sb),
        cast(uint)(33 + sb), cast(uint)(41 + sb)
      ];
      const string[5] klbls = ["Freq", "Gain", "Q", "DynThr", "DynRng"];
      const float[5] kdefs = [
        eqFreqToNorm(DEF_FREQS[sb]), 0.5f, 0.425f, 1.0f, 0.5f
      ];
      const string[5] kvals = [
        formatFreq(eqNormToFreq(fNorm)), formatDb((gNorm - 0.5f) * 48.0f),
        format("%.2f", eqNormToQ(qNorm)),
        format("%.0fdB", dynThrNorm * 60.0f - 60.0f),
        formatDb((dynRngNorm - 0.5f) * 48.0f)
      ];
      const int row1H = kZone.height / 2;
      appendKnobRow(dl.knobs, Rect(kZone.left, kZone.top, kZone.right,
          kZone.top + row1H), plug, [pids[0], pids[1], pids[2]], [
        klbls[0], klbls[1], klbls[2]
      ], [kdefs[0], kdefs[1], kdefs[2]], [kvals[0], kvals[1], kvals[2]],
          [BAND_COLS[sb], BAND_COLS[sb], BAND_COLS[sb]], pal);
      appendKnobRow(dl.knobs, Rect(kZone.left, kZone.top + row1H, kZone.right,
          kZone.bottom), plug, [pids[3], pids[4]], [klbls[3], klbls[4]],
          [kdefs[3], kdefs[4]], [kvals[3], kvals[4]], [
            pal.accentOrange, pal.accentCyan
      ], pal);
      break;
    }
  case BuiltinDeviceKind.COMPRESSOR: {
      const int knobH = dp(68);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      const float th = readPlugParam(plug, 0, 1.0f);
      const float rt = readPlugParam(plug, 1, 0.0f);
      const float at = readPlugParam(plug, 2, 0.3f);
      const float rl = readPlugParam(plug, 3, 0.3f);
      const float kn = readPlugParam(plug, 4, 0.0f);
      const float mk = readPlugParam(plug, 5, 0.0f);
      const float ut = readPlugParam(plug, 7, 0.0f);
      const float ur = readPlugParam(plug, 8, 0.0f);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 2u, 3u, 4u, 5u, 7u, 8u],
          [
            "Thresh", "Ratio", "Attack", "Release", "Knee", "Makeup", "UpThr",
            "UpRat"
      ], [1.0f, 0.0f, 0.3f, 0.3f, 0.0f, 0.0f, 0.0f, 0.0f],
          [
            formatDb((th - 1.0f) * 60.0f), formatRatio(rt),
            formatMsFromExp(at, 0.1f, 1000.0f), formatMsFromExp(rl, 10.0f,
              100.0f), format("%.0fdB", kn * 24.0f), format("+%.1fdB",
              mk * 24.0f), formatDb((ut - 1.0f) * 60.0f), formatRatio(ur)
      ], [
            pal.accentAmber, pal.accentOrange, pal.accentCyan, pal.accentCyan,
            pal.fgMuted, pal.accentGreen, pal.accentPurple, pal.accentPurple
      ], pal);
      break;
    }
  case BuiltinDeviceKind.LIMITER: {
      const int knobH = dp(68);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      const float ce = readPlugParam(plug, 0, 1.0f);
      const float rl = readPlugParam(plug, 1, 0.3f);
      const float la = readPlugParam(plug, 2, 0.5f);
      const float gn = readPlugParam(plug, 3, 0.0f);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 2u, 3u], [
        "Ceiling", "Release", "Lookahead", "Gain"
      ], [1.0f, 0.3f, 0.5f, 0.0f], [
        formatDb(ce * 12.0f - 12.0f), formatMsFromExp(rl, 10.0f, 100.0f),
        format("%.1fms", la * 10.0f), format("+%.1fdB", gn * 24.0f)
      ], [pal.accentRed, pal.accentCyan, pal.accentAmber, pal.accentOrange], pal);
      break;
    }
  case BuiltinDeviceKind.HOTT: {
      // Authentic 3-column Xfer OTT / Swing HottDevicePanel layout:
      // Top banner + [Left: Split Freqs + SoftKnee/RMS] [Center: 3-Band Up/Down Comp Meters + T/B/A] [Right: 2x3 Out/Depth]
      const int hdrH = dp(18);
      dl.footerRc = Rect(inner.left, inner.top, inner.right, inner.top + hdrH);
      Rect body = Rect(inner.left, dl.footerRc.bottom + dp(4), inner.right, inner
          .bottom);

      const int leftW = (body.width >= dp(440)) ? dp(78) : dp(64);
      const int rightW = (body.width >= dp(440)) ? dp(164) : dp(136);
      Rect leftCol = Rect(body.left, body.top, body.left + leftW, body.bottom);
      Rect rightCol = Rect(body.right - rightW, body.top, body.right, body.bottom);
      dl.auxRc = leftCol;
      dl.canvasRc = Rect(leftCol.right + dp(4), body.top, rightCol.left - dp(4), body
          .bottom);

      // Left column: HiFreq, LoFreq knobs + Soft Knee, RMS toggles
      const float hiF = readPlugParam(plug, 1, 0.436f);
      const float loF = readPlugParam(plug, 0, 0.461f);
      const float hiHz = 500.0f * powf(40.0f, hiF);
      const float loHz = 20.0f * powf(25.0f, loF);
      const int btnAreaH = dp(38);
      const int splH = (leftCol.height - dp(14) - btnAreaH) / 2;
      appendKnobRow(dl.knobs, Rect(leftCol.left, leftCol.top + dp(12),
          leftCol.right, leftCol.top + dp(12) + splH), plug, [1u], ["HiFreq"],
          [0.436f], [format("%.2fk", hiHz / 1000.0f)], [0x0000D4FF], pal);
      appendKnobRow(dl.knobs, Rect(leftCol.left, leftCol.top + dp(12) + splH,
          leftCol.right, leftCol.bottom - btnAreaH - dp(2)), plug, [0u],
          ["LoFreq"], [0.461f], [format("%.0fHz", loHz)], [0x0000D4FF], pal);

      const bool softKnee = readPlugParam(plug, 15, 1.0f) >= 0.5f;
      const bool rmsMode = readPlugParam(plug, 16, 1.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(leftCol.left + dp(2),
          leftCol.bottom - dp(36), leftCol.right - dp(2), leftCol.bottom - dp(19)),
          "Soft Knee", softKnee, 0x0000D4FF, 1, 15, 1.0f, 0);
      dl.pills ~= DevicePillSpec(Rect(leftCol.left + dp(2),
          leftCol.bottom - dp(17), leftCol.right - dp(2), leftCol.bottom),
          "RMS", rmsMode, 0x0010B981, 1, 16, 1.0f, 0);

      // Center meter panel rows & [T] [B] [A] tabs
      Rect c = dl.canvasRc;
      const int cPad = dp(6);
      const int tabH = dp(18);
      const int topRulerH = dp(12);
      const int inspW = (c.width >= dp(230)) ? dp(68) : dp(54);
      const int meterW = c.width - cPad * 2 - inspW - dp(4);
      const int bandsTop = c.top + topRulerH + dp(2);
      const int bandsBot = c.bottom - tabH - dp(2);
      const int bandGap = dp(4);
      const int bandH = ((bandsBot - bandsTop) - bandGap * 2) / 3;
      foreach (bi; 0 .. 3) {
        const int ry0 = bandsTop + bi * (bandH + bandGap);
        const int ry1 = ry0 + bandH;
        dl.hottBarRcs[bi] = Rect(c.left + cPad, ry0, c.left + cPad + meterW, ry1);
        dl.hottInspectorRcs[bi] = Rect(c.left + cPad + meterW + dp(4), ry0, c
            .right - cPad, ry1);
      }

      static immutable string[3] TABS = ["T", "B", "A"];
      const int tbW = dp(20);
      const int tbGap = dp(2);
      const int tabX0 = c.right - cPad - 3 * tbW - 2 * tbGap;
      const int tabY0 = c.bottom - tabH;
      foreach (ti; 0 .. 3) {
        const int x0 = tabX0 + ti * (tbW + tbGap);
        dl.pills ~= DevicePillSpec(Rect(x0, tabY0, x0 + tbW, c.bottom - dp(2)),
            TABS[ti], ui.hottTab == ti, 0x0000D4FF, 2, 0, 0.0f, ti);
      }

      // Right column: 2x3 OTT cyan knobs (HiOut/MidOut/LoOut + Output/Time/Depth)
      const int rHalf = rightCol.height / 2;
      const float lo = readPlugParam(plug, 5, 0.715f);
      const float md = readPlugParam(plug, 6, 0.619f);
      const float hi = readPlugParam(plug, 7, 0.715f);
      const float outV = readPlugParam(plug, 4, 0.5f);
      const float tm = readPlugParam(plug, 3, 1.0f);
      const float amt = readPlugParam(plug, 2, 1.0f);
      appendKnobRow(dl.knobs, Rect(rightCol.left, rightCol.top, rightCol.right,
          rightCol.top + rHalf), plug, [7u, 6u, 5u], [
        "Hi Out", "Mid Out", "Lo Out"
      ], [0.715f, 0.619f, 0.715f], [
        formatDb(hi * 48.0f - 24.0f), formatDb(md * 48.0f - 24.0f),
        formatDb(lo * 48.0f - 24.0f)
      ], [0x0000D4FF, 0x0000D4FF, 0x0000D4FF], pal);
      appendKnobRow(dl.knobs, Rect(rightCol.left, rightCol.top + rHalf,
          rightCol.right, rightCol.bottom), plug, [4u, 3u, 2u], [
        "Output", "Time", "Amount"
      ], [0.5f, 1.0f, 1.0f], [
        formatDb(outV * 48.0f - 24.0f), formatPercent(tm), formatPercent(amt)
      ], [0x0000D4FF, 0x0000D4FF, 0x0000D4FF], pal);
      break;
    }
  case BuiltinDeviceKind.MAXIM: {
      const int tabH = dp(20);
      const int knobH = dp(66);
      Rect tabRc = Rect(inner.left, inner.top, inner.right, inner.top + tabH);
      static immutable string[5] BTABS = [
        "LOW", "MID", "HIGH", "MASTER", "XOVER"
      ];
      static immutable uint[5] BCOLS = [
        0x00E25822, 0x0010B981, 0x003B82F6, 0x00F59E0B, 0x008B5CF6
      ];
      const int bw = tabRc.width / 5;
      foreach (ti; 0 .. 5) {
        dl.pills ~= DevicePillSpec(Rect(tabRc.left + ti * bw, tabRc.top,
            tabRc.left + (ti + 1) * bw - dp(2), tabRc.bottom), BTABS[ti],
            ui.maximBandTab == ti, BCOLS[ti], 2, 0, 0.0f, ti);
      }
      dl.canvasRc = Rect(inner.left, tabRc.bottom + dp(4), inner.right,
          inner.bottom - knobH - dp(4));
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      if (ui.maximBandTab == 4) {
        appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 2u], [
          "Low Xover", "High Xover", "Lookahead"
        ], [0.461f, 0.436f, 0.2f], null, [BCOLS[0], BCOLS[2], BCOLS[4]], pal);
      } else {
        const uint base = cast(uint)(4 + ui.maximBandTab * 10);
        const uint col = BCOLS[ui.maximBandTab];
        appendKnobRow(dl.knobs, kArea, plug, [
          base + 0, base + 1, base + 4, base + 5, base + 7, base + 8, base + 9
        ], ["Pre", "Post", "Thresh", "Ratio", "Attack", "Release", "Ceiling"],
          [
            0.5f, 0.5f, 1.0f, 0.0f, 0.3f, 0.3f, ui.maximBandTab == 3 ? 0.975f : 1.0f
        ], null, [col, col, col, col, col, col, pal.accentRed], pal);
      }
      break;
    }
  case BuiltinDeviceKind.DELAY: {
      const int knobH = dp(66);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      const bool synced = readPlugParam(plug, 8, 1.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(dl.canvasRc.right - dp(56),
          dl.canvasRc.top + dp(4), dl.canvasRc.right - dp(4), dl.canvasRc.top + dp(
          20)), synced ? "SYNC" : "FREE", synced, pal.accentCyan, 1, 8, 1.0f, 0);
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 2u, 3u, 4u, 5u, 6u],
          ["Time L", "Time R", "Feedbk", "Mix", "HPF", "LPF", "X-Talk"], [
            0.6f, 0.6f, 0.4f, 0.3f, 0.15f, 0.75f, 1.0f
      ], null, [
            pal.accentCyan, pal.accentCyan, pal.accentOrange, pal.accentGreen,
            pal.fgMuted, pal.fgMuted, pal.accentAmber
      ], pal);
      break;
    }
  case BuiltinDeviceKind.REVERB: {
      const int knobH = dp(66);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 2u, 3u, 4u, 5u, 6u],
          ["Size", "Damp", "Mix", "PreDly", "HPF", "LPF", "Width"], [
            0.5f, 0.5f, 0.3f, 0.1f, 0.15f, 0.85f, 1.0f
      ], null, [
            pal.accentPurple, pal.accentPurple, pal.accentGreen,
            pal.accentCyan, pal.fgMuted, pal.fgMuted, pal.accentOrange
      ], pal);
      break;
    }
  case BuiltinDeviceKind.PHASER: {
      const int knobH = dp(66);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      const bool synced = readPlugParam(plug, 10, 0.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(dl.canvasRc.right - dp(56),
          dl.canvasRc.top + dp(4), dl.canvasRc.right - dp(4), dl.canvasRc.top + dp(
          20)), synced ? "SYNC" : "FREE", synced, pal.accentCyan, 1, 10, 1.0f, 0);
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 2u, 3u, 4u, 5u, 8u, 9u],
          [
            "Rate", "Depth", "Feedbk", "Stages", "Mix", "Stereo", "Center",
            "Spread"
      ], [0.3f, 0.7f, 0.4f, 0.33f, 0.5f, 0.5f, 0.5f, 0.3f], null,
          [
            pal.accentCyan, pal.accentOrange, pal.accentAmber,
            pal.accentPurple,
            pal.accentGreen, pal.accentCyan, pal.fgMuted, pal.fgMuted
      ], pal);
      break;
    }
  case BuiltinDeviceKind.CHORUS: {
      const int knobH = dp(68);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 2u, 3u, 4u], [
        "Rate", "Depth", "Delay", "Feedbk", "Wet/Dry"
      ], [0.25f, 0.5f, 0.4f, 0.25f, 0.5f], null, [
        pal.accentCyan, pal.accentOrange, pal.accentAmber, pal.accentPurple,
        pal.accentGreen
      ], pal);
      break;
    }
  case BuiltinDeviceKind.BITCRUSHER: {
      const int knobH = dp(68);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      const float bits = 1.0f + readPlugParam(plug, 0, 0.5f) * 23.0f;
      const float sr = 20.0f * powf(2205.0f, readPlugParam(plug, 1, 0.8f));
      const float dr = readPlugParam(plug, 2, 0.2f);
      const float mx = readPlugParam(plug, 3, 1.0f);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 2u, 3u], [
        "Bits", "SampleRt", "Drive", "Mix"
      ], [0.5f, 0.8f, 0.2f, 1.0f], [
        format("%.1fb", bits), formatFreq(sr), format("+%.1fdB", dr * 24.0f),
        formatPercent(mx)
      ], [pal.accentOrange, pal.accentCyan, pal.accentRed, pal.accentGreen], pal);
      break;
    }
  case BuiltinDeviceKind.ENVELOPE_SHAPER: {
      const int knobH = dp(66);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      const float mVal = readPlugParam(plug, 3, 0.0f);
      const int modeIdx = (mVal < 0.2f) ? 0 : (mVal < 0.45f ? 1 : (mVal < 0.75f ? 2 : 3));
      static immutable string[4] MODES = ["GAIN", "HPF", "BPF", "LPF"];
      static immutable float[4] M_NORMS = [0.0f, 0.33f, 0.5f, 1.0f];
      dl.pills ~= DevicePillSpec(Rect(dl.canvasRc.right - dp(62),
          dl.canvasRc.top + dp(4), dl.canvasRc.right - dp(4), dl.canvasRc.top + dp(
          20)), MODES[modeIdx], true, pal.accentOrange, 0, 3, M_NORMS[(modeIdx + 1) % 4],
          0);
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 2u], [
        "Mix", "Rate", "Smooth"
      ], [1.0f, 0.5f, 0.5f], null, [
        pal.accentGreen, pal.accentCyan, pal.accentAmber
      ], pal);
      break;
    }
  case BuiltinDeviceKind.CONVOLVER: {
      const int knobH = dp(68);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 2u], [
        "Dry", "Wet", "PreDelay"
      ], [0.0f, 1.0f, 0.0f], null, [
        pal.fgMuted, pal.accentCyan, pal.accentOrange
      ], pal);
      break;
    }
  case BuiltinDeviceKind.VOCODEY: {
      const int knobH = dp(66);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 2u, 3u, 4u, 5u, 6u, 7u],
          ["Atk", "Dec", "BW", "Bleed", "Detune", "Dry", "Wet", "Vol"], [
            0.15f, 0.25f, 0.35f, 0.3f, 0.15f, 0.0f, 1.0f, 0.7f
      ], null, null, pal);
      break;
    }
  case BuiltinDeviceKind.STEREO_WIDTH: {
      const int knobH = dp(68);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      const bool rightCh = readPlugParam(plug, 1, 0.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(dl.canvasRc.right - dp(68),
          dl.canvasRc.top + dp(4), dl.canvasRc.right - dp(4), dl.canvasRc.top + dp(
          20)), rightCh ? "Ch: R" : "Ch: L", rightCh, pal.accentCyan, 1, 1, 1.0f, 0);
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 2u, 3u], [
        "Delay", "MonoHz", "Width"
      ], [0.2f, 0.25f, 0.5f], null, [
        pal.accentCyan, pal.accentAmber, pal.accentOrange
      ], pal);
      break;
    }
  case BuiltinDeviceKind.ACID_BASS: {
      // Authentic Roland TB-303 brushed silver face:
      // Top charcoal badge | 8 silver vertical bays (Waveform + 7 dials) | Lower keyboard/step bay
      const int hdrH = dp(16);
      dl.auxRc = Rect(inner.left, inner.top, inner.right, inner.top + hdrH);
      const int remH = inner.bottom - dl.auxRc.bottom;
      const int upperH = (remH * 55) / 100;
      Rect mainRc = Rect(inner.left, dl.auxRc.bottom, inner.right, dl.auxRc
          .bottom + upperH);
      Rect kbdRc = Rect(inner.left, mainRc.bottom, inner.right, inner.bottom);
      dl.canvasRc = mainRc;
      dl.footerRc = kbdRc;

      // Col 0: WAVEFORM SAW/SQR switch; Cols 1..7: 7 TB-303 silver dials
      const int colW = mainRc.width / 8;
      const bool isSq = readPlugParam(plug, 0, 0.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(mainRc.left + dp(4), mainRc.top + dp(18),
          mainRc.left + colW - dp(4), mainRc.bottom - dp(16)), isSq ?
          "SQR" : "SAW", isSq, 0x00FF3333, 1, 0, 1.0f, 0, false);

      Rect kArea = Rect(mainRc.left + colW, mainRc.top + dp(4),
          mainRc.left + colW * 8, mainRc.bottom - dp(2));
      const float cut = readPlugParam(plug, 1, 0.3f);
      const float dec = readPlugParam(plug, 4, 0.2f);
      appendKnobRow(dl.knobs, kArea, plug, [1u, 2u, 3u, 4u, 5u, 6u, 7u],
          [
            "CUTOFF", "RESONANCE", "ENV MOD", "DECAY", "ACCENT", "OVERDRIVE",
            "VOLUME"
      ], [0.3f, 0.6f, 0.5f, 0.2f, 0.0f, 0.1f, 0.7f],
          [
            formatFreq(100.0f * powf(30.0f, cut)),
            formatPercent(readPlugParam(plug, 2, 0.6f)),
            formatPercent(readPlugParam(plug, 3, 0.5f)),
            formatMsFromExp(dec, 50.0f, 60.0f),
            formatPercent(readPlugParam(plug, 5, 0.0f)),
            formatPercent(readPlugParam(plug, 6, 0.1f)),
            formatPercent(readPlugParam(plug, 7, 0.7f))
      ], [
            0x00FF3333, 0x00FF3333, 0x00FF3333, 0x00FF3333, 0x00FF3333, 0x00FF3333,
            0x00FF3333
      ], pal, 1, true);

      // Lower keyboard bay: Left Octave ◀/▶ | Center 12 staggered silver keys | Right SLIDE/ACCENT
      const int octVal = 1 + cast(int)(readPlugParam(plug, 8, 0.5f) * 4.0f + 0.5f);
      const uint baseMidi = cast(uint)(24 + octVal * 12);
      const int octW = dp(82);
      const int modW = dp(78);
      const int keySpanW = kbdRc.width - octW - modW;
      const int keyStart = kbdRc.left + octW + dp(4);
      const int wStep = (keySpanW - dp(8)) / 7;
      const int kw = (wStep > dp(18)) ? dp(14) : (wStep - dp(3));
      const int kh = (kbdRc.height >= dp(88)) ? dp(26) : dp(20);

      // Octave Down / Up circular buttons
      const int octBtnY = kbdRc.top + dp(34);
      dl.pills ~= DevicePillSpec(Rect(kbdRc.left + dp(10), octBtnY - dp(9),
          kbdRc.left + dp(28), octBtnY + dp(9)), "<", false, 0x00CCCCCC, 5, 8, -0.25f,
          0, false);
      dl.pills ~= DevicePillSpec(Rect(kbdRc.left + dp(52), octBtnY - dp(9),
          kbdRc.left + dp(70), octBtnY + dp(9)), ">", false, 0x00CCCCCC, 5, 8, 0.25f,
          0, false);

      // 5 Black keys (upper row: C#, D#, F#, G#, A#)
      static immutable int[5] BLK_OFF = [1, 3, 6, 8, 10];
      static immutable float[5] BLK_MULT = [0.5f, 1.5f, 3.5f, 4.5f, 5.5f];
      static immutable string[5] BLK_LBL = ["C#", "D#", "F#", "G#", "A#"];
      const int blkCenterY = kbdRc.top + (kbdRc.height * 32) / 100;
      foreach (bi; 0 .. 5) {
        const int kx = keyStart + wStep / 2 + cast(int)(BLK_MULT[bi] * wStep);
        dl.pills ~= DevicePillSpec(Rect(kx - kw / 2, blkCenterY - kh / 2, kx + kw / 2,
            blkCenterY + kh / 2), BLK_LBL[bi], true, 0x00111111, 3,
            baseMidi + BLK_OFF[bi], 1.0f, BLK_OFF[bi], false);
      }

      // 7 White keys (lower row: C, D, E, F, G, A, B)
      static immutable int[7] WHT_OFF = [0, 2, 4, 5, 7, 9, 11];
      static immutable string[7] WHT_LBL = ["C", "D", "E", "F", "G", "A", "B"];
      const int whtCenterY = kbdRc.top + (kbdRc.height * 68) / 100;
      foreach (wi; 0 .. 7) {
        const int kx = keyStart + wStep / 2 + wi * wStep;
        dl.pills ~= DevicePillSpec(Rect(kx - kw / 2, whtCenterY - kh / 2, kx + kw / 2,
            whtCenterY + kh / 2), WHT_LBL[wi], false, 0x00FAFAFA, 3,
            baseMidi + WHT_OFF[wi], 1.0f, WHT_OFF[wi], false);
      }

      // Right SLIDE & ACCENT brushed buttons with glowing Red LEDs
      const bool slideOn = readPlugParam(plug, 9, 0.0f) >= 0.5f;
      const bool accOn = readPlugParam(plug, 10, 0.0f) >= 0.5f;
      const int rModY = kbdRc.middley;
      const int slideCx = kbdRc.right - dp(54);
      const int accCx = kbdRc.right - dp(20);
      dl.pills ~= DevicePillSpec(Rect(slideCx - dp(10), rModY - dp(10),
          slideCx + dp(10), rModY + dp(10)), "SLIDE", slideOn, 0x00FF3333, 1, 9, 1.0f,
          0, false);
      dl.pills ~= DevicePillSpec(Rect(accCx - dp(10), rModY - dp(10), accCx + dp(
          10), rModY + dp(10)), "ACCENT", accOn, 0x00FF3333, 1, 10, 1.0f, 0, false);
      break;
    }
  case BuiltinDeviceKind.THREE_OSC: {
      // 3 stacked Oscillator rows + compact bottom Envelope/Filter row
      const int rowH = (inner.height - dp(72)) / 3;
      static immutable string[4] WAVES = ["Sin", "Saw", "Sq", "Tri"];
      static immutable uint[3] OCOLS = [0x004080E0, 0x0040B040, 0x00E07020];
      foreach (osc; 0 .. 3) {
        const int ry0 = inner.top + osc * rowH;
        Rect rRc = Rect(inner.left, ry0, inner.right, ry0 + rowH - dp(3));
        const uint base = cast(uint)(osc * 5);
        const float wVal = readPlugParam(plug, base, 0.0f);
        const int wi = (wVal < 0.2f) ? 0 : (wVal < 0.5f ? 1 : (wVal < 0.85f ? 2 : 3));
        static immutable float[4] WNORMS = [0.0f, 0.33f, 0.67f, 1.0f];
        dl.pills ~= DevicePillSpec(Rect(rRc.left + dp(4), rRc.top + dp(10),
            rRc.left + dp(68), rRc.bottom - dp(10)), format("O%d:%s", osc + 1,
            WAVES[wi]), true, OCOLS[osc], 0, base, WNORMS[(wi + 1) % 4], osc);
        appendKnobRow(dl.knobs, Rect(rRc.left + dp(72), rRc.top, rRc.right,
            rRc.bottom), plug, [base + 1, base + 2, base + 3, base + 4], [
          "Coarse", "Fine", "Vol", "Pan"
        ], [0.5f, 0.5f, osc == 0 ? 1.0f : 0.0f, 0.5f], null, [
          OCOLS[osc], OCOLS[osc], OCOLS[osc], pal.accentCyan
        ], pal);
      }
      Rect botRc = Rect(inner.left, inner.top + 3 * rowH + dp(2), inner.right, inner
          .bottom);
      dl.canvasRc = Rect(botRc.left, botRc.top, botRc.left + dp(96), botRc.bottom);
      appendKnobRow(dl.knobs, Rect(botRc.left + dp(100), botRc.top, botRc.right,
          botRc.bottom), plug, [15u, 17u, 18u, 20u, 21u, 27u], [
        "Atk", "Sus", "Rel", "Cutoff", "Res", "Vol"
      ], [0.0f, 0.7f, 0.3f, 1.0f, 0.0f, 0.8f], null, [
        pal.accentGreen, pal.accentGreen, pal.accentGreen, pal.accentOrange,
        pal.accentOrange, pal.accentCyan
      ], pal);
      break;
    }
  case BuiltinDeviceKind.SAMPLER: {
      const int knobH = dp(66);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      dl.pills ~= DevicePillSpec(Rect(dl.canvasRc.right - dp(78),
          dl.canvasRc.top + dp(4), dl.canvasRc.right - dp(4), dl.canvasRc.top + dp(
          22)), "LOAD WAV", true, pal.accentOrange, 4, 0, 1.0f, 0);
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 3u, 4u, 6u, 8u, 9u, 15u],
          ["Start", "End", "Atk", "Dec", "Rel", "Cutoff", "Res", "Vol"], [
            0.0f, 1.0f, 0.0f, 0.0f, 0.3f, 1.0f, 0.0f, 0.8f
      ], null, null, pal);
      break;
    }
  case BuiltinDeviceKind.KIZAMI: {
      const int knobH = dp(68);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      const bool multiZone = readPlugParam(plug, 0, 0.0f) >= 0.5f;
      const bool revOn = readPlugParam(plug, 21, 0.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(dl.canvasRc.right - dp(78),
          dl.canvasRc.top + dp(4), dl.canvasRc.right - dp(4), dl.canvasRc.top + dp(
          22)), "LOAD WAV", true, pal.accentOrange, 4, 0, 1.0f, 0);
      dl.pills ~= DevicePillSpec(Rect(dl.canvasRc.right - dp(152),
          dl.canvasRc.top + dp(4), dl.canvasRc.right - dp(82), dl.canvasRc.top + dp(
          22)), multiZone ? "ZONES" : "SLICE", multiZone, pal.accentCyan, 1, 0, 1.0f,
          0);
      dl.pills ~= DevicePillSpec(Rect(dl.canvasRc.right - dp(198),
          dl.canvasRc.top + dp(4), dl.canvasRc.right - dp(156), dl.canvasRc.top + dp(
          22)), "REV", revOn, pal.accentAmber, 1, 21, 1.0f, 0);
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      appendKnobRow(dl.knobs, kArea, plug, [1u, 2u, 3u, 17u, 18u, 19u, 23u,
        12u], [
        "Sens", "MinMs", "Warp", "SlPitch", "SlPan", "SlLP", "Choke", "Vol"
      ], [0.55f, 0.12f, 0.0f, 0.5f, 0.5f, 1.0f, 0.0f, 0.85f], null, null, pal);
      break;
    }
  case BuiltinDeviceKind.EPIANO: {
      const int knobH = dp(66);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 2u, 3u, 4u, 7u, 11u, 12u],
          ["Decay", "Rel", "Hard", "Treble", "Trem", "Width", "Drive", "Vol"],
          [0.5f, 0.4f, 0.5f, 0.5f, 0.3f, 0.5f, 0.1f, 0.8f], null, null, pal);
      break;
    }
  case BuiltinDeviceKind.ORGAN: {
      // 9 Hammond Drawbars + Rotary/Perc/Vol knobs at right
      const int rightW = dp(110);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right - rightW - dp(6), inner
          .bottom);
      const int dw = dl.canvasRc.width / 9;
      foreach (d; 0 .. 9) {
        const int dx = dl.canvasRc.left + d * dw;
        dl.drawbarRcs ~= Rect(dx + dp(3), dl.canvasRc.top + dp(18),
            dx + dw - dp(3), dl.canvasRc.bottom - dp(18));
      }
      const bool percOn = readPlugParam(plug, 9, 1.0f) >= 0.5f;
      const bool fastOn = readPlugParam(plug, 11, 0.0f) >= 0.5f;
      Rect rCol = Rect(dl.canvasRc.right + dp(6), inner.top, inner.right, inner
          .bottom);
      dl.pills ~= DevicePillSpec(Rect(rCol.left, rCol.top + dp(4), rCol.right,
          rCol.top + dp(26)), "PERC", percOn, pal.accentOrange, 1, 9, 1.0f, 0);
      dl.pills ~= DevicePillSpec(Rect(rCol.left, rCol.top + dp(30), rCol.right,
          rCol.top + dp(52)), fastOn ? "LESLIE: FAST" : "LESLIE: SLOW", fastOn,
          pal.accentCyan, 1, 11, 1.0f, 0);
      appendKnobRow(dl.knobs, Rect(rCol.left, rCol.top + dp(58), rCol.right,
          rCol.bottom), plug, [10u, 12u], ["PercDec", "Vol"], [0.4f, 0.8f],
          null, [pal.accentAmber, pal.accentGreen], pal);
      break;
    }
  case BuiltinDeviceKind.DRUM_MACHINE: {
      // 4x2 (8 pad) grid on top + Pad preview / right-click Load WAV hint
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.top + dp(34));
      Rect gridRc = Rect(inner.left, dl.canvasRc.bottom + dp(6), inner.right, inner
          .bottom);
      const int cols = 4;
      const int rows = 2;
      const int gap = dp(5);
      const int pw = (gridRc.width - (cols - 1) * gap) / cols;
      const int ph = (gridRc.height - (rows - 1) * gap) / rows;
      foreach (pi; 0 .. 8) {
        const int col = pi % cols;
        const int row = pi / cols;
        const int x0 = gridRc.left + col * (pw + gap);
        const int y0 = gridRc.top + row * (ph + gap);
        dl.padRcs ~= Rect(x0, y0, x0 + pw, y0 + ph);
      }
      break;
    }
  case BuiltinDeviceKind.DR8_MODULE: {
      const int knobH = dp(68);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      dl.pills ~= DevicePillSpec(Rect(dl.canvasRc.right - dp(62),
          dl.canvasRc.top + dp(4), dl.canvasRc.right - dp(4), dl.canvasRc.top + dp(
          22)), "HIT", true, pal.accentOrange, 3, 60, 1.0f, 0);
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      const size_t cnt = plug ? (plug.params.length > 6 ? 6 : plug.params.length) : 0;
      uint[] ids;
      string[] lbls;
      float[] defs;
      foreach (i; 0 .. cnt) {
        ids ~= plug.params[i].id;
        lbls ~= plug.params[i].name;
        defs ~= plug.params[i].defaultValue;
      }
      appendKnobRow(dl.knobs, kArea, plug, ids, lbls, defs, null, null, pal);
      break;
    }
  case BuiltinDeviceKind.FILM: {
      // Sytrus-inspired FilM 6-Op FM Synth: Left tabbed MAIN/OP1..6/F1..3 | Right 6x12 Mod Matrix
      const int hdrH = dp(18);
      dl.auxRc = Rect(inner.left, inner.top, inner.right, inner.top + hdrH);
      Rect body = Rect(inner.left, dl.auxRc.bottom + dp(4), inner.right, inner
          .bottom);
      const int leftW = (body.width * 53) / 100;
      Rect leftRc = Rect(body.left, body.top, body.left + leftW, body.bottom);
      Rect rightRc = Rect(leftRc.right + dp(6), body.top, body.right, body.bottom);

      // Left Top Tab Row (MAIN, OP1..6, F1..3)
      const int tabH = dp(19);
      const int tabW = leftRc.width / 10;
      static immutable string[10] FTABS = [
        "MAIN", "OP1", "OP2", "OP3", "OP4", "OP5", "OP6", "F1", "F2", "F3"
      ];
      foreach (ti; 0 .. 10) {
        const uint tc = (ti == 0 || ti <= 6) ? 0x00D4B84A : 0x009B7EC8;
        dl.pills ~= DevicePillSpec(Rect(leftRc.left + ti * tabW, leftRc.top,
            leftRc.left + (ti + 1) * tabW - dp(1), leftRc.top + tabH),
            FTABS[ti], ui.filmTab == ti, tc, 2, 0, 0.0f, ti);
      }
      Rect leftBody = Rect(leftRc.left, leftRc.top + tabH + dp(4), leftRc.right, leftRc
          .bottom);
      if (ui.filmTab == 0) {
        // MAIN tab: Global knobs (Vol, Algo, Porta, Voices, Detune, Spread) + OP1 Gain Env
        const int kH = (leftBody.height * 46) / 100;
        appendKnobRow(dl.knobs, Rect(leftBody.left, leftBody.top,
            leftBody.right, leftBody.top + kH), plug, [
          265u, 264u, 270u, 267u, 268u, 269u
        ], ["Vol", "Algo", "Porta", "Voices", "Detune", "Spread"], [
          0.8f, 0.0f, 0.0f, 0.0f, 0.0f, 0.5f
        ], null, [
          0x00D4B84A, 0x00D4B84A, 0x00D4B84A, 0x009B7EC8, 0x009B7EC8, 0x009B7EC8
        ], pal);
        dl.canvasRc = Rect(leftBody.left, leftBody.top + kH + dp(4),
            leftBody.right, leftBody.bottom);
      } else if (ui.filmTab >= 1 && ui.filmTab <= 6) {
        // OP1..6 tab: Waveform buttons + Level/Ratio/Fine/FB/Pan + ADSR knobs & Env curve
        const int op = ui.filmTab - 1;
        const uint opBase = cast(uint)(op * 38);
        static immutable string[5] WAVES = ["Sin", "Saw", "Sq", "Tri", "Nse"];
        static immutable float[5] WNORMS = [0.0f, 0.3f, 0.5f, 0.7f, 0.9f];
        const float wVal = readPlugParam(plug, opBase + 0, 0.0f);
        const int curW = (wVal < 0.15f) ? 0 : (wVal < 0.4f ? 1 : (wVal < 0.6f ? 2 : (
            wVal < 0.8f ? 3 : 4)));
        const int ww = leftBody.width / 5;
        foreach (wi; 0 .. 5) {
          dl.pills ~= DevicePillSpec(Rect(leftBody.left + wi * ww, leftBody.top,
              leftBody.left + (wi + 1) * ww - dp(2), leftBody.top + dp(18)),
              WAVES[wi], curW == wi, 0x00D4B84A, 0, opBase + 0, WNORMS[wi], wi);
        }
        const int kTop = leftBody.top + dp(21);
        const int kH = (leftBody.bottom - kTop) / 2;
        appendKnobRow(dl.knobs, Rect(leftBody.left, kTop, leftBody.right,
            kTop + kH), plug, [
          opBase + 1, opBase + 2, opBase + 3, opBase + 8, opBase + 9
        ], ["Level", "Ratio", "Fine", "FB", "Pan"], [
          op == 0 ? 1.0f : 0.0f, 0.5f, 0.5f, 0.0f, 0.5f
        ], null, [0x00D4B84A, 0x00D4B84A, 0x00D4B84A, 0x009B7EC8, 0x009B7EC8], pal);
        const int envTop = kTop + kH + dp(2);
        const int envW = (leftBody.width * 38) / 100;
        dl.canvasRc = Rect(leftBody.left, envTop, leftBody.left + envW, leftBody
            .bottom);
        appendKnobRow(dl.knobs, Rect(dl.canvasRc.right + dp(4), envTop,
            leftBody.right, leftBody.bottom), plug, [
          opBase + 4, opBase + 5, opBase + 6, opBase + 7
        ], ["Atk", "Dec", "Sus", "Rel"], [0.0f, 0.2f, 0.7f, 0.3f], null,
            [0x00D4B84A, 0x00D4B84A, 0x00D4B84A, 0x00D4B84A], pal);
      } else {
        // F1..F3 tab: Filter Type + Cutoff/Res/EnvDpt/Mix + Filter Env curve
        const int f = ui.filmTab - 7;
        const uint fBase = cast(uint)(228 + f * 12);
        static immutable string[6] FNAMES = [
          "LP", "HP", "BP", "LS", "HS", "Bell"
        ];
        static immutable float[6] FNORMS = [0.0f, 0.2f, 0.4f, 0.6f, 0.8f, 1.0f];
        const float ft = readPlugParam(plug, fBase + 0, 0.0f);
        const int curFt = (ft < 0.1f) ? 0 : (ft < 0.3f ? 1 : (ft < 0.5f ?
            2 : (ft < 0.7f ? 3 : (ft < 0.9f ? 4 : 5))));
        const int fw = leftBody.width / 6;
        foreach (fi; 0 .. 6) {
          dl.pills ~= DevicePillSpec(Rect(leftBody.left + fi * fw, leftBody.top,
              leftBody.left + (fi + 1) * fw - dp(2), leftBody.top + dp(18)),
              FNAMES[fi], curFt == fi, 0x009B7EC8, 0, fBase + 0, FNORMS[fi], fi);
        }
        const int kTop = leftBody.top + dp(22);
        const int kH = (leftBody.bottom - kTop) / 2;
        appendKnobRow(dl.knobs, Rect(leftBody.left, kTop, leftBody.right,
            kTop + kH), plug, [fBase + 1, fBase + 2, fBase + 7, fBase + 8],
            ["Cutoff", "Reso", "EnvDpt", "Mix"], [1.0f, 0.0f, 0.5f, 1.0f],
            null, [0x009B7EC8, 0x009B7EC8, 0x00D4B84A, 0x009B7EC8], pal);
        dl.canvasRc = Rect(leftBody.left, kTop + kH + dp(4), leftBody.right, leftBody
            .bottom);
      }

      // Right half: Sytrus 6x12 Modulation Matrix + FM/RM switch
      dl.filmMatrixRc = rightRc;
      const bool isRm = readPlugParam(plug, 271, 0.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(rightRc.right - dp(46),
          rightRc.top + dp(2), rightRc.right - dp(4), rightRc.top + dp(18)),
          isRm ? "RM" : "FM", isRm, 0x00FF6644, 1, 271, 1.0f, 0);
      const int lblW = dp(16);
      const int hdrRowH = dp(16);
      const int gridX0 = rightRc.left + lblW + dp(2);
      const int gridY0 = rightRc.top + dp(20) + hdrRowH;
      const int gridW = rightRc.width - lblW - dp(6);
      const int gridH = rightRc.bottom - dp(6) - gridY0;
      const int cw = gridW / 12;
      const int ch = gridH / 6;
      foreach (r; 0 .. 6) {
        foreach (col; 0 .. 12) {
          const int x0 = gridX0 + col * cw;
          const int y0 = gridY0 + r * ch;
          dl.filmMatrixCells[r * 12 + col] = Rect(x0, y0, x0 + cw - dp(1), y0 + ch - dp(
              1));
        }
      }
      break;
    }
  case BuiltinDeviceKind.SYLPH: {
      // Hive / Sylenth1 dual-layer chassis (zero redundant preset bar; preset lives in wrapper dropdown):
      // [Left: PART A (Osc A + Filter A + AmpA/FiltA ADSR Bars)]
      // [Center: Serial FX Chain LCD + Selected FX Knobs + Sub/Punch/PlayMode/LFO/Master]
      // [Right: PART B (Osc B + Filter B + AmpB/FiltB ADSR Bars)]
      const uint CYAN = 0x0032B8FF;
      const uint AMBER = 0x00F59E0B;
      const uint GREEN = 0x0034D399;
      const uint PURPLE = 0x00A78BFA;

      // 3 Main Columns directly from inner.top: Part A (33%) | Center FX+Punch (34%) | Part B (33%)
      Rect colsRc = inner;
      const int sideW = (colsRc.width * 33) / 100;
      Rect colARc = Rect(colsRc.left, colsRc.top, colsRc.left + sideW, colsRc
          .bottom);
      Rect colBRc = Rect(colsRc.right - sideW, colsRc.top, colsRc.right, colsRc
          .bottom);
      Rect colCRc = Rect(colARc.right + dp(6), colsRc.top, colBRc.left - dp(6), colsRc
          .bottom);

      // Build Part A (colARc, base Osc=0, Filt=8, AmpEnv=13, FiltEnv=17) & Part B (colBRc, 21, 29, 34, 38)
      static immutable string[4] WAVES = ["SAW", "SQR", "TRI", "SIN"];
      static immutable float[4] WNORMS = [0.0f, 0.35f, 0.62f, 0.90f];
      static immutable string[4] FTYPES = ["LP24", "LP12", "BP12", "HP12"];
      static immutable float[4] FTNORMS = [0.0f, 0.35f, 0.62f, 0.88f];
      static immutable string[4] ADSR_LBLS = ["A", "D", "S", "R"];

      foreach (pi; 0 .. 2) {
        Rect pRc = (pi == 0) ? colARc : colBRc;
        const uint col = (pi == 0) ? CYAN : AMBER;
        const uint envCol = (pi == 0) ? GREEN : PURPLE;
        const uint oscB = (pi == 0) ? 0u : 21u;
        const uint fltB = (pi == 0) ? 8u : 29u;
        const uint ampB = (pi == 0) ? 13u : 34u;
        const uint fenB = (pi == 0) ? 17u : 38u;

        const int oscH = (pRc.height * 34) / 100;
        const int fltH = (pRc.height * 21) / 100;
        Rect oscCard = Rect(pRc.left, pRc.top, pRc.right, pRc.top + oscH);
        Rect fltCard = Rect(pRc.left, oscCard.bottom + dp(4), pRc.right,
            oscCard.bottom + dp(4) + fltH);
        Rect envCard = Rect(pRc.left, fltCard.bottom + dp(4), pRc.right, pRc
            .bottom);
        dl.sylphDeckRcs[pi * 3 + 0] = oscCard;
        dl.sylphDeckRcs[pi * 3 + 1] = fltCard;
        dl.sylphDeckRcs[pi * 3 + 2] = envCard;

        // OSC A / B pills + 2x3 knobs
        const float wv = readPlugParam(plug, oscB + 0, 0.0f);
        const int wi = (wv < 0.25f) ? 0 : (wv < 0.50f ? 1 : (wv < 0.75f ? 2 : 3));
        const bool retOn = readPlugParam(plug, oscB + 6, 0.0f) >= 0.5f;
        const int barTop = oscCard.top + dp(18);
        const int halfW = (oscCard.width - dp(12)) / 2;
        dl.pills ~= DevicePillSpec(Rect(oscCard.left + dp(4), barTop,
            oscCard.left + dp(4) + halfW, barTop + dp(17)), WAVES[wi], true,
            col, 0, oscB + 0, WNORMS[(wi + 1) % 4], wi);
        dl.pills ~= DevicePillSpec(Rect(oscCard.right - dp(4) - halfW, barTop,
            oscCard.right - dp(4), barTop + dp(17)), retOn ? "RETRIG" : "FREE",
            retOn, retOn ? AMBER : col, 1, oscB + 6, 1.0f, 0);

        const float octN = readPlugParam(plug, oscB + 1, pi == 0 ? 0.5f : 0.75f);
        const int octShow = cast(int)((octN - 0.5f) * 4.0f + (octN >= 0.5f ? 0.5f : -0.5f));
        const float semiN = readPlugParam(plug, oscB + 2, 0.5f);
        const int semiShow = cast(int)((semiN - 0.5f) * 24.0f + (semiN >= 0.5f ? 0.5f : -0.5f));
        const int uniShow = cast(int)(readPlugParam(plug, oscB + 3, pi == 0 ? 1.0f : 0.67f) * 6.0f + 0.5f) + 1;
        const int kTop = barTop + dp(19);
        const int kRowH = (oscCard.bottom - dp(3) - kTop) / 2;
        appendKnobRow(dl.knobs, Rect(oscCard.left + dp(2), kTop,
            oscCard.right - dp(2), kTop + kRowH), plug, [
          oscB + 1, oscB + 2, oscB + 3
        ], ["Oct", "Semi", "Unison"], [
          pi == 0 ? 0.5f : 0.75f, 0.5f, pi == 0 ? 1.0f : 0.67f
        ], [
          format("%+d", octShow), format("%+d", semiShow), format("%dv", uniShow)
        ], [col, col, col], pal);
        appendKnobRow(dl.knobs, Rect(oscCard.left + dp(2), kTop + kRowH,
            oscCard.right - dp(2), oscCard.bottom - dp(2)), plug, [
          oscB + 4, oscB + 5, oscB + 7
        ], ["Detune", "Stereo", "Vol"], [
          pi == 0 ? 0.38f : 0.46f, pi == 0 ? 0.88f : 0.92f, pi == 0 ? 0.86f : 0.58f
        ], null, [col, col, col], pal);

        // Independent FILTER A / FILTER B pill + 4 knobs
        const float ftv = readPlugParam(plug, fltB + 0, pi == 0 ? 0.0f : 0.35f);
        const int fti = (ftv < 0.25f) ? 0 : (ftv < 0.50f ? 1 : (ftv < 0.75f ? 2 : 3));
        const int fPillW = dp(40);
        Rect fBody = Rect(fltCard.left + dp(3), fltCard.top + dp(17),
            fltCard.right - dp(3), fltCard.bottom - dp(2));
        dl.pills ~= DevicePillSpec(Rect(fBody.left, fBody.middley - dp(10),
            fBody.left + fPillW, fBody.middley + dp(10)), FTYPES[fti], true,
            col, 0, fltB + 0, FTNORMS[(fti + 1) % 4], fti);
        const float fCutDef = pi == 0 ? 0.70f : 0.84f;
        const float fCutHz = 20.0f * powf(900.0f, readPlugParam(plug, fltB + 1, fCutDef));
        const float fEnvPct = (readPlugParam(plug, fltB + 4, pi == 0 ? 0.72f : 0.64f) - 0.5f) * 200.0f;
        appendKnobRow(dl.knobs, Rect(fBody.left + fPillW + dp(2), fBody.top,
            fBody.right, fBody.bottom), plug, [
          fltB + 1, fltB + 2, fltB + 3, fltB + 4
        ], ["Cutoff", "Reso", "Drive", "Env"], [
          fCutDef, pi == 0 ? 0.22f : 0.28f, pi == 0 ? 0.18f : 0.12f,
          pi == 0 ? 0.72f : 0.64f
        ], [formatFreq(fCutHz), null, null, format("%+.0f%%", fEnvPct)], [
          col, col, AMBER, col
        ], pal);

        // Visual ADSR Fader Bars (AMP Env & FILT Env side-by-side)
        const int envGap = dp(5);
        const int halfEnvW = (envCard.width - dp(8) - envGap) / 2;
        foreach (ei; 0 .. 2) {
          const uint eBase = (ei == 0) ? ampB : fenB;
          const uint barCol = (ei == 0) ? envCol : col;
          const int ex0 = envCard.left + dp(4) + ei * (halfEnvW + envGap);
          Rect eBox = Rect(ex0, envCard.top + dp(17), ex0 + halfEnvW, envCard
              .bottom - dp(4));
          const int crvH = dp(32);
          dl.sylphEnvCurveRcs[pi * 2 + ei] = Rect(eBox.left + dp(2), eBox.top,
              eBox.right - dp(2), eBox.top + crvH);
          Rect slArea = Rect(eBox.left + dp(2), eBox.top + crvH + dp(4),
              eBox.right - dp(2), eBox.bottom - dp(13));
          const int sw = slArea.width / 4;
          static immutable float[4] DEF_AMP = [0.15f, 0.72f, 0.78f, 0.58f];
          static immutable float[4] DEF_FLT = [0.10f, 0.70f, 0.44f, 0.58f];
          foreach (si; 0 .. 4) {
            const int sx0 = slArea.left + si * sw + dp(3);
            const int sx1 = slArea.left + (si + 1) * sw - dp(3);
            dl.sliders ~= DeviceSliderSpec(Rect(sx0, slArea.top, sx1,
                slArea.bottom), eBase + cast(uint)si, ADSR_LBLS[si], (ei == 0) ?
                DEF_AMP[si] : DEF_FLT[si], barCol);
          }
        }
      }

      // --- Center Column: Serial FX Chain LCD + Selected FX Controls + Sub/Punch/LFO/Master ---
      const int fxLcdH = (colCRc.height * 34) / 100;
      const int fxCtrlH = (colCRc.height * 21) / 100;
      Rect fxLcdCard = Rect(colCRc.left, colCRc.top, colCRc.right, colCRc.top + fxLcdH);
      Rect fxCtrlCard = Rect(colCRc.left, fxLcdCard.bottom + dp(4),
          colCRc.right, fxLcdCard.bottom + dp(4) + fxCtrlH);
      Rect punchCard = Rect(colCRc.left, fxCtrlCard.bottom + dp(4), colCRc.right, colCRc
          .bottom);
      dl.sylphDeckRcs[6] = fxLcdCard;
      dl.sylphDeckRcs[7] = fxCtrlCard;
      dl.sylphDeckRcs[8] = punchCard;

      // FX Chain LCD interior (`dl.canvasRc`) & 4 clickable routing blocks + Power LEDs
      dl.canvasRc = Rect(fxLcdCard.left + dp(5), fxLcdCard.top + dp(17),
          fxLcdCard.right - dp(5), fxLcdCard.bottom - dp(4));
      const int laneH = dp(42);
      Rect laneRc = Rect(dl.canvasRc.left + dp(4), dl.canvasRc.top + dp(4),
          dl.canvasRc.right - dp(4), dl.canvasRc.top + dp(4) + laneH);
      const int arrowW = dp(10);
      const int blkW = (laneRc.width - arrowW * 3) / 4;
      foreach (fi; 0 .. 4) {
        const int bx0 = laneRc.left + fi * (blkW + arrowW);
        Rect bRc = Rect(bx0, laneRc.top, bx0 + blkW, laneRc.bottom);
        dl.sylphFxBlockRcs[fi] = bRc;
        dl.sylphFxPowerRcs[fi] = Rect(bRc.right - dp(16), bRc.top + dp(2),
            bRc.right - dp(2), bRc.top + dp(15));
      }

      // Selected FX Controls Card (1 toggle pill + 3 dedicated knobs for ui.sylphFxTab)
      const int fxSel = (ui.sylphFxTab >= 0 && ui.sylphFxTab < 4) ? ui.sylphFxTab : 0;
      const uint fxBase = cast(uint)(55 + fxSel * 4);
      const bool fxOn = readPlugParam(plug, fxBase, fxSel > 0 ? 1.0f : 0.0f) >= 0.5f;
      static immutable uint[4] FX_COLS = [
        0x00F59E0B, 0x0032B8FF, 0x0034D399, 0x00A78BFA
      ];
      static immutable string[3][4] FX_KNOB_NAMES = [
        ["Drive", "Tone", "Mix"], ["Rate", "Depth", "Mix"], [
          "Time", "Fdbk", "Mix"
        ], ["Size", "Damp", "Mix"],
      ];
      static immutable float[3][4] FX_KNOB_DEFS = [
        [0.20f, 0.60f, 0.25f], [0.35f, 0.55f, 0.36f], [0.58f, 0.44f, 0.32f],
        [0.72f, 0.28f, 0.30f],
      ];
      Rect fxBody = Rect(fxCtrlCard.left + dp(4), fxCtrlCard.top + dp(17),
          fxCtrlCard.right - dp(4), fxCtrlCard.bottom - dp(2));
      const int fxPillW = dp(48);
      dl.pills ~= DevicePillSpec(Rect(fxBody.left, fxBody.middley - dp(10),
          fxBody.left + fxPillW, fxBody.middley + dp(10)), fxOn ?
          "ON" : "BYPASS", fxOn, FX_COLS[fxSel], 1, fxBase, 1.0f, 0);
      appendKnobRow(dl.knobs, Rect(fxBody.left + fxPillW + dp(4), fxBody.top,
          fxBody.right, fxBody.bottom), plug, [fxBase + 1, fxBase + 2,
        fxBase + 3],
          FX_KNOB_NAMES[fxSel], FX_KNOB_DEFS[fxSel], null, [
            FX_COLS[fxSel], FX_COLS[fxSel], FX_COLS[fxSel]
      ], pal);

      // Bottom Center Card: Sub / Click / Kick Pitch Snap + LFO / Glide / Vol + PlayMode pill in header
      const float pmVal = readPlugParam(plug, 52, 0.0f);
      const int pmIdx = (pmVal < 0.34f) ? 0 : (pmVal < 0.67f ? 1 : 2);
      static immutable string[3] PMODES = ["POLY", "MONO", "LEGA"];
      static immutable float[3] PMODE_NORMS = [0.0f, 0.50f, 0.85f];
      dl.pills ~= DevicePillSpec(Rect(punchCard.right - dp(48),
          punchCard.top + dp(3), punchCard.right - dp(4), punchCard.top + dp(17)),
          PMODES[pmIdx], pmIdx > 0, AMBER, 0, 52, PMODE_NORMS[(pmIdx + 1) % 3], pmIdx);
      Rect pBody = Rect(punchCard.left + dp(4), punchCard.top + dp(18),
          punchCard.right - dp(4), punchCard.bottom - dp(2));
      const int pRowH = pBody.height / 2;
      Rect rPunch = Rect(pBody.left, pBody.top, pBody.right, pBody.top + pRowH);
      Rect rMod = Rect(pBody.left, rPunch.bottom, pBody.right, pBody.bottom);

      const float swv = readPlugParam(plug, 42, 0.0f);
      const int swi = (swv < 0.34f) ? 0 : (swv < 0.67f ? 1 : 2);
      static immutable string[3] SUBWAVES = ["SIN", "TRI", "SQR"];
      static immutable float[3] SUBNORMS = [0.0f, 0.50f, 0.85f];
      const int subPW = dp(38);
      dl.pills ~= DevicePillSpec(Rect(rPunch.left, rPunch.middley - dp(10),
          rPunch.left + subPW, rPunch.middley + dp(10)), SUBWAVES[swi], true,
          AMBER, 0, 42, SUBNORMS[(swi + 1) % 3], swi);
      const int pSt = cast(int)((readPlugParam(plug, 46, 0.5f) - 0.5f) * 96.0f + 0.5f);
      const float pDecMs = 4.0f * powf(125.0f, readPlugParam(plug, 47, 0.25f));
      appendKnobRow(dl.knobs, Rect(rPunch.left + subPW + dp(2), rPunch.top,
          rPunch.right, rPunch.bottom), plug, [44u, 45u, 46u, 47u, 48u],
          ["Sub", "Click", "P.Amt", "P.Dec", "P.Crv"], [
            0.24f, 0.08f, 0.50f, 0.25f, 0.25f
      ], [null, null, format("%+dst", pSt), format("%.0fms", pDecMs), null],
          [AMBER, AMBER, AMBER, AMBER, AMBER], pal);

      appendKnobRow(dl.knobs, rMod, plug, [49u, 50u, 51u, 53u, 54u], [
        "LFO", "L>Pit", "L>Cut", "Glide", "Vol"
      ], [0.32f, 0.05f, 0.12f, 0.06f, 0.75f], null, [
        PURPLE, PURPLE, PURPLE, CYAN, AMBER
      ], pal);
      break;
    }
  case BuiltinDeviceKind.AUX: {
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.top + dp(56));
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(6), inner.right, inner
          .bottom);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u], ["Gain", "Pan"], [
        0.8f, 0.5f
      ], null, [pal.accentCyan, pal.accentOrange], pal);
      break;
    }
  case BuiltinDeviceKind.FLARE: {
      // Top bar: 6 routing topology pills + 3 oversampling pills (1x/2x/4x)
      static immutable string[6] ROUTE_NAMES = [
        "Single", "Serial", "Parallel", "3-Band", "M-S", "Feedback"
      ];
      static immutable string[3] OS_NAMES = ["1x", "2x", "4x"];
      static immutable string[7] CURVE_NAMES = [
        "Soft", "Tube", "Tape", "Hard", "Fold", "Bit", "Diode"
      ];
      static immutable uint[3] STAGE_COLS = [0x00F59E0B, 0x00F97316, 0x0038BDF8];

      const int topH = dp(22);
      const int botH = dp(58);
      Rect topBar = Rect(inner.left, inner.top, inner.right, inner.top + topH);
      const int osW = dp(104);
      Rect routeRc = Rect(topBar.left, topBar.top, topBar.right - osW - dp(6), topBar
          .bottom);
      Rect osRc = Rect(routeRc.right + dp(6), topBar.top, topBar.right, topBar
          .bottom);

      const int curRoute = cast(int)(readPlugParam(plug, 0, 0.0f) * 5.0f + 0.5f);
      const int rw = routeRc.width / 6;
      foreach (ri; 0 .. 6) {
        const int rx = routeRc.left + ri * rw;
        dl.pills ~= DevicePillSpec(Rect(rx + dp(1), routeRc.top, rx + rw - dp(1),
            routeRc.bottom), ROUTE_NAMES[ri], curRoute == ri, pal.accentOrange,
            0, 0u, cast(float)ri / 5.0f, ri, true);
      }
      const int curOs = cast(int)(readPlugParam(plug, 1, 0.5f) * 2.0f + 0.5f);
      const int ow = osRc.width / 3;
      foreach (oi; 0 .. 3) {
        const int ox = osRc.left + oi * ow;
        dl.pills ~= DevicePillSpec(Rect(ox + dp(1), osRc.top, ox + ow - dp(1),
            osRc.bottom), OS_NAMES[oi], curOs == oi, pal.accentCyan, 0, 1u,
            cast(float)oi * 0.5f, oi, true);
      }

      // Middle: 3 side-by-side Saturation Stage Cards (each has curve cycler pill + canvas + 3 knobs)
      dl.canvasRc = Rect(inner.left, topBar.bottom + dp(5), inner.right,
          inner.bottom - botH - dp(4));
      const int stageW = dl.canvasRc.width / 3;
      foreach (s; 0 .. 3) {
        const int sx0 = dl.canvasRc.left + s * stageW + dp(2);
        const int sx1 = dl.canvasRc.left + (s + 1) * stageW - dp(2);
        const uint basePid = cast(uint)(2 + s * 4);
        const int cIdx = cast(int)(readPlugParam(plug, basePid, 0.0f) * 6.0f + 0.5f);
        const int safeC = (cIdx >= 0 && cIdx < 7) ? cIdx : 0;
        dl.pills ~= DevicePillSpec(Rect(sx1 - dp(54), dl.canvasRc.top + dp(3),
            sx1 - dp(3), dl.canvasRc.top + dp(19)), CURVE_NAMES[safeC], true,
            STAGE_COLS[s], 0, basePid, cast(float)((safeC + 1) % 7) / 6.0f, s, true);
        Rect sKnobRc = Rect(sx0 + dp(2), dl.canvasRc.bottom - dp(52), sx1 - dp(2),
            dl.canvasRc.bottom - dp(2));
        const float drv = readPlugParam(plug, basePid + 1, s == 0 ? 0.35f : 0.0f);
        const float bias = readPlugParam(plug, basePid + 2, 0.5f);
        const float mix = readPlugParam(plug, basePid + 3, s == 0 ? 1.0f : 0.0f);
        appendKnobRow(dl.knobs, sKnobRc, plug, [
          basePid + 1, basePid + 2, basePid + 3
        ], ["Drive", "Bias", "Mix"], [
          s == 0 ? 0.35f : 0.0f, 0.5f, s == 0 ? 1.0f : 0.0f
        ], [
          formatPercent(drv), format("%+.0f%%", (bias - 0.5f) * 200.0f),
          formatPercent(mix)
        ], [STAGE_COLS[s], STAGE_COLS[s], STAGE_COLS[s]], pal);
      }

      // Bottom global strip: Output Gain, Dry/Wet + Routing-specific Xover or Feedback knobs
      dl.footerRc = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      const float outG = readPlugParam(plug, 19, 0.5f);
      const float dryWet = readPlugParam(plug, 20, 1.0f);
      if (curRoute == 3) {
        const float xl = readPlugParam(plug, 14, 0.3f);
        const float xh = readPlugParam(plug, 15, 0.7f);
        appendKnobRow(dl.knobs, dl.footerRc, plug, [14u, 15u, 19u, 20u],
            ["Xover Lo", "Xover Hi", "Output", "Dry/Wet"], [
              0.3f, 0.7f, 0.5f, 1.0f
        ], [
              formatFreq(50.0f * powf(20.0f, xl)),
              formatFreq(500.0f * powf(20.0f, xh)),
              formatDb((outG - 0.5f) * 36.0f), formatPercent(dryWet)
        ], [pal.accentCyan, pal.accentCyan, pal.accentOrange, pal.accentGreen], pal);
      } else if (curRoute == 5) {
        const float fb = readPlugParam(plug, 16, 0.0f);
        const float fbf = readPlugParam(plug, 17, 0.5f);
        appendKnobRow(dl.knobs, dl.footerRc, plug, [16u, 17u, 19u, 20u],
            ["Feedback", "FB Freq", "Output", "Dry/Wet"], [
              0.0f, 0.5f, 0.5f, 1.0f
        ], [
              formatPercent(fb), formatFreq(eqNormToFreq(fbf)),
              formatDb((outG - 0.5f) * 36.0f), formatPercent(dryWet)
        ], [pal.accentRed, pal.accentRed, pal.accentOrange, pal.accentGreen], pal);
      } else {
        appendKnobRow(dl.knobs, dl.footerRc, plug, [19u, 20u], [
          "Output", "Dry/Wet"
        ], [0.5f, 1.0f], [formatDb((outG - 0.5f) * 36.0f),
          formatPercent(dryWet)], [pal.accentOrange, pal.accentGreen], pal);
      }
      break;
    }
  case BuiltinDeviceKind.VELOFILTER: {
      static immutable string[9] MODE_NAMES = [
        "LP12", "LP24", "HP12", "HP24", "BP12", "BP24", "Notch", "Comb", "Morph"
      ];
      const int topH = dp(20);
      const int botH = dp(116);
      Rect topBar = Rect(inner.left, inner.top, inner.right, inner.top + topH);
      const int curMode = cast(int)(readPlugParam(plug, 0, 0.0f) * 8.0f + 0.5f);
      const int mw = topBar.width / 9;
      foreach (mi; 0 .. 9) {
        const int mx = topBar.left + mi * mw;
        dl.pills ~= DevicePillSpec(Rect(mx + dp(1), topBar.top, mx + mw - dp(1),
            topBar.bottom), MODE_NAMES[mi], curMode == mi, pal.accentCyan, 0,
            0u, cast(float)mi / 8.0f, mi, true);
      }

      dl.canvasRc = Rect(inner.left, topBar.bottom + dp(5), inner.right,
          inner.bottom - botH - dp(4));
      dl.footerRc = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);

      const int rowH = dl.footerRc.height / 2;
      Rect row1 = Rect(dl.footerRc.left, dl.footerRc.top, dl.footerRc.right,
          dl.footerRc.top + rowH);
      Rect row2 = Rect(dl.footerRc.left, dl.footerRc.top + rowH,
          dl.footerRc.right, dl.footerRc.bottom);

      // Row 1: Filter core (Cutoff, Resonance, Drive, Morph, Dry/Wet)
      const float cut = readPlugParam(plug, 1, 0.75f);
      const float res = readPlugParam(plug, 2, 0.15f);
      const float drv = readPlugParam(plug, 3, 0.0f);
      const float mrp = readPlugParam(plug, 4, 0.0f);
      const float mix = readPlugParam(plug, 13, 1.0f);
      appendKnobRow(dl.knobs, row1, plug, [1u, 2u, 3u, 4u, 13u], [
        "Cutoff", "Reso", "Drive", "Morph", "Mix"
      ], [0.75f, 0.15f, 0.0f, 0.0f, 1.0f], [
        formatFreq(eqNormToFreq(cut)), formatPercent(res),
        format("+%.1fdB", drv * 24.0f), formatPercent(mrp), formatPercent(mix)
      ], [
        pal.accentCyan, pal.accentOrange, pal.accentRed, pal.accentPurple,
        pal.accentGreen
      ], pal);

      // Row 2: LFO Sync pill + LFO (Rate, Depth, Phase) + EnvFollower (Amount, Attack, Release)
      const bool syncOn = readPlugParam(plug, 6, 0.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(row2.left + dp(2), row2.top + dp(14),
          row2.left + dp(44), row2.top + dp(34)), "Sync", syncOn,
          pal.accentOrange, 1, 6u, syncOn ? 0.0f : 1.0f, 0, true);
      Rect modKnobs = Rect(row2.left + dp(48), row2.top, row2.right, row2.bottom);
      const float lfoR = readPlugParam(plug, 5, 0.25f);
      const float lfoA = readPlugParam(plug, 7, 0.5f);
      const float lfoP = readPlugParam(plug, 8, 0.0f);
      const float envA = readPlugParam(plug, 9, 0.5f);
      const float envAtk = readPlugParam(plug, 10, 0.1f);
      const float envRel = readPlugParam(plug, 11, 0.3f);
      appendKnobRow(dl.knobs, modKnobs, plug, [5u, 7u, 8u, 9u, 10u, 11u],
          ["LFO Rate", "LFO Amt", "Phase", "Env Amt", "Env Atk", "Env Rel"],
          [0.25f, 0.5f, 0.0f, 0.5f,
            0.1f, 0.3f], [
            format("%.1fHz", 0.1f * powf(200.0f, lfoR)),
            format("%+.0f%%", (lfoA - 0.5f) * 200.0f),
            format("%.0f°", lfoP * 360.0f),
            format("%+.0f%%", (envA - 0.5f) * 200.0f),
            formatMsFromExp(envAtk, 1.0f, 100.0f),
            formatMsFromExp(envRel, 10.0f, 100.0f)
      ], [
            pal.accentOrange, pal.accentOrange, pal.accentOrange,
            pal.accentGreen, pal.accentGreen, pal.accentGreen
      ], pal);
      break;
    }
  case BuiltinDeviceKind.GATOR: {
      const int botH = dp(116);
      const int rightW = dp(86);
      Rect topRc = Rect(inner.left, inner.top, inner.right, inner.bottom - botH - dp(
          4));
      dl.canvasRc = Rect(topRc.left, topRc.top, topRc.right - rightW - dp(6), topRc
          .bottom);
      dl.auxRc = Rect(dl.canvasRc.right + dp(6), topRc.top, topRc.right, topRc
          .bottom);
      dl.footerRc = Rect(inner.left, topRc.bottom + dp(4), inner.right, inner
          .bottom);

      // Right toggle column: Flip & Lookahead toggles
      const bool flipOn = readPlugParam(plug, 8, 0.0f) >= 0.5f;
      const bool laOn = readPlugParam(plug, 7, 0.0f) >= 0.1f;
      dl.pills ~= DevicePillSpec(Rect(dl.auxRc.left + dp(3),
          dl.auxRc.top + dp(24), dl.auxRc.right - dp(3), dl.auxRc.top + dp(44)), "Flip Duck",
          flipOn, pal.accentOrange, 1, 8u, flipOn ? 0.0f : 1.0f, 0, true);
      dl.pills ~= DevicePillSpec(Rect(dl.auxRc.left + dp(3),
          dl.auxRc.top + dp(48), dl.auxRc.right - dp(3), dl.auxRc.top + dp(68)), laOn ? "LA: 5ms" : "LA: Off",
          laOn, pal.accentCyan, 0, 7u, laOn ? 0.0f : 0.5f, 1, true);

      const int rowH = dl.footerRc.height / 2;
      Rect row1 = Rect(dl.footerRc.left, dl.footerRc.top, dl.footerRc.right,
          dl.footerRc.top + rowH);
      Rect row2 = Rect(dl.footerRc.left, dl.footerRc.top + rowH,
          dl.footerRc.right, dl.footerRc.bottom);
      const float thr = readPlugParam(plug, 0, 0.625f);
      const float ret = readPlugParam(plug, 1, 0.25f);
      const float rat = readPlugParam(plug, 2, 1.0f);
      const float flr = readPlugParam(plug, 3, 0.0f);
      const float atk = readPlugParam(plug, 4, 0.1f);
      const float hld = readPlugParam(plug, 5, 0.1f);
      const float rel = readPlugParam(plug, 6, 0.25f);
      const float la = readPlugParam(plug, 7, 0.0f);
      const float hpf = readPlugParam(plug, 9, 0.0f);
      const float lpf = readPlugParam(plug, 10, 1.0f);
      appendKnobRow(dl.knobs, row1, plug, [0u, 1u, 2u, 3u, 4u], [
        "Thresh", "Return", "Ratio", "Floor", "Attack"
      ], [0.625f, 0.25f, 1.0f, 0.0f, 0.1f], [
        format("%.0fdB", thr * 80.0f - 80.0f), format("%.1fdB", ret * 24.0f),
        formatRatio(rat), format("%.0fdB", flr * 80.0f - 80.0f),
        formatMsFromExp(atk, 0.1f, 1000.0f)
      ], [
        pal.accentGreen, pal.accentCyan, pal.accentOrange, pal.accentRed,
        pal.accentOrange
      ], pal);
      appendKnobRow(dl.knobs, row2, plug, [5u, 6u, 7u, 9u, 10u], [
        "Hold", "Release", "Lookahd", "SC HPF", "SC LPF"
      ], [0.1f, 0.25f, 0.0f, 0.0f, 1.0f], [
        format("%.0fms", hld * 500.0f), formatMsFromExp(rel, 5.0f, 400.0f),
        format("%.1fms", la * 10.0f), formatFreq(20.0f * powf(100.0f, hpf)),
        formatFreq(500.0f * powf(40.0f, lpf))
      ], [
        pal.accentOrange, pal.accentOrange, pal.accentCyan, pal.accentPurple,
        pal.accentPurple
      ], pal);
      break;
    }
  case BuiltinDeviceKind.TRIM: {
      static immutable string[4] CH_NAMES = ["Stereo", "Left", "Right", "Swap"];
      const int topH = dp(22);
      const int midH = dp(28);
      Rect topBar = Rect(inner.left, inner.top, inner.right, inner.top + topH);
      const int phW = dp(86);
      Rect chRc = Rect(topBar.left, topBar.top, topBar.right - phW - dp(6), topBar
          .bottom);
      Rect phRc = Rect(chRc.right + dp(6), topBar.top, topBar.right, topBar
          .bottom);

      const int chMode = cast(int)(readPlugParam(plug, 3, 0.0f) * 3.0f + 0.5f);
      const int cw = chRc.width / 4;
      foreach (ci; 0 .. 4) {
        const int cx = chRc.left + ci * cw;
        dl.pills ~= DevicePillSpec(Rect(cx + dp(1), chRc.top, cx + cw - dp(1),
            chRc.bottom), CH_NAMES[ci], chMode == ci, pal.accentCyan, 0, 3u,
            cast(float)ci / 3.0f, ci, true);
      }
      const bool invL = readPlugParam(plug, 1, 0.0f) >= 0.5f;
      const bool invR = readPlugParam(plug, 2, 0.0f) >= 0.5f;
      const int pw = phRc.width / 2;
      dl.pills ~= DevicePillSpec(Rect(phRc.left + dp(1), phRc.top,
          phRc.left + pw - dp(1), phRc.bottom), "Ø L", invL, pal.accentOrange,
          1, 1u, invL ? 0.0f : 1.0f, 0, true);
      dl.pills ~= DevicePillSpec(Rect(phRc.left + pw + dp(1), phRc.top,
          phRc.right - dp(1), phRc.bottom), "Ø R", invR, pal.accentOrange, 1,
          2u, invR ? 0.0f : 1.0f, 1, true);

      // Middle utility strip: Bass Mono toggle + DC HPF toggle + compact Gain/Width LCD
      Rect midBar = Rect(inner.left, topBar.bottom + dp(6), inner.right,
          topBar.bottom + dp(6) + midH);
      const bool bmOn = readPlugParam(plug, 5, 0.0f) >= 0.5f;
      const bool dcOn = readPlugParam(plug, 7, 0.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(midBar.left, midBar.top + dp(3),
          midBar.left + dp(78), midBar.bottom - dp(3)), "Bass Mono", bmOn,
          pal.accentGreen, 1, 5u, bmOn ? 0.0f : 1.0f, 2, true);
      dl.pills ~= DevicePillSpec(Rect(midBar.left + dp(82), midBar.top + dp(3),
          midBar.left + dp(146), midBar.bottom - dp(3)), "DC HPF", dcOn,
          pal.accentCyan, 1, 7u, dcOn ? 0.0f : 1.0f, 3, true);
      dl.canvasRc = Rect(midBar.left + dp(152), midBar.top, midBar.right, midBar
          .bottom);

      // Bottom studio knob strip: Gain (±36 dB), Width (0-400%), Bass Mono Hz
      dl.footerRc = Rect(inner.left, midBar.bottom + dp(6), inner.right, inner
          .bottom);
      const float g = readPlugParam(plug, 0, 0.5f);
      const float w = readPlugParam(plug, 4, 0.25f);
      const float bmHz = readPlugParam(plug, 6, 0.3f);
      appendKnobRow(dl.knobs, dl.footerRc, plug, [0u, 4u, 6u], [
        "Gain", "Width", "Bass Hz"
      ], [0.5f, 0.25f, 0.3f], [
        formatDb((g - 0.5f) * 72.0f), format("%.0f%%", w * 400.0f),
        formatFreq(50.0f * powf(10.0f, bmHz))
      ], [pal.accentOrange, pal.accentCyan, pal.accentGreen], pal);
      break;
    }
  case BuiltinDeviceKind.SPECTRA: {
      const int meterW = dp(136);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right - meterW - dp(6), inner
          .bottom);
      dl.auxRc = Rect(dl.canvasRc.right + dp(6), inner.top, inner.right, inner
          .bottom);
      const bool frozen = readPlugParam(plug, 0, 0.0f) >= 0.5f;
      const int btnY = dl.auxRc.bottom - dp(24);
      const int halfW = (dl.auxRc.width - dp(8)) / 2;
      dl.pills ~= DevicePillSpec(Rect(dl.auxRc.left + dp(3), btnY,
          dl.auxRc.left + dp(3) + halfW, dl.auxRc.bottom - dp(3)), "Freeze",
          frozen, pal.accentCyan, 1, 0u, frozen ? 0.0f : 1.0f, 0, true);
      dl.pills ~= DevicePillSpec(Rect(dl.auxRc.left + dp(5) + halfW, btnY,
          dl.auxRc.right - dp(3), dl.auxRc.bottom - dp(3)), "Reset", false,
          pal.accentOrange, 1, 1u, 1.0f, 1, true);
      break;
    }
  case BuiltinDeviceKind.CHROMA: {
      const int botH = dp(62);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - botH - dp(
          5));
      dl.footerRc = Rect(inner.left, dl.canvasRc.bottom + dp(5), inner.right, inner
          .bottom);
      const float refN = readPlugParam(plug, 0, 0.5f);
      const float refHz = 415.0f + refN * 50.0f;
      Rect knobRc = Rect(dl.footerRc.left, dl.footerRc.top,
          dl.footerRc.left + dp(120), dl.footerRc.bottom);
      appendKnobRow(dl.knobs, knobRc, plug, [0u], ["Ref A4"], [0.5f],
          [format("%.1fHz", refHz)], [pal.accentCyan], pal);
      dl.pills ~= DevicePillSpec(Rect(knobRc.right + dp(8),
          dl.footerRc.top + dp(18), knobRc.right + dp(82), dl.footerRc.top + dp(40)),
          "440 Hz", (refHz >= 439.5f && refHz <= 440.5f), pal.accentGreen, 0, 0u, 0.5f,
          0, true);
      break;
    }
  case BuiltinDeviceKind.CHRONOCUT: {
      static immutable string[12] TIME_PRESETS = [
        "Bypass", "Half-Time", "1/2 Stut", "Reverse", "Tape Stop", "Scratch",
        "1/4 Time", "1/4 Stut", "1/8 Glitch", "Rev Half", "Fast Stop", "2x Fast"
      ];
      static immutable string[12] VOL_PRESETS = [
        "Flat", "Sidechain", "1/8 Gate", "1/16 Gate", "Sync Gate",
        "Half Swell",
        "1/8 Chop", "1/16 Chop", "Offbt Duck", "Triplet", "Fade Out", "Mute"
      ];
      const int topH = dp(20);
      const int padGridH = dp(48);
      const int botH = dp(60);

      // Top bar: Time/Vol curve view tabs (left) + 1 Bar / 2 Bars cycle sync (right)
      Rect topBar = Rect(inner.left, inner.top, inner.right, inner.top + topH);
      dl.pills ~= DevicePillSpec(Rect(topBar.left, topBar.top,
          topBar.left + dp(82), topBar.bottom), "Time Curve",
          ui.chronoCurveTab == 0, pal.accentCyan, 2, 0u, 0.0f, 0, true);
      dl.pills ~= DevicePillSpec(Rect(topBar.left + dp(86), topBar.top,
          topBar.left + dp(164), topBar.bottom), "Vol Curve",
          ui.chronoCurveTab == 1, pal.accentOrange, 2, 0u, 0.0f, 1, true);

      const bool twoBars = readPlugParam(plug, 4, 1.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(topBar.right - dp(112), topBar.top,
          topBar.right - dp(58), topBar.bottom), "1 Bar", !twoBars,
          pal.accentGreen, 0, 4u, 0.0f, 0, true);
      dl.pills ~= DevicePillSpec(Rect(topBar.right - dp(54), topBar.top,
          topBar.right, topBar.bottom), "2 Bars", twoBars, pal.accentGreen, 0, 4u,
          1.0f, 1, true);

      // Interactive 2-bar breakpoint curve editor canvas
      dl.canvasRc = Rect(inner.left, topBar.bottom + dp(5), inner.right,
          inner.bottom - padGridH - botH - dp(10));

      // 12-slot preset trigger pad grid (2 rows x 6 cols)
      dl.auxRc = Rect(inner.left, dl.canvasRc.bottom + dp(5), inner.right,
          dl.canvasRc.bottom + dp(5) + padGridH);
      const bool isVol = (ui.chronoCurveTab == 1);
      const uint slotPid = isVol ? 1u : 0u;
      const int activeSlot = cast(int)(readPlugParam(plug, slotPid, 0.0f) * 11.0f + 0.5f);
      const int padW = dl.auxRc.width / 6;
      const int padH = dl.auxRc.height / 2;
      foreach (si; 0 .. 12) {
        const int col = si % 6;
        const int row = si / 6;
        const int px0 = dl.auxRc.left + col * padW + dp(1);
        const int py0 = dl.auxRc.top + row * padH + dp(1);
        const int px1 = (col == 5) ? (dl.auxRc.right - dp(1)) : (px0 + padW - dp(
            2));
        const int py1 = py0 + padH - dp(2);
        const string lbl = isVol ? VOL_PRESETS[si] : TIME_PRESETS[si];
        dl.pills ~= DevicePillSpec(Rect(px0, py0, px1, py1), lbl,
            activeSlot == si, isVol ? pal.accentOrange : pal.accentCyan, 0,
            slotPid, cast(float)si / 11.0f, si, true);
      }

      // Bottom Mix / Smoothing controls
      dl.footerRc = Rect(inner.left, dl.auxRc.bottom + dp(5), inner.right, inner
          .bottom);
      const float tMix = readPlugParam(plug, 2, 1.0f);
      const float vMix = readPlugParam(plug, 3, 1.0f);
      const float sm = readPlugParam(plug, 5, 0.2f);
      const float dw = readPlugParam(plug, 6, 1.0f);
      appendKnobRow(dl.knobs, dl.footerRc, plug, [2u, 3u, 5u, 6u], [
        "Time Mix", "Vol Mix", "Smooth", "Dry/Wet"
      ], [1.0f, 1.0f, 0.2f, 1.0f], [
        formatPercent(tMix), formatPercent(vMix),
        format("%.1fms", 0.5f + sm * 19.5f), formatPercent(dw)
      ], [pal.accentCyan, pal.accentOrange, pal.accentPurple, pal.accentGreen], pal);
      break;
    }
  case BuiltinDeviceKind.AETHERVERB: {
      static immutable string[4] AV_MODES = [
        "Serial", "Parallel", "Algo", "Conv"
      ];
      static immutable string[8] PD_DIVS = [
        "1/64", "1/32", "1/32D", "1/16", "1/16D", "1/8", "1/8D", "1/4"
      ];
      const int topH = dp(20);
      const int botH = dp(116);
      const int auxW = dp(82);

      // Top bar: Routing mode selector (left) + Freeze / Shimmer ±12st / PD Sync toggles (right)
      Rect topBar = Rect(inner.left, inner.top, inner.right, inner.top + topH);
      const int modeAreaW = dp(216);
      const int curMode = cast(int)(readPlugParam(plug, 0, 0.0f) * 3.0f + 0.5f);
      const int mw = modeAreaW / 4;
      foreach (mi; 0 .. 4) {
        const int mx = topBar.left + mi * mw;
        dl.pills ~= DevicePillSpec(Rect(mx + dp(1), topBar.top, mx + mw - dp(1),
            topBar.bottom), AV_MODES[mi], curMode == mi, pal.accentPurple, 0,
            0u, cast(float)mi / 3.0f, mi, true);
      }

      const bool freezeOn = readPlugParam(plug, 6, 0.0f) >= 0.5f;
      const bool shimUp = readPlugParam(plug, 5, 1.0f) >= 0.5f;
      const bool pdSync = readPlugParam(plug, 8, 0.0f) >= 0.5f;
      const int rRight = topBar.right;
      dl.pills ~= DevicePillSpec(Rect(rRight - dp(188), topBar.top,
          rRight - dp(128), topBar.bottom), "Freeze", freezeOn, pal.accentCyan,
          1, 6u, freezeOn ? 0.0f : 1.0f, 0, true);
      dl.pills ~= DevicePillSpec(Rect(rRight - dp(124), topBar.top,
          rRight - dp(64), topBar.bottom), shimUp ? "+12 st" : "-12 st", shimUp,
          pal.accentOrange, 1, 5u, shimUp ? 0.0f : 1.0f, 1, true);
      dl.pills ~= DevicePillSpec(Rect(rRight - dp(60), topBar.top, rRight,
          topBar.bottom), "PD Sync", pdSync, pal.accentGreen, 1, 8u, pdSync ? 0.0f : 1.0f,
          2, true);

      // Middle: Reverb decay/shimmer canvas (left) + IR/FDN blend vertical fader & ducking card (right)
      Rect midRc = Rect(inner.left, topBar.bottom + dp(5), inner.right, inner
          .bottom - botH - dp(5));
      dl.canvasRc = Rect(midRc.left, midRc.top, midRc.right - auxW - dp(6), midRc
          .bottom);
      dl.auxRc = Rect(dl.canvasRc.right + dp(6), midRc.top, midRc.right, midRc
          .bottom);

      Rect blendFaderRc = Rect(dl.auxRc.left + dp(10), dl.auxRc.top + dp(18),
          dl.auxRc.left + dp(32), dl.auxRc.bottom - dp(16));
      dl.sliders ~= DeviceSliderSpec(blendFaderRc, 1u, "IR/FDN", 0.5f, pal
          .accentPurple);

      // Bottom: 2 rows of knobs (Row 1: Decay, Damping, Shimmer, Mod; Row 2: Pre-Delay, Ducking, Mix)
      dl.footerRc = Rect(inner.left, midRc.bottom + dp(5), inner.right, inner
          .bottom);
      const int rowH = dl.footerRc.height / 2;
      Rect row1 = Rect(dl.footerRc.left, dl.footerRc.top, dl.footerRc.right,
          dl.footerRc.top + rowH);
      Rect row2 = Rect(dl.footerRc.left, dl.footerRc.top + rowH,
          dl.footerRc.right, dl.footerRc.bottom);

      const float dec = readPlugParam(plug, 2, 0.7f);
      const float dmp = readPlugParam(plug, 3, 0.3f);
      const float shm = readPlugParam(plug, 4, 0.0f);
      const float mod = readPlugParam(plug, 9, 0.25f);
      const float pd = readPlugParam(plug, 7, 0.05f);
      const float dck = readPlugParam(plug, 10, 0.0f);
      const float mix = readPlugParam(plug, 11, 0.4f);

      int pdIdx = cast(int)(pd * 7.0f + 0.5f);
      if (pdIdx < 0)
        pdIdx = 0;
      if (pdIdx > 7)
        pdIdx = 7;
      const string pdStr = pdSync ? PD_DIVS[pdIdx] : format("%.0fms", pd * 250.0f);

      appendKnobRow(dl.knobs, row1, plug, [2u, 3u, 4u, 9u], [
        "Decay", "Damping", "Shimmer", "Mod"
      ], [0.7f, 0.3f, 0.0f, 0.25f], [
        formatPercent(dec), formatPercent(dmp), formatPercent(shm),
        formatPercent(mod)
      ], [pal.accentPurple, pal.accentCyan, pal.accentOrange, pal.accentGreen], pal);
      appendKnobRow(dl.knobs, row2, plug, [7u, 10u, 11u], [
        "Pre-Dly", "Ducking", "Mix"
      ], [0.05f, 0.0f, 0.4f], [pdStr, formatPercent(dck), formatPercent(mix)],
        [pal.accentCyan, pal.accentOrange, pal.accentGreen], pal);
      break;
    }
  case BuiltinDeviceKind.KASSET: {
      static immutable string[3] KS_MODES = ["Dual", "Ping-Pong", "M-S"];
      static immutable string[16] KS_DIVS = [
        "1/32T", "1/32", "1/16T", "1/32D", "1/16", "1/8T", "1/16D", "1/8",
        "1/4T", "1/8D", "1/4", "1/2T", "1/4D", "1/2", "3/4", "1 Bar"
      ];
      const int topH = dp(20);
      const int botH = dp(116);

      // Top bar: Routing selector (Dual / Ping-Pong / M-S) + Tempo Sync toggle
      Rect topBar = Rect(inner.left, inner.top, inner.right, inner.top + topH);
      const int curMode = cast(int)(readPlugParam(plug, 0, 0.0f) * 2.0f + 0.5f);
      const int modeAreaW = dp(216);
      const int mw = modeAreaW / 3;
      foreach (mi; 0 .. 3) {
        const int mx = topBar.left + mi * mw;
        dl.pills ~= DevicePillSpec(Rect(mx + dp(1), topBar.top, mx + mw - dp(1),
            topBar.bottom), KS_MODES[mi], curMode == mi, pal.accentOrange, 0,
            0u, cast(float)mi / 2.0f, mi, true);
      }
      const bool syncOn = readPlugParam(plug, 1, 1.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(topBar.right - dp(72), topBar.top,
          topBar.right, topBar.bottom), "Sync", syncOn, pal.accentGreen, 1, 1u,
          syncOn ? 0.0f : 1.0f, 0, true);

      // Middle: Tape deck aesthetic window
      dl.canvasRc = Rect(inner.left, topBar.bottom + dp(5), inner.right,
          inner.bottom - botH - dp(5));

      // Bottom: 2 rows of 6 knobs
      dl.footerRc = Rect(inner.left, dl.canvasRc.bottom + dp(5), inner.right, inner
          .bottom);
      const int rowH = dl.footerRc.height / 2;
      Rect row1 = Rect(dl.footerRc.left, dl.footerRc.top, dl.footerRc.right,
          dl.footerRc.top + rowH);
      Rect row2 = Rect(dl.footerRc.left, dl.footerRc.top + rowH,
          dl.footerRc.right, dl.footerRc.bottom);

      const float tL = readPlugParam(plug, 2, 10.0f / 15.0f);
      const float tR = readPlugParam(plug, 3, 10.0f / 15.0f);
      const float fb = readPlugParam(plug, 4, 0.45f);
      const float sat = readPlugParam(plug, 5, 0.3f);
      const float wow = readPlugParam(plug, 6, 0.2f);
      const float flt = readPlugParam(plug, 7, 0.15f);
      const float dif = readPlugParam(plug, 8, 0.2f);
      const float hp = readPlugParam(plug, 9, 0.15f);
      const float lp = readPlugParam(plug, 10, 0.75f);
      const float res = readPlugParam(plug, 11, 0.1f);
      const float dck = readPlugParam(plug, 12, 0.0f);
      const float mix = readPlugParam(plug, 13, 0.35f);

      int idxL = cast(int)(tL * 15.0f + 0.5f);
      int idxR = cast(int)(tR * 15.0f + 0.5f);
      if (idxL < 0)
        idxL = 0;
      if (idxL > 15)
        idxL = 15;
      if (idxR < 0)
        idxR = 0;
      if (idxR > 15)
        idxR = 15;
      const string strL = syncOn ? KS_DIVS[idxL] : format("%.0fms", powf(2000.0f, tL));
      const string strR = syncOn ? KS_DIVS[idxR] : format("%.0fms", powf(2000.0f, tR));

      appendKnobRow(dl.knobs, row1, plug, [2u, 3u, 4u, 5u, 6u, 7u], [
        "Time L", "Time R", "Feedbk", "Tape Sat", "Wow", "Flutter"
      ], [10.0f / 15.0f, 10.0f / 15.0f, 0.45f, 0.3f, 0.2f, 0.15f], [
        strL, strR, formatPercent(fb * 0.95f), formatPercent(sat),
        formatPercent(wow), formatPercent(flt)
      ], [
        pal.accentOrange, pal.accentOrange, pal.accentRed, pal.accentOrange,
        pal.accentCyan, pal.accentCyan
      ], pal);
      appendKnobRow(dl.knobs, row2, plug, [8u, 9u, 10u, 11u, 12u, 13u],
          ["Diffuse", "HP Freq", "LP Freq", "Reso", "Ducking", "Mix"], [
            0.2f, 0.15f, 0.75f, 0.1f, 0.0f, 0.35f
      ], [
            formatPercent(dif), formatFreq(20.0f * powf(100.0f, hp)),
            formatFreq(1000.0f * powf(20.0f, lp)), formatPercent(res),
            formatPercent(dck), formatPercent(mix)
      ], [
            pal.accentPurple, pal.accentCyan, pal.accentCyan, pal.accentOrange,
            pal.accentOrange, pal.accentGreen
      ], pal);
      break;
    }
  case BuiltinDeviceKind.DRIFTSHIFT: {
      static immutable string[3] DS_MODES = ["Pitch", "Freq", "Ring"];
      const int topH = dp(20);
      const int botH = dp(66);

      // Top bar: Mode tabs (Pitch / Freq / Ring) + MIDI Track toggle
      Rect topBar = Rect(inner.left, inner.top, inner.right, inner.top + topH);
      const int curMode = cast(int)(readPlugParam(plug, 0, 0.0f) * 2.0f + 0.5f);
      const int modeAreaW = dp(210);
      const int mw = modeAreaW / 3;
      foreach (mi; 0 .. 3) {
        const int mx = topBar.left + mi * mw;
        dl.pills ~= DevicePillSpec(Rect(mx + dp(1), topBar.top, mx + mw - dp(1),
            topBar.bottom), DS_MODES[mi], curMode == mi, pal.accentCyan, 0, 0u,
            cast(float)mi / 2.0f, mi, true);
      }
      const bool midiTrk = readPlugParam(plug, 5, 0.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(topBar.right - dp(86), topBar.top,
          topBar.right, topBar.bottom), "MIDI Track", midiTrk,
          pal.accentOrange, 1, 5u, midiTrk ? 0.0f : 1.0f, 0, true);

      // Middle: Large Semitone / Hz LCD readout canvas
      dl.canvasRc = Rect(inner.left, topBar.bottom + dp(5), inner.right,
          inner.bottom - botH - dp(5));

      // Bottom: 6 knobs (Semitones, Fine, Formant, Freq Hz, Feedback, Mix)
      dl.footerRc = Rect(inner.left, dl.canvasRc.bottom + dp(5), inner.right, inner
          .bottom);
      const float stN = readPlugParam(plug, 1, 0.5f);
      const float fnN = readPlugParam(plug, 2, 0.5f);
      const float fmN = readPlugParam(plug, 3, 0.0f);
      const float fqN = readPlugParam(plug, 4, 0.5f);
      const float fbN = readPlugParam(plug, 6, 0.0f);
      const float mxN = readPlugParam(plug, 7, 1.0f);

      const float stVal = (stN - 0.5f) * 48.0f;
      const float ctVal = (fnN - 0.5f) * 200.0f;
      const float fqVal = (curMode == 2) ? (fqN * 2000.0f) : ((fqN - 0.5f) * 2000.0f);
      const string fqStr = (curMode == 2) ? format("%.0fHz", fqVal) : format("%+.0fHz",
          fqVal);

      appendKnobRow(dl.knobs, dl.footerRc, plug, [1u, 2u, 3u, 4u, 6u, 7u],
          ["Semi", "Fine", "Formant", "Freq Hz", "Feedbk", "Mix"], [
            0.5f, 0.5f, 0.0f, 0.5f, 0.0f, 1.0f
      ], [
            format("%+.1fst", stVal), format("%+.0fct", ctVal),
            formatPercent(fmN),
            fqStr, formatPercent(fbN * 0.85f), formatPercent(mxN)
      ], [
            pal.accentCyan, pal.accentCyan, pal.accentPurple, pal.accentOrange,
            pal.accentRed, pal.accentGreen
      ], pal);
      break;
    }
  case BuiltinDeviceKind.PRISM_WT: {
      static immutable string[6] PW_BANKS = [
        "Basic", "Analog", "Digital", "Vocal", "FM", "Custom"
      ];
      static immutable string[6] PW_WARPS = [
        "None", "Sync", "Fold", "Bend", "PWM", "FM"
      ];
      static immutable string[4] PW_UNI_MODES = [
        "Classic", "Shimmer", "Noise", "Phase"
      ];
      static immutable string[3] PW_ROUTES = ["Serial", "Parallel", "Split"];
      static immutable string[5] PW_FTYPES = [
        "LP12", "LP24", "HP12", "BP12", "Notch"
      ];

      const int gap = dp(6);
      const int topOscH = dp(164);
      const int midRowH = dp(122);
      const int modBarH = dp(32);

      // Top Row: Osc A (left half) + Osc B (right half)
      Rect topRow = Rect(inner.left, inner.top, inner.right, inner.top + topOscH);
      const int halfW = (topRow.width - gap) / 2;
      Rect[2] oscCards = [
        Rect(topRow.left, topRow.top, topRow.left + halfW, topRow.bottom),
        Rect(topRow.left + halfW + gap, topRow.top, topRow.right, topRow.bottom)
      ];
      foreach (oi; 0 .. 2) {
        const uint base = oi == 0 ? 0u : 9u;
        const uint accent = oi == 0 ? pal.accentCyan : pal.accentOrange;
        Rect oc = oscCards[oi];
        const int curBank = cast(int)(readPlugParam(plug, base + 0u, 0.0f) * 5.0f + 0.5f);
        const int bankW = (oc.width - dp(8)) / 6;
        foreach (bi; 0 .. 6) {
          const int bx = oc.left + dp(4) + bi * bankW;
          dl.pills ~= DevicePillSpec(Rect(bx + dp(1), oc.top + dp(16),
              bx + bankW - dp(1), oc.top + dp(32)), PW_BANKS[bi], curBank == bi,
              accent, 0, base + 0u, cast(float)bi / 5.0f, bi, true);
        }
        dl.prismOscCanvasRcs[oi] = Rect(oc.left + dp(6), oc.top + dp(35),
            oc.right - dp(6), oc.bottom - dp(56));
        Rect knobArea = Rect(oc.left + dp(4), oc.bottom - dp(54),
            oc.right - dp(4), oc.bottom - dp(2));
        const float pos = readPlugParam(plug, base + 1u, 0.0f);
        const float wmN = readPlugParam(plug, base + 2u, 0.0f);
        const int wmIdx = cast(int)(wmN * 5.0f + 0.5f);
        const float wAmt = readPlugParam(plug, base + 3u, 0.0f);
        const float lvl = readPlugParam(plug, base + 7u, oi == 0 ? 0.8f : 0.0f);
        appendKnobRow(dl.knobs, knobArea, plug, [
          base + 1u, base + 2u, base + 3u, base + 7u
        ], ["Morph", "Warp", "W.Amt", "Level"], [
          0.0f, 0.0f, 0.0f, oi == 0 ? 0.8f : 0.0f
        ], [
          formatPercent(pos), PW_WARPS[wmIdx < 6 ? wmIdx : 0],
          formatPercent(wAmt), formatPercent(lvl)
        ], [accent, pal.accentPurple, pal.accentPurple, pal.accentGreen], pal);
      }

      // Middle Row: Left = Dual ZDF Filter A/B, Right = 3 ADSR Envelopes + Unison bar
      Rect midRow = Rect(inner.left, topRow.bottom + gap, inner.right,
          topRow.bottom + gap + midRowH);
      const int filtW = (midRow.width * 52) / 100;
      dl.canvasRc = Rect(midRow.left, midRow.top, midRow.left + filtW, midRow
          .bottom);
      dl.auxRc = Rect(dl.canvasRc.right + gap, midRow.top, midRow.right, midRow
          .bottom);

      // Dual ZDF Filter routing pills + Filter 1 & 2 knobs
      const int curRoute = cast(int)(readPlugParam(plug, 35u, 0.0f) * 2.0f + 0.5f);
      const int rPillW = dp(56);
      foreach (ri; 0 .. 3) {
        const int rx = dl.canvasRc.right - dp(4) - (3 - ri) * (rPillW + dp(2));
        dl.pills ~= DevicePillSpec(Rect(rx, dl.canvasRc.top + dp(3), rx + rPillW,
            dl.canvasRc.top + dp(19)), PW_ROUTES[ri], curRoute == ri,
            pal.accentGreen, 0, 35u, cast(float)ri / 2.0f, ri, true);
      }
      const int f1Type = cast(int)(readPlugParam(plug, 27u, 0.25f) * 4.0f + 0.5f);
      const int f2Type = cast(int)(readPlugParam(plug, 31u, 0.0f) * 4.0f + 0.5f);
      const float f1Cut = readPlugParam(plug, 28u, 0.85f);
      const float f1Res = readPlugParam(plug, 29u, 0.15f);
      const float f1Drv = readPlugParam(plug, 30u, 0.0f);
      const float f2Cut = readPlugParam(plug, 32u, 1.0f);
      const float f2Res = readPlugParam(plug, 33u, 0.0f);
      const float f2Drv = readPlugParam(plug, 34u, 0.0f);
      Rect fRow1 = Rect(dl.canvasRc.left + dp(4), dl.canvasRc.top + dp(22),
          dl.canvasRc.right - dp(4), dl.canvasRc.top + dp(70));
      Rect fRow2 = Rect(dl.canvasRc.left + dp(4), dl.canvasRc.top + dp(71),
          dl.canvasRc.right - dp(4), dl.canvasRc.bottom - dp(2));
      appendKnobRow(dl.knobs, fRow1, plug, [27u, 28u, 29u, 30u], [
        "F1 Typ", "F1 Cut", "F1 Res", "F1 Drv"
      ], [0.25f, 0.85f, 0.15f, 0.0f], [
        PW_FTYPES[f1Type < 5 ? f1Type : 0],
        formatFreq(20.0f * powf(1000.0f, f1Cut)), formatPercent(f1Res),
        formatPercent(f1Drv)
      ], [pal.accentCyan, pal.accentCyan, pal.accentOrange, pal.accentRed], pal);
      appendKnobRow(dl.knobs, fRow2, plug, [31u, 32u, 33u, 34u], [
        "F2 Typ", "F2 Cut", "F2 Res", "F2 Drv"
      ], [0.0f, 1.0f, 0.0f, 0.0f], [
        PW_FTYPES[f2Type < 5 ? f2Type : 0],
        formatFreq(20.0f * powf(1000.0f, f2Cut)), formatPercent(f2Res),
        formatPercent(f2Drv)
      ], [pal.accentPurple, pal.accentPurple, pal.accentOrange, pal.accentRed], pal);

      // Right card: 3 ADSR mini-envelopes + tab pills + A/D/S/R knobs for selected env
      const int eSel = (ui.prismEnvTab >= 0 && ui.prismEnvTab < 3) ? ui
        .prismEnvTab : 0;
      const int eTabW = (dl.auxRc.width - dp(12)) / 3;
      foreach (ei; 0 .. 3) {
        const int ex = dl.auxRc.left + dp(6) + ei * eTabW;
        dl.pills ~= DevicePillSpec(Rect(ex + dp(1), dl.auxRc.top + dp(4),
            ex + eTabW - dp(1), dl.auxRc.top + dp(20)), format("Env %d",
            ei + 1),
            eSel == ei, ei == 0 ? pal.accentGreen : (ei == 1 ? pal.accentCyan
              : pal.accentPurple), 2, 0u, 0.0f, ei, true);
        dl.prismEnvCurveRcs[ei] = Rect(ex + dp(2), dl.auxRc.top + dp(23),
            ex + eTabW - dp(2), dl.auxRc.top + dp(62));
      }
      const uint eBase = cast(uint)(36 + eSel * 4);
      const float ea = readPlugParam(plug, eBase + 0u, 0.02f);
      const float ed = readPlugParam(plug, eBase + 1u, 0.25f);
      const float es = readPlugParam(plug, eBase + 2u, 0.8f);
      const float er = readPlugParam(plug, eBase + 3u, 0.25f);
      Rect eKnobRc = Rect(dl.auxRc.left + dp(4), dl.auxRc.top + dp(65),
          dl.auxRc.right - dp(4), dl.auxRc.bottom - dp(2));
      appendKnobRow(dl.knobs, eKnobRc, plug, [
        eBase + 0u, eBase + 1u, eBase + 2u, eBase + 3u
      ], ["Attack", "Decay", "Sustain", "Release"], [0.02f, 0.25f, 0.8f,
        0.25f], [
        formatPercent(ea), formatPercent(ed), formatPercent(es), formatPercent(er)
      ], [pal.accentGreen, pal.accentCyan, pal.accentOrange, pal.accentPurple], pal);

      // Bottom: Unison bar + Sub/Noise/Master knobs + 8-slot Mod Matrix summary bar
      dl.prismModMatrixRc = Rect(inner.left, inner.bottom - modBarH, inner.right, inner
          .bottom);
      dl.footerRc = Rect(inner.left, midRow.bottom + gap, inner.right,
          dl.prismModMatrixRc.top - gap);
      const float uV = readPlugParam(plug, 23u, 0.0f);
      const float uM = readPlugParam(plug, 24u, 0.0f);
      const float uD = readPlugParam(plug, 25u, 0.25f);
      const float uS = readPlugParam(plug, 26u, 0.5f);
      const float subL = readPlugParam(plug, 20u, 0.0f);
      const float noiL = readPlugParam(plug, 22u, 0.0f);
      const float vol = readPlugParam(plug, 78u, 0.75f);
      const int uVoices = 1 + cast(int)(uV * 7.0f + 0.5f);
      const int uModeIdx = cast(int)(uM * 3.0f + 0.5f);
      appendKnobRow(dl.knobs, dl.footerRc, plug, [
        23u, 24u, 25u, 26u, 20u, 22u, 78u
      ], ["Voices", "U.Mode", "Detune", "Spread", "Sub", "Noise", "Volume"],
        [0.0f, 0.0f, 0.25f, 0.5f, 0.0f, 0.0f, 0.75f], [
          format("%dv", uVoices), PW_UNI_MODES[uModeIdx < 4 ? uModeIdx : 0],
          formatPercent(uD), formatPercent(uS), formatPercent(subL),
          formatPercent(noiL), formatPercent(vol)
      ], [
          pal.accentCyan, pal.accentPurple, pal.accentOrange, pal.accentCyan,
          pal.accentGreen, pal.accentOrange, pal.accentGreen
      ], pal);
      break;
    }
  case BuiltinDeviceKind.NEBULA: {
      static immutable string[3] NB_MODES = ["Classic", "Loop", "Cloud"];
      static immutable string[4] NB_WINS = ["Hann", "Tukey", "Tri", "Perc"];
      const int topH = dp(20);
      const int botH = dp(116);

      // Top bar: Mode tabs (Classic / Loop / Cloud), Window shape pills, Live Capture arm button
      Rect topBar = Rect(inner.left, inner.top, inner.right, inner.top + topH);
      const int curMode = cast(int)(readPlugParam(plug, 0u, 0.0f) * 2.0f + 0.5f);
      const int mw = dp(56);
      foreach (mi; 0 .. 3) {
        const int mx = topBar.left + mi * (mw + dp(2));
        dl.pills ~= DevicePillSpec(Rect(mx, topBar.top, mx + mw, topBar.bottom),
            NB_MODES[mi], curMode == mi, pal.accentCyan, 0, 0u, cast(float)mi / 2.0f,
            mi, true);
      }
      const int curWin = cast(int)(readPlugParam(plug, 7u, 0.0f) * 3.0f + 0.5f);
      const int ww = dp(44);
      const int winStart = topBar.left + dp(180);
      foreach (wi; 0 .. 4) {
        const int wx = winStart + wi * (ww + dp(2));
        dl.pills ~= DevicePillSpec(Rect(wx, topBar.top, wx + ww, topBar.bottom),
            NB_WINS[wi], curWin == wi, pal.accentPurple, 0, 7u, cast(float)wi / 3.0f,
            wi, true);
      }
      const bool liveCap = readPlugParam(plug, 9u, 0.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(topBar.right - dp(76), topBar.top,
          topBar.right, topBar.bottom), "Live Cap", liveCap, pal.accentRed, 1,
          9u, liveCap ? 0.0f : 1.0f, 0, true);

      // Center: Sample waveform + Grain Position & Spray overlay canvas
      dl.canvasRc = Rect(inner.left, topBar.bottom + dp(5), inner.right,
          inner.bottom - botH - dp(5));

      // Bottom: 2 rows of 6 knobs
      dl.footerRc = Rect(inner.left, dl.canvasRc.bottom + dp(5), inner.right, inner
          .bottom);
      const int rowH = dl.footerRc.height / 2;
      Rect row1 = Rect(dl.footerRc.left, dl.footerRc.top, dl.footerRc.right,
          dl.footerRc.top + rowH);
      Rect row2 = Rect(dl.footerRc.left, dl.footerRc.top + rowH,
          dl.footerRc.right, dl.footerRc.bottom);

      const float pos = readPlugParam(plug, 1u, 0.25f);
      const float spr = readPlugParam(plug, 2u, 0.1f);
      const float gsz = readPlugParam(plug, 3u, 0.35f);
      const float den = readPlugParam(plug, 4u, 0.45f);
      const float pit = readPlugParam(plug, 5u, 0.5f);
      const float pRnd = readPlugParam(plug, 6u, 0.0f);
      const float pan = readPlugParam(plug, 8u, 0.5f);
      const float cut = readPlugParam(plug, 14u, 0.9f);
      const float res = readPlugParam(plug, 15u, 0.1f);
      const float atk = readPlugParam(plug, 10u, 0.1f);
      const float rel = readPlugParam(plug, 13u, 0.35f);
      const float vol = readPlugParam(plug, 17u, 0.8f);

      appendKnobRow(dl.knobs, row1, plug, [1u, 2u, 3u, 4u, 5u, 6u], [
        "Pos", "Spray", "Size", "Density", "Pitch", "P.Rand"
      ], [0.25f, 0.1f, 0.35f, 0.45f, 0.5f, 0.0f], [
        formatPercent(pos), formatPercent(spr),
        format("%.0fms", 10.0f + gsz * 490.0f), format("%.1fHz",
            1.0f + den * 59.0f), format("%+.1fst", (pit - 0.5f) * 48.0f),
        formatPercent(pRnd)
      ], [
        pal.accentCyan, pal.accentPurple, pal.accentOrange, pal.accentGreen,
        pal.accentCyan, pal.accentPurple
      ], pal);
      appendKnobRow(dl.knobs, row2, plug, [8u, 14u, 15u, 10u, 13u, 17u],
          ["PanSprd", "Cutoff", "Reso", "Attack", "Release", "Volume"], [
            0.5f, 0.9f, 0.1f, 0.1f, 0.35f, 0.8f
      ], [
            formatPercent(pan), formatFreq(20.0f * powf(1000.0f, cut)),
            formatPercent(res), formatPercent(atk), formatPercent(rel),
            formatPercent(vol)
      ], [
            pal.accentCyan, pal.accentOrange, pal.accentRed, pal.accentGreen,
            pal.accentGreen, pal.accentGreen
      ], pal);
      break;
    }
  case BuiltinDeviceKind.RESONA: {
      static immutable string[4] RS_EXCITERS = [
        "Mallet", "Pick", "Noise", "Bow"
      ];
      static immutable string[4] RS_MATS = ["Harm", "Marimba", "Bell", "Plate"];
      const int topH = dp(20);
      const int botH = dp(116);

      // Top bar: Resonator mode (String / 16-Mode), Exciter (Mallet/Pick/Noise/Bow), Material
      Rect topBar = Rect(inner.left, inner.top, inner.right, inner.top + topH);
      const bool isModal = readPlugParam(plug, 0u, 0.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(topBar.left, topBar.top,
          topBar.left + dp(52), topBar.bottom), "String", !isModal,
          pal.accentCyan, 0, 0u, 0.0f, 0, true);
      dl.pills ~= DevicePillSpec(Rect(topBar.left + dp(54), topBar.top,
          topBar.left + dp(112), topBar.bottom), "16-Mode", isModal,
          pal.accentOrange, 0, 0u, 1.0f, 1, true);

      const int curExc = cast(int)(readPlugParam(plug, 1u, 0.0f) * 3.0f + 0.5f);
      const int ew = dp(46);
      const int excStart = topBar.left + dp(122);
      foreach (ei; 0 .. 4) {
        const int ex = excStart + ei * (ew + dp(2));
        dl.pills ~= DevicePillSpec(Rect(ex, topBar.top, ex + ew, topBar.bottom),
            RS_EXCITERS[ei], curExc == ei, pal.accentGreen, 0, 1u, cast(float)ei / 3.0f,
            ei, true);
      }

      const int curMat = cast(int)(readPlugParam(plug, 9u, 0.0f) * 3.0f + 0.5f);
      const int mw = dp(48);
      const int matStart = topBar.right - 4 * (mw + dp(2)) + dp(2);
      foreach (mi; 0 .. 4) {
        const int mx = matStart + mi * (mw + dp(2));
        dl.pills ~= DevicePillSpec(Rect(mx, topBar.top, mx + mw, topBar.bottom),
            RS_MATS[mi], curMat == mi, pal.accentPurple, 0, 9u, cast(float)mi / 3.0f,
            mi, true);
      }

      // Center: 16-mode modal partial bargraph / string waveguide display
      dl.canvasRc = Rect(inner.left, topBar.bottom + dp(5), inner.right,
          inner.bottom - botH - dp(5));

      // Bottom: 2 rows of 6 knobs
      dl.footerRc = Rect(inner.left, dl.canvasRc.bottom + dp(5), inner.right, inner
          .bottom);
      const int rowH = dl.footerRc.height / 2;
      Rect row1 = Rect(dl.footerRc.left, dl.footerRc.top, dl.footerRc.right,
          dl.footerRc.top + rowH);
      Rect row2 = Rect(dl.footerRc.left, dl.footerRc.top + rowH,
          dl.footerRc.right, dl.footerRc.bottom);

      const float eLvl = readPlugParam(plug, 2u, 0.8f);
      const float hard = readPlugParam(plug, 3u, 0.5f);
      const float eTm = readPlugParam(plug, 4u, 0.25f);
      const float dmp = readPlugParam(plug, 5u, 0.3f);
      const float brt = readPlugParam(plug, 6u, 0.7f);
      const float dec = readPlugParam(plug, 7u, 0.65f);
      const float rel = readPlugParam(plug, 8u, 0.35f);
      const float inh = readPlugParam(plug, 10u, 0.0f);
      const float spr = readPlugParam(plug, 11u, 0.5f);
      const float wid = readPlugParam(plug, 12u, 0.4f);
      const float tun = readPlugParam(plug, 13u, 0.5f);
      const float vol = readPlugParam(plug, 14u, 0.8f);

      appendKnobRow(dl.knobs, row1, plug, [2u, 3u, 4u, 5u, 6u, 7u], [
        "Exc Lvl", "Hardns", "Exc Tm", "Damping", "Bright", "Decay"
      ], [0.8f, 0.5f, 0.25f, 0.3f, 0.7f, 0.65f], [
        formatPercent(eLvl), formatPercent(hard), formatPercent(eTm),
        formatPercent(dmp), formatPercent(brt), formatPercent(dec)
      ], [
        pal.accentGreen, pal.accentOrange, pal.accentCyan, pal.accentCyan,
        pal.accentOrange, pal.accentPurple
      ], pal);
      appendKnobRow(dl.knobs, row2, plug, [8u, 10u, 11u, 12u, 13u, 14u],
          ["Release", "Inharm", "Spread", "Width", "Tune", "Volume"], [
            0.35f, 0.0f, 0.5f, 0.4f, 0.5f, 0.8f
      ], [
            formatPercent(rel), formatPercent(inh), formatPercent(spr),
            formatPercent(wid), format("%+.0fct", (tun - 0.5f) * 200.0f),
            formatPercent(vol)
      ], [
            pal.accentPurple, pal.accentRed, pal.accentOrange, pal.accentCyan,
            pal.accentCyan, pal.accentGreen
      ], pal);
      break;
    }
  case BuiltinDeviceKind.HARMONIA: {
      const int topH = dp(20);
      const int botH = dp(116);

      // Top bar: Resynthesize action button (actionKind 4 -> onLoadSample)
      Rect topBar = Rect(inner.left, inner.top, inner.right, inner.top + topH);
      dl.pills ~= DevicePillSpec(Rect(topBar.right - dp(98), topBar.top,
          topBar.right, topBar.bottom), "Resynthesize", true, pal.accentOrange,
          4, 0u, 0.0f, 0, true);

      // Center: 128-partial harmonic spectrum bargraph + Spectral Filter curve overlay
      dl.canvasRc = Rect(inner.left, topBar.bottom + dp(5), inner.right,
          inner.bottom - botH - dp(5));

      // Bottom: 2 rows of 7 knobs
      dl.footerRc = Rect(inner.left, dl.canvasRc.bottom + dp(5), inner.right, inner
          .bottom);
      const int rowH = dl.footerRc.height / 2;
      Rect row1 = Rect(dl.footerRc.left, dl.footerRc.top, dl.footerRc.right,
          dl.footerRc.top + rowH);
      Rect row2 = Rect(dl.footerRc.left, dl.footerRc.top + rowH,
          dl.footerRc.right, dl.footerRc.bottom);

      const float cut = readPlugParam(plug, 0u, 0.75f);
      const float res = readPlugParam(plug, 1u, 0.15f);
      const float wid = readPlugParam(plug, 2u, 0.5f);
      const float slp = readPlugParam(plug, 3u, 0.5f);
      const float tlt = readPlugParam(plug, 10u, 0.5f);
      const float blA = readPlugParam(plug, 8u, 0.0f);
      const float blR = readPlugParam(plug, 9u, 0.0f);

      const float prs = readPlugParam(plug, 4u, 0.5f);
      const float hMx = readPlugParam(plug, 5u, 0.0f);
      const float hEO = readPlugParam(plug, 6u, 0.5f);
      const float hOc = readPlugParam(plug, 7u, 0.0f);
      const float atk = readPlugParam(plug, 11u, 0.02f);
      const float rel = readPlugParam(plug, 14u, 0.3f);
      const float vol = readPlugParam(plug, 16u, 0.8f);

      appendKnobRow(dl.knobs, row1, plug, [0u, 1u, 2u, 3u, 10u, 8u, 9u],
          ["Cutoff", "Reso", "Width", "Slope", "Tilt", "Blur A", "Blur R"],
          [0.75f, 0.15f, 0.5f, 0.5f, 0.5f,
            0.0f, 0.0f], [
            formatFreq(40.0f * powf(400.0f, cut)), formatPercent(res),
            formatPercent(wid), formatPercent(slp),
            format("%+.0f%%", (tlt - 0.5f) * 200.0f), formatPercent(blA),
            formatPercent(blR)
      ], [
            pal.accentCyan, pal.accentOrange, pal.accentCyan, pal.accentPurple,
            pal.accentOrange, pal.accentPurple, pal.accentPurple
      ], pal);
      appendKnobRow(dl.knobs, row2, plug, [4u, 5u, 6u, 7u, 11u, 14u, 16u],
          ["Prism", "HrmMix", "EvnOdd", "Octave", "Attack", "Release", "Volume"], [
            0.5f, 0.0f, 0.5f, 0.0f, 0.02f, 0.3f, 0.8f
      ], [
            format("%+.0f%%", (prs - 0.5f) * 200.0f), formatPercent(hMx),
            format("%+.0f%%", (hEO - 0.5f) * 200.0f), formatPercent(hOc),
            formatPercent(atk), formatPercent(rel), formatPercent(vol)
      ], [
            pal.accentOrange, pal.accentCyan, pal.accentCyan, pal.accentPurple,
            pal.accentGreen, pal.accentGreen, pal.accentGreen
      ], pal);
      break;
    }
  case BuiltinDeviceKind.KUMI: {
      // Top header bar: 8 Macro Knobs (M1..M8, params 0..7)
      const int macroH = dp(76);
      const int routeH = dp(24);
      const int ctrlH = dp(64);
      Rect macroRc = Rect(inner.left, inner.top, inner.right, inner.top + macroH);
      uint[8] mIds = [0u, 1u, 2u, 3u, 4u, 5u, 6u, 7u];
      string[8] mLbls = ["M1", "M2", "M3", "M4", "M5", "M6", "M7", "M8"];
      float[8] mDefs = [0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f];
      string[8] mVals;
      uint[8] mCols = [
        pal.accentOrange, pal.accentCyan, pal.accentGreen, pal.accentPurple,
        pal.accentOrange, pal.accentCyan, pal.accentGreen, pal.accentPurple
      ];
      foreach (mi; 0 .. 8) {
        const float mv = readPlugParam(plug, cast(uint)mi, 0.0f);
        mVals[mi] = formatPercent(mv);
      }
      appendKnobRow(dl.knobs, macroRc, plug, mIds, mLbls, mDefs, mVals, mCols, pal);

      // Middle bar: Routing Mode tabs (Parallel / Serial / 3-Band Split) + Enable toggle
      Rect routeBar = Rect(inner.left, macroRc.bottom + dp(4), inner.right,
          macroRc.bottom + dp(4) + routeH);
      const int routeIdx = cast(int)(readPlugParam(plug, 8u, 0.0f) * 2.0f + 0.5f);
      static immutable string[3] ROUTE_LBLS = [
        "Parallel", "Serial", "3-Band Split"
      ];
      static immutable float[3] ROUTE_VALS = [0.0f, 0.5f, 1.0f];
      const int tabW = dp(92);
      foreach (ri; 0 .. 3) {
        Rect tRc = Rect(routeBar.left + ri * (tabW + dp(4)), routeBar.top,
            routeBar.left + ri * (tabW + dp(4)) + tabW, routeBar.bottom);
        dl.pills ~= DevicePillSpec(tRc, ROUTE_LBLS[ri], routeIdx == ri, ri == 2 ?
            pal.accentCyan : pal.accentOrange, 0, 8u, ROUTE_VALS[ri], ri, true);
      }
      const bool kumiEn = readPlugParam(plug, 13u, 1.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(routeBar.right - dp(68), routeBar.top,
          routeBar.right, routeBar.bottom), kumiEn ? "ON" : "BYPASS", kumiEn,
          pal.accentGreen, 1, 13u, 1.0f, 0, true);

      // Crossover & Master controls row (Low-Mid Freq, Mid-High Freq, Dry/Wet, Output Gain)
      dl.footerRc = Rect(inner.left, routeBar.bottom + dp(4), inner.right,
          routeBar.bottom + dp(4) + ctrlH);
      const float lmNorm = readPlugParam(plug, 9u, 0.5f);
      const float mhNorm = readPlugParam(plug, 10u, 0.5f);
      const float dwNorm = readPlugParam(plug, 11u, 1.0f);
      const float ogNorm = readPlugParam(plug, 12u, 0.5f);
      const float lmHz = 20.0f * powf(100.0f, lmNorm);
      const float mhHz = 500.0f * powf(32.0f, mhNorm);
      const float ogDb = (ogNorm - 0.5f) * 48.0f;
      appendKnobRow(dl.knobs, dl.footerRc, plug, [9u, 10u, 11u, 12u],
          ["Low-Mid", "Mid-High", "Dry/Wet", "Out Gain"], [
            0.5f, 0.5f, 1.0f, 0.5f
      ], [
            formatFreq(lmHz), formatFreq(mhHz), formatPercent(dwNorm),
            format("%+.1fdB", ogDb)
      ], [
            routeIdx == 2 ? pal.accentCyan : pal.fgMuted,
            routeIdx == 2 ? pal.accentCyan : pal.fgMuted, pal.accentOrange,
            pal.accentGreen
      ], pal);

      // Bottom Rack Area: 3 per-chain strips (Solo, Mute, Gain, Pan, Dry/Wet, nested summary, PDC)
      dl.canvasRc = Rect(inner.left, dl.footerRc.bottom + dp(5), inner.right, inner
          .bottom);
      const int chainGap = dp(6);
      const int chainW = (dl.canvasRc.width - chainGap * 2) / 3;
      const int stripTop = dl.canvasRc.top + dp(18);
      foreach (ci; 0 .. 3) {
        const int cx0 = dl.canvasRc.left + ci * (chainW + chainGap);
        Rect cRc = Rect(cx0, stripTop, cx0 + chainW, dl.canvasRc.bottom - dp(4));
        // Solo ('S') and Mute ('M') pills at top-right of each chain strip
        Rect soloRc = Rect(cRc.right - dp(46), cRc.top + dp(4), cRc.right - dp(26),
            cRc.top + dp(20));
        Rect muteRc = Rect(cRc.right - dp(24), cRc.top + dp(4), cRc.right - dp(4),
            cRc.top + dp(20));
        dl.pills ~= DevicePillSpec(soloRc, "S", ui.kumiChainSolo[ci],
            pal.accentAmber, 8, 0u, 0.0f, ci, true);
        dl.pills ~= DevicePillSpec(muteRc, "M", ui.kumiChainMute[ci],
            pal.accentRed, 9, 0u, 0.0f, ci, true);
      }
      break;
    }
  default:
    break;
  }
  return dl;
}
