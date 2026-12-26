module gui_d.timeline_view;

import core.stdc.math : ceil, lround;
import dlangui;
import dlangui.graphics.drawbuf : DrawBuf;
import dlangui.graphics.fonts : FontWeight;
import dlangui.widgets.widget : Visibility, Widget;
import gui_d.icons : DawIcon, drawDawIcon;
import gui_d.theme : adjustColorBrightness, contrastTextColor, dp, dpf,
  drawBeveledTrackCard, drawCard, drawCenteredText, drawDetailedWaveform,
  drawFilledCircle, drawPlayheadTriangle,
  drawThemeCard, drawThickLine, drawVCenteredText, FlPalette, getDawFont,
  getFlPalette, safeWidgetFont, ScopedRetroAntialias, truncateLabel, uiScale;
import gui_d.transport_model : AutomationPoint, EditorTool, PatternState,
  PlaylistClipKind, TempoEventState,
  TimelineClipState, TimeSigEventState, TransportModel, WarpMarkerState;
import gui_d.workspace : activateParentWindow;
import std.format : format;
import std.math : PI, sin;
import std.utf : toUTF32;

/// Generates tempo-synced automation shape points for quick LFO / Complextro stamping.
/// `shapeKind`: 0=SIN (wobble), 1=PMP (sidechain duck pump), 2=STT (hold-step stutter gate), 3=RSR (exponential riser).
AutomationPoint[] generateAutomationShapePoints(int shapeKind, int cycles = 4) pure nothrow @safe {
  if (cycles < 1)
    cycles = 1;
  AutomationPoint[] pts;
  if (shapeKind == 0) {
    // Smooth Sine Wobble (8 samples per cycle)
    const int total = cycles * 8;
    foreach (i; 0 .. total + 1) {
      const double t = cast(double)i / cast(double)total;
      const float v = 0.5f + 0.42f * cast(float)sin(t * cast(double)cycles * 2.0 * PI);
      pts ~= AutomationPoint(t, v, false);
    }
  } else if (shapeKind == 1) {
    // Sidechain Pump / Ducking envelope per beat
    foreach (c; 0 .. cycles) {
      const double t0 = cast(double)c / cast(double)cycles;
      const double tMid = (cast(double)c + 0.35) / cast(double)cycles;
      const double tEnd = (cast(double)c + 0.96) / cast(double)cycles;
      pts ~= AutomationPoint(t0, 0.06f, false);
      pts ~= AutomationPoint(tMid, 0.72f, false);
      pts ~= AutomationPoint(tEnd, 0.96f, false);
    }
    pts ~= AutomationPoint(1.0, 0.06f, false);
  } else if (shapeKind == 2) {
    // Rhythmic Complextro Stutter / Hold-Step Gate (hold = true)
    static immutable float[8] PATTERN = [
      0.94f, 0.12f, 0.72f, 0.12f, 0.96f, 0.48f, 0.84f, 0.10f
    ];
    const int steps = cycles * 2;
    foreach (s; 0 .. steps) {
      const double t = cast(double)s / cast(double)steps;
      pts ~= AutomationPoint(t, PATTERN[s % PATTERN.length], true);
    }
    pts ~= AutomationPoint(1.0, 0.10f, true);
  } else {
    // Exponential Build-Up Riser
    enum int N = 12;
    foreach (i; 0 .. N + 1) {
      const double t = cast(double)i / cast(double)N;
      const float v = 0.08f + 0.90f * cast(float)(t * t);
      pts ~= AutomationPoint(t, v, false);
    }
  }
  return pts;
}

/// One visual row in the Playlist arrangement.
/// Tracks containing both Pattern/MIDI/Audio clips and Automation clips expand
/// into separate FL-style clip rows so Automation Clips never overlap MIDI/Audio.
struct PlaylistRow {
  size_t trackArrIdx = 0;
  bool isAutoRow = false;
  bool splitFromTrack = false;
  int autoLaneIndex = -1;
  string label;
}

PlaylistRow[] buildPlaylistRows(const(TransportModel)* model) @safe {
  PlaylistRow[] rows;
  if (model is null)
    return rows;
  foreach (idx, const ref t; model.tracks) {
    if (t.index == 0)
      continue;
    bool hasMedia = false;
    bool hasAuto = false;
    foreach (const ref c; t.clips) {
      if (c.kind == PlaylistClipKind.AUTOMATION)
        hasAuto = true;
      else
        hasMedia = true;
    }
    if (hasMedia && hasAuto) {
      rows ~= PlaylistRow(idx, false, true, -1, t.name);
      int[] seenLanes;
      foreach (const ref c; t.clips) {
        if (c.kind != PlaylistClipKind.AUTOMATION)
          continue;
        bool seen = false;
        foreach (sl; seenLanes) {
          if (sl == c.laneIndex) {
            seen = true;
            break;
          }
        }
        if (!seen) {
          seenLanes ~= c.laneIndex;
          const string lbl = c.name.length > 0 ? ("Auto: " ~ c.name) : "Automation";
          rows ~= PlaylistRow(idx, true, true, c.laneIndex, lbl);
        }
      }
    } else {
      rows ~= PlaylistRow(idx, false, false, -1, t.name);
    }
  }
  return rows;
}

bool clipBelongsToPlaylistRow(ref const(TimelineClipState) clip, ref const(PlaylistRow) row) pure nothrow @safe {
  if (!row.splitFromTrack)
    return true;
  if (row.isAutoRow)
    return clip.kind == PlaylistClipKind.AUTOMATION && clip.laneIndex == row
      .autoLaneIndex;
  return clip.kind != PlaylistClipKind.AUTOMATION;
}

/// Converts timeline time (seconds) to horizontal pixel coordinate.
int secToPixelX(double sec, double pixelsPerSec, int originX, double scrollSec = 0.0) pure nothrow @safe {
  return originX + cast(int)((sec - scrollSec) * pixelsPerSec + 0.5);
}

/// Converts horizontal pixel coordinate back to timeline time (clamped >= 0).
double pixelXToSec(int x, double pixelsPerSec, int originX, double scrollSec = 0.0) pure nothrow @safe {
  if (pixelsPerSec <= 0.0)
    return 0.0;
  double sec = scrollSec + cast(double)(x - originX) / pixelsPerSec;
  return sec < 0.0 ? 0.0 : sec;
}

/// Returns duration of one quarter-note beat in seconds for `bpm`.
double beatDurationSec(double bpm) pure nothrow @safe {
  return (bpm > 0.0) ? (60.0 / bpm) : 0.5;
}

/// Maps a BPM value in `[40..240]` to vertical pixel coordinate inside `laneRc`.
int tempoBpmToY(double bpm, Rect laneRc) nothrow @safe {
  const double clamped = bpm < 40.0 ? 40.0 : (bpm > 240.0 ? 240.0 : bpm);
  const double norm = (clamped - 40.0) / 200.0;
  const int topPad = dp(12);
  const int botPad = dp(6);
  const int span = laneRc.height - topPad - botPad;
  if (span <= 0)
    return laneRc.middley;
  return laneRc.bottom - botPad - cast(int)(norm * span + 0.5);
}

/// Maps a vertical pixel coordinate inside `laneRc` back to BPM in `[40..240]`.
double yToTempoBpm(int y, Rect laneRc) nothrow @safe {
  const int topPad = dp(12);
  const int botPad = dp(6);
  const int span = laneRc.height - topPad - botPad;
  if (span <= 0)
    return 140.0;
  double norm = cast(double)(laneRc.bottom - botPad - y) / cast(double)span;
  if (norm < 0.0)
    norm = 0.0;
  if (norm > 1.0)
    norm = 1.0;
  return 40.0 + norm * 200.0;
}

private enum int TOOLBAR_H = 28;
private enum int PICKER_W = 136;
private enum int HEADER_W = 132;
private enum int RULER_H = 26;
private enum int TEMPO_LANE_H = 44;
private enum int LANE_H = 50;

/// DPI-scaled Playlist layout shared identically between `drawTimelineCanvas` and `TimelineCanvasWidget`.
struct TimelineMetrics {
  int toolbarH;
  int pickerW;
  int headerW;
  int rulerH;
  int tempoLaneH;
  int laneH;
  int contentTop;
  int lanesTop;
  bool hasPicker;
  Rect pkrRc;
  int tracksLeft;
  Rect arrRc;
  Rect tempoHeaderRc;
  Rect tempoLaneRc;
  Rect pickToggleRc;
  Rect[8] toolBtns;
  Rect tempoToggleRc;
  Rect clipAutoToggleRc;
  Rect specToggleRc;
  Rect freezeModeToggleRc;
  Rect bounceModeToggleRc;
  Rect zoomOutRc;
  Rect zoomInRc;
}

TimelineMetrics computeTimelineMetrics(Rect rc, const(TransportModel)* model) nothrow @safe {
  TimelineMetrics m;
  m.toolbarH = dp(TOOLBAR_H);
  m.pickerW = dp(PICKER_W);
  m.headerW = dp(HEADER_W);
  m.rulerH = dp(RULER_H);
  m.tempoLaneH = (model && model.showTempoTrack) ? dp(TEMPO_LANE_H) : 0;
  m.laneH = dp(LANE_H);
  m.contentTop = rc.top + m.toolbarH;
  m.lanesTop = m.contentTop + m.rulerH + m.tempoLaneH;

  const bool showPicker = model ? model.showClipPicker : true;
  m.hasPicker = showPicker && rc.width > m.pickerW + m.headerW + dp(140);
  m.pkrRc = Rect(rc.left, m.contentTop, rc.left + m.pickerW, rc.bottom);
  m.tracksLeft = m.hasPicker ? m.pkrRc.right : rc.left;
  m.arrRc = Rect(m.tracksLeft + m.headerW, m.contentTop, rc.right, rc.bottom);

  const int tempoTop = m.contentTop + m.rulerH;
  m.tempoHeaderRc = Rect(m.tracksLeft, tempoTop, m.arrRc.left, m.lanesTop);
  m.tempoLaneRc = Rect(m.arrRc.left, tempoTop, rc.right, m.lanesTop);

  m.pickToggleRc = Rect(rc.left + dp(6), rc.top + dp(4), rc.left + dp(32), m
      .contentTop - dp(4));
  foreach (i; 0 .. 8) {
    const int bx0 = rc.left + dp(38 + cast(int)i * 24);
    m.toolBtns[i] = Rect(bx0, rc.top + dp(4), bx0 + dp(24), m.contentTop - dp(4));
  }
  const int tempoBtnX0 = m.toolBtns[7].right + dp(8);
  m.tempoToggleRc = Rect(tempoBtnX0, rc.top + dp(4), tempoBtnX0 + dp(52), m
      .contentTop - dp(4));
  const int clipAutoX0 = m.tempoToggleRc.right + dp(4);
  m.clipAutoToggleRc = Rect(clipAutoX0, rc.top + dp(4), clipAutoX0 + dp(64), m
      .contentTop - dp(4));
  const int specX0 = m.clipAutoToggleRc.right + dp(4);
  m.specToggleRc = Rect(specX0, rc.top + dp(4), specX0 + dp(28), m.contentTop - dp(
      4));
  const int frzModeX0 = m.specToggleRc.right + dp(6);
  m.freezeModeToggleRc = Rect(frzModeX0, rc.top + dp(4), frzModeX0 + dp(52), m
      .contentTop - dp(4));
  const int bncModeX0 = m.freezeModeToggleRc.right + dp(4);
  m.bounceModeToggleRc = Rect(bncModeX0, rc.top + dp(4), bncModeX0 + dp(52), m
      .contentTop - dp(4));
  m.zoomOutRc = Rect(rc.right - dp(54), rc.top + dp(4), rc.right - dp(30), m
      .contentTop - dp(4));
  m.zoomInRc = Rect(rc.right - dp(30), rc.top + dp(4), rc.right - dp(6), m
      .contentTop - dp(4));
  return m;
}

private struct ToolButtonDef {
  EditorTool tool;
  DawIcon icon;
  string hint;
}

private immutable ToolButtonDef[8] PLAYLIST_TOOLS = [
  ToolButtonDef(EditorTool.DRAW, DawIcon.TOOL_DRAW,
      "Draw (P) — click to add/move clip"),
  ToolButtonDef(EditorTool.PAINT, DawIcon.TOOL_PAINT,
      "Paint (B) — click or drag to paint clips"),
  ToolButtonDef(EditorTool.DELETE, DawIcon.TOOL_DELETE,
      "Delete (D) — click clip to remove"),
  ToolButtonDef(EditorTool.MUTE, DawIcon.TOOL_MUTE,
      "Mute (T) — click clip to mute/unmute"),
  ToolButtonDef(EditorTool.SLIP, DawIcon.TOOL_SLIP,
      "Slip (S) — slip clip content"),
  ToolButtonDef(EditorTool.SLICE, DawIcon.TOOL_SLICE,
      "Slice (C) — click clip to split in two"),
  ToolButtonDef(EditorTool.SELECT, DawIcon.TOOL_SELECT,
      "Select (E) — select clips"),
  ToolButtonDef(EditorTool.ZOOM, DawIcon.TOOL_ZOOM, "Zoom (Z) — zoom arrangement"),
];

