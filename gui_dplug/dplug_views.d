module gui_dplug.dplug_views;

import core.stdc.math : ceil, lround;
import dplug.canvas : Canvas;
import dplug.graphics.color : RGBA;
import dplug.graphics.image : ImageRef;
import gui_d.transport_model : BrowserCategory, ChannelState, EditorTool,
  PlaylistClipKind, TimelineClipState, TrackStripState, TransportModel;
import gui_dplug.dplug_icons : drawSvgIcon, DSvgIcon;
import gui_dplug.dplug_theme : clamp01, DFontBank, DPalette, drawHardwareCard,
  drawLedDot, drawPbrKnob, drawPlayheadTriangle, drawRoundedRect,
  drawSegment, drawTextCenter, drawTextLeft,
  drawVerticalFaderBar, drawWindowFrame, drawWindowFrameChrome, DRect,
  fillRectFast, rgbToRgba, withAlpha;
import gui_dplug.dplug_widgets : DTextField, renderHorizontalScrollBar, renderVerticalScrollBar;
import pb.core : MidiEvent;
import std.algorithm : canFind;
import std.format : format;
import std.uni : toLower;

/// Hit-test targets collected each frame by `dplug_views` for mouse interaction.
struct ViewHitLists {
  struct BrowserTabHit {
    DRect rc;
    BrowserCategory cat;
  }

  struct BrowserItemHit {
    DRect rc;
    string name;
    string uri;
    bool isGenerator;
  }

  struct PlaylistToolHit {
    DRect rc;
    EditorTool tool;
  }

  struct PlaylistMuteHit {
    DRect rc;
    int trackIdx;
  }

  struct ChannelRowHit {
    DRect pillRc;
    DRect muteRc;
    int channelIdx;
  }

  struct StepHit {
    DRect rc;
    int channelIdx;
    int stepIdx;
  }

  struct MixerStripHit {
    DRect faderRc;
    DRect muteRc;
    DRect soloRc;
    DRect selectRc;
    int trackIdx;
  }

  struct WindowCloseHit {
    DRect rc;
    int winId; // 0=PL, 1=CR, 2=PR, 3=BR, 4=MX, 5=PLUGIN
  }

  struct WindowChromeHit {
    int winId; // 0=PL, 1=CR, 2=PR, 3=BR, 4=MX, 5=PLUGIN
    DRect boundsRc;
    DRect headerRc;
    DRect maxRc;
    DRect closeRc;
    DRect resizeRc;
  }

  BrowserTabHit[] browserTabs;
  BrowserItemHit[] browserItems;
  PlaylistToolHit[] playlistTools;
  PlaylistMuteHit[] playlistMutes;
  DRect playlistGridRc;
  double playlistSecPerPx = 0.02;
  int playlistRowH = 30;
  DRect channelAddBtnRc;
  ChannelRowHit[] channelRows;
  StepHit[] steps;
  DRect pianoGridRc;
  int pianoBaseNote = 76; // top visible MIDI note (E5)
  int pianoNumRows = 20;
  int pianoRowH = 12;
  MixerStripHit[] mixerStrips;
  WindowCloseHit[] windowCloses;
  WindowChromeHit[] windowChromes;

  void clear() {
    browserTabs.length = 0;
    browserItems.length = 0;
    playlistTools.length = 0;
    playlistMutes.length = 0;
    playlistGridRc = DRect.init;
    channelAddBtnRc = DRect.init;
    channelRows.length = 0;
    steps.length = 0;
    pianoGridRc = DRect.init;
    mixerStrips.length = 0;
    windowCloses.length = 0;
    windowChromes.length = 0;
  }
}

private struct BrowserEntry {
  string label;
  string uri;
  bool isHeader;
  bool isGenerator;
  BrowserCategory cat;
}

private immutable BrowserEntry[] DEFAULT_BROWSER_ENTRIES = [
  BrowserEntry("SYNTHS & GENERATORS", "", true, false,
      BrowserCategory.PLUGINS),
  BrowserEntry("Sylph v2 (Supersaw)", "builtin://sylph", false, true,
      BrowserCategory.PLUGINS),
  BrowserEntry("Prism WT (Wavetable)", "builtin://prism_wt", false, true,
      BrowserCategory.PLUGINS),
  BrowserEntry("Nebula (Granular)", "builtin://nebula", false, true,
      BrowserCategory.PLUGINS),
  BrowserEntry("Resona (Modal)", "builtin://resona", false, true,
      BrowserCategory.PLUGINS),
  BrowserEntry("Harmonia (Additive)", "builtin://harmonia", false, true,
      BrowserCategory.PLUGINS),
  BrowserEntry("DR-8 Drum Machine", "builtin://drum_machine", false, true,
      BrowserCategory.PLUGINS),
  BrowserEntry("PACKS & SAMPLES", "", true, false, BrowserCategory.SAMPLES),
  BrowserEntry("loop140.wav", "testdata/loop140.wav", false, false,
      BrowserCategory.SAMPLES),
  BrowserEntry("kick_909.wav", "testdata/kick_909.wav", false, false,
      BrowserCategory.SAMPLES),
  BrowserEntry("snare_tight.wav", "testdata/snare_tight.wav", false, false,
      BrowserCategory.SAMPLES),
  BrowserEntry("hat_closed.wav", "testdata/hat_closed.wav", false, false,
      BrowserCategory.SAMPLES),
  BrowserEntry("MIXER EFFECTS", "", true, false, BrowserCategory.PLUGINS),
  BrowserEntry("Flare (Multiband Dist)", "builtin://flare", false, false,
      BrowserCategory.PLUGINS),
  BrowserEntry("Parametric EQ 8", "builtin://eq", false, false,
      BrowserCategory.PLUGINS),
  BrowserEntry("Studio Compressor", "builtin://compressor", false, false,
      BrowserCategory.PLUGINS),
  BrowserEntry("Hall Reverb", "builtin://reverb", false, false,
      BrowserCategory.PLUGINS),
  BrowserEntry("Stereo Delay", "builtin://delay", false, false, BrowserCategory
      .PLUGINS),
];

