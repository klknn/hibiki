module gui_dplug.dplug_icons;

import dplug.canvas : Canvas;
import dplug.graphics.color : RGBA;
import dplug.graphics.image : OwnedImage, toRef;
import gui_dplug.dplug_theme : drawSegment, DRect;
import std.ascii : isDigit, isWhite;
import std.conv : to;

/// Crisp zero-dependency SVG-path vector icons for `gui_dplug` (24x24 viewBox).
enum DSvgIcon {
  PLAY,
  STOP,
  RECORD,
  LOOP,
  CHEVRON_LEFT,
  CHEVRON_RIGHT,
  PLUS,
  UNDO,
  REDO,
  WIN_PLAYLIST,
  WIN_CHANNEL_RACK,
  WIN_PIANO_ROLL,
  WIN_BROWSER,
  WIN_MIXER,
  WIN_PLUGIN,
  TOOL_DRAW,
  TOOL_PAINT,
  TOOL_DELETE,
  TOOL_MUTE,
  TOOL_SLICE,
  WIN_MAXIMIZE,
  WIN_CLOSE,
}

private struct SvgTransform {
  float ox;
  float oy;
  float scale;

  float tx(float x) const pure nothrow @nogc @safe {
    return ox + x * scale;
  }

  float ty(float y) const pure nothrow @nogc @safe {
    return oy + y * scale;
  }
}

private SvgTransform computeTransform(DRect box, float viewBox) pure nothrow @nogc @safe {
  const int bw = box.width;
  const int bh = box.height;
  const int side = bw < bh ? bw : bh;
  SvgTransform t;
  t.ox = cast(float)box.left + cast(float)(bw - side) * 0.5f;
  t.oy = cast(float)box.top + cast(float)(bh - side) * 0.5f;
  t.scale = (side > 0 && viewBox > 0.0f) ? (cast(float)side / viewBox) : 1.0f;
  return t;
}

private struct SvgPathReader {
  string d;
  size_t i;

  void skipSep() pure nothrow @safe {
    while (i < d.length && (isWhite(d[i]) || d[i] == ','))
      ++i;
  }

  bool eof() pure nothrow @safe {
    skipSep();
    return i >= d.length;
  }

  bool hasNumber() pure nothrow @safe {
    skipSep();
    if (i >= d.length)
      return false;
    const char c = d[i];
    return isDigit(c) || c == '-' || c == '+' || c == '.';
  }

  float readNumber() pure @safe {
    skipSep();
    const size_t start = i;
    if (i < d.length && (d[i] == '-' || d[i] == '+'))
      ++i;
    bool seenDot = false;
    while (i < d.length) {
      const char c = d[i];
      if (isDigit(c)) {
        ++i;
      } else if (c == '.' && !seenDot) {
        seenDot = true;
        ++i;
      } else {
        break;
      }
    }
    if (i < d.length && (d[i] == 'e' || d[i] == 'E')) {
      ++i;
      if (i < d.length && (d[i] == '-' || d[i] == '+'))
        ++i;
      while (i < d.length && isDigit(d[i]))
        ++i;
    }
    if (i == start)
      return 0.0f;
    return to!float(d[start .. i]);
  }
}

