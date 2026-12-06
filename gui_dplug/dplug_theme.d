module gui_dplug.dplug_theme;

import core.stdc.math : cosf, sinf, sqrtf;
import dplug.canvas : Canvas, CanvasGradient, FillRule;
import dplug.graphics.color : RGBA;
import dplug.graphics.font : fillText, Font, HorizontalAlignment, VerticalAlignment;
import dplug.graphics.image : ImageRef;
import gui_d.theme : FlPalette;

/// Axis-aligned integer rectangle used across `gui_dplug` layout and hit-testing.
struct DRect {
  int left = 0;
  int top = 0;
  int right = 0;
  int bottom = 0;

  @property int width() const pure nothrow @nogc @safe {
    return right > left ? (right - left) : 0;
  }

  @property int height() const pure nothrow @nogc @safe {
    return bottom > top ? (bottom - top) : 0;
  }

  @property int midX() const pure nothrow @nogc @safe {
    return (left + right) / 2;
  }

  @property int midY() const pure nothrow @nogc @safe {
    return (top + bottom) / 2;
  }

  bool contains(int x, int y) const pure nothrow @nogc @safe {
    return x >= left && x < right && y >= top && y < bottom;
  }
}

/// Converts `0x00RRGGBB` color from `gui_d.theme.FlPalette` to `dplug.graphics.color.RGBA`.
RGBA rgbToRgba(uint rgb, ubyte a = 255) pure nothrow @nogc @safe {
  return RGBA(cast(ubyte)((rgb >> 16) & 0xFF), cast(ubyte)((rgb >> 8) & 0xFF),
      cast(ubyte)(rgb & 0xFF), a);
}

/// Studio PBR / FL Studio 2026 color palette for `gui_dplug` synchronized with `gui_d.theme.FlPalette`.
struct DPalette {
  RGBA bgRoot = RGBA(27, 31, 36, 255); // bgDesktop
  RGBA bgToolbar = RGBA(45, 50, 58, 255);
  RGBA bgToolbarWell = RGBA(36, 41, 49, 255);
  RGBA bgWindow = RGBA(42, 47, 55, 255);
  RGBA bgWindowHeader = RGBA(36, 41, 48, 255);
  RGBA bgWindowHeaderActive = RGBA(52, 59, 69, 255);
  RGBA bgPanelTop = RGBA(49, 55, 64, 255);
  RGBA bgPanelBot = RGBA(39, 44, 52, 255);
  RGBA bgCardTop = RGBA(52, 58, 68, 255);
  RGBA bgCardBot = RGBA(42, 47, 55, 255);
  RGBA bgOled = RGBA(22, 26, 32, 255);
  RGBA bgControl = RGBA(58, 65, 76, 255);
  RGBA borderSubtle = RGBA(66, 74, 86, 255);
  RGBA borderStrong = RGBA(21, 24, 28, 255);
  RGBA borderLight = RGBA(94, 106, 124, 190);
  RGBA fgText = RGBA(232, 236, 242, 255);
  RGBA fgMuted = RGBA(150, 160, 172, 255);
  RGBA fgDim = RGBA(102, 112, 124, 255);
  RGBA accentOrange = RGBA(255, 143, 45, 255);
  RGBA accentCyan = RGBA(62, 214, 196, 255);
  RGBA accentAmber = RGBA(255, 190, 59, 255);
  RGBA accentGreen = RGBA(76, 224, 122, 255);
  RGBA accentPurple = RGBA(155, 114, 207, 255);
  RGBA accentRed = RGBA(242, 76, 76, 255);
  RGBA accentBlue = RGBA(82, 148, 226, 255);
  RGBA stepGroupA = RGBA(66, 73, 84, 255);
  RGBA stepGroupB = RGBA(92, 73, 78, 255);
  RGBA stepActive = RGBA(216, 220, 228, 255);
  RGBA ledOff = RGBA(29, 33, 39, 255);
  RGBA clipPattern = RGBA(56, 87, 112, 255);
  RGBA clipAudio = RGBA(41, 91, 85, 255);
  RGBA clipAutomation = RGBA(89, 67, 109, 255);
  RGBA noteFill = RGBA(108, 224, 134, 255);