/// Renders the FL Studio 2026 left-docked Browser panel with category tabs, live search, scrollbar, and sample preview.
void renderBrowserPanel(ref Canvas c, ref ImageRef!RGBA surf, ref DFontBank fonts,
    ref const DPalette pal, const(TransportModel)* model, DRect rc, bool active,
    BrowserCategory activeCat,
    ref DTextField searchField, int scrollIdx, ref ViewHitLists hits) {
  DRect closeRc;
  DRect body = drawWindowFrame(c, surf, fonts, rc, "Browser — All", active,
      pal.accentOrange, pal, closeRc);
  hits.windowCloses ~= ViewHitLists.WindowCloseHit(closeRc, 3);

  // Category tabs
  const int tabH = 22;
  DRect tabBar = DRect(body.left + 4, body.top + 4, body.right - 4, body.top + 4 + tabH);
  static immutable string[4] TABS = ["ALL", "PACKS", "PLUGS", "PROJ"];
  static immutable BrowserCategory[4] CATS = [
    BrowserCategory.ALL, BrowserCategory.SAMPLES, BrowserCategory.PLUGINS,
    BrowserCategory.PROJECT,
  ];
  const int tw = tabBar.width / 4;
  foreach (i; 0 .. 4) {
    DRect tr = DRect(tabBar.left + cast(int)i * tw, tabBar.top,
        tabBar.left + cast(int)(i + 1) * tw - 2, tabBar.bottom);
    const bool on = activeCat == CATS[i];
    drawRoundedRect(c, tr, 3.0f, on ? pal.accentOrange : pal.bgControl, on ?
        pal.accentOrange : pal.borderSubtle, 1.0f);
    drawTextCenter(surf, fonts.bold, tr, TABS[i], 9.0f, on ? RGBA(18, 20, 24, 255) : pal
        .fgMuted);
    hits.browserTabs ~= ViewHitLists.BrowserTabHit(tr, CATS[i]);
  }

  // Live search input bar
  DRect searchRc = DRect(body.left + 4, tabBar.bottom + 4, body.right - 4, tabBar
      .bottom + 26);
  searchField.render(c, surf, fonts, pal, searchRc);

  // Filter matching entries by category + search query
  const string queryLower = searchField.text.length > 0 ? toLower(searchField
      .text) : "";
  const(BrowserEntry)[] filtered;
  foreach (const ref e; DEFAULT_BROWSER_ENTRIES) {
    if (activeCat != BrowserCategory.ALL && activeCat != BrowserCategory
        .PROJECT && e.cat != activeCat) {
      continue;
    }
    if (queryLower.length > 0) {
      if (e.isHeader)
        continue;
      if (!canFind(toLower(e.label), queryLower) && !canFind(toLower(e.uri), queryLower))
        continue;
    }
    filtered ~= e;
  }

  // Tree items list with scrollbar
  const int previewH = 66;
  const int listTop = searchRc.bottom + 4;
  const int listBot = body.bottom - previewH - 6;
  const int rowH = 21;
  const int visRows = (listBot - listTop) > rowH ? ((listBot - listTop) / rowH) : 1;
  const int totalRows = cast(int)filtered.length;
  int startRow = scrollIdx;
  if (startRow < 0)
    startRow = 0;
  if (totalRows > visRows && startRow > totalRows - visRows)
    startRow = totalRows - visRows;
  if (totalRows <= visRows)
    startRow = 0;

  const bool showSb = totalRows > visRows;
  const int itemRight = showSb ? (body.right - 12) : (body.right - 4);
  int y = listTop;
  foreach (idx; startRow .. totalRows) {
    if (y + rowH > listBot)
      break;
    const ref e = filtered[idx];
    DRect rr = DRect(body.left + 4, y, itemRight, y + rowH - 1);
    if (e.isHeader) {
      fillRectFast(surf, rr.left, rr.top, rr.width, rr.height, pal.bgToolbarWell);
      drawTextLeft(surf, fonts.bold, rr, e.label, 9.0f, pal.accentOrange, 6.0f);
    } else {
      drawRoundedRect(c, rr, 2.5f, pal.bgPanelBot, pal.borderSubtle, 0.5f);
      drawLedDot(c, rr.left + 9.0f, rr.midY, 2.6f, true, e.isGenerator ?
          pal.accentCyan : pal.accentGreen);
      drawTextLeft(surf, fonts.regular, DRect(rr.left + 16, rr.top, rr.right - 4,
          rr.bottom), e.label, 9.8f, pal.fgText, 2.0f);
      hits.browserItems ~= ViewHitLists.BrowserItemHit(rr, e.label, e.uri, e
          .isGenerator);
    }
    y += rowH;
  }
  if (showSb) {
    renderVerticalScrollBar(surf, pal, DRect(body.right - 9, listTop,
        body.right - 3, listBot), startRow, visRows, totalRows);
  }

  // Bottom sample waveform preview box
  DRect pvRc = DRect(body.left + 4, body.bottom - previewH - 2, body.right - 4, body
      .bottom - 4);
  drawHardwareCard(c, pvRc, pal.bgOled, pal.bgOled, pal.borderSubtle, 4.0f, true);
  const string pvName = (model && model.samplePreview.name.length > 0) ? model
    .samplePreview.name : "loop140.wav";
  drawTextLeft(surf, fonts.bold, DRect(pvRc.left + 4, pvRc.top + 2,
      pvRc.right - 4, pvRc.top + 16), pvName, 9.0f, pal.accentCyan, 2.0f);
  const int midY = pvRc.top + 40;
  fillRectFast(surf, pvRc.left + 4, midY, pvRc.width - 8, 1, withAlpha(pal
      .borderSubtle, 120));
  if (model && model.samplePreview.waveform.length >= 4) {
    const auto wf = model.samplePreview.waveform;
    const int nPts = pvRc.width - 10;
    if (nPts > 2) {
      const float ampH = 18.0f;
      foreach (px; 0 .. nPts) {
        const size_t idx = (cast(size_t)px * wf.length) / cast(size_t)nPts;
        float s = wf[idx];
        if (s < -1.0f)
          s = -1.0f;
        else if (s > 1.0f)
          s = 1.0f;
        const int h = cast(int)((s < 0 ? -s : s) * ampH);
        fillRectFast(surf, pvRc.left + 5 + px, midY - h, 1, h * 2 + 1, pal
            .accentCyan);
      }
    }
  }
}

private struct MiniNoteBar {
  double normStart;
  double normEnd;
  int pitch;
}

/// Collects pattern step & MIDI note preview bars for a Playlist Pattern Clip (matching `gui_d.timeline_view`).
private void collectPatternPreviewBars(const(TransportModel)* model,
    ref const(TimelineClipState) clip, out MiniNoteBar[] outBars) @safe {
  if (!model || clip.patternIndex < 0 || clip.patternIndex >= cast(int)model
      .patterns.length)
    return;
  const ref pat = model.patterns[clip.patternIndex];
  const int patLen = (pat.lengthSteps >= 1 && pat.lengthSteps <= 64) ? pat
    .lengthSteps : 16;
  const double patBeats = patLen * 0.25;
  const double bpm = model.bpm > 20.0 ? model.bpm : 140.0;
  const double clipBeats = clip.durationSec * (bpm / 60.0);
  if (clipBeats <= 0.0 || patBeats <= 0.0)
    return;

  struct RawBar {
    double b0;
    double b1;
    int pitch;
  }

  RawBar[] raw;
  void appendCh(int chIdx, const(bool)[] steps, const(float)[] pitches, const(MidiEvent)[] notes) {
    if (notes.length > 0) {
      foreach (const ref ev; notes) {
        if (ev.cc_number != 0 || ev.velocity == 0)
          continue;
        const double b0 = cast(double)ev.tick / 480.0;
        const double dur = (ev.duration_ticks > 0 ? cast(double)ev.duration_ticks : 120.0) / 480.0;
        raw ~= RawBar(b0, b0 + dur, cast(int)ev.pitch);
      }
      return;
    }
    const int basePitch = 48 + (chIdx % 8) * 3;
    foreach (s; 0 .. patLen) {
      if (s < cast(int)steps.length && steps[s]) {
        int p = basePitch;
        if (s < cast(int)pitches.length) {
          p += cast(int)(pitches[s] * 12.0f);
        }
        raw ~= RawBar(s * 0.25, s * 0.25 + 0.22, p);
      }
    }
  }

  if (clip.patternIndex == model.selectedPatternIndex) {
    foreach (const ref ch; model.channels) {
      appendCh(ch.index, ch.steps[], ch.stepPitches[], ch.notes);
    }
  } else {
    foreach (const ref cp; pat.channelSteps) {
      appendCh(cp.channelIndex, cp.steps[], cp.stepPitches[], cp.notes);
    }
  }
  if (raw.length == 0)
    return;

  int reps = cast(int)ceil(clipBeats / patBeats);
  if (reps < 1)
    reps = 1;
  if (reps > 16)
    reps = 16;
  foreach (rep; 0 .. reps) {
    const double baseB = rep * patBeats;
    foreach (const ref rb; raw) {
      const double t0 = baseB + rb.b0;
      if (t0 >= clipBeats)
        continue;
      double t1 = baseB + rb.b1;
      if (t1 > clipBeats)
        t1 = clipBeats;
      if (t1 > t0)
        outBars ~= MiniNoteBar(t0 / clipBeats, t1 / clipBeats, rb.pitch);
    }
  }
}