/// Renders the FL Studio 2026 Playlist (Tool Palette, Clip Picker, Ruler/Markers, Lanes & Clips).
void drawTimelineCanvas(DrawBuf buf, Rect rc, const(TransportModel)* model,
    double pixelsPerSec = 52.0, double scrollSec = 0.0, FontRef fnt = FontRef.init,
    Rect marqueeRect = Rect.init) {
  const pal = model ? model.palette() : getFlPalette();
  auto aaGuard = ScopedRetroAntialias(pal.retroBevel);
  buf.fillRect(rc, pal.bgWindow);
  if (rc.width < dp(220) || rc.height < dp(90))
    return;

  const m = computeTimelineMetrics(rc, model);
  const int bw = dp(1);
  FontRef boldFnt = getDawFont(11, fnt, FontWeight.Normal);
  FontRef uiFnt = getDawFont(10, fnt, FontWeight.Normal);
  FontRef smallFnt = getDawFont(10, fnt, FontWeight.Normal);

  // 1. Top Playlist Toolbar
  Rect tbRc = Rect(rc.left, rc.top, rc.right, m.contentTop);
  buf.fillRect(tbRc, pal.bgPanelAlt);
  buf.fillRect(Rect(tbRc.left, tbRc.bottom - bw, tbRc.right, tbRc.bottom), pal
      .borderStrong);

  const bool showPicker = model ? model.showClipPicker : true;
  drawThemeCard(buf, m.pickToggleRc, showPicker ? pal.accentOrange
      : pal.bgControl, COLOR_TRANSPARENT, pal, 1.5f, showPicker && pal.retroBevel);
  drawDawIcon(buf, Rect(m.pickToggleRc.left + dp(2), m.pickToggleRc.top + dp(2),
      m.pickToggleRc.right - dp(2), m.pickToggleRc.bottom - dp(2)),
      DawIcon.CLIP_PICKER, showPicker ?
      pal.bgLcd : pal.fgText,
      showPicker ? adjustColorBrightness(pal.bgLcd, 28) : pal.fgMuted);

  // Unified flush 8-tool icon strip (zero gaps between tools)
  Rect toolStripRc = Rect(m.toolBtns[0].left, m.toolBtns[0].top,
      m.toolBtns[7].right, m.toolBtns[7].bottom);
  drawThemeCard(buf, toolStripRc, pal.bgControl, COLOR_TRANSPARENT, pal, 1.5f, false);
  foreach (i, const ref td; PLAYLIST_TOOLS) {
    Rect bRc = m.toolBtns[i];
    const bool active = model && model.playlistTool == td.tool;
    if (active) {
      drawThemeCard(buf, bRc, pal.accentOrange, COLOR_TRANSPARENT, pal, 1.5f, pal
          .retroBevel);
    }
    drawDawIcon(buf, Rect(bRc.left + dp(2), bRc.top + dp(2), bRc.right - dp(2), bRc
        .bottom - dp(2)), td.icon, active ? pal.bgLcd : pal.fgText, active ?
        adjustColorBrightness(pal.bgLcd, 28) : pal.fgMuted);
  }

  // Collapsible Tempo / Meter Track toggle button
  const bool showTempo = model && model.showTempoTrack;
  drawThemeCard(buf, m.tempoToggleRc, showTempo ? pal.accentCyan : pal.bgControl,
      COLOR_TRANSPARENT, pal, 1.5f, showTempo && pal.retroBevel);
  drawCenteredText(buf, getDawFont(9, fnt, FontWeight.Bold), m.tempoToggleRc,
      "TEMPO"d, showTempo ? pal.bgLcd : pal.fgText);

  // Clip-Bound Automation overlay toggle button
  const bool showClipAuto = model && model.showClipAutoOverlay;
  drawThemeCard(buf, m.clipAutoToggleRc, showClipAuto ? pal.accentAmber
      : pal.bgControl, COLOR_TRANSPARENT, pal, 1.5f, showClipAuto && pal
        .retroBevel);
  drawCenteredText(buf, getDawFont(9, fnt, FontWeight.Bold),
      m.clipAutoToggleRc, "CLIP AUTO"d, showClipAuto ? pal.bgLcd : pal.fgText);

  // Audio clip Waveform / Spectrogram / Hybrid view mode icon toggle
  const int audDisp = model ? (model.audioDisplayMode % 3) : 0;
  if (m.specToggleRc.right + dp(6) < m.zoomOutRc.left) {
    const uint specBg = (audDisp == 0) ? pal.bgControl : (audDisp == 1 ?
        pal.accentOrange : pal.accentCyan);
    drawThemeCard(buf, m.specToggleRc, specBg, COLOR_TRANSPARENT, pal, 1.5f,
        audDisp != 0 && pal.retroBevel);
    drawDawIcon(buf, Rect(m.specToggleRc.left + dp(3),
        m.specToggleRc.top + dp(2), m.specToggleRc.right - dp(3), m.specToggleRc
        .bottom - dp(2)), DawIcon.SPECTROGRAM, audDisp != 0 ? pal.bgLcd : pal
        .fgText);
  }

  // Track Freeze Mode selector (❄️ + POST / PRE / TAIL)
  const int frzMode = model ? (model.freezeMode % 3) : 0;
  if (m.freezeModeToggleRc.right + dp(6) < m.zoomOutRc.left) {
    static immutable dstring[3] FRZ_LBL = ["POST"d, "PRE"d, "TAIL"d];
    const uint fBg = (frzMode == 0) ? pal.bgControl : ((pal.accentCyan & 0x00FFFFFF) | 0x90000000);
    drawThemeCard(buf, m.freezeModeToggleRc, fBg, COLOR_TRANSPARENT, pal, 1.5f, false);
    drawDawIcon(buf, Rect(m.freezeModeToggleRc.left + dp(3),
        m.freezeModeToggleRc.top + dp(2), m.freezeModeToggleRc.left + dp(18),
        m.freezeModeToggleRc.bottom - dp(2)), DawIcon.FREEZE, frzMode == 0 ?
        pal.accentCyan : pal.fgText);
    drawCenteredText(buf, getDawFont(8, fnt, FontWeight.Bold),
        Rect(m.freezeModeToggleRc.left + dp(17), m.freezeModeToggleRc.top,
          m.freezeModeToggleRc.right - dp(2), m.freezeModeToggleRc.bottom),
        FRZ_LBL[frzMode], pal.fgText);
  }

  // Track Bounce-in-Place Mode selector (⬇ + NEW / RPL / NRM)
  const int bncMode = model ? (model.bounceMode % 3) : 0;
  if (m.bounceModeToggleRc.right + dp(6) < m.zoomOutRc.left) {
    static immutable dstring[3] BNC_LBL = ["NEW"d, "RPL"d, "NRM"d];
    const uint bBg = (bncMode == 0) ? pal.bgControl : ((pal.accentAmber & 0x00FFFFFF) | 0x90000000);
    drawThemeCard(buf, m.bounceModeToggleRc, bBg, COLOR_TRANSPARENT, pal, 1.5f, false);
    drawDawIcon(buf, Rect(m.bounceModeToggleRc.left + dp(3),
        m.bounceModeToggleRc.top + dp(2), m.bounceModeToggleRc.left + dp(18),
        m.bounceModeToggleRc.bottom - dp(2)), DawIcon.BOUNCE, bncMode == 0 ?
        pal.accentAmber : pal.fgText);
    drawCenteredText(buf, getDawFont(8, fnt, FontWeight.Bold),
        Rect(m.bounceModeToggleRc.left + dp(17), m.bounceModeToggleRc.top,
          m.bounceModeToggleRc.right - dp(2), m.bounceModeToggleRc.bottom),
        BNC_LBL[bncMode], pal.fgText);
  }

  // Unified Zoom -/+ strip on right
  Rect zoomStripRc = Rect(m.zoomOutRc.left, m.zoomOutRc.top, m.zoomInRc.right, m
      .zoomInRc.bottom);
  drawThemeCard(buf, zoomStripRc, pal.bgControl, COLOR_TRANSPARENT, pal, 1.5f, false);
  drawDawIcon(buf, Rect(m.zoomOutRc.left + dp(2), m.zoomOutRc.top + dp(2),
      m.zoomOutRc.right - dp(2), m.zoomOutRc.bottom - dp(2)), DawIcon.MINUS, pal
      .fgText);
  drawDawIcon(buf, Rect(m.zoomInRc.left + dp(2), m.zoomInRc.top + dp(2),
      m.zoomInRc.right - dp(2), m.zoomInRc.bottom - dp(2)), DawIcon.PLUS, pal
      .fgText);

  // 2. Optional Left Clip Picker Panel (Pattern / Audio / Automation)
  const int contentTop = m.contentTop;
  const int tracksLeft = m.tracksLeft;
  if (m.hasPicker) {
    Rect pkrRc = m.pkrRc;
    buf.fillRect(pkrRc, pal.bgPanelAlt);
    buf.fillRect(Rect(pkrRc.right - bw, pkrRc.top, pkrRc.right, pkrRc.bottom), pal
        .borderStrong);

    // 3 Kind Tabs: Pattern / Audio / Automation (flush icon strip)
    static immutable DawIcon[3] K_ICONS = [
      DawIcon.KIND_PATTERN, DawIcon.KIND_AUDIO, DawIcon.KIND_AUTOMATION
    ];
    static immutable PlaylistClipKind[3] KINDS = [
      PlaylistClipKind.PATTERN, PlaylistClipKind.AUDIO,
      PlaylistClipKind.AUTOMATION
    ];
    const int tabW = (m.pickerW - dp(8)) / 3;
    Rect ktStrip = Rect(pkrRc.left + dp(4), pkrRc.top + dp(4),
        pkrRc.left + dp(4) + tabW * 3, pkrRc.top + dp(24));
    drawThemeCard(buf, ktStrip, pal.bgControl, COLOR_TRANSPARENT, pal, 1.5f, false);
    foreach (k; 0 .. 3) {
      Rect ktRc = Rect(pkrRc.left + dp(4) + k * tabW, pkrRc.top + dp(4),
          pkrRc.left + dp(4) + (k + 1) * tabW, pkrRc.top + dp(24));
      const bool kAct = model && model.activePickerKind == KINDS[k];
      if (kAct) {
        drawThemeCard(buf, ktRc, pal.accentOrange, COLOR_TRANSPARENT, pal, 1.5f, pal
            .retroBevel);
      }
      drawDawIcon(buf, Rect(ktRc.left + dp(2), ktRc.top + dp(2),
          ktRc.right - dp(2), ktRc.bottom - dp(2)), K_ICONS[k], kAct ? pal.bgLcd : pal
          .fgText);
    }

    // Picker entries
    const PlaylistClipKind curKind = model ? model.activePickerKind : PlaylistClipKind
      .PATTERN;
    const int curIdx = model ? model.activePickerIndex : 0;
    const int rowStep = dp(26);
    const int itemH = dp(22);
    if (curKind == PlaylistClipKind.PATTERN && model) {
      foreach (i, const ref pat; model.patterns) {
        const int py = pkrRc.top + dp(30) + cast(int)i * rowStep;
        if (py + itemH > pkrRc.bottom)
          break;
        Rect itemRc = Rect(pkrRc.left + dp(6), py, pkrRc.right - dp(6), py + itemH);
        const bool sel = (cast(int)i == curIdx);
        drawThemeCard(buf, itemRc, pat.color, sel ? pal.borderAccent
            : COLOR_TRANSPARENT, pal, 2.0f, false);
        drawVCenteredText(buf, uiFnt, itemRc.left + dp(6), itemRc,
            toUTF32(truncateLabel(pat.name, 14)), contrastTextColor(pat.color));
      }
    } else if (curKind == PlaylistClipKind.AUDIO) {
      static immutable string[2] AUD_NAMES = ["loop140.wav", "bb140.wav"];
      foreach (i, nm; AUD_NAMES) {
        const int py = pkrRc.top + dp(30) + cast(int)i * rowStep;
        Rect itemRc = Rect(pkrRc.left + dp(6), py, pkrRc.right - dp(6), py + itemH);
        const bool sel = (cast(int)i == curIdx);
        drawThemeCard(buf, itemRc, pal.clipAudio, sel ? pal.borderAccent
            : COLOR_TRANSPARENT, pal, 2.0f, false);
        drawVCenteredText(buf, uiFnt, itemRc.left + dp(6), itemRc, toUTF32(nm),
            contrastTextColor(pal.clipAudio));
      }
    } else {
      if (model) {
        const auto targets = model.collectAutomationTargets(model
            .selectedMixerInsert);
        foreach (i, const ref tgt; targets) {
          const int py = pkrRc.top + dp(30) + cast(int)i * rowStep;
          if (py + itemH > pkrRc.bottom)
            break;
          Rect itemRc = Rect(pkrRc.left + dp(6), py, pkrRc.right - dp(6), py + itemH);
          const bool sel = (
              tgt.pluginIndex == model.activeAutomationPluginIndex &&
              tgt.paramId == model.activeAutomationParamId);
          drawThemeCard(buf, itemRc, pal.clipAutomation, sel ? pal.borderAccent
              : COLOR_TRANSPARENT, pal, 2.0f, false);
          drawVCenteredText(buf, uiFnt, itemRc.left + dp(6), itemRc,
              toUTF32(truncateLabel(tgt.label, 18)), contrastTextColor(pal
                .clipAutomation));
        }
      }
    }
  }

  // 3. Playlist Header Column & Arrangement Ruler
  Rect arrRc = m.arrRc;
  if (arrRc.width < dp(40))
    return;

  Rect cornerRc = Rect(tracksLeft, contentTop, arrRc.left, contentTop + m.rulerH);
  buf.fillRect(cornerRc, pal.bgPanel);
  buf.fillRect(Rect(cornerRc.left, cornerRc.bottom - bw, cornerRc.right,
      cornerRc.bottom), pal.borderStrong);
  drawVCenteredText(buf, smallFnt, cornerRc.left + dp(8), cornerRc, "Arrangement 1"d,
      pal.fgMuted);

  Rect rulerRc = Rect(arrRc.left, contentTop, arrRc.right, contentTop + m.rulerH);
  buf.fillRect(rulerRc, pal.bgLcd);
  buf.fillRect(Rect(rulerRc.left, rulerRc.bottom - bw, rulerRc.right,
      rulerRc.bottom), pal.borderStrong);

  // Loop region highlight on ruler
  if (model && model.loopEnabled && model.loopEndSec > model.loopStartSec) {
    int lx0 = secToPixelX(model.loopStartSec, pixelsPerSec, arrRc.left, scrollSec);
    int lx1 = secToPixelX(model.loopEndSec, pixelsPerSec, arrRc.left, scrollSec);
    if (lx0 < rulerRc.left)
      lx0 = rulerRc.left;
    if (lx1 > rulerRc.right)
      lx1 = rulerRc.right;
    if (lx1 > lx0) {
      buf.fillRect(Rect(lx0, rulerRc.top + bw, lx1, rulerRc.top + dp(6)), pal
          .accentRed);
    }
  }

  // 3b. Collapsible Tempo & Time-Signature Track Lane
  if (m.tempoLaneH > 0 && model) {
    const double baseBpm = model.bpm > 0.0 ? model.bpm : 140.0;
    const double baseBeatSec = beatDurationSec(baseBpm);
    Rect thRc = m.tempoHeaderRc;
    Rect tlRc = m.tempoLaneRc;

    // Header cell
    buf.fillRect(thRc, pal.bgPanel);
    buf.fillRect(Rect(thRc.left, thRc.bottom - bw, thRc.right, thRc.bottom), pal
        .borderStrong);
    buf.fillRect(Rect(thRc.left + dp(1), thRc.top + dp(3), thRc.left + dp(5), thRc
        .bottom - dp(3)), pal.accentCyan);
    drawVCenteredText(buf, uiFnt, thRc.left + dp(9), thRc, "Tempo / Meter"d, pal
        .fgText);

    // Tempo curve lane background + subtle BPM guide lines (80, 120, 160, 200)
    buf.fillRect(tlRc, pal.bgPanelAlt);
    buf.fillRect(Rect(tlRc.left, tlRc.bottom - bw, tlRc.right, tlRc.bottom), pal
        .borderStrong);
    static immutable double[4] GUIDE_BPMS = [80.0, 120.0, 160.0, 200.0];
    foreach (gb; GUIDE_BPMS) {
      const int gy = tempoBpmToY(gb, tlRc);
      buf.fillRect(Rect(tlRc.left, gy, tlRc.right, gy + bw),
          (pal.borderSubtle & 0x00FFFFFF) | 0x90000000);
    }

    // Time-signature badges (e.g. 4/4, 3/4, 7/8) along top of Tempo lane
    FontRef tinyFnt = getDawFont(9, fnt, FontWeight.Bold);
    foreach (const ref tse; model.timeSigEvents) {
      const int tx = secToPixelX(tse.beat * baseBeatSec, pixelsPerSec, tlRc.left, scrollSec);
      if (tx < tlRc.left - dp(24) || tx > tlRc.right)
        continue;
      const int bx = tx < tlRc.left ? tlRc.left : tx;
      Rect tsRc = Rect(bx + dp(1), tlRc.top + dp(1), bx + dp(28), tlRc.top + dp(13));
      if (tsRc.right > tlRc.right)
        tsRc.right = tlRc.right;
      drawThemeCard(buf, tsRc, pal.bgControl, pal.accentAmber, pal, 1.5f, false);
      drawCenteredText(buf, tinyFnt, tsRc, toUTF32(format("%d/%d", tse.num,
          tse.denom)), pal.accentAmber);
    }

    // Stepped & ramped TempoEvent curve segments + BPM breakpoint handles
    const auto tevs = model.tempoEvents;
    if (tevs.length > 0) {
      foreach (i, const ref ev; tevs) {
        const int x0 = secToPixelX(ev.beat * baseBeatSec, pixelsPerSec, tlRc.left,
            scrollSec);
        const int y0 = tempoBpmToY(ev.bpm, tlRc);
        const int x1 = (i + 1 < tevs.length) ? secToPixelX(
            tevs[i + 1].beat * baseBeatSec, pixelsPerSec, tlRc.left, scrollSec) : tlRc
          .right;
        const int y1 = (i + 1 < tevs.length) ? tempoBpmToY(tevs[i + 1].bpm, tlRc) : y0;
        const int cx0 = x0 < tlRc.left ? tlRc.left : x0;
        const int cx1 = x1 > tlRc.right ? tlRc.right : x1;
        if (cx1 > cx0) {
          if (ev.isRamp && i + 1 < tevs.length) {
            drawThickLine(buf, cast(float)x0, cast(float)y0, cast(float)x1,
                cast(float)y1, dpf(2.0f), pal.accentCyan);
          } else {
            drawThickLine(buf, cast(float)cx0, cast(float)y0, cast(float)cx1,
                cast(float)y0, dpf(2.0f), pal.accentOrange);
            if (i + 1 < tevs.length && x1 >= tlRc.left && x1 <= tlRc.right) {
              drawThickLine(buf, cast(float)x1, cast(float)y0, cast(float)x1,
                  cast(float)y1, dpf(1.2f), (pal.accentOrange & 0x00FFFFFF) | 0x60000000);
            }
          }
        }
      }
      foreach (const ref ev; tevs) {
        const int hx = secToPixelX(ev.beat * baseBeatSec, pixelsPerSec, tlRc.left,
            scrollSec);
        const int hy = tempoBpmToY(ev.bpm, tlRc);
        if (hx < tlRc.left - dp(6) || hx > tlRc.right + dp(6))
          continue;
        const uint hCol = ev.isRamp ? pal.accentCyan : pal.accentOrange;
        drawFilledCircle(buf, hx, hy, dp(4), hCol);
        if (hx + dp(34) < tlRc.right) {
          drawVCenteredText(buf, tinyFnt, hx + dp(6), Rect(hx + dp(5),
              hy - dp(8), hx + dp(46), hy + dp(8)), toUTF32(format("%.0f%s",
              ev.bpm, ev.isRamp ? "R" : "")), hCol);
        }
      }
    }
  }

  // 4. Beat & Bar Grid + Alternating 4-Bar Blocks
  const double bpm = (model && model.bpm > 0.0) ? model.bpm : 140.0;
  const double beatSec = beatDurationSec(bpm);
  const PlaylistRow[] rows = buildPlaylistRows(model);
  const int trackCount = rows.length > 0 ? cast(int)rows.length : 6;
  const int lanesTop = m.lanesTop;

  // 4-bar alternating background shading
  for (int block = 0;; ++block) {
    const double t0 = block * 16.0 * beatSec;
    const double t1 = (block + 1) * 16.0 * beatSec;
    int bx0 = secToPixelX(t0, pixelsPerSec, arrRc.left, scrollSec);
    int bx1 = secToPixelX(t1, pixelsPerSec, arrRc.left, scrollSec);
    if (bx0 >= arrRc.right)
      break;
    if (bx1 <= arrRc.left)
      continue;
    if (bx0 < arrRc.left)
      bx0 = arrRc.left;
    if (bx1 > arrRc.right)
      bx1 = arrRc.right;
    const uint bg = (block % 2 == 0) ? pal.bgWindow : pal.bgPanelAlt;
    buf.fillRect(Rect(bx0, lanesTop, bx1, rc.bottom), bg);
  }

  // Track headers + lane dividers
  foreach (laneIdx; 0 .. trackCount) {
    const int y0 = lanesTop + laneIdx * m.laneH;
    int y1 = y0 + m.laneH;
    if (y0 >= rc.bottom - dp(4))
      break;
    if (y1 > rc.bottom)
      y1 = rc.bottom;

    // Track Header (zero gap between tracks; top-right/bottom-left rounded + bevel gradient separation)
    const bool hasTrack = (model !is null && laneIdx < cast(int)rows.length);
    const size_t tIdx = hasTrack ? rows[laneIdx].trackArrIdx : 0;
    const bool isAutoRow = hasTrack ? rows[laneIdx].isAutoRow : false;
    const bool frozen = hasTrack ? model.tracks[tIdx].isFrozen : false;
    Rect hdrRc = Rect(tracksLeft, y0, arrRc.left, y1);
    drawBeveledTrackCard(buf, hdrRc, frozen ? adjustColorBrightness(pal.bgPanel,
        -10) : (isAutoRow ? pal.bgPanelAlt : pal.bgPanel), pal.bgToolbarWell,
        3.0f, pal.retroBevel);

    const uint trkCol = hasTrack ? (isAutoRow ? pal.clipAutomation : (frozen ?
        pal.accentCyan : model.tracks[tIdx].color)) : pal.clipPattern;
    const string title = hasTrack ? rows[laneIdx].label : format("Track %d", laneIdx + 1);
    const bool muted = hasTrack ? model.tracks[tIdx].muted : false;
    const bool soloed = hasTrack ? model.tracks[tIdx].soloed : false;

    // Track Color Bar on left (inset inside top/bottom bevel)
    buf.fillRect(Rect(hdrRc.left + dp(1), hdrRc.top + dp(3),
        hdrRc.left + dp(5), hdrRc.bottom - dp(4)), trkCol);

    // Mute LED on right of header
    Rect mLed = Rect(hdrRc.right - dp(20), hdrRc.top + dp(8),
        hdrRc.right - dp(8), hdrRc.top + dp(20));
    drawThemeCard(buf, mLed, soloed ? pal.accentAmber : (muted ? pal.ledOff
        : pal.accentGreen), COLOR_TRANSPARENT, pal, 1.5f, false);

    if (frozen) {
      Rect frzBadge = Rect(hdrRc.right - dp(38), hdrRc.top + dp(7),
          hdrRc.right - dp(23), hdrRc.top + dp(21));
      drawThemeCard(buf, frzBadge, (pal.accentCyan & 0x00FFFFFF) | 0x40000000,
          pal.accentCyan, pal, 1.5f, false);
      drawDawIcon(buf, Rect(frzBadge.left + dp(1), frzBadge.top + dp(1),
          frzBadge.right - dp(1), frzBadge.bottom - dp(1)), DawIcon.FREEZE, pal
          .accentCyan);
    }

    drawVCenteredText(buf, uiFnt, hdrRc.left + dp(10), Rect(hdrRc.left,
        hdrRc.top + dp(2), hdrRc.right, hdrRc.top + dp(28)),
        toUTF32(truncateLabel(title,
          frozen ? 10 : 12)), (muted || frozen) ? pal.fgDim : pal.fgText);

    // Compact ❄️ (Freeze/Unfreeze) & ⬇ (Bounce in Place) icon buttons
    if (hdrRc.height >= dp(36)) {
      Rect frzBtnRc = Rect(hdrRc.left + dp(10), hdrRc.bottom - dp(17),
          hdrRc.left + dp(40), hdrRc.bottom - dp(4));
      Rect bncBtnRc = Rect(hdrRc.left + dp(44), hdrRc.bottom - dp(17),
          hdrRc.left + dp(74), hdrRc.bottom - dp(4));
      drawThemeCard(buf, frzBtnRc, frozen ? pal.accentCyan : pal.bgControl,
          COLOR_TRANSPARENT, pal, 1.5f, false);
      drawDawIcon(buf, Rect(frzBtnRc.left + dp(8), frzBtnRc.top + dp(1),
          frzBtnRc.right - dp(8), frzBtnRc.bottom - dp(1)), DawIcon.FREEZE,
          frozen ? pal.bgLcd : pal.accentCyan);
      drawThemeCard(buf, bncBtnRc, pal.bgControl, COLOR_TRANSPARENT, pal, 1.5f, false);
      drawDawIcon(buf, Rect(bncBtnRc.left + dp(8), bncBtnRc.top + dp(1),
          bncBtnRc.right - dp(8), bncBtnRc.bottom - dp(1)), DawIcon.BOUNCE, pal
          .fgMuted);
    }

    // Subtle low-contrast lane seam (zero gap between lanes)
    buf.fillRect(Rect(arrRc.left, y1 - bw, arrRc.right, y1),
        adjustColorBrightness(pal.bgWindow, -5));
  }

  // Vertical Bar/Beat Grid Lines + Ruler Labels
  for (int beatIdx = 0;; ++beatIdx) {
    const double t = beatIdx * beatSec;
    const int gx = secToPixelX(t, pixelsPerSec, arrRc.left, scrollSec);
    if (gx >= arrRc.right)
      break;
    if (gx < arrRc.left)
      continue;
    const bool isBar = (beatIdx % 4) == 0;
    buf.fillRect(Rect(gx, lanesTop, gx + bw, rc.bottom), isBar ?
        pal.borderSubtle : pal.borderStrong);
    buf.fillRect(Rect(gx, isBar ? rulerRc.top + dp(8) : rulerRc.bottom - dp(6),
        gx + bw, rulerRc.bottom), isBar ? pal.accentCyan : pal.fgDim);
    if (isBar && gx + dp(16) < rulerRc.right) {
      drawVCenteredText(buf, smallFnt, gx + dp(3), rulerRc, toUTF32(format("%d",
          (beatIdx / 4) + 1)), pal.fgText);
    }
    if (pixelsPerSec * beatSec >= dp(18)) {
      const int hx = secToPixelX(t + beatSec * 0.5, pixelsPerSec, arrRc.left, scrollSec);
      if (hx >= arrRc.left && hx < arrRc.right) {
        buf.fillRect(Rect(hx, rulerRc.bottom - dp(3), hx + bw, rulerRc.bottom), pal
            .borderSubtle);
      }
    }
  }

  // Time Markers on Ruler
  if (model) {
    foreach (const ref mk; model.timeMarkers) {
      const int mx = secToPixelX(mk.timeSec, pixelsPerSec, arrRc.left, scrollSec);
      if (mx < arrRc.left || mx >= arrRc.right - dp(20))
        continue;
      buf.fillRect(Rect(mx, rulerRc.top + bw, mx + dp(2), rulerRc.bottom), mk
          .color);
      drawVCenteredText(buf, smallFnt, mx + dp(4), Rect(mx, rulerRc.top,
          arrRc.right, rulerRc.top + dp(14)), toUTF32(mk.label), mk.color);
    }
  }

  // Draw Clips on Lanes
  if (model) {
    foreach (laneIdx, const ref row; rows) {
      const size_t tIdx = row.trackArrIdx;
      const int y0 = lanesTop + cast(int)laneIdx * m.laneH;
      int y1 = y0 + m.laneH;
      if (y0 >= rc.bottom - dp(4))
        break;
      if (y1 > rc.bottom)
        y1 = rc.bottom;
      const bool trackFrozen = model.tracks[tIdx].isFrozen;
      foreach (const ref clip; model.tracks[tIdx].clips) {
        if (!clipBelongsToPlaylistRow(clip, row))
          continue;
        const bool isSel = (model.tracks[tIdx].index == model.selectedTrack &&
            clip.clipIndex == model.selectedClipIndex);
        drawPlaylistClip(buf, arrRc, y0, y1, clip, pal, pixelsPerSec,
            scrollSec, smallFnt, isSel, model, trackFrozen);
      }
      if (!row.isAutoRow) {
        drawAudioClipCrossfadeOverlays(buf, arrRc, y0, y1,
            model.tracks[tIdx].clips, pal, pixelsPerSec, scrollSec, smallFnt);
      }
    }
  }
  if (!marqueeRect.empty) {
    buf.fillRect(marqueeRect, (pal.accentOrange & 0x00FFFFFF) | 0xCC000000);
    buf.drawFrame(marqueeRect, pal.accentOrange, Rect(bw, bw, bw, bw), 0);
  }

  // Playhead cap, subtle column glint & vertical line
  const double phSec = model ? model.playheadPosSec : 0.0;
  const int phX = secToPixelX(phSec, pixelsPerSec, arrRc.left, scrollSec);
  if (phX >= arrRc.left && phX < arrRc.right) {
    buf.fillRect(Rect(phX - dp(2), rulerRc.bottom, phX + dp(4), rc.bottom),
        (pal.accentOrange & 0x00FFFFFF) | 0xE6000000);
    drawPlayheadTriangle(buf, phX, rulerRc.top + dp(2), dp(6), dp(9), pal
        .accentOrange);
    buf.fillRect(Rect(phX, rulerRc.top + dp(8), phX + dp(2), rc.bottom), pal
        .accentOrange);
  }
}

