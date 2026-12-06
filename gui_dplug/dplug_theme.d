module gui_dplug.dplug_theme;

import core.stdc.math : cosf, sinf, sqrtf;
import dplug.canvas : Canvas, CanvasGradient, FillRule;
import dplug.graphics.color : RGBA;
import dplug.graphics.font : fillText, Font, HorizontalAlignment, VerticalAlignment;
import dplug.graphics.image : ImageRef, OwnedImage, toRef;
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

/// Thread-local active framebuffer surface for fast direct-scanline primitives & sprite blitting.
private ImageRef!RGBA gFastSurf;

void setFastSurface(ImageRef!RGBA surf) nothrow @nogc {
  gFastSurf = surf;
}

private void fillRoundedFast(ImageRef!RGBA surf, int x0, int y0, int w, int h,
    int rad, RGBA topCol, RGBA botCol, RGBA borderCol, bool hasBorder) nothrow @nogc {
  if (w <= 0 || h <= 0)
    return;
  int r = rad;
  if (r > w / 2)
    r = w / 2;
  if (r > h / 2)
    r = h / 2;
  if (r < 0)
    r = 0;

  const bool sameCol = (topCol == botCol);
  const int invH = h > 1 ? (h - 1) : 1;

  foreach (rowIdx; 0 .. h) {
    const int py = y0 + rowIdx;
    if (py < 0 || py >= surf.h)
      continue;
    int inset = 0;
    if (r >= 2) {
      if (rowIdx == 0 || rowIdx == h - 1)
        inset = r >= 5 ? 2 : 1;
      else if (r >= 5 && (rowIdx == 1 || rowIdx == h - 2))
        inset = 1;
    }
    int rx0 = x0 + inset;
    int rx1 = x0 + w - inset;
    if (rx0 < 0)
      rx0 = 0;
    if (rx1 > surf.w)
      rx1 = surf.w;
    if (rx0 >= rx1)
      continue;

    RGBA rowCol = topCol;
    if (!sameCol) {
      const int t = (rowIdx * 256) / invH;
      const int u = 256 - t;
      rowCol = RGBA(cast(ubyte)((topCol.r * u + botCol.r * t) >> 8),
          cast(ubyte)((topCol.g * u + botCol.g * t) >> 8),
          cast(ubyte)((topCol.b * u + botCol.b * t) >> 8), topCol.a);
    }

    auto dst = surf.scanline(py);
    if (hasBorder && (rowIdx == 0 || rowIdx == h - 1)) {
      if (borderCol.a == 255) {
        dst[rx0 .. rx1] = borderCol;
      } else {
        fillRectFast(surf, rx0, py, rx1 - rx0, 1, borderCol);
      }
      continue;
    }

    const int fillX0 = hasBorder ? (rx0 + 1) : rx0;
    const int fillX1 = hasBorder ? (rx1 - 1) : rx1;
    if (hasBorder && rx0 >= 0 && rx0 < surf.w) {
      if (borderCol.a == 255)
        dst[rx0] = borderCol;
      else
        fillRectFast(surf, rx0, py, 1, 1, borderCol);
    }
    if (hasBorder && rx1 - 1 >= 0 && rx1 - 1 < surf.w) {
      if (borderCol.a == 255)
        dst[rx1 - 1] = borderCol;
      else
        fillRectFast(surf, rx1 - 1, py, 1, 1, borderCol);
    }
    if (fillX0 < fillX1) {
      if (rowCol.a == 255) {
        dst[fillX0 .. fillX1] = rowCol;
      } else {
        fillRectFast(surf, fillX0, py, fillX1 - fillX0, 1, rowCol);
      }
    }
  }
}

/// Draws a filled rounded rectangle with solid color.
void drawRoundedRect(ref Canvas c, DRect rc, float radius, RGBA col) nothrow @nogc {
  if (rc.width <= 0 || rc.height <= 0)
    return;
  if (gFastSurf.w > 0 && gFastSurf.h > 0) {
    fillRoundedFast(gFastSurf, rc.left, rc.top, rc.width, rc.height,
        cast(int)radius, col, col, col, false);
    return;
  }
  c.fillStyle(col);
  traceRoundedRect(c, rc.left, rc.top, rc.width, rc.height, radius);
  c.fill();
}

