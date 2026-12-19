module gui_d.devices.input;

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
import gui_d.devices.presets : applyBuiltinDevicePreset, SYLPH_PRESET_NAMES, SYLPH_PRESETS;

/// Handles mouse interactions inside custom builtin device UIs; returns true if handled.
bool handleBuiltinDeviceMouse(MouseEvent event, Rect bodyRc,
    TransportModel* model, PluginSlotState* plug,
    ref BuiltinDeviceUiState ui,
    int trkIdx, void delegate(int trackIdx, int pluginIdx, uint paramId,
      float value) onSetParam,
    void delegate(int trackIdx, uint notePitch) onTriggerPad,
    void delegate(int trackIdx,
      int pluginIdx, int padIdx) onPromptPadSample, void delegate(
      int trackIdx, int pluginIdx) onLoadSample, void delegate(string msg) onHint) {
  if (!plug)
    return false;
  const pal = model ? model.palette() : getFlPalette();
  const dl = buildBuiltinDeviceLayout(bodyRc, plug, ui, pal);
  if (dl.kind == BuiltinDeviceKind.GENERIC)
    return false;

  void emitParam(uint pid, float val, float defVal, string lbl) {
    const float nv = clamp01(val);
    writePlugParam(plug, pid, nv, defVal, lbl);
    if (onSetParam !is null)
      onSetParam(trkIdx, plug.pluginIndex, pid, nv);
    if (onHint !is null)
      onHint(format("%s — %s: %d%%", plug.name, lbl, cast(int)(nv * 100.0f + 0.5f)));
  }

  if (event.action == MouseAction.Wheel) {
    if (dl.kind == BuiltinDeviceKind.EQ && (dl.canvasRc.isPointInside(event.x,
        event.y) || dl.footerRc.isPointInside(event.x, event.y))) {
      const int b = (ui.eqSelectedBand >= 0 && ui.eqSelectedBand < 8) ? ui
        .eqSelectedBand : 0;
      const float curQ = readPlugParam(plug, cast(uint)(24 + b), 0.425f);
      const float dq = (event.wheelDelta > 0) ? 0.04f : -0.04f;
      emitParam(cast(uint)(24 + b), curQ + dq, 0.425f, format("Band %d Q", b + 1));
      return true;
    }
    return false;
  }

  if (event.action == MouseAction.ButtonDown) {
    // 1. Check pills first
    foreach (const ref pl; dl.pills) {
      if (!pl.rc.isPointInside(event.x, event.y))
        continue;
      if (pl.actionKind == 0) {
        emitParam(pl.paramId, pl.targetVal, 0.5f, pl.label);
        if (dl.kind == BuiltinDeviceKind.CHRONOCUT) {
          if (pl.paramId == 0u)
            ui.chronoSyncedTimeSlot = -1;
          else if (pl.paramId == 1u)
            ui.chronoSyncedVolSlot = -1;
          else if (pl.paramId == 4u) {
            ui.chronoSyncedTimeSlot = -1;
            ui.chronoSyncedVolSlot = -1;
          }
          syncChronoCutBreakpoints(ui, plug, false);
        }
      } else if (pl.actionKind == 1) {
        emitParam(pl.paramId, pl.active ? 0.0f : 1.0f, pl.active ? 1.0f : 0.0f, pl
            .label);
      } else if (pl.actionKind == 2) {
        if (dl.kind == BuiltinDeviceKind.EQ) {
          if (ui.eqSelectedBand == pl.uiTabVal && event.doubleClick) {
            const int curT = eqNormToTypeIdx(readPlugParam(plug, cast(uint)pl
                .uiTabVal, 0.0f));
            emitParam(cast(uint)pl.uiTabVal, eqTypeIdxToNorm((curT + 1) % 6), 0.0f,
                "Band Type");
          }
          ui.eqSelectedBand = pl.uiTabVal;
        } else if (dl.kind == BuiltinDeviceKind.HOTT) {
          ui.hottTab = pl.uiTabVal;
        } else if (dl.kind == BuiltinDeviceKind.MAXIM) {
          ui.maximBandTab = pl.uiTabVal;
        } else if (dl.kind == BuiltinDeviceKind.FILM) {
          ui.filmTab = pl.uiTabVal;
        } else if (dl.kind == BuiltinDeviceKind.CHRONOCUT) {
          ui.chronoCurveTab = pl.uiTabVal;
          syncChronoCutBreakpoints(ui, plug, false);
        } else if (dl.kind == BuiltinDeviceKind.PRISM_WT) {
          ui.prismEnvTab = pl.uiTabVal;
        }
      } else if (pl.actionKind == 3) {
        if (dl.kind == BuiltinDeviceKind.ACID_BASS) {
          ui.acidActiveNote = pl.uiTabVal;
        }
        if (onTriggerPad !is null)
          onTriggerPad(trkIdx, pl.paramId);
      } else if (pl.actionKind == 4) {
        if (onLoadSample !is null)
          onLoadSample(trkIdx, plug.pluginIndex);
      } else if (pl.actionKind == 5) {
        const float cur = readPlugParam(plug, pl.paramId, 0.5f);
        emitParam(pl.paramId, cur + pl.targetVal, 0.5f, pl.label);
      } else if (pl.actionKind == 6 && dl.kind == BuiltinDeviceKind.SYLPH) {
        const int pidx = pl.uiTabVal;
        if (pidx >= 0 && pidx < 6) {
          ui.sylphPresetIdx = pidx;
          foreach (uint pid; 0 .. 71) {
            const float pv = SYLPH_PRESETS[pidx][pid];
            writePlugParam(plug, pid, pv, SYLPH_PRESETS[0][pid]);
            if (onSetParam !is null)
              onSetParam(trkIdx, plug.pluginIndex, pid, pv);
          }
          if (onHint !is null)
            onHint(format("Sylph — Loaded Preset: %s", SYLPH_PRESET_NAMES[pidx]));
        }
      } else if (pl.actionKind == 7 && dl.kind == BuiltinDeviceKind.EQ) {
        // One-click Dynamic EQ De-Esser preset (mirrors BuiltinEq::loadDeEsserPreset)
        foreach (uint b; 0 .. 8) {
          emitParam(b, 0.0f, 0.0f, format("Band %d Type", b + 1));
          emitParam(33u + b, 1.0f, 1.0f, format("Band %d Dyn Thresh", b + 1));
          emitParam(41u + b, 0.5f, 0.5f, format("Band %d Dyn Range", b + 1));
        }
        enum uint deBand = 5;
        emitParam(deBand, 1.0f, 0.0f, "Band 6 Type"); // Bell
        emitParam(8u + deBand, eqFreqToNorm(6500.0f), 0.7f, "Band 6 Freq");
        emitParam(16u + deBand, 0.5f, 0.5f, "Band 6 Gain");
        emitParam(24u + deBand, eqQToNorm(2.5f), 0.425f, "Band 6 Q");
        emitParam(33u + deBand, (-24.0f + 60.0f) / 60.0f, 1.0f, "Band 6 Dyn Thresh");
        emitParam(41u + deBand, (-12.0f + 24.0f) / 48.0f, 0.5f, "Band 6 Dyn Range");
        ui.eqSelectedBand = cast(int)deBand;
        if (onHint !is null)
          onHint("EQ Eight — Loaded Dynamic De-Esser Preset (6.5 kHz)");
      } else if (pl.actionKind == 8 && dl.kind == BuiltinDeviceKind.KUMI) {
        const int ci = pl.uiTabVal;
        if (ci >= 0 && ci < 3) {
          ui.kumiChainSolo[ci] = !ui.kumiChainSolo[ci];
          if (onHint !is null)
            onHint(format("Kumi Chain %d Solo: %s", ci + 1, ui.kumiChainSolo[ci] ? "ON" : "OFF"));
        }
      } else if (pl.actionKind == 9 && dl.kind == BuiltinDeviceKind.KUMI) {
        const int ci = pl.uiTabVal;
        if (ci >= 0 && ci < 3) {
          ui.kumiChainMute[ci] = !ui.kumiChainMute[ci];
          if (onHint !is null)
            onHint(format("Kumi Chain %d Mute: %s", ci + 1, ui.kumiChainMute[ci] ? "ON" : "OFF"));
        }
      }
      return true;
    }

    // 2. Rotary knobs
    foreach (const ref kn; dl.knobs) {
      if (!kn.cellRc.isPointInside(event.x, event.y))
        continue;
      if (event.button == MouseButton.Right) {
        emitParam(kn.paramId, kn.defaultVal, kn.defaultVal, kn.label);
      } else {
        ui.activeDragParamId = cast(int)kn.paramId;
        ui.dragStartY = event.y;
        ui.dragStartVal = readPlugParam(plug, kn.paramId, kn.defaultVal);
        ui.dragDefaultVal = kn.defaultVal;
        ui.dragIsVerticalSlider = false;
        ui.dragInvertVertical = false;
      }
      return true;
    }

    // 2b. Vertical visual fader bars (Sylph ADSR sliders: bottom=0 -> top=1)
    foreach (const ref sl; dl.sliders) {
      Rect hitRc = Rect(sl.rc.left - dp(2), sl.rc.top - dp(4),
          sl.rc.right + dp(2), sl.rc.bottom + dp(4));
      if (!hitRc.isPointInside(event.x, event.y))
        continue;
      if (event.button == MouseButton.Right) {
        emitParam(sl.paramId, sl.defaultVal, sl.defaultVal, sl.label);
      } else {
        const float raw = clamp01(cast(float)(event.y - sl.rc.top) / cast(float)(
            sl.rc.height > 1 ? sl.rc.height : 1));
        const float v = 1.0f - raw;
        emitParam(sl.paramId, v, sl.defaultVal, sl.label);
        ui.activeDragParamId = cast(int)sl.paramId;
        ui.activeDragSliderRc = sl.rc;
        ui.dragDefaultVal = sl.defaultVal;
        ui.dragIsVerticalSlider = true;
        ui.dragInvertVertical = true;
      }
      return true;
    }

    // 2c. Sylph Serial FX Chain LCD block select + individual power LED toggle
    if (dl.kind == BuiltinDeviceKind.SYLPH && dl.canvasRc.isPointInside(event.x, event
        .y)) {
      foreach (fi; 0 .. 4) {
        if (dl.sylphFxPowerRcs[fi].isPointInside(event.x, event.y)) {
          const uint pPid = cast(uint)(55 + fi * 4);
          const bool curOn = readPlugParam(plug, pPid, fi > 0 ? 1.0f : 0.0f) >= 0.5f;
          emitParam(pPid, curOn ? 0.0f : 1.0f, fi > 0 ? 1.0f : 0.0f, "FX Power");
          return true;
        }
        if (dl.sylphFxBlockRcs[fi].isPointInside(event.x, event.y)) {
          ui.sylphFxTab = fi;
          return true;
        }
      }
    }

    // 3. Organ drawbars
    if (dl.kind == BuiltinDeviceKind.ORGAN) {
      foreach (d, rc; dl.drawbarRcs) {
        if (!rc.isPointInside(event.x, event.y))
          continue;
        const float v = clamp01(
            cast(float)(event.y - rc.top) / cast(float)(rc.height > 1 ? rc.height : 1));
        emitParam(cast(uint)d, v, d == 2 ? 1.0f : 0.0f, format("Drawbar %d", cast(
            int)d + 1));
        ui.activeDragParamId = cast(int)d;
        ui.activeDragSliderRc = rc;
        ui.dragIsVerticalSlider = true;
        return true;
      }
    }

    // 4. Drum Machine pads
    if (dl.kind == BuiltinDeviceKind.DRUM_MACHINE) {
      foreach (pi, prc; dl.padRcs) {
        if (!prc.isPointInside(event.x, event.y))
          continue;
        ui.drumSelPad = cast(int)pi;
        if (event.button == MouseButton.Right) {
          if (onPromptPadSample !is null)
            onPromptPadSample(trkIdx, plug.pluginIndex, cast(int)pi);
        } else {
          uint notePitch = cast(uint)(36 + pi);
          if (pi < plug.drumPads.length) {
            plug.drumPads[pi].activeFlash = true;
            if (plug.drumPads[pi].triggerNote > 0)
              notePitch = plug.drumPads[pi].triggerNote;
          }
          if (onTriggerPad !is null)
            onTriggerPad(trkIdx, notePitch);
        }
        return true;
      }
    }

    // 4b. HOTT interactive 3-band OTT thresholds & Att/Rel drag
    if (dl.kind == BuiltinDeviceKind.HOTT) {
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
      foreach (bi; 0 .. 3) {
        Rect barRc = dl.hottBarRcs[bi];
        Rect inspRc = dl.hottInspectorRcs[bi];
        if (barRc.isPointInside(event.x, event.y)) {
          ui.hottDragBand = bi;
          const float downDb = readPlugParam(plug, DOWN_PIDS[bi], DEF_DN[bi]) * 60.0f - 60.0f;
          const float upDb = readPlugParam(plug, UP_PIDS[bi], DEF_UP[bi]) * 72.0f - 60.0f;
          if (ui.hottTab == 1) {
            ui.hottDragMode = 1;
          } else if (ui.hottTab == 2) {
            ui.hottDragMode = 0;
          } else {
            const int upX = barRc.left + cast(int)(normalizeDb(upDb, -80.0f, 0.0f) * barRc
                .width);
            const int downX = barRc.left + cast(int)(normalizeDb(downDb,
                -80.0f, 0.0f) * barRc.width);
            const int dUp = event.x > upX ? (event.x - upX) : (upX - event.x);
            const int dDn = event.x > downX ? (event.x - downX) : (downX - event
                .x);
            ui.hottDragMode = (dUp < dDn) ? 1 : 0;
          }
          const float db = -80.0f + clamp01(cast(float)(event.x - barRc.left) / (
              barRc.width > 1 ? barRc.width : 1)) * 80.0f;
          if (ui.hottDragMode == 1) {
            emitParam(UP_PIDS[bi], (db + 60.0f) / 72.0f, DEF_UP[bi], "Up Thresh");
          } else {
            emitParam(DOWN_PIDS[bi], (db + 60.0f) / 60.0f, DEF_DN[bi], "Down Thresh");
          }
          return true;
        }
        if (inspRc.isPointInside(event.x, event.y)) {
          ui.hottDragBand = bi;
          const bool topHalf = event.y < inspRc.middley;
          ui.hottDragMode = topHalf ? 2 : 3;
          const float frac = clamp01(cast(float)(event.x - inspRc.left) / (
              inspRc.width > 1 ? inspRc.width : 1));
          if (ui.hottTab == 0) {
            emitParam(topHalf ? ATK_PIDS[bi] : REL_PIDS[bi], frac, 0.7f,
                topHalf ? "Attack" : "Release");
          } else if (ui.hottTab == 1) {
            emitParam(URAT_PIDS[bi], frac * 0.999f, 0.76f, "Up Ratio");
          } else {
            emitParam(DRAT_PIDS[bi], frac * 0.999f, 0.985f, "Down Ratio");
          }
          return true;
        }
      }
    }

    // 5. EQ interactive band handle drag
    if (dl.kind == BuiltinDeviceKind.EQ && dl.canvasRc.isPointInside(event.x, event
        .y)) {
      const int pad = dp(8);
      const int sw = dl.canvasRc.width - pad * 2;
      const int sh = dl.canvasRc.height - pad * 2;
      if (sw > dp(8) && sh > dp(8)) {
        static immutable float[8] DEF_FREQS = [
          30, 80, 250, 700, 2000, 5000, 10000, 16000
        ];
        int bestB = -1;
        double bestD = dp(16);
        foreach (b; 0 .. 8) {
          if (eqNormToTypeIdx(readPlugParam(plug, cast(uint)b, 0.0f)) == 0)
            continue;
          const float fn = readPlugParam(plug, cast(uint)(8 + b), eqFreqToNorm(DEF_FREQS[b]));
          const float gn = readPlugParam(plug, cast(uint)(16 + b), 0.5f);
          const double bx = dl.canvasRc.left + pad + fn * sw;
          const double by = dl.canvasRc.top + pad + (1.0 - gn) * sh;
          const double dx = event.x - bx;
          const double dy = event.y - by;
          const double dist = dx * dx + dy * dy;
          if (dist < bestD * bestD) {
            bestD = dist;
            bestB = b;
          }
        }
        if (bestB < 0 && event.doubleClick) {
          foreach (b; 0 .. 8) {
            if (eqNormToTypeIdx(readPlugParam(plug, cast(uint)b, 0.0f)) == 0) {
              bestB = b;
              emitParam(cast(uint)b, 1.0f, 0.0f, format("Band %d Enable", b + 1));
              break;
            }
          }
        }
        if (bestB >= 0) {
          ui.eqSelectedBand = bestB;
          if (event.button == MouseButton.Right) {
            emitParam(cast(uint)bestB, 0.0f, 0.0f, format("Band %d Off", bestB + 1));
            return true;
          }
          ui.eqDragBand = bestB;
          ui.eqDragStartY = event.y;
          ui.eqDragStartQ = readPlugParam(plug, cast(uint)(24 + bestB), 0.425f);
          if ((event.flags & MouseFlag.Shift) == 0) {
            const float fn = clamp01(cast(float)(event.x - (dl.canvasRc.left + pad)) / sw);
            const float gn = clamp01(1.0f - cast(float)(event.y - (dl.canvasRc
                .top + pad)) / sh);
            emitParam(cast(uint)(8 + bestB), fn, eqFreqToNorm(DEF_FREQS[bestB]), "Freq");
            emitParam(cast(uint)(16 + bestB), gn, 0.5f, "Gain");
          }
          return true;
        }
      }
    }

    // 6. Envelope Shaper draggable point handles
    if (dl.kind == BuiltinDeviceKind.ENVELOPE_SHAPER && dl.canvasRc.isPointInside(
        event.x, event.y)) {
      const int pad = dp(8);
      const int sw = dl.canvasRc.width - pad * 2;
      const int sh = dl.canvasRc.height - pad * 2;
      int nPts = 2 + cast(int)(readPlugParam(plug, 21, 0.14f) * 14.0f + 0.5f);
      if (nPts < 2)
        nPts = 2;
      if (nPts > 16)
        nPts = 16;
      const float normX = clamp01(cast(float)(event.x - (dl.canvasRc.left + pad)) / (
          sw > 1 ? sw : 1));
      const int nearIdx = cast(int)(normX * (nPts - 1) + 0.5f);
      if (nearIdx >= 0 && nearIdx < nPts) {
        ui.envDragPoint = nearIdx;
        const float yVal = clamp01(
            1.0f - cast(float)(event.y - (dl.canvasRc.top + pad)) / (sh > 1 ? sh : 1));
        emitParam(cast(uint)(5 + nearIdx), yVal, 0.5f, format("Pt %d", nearIdx + 1));
        return true;
      }
    }

    // 6b. FilM 6x12 interactive modulation matrix cell vertical drag / right-click reset
    if (dl.kind == BuiltinDeviceKind.FILM && dl.filmMatrixRc.isPointInside(event
        .x, event.y)) {
      foreach (ci; 0 .. 72) {
        if (!dl.filmMatrixCells[ci].isPointInside(event.x, event.y))
          continue;
        const uint pid = cast(uint)(272 + ci);
        const int col = ci % 12;
        const int row = ci / 12;
        const float defV = (col == 11 && row == 0) ? 0.75f : 0.5f;
        if (event.button == MouseButton.Right) {
          emitParam(pid, defV, defV, format("M[%d,%d]", row + 1, col + 1));
        } else {
          ui.filmDragCell = ci;
          ui.dragStartY = event.y;
          ui.dragStartVal = readPlugParam(plug, pid, defV);
          ui.dragDefaultVal = defV;
        }
        return true;
      }
    }

    // 6c. Kizami interactive slice marker hit-test & horizontal drag
    if (dl.kind == BuiltinDeviceKind.KIZAMI && dl.canvasRc.isPointInside(event.x, event
        .y)) {
      const int pad = dp(6);
      const int sw = dl.canvasRc.width - pad * 2;
      if (sw > dp(16)) {
        int bestM = -1;
        int bestDist = dp(14);
        foreach (m; 0 .. 8) {
          const float defPos = (m < 4) ? (cast(float)m * 0.25f) : 1.0f;
          const float mPos = readPlugParam(plug, cast(uint)(24 + m), defPos);
          if (m > 0 && mPos >= 0.995f)
            continue;
          const int mx = dl.canvasRc.left + pad + cast(int)(mPos * sw);
          int dist = event.x - mx;
          if (dist < 0)
            dist = -dist;
          if (dist <= bestDist) {
            bestDist = dist;
            bestM = m;
          }
        }
        if (bestM >= 0) {
          ui.kizamiDragMarker = bestM;
          ui.kizamiSelSlice = bestM;
          emitParam(14, cast(float)bestM / 63.0f, 0.0f, "Sel Slice");
          const float defPos = (bestM < 4) ? (cast(float)bestM * 0.25f) : 1.0f;
          const float normX = clamp01(cast(float)(event.x - (dl.canvasRc.left + pad)) / cast(
              float)sw);
          emitParam(cast(uint)(24 + bestM), normX, defPos, format("Marker %d", bestM + 1));
          return true;
        }
      }
    }

    // 6d. ChronoCut interactive 2-bar breakpoint curve editor drag / right-click reset
    if (dl.kind == BuiltinDeviceKind.CHRONOCUT && dl.canvasRc.isPointInside(event
        .x, event.y)) {
      syncChronoCutBreakpoints(ui, plug, false);
      if (event.button == MouseButton.Right) {
        syncChronoCutBreakpoints(ui, plug, true);
        return true;
      }
      const int pad = dp(10);
      const int sw = dl.canvasRc.width - pad * 2;
      const int sh = dl.canvasRc.height - pad * 2;
      if (sw > dp(16) && sh > dp(16)) {
        const float normX = clamp01(cast(float)(event.x - (dl.canvasRc.left + pad)) / cast(
            float)sw);
        int nearIdx = cast(int)(normX * 8.0f + 0.5f);
        if (nearIdx < 0)
          nearIdx = 0;
        if (nearIdx > 8)
          nearIdx = 8;
        const float yVal = clamp01(
            1.0f - cast(float)(event.y - (dl.canvasRc.top + pad)) / cast(float)sh);
        ui.chronoDragPoint = nearIdx;
        if (ui.chronoCurveTab == 1) {
          ui.chronoVolPts[nearIdx] = yVal;
        } else {
          ui.chronoTimePts[nearIdx] = yVal;
        }
        return true;
      }
    }

    return true;
  }

  if (event.action == MouseAction.Move) {
    if (ui.chronoDragPoint >= 0 && ui.chronoDragPoint < 9 && dl.kind == BuiltinDeviceKind
        .CHRONOCUT) {
      const int pad = dp(10);
      const int sh = dl.canvasRc.height - pad * 2;
      if (sh > dp(16)) {
        const float yVal = clamp01(
            1.0f - cast(float)(event.y - (dl.canvasRc.top + pad)) / cast(float)sh);
        if (ui.chronoCurveTab == 1) {
          ui.chronoVolPts[ui.chronoDragPoint] = yVal;
        } else {
          ui.chronoTimePts[ui.chronoDragPoint] = yVal;
        }
      }
      return true;
    }
    if (ui.kizamiDragMarker >= 0 && ui.kizamiDragMarker < 8 && dl.kind == BuiltinDeviceKind
        .KIZAMI) {
      const int pad = dp(6);
      const int sw = dl.canvasRc.width - pad * 2;
      if (sw > dp(16)) {
        const int m = ui.kizamiDragMarker;
        float lo = 0.0f;
        float hi = 0.99f;
        if (m > 0) {
          const float prevDef = (m - 1 < 4) ? (cast(float)(m - 1) * 0.25f) : 1.0f;
          lo = readPlugParam(plug, cast(uint)(24 + m - 1), prevDef) + 0.005f;
        }
        if (m + 1 < 8) {
          const float nextDef = (m + 1 < 4) ? (cast(float)(m + 1) * 0.25f) : 1.0f;
          const float nextPos = readPlugParam(plug, cast(uint)(24 + m + 1), nextDef);
          if (nextPos < 0.995f)
            hi = nextPos - 0.005f;
        }
        float normX = clamp01(cast(float)(event.x - (dl.canvasRc.left + pad)) / cast(
            float)sw);
        if (normX < lo)
          normX = lo;
        if (normX > hi)
          normX = hi;
        const float defPos = (m < 4) ? (cast(float)m * 0.25f) : 1.0f;
        emitParam(cast(uint)(24 + m), normX, defPos, format("Marker %d", m + 1));
      }
      return true;
    }
    if (ui.filmDragCell >= 0 && ui.filmDragCell < 72 && dl.kind == BuiltinDeviceKind
        .FILM) {
      const float v = clamp01(ui.dragStartVal + cast(float)(ui.dragStartY - event
          .y) / dpf(90.0f));
      const uint pid = cast(uint)(272 + ui.filmDragCell);
      emitParam(pid, v, ui.dragDefaultVal, "Matrix");
      return true;
    }
    if (ui.hottDragBand >= 0 && ui.hottDragBand < 3 && dl.kind == BuiltinDeviceKind
        .HOTT) {
      static immutable uint[3] DOWN_PIDS = [11u, 10u, 9u];
      static immutable uint[3] UP_PIDS = [14u, 13u, 12u];
      static immutable uint[3] ATK_PIDS = [19u, 18u, 17u];
      static immutable uint[3] REL_PIDS = [22u, 21u, 20u];
      static immutable uint[3] DRAT_PIDS = [25u, 24u, 23u];
      static immutable uint[3] URAT_PIDS = [28u, 27u, 26u];
      const int bi = ui.hottDragBand;
      if (ui.hottDragMode <= 1) {
        Rect barRc = dl.hottBarRcs[bi];
        const float db = -80.0f + clamp01(
            cast(float)(event.x - barRc.left) / (barRc.width > 1 ? barRc.width : 1)) * 80.0f;
        if (ui.hottDragMode == 1) {
          emitParam(UP_PIDS[bi], (db + 60.0f) / 72.0f, 0.25f, "Up Thresh");
        } else {
          emitParam(DOWN_PIDS[bi], (db + 60.0f) / 60.0f, 0.45f, "Down Thresh");
        }
      } else {
        Rect inspRc = dl.hottInspectorRcs[bi];
        const float frac = clamp01(
            cast(float)(event.x - inspRc.left) / (inspRc.width > 1 ? inspRc.width : 1));
        const bool topHalf = (ui.hottDragMode == 2);
        if (ui.hottTab == 0) {
          emitParam(topHalf ? ATK_PIDS[bi] : REL_PIDS[bi], frac, 0.7f,
              topHalf ? "Attack" : "Release");
        } else if (ui.hottTab == 1) {
          emitParam(URAT_PIDS[bi], frac * 0.999f, 0.76f, "Up Ratio");
        } else {
          emitParam(DRAT_PIDS[bi], frac * 0.999f, 0.985f, "Down Ratio");
        }
      }
      return true;
    }
    if (ui.eqDragBand >= 0 && dl.kind == BuiltinDeviceKind.EQ) {
      const int pad = dp(8);
      const int sw = dl.canvasRc.width - pad * 2;
      const int sh = dl.canvasRc.height - pad * 2;
      if (sw > dp(8) && sh > dp(8)) {
        const int b = ui.eqDragBand;
        if ((event.flags & MouseFlag.Shift) != 0) {
          const float dq = cast(float)(ui.eqDragStartY - event.y) / dpf(110.0f);
          emitParam(cast(uint)(24 + b), ui.eqDragStartQ + dq, 0.425f, "Q");
        } else {
          const float fn = clamp01(cast(float)(event.x - (dl.canvasRc.left + pad)) / sw);
          const float gn = clamp01(1.0f - cast(float)(event.y - (dl.canvasRc.top + pad)) / sh);
          emitParam(cast(uint)(8 + b), fn, 0.5f, "Freq");
          emitParam(cast(uint)(16 + b), gn, 0.5f, "Gain");
        }
      }
      return true;
    }
    if (ui.envDragPoint >= 0 && dl.kind == BuiltinDeviceKind.ENVELOPE_SHAPER) {
      const int pad = dp(8);
      const int sh = dl.canvasRc.height - pad * 2;
      const float yVal = clamp01(1.0f - cast(float)(event.y - (dl.canvasRc.top + pad)) / (
          sh > 1 ? sh : 1));
      emitParam(cast(uint)(5 + ui.envDragPoint), yVal, 0.5f, format("Pt %d", ui
          .envDragPoint + 1));
      return true;
    }
    if (ui.activeDragParamId >= 0) {
      float v;
      if (ui.dragIsVerticalSlider && ui.activeDragSliderRc.height > 1) {
        const float raw = clamp01(
            cast(float)(event.y - ui.activeDragSliderRc.top) / cast(
            float)ui.activeDragSliderRc.height);
        v = ui.dragInvertVertical ? (1.0f - raw) : raw;
      } else {
        v = clamp01(ui.dragStartVal + cast(float)(ui.dragStartY - event.y) / dpf(
            110.0f));
      }
      emitParam(cast(uint)ui.activeDragParamId, v, ui.dragDefaultVal, "Param");
      return true;
    }
  }

  if (event.action == MouseAction.ButtonUp || event.action == MouseAction.Cancel) {
    ui.eqDragBand = -1;
    ui.hottDragBand = -1;
    ui.filmDragCell = -1;
    ui.kizamiDragMarker = -1;
    ui.chronoDragPoint = -1;
    ui.envDragPoint = -1;
    ui.acidActiveNote = -1;
    ui.activeDragParamId = -1;
    ui.dragIsVerticalSlider = false;
    ui.dragInvertVertical = false;
    return true;
  }

  return false;
}