private struct ClipPreviewBar {
  double startNorm;
  double endNorm;
  int pitch;
}

private void collectPatternPreviewBars(const(TransportModel)* model,
    ref const(TimelineClipState) clip, out ClipPreviewBar[] outBars) @safe {
  if (model is null)
    return;
  int patIdx = -1;
  foreach (i, const ref p; model.patterns) {
    if (p.index == clip.patternIndex) {
      patIdx = cast(int)i;
      break;
    }
  }
  if (patIdx < 0)
    return;

  const ref pat = model.patterns[patIdx];
  const int patLen = (pat.lengthSteps > 0 && pat.lengthSteps <= 64) ? pat
    .lengthSteps : 16;
  const double patBeats = patLen * 0.25;
  const double bpm = (model.bpm > 0.0) ? model.bpm : 140.0;
  const double clipBeats = clip.durationSec * (bpm / 60.0);
  if (patBeats <= 0.0 || clipBeats <= 0.0)
    return;

  struct RawBar {
    double startBeat;
    double endBeat;
    int pitch;
  }

  RawBar[] raw;

  void appendChannel(int chIdx, const(bool)[] steps, const(float)[] stepPitches,
      const typeof(model.channels[0].notes) notes) @safe {
    foreach (int s; 0 .. patLen) {
      if (s >= cast(int)steps.length || !steps[s])
        continue;
      const float pn = (s < cast(int)stepPitches.length) ? stepPitches[s] : 0.0f;
      int pitch = (pn != 0.0f) ? (60 + cast(int)(pn * 12.0f + (pn >= 0.0f ? 0.5f : -0.5f))) : (
          48 + (chIdx % 8) * 3);
      if (pitch < 0)
        pitch = 0;
      if (pitch > 127)
        pitch = 127;
      raw ~= RawBar(s * 0.25, s * 0.25 + 0.20, pitch);
    }
    foreach (const ref ev; notes) {
      const double b0 = cast(double)ev.tick / 480.0;
      const double durB = (ev.duration_ticks > 0 ? cast(double)ev.duration_ticks : 120.0) / 480.0;
      raw ~= RawBar(b0, b0 + durB, cast(int)ev.pitch);
    }
  }

  if (clip.patternIndex == model.selectedPatternIndex) {
    foreach (const ref ch; model.channels) {
      appendChannel(ch.index, ch.steps[], ch.stepPitches[], ch.notes);
    }
  } else {
    foreach (const ref cp; pat.channelSteps) {
      appendChannel(cp.channelIndex, cp.steps[], cp.stepPitches[], cp.notes);
    }
  }
  if (raw.length == 0)
    return;

  int numReps = cast(int)ceil(clipBeats / patBeats);
  if (numReps < 1)
    numReps = 1;
  if (numReps > 16)
    numReps = 16;
  foreach (rep; 0 .. numReps) {
    const double baseBeat = rep * patBeats;
    foreach (const ref rb; raw) {
      const double t0 = baseBeat + rb.startBeat;
      if (t0 >= clipBeats)
        continue;
      double t1 = baseBeat + rb.endBeat;
      if (t1 > clipBeats)
        t1 = clipBeats;
      if (t1 <= t0)
        continue;
      outBars ~= ClipPreviewBar(t0 / clipBeats, t1 / clipBeats, rb.pitch);
    }
  }
}

private void collectMidiWaveformPreviewBars(ref const(TimelineClipState) clip,
    out ClipPreviewBar[] outBars) @safe {
  for (size_t i = 0; i + 2 < clip.waveform.length; i += 3) {
    double s = cast(double)clip.waveform[i];
    const int pitch = cast(int)lround(cast(double)clip.waveform[i + 1]);
    double d = cast(double)clip.waveform[i + 2];
    if (s < 0.0)
      s = 0.0;
    if (s > 1.0)
      continue;
    if (d < 0.01)
      d = 0.02;
    double e = s + d;
    if (e > 1.0)
      e = 1.0;
    if (e > s)
      outBars ~= ClipPreviewBar(s, e, pitch);
  }
}

private double evalUiFadeCurve(double t, int curveType) @safe pure nothrow {
  import std.math : cos, pow, sin, PI;

  if (t <= 0.0)
    return 0.0;
  if (t >= 1.0)
    return 1.0;
  switch (curveType) {
  case 1:
    return t;
  case 2:
    return 0.5 - 0.5 * cos(t * PI);
  case 3:
    return pow(10.0, -60.0 * (1.0 - t) / 20.0);
  default:
    return sin(t * (PI * 0.5));
  }
}

/// Draws visual equal-power crossfade overlays (crossing curves + XF badge)
/// wherever two non-muted AUDIO clips overlap on the same track.
private void drawAudioClipCrossfadeOverlays(DrawBuf buf, Rect arrRc, int topY,
    int botY, const(TimelineClipState)[] clips,
    const ref FlPalette pal, double pixelsPerSec, double scrollSec, FontRef fnt) {
  const int hdrH = dp(14);
  const int bodyTop = topY + dp(2) + hdrH + dp(1);
  const int bodyBot = botY - dp(3);
  const int bodyH = bodyBot - bodyTop;
  if (bodyH < dp(8))
    return;

  foreach (i, const ref a; clips) {
    if (a.kind != PlaylistClipKind.AUDIO || a.muted || a.durationSec <= 0.0)
      continue;
    const double startA = a.startTimeSec;
    const double endA = startA + a.durationSec;
    foreach (j, const ref b; clips) {
      if (i == j || b.kind != PlaylistClipKind.AUDIO || b.muted || b.durationSec <= 0.0)
        continue;
      const double startB = b.startTimeSec;
      const double endB = startB + b.durationSec;
      if (!(startA < startB && endA > startB && endA < endB))
        continue;

      int ox0 = secToPixelX(startB, pixelsPerSec, arrRc.left, scrollSec);
      int ox1 = secToPixelX(endA, pixelsPerSec, arrRc.left, scrollSec);
      if (ox1 <= arrRc.left || ox0 >= arrRc.right)
        continue;
      if (ox0 < arrRc.left)
        ox0 = arrRc.left;
      if (ox1 > arrRc.right)
        ox1 = arrRc.right;
      const int ow = ox1 - ox0;
      if (ow < dp(3))
        continue;

      // Subtle translucent highlight across the crossfade zone
      buf.fillRect(Rect(ox0, bodyTop, ox1, bodyBot), (pal.accentAmber & 0x00FFFFFF) | 0xD4000000);
      buf.fillRect(Rect(ox0, bodyTop, ox0 + dp(1), bodyBot),
          (pal.accentAmber & 0x00FFFFFF) | 0x40000000);
      buf.fillRect(Rect(ox1 - dp(1), bodyTop, ox1, bodyBot),
          (pal.accentCyan & 0x00FFFFFF) | 0x40000000);

      // Draw crossing equal-power curves: A fades out (amber), B fades in (cyan)
      enum int SEGS = 12;
      foreach (s; 0 .. SEGS) {
        const double u0 = cast(double)s / SEGS;
        const double u1 = cast(double)(s + 1) / SEGS;
        const float x0 = ox0 + cast(float)(u0 * ow);
        const float x1 = ox0 + cast(float)(u1 * ow);
        const float gOut0 = cast(float)evalUiFadeCurve(1.0 - u0, 0);
        const float gOut1 = cast(float)evalUiFadeCurve(1.0 - u1, 0);
        const float gIn0 = cast(float)evalUiFadeCurve(u0, 0);
        const float gIn1 = cast(float)evalUiFadeCurve(u1, 0);
        drawThickLine(buf, x0, bodyBot - gOut0 * bodyH, x1,
            bodyBot - gOut1 * bodyH, dpf(1.6f), pal.accentAmber);
        drawThickLine(buf, x0, bodyBot - gIn0 * bodyH, x1, bodyBot - gIn1 * bodyH,
            dpf(1.6f), pal.accentCyan);
      }

      if (ow >= dp(20)) {
        const int bx = (ox0 + ox1) / 2;
        Rect xfPill = Rect(bx - dp(10), bodyTop + dp(1), bx + dp(10), bodyTop + dp(
            12));
        buf.fillRect(xfPill, (pal.bgLcd & 0x00FFFFFF) | 0x20000000);
        drawCenteredText(buf, fnt, xfPill, "XF"d, pal.accentAmber);
      }
    }
  }
}

/// Magma/Inferno-inspired color LUT for audio clip spectrogram rendering.
private uint spectrogramHeatColor(float v) @safe pure nothrow {
  if (v < 0.0f)
    v = 0.0f;
  if (v > 1.0f)
    v = 1.0f;
  // 5-stop perceptual gradient: Deep Indigo -> Violet -> Crimson -> Orange -> Bright Gold
  static immutable ubyte[3][5] STOPS = [
    [14, 17, 34], [82, 24, 124], [186, 48, 86], [244, 134, 38], [255, 236, 132],
  ];
  const float scaled = v * 4.0f;
  int idx = cast(int)scaled;
  if (idx >= 4)
    idx = 3;
  const float frac = scaled - cast(float)idx;
  const uint r = cast(uint)(STOPS[idx][0] + (STOPS[idx + 1][0] - STOPS[idx][0]) * frac);
  const uint g = cast(uint)(STOPS[idx][1] + (STOPS[idx + 1][1] - STOPS[idx][1]) * frac);
  const uint b = cast(uint)(STOPS[idx][2] + (STOPS[idx + 1][2] - STOPS[idx][2]) * frac);
  return (r << 16) | (g << 8) | b;
}

/// Renders a log-frequency spectrogram heatmap inside an audio clip body.
/// Uses real 64x16 STFT magnitudes when present, or synthesizes a harmonic preview from `waveform`.
private void drawClipSpectrogram(DrawBuf buf, Rect rc, ref const(TimelineClipState) clip) {
  if (rc.width < dp(4) || rc.height < dp(4))
    return;
  enum int BINS = 16;
  const bool hasRealSpec = (clip.spectrogram.length >= BINS && clip.spectrogram
      .length % BINS == 0);
  const int cols = hasRealSpec ? cast(int)(clip.spectrogram.length / BINS) : (
      clip.waveform.length > 0 ?
      cast(int)(clip.waveform.length < 64 ? clip.waveform.length : 64) : 32);
  if (cols <= 0)
    return;

  foreach (c; 0 .. cols) {
    const int x0 = rc.left + (c * rc.width) / cols;
    const int x1 = rc.left + ((c + 1) * rc.width) / cols;
    if (x1 <= x0)
      continue;
    foreach (b; 0 .. BINS) {
      float mag = 0.0f;
      if (hasRealSpec) {
        mag = clip.spectrogram[cast(size_t)c * BINS + cast(size_t)b];
      } else if (clip.waveform.length > 0) {
        const size_t wi = (cast(size_t)c * clip.waveform.length) / cast(size_t)cols;
        const float amp = clip.waveform[wi < clip.waveform.length ? wi : ($ - 1)];
        // Natural pink-noise spectral roll-off preview when STFT cache isn't loaded yet
        const float rolloff = 1.0f - 0.58f * (cast(float)b / cast(float)(BINS - 1));
        const float ripple = 0.75f + 0.25f * cast(float)(((c * 5 + b * 3) % 7) / 6.0f);
        mag = amp * rolloff * ripple;
      }
      if (clip.muted)
        mag *= 0.35f;
      // Bin 0 = low frequency (bottom), bin BINS-1 = high frequency (top)
      const int y1 = rc.bottom - (b * rc.height) / BINS;
      const int y0 = rc.bottom - ((b + 1) * rc.height) / BINS;
      if (y1 > y0) {
        buf.fillRect(Rect(x0, y0, x1, y1), spectrogramHeatColor(mag));
      }
    }
  }
}

