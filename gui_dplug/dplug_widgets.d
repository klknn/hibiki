module gui_dplug.dplug_widgets;

import dplug.canvas : Canvas;
import dplug.graphics.color : RGBA;
import dplug.graphics.image : ImageRef;
import gui_d.theme : FlThemeId;
import gui_d.transport_model : TransportModel;
import gui_dplug.dplug_theme : clamp01, DFontBank, DPalette, drawHardwareCard,
  drawLedDot,
  drawRoundedRect, drawTextCenter, drawTextLeft, DRect, fillRectFast, withAlpha;
import std.format : format;

/// Reusable single-line text input field (`SDL_TEXTINPUT` + Backspace/Enter/Escape).
struct DTextField {
  string text;
  string placeholder;
  bool focused = false;
  DRect lastRc;

  void appendUtf8(const(char)[] utf8) {
    if (utf8.length == 0 || text.length >= 120)
      return;
    foreach (char ch; utf8) {
      if (ch >= 0x20 && ch != 0x7F) {
        text ~= ch;
      }
    }
  }

  void backspace() {
    if (text.length == 0)
      return;
    // Strip one UTF-8 code point cleanly from end
    size_t i = text.length - 1;
    while (i > 0 && (cast(ubyte)text[i] & 0xC0) == 0x80)
      --i;
    text = text[0 .. i];
  }

  void clear() {
    text = "";
  }

  void render(ref Canvas c, ref ImageRef!RGBA surf, ref DFontBank fonts,
      ref const DPalette pal, DRect rc) {
    lastRc = rc;
    drawRoundedRect(c, rc, 3.0f, pal.bgOled, focused ? pal.accentOrange
        : pal.borderSubtle, focused ? 1.5f : 1.0f);
    const bool empty = text.length == 0;
    const string shown = empty ? placeholder : (focused ? (text ~ "|") : text);
    drawTextLeft(surf, empty ? fonts.regular : fonts.bold, DRect(rc.left + 4,
        rc.top, rc.right - 4, rc.bottom), shown, 9.5f, empty ? pal.fgDim : pal
        .fgText, 2.0f);
  }
}

/// Renders a slim vertical scrollbar track + proportional thumb when `totalItems > visibleItems`.
void renderVerticalScrollBar(ref ImageRef!RGBA surf, ref const DPalette pal,
    DRect trackRc, int scrollOffset, int visibleItems, int totalItems) nothrow @nogc {
  if (totalItems <= visibleItems || visibleItems <= 0 || trackRc.height < 16)
    return;
  fillRectFast(surf, trackRc.left, trackRc.top, trackRc.width, trackRc.height,
      withAlpha(pal.bgOled, 180));
  const int maxScroll = totalItems - visibleItems;
  int clamped = scrollOffset;
  if (clamped < 0)
    clamped = 0;
  if (clamped > maxScroll)
    clamped = maxScroll;
  int thumbH = (trackRc.height * visibleItems) / totalItems;
  if (thumbH < 18)
    thumbH = 18;
  const int travel = trackRc.height - thumbH;
  const int thumbY = trackRc.top + (maxScroll > 0 ? (travel * clamped) / maxScroll : 0);
  fillRectFast(surf, trackRc.left + 1, thumbY, trackRc.width - 2, thumbH, pal
      .borderLight);
}

/// Renders a slim horizontal scrollbar track + proportional thumb when `totalItems > visibleItems`.
void renderHorizontalScrollBar(ref ImageRef!RGBA surf, ref const DPalette pal,
    DRect trackRc, int scrollOffset, int visibleItems, int totalItems) nothrow @nogc {
  if (totalItems <= visibleItems || visibleItems <= 0 || trackRc.width < 16)
    return;
  fillRectFast(surf, trackRc.left, trackRc.top, trackRc.width, trackRc.height,
      withAlpha(pal.bgOled, 180));
  const int maxScroll = totalItems - visibleItems;
  int clamped = scrollOffset;
  if (clamped < 0)
    clamped = 0;
  if (clamped > maxScroll)
    clamped = maxScroll;
  int thumbW = (trackRc.width * visibleItems) / totalItems;
  if (thumbW < 22)
    thumbW = 22;
  const int travel = trackRc.width - thumbW;
  const int thumbX = trackRc.left + (maxScroll > 0 ? (travel * clamped) / maxScroll : 0);
  fillRectFast(surf, thumbX, trackRc.top + 1, thumbW, trackRc.height - 2, pal
      .borderLight);
}