/// Renders a filled SVG `d="..."` path (`M/m, L/l, H/h, V/v, C/c, S/s, Q/q, T/t, Z/z`) directly onto `dplug:canvas`.
void drawSvgPathFill(ref Canvas c, DRect box, string pathData, RGBA col, float viewBox = 24.0f) {
  if (box.width <= 1 || box.height <= 1 || pathData.length == 0)
    return;
  const auto tr = computeTransform(box, viewBox);
  auto r = SvgPathReader(pathData, 0);

  float cx = 0.0f, cy = 0.0f;
  float sx = 0.0f, sy = 0.0f;
  float lastCpX = 0.0f, lastCpY = 0.0f;
  char cmd = 0;
  char prevCmd = 0;
  bool anyPath = false;

  c.fillStyle(col);
  c.beginPath();

  while (!r.eof()) {
    if (!r.hasNumber()) {
      cmd = r.d[r.i++];
    } else if (cmd == 0) {
      break;
    }

    switch (cmd) {
    case 'M':
    case 'm': {
        const bool rel = (cmd == 'm');
        bool first = true;
        while (r.hasNumber()) {
          float nx = r.readNumber();
          float ny = r.readNumber();
          if (rel) {
            nx += cx;
            ny += cy;
          }
          cx = nx;
          cy = ny;
          if (first) {
            sx = cx;
            sy = cy;
            c.moveTo(tr.tx(cx), tr.ty(cy));
            first = false;
            anyPath = true;
          } else {
            c.lineTo(tr.tx(cx), tr.ty(cy));
          }
          lastCpX = cx;
          lastCpY = cy;
        }
        prevCmd = cmd;
        break;
      }
    case 'L':
    case 'l': {
        const bool rel = (cmd == 'l');
        while (r.hasNumber()) {
          float nx = r.readNumber();
          float ny = r.readNumber();
          if (rel) {
            nx += cx;
            ny += cy;
          }
          cx = nx;
          cy = ny;
          c.lineTo(tr.tx(cx), tr.ty(cy));
          lastCpX = cx;
          lastCpY = cy;
        }
        prevCmd = cmd;
        break;
      }
    case 'H':
    case 'h': {
        const bool rel = (cmd == 'h');
        while (r.hasNumber()) {
          float nx = r.readNumber();
          cx = rel ? (cx + nx) : nx;
          c.lineTo(tr.tx(cx), tr.ty(cy));
          lastCpX = cx;
          lastCpY = cy;
        }
        prevCmd = cmd;
        break;
      }
    case 'V':
    case 'v': {
        const bool rel = (cmd == 'v');
        while (r.hasNumber()) {
          float ny = r.readNumber();
          cy = rel ? (cy + ny) : ny;
          c.lineTo(tr.tx(cx), tr.ty(cy));
          lastCpX = cx;
          lastCpY = cy;
        }
        prevCmd = cmd;
        break;
      }
    case 'C':
    case 'c': {
        const bool rel = (cmd == 'c');
        while (r.hasNumber()) {
          float x1 = r.readNumber();
          float y1 = r.readNumber();
          float x2 = r.readNumber();
          float y2 = r.readNumber();
          float nx = r.readNumber();
          float ny = r.readNumber();
          if (rel) {
            x1 += cx;
            y1 += cy;
            x2 += cx;
            y2 += cy;
            nx += cx;
            ny += cy;
          }
          c.bezierCurveTo(tr.tx(x1), tr.ty(y1), tr.tx(x2), tr.ty(y2), tr.tx(nx), tr
              .ty(ny));
          lastCpX = x2;
          lastCpY = y2;
          cx = nx;
          cy = ny;
        }
        prevCmd = cmd;
        break;
      }
    case 'S':
    case 's': {
        const bool rel = (cmd == 's');
        while (r.hasNumber()) {
          const bool reflect = (prevCmd == 'C' || prevCmd == 'c' || prevCmd == 'S' || prevCmd == 's');
          float x1 = reflect ? (2.0f * cx - lastCpX) : cx;
          float y1 = reflect ? (2.0f * cy - lastCpY) : cy;
          float x2 = r.readNumber();
          float y2 = r.readNumber();
          float nx = r.readNumber();
          float ny = r.readNumber();
          if (rel) {
            x2 += cx;
            y2 += cy;
            nx += cx;
            ny += cy;
          }
          c.bezierCurveTo(tr.tx(x1), tr.ty(y1), tr.tx(x2), tr.ty(y2), tr.tx(nx), tr
              .ty(ny));
          lastCpX = x2;
          lastCpY = y2;
          cx = nx;
          cy = ny;
          prevCmd = cmd;
        }
        break;
      }
    case 'Q':
    case 'q': {
        const bool rel = (cmd == 'q');
        while (r.hasNumber()) {
          float x1 = r.readNumber();
          float y1 = r.readNumber();
          float nx = r.readNumber();
          float ny = r.readNumber();
          if (rel) {
            x1 += cx;
            y1 += cy;
            nx += cx;
            ny += cy;
          }
          c.quadraticCurveTo(tr.tx(x1), tr.ty(y1), tr.tx(nx), tr.ty(ny));
          lastCpX = x1;
          lastCpY = y1;
          cx = nx;
          cy = ny;
        }
        prevCmd = cmd;
        break;
      }
    case 'T':
    case 't': {
        const bool rel = (cmd == 't');
        while (r.hasNumber()) {
          const bool reflect = (prevCmd == 'Q' || prevCmd == 'q' || prevCmd == 'T' || prevCmd == 't');
          float x1 = reflect ? (2.0f * cx - lastCpX) : cx;
          float y1 = reflect ? (2.0f * cy - lastCpY) : cy;
          float nx = r.readNumber();
          float ny = r.readNumber();
          if (rel) {
            nx += cx;
            ny += cy;
          }
          c.quadraticCurveTo(tr.tx(x1), tr.ty(y1), tr.tx(nx), tr.ty(ny));
          lastCpX = x1;
          lastCpY = y1;
          cx = nx;
          cy = ny;
          prevCmd = cmd;
        }
        break;
      }
    case 'Z':
    case 'z':
      c.closePath();
      cx = sx;
      cy = sy;
      lastCpX = cx;
      lastCpY = cy;
      prevCmd = cmd;
      cmd = 0;
      break;
    default:
      cmd = 0;
      break;
    }
  }

  if (anyPath) {
    c.fill();
  }
}

