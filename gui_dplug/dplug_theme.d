module gui_dplug.dplug_theme;

import core.stdc.math : cosf, sinf, sqrtf;
import dplug.canvas : Canvas, CanvasGradient, FillRule;
import dplug.graphics.color : RGBA;
import dplug.graphics.font : fillText, Font, HorizontalAlignment, VerticalAlignment;
import dplug.graphics.image : ImageRef;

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

/// Studio PBR / Hardware-inspired dark anodized color palette for `gui_dplug`.
struct DPalette {
  RGBA bgRoot = RGBA(15, 18, 24, 255);
  RGBA bgPanelTop = RGBA(34, 40, 52, 255);
  RGBA bgPanelBot = RGBA(24, 28, 37, 255);
  RGBA bgCardTop = RGBA(38, 45, 58, 255);
  RGBA bgCardBot = RGBA(28, 33, 44, 255);
  RGBA bgOled = RGBA(10, 13, 19, 255);
  RGBA bgControl = RGBA(44, 52, 66, 255);
  RGBA borderSubtle = RGBA(54, 64, 82, 255);
  RGBA borderLight = RGBA(78, 92, 118, 190);
  RGBA fgText = RGBA(232, 238, 248, 255);
  RGBA fgMuted = RGBA(140, 154, 178, 255);
  RGBA accentCyan = RGBA(50, 184, 255, 255);
  RGBA accentAmber = RGBA(245, 158, 11, 255);
  RGBA accentGreen = RGBA(52, 211, 153, 255);
  RGBA accentPurple = RGBA(167, 139, 250, 255);
  RGBA accentRed = RGBA(244, 63, 94, 255);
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
void drawPbrKnob(ref Canvas c, float cx, float cy, float r, float normVal, RGBA accent) nothrow @nogc {
  if (r < 5.0f)
    return;
  const float v = clamp01(normVal);
  // Track arc background (135 deg .. 405 deg)
  drawArcRing(c, cx, cy, r + 3.8f, r + 1.2f, 135.0f, 405.0f, RGBA(18, 22, 30, 220));
  if (v > 0.008f) {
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