private void drawPlaylistClip(DrawBuf buf, Rect arrRc, int topY, int botY,
    ref const(TimelineClipState) clip,
    const ref FlPalette pal, double pixelsPerSec, double scrollSec, FontRef fnt,
    bool isSelected = false,
    const(TransportModel)* model = null, bool isFrozenTrack = false) {
  int cx0 = secToPixelX(clip.startTimeSec, pixelsPerSec, arrRc.left, scrollSec);
  int cx1 = secToPixelX(clip.startTimeSec + clip.durationSec, pixelsPerSec, arrRc
      .left, scrollSec);
  if (cx1 <= arrRc.left || cx0 >= arrRc.right)
    return;
  if (cx0 < arrRc.left)
    cx0 = arrRc.left;
  if (cx1 > arrRc.right)
    cx1 = arrRc.right;
  if (cx1 - cx0 < dp(6) || botY - topY < dp(12))
    return;

  uint baseCol = clip.color;
  if (baseCol == 0) {
    if (clip.kind == PlaylistClipKind.PATTERN)
      baseCol = pal.clipPattern;
    else if (clip.kind == PlaylistClipKind.AUDIO)
      baseCol = pal.clipAudio;
    else
      baseCol = pal.clipAutomation;
  }
  const bool dimmed = clip.muted || isFrozenTrack;
  if (dimmed)
    baseCol = pal.bgPanelAlt;

  Rect clipRc = Rect(cx0, topY, cx1, botY);
  const uint clipBodyCol = (baseCol & 0x00FFFFFF) | (isFrozenTrack ? 0x88000000 : 0x62000000);
  const uint clipBorderCol = isFrozenTrack ? ((pal.accentCyan & 0x00FFFFFF) | 0x55000000) : (
      isSelected ? pal.accentOrange : (clip.muted ?
      ((pal.fgDim & 0x00FFFFFF) | 0x48000000) : ((adjustColorBrightness(baseCol,
      -18) & 0x00FFFFFF) | 0x48000000)));
  drawThemeCard(buf, clipRc, clipBodyCol, clipBorderCol, pal, 2.5f, false);

  // Opaque clip header bar for high readability while body reveals background grid
  const int hdrH = dp(15);
  const int hdrBot = (topY + hdrH < botY) ? (topY + hdrH) : botY;
  Rect hdrBarRc = Rect(cx0 + dp(1), topY + dp(1), cx1 - dp(1), hdrBot);
  const uint hdrCol = (dimmed ? pal.bgPanel : adjustColorBrightness(baseCol, 18)) & 0x00FFFFFF;
  buf.fillRect(hdrBarRc, hdrCol);
  if (hdrBarRc.height >= dp(4) && hdrBarRc.width >= dp(4)) {
    buf.fillRect(Rect(hdrBarRc.left, hdrBarRc.top, hdrBarRc.right,
        hdrBarRc.top + dp(1)), adjustColorBrightness(hdrCol, 16) & 0x00FFFFFF);
  }
  if (cx1 - cx0 > dp(28)) {
    drawVCenteredText(buf, fnt, cx0 + dp(5), hdrBarRc,
        toUTF32(truncateLabel(clip.name, 16)), dimmed ? pal.fgDim : contrastTextColor(
          hdrCol));
  }
  // Loop / Linked Alias pills on MIDI / PATTERN clip headers: [LINK] [LOOP]
  if ((clip.kind == PlaylistClipKind.MIDI ||
      clip.kind == PlaylistClipKind.PATTERN) &&
      (clip.isLoop || clip.aliasSource >= 0) && cx1 - cx0 >= dp(64)) {
    int rx = cx1 - dp(3);
    if (clip.isLoop) {
      const int lpW = dp(32);
      Rect lpRc = Rect(rx - lpW, topY + dp(2), rx, hdrBot - dp(1));
      buf.fillRect(lpRc, (pal.accentCyan & 0x00FFFFFF) | 0xA8000000);
      drawCenteredText(buf, fnt, lpRc, "LOOP"d, pal.fgText);
      rx = lpRc.left - dp(2);
    }
    if (clip.aliasSource >= 0 && rx - dp(32) > cx0 + dp(34)) {
      const int lkW = dp(32);
      Rect lkRc = Rect(rx - lkW, topY + dp(2), rx, hdrBot - dp(1));
      buf.fillRect(lkRc, pal.accentAmber & 0x00FFFFFF);
      drawCenteredText(buf, fnt, lkRc, "LINK"d, contrastTextColor(pal.accentAmber));
    }
  }
  // Shape-stamp pills on AUTOMATION clip headers: [SIN] [PMP] [STT] [RSR]
  if (clip.kind == PlaylistClipKind.AUTOMATION && cx1 - cx0 >= dp(136)) {
    static immutable dstring[4] SHAPE_LBLS = ["SIN"d, "PMP"d, "STT"d, "RSR"d];
    const int pillW = dp(26);
    const int gap = dp(2);
    int rx = cx1 - dp(3);
    for (int si = 3; si >= 0; --si) {
      Rect sp = Rect(rx - pillW, topY + dp(2), rx, hdrBot - dp(1));
      const uint spBg = (si == 2) ? ((pal.accentCyan & 0x00FFFFFF) | 0x90000000) : (
          pal.bgPanel & 0x00FFFFFF);
      buf.fillRect(sp, spBg);
      drawCenteredText(buf, fnt, sp, SHAPE_LBLS[si], pal.fgText);
      rx = sp.left - gap;
    }
  }
  // Tempo-sync / Warp toggle pill on AUDIO clip headers
  if (clip.kind == PlaylistClipKind.AUDIO && cx1 - cx0 >= dp(58)) {
    const int pillW = dp(34);
    Rect warpPill = Rect(cx1 - pillW - dp(3), topY + dp(2), cx1 - dp(3), hdrBot - dp(
        1));
    const bool warped = clip.warpMode != 0;
    const uint pillBg = warped ? pal.accentAmber : (pal.bgPanel & 0x00FFFFFF);
    buf.fillRect(warpPill, pillBg);
    dstring warpLbl = "WRP"d;
    if (clip.warpMode == 1)
      warpLbl = "RSP"d;
    else if (clip.warpMode == 2)
      warpLbl = "BTS"d;
    else if (clip.warpMode == 3)
      warpLbl = "TNL"d;
    else if (clip.warpMode == 4)
      warpLbl = "CPX"d;
    drawCenteredText(buf, fnt, warpPill, warpLbl, warped ? contrastTextColor(pillBg) : pal
        .fgDim);
    // Compact Auto-Warp / BPM detect pill next to WRP when clip is wide enough
    if (cx1 - cx0 >= dp(96)) {
      const int bpmW = dp(34);
      Rect bpmPill = Rect(warpPill.left - bpmW - dp(2), topY + dp(2),
          warpPill.left - dp(2), hdrBot - dp(1));
      const bool hasBpm = clip.originalBpm > 1.0;
      const uint bpmBg = hasBpm ? ((pal.accentCyan & 0x00FFFFFF) | 0xA0000000)
        : (pal.bgPanel & 0x00FFFFFF);
      buf.fillRect(bpmPill, bpmBg);
      dstring bpmLbl = hasBpm ? to!dstring(format("%.0f", clip.originalBpm)) : "BPM"d;
      drawCenteredText(buf, fnt, bpmPill, bpmLbl, hasBpm ? pal.fgText : pal.fgDim);
      // Compact non-destructive Reverse pill left of BPM when clip is wide enough
      if (cx1 - cx0 >= dp(132)) {
        const int revW = dp(30);
        Rect revPill = Rect(bpmPill.left - revW - dp(2), topY + dp(2),
            bpmPill.left - dp(2), hdrBot - dp(1));
        const uint revBg = clip.reversed ? pal.accentOrange : (pal.bgPanel & 0x00FFFFFF);
        buf.fillRect(revPill, revBg);
        drawCenteredText(buf, fnt, revPill, "REV"d, clip.reversed ?
            contrastTextColor(revBg) : pal.fgDim);
      }
    }
  }

  const int bodyTop = hdrBot + dp(2);
  const int bodyBot = botY - dp(3);
  const int padX = dp(3);
  const int bodyW = cx1 - cx0 - padX * 2;
  if (bodyBot - bodyTop < dp(6) || bodyW < dp(8))
    return;

  if (clip.kind == PlaylistClipKind.AUDIO && (clip.waveform.length > 0 || clip
      .spectrogram.length > 0)) {
    Rect waveRc = Rect(cx0 + padX, bodyTop, cx0 + padX + bodyW, bodyBot);
    const int dispMode = model ? (model.audioDisplayMode % 3) : 0;
    if (dispMode == 1 || dispMode == 2) {
      drawClipSpectrogram(buf, waveRc, clip);
    }
    if ((dispMode == 0 || dispMode == 2) && clip.waveform.length > 0) {
      const uint waveCoreCol = clip.muted ? pal.fgDim : pal.accentCyan;
      const uint waveBodyCol = (dispMode == 2) ? ((waveCoreCol & 0x00FFFFFF) | 0xB8000000) : (
          (waveCoreCol & 0x00FFFFFF) | 0x8C000000);
      const uint waveAxisCol = (pal.fgDim & 0x00FFFFFF) | 0x90000000;
      drawDetailedWaveform(buf, waveRc, clip.waveform, waveCoreCol, waveBodyCol, waveAxisCol);
    }
    // Draw interactive Warp Markers along the top of warped audio clips
    if (clip.warpMode != 0 && clip.warpMarkers.length > 0) {
      const double bpm = (model && model.bpm > 0.0) ? model.bpm : 120.0;
      const double secPerBeat = 60.0 / bpm;
      const uint mkCol = pal.accentAmber;
      foreach (const ref wm; clip.warpMarkers) {
        const double mSec = clip.startTimeSec + wm.beatPos * secPerBeat;
        const int mx = secToPixelX(mSec, pixelsPerSec, arrRc.left, scrollSec);
        if (mx < cx0 + dp(2) || mx > cx1 - dp(2))
          continue;
        buf.fillRect(Rect(mx, bodyTop, mx + dp(1), bodyBot), (mkCol & 0x00FFFFFF) | 0x60000000);
        drawFilledCircle(buf, cast(float)mx, cast(float)(bodyTop + dp(4)),
            dpf(3.2f), mkCol, pal.bgLcd);
      }
    }
    // Draw non-destructive Fade-In & Fade-Out curves and corner drag handles
    const int bodyH = bodyBot - bodyTop;
    const int rawX0 = secToPixelX(clip.startTimeSec, pixelsPerSec, arrRc.left, scrollSec);
    const int rawX1 = secToPixelX(clip.startTimeSec + clip.durationSec,
        pixelsPerSec, arrRc.left, scrollSec);
    const int fadeInPx = cast(int)(clip.fadeInSec * pixelsPerSec);
    const int fadeOutPx = cast(int)(clip.fadeOutSec * pixelsPerSec);
    const int fiX = rawX0 + fadeInPx;
    const int foX = rawX1 - fadeOutPx;
    enum int FADE_SEGS = 10;
    if (fadeInPx >= dp(2)) {
      foreach (s; 0 .. FADE_SEGS) {
        const double u0 = cast(double)s / FADE_SEGS;
        const double u1 = cast(double)(s + 1) / FADE_SEGS;
        const float x0 = rawX0 + cast(float)(u0 * fadeInPx);
        const float x1 = rawX0 + cast(float)(u1 * fadeInPx);
        const float y0 = bodyBot - cast(float)(evalUiFadeCurve(u0, clip.fadeCurve) * bodyH);
        const float y1 = bodyBot - cast(float)(evalUiFadeCurve(u1, clip.fadeCurve) * bodyH);
        if (x1 >= cx0 && x0 <= cx1) {
          // Subtle shaded attenuation above fade curve
          buf.fillRect(Rect(cast(int)x0, bodyTop, cast(int)x1 + 1, cast(int)((y0 + y1) * 0.5f)),
              (pal.bgLcd & 0x00FFFFFF) | 0x90000000);
          drawThickLine(buf, x0, y0, x1, y1, dpf(1.6f), pal.fgText);
        }
      }
    }
    if (fadeOutPx >= dp(2)) {
      foreach (s; 0 .. FADE_SEGS) {
        const double u0 = cast(double)s / FADE_SEGS;
        const double u1 = cast(double)(s + 1) / FADE_SEGS;
        const float x0 = foX + cast(float)(u0 * fadeOutPx);
        const float x1 = foX + cast(float)(u1 * fadeOutPx);
        const float y0 = bodyBot - cast(float)(evalUiFadeCurve(1.0 - u0, clip
            .fadeCurve) * bodyH);
        const float y1 = bodyBot - cast(float)(evalUiFadeCurve(1.0 - u1, clip
            .fadeCurve) * bodyH);
        if (x1 >= cx0 && x0 <= cx1) {
          buf.fillRect(Rect(cast(int)x0, bodyTop, cast(int)x1 + 1, cast(int)((y0 + y1) * 0.5f)),
              (pal.bgLcd & 0x00FFFFFF) | 0x90000000);
          drawThickLine(buf, x0, y0, x1, y1, dpf(1.6f), pal.fgText);
        }
      }
    }
    // Corner fade drag handles (always visible as subtle pips at top-left/top-right)
    if (cx1 - cx0 >= dp(24)) {
      const int hInX = (fiX < cx0 + dp(4)) ? (cx0 + dp(4)) : (fiX > cx1 - dp(4) ? cx1 - dp(
          4) : fiX);
      const int hOutX = (foX > cx1 - dp(4)) ? (cx1 - dp(4)) : (foX < cx0 + dp(4) ? cx0 + dp(
          4) : foX);
      drawFilledCircle(buf, cast(float)hInX, cast(float)(bodyTop + dp(4)),
          dpf(3.0f), fadeInPx > 0 ? pal.fgText : pal.fgDim, pal.bgLcd);
      drawFilledCircle(buf, cast(float)hOutX, cast(float)(bodyTop + dp(4)),
          dpf(3.0f), fadeOutPx > 0 ? pal.fgText : pal.fgDim, pal.bgLcd);
    }
  } else if (clip.kind == PlaylistClipKind.AUTOMATION) {
    // Draw smooth or stepped (hold) anti-aliased automation envelope curve + control nodes
    const int h = bodyBot - bodyTop;
    const float nodeR = dpf(2.8f);
    const uint envCol = clip.muted ? pal.fgDim : pal.accentAmber;
    if (clip.autoPoints.length >= 2) {
      foreach (i; 0 .. clip.autoPoints.length - 1) {
        const auto p0 = clip.autoPoints[i];
        const auto p1 = clip.autoPoints[i + 1];
        const float x0 = cx0 + padX + cast(float)(p0.normTime * bodyW);
        const float y0 = bodyBot - p0.value * h;
        const float x1 = cx0 + padX + cast(float)(p1.normTime * bodyW);
        const float y1 = bodyBot - p1.value * h;
        if (p0.hold) {
          // Stepped hold segment: flat horizontal then sharp vertical jump
          drawThickLine(buf, x0, y0, x1, y0, dpf(1.8f), envCol);
          drawThickLine(buf, x1, y0, x1, y1, dpf(1.4f), envCol);
        } else {
          drawThickLine(buf, x0, y0, x1, y1, dpf(1.8f), envCol);
        }
      }
      foreach (const ref pt; clip.autoPoints) {
        const float nx = cx0 + padX + cast(float)(pt.normTime * bodyW);
        const float ny = bodyBot - pt.value * h;
        if (pt.hold) {
          const int sq = dp(3);
          buf.fillRect(Rect(cast(int)nx - sq, cast(int)ny - sq, cast(int)nx + sq, cast(
              int)ny + sq), pal.accentCyan);
        } else {
          drawFilledCircle(buf, nx, ny, nodeR, pal.fgText, pal.bgLcd);
        }
      }
    }
  } else if (clip.kind == PlaylistClipKind.PATTERN || clip.kind == PlaylistClipKind
      .MIDI) {
    // Render actual Pattern steps/notes or MIDI clip notes (empty clips render cleanly with zero notes)
    ClipPreviewBar[] bars;
    if (clip.kind == PlaylistClipKind.PATTERN) {
      collectPatternPreviewBars(model, clip, bars);
    } else {
      collectMidiWaveformPreviewBars(clip, bars);
    }
    if (bars.length > 0) {
      const uint noteCol = clip.muted ? pal.fgDim : pal.noteFill;
      const uint attackCol = clip.muted ? pal.fgDim
        : (clip.kind == PlaylistClipKind.MIDI ? pal.accentCyan : pal.accentGreen);
      const int noteH = dp(3);
      const int spanY = bodyBot - bodyTop - noteH;
      if (spanY >= 0) {
        int minP = bars[0].pitch;
        int maxP = bars[0].pitch;
        foreach (const ref b; bars) {
          if (b.pitch < minP)
            minP = b.pitch;
          if (b.pitch > maxP)
            maxP = b.pitch;
        }
        const int pRange = (maxP - minP > 12) ? (maxP - minP) : 12;
        const int pPad = (pRange - (maxP - minP)) / 2;
        const int effMin = minP - pPad;
        const double visLeftSec = scrollSec;
        const double visRightSec = scrollSec + cast(double)arrRc.width / (
            pixelsPerSec > 0.0 ? pixelsPerSec : 52.0);
        const double clipSpan = clip.durationSec > 0.0 ? clip.durationSec : 1.0;
        const int fullX0 = secToPixelX(clip.startTimeSec, pixelsPerSec, arrRc
            .left, scrollSec) + padX;
        const int fullX1 = secToPixelX(clip.startTimeSec + clip.durationSec,
            pixelsPerSec, arrRc.left, scrollSec) - padX;
        const int fullW = fullX1 - fullX0;
        if (fullW > dp(4) && visRightSec > visLeftSec) {
          foreach (const ref b; bars) {
            int nx0 = fullX0 + cast(int)(b.startNorm * fullW);
            int nx1 = fullX0 + cast(int)(b.endNorm * fullW);
            if (nx1 < nx0 + dp(2))
              nx1 = nx0 + dp(2);
            if (nx0 < cx0 + dp(2))
              nx0 = cx0 + dp(2);
            if (nx1 > cx1 - dp(2))
              nx1 = cx1 - dp(2);
            if (nx1 <= nx0)
              continue;
            const double normY = cast(double)(b.pitch - effMin) / cast(double)pRange;
            const int ny = bodyTop + cast(int)((1.0 - normY) * spanY + 0.5);
            buf.fillRect(Rect(nx0, ny, nx1, ny + noteH), noteCol);
            if (nx1 - nx0 >= dp(4)) {
              buf.fillRect(Rect(nx0, ny, nx0 + dp(2), ny + noteH), attackCol);
            }
          }
        }
      }
    }
  }

  // Loop repetition boundary notches inside looped clip bodies
  if (clip.isLoop && clip.loopIntervalSec > 0.01 &&
      clip.durationSec > clip.loopIntervalSec + 0.01 && bodyBot > bodyTop + dp(4)) {
    const uint notchCol = (pal.accentCyan & 0x00FFFFFF) | 0x90000000;
    const uint lineCol = (pal.fgDim & 0x00FFFFFF) | 0xB8000000;
    for (double off = clip.loopIntervalSec; off < clip.durationSec - 0.005; off += clip
        .loopIntervalSec) {
      const int lx = secToPixelX(clip.startTimeSec + off, pixelsPerSec, arrRc
          .left, scrollSec);
      if (lx <= cx0 + dp(2) || lx >= cx1 - dp(2))
        continue;
      // Subtle vertical divider + top & bottom loop corner notches
      buf.fillRect(Rect(lx, bodyTop, lx + dp(1), bodyBot), lineCol);
      buf.fillRect(Rect(lx - dp(2), bodyTop, lx + dp(3), bodyTop + dp(3)), notchCol);
      buf.fillRect(Rect(lx - dp(2), bodyBot - dp(3), lx + dp(3), bodyBot), notchCol);
    }
  }

  // v2.2 Phase 5: Clip-Bound Automation Overlay curves inside clip rectangle
  if (model && model.showClipAutoOverlay && clip.clipAutoLanes.length > 0 &&
      cx1 > cx0 + dp(6) && bodyBot > bodyTop + dp(4)) {
    const int spanW = cx1 - cx0 - dp(4);
    const int spanH = bodyBot - bodyTop;
    foreach (li, const ref lane; clip.clipAutoLanes) {
      if (lane.points.length == 0)
        continue;
      const uint curveCol = (li % 2 == 0) ? pal.accentAmber : pal.accentCyan;
      int prevX = cx0 + dp(2) + cast(int)(lane.points[0].normTime * spanW);
      int prevY = bodyBot - cast(int)(lane.points[0].value * spanH);
      foreach (pi, const ref pt; lane.points) {
        const int px = cx0 + dp(2) + cast(int)(pt.normTime * spanW);
        const int py = bodyBot - cast(int)(pt.value * spanH);
        if (pi > 0) {
          drawThickLine(buf, cast(float)prevX, cast(float)prevY, cast(float)px,
              cast(float)py, dpf(1.8f), curveCol);
        }
        drawFilledCircle(buf, px, py, dp(3), curveCol);
        prevX = px;
        prevY = py;
      }
    }
  }
}

/// Interactive FL Studio 2026 Playlist Widget (Tool Palette, Clip Picker, Drag/Resize/Slice/Seek).
class TimelineCanvasWidget : Widget {
  private TransportModel* model_;

  private enum DragMode {
    NONE,
    PLAYHEAD,
    MOVE_CLIP,
    RESIZE_CLIP,
    SLIP_CLIP,
    SELECT_MARQUEE,
    AUTO_POINT,
    WARP_MARKER,
    TEMPO_POINT,
    FADE_IN,
    FADE_OUT
  }

  private DragMode dragMode_ = DragMode.NONE;
  private int dragTempoIdx_ = -1;
  private int dragTrackArrIdx_ = -1;
  private int dragClipArrIdx_ = -1;
  private int dragOrigTrackIdx_ = -1;
  private int dragOrigClipIdx_ = -1;
  private PlaylistClipKind dragOrigKind_ = PlaylistClipKind.PATTERN;
  private int dragOrigLaneIdx_ = 0;
  private int dragAutoPtIdx_ = -1;
  private int dragWarpMarkerIdx_ = -1;
  private bool dragIsCopy_ = false;
  private double dragStartSec_ = 0.0;
  private double dragOffsetSec_ = 0.0;
  private float dragOrigTrimBeats_ = 0.0f;
  private int dragAnchorX_ = 0;
  private int dragAnchorY_ = 0;
  private bool dragMoved_ = false;
  private Rect marqueeRc_;
  // Ephemeral drag preview state (strictly widget-local in connected SSOT mode)
  private bool hasDragPreview_ = false;
  private double dragPreviewStartSec_ = 0.0;
  private double dragPreviewDurSec_ = 0.0;
  private int dragPreviewTrackIdx_ = -1;
  private float dragPreviewTrimBeats_ = 0.0f;

  double pixelsPerSec = 52.0;
  double scrollSec = 0.0;

  void delegate(double seekSec) onSeek;
  void delegate(int patternIdx) onSelectPattern;
  void delegate(int trackIdx, int clipIdx) onSelectTrackClip;
  void delegate(int trackIdx, double startSec) onPaintClip;
  void delegate(int trackIdx, int clipIdx) onDeleteClip;
  void delegate(int trackIdx, int clipIdx, PlaylistClipKind kind, int laneIdx) onDeleteTypedClip;
  void delegate(int srcTrackIdx, int clipIdx, double newStartSec, int targetTrackIdx) onMoveClip;
  void delegate(int srcTrackIdx, int clipIdx, double newStartSec,
      int targetTrackIdx, PlaylistClipKind kind, int laneIdx) onMoveTypedClip;
  void delegate(int trackIdx, int clipIdx, double newDurationSec) onResizeClip;
  void delegate(int trackIdx, int clipIdx, double newDurationSec, PlaylistClipKind kind,
      int laneIdx) onResizeTypedClip;
  void delegate(int trackIdx, int clipIdx, double durationSec, float trimStartBeats) onSlipClip;
  void delegate(int trackIdx, int clipIdx, bool muted) onMuteClip;
  void delegate(int trackIdx, int origClipIdx, double splitSec,
      int newRightClipIdx, double rightDurSec) onSliceClip;
  void delegate(int srcTrackIdx, int srcClipIdx, double newStartSec, int targetTrackIdx) onCopyClip;
  void delegate(int trackIdx, int clipIdx, int patternIdx, PlaylistClipKind kind) onDoubleClickClip;
  void delegate(int trackIdx, bool muted) onTrackMuteToggle;
  void delegate(int trackIdx, bool soloed) onTrackSoloToggle;
  void delegate(int trackIdx, bool freeze) onTrackFreezeToggle;
  void delegate(int trackIdx) onTrackBounceInPlace;
  void delegate(int trackIdx, int clipIdx, const(AutomationPoint)[] pts) onAutomationPointsChanged;
  void delegate(int trackIdx, int clipIdx, int warpMode, double originalBpm,
      float pitchSemitones, const(WarpMarkerState)[] markers) onSetClipWarp;
  void delegate(int trackIdx, int clipIdx, int warpMode, bool snapToOnsets) onAutoWarpClip;
  void delegate(int trackIdx, int clipIdx, float fadeInSec, float fadeOutSec, int fadeCurve) onSetClipFade;
  void delegate(int trackIdx, int clipIdx, float gainDb, bool reversed) onSetClipDsp;
  void delegate(const(TempoEventState)[] tempoEvents, const(TimeSigEventState)[] timeSigEvents) onTempoMapChanged;

  this(string id, TransportModel* model) {
    super(id);
    model_ = model;
    layoutWidth = FILL_PARENT;
    layoutHeight = FILL_PARENT;
  }

  private double effectivePxPerSec() const @safe {
    return pixelsPerSec * uiScale();
  }

  private double snapSec(double sec) const @safe {
    if (!model_)
      return sec;
    const double beatSec = beatDurationSec(model_.bpm);
    const double sb = model_.snapBeats();
    if (sb <= 0.0)
      return sec < 0.0 ? 0.0 : sec;
    const double stepSec = sb * beatSec;
    const double snapped = (cast(long)((sec + stepSec * 0.5) / stepSec)) * stepSec;
    return snapped < 0.0 ? 0.0 : snapped;
  }

  private void handleSeekAtX(int x, Rect arrRc) {
    if (x < arrRc.left)
      x = arrRc.left;
    double sec = pixelXToSec(x, effectivePxPerSec(), arrRc.left, scrollSec);
    if (model_ && !model_.engineConnected)
      model_.playheadPosSec = sec;
    if (onSeek !is null)
      onSeek(sec);
    invalidate();
  }