/// Renders a stroked SVG `d="..."` path (`M/m, L/l, H/h, V/v, C/c, Q/q, Z/z`) with round joins onto `dplug:canvas`.
void drawSvgPathStroke(ref Canvas c, DRect box, string pathData, RGBA col,
    float strokeWidth = 1.8f, float viewBox = 24.0f) {
  if (box.width <= 1 || box.height <= 1 || pathData.length == 0)
    return;
  const auto tr = computeTransform(box, viewBox);
  auto r = SvgPathReader(pathData, 0);
  const float sw = strokeWidth * tr.scale;
  const float capR = sw * 0.5f;

  void seg(float x0, float y0, float x1, float y1) {
    drawSegment(c, tr.tx(x0), tr.ty(y0), tr.tx(x1), tr.ty(y1), sw, col);
    if (capR >= 0.7f) {
      c.fillStyle(col);
      c.fillCircle(tr.tx(x1), tr.ty(y1), capR);
    }
  }

  float cx = 0.0f, cy = 0.0f;
  float sx = 0.0f, sy = 0.0f;
  char cmd = 0;

  while (!r.eof()) {
    if (!r.hasNumber()) {
      cmd = r.d[r.i++];
    } else if (cmd == 0) {
      break;
    }

    switch (cmd) {
    case 'M':
    case 'm': {
        const bool rel = (cmd == 'm');
        bool first = true;
        while (r.hasNumber()) {
          float nx = r.readNumber();
          float ny = r.readNumber();
          if (rel) {
            nx += cx;
            ny += cy;
          }
          if (first) {
            cx = nx;
            cy = ny;
            sx = cx;
            sy = cy;
            if (capR >= 0.7f) {
              c.fillStyle(col);
              c.fillCircle(tr.tx(cx), tr.ty(cy), capR);
            }
            first = false;
          } else {
            seg(cx, cy, nx, ny);
            cx = nx;
            cy = ny;
          }
        }
        break;
      }
    case 'L':
    case 'l': {
        const bool rel = (cmd == 'l');
        while (r.hasNumber()) {
          float nx = r.readNumber();
          float ny = r.readNumber();
          if (rel) {
            nx += cx;
            ny += cy;
          }
          seg(cx, cy, nx, ny);
          cx = nx;
          cy = ny;
        }
        break;
      }
    case 'H':
    case 'h': {
        const bool rel = (cmd == 'h');
        while (r.hasNumber()) {
          float nx = r.readNumber();
          nx = rel ? (cx + nx) : nx;
          seg(cx, cy, nx, cy);
          cx = nx;
        }
        break;
      }
    case 'V':
    case 'v': {
        const bool rel = (cmd == 'v');
        while (r.hasNumber()) {
          float ny = r.readNumber();
          ny = rel ? (cy + ny) : ny;
          seg(cx, cy, cx, ny);
          cy = ny;
        }
        break;
      }
    case 'Q':
    case 'q': {
        const bool rel = (cmd == 'q');
        while (r.hasNumber()) {
          float x1 = r.readNumber();
          float y1 = r.readNumber();
          float nx = r.readNumber();
          float ny = r.readNumber();
          if (rel) {
            x1 += cx;
            y1 += cy;
            nx += cx;
            ny += cy;
          }
          float px = cx, py = cy;
          foreach (k; 1 .. 9) {
            const float t = cast(float)k / 8.0f;
            const float u = 1.0f - t;
            const float qx = u * u * cx + 2.0f * u * t * x1 + t * t * nx;
            const float qy = u * u * cy + 2.0f * u * t * y1 + t * t * ny;
            seg(px, py, qx, qy);
            px = qx;
            py = qy;
          }
          cx = nx;
          cy = ny;
        }
        break;
      }
    case 'C':
    case 'c': {
        const bool rel = (cmd == 'c');
        while (r.hasNumber()) {
          float x1 = r.readNumber();
          float y1 = r.readNumber();
          float x2 = r.readNumber();
          float y2 = r.readNumber();
          float nx = r.readNumber();
          float ny = r.readNumber();
          if (rel) {
            x1 += cx;
            y1 += cy;
            x2 += cx;
            y2 += cy;
            nx += cx;
            ny += cy;
          }
          float px = cx, py = cy;
          foreach (k; 1 .. 11) {
            const float t = cast(float)k / 10.0f;
            const float u = 1.0f - t;
            const float bx = u * u * u * cx + 3.0f * u * u * t * x1 + 3.0f * u *
              t * t * x2 + t * t * t * nx;
            const float by = u * u * u * cy + 3.0f * u * u * t * y1 + 3.0f * u *
              t * t * y2 + t * t * t * ny;
            seg(px, py, bx, by);
            px = bx;
            py = by;
          }
          cx = nx;
          cy = ny;
        }
        break;
      }
    case 'Z':
    case 'z':
      seg(cx, cy, sx, sy);
      cx = sx;
      cy = sy;
      cmd = 0;
      break;
    default:
      cmd = 0;
      break;
    }
  }
}