/// Modal dialog kind for Save/Load/Rename/Settings overlays.
enum DModalKind {
  NONE,
  SAVE_PROJECT,
  LOAD_PROJECT,
  RENAME_PATTERN,
  SETTINGS,
}

/// Hit targets & state for the active modal overlay.
struct DModalDialog {
  DModalKind kind = DModalKind.NONE;
  string title;
  string prompt;
  DTextField input;

  DRect boxRc;
  DRect okRc;
  DRect cancelRc;
  DRect[4] themeRcs;
  DRect[3] latencyRcs;
  DRect ghostRc;
  DRect loopRc;

  bool isOpen() const pure nothrow @nogc @safe {
    return kind != DModalKind.NONE;
  }

  void openTextPrompt(DModalKind k, string ttl, string prmpt, string initialText) {
    kind = k;
    title = ttl;
    prompt = prmpt;
    input.text = initialText;
    input.placeholder = prmpt;
    input.focused = true;
  }

  void openSettings() {
    kind = DModalKind.SETTINGS;
    title = "Studio Settings";
    prompt = "Audio, Theme & Editor Preferences";
    input.focused = false;
  }

  void close() {
    kind = DModalKind.NONE;
    input.focused = false;
  }

  void render(ref Canvas c, ref ImageRef!RGBA surf, ref DFontBank fonts,
      ref const DPalette pal, const(TransportModel)* model) {
    if (!isOpen())
      return;
    // Dimmed modal backdrop
    fillRectFast(surf, 0, 0, surf.w, surf.h, RGBA(8, 10, 14, 155));

    const int mw = kind == DModalKind.SETTINGS ? 460 : 420;
    const int mh = kind == DModalKind.SETTINGS ? 276 : 164;
    const int mx = (surf.w - mw) / 2;
    const int my = (surf.h - mh) / 2;
    boxRc = DRect(mx, my, mx + mw, my + mh);

    // Shadow + hardware frame
    fillRectFast(surf, boxRc.left + 5, boxRc.top + 6, mw, mh, RGBA(0, 0, 0, 120));
    drawHardwareCard(c, boxRc, pal.bgPanelTop, pal.bgWindow, pal.accentOrange, 6.0f);

    // Header bar
    DRect hdrRc = DRect(boxRc.left + 1, boxRc.top + 1, boxRc.right - 1, boxRc.top + 28);
    fillRectFast(surf, hdrRc.left, hdrRc.top, hdrRc.width, hdrRc.height, pal
        .bgWindowHeaderActive);
    fillRectFast(surf, hdrRc.left, hdrRc.top, hdrRc.width, 2, pal.accentOrange);
    drawLedDot(c, hdrRc.left + 12.0f, hdrRc.midY, 3.5f, true, pal.accentOrange);
    drawTextLeft(surf, fonts.bold, DRect(hdrRc.left + 20, hdrRc.top,
        hdrRc.right - 12, hdrRc.bottom), title, 11.5f, pal.fgText, 2.0f);

    if (kind == DModalKind.SETTINGS) {
      // Theme picker row
      int y = hdrRc.bottom + 12;
      drawTextLeft(surf, fonts.bold, DRect(boxRc.left + 14, y, boxRc.right - 14,
          y + 16), "UI THEME", 9.0f, pal.fgMuted, 2.0f);
      y += 20;
      static immutable string[4] TNAMES = [
        "FL Dark", "Ultramarine", "Mint", "Warm Amber"
      ];
      static immutable FlThemeId[4] TIDS = [
        FlThemeId.DEFAULT_DARK, FlThemeId.ULTRAMARINE, FlThemeId.MIDNIGHT_MINT,
        FlThemeId.WARM_AMBER,
      ];
      const int tw = (mw - 28 - 12) / 4;
      foreach (i; 0 .. 4) {
        DRect tr = DRect(boxRc.left + 14 + cast(int)i * (tw + 4), y,
            boxRc.left + 14 + cast(int)i * (tw + 4) + tw, y + 26);
        themeRcs[i] = tr;
        const bool on = model && model.themeId == TIDS[i];
        drawRoundedRect(c, tr, 3.0f, on ? pal.accentOrange : pal.bgControl, on ?
            pal.accentOrange : pal.borderSubtle, 1.0f);
        drawTextCenter(surf, fonts.bold, tr, TNAMES[i], 9.2f, on ? RGBA(16,
            18, 22, 255) : pal.fgText);
      }

      // Audio buffer latency row
      y += 38;
      drawTextLeft(surf, fonts.bold, DRect(boxRc.left + 14, y, boxRc.right - 14,
          y + 16), "AUDIO BUFFER LATENCY", 9.0f, pal.fgMuted, 2.0f);
      y += 20;
      static immutable int[3] LATS = [5, 10, 20];
      const int lw = (mw - 28 - 8) / 3;
      foreach (i; 0 .. 3) {
        DRect lr = DRect(boxRc.left + 14 + cast(int)i * (lw + 4), y,
            boxRc.left + 14 + cast(int)i * (lw + 4) + lw, y + 26);
        latencyRcs[i] = lr;
        const bool on = model && model.bufferLatencyMs == LATS[i];
        drawRoundedRect(c, lr, 3.0f, on ? pal.accentCyan : pal.bgControl, on ?
            pal.accentCyan : pal.borderSubtle, 1.0f);
        drawTextCenter(surf, fonts.bold, lr, format("%d ms", LATS[i]), 9.5f,
            on ? RGBA(16, 18, 22, 255) : pal.fgText);
      }

      // Editor toggles row (Ghost Notes + Loop)
      y += 40;
      const int hw = (mw - 28 - 8) / 2;
      ghostRc = DRect(boxRc.left + 14, y, boxRc.left + 14 + hw, y + 28);
      loopRc = DRect(ghostRc.right + 8, y, boxRc.right - 14, y + 28);
      const bool ghostOn = model && model.ghostNotesEnabled;
      const bool loopOn = model && model.loopEnabled;
      drawRoundedRect(c, ghostRc, 3.0f, ghostOn ? pal.accentGreen
          : pal.bgControl, ghostOn ? pal.accentGreen : pal.borderSubtle, 1.0f);
      drawTextCenter(surf, fonts.bold, ghostRc, ghostOn ?
          "Ghost Notes: ON" : "Ghost Notes: OFF",
          9.5f, ghostOn ? RGBA(16, 18, 22, 255) : pal.fgText);
      drawRoundedRect(c, loopRc, 3.0f, loopOn ? pal.accentAmber : pal.bgControl,
          loopOn ? pal.accentAmber : pal.borderSubtle, 1.0f);
      drawTextCenter(surf, fonts.bold, loopRc, loopOn ?
          "Loop Playback: ON" : "Loop Playback: OFF",
          9.5f, loopOn ? RGBA(16, 18, 22, 255) : pal.fgText);
    } else {
      // Text prompt body
      drawTextLeft(surf, fonts.regular, DRect(boxRc.left + 14, hdrRc.bottom + 12,
          boxRc.right - 14, hdrRc.bottom + 30), prompt, 10.0f, pal.fgMuted, 2.0f);
      DRect inRc = DRect(boxRc.left + 14, hdrRc.bottom + 36, boxRc.right - 14, hdrRc
          .bottom + 66);
      input.render(c, surf, fonts, pal, inRc);
    }

    // Bottom OK / Cancel buttons
    const int btnW = 92;
    const int btnH = 28;
    const int by = boxRc.bottom - btnH - 12;
    okRc = DRect(boxRc.right - 14 - btnW, by, boxRc.right - 14, by + btnH);
    cancelRc = DRect(okRc.left - 8 - btnW, by, okRc.left - 8, by + btnH);
    drawRoundedRect(c, cancelRc, 4.0f, pal.bgControl, pal.borderSubtle, 1.0f);
    drawTextCenter(surf, fonts.bold, cancelRc, kind == DModalKind.SETTINGS ?
        "CLOSE" : "CANCEL", 9.8f, pal.fgText);
    if (kind != DModalKind.SETTINGS) {
      drawRoundedRect(c, okRc, 4.0f, pal.accentOrange, pal.accentOrange, 1.0f);
      drawTextCenter(surf, fonts.bold, okRc, "OK", 9.8f, RGBA(16, 18, 22, 255));
    } else {
      okRc = DRect.init;
    }
  }
}