  static DPalette fromFlPalette(FlPalette fl) pure nothrow @nogc @safe {
    DPalette p;
    p.bgRoot = rgbToRgba(fl.bgDesktop);
    p.bgToolbar = rgbToRgba(fl.bgToolbar);
    p.bgToolbarWell = rgbToRgba(fl.bgToolbarWell);
    p.bgWindow = rgbToRgba(fl.bgWindow);
    p.bgWindowHeader = rgbToRgba(fl.bgWindowHeader);
    p.bgWindowHeaderActive = rgbToRgba(fl.bgWindowHeaderActive);
    p.bgPanelTop = rgbToRgba(fl.bgPanel);
    p.bgPanelBot = rgbToRgba(fl.bgPanelAlt);
    p.bgCardTop = rgbToRgba(fl.bgPanel);
    p.bgCardBot = rgbToRgba(fl.bgWindow);
    p.bgOled = rgbToRgba(fl.bgLcd);
    p.bgControl = rgbToRgba(fl.bgControl);
    p.borderSubtle = rgbToRgba(fl.borderSubtle);
    p.borderStrong = rgbToRgba(fl.borderStrong);
    p.borderLight = rgbToRgba(fl.bgControlHover, 200);
    p.fgText = rgbToRgba(fl.fgText);
    p.fgMuted = rgbToRgba(fl.fgMuted);
    p.fgDim = rgbToRgba(fl.fgDim);
    p.accentOrange = rgbToRgba(fl.accentOrange);
    p.accentCyan = rgbToRgba(fl.accentCyan);
    p.accentAmber = rgbToRgba(fl.accentAmber);
    p.accentGreen = rgbToRgba(fl.accentGreen);
    p.accentPurple = rgbToRgba(fl.accentPurple);
    p.accentRed = rgbToRgba(fl.accentRed);
    p.accentBlue = rgbToRgba(fl.accentBlue);
    p.stepGroupA = rgbToRgba(fl.stepGroupA);
    p.stepGroupB = rgbToRgba(fl.stepGroupB);
    p.stepActive = rgbToRgba(fl.stepActive);
    p.ledOff = rgbToRgba(fl.ledOff);
    p.clipPattern = rgbToRgba(fl.clipPattern);
    p.clipAudio = rgbToRgba(fl.clipAudio);
    p.clipAutomation = rgbToRgba(fl.clipAutomation);
    p.noteFill = rgbToRgba(fl.noteFill);
    return p;
  }
}

/// Holds bundled `dplug.graphics.font.Font` instances loaded via `string_imports` (zero FreeType).
struct DFontBank {
  Font regular;
  Font bold;

  void ensureLoaded() {
    if (regular is null) {
      static immutable ubyte[] REG_DATA = cast(immutable(ubyte)[])import("BIZUDPGothic-Regular.ttf");
      regular = new Font(cast(ubyte[])REG_DATA.dup);
    }
    if (bold is null) {
      static immutable ubyte[] BOLD_DATA = cast(immutable(ubyte)[])import("BIZUDPGothic-Bold.ttf");
      bold = new Font(cast(ubyte[])BOLD_DATA.dup);
    }
  }
}

/// Clamps float to `[0.0f, 1.0f]`.
float clamp01(float v) pure nothrow @nogc @safe {
  if (v < 0.0f)
    return 0.0f;
  if (v > 1.0f)
    return 1.0f;
  return v;
}

/// Returns RGBA with overridden alpha.
RGBA withAlpha(RGBA c, ubyte a) pure nothrow @nogc @safe {
  return RGBA(c.r, c.g, c.b, a);
}

/// Traces a rounded rectangle path onto `canvas`.
void traceRoundedRect(ref Canvas c, float x, float y, float w, float h, float r) nothrow @nogc {
  if (w <= 0 || h <= 0)
    return;
  float rad = r;
  if (rad > w * 0.5f)
    rad = w * 0.5f;
  if (rad > h * 0.5f)
    rad = h * 0.5f;
  if (rad < 0.5f) {
    c.beginPath();
    c.moveTo(x, y);
    c.lineTo(x + w, y);
    c.lineTo(x + w, y + h);
    c.lineTo(x, y + h);
    c.closePath();
    return;
  }
  enum float PI_F = 3.14159265f;
  enum float HALF_PI = 1.57079632f;
  c.beginPath();
  c.moveTo(x + rad, y);
  c.lineTo(x + w - rad, y);
  c.arc(x + w - rad, y + rad, rad, -HALF_PI, 0.0f);
  c.lineTo(x + w, y + h - rad);
  c.arc(x + w - rad, y + h - rad, rad, 0.0f, HALF_PI);
  c.lineTo(x + rad, y + h);
  c.arc(x + rad, y + h - rad, rad, HALF_PI, PI_F);
  c.lineTo(x, y + rad);
  c.arc(x + rad, y + rad, rad, PI_F, PI_F + HALF_PI);
  c.closePath();
}