/// Draws a named studio SVG vector icon centered inside `box` using `dplug:canvas`.
void drawSvgIcon(ref Canvas c, DRect box, DSvgIcon icon, RGBA col) {
  final switch (icon) {
  case DSvgIcon.PLAY:
    drawSvgPathFill(c, box, "M6 4 L20 12 L6 20 Z", col);
    break;
  case DSvgIcon.STOP:
    drawSvgPathFill(c, box, "M5 5 H19 V19 H5 Z", col);
    break;
  case DSvgIcon.RECORD:
    drawSvgPathFill(c, box, "M12 5 C15.87 5 19 8.13 19 12 C19 15.87 15.87 19 12 19 C8.13 19 5 15.87 5 12 C5 8.13 8.13 5 12 5 Z",
        col);
    break;
  case DSvgIcon.LOOP:
    drawSvgPathStroke(c, box,
        "M4 11 Q4 6 9 6 H17 M20 13 Q20 18 15 18 H7", col, 2.2f);
    drawSvgPathFill(c, box, "M15 3 L20 6 L15 9 Z M9 15 L4 18 L9 21 Z", col);
    break;
  case DSvgIcon.CHEVRON_LEFT:
    drawSvgPathStroke(c, box, "M15 5 L8 12 L15 19", col, 2.5f);
    break;
  case DSvgIcon.CHEVRON_RIGHT:
    drawSvgPathStroke(c, box, "M9 5 L16 12 L9 19", col, 2.5f);
    break;
  case DSvgIcon.PLUS:
    drawSvgPathStroke(c, box, "M12 5 V19 M5 12 H19", col, 2.4f);
    break;
  case DSvgIcon.UNDO:
    drawSvgPathStroke(c, box,
        "M8 9 H15 Q19 9 19 13.5 Q19 18 15 18 H10", col, 2.2f);
    drawSvgPathFill(c, box, "M9 5 L4 9 L9 13 Z", col);
    break;
  case DSvgIcon.REDO:
    drawSvgPathStroke(c, box, "M16 9 H9 Q5 9 5 13.5 Q5 18 9 18 H14", col, 2.2f);
    drawSvgPathFill(c, box, "M15 5 L20 9 L15 13 Z", col);
    break;
  case DSvgIcon.WIN_PLAYLIST:
    // Stacked arrangement clips
    drawSvgPathFill(c, box, "M3 4 H13 V8 H3 Z M15 4 H21 V8 H15 Z M6 10 H19 V14 H6 Z M3 16 H11 V20 H3 Z M13 16 H21 V20 H13 Z",
        col);
    break;
  case DSvgIcon.WIN_CHANNEL_RACK:
    // 4x2 step sequencer pads
    drawSvgPathFill(c, box, "M3 5 H7 V11 H3 Z M8.5 5 H12.5 V11 H8.5 Z M14 5 H18 V11 H14 Z M19.5 5 H21.5 V11 H19.5 Z M3 13 H7 V19 H3 Z M8.5 13 H12.5 V19 H8.5 Z M14 13 H18 V19 H14 Z M19.5 13 H21.5 V19 H19.5 Z",
        col);
    break;
  case DSvgIcon.WIN_PIANO_ROLL:
    // Piano keys + MIDI notes
    drawSvgPathStroke(c, box, "M3 4 H21 V20 H3 Z", col, 1.8f);
    drawSvgPathFill(c, box, "M7 4 H10 V13 H7 Z M14 4 H17 V13 H14 Z M11.5 14 V20", col);
    break;
  case DSvgIcon.WIN_BROWSER:
    // Folder / library icon
    drawSvgPathFill(c, box, "M3 6 Q3 4 5 4 H9.5 L11.5 6.5 H19 Q21 6.5 21 8.5 V18 Q21 20 19 20 H5 Q3 20 3 18 Z",
        col);
    break;
  case DSvgIcon.WIN_MIXER:
    // 3 vertical mixer faders with caps
    drawSvgPathStroke(c, box, "M6 4 V20 M12 4 V20 M18 4 V20", col, 1.9f);
    drawSvgPathFill(c, box, "M3.5 8 H8.5 V11.5 H3.5 Z M9.5 13.5 H14.5 V17 H9.5 Z M15.5 6.5 H20.5 V10 H15.5 Z",
        col);
    break;
  case DSvgIcon.WIN_PLUGIN:
    // Synth waveform / oscillator icon inside rounded badge
    drawSvgPathStroke(c, box,
        "M3 12 Q6 4 9 12 Q12 20 15 12 Q18 4 21 12", col, 2.3f);
    break;
  case DSvgIcon.TOOL_DRAW:
    // Pencil icon
    drawSvgPathFill(c, box,
        "M4 16.5 L15.5 5 L19 8.5 L7.5 20 H4 Z M17 3.5 L20.5 7 L19.5 8 L16 4.5 Z",
        col);
    break;
  case DSvgIcon.TOOL_PAINT:
    // Paint brush icon
    drawSvgPathFill(c, box, "M18 3 L21 6 L12 15 L9 12 Z M8.5 13 C6 13 5 15.5 5 17.5 C5 18.8 4 19.5 3 20 C5.5 21 9.5 20.5 11 17.5 C11.5 16.5 11.2 14.5 8.5 13 Z",
        col);
    break;
  case DSvgIcon.TOOL_DELETE:
    // Crisp X / delete cross
    drawSvgPathStroke(c, box, "M6 6 L18 18 M18 6 L6 18", col, 2.6f);
    break;
  case DSvgIcon.TOOL_MUTE:
    // Speaker cone + mute slash
    drawSvgPathFill(c, box, "M4 9 H8 L13 5 V19 L8 15 H4 Z", col);
    drawSvgPathStroke(c, box, "M16 9 L21 15 M21 9 L16 15", col, 2.1f);
    break;
  case DSvgIcon.TOOL_SLICE:
    // Diagonal razor slice line
    drawSvgPathStroke(c, box, "M4 19 L19 4", col, 2.4f);
    drawSvgPathFill(c, box, "M14 4 L20 4 L20 10 Z", col);
    break;
  case DSvgIcon.WIN_MAXIMIZE:
    drawSvgPathStroke(c, box, "M5 6 H19 V18 H5 Z", col, 2.2f);
    drawSvgPathFill(c, box, "M5 6 H19 V9 H5 Z", col);
    break;
  case DSvgIcon.WIN_CLOSE:
    drawSvgPathStroke(c, box, "M6 6 L18 18 M18 6 L6 18", col, 2.6f);
    break;
  }
}