private string midiNoteName(int pitch) pure @safe {
  static immutable string[12] NAMES = [
    "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"
  ];
  const int m = ((pitch % 12) + 12) % 12;
  const int oct = (pitch / 12) - 1;
  return format("%s%d", NAMES[m], oct);
}

/// Renders the FL Studio 2026 Playlist (Arrangement) window with ruler, tracks, clips, and playhead.
void renderPlaylistView(ref Canvas c, ref ImageRef!RGBA surf, ref DFontBank fonts,
    ref const DPalette pal, const(TransportModel)* model, DRect rc, bool active,
    ref ViewHitLists hits, int scrollTrack = 0) {
  auto ch = drawWindowFrameChrome(c, surf, fonts, rc,
      "Playlist — Arrangement", active, pal.accentGreen, pal, true);
  DRect body = ch.bodyRc;
  hits.windowCloses ~= ViewHitLists.WindowCloseHit(ch.closeRc, 0);
  hits.windowChromes ~= ViewHitLists.WindowChromeHit(0, rc, ch.headerRc,
      ch.maxRc, ch.closeRc, ch.resizeRc);

  // Tool strip (24px)
  const int toolH = 24;
  DRect toolBar = DRect(body.left, body.top, body.right, body.top + toolH);
  c.fillStyle(pal.bgToolbarWell);
  c.fillRect(toolBar.left, toolBar.top, toolBar.width, toolBar.height);
  c.fillStyle(pal.borderStrong);
  c.fillRect(toolBar.left, toolBar.bottom - 1, toolBar.width, 1.0f);

  static immutable DSvgIcon[5] TOOL_ICONS = [
    DSvgIcon.TOOL_DRAW, DSvgIcon.TOOL_PAINT, DSvgIcon.TOOL_DELETE,
    DSvgIcon.TOOL_MUTE, DSvgIcon.TOOL_SLICE,
  ];
  static immutable EditorTool[5] TOOLS = [
    EditorTool.DRAW, EditorTool.PAINT, EditorTool.DELETE, EditorTool.MUTE,
    EditorTool.SLICE,
  ];
  const EditorTool curTool = model ? model.playlistTool : EditorTool.PAINT;
  int tx = toolBar.left + 6;
  foreach (i; 0 .. 5) {
    DRect tr = DRect(tx, toolBar.top + 3, tx + 26, toolBar.bottom - 3);
    const bool on = curTool == TOOLS[i];
    drawRoundedRect(c, tr, 3.0f, on ? pal.accentOrange : pal.bgControl, on ?
        pal.accentOrange : pal.borderSubtle, 1.0f);
    DRect icRc = DRect(tr.midX - 6, tr.midY - 6, tr.midX + 6, tr.midY + 6);
    drawSvgIcon(c, icRc, TOOL_ICONS[i], on ? RGBA(16, 18, 22, 255) : pal.fgText);
    hits.playlistTools ~= ViewHitLists.PlaylistToolHit(tr, TOOLS[i]);
    tx += 29;
  }

  // Ruler + Track headers + Grid
  const int hdrW = 112;
  const int rulerH = 20;
  DRect rulerRc = DRect(body.left + hdrW, toolBar.bottom, body.right, toolBar
      .bottom + rulerH);
  DRect gridRc = DRect(body.left + hdrW, rulerRc.bottom, body.right, body.bottom);
  hits.playlistGridRc = gridRc;

  c.fillStyle(pal.bgWindowHeader);
  c.fillRect(body.left, rulerRc.top, hdrW, rulerH);
  c.fillStyle(pal.bgOled);
  c.fillRect(rulerRc.left, rulerRc.top, rulerRc.width, rulerRc.height);

  const double bpm = (model && model.bpm > 20.0) ? model.bpm : 140.0;
  const double secPerBeat = 60.0 / bpm;
  const double pxPerBeat = 28.0;
  const double secPerPx = secPerBeat / pxPerBeat;
  hits.playlistSecPerPx = secPerPx;

  // Bar & Beat grid lines
  const int numBeats = cast(int)(gridRc.width / pxPerBeat) + 2;
  foreach (b; 0 .. numBeats) {
    const int gx = rulerRc.left + cast(int)(b * pxPerBeat);
    if (gx >= gridRc.right)
      break;
    const bool isBar = (b % 4) == 0;
    c.fillStyle(isBar ? pal.borderSubtle : withAlpha(pal.borderSubtle, 70));
    c.fillRect(gx, gridRc.top, 1.0f, gridRc.height);
    if (isBar) {
      c.fillStyle(pal.fgMuted);
      c.fillRect(gx, rulerRc.top + 2, 1.0f, rulerH - 2);
      drawTextLeft(surf, fonts.bold, DRect(gx + 3, rulerRc.top, gx + 28,
          rulerRc.bottom), format("%d", (b / 4) + 1), 9.0f, pal.fgMuted, 1.0f);
    }
  }

  // Track lanes (Tracks 1..12 with vertical scroll)
  const int rowH = 38;
  hits.playlistRowH = rowH;
  const int maxRows = gridRc.height / rowH;
  const int totalTracks = 12;
  int sc = scrollTrack;
  if (sc < 0)
    sc = 0;
  if (totalTracks > maxRows && sc > totalTracks - maxRows)
    sc = totalTracks - maxRows;
  if (totalTracks <= maxRows)
    sc = 0;
  foreach (r; 0 .. maxRows) {
    const int trkIdx = sc + r + 1;
    if (trkIdx > totalTracks)
      break;
    const int ry0 = gridRc.top + r * rowH;
    const int ry1 = ry0 + rowH;

    // Alternating lane shading
    c.fillStyle((r & 1) == 0 ? withAlpha(pal.bgWindow, 180) : withAlpha(pal
        .bgPanelBot, 180));
    c.fillRect(gridRc.left, ry0, gridRc.width, rowH - 1);
    c.fillStyle(pal.borderStrong);
    c.fillRect(body.left, ry1 - 1, body.width, 1.0f);

    // Track header cell
    DRect thRc = DRect(body.left, ry0, body.left + hdrW - 1, ry1 - 1);
    c.fillStyle(pal.bgPanelTop);
    c.fillRect(thRc.left, thRc.top, thRc.width, thRc.height);

    string tName = format("Track %d", trkIdx);
    RGBA tCol = pal.clipPattern;
    bool muted = false;
    const(TrackStripState)* foundTrack = null;
    if (model) {
      foreach (const ref tr; model.tracks) {
        if (tr.index == trkIdx) {
          foundTrack = &tr;
          if (tr.name.length > 0)
            tName = tr.name;
          tCol = rgbToRgba(tr.color);
          muted = tr.muted;
          break;
        }
      }
    }

    c.fillStyle(tCol);
    c.fillRect(thRc.left, thRc.top, 4.0f, thRc.height);
    drawTextLeft(surf, fonts.regular, DRect(thRc.left + 8, thRc.top,
        thRc.right - 22, thRc.bottom), tName, 9.8f, muted ? pal.fgDim : pal
        .fgText, 2.0f);
    DRect mRc = DRect(thRc.right - 18, thRc.top + 7, thRc.right - 4, thRc.bottom - 7);
    drawLedDot(c, mRc.midX, mRc.midY, 4.0f, !muted, pal.accentGreen);
    hits.playlistMutes ~= ViewHitLists.PlaylistMuteHit(mRc, trkIdx);

    // Clips on this track
    if (foundTrack !is null) {
      foreach (const ref clip; foundTrack.clips) {
        const int cx0 = gridRc.left + cast(int)(clip.startTimeSec / secPerPx);
        const int cw = cast(int)(clip.durationSec / secPerPx);
        if (cx0 + cw <= gridRc.left || cx0 >= gridRc.right)
          continue;
        const int drawX0 = cx0 < gridRc.left ? gridRc.left : cx0;
        const int drawX1 = (cx0 + cw) > gridRc.right ? gridRc.right : (cx0 + cw);
        if (drawX1 - drawX0 < 4)
          continue;
        DRect clRc = DRect(drawX0, ry0 + 2, drawX1 - 1, ry1 - 2);
        RGBA baseCol = clip.kind == PlaylistClipKind.AUDIO ? pal.clipAudio
          : (clip.kind == PlaylistClipKind.AUTOMATION ?
              pal.clipAutomation : rgbToRgba(clip.color));
        if (clip.muted)
          baseCol = pal.bgPanelBot;
        // Translucent clip body so grid lines stay subtly visible, matching `gui_d/timeline_view.d`
        drawRoundedRect(c, clRc, 3.0f, withAlpha(baseCol, clip.muted ? 95 : 155),
            withAlpha(pal.fgText, 115), 1.0f);
        // Opaque clip header strip
        const int hdrH = 13;
        c.fillStyle(withAlpha(baseCol, 245));
        c.fillRect(clRc.left + 1, clRc.top + 1, clRc.width - 2, hdrH);
        c.fillStyle(withAlpha(pal.fgText, 45));
        c.fillRect(clRc.left + 1, clRc.top + 1, clRc.width - 2, 1.0f);
        drawTextLeft(surf, fonts.bold, DRect(clRc.left + 3, clRc.top + 1,
            clRc.right - 2, clRc.top + hdrH + 1), clip.name, 8.4f, clip.muted ?
            pal.fgDim : pal.fgText, 1.0f);

        // WRP pill on Audio clips
        if (clip.kind == PlaylistClipKind.AUDIO && clRc.width >= 60) {
          DRect wrpRc = DRect(clRc.right - 30, clRc.top + 2, clRc.right - 3, clRc
              .top + hdrH - 1);
          const bool warped = clip.warpMode != 0;
          drawRoundedRect(c, wrpRc, 2.0f, warped ? pal.accentAmber : pal
              .bgPanelTop);
          drawTextCenter(surf, fonts.bold, wrpRc, "WRP", 7.5f, warped ? RGBA(16,
              18, 22, 255) : pal.fgDim);
        }

        const int bodyTop = clRc.top + hdrH + 2;
        const int bodyBot = clRc.bottom - 2;
        const int bodyH = bodyBot - bodyTop;
        const int bodyW = clRc.width - 6;

        if (bodyH >= 6 && bodyW >= 8) {
          if (clip.kind == PlaylistClipKind.AUDIO && clip.waveform.length >= 4) {
            // Dual-tone audio waveform (translucent peak body + crisp bright core + center axis)
            const int cy = bodyTop + bodyH / 2;
            const float amp = bodyH * 0.46f;
            fillRectFast(surf, clRc.left + 3, cy, bodyW, 1, withAlpha(pal.fgDim, 110));
            const RGBA wCol = clip.muted ? pal.fgDim : pal.accentCyan;
            const RGBA wOuter = withAlpha(wCol, 110);
            foreach (px; 0 .. bodyW) {
              const size_t idx = (cast(size_t)px * clip.waveform.length) / cast(size_t)bodyW;
              float s = clip.waveform[idx];
              if (s < 0)
                s = -s;
              if (s > 1.0f)
                s = 1.0f;
              const int h = cast(int)(s * amp);
              fillRectFast(surf, clRc.left + 3 + px, cy - h, 1, h * 2 + 1, wOuter);
              const int hc = cast(int)(h * 0.62f);
              fillRectFast(surf, clRc.left + 3 + px, cy - hc, 1, hc * 2 + 1, wCol);
            }
          } else if (clip.kind == PlaylistClipKind.AUTOMATION) {
            // Anti-aliased amber automation spline + circular white control nodes
            const RGBA envCol = clip.muted ? pal.fgDim : pal.accentAmber;
            if (clip.autoPoints.length >= 2) {
              foreach (i; 0 .. clip.autoPoints.length - 1) {
                const auto p0 = clip.autoPoints[i];
                const auto p1 = clip.autoPoints[i + 1];
                const float x0 = clRc.left + 3 + cast(float)(p0.normTime * bodyW);
                const float y0 = bodyBot - p0.value * bodyH;
                const float x1 = clRc.left + 3 + cast(float)(p1.normTime * bodyW);
                const float y1 = bodyBot - p1.value * bodyH;
                drawSegment(c, x0, y0, x1, y1, 1.8f, envCol);
              }
              foreach (const ref pt; clip.autoPoints) {
                const float nx = clRc.left + 3 + cast(float)(pt.normTime * bodyW);
                const float ny = bodyBot - pt.value * bodyH;
                c.fillStyle(pal.bgOled);
                c.fillCircle(nx, ny, 3.2f);
                c.fillStyle(pal.fgText);
                c.fillCircle(nx, ny, 2.2f);
              }
            }
          } else if (clip.kind == PlaylistClipKind.PATTERN || clip.kind == PlaylistClipKind
              .MIDI) {
            // Mini Pattern / MIDI note bars matching `gui_d/timeline_view.d`
            MiniNoteBar[] bars;
            collectPatternPreviewBars(model, clip, bars);
            if (bars.length > 0) {
              int minP = bars[0].pitch;
              int maxP = bars[0].pitch;
              foreach (const ref b; bars) {
                if (b.pitch < minP)
                  minP = b.pitch;
                if (b.pitch > maxP)
                  maxP = b.pitch;
              }
              const int pRange = (maxP - minP > 12) ? (maxP - minP) : 12;
              const int effMin = minP - (pRange - (maxP - minP)) / 2;
              const float noteH = 3.0f;
              const float spanY = bodyH - noteH;
              const RGBA nCol = clip.muted ? pal.fgDim : pal.noteFill;
              const RGBA aCol = clip.muted ? pal.fgDim : pal.accentGreen;
              foreach (const ref b; bars) {
                const int bx0 = clRc.left + 3 + cast(int)(b.normStart * bodyW);
                int bx1 = clRc.left + 3 + cast(int)(b.normEnd * bodyW);
                if (bx1 < bx0 + 3)
                  bx1 = bx0 + 3;
                if (bx1 > clRc.right - 2)
                  bx1 = clRc.right - 2;
                const float normP = clamp01(cast(float)(b.pitch - effMin) / cast(
                    float)pRange);
                const int by = bodyBot - 3 - cast(int)(normP * spanY);
                fillRectFast(surf, bx0, by, bx1 - bx0, 3, nCol);
                fillRectFast(surf, bx0, by, 2, 3, aCol);
              }
            }
          }
        }
      }
    }
  }

  // Vertical track scrollbar
  renderVerticalScrollBar(surf, pal, DRect(gridRc.right - 7, gridRc.top + 1,
      gridRc.right - 1, gridRc.bottom - 1), sc, maxRows, totalTracks);

  // Playhead vertical line + triangle
  const double playSec = model ? model.playheadPosSec : 0.0;
  const float phX = gridRc.left + cast(float)(playSec / secPerPx);
  if (phX >= gridRc.left && phX <= gridRc.right) {
    drawPlayheadTriangle(c, phX, rulerRc.bottom - 7.0f, pal.accentOrange);
    c.fillStyle(withAlpha(pal.accentOrange, 220));
    c.fillRect(phX, rulerRc.bottom, 1.5f, gridRc.height);
  }
}