/// Draws a filled rounded rectangle with solid color.
void drawRoundedRect(ref Canvas c, DRect rc, float radius, RGBA col) nothrow @nogc {
  if (rc.width <= 0 || rc.height <= 0)
    return;
  c.fillStyle(col);
  traceRoundedRect(c, rc.left, rc.top, rc.width, rc.height, radius);
  c.fill();
}

/// Draws a filled rounded rectangle with a crisp border ring.
void drawRoundedRect(ref Canvas c, DRect rc, float radius, RGBA fillCol,
    RGBA borderCol, float borderWidth) nothrow @nogc {
  if (rc.width <= 0 || rc.height <= 0)
    return;
  c.fillStyle(borderCol);
  traceRoundedRect(c, rc.left, rc.top, rc.width, rc.height, radius);
  c.fill();
  const float bw = borderWidth > 0.5f ? borderWidth : 1.0f;
  if (rc.width > bw * 2 && rc.height > bw * 2) {
    c.fillStyle(fillCol);
    traceRoundedRect(c, rc.left + bw, rc.top + bw, rc.width - bw * 2,
        rc.height - bw * 2, radius > bw ? radius - bw : 0.0f);
    c.fill();
  }
}

/// Draws a metallic hardware card with vertical gradient, subtle drop shadow, and top accent edge.
void drawHardwareCard(ref Canvas c, DRect rc, RGBA topCol, RGBA botCol,
    RGBA borderCol, float radius = 6.0f, bool recessed = false) nothrow @nogc {
  if (rc.width <= 2 || rc.height <= 2)
    return;
  if (!recessed) {
    // Soft ambient shadow beneath raised card
    c.fillStyle(RGBA(0, 0, 0, 85));
    traceRoundedRect(c, rc.left + 1.0f, rc.top + 2.0f, rc.width, rc.height, radius);
    c.fill();
  }
  // Outer border shell
  c.fillStyle(borderCol);
  traceRoundedRect(c, rc.left, rc.top, rc.width, rc.height, radius);
  c.fill();

  // Inner metallic vertical gradient
  auto grad = c.createLinearGradient(rc.left, rc.top + 1.0f, rc.left, rc.bottom - 1.0f);
  grad.addColorStop(0.0f, topCol);
  grad.addColorStop(1.0f, botCol);
  c.fillStyle(grad);
  traceRoundedRect(c, rc.left + 1.0f, rc.top + 1.0f, rc.width - 2.0f,
      rc.height - 2.0f, radius > 1.0f ? radius - 1.0f : 0.0f);
  c.fill();

  if (!recessed) {
    // Subtle top specular hairline
    c.fillStyle(RGBA(255, 255, 255, 18));
    c.fillRect(rc.left + radius, rc.top + 1.0f, rc.width > radius * 2 ?
        rc.width - radius * 2 : 0.0f, 1.0f);
  }
}

/// Draws a smooth anti-aliased thick line segment as a filled quad on `Canvas`.
void drawSegment(ref Canvas c, float x0, float y0, float x1, float y1, float thickness,
    RGBA col) nothrow @nogc {
  const float dx = x1 - x0;
  const float dy = y1 - y0;
  const float len = sqrtf(dx * dx + dy * dy);
  if (len < 0.001f)
    return;
  const float nx = (-dy / len) * (thickness * 0.5f);
  const float ny = (dx / len) * (thickness * 0.5f);
  c.fillStyle(col);
  c.beginPath();
  c.moveTo(x0 + nx, y0 + ny);
  c.lineTo(x1 + nx, y1 + ny);
  c.lineTo(x1 - nx, y1 - ny);
  c.lineTo(x0 - nx, y0 - ny);
  c.closePath();
  c.fill();
}