  override bool onMouseEvent(MouseEvent event) {
    if (event.action == MouseAction.FocusOut) {
      return dragMode_ != DragMode.NONE;
    }
    if (!model_)
      return super.onMouseEvent(event);

    const m = computeTimelineMetrics(_pos, model_);
    Rect arrRc = m.arrRc;
    const int contentTop = m.contentTop;
    const int lanesTop = m.lanesTop;
    const double effPxPerSec = effectivePxPerSec();

    if (event.action == MouseAction.Wheel) {
      if ((event.flags & MouseFlag.Control) != 0) {
        pixelsPerSec *= (event.wheelDelta > 0) ? 1.15 : 0.87;
        if (pixelsPerSec < 16.0)
          pixelsPerSec = 16.0;
        if (pixelsPerSec > 220.0)
          pixelsPerSec = 220.0;
      } else {
        scrollSec -= event.wheelDelta * 0.45;
        if (scrollSec < 0.0)
          scrollSec = 0.0;
      }
      invalidate();
      return true;
    }

    if (event.action == MouseAction.ButtonDown) {
      activateParentWindow(this);

      // 1. Toolbar clicks
      if (event.y >= _pos.top && event.y < contentTop) {
        if (m.pickToggleRc.isPointInside(event.x, event.y)) {
          model_.showClipPicker = !model_.showClipPicker;
          invalidate();
          return true;
        }
        foreach (i, const ref td; PLAYLIST_TOOLS) {
          if (m.toolBtns[i].isPointInside(event.x, event.y)) {
            model_.playlistTool = td.tool;
            model_.hintText = "Playlist Tool: " ~ td.hint;
            invalidate();
            return true;
          }
        }
        if (m.tempoToggleRc.isPointInside(event.x, event.y)) {
          model_.showTempoTrack = !model_.showTempoTrack;
          model_.hintText = model_.showTempoTrack ? "Tempo / Meter Track expanded (click to add BPM point, drag to adjust, right-click to toggle ramp)" : "Tempo / Meter Track collapsed";
          invalidate();
          return true;
        }
        if (m.clipAutoToggleRc.isPointInside(event.x, event.y)) {
          model_.showClipAutoOverlay = !model_.showClipAutoOverlay;
          model_.hintText = model_.showClipAutoOverlay ?
            "Clip-Bound Automation overlay ON"
            : "Clip-Bound Automation overlay OFF";
          invalidate();
          return true;
        }
        if (m.specToggleRc.right + dp(6) < m.zoomOutRc.left &&
            m.specToggleRc.isPointInside(event.x, event.y)) {
          model_.audioDisplayMode = (model_.audioDisplayMode + 1) % 3;
          static immutable string[3] M_NAMES = [
            "Waveform", "Spectrogram", "Hybrid (Spectrogram + Waveform)"
          ];
          model_.hintText = "Audio Clip View: " ~ M_NAMES[model_.audioDisplayMode];
          invalidate();
          return true;
        }
        if (m.freezeModeToggleRc.right + dp(6) < m.zoomOutRc.left &&
            m.freezeModeToggleRc.isPointInside(event.x, event.y)) {
          model_.freezeMode = (model_.freezeMode + 1) % 3;
          static immutable string[3] F_NAMES = [
            "Post-FX (Full CPU Save)", "Pre-FX (Keep Insert FX Live)",
            "With Tail (Auto Reverb/Delay Tail)"
          ];
          model_.hintText = "Track Freeze Mode: " ~ F_NAMES[model_.freezeMode];
          invalidate();
          return true;
        }
        if (m.bounceModeToggleRc.right + dp(6) < m.zoomOutRc.left &&
            m.bounceModeToggleRc.isPointInside(event.x, event.y)) {
          model_.bounceMode = (model_.bounceMode + 1) % 3;
          static immutable string[3] B_NAMES = [
            "New Track (Mute Source)", "Replace In Place (Bypass FX)",
            "Normalize (-0.5 dBFS)"
          ];
          model_.hintText = "Bounce-in-Place Mode: " ~ B_NAMES[model_.bounceMode];
          invalidate();
          return true;
        }
        if (m.zoomOutRc.isPointInside(event.x, event.y)) {
          pixelsPerSec = (pixelsPerSec > 20.0) ? pixelsPerSec * 0.8 : 20.0;
          invalidate();
          return true;
        }
        if (m.zoomInRc.isPointInside(event.x, event.y)) {
          pixelsPerSec = (pixelsPerSec < 180.0) ? pixelsPerSec * 1.25 : 180.0;
          invalidate();
          return true;
        }
        return true;
      }

      // 2. Left Clip Picker clicks (flush 3-icon strip)
      if (m.hasPicker && event.x < m.tracksLeft) {
        const int tabW = (m.pickerW - dp(8)) / 3;
        if (event.y < contentTop + dp(26)) {
          static immutable PlaylistClipKind[3] KINDS = [
            PlaylistClipKind.PATTERN, PlaylistClipKind.AUDIO,
            PlaylistClipKind.AUTOMATION
          ];
          foreach (k; 0 .. 3) {
            const int x0 = _pos.left + dp(4) + k * tabW;
            if (event.x >= x0 && event.x < x0 + tabW) {
              model_.activePickerKind = KINDS[k];
              model_.activePickerIndex = 0;
              invalidate();
              return true;
            }
          }
          return true;
        }
        const int itemIdx = (event.y - (contentTop + dp(30))) / dp(26);
        if (itemIdx >= 0) {
          model_.activePickerIndex = itemIdx;
          if (model_.activePickerKind == PlaylistClipKind.PATTERN &&
              itemIdx < cast(int)model_.patterns.length) {
            if (event.doubleClick) {
              model_.selectPatternForPianoRoll(itemIdx);
              if (onDoubleClickClip !is null) {
                onDoubleClickClip(0, 0, itemIdx, PlaylistClipKind.PATTERN);
              }
            } else {
              model_.selectPattern(itemIdx);
              if (onSelectPattern !is null)
                onSelectPattern(itemIdx);
            }
          } else if (model_.activePickerKind == PlaylistClipKind.AUTOMATION) {
            const auto targets = model_.collectAutomationTargets(model_
                .selectedMixerInsert);
            if (itemIdx < cast(int)targets.length) {
              model_.activeAutomationPluginIndex = targets[itemIdx].pluginIndex;
              model_.activeAutomationParamId = targets[itemIdx].paramId;
              model_.activeAutomationTargetName = targets[itemIdx].label;
            }
          }
          model_.hintText = (
              model_.activePickerKind == PlaylistClipKind.AUTOMATION) ?
            format("Automation Target: %s — click Playlist lane to paint",
                model_.activeAutomationTargetName)
            : "Selected clip brush in Picker — click in Playlist lane to paint";
          invalidate();
        }
        return true;
      }

      // 3. Ruler seek
      if (event.x >= arrRc.left && event.y >= contentTop && event.y < contentTop + m
          .rulerH) {
        if (event.button == MouseButton.Left) {
          dragMode_ = DragMode.PLAYHEAD;
          handleSeekAtX(event.x, arrRc);
        }
        return true;
      }

      // 3b. Collapsible Tempo / Meter Track interactions
      if (m.tempoLaneH > 0 && event.y >= m.tempoLaneRc.top && event.y < m
          .tempoLaneRc.bottom) {
        const double baseBpm = model_.bpm > 0.0 ? model_.bpm : 140.0;
        const double baseBeatSec = beatDurationSec(baseBpm);
        if (m.tempoHeaderRc.isPointInside(event.x, event.y)) {
          // Click header to cycle meter at beat 0
          if (model_.timeSigEvents.length == 0) {
            model_.timeSigEvents = [TimeSigEventState(0.0, 4, 4)];
          } else {
            static immutable int[2][4] METERS = [[4, 4], [3, 4], [7, 8], [6, 8]];
            int curM = 0;
            foreach (mi, mm; METERS) {
              if (model_.timeSigEvents[0].num == mm[0] && model_.timeSigEvents[0]
                  .denom == mm[1]) {
                curM = cast(int)mi;
                break;
              }
            }
            const int nxt = (curM + 1) % cast(int)METERS.length;
            model_.timeSigEvents[0].num = METERS[nxt][0];
            model_.timeSigEvents[0].denom = METERS[nxt][1];
          }
          if (onTempoMapChanged !is null)
            onTempoMapChanged(model_.tempoEvents, model_.timeSigEvents);
          invalidate();
          return true;
        }
        if (m.tempoLaneRc.isPointInside(event.x, event.y)) {
          // 1) Check time-signature badges along top edge
          foreach (ti, ref tse; model_.timeSigEvents) {
            const int tx = secToPixelX(tse.beat * baseBeatSec, effPxPerSec,
                m.tempoLaneRc.left, scrollSec);
            const int bx = tx < m.tempoLaneRc.left ? m.tempoLaneRc.left : tx;
            Rect tsRc = Rect(bx, m.tempoLaneRc.top, bx + dp(30), m.tempoLaneRc
                .top + dp(14));
            if (tsRc.isPointInside(event.x, event.y)) {
              static immutable int[2][4] METERS = [
                [4, 4], [3, 4], [7, 8], [6, 8]
              ];
              int curM = 0;
              foreach (mi, mm; METERS) {
                if (tse.num == mm[0] && tse.denom == mm[1]) {
                  curM = cast(int)mi;
                  break;
                }
              }
              const int nxt = (curM + 1) % cast(int)METERS.length;
              tse.num = METERS[nxt][0];
              tse.denom = METERS[nxt][1];
              if (onTempoMapChanged !is null)
                onTempoMapChanged(model_.tempoEvents, model_.timeSigEvents);
              invalidate();
              return true;
            }
          }

          // 2) Hit-test existing tempo breakpoints
          int hitIdx = -1;
          const int hitRad = dp(9);
          foreach (i, const ref ev; model_.tempoEvents) {
            const int hx = secToPixelX(ev.beat * baseBeatSec, effPxPerSec,
                m.tempoLaneRc.left, scrollSec);
            const int hy = tempoBpmToY(ev.bpm, m.tempoLaneRc);
            const int dx = event.x - hx;
            const int dy = event.y - hy;
            if (dx * dx + dy * dy <= hitRad * hitRad) {
              hitIdx = cast(int)i;
              break;
            }
          }

          if (hitIdx >= 0) {
            if (event.button == MouseButton.Right) {
              model_.tempoEvents[hitIdx].isRamp = !model_.tempoEvents[hitIdx]
                .isRamp;
              model_.hintText = format("Tempo point %.1f BPM -> %s",
                  model_.tempoEvents[hitIdx].bpm,
                  model_.tempoEvents[hitIdx].isRamp ? "Ramp" : "Step");
              if (onTempoMapChanged !is null)
                onTempoMapChanged(model_.tempoEvents, model_.timeSigEvents);
              invalidate();
              return true;
            }
            dragMode_ = DragMode.TEMPO_POINT;
            dragTempoIdx_ = hitIdx;
            invalidate();
            return true;
          }

          // 3) Left-click empty space adds a new BPM breakpoint
          if (event.button == MouseButton.Left) {
            const double sec = pixelXToSec(event.x, effPxPerSec, m.tempoLaneRc
                .left, scrollSec);
            const double beat = baseBeatSec > 0.0 ? (sec / baseBeatSec) : 0.0;
            const double newBpm = yToTempoBpm(event.y, m.tempoLaneRc);
            TempoEventState ev = TempoEventState(beat, newBpm, false);
            size_t insertPos = model_.tempoEvents.length;
            foreach (i, const ref ex; model_.tempoEvents) {
              if (beat < ex.beat) {
                insertPos = i;
                break;
              }
            }
            model_.tempoEvents = model_.tempoEvents[0 .. insertPos] ~ ev ~
              model_.tempoEvents[insertPos .. $];
            dragMode_ = DragMode.TEMPO_POINT;
            dragTempoIdx_ = cast(int)insertPos;
            model_.hintText = format("Added Tempo breakpoint: %.1f BPM @ beat %.1f",
                newBpm, beat);
            if (onTempoMapChanged !is null)
              onTempoMapChanged(model_.tempoEvents, model_.timeSigEvents);
            invalidate();
            return true;
          }
        }
        return true;
      }

      // 4. Track Header & Lane clicks
      if (event.y >= lanesTop) {
        const PlaylistRow[] rows = buildPlaylistRows(model_);
        const int laneIdx = (event.y - lanesTop) / m.laneH;
        if (laneIdx < 0 || laneIdx >= cast(int)rows.length)
          return true;
        const auto row = rows[laneIdx];
        const int tIdx = cast(int)row.trackArrIdx;
        auto trk = &model_.tracks[tIdx];

        // Track header mute/solo LED, FRZ & BNC buttons
        if (event.x < arrRc.left) {
          const int y0 = lanesTop + laneIdx * m.laneH;
          const int y1 = y0 + m.laneH;
          Rect mLed = Rect(arrRc.left - dp(22), y0 + dp(6), arrRc.left - dp(6), y0 + dp(
              22));
          Rect frzBtnRc = Rect(m.tracksLeft + dp(10), y1 - dp(17), m.tracksLeft + dp(
              40), y1 - dp(4));
          Rect bncBtnRc = Rect(m.tracksLeft + dp(44), y1 - dp(17), m.tracksLeft + dp(
              74), y1 - dp(4));
          if (mLed.isPointInside(event.x, event.y)) {
            if (event.button == MouseButton.Right) {
              const bool nextSolo = !trk.soloed;
              if (!model_.engineConnected)
                trk.soloed = nextSolo;
              if (onTrackSoloToggle !is null)
                onTrackSoloToggle(trk.index, nextSolo);
            } else {
              const bool nextMute = !trk.muted;
              if (!model_.engineConnected)
                trk.muted = nextMute;
              if (onTrackMuteToggle !is null)
                onTrackMuteToggle(trk.index, nextMute);
            }
          } else if (frzBtnRc.isPointInside(event.x, event.y)) {
            if (event.button == MouseButton.Right || (event.flags & MouseFlag.Alt) != 0) {
              model_.freezeMode = (model_.freezeMode + 1) % 3;
              static immutable string[3] F_NAMES = [
                "Post-FX", "Pre-FX", "With Tail"
              ];
              model_.hintText = "Freeze Mode: " ~ F_NAMES[model_.freezeMode];
            } else {
              const bool nextFrz = !trk.isFrozen;
              if (!model_.engineConnected)
                trk.isFrozen = nextFrz;
              if (onTrackFreezeToggle !is null)
                onTrackFreezeToggle(trk.index, nextFrz);
            }
          } else if (bncBtnRc.isPointInside(event.x, event.y)) {
            if (event.button == MouseButton.Right || (event.flags & MouseFlag.Alt) != 0) {
              model_.bounceMode = (model_.bounceMode + 1) % 3;
              static immutable string[3] B_NAMES = [
                "New Track", "Replace In Place", "Normalize"
              ];
              model_.hintText = "Bounce Mode: " ~ B_NAMES[model_.bounceMode];
            } else if (onTrackBounceInPlace !is null) {
              onTrackBounceInPlace(trk.index);
            }
          } else {
            model_.selectedTrack = trk.index;
          }
          invalidate();
          return true;
        }

        if (model_.playlistTool == EditorTool.ZOOM) {
          pixelsPerSec *= (event.button == MouseButton.Right) ? 0.8 : 1.25;
          if (pixelsPerSec < 16.0)
            pixelsPerSec = 16.0;
          if (pixelsPerSec > 220.0)
            pixelsPerSec = 220.0;
          invalidate();
          return true;
        }

        // Phase 6: Frozen tracks are read-only on the arrangement timeline
        // (clip add/move/delete/mute/slice/warp edits are blocked while frozen).
        if (trk.isFrozen) {
          model_.selectedTrack = trk.index;
          model_.hintText = "Track is frozen (read-only) — unfreeze to edit clips";
          invalidate();
          return true;
        }

        // Arrangement lane click
        const double clickSec = pixelXToSec(event.x, effPxPerSec, arrRc.left, scrollSec);
        int hitArrIdx = -1;
        foreach (ci, const ref c; trk.clips) {
          if (!clipBelongsToPlaylistRow(c, row))
            continue;
          if (clickSec >= c.startTimeSec && clickSec <= c.startTimeSec + c
              .durationSec) {
            hitArrIdx = cast(int)ci;
            break;
          }
        }

        // Right-click or Delete tool removes clip
        if ((event.button == MouseButton.Right ||
            model_.playlistTool == EditorTool.DELETE) && hitArrIdx >= 0) {
          const int clipId = trk.clips[hitArrIdx].clipIndex;
          const PlaylistClipKind clipKind = trk.clips[hitArrIdx].kind;
          const int laneId = trk.clips[hitArrIdx].laneIndex;
          if (!model_.engineConnected) {
            trk.clips = trk.clips[0 .. hitArrIdx] ~ trk.clips[hitArrIdx + 1 .. $];
            model_.resequenceTrackClips(*trk);
          }
          if (onDeleteTypedClip !is null)
            onDeleteTypedClip(trk.index, clipId, clipKind, laneId);
          if (onDeleteClip !is null)
            onDeleteClip(trk.index, clipId);
          invalidate();
          return true;
        }

        if (hitArrIdx >= 0) {
          auto clip = &trk.clips[hitArrIdx];
          if (model_.playlistTool == EditorTool.MUTE) {
            const bool nextMuted = !clip.muted;
            if (!model_.engineConnected)
              clip.muted = nextMuted;
            if (onMuteClip !is null)
              onMuteClip(trk.index, clip.clipIndex, nextMuted);
            invalidate();
            return true;
          }
          if (model_.playlistTool == EditorTool.SLICE) {
            const double splitSec = snapSec(clickSec);
            if (splitSec > clip.startTimeSec + 0.1 &&
                splitSec < clip.startTimeSec + clip.durationSec - 0.1) {
              const int origClipIdx = clip.clipIndex;
              const double rightDurSec = (clip.startTimeSec + clip.durationSec) - splitSec;
              const int nextIdx = model_.nextClipIndex(*trk, clip.kind, clip
                  .laneIndex);
              if (!model_.engineConnected) {
                TimelineClipState rightHalf = *clip;
                rightHalf.clipIndex = nextIdx;
                rightHalf.startTimeSec = splitSec;
                rightHalf.durationSec = rightDurSec;
                const double bps = (model_.bpm > 0.0 ? model_.bpm : 140.0) / 60.0;
                rightHalf.trimStartBeats += (splitSec - clip.startTimeSec) * bps;
                clip.durationSec = splitSec - clip.startTimeSec;
                trk.clips ~= rightHalf;
              }
              model_.hintText = "Sliced clip cleanly";
              if (onSliceClip !is null) {
                onSliceClip(trk.index, origClipIdx, splitSec, nextIdx, rightDurSec);
              }
              invalidate();
            }
            return true;
          }

          // Double-click opens Pattern in Channel Rack/Piano Roll or queries MIDI clip notes
          if (event.doubleClick && event.button == MouseButton.Left) {
            model_.selectedTrack = trk.index;
            model_.selectedClipIndex = clip.clipIndex;
            if (onDoubleClickClip !is null) {
              onDoubleClickClip(trk.index, clip.clipIndex, clip.patternIndex, clip
                  .kind);
            }
            invalidate();
            return true;
          }

          // Automation point hit/add inside automation clip body (below 14dp clip header)
          const int laneTopY = lanesTop + laneIdx * m.laneH + dp(2);
          const int laneBotY = lanesTop + (laneIdx + 1) * m.laneH - dp(2);

          // AUDIO clip: click WARP tempo-sync badge in header or drag Warp Marker handle in body
          if (clip.kind == PlaylistClipKind.AUDIO && event.button == MouseButton
              .Left) {
            const int clipX0 = secToPixelX(clip.startTimeSec, effPxPerSec, arrRc
                .left, scrollSec);
            const int clipX1 = secToPixelX(clip.startTimeSec + clip.durationSec,
                effPxPerSec, arrRc.left, scrollSec);
            const int pillW = dp(34);
            const int bpmW = dp(34);
            const int revW = dp(30);
            // Click REV pill (left of BPM) to toggle non-destructive reverse playback
            const bool hitRevPill = (clipX1 - clipX0 >= dp(132) &&
                event.y >= laneTopY && event.y <= laneTopY + dp(16) &&
                event.x >= clipX1 - pillW - dp(3) - bpmW - dp(2) - revW - dp(2) &&
                event.x <= clipX1 - pillW - dp(3) - bpmW - dp(4));
            if (hitRevPill) {
              const bool nextRev = !clip.reversed;
              if (!model_.engineConnected) {
                clip.reversed = nextRev;
              }
              model_.hintText = nextRev ? "Clip Reverse ON" : "Clip Reverse OFF";
              if (onSetClipDsp !is null) {
                onSetClipDsp(trk.index, clip.clipIndex, clip.gainDb, nextRev);
              }
              invalidate();
              return true;
            }
            // Click BPM auto-warp pill (left of WRP) or Shift-click WRP to run tempo detection + auto-warp
            const bool hitBpmPill = (clipX1 - clipX0 >= dp(96) &&
                event.y >= laneTopY && event.y <= laneTopY + dp(16) &&
                event.x >= clipX1 - pillW - dp(3) - bpmW - dp(2) && event.x <= clipX1 - pillW - dp(
                  5));
            const bool hitWrpPill = (clipX1 - clipX0 >= dp(58) &&
                event.y >= laneTopY && event.y <= laneTopY + dp(16) &&
                event.x >= clipX1 - pillW - dp(3) && event.x <= clipX1 - dp(3));
            if (hitBpmPill || (hitWrpPill && (event.flags & MouseFlag.Shift) != 0)) {
              model_.hintText = "Auto-Warp: detecting clip BPM & transients...";
              if (onAutoWarpClip !is null) {
                onAutoWarpClip(trk.index, clip.clipIndex, 2, true);
              }
              invalidate();
              return true;
            }
            if (hitWrpPill) {
              int nextMode;
              if ((event.flags & MouseFlag.Alt) != 0) {
                // Alt-click cycles all warp algorithms: OFF -> BTS -> TNL -> CPX -> RSP -> OFF
                static immutable int[5] CYCLE = [2, 0, 3, 4, 1];
                nextMode = (clip.warpMode >= 0 && clip.warpMode < 5) ? CYCLE[clip
                    .warpMode] : 2;
              } else {
                nextMode = (clip.warpMode == 0) ? 2 : 0; // OFF <-> BEATS_TRANSIENT
              }
              const double nextOrigBpm = (clip.originalBpm > 1.0) ? clip
                .originalBpm : (model_.bpm > 1.0 ? model_.bpm : 120.0);
              WarpMarkerState[] nextMarkers = clip.warpMarkers.dup;
              if (nextMode != 0 && nextMarkers.length == 0) {
                const double beatsLen = clip.durationSec * (nextOrigBpm / 60.0);
                nextMarkers = [
                  WarpMarkerState(0.0, 0.0),
                  WarpMarkerState(clip.durationSec * 44100.0, beatsLen > 0.25 ? beatsLen : 4.0)
                ];
              }
              if (!model_.engineConnected) {
                clip.warpMode = nextMode;
                clip.originalBpm = nextOrigBpm;
                clip.warpMarkers = nextMarkers;
              }
              model_.hintText = nextMode != 0 ? format("Warp ON (%.1f BPM sync)",
                  nextOrigBpm) : "Warp OFF";
              if (onSetClipWarp !is null) {
                onSetClipWarp(trk.index, clip.clipIndex, nextMode, nextOrigBpm,
                    clip.pitchSemitones, nextMarkers);
              }
              invalidate();
              return true;
            }
            if (clip.warpMode != 0 && clip.warpMarkers.length > 0 &&
                event.y > laneTopY + dp(14) && event.y < laneBotY) {
              const double secPerBeat = beatDurationSec(model_.bpm);
              int hitMarker = -1;
              int bestPx = dp(9);
              foreach (mi, const ref wm; clip.warpMarkers) {
                const int mx = secToPixelX(
                    clip.startTimeSec + wm.beatPos * secPerBeat,
                    effPxPerSec, arrRc.left, scrollSec);
                const int d = event.x > mx ? (event.x - mx) : (mx - event.x);
                if (d < bestPx) {
                  bestPx = d;
                  hitMarker = cast(int)mi;
                }
              }
              if (hitMarker >= 0) {
                dragMode_ = DragMode.WARP_MARKER;
                dragTrackArrIdx_ = cast(int)tIdx;
                dragClipArrIdx_ = hitArrIdx;
                dragOrigTrackIdx_ = trk.index;
                dragOrigClipIdx_ = clip.clipIndex;
                dragWarpMarkerIdx_ = hitMarker;
                invalidate();
                return true;
              }
            }
            // Corner fade-in / fade-out drag handles along top of audio clip body
            const int fadeBandTop = laneTopY + dp(14);
            const int fadeBandBot = laneTopY + dp(28);
            if (clipX1 - clipX0 >= dp(24) && event.y >= fadeBandTop && event.y <= fadeBandBot) {
              const int fiPx = cast(int)(clip.fadeInSec * effPxPerSec);
              const int foPx = cast(int)(clip.fadeOutSec * effPxPerSec);
              const int hInX = (clipX0 + fiPx < clipX0 + dp(4)) ? (clipX0 + dp(4)) : (
                  clipX0 + fiPx);
              const int hOutX = (clipX1 - foPx > clipX1 - dp(4)) ? (clipX1 - dp(4)) : (
                  clipX1 - foPx);
              const int dIn = event.x > hInX ? (event.x - hInX) : (hInX - event.x);
              const int dOut = event.x > hOutX ? (event.x - hOutX) : (hOutX - event
                  .x);
              if (dIn <= dp(9) && dIn <= dOut) {
                dragMode_ = DragMode.FADE_IN;
                dragTrackArrIdx_ = cast(int)tIdx;
                dragClipArrIdx_ = hitArrIdx;
                dragOrigTrackIdx_ = trk.index;
                dragOrigClipIdx_ = clip.clipIndex;
                invalidate();
                return true;
              }
              if (dOut <= dp(9)) {
                dragMode_ = DragMode.FADE_OUT;
                dragTrackArrIdx_ = cast(int)tIdx;
                dragClipArrIdx_ = hitArrIdx;
                dragOrigTrackIdx_ = trk.index;
                dragOrigClipIdx_ = clip.clipIndex;
                invalidate();
                return true;
              }
            }
          }

          // AUTOMATION clip header shape-stamp pills: [SIN] [PMP] [STT] [RSR]
          if (clip.kind == PlaylistClipKind.AUTOMATION &&
              event.button == MouseButton.Left &&
              event.y >= laneTopY && event.y <= laneTopY + dp(16)) {
            const int clipX0 = secToPixelX(clip.startTimeSec, effPxPerSec, arrRc
                .left, scrollSec);
            const int clipX1 = secToPixelX(clip.startTimeSec + clip.durationSec,
                effPxPerSec, arrRc.left, scrollSec);
            if (clipX1 - clipX0 >= dp(136)) {
              static immutable string[4] SHAPE_NAMES = [
                "Sine Wobble", "Sidechain Pump", "Stutter Hold", "Riser"
              ];
              const int pillW = dp(26);
              const int gap = dp(2);
              int rx = clipX1 - dp(3);
              for (int si = 3; si >= 0; --si) {
                const int px0 = rx - pillW;
                if (event.x >= px0 && event.x <= rx) {
                  clip.autoPoints = generateAutomationShapePoints(si, 4);
                  model_.hintText = format("Stamped %s onto '%s'", SHAPE_NAMES[si],
                      clip.name);
                  if (onAutomationPointsChanged !is null) {
                    onAutomationPointsChanged(trk.index, clip.clipIndex, clip
                        .autoPoints);
                  }
                  invalidate();
                  return true;
                }
                rx = px0 - gap;
              }
            }
          }

          if (clip.kind == PlaylistClipKind.AUTOMATION &&
              event.y > laneTopY + dp(14) &&
              event.x < secToPixelX(clip.startTimeSec + clip.durationSec,
                effPxPerSec, arrRc.left, scrollSec) - dp(8)) {
            const double nt = clip.durationSec > 0.0 ?
              (clickSec - clip.startTimeSec) / clip.durationSec : 0.0;
            float nv = 1.0f - cast(float)(event.y - (laneTopY + dp(14))) / cast(
                float)((laneBotY - (laneTopY + dp(14))) > dp(4) ? (laneBotY - (laneTopY + dp(
                14))) : dp(4));
            if (nv < 0.0f)
              nv = 0.0f;
            if (nv > 1.0f)
              nv = 1.0f;
            int ptHit = -1;
            double bestDist = 0.04;
            foreach (pi, const ref pt; clip.autoPoints) {
              const double d = pt.normTime > nt ? (pt.normTime - nt) : (nt - pt
                  .normTime);
              if (d < bestDist) {
                bestDist = d;
                ptHit = cast(int)pi;
              }
            }
            // Alt-click on an existing point toggles Hold (stepped) mode
            if (ptHit >= 0 && (event.flags & MouseFlag.Alt) != 0) {
              clip.autoPoints[ptHit].hold = !clip.autoPoints[ptHit].hold;
              model_.hintText = clip.autoPoints[ptHit].hold ?
                "Automation Point: Hold (Step)" : "Automation Point: Linear";
              if (onAutomationPointsChanged !is null) {
                onAutomationPointsChanged(trk.index, clip.clipIndex, clip
                    .autoPoints);
              }
              invalidate();
              return true;
            }
            if (ptHit < 0) {
              clip.autoPoints ~= AutomationPoint(nt, nv);
              import std.algorithm : sort;

              clip.autoPoints.sort!((a, b) => a.normTime < b.normTime);
              foreach (pi, const ref pt; clip.autoPoints) {
                if (pt.normTime == nt) {
                  ptHit = cast(int)pi;
                  break;
                }
              }
            } else {
              clip.autoPoints[ptHit].value = nv;
            }
            dragMode_ = DragMode.AUTO_POINT;
            dragTrackArrIdx_ = tIdx;
            dragClipArrIdx_ = hitArrIdx;
            dragOrigTrackIdx_ = trk.index;
            dragOrigClipIdx_ = clip.clipIndex;
            dragAutoPtIdx_ = ptHit;
            invalidate();
            return true;
          }

          // Shift+Drag clones the clip before moving it cleanly
          dragIsCopy_ = (event.flags & (MouseFlag.Shift | MouseFlag.Alt)) != 0;
          const int origTrackIdx = trk.index;
          const int origClipIdx = clip.clipIndex;
          const PlaylistClipKind origKind = clip.kind;
          const int origLaneIdx = clip.laneIndex;
          if (dragIsCopy_ && !model_.engineConnected) {
            TimelineClipState cloned = *clip;
            cloned.clipIndex = model_.nextClipIndex(*trk, cloned.kind, cloned
                .laneIndex);
            trk.clips ~= cloned;
            hitArrIdx = cast(int)trk.clips.length - 1;
            clip = &trk.clips[hitArrIdx];
          }

          // Check slip / select / right-edge resize / move
          if (model_.playlistTool == EditorTool.SLIP && clip.kind != PlaylistClipKind
              .AUTOMATION) {
            dragMode_ = DragMode.SLIP_CLIP;
            dragOffsetSec_ = clickSec;
            dragOrigTrimBeats_ = clip.trimStartBeats;
          } else if (model_.playlistTool == EditorTool.SELECT) {
            dragMode_ = DragMode.NONE;
            model_.selectedTrack = trk.index;
            model_.selectedClipIndex = clip.clipIndex;
            if (onSelectTrackClip !is null)
              onSelectTrackClip(trk.index, clip.clipIndex);
            invalidate();
            return true;
          } else {
            const int cx1 = secToPixelX(clip.startTimeSec + clip.durationSec,
                effPxPerSec, arrRc.left, scrollSec);
            if (!dragIsCopy_ && event.x >= cx1 - dp(8)) {
              dragMode_ = DragMode.RESIZE_CLIP;
            } else {
              dragMode_ = DragMode.MOVE_CLIP;
              dragOffsetSec_ = clickSec - clip.startTimeSec;
            }
          }
          dragTrackArrIdx_ = tIdx;
          dragClipArrIdx_ = hitArrIdx;
          dragOrigTrackIdx_ = origTrackIdx;
          dragOrigClipIdx_ = origClipIdx;
          dragOrigKind_ = origKind;
          dragOrigLaneIdx_ = origLaneIdx;
          dragStartSec_ = clip.startTimeSec;
          dragPreviewStartSec_ = clip.startTimeSec;
          dragPreviewDurSec_ = clip.durationSec;
          dragPreviewTrackIdx_ = trk.index;
          dragPreviewTrimBeats_ = clip.trimStartBeats;
          hasDragPreview_ = model_.engineConnected;
          dragAnchorX_ = event.x;
          dragAnchorY_ = event.y;
          dragMoved_ = false;
          model_.selectedTrack = trk.index;
          model_.selectedClipIndex = clip.clipIndex;
          if (onSelectTrackClip !is null)
            onSelectTrackClip(trk.index, clip.clipIndex);
          invalidate();
          return true;
        }

        if (event.button == MouseButton.Left && model_.playlistTool == EditorTool
            .SELECT) {
          dragMode_ = DragMode.SELECT_MARQUEE;
          dragAnchorX_ = event.x;
          dragAnchorY_ = event.y;
          marqueeRc_ = Rect(event.x, event.y, event.x, event.y);
          invalidate();
          return true;
        }

        // Empty lane click -> paint new clip from active Picker brush
        if (event.button == MouseButton.Left &&
            (model_.playlistTool == EditorTool.DRAW ||
              model_.playlistTool == EditorTool.PAINT)) {
          const double barSec = 4.0 * beatDurationSec(model_.bpm);
          const double startSec = (cast(long)(clickSec / barSec)) * barSec;
          if (onPaintClip !is null) {
            onPaintClip(trk.index, startSec);
          } else {
            TimelineClipState nc;
            nc.kind = model_.activePickerKind;
            nc.clipIndex = model_.nextClipIndex(*trk, nc.kind, nc.laneIndex);
            nc.patternIndex = model_.activePickerIndex;
            nc.startTimeSec = startSec;
            nc.durationSec = barSec * 2.0;
            nc.name = (nc.kind == PlaylistClipKind.PATTERN &&
                nc.patternIndex < cast(int)model_.patterns.length) ?
              model_.patterns[nc.patternIndex].name : "Clip";
            trk.clips ~= nc;
          }
          invalidate();
          return true;
        }
      }
      return true;
    }

    if (event.action == MouseAction.Move && dragMode_ != DragMode.NONE) {
      if (dragMode_ == DragMode.PLAYHEAD) {
        handleSeekAtX(event.x, arrRc);
        return true;
      }
      if (dragMode_ == DragMode.TEMPO_POINT && dragTempoIdx_ >= 0 &&
          dragTempoIdx_ < cast(int)model_.tempoEvents.length) {
        const double newBpm = yToTempoBpm(event.y, m.tempoLaneRc);
        model_.tempoEvents[dragTempoIdx_].bpm = newBpm;
        if (dragTempoIdx_ == 0 && !model_.engineConnected) {
          model_.bpm = newBpm;
        }
        model_.hintText = format("Tempo breakpoint: %.1f BPM", newBpm);
        invalidate();
        return true;
      }
      if (dragMode_ == DragMode.SELECT_MARQUEE) {
        const int mx0 = (dragAnchorX_ < event.x) ? dragAnchorX_ : event.x;
        const int mx1 = (dragAnchorX_ > event.x) ? dragAnchorX_ : event.x;
        const int my0 = (dragAnchorY_ < event.y) ? dragAnchorY_ : event.y;
        const int my1 = (dragAnchorY_ > event.y) ? dragAnchorY_ : event.y;
        marqueeRc_ = Rect(mx0, my0, mx1, my1);
        const PlaylistRow[] rows = buildPlaylistRows(model_);
        foreach (li, const ref row; rows) {
          const size_t tIdx = row.trackArrIdx;
          const int ly0 = lanesTop + cast(int)li * m.laneH;
          const int ly1 = ly0 + m.laneH;
          if (ly1 < my0 || ly0 > my1)
            continue;
          foreach (const ref c; model_.tracks[tIdx].clips) {
            if (!clipBelongsToPlaylistRow(c, row))
              continue;
            const int cx0 = secToPixelX(c.startTimeSec, effPxPerSec, arrRc.left, scrollSec);
            const int cx1 = secToPixelX(c.startTimeSec + c.durationSec,
                effPxPerSec, arrRc.left, scrollSec);
            if (cx1 >= mx0 && cx0 <= mx1) {
              model_.selectedTrack = model_.tracks[tIdx].index;
              model_.selectedClipIndex = c.clipIndex;
              break;
            }
          }
        }
        invalidate();
        return true;
      }
      if (dragTrackArrIdx_ >= 0 &&
          dragTrackArrIdx_ < cast(int)model_.tracks.length && dragClipArrIdx_ >= 0 &&
          dragClipArrIdx_ < cast(int)model_.tracks[dragTrackArrIdx_].clips.length) {
        const double curSec = pixelXToSec(event.x, effPxPerSec, arrRc.left, scrollSec);
        auto clip = &model_.tracks[dragTrackArrIdx_].clips[dragClipArrIdx_];
        if (dragMode_ == DragMode.MOVE_CLIP) {
          const int dx = event.x > dragAnchorX_ ? (event.x - dragAnchorX_) : (dragAnchorX_ - event
              .x);
          const int dy = event.y > dragAnchorY_ ? (event.y - dragAnchorY_) : (dragAnchorY_ - event
              .y);
          if (!dragMoved_ && dx < dp(4) && dy < dp(4) && !dragIsCopy_) {
            return true;
          }
          dragMoved_ = true;
          const double newStart = snapSec(curSec - dragOffsetSec_);
          if (model_.engineConnected) {
            hasDragPreview_ = true;
            dragPreviewStartSec_ = newStart;
            const PlaylistRow[] rows = buildPlaylistRows(model_);
            int hoverLane = (event.y - lanesTop) / m.laneH;
            if (hoverLane >= 0 && hoverLane < cast(int)rows.length &&
                !rows[hoverLane].isAutoRow &&
                clip.kind != PlaylistClipKind.AUTOMATION) {
              dragPreviewTrackIdx_ = model_.tracks[rows[hoverLane].trackArrIdx]
                .index;
            }
          } else {
            clip.startTimeSec = newStart;
            // Support vertical cross-track drag for non-automation clips
            const PlaylistRow[] rows = buildPlaylistRows(model_);
            int hoverLane = (event.y - lanesTop) / m.laneH;
            if (hoverLane >= 0 && hoverLane < cast(int)rows.length && !rows[hoverLane]
                .isAutoRow) {
              const int destArrIdx = cast(int)rows[hoverLane].trackArrIdx;
              if (destArrIdx != dragTrackArrIdx_ && clip.kind != PlaylistClipKind
                  .AUTOMATION) {
                TimelineClipState moved = *clip;
                auto srcClips = model_.tracks[dragTrackArrIdx_].clips;
                model_.tracks[dragTrackArrIdx_].clips = srcClips[0 ..
                  dragClipArrIdx_] ~ srcClips[dragClipArrIdx_ + 1 .. $];
                model_.resequenceTrackClips(model_.tracks[dragTrackArrIdx_]);
                moved.clipIndex = model_.nextClipIndex(
                    model_.tracks[destArrIdx], moved.kind, moved.laneIndex);
                model_.tracks[destArrIdx].clips ~= moved;
                dragTrackArrIdx_ = destArrIdx;
                dragClipArrIdx_ = cast(int)model_.tracks[destArrIdx].clips.length - 1;
              }
            }
          }
        } else if (dragMode_ == DragMode.RESIZE_CLIP) {
          const double minDur = beatDurationSec(model_.bpm) * 0.5;
          double newDur = snapSec(curSec) - clip.startTimeSec;
          if (newDur < minDur)
            newDur = minDur;
          if (model_.engineConnected) {
            hasDragPreview_ = true;
            dragPreviewDurSec_ = newDur;
          } else {
            clip.durationSec = newDur;
          }
        } else if (dragMode_ == DragMode.SLIP_CLIP) {
          const double bps = (model_.bpm > 0.0 ? model_.bpm : 140.0) / 60.0;
          const float deltaBeats = cast(float)((dragOffsetSec_ - curSec) * bps);
          float newTrim = dragOrigTrimBeats_ + deltaBeats;
          if (newTrim < 0.0f)
            newTrim = 0.0f;
          if (model_.engineConnected) {
            hasDragPreview_ = true;
            dragPreviewTrimBeats_ = newTrim;
          } else {
            clip.trimStartBeats = newTrim;
          }
          model_.hintText = format("Slip '%s': trim %.2f beats", clip.name, newTrim);
        } else if (dragMode_ == DragMode.AUTO_POINT && dragAutoPtIdx_ >= 0 &&
            dragAutoPtIdx_ < cast(int)clip.autoPoints.length) {
          const PlaylistRow[] rows = buildPlaylistRows(model_);
          int laneIdx = 0;
          foreach (li, const ref row; rows) {
            if (cast(int)row.trackArrIdx == dragTrackArrIdx_ &&
                clipBelongsToPlaylistRow(*clip, row)) {
              laneIdx = cast(int)li;
              break;
            }
          }
          const int laneTopY = lanesTop + laneIdx * m.laneH + dp(16);
          const int laneBotY = lanesTop + (laneIdx + 1) * m.laneH - dp(2);
          float nv = 1.0f - cast(float)(event.y - laneTopY) / cast(float)(
              (laneBotY - laneTopY) > dp(4) ? (laneBotY - laneTopY) : dp(4));
          if (nv < 0.0f)
            nv = 0.0f;
          if (nv > 1.0f)
            nv = 1.0f;
          double nt = clip.durationSec > 0.0 ? (curSec - clip.startTimeSec) / clip
            .durationSec : 0.0;
          if (nt < 0.0)
            nt = 0.0;
          if (nt > 1.0)
            nt = 1.0;
          clip.autoPoints[dragAutoPtIdx_].normTime = nt;
          clip.autoPoints[dragAutoPtIdx_].value = nv;
        } else if (dragMode_ == DragMode.WARP_MARKER && dragWarpMarkerIdx_ >= 0 &&
            dragWarpMarkerIdx_ < cast(int)clip.warpMarkers.length) {
          const double bps = (model_.bpm > 0.0 ? model_.bpm : 120.0) / 60.0;
          double newBeat = (curSec - clip.startTimeSec) * bps;
          if (newBeat < 0.0)
            newBeat = 0.0;
          if (dragWarpMarkerIdx_ > 0) {
            const double minBeat = clip.warpMarkers[dragWarpMarkerIdx_ - 1]
              .beatPos + 0.0625;
            if (newBeat < minBeat)
              newBeat = minBeat;
          }
          if (dragWarpMarkerIdx_ + 1 < cast(int)clip.warpMarkers.length) {
            const double maxBeat = clip.warpMarkers[dragWarpMarkerIdx_ + 1]
              .beatPos - 0.0625;
            if (newBeat > maxBeat)
              newBeat = maxBeat;
          }
          clip.warpMarkers[dragWarpMarkerIdx_].beatPos = newBeat;
          model_.hintText = format("Warp Marker %d: %.2f beats", dragWarpMarkerIdx_,
              newBeat);
        } else if (dragMode_ == DragMode.FADE_IN) {
          double fi = curSec - clip.startTimeSec;
          if (fi < 0.0)
            fi = 0.0;
          const double maxFi = clip.durationSec > clip.fadeOutSec ?
            (clip.durationSec - clip.fadeOutSec) : (clip.durationSec * 0.5);
          if (fi > maxFi)
            fi = maxFi;
          clip.fadeInSec = fi;
          model_.hintText = format("Fade In: %.0f ms", fi * 1000.0);
        } else if (dragMode_ == DragMode.FADE_OUT) {
          double fo = (clip.startTimeSec + clip.durationSec) - curSec;
          if (fo < 0.0)
            fo = 0.0;
          const double maxFo = clip.durationSec > clip.fadeInSec ?
            (clip.durationSec - clip.fadeInSec) : (clip.durationSec * 0.5);
          if (fo > maxFo)
            fo = maxFo;
          clip.fadeOutSec = fo;
          model_.hintText = format("Fade Out: %.0f ms", fo * 1000.0);
        }
        invalidate();
      }
      return true;
    }

    if ((event.action == MouseAction.ButtonUp ||
        event.action == MouseAction.Cancel) && dragMode_ != DragMode.NONE) {
      if (dragMode_ == DragMode.TEMPO_POINT) {
        if (event.action == MouseAction.ButtonUp && onTempoMapChanged !is null) {
          onTempoMapChanged(model_.tempoEvents, model_.timeSigEvents);
        }
        dragMode_ = DragMode.NONE;
        dragTempoIdx_ = -1;
        invalidate();
        return true;
      }
      if (event.action == MouseAction.ButtonUp && dragTrackArrIdx_ >= 0 &&
          dragTrackArrIdx_ < cast(int)model_.tracks.length &&
          dragClipArrIdx_ >= 0 && dragClipArrIdx_ < cast(
            int)model_.tracks[dragTrackArrIdx_].clips.length) {
        const auto destTrack = &model_.tracks[dragTrackArrIdx_];
        const auto finClip = &destTrack.clips[dragClipArrIdx_];
        const double finalStartSec = hasDragPreview_ ? dragPreviewStartSec_ : finClip
          .startTimeSec;
        const double finalDurSec = hasDragPreview_ ? dragPreviewDurSec_ : finClip
          .durationSec;
        const int finalDestTrackIdx = (hasDragPreview_ && dragPreviewTrackIdx_ >= 0) ? dragPreviewTrackIdx_ : destTrack
          .index;
        const float finalTrimBeats = hasDragPreview_ ? dragPreviewTrimBeats_
          : finClip.trimStartBeats;
        if (dragMode_ == DragMode.MOVE_CLIP) {
          if (!dragMoved_ && !dragIsCopy_) {
            dragMode_ = DragMode.NONE;
            dragTrackArrIdx_ = -1;
            dragClipArrIdx_ = -1;
            hasDragPreview_ = false;
            return true;
          }
          if (dragIsCopy_) {
            if (onCopyClip !is null) {
              onCopyClip(dragOrigTrackIdx_, dragOrigClipIdx_, finalStartSec, finalDestTrackIdx);
            }
          } else {
            if (onMoveTypedClip !is null) {
              onMoveTypedClip(dragOrigTrackIdx_, dragOrigClipIdx_,
                  finalStartSec,
                  finalDestTrackIdx, dragOrigKind_, dragOrigLaneIdx_);
            }
            if (onMoveClip !is null) {
              onMoveClip(dragOrigTrackIdx_, dragOrigClipIdx_, finalStartSec, finalDestTrackIdx);
            }
          }
        } else if (dragMode_ == DragMode.RESIZE_CLIP) {
          if (onResizeTypedClip !is null) {
            onResizeTypedClip(destTrack.index, finClip.clipIndex, finalDurSec,
                finClip.kind, finClip.laneIndex);
          }
          if (onResizeClip !is null) {
            onResizeClip(destTrack.index, finClip.clipIndex, finalDurSec);
          }
        } else if (dragMode_ == DragMode.SLIP_CLIP) {
          if (onSlipClip !is null) {
            onSlipClip(destTrack.index, finClip.clipIndex, finalDurSec, finalTrimBeats);
          }
        } else if (dragMode_ == DragMode.AUTO_POINT) {
          if (onAutomationPointsChanged !is null) {
            onAutomationPointsChanged(destTrack.index, finClip.clipIndex, finClip
                .autoPoints);
          }
        } else if (dragMode_ == DragMode.WARP_MARKER) {
          if (onSetClipWarp !is null) {
            onSetClipWarp(destTrack.index, finClip.clipIndex, finClip.warpMode,
                finClip.originalBpm, finClip.pitchSemitones, finClip.warpMarkers);
          }
        } else if (dragMode_ == DragMode.FADE_IN || dragMode_ == DragMode
            .FADE_OUT) {
          if (onSetClipFade !is null) {
            onSetClipFade(destTrack.index, finClip.clipIndex,
                cast(float)finClip.fadeInSec,
                cast(float)finClip.fadeOutSec, finClip.fadeCurve);
          }
        }
      }
      dragMode_ = DragMode.NONE;
      dragTrackArrIdx_ = -1;
      dragClipArrIdx_ = -1;
      dragOrigTrackIdx_ = -1;
      dragOrigClipIdx_ = -1;
      dragOrigKind_ = PlaylistClipKind.PATTERN;
      dragOrigLaneIdx_ = 0;
      dragAutoPtIdx_ = -1;
      dragIsCopy_ = false;
      hasDragPreview_ = false;
      dragPreviewTrackIdx_ = -1;
      marqueeRc_ = Rect.init;
      invalidate();
      return true;
    }

    return super.onMouseEvent(event);
  }