/// Renders the FL Studio 2026 Channel Rack with Mute LED, Pan/Vol knobs, Channel Pill, and 16-Step Sequencer.
void renderChannelRackView(ref Canvas c, ref ImageRef!RGBA surf,
    ref DFontBank fonts,
    ref const DPalette pal, const(TransportModel)* model, DRect rc,
    bool active, ref ViewHitLists hits) {
  const string patName = (model && model.selectedPatternIndex >= 0 &&
      model.selectedPatternIndex < cast(int)model.patterns.length) ? model
    .patterns[model.selectedPatternIndex].name : "Pattern 1";
  auto chr = drawWindowFrameChrome(c, surf, fonts, rc,
      "Channel Rack — " ~ patName, active, pal.accentOrange, pal, true);
  DRect body = chr.bodyRc;
  hits.windowCloses ~= ViewHitLists.WindowCloseHit(chr.closeRc, 1);
  hits.windowChromes ~= ViewHitLists.WindowChromeHit(1, rc, chr.headerRc,
      chr.maxRc, chr.closeRc, chr.resizeRc);

  // Header strip with + SYLPH button
  const int subH = 24;
  DRect subBar = DRect(body.left, body.top, body.right, body.top + subH);
  c.fillStyle(pal.bgToolbarWell);
  c.fillRect(subBar.left, subBar.top, subBar.width, subBar.height);
  c.fillStyle(pal.borderStrong);
  c.fillRect(subBar.left, subBar.bottom - 1, subBar.width, 1.0f);
  drawTextLeft(surf, fonts.bold, DRect(subBar.left + 6, subBar.top,
      subBar.left + 120, subBar.bottom), "CHANNELS", 9.0f, pal.fgMuted, 2.0f);
  hits.channelAddBtnRc = DRect(subBar.right - 72, subBar.top + 3,
      subBar.right - 6, subBar.bottom - 3);
  drawRoundedRect(c, hits.channelAddBtnRc, 3.0f, pal.accentOrange, pal
      .accentOrange, 1.0f);
  drawTextCenter(surf, fonts.bold, hits.channelAddBtnRc, "+ SYLPH", 8.8f, RGBA(16,
      18, 22, 255));

  if (!model)
    return;

  const int rowH = 30;
  int y = subBar.bottom + 4;
  const int maxCh = cast(int)model.channels.length;
  foreach (ci; 0 .. maxCh) {
    if (y + rowH > body.bottom - 2)
      break;
    const ref ch = model.channels[ci];
    const bool sel = ci == model.selectedChannelIndex;
    DRect rowRc = DRect(body.left + 4, y, body.right - 4, y + rowH - 2);
    c.fillStyle(sel ? withAlpha(pal.bgControl, 140) : withAlpha(pal.bgPanelBot, 160));
    c.fillRect(rowRc.left, rowRc.top, rowRc.width, rowRc.height);

    // 1. Mute LED
    DRect mRc = DRect(rowRc.left + 3, rowRc.top + 6, rowRc.left + 17, rowRc
        .bottom - 6);
    drawLedDot(c, mRc.midX, mRc.midY, 4.0f, !ch.muted, pal.accentGreen);

    // 2. Mini Pan & Vol PBR knobs
    drawPbrKnob(c, rowRc.left + 29.0f, rowRc.midY, 8.5f, (ch.pan + 1.0f) * 0.5f,
        pal.accentCyan, true);
    drawPbrKnob(c, rowRc.left + 50.0f, rowRc.midY, 8.5f, clamp01(ch.volume),
        pal.accentOrange, false);

    // 3. Colored Channel Name Pill (click selects & opens Sylph if builtin://sylph)
    const int pillW = rowRc.width > 420 ? 96 : 74;
    DRect pillRc = DRect(rowRc.left + 64, rowRc.top + 3, rowRc.left + 64 + pillW, rowRc
        .bottom - 3);
    RGBA chCol = rgbToRgba(ch.color);
    drawRoundedRect(c, pillRc, 3.0f, sel ? pal.bgControl : pal.bgPanelTop, sel ?
        pal.accentOrange : pal.borderSubtle, sel ? 1.4f : 1.0f);
    c.fillStyle(chCol);
    c.fillRect(pillRc.left + 1, pillRc.top + 2, 3.5f, pillRc.height - 4);
    drawTextLeft(surf, sel ? fonts.bold : fonts.regular, DRect(pillRc.left + 6,
        pillRc.top, pillRc.right - 2, pillRc.bottom), ch.name, 9.5f, pal.fgText, 2.0f);

    hits.channelRows ~= ViewHitLists.ChannelRowHit(pillRc, mRc, ci);

    // 4. Mixer Insert Badge
    DRect insRc = DRect(pillRc.right + 4, rowRc.top + 4, pillRc.right + 26, rowRc
        .bottom - 4);
    drawRoundedRect(c, insRc, 2.5f, pal.bgOled, pal.borderSubtle, 0.8f);
    drawTextCenter(surf, fonts.bold, insRc, format("%d", ch.mixerInsert), 8.5f, pal
        .accentAmber);

    // 5. 16-Step Sequencer buttons (4-beat alternating FL stepGroupA / stepGroupB)
    const int stepAreaX0 = insRc.right + 6;
    const int stepAreaW = rowRc.right - stepAreaX0 - 2;
    if (stepAreaW >= 96) {
      const int groupGap = 4;
      const int sw = (stepAreaW - groupGap * 3 - 12) / 16;
      if (sw >= 5) {
        int sx = stepAreaX0;
        foreach (st; 0 .. 16) {
          if (st > 0 && (st % 4) == 0)
            sx += groupGap;
          DRect sRc = DRect(sx, rowRc.top + 4, sx + sw, rowRc.bottom - 4);
          const bool on = ch.steps[st];
          const bool grpB = ((st / 4) & 1) == 1;
          RGBA fill = on ? pal.stepActive : (grpB ? pal.stepGroupB : pal
              .stepGroupA);
          drawRoundedRect(c, sRc, 2.5f, fill, on ? pal.accentOrange : pal
              .borderStrong, 1.0f);
          if (on) {
            c.fillStyle(pal.accentOrange);
            c.fillRect(sRc.left + 2, sRc.bottom - 4, sRc.width - 4, 2.5f);
          }
          hits.steps ~= ViewHitLists.StepHit(sRc, ci, st);
          sx += sw + 1;
        }
      }
    }
    y += rowH;
  }
}