/// Draws a smooth anti-aliased annular arc ring (`startDeg` -> `endDeg`, clockwise from 3 o'clock).
void drawArcRing(ref Canvas c, float cx, float cy, float rOuter, float rInner,
    float startDeg, float endDeg, RGBA col) nothrow @nogc {
  if (rOuter <= rInner || endDeg <= startDeg + 0.2f)
    return;
  enum float DEG2RAD = 0.0174532925f;
  const int steps = cast(int)((endDeg - startDeg) / 7.5f) + 4;
  c.fillStyle(col);
  c.beginPath();
  foreach (i; 0 .. steps + 1) {
    const float deg = startDeg + (endDeg - startDeg) * (cast(float)i / cast(float)steps);
    const float rad = deg * DEG2RAD;
    const float px = cx + cosf(rad) * rOuter;
    const float py = cy + sinf(rad) * rOuter;
    if (i == 0)
      c.moveTo(px, py);
    else
      c.lineTo(px, py);
  }
  for (int i = steps; i >= 0; --i) {
    const float deg = startDeg + (endDeg - startDeg) * (cast(float)i / cast(float)steps);
    const float rad = deg * DEG2RAD;
    c.lineTo(cx + cosf(rad) * rInner, cy + sinf(rad) * rInner);
  }
  c.closePath();
  c.fill();
}

/// Draws a PBR-inspired machined metallic rotary knob with glowing value arc and pointer.
void drawPbrKnob(ref Canvas c, float cx, float cy, float r, float normVal,
    RGBA accent, bool bipolar = false) nothrow @nogc {
  if (r < 5.0f)
    return;
  const float v = clamp01(normVal);
  // Track arc background (135 deg .. 405 deg)
  drawArcRing(c, cx, cy, r + 3.8f, r + 1.2f, 135.0f, 405.0f, RGBA(18, 22, 30, 220));
  if (bipolar) {
    const float midDeg = 270.0f;
    const float valDeg = 135.0f + 270.0f * v;
    const float a0 = valDeg < midDeg ? valDeg : midDeg;
    const float a1 = valDeg > midDeg ? valDeg : midDeg;
    if (a1 - a0 > 2.0f) {
      drawArcRing(c, cx, cy, r + 4.8f, r + 0.6f, a0, a1, withAlpha(accent, 72));
      drawArcRing(c, cx, cy, r + 3.8f, r + 1.2f, a0, a1, accent);
    }
  } else if (v > 0.008f) {
    const float endDeg = 135.0f + 270.0f * v;
    // Soft outer halo + crisp glowing value arc
    drawArcRing(c, cx, cy, r + 4.8f, r + 0.6f, 135.0f, endDeg, withAlpha(accent, 72));
    drawArcRing(c, cx, cy, r + 3.8f, r + 1.2f, 135.0f, endDeg, accent);
  }

  // Drop shadow under knob cylinder
  c.fillStyle(RGBA(0, 0, 0, 120));
  c.fillCircle(cx + 1.2f, cy + 2.4f, r);

  // Outer machined aluminum bezel
  auto rimGrad = c.createLinearGradient(cx, cy - r, cx, cy + r);
  rimGrad.addColorStop(0.0f, RGBA(98, 110, 132, 255));
  rimGrad.addColorStop(0.5f, RGBA(44, 52, 66, 255));
  rimGrad.addColorStop(1.0f, RGBA(22, 26, 35, 255));
  c.fillStyle(rimGrad);
  c.fillCircle(cx, cy, r);

  // Recessed anodized top cap
  const float capR = r * 0.78f;
  auto capGrad = c.createLinearGradient(cx, cy - capR, cx, cy + capR);
  capGrad.addColorStop(0.0f, RGBA(52, 60, 76, 255));
  capGrad.addColorStop(1.0f, RGBA(26, 31, 41, 255));
  c.fillStyle(capGrad);
  c.fillCircle(cx, cy, capR);

  // Indicator pointer line
  const float ptrRad = (135.0f + 270.0f * v) * 0.0174532925f;
  const float cs = cosf(ptrRad);
  const float sn = sinf(ptrRad);
  drawSegment(c, cx + cs * (capR * 0.28f), cy + sn * (capR * 0.28f),
      cx + cs * (r * 0.90f), cy + sn * (r * 0.90f), 2.2f, accent);
}

/// Draws a glowing hardware LED indicator with bloom halo and specular pinpoint.
void drawLedDot(ref Canvas c, float cx, float cy, float r, bool lit, RGBA col) nothrow @nogc {
  if (lit) {
    c.fillStyle(withAlpha(col, 65));
    c.fillCircle(cx, cy, r * 2.1f);
    c.fillStyle(col);
    c.fillCircle(cx, cy, r);
    c.fillStyle(RGBA(255, 255, 255, 195));
    c.fillCircle(cx - r * 0.28f, cy - r * 0.28f, r * 0.34f);
  } else {
    c.fillStyle(RGBA(26, 32, 44, 255));
    c.fillCircle(cx, cy, r);
    c.fillStyle(RGBA(70, 82, 102, 140));
    c.fillCircle(cx - r * 0.24f, cy - r * 0.24f, r * 0.25f);
  }
}

