module gui_d.devices.render;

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
import gui_d.devices.layout : buildBuiltinDeviceLayout;

void drawBuiltinDevicePanel(DrawBuf buf, Rect bodyRc,
    const(TransportModel)* model,
    const(PluginSlotState)* plug, const ref BuiltinDeviceUiState ui, FontRef fnt) {
  if (!plug || bodyRc.width < dp(160) || bodyRc.height < dp(120))
    return;
  const pal = model ? model.palette() : getFlPalette();
  auto aaGuard = ScopedRetroAntialias(pal.retroBevel);

  const dl = buildBuiltinDeviceLayout(bodyRc, plug, ui, pal);
  if (dl.kind == BuiltinDeviceKind.GENERIC)
    return;

  FontRef uiFnt = getDawFont(10, fnt, FontWeight.Normal);
  FontRef valFnt = getDawMonoFont(9, fnt, FontWeight.Normal);

  // Tight chassis frame sized cleanly to `dl.panelRc` (never stretched thinly inside large windows)
  drawThemeCard(buf, Rect(dl.panelRc.left + dp(4), dl.panelRc.top + dp(2),
      dl.panelRc.right - dp(4), dl.panelRc.bottom - dp(3)), pal.bgPanel,
      pal.borderStrong, pal, 3.0f, false);

  // 1. Device-specific visualizers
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

      // Left Main Fruity EQ 2 / EQ Eight Curve + FFT Heatmap Canvas
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000F131A, pal.borderSubtle, pal, 2.0f, true);
      const int pad = dp(8);
      const int sw = c.width - pad * 2;
      const int sh = c.height - pad * 2;
      if (sw > dp(20) && sh > dp(16)) {
        // Log frequency gridlines (30, 50, 100, 200, 500, 1k, 2k, 5k, 10k) & dB gridlines (-12, 0, +12)
        static immutable float[7] GRID_HZ = [
          50, 100, 200, 500, 1000, 5000, 10000
        ];
        static immutable string[7] GRID_LBL = [
          "50", "100", "200", "500", "1k", "5k", "10k"
        ];
        foreach (gi, hz; GRID_HZ) {
          const int gx = c.left + pad + cast(int)(eqFreqToNorm(hz) * sw);
          buf.fillRect(Rect(gx, c.top + dp(2), gx + dp(1), c.bottom - dp(2)), 0xE8FFFFFF);
          if (gx + dp(20) < c.right) {
            drawVCenteredText(buf, valFnt, gx + dp(2), Rect(gx,
                c.bottom - dp(13), gx + dp(26), c.bottom - dp(1)),
                toUTF32(GRID_LBL[gi]), 0x80FFFFFF);
          }
        }
        const int yZero = c.top + pad + sh / 2;
        const int yP12 = c.top + pad + sh / 4;
        const int yM12 = c.top + pad + (sh * 3) / 4;
        buf.fillRect(Rect(c.left + dp(2), yP12, c.right - dp(2), yP12 + dp(1)), 0xECFFFFFF);
        buf.fillRect(Rect(c.left + dp(2), yZero, c.right - dp(2), yZero + dp(1)), 0xD0FFFFFF);
        buf.fillRect(Rect(c.left + dp(2), yM12, c.right - dp(2), yM12 + dp(1)), 0xECFFFFFF);

        // Fruity EQ 2 style FFT spectrum overlay (soft heat bars + smooth trace)
        void plotFftFill(const(float)[] mags, uint barCol, uint lineCol) {
          if (mags.length < 2)
            return;
          float px = c.left + pad;
          float py = c.bottom - pad - normalizeDb(mags[0], -72.0f, 6.0f) * sh;
          foreach (i; 1 .. mags.length) {
            const float t = cast(float)i / cast(float)(mags.length - 1);
            const float x = c.left + pad + t * sw;
            const float y = c.bottom - pad - normalizeDb(mags[i], -72.0f, 6.0f) * sh;
            if (cast(int)y < c.bottom - pad) {
              const int bx0 = cast(int)px;
              const int bx1 = (cast(int)x > bx0) ? cast(int)x : (bx0 + dp(1));
              buf.fillRect(Rect(bx0, cast(int)y, bx1, c.bottom - pad), barCol);
            }
            drawThickLine(buf, px, py, x, y, dpf(1.3f), lineCol);
            px = x;
            py = y;
          }
        }

        plotFftFill(plug.specInDb, 0xDF4080E0, 0x904080E0);
        plotFftFill(plug.specOutDb, 0xD4F59E0B, 0x48FFC040);

        // Per-band translucent response curves & fills toward 0dB
        enum int CURVE_N = 56;
        foreach (b; 0 .. 8) {
          if (eqNormToTypeIdx(readPlugParam(plug, cast(uint)b, 0.0f)) == 0)
            continue;
          const uint bc = BAND_COLS[b];
          const uint bcFill = (bc & 0x00FFFFFF) | 0xDE000000;
          const uint bcLine = (bc & 0x00FFFFFF) | 0x70000000;
          float bpx = c.left + pad;
          float bpy = yZero;
          foreach (i; 0 .. CURVE_N + 1) {
            const float t = cast(float)i / cast(float)CURVE_N;
            const float hz = 20.0f * powf(1000.0f, t);
            float bdb = eqBandGainDbAtFreq(plug, b, hz);
            if (bdb < -25.0f)
              bdb = -25.0f;
            else if (bdb > 25.0f)
              bdb = 25.0f;
            const float x = c.left + pad + t * sw;
            const float y = c.top + pad + (1.0f - (bdb + 25.0f) / 50.0f) * sh;
            if (i > 0) {
              const int ry0 = (y < yZero) ? cast(int)y : yZero;
              const int ry1 = (y > yZero) ? cast(int)y : yZero;
              if (ry1 > ry0) {
                const int rx1 = (cast(int)x > cast(int)bpx) ? cast(int)x : (cast(
                    int)bpx + 1);
                buf.fillRect(Rect(cast(int)bpx, ry0, rx1, ry1), bcFill);
              }
              drawThickLine(buf, bpx, bpy, x, y, dpf(1.2f), bcLine);
            }
            bpx = x;
            bpy = y;
          }
        }

        // Crisp white/cream composite EQ response curve
        float prevX = c.left + pad;
        float prevDb = eqCompositeDbAtFreq(plug, 20.0f);
        if (prevDb < -25.0f)
          prevDb = -25.0f;
        else if (prevDb > 25.0f)
          prevDb = 25.0f;
        float prevY = c.top + pad + (1.0f - (prevDb + 25.0f) / 50.0f) * sh;
        foreach (i; 1 .. CURVE_N + 1) {
          const float t = cast(float)i / cast(float)CURVE_N;
          const float hz = 20.0f * powf(1000.0f, t);
          float db = eqCompositeDbAtFreq(plug, hz);
          if (db < -25.0f)
            db = -25.0f;
          else if (db > 25.0f)
            db = 25.0f;
          const float x = c.left + pad + t * sw;
          const float y = c.top + pad + (1.0f - (db + 25.0f) / 50.0f) * sh;
          // Translucent ribbon fill between composite EQ curve and 0 dB axis
          const int zeroY = c.top + pad + sh / 2;
          const int ix0 = cast(int)prevX;
          const int ix1 = cast(int)x + 1;
          const int iy = cast(int)((prevY + y) * 0.5f);
          if (iy != zeroY && ix1 > ix0) {
            const int fillTop = iy < zeroY ? iy : zeroY;
            const int fillBot = iy < zeroY ? zeroY : iy;
            buf.fillRect(Rect(ix0, fillTop, ix1, fillBot), 0xD238BDF8);
          }
          drawThickLine(buf, prevX, prevY, x, y, dpf(4.4f), 0xC438BDF8);
          drawThickLine(buf, prevX, prevY, x, y, dpf(2.2f), 0x00F4F7FC);
          prevX = x;
          prevY = y;
        }

        // 8 colored numbered Fruity EQ2 / EQ Eight band tokens ('1'..'8')
        foreach (b; 0 .. 8) {
          const int ti = eqNormToTypeIdx(readPlugParam(plug, cast(uint)b, 0.0f));
          if (ti == 0 && b != ui.eqSelectedBand)
            continue;
          const float fn = readPlugParam(plug, cast(uint)(8 + b), eqFreqToNorm(DEF_FREQS[b]));
          const float gn = readPlugParam(plug, cast(uint)(16 + b), 0.5f);
          float db = (gn - 0.5f) * 48.0f;
          if (db < -25.0f)
            db = -25.0f;
          else if (db > 25.0f)
            db = 25.0f;
          const float bx = c.left + pad + fn * sw;
          const float by = c.top + pad + (1.0f - (db + 25.0f) / 50.0f) * sh;
          const bool isSel = (b == ui.eqSelectedBand);
          if (isSel) {
            buf.fillRect(Rect(cast(int)bx, c.top + dp(2), cast(int)bx + dp(1), c
                .bottom - dp(2)), (BAND_COLS[b] & 0x00FFFFFF) | 0xA8000000);
            drawFilledCircle(buf, bx, by, dpf(9.0f),
                (BAND_COLS[b] & 0x00FFFFFF) | 0x90000000, 0x00FFFFFF);
          }
          const uint tokFill = (ti == 0) ? adjustColorBrightness(BAND_COLS[b], -28) : BAND_COLS[b];
          // Dynamic EQ per-band range indicator & threshold ring
          const float dRngDb = (readPlugParam(plug, cast(uint)(41 + b), 0.5f) - 0.5f) * 48.0f;
          if (dRngDb > 0.25f || dRngDb < -0.25f) {
            float dynDb = db + dRngDb;
            if (dynDb < -25.0f)
              dynDb = -25.0f;
            else if (dynDb > 25.0f)
              dynDb = 25.0f;
            const float byDyn = c.top + pad + (1.0f - (dynDb + 25.0f) / 50.0f) * sh;
            drawThickLine(buf, bx, by, bx, byDyn, dpf(2.2f), 0x0038BDF8);
            drawThickLine(buf, bx - dpf(4.0f), byDyn, bx + dpf(4.0f), byDyn,
                dpf(1.6f), 0x0038BDF8);
            drawOpenArc(buf, bx, by, dpf(isSel ? 10.5f : 8.5f), 0.0f, 6.283f,
                dpf(1.4f), 0x00F59E0B);
          }
          drawFilledCircle(buf, bx, by, dpf(isSel ? 7.2f : 6.0f), tokFill, 0x00FFFFFF);
          drawCenteredText(buf, valFnt, Rect(cast(int)bx - dp(7),
              cast(int)by - dp(7), cast(int)bx + dp(7), cast(int)by + dp(7)),
              toUTF32(format("%d", b + 1)), 0x00FFFFFF);
        }

        // Selected band HUD badge at top-left
        const int sb = (ui.eqSelectedBand >= 0 && ui.eqSelectedBand < 8) ? ui
          .eqSelectedBand : 0;
        const int sbType = eqNormToTypeIdx(readPlugParam(plug, cast(uint)sb, 0.0f));
        const float sbFreq = eqNormToFreq(readPlugParam(plug,
            cast(uint)(8 + sb), eqFreqToNorm(DEF_FREQS[sb])));
        const float sbGain = (readPlugParam(plug, cast(uint)(16 + sb), 0.5f) - 0.5f) * 48.0f;
        const float sbQ = eqNormToQ(readPlugParam(plug, cast(uint)(24 + sb), 0.425f));
        const float sbDynThr = readPlugParam(plug, cast(uint)(33 + sb), 1.0f) * 60.0f - 60.0f;
        const float sbDynRng = (readPlugParam(plug, cast(uint)(41 + sb), 0.5f) - 0.5f) * 48.0f;
        const string hud = (sbDynRng > 0.25f || sbDynRng < -0.25f) ? format(
            "B%d %s · %s · %+.1fdB · Q%.2f · Dyn %.0f/%+.1fdB",
            sb + 1, TYPE_NAMES[sbType],
            formatFreq(sbFreq), sbGain, sbQ, sbDynThr, sbDynRng) : format(
            "B%d %s · %s · %+.1fdB · Q%.2f",
            sb + 1, TYPE_NAMES[sbType], formatFreq(sbFreq), sbGain, sbQ);
        drawVCenteredText(buf, valFnt, c.left + dp(8), Rect(c.left + dp(4),
            c.top + dp(2), c.right - dp(4), c.top + dp(16)), toUTF32(hud), BAND_COLS[sb]);
      }

      // Right Inspector Card
      drawThemeCard(buf, dl.auxRc, pal.bgPanelAlt, pal.borderSubtle, pal, 2.0f, false);
      const int sbIdx = (ui.eqSelectedBand >= 0 && ui.eqSelectedBand < 8) ? ui
        .eqSelectedBand : 0;
      drawCenteredText(buf, uiFnt, Rect(dl.auxRc.left, dl.auxRc.top + dp(2),
          dl.auxRc.right, dl.auxRc.top + dp(17)), toUTF32(format("BAND %d",
          sbIdx + 1)), BAND_COLS[sbIdx]);

      // Bottom 8 rainbow band strip cells (matching EqDevicePanel.java)
      foreach (b; 0 .. 8) {
        if (b >= dl.pills.length)
          break;
        Rect br = dl.pills[b].rc;
        const int ti = eqNormToTypeIdx(readPlugParam(plug, cast(uint)b, 0.0f));
        const bool sel = (b == ui.eqSelectedBand);
        const uint cellBg = sel ? adjustColorBrightness(pal.bgControlHover, 6) : pal
          .bgWindow;
        drawThemeCard(buf, br, cellBg, sel ? BAND_COLS[b] : pal.borderStrong, pal,
            1.5f, false);
        buf.fillRect(Rect(br.left + dp(2), br.top + dp(2), br.right - dp(2), br
            .top + dp(5)), ti > 0 ? BAND_COLS[b] : adjustColorBrightness(BAND_COLS[b],
            -26));
        drawFilledCircle(buf, br.left + dp(9), br.top + dp(14), dpf(3.2f),
            BAND_COLS[b], COLOR_TRANSPARENT);
        drawVCenteredText(buf, valFnt, br.left + dp(15), Rect(br.left + dp(14),
            br.top + dp(6), br.right, br.top + dp(22)), toUTF32(format("%d %s",
            b + 1, TYPE_NAMES[ti])), ti > 0 || sel ? pal.fgText : pal.fgMuted);
        const float bf = eqNormToFreq(readPlugParam(plug, cast(uint)(8 + b),
            eqFreqToNorm(DEF_FREQS[b])));
        drawCenteredText(buf, valFnt, Rect(br.left, br.top + dp(21), br.right,
            br.bottom - dp(2)), toUTF32(formatFreq(bf)), pal.fgMuted);
      }
      break;
    }
  case BuiltinDeviceKind.COMPRESSOR:
  case BuiltinDeviceKind.LIMITER: {
      Rect c = dl.canvasRc;
      const int grW = dp(24);
      Rect curveRc = Rect(c.left, c.top, c.right - grW - dp(4), c.bottom);
      Rect grRc = Rect(curveRc.right + dp(4), c.top, c.right, c.bottom);
      drawThemeCard(buf, curveRc, pal.bgLcd, pal.borderSubtle, pal, 2.0f, true);
      drawPanelGrid(buf, curveRc, pal);

      const int pad = dp(6);
      const int cw = curveRc.width - pad * 2;
      const int ch = curveRc.height - pad * 2;
      if (cw > dp(12) && ch > dp(12)) {
        // Unity diagonal reference
        drawThickLine(buf, curveRc.left + pad, curveRc.bottom - pad,
            curveRc.right - pad, curveRc.top + pad, dpf(1.0f), pal.borderStrong);
        const float threshDb = (dl.kind == BuiltinDeviceKind.LIMITER) ? (
            readPlugParam(plug, 0, 1.0f) * 12.0f - 12.0f) : (
            (readPlugParam(plug, 0, 1.0f) - 1.0f) * 60.0f);
        const float ratio = (dl.kind == BuiltinDeviceKind.LIMITER) ? 100.0f : (
            1.0f + readPlugParam(plug, 1, 0.0f) * 19.0f);
        const float makeupDb = (dl.kind == BuiltinDeviceKind.LIMITER) ? (
            readPlugParam(plug, 3, 0.0f) * 24.0f) : (readPlugParam(plug, 5, 0.0f) * 24.0f);

        // Threshold vertical crosshair
        const float thrX = curveRc.left + pad + ((threshDb + 60.0f) / 60.0f) * cw;
        buf.fillRect(Rect(cast(int)thrX, curveRc.top + pad,
            cast(int)thrX + dp(1), curveRc.bottom - pad), 0xB8F59E0B);

        const uint curveCol = (dl.kind == BuiltinDeviceKind.LIMITER) ? pal
          .accentRed : pal.accentAmber;
        const uint curveFillCol = (curveCol & 0x00FFFFFF) | 0xDA000000;
        const uint curveGlowCol = (curveCol & 0x00FFFFFF) | 0xB8000000;

        float prevX = curveRc.left + pad;
        float prevY = curveRc.bottom - pad;
        enum int STEPS = 32;
        foreach (i; 0 .. STEPS + 1) {
          const float inDb = -60.0f + (cast(float)i / STEPS) * 60.0f;
          float outDb = inDb;
          if (inDb > threshDb) {
            outDb = threshDb + (inDb - threshDb) / ratio;
          }
          outDb += makeupDb;
          if (outDb < -60.0f)
            outDb = -60.0f;
          else if (outDb > 0.0f)
            outDb = 0.0f;
          const float x = curveRc.left + pad + ((inDb + 60.0f) / 60.0f) * cw;
          const float y = curveRc.bottom - pad - ((outDb + 60.0f) / 60.0f) * ch;
          if (i > 0) {
            const int fx0 = cast(int)prevX;
            const int fx1 = cast(int)x + 1;
            const int fy = cast(int)((prevY + y) * 0.5f);
            if (fx1 > fx0 && curveRc.bottom - pad > fy) {
              buf.fillRect(Rect(fx0, fy, fx1, curveRc.bottom - pad), curveFillCol);
            }
            drawThickLine(buf, prevX, prevY, x, y, dpf(4.2f), curveGlowCol);
            drawThickLine(buf, prevX, prevY, x, y, dpf(2.1f), curveCol);
          }
          prevX = x;
          prevY = y;
        }
        if (plug.hasMetering && plug.meterInDb > -60.0f) {
          const float inN = normalizeDb(plug.meterInDb, -60.0f, 0.0f);
          const float outN = normalizeDb(plug.meterOutDb, -60.0f, 0.0f);
          drawFilledCircle(buf, curveRc.left + pad + inN * cw,
              curveRc.bottom - pad - outN * ch, dpf(4.0f), pal.accentCyan, pal
                .bgLcd);
        }
      }
      drawDbMeterBar(buf, grRc, -plug.meterGrDb, 0.0f, 24.0f,
          pal.accentOrange, "GR", valFnt, pal);
      break;
    }
  case BuiltinDeviceKind.HOTT: {
      // Top Xfer OTT / Hott header banner
      drawThemeCard(buf, dl.footerRc, 0x0013495E, 0x0000A8CC, pal, 2.0f, false);
      drawFilledCircle(buf, dl.footerRc.left + dp(12),
          (dl.footerRc.top + dl.footerRc.bottom) * 0.5f, dpf(3.4f), 0x0000E5FF, 0x00A5F3FC);
      drawVCenteredText(buf, uiFnt, dl.footerRc.left + dp(21), dl.footerRc,
          "HOTT  ·  OTT MULTIBAND COMPRESSOR"d, 0x007CEBFF);

      // Left Split Freq panel card
      drawThemeCard(buf, dl.auxRc, pal.bgPanelAlt, pal.borderSubtle, pal, 2.0f, false);
      drawCenteredText(buf, valFnt, Rect(dl.auxRc.left, dl.auxRc.top + dp(1),
          dl.auxRc.right, dl.auxRc.top + dp(13)), "SPLIT FREQ"d, pal.fgMuted);

      // Center Xfer OTT Band Meter Panel
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x00151C24, pal.borderSubtle, pal, 2.0f, true);

      // dB gridlines across bands (-80 .. 0 dB) & top inspector header
      Rect b0 = dl.hottBarRcs[0];
      Rect b2 = dl.hottBarRcs[2];
      foreach (db; [-80, -70, -60, -50, -40, -30, -20, -10, 0]) {
        const float n = normalizeDb(cast(float)db, -80.0f, 0.0f);
        const int gx = b0.left + cast(int)(n * b0.width);
        buf.fillRect(Rect(gx, b0.top, gx + dp(1), b2.bottom), 0xDCFFFFFF);
      }
      foreach (db; [-80, -60, -40, -20, 0]) {
        const float n = normalizeDb(cast(float)db, -80.0f, 0.0f);
        const int gx = b0.left + cast(int)(n * b0.width);
        drawVCenteredText(buf, valFnt, gx - dp(4), Rect(gx - dp(6),
            c.bottom - dp(16), gx + dp(18), c.bottom - dp(2)),
            toUTF32(format("%d", db < 0 ? -db : 0)), 0x90FFFFFF);
      }
      static immutable string[3] HDR_TXT = ["Att/Rel", "Below", "Above"];
      drawVCenteredText(buf, valFnt, dl.hottInspectorRcs[0].left,
          Rect(dl.hottInspectorRcs[0].left, c.top + dp(2),
            dl.hottInspectorRcs[0].right, c.top + dp(14)), toUTF32(HDR_TXT[ui
            .hottTab]), 0x00A8B8C8);

      // 3 Band Horizontal Threshold/Compression Bars (High, Mid, Low)
      static immutable string[3] BNAMES = ["High", "Mid", "Low"];
      static immutable uint[3] DOWN_PIDS = [11u, 10u, 9u];
      static immutable uint[3] UP_PIDS = [14u, 13u, 12u];
      static immutable uint[3] ATK_PIDS = [19u, 18u, 17u];
      static immutable uint[3] REL_PIDS = [22u, 21u, 20u];
      static immutable uint[3] DRAT_PIDS = [25u, 24u, 23u];
      static immutable uint[3] URAT_PIDS = [28u, 27u, 26u];
      static immutable float[3] DEF_DN = [
        (-35.5f + 60.0f) / 60.0f, (-30.2f + 60.0f) / 60.0f, (-33.8f + 60.0f) / 60.0f
      ];
      static immutable float[3] DEF_UP = [
        (-40.8f + 60.0f) / 72.0f, (-41.8f + 60.0f) / 72.0f, (-40.8f + 60.0f) / 72.0f
      ];
      static immutable float[3] DEF_ATK = [0.710f, 0.783f, 0.893f];
      static immutable float[3] DEF_REL = [0.560f, 0.725f, 0.725f];
      static immutable float[3] DEF_DR = [0.999f, 0.985f, 0.985f];
      float[3] grs = [plug.meterHighGrDb, plug.meterMidGrDb, plug.meterLowGrDb];
      float[3] ins = [plug.meterHighInDb, plug.meterMidInDb, plug.meterLowInDb];

      foreach (bi; 0 .. 3) {
        Rect barRc = dl.hottBarRcs[bi];
        Rect inspRc = dl.hottInspectorRcs[bi];
        buf.fillRect(barRc, 0x0026323D);

        const float downDb = readPlugParam(plug, DOWN_PIDS[bi], DEF_DN[bi]) * 60.0f - 60.0f;
        const float upDb = readPlugParam(plug, UP_PIDS[bi], DEF_UP[bi]) * 72.0f - 60.0f;
        const int upX = barRc.left + cast(int)(normalizeDb(upDb, -80.0f, 0.0f) * barRc
            .width);
        const int downX = barRc.left + cast(int)(normalizeDb(downDb, -80.0f, 0.0f) * barRc
            .width);

        // Cyan upward zone & dark downward zone
        if (upX > barRc.left) {
          buf.fillRect(Rect(barRc.left, barRc.top, upX, barRc.bottom), 0xB000D4FF);
        }
        if (downX < barRc.right) {
          buf.fillRect(Rect(downX > barRc.left ? downX : barRc.left, barRc.top,
              barRc.right, barRc.bottom), 0x70121C26);
        }
        // Output bar & orange input tick
        const float bandInDb = (ins[bi] > -80.0f) ? ins[bi] : plug.meterOutDb;
        if (bandInDb > -80.0f) {
          const float outN = normalizeDb(plug.meterOutDb > -80.0f ?
              plug.meterOutDb : bandInDb, -80.0f, 0.0f);
          const int barH = dp(4);
          const int by = barRc.middley - barH / 2;
          buf.fillRect(Rect(barRc.left, by,
              barRc.left + cast(int)(outN * barRc.width), by + barH), 0x5500D4FF);
          const int inX = barRc.left + cast(int)(normalizeDb(bandInDb, -80.0f, 0.0f) * barRc
              .width);
          buf.fillRect(Rect(inX - dp(1), barRc.middley - dp(5), inX + dp(2), barRc
              .middley + dp(5)), 0x00FF8C00);
        }
        // Draggable thick cyan threshold lines (upX, downX)
        buf.fillRect(Rect(upX - dp(1), barRc.top, upX + dp(1), barRc.bottom), 0x0000D4FF);
        buf.fillRect(Rect(downX - dp(1), barRc.top, downX + dp(1), barRc.bottom), 0x0000D4FF);

        // Band label & threshold readout
        drawVCenteredText(buf, valFnt, barRc.right - dp(28),
            Rect(barRc.right - dp(30), barRc.top + dp(1), barRc.right - dp(2), barRc
              .top + dp(12)), toUTF32(BNAMES[bi]), 0x70FFFFFF);
        drawVCenteredText(buf, valFnt, (downX > barRc.left + dp(28)) ?
            (downX - dp(28)) : (barRc.left + dp(2)), Rect(barRc.left + dp(2),
              barRc.bottom - dp(13), barRc.right, barRc.bottom),
            toUTF32(format("%.1f", downDb)), 0x0000D4FF);

        // Right inspector cell per band (Att/Rel, Below Thresh/Ratio, or Above Thresh/Ratio)
        drawThemeCard(buf, inspRc, 0x001A242E, 0x002B3A48, pal, 1.0f, false);
        string topStr, botStr;
        if (ui.hottTab == 0) {
          const float atkMs = 0.1f * powf(1000.0f, readPlugParam(plug, ATK_PIDS[bi],
              DEF_ATK[bi]));
          const float relMs = 10.0f * powf(100.0f, readPlugParam(plug, REL_PIDS[bi],
              DEF_REL[bi]));
          topStr = format("%.1f ms", atkMs);
          botStr = format("%.0f ms", relMs);
        } else if (ui.hottTab == 1) {
          const float urN = readPlugParam(plug, URAT_PIDS[bi], 0.76f);
          const float uRat = (urN >= 0.999f) ? 1000.0f : (1.0f / (1.0f - urN));
          topStr = format("%.1fdB", upDb);
          botStr = format("1:%.2f", uRat);
        } else {
          const float drN = readPlugParam(plug, DRAT_PIDS[bi], DEF_DR[bi]);
          const float dRat = (drN >= 0.999f) ? 1000.0f : (1.0f / (1.0f - drN));
          topStr = format("%.1fdB", downDb);
          botStr = (dRat >= 999.0f) ? "inf:1" : format("%.1f:1", dRat);
        }
        drawVCenteredText(buf, valFnt, inspRc.left + dp(4), Rect(inspRc.left,
            inspRc.top, inspRc.right, inspRc.middley), toUTF32(topStr), 0x0000D4FF);
        drawVCenteredText(buf, valFnt, inspRc.left + dp(4), Rect(inspRc.left,
            inspRc.middley, inspRc.right, inspRc.bottom), toUTF32(botStr), 0x006CE5FF);
      }
      break;
    }
  case BuiltinDeviceKind.MAXIM: {
      Rect c = dl.canvasRc;
      const int meterStripW = dp(52);
      Rect curveRc = (c.width > dp(160)) ? Rect(c.left, c.top,
          c.right - meterStripW - dp(4), c.bottom) : c;
      Rect meterRc = (c.width > dp(160)) ? Rect(curveRc.right + dp(4), c.top, c
          .right, c.bottom) : Rect(0, 0, 0, 0);
      drawThemeCard(buf, curveRc, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      drawPanelGrid(buf, curveRc, pal);
      static immutable uint[4] MCOLS = [
        0x00E25822, 0x0010B981, 0x003B82F6, 0x00F59E0B
      ];
      static immutable string[4] MNAMES = ["LOW", "MID", "HI", "MST"];
      const uint col = (ui.maximBandTab >= 0 && ui.maximBandTab < 4) ? MCOLS[ui
          .maximBandTab] : pal.accentPurple;
      const int pad = dp(6);
      if (ui.maximBandTab == 4) {
        const float lx = curveRc.left + dp(8) + readPlugParam(plug, 0,
            0.461f) * (curveRc.width - dp(16));
        const float hx = curveRc.left + dp(8) + readPlugParam(plug, 1,
            0.436f) * (curveRc.width - dp(16));
        buf.fillRect(Rect(curveRc.left + pad, curveRc.top + pad, cast(int)lx,
            curveRc.bottom - pad), 0xE2E25822);
        buf.fillRect(Rect(cast(int)lx, curveRc.top + pad, cast(int)hx,
            curveRc.bottom - pad), 0xE210B981);
        buf.fillRect(Rect(cast(int)hx, curveRc.top + pad, curveRc.right - pad,
            curveRc.bottom - pad), 0xE23B82F6);
        drawThickLine(buf, lx, curveRc.top + pad, lx, curveRc.bottom - pad, dpf(2.0f),
            MCOLS[0]);
        drawThickLine(buf, hx, curveRc.top + pad, hx, curveRc.bottom - pad, dpf(2.0f),
            MCOLS[2]);
        drawCenteredText(buf, uiFnt, curveRc, "3-Band Linkwitz-Riley Crossover"d, pal
            .fgText);
      } else {
        const uint base = cast(uint)(4 + ui.maximBandTab * 10);
        const float thrN = readPlugParam(plug, base + 4, 0.85f);
        const float ratioN = readPlugParam(plug, base + 5, 0.5f);
        const float ceilN = readPlugParam(plug, base + 9, 0.975f);
        const int cw = curveRc.width - pad * 2;
        const int ch = curveRc.height - pad * 2;
        const float cy = curveRc.bottom - pad - ceilN * ch;
        const float ratio = 1.0f + ratioN * 19.0f;
        const uint fillCol = (col & 0x00FFFFFF) | 0xDA000000;
        const uint glowCol = (col & 0x00FFFFFF) | 0xB4000000;
        // Unity diagonal reference
        drawThickLine(buf, curveRc.left + pad, curveRc.bottom - pad,
            curveRc.right - pad, curveRc.top + pad, dpf(1.0f), pal.borderStrong);
        float px = curveRc.left + pad;
        float py = curveRc.bottom - pad;
        enum int MSTEPS = 28;
        foreach (i; 1 .. MSTEPS + 1) {
          const float inN = cast(float)i / MSTEPS;
          float outN = inN;
          if (inN > thrN)
            outN = thrN + (inN - thrN) / ratio;
          if (outN > ceilN)
            outN = ceilN;
          const float x = curveRc.left + pad + inN * cw;
          const float y = curveRc.bottom - pad - outN * ch;
          const int fy = cast(int)((py + y) * 0.5f);
          if (cast(int)x + 1 > cast(int)px && curveRc.bottom - pad > fy) {
            buf.fillRect(Rect(cast(int)px, fy, cast(int)x + 1, curveRc.bottom - pad),
                fillCol);
          }
          drawThickLine(buf, px, py, x, y, dpf(4.2f), glowCol);
          drawThickLine(buf, px, py, x, y, dpf(2.1f), col);
          px = x;
          py = y;
        }
        drawThickLine(buf, curveRc.left + pad, cy, curveRc.right - pad, cy,
            dpf(1.2f), pal.accentRed);
        if (plug.hasMetering && plug.meterInDb > -60.0f) {
          const float inN = normalizeDb(plug.meterInDb, -60.0f, 0.0f);
          const float outN = normalizeDb(plug.meterOutDb, -60.0f, 0.0f);
          const float dx = curveRc.left + pad + inN * cw;
          const float dy = curveRc.bottom - pad - outN * ch;
          drawFilledCircle(buf, dx, dy, dpf(6.0f), (col & 0x00FFFFFF) | 0xB0000000);
          drawFilledCircle(buf, dx, dy, dpf(3.6f), pal.accentCyan, 0x000D1117);
        }
        drawVCenteredText(buf, valFnt, curveRc.left + dp(8),
            Rect(curveRc.left + dp(4), curveRc.top + dp(2),
              curveRc.right - dp(4), curveRc.top + dp(15)),
            toUTF32(format("%s BAND · CEIL %.1f dB",
              MNAMES[ui.maximBandTab], (ceilN - 1.0f) * 12.0f)), col);
      }
      // 4-band real-time L / M / H / MST meter strip + GR drop-down (matching Swing MaximDevicePanel)
      if (meterRc.width > dp(24)) {
        drawThemeCard(buf, meterRc, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
        const int mw = (meterRc.width - dp(6)) / 4;
        const float[4] bandInDb = [
          plug.meterLowInDb, plug.meterMidInDb, plug.meterHighInDb,
          plug.meterOutDb
        ];
        const float[4] bandGrDb = [
          plug.meterLowGrDb, plug.meterMidGrDb, plug.meterHighGrDb, plug
            .meterGrDb
        ];
        foreach (bi; 0 .. 4) {
          const int bx = meterRc.left + dp(3) + bi * mw;
          Rect bRc = Rect(bx + dp(1), meterRc.top + dp(4), bx + mw - dp(1), meterRc
              .bottom - dp(14));
          buf.fillRect(bRc, 0x00151A22);
          const float lvl = plug.hasMetering ? normalizeDb(bandInDb[bi],
              -60.0f, 0.0f) : (0.35f + 0.12f * bi);
          const int fh = cast(int)(clamp01(lvl) * bRc.height);
          if (fh > 0) {
            buf.fillRect(Rect(bRc.left, bRc.bottom - fh, bRc.right, bRc.bottom),
                (MCOLS[bi] & 0x00FFFFFF) | 0x38000000);
          }
          if (plug.hasMetering && bandGrDb[bi] < -0.1f) {
            const float grNorm = clamp01(-bandGrDb[bi] / 24.0f);
            const int grH = cast(int)(grNorm * bRc.height);
            if (grH > 0) {
              buf.fillRect(Rect(bRc.left, bRc.top, bRc.right, bRc.top + grH), 0x44EF4444);
            }
          }
          drawCenteredText(buf, valFnt, Rect(bx, meterRc.bottom - dp(13),
              bx + mw, meterRc.bottom - dp(1)), toUTF32(MNAMES[bi][0 .. 1]), MCOLS[bi]);
        }
      }
      break;
    }
  case BuiltinDeviceKind.DELAY: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      drawPanelGrid(buf, c, pal);
      const float tl = readPlugParam(plug, 0, 0.6f);
      const float tr = readPlugParam(plug, 1, 0.6f);
      const float fb = readPlugParam(plug, 2, 0.4f);
      const int baseY = c.bottom - dp(8);
      const int spanH = c.height - dp(22);
      const int spanW = c.width - dp(20);
      float amp = 1.0f;
      float prevTx = -1.0f, prevTy = -1.0f;
      foreach (tap; 0 .. 10) {
        const float tFrac = (tap + 1) * (0.04f + 0.075f * ((tap % 2 == 0) ? tl : tr));
        if (tFrac > 1.0f)
          break;
        const int tx = c.left + dp(10) + cast(int)(tFrac * spanW);
        const int th = cast(int)(amp * spanH);
        const uint col = (tap % 2 == 0) ? pal.accentCyan : pal.accentOrange;
        const uint glowCol = (col & 0x00FFFFFF) | 0xB8000000;
        drawThickLine(buf, tx, baseY, tx, baseY - th, dpf(6.0f), glowCol);
        drawThickLine(buf, tx, baseY, tx, baseY - th, dpf(3.0f), col);
        drawFilledCircle(buf, tx, baseY - th, dpf(2.6f), 0x00FFFFFF);
        if (prevTx >= 0.0f) {
          drawThickLine(buf, prevTx, prevTy, tx, baseY - th, dpf(1.2f), 0x90FFFFFF);
        }
        prevTx = tx;
        prevTy = baseY - th;
        amp *= (0.25f + fb * 0.7f);
      }
      drawVCenteredText(buf, valFnt, c.left + dp(8), Rect(c.left + dp(4),
          c.top + dp(2), c.left + dp(140), c.top + dp(14)),
          "STEREO ECHO · L / R TAPS"d, pal.accentCyan);
      break;
    }
  case BuiltinDeviceKind.REVERB:
  case BuiltinDeviceKind.CONVOLVER: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      drawPanelGrid(buf, c, pal);
      const float room = (dl.kind == BuiltinDeviceKind.REVERB) ? readPlugParam(plug,
          0, 0.5f) : readPlugParam(plug, 1, 1.0f);
      const float damp = (dl.kind == BuiltinDeviceKind.REVERB) ? readPlugParam(plug,
          1, 0.5f) : 0.3f;
      const float pre = (dl.kind == BuiltinDeviceKind.REVERB) ? readPlugParam(plug,
          3, 0.1f) : readPlugParam(plug, 2, 0.0f);
      const int pad = dp(8);
      const int topPad = dp(16);
      const int x0 = c.left + pad + cast(int)(pre * 0.25f * (c.width - pad * 2));
      const int rw = c.right - pad - x0;
      const int rh = c.height - topPad - pad;
      const uint col = (dl.kind == BuiltinDeviceKind.REVERB) ? pal.accentPurple : pal
        .accentCyan;
      const uint fillCol = (col & 0x00FFFFFF) | 0xD6000000;
      const uint glowCol = (col & 0x00FFFFFF) | 0xB4000000;
      // Pre-delay gap highlight
      if (x0 > c.left + pad + dp(2)) {
        buf.fillRect(Rect(c.left + pad, c.top + topPad, x0, c.bottom - pad), 0xE638BDF8);
        buf.fillRect(Rect(x0, c.top + topPad, x0 + dp(1), c.bottom - pad), 0x9038BDF8);
      }
      if (rw > dp(12) && rh > dp(10)) {
        float px = x0;
        float py = c.top + topPad;
        const float rate = 1.5f + (1.0f - room) * 4.5f + damp * 1.5f;
        foreach (i; 1 .. 41) {
          const float t = cast(float)i / 40.0f;
          const float x = x0 + t * rw;
          const float y = (c.bottom - pad) - expf(-t * rate) * rh;
          const int fy = cast(int)((py + y) * 0.5f);
          if (cast(int)x + 1 > cast(int)px && c.bottom - pad > fy) {
            buf.fillRect(Rect(cast(int)px, fy, cast(int)x + 1, c.bottom - pad), fillCol);
          }
          // Subtle early reflection ticks
          if (i <= 8 && (i % 2 == 1)) {
            drawThickLine(buf, x, c.bottom - pad, x, y + dp(6), dpf(1.2f), 0xB8FFFFFF);
          }
          drawThickLine(buf, px, py, x, y, dpf(4.2f), glowCol);
          drawThickLine(buf, px, py, x, y, dpf(2.0f), col);
          px = x;
          py = y;
        }
      }
      drawVCenteredText(buf, valFnt, c.left + dp(8), Rect(c.left + dp(4),
          c.top + dp(2), c.right - dp(4), c.top + dp(15)),
          toUTF32(dl.kind == BuiltinDeviceKind.REVERB ?
            format("REVERB DECAY · ROOM %.0f%% · PRE-DLY %.0fms",
            room * 100.0f, pre * 120.0f) : "CONVOLUTION IMPULSE RESPONSE"), col);
      break;
    }
  case BuiltinDeviceKind.PHASER: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      drawPanelGrid(buf, c, pal);
      const int pad = dp(8);
      const int topPad = dp(16);
      const int sw = c.width - pad * 2;
      const int sh = c.height - topPad - pad;
      const float midY = c.top + topPad + sh * 0.5f;
      const int iMidY = cast(int)midY;
      buf.fillRect(Rect(c.left + pad, iMidY, c.right - pad, iMidY + dp(1)), 0x00222E3E);
      const int stages = 2 + cast(int)(readPlugParam(plug, 3, 0.35f) * 10.0f);
      if (plug.scopeL.length > 1 && plug.scopeR.length > 1) {
        const size_t n = plug.scopeL.length < plug.scopeR.length ?
          plug.scopeL.length : plug.scopeR.length;
        foreach (i; 1 .. n) {
          const float x0 = c.left + pad + cast(float)(i - 1) / (n - 1) * sw;
          const float x1 = c.left + pad + cast(float)i / (n - 1) * sw;
          drawThickLine(buf, x0, midY - plug.scopeL[i - 1] * sh * 0.44f, x1,
              midY - plug.scopeL[i] * sh * 0.44f, dpf(1.8f), pal.accentCyan);
          drawThickLine(buf, x0, midY - plug.scopeR[i - 1] * sh * 0.44f, x1,
              midY - plug.scopeR[i] * sh * 0.44f, dpf(1.4f), pal.accentOrange);
        }
      } else {
        const float rate = 1.0f + readPlugParam(plug, 0, 0.3f) * 5.0f;
        const float depth = readPlugParam(plug, 1, 0.7f);
        const float stereo = readPlugParam(plug, 5, 0.35f) * 3.14159f;
        float pxL = c.left + pad, pyL = midY;
        float pxR = c.left + pad, pyR = midY - sinf(stereo) * depth * sh * 0.40f;
        foreach (i; 1 .. 65) {
          const float t = cast(float)i / 64.0f;
          const float x = c.left + pad + t * sw;
          const float yL = midY - sinf(t * 6.28318f * rate) * depth * sh * 0.42f;
          const float yR = midY - sinf(t * 6.28318f * rate + stereo) * depth * sh * 0.40f;
          const int ix0 = cast(int)pxL;
          const int ix1 = cast(int)x + 1;
          const int iy = cast(int)((pyL + yL) * 0.5f);
          if (ix1 > ix0 && iy != iMidY) {
            buf.fillRect(Rect(ix0, iy < iMidY ? iy : iMidY, ix1, iy < iMidY ? iMidY
                : iy), (pal.accentCyan & 0x00FFFFFF) | 0xDA000000);
          }
          drawThickLine(buf, pxR, pyR, x, yR, dpf(3.4f),
              (pal.accentOrange & 0x00FFFFFF) | 0xBC000000);
          drawThickLine(buf, pxR, pyR, x, yR, dpf(1.5f), pal.accentOrange);
          drawThickLine(buf, pxL, pyL, x, yL, dpf(4.0f), (pal.accentCyan & 0x00FFFFFF) | 0xB4000000);
          drawThickLine(buf, pxL, pyL, x, yL, dpf(2.0f), pal.accentCyan);
          pxL = x;
          pyL = yL;
          pxR = x;
          pyR = yR;
        }
      }
      drawVCenteredText(buf, valFnt, c.left + dp(8), Rect(c.left + dp(4),
          c.top + dp(2), c.right - dp(60), c.top + dp(15)),
          toUTF32(format("PHASER · %d-STAGE STEREO LFO",
            stages)), pal.accentCyan);
      break;
    }
  case BuiltinDeviceKind.BITCRUSHER: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      drawPanelGrid(buf, c, pal);
      const int steps = cast(int)(2 + readPlugParam(plug, 0, 0.5f) * 14.0f);
      const int pad = dp(8);
      const int topPad = dp(16);
      const int sw = c.width - pad * 2;
      const int sh = c.height - topPad - pad;
      const uint fillCol = (pal.accentOrange & 0x00FFFFFF) | 0xD8000000;
      const uint glowCol = (pal.accentOrange & 0x00FFFFFF) | 0xB4000000;
      float px = c.left + pad;
      float py = c.bottom - pad;
      foreach (i; 1 .. 49) {
        const float t = cast(float)i / 48.0f;
        const float q = cast(float)(cast(int)(t * steps)) / cast(float)steps;
        const float x = c.left + pad + t * sw;
        const float y = c.bottom - pad - q * sh;
        if (cast(int)x + 1 > cast(int)px && c.bottom - pad > cast(int)y) {
          buf.fillRect(Rect(cast(int)px, cast(int)y, cast(int)x + 1, c.bottom - pad),
              fillCol);
        }
        drawThickLine(buf, px, py, x, y, dpf(4.0f), glowCol);
        drawThickLine(buf, px, py, x, y, dpf(2.0f), pal.accentOrange);
        px = x;
        py = y;
      }
      drawVCenteredText(buf, valFnt, c.left + dp(8), Rect(c.left + dp(4),
          c.top + dp(2), c.right - dp(4), c.top + dp(15)),
          toUTF32(format("BITCRUSHER · %d-LEVEL QUANTIZER",
            steps)), pal.accentOrange);
      break;
    }
  case BuiltinDeviceKind.CHORUS: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      drawPanelGrid(buf, c, pal);
      const float rate = 1.0f + readPlugParam(plug, 0, 0.4f) * 4.5f;
      const float depth = 0.25f + readPlugParam(plug, 1, 0.5f) * 0.65f;
      const int pad = dp(8);
      const int topPad = dp(16);
      const int sw = c.width - pad * 2;
      const int sh = c.height - topPad - pad;
      const float midY = c.top + topPad + sh * 0.5f;
      const int iMidY = cast(int)midY;
      buf.fillRect(Rect(c.left + pad, iMidY, c.right - pad, iMidY + dp(1)), 0x00222E3E);
      float pxL = c.left + pad, pyL = midY;
      float pxR = c.left + pad, pyR = midY - sinf(1.57f) * depth * sh * 0.40f;
      foreach (i; 1 .. 65) {
        const float t = cast(float)i / 64.0f;
        const float x = c.left + pad + t * sw;
        const float yL = midY - sinf(t * 6.28318f * rate) * depth * sh * 0.40f;
        const float yR = midY - sinf(t * 6.28318f * rate + 1.57f) * depth * sh * 0.40f;
        const int ix0 = cast(int)pxL;
        const int ix1 = cast(int)x + 1;
        const int iy = cast(int)((pyL + yL) * 0.5f);
        if (ix1 > ix0 && iy != iMidY) {
          buf.fillRect(Rect(ix0, iy < iMidY ? iy : iMidY, ix1, iy < iMidY ? iMidY
              : iy), (pal.accentCyan & 0x00FFFFFF) | 0xDA000000);
        }
        drawThickLine(buf, pxR, pyR, x, yR, dpf(3.4f), (pal.accentPurple & 0x00FFFFFF) | 0xB8000000);
        drawThickLine(buf, pxR, pyR, x, yR, dpf(1.6f), pal.accentPurple);
        drawThickLine(buf, pxL, pyL, x, yL, dpf(4.0f), (pal.accentCyan & 0x00FFFFFF) | 0xB4000000);
        drawThickLine(buf, pxL, pyL, x, yL, dpf(2.0f), pal.accentCyan);
        pxL = x;
        pyL = yL;
        pxR = x;
        pyR = yR;
      }
      drawVCenteredText(buf, valFnt, c.left + dp(8), Rect(c.left + dp(4),
          c.top + dp(2), c.right - dp(4), c.top + dp(15)),
          "STEREO CHORUS · QUAD L / R MOD"d, pal.accentCyan);
      break;
    }
  case BuiltinDeviceKind.VOCODEY: {
      // 16-Band Vocoder Formant Spectrum Display (matching Swing VocodeyDevicePanel.java)
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      drawPanelGrid(buf, c, pal);
      const float bw = readPlugParam(plug, 2, 0.5f);
      const float wet = readPlugParam(plug, 6, 0.7f);
      const int pad = dp(8);
      const int topPad = dp(18);
      const int sw = c.width - pad * 2;
      const int sh = c.height - topPad - pad;
      if (sw > dp(24) && sh > dp(12)) {
        enum int BANDS = 16;
        const int slotW = sw / BANDS;
        const int barW = slotW > dp(4) ? slotW - dp(3) : dp(2);
        const bool hasLiveSpec = (plug.specOutDb.length >= BANDS);
        const bool hasLiveTele = (!hasLiveSpec && plug.telemetry.hasTelemetry &&
            plug.telemetry.spectrumBins.length >= BANDS);
        foreach (bi; 0 .. BANDS) {
          const float frac = cast(float)bi / cast(float)(BANDS - 1);
          float formant;
          if (hasLiveSpec) {
            const size_t idx = (bi * plug.specOutDb.length) / BANDS;
            formant = normalizeDb(plug.specOutDb[idx], -60.0f, 0.0f);
          } else if (hasLiveTele) {
            const size_t idx = (bi * plug.telemetry.spectrumBins.length) / BANDS;
            formant = clamp01(plug.telemetry.spectrumBins[idx]);
          } else {
            formant = 0.25f + 0.65f * (0.5f + 0.5f * sinf(frac * 9.5f + bw * 4.0f)) * (
                0.55f + 0.45f * wet);
          }
          const int bh = cast(int)(clamp01(formant) * sh);
          const int bx = c.left + pad + bi * slotW + dp(1);
          const uint bCol = lerpColorRgb(pal.accentCyan, pal.accentOrange, frac);
          buf.fillRect(Rect(bx, c.top + topPad, bx + barW, c.bottom - pad), 0x00151C26);
          if (bh > 0) {
            buf.fillRect(Rect(bx, c.bottom - pad - bh, bx + barW, c.bottom - pad),
                (bCol & 0x00FFFFFF) | 0x44000000);
            buf.fillRect(Rect(bx, c.bottom - pad - bh, bx + barW, c.bottom - pad - bh + dp(
                2)), bCol);
          }
        }
      }
      drawVCenteredText(buf, valFnt, c.left + dp(8), Rect(c.left + dp(4),
          c.top + dp(2), c.right - dp(4), c.top + dp(15)),
          "VOCODEY · 16-BAND FORMANT FILTERBANK"d, pal.accentCyan);
      break;
    }
  case BuiltinDeviceKind.STEREO_WIDTH: {
      // Stereo Goniometer / Vectorscope
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      drawPanelGrid(buf, c, pal);
      const float width = readPlugParam(plug, 0, 0.5f);
      const float cx = c.middlex;
      const float cy = c.middley + dp(4);
      const float rad = ((c.width < c.height ? c.width : c.height) - dp(24)) * 0.45f;
      if (rad > dp(8)) {
        drawOpenArc(buf, cx, cy, rad, 0.0f, 360.0f, dpf(1.0f), 0x00263242);
        drawThickLine(buf, cx - rad * 0.7f, cy - rad * 0.7f, cx + rad * 0.7f,
            cy + rad * 0.7f, dpf(1.0f), 0x00263242);
        drawThickLine(buf, cx - rad * 0.7f, cy + rad * 0.7f, cx + rad * 0.7f,
            cy - rad * 0.7f, dpf(1.0f), 0x00263242);
        const float rx = rad * (0.12f + width * 0.85f);
        const float ry = rad * 0.78f;
        float px = cx + rx;
        float py = cy;
        foreach (i; 1 .. 49) {
          const float ang = cast(float)i / 48.0f * 6.28318f;
          const float x = cx + cosf(ang) * rx;
          const float y = cy + sinf(ang * 2.0f) * ry * 0.55f;
          drawThickLine(buf, px, py, x, y, dpf(3.4f), (pal.accentCyan & 0x00FFFFFF) | 0xB8000000);
          drawThickLine(buf, px, py, x, y, dpf(1.6f), pal.accentCyan);
          px = x;
          py = y;
        }
      }
      drawVCenteredText(buf, valFnt, c.left + dp(8), Rect(c.left + dp(4),
          c.top + dp(2), c.right - dp(4), c.top + dp(15)),
          toUTF32(format("STEREO WIDTH · %.0f%%",
            width * 200.0f)), pal.accentCyan);
      break;
    }
  case BuiltinDeviceKind.EPIANO: {
      // Warm Rhodes Tine Harmonic Bell Waveform
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      drawPanelGrid(buf, c, pal);
      const float tine = readPlugParam(plug, 0, 0.4f);
      const float bark = readPlugParam(plug, 1, 0.5f);
      const int pad = dp(8);
      const int topPad = dp(16);
      const int sw = c.width - pad * 2;
      const int sh = c.height - topPad - pad;
      const float midY = c.top + topPad + sh * 0.5f;
      const int iMidY = cast(int)midY;
      buf.fillRect(Rect(c.left + pad, iMidY, c.right - pad, iMidY + dp(1)), 0x00242A36);
      float px = c.left + pad, py = midY;
      foreach (i; 1 .. 65) {
        const float t = cast(float)i / 64.0f;
        const float env = expf(-t * 2.4f);
        const float s = (sinf(t * 18.85f) + tine * 0.45f * sinf(
            t * 75.4f) + bark * 0.25f * sinf(t * 37.7f)) * env * 0.65f;
        const float x = c.left + pad + t * sw;
        const float y = midY - s * sh * 0.44f;
        const int ix0 = cast(int)px;
        const int ix1 = cast(int)x + 1;
        const int iy = cast(int)((py + y) * 0.5f);
        if (ix1 > ix0 && iy != iMidY) {
          buf.fillRect(Rect(ix0, iy < iMidY ? iy : iMidY, ix1, iy < iMidY ? iMidY
              : iy), (pal.accentAmber & 0x00FFFFFF) | 0xDA000000);
        }
        drawThickLine(buf, px, py, x, y, dpf(3.8f), (pal.accentAmber & 0x00FFFFFF) | 0xB4000000);
        drawThickLine(buf, px, py, x, y, dpf(1.8f), pal.accentAmber);
        px = x;
        py = y;
      }
      drawVCenteredText(buf, valFnt, c.left + dp(8), Rect(c.left + dp(4),
          c.top + dp(2), c.right - dp(4), c.top + dp(15)),
          "ELECTRIC PIANO · TINE & BARK"d, pal.accentAmber);
      break;
    }
  case BuiltinDeviceKind.ENVELOPE_SHAPER: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      drawPanelGrid(buf, c, pal);
      const int pad = dp(8);
      const int topPad = dp(18);
      const int sw = c.width - pad * 2;
      const int sh = c.height - topPad - pad;
      int nPts = 2 + cast(int)(readPlugParam(plug, 21, 0.14f) * 14.0f + 0.5f);
      if (nPts < 2)
        nPts = 2;
      if (nPts > 16)
        nPts = 16;
      const uint fillCol = (pal.accentAmber & 0x00FFFFFF) | 0xD6000000;
      const uint glowCol = (pal.accentAmber & 0x00FFFFFF) | 0xB4000000;
      const int colStep = dp(3) > 1 ? dp(3) : 1;
      float px = c.left + pad;
      float py = c.bottom - pad - readPlugParam(plug, 5, 0.5f) * sh;
      foreach (pi; 0 .. nPts) {
        const float x = c.left + pad + (cast(float)pi / cast(float)(nPts - 1)) * sw;
        const float y = c.bottom - pad - readPlugParam(plug, cast(uint)(5 + pi), 0.5f) * sh;
        if (pi > 0) {
          const int ix0 = cast(int)px;
          const int ix1 = cast(int)x;
          const int segW = ix1 - ix0;
          if (segW > 0) {
            for (int sx = ix0; sx < ix1; sx += colStep) {
              const int nx = (sx + colStep < ix1) ? (sx + colStep) : ix1;
              const float frac = cast(float)(sx - ix0 + (nx - sx) * 0.5f) / cast(
                  float)segW;
              const int fy = cast(int)(py + (y - py) * frac);
              if (fy < c.bottom - pad) {
                buf.fillRect(Rect(sx, fy, nx, c.bottom - pad), fillCol);
              }
            }
          }
          drawThickLine(buf, px, py, x, y, dpf(4.2f), glowCol);
          drawThickLine(buf, px, py, x, y, dpf(2.1f), pal.accentAmber);
        }
        drawFilledCircle(buf, x, y, dpf(6.0f), glowCol);
        drawFilledCircle(buf, x, y, dpf(4.0f), pal.accentOrange, 0x000D1117);
        px = x;
        py = y;
      }
      drawVCenteredText(buf, valFnt, c.left + dp(8), Rect(c.left + dp(4),
          c.top + dp(2), c.right - dp(54), c.top + dp(15)),
          toUTF32(format("ENVELOPE SHAPER · %d-POINT CURVE",
            nPts)), pal.accentAmber);
      break;
    }
  case BuiltinDeviceKind.ACID_BASS: {
      // Iconic Roland TB-303 charcoal header + brushed silver metallic chassis + vertical dividers + red LEDs
      drawThemeCard(buf, dl.auxRc, 0x0033363B, 0x001D2024, pal, 0.0f, false);
      drawAcidLed(buf, dl.auxRc.left + dp(10), dl.auxRc.middley, dpf(3.5f), true);
      drawVCenteredText(buf, uiFnt, dl.auxRc.left + dp(20), dl.auxRc,
          "ACID BASS  ·  TB-303 BASS LINE"d, 0x00EEEEEE);

      Rect c = dl.canvasRc;
      Rect kbd = dl.footerRc;
      drawVGradientRect(buf, c, 0x00EAEAEA, 0x00B5B5B5);
      drawVGradientRect(buf, kbd, 0x00E4E4E4, 0x00B0B0B0);
      buf.fillRect(Rect(c.left, c.top, c.right, c.top + dp(1)), 0x00222222);
      buf.fillRect(Rect(c.left, kbd.top, c.right, kbd.top + dp(2)), 0x00141414);

      // 8 vertical black partition lines across upper faceplate
      const int colW = c.width / 8;
      foreach (ci; 1 .. 8) {
        const int lx = c.left + ci * colW;
        buf.fillRect(Rect(lx, c.top, lx + dp(1), c.bottom), 0x002C2C2C);
      }

      // Col 0: WAVEFORM SAW / SQR switch + glowing Red LEDs
      drawCenteredText(buf, valFnt, Rect(c.left, c.top + dp(2), c.left + colW, c
          .top + dp(15)), "WAVEFORM"d, 0x00222222);
      if (dl.pills.length > 0) {
        const auto wfPill = dl.pills[0];
        const bool isSq = (readPlugParam(plug, 0, 0.0f) >= 0.5f);
        drawAcidLed(buf, wfPill.rc.left + dp(8), wfPill.rc.middley - dp(8), dpf(2.8f),
            !isSq);
        drawCenteredText(buf, valFnt, Rect(wfPill.rc.left, wfPill.rc.middley,
            wfPill.rc.left + dp(18), wfPill.rc.bottom), "SAW"d, 0x00222222);
        Rect swBtn = Rect(wfPill.rc.middlex - dp(9), wfPill.rc.middley - dp(9),
            wfPill.rc.middlex + dp(9), wfPill.rc.middley + dp(9));
        drawVGradientRect(buf, swBtn, isSq ? 0x00CCCCCC : 0x00F6F6F6, isSq ?
            0x00999999 : 0x00C8C8C8);
        buf.drawFrame(swBtn, 0x00333333, Rect(1, 1, 1, 1), 0);
        drawCenteredText(buf, uiFnt, swBtn, "~"d, 0x00111111);
        drawAcidLed(buf, wfPill.rc.right - dp(8), wfPill.rc.middley - dp(8), dpf(
            2.8f), isSq);
        drawCenteredText(buf, valFnt, Rect(wfPill.rc.right - dp(18),
            wfPill.rc.middley, wfPill.rc.right, wfPill.rc.bottom), "SQR"d, 0x00222222);
      }

      // Lower bay Left: OCTAVE ◀ ▶ buttons + digital Red LED C1..C5 box
      const int octVal = 1 + cast(int)(readPlugParam(plug, 8, 0.5f) * 4.0f + 0.5f);
      drawCenteredText(buf, valFnt, Rect(kbd.left + dp(4), kbd.top + dp(6),
          kbd.left + dp(76), kbd.top + dp(18)), "OCTAVE"d, 0x00222222);
      if (dl.pills.length >= 3) {
        foreach (oi; 1 .. 3) {
          Rect r = dl.pills[oi].rc;
          drawFilledCircle(buf, r.middlex, r.middley, r.width * 0.5f, 0x00DEDEDE, 0x00333333);
          drawCenteredText(buf, valFnt, r, oi == 1 ? "◀"d : "▶"d, 0x00111111);
        }
      }
      Rect dispRc = Rect(kbd.left + dp(20), kbd.top + dp(52), kbd.left + dp(60), kbd
          .top + dp(68));
      drawThemeCard(buf, dispRc, 0x001D1F22, 0x00444444, pal, 2.0f, true);
      drawCenteredText(buf, valFnt, dispRc, toUTF32(format("C%d", octVal)), 0x00FF3333);

      // Lower bay Center: 12 staggered TB-303 keys (dl.pills[3..15]) with glowing Red LEDs above each
      foreach (ki; 3 .. 15) {
        if (ki >= dl.pills.length)
          break;
        const auto kp = dl.pills[ki];
        const bool isBlk = kp.active;
        const bool lit = (ui.acidActiveNote == kp.uiTabVal);
        drawAcidLed(buf, kp.rc.middlex, kp.rc.top - dp(6), dpf(2.6f), lit);
        if (isBlk) {
          Rect boxRc = Rect(kp.rc.left - dp(3), kp.rc.top - dp(2),
              kp.rc.right + dp(3), kp.rc.bottom + dp(2));
          buf.fillRect(boxRc, 0x00101215);
          buf.drawFrame(boxRc, 0x00444444, Rect(1, 1, 1, 1), 0);
        }
        drawVGradientRect(buf, kp.rc, lit ? 0x00D8D8D8 : 0x00FAFAFA, lit ? 0x00909090 : 0x00C6C6C6);
        buf.drawFrame(kp.rc, 0x00444444, Rect(1, 1, 1, 1), 0);
        drawCenteredText(buf, valFnt, Rect(kp.rc.left - dp(4),
            kp.rc.bottom + dp(1), kp.rc.right + dp(4), kp.rc.bottom + dp(12)),
            toUTF32(kp.label), 0x00222222);
      }

      // Lower bay Right: circular SLIDE & ACCENT brushed buttons + glowing Red LEDs
      foreach (mi; 15 .. 17) {
        if (mi >= dl.pills.length)
          break;
        const auto mp = dl.pills[mi];
        drawAcidLed(buf, mp.rc.middlex, mp.rc.top - dp(8), dpf(2.6f), mp.active);
        drawFilledCircle(buf, mp.rc.middlex, mp.rc.middley, mp.rc.width * 0.5f,
            mp.active ? 0x00D6D6D6 : 0x00EBEBEB, 0x00333333);
        drawCenteredText(buf, valFnt, Rect(mp.rc.left - dp(5),
            mp.rc.bottom + dp(2), mp.rc.right + dp(5), mp.rc.bottom + dp(13)),
            toUTF32(mp.label == "ACCENT" ? "ACC" : mp.label), 0x00222222);
      }
      break;
    }
  case BuiltinDeviceKind.THREE_OSC: {
      drawThemeCard(buf, dl.canvasRc, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      const int pad = dp(5);
      const int w = dl.canvasRc.width - pad * 2;
      const int h = dl.canvasRc.height - pad * 2;
      const float a = readPlugParam(plug, 15, 0.0f) * 0.25f;
      const float d = readPlugParam(plug, 16, 0.2f) * 0.25f;
      const float s = readPlugParam(plug, 17, 0.7f);
      const float r = readPlugParam(plug, 18, 0.3f) * 0.3f;
      const float x0 = dl.canvasRc.left + pad;
      const float yBase = dl.canvasRc.bottom - pad;
      const float yTop = dl.canvasRc.top + pad;
      const float x1 = x0 + a * w;
      const float x2 = x1 + d * w;
      const float yS = yBase - s * h;
      const float x3 = dl.canvasRc.right - pad - r * w;
      const float x4 = dl.canvasRc.right - pad;
      const uint envFill = (pal.accentGreen & 0x00FFFFFF) | 0xDA000000;
      const uint envGlow = (pal.accentGreen & 0x00FFFFFF) | 0xB4000000;
      const int step = dp(2) > 1 ? dp(2) : 1;
      for (int sx = cast(int)x0; sx < cast(int)x4; sx += step) {
        const float fx = cast(float)sx + step * 0.5f;
        float fy = yBase;
        if (fx <= x1 && x1 > x0)
          fy = yBase + (yTop - yBase) * ((fx - x0) / (x1 - x0));
        else if (fx <= x2 && x2 > x1)
          fy = yTop + (yS - yTop) * ((fx - x1) / (x2 - x1));
        else if (fx <= x3)
          fy = yS;
        else if (x4 > x3)
          fy = yS + (yBase - yS) * ((fx - x3) / (x4 - x3));
        const int iy = cast(int)fy;
        if (iy < cast(int)yBase) {
          buf.fillRect(Rect(sx, iy, sx + step < cast(int)x4 ? sx + step : cast(
              int)x4, cast(int)yBase), envFill);
        }
      }
      drawThickLine(buf, x0, yBase, x1, yTop, dpf(3.4f), envGlow);
      drawThickLine(buf, x1, yTop, x2, yS, dpf(3.4f), envGlow);
      drawThickLine(buf, x2, yS, x3, yS, dpf(3.4f), envGlow);
      drawThickLine(buf, x3, yS, x4, yBase, dpf(3.4f), envGlow);
      drawThickLine(buf, x0, yBase, x1, yTop, dpf(1.7f), pal.accentGreen);
      drawThickLine(buf, x1, yTop, x2, yS, dpf(1.7f), pal.accentGreen);
      drawThickLine(buf, x2, yS, x3, yS, dpf(1.7f), pal.accentGreen);
      drawThickLine(buf, x3, yS, x4, yBase, dpf(1.7f), pal.accentGreen);
      break;
    }
  case BuiltinDeviceKind.SAMPLER: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      drawPanelGrid(buf, c, pal);
      const int pad = dp(6);
      const int topOff = dp(20);
      const int sw = c.width - pad * 2;
      const int sh = c.height - topOff - pad;
      const int midY = c.top + topOff + sh / 2;
      const int halfH = sh / 2;
      buf.fillRect(Rect(c.left + pad, midY, c.right - pad, midY + dp(1)), 0x00222E3E);
      if (sw > dp(16) && halfH > dp(4)) {
        if (plug.sampleWaveform.length > 0) {
          foreach (i, amp; plug.sampleWaveform) {
            const int px = c.left + pad + cast(int)(cast(double)i / plug
                .sampleWaveform.length * sw);
            float a = amp < 0.0f ? -amp : amp;
            if (a > 1.0f)
              a = 1.0f;
            int bh = cast(int)(a * halfH);
            if (bh < 1)
              bh = 1;
            buf.fillRect(Rect(px, midY - bh, px + dp(2), midY + bh), pal
                .accentCyan);
          }
        } else {
          // Subtle ghost waveform silhouette when no sample loaded
          enum int GHOST_BINS = 80;
          foreach (i; 0 .. GHOST_BINS) {
            const float t = cast(float)i / cast(float)(GHOST_BINS - 1);
            const float a = expf(-t * 2.6f) * (0.3f + 0.55f * (0.5f + 0.5f * sinf(
                t * 26.0f)));
            const int px = c.left + pad + cast(int)(t * sw);
            const int bh = cast(int)(a * halfH * 0.78f);
            if (bh > 0) {
              buf.fillRect(Rect(px, midY - bh, px + dp(2), midY + bh), 0x001E2E3F);
            }
          }
          drawCenteredText(buf, uiFnt, Rect(c.left + pad, c.top + topOff,
              c.right - pad, c.bottom - pad), "Drop .WAV or click LOAD WAV"d, pal
              .fgMuted);
        }
      }
      const float sN = readPlugParam(plug, 0, 0.0f);
      float eN = readPlugParam(plug, 1, 1.0f);
      if (eN < sN + 0.02f)
        eN = (sN + 0.02f <= 1.0f) ? (sN + 0.02f) : 1.0f;
      const int sx = c.left + pad + cast(int)(sN * sw);
      const int ex = c.left + pad + cast(int)(eN * sw);
      if (ex > sx) {
        buf.fillRect(Rect(sx, c.top + topOff, ex, c.bottom - pad), 0xE638BDF8);
      }
      buf.fillRect(Rect(sx, c.top + topOff, sx + dp(2), c.bottom - dp(3)), pal
          .accentGreen);
      buf.fillRect(Rect(sx, c.top + topOff, sx + dp(12), c.top + topOff + dp(11)),
          pal.accentGreen);
      drawCenteredText(buf, valFnt, Rect(sx, c.top + topOff, sx + dp(12),
          c.top + topOff + dp(11)), "S"d, 0x000D1117);
      buf.fillRect(Rect(ex - dp(2), c.top + topOff, ex, c.bottom - dp(3)), pal
          .accentRed);
      buf.fillRect(Rect(ex - dp(12), c.top + topOff, ex, c.top + topOff + dp(11)),
          pal.accentRed);
      drawCenteredText(buf, valFnt, Rect(ex - dp(12), c.top + topOff, ex,
          c.top + topOff + dp(11)), "E"d, 0x00FFFFFF);
      const string sLbl = plug.sampleName.length > 0 ? format("%s (%.2fs)",
          plug.sampleName, plug.sampleDurationSec) : "Sampler · Ready";
      drawVCenteredText(buf, uiFnt, c.left + dp(8), Rect(c.left, c.top + dp(2),
          c.right - dp(84), c.top + dp(20)), toUTF32(truncateLabel(sLbl, 28)), pal
          .accentCyan);
      break;
    }
  case BuiltinDeviceKind.KIZAMI: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      drawPanelGrid(buf, c, pal);
      const int pad = dp(6);
      const int topOff = dp(24);
      const int sw = c.width - pad * 2;
      const int sh = c.height - topOff - pad;
      const int midY = c.top + topOff + sh / 2;
      const int halfH = sh / 2;
      buf.fillRect(Rect(c.left + pad, midY, c.right - pad, midY + dp(1)), 0x00222E3E);

      // Draw waveform (loaded sample or synthetic 4-hit default break preview)
      if (sw > dp(16) && halfH > dp(4)) {
        if (plug.sampleWaveform.length > 0) {
          foreach (i, amp; plug.sampleWaveform) {
            const int px = c.left + pad + cast(int)(cast(double)i / plug
                .sampleWaveform.length * sw);
            float a = amp < 0.0f ? -amp : amp;
            if (a > 1.0f)
              a = 1.0f;
            int bh = cast(int)(a * halfH);
            if (bh < 1)
              bh = 1;
            buf.fillRect(Rect(px, midY - bh, px + dp(2), midY + bh), pal
                .accentCyan);
          }
        } else {
          enum int PREVIEW_BINS = 96;
          foreach (i; 0 .. PREVIEW_BINS) {
            const float phase = cast(float)(i % (PREVIEW_BINS / 4)) / cast(float)(
                PREVIEW_BINS / 4);
            const float a = expf(-phase * 5.0f) * 0.85f;
            const int px = c.left + pad + cast(int)(cast(double)i / PREVIEW_BINS * sw);
            int bh = cast(int)(a * halfH);
            if (bh < 1)
              bh = 1;
            buf.fillRect(Rect(px, midY - bh, px + dp(2), midY + bh), pal
                .accentCyan);
          }
        }

        // Draw up to 8 interactive slice markers (P_MARKER_0..7 = param 24..31)
        foreach (m; 0 .. 8) {
          const float defPos = (m < 4) ? (cast(float)m * 0.25f) : 1.0f;
          const float mPos = readPlugParam(plug, cast(uint)(24 + m), defPos);
          if (m > 0 && mPos >= 0.995f)
            continue;
          const int mx = c.left + pad + cast(int)(mPos * sw);
          const bool sel = (m == ui.kizamiSelSlice || m == ui.kizamiDragMarker);
          const uint col = sel ? pal.accentOrange : pal.accentAmber;
          buf.fillRect(Rect(mx, c.top + topOff, mx + dp(2), c.bottom - pad), col);
          // Marker grab flag at top of waveform
          Rect flagRc = Rect(mx - dp(1), c.top + topOff, mx + dp(18), c.top + topOff + dp(
              13));
          buf.fillRect(flagRc, col);
          drawCenteredText(buf, valFnt, flagRc, toUTF32(format("S%d", m + 1)), pal
              .bgLcd);
        }
      }

      const string kLbl = plug.sampleName.length > 0 ?
        format("Kizami · %s (%.2fs)", plug.sampleName,
            plug.sampleDurationSec) : "Kizami · 4-Hit Break (Drag S1..S8)";
      drawVCenteredText(buf, uiFnt, c.left + dp(8), Rect(c.left, c.top + dp(2),
          c.right - dp(204), c.top + dp(22)), toUTF32(truncateLabel(kLbl, 36)), pal
          .accentCyan);
      break;
    }
  case BuiltinDeviceKind.ORGAN: {
      drawThemeCard(buf, dl.canvasRc, pal.bgLcd, pal.borderSubtle, pal, 2.0f, true);
      static immutable string[9] DB_NAMES = [
        "16'", "5⅓", "8'", "4'", "2⅔", "2'", "1⅗", "1⅓", "1'"
      ];
      foreach (d, rc; dl.drawbarRcs) {
        const float v = readPlugParam(plug, cast(uint)d, d == 2 ? 1.0f : 0.0f);
        drawThemeCard(buf, rc, pal.bgWindow, pal.borderSubtle, pal, 1.5f, true);
        const int fh = cast(int)(v * (rc.height - dp(4)));
        const uint barCol = (d == 0 || d == 2 || d == 3 || d == 5 || d == 8) ? pal
          .fgText : pal.accentAmber;
        if (fh > 0) {
          buf.fillRect(Rect(rc.left + dp(2), rc.top + dp(2), rc.right - dp(2), rc
              .top + dp(2) + fh), barCol);
          // Hammond drawbar handle tip
          const int tipY = rc.top + dp(2) + fh;
          buf.fillRect(Rect(rc.left + dp(1), tipY - dp(4), rc.right - dp(1), tipY + dp(
              1)), adjustColorBrightness(barCol, 30));
          buf.fillRect(Rect(rc.left + dp(1), tipY, rc.right - dp(1), tipY + dp(2)),
              0x000D1117);
        }
        drawCenteredText(buf, valFnt, Rect(rc.left, rc.bottom + dp(2), rc.right,
            rc.bottom + dp(16)), toUTF32(DB_NAMES[d]), pal.fgMuted);
      }
      break;
    }
  case BuiltinDeviceKind.DRUM_MACHINE: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      static immutable uint[8] PAD_COLS = [
        0x00E53935, 0x00F57C00, 0x00F59E0B, 0x0010B981, 0x0038BDF8, 0x006366F1,
        0x00A855F7, 0x00EC4899,
      ];
      const int sp = (ui.drumSelPad >= 0 && ui.drumSelPad < cast(int)plug
          .drumPads.length) ? ui.drumSelPad : 0;
      const int selNote = (sp < cast(int)plug.drumPads.length) ? cast(int)plug
        .drumPads[sp].triggerNote : (36 + sp);
      const string sName = (sp < cast(int)plug.drumPads.length &&
          plug.drumPads[sp].sampleName.length > 0) ? format(
          "Pad %d (%s) · %s", sp + 1,
          midiNoteToChromaticName(selNote), plug.drumPads[sp].sampleName)
        : format("Pad %d (%s) · L-Click Trigger · R-Click Load WAV",
            sp + 1, midiNoteToChromaticName(selNote));
      drawVCenteredText(buf, uiFnt, c.left + dp(8), c,
          toUTF32(truncateLabel(sName, 60)), pal.accentCyan);
      foreach (pi, prc; dl.padRcs) {
        bool active = false;
        int note = 36 + cast(int)pi;
        string lbl = format("Pad %d", pi + 1);
        if (pi < plug.drumPads.length) {
          active = plug.drumPads[pi].activeFlash;
          note = cast(int)plug.drumPads[pi].triggerNote;
          if (plug.drumPads[pi].sampleName.length > 0)
            lbl = truncateLabel(plug.drumPads[pi].sampleName, 10);
        }
        const uint pCol = PAD_COLS[pi % PAD_COLS.length];
        const bool sel = (cast(int)pi == ui.drumSelPad);
        drawThemeCard(buf, prc, active ? pCol : (sel ? 0x00262D38 : 0x001C212A),
            sel ? pCol : pal.borderStrong, pal, 2.0f, pal.retroBevel);
        // Bottom color accent bar & top-right trigger LED (MPC / Swing DrumMachine style)
        buf.fillRect(Rect(prc.left + dp(2), prc.bottom - dp(4),
            prc.right - dp(2), prc.bottom - dp(2)), active ? 0x00FFFFFF : pCol);
        drawFilledCircle(buf, prc.right - dp(8), prc.top + dp(8), dpf(2.6f),
            active ? 0x00FFFFFF : (sel ? pCol : 0x00333B48));
        drawVCenteredText(buf, valFnt, prc.left + dp(6), Rect(prc.left + dp(4),
            prc.top + dp(3), prc.right - dp(16), prc.top + dp(15)),
            toUTF32(midiNoteToChromaticName(note)),
            active ? pal.bgWindow : pal.fgMuted);
        drawCenteredText(buf, uiFnt, prc, toUTF32(lbl), active ? pal.bgWindow : pal
            .fgText);
      }
      break;
    }
  case BuiltinDeviceKind.DR8_MODULE: {
      // Authentic TR-808 per-drum color coding matching Swing Dr8DevicePanel.java
      uint dr8Col = 0x00E53935; // Kick Red
      string dr8Tag = "DR-8 KICK";
      if (plug && plug.uri.length >= 14) {
        const string suffix = plug.uri[14 .. $];
        if (suffix == "snare") {
          dr8Col = 0x00FF5722;
          dr8Tag = "DR-8 SNARE";
        } else if (suffix == "hat") {
          dr8Col = 0x00FFD600;
          dr8Tag = "DR-8 HI-HAT";
        } else if (suffix == "tom") {
          dr8Col = 0x00F57C00;
          dr8Tag = "DR-8 TOM";
        } else if (suffix == "clap") {
          dr8Col = 0x00D32F2F;
          dr8Tag = "DR-8 CLAP";
        } else if (suffix == "cowbell") {
          dr8Col = 0x00FFC107;
          dr8Tag = "DR-8 COWBELL";
        } else if (suffix == "crash") {
          dr8Col = 0x00E0E0E0;
          dr8Tag = "DR-8 CRASH";
        } else if (suffix == "rimshot") {
          dr8Col = 0x00FF3D00;
          dr8Tag = "DR-8 RIMSHOT";
        } else if (suffix == "conga") {
          dr8Col = 0x00FFEA00;
          dr8Tag = "DR-8 CONGA";
        }
      }
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      drawPanelGrid(buf, c, pal);
      buf.fillRect(Rect(c.left + dp(1), c.top + dp(1), c.right - dp(1), c.top + dp(
          3)), dr8Col);
      drawVCenteredText(buf, valFnt, c.left + dp(8), Rect(c.left + dp(4),
          c.top + dp(4), c.right - dp(60), c.top + dp(18)), toUTF32(dr8Tag), dr8Col);
      const float p0 = readPlugParam(plug, 0, 0.5f);
      const float p1 = readPlugParam(plug, 1, 0.4f);
      const int pad = dp(8);
      const int sw = c.width - pad * 2;
      const int sh = c.height - pad * 2 - dp(10);
      const float midY = c.top + dp(12) + sh * 0.5f;
      const int iMidY = cast(int)midY;
      buf.fillRect(Rect(c.left + pad, iMidY, c.right - pad, iMidY + dp(1)), 0x00243040);
      const uint fillCol = (dr8Col & 0x00FFFFFF) | 0xD6000000;
      const uint glowCol = (dr8Col & 0x00FFFFFF) | 0xB4000000;
      float px = c.left + pad;
      float py = midY;
      foreach (i; 1 .. 65) {
        const float t = cast(float)i / 64.0f;
        const float env = expf(-t * (2.5f + (1.0f - p1) * 6.0f));
        const float y = midY - env * sinf(t * 28.0f * (0.4f + p0)) * sh * 0.44f;
        const float x = c.left + pad + t * sw;
        const int iy = cast(int)((py + y) * 0.5f);
        const int ix0 = cast(int)px;
        const int ix1 = cast(int)x + 1;
        if (ix1 > ix0 && iy != iMidY) {
          buf.fillRect(Rect(ix0, iy < iMidY ? iy : iMidY, ix1, iy < iMidY ? iMidY : iy),
              fillCol);
        }
        drawThickLine(buf, px, py, x, y, dpf(4.2f), glowCol);
        drawThickLine(buf, px, py, x, y, dpf(1.9f), dr8Col);
        px = x;
        py = y;
      }
      break;
    }
  case BuiltinDeviceKind.FILM: {
      // Sytrus-inspired FilM purple header + envelope curve + right 6x12 purple/gold FM Matrix
      drawThemeCard(buf, dl.auxRc, 0x004A3570, 0x007B5EA7, pal, 2.0f, false);
      drawVCenteredText(buf, uiFnt, dl.auxRc.left + dp(8), dl.auxRc,
          "FilM  ·  6-OP FM SYNTHESIZER"d, 0x00D4B84A);

      // Envelope visual box for selected tab (OP1 Gain / OP1..6 / F1..3)
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      drawPanelGrid(buf, c, pal);
      const int pad = dp(8);
      const int ew = c.width - pad * 2;
      const int eh = c.height - pad * 2;
      if (ew > dp(12) && eh > dp(10)) {
        uint envBase = 4;
        uint envCol = 0x00D4B84A;
        if (ui.filmTab >= 1 && ui.filmTab <= 6) {
          envBase = cast(uint)((ui.filmTab - 1) * 38 + 4);
        } else if (ui.filmTab >= 7) {
          envBase = cast(uint)(228 + (ui.filmTab - 7) * 12 + 3);
          envCol = 0x009B7EC8;
        }
        const float a = readPlugParam(plug, envBase + 0, 0.0f) * 0.25f;
        const float d = readPlugParam(plug, envBase + 1, 0.2f) * 0.25f;
        const float s = readPlugParam(plug, envBase + 2, 0.7f);
        const float r = readPlugParam(plug, envBase + 3, 0.3f) * 0.3f;
        const float x0 = c.left + pad;
        const float yBase = c.bottom - pad;
        const float yTop = c.top + pad;
        const float x1 = x0 + a * ew;
        const float x2 = x1 + d * ew;
        const float yS = yBase - s * eh;
        const float x3 = c.right - pad - r * ew;
        const float x4 = c.right - pad;
        const uint envFill = (envCol & 0x00FFFFFF) | 0xDA000000;
        const uint envGlow = (envCol & 0x00FFFFFF) | 0xB4000000;
        const int step = dp(3) > 1 ? dp(3) : 1;
        for (int sx = cast(int)x0; sx < cast(int)x4; sx += step) {
          const float fx = cast(float)sx + step * 0.5f;
          float fy = yBase;
          if (fx <= x1 && x1 > x0)
            fy = yBase + (yTop - yBase) * ((fx - x0) / (x1 - x0));
          else if (fx <= x2 && x2 > x1)
            fy = yTop + (yS - yTop) * ((fx - x1) / (x2 - x1));
          else if (fx <= x3)
            fy = yS;
          else if (x4 > x3)
            fy = yS + (yBase - yS) * ((fx - x3) / (x4 - x3));
          const int iy = cast(int)fy;
          if (iy < cast(int)yBase) {
            buf.fillRect(Rect(sx, iy, sx + step < cast(int)x4 ? sx + step
                : cast(int)x4, cast(int)yBase), envFill);
          }
        }
        drawThickLine(buf, x0, yBase, x1, yTop, dpf(4.0f), envGlow);
        drawThickLine(buf, x1, yTop, x2, yS, dpf(4.0f), envGlow);
        drawThickLine(buf, x2, yS, x3, yS, dpf(4.0f), envGlow);
        drawThickLine(buf, x3, yS, x4, yBase, dpf(4.0f), envGlow);
        drawThickLine(buf, x0, yBase, x1, yTop, dpf(2.0f), envCol);
        drawThickLine(buf, x1, yTop, x2, yS, dpf(2.0f), envCol);
        drawThickLine(buf, x2, yS, x3, yS, dpf(2.0f), envCol);
        drawThickLine(buf, x3, yS, x4, yBase, dpf(2.0f), envCol);
        drawFilledCircle(buf, x1, yTop, dpf(3.2f), envCol, 0x000D1117);
        drawFilledCircle(buf, x2, yS, dpf(3.2f), envCol, 0x000D1117);
        drawFilledCircle(buf, x3, yS, dpf(3.2f), envCol, 0x000D1117);
      }

      // Right 6x12 Modulation Matrix card
      Rect mRc = dl.filmMatrixRc;
      drawThemeCard(buf, mRc, 0x001E1E24, 0x00333340, pal, 2.0f, true);
      drawVCenteredText(buf, uiFnt, mRc.left + dp(8), Rect(mRc.left,
          mRc.top + dp(2), mRc.right - dp(50), mRc.top + dp(18)), "MATRIX (FM / RM)"d,
          0x00D4B84A);

      static immutable string[12] MCOLS = [
        "1", "2", "3", "4", "5", "6", "F1", "F2", "F3", "P", "FX", "O"
      ];
      static immutable uint[6] OP_COLS = [
        0x00D4B84A, 0x00C9A83E, 0x00BE9832, 0x009B7EC8, 0x008B6EB8, 0x007B5EA7
      ];
      foreach (col; 0 .. 12) {
        Rect topCell = dl.filmMatrixCells[col];
        const uint cc = (col < 6) ? 0x00D4B84A : (col < 9 ? 0x009B7EC8 : 0x009096A4);
        drawCenteredText(buf, valFnt, Rect(topCell.left, topCell.top - dp(15),
            topCell.right, topCell.top - dp(1)), toUTF32(MCOLS[col]), cc);
      }
      foreach (r; 0 .. 6) {
        Rect firstCell = dl.filmMatrixCells[r * 12];
        drawCenteredText(buf, valFnt, Rect(mRc.left + dp(2), firstCell.top,
            firstCell.left - dp(2), firstCell.bottom), toUTF32(format("%d", r + 1)),
            OP_COLS[r]);
        foreach (col; 0 .. 12) {
          const int idx = r * 12 + col;
          Rect cr = dl.filmMatrixCells[idx];
          const uint cellBg = (r == col) ? 0x002B2736 : ((col >= 6 && col < 9) ? 0x0022202E : 0x0024242C);
          buf.fillRect(cr, cellBg);
          if (col == 6 || col == 9) {
            buf.fillRect(Rect(cr.left, cr.top, cr.left + dp(1), cr.bottom), 0x00463E5C);
          }
          const uint pid = cast(uint)(272 + idx);
          const float defV = (col == 11 && r == 0) ? 0.75f : 0.5f;
          const float val = readPlugParam(plug, pid, defV);
          const float diff = val - 0.5f;
          const bool inactive = (diff > -0.015f && diff < 0.015f);
          const float rDial = (cr.width < cr.height ? cr.width : cr.height) * 0.37f;
          if (rDial >= 3.0f) {
            const uint arcCol = (col == 11) ? 0x004ADE80 : ((r == col) ?
                OP_COLS[r] : (col < 6 ? 0x00D4B84A : 0x009B7EC8));
            drawFilledCircle(buf, cr.middlex, cr.middley, rDial * 0.65f, 0x001B1B22);
            if (inactive) {
              drawOpenArc(buf, cr.middlex, cr.middley, rDial, 135.0f, 405.0f,
                  dpf(1.3f), 0x00525264);
            } else {
              drawOpenArc(buf, cr.middlex, cr.middley, rDial, 135.0f, 405.0f,
                  dpf(1.3f), 0x00323240);
              drawOpenArc(buf, cr.middlex, cr.middley, rDial, 135.0f,
                  135.0f + 270.0f * val, dpf(1.9f), arcCol);
            }
          }
        }
      }
      break;
    }
  case BuiltinDeviceKind.SYLPH: {
      const uint CYAN = 0x0032B8FF;
      const uint AMBER = 0x00F59E0B;
      const uint GREEN = 0x0034D399;
      const uint PURPLE = 0x00A78BFA;

      // Deck cards across Part A, Center FX/Punch, Part B
      const int fxSel = (ui.sylphFxTab >= 0 && ui.sylphFxTab < 4) ? ui.sylphFxTab : 0;
      static immutable string[4] FX_TITLES = [
        "FX: DISTORTION", "FX: STEREO CHORUS", "FX: PING-PONG DELAY",
        "FX: HALL REVERB",
      ];
      static immutable uint[4] FX_COLS = [AMBER, CYAN, GREEN, PURPLE];
      static immutable string[9] DECK_TITLES = [
        "OSC A · SUPERSAW", "FILTER A · INDEPENDENT",
        "ENVELOPES A (AMP | FILT)", "OSC B · HARMONIC",
        "FILTER B · INDEPENDENT", "ENVELOPES B (AMP | FILT)",
        "SERIAL MASTER FX CHAIN", "", "SUB · KICK · MOD",
      ];
      static immutable uint[9] DECK_COLS = [
        CYAN, CYAN, GREEN, AMBER, AMBER, PURPLE, CYAN, CYAN, AMBER,
      ];
      foreach (di; 0 .. 9) {
        Rect r = dl.sylphDeckRcs[di];
        const uint dCol = (di == 7) ? FX_COLS[fxSel] : DECK_COLS[di];
        const string dLbl = (di == 7) ? FX_TITLES[fxSel] : DECK_TITLES[di];
        drawThemeCard(buf, r, 0x001D222C, 0x00323948, pal, 2.0f, false);
        buf.fillRect(Rect(r.left + dp(2), r.top + dp(1), r.right - dp(2), r.top + dp(
            3)), dCol);
        drawVCenteredText(buf, valFnt, r.left + dp(6), Rect(r.left,
            r.top + dp(3), r.right, r.top + dp(16)), toUTF32(dLbl), dCol);
      }

      // 4 live ADSR silhouette graphs right above the visual vertical fader bars
      static immutable uint[4] ENV_PIDS = [13u, 17u, 34u, 38u];
      static immutable uint[4] ENV_COLS = [GREEN, CYAN, PURPLE, AMBER];
      foreach (ei; 0 .. 4) {
        Rect cr = dl.sylphEnvCurveRcs[ei];
        drawThemeCard(buf, cr, 0x000D1118, 0x002B364A, pal, 1.5f, true);
        const int pad = dp(3);
        const int cw = cr.width - pad * 2;
        const int ch = cr.height - pad * 2;
        if (cw > dp(8) && ch > dp(6)) {
          const uint eb = ENV_PIDS[ei];
          const float a = readPlugParam(plug, eb + 0, 0.15f) * 0.26f;
          const float d = readPlugParam(plug, eb + 1, 0.70f) * 0.28f;
          const float s = readPlugParam(plug, eb + 2, 0.72f);
          const float r = readPlugParam(plug, eb + 3, 0.56f) * 0.28f;
          const float x0 = cr.left + pad;
          const float yB = cr.bottom - pad;
          const float x1 = x0 + a * cw;
          const float x2 = x1 + d * cw;
          const float x3 = cr.right - pad - r * cw;
          const float x4 = cr.right - pad;
          const float yS = yB - s * ch;
          drawThickLine(buf, x0, yB, x1, cr.top + pad, dpf(1.5f), ENV_COLS[ei]);
          drawThickLine(buf, x1, cr.top + pad, x2, yS, dpf(1.5f), ENV_COLS[ei]);
          drawThickLine(buf, x2, yS, x3, yS, dpf(1.5f), ENV_COLS[ei]);
          drawThickLine(buf, x3, yS, x4, yB, dpf(1.5f), ENV_COLS[ei]);
        }
      }

      // Central Serial FX Chain LCD (`dl.canvasRc`)
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1118, 0x002B364A, pal, 2.0f, true);
      static immutable string[4] FX_SHORT = ["DIST", "CHOR", "DLY", "REV"];
      foreach (fi; 0 .. 4) {
        Rect blk = dl.sylphFxBlockRcs[fi];
        Rect pwr = dl.sylphFxPowerRcs[fi];
        const bool on = readPlugParam(plug, cast(uint)(55 + fi * 4), fi > 0 ? 1.0f : 0.0f) >= 0.5f;
        const bool sel = (fi == fxSel);
        const uint fCol = FX_COLS[fi];
        const uint blkBg = sel ? 0x00222A3A : (on ? 0x00171C26 : 0x0012151C);
        drawThemeCard(buf, blk, blkBg, sel ? fCol : (on ? 0x003B475C : 0x00242A36),
            pal, 2.0f, false);
        if (sel) {
          buf.fillRect(Rect(blk.left + dp(2), blk.bottom - dp(3),
              blk.right - dp(2), blk.bottom - dp(1)), fCol);
        }
        drawCenteredText(buf, valFnt, Rect(blk.left, blk.top + dp(12),
            blk.right, blk.bottom - dp(4)), toUTF32(FX_SHORT[fi]), on ? (sel ?
  fCol : 0x00E2E8F0) : 0x0064748B);
        // Clickable LED Power dot on top-right corner of each block
        drawFilledCircle(buf, pwr.middlex, pwr.middley, dpf(4.0f), on ? fCol
            : 0x00262D3B, on ? 0x00FFFFFF : 0x00475569);
        drawVCenteredText(buf, valFnt, blk.left + dp(4), Rect(blk.left,
            blk.top + dp(1), pwr.left, blk.top + dp(15)), on ? "ON"d : "OFF"d, on ? fCol : 0x00475569);

        // Glowing series signal arrow `->` to next FX block
        if (fi < 3) {
          Rect nxt = dl.sylphFxBlockRcs[fi + 1];
          const float ay = blk.middley;
          drawThickLine(buf, blk.right + dp(1), ay, nxt.left - dp(2), ay,
              dpf(1.5f), on ? fCol : 0x00334155);
          drawThickLine(buf, nxt.left - dp(5), ay - dp(3), nxt.left - dp(2), ay,
              dpf(1.4f), on ? fCol : 0x00334155);
          drawThickLine(buf, nxt.left - dp(5), ay + dp(3), nxt.left - dp(2), ay,
              dpf(1.4f), on ? fCol : 0x00334155);
        }
      }

      // Bottom area inside FX Chain LCD: Live visualizer for currently selected FX
      Rect viz = Rect(c.left + dp(6), dl.sylphFxBlockRcs[0].bottom + dp(6),
          c.right - dp(6), c.bottom - dp(5));
      if (viz.width > dp(24) && viz.height > dp(16)) {
        drawPanelGrid(buf, viz, pal);
        const uint vCol = FX_COLS[fxSel];
        const float midY = viz.middley;
        if (fxSel == 0) {
          // Waveshaper transfer curve (Distortion)
          const float drv = 1.0f + readPlugParam(plug, 56, 0.2f) * 6.5f;
          const float inv = 1.0f / tanhf(drv);
          float px = viz.left + dp(4);
          float py = viz.bottom - dp(4);
          const float vw = viz.width - dp(8);
          const float vh = viz.height - dp(8);
          foreach (i; 1 .. 33) {
            const float t = cast(float)i / 32.0f;
            const float xIn = t * 2.0f - 1.0f;
            const float yOut = tanhf(xIn * drv) * inv;
            const float nx = viz.left + dp(4) + t * vw;
            const float ny = midY - yOut * vh * 0.45f;
            drawThickLine(buf, px, py, nx, ny, dpf(1.8f), vCol);
            px = nx;
            py = ny;
          }
        } else if (fxSel == 1) {
          // Dual LFO modulated stereo phase waves (Chorus)
          const float dep = 0.2f + readPlugParam(plug, 61, 0.55f) * 0.7f;
          const float vw = viz.width - dp(8);
          const float vh = viz.height - dp(8);
          float px = viz.left + dp(4);
          float pyL = midY;
          float pyR = midY;
          foreach (i; 1 .. 41) {
            const float t = cast(float)i / 40.0f;
            const float nx = viz.left + dp(4) + t * vw;
            const float yL = midY - sinf(t * 14.0f) * dep * vh * 0.42f;
            const float yR = midY - sinf(t * 14.0f + 1.3f) * dep * vh * 0.42f;
            drawThickLine(buf, px, pyL, nx, yL, dpf(1.5f), CYAN);
            drawThickLine(buf, px, pyR, nx, yR, dpf(1.5f), AMBER);
            px = nx;
            pyL = yL;
            pyR = yR;
          }
        } else if (fxSel == 2) {
          // Ping-pong echo tap bars (Delay)
          const float fb = readPlugParam(plug, 65, 0.44f);
          const float tNorm = readPlugParam(plug, 64, 0.58f);
          const int stepPx = dp(10) + cast(int)(tNorm * dp(18));
          float amp = 0.90f;
          int tx = viz.left + dp(8);
          int tap = 0;
          while (tx + dp(4) < viz.right - dp(6) && tap < 10) {
            const int bh = cast(int)(amp * (viz.height - dp(12)) * 0.48f);
            const uint tc = (tap % 2 == 0) ? GREEN : CYAN;
            buf.fillRect(Rect(tx, cast(int)midY - bh, tx + dp(4), cast(int)midY + bh),
                tc);
            amp *= (0.35f + fb * 0.52f);
            tx += stepPx;
            tap++;
          }
        } else {
          // Exponential reverberant decay silhouette (Reverb)
          const float sz = readPlugParam(plug, 68, 0.72f);
          const float dmp = readPlugParam(plug, 69, 0.28f);
          const float vw = viz.width - dp(8);
          const float vh = viz.height - dp(8);
          float px = viz.left + dp(4);
          float py = viz.top + dp(6);
          foreach (i; 1 .. 33) {
            const float t = cast(float)i / 32.0f;
            const float env = expf(-t * (5.2f - sz * 3.4f + dmp * 1.2f));
            const float nx = viz.left + dp(4) + t * vw;
            const float ny = viz.bottom - dp(4) - env * vh * 0.85f;
            drawThickLine(buf, px, py, nx, ny, dpf(1.8f), vCol);
            px = nx;
            py = ny;
          }
        }
      }
      break;
    }
  case BuiltinDeviceKind.AUX: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, pal.bgLcd, pal.borderSubtle, pal, 2.0f, true);
      const float g = readPlugParam(plug, 0, 0.8f);
      drawCenteredText(buf, uiFnt, c, toUTF32(format("AUX SEND  ·  %.0f%%",
          g * 100.0f)), pal.accentCyan);
      break;
    }
  case BuiltinDeviceKind.FLARE: {
      static immutable uint[3] STAGE_COLS = [0x00F59E0B, 0x00F97316, 0x0038BDF8];
      static immutable string[3] STAGE_LBLS = ["STAGE 1", "STAGE 2", "STAGE 3"];
      const int stageW = dl.canvasRc.width / 3;
      foreach (s; 0 .. 3) {
        const int sx0 = dl.canvasRc.left + s * stageW + dp(2);
        const int sx1 = dl.canvasRc.left + (s + 1) * stageW - dp(2);
        Rect cardRc = Rect(sx0, dl.canvasRc.top, sx1, dl.canvasRc.bottom);
        drawThemeCard(buf, cardRc, pal.bgPanelAlt, pal.borderSubtle, pal, 2.0f, false);
        drawVCenteredText(buf, uiFnt, sx0 + dp(6), Rect(sx0 + dp(4),
            cardRc.top + dp(2), sx1 - dp(56), cardRc.top + dp(20)),
            toUTF32(STAGE_LBLS[s]), STAGE_COLS[s]);

        // Transfer-curve preview canvas inside each stage card
        Rect cv = Rect(sx0 + dp(5), cardRc.top + dp(22), sx1 - dp(5), cardRc
            .bottom - dp(54));
        if (cv.width > dp(16) && cv.height > dp(16)) {
          drawThemeCard(buf, cv, 0x000D1117, pal.borderSubtle, pal, 1.5f, true);
          drawPanelGrid(buf, cv, pal);
          const uint basePid = cast(uint)(2 + s * 4);
          const int cIdx = cast(int)(readPlugParam(plug, basePid, 0.0f) * 6.0f + 0.5f);
          const float drv = readPlugParam(plug, basePid + 1, s == 0 ? 0.35f : 0.0f);
          const float bias = readPlugParam(plug, basePid + 2, 0.5f);
          const float mix = readPlugParam(plug, basePid + 3, s == 0 ? 1.0f : 0.0f);
          const int pad = dp(4);
          const int cw = cv.width - pad * 2;
          const int ch = cv.height - pad * 2;
          float px = cv.left + pad;
          float py = cv.bottom - pad;
          enum int N = 32;
          foreach (i; 0 .. N + 1) {
            const float t = cast(float)i / cast(float)N;
            const float xIn = t * 2.0f - 1.0f;
            float yWet = evalFlareTransfer(xIn, cIdx, drv, bias);
            float yOut = xIn * (1.0f - mix) + yWet * mix;
            if (yOut < -1.0f)
              yOut = -1.0f;
            else if (yOut > 1.0f)
              yOut = 1.0f;
            const float x = cv.left + pad + t * cw;
            const float y = cv.top + pad + (1.0f - (yOut + 1.0f) * 0.5f) * ch;
            if (i > 0) {
              drawThickLine(buf, px, py, x, y, dpf(1.9f), STAGE_COLS[s]);
            }
            px = x;
            py = y;
          }
        }
      }
      break;
    }
  case BuiltinDeviceKind.VELOFILTER: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      const int pad = dp(8);
      const int sw = c.width - pad * 2;
      const int sh = c.height - pad * 2;
      if (sw > dp(20) && sh > dp(16)) {
        drawPanelGrid(buf, c, pal);
        const int mode = cast(int)(readPlugParam(plug, 0, 0.0f) * 8.0f + 0.5f);
        const float cutNorm = readPlugParam(plug, 1, 0.75f);
        const float cutHz = eqNormToFreq(cutNorm);
        const float res = readPlugParam(plug, 2, 0.15f);
        const float mrp = readPlugParam(plug, 4, 0.0f);
        const float envAmt = (readPlugParam(plug, 9, 0.5f) - 0.5f) * 2.0f;
        const float envLvl = plug.telemetry.hasTelemetry ? clamp01(plug.telemetry
            .envLevel) : 0.0f;

        // Frequency-response curve
        enum int N = 56;
        float px = c.left + pad;
        float py = c.middley;
        const int yZero = c.top + pad + cast(int)((20.0f / 48.0f) * sh);
        foreach (i; 0 .. N + 1) {
          const float t = cast(float)i / cast(float)N;
          const float hz = 20.0f * powf(1000.0f, t);
          const float db = evalVeloFilterMagDb(hz, mode, cutHz, res, mrp);
          const float x = c.left + pad + t * sw;
          const float y = c.top + pad + (1.0f - (db + 28.0f) / 48.0f) * sh;
          if (i > 0) {
            const int ry0 = (cast(int)y < yZero) ? cast(int)y : yZero;
            const int ry1 = (cast(int)y > yZero) ? cast(int)y : yZero;
            if (ry1 > ry0) {
              buf.fillRect(Rect(cast(int)px, ry0, cast(int)x + 1, ry1), 0xD838BDF8);
            }
            drawThickLine(buf, px, py, x, y, dpf(2.0f), pal.accentCyan);
          }
          px = x;
          py = y;
        }

        // Cutoff cursor & live envelope-modulated cursor
        const int cx = c.left + pad + cast(int)(cutNorm * sw);
        buf.fillRect(Rect(cx, c.top + dp(2), cx + dp(2), c.bottom - dp(2)), pal
            .accentOrange);
        if (envLvl > 0.01f) {
          const float modNorm = clamp01(cutNorm + envAmt * envLvl * 0.45f);
          const int mx = c.left + pad + cast(int)(modNorm * sw);
          buf.fillRect(Rect(mx, c.top + dp(4), mx + dp(2), c.bottom - dp(4)), pal
              .accentGreen);
        }

        // Env follower telemetry bar along bottom-right of canvas
        Rect envBar = Rect(c.right - dp(76), c.top + dp(5), c.right - dp(6), c
            .top + dp(14));
        buf.fillRect(envBar, 0x001B222C);
        const int fillW = cast(int)(envLvl * envBar.width);
        if (fillW > 0) {
          buf.fillRect(Rect(envBar.left, envBar.top, envBar.left + fillW,
              envBar.bottom), pal.accentGreen);
        }
        drawVCenteredText(buf, valFnt, c.left + dp(8), Rect(c.left + dp(4),
            c.top + dp(2), c.right - dp(80), c.top + dp(16)),
            toUTF32(format("CUT %s · RES %.0f%% · ENV %.0f%%",
              formatFreq(cutHz), res * 100.0f, envLvl * 100.0f)), pal.accentCyan);
      }
      break;
    }
  case BuiltinDeviceKind.GATOR: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      const float thrDb = readPlugParam(plug, 0, 0.625f) * 80.0f - 80.0f;
      const float retDb = readPlugParam(plug, 1, 0.25f) * 24.0f;
      const float closeDb = thrDb - retDb;
      const float flrDb = readPlugParam(plug, 3, 0.0f) * 80.0f - 80.0f;
      const bool gateOpen = plug.telemetry.hasTelemetry ? plug.telemetry.gateOpen : false;
      const float grDb = plug.telemetry.hasTelemetry ? plug.telemetry
        .gainReductionDb : 0.0f;

      // Right aux card with live Gate Open/Closed LED
      drawThemeCard(buf, dl.auxRc, pal.bgPanelAlt, pal.borderSubtle, pal, 2.0f, false);
      const uint ledCol = gateOpen ? pal.accentGreen : pal.accentRed;
      drawFilledCircle(buf, dl.auxRc.left + dp(14), dl.auxRc.top + dp(12),
          dpf(5.0f), ledCol, 0x00FFFFFF);
      drawVCenteredText(buf, uiFnt, dl.auxRc.left + dp(24),
          Rect(dl.auxRc.left + dp(22), dl.auxRc.top + dp(3),
            dl.auxRc.right - dp(2), dl.auxRc.top + dp(21)), toUTF32(gateOpen ?
            "OPEN" : "CLOSED"), ledCol);

      // Hysteresis meter & GR bar inside canvasRc
      const int pad = dp(8);
      const int mw = c.width - pad * 2;
      if (mw > dp(24)) {
        // Horizontal threshold & hysteresis band bar (-80..0 dB)
        Rect meterRc = Rect(c.left + pad, c.top + dp(22), c.right - pad, c.top + dp(
            44));
        buf.fillRect(meterRc, 0x00181F2A);
        const float thrN = normalizeDb(thrDb, -80.0f, 0.0f);
        const float clsN = normalizeDb(closeDb, -80.0f, 0.0f);
        const int xThr = meterRc.left + cast(int)(thrN * meterRc.width);
        const int xCls = meterRc.left + cast(int)(clsN * meterRc.width);
        if (xThr > xCls) {
          buf.fillRect(Rect(xCls, meterRc.top, xThr, meterRc.bottom), 0xB038BDF8);
        }
        buf.fillRect(Rect(xThr, meterRc.top - dp(2), xThr + dp(2), meterRc.bottom + dp(
            2)), pal.accentGreen);
        buf.fillRect(Rect(xCls, meterRc.top, xCls + dp(2), meterRc.bottom), pal
            .accentCyan);

        // Live Gain Reduction bar (right-to-left attenuation)
        Rect grRc = Rect(c.left + pad, meterRc.bottom + dp(10), c.right - pad,
            meterRc.bottom + dp(28));
        buf.fillRect(grRc, 0x00181F2A);
        const float grAmt = clamp01((-grDb) / 60.0f);
        const int grW = cast(int)(grAmt * grRc.width);
        if (grW > 0) {
          buf.fillRect(Rect(grRc.right - grW, grRc.top, grRc.right, grRc.bottom), pal
              .accentOrange);
        }
        drawVCenteredText(buf, valFnt, c.left + pad, Rect(c.left + pad,
            c.top + dp(3), c.right - pad, c.top + dp(19)),
            toUTF32(format("OPEN %.0fdB · CLOSE %.0fdB · FLR %.0fdB",
              thrDb, closeDb, flrDb)), pal.fgText);
        drawVCenteredText(buf, valFnt, grRc.left + dp(4), grRc,
            toUTF32(format("GR  %.1f dB", grDb)), 0x00FFFFFF);
      }
      break;
    }
  case BuiltinDeviceKind.TRIM: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 1.5f, true);
      const float gDb = (readPlugParam(plug, 0, 0.5f) - 0.5f) * 72.0f;
      const float wPct = readPlugParam(plug, 4, 0.25f) * 400.0f;
      drawCenteredText(buf, valFnt, c, toUTF32(format("%+.1fdB · W %.0f%%",
          gDb, wPct)), pal.accentOrange);
      break;
    }
  case BuiltinDeviceKind.SPECTRA: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      const int pad = dp(8);
      const int sw = c.width - pad * 2;
      const int sh = c.height - pad * 2;
      if (sw > dp(24) && sh > dp(20)) {
        // Log-frequency gridlines
        static immutable float[6] S_HZ = [50, 100, 500, 1000, 5000, 10000];
        static immutable string[6] S_LBL = [
          "50", "100", "500", "1k", "5k", "10k"
        ];
        foreach (gi, hz; S_HZ) {
          const int gx = c.left + pad + cast(int)(eqFreqToNorm(hz) * sw);
          buf.fillRect(Rect(gx, c.top + dp(2), gx + dp(1), c.bottom - dp(2)), 0xE8FFFFFF);
          if (gx + dp(20) < c.right) {
            drawVCenteredText(buf, valFnt, gx + dp(2), Rect(gx,
                c.bottom - dp(13), gx + dp(26), c.bottom - dp(1)), toUTF32(S_LBL[gi]),
                0x80FFFFFF);
          }
        }
        // Horizontal dB lines (-60, -36, -12 dB)
        foreach (dbTick; [-60.0f, -36.0f, -12.0f]) {
          const int gy = c.bottom - pad - cast(int)(normalizeDb(dbTick, -84.0f, 6.0f) * sh);
          buf.fillRect(Rect(c.left + dp(2), gy, c.right - dp(2), gy + dp(1)), 0xECFFFFFF);
        }

        // Plot live spectrum bins from DeviceTelemetry (falling back to specOutDb)
        const(float)[] bins = plug.telemetry.spectrumBins.length >= 2 ?
          plug.telemetry.spectrumBins : plug.specOutDb;
        if (bins.length >= 2) {
          float px = c.left + pad;
          float py = c.bottom - pad - normalizeDb(bins[0], -84.0f, 6.0f) * sh;
          foreach (i; 1 .. bins.length) {
            const float t = cast(float)i / cast(float)(bins.length - 1);
            const float x = c.left + pad + t * sw;
            const float y = c.bottom - pad - normalizeDb(bins[i], -84.0f, 6.0f) * sh;
            if (cast(int)y < c.bottom - pad) {
              const int bx0 = cast(int)px;
              const int bx1 = (cast(int)x > bx0) ? cast(int)x : (bx0 + dp(1));
              buf.fillRect(Rect(bx0, cast(int)y, bx1, c.bottom - pad), 0xCC38BDF8);
            }
            drawThickLine(buf, px, py, x, y, dpf(1.7f), pal.accentOrange);
            px = x;
            py = y;
          }
        }
        drawVCenteredText(buf, valFnt, c.left + dp(6), Rect(c.left + dp(4),
            c.top + dp(2), c.right - dp(4), c.top + dp(15)),
            toUTF32("SPECTRA · 20Hz – 20kHz FFT"), pal.accentCyan);
      }

      // Right LUFS + True-Peak metering card driven by DeviceTelemetry
      drawThemeCard(buf, dl.auxRc, pal.bgPanelAlt, pal.borderSubtle, pal, 2.0f, false);
      const float mLufs = plug.telemetry.hasTelemetry ? plug.telemetry
        .lufsMomentary : -70.0f;
      const float sLufs = plug.telemetry.hasTelemetry ? plug.telemetry
        .lufsShortTerm : -70.0f;
      const float iLufs = plug.telemetry.hasTelemetry ? plug.telemetry
        .lufsIntegrated : -70.0f;
      const float tpDb = plug.telemetry.hasTelemetry ? plug.telemetry.truePeakDb : -100.0f;

      void drawLufsRow(int y0, string lbl, float val, float minV, float maxV,
          uint barCol, string unit) {
        drawVCenteredText(buf, valFnt, dl.auxRc.left + dp(5),
            Rect(dl.auxRc.left + dp(4), y0, dl.auxRc.left + dp(34), y0 + dp(14)), toUTF32(
              lbl), pal.fgText);
        const string numStr = (val <= minV + 0.5f) ? "-inf" : format("%.1f%s", val,
            unit);
        drawVCenteredText(buf, valFnt, dl.auxRc.left + dp(36),
            Rect(dl.auxRc.left + dp(36), y0, dl.auxRc.right - dp(4), y0 + dp(14)),
            toUTF32(numStr), barCol);
        Rect barRc = Rect(dl.auxRc.left + dp(5), y0 + dp(16), dl.auxRc.right - dp(
            5), y0 + dp(24));
        buf.fillRect(barRc, 0x00131820);
        const int fw = cast(int)(normalizeDb(val, minV, maxV) * barRc.width);
        if (fw > 0) {
          buf.fillRect(Rect(barRc.left, barRc.top, barRc.left + fw, barRc.bottom),
              barCol);
        }
      }

      const int rTop = dl.auxRc.top + dp(6);
      const int rStep = dp(32);
      drawLufsRow(rTop, "M", mLufs, -60.0f, 0.0f, pal.accentGreen, " LUFS");
      drawLufsRow(rTop + rStep, "S", sLufs, -60.0f, 0.0f, pal.accentCyan, " LUFS");
      drawLufsRow(rTop + rStep * 2, "I", iLufs, -60.0f, 0.0f, pal.accentOrange, " LUFS");
      drawLufsRow(rTop + rStep * 3, "TP", tpDb, -60.0f, 3.0f, tpDb >= -1.0f ?
          pal.accentRed : pal.accentOrange, " dBTP");
      break;
    }
  case BuiltinDeviceKind.CHROMA: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      const bool valid = plug.telemetry.hasTelemetry && plug.telemetry.pitchValid;
      const float hz = valid ? plug.telemetry.pitchHz : 0.0f;
      const float cents = valid ? plug.telemetry.pitchCents : 0.0f;
      const string noteStr = valid ? midiNoteToChromaticName(plug.telemetry
          .pitchMidiNote) : "--";
      const float absC = cents >= 0.0f ? cents : -cents;
      const uint tuneCol = !valid ? pal.fgMuted : (absC <= 5.0f ? pal.accentGreen
          : (absC <= 15.0f ? pal.accentOrange : pal.accentRed));

      // Large chromatic note LCD
      FontRef bigFnt = getDawMonoFont(28, fnt, FontWeight.Bold);
      drawCenteredText(buf, bigFnt, Rect(c.left, c.top + dp(6), c.right, c.top + dp(
          56)), toUTF32(noteStr), tuneCol);

      // Detected Hz & cents readout
      const string infoStr = valid ? format("%.1f Hz  ·  %+.1f ct", hz, cents) : "Listening...";
      drawCenteredText(buf, valFnt, Rect(c.left, c.top + dp(58), c.right, c.top + dp(
          74)), toUTF32(infoStr), pal.fgText);

      // Cent-deviation bar & needle (-50 .. +50 ct)
      const int pad = dp(16);
      Rect barRc = Rect(c.left + pad, c.bottom - dp(32), c.right - pad, c.bottom - dp(
          16));
      buf.fillRect(barRc, 0x00181F2A);
      const int midX = barRc.middlex;
      buf.fillRect(Rect(midX - dp(1), barRc.top - dp(3), midX + dp(1), barRc
          .bottom + dp(3)), 0x00FFFFFF);
      if (valid) {
        float clampedC = cents;
        if (clampedC < -50.0f)
          clampedC = -50.0f;
        else if (clampedC > 50.0f)
          clampedC = 50.0f;
        const float normC = (clampedC + 50.0f) / 100.0f;
        const int needleX = barRc.left + cast(int)(normC * barRc.width);
        const int x0 = needleX < midX ? needleX : midX;
        const int x1 = needleX > midX ? needleX : midX;
        if (x1 > x0) {
          buf.fillRect(Rect(x0, barRc.top + dp(2), x1, barRc.bottom - dp(2)), tuneCol);
        }
        buf.fillRect(Rect(needleX - dp(2), barRc.top - dp(4), needleX + dp(2), barRc
            .bottom + dp(4)), 0x00FFFFFF);
      }
      drawVCenteredText(buf, valFnt, barRc.left, Rect(barRc.left,
          barRc.bottom + dp(1), barRc.left + dp(36), c.bottom - dp(1)), toUTF32("-50"),
          pal.fgMuted);
      drawCenteredText(buf, valFnt, Rect(midX - dp(12), barRc.bottom + dp(1),
          midX + dp(12), c.bottom - dp(1)), toUTF32("0"), pal.fgText);
      drawVCenteredText(buf, valFnt, barRc.right - dp(26),
          Rect(barRc.right - dp(32), barRc.bottom + dp(1), barRc.right, c.bottom - dp(
            1)), toUTF32("+50"), pal.fgMuted);
      break;
    }
  case BuiltinDeviceKind.CHRONOCUT: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      const int pad = dp(10);
      const int topPad = dp(18);
      const int sw = c.width - pad * 2;
      const int sh = c.height - topPad - pad;
      if (sw > dp(24) && sh > dp(20)) {
        const bool twoBars = readPlugParam(plug, 4, 1.0f) >= 0.5f;
        const int numBeats = twoBars ? 8 : 4;
        const float cycleBeats = cast(float)numBeats;
        const int tSlot = cast(int)(readPlugParam(plug, 0, 0.0f) * 11.0f + 0.5f);
        const int vSlot = cast(int)(readPlugParam(plug, 1, 0.0f) * 11.0f + 0.5f);

        // Beat gridlines (4 beats or 8 beats) + bar midpoint highlight
        foreach (bi; 0 .. numBeats + 1) {
          const int gx = c.left + pad + cast(int)((cast(float)bi / cycleBeats) * sw);
          const uint col = (bi == 0 || bi == numBeats || (twoBars && bi == 4)) ? 0xD0FFFFFF : 0xEBFFFFFF;
          buf.fillRect(Rect(gx, c.top + topPad, gx + dp(1), c.bottom - dp(2)), col);
          if (bi < numBeats) {
            drawVCenteredText(buf, valFnt, gx + dp(3), Rect(gx,
                c.bottom - dp(13), gx + dp(20), c.bottom - dp(1)),
                toUTF32(format("%d", bi + 1)), 0x88FFFFFF);
          }
        }
        // Horizontal quarter lines
        foreach (hi; 1 .. 4) {
          const int gy = c.top + topPad + (sh * hi) / 4;
          buf.fillRect(Rect(c.left + dp(2), gy, c.right - dp(2), gy + dp(1)), 0xECFFFFFF);
        }

        const bool isVol = (ui.chronoCurveTab == 1);
        float[9] tPts;
        float[9] vPts;
        foreach (i; 0 .. 9) {
          const float ph = cast(float)i / 8.0f;
          tPts[i] = (ui.chronoSyncedTimeSlot == tSlot) ? ui.chronoTimePts[i]
            : chronoPresetTimeNorm(tSlot, ph, cycleBeats);
          vPts[i] = (ui.chronoSyncedVolSlot == vSlot) ? ui.chronoVolPts[i]
            : chronoPresetVolNorm(vSlot, ph, cycleBeats);
        }

        // Draw inactive reference curve faintly
        const float[9] bgPts = isVol ? tPts : vPts;
        const uint bgCol = isVol ? 0x9038BDF8 : 0x90F97316;
        foreach (i; 0 .. 8) {
          const float x0 = c.left + pad + (cast(float)i / 8.0f) * sw;
          const float y0 = c.bottom - pad - clamp01(bgPts[i]) * sh;
          const float x1 = c.left + pad + (cast(float)(i + 1) / 8.0f) * sw;
          const float y1 = c.bottom - pad - clamp01(bgPts[i + 1]) * sh;
          drawThickLine(buf, x0, y0, x1, y1, dpf(1.1f), bgCol);
        }

        // Draw active editable curve with smooth interpolated fill + glow halo + draggable nodes
        const float[9] actPts = isVol ? vPts : tPts;
        const uint actCol = isVol ? pal.accentOrange : pal.accentCyan;
        const uint fillCol = isVol ? 0xD6F97316 : 0xD638BDF8;
        const uint glowCol = (actCol & 0x00FFFFFF) | 0xB4000000;
        const int colStep = dp(3) > 1 ? dp(3) : 1;
        foreach (i; 0 .. 8) {
          const float x0 = c.left + pad + (cast(float)i / 8.0f) * sw;
          const float y0 = c.bottom - pad - clamp01(actPts[i]) * sh;
          const float x1 = c.left + pad + (cast(float)(i + 1) / 8.0f) * sw;
          const float y1 = c.bottom - pad - clamp01(actPts[i + 1]) * sh;
          const int ix0 = cast(int)x0;
          const int ix1 = cast(int)x1;
          const int segW = ix1 - ix0;
          if (segW > 0) {
            for (int sx = ix0; sx < ix1; sx += colStep) {
              const int nx = (sx + colStep < ix1) ? (sx + colStep) : ix1;
              const float frac = cast(float)(sx - ix0 + (nx - sx) * 0.5f) / cast(
                  float)segW;
              const int fy = cast(int)(y0 + (y1 - y0) * frac);
              if (fy < c.bottom - pad) {
                buf.fillRect(Rect(sx, fy, nx, c.bottom - pad), fillCol);
              }
            }
          }
          drawThickLine(buf, x0, y0, x1, y1, dpf(4.4f), glowCol);
          drawThickLine(buf, x0, y0, x1, y1, dpf(2.2f), actCol);
        }
        foreach (i; 0 .. 9) {
          const int nx = c.left + pad + cast(int)((cast(float)i / 8.0f) * sw);
          const int ny = c.bottom - pad - cast(int)(clamp01(actPts[i]) * sh);
          const bool grabbed = (ui.chronoDragPoint == i);
          drawFilledCircle(buf, nx, ny, grabbed ? dp(7) : dp(6), glowCol);
          drawFilledCircle(buf, nx, ny, grabbed ? dp(5) : dp(4), grabbed ? 0x00FFFFFF : actCol);
          drawFilledCircle(buf, nx, ny, dp(2), 0x000D1117);
        }

        // Active beat playhead cursor
        if (model) {
          const double bpm = model.bpm > 1.0 ? model.bpm : 120.0;
          const double totalBeats = model.playheadPosSec * (bpm / 60.0);
          double beatPhase = (totalBeats / cast(double)cycleBeats);
          beatPhase = beatPhase - cast(double)(cast(long)beatPhase);
          if (beatPhase < 0.0)
            beatPhase += 1.0;
          const int playX = c.left + pad + cast(int)(beatPhase * sw);
          buf.fillRect(Rect(playX - dp(1), c.top + dp(2), playX + dp(1), c.bottom - dp(
              2)), pal.accentOrange);
        }

        drawVCenteredText(buf, valFnt, c.left + dp(6), Rect(c.left + dp(4),
            c.top + dp(2), c.right - dp(4), c.top + dp(15)), toUTF32(format(
            "CHRONOCUT · %s ENVELOPE (%s) · Drag nodes / R-Click reset",
            isVol ? "VOLUME" : "TIME", twoBars ? "2 BARS" : "1 BAR")), actCol);
      }
      break;
    }
  case BuiltinDeviceKind.AETHERVERB: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      const float blend = readPlugParam(plug, 1, 0.5f);
      const float dec = readPlugParam(plug, 2, 0.7f);
      const float dmp = readPlugParam(plug, 3, 0.3f);
      const float shm = readPlugParam(plug, 4, 0.0f);
      const bool shimUp = readPlugParam(plug, 5, 1.0f) >= 0.5f;
      const bool freezeOn = readPlugParam(plug, 6, 0.0f) >= 0.5f;
      const float pd = readPlugParam(plug, 7, 0.05f);
      const float dck = readPlugParam(plug, 10, 0.0f);
      const int modeIdx = cast(int)(readPlugParam(plug, 0, 0.0f) * 3.0f + 0.5f);
      static immutable string[4] AV_MODE_LBLS = [
        "SERIAL (IR→FDN)", "PARALLEL (IR+FDN)", "ALGO FDN ONLY", "CONV IR ONLY"
      ];

      const int pad = dp(10);
      const int sw = c.width - pad * 2;
      const int sh = c.height - pad * 2;
      if (sw > dp(24) && sh > dp(20)) {
        const int pdPx = cast(int)(pd * sw * 0.22f);
        const int tailW = sw - pdPx;
        // Pre-delay gap marker
        if (pdPx > dp(2)) {
          buf.fillRect(Rect(c.left + pad, c.top + pad, c.left + pad + pdPx, c
              .bottom - pad), 0xE838BDF8);
        }
        // Reverb decay envelope (IR + FDN hybrid tail)
        const int steps = 40;
        float px = c.left + pad + pdPx;
        float py = c.bottom - pad - sh * 0.85f;
        foreach (si; 1 .. steps + 1) {
          const float t = cast(float)si / cast(float)steps;
          const float rate = freezeOn ? 0.08f : (0.9f + (1.0f - dec) * 4.5f + dmp * 1.6f);
          const float env = freezeOn ? (0.85f - 0.08f * t) : expf(-t * rate);
          const float x = c.left + pad + pdPx + t * tailW;
          const float y = c.bottom - pad - clamp01(env) * (sh * 0.85f);
          if (cast(int)y < c.bottom - pad) {
            const uint fillCol = freezeOn ? 0xCC38BDF8 : 0xCCA855F7;
            buf.fillRect(Rect(cast(int)px, cast(int)y, cast(int)x + dp(1), c
                .bottom - pad), fillCol);
          }
          drawThickLine(buf, px, py, x, y, dpf(2.0f), freezeOn ? pal.accentCyan : pal
              .accentPurple);
          // Shimmer overtone sparkle curve
          if (shm > 0.02f) {
            const float sEnv = env * shm * (0.65f + 0.35f * sinf(t * 25.0f));
            const float sy = c.bottom - pad - clamp01(sEnv) * (sh * 0.85f);
            drawFilledCircle(buf, cast(int)x, cast(int)sy, dp(2), shimUp ?
                pal.accentOrange : pal.accentCyan);
          }
          px = x;
          py = y;
        }
        drawVCenteredText(buf, valFnt, c.left + dp(6), Rect(c.left + dp(4),
            c.top + dp(2), c.right - dp(4), c.top + dp(15)),
            toUTF32(format("AETHERVERB · %s%s", AV_MODE_LBLS[modeIdx < 4 ?
  modeIdx
                : 0], freezeOn ? " · FROZEN" : "")), freezeOn ? pal.accentCyan : pal
              .accentPurple);
      }

      // Right card: IR/FDN Blend label + Ducking meter bar
      drawThemeCard(buf, dl.auxRc, pal.bgPanelAlt, pal.borderSubtle, pal, 2.0f, false);
      drawVCenteredText(buf, valFnt, dl.auxRc.left + dp(6),
          Rect(dl.auxRc.left + dp(4), dl.auxRc.top + dp(2),
            dl.auxRc.right - dp(4), dl.auxRc.top + dp(15)),
          toUTF32(format("FDN %.0f%%", blend * 100.0f)), pal.accentPurple);
      // Ducking meter bar beside blend fader
      Rect duckBar = Rect(dl.auxRc.left + dp(44), dl.auxRc.top + dp(18),
          dl.auxRc.right - dp(8), dl.auxRc.bottom - dp(16));
      buf.fillRect(duckBar, 0x00131820);
      const int dFill = cast(int)(dck * duckBar.height);
      if (dFill > 0) {
        buf.fillRect(Rect(duckBar.left + dp(2), duckBar.top,
            duckBar.right - dp(2), duckBar.top + dFill), pal.accentOrange);
      }
      drawCenteredText(buf, valFnt, Rect(duckBar.left - dp(4),
          dl.auxRc.bottom - dp(14), duckBar.right + dp(4), dl.auxRc.bottom - dp(1)),
          toUTF32("DUCK"), pal.accentOrange);
      break;
    }
  case BuiltinDeviceKind.KASSET: {
      Rect c = dl.canvasRc;
      // Warm analog cassette deck housing
      drawThemeCard(buf, c, 0x00161310, pal.borderSubtle, pal, 2.5f, true);
      const float sat = readPlugParam(plug, 5, 0.3f);
      const float wow = readPlugParam(plug, 6, 0.2f);
      const float flt = readPlugParam(plug, 7, 0.15f);
      const float hp = readPlugParam(plug, 9, 0.15f);
      const float lp = readPlugParam(plug, 10, 0.75f);
      const int pad = dp(10);
      const int cy = c.middley + dp(4);
      const int rReel = (c.height > dp(76)) ? dp(24) : dp(18);
      const int leftCx = c.left + dp(56);
      const int rightCx = c.right - dp(56);

      // Tape path bridge between reels
      buf.fillRect(Rect(leftCx, cy - dp(6), rightCx, cy + dp(6)), 0x00241C14);
      drawThickLine(buf, leftCx, cy - dp(4), rightCx, cy - dp(4), dpf(1.5f), pal
          .accentOrange);
      drawThickLine(buf, leftCx, cy + dp(4), rightCx, cy + dp(4), dpf(1.5f),
          adjustColorBrightness(pal.accentOrange, -45));

      // Dual cassette reels with spokes
      foreach (rcx; [leftCx, rightCx]) {
        drawFilledCircle(buf, rcx, cy, rReel, 0x002B221A);
        drawFilledCircle(buf, rcx, cy, rReel - dp(5), 0x0014100C);
        drawFilledCircle(buf, rcx, cy, dp(7), pal.accentOrange);
        drawFilledCircle(buf, rcx, cy, dp(3), 0x00161310);
      }

      // Center tape window showing HP/LP filter bandpass & saturation warmth
      Rect winRc = Rect(leftCx + rReel + dp(10), c.top + dp(18),
          rightCx - rReel - dp(10), c.bottom - dp(10));
      if (winRc.width > dp(40) && winRc.height > dp(20)) {
        drawThemeCard(buf, winRc, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
        const int hpX = winRc.left + dp(4) + cast(int)(hp * (winRc.width - dp(8)) * 0.45f);
        const int lpX = winRc.left + dp(4) + cast(int)((0.45f + lp * 0.55f) * (winRc
            .width - dp(8)));
        if (lpX > hpX) {
          buf.fillRect(Rect(hpX, winRc.top + dp(6), lpX, winRc.bottom - dp(4)), 0xCCF97316);
          drawThickLine(buf, winRc.left + dp(4), winRc.bottom - dp(4), hpX,
              winRc.top + dp(8), dpf(1.6f), pal.accentCyan);
          drawThickLine(buf, hpX, winRc.top + dp(8), lpX, winRc.top + dp(8),
              dpf(1.8f), pal.accentOrange);
          drawThickLine(buf, lpX, winRc.top + dp(8), winRc.right - dp(4),
              winRc.bottom - dp(4), dpf(1.6f), pal.accentCyan);
        }
        drawCenteredText(buf, valFnt, Rect(winRc.left, winRc.bottom - dp(15),
            winRc.right, winRc.bottom - dp(2)),
            toUTF32(format("SAT %.0f%% · W/F %.0f%%",
              sat * 100.0f, (wow + flt) * 50.0f)), pal.fgText);
      }

      drawVCenteredText(buf, valFnt, c.left + dp(6), Rect(c.left + dp(4),
          c.top + dp(2), c.right - dp(4), c.top + dp(15)),
          toUTF32("KASSET · ANALOG TAPE & BBD ECHO"), pal.accentOrange);
      break;
    }
  case BuiltinDeviceKind.DRIFTSHIFT: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      const int curMode = cast(int)(readPlugParam(plug, 0, 0.0f) * 2.0f + 0.5f);
      const float stVal = (readPlugParam(plug, 1, 0.5f) - 0.5f) * 48.0f;
      const float ctVal = (readPlugParam(plug, 2, 0.5f) - 0.5f) * 200.0f;
      const float fmVal = readPlugParam(plug, 3, 0.0f);
      const float fqNorm = readPlugParam(plug, 4, 0.5f);
      const bool midiTrk = readPlugParam(plug, 5, 0.0f) >= 0.5f;

      string mainReadout;
      string subReadout;
      float barNorm = 0.5f;
      uint modeCol = pal.accentCyan;
      if (curMode == 0) {
        mainReadout = format("%+.1f st", stVal);
        subReadout = format("PITCH VOCODER · Fine %+.0f ct · Formant %.0f%%",
            ctVal, fmVal * 100.0f);
        barNorm = clamp01((stVal + 24.0f) / 48.0f);
        modeCol = pal.accentCyan;
      } else if (curMode == 1) {
        const float hz = (fqNorm - 0.5f) * 2000.0f;
        mainReadout = format("%+.1f Hz", hz);
        subReadout = "HILBERT SSB FREQUENCY SHIFTER";
        barNorm = fqNorm;
        modeCol = pal.accentOrange;
      } else {
        const float hz = fqNorm * 2000.0f;
        mainReadout = midiTrk ? "MIDI RING" : format("%.1f Hz", hz);
        subReadout = midiTrk ? "RING MODULATOR · Tracking MIDI Pitch"
          : "RING MODULATOR · Internal Carrier";
        barNorm = fqNorm;
        modeCol = pal.accentPurple;
      }

      FontRef bigFnt = getDawMonoFont(24, fnt, FontWeight.Bold);
      drawCenteredText(buf, bigFnt, Rect(c.left, c.top + dp(10), c.right, c.top + dp(
          56)), toUTF32(mainReadout), modeCol);
      drawCenteredText(buf, valFnt, Rect(c.left, c.top + dp(58), c.right, c.top + dp(
          74)), toUTF32(subReadout), pal.fgText);

      // Visual shift deviation bar
      const int pad = dp(18);
      Rect barRc = Rect(c.left + pad, c.bottom - dp(24), c.right - pad, c.bottom - dp(
          10));
      buf.fillRect(barRc, 0x00181F2A);
      const int midX = barRc.middlex;
      const int posX = barRc.left + cast(int)(barNorm * barRc.width);
      if (curMode == 2) {
        if (posX > barRc.left)
          buf.fillRect(Rect(barRc.left, barRc.top + dp(2), posX, barRc.bottom - dp(
              2)), modeCol);
      } else {
        buf.fillRect(Rect(midX - dp(1), barRc.top - dp(2), midX + dp(1), barRc
            .bottom + dp(2)), 0x00FFFFFF);
        const int x0 = posX < midX ? posX : midX;
        const int x1 = posX > midX ? posX : midX;
        if (x1 > x0)
          buf.fillRect(Rect(x0, barRc.top + dp(2), x1, barRc.bottom - dp(2)), modeCol);
      }
      buf.fillRect(Rect(posX - dp(2), barRc.top - dp(3), posX + dp(2), barRc
          .bottom + dp(3)), 0x00FFFFFF);
      break;
    }
  case BuiltinDeviceKind.PRISM_WT: {
      static immutable string[8] PW_MOD_SRCS = [
        "--", "Env1", "Env2", "Env3", "LFO1", "LFO2", "Vel", "Key"
      ];
      static immutable string[13] PW_MOD_DSTS = [
        "--", "A.Pos", "A.Wrp", "A.Pit", "B.Pos", "B.Wrp", "B.Pit", "F1Cut",
        "F1Res", "F2Cut", "F2Res", "Amp", "Pan"
      ];

      // 1. Dual Osc A / Osc B wavetable frame waveform preview canvases
      foreach (oi; 0 .. 2) {
        const uint base = oi == 0 ? 0u : 9u;
        const uint accent = oi == 0 ? pal.accentCyan : pal.accentOrange;
        Rect c = dl.prismOscCanvasRcs[oi];
        drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
        const int bank = cast(int)(readPlugParam(plug, base + 0u, 0.0f) * 5.0f + 0.5f);
        const float pos = readPlugParam(plug, base + 1u, 0.0f);
        const int wMode = cast(int)(readPlugParam(plug, base + 2u, 0.0f) * 5.0f + 0.5f);
        const float wAmt = readPlugParam(plug, base + 3u, 0.0f);
        const int pad = dp(6);
        const int gw = c.width - pad * 2;
        const int gh = c.height - pad * 2;
        if (gw > dp(16) && gh > dp(12)) {
          const int midY = c.top + pad + gh / 2;
          buf.fillRect(Rect(c.left + pad, midY, c.right - pad, midY + dp(1)), 0x001D2633);
          float prevX = c.left + pad;
          float prevY = midY;
          const int N = 72;
          foreach (i; 0 .. N) {
            float ph = cast(float)i / cast(float)(N - 1);
            // Apply warp preview transform
            if (wMode == 1) // Sync
              ph = (ph * (1.0f + wAmt * 4.0f)) % 1.0f;
            else if (wMode == 3) // Bend
              ph = powf(ph > 1e-4f ? ph : 1e-4f, 0.35f + wAmt * 2.2f);
            else if (wMode == 4) // PWM
              ph = ph < (0.5f - wAmt * 0.4f) ? (ph / (0.5f - wAmt * 0.4f) * 0.5f) : (
                  0.5f + (ph - (0.5f - wAmt * 0.4f)) / (0.5f + wAmt * 0.4f) * 0.5f);

            const float twoPi = 6.2831853f;
            float s = sinf(twoPi * ph);
            if (bank == 0) { // Basic: sine -> tri -> saw -> square
              const float saw = 1.0f - 2.0f * ph;
              const float sq = ph < 0.5f ? 0.9f : -0.9f;
              s = (pos < 0.5f) ? (s * (1.0f - pos * 2.0f) + saw * (pos * 2.0f)) : (
                  saw * (2.0f - pos * 2.0f) + sq * (pos * 2.0f - 1.0f));
            } else if (bank == 1) { // Analog
              s = tanhf((1.0f + pos * 3.0f) * (sinf(twoPi * ph) + 0.45f * sinf(twoPi * 2.0f * ph)));
            } else if (bank == 2) { // Digital
              s = sinf(twoPi * ph) * 0.55f + 0.45f * sinf(twoPi * (3.0f + pos * 8.0f) * ph);
            } else if (bank == 3) { // Vocal formant
              s = 0.6f * sinf(twoPi * ph) + 0.4f * sinf(
                  twoPi * (2.0f + pos * 5.0f) * ph) * cosf(twoPi * ph);
            } else { // FM / Custom
              s = sinf(twoPi * ph + (0.5f + pos * 4.0f) * sinf(twoPi * 2.0f * ph));
            }
            if (wMode == 2) // Fold
              s = sinf(s * (1.0f + wAmt * 4.5f));
            else if (wMode == 5) // FM warp
              s = sinf(twoPi * ph + wAmt * 3.5f * s);
            if (s > 1.0f)
              s = 1.0f;
            if (s < -1.0f)
              s = -1.0f;
            const float x = c.left + pad + (cast(float)i / cast(float)(N - 1)) * gw;
            const float y = midY - s * (gh * 0.42f);
            if (i > 0) {
              const int ix0 = cast(int)prevX;
              const int ix1 = cast(int)x + 1;
              const int iy = cast(int)((prevY + y) * 0.5f);
              if (ix1 > ix0 && iy != midY) {
                buf.fillRect(Rect(ix0, iy < midY ? iy : midY, ix1, iy < midY ? midY
                    : iy), (accent & 0x00FFFFFF) | 0xDA000000);
              }
              drawThickLine(buf, prevX, prevY, x, y, dpf(4.0f), (accent & 0x00FFFFFF) | 0xB8000000);
              drawThickLine(buf, prevX, prevY, x, y, dpf(1.9f), accent);
            }
            prevX = x;
            prevY = y;
          }
        }
        drawVCenteredText(buf, valFnt, c.left + dp(6), Rect(c.left + dp(2),
            c.top + dp(1), c.right - dp(4), c.top + dp(14)), toUTF32(oi == 0 ?
            "OSC A · WAVETABLE" : "OSC B · WAVETABLE"), accent);
      }

      // 2. Dual ZDF Filter card header & ADSR mini-envelope silhouettes
      drawThemeCard(buf, dl.canvasRc, pal.bgPanelAlt, pal.borderSubtle, pal, 2.0f,
          false);
      drawVCenteredText(buf, valFnt, dl.canvasRc.left + dp(6),
          Rect(dl.canvasRc.left + dp(4), dl.canvasRc.top + dp(2),
            dl.canvasRc.left + dp(160), dl.canvasRc.top + dp(18)),
          toUTF32("DUAL ZDF FILTER A/B"), pal.accentCyan);

      drawThemeCard(buf, dl.auxRc, pal.bgPanelAlt, pal.borderSubtle, pal, 2.0f, false);
      foreach (ei; 0 .. 3) {
        Rect cr = dl.prismEnvCurveRcs[ei];
        const bool sel = ui.prismEnvTab == ei;
        drawThemeCard(buf, cr, 0x000D1117, sel ? pal.accentCyan : pal
            .borderSubtle, pal, 1.5f, true);
        const uint eb = cast(uint)(36 + ei * 4);
        const float ea = clamp01(readPlugParam(plug, eb + 0u, 0.02f));
        const float ed = clamp01(readPlugParam(plug, eb + 1u, 0.25f));
        const float es = clamp01(readPlugParam(plug, eb + 2u, 0.8f));
        const float er = clamp01(readPlugParam(plug, eb + 3u, 0.25f));
        const int p = dp(3);
        const int w = cr.width - p * 2;
        const int h = cr.height - p * 2;
        if (w > dp(10) && h > dp(8)) {
          const float x0 = cr.left + p;
          const float y0 = cr.bottom - p;
          const float xA = x0 + (0.08f + ea * 0.24f) * w;
          const float yA = cr.top + p;
          const float xD = xA + (0.08f + ed * 0.24f) * w;
          const float yS = y0 - es * h;
          const float xS = cr.right - p - (0.08f + er * 0.24f) * w;
          const float xR = cr.right - p;
          const uint col = ei == 0 ? pal.accentGreen : (ei == 1 ? pal.accentCyan : pal
              .accentPurple);
          const uint envFill = (col & 0x00FFFFFF) | 0xDC000000;
          const uint envGlow = (col & 0x00FFFFFF) | 0xB8000000;
          const float xSClamped = xS > xD ? xS : xD;
          const int step = dp(3) > 1 ? dp(3) : 1;
          for (int sx = cast(int)x0; sx < cast(int)xR; sx += step) {
            const float fx = cast(float)sx + step * 0.5f;
            float fy = y0;
            if (fx <= xA && xA > x0)
              fy = y0 + (yA - y0) * ((fx - x0) / (xA - x0));
            else if (fx <= xD && xD > xA)
              fy = yA + (yS - yA) * ((fx - xA) / (xD - xA));
            else if (fx <= xSClamped)
              fy = yS;
            else if (xR > xSClamped)
              fy = yS + (y0 - yS) * ((fx - xSClamped) / (xR - xSClamped));
            const int iy = cast(int)fy;
            if (iy < cast(int)y0) {
              buf.fillRect(Rect(sx, iy, sx + step < cast(int)xR ? sx + step
                  : cast(int)xR, cast(int)y0), envFill);
            }
          }
          drawThickLine(buf, x0, y0, xA, yA, dpf(3.2f), envGlow);
          drawThickLine(buf, xA, yA, xD, yS, dpf(3.2f), envGlow);
          drawThickLine(buf, xD, yS, xSClamped, yS, dpf(3.2f), envGlow);
          drawThickLine(buf, xSClamped, yS, xR, y0, dpf(3.2f), envGlow);
          drawThickLine(buf, x0, y0, xA, yA, dpf(1.6f), col);
          drawThickLine(buf, xA, yA, xD, yS, dpf(1.6f), col);
          drawThickLine(buf, xD, yS, xSClamped, yS, dpf(1.6f), col);
          drawThickLine(buf, xSClamped, yS, xR, y0, dpf(1.6f), col);
        }
      }

      // 3. 8-Slot Mod Matrix summary bar
      drawThemeCard(buf, dl.prismModMatrixRc, 0x000D1117, pal.borderSubtle, pal, 2.0f,
          true);
      const int slotW = (dl.prismModMatrixRc.width - dp(8)) / 8;
      foreach (si; 0 .. 8) {
        const uint sb = cast(uint)(54 + si * 3);
        const int srcIdx = cast(int)(readPlugParam(plug, sb + 0u, 0.0f) * 7.0f + 0.5f);
        const int dstIdx = cast(int)(readPlugParam(plug, sb + 1u, 0.0f) * 12.0f + 0.5f);
        const float amt = (readPlugParam(plug, sb + 2u, 0.5f) - 0.5f) * 200.0f;
        const bool active = srcIdx > 0 && dstIdx > 0;
        Rect sRc = Rect(dl.prismModMatrixRc.left + dp(4) + si * slotW + dp(1),
            dl.prismModMatrixRc.top + dp(3),
            dl.prismModMatrixRc.left + dp(4) + (si + 1) * slotW - dp(1),
            dl.prismModMatrixRc.bottom - dp(3));
        buf.fillRect(sRc, active ? 0x001B2838 : 0x0012161E);
        const string lbl = active ? format("%s>%s", PW_MOD_SRCS[srcIdx < 8 ?
  srcIdx : 0], PW_MOD_DSTS[dstIdx < 13 ? dstIdx : 0]) : format("M%d --", si + 1);
        drawCenteredText(buf, valFnt, sRc, toUTF32(lbl), active ? (amt >= 0.0f ?
            pal.accentCyan : pal.accentOrange) : pal.fgMuted);
      }
      break;
    }
  case BuiltinDeviceKind.NEBULA: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      const float pos = clamp01(readPlugParam(plug, 1u, 0.25f));
      const float spray = clamp01(readPlugParam(plug, 2u, 0.1f));
      const float dens = clamp01(readPlugParam(plug, 4u, 0.45f));
      const float panSprd = clamp01(readPlugParam(plug, 8u, 0.5f));
      const bool liveCap = readPlugParam(plug, 9u, 0.0f) >= 0.5f;
      const int pad = dp(8);
      const int gw = c.width - pad * 2;
      const int gh = c.height - pad * 2 - dp(12);
      const int topY = c.top + dp(16);
      const int midY = topY + gh / 2;
      if (gw > dp(16) && gh > dp(16)) {
        // Sample waveform display (uses plug.sampleWaveform if present, else harmonic texture preview)
        const int cols = 96;
        foreach (i; 0 .. cols) {
          const float t = cast(float)i / cast(float)(cols - 1);
          float amp;
          if (plug && plug.sampleWaveform.length > 0) {
            const size_t wi = cast(size_t)(t * (plug.sampleWaveform.length - 1));
            amp = plug.sampleWaveform[wi];
            if (amp < 0.0f)
              amp = -amp;
          } else {
            amp = 0.22f + 0.58f * (0.5f + 0.5f * sinf(t * 18.85f)) * (0.4f + 0.6f * cosf(
                t * 7.3f));
          }
          if (amp > 1.0f)
            amp = 1.0f;
          const int x = c.left + pad + cast(int)(t * gw);
          const int hh = cast(int)(amp * (gh * 0.44f));
          buf.fillRect(Rect(x, midY - hh, x + dp(2), midY + hh), 0x002B4A62);
        }

        // Spray window shaded overlay around Grain Position
        const float spHalf = spray * 0.45f;
        const int spL = c.left + pad + cast(int)(clamp01(pos - spHalf) * gw);
        const int spR = c.left + pad + cast(int)(clamp01(pos + spHalf) * gw);
        if (spR > spL) {
          buf.fillRect(Rect(spL, topY, spR, topY + gh), 0xBB7C3AED);
          buf.fillRect(Rect(spL, topY, spL + dp(1), topY + gh), pal.accentPurple);
          buf.fillRect(Rect(spR - dp(1), topY, spR, topY + gh), pal.accentPurple);
        }

        // Grain position cursor with soft vertical glow beam
        const int posX = c.left + pad + cast(int)(pos * gw);
        buf.fillRect(Rect(posX - dp(4), topY, posX + dp(4), topY + gh), 0xD238BDF8);
        buf.fillRect(Rect(posX - dp(1), topY, posX + dp(1), topY + gh), pal
            .accentCyan);

        // Deterministic grain cloud dots with soft radial glow halos
        const int numDots = 4 + cast(int)(dens * 12.0f);
        foreach (gi; 0 .. numDots) {
          const float u = ((gi * 37) % 100) / 100.0f - 0.5f;
          const float v = ((gi * 61) % 100) / 100.0f - 0.5f;
          const int gx = c.left + pad + cast(int)(clamp01(pos + u * spray * 0.9f) * gw);
          const int gy = midY + cast(int)(v * panSprd * (gh * 0.72f));
          const uint gCol = gi % 2 == 0 ? pal.accentCyan : pal.accentOrange;
          drawFilledCircle(buf, gx, gy, dp(6), (gCol & 0x00FFFFFF) | 0xBE000000);
          drawFilledCircle(buf, gx, gy, dp(3), gCol);
          drawFilledCircle(buf, gx, gy, dp(1), 0x00FFFFFF);
        }
      }
      drawVCenteredText(buf, valFnt, c.left + dp(6), Rect(c.left + dp(4),
          c.top + dp(2), c.right - dp(4), c.top + dp(15)),
          toUTF32(format("NEBULA · POS %.0f%% · SPRAY %.0f%%%s",
            pos * 100.0f,
            spray * 100.0f, liveCap ? " · LIVE CAPTURE ARMED" : "")),
          liveCap ? pal.accentRed : pal.accentCyan);
      break;
    }
  case BuiltinDeviceKind.RESONA: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      const bool isModal = readPlugParam(plug, 0u, 0.0f) >= 0.5f;
      const int mat = cast(int)(readPlugParam(plug, 9u, 0.0f) * 3.0f + 0.5f);
      const float damp = clamp01(readPlugParam(plug, 5u, 0.3f));
      const float bright = clamp01(readPlugParam(plug, 6u, 0.7f));
      const float inharm = clamp01(readPlugParam(plug, 10u, 0.0f));
      const float spread = clamp01(readPlugParam(plug, 11u, 0.5f));
      const int pad = dp(10);
      const int gw = c.width - pad * 2;
      const int gh = c.height - pad * 2 - dp(12);
      const int botY = c.bottom - pad;
      if (gw > dp(24) && gh > dp(16)) {
        // 16-mode modal partial bargraph (always drawn so users see the 16 modal partials clearly)
        static immutable float[16] MAT_BELL = [
          1.0f, 2.0f, 2.4f, 3.0f, 4.2f, 5.4f, 6.8f, 8.2f, 9.7f, 11.3f, 12.9f,
          14.6f, 16.4f, 18.2f, 20.1f, 22.0f
        ];
        const int barSlot = gw / 16;
        const int barW = barSlot > dp(4) ? (barSlot - dp(3)) : dp(2);
        foreach (mi; 0 .. 16) {
          float ratio = cast(float)(mi + 1);
          if (mat == 1) // Marimba
            ratio = (mi == 0) ? 1.0f : (mi == 1 ? 3.93f : 1.0f + cast(float)mi * 2.15f);
          else if (mat == 2) // Bell
            ratio = MAT_BELL[mi];
          else if (mat == 3) // Plate
            ratio = 1.0f + cast(float)mi * (1.35f + 0.12f * cast(float)mi);
          const float stretched = ratio * (1.0f + inharm * 0.04f * cast(float)(mi * mi));
          const float decayFactor = expf(
              -cast(float)mi * (0.06f + damp * 0.24f) * (1.35f - bright * 0.8f));
          float barNorm = decayFactor * (0.85f + 0.15f * cosf(stretched * (0.5f + spread)));
          barNorm = clamp01(barNorm);
          const int bx = c.left + pad + mi * barSlot + dp(1);
          const int bh = cast(int)(barNorm * gh);
          const uint col = isModal ? (mi % 2 == 0 ? pal.accentOrange : pal
              .accentPurple) : pal.accentCyan;
          buf.fillRect(Rect(bx, botY - bh, bx + barW, botY), col);
        }
      }
      drawVCenteredText(buf, valFnt, c.left + dp(6), Rect(c.left + dp(4),
          c.top + dp(2), c.right - dp(4), c.top + dp(15)), toUTF32(isModal ?
          "RESONA · 16-MODE MODAL PARTIAL BANK"
          : "RESONA · KARPLUS-STRONG WAVEGUIDE STRING"),
          isModal ? pal.accentOrange : pal.accentCyan);
      break;
    }
  case BuiltinDeviceKind.HARMONIA: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      const float cut = clamp01(readPlugParam(plug, 0u, 0.75f));
      const float res = clamp01(readPlugParam(plug, 1u, 0.15f));
      const float wid = clamp01(readPlugParam(plug, 2u, 0.5f));
      const float slp = clamp01(readPlugParam(plug, 3u, 0.5f));
      const float prism = readPlugParam(plug, 4u, 0.5f) - 0.5f;
      const float hMix = clamp01(readPlugParam(plug, 5u, 0.0f));
      const float hEO = readPlugParam(plug, 6u, 0.5f) - 0.5f;
      const float hOct = clamp01(readPlugParam(plug, 7u, 0.0f));
      const float tilt = readPlugParam(plug, 10u, 0.5f) - 0.5f;
      const int pad = dp(8);
      const int gw = c.width - pad * 2;
      const int gh = c.height - pad * 2 - dp(12);
      const int botY = c.bottom - pad;
      if (gw > dp(32) && gh > dp(16)) {
        // 1. 128-partial harmonic spectrum bargraph
        foreach (pi; 0 .. 128) {
          const float k = cast(float)(pi + 1);
          const float shiftedK = k + prism * 0.35f * (k - 1.0f);
          const float normX = logf(shiftedK > 1.0f ? shiftedK : 1.0f) / logf(128.0f);
          float amp = 1.0f / powf(k, 0.85f - tilt * 0.75f);
          if (hMix > 0.01f) {
            const bool isEven = ((pi + 1) % 2) == 0;
            const float eoBoost = isEven ? (1.0f + hEO * 1.4f * hMix) : (1.0f - hEO * 1.4f * hMix);
            amp *= (eoBoost > 0.1f ? eoBoost : 0.1f);
            if (((pi + 1) & pi) == 0) // Power-of-2 octave partial
              amp *= (1.0f + hOct * hMix * 1.2f);
          }
          // Apply spectral filter gain
          const float dist = normX - cut;
          float filtGain = (dist <= 0.0f) ? 1.0f : expf(-dist * (3.0f + slp * 14.0f));
          const float bw = 0.04f + wid * 0.16f;
          filtGain += res * 0.85f * expf(-(dist * dist) / (bw * bw));
          amp = clamp01(amp * filtGain);
          const int bx = c.left + pad + cast(int)(clamp01(normX) * (gw - dp(2)));
          const int bh = cast(int)(amp * gh);
          buf.fillRect(Rect(bx, botY - bh, bx + dp(2), botY), pi % 2 == 0 ?
              pal.accentCyan : pal.accentPurple);
        }

        // 2. Spectral Filter curve overlay
        float prevX = c.left + pad;
        float prevY = botY;
        const int N = 64;
        foreach (i; 0 .. N) {
          const float nx = cast(float)i / cast(float)(N - 1);
          const float dist = nx - cut;
          float g = (dist <= 0.0f) ? 0.72f : 0.72f * expf(-dist * (3.0f + slp * 14.0f));
          const float bw = 0.04f + wid * 0.16f;
          g += res * 0.28f * expf(-(dist * dist) / (bw * bw));
          g = clamp01(g);
          const float x = c.left + pad + nx * gw;
          const float y = botY - g * gh;
          if (i > 0)
            drawThickLine(buf, prevX, prevY, x, y, dpf(1.8f), pal.accentOrange);
          prevX = x;
          prevY = y;
        }
      }
      drawVCenteredText(buf, valFnt, c.left + dp(6), Rect(c.left + dp(4),
          c.top + dp(2), c.right - dp(4), c.top + dp(15)), toUTF32(
          "HARMONIA · 128-PARTIAL ADDITIVE SPECTRUM & SPECTRAL FILTER"),
          pal.accentCyan);
      break;
    }
  case BuiltinDeviceKind.KUMI: {
      // Draw Macro active assignment badges above each of the 8 Macro knobs
      foreach (mi; 0 .. 8) {
        if (mi < dl.knobs.length) {
          const kn = dl.knobs[mi];
          const int assigns = ui.kumiMacroAssignCount[mi];
          if (assigns > 0) {
            Rect badgeRc = Rect(kn.cellRc.right - dp(18), kn.cellRc.top + dp(2),
                kn.cellRc.right - dp(2), kn.cellRc.top + dp(13));
            drawThemeCard(buf, badgeRc, pal.accentCyan, COLOR_TRANSPARENT, pal, 1.5f,
                false);
            drawCenteredText(buf, valFnt, badgeRc, toUTF32(format("%d", assigns)),
                pal.bgWindow);
          }
        }
      }

      // Per-chain rack strips canvas
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, 0x000D1117, pal.borderSubtle, pal, 2.0f, true);
      const int routeIdx = cast(int)(readPlugParam(plug, 8u, 0.0f) * 2.0f + 0.5f);
      int totalPdc = 0;
      if (routeIdx == 1) {
        foreach (ci; 0 .. 3)
          totalPdc += ui.kumiChainLatencySamples[ci];
      } else {
        foreach (ci; 0 .. 3) {
          if (ui.kumiChainLatencySamples[ci] > totalPdc)
            totalPdc = ui.kumiChainLatencySamples[ci];
        }
      }
      const string modeTag = (routeIdx == 0) ? "PARALLEL" : (routeIdx == 1 ?
          "SERIAL" : "3-BAND LR4 SPLIT");
      drawVCenteredText(buf, valFnt, c.left + dp(6), Rect(c.left + dp(4),
          c.top + dp(2), c.right - dp(4), c.top + dp(16)),
          toUTF32(format("KUMI MODULAR RACK · %s · PDC %d smp",
            modeTag, totalPdc)), pal.accentCyan);

      const int chainGap = dp(6);
      const int chainW = (c.width - chainGap * 2) / 3;
      const int stripTop = c.top + dp(18);
      static immutable string[3] PAR_NAMES = ["Chain 1", "Chain 2", "Chain 3"];
      static immutable string[3] MB_NAMES = [
        "Low Band", "Mid Band", "High Band"
      ];
      static immutable string[3] NESTED_SUMM = [
        "EQ Eight → Flare", "Chorus → Delay", "AetherVerb"
      ];
      bool anySolo = ui.kumiChainSolo[0] || ui.kumiChainSolo[1] || ui
        .kumiChainSolo[2];
      static immutable uint[3] CHAIN_ACCENTS = [
        0x00F59E0B, 0x0038BDF8, 0x004ADE80
      ];
      foreach (ci; 0 .. 3) {
        const int cx0 = c.left + ci * (chainW + chainGap);
        Rect sRc = Rect(cx0, stripTop, cx0 + chainW, c.bottom - dp(4));
        const bool muted = ui.kumiChainMute[ci] || (anySolo && !ui.kumiChainSolo[ci]);
        drawThemeCard(buf, sRc, muted ? pal.bgWindow : pal.bgPanelAlt,
            ui.kumiChainSolo[ci] ? pal.accentAmber : pal.borderSubtle, pal, 2.0f, false);
        // Colored top accent stripe per chain
        buf.fillRect(Rect(sRc.left + dp(1), sRc.top + dp(1), sRc.right - dp(1), sRc
            .top + dp(3)), muted ? pal.borderStrong : CHAIN_ACCENTS[ci]);
        if (routeIdx == 1 && ci < 2) {
          // Serial signal-flow chevron between chains
          const int ax = sRc.right + chainGap / 2;
          const int ay = (sRc.top + sRc.bottom) / 2;
          drawThickLine(buf, ax - dp(2), ay - dp(4), ax + dp(2), ay, dpf(1.5f), pal
              .accentOrange);
          drawThickLine(buf, ax - dp(2), ay + dp(4), ax + dp(2), ay, dpf(1.5f), pal
              .accentOrange);
        }
        const string chTitle = (routeIdx == 2) ? MB_NAMES[ci] : PAR_NAMES[ci];
        drawVCenteredText(buf, uiFnt, sRc.left + dp(6), Rect(sRc.left,
            sRc.top + dp(4), sRc.right - dp(48), sRc.top + dp(22)),
            toUTF32(chTitle), muted ? pal.fgMuted : CHAIN_ACCENTS[ci]);

        // Nested plugin chain summary
        Rect nestRc = Rect(sRc.left + dp(6), sRc.top + dp(24), sRc.right - dp(6), sRc
            .top + dp(42));
        drawThemeCard(buf, nestRc, pal.bgLcd, pal.borderSubtle, pal, 1.5f, true);
        drawVCenteredText(buf, valFnt, nestRc.left + dp(4), nestRc,
            toUTF32(truncateLabel(NESTED_SUMM[ci], 22)), muted ? pal.fgMuted : pal
              .fgText);

        // Gain / Pan / Dry-Wet / PDC readout
        const int barY = sRc.top + dp(48);
        const int barW = sRc.width - dp(12);
        if (barW > dp(20) && barY + dp(28) <= sRc.bottom) {
          // Gain bar
          Rect gBar = Rect(sRc.left + dp(6), barY, sRc.right - dp(6), barY + dp(5));
          buf.fillRect(gBar, pal.bgWindow);
          buf.fillRect(Rect(gBar.left, gBar.top,
              gBar.left + cast(int)(clamp01(ui.kumiChainGain[ci]) * gBar.width), gBar
              .bottom), muted ? pal.fgMuted : pal.accentGreen);
          const int panPct = cast(int)((ui.kumiChainPan[ci] - 0.5f) * 200.0f);
          const string panStr = (panPct == 0) ? "C" : (panPct < 0 ? format("L%d",
              -panPct) : format("R%d", panPct));
          drawVCenteredText(buf, valFnt, sRc.left + dp(6), Rect(sRc.left + dp(6),
              barY + dp(8), sRc.right - dp(6), barY + dp(22)),
              toUTF32(format("G:%d%%  P:%s  W:%d%%",
                cast(int)(ui.kumiChainGain[ci] * 100.0f),
                panStr, cast(int)(ui.kumiChainDryWet[ci] * 100.0f))), pal.fgMuted);
          drawVCenteredText(buf, valFnt, sRc.left + dp(6),
              Rect(sRc.left + dp(6), barY + dp(22), sRc.right - dp(6), sRc.bottom - dp(
                2)), toUTF32(format("PDC: %d smp",
                ui.kumiChainLatencySamples[ci])), pal.accentCyan);
        }
      }
      break;
    }
  default:
    break;
  }

  // 2. Render interactive pill buttons cleanly
  foreach (const ref pl; dl.pills) {
    if (!pl.visibleButton)
      continue;
    const uint fill = pl.active ? pl.activeColor : pal.bgControl;
    drawThemeCard(buf, pl.rc, fill, pal.borderStrong, pal, 2.0f, pal.retroBevel);
    drawCenteredText(buf, uiFnt, pl.rc, toUTF32(pl.label), pl.active ?
        contrastTextColor(fill) : pal.fgText);
  }

  // 3. Render rotary knobs cleanly (TB-303 silver brushed dials vs standard FlPalette knobs)
  foreach (const ref kn; dl.knobs) {
    const float val = readPlugParam(plug, kn.paramId, kn.defaultVal);
    if (kn.knobStyle == 1) {
      drawTb303Knob(buf, kn.cx, kn.cy, kn.r, val);
    } else {
      drawRotaryKnob(buf, kn.cx, kn.cy, kn.r, val, pal.bgLcd, kn.accent,
          pal.bgControl, pal.borderSubtle, false);
    }
    const uint lblCol = kn.lightBg ? 0x001E2126 : pal.fgText;
    const uint valCol = kn.lightBg ? 0x00333840 : pal.fgMuted;
    drawCenteredText(buf, valFnt, Rect(kn.cellRc.left, kn.cy + kn.r + dp(2),
        kn.cellRc.right, kn.cy + kn.r + dp(15)), toUTF32(truncateLabel(kn
        .formattedVal, 9)), valCol);
    drawCenteredText(buf, valFnt, Rect(kn.cellRc.left, kn.cy - kn.r - dp(13),
        kn.cellRc.right, kn.cy - kn.r - dp(1)), toUTF32(truncateLabel(kn.label, 9)),
        lblCol);
  }

  // 4. Render vertical visual fader bars (e.g. Sylph ADSR Amp/Filter bars)
  foreach (const ref sl; dl.sliders) {
    const float v = readPlugParam(plug, sl.paramId, sl.defaultVal);
    const int midX = sl.rc.middlex;
    const int trkW = dp(6);
    Rect trk = Rect(midX - trkW / 2, sl.rc.top + dp(2), midX + trkW / 2, sl.rc
        .bottom - dp(2));
    drawThemeCard(buf, trk, pal.bgLcd, pal.borderSubtle, pal, 1.5f, true);
    const int th = trk.height;
    const int fh = cast(int)(v * th);
    if (fh > 0) {
      buf.fillRect(Rect(trk.left + dp(1), trk.bottom - fh, trk.right - dp(1), trk
          .bottom), sl.accent);
    }
    const int thumbY = trk.bottom - fh;
    const int tw = (sl.rc.width > dp(14)) ? dp(14) : sl.rc.width;
    Rect thumbRc = Rect(midX - tw / 2, thumbY - dp(3), midX + tw / 2, thumbY + dp(
        3));
    drawThemeCard(buf, thumbRc, 0x00CBD5E1, 0x001E293B, pal, 1.0f, false);
    buf.fillRect(Rect(thumbRc.left + dp(2), thumbY, thumbRc.right - dp(2), thumbY + dp(
        1)), 0x000F172A);
    drawCenteredText(buf, valFnt, Rect(sl.rc.left - dp(2), sl.rc.bottom + dp(1),
        sl.rc.right + dp(2), sl.rc.bottom + dp(13)), toUTF32(sl.label), pal
        .fgText);
  }
}