/// Renders the FL Studio 2026 Piano Roll with left keyboard, beat grid, mint-green notes, and velocity lane.
void renderPianoRollView(ref Canvas c, ref ImageRef!RGBA surf, ref DFontBank fonts,
    ref const DPalette pal, const(TransportModel)* model, DRect rc, bool active,
    ref ViewHitLists hits, int pianoTopNote = 74) {
  string chName = "Sylph";
  if (model && model.selectedChannelIndex >= 0 &&
      model.selectedChannelIndex < cast(int)model.channels.length) {
    chName = model.channels[model.selectedChannelIndex].name;
  }
  auto chr = drawWindowFrameChrome(c, surf, fonts, rc,
      "Piano Roll — " ~ chName, active, pal.noteFill, pal, true);
  DRect body = chr.bodyRc;
  hits.windowCloses ~= ViewHitLists.WindowCloseHit(chr.closeRc, 2);
  hits.windowChromes ~= ViewHitLists.WindowChromeHit(2, rc, chr.headerRc,
      chr.maxRc, chr.closeRc, chr.resizeRc);

  const int keyW = 46;
  const int rulerH = 18;
  const int velH = 44;
  DRect rulerRc = DRect(body.left + keyW, body.top, body.right, body.top + rulerH);
  DRect gridRc = DRect(body.left + keyW, rulerRc.bottom, body.right, body.bottom - velH);
  DRect velRc = DRect(body.left + keyW, gridRc.bottom, body.right, body.bottom);
  hits.pianoGridRc = gridRc;

  c.fillStyle(pal.bgOled);
  c.fillRect(rulerRc.left, rulerRc.top, rulerRc.width, rulerRc.height);
  c.fillStyle(pal.bgWindowHeader);
  c.fillRect(body.left, body.top, keyW, rulerH);

  // Determine visible pitch rows (14px rows so note names C4/G4 fit cleanly inside bars)
  const int rowH = 14;
  const int numRows = gridRc.height / rowH;
  int topNote = pianoTopNote;
  if (topNote < 48)
    topNote = 48;
  if (topNote > 96)
    topNote = 96;
  hits.pianoBaseNote = topNote;
  hits.pianoNumRows = numRows;
  hits.pianoRowH = rowH;

  static bool isBlackKey(int note) pure nothrow @nogc @safe {
    const int m = ((note % 12) + 12) % 12;
    return m == 1 || m == 3 || m == 6 || m == 8 || m == 10;
  }

  // Draw piano keys & horizontal pitch lanes
  foreach (r; 0 .. numRows) {
    const int note = topNote - r;
    const int y0 = gridRc.top + r * rowH;
    const bool blk = isBlackKey(note);

    // Key on left
    c.fillStyle(blk ? RGBA(28, 32, 38, 255) : RGBA(220, 224, 232, 255));
    c.fillRect(body.left + 1, y0, blk ? (keyW * 2 / 3) : (keyW - 2), rowH - 1);
    if (blk) {
      c.fillStyle(RGBA(186, 192, 202, 255));
      c.fillRect(body.left + 1 + (keyW * 2 / 3), y0, keyW - 2 - (keyW * 2 / 3), rowH - 1);
    }
    if ((note % 12) == 0) {
      const int oct = (note / 12) - 1;
      drawTextLeft(surf, fonts.bold, DRect(body.left + 2, y0,
          body.left + keyW - 2, y0 + rowH), format("C%d", oct), 8.2f, RGBA(24, 28,
          34, 255), 2.0f);
    }

    // Horizontal grid lane
    c.fillStyle(blk ? pal.bgPanelBot : pal.bgWindow);
    c.fillRect(gridRc.left, y0, gridRc.width, rowH - 1);
    c.fillStyle(withAlpha(pal.borderStrong, 120));
    c.fillRect(gridRc.left, y0 + rowH - 1, gridRc.width, 1.0f);
  }

  // Vertical beat/step grid lines (16 steps across width)
  const int totalSteps = 16;
  const float stepW = cast(float)gridRc.width / cast(float)totalSteps;
  foreach (st; 0 .. totalSteps + 1) {
    const float gx = gridRc.left + st * stepW;
    const bool isBar = (st % 16) == 0;
    const bool isBeat = (st % 4) == 0;
    c.fillStyle(isBar ? pal.borderLight : (isBeat ? pal.borderSubtle
        : withAlpha(pal.borderSubtle, 65)));
    c.fillRect(gx, gridRc.top, 1.0f, gridRc.height + velH);
    if (isBeat && st < totalSteps) {
      drawTextLeft(surf, fonts.bold, DRect(cast(int)gx + 3, rulerRc.top,
          cast(int)gx + 26, rulerRc.bottom), format("1.%d", (st / 4) + 1), 8.5f, pal
          .fgMuted, 1.0f);
    }
  }

  // Velocity lane background with 50% / 100% reference lines
  c.fillStyle(pal.bgOled);
  c.fillRect(body.left, velRc.top, body.width, velRc.height);
  c.fillStyle(pal.borderSubtle);
  c.fillRect(body.left, velRc.top, body.width, 1.0f);
  c.fillStyle(withAlpha(pal.borderSubtle, 90));
  c.fillRect(gridRc.left, velRc.top + 8, gridRc.width, 1.0f);
  c.fillRect(gridRc.left, velRc.top + (velRc.height + 5) / 2, gridRc.width, 1.0f);
  drawTextCenter(surf, fonts.bold, DRect(body.left, velRc.top, body.left + keyW,
      velRc.bottom), "Velocity", 8.2f, pal.fgMuted);

  // 4b. Ghost Notes from sibling channels in the active pattern (matching `gui_d/piano_roll.d`)
  if (model && model.ghostNotesEnabled) {
    foreach (ci, const ref gch; model.channels) {
      if (cast(int)ci == model.selectedChannelIndex)
        continue;
      foreach (st; 0 .. 16) {
        if (st >= cast(int)gch.steps.length || !gch.steps[st])
          continue;
        const int gp = 60 + cast(int)(gch.stepPitches[st] * 12.0f) + (cast(int)ci % 4) * 2;
        const int gr = topNote - gp;
        if (gr < 0 || gr >= numRows)
          continue;
        const float gx0 = gridRc.left + st * stepW + 1.0f;
        const float gw = stepW * 0.85f;
        c.fillStyle(withAlpha(pal.fgMuted, 64));
        c.fillRect(gx0, gridRc.top + gr * rowH + 2, gw, rowH - 4);
      }
    }
  }

  // Helper to draw an FL Studio 2026 Piano Roll MIDI note bar (border + brighter attack + note name)
  void drawMidiNoteBar(DRect nRc, int pitch, float velFrac, float stemX) {
    drawRoundedRect(c, nRc, 2.5f, pal.noteFill, pal.borderStrong, 1.0f);
    // Brighter left attack cap (4px) + subtle top highlight
    const int atkW = nRc.width > 6 ? 4 : (nRc.width - 2);
    if (atkW > 0) {
      c.fillStyle(pal.accentGreen);
      c.fillRect(nRc.left + 1, nRc.top + 1, atkW, nRc.height - 2);
    }
    c.fillStyle(RGBA(235, 255, 240, 80));
    c.fillRect(nRc.left + 1, nRc.top + 1, nRc.width - 2, 1.0f);
    if (nRc.width >= 22 && nRc.height >= 10) {
      drawTextLeft(surf, fonts.bold, DRect(nRc.left + 5, nRc.top, nRc.right - 2,
          nRc.bottom), midiNoteName(pitch), 8.2f, RGBA(18, 28, 22, 255), 1.0f);
    }
    // Velocity stem + glowing lollipop cap
    const float vh = clamp01(velFrac) * (velRc.height - 11.0f);
    const float stemTop = velRc.bottom - 3.0f - vh;
    c.fillStyle(pal.noteFill);
    c.fillRect(stemX + 2.0f, stemTop, 2.5f, vh);
    c.fillStyle(pal.borderStrong);
    c.fillCircle(stemX + 3.25f, stemTop, 3.2f);
    c.fillStyle(pal.noteFill);
    c.fillCircle(stemX + 3.25f, stemTop, 2.2f);
  }

  // Render notes from `model.activeMidi.events` (or fallback from active channel's steps)
  const int res = (model && model.activeMidi.resolution > 0) ? model.activeMidi
    .resolution : 480;
  const float ticksPerStep = cast(float)res * 0.25f;
  if (model && model.activeMidi.events.length > 0) {
    foreach (const ref ev; model.activeMidi.events) {
      if (ev.cc_number != 0 || ev.velocity == 0)
        continue;
      const int r = topNote - cast(int)ev.pitch;
      if (r < 0 || r >= numRows)
        continue;
      const float x0 = gridRc.left + (cast(float)ev.tick / ticksPerStep) * stepW;
      float nw = (cast(float)(ev.duration_ticks > 0 ? ev.duration_ticks
          : cast(uint)ticksPerStep) / ticksPerStep) * stepW;
      if (nw < 8.0f)
        nw = 8.0f;
      DRect nRc = DRect(cast(int)x0 + 1, gridRc.top + r * rowH + 1,
          cast(int)(x0 + nw) - 1, gridRc.top + (r + 1) * rowH - 1);
      if (nRc.right <= gridRc.left || nRc.left >= gridRc.right)
        continue;
      drawMidiNoteBar(nRc, cast(int)ev.pitch, cast(float)ev.velocity / 127.0f, x0);
    }
  } else if (model && model.selectedChannelIndex >= 0 &&
      model.selectedChannelIndex < cast(int)model.channels.length) {
    const ref ch = model.channels[model.selectedChannelIndex];
    foreach (st; 0 .. 16) {
      if (!ch.steps[st])
        continue;
      const int note = 60 + cast(int)(ch.stepPitches[st] * 12.0f);
      const int r = topNote - note;
      if (r < 0 || r >= numRows)
        continue;
      const float x0 = gridRc.left + st * stepW;
      DRect nRc = DRect(cast(int)x0 + 1, gridRc.top + r * rowH + 1,
          cast(int)(x0 + stepW) - 1, gridRc.top + (r + 1) * rowH - 1);
      drawMidiNoteBar(nRc, note, ch.stepVelocities[st], x0);
    }
  }

  // Vertical pitch scrollbar (MIDI 36..96)
  renderVerticalScrollBar(surf, pal, DRect(gridRc.right - 7, gridRc.top + 1,
      gridRc.right - 1, gridRc.bottom - 1), 96 - topNote, numRows, 60);

  // Playhead triangle & vertical orange line in Piano Roll
  const double prBpm = (model && model.bpm > 20.0) ? model.bpm : 140.0;
  const double prBeats = (model ? model.playheadPosSec : 0.0) * (prBpm / 60.0);
  const float prPhX = gridRc.left + cast(float)(prBeats * 4.0) * stepW;
  if (prPhX >= gridRc.left && prPhX <= gridRc.right) {
    drawPlayheadTriangle(c, prPhX, rulerRc.bottom - 7.0f, pal.accentOrange);
    c.fillStyle(withAlpha(pal.accentOrange, 210));
    c.fillRect(prPhX, rulerRc.bottom, 1.5f, gridRc.height);
  }
}