unittest {
  auto img = new OwnedImage!RGBA();
  img.size(256, 64, 0, 16);
  auto surf = img.toRef();
  Canvas c;
  c.initialize(surf);
  c.fillStyle(RGBA(18, 22, 28, 255));
  c.fillRect(0, 0, 256, 64);

  int x = 4;
  foreach (ic; [
    DSvgIcon.PLAY, DSvgIcon.STOP, DSvgIcon.RECORD, DSvgIcon.LOOP,
    DSvgIcon.WIN_PLAYLIST, DSvgIcon.WIN_CHANNEL_RACK,
    DSvgIcon.WIN_PIANO_ROLL, DSvgIcon.WIN_BROWSER,
    DSvgIcon.WIN_MIXER,
    DSvgIcon.WIN_PLUGIN, DSvgIcon.TOOL_DRAW, DSvgIcon.TOOL_PAINT,
    DSvgIcon.TOOL_DELETE, DSvgIcon.TOOL_MUTE, DSvgIcon.TOOL_SLICE,
  ]) {
    drawSvgIcon(c, DRect(x, 8, x + 16, 24), ic, RGBA(240, 244, 250, 255));
    x += 16;
  }

  // Verify non-background pixels were rasterized by the SVG path engine
  int lit = 0;
  foreach (y; 8 .. 24) {
    auto row = surf.scanline(y);
    foreach (px; 4 .. 240) {
      if (row[px].r > 100)
        ++lit;
    }
  }
  assert(lit > 200, "Expected SVG icons to rasterize crisp foreground pixels");
}