/// Draws a tactile vertical fader bar (`0.0 = bottom`, `1.0 = top`) with glowing fill and metallic thumb.
void drawVerticalFaderBar(ref Canvas c, DRect rc, float normVal, RGBA accent) nothrow @nogc {
  if (rc.width < 6 || rc.height < 16)
    return;
  const float v = clamp01(normVal);
  const float midX = rc.midX;
  const float trkW = 6.0f;
  const float trkTop = rc.top + 4.0f;
  const float trkBot = rc.bottom - 4.0f;
  const float trkH = trkBot - trkTop;

  // Recessed groove
  c.fillStyle(RGBA(10, 13, 19, 255));
  traceRoundedRect(c, midX - trkW * 0.5f, trkTop, trkW, trkH, 3.0f);
  c.fill();

  // Glowing fill from bottom up
  const float fh = v * trkH;
  if (fh > 1.0f) {
    c.fillStyle(accent);
    traceRoundedRect(c, midX - trkW * 0.36f, trkBot - fh, trkW * 0.72f, fh, 2.0f);
    c.fill();
  }

  // Beveled metallic fader cap
  const float thumbY = trkBot - fh;
  const float tw = rc.width > 18 ? 18.0f : cast(float)rc.width;
  const float th = 8.0f;
  c.fillStyle(RGBA(0, 0, 0, 110));
  traceRoundedRect(c, midX - tw * 0.5f, thumbY - th * 0.5f + 1.5f, tw, th, 2.0f);
  c.fill();
  auto capG = c.createLinearGradient(midX, thumbY - th * 0.5f, midX, thumbY + th * 0.5f);
  capG.addColorStop(0.0f, RGBA(214, 224, 238, 255));
  capG.addColorStop(1.0f, RGBA(126, 140, 162, 255));
  c.fillStyle(capG);
  traceRoundedRect(c, midX - tw * 0.5f, thumbY - th * 0.5f, tw, th, 2.0f);
  c.fill();
  c.fillStyle(RGBA(18, 24, 34, 220));
  c.fillRect(midX - tw * 0.36f, thumbY - 0.5f, tw * 0.72f, 1.2f);
}

/// Draws text left-aligned, vertically centered inside `rc`.
void drawTextLeft(ImageRef!RGBA surf, Font fnt, DRect rc, const(char)[] text,
    float sizePx, RGBA col, float padX = 6.0f) nothrow @nogc {
  if (fnt is null || text.length == 0 || rc.width <= 0 || rc.height <= 0)
    return;
  surf.fillText(fnt, text, sizePx, 0.0f, col, rc.left + padX, rc.midY,
      HorizontalAlignment.left, VerticalAlignment.center);
}

/// Draws text centered both horizontally and vertically inside `rc`.
void drawTextCenter(ImageRef!RGBA surf, Font fnt, DRect rc, const(char)[] text,
    float sizePx, RGBA col) nothrow @nogc {
  if (fnt is null || text.length == 0 || rc.width <= 0 || rc.height <= 0)
    return;
  surf.fillText(fnt, text, sizePx, 0.0f, col, rc.midX, rc.midY,
      HorizontalAlignment.center, VerticalAlignment.center);
}

/// Hit-test chrome rects emitted by `drawWindowFrame`.
struct DWindowChrome {
  DRect bodyRc;
  DRect headerRc;
  DRect maxRc;
  DRect closeRc;
  DRect resizeRc;
}