  override bool onKeyEvent(KeyEvent event) {
    if (model_ && event.action == KeyAction.KeyDown &&
        (event.keyCode == KeyCode.DEL || event.keyCode == KeyCode.BACK)) {
      foreach (ref trk; model_.tracks) {
        if (trk.index != model_.selectedTrack)
          continue;
        foreach (ci, const ref cl; trk.clips) {
          if (cl.clipIndex == model_.selectedClipIndex) {
            const PlaylistClipKind kind = cl.kind;
            const int laneId = cl.laneIndex;
            const int cid = cl.clipIndex;
            if (!model_.engineConnected) {
              trk.clips = trk.clips[0 .. ci] ~ trk.clips[ci + 1 .. $];
              model_.resequenceTrackClips(trk);
            }
            if (onDeleteTypedClip !is null)
              onDeleteTypedClip(trk.index, cid, kind, laneId);
            if (onDeleteClip !is null)
              onDeleteClip(trk.index, cid);
            invalidate();
            return true;
          }
        }
      }
    }
    return super.onKeyEvent(event);
  }

  override void onDraw(DrawBuf buf) {
    if (visibility != Visibility.Visible)
      return;
    drawTimelineCanvas(buf, _pos, model_, effectivePxPerSec(), scrollSec,
        safeWidgetFont(this),
        dragMode_ == DragMode.SELECT_MARQUEE ? marqueeRc_ : Rect.init);
  }
}