/// Renders the FL Studio 2026 Studio Mixer (Master + Scrollable Inserts 1..12 + Right FX Slot Rack).
void renderMixerView(ref Canvas c, ref ImageRef!RGBA surf, ref DFontBank fonts,
    ref const DPalette pal, const(TransportModel)* model, DRect rc, bool active,
    ref ViewHitLists hits, int mixerScroll = 0) {
  auto ch = drawWindowFrameChrome(c, surf, fonts, rc, "Mixer — Master",
      active, pal.accentCyan, pal, true);
  DRect body = ch.bodyRc;
  hits.windowCloses ~= ViewHitLists.WindowCloseHit(ch.closeRc, 4);
  hits.windowChromes ~= ViewHitLists.WindowChromeHit(4, rc, ch.headerRc,
      ch.maxRc, ch.closeRc, ch.resizeRc);

  // Split: Left Mixer Strips (with bottom horizontal scrollbar) | Right FX Slot Rack (138px if wide enough)
  const int fxW = body.width > 480 ? 138 : 0;
  const int sbH = 8;
  DRect stripsRc = DRect(body.left + 4, body.top + 4, fxW > 0 ?
      body.right - fxW - 6 : body.right - 4, body.bottom - sbH - 4);
  const int numStrips = stripsRc.width > 420 ? 9 : (stripsRc.width > 280 ? 7 : 5);
  const int visInserts = numStrips - 1;
  int mScroll = mixerScroll;
  if (mScroll < 0)
    mScroll = 0;
  if (12 > visInserts && mScroll > 12 - visInserts)
    mScroll = 12 - visInserts;
  if (12 <= visInserts)
    mScroll = 0;
  const int gap = 3;
  const int sw = (stripsRc.width - gap * (numStrips - 1)) / numStrips;

  foreach (slotIdx; 0 .. numStrips) {
    const int si = (slotIdx == 0) ? 0 : (mScroll + slotIdx);
    const int sx = stripsRc.left + slotIdx * (sw + gap);
    DRect sRc = DRect(sx, stripsRc.top, sx + sw, stripsRc.bottom);
    const bool isMaster = si == 0;
    const bool sel = model && model.selectedMixerInsert == si;
    drawHardwareCard(c, sRc, sel ? pal.bgControl : pal.bgPanelTop,
        pal.bgPanelBot, sel ? pal.accentOrange : (isMaster ? pal.accentAmber
          : pal.borderSubtle), 3.0f);

    float vol = isMaster ? 0.82f : 0.76f;
    float pan = 0.0f;
    float mL = 0.0f;
    float mR = 0.0f;
    bool muted = false;
    bool solo = false;
    string lbl = isMaster ? "MST" : format("I%d", si);
    if (model) {
      foreach (const ref tr; model.tracks) {
        if (tr.index == si) {
          vol = tr.volume;
          pan = tr.pan;
          mL = tr.peakL;
          mR = tr.peakR;
          muted = tr.muted;
          solo = tr.soloed;
          if (!isMaster && tr.name.length > 0 && tr.name.length <= 5)
            lbl = tr.name;
          break;
        }
      }
    }

    drawTextCenter(surf, fonts.bold, DRect(sRc.left, sRc.top + 2, sRc.right,
        sRc.top + 16), lbl, 9.0f, isMaster ? pal.accentAmber : pal.accentCyan);

    // Mute / Solo buttons
    const int btnY0 = sRc.top + 17;
    const int btnY1 = btnY0 + 15;
    const int halfW = (sRc.width - 6) / 2;
    DRect mRc = DRect(sRc.left + 2, btnY0, sRc.left + 2 + halfW, btnY1);
    DRect soRc = DRect(mRc.right + 2, btnY0, sRc.right - 2, btnY1);
    drawRoundedRect(c, mRc, 2.0f, muted ? pal.accentRed : pal.bgControl, muted ?
        pal.accentRed : pal.borderSubtle, 0.8f);
    drawTextCenter(surf, fonts.bold, mRc, "M", 8.0f, muted ? RGBA(16, 18, 22, 255) : pal
        .fgMuted);
    drawRoundedRect(c, soRc, 2.0f, solo ? pal.accentAmber : pal.bgControl, solo ?
        pal.accentAmber : pal.borderSubtle, 0.8f);
    drawTextCenter(surf, fonts.bold, soRc, "S", 8.0f, solo ? RGBA(16, 18, 22, 255) : pal
        .fgMuted);

    // Mini Pan PBR knob
    const float panY = btnY1 + 12.0f;
    drawPbrKnob(c, sRc.midX, panY, 8.0f, (pan + 1.0f) * 0.5f, pal.accentCyan, true);

    // Vertical Fader + Stereo Peak Meter
    DRect faderRc = DRect(sRc.left + 3, cast(int)panY + 12, sRc.right - 13, sRc
        .bottom - 4);
    drawVerticalFaderBar(c, faderRc, clamp01(vol), isMaster ? pal.accentAmber : pal
        .accentCyan);

    DRect meterRc = DRect(sRc.right - 11, faderRc.top + 2, sRc.right - 3, faderRc
        .bottom - 2);
    c.fillStyle(pal.bgOled);
    c.fillRect(meterRc.left, meterRc.top, meterRc.width, meterRc.height);
    const int mw = (meterRc.width - 1) / 2;
    const float lh = clamp01(mL) * meterRc.height;
    const float rh = clamp01(mR) * meterRc.height;
    if (lh > 1.0f) {
      c.fillStyle(mL > 0.88f ? pal.accentRed : pal.accentGreen);
      c.fillRect(meterRc.left, meterRc.bottom - lh, mw, lh);
    }
    if (rh > 1.0f) {
      c.fillStyle(mR > 0.88f ? pal.accentRed : pal.accentGreen);
      c.fillRect(meterRc.left + mw + 1, meterRc.bottom - rh, mw, rh);
    }

    hits.mixerStrips ~= ViewHitLists.MixerStripHit(faderRc, mRc, soRc,
        DRect(sRc.left, sRc.top, sRc.right, btnY0), si);
  }

  // Horizontal insert scrollbar
  renderHorizontalScrollBar(surf, pal, DRect(stripsRc.left, stripsRc.bottom + 2,
      stripsRc.right, body.bottom - 2), mScroll, visInserts, 12);

  // Right-side FX Slot Rack
  if (fxW > 0) {
    DRect fxRc = DRect(stripsRc.right + 4, body.top + 4, body.right - 4, body
        .bottom - 4);
    drawHardwareCard(c, fxRc, pal.bgPanelBot, pal.bgOled, pal.borderSubtle, 3.0f, true);
    const int selIns = model ? model.selectedMixerInsert : 0;
    drawTextLeft(surf, fonts.bold, DRect(fxRc.left + 4, fxRc.top + 2,
        fxRc.right - 4, fxRc.top + 18), format("FX SLOTS (I%d)", selIns), 8.8f,
        pal.accentOrange, 2.0f);

    const(TrackStripState)* selTr = null;
    if (model) {
      foreach (const ref tr; model.tracks) {
        if (tr.index == selIns) {
          selTr = &tr;
          break;
        }
      }
    }
    int fy = fxRc.top + 22;
    foreach (slot; 0 .. 8) {
      if (fy + 18 > fxRc.bottom - 4)
        break;
      DRect slRc = DRect(fxRc.left + 4, fy, fxRc.right - 4, fy + 16);
      string sName = format("Slot %d  (empty)", slot + 1);
      bool hasFx = false;
      if (selTr !is null && slot < cast(int)selTr.plugins.length) {
        sName = selTr.plugins[slot].name;
        hasFx = true;
      }
      drawRoundedRect(c, slRc, 2.0f, hasFx ? pal.bgControl : pal.bgToolbarWell,
          hasFx ? pal.accentCyan : pal.borderSubtle, 0.8f);
      drawLedDot(c, slRc.left + 7.0f, slRc.midY, 2.5f, hasFx, pal.accentGreen);
      drawTextLeft(surf, hasFx ? fonts.bold : fonts.regular, DRect(slRc.left + 13,
          slRc.top, slRc.right - 2, slRc.bottom), sName, 8.5f, hasFx ? pal.fgText : pal
          .fgDim, 1.0f);
      fy += 19;
    }
  }
}