/// Draws an FL Studio 2026 sub-window frame (24px draggable header + maximize/close + bottom-right resize grip).
DWindowChrome drawWindowFrameChrome(ref Canvas c, ref ImageRef!RGBA surf,
    ref DFontBank fonts, DRect rc, const(char)[] title, bool active,
    RGBA accentDot, ref const DPalette pal, bool floating = true) nothrow @nogc {
  DWindowChrome ch;
  const int hdrH = 24;
  if (floating) {
    c.fillStyle(RGBA(0, 0, 0, active ? 110 : 65));
    c.fillRect(rc.left + 3, rc.top + 4, rc.width, rc.height);
  }
  drawRoundedRect(c, rc, 4.0f, pal.bgWindow, active ? withAlpha(accentDot,
      160) : pal.borderStrong, 1.0f);
  DRect hdrRc = DRect(rc.left + 1, rc.top + 1, rc.right - 1, rc.top + hdrH);
  c.fillStyle(active ? pal.bgWindowHeaderActive : pal.bgWindowHeader);
  c.fillRect(hdrRc.left, hdrRc.top, hdrRc.width, hdrRc.height);
  if (active) {
    c.fillStyle(withAlpha(accentDot, 225));
    c.fillRect(hdrRc.left, hdrRc.top, hdrRc.width, 2.0f);
  }
  c.fillStyle(pal.borderStrong);
  c.fillRect(rc.left + 1, rc.top + hdrH, rc.width - 2, 1.0f);

  drawLedDot(c, hdrRc.left + 10.0f, hdrRc.midY, 3.5f, active, accentDot);
  const int rightBtnsW = floating ? 44 : 24;
  drawTextLeft(surf, fonts.bold, DRect(hdrRc.left + 18, hdrRc.top,
      hdrRc.right - rightBtnsW, hdrRc.bottom), title, 11.0f, active ?
      pal.fgText : pal.fgMuted, 2.0f);

  ch.closeRc = DRect(hdrRc.right - 22, hdrRc.top + 3, hdrRc.right - 4, hdrRc
      .bottom - 3);
  drawTextCenter(surf, fonts.bold, ch.closeRc, "x", 11.0f, pal.fgMuted);

  if (floating) {
    ch.maxRc = DRect(hdrRc.right - 42, hdrRc.top + 3, hdrRc.right - 24, hdrRc
        .bottom - 3);
    // Crisp vector maximize square
    c.fillStyle(pal.fgMuted);
    c.fillRect(ch.maxRc.midX - 4.0f, ch.maxRc.midY - 3.5f, 8.0f, 1.5f);
    c.fillRect(ch.maxRc.midX - 4.0f, ch.maxRc.midY + 2.5f, 8.0f, 1.0f);
    c.fillRect(ch.maxRc.midX - 4.0f, ch.maxRc.midY - 3.5f, 1.0f, 7.0f);
    c.fillRect(ch.maxRc.midX + 3.0f, ch.maxRc.midY - 3.5f, 1.0f, 7.0f);
    ch.headerRc = DRect(hdrRc.left, hdrRc.top, ch.maxRc.left - 2, hdrRc.bottom);
    ch.resizeRc = DRect(rc.right - 14, rc.bottom - 14, rc.right, rc.bottom);
    // Subtle diagonal resize grip lines in bottom-right corner
    drawSegment(c, rc.right - 9.0f, rc.bottom - 3.0f, rc.right - 3.0f,
        rc.bottom - 9.0f, 1.2f, pal.fgDim);
    drawSegment(c, rc.right - 5.0f, rc.bottom - 3.0f, rc.right - 3.0f,
        rc.bottom - 5.0f, 1.2f, pal.fgDim);
  } else {
    ch.headerRc = DRect(hdrRc.left, hdrRc.top, ch.closeRc.left - 2, hdrRc.bottom);
  }
  ch.bodyRc = DRect(rc.left + 1, rc.top + hdrH + 1, rc.right - 1, rc.bottom - 1);
  return ch;
}

/// Draws an FL Studio 2026 sub-window frame (24px header bar + border) and returns the inner body rect.
DRect drawWindowFrame(ref Canvas c, ref ImageRef!RGBA surf, ref DFontBank fonts,
    DRect rc, const(char)[] title, bool active, RGBA accentDot,
    ref const DPalette pal, out DRect closeRc) nothrow @nogc {
  auto ch = drawWindowFrameChrome(c, surf, fonts, rc, title, active, accentDot, pal,
      false);
  closeRc = ch.closeRc;
  return ch.bodyRc;
}

/// Draws an FL Studio playhead downward triangle at `(x, topY)`.
void drawPlayheadTriangle(ref Canvas c, float x, float topY, RGBA col) nothrow @nogc {
  c.fillStyle(col);
  c.beginPath();
  c.moveTo(x - 5.0f, topY);
  c.lineTo(x + 5.0f, topY);
  c.lineTo(x, topY + 7.0f);
  c.closePath();
  c.fill();
}