/// Draws a filled rounded rectangle with a crisp border ring.
void drawRoundedRect(ref Canvas c, DRect rc, float radius, RGBA fillCol,
    RGBA borderCol, float borderWidth) nothrow @nogc {
  if (rc.width <= 0 || rc.height <= 0)
    return;
  if (gFastSurf.w > 0 && gFastSurf.h > 0) {
    fillRoundedFast(gFastSurf, rc.left, rc.top, rc.width, rc.height,
        cast(int)radius, fillCol, fillCol, borderCol, borderWidth > 0.1f);
    return;
  }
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
  if (gFastSurf.w > 0 && gFastSurf.h > 0) {
    if (!recessed) {
      fillRectFast(gFastSurf, rc.left + 2, rc.bottom, rc.width - 2, 2, RGBA(0, 0, 0,
          75));
      fillRectFast(gFastSurf, rc.right, rc.top + 2, 1, rc.height - 1, RGBA(0, 0, 0,
          60));
    }
    fillRoundedFast(gFastSurf, rc.left, rc.top, rc.width, rc.height,
        cast(int)radius, topCol, botCol, borderCol, true);
    if (!recessed && rc.width > 12) {
      fillRectFast(gFastSurf, rc.left + 4, rc.top + 1, rc.width - 8, 1, RGBA(255, 255,
          255, 18));
    }
    return;
  }
  if (!recessed) {
    c.fillStyle(RGBA(0, 0, 0, 85));
    traceRoundedRect(c, rc.left + 1.0f, rc.top + 2.0f, rc.width, rc.height, radius);
    c.fill();
  }
  c.fillStyle(borderCol);
  traceRoundedRect(c, rc.left, rc.top, rc.width, rc.height, radius);
  c.fill();

  auto grad = c.createLinearGradient(rc.left, rc.top + 1.0f, rc.left, rc.bottom - 1.0f);
  grad.addColorStop(0.0f, topCol);
  grad.addColorStop(1.0f, botCol);
  c.fillStyle(grad);
  traceRoundedRect(c, rc.left + 1.0f, rc.top + 1.0f, rc.width - 2.0f,
      rc.height - 2.0f, radius > 1.0f ? radius - 1.0f : 0.0f);
  c.fill();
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

/// Fast direct-scanline solid/alpha rectangle fill (avoids full AA polygon rasterizer overhead).
void fillRectFast(ImageRef!RGBA surf, int x, int y, int w, int h, RGBA col) nothrow @nogc {
  if (w <= 0 || h <= 0 || col.a == 0)
    return;
  int x0 = x < 0 ? 0 : x;
  int y0 = y < 0 ? 0 : y;
  int x1 = x + w;
  int y1 = y + h;
  if (x1 > surf.w)
    x1 = surf.w;
  if (y1 > surf.h)
    y1 = surf.h;
  if (x0 >= x1 || y0 >= y1)
    return;
  if (col.a == 255) {
    foreach (py; y0 .. y1) {
      surf.scanline(py)[x0 .. x1] = col;
    }
  } else {
    const uint a = col.a;
    const uint inv = 255 - a;
    const uint sr = col.r * a;
    const uint sg = col.g * a;
    const uint sb = col.b * a;
    foreach (py; y0 .. y1) {
      auto row = surf.scanline(py);
      foreach (px; x0 .. x1) {
        const RGBA d = row[px];
        row[px] = RGBA(cast(ubyte)((sr + d.r * inv) >> 8),
            cast(ubyte)((sg + d.g * inv) >> 8), cast(ubyte)((sb + d.b * inv) >> 8),
            255);
      }
    }
  }
}

/// Draws a smooth anti-aliased annular arc ring (`startDeg` -> `endDeg`, clockwise from 3 o'clock).
void drawArcRing(ref Canvas c, float cx, float cy, float rOuter, float rInner,
    float startDeg, float endDeg, RGBA col) nothrow @nogc {
  if (rOuter <= rInner || endDeg <= startDeg + 0.2f)
    return;
  enum float DEG2RAD = 0.0174532925f;
  const int steps = cast(int)((endDeg - startDeg) / 14.0f) + 3;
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

private struct KnobBodySprite {
  int size;
  int half;
  RGBA[] pixels;
}

private KnobBodySprite[int] gKnobBodyCache;

private const(KnobBodySprite)* getKnobBodySprite(float r) nothrow {
  const int rKey = cast(int)(r * 2.0f + 0.5f);
  if (auto found = rKey in gKnobBodyCache) {
    return found;
  }
  const int half = cast(int)r + 7;
  const int sz = half * 2;
  try {
    auto img = new OwnedImage!RGBA();
    img.size(sz, sz, 0, 16);
    auto sr = img.toRef();
    foreach (py; 0 .. sz) {
      sr.scanline(py)[0 .. sz] = RGBA(0, 0, 0, 0);
    }
    Canvas kc;
    kc.initialize(sr);
    const float cx = cast(float)half;
    const float cy = cast(float)half;
    // Track arc background + drop shadow + machined metallic bezel + anodized cap
    drawArcRing(kc, cx, cy, r + 3.8f, r + 1.2f, 135.0f, 405.0f, RGBA(18, 22, 30, 220));
    kc.fillStyle(RGBA(0, 0, 0, 120));
    kc.fillCircle(cx + 1.2f, cy + 2.4f, r);
    auto rimGrad = kc.createLinearGradient(cx, cy - r, cx, cy + r);
    rimGrad.addColorStop(0.0f, RGBA(98, 110, 132, 255));
    rimGrad.addColorStop(0.5f, RGBA(44, 52, 66, 255));
    rimGrad.addColorStop(1.0f, RGBA(22, 26, 35, 255));
    kc.fillStyle(rimGrad);
    kc.fillCircle(cx, cy, r);
    const float capR = r * 0.78f;
    auto capGrad = kc.createLinearGradient(cx, cy - capR, cx, cy + capR);
    capGrad.addColorStop(0.0f, RGBA(52, 60, 76, 255));
    capGrad.addColorStop(1.0f, RGBA(26, 31, 41, 255));
    kc.fillStyle(capGrad);
    kc.fillCircle(cx, cy, capR);

    RGBA[] pix = new RGBA[cast(size_t)sz * cast(size_t)sz];
    foreach (py; 0 .. sz) {
      pix[cast(size_t)py * sz .. cast(size_t)(py + 1) * sz] = sr.scanline(py)[0 .. sz];
    }
    gKnobBodyCache[rKey] = KnobBodySprite(sz, half, pix);
    return rKey in gKnobBodyCache;
  } catch (Throwable) {
    return null;
  }
}

private void blitRgbaSprite(ImageRef!RGBA surf, const(KnobBodySprite)* sp, int dstX,
    int dstY) nothrow @nogc {
  if (sp is null || sp.size <= 0)
    return;
  const int sz = sp.size;
  foreach (py; 0 .. sz) {
    const int dy = dstY + py;
    if (dy < 0 || dy >= surf.h)
      continue;
    const RGBA* src = sp.pixels.ptr + cast(size_t)py * sz;
    auto dst = surf.scanline(dy);
    foreach (px; 0 .. sz) {
      const int dx = dstX + px;
      if (dx < 0 || dx >= surf.w)
        continue;
      const RGBA s = src[px];
      if (s.a == 0)
        continue;
      if (s.a == 255) {
        dst[dx] = s;
      } else {
        const uint a = s.a;
        const uint inv = 255 - a;
        const RGBA d = dst[dx];
        dst[dx] = RGBA(cast(ubyte)((s.r * a + d.r * inv) >> 8),
            cast(ubyte)((s.g * a + d.g * inv) >> 8), cast(ubyte)((s.b * a + d.b * inv) >> 8),
            255);
      }
    }
  }
}

/// Draws a PBR-inspired machined metallic rotary knob with cached cylinder sprite, value arc, and pointer.
void drawPbrKnob(ref Canvas c, float cx, float cy, float r, float normVal,
    RGBA accent, bool bipolar = false) nothrow {
  if (r < 5.0f)
    return;
  const float v = clamp01(normVal);
  const float capR = r * 0.78f;

  // Blit cached metallic knob body + track arc background (replaces 5 AA polygon fills per knob!)
  if (gFastSurf.w > 0 && gFastSurf.h > 0) {
    if (auto sp = getKnobBodySprite(r)) {
      blitRgbaSprite(gFastSurf, sp, cast(int)(cx + 0.5f) - sp.half, cast(int)(cy + 0.5f) - sp
          .half);
    }
  } else {
    drawArcRing(c, cx, cy, r + 3.8f, r + 1.2f, 135.0f, 405.0f, RGBA(18, 22, 30, 220));
    c.fillStyle(RGBA(0, 0, 0, 120));
    c.fillCircle(cx + 1.2f, cy + 2.4f, r);
    auto rimGrad = c.createLinearGradient(cx, cy - r, cx, cy + r);
    rimGrad.addColorStop(0.0f, RGBA(98, 110, 132, 255));
    rimGrad.addColorStop(0.5f, RGBA(44, 52, 66, 255));
    rimGrad.addColorStop(1.0f, RGBA(22, 26, 35, 255));
    c.fillStyle(rimGrad);
    c.fillCircle(cx, cy, r);
    auto capGrad = c.createLinearGradient(cx, cy - capR, cx, cy + capR);
    capGrad.addColorStop(0.0f, RGBA(52, 60, 76, 255));
    capGrad.addColorStop(1.0f, RGBA(26, 31, 41, 255));
    c.fillStyle(capGrad);
    c.fillCircle(cx, cy, capR);
  }

  // Crisp glowing value arc (single ring)
  if (bipolar) {
    const float midDeg = 270.0f;
    const float valDeg = 135.0f + 270.0f * v;
    const float a0 = valDeg < midDeg ? valDeg : midDeg;
    const float a1 = valDeg > midDeg ? valDeg : midDeg;
    if (a1 - a0 > 2.0f) {
      drawArcRing(c, cx, cy, r + 3.8f, r + 1.2f, a0, a1, accent);
    }
  } else if (v > 0.008f) {
    const float endDeg = 135.0f + 270.0f * v;
    drawArcRing(c, cx, cy, r + 3.8f, r + 1.2f, 135.0f, endDeg, accent);
  }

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
  const int midX = rc.midX;
  const int trkTop = rc.top + 4;
  const int trkBot = rc.bottom - 4;
  const int trkH = trkBot - trkTop;
  const int fh = cast(int)(v * trkH);
  const int thumbY = trkBot - fh;
  const int tw = rc.width > 18 ? 18 : rc.width;
  const int th = 8;

  if (gFastSurf.w > 0 && gFastSurf.h > 0) {
    fillRoundedFast(gFastSurf, midX - 3, trkTop, 6, trkH, 2, RGBA(10, 13, 19,
        255), RGBA(10, 13, 19, 255), RGBA(10, 13, 19, 255), false);
    if (fh > 1) {
      fillRectFast(gFastSurf, midX - 2, trkBot - fh, 4, fh, accent);
    }
    fillRectFast(gFastSurf, midX - tw / 2, thumbY - th / 2 + 2, tw, th, RGBA(0, 0,
        0, 100));
    fillRoundedFast(gFastSurf, midX - tw / 2, thumbY - th / 2, tw, th, 2, RGBA(214,
        224, 238, 255), RGBA(126, 140, 162, 255), RGBA(52, 62, 78, 255), true);
    fillRectFast(gFastSurf, midX - (tw * 3) / 8, thumbY, (tw * 6) / 8, 1, RGBA(18,
        24, 34, 220));
    return;
  }

  c.fillStyle(RGBA(10, 13, 19, 255));
  traceRoundedRect(c, midX - 3.0f, trkTop, 6.0f, trkH, 3.0f);
  c.fill();
  if (fh > 1) {
    c.fillStyle(accent);
    traceRoundedRect(c, midX - 2.0f, trkBot - fh, 4.0f, fh, 2.0f);
    c.fill();
  }
  c.fillStyle(RGBA(180, 192, 210, 255));
  traceRoundedRect(c, midX - tw * 0.5f, thumbY - th * 0.5f, tw, th, 2.0f);
  c.fill();
}

private struct TextCacheKey {
  size_t fontPtr;
  int sizeTenths;
  string text;
}

private struct CachedTextMask {
  int w;
  int h;
  ubyte[] alpha;
}

private CachedTextMask[TextCacheKey] gTextCache;
private OwnedImage!RGBA gTextScratch;

private const(CachedTextMask)* getCachedTextMask(Font fnt, const(char)[] text, float sizePx) nothrow {
  const int sz10 = cast(int)(sizePx * 10.0f + 0.5f);
  TextCacheKey key = TextCacheKey(cast(size_t)cast(void*)fnt, sz10, cast(string)text);
  if (auto found = key in gTextCache) {
    return found;
  }
  if (gTextCache.length >= 1024) {
    gTextCache.clear();
  }
  const auto area = fnt.measureText(text, sizePx, 0.0f);
  int w = area.width + 6;
  int h = area.height + 6;
  if (w < 8)
    w = 8;
  if (h < 8)
    h = 8;
  if (w > 640)
    w = 640;
  if (h > 64)
    h = 64;

  try {
    if (gTextScratch is null) {
      gTextScratch = new OwnedImage!RGBA();
    }
    if (gTextScratch.w < w || gTextScratch.h < h) {
      const int sw = w > gTextScratch.w ? (w < 256 ? 256 : w) : gTextScratch.w;
      const int sh = h > gTextScratch.h ? (h < 32 ? 32 : h) : gTextScratch.h;
      gTextScratch.size(sw, sh, 0, 16);
    }
    auto sref = gTextScratch.toRef();
    foreach (py; 0 .. h) {
      sref.scanline(py)[0 .. w] = RGBA(0, 0, 0, 0);
    }
    sref.fillText(fnt, text, sizePx, 0.0f, RGBA(255, 255, 255, 255),
        cast(float)w * 0.5f, cast(float)h * 0.5f, HorizontalAlignment.center,
        VerticalAlignment.center);

    ubyte[] mask = new ubyte[cast(size_t)w * cast(size_t)h];
    foreach (py; 0 .. h) {
      auto row = sref.scanline(py);
      const size_t off = cast(size_t)py * cast(size_t)w;
      foreach (px; 0 .. w) {
        mask[off + px] = row[px].r;
      }
    }
    TextCacheKey ownedKey = TextCacheKey(key.fontPtr, sz10, text.idup);
    gTextCache[ownedKey] = CachedTextMask(w, h, mask);
    return ownedKey in gTextCache;
  } catch (Throwable) {
    return null;
  }
}

private void blitTextMask(ImageRef!RGBA surf, const(CachedTextMask)* m,
    int dstX, int dstY, DRect clipRc, RGBA col) nothrow @nogc {
  if (m is null || m.w <= 0 || m.h <= 0 || col.a == 0)
    return;
  int cl0 = clipRc.left < 0 ? 0 : clipRc.left;
  int ct0 = clipRc.top < 0 ? 0 : clipRc.top;
  int cr1 = clipRc.right > surf.w ? surf.w : clipRc.right;
  int cb1 = clipRc.bottom > surf.h ? surf.h : clipRc.bottom;

  int sx0 = 0;
  int sy0 = 0;
  int dx0 = dstX;
  int dy0 = dstY;
  int dw = m.w;
  int dh = m.h;
  if (dx0 < cl0) {
    sx0 += cl0 - dx0;
    dw -= cl0 - dx0;
    dx0 = cl0;
  }
  if (dy0 < ct0) {
    sy0 += ct0 - dy0;
    dh -= ct0 - dy0;
    dy0 = ct0;
  }
  if (dx0 + dw > cr1)
    dw = cr1 - dx0;
  if (dy0 + dh > cb1)
    dh = cb1 - dy0;
  if (dw <= 0 || dh <= 0)
    return;

  const uint ca = col.a;
  const uint cr = col.r;
  const uint cg = col.g;
  const uint cb = col.b;
  foreach (py; 0 .. dh) {
    const ubyte* src = m.alpha.ptr + cast(size_t)(sy0 + py) * cast(size_t)m.w + sx0;
    auto dst = surf.scanline(dy0 + py);
    foreach (px; 0 .. dw) {
      const uint a = (cast(uint)src[px] * ca) >> 8;
      if (a == 0)
        continue;
      if (a >= 254) {
        dst[dx0 + px] = RGBA(cast(ubyte)cr, cast(ubyte)cg, cast(ubyte)cb, 255);
      } else {
        const uint inv = 255 - a;
        const RGBA d = dst[dx0 + px];
        dst[dx0 + px] = RGBA(cast(ubyte)((cr * a + d.r * inv) >> 8),
            cast(ubyte)((cg * a + d.g * inv) >> 8), cast(ubyte)((cb * a + d.b * inv) >> 8),
            255);
      }
    }
  }
}

/// Draws text left-aligned, vertically centered inside `rc` (with alpha-mask glyph caching).
void drawTextLeft(ImageRef!RGBA surf, Font fnt, DRect rc, const(char)[] text,
    float sizePx, RGBA col, float padX = 6.0f) nothrow {
  if (fnt is null || text.length == 0 || rc.width <= 0 || rc.height <= 0)
    return;
  if (auto m = getCachedTextMask(fnt, text, sizePx)) {
    const int dx = rc.left + cast(int)padX - 3;
    const int dy = rc.midY - (m.h / 2);
    blitTextMask(surf, m, dx, dy, rc, col);
    return;
  }
  surf.fillText(fnt, text, sizePx, 0.0f, col, rc.left + padX, rc.midY,
      HorizontalAlignment.left, VerticalAlignment.center);
}

/// Draws text centered both horizontally and vertically inside `rc` (with alpha-mask glyph caching).
void drawTextCenter(ImageRef!RGBA surf, Font fnt, DRect rc, const(char)[] text,
    float sizePx, RGBA col) nothrow {
  if (fnt is null || text.length == 0 || rc.width <= 0 || rc.height <= 0)
    return;
  if (auto m = getCachedTextMask(fnt, text, sizePx)) {
    const int dx = rc.midX - (m.w / 2);
    const int dy = rc.midY - (m.h / 2);
    blitTextMask(surf, m, dx, dy, rc, col);
    return;
  }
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
    RGBA accentDot, ref const DPalette pal, bool floating = true) nothrow {
  DWindowChrome ch;
  const int hdrH = 24;
  if (floating) {
    // Fast shadow strips along right & bottom edges only (zero redundant overdraw!)
    const RGBA shCol = RGBA(0, 0, 0, active ? 105 : 60);
    fillRectFast(surf, rc.right, rc.top + 4, 3, rc.height, shCol);
    fillRectFast(surf, rc.left + 3, rc.bottom, rc.width, 4, shCol);
  }
  const RGBA bdr = active ? withAlpha(accentDot, 175) : pal.borderStrong;
  fillRectFast(surf, rc.left, rc.top, rc.width, 1, bdr);
  fillRectFast(surf, rc.left, rc.bottom - 1, rc.width, 1, bdr);
  fillRectFast(surf, rc.left, rc.top, 1, rc.height, bdr);
  fillRectFast(surf, rc.right - 1, rc.top, 1, rc.height, bdr);
  fillRectFast(surf, rc.left + 1, rc.top + hdrH + 1, rc.width - 2,
      rc.height - hdrH - 2, pal.bgWindow);

  DRect hdrRc = DRect(rc.left + 1, rc.top + 1, rc.right - 1, rc.top + hdrH);
  fillRectFast(surf, hdrRc.left, hdrRc.top, hdrRc.width, hdrRc.height, active ?
      pal.bgWindowHeaderActive : pal.bgWindowHeader);
  if (active) {
    fillRectFast(surf, hdrRc.left, hdrRc.top, hdrRc.width, 2, withAlpha(accentDot,
        225));
  }
  fillRectFast(surf, rc.left + 1, rc.top + hdrH, rc.width - 2, 1, pal
      .borderStrong);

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
    ref const DPalette pal, out DRect closeRc) nothrow {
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