unittest {
  import dlangui.graphics.drawbuf : ColorDrawBuf;
  import dlangui.widgets.styles : currentTheme, createDefaultTheme;

  assert(secToPixelX(0.0, 40.0, 136) == 136);
  assert(secToPixelX(2.5, 40.0, 136) == 236);
  assert(pixelXToSec(236, 40.0, 136) == 2.5);
  assert(pixelXToSec(10, 40.0, 136) == 0.0);
  assert(beatDurationSec(120.0) == 0.5);

  TransportModel model;
  model.initDefaultTemplate();
  model.playheadPosSec = 1.0;

  auto buf = new ColorDrawBuf(900, 360);
  drawTimelineCanvas(buf, Rect(0, 0, 900, 360), &model, 52.0, 0.0);

  const pal = model.palette();
  // arrRc.left = PICKER_W(136) + HEADER_W(132) = 268
  const int phX = secToPixelX(1.0, 52.0, PICKER_W + HEADER_W);
  assert(buf.scanLine(TOOLBAR_H + 12)[phX] == pal.accentOrange,
      "Expected FL Studio orange playhead line in Playlist ruler");

  // Regression 1: Bright clip color 0x00FF8F2D must not overflow into alpha byte (0x01...)
  model.tracks[1].clips[0].color = 0x00FF8F2D;
  drawTimelineCanvas(buf, Rect(0, 0, 900, 360), &model, 52.0, 0.0);
  const int clipHdrY = TOOLBAR_H + RULER_H + 6;
  const uint hdrPx = buf.scanLine(clipHdrY)[PICKER_W + HEADER_W + 10];
  assert((hdrPx >> 24) == 0,
      "Expected opaque clip header pixel (alpha == 0 in dlangui), no overflow");

  // Regression 2: Sparse tracks (e.g. after clear_project + ensureTrackIndex(3)) render & click on lane 0 without OOB
  model.tracks.length = 0;
  const idx3 = model.ensureTrackIndex(3);
  model.tracks[idx3].name = "Lead";
  TimelineClipState sparseClip;
  sparseClip.clipIndex = 0;
  sparseClip.name = "SparsePat";
  sparseClip.color = pal.clipPattern;
  sparseClip.startTimeSec = 0.0;
  sparseClip.durationSec = 4.0;
  model.tracks[idx3].clips ~= sparseClip;
  drawTimelineCanvas(buf, Rect(0, 0, 900, 360), &model, 52.0, 0.0);
  const uint sparsePx = buf.scanLine(TOOLBAR_H + RULER_H + 25)[PICKER_W + HEADER_W + 80];
  assert(sparsePx != pal.bgWindow, "Expected sparse track 3 clip to render on lane 0");
  // Beat 3 grid line at beat3X (~66..78px, clear of text & playhead) shines through translucent clip body
  const int beat3X = secToPixelX(3.0 * beatDurationSec(model.bpm), 52.0, PICKER_W + HEADER_W);
  const uint gridThroughBody = buf.scanLine(TOOLBAR_H + RULER_H + 25)[beat3X];
  assert(gridThroughBody != sparsePx,
      "Expected beat grid line to remain visible through translucent clip body");
  // Meanwhile opaque clip header completely covers underlying grid lines for legible text
  const uint hdrOverBg = buf.scanLine(TOOLBAR_H + RULER_H + 6)[PICKER_W + HEADER_W + 80];
  const uint hdrOverGrid = buf.scanLine(TOOLBAR_H + RULER_H + 6)[beat3X];
  assert(hdrOverBg == hdrOverGrid && (hdrOverBg >> 24) == 0,
      "Expected clip header bar to stay opaque across grid lines");

  // Widget interaction: SLICE creates unique clipIndex, ZOOM zooms, Cancel ends drag
  import gui_d.theme : destroyWidgetTree;

  if (currentTheme is null)
    currentTheme = createDefaultTheme();
  auto tl = new TimelineCanvasWidget("tl", &model);
  scope (exit)
    destroyWidgetTree(tl);
  tl.measure(900, 360);
  tl.layout(Rect(0, 0, 900, 360));
  model.playlistTool = EditorTool.SLICE;
  const int sliceX = secToPixelX(2.0, tl.pixelsPerSec, PICKER_W + HEADER_W);
  const int lane0Y = TOOLBAR_H + RULER_H + 20;
  tl.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, cast(short)sliceX, cast(short)lane0Y));
  assert(model.tracks[idx3].clips.length == 2, "Expected SLICE tool to split clip into two");
  assert(model.tracks[idx3].clips[0].clipIndex != model.tracks[idx3].clips[1]
      .clipIndex, "Expected sliced halves to have distinct clipIndex");

  const double prevZoom = tl.pixelsPerSec;
  model.playlistTool = EditorTool.ZOOM;
  tl.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, cast(short)sliceX, cast(short)lane0Y));
  assert(tl.pixelsPerSec > prevZoom, "Expected EditorTool.ZOOM click to zoom in");

  // Phase 3: Track M/S, Clip MUTE, Double-click, and Move fire backend callbacks
  int muteTrk = -1;
  bool muteState = false;
  tl.onTrackMuteToggle = (int t, bool m) { muteTrk = t; muteState = m; };
  tl.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, cast(short)(PICKER_W + HEADER_W - 22), cast(short)(TOOLBAR_H + RULER_H + 14)));
  assert(muteTrk == 3 && muteState, "Expected Track M button click to fire onTrackMuteToggle");

  int dblTrk = -1;
  int dblClip = -1;
  tl.onDoubleClickClip = (int t, int c, int p, PlaylistClipKind k) {
    dblTrk = t;
    dblClip = c;
  };
  model.playlistTool = EditorTool.DRAW;
  const short dcX = cast(short)(PICKER_W + HEADER_W + 10);
  const short dcY = cast(short)lane0Y;
  auto dblEv = new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, dcX, dcY);
  dblEv.lbutton.down(dcX, dcY, MouseFlag.LButton);
  dblEv.lbutton.up(dcX, dcY, 0);
  dblEv.lbutton.down(dcX, dcY, MouseFlag.LButton);
  assert(dblEv.doubleClick);
  tl.onMouseEvent(dblEv);
  assert(dblTrk == 3 && dblClip == 0, "Expected double-click on clip to fire onDoubleClickClip");

  int mutedClipIdx = -1;
  bool clipMuted = false;
  tl.onMuteClip = (int t, int c, bool m) { mutedClipIdx = c; clipMuted = m; };
  model.playlistTool = EditorTool.MUTE;
  tl.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, cast(short)(PICKER_W + HEADER_W + 10), cast(short)lane0Y));
  assert(mutedClipIdx == 0 && clipMuted,
      "Expected MUTE tool click to toggle clip muted and fire onMuteClip");

  // Regression: Deleting clip 0 when [clip0, clip1] exist must resequence remaining clip to clipIndex=0
  // so subsequent operations match backend vector index 0.
  int deletedId = -1;
  tl.onDeleteClip = (int t, int c) { deletedId = c; };
  model.playlistTool = EditorTool.DELETE;
  tl.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, cast(short)(PICKER_W + HEADER_W + 10), cast(short)lane0Y));
  assert(deletedId == 0);
  assert(model.tracks[idx3].clips.length == 1);
  assert(model.tracks[idx3].clips[0].clipIndex == 0,
      "Expected remaining clipIndex to resequence to 0 after deleting clip 0");

  // Regression 3 (P2): SLIP drag shifts trimStartBeats and emits onSlipClip
  float slippedTrim = -1.0f;
  tl.onSlipClip = (int t, int c, double d, float trim) { slippedTrim = trim; };
  model.playlistTool = EditorTool.SLIP;
  model.tracks[idx3].clips[0].startTimeSec = 0.0;
  model.tracks[idx3].clips[0].durationSec = 4.0;
  model.tracks[idx3].clips[0].trimStartBeats = 0.0f;
  const short slipStartX = cast(short)secToPixelX(2.0, tl.pixelsPerSec, PICKER_W + HEADER_W);
  const short slipEndX = cast(short)secToPixelX(1.0, tl.pixelsPerSec, PICKER_W + HEADER_W);
  tl.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, slipStartX, cast(short)lane0Y));
  tl.onMouseEvent(new MouseEvent(MouseAction.Move, MouseButton.None,
      MouseFlag.LButton, slipEndX, cast(short)lane0Y));
  tl.onMouseEvent(new MouseEvent(MouseAction.ButtonUp, MouseButton.Left, 0,
      slipEndX, cast(short)lane0Y));
  assert(model.tracks[idx3].clips[0].trimStartBeats > 0.5f && slippedTrim > 0.5f,
      "Expected SLIP drag left to advance trimStartBeats and emit onSlipClip");

  // Regression 4 (P2): SELECT tool selects clip and KeyCode.DEL deletes it
  model.playlistTool = EditorTool.SELECT;
  tl.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
      MouseFlag.LButton, cast(short)(PICKER_W + HEADER_W + 10), cast(short)lane0Y));
  assert(model.selectedTrack == 3 && model.selectedClipIndex == 0);
  deletedId = -1;
  tl.onKeyEvent(new KeyEvent(KeyAction.KeyDown, KeyCode.DEL, 0));
  assert(deletedId == 0 && model.tracks[idx3].clips.length == 0,
      "Expected KeyCode.DEL after SELECT to delete selected Playlist clip");

  // Regression 5: Empty Pattern & empty MIDI clips draw zero phantom note bars
  model.patterns ~= PatternState(9, "Empty Pat 10", pal.clipPattern, 16);
  model.selectedPatternIndex = 0;
  TimelineClipState emptyPatClip;
  emptyPatClip.clipIndex = 0;
  emptyPatClip.kind = PlaylistClipKind.PATTERN;
  emptyPatClip.patternIndex = 9;
  emptyPatClip.name = "Empty Pat 10";
  emptyPatClip.startTimeSec = 0.0;
  emptyPatClip.durationSec = 2.0;
  ClipPreviewBar[] emptyPatBars;
  collectPatternPreviewBars(&model, emptyPatClip, emptyPatBars);
  assert(emptyPatBars.length == 0, "Expected empty Pattern clip to produce zero preview bars");

  TimelineClipState emptyMidiClip;
  emptyMidiClip.clipIndex = 1;
  emptyMidiClip.kind = PlaylistClipKind.MIDI;
  emptyMidiClip.name = "Empty MIDI";
  emptyMidiClip.startTimeSec = 0.0;
  emptyMidiClip.durationSec = 2.0;
  ClipPreviewBar[] emptyMidiBars;
  collectMidiWaveformPreviewBars(emptyMidiClip, emptyMidiBars);
  assert(emptyMidiBars.length == 0, "Expected empty MIDI clip to produce zero preview bars");

  // Populated pattern clip produces preview bars matching its actual steps/notes
  TimelineClipState pat0Clip;
  pat0Clip.kind = PlaylistClipKind.PATTERN;
  pat0Clip.patternIndex = 0;
  pat0Clip.durationSec = 2.0;
  ClipPreviewBar[] pat0Bars;
  collectPatternPreviewBars(&model, pat0Clip, pat0Bars);
  assert(pat0Bars.length > 0, "Expected Pattern 0 with active steps to produce preview bars");

  // Phase 1 SSOT: when engineConnected=true, drag & delete emit intents without mutating TransportModel
  {
    TransportModel connModel;
    connModel.initDefaultTemplate();
    connModel.engineConnected = true;
    connModel.playlistTool = EditorTool.DRAW;
    auto connTl = new TimelineCanvasWidget("conn_tl", &connModel);
    connTl.layout(Rect(0, 0, 1000, 500));
    const size_t t1 = connModel.ensureTrackIndex(1);
    const double origStart = connModel.tracks[t1].clips[0].startTimeSec;
    const size_t origCount = connModel.tracks[t1].clips.length;
    double movedToSec = -1.0;
    int delClipIdx = -1;
    connTl.onMoveTypedClip = (int srcT, int cIdx, double ns, int dstT, PlaylistClipKind k,
        int ln) { movedToSec = ns; };
    connTl.onDeleteTypedClip = (int trkI, int cIdx, PlaylistClipKind k, int ln) {
      delClipIdx = cIdx;
    };
    const int cLane0Y = TOOLBAR_H + RULER_H + LANE_H / 2;
    const short x0 = cast(short)secToPixelX(0.5, connTl.pixelsPerSec, PICKER_W + HEADER_W);
    const short x1 = cast(short)secToPixelX(2.5, connTl.pixelsPerSec, PICKER_W + HEADER_W);
    connTl.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
        MouseFlag.LButton, x0, cast(short)cLane0Y));
    connTl.onMouseEvent(new MouseEvent(MouseAction.Move, MouseButton.None,
        MouseFlag.LButton, x1, cast(short)cLane0Y));
    // During drag, TransportModel must remain untouched
    assert(connModel.tracks[t1].clips[0].startTimeSec == origStart, "Expected connected-mode drag preview to stay inside widget, not mutate TransportModel");
    connTl.onMouseEvent(new MouseEvent(MouseAction.ButtonUp, MouseButton.Left,
        0, x1, cast(short)cLane0Y));
    assert(movedToSec > origStart, "Expected ButtonUp to emit onMoveTypedClip with ephemeral drag preview position");
    assert(connModel.tracks[t1].clips[0].startTimeSec == origStart,
        "Expected TransportModel to wait for Engine StateSync after ButtonUp");

    // Right-click delete emits intent without mutating clips array locally
    connTl.onMouseEvent(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Right, MouseFlag.RButton, x0, cast(short)cLane0Y));
    assert(delClipIdx == 0 && connModel.tracks[t1].clips.length == origCount, "Expected connected-mode delete to emit intent without mutating TransportModel clips");
  }

  // Phase 4: Audio clip Warp tempo-sync toggle and interactive Warp Marker dragging
  {
    TransportModel warpModel;
    warpModel.bpm = 120.0;
    warpModel.initDefaultTemplate();
    warpModel.engineConnected = false;
    warpModel.playlistTool = EditorTool.DRAW;
    const size_t t1 = warpModel.ensureTrackIndex(1);
    warpModel.tracks[t1].clips = null;
    TimelineClipState audClip;
    audClip.clipIndex = 0;
    audClip.kind = PlaylistClipKind.AUDIO;
    audClip.name = "Loop.wav";
    audClip.startTimeSec = 0.0;
    audClip.durationSec = 4.0;
    audClip.waveform = [0.2f, 0.8f, 0.4f, 0.9f];
    warpModel.tracks[t1].clips ~= audClip;

    auto warpTl = new TimelineCanvasWidget("warp_tl", &warpModel);
    warpTl.layout(Rect(0, 0, 1000, 500));

    int cbMode = -1;
    double cbMarker1Beat = -1.0;
    int autoWarpCalled = 0;
    warpTl.onSetClipWarp = (int trkIdx, int clipIdx, int mode, double origBpm,
        float pitchSemi, const(WarpMarkerState)[] mks) {
      cbMode = mode;
      if (mks.length >= 2)
        cbMarker1Beat = mks[1].beatPos;
    };
    warpTl.onAutoWarpClip = (int trkIdx, int clipIdx, int mode, bool snap) {
      if (trkIdx == 1 && clipIdx == 0 && mode == 2 && snap)
        autoWarpCalled++;
    };

    const int lane0Top = TOOLBAR_H + RULER_H + 2;
    const int clipX1 = secToPixelX(4.0, warpTl.pixelsPerSec, PICKER_W + HEADER_W);
    // 0. Click BPM auto-warp pill just left of WRP badge
    const short bpmPillX = cast(short)(clipX1 - 34 - 3 - 16);
    const short pillY = cast(short)(lane0Top + 7);
    warpTl.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
        MouseFlag.LButton, bpmPillX, pillY));
    assert(autoWarpCalled == 1, "Expected BPM pill click to invoke onAutoWarpClip");
    // 1. Click WARP badge on right side of audio clip header
    const short pillX = cast(short)(clipX1 - 16);
    warpTl.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
        MouseFlag.LButton, pillX, pillY));
    assert(warpModel.tracks[t1].clips[0].warpMode == 2,
        "Expected WARP badge click to enable BEATS_TRANSIENT warp");
    assert(cbMode == 2, "Expected onSetClipWarp callback on WARP badge toggle");
    assert(warpModel.tracks[t1].clips[0].warpMarkers.length == 2,
        "Expected default warp markers seeded");

    // 2. Drag the second warp marker horizontally to beat 6.0 (3.0 sec at 120 BPM)
    const double origBeat1 = warpModel.tracks[t1].clips[0].warpMarkers[1].beatPos;
    const short mkStartX = cast(short)secToPixelX(origBeat1 * 0.5,
        warpTl.pixelsPerSec, PICKER_W + HEADER_W);
    const short mkEndX = cast(short)secToPixelX(3.0, warpTl.pixelsPerSec, PICKER_W + HEADER_W);
    const short bodyY = cast(short)(lane0Top + 24);
    warpTl.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
        MouseFlag.LButton, mkStartX, bodyY));
    warpTl.onMouseEvent(new MouseEvent(MouseAction.Move, MouseButton.None,
        MouseFlag.LButton, mkEndX, bodyY));
    warpTl.onMouseEvent(new MouseEvent(MouseAction.ButtonUp, MouseButton.Left, 0, mkEndX,
        bodyY));
    assert(cbMarker1Beat > 5.5 && cbMarker1Beat < 6.5,
        "Expected dragged warp marker to move near beat 6.0");

    // 3. Phase C: Fade-In handle drag & REV pill toggle
    warpModel.tracks[t1].clips[0].warpMode = 0;
    float cbFadeIn = -1.0f;
    bool cbRev = false;
    warpTl.onSetClipFade = (int trkIdx, int clipIdx, float fi, float fo, int curve) {
      cbFadeIn = fi;
    };
    warpTl.onSetClipDsp = (int trkIdx, int clipIdx, float gainDb, bool rev) {
      cbRev = rev;
    };
    const int clipX0 = secToPixelX(0.0, warpTl.pixelsPerSec, PICKER_W + HEADER_W);
    const short fadeStartX = cast(short)(clipX0 + 4);
    const short fadeEndX = cast(short)secToPixelX(1.0, warpTl.pixelsPerSec, PICKER_W + HEADER_W);
    const short fadeY = cast(short)(lane0Top + 18);
    warpTl.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
        MouseFlag.LButton, fadeStartX, fadeY));
    warpTl.onMouseEvent(new MouseEvent(MouseAction.Move, MouseButton.None,
        MouseFlag.LButton, fadeEndX, fadeY));
    warpTl.onMouseEvent(new MouseEvent(MouseAction.ButtonUp, MouseButton.Left, 0, fadeEndX,
        fadeY));
    assert(cbFadeIn > 0.8f && cbFadeIn < 1.2f, "Expected fade-in handle drag to emit ~1.0s fade");

    // Click REV pill (left of BPM pill)
    const short revPillX = cast(short)(clipX1 - 34 - 3 - 34 - 2 - 15);
    warpTl.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
        MouseFlag.LButton, revPillX, pillY));
    assert(cbRev && warpModel.tracks[t1].clips[0].reversed,
        "Expected REV pill click to toggle clip reverse");
  }

  // Phase 6: Frozen tracks sync from StateSync, render dimmed, and block clip edits
  {
    import gui_d.ipc_client : makeExportStemsRequest, makeFreezeTrackRequest,
      makeUnfreezeTrackRequest;
    import pb.core : PbFreezeState = FreezeState, PbTrack = Track;
    import pb.notifications : StateDiff, StateSync, TrackDiff;

    TransportModel frzModel;
    frzModel.bpm = 120.0;
    frzModel.initDefaultTemplate();
    frzModel.engineConnected = false;
    frzModel.playlistTool = EditorTool.DRAW;
    const size_t t1 = frzModel.ensureTrackIndex(1);
    frzModel.tracks[t1].clips = null;
    TimelineClipState c0;
    c0.clipIndex = 0;
    c0.kind = PlaylistClipKind.PATTERN;
    c0.name = "Lead Pat";
    c0.startTimeSec = 0.0;
    c0.durationSec = 4.0;
    frzModel.tracks[t1].clips ~= c0;

    // 1. Apply StateSync marking track 1 frozen
    StateSync ss;
    ss.revision = 1;
    ss.is_full_snapshot = false;
    StateDiff diff;
    TrackDiff td;
    td.track_index = 1;
    PbTrack pbT;
    pbT.track_index = 1;
    pbT.name = "Lead";
    PbFreezeState pfs;
    pfs.is_frozen = true;
    pfs.frozen_wav_path = "/tmp/.hibiki_cache/freeze_track_1_rev1.wav";
    pfs.frozen_revision = 1;
    pbT.freeze_state = pfs;
    td.track = pbT;
    diff.track_diffs ~= td;
    ss.diff = diff;
    frzModel.applyStateSync(ss);

    assert(frzModel.tracks[t1].isFrozen, "Expected StateSync to mark track 1 frozen");
    assert(frzModel.tracks[t1].frozenWavPath ==
        "/tmp/.hibiki_cache/freeze_track_1_rev1.wav",
        "Expected StateSync to sync frozenWavPath");
    // Re-add clip so we can verify clip editing is blocked while frozen
    frzModel.tracks[t1].clips ~= c0;

    auto frzTl = new TimelineCanvasWidget("frz_tl", &frzModel);
    frzTl.layout(Rect(0, 0, 1000, 500));

    bool deleted = false;
    bool moved = false;
    frzTl.onDeleteClip = (int t, int c) { deleted = true; };
    frzTl.onMoveTypedClip = (int s, int c, double ns, int d, PlaylistClipKind k, int ln) {
      moved = true;
    };

    const int fLane0Y = TOOLBAR_H + RULER_H + LANE_H / 2;
    const short x0 = cast(short)secToPixelX(0.5, frzTl.pixelsPerSec, PICKER_W + HEADER_W);
    const short x1 = cast(short)secToPixelX(2.5, frzTl.pixelsPerSec, PICKER_W + HEADER_W);

    // Attempt right-click delete on frozen track -> blocked!
    frzTl.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Right,
        MouseFlag.RButton, x0, cast(short)fLane0Y));
    assert(!deleted && frzModel.tracks[t1].clips.length == 1,
        "Expected frozen track to block clip deletion");

    // Attempt drag move on frozen track -> blocked!
    frzTl.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
        MouseFlag.LButton, x0, cast(short)fLane0Y));
    frzTl.onMouseEvent(new MouseEvent(MouseAction.Move, MouseButton.None,
        MouseFlag.LButton, x1, cast(short)fLane0Y));
    frzTl.onMouseEvent(new MouseEvent(MouseAction.ButtonUp, MouseButton.Left, 0,
        x1, cast(short)fLane0Y));
    assert(!moved && frzModel.tracks[t1].clips[0].startTimeSec == 0.0,
        "Expected frozen track to block clip drag/move");

    // Draw frozen track canvas cleanly
    auto fbuf = new ColorDrawBuf(800, 400);
    drawTimelineCanvas(fbuf, Rect(0, 0, 800, 400), &frzModel);

    // 2. Unfreeze via StateSync -> clip edits re-enabled!
    StateSync ss2;
    ss2.revision = 2;
    ss2.is_full_snapshot = false;
    StateDiff diff2;
    TrackDiff td2;
    td2.track_index = 1;
    PbTrack pbT2;
    pbT2.track_index = 1;
    pbT2.name = "Lead";
    PbFreezeState pfs2;
    pfs2.is_frozen = false;
    pbT2.freeze_state = pfs2;
    td2.track = pbT2;
    diff2.track_diffs ~= td2;
    ss2.diff = diff2;
    frzModel.applyStateSync(ss2);
    assert(!frzModel.tracks[t1].isFrozen, "Expected StateSync to unfreeze track 1");
    frzModel.tracks[t1].clips ~= c0;
    frzTl.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Right,
        MouseFlag.RButton, x0, cast(short)fLane0Y));
    assert(deleted && frzModel.tracks[t1].clips.length == 0,
        "Expected unfrozen track to allow clip deletion again");

    // 3. Verify IPC request builders
    auto freq = makeFreezeTrackRequest(1, 0.5f, "/tmp/cache");
    assert(freq.track.hasValue && freq.track.value.target.track_index == 1);
    auto ureq = makeUnfreezeTrackRequest(1);
    assert(ureq.track.hasValue && ureq.track.value.target.track_index == 1);
    auto sreq = makeExportStemsRequest("/tmp/stems", true, 0.25f);
    assert(sreq.project.hasValue && sreq.project.value.export_float32);
  }

  // v2.2 Phase 5: Collapsible Tempo / Meter Track render & interaction
  {
    import gui_d.transport_model : TempoEventState, TimeSigEventState;

    TransportModel tModel;
    tModel.initDefaultTemplate();
    tModel.tempoEvents = [
      TempoEventState(0.0, 120.0, false), TempoEventState(8.0, 150.0, true),
    ];
    tModel.timeSigEvents = [
      TimeSigEventState(0.0, 4, 4), TimeSigEventState(8.0, 7, 8),
    ];

    auto tlW = new TimelineCanvasWidget("tl_tempo", &tModel);
    scope (exit)
      destroyWidgetTree(tlW);
    tlW.measure(1000, 500);
    tlW.layout(Rect(0, 0, 1000, 500));

    int tempoChangedCount = 0;
    tlW.onTempoMapChanged = (const(TempoEventState)[] te, const(TimeSigEventState)[] tse) {
      tempoChangedCount++;
    };

    // Click TEMPO toggle button in top toolbar to expand lane
    auto m0 = computeTimelineMetrics(Rect(0, 0, 1000, 500), &tModel);
    assert(!tModel.showTempoTrack);
    tlW.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
        MouseFlag.LButton, cast(short)m0.tempoToggleRc.middlex,
        cast(short)m0.tempoToggleRc.middley));
    assert(tModel.showTempoTrack, "Expected TEMPO toolbar button to expand Tempo/Meter track");

    // Offscreen render with Tempo/Meter track expanded
    auto tbuf = new ColorDrawBuf(1000, 500);
    drawTimelineCanvas(tbuf, Rect(0, 0, 1000, 500), &tModel);

    // Click empty area in Tempo lane to add a breakpoint
    auto m1 = computeTimelineMetrics(Rect(0, 0, 1000, 500), &tModel);
    assert(m1.tempoLaneH > 0);
    const short addX = cast(short)(m1.tempoLaneRc.left + 120);
    const short addY = cast(short)m1.tempoLaneRc.middley;
    tlW.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
        MouseFlag.LButton, addX, addY));
    tlW.onMouseEvent(new MouseEvent(MouseAction.ButtonUp, MouseButton.Left, 0, addX,
        addY));
    assert(tModel.tempoEvents.length == 3, "Expected clicking Tempo lane to add a BPM breakpoint");
    assert(tempoChangedCount >= 1, "Expected adding BPM breakpoint to invoke onTempoMapChanged");

    // Right-click near first breakpoint (beat 0) to toggle isRamp
    const short bp0X = cast(short)secToPixelX(0.0, tlW.pixelsPerSec, m1.arrRc
        .left, 0.0);
    const int bp0Y = tempoBpmToY(120.0, m1.tempoLaneRc);
    tlW.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Right,
        MouseFlag.RButton, cast(short)(bp0X + 2), cast(short)bp0Y));
    assert(tModel.tempoEvents[0].isRamp,
        "Expected right-clicking tempo breakpoint to toggle ramp/step");

    // Track header FRZ & BNC buttons
    int frozenTrack = -1;
    bool frozenFlag = false;
    int bouncedTrack = -1;
    tlW.onTrackFreezeToggle = (int trkIdx, bool frz) {
      frozenTrack = trkIdx;
      frozenFlag = frz;
    };
    tlW.onTrackBounceInPlace = (int trkIdx) { bouncedTrack = trkIdx; };
    const int hdrY = m1.lanesTop + m1.laneH - dp(10);
    const short frzX = cast(short)(m1.tracksLeft + dp(25));
    const short bncX = cast(short)(m1.tracksLeft + dp(58));
    tlW.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
        MouseFlag.LButton, frzX, cast(short)hdrY));
    assert(frozenTrack == 1 && frozenFlag, "Expected clicking FRZ track header button to dispatch onTrackFreezeToggle");
    tlW.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
        MouseFlag.LButton, bncX, cast(short)hdrY));
    assert(bouncedTrack == 1, "Expected clicking BNC track header button to dispatch onTrackBounceInPlace");

    // Clip-Bound Automation overlay toggle & offscreen render
    import gui_d.transport_model : ClipAutoLaneState;

    assert(!tModel.showClipAutoOverlay);
    tlW.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
        MouseFlag.LButton, cast(short)m1.clipAutoToggleRc.middlex,
        cast(short)m1.clipAutoToggleRc.middley));
    assert(tModel.showClipAutoOverlay,
        "Expected CLIP AUTO toolbar button to toggle showClipAutoOverlay");
    if (tModel.tracks.length > 1 && tModel.tracks[1].clips.length > 0) {
      tModel.tracks[1].clips[0].clipAutoLanes = [
        ClipAutoLaneState(0, 5, "Cutoff", -1, [
          AutomationPoint(0.0, 0.2f), AutomationPoint(0.5, 0.9f),
          AutomationPoint(1.0, 0.4f),
        ]),
      ];
    }
    auto caBuf = new ColorDrawBuf(1000, 500);
    drawTimelineCanvas(caBuf, Rect(0, 0, 1000, 500), &tModel);

    // Spectrogram display mode toggle + FreezeMode / BounceMode toolbar & right-click cycling
    assert(tModel.audioDisplayMode == 0);
    tlW.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
        MouseFlag.LButton, cast(short)m1.specToggleRc.middlex, cast(short)m1
        .specToggleRc.middley));
    assert(tModel.audioDisplayMode == 1, "Expected SPEC toggle to switch to Spectrogram mode");
    tlW.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
        MouseFlag.LButton, cast(short)m1.specToggleRc.middlex, cast(short)m1
        .specToggleRc.middley));
    assert(tModel.audioDisplayMode == 2, "Expected second SPEC toggle to switch to Hybrid mode");

    assert(tModel.freezeMode == 0);
    tlW.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
        MouseFlag.LButton, cast(short)m1.freezeModeToggleRc.middlex,
        cast(short)m1.freezeModeToggleRc.middley));
    assert(tModel.freezeMode == 1, "Expected FRZ mode button to switch to PRE-FX");
    tlW.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Right,
        MouseFlag.RButton, frzX, cast(short)hdrY));
    assert(tModel.freezeMode == 2, "Expected right-click FRZ button to switch to WITH-TAIL");

    assert(tModel.bounceMode == 0);
    tlW.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Left,
        MouseFlag.LButton, cast(short)m1.bounceModeToggleRc.middlex,
        cast(short)m1.bounceModeToggleRc.middley));
    assert(tModel.bounceMode == 1, "Expected BNC mode button to switch to REPLACE");
    tlW.onMouseEvent(new MouseEvent(MouseAction.ButtonDown, MouseButton.Right,
        MouseFlag.RButton, bncX, cast(short)hdrY));
    assert(tModel.bounceMode == 2, "Expected right-click BNC button to switch to NORMALIZE");
    drawTimelineCanvas(caBuf, Rect(0, 0, 1000, 500), &tModel);

    // FL-style Automation Clips: a track with both MIDI and Automation clips
    // expands into separate non-overlapping Playlist rows.
    TransportModel flModel;
    flModel.initDefaultTemplate();
    flModel.tracks = flModel.tracks[0 .. 2]; // Master + Track 1
    flModel.tracks[1].name = "PrismWT Growl";
    TimelineClipState midiC;
    midiC.clipIndex = 0;
    midiC.kind = PlaylistClipKind.MIDI;
    midiC.name = "Growl Bass";
    TimelineClipState autoC;
    autoC.clipIndex = 0;
    autoC.laneIndex = 0;
    autoC.kind = PlaylistClipKind.AUTOMATION;
    autoC.name = "Filter 1 Cut";
    flModel.tracks[1].clips = [midiC, autoC];
    const auto flRows = buildPlaylistRows(&flModel);
    assert(flRows.length == 2,
        "Expected MIDI + Automation on same track to split into 2 Playlist rows");
    assert(!flRows[0].isAutoRow && clipBelongsToPlaylistRow(midiC, flRows[0]) &&
        !clipBelongsToPlaylistRow(autoC, flRows[0]));
    assert(flRows[1].isAutoRow && clipBelongsToPlaylistRow(autoC, flRows[1]) &&
        !clipBelongsToPlaylistRow(midiC, flRows[1]));
  }
}
