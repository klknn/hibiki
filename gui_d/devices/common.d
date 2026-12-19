module gui_d.devices.common;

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

enum BuiltinDeviceKind {
  GENERIC,
  EQ,
  COMPRESSOR,
  LIMITER,
  HOTT,
  MAXIM,
  DELAY,
  REVERB,
  PHASER,
  CHORUS,
  BITCRUSHER,
  ENVELOPE_SHAPER,
  CONVOLVER,
  VOCODEY,
  STEREO_WIDTH,
  ACID_BASS,
  THREE_OSC,
  SAMPLER,
  KIZAMI,
  EPIANO,
  ORGAN,
  DRUM_MACHINE,
  DR8_MODULE,
  FILM,
  SYLPH,
  AUX,
  FLARE,
  VELOFILTER,
  GATOR,
  TRIM,
  SPECTRA,
  CHROMA,
  CHRONOCUT,
  AETHERVERB,
  KASSET,
  DRIFTSHIFT,
  PRISM_WT,
  NEBULA,
  RESONA,
  HARMONIA,
  KUMI,
}

/// Maps a plugin URI/name to its custom builtin device UI variant (`GENERIC` if none).
BuiltinDeviceKind resolveBuiltinDeviceKind(const(PluginSlotState)* plug) pure nothrow @safe {
  if (!plug)
    return BuiltinDeviceKind.GENERIC;
  const string u = plug.uri;
  if (u == "builtin://eq")
    return BuiltinDeviceKind.EQ;
  if (u == "builtin://compressor")
    return BuiltinDeviceKind.COMPRESSOR;
  if (u == "builtin://limiter")
    return BuiltinDeviceKind.LIMITER;
  if (u == "builtin://hott")
    return BuiltinDeviceKind.HOTT;
  if (u == "builtin://maxim")
    return BuiltinDeviceKind.MAXIM;
  if (u == "builtin://delay")
    return BuiltinDeviceKind.DELAY;
  if (u == "builtin://reverb")
    return BuiltinDeviceKind.REVERB;
  if (u == "builtin://phaser")
    return BuiltinDeviceKind.PHASER;
  if (u == "builtin://chorus")
    return BuiltinDeviceKind.CHORUS;
  if (u == "builtin://bitcrusher")
    return BuiltinDeviceKind.BITCRUSHER;
  if (u == "builtin://envelope_shaper")
    return BuiltinDeviceKind.ENVELOPE_SHAPER;
  if (u == "builtin://convolver")
    return BuiltinDeviceKind.CONVOLVER;
  if (u == "builtin://vocodey")
    return BuiltinDeviceKind.VOCODEY;
  if (u == "builtin://stereo_width")
    return BuiltinDeviceKind.STEREO_WIDTH;
  if (u == "builtin://acid_bass")
    return BuiltinDeviceKind.ACID_BASS;
  if (u == "builtin://3xosc")
    return BuiltinDeviceKind.THREE_OSC;
  if (u == "builtin://sampler")
    return BuiltinDeviceKind.SAMPLER;
  if (u == "builtin://kizami")
    return BuiltinDeviceKind.KIZAMI;
  if (u == "builtin://epiano")
    return BuiltinDeviceKind.EPIANO;
  if (u == "builtin://organ")
    return BuiltinDeviceKind.ORGAN;
  if (u == "builtin://drum_machine")
    return BuiltinDeviceKind.DRUM_MACHINE;
  if (u.length >= 14 && u[0 .. 14] == "builtin://dr8_")
    return BuiltinDeviceKind.DR8_MODULE;
  if (u == "builtin://film" || (u.length >= 14 && u[0 .. 14] == "builtin://film"))
    return BuiltinDeviceKind.FILM;
  if (u == "builtin://sylph")
    return BuiltinDeviceKind.SYLPH;
  if (u == "builtin://aux")
    return BuiltinDeviceKind.AUX;
  if (u == "builtin://flare")
    return BuiltinDeviceKind.FLARE;
  if (u == "builtin://velofilter")
    return BuiltinDeviceKind.VELOFILTER;
  if (u == "builtin://gator")
    return BuiltinDeviceKind.GATOR;
  if (u == "builtin://trim")
    return BuiltinDeviceKind.TRIM;
  if (u == "builtin://spectra")
    return BuiltinDeviceKind.SPECTRA;
  if (u == "builtin://chroma")
    return BuiltinDeviceKind.CHROMA;
  if (u == "builtin://chronocut")
    return BuiltinDeviceKind.CHRONOCUT;
  if (u == "builtin://aetherverb")
    return BuiltinDeviceKind.AETHERVERB;
  if (u == "builtin://kasset")
    return BuiltinDeviceKind.KASSET;
  if (u == "builtin://driftshift")
    return BuiltinDeviceKind.DRIFTSHIFT;
  if (u == "builtin://prism_wt")
    return BuiltinDeviceKind.PRISM_WT;
  if (u == "builtin://nebula")
    return BuiltinDeviceKind.NEBULA;
  if (u == "builtin://resona")
    return BuiltinDeviceKind.RESONA;
  if (u == "builtin://harmonia")
    return BuiltinDeviceKind.HARMONIA;
  if (u == "builtin://kumi")
    return BuiltinDeviceKind.KUMI;
  return BuiltinDeviceKind.GENERIC;
}

/// Natural logical-dp body dimensions `(w, h)` matching each Swing device panel's proportions.
struct DevicePreferredSize {
  int width;
  int height;
}

DevicePreferredSize preferredDeviceBodySize(BuiltinDeviceKind kind) pure nothrow @safe {
  final switch (kind) {
  case BuiltinDeviceKind.AUX:
    return DevicePreferredSize(220, 175);
  case BuiltinDeviceKind.LIMITER:
    return DevicePreferredSize(280, 195);
  case BuiltinDeviceKind.CONVOLVER:
    return DevicePreferredSize(340, 185);
  case BuiltinDeviceKind.DR8_MODULE:
    return DevicePreferredSize(320, 215);
  case BuiltinDeviceKind.STEREO_WIDTH:
    return DevicePreferredSize(340, 200);
  case BuiltinDeviceKind.BITCRUSHER:
    return DevicePreferredSize(350, 205);
  case BuiltinDeviceKind.COMPRESSOR:
    return DevicePreferredSize(380, 235);
  case BuiltinDeviceKind.CHORUS:
    return DevicePreferredSize(400, 210);
  case BuiltinDeviceKind.VOCODEY:
    return DevicePreferredSize(430, 225);
  case BuiltinDeviceKind.DELAY:
    return DevicePreferredSize(440, 235);
  case BuiltinDeviceKind.REVERB:
    return DevicePreferredSize(440, 235);
  case BuiltinDeviceKind.ENVELOPE_SHAPER:
    return DevicePreferredSize(440, 250);
  case BuiltinDeviceKind.EQ:
    return DevicePreferredSize(460, 255);
  case BuiltinDeviceKind.MAXIM:
    return DevicePreferredSize(450, 260);
  case BuiltinDeviceKind.EPIANO:
    return DevicePreferredSize(460, 235);
  case BuiltinDeviceKind.ORGAN:
    return DevicePreferredSize(480, 255);
  case BuiltinDeviceKind.PHASER:
    return DevicePreferredSize(500, 250);
  case BuiltinDeviceKind.ACID_BASS:
    return DevicePreferredSize(520, 240);
  case BuiltinDeviceKind.HOTT:
    return DevicePreferredSize(540, 255);
  case BuiltinDeviceKind.SAMPLER:
    return DevicePreferredSize(440, 320);
  case BuiltinDeviceKind.KIZAMI:
    return DevicePreferredSize(540, 320);
  case BuiltinDeviceKind.THREE_OSC:
    return DevicePreferredSize(440, 330);
  case BuiltinDeviceKind.DRUM_MACHINE:
    return DevicePreferredSize(580, 320);
  case BuiltinDeviceKind.FILM:
    return DevicePreferredSize(740, 380);
  case BuiltinDeviceKind.SYLPH:
    return DevicePreferredSize(860, 456);
  case BuiltinDeviceKind.FLARE:
    return DevicePreferredSize(560, 290);
  case BuiltinDeviceKind.VELOFILTER:
    return DevicePreferredSize(500, 275);
  case BuiltinDeviceKind.GATOR:
    return DevicePreferredSize(440, 245);
  case BuiltinDeviceKind.TRIM:
    return DevicePreferredSize(360, 210);
  case BuiltinDeviceKind.SPECTRA:
    return DevicePreferredSize(520, 255);
  case BuiltinDeviceKind.CHROMA:
    return DevicePreferredSize(360, 225);
  case BuiltinDeviceKind.CHRONOCUT:
    return DevicePreferredSize(560, 320);
  case BuiltinDeviceKind.AETHERVERB:
    return DevicePreferredSize(520, 290);
  case BuiltinDeviceKind.KASSET:
    return DevicePreferredSize(540, 300);
  case BuiltinDeviceKind.DRIFTSHIFT:
    return DevicePreferredSize(440, 260);
  case BuiltinDeviceKind.PRISM_WT:
    return DevicePreferredSize(780, 440);
  case BuiltinDeviceKind.NEBULA:
    return DevicePreferredSize(560, 320);
  case BuiltinDeviceKind.RESONA:
    return DevicePreferredSize(560, 310);
  case BuiltinDeviceKind.HARMONIA:
    return DevicePreferredSize(580, 330);
  case BuiltinDeviceKind.KUMI:
    return DevicePreferredSize(640, 360);
  case BuiltinDeviceKind.GENERIC:
    return DevicePreferredSize(420, 240);
  }
}

/// Clamps oversized `bodyRc` to each device's natural max aspect box so controls never stretch thinly.
Rect fitDeviceBodyRect(Rect bodyRc, BuiltinDeviceKind kind) nothrow @safe {
  const sz = preferredDeviceBodySize(kind);
  const int maxW = dp((sz.width * 5) / 4);
  const int maxH = dp((sz.height * 23) / 20);
  const int w = (bodyRc.width > maxW) ? maxW : bodyRc.width;
  const int h = (bodyRc.height > maxH) ? maxH : bodyRc.height;
  const int x0 = bodyRc.left + (bodyRc.width - w) / 2;
  const int y0 = bodyRc.top + (bodyRc.height - h) / 2;
  return Rect(x0, y0, x0 + w, y0 + h);
}

/// Returns true when the builtin device provides a dedicated Swing-ported custom panel.
bool hasCustomBuiltinDeviceUi(const(PluginSlotState)* plug) pure nothrow @safe {
  return resolveBuiltinDeviceKind(plug) != BuiltinDeviceKind.GENERIC;
}

/// Interactive state for custom builtin device UIs (band selection, sub-tabs, drawbar/graph drag).
struct BuiltinDeviceUiState {
  int eqSelectedBand = 0;
  int eqDragBand = -1;
  int eqDragStartY = 0;
  float eqDragStartQ = 0.35f;

  int maximBandTab = 3; // 0=Low,1=Mid,2=High,3=Master,4=Xover
  int hottTab = 0; // 0=Time,1=Below,2=Above
  int hottDragBand = -1;
  int hottDragMode = 0; // 0=downThresh, 1=upThresh, 2=attack/upRatio, 3=release/downRatio
  int drumSelPad = 0;
  int envDragPoint = -1;
  int acidActiveNote = -1;
  int filmTab = 0; // 0=MAIN, 1..6=OP1..6, 7..9=F1..3
  int filmDragCell = -1; // 0..71 inside FilM 6x12 matrix
  int sylphPresetIdx = 0; // 0..5 curated Sylph Trance/Kick presets
  int sylphFxTab = 0; // 0=DIST, 1=CHORUS, 2=DELAY, 3=REVERB
  int kizamiDragMarker = -1; // 0..7 dragged slice marker index
  int kizamiSelSlice = 0; // 0..7 selected slice index
  int chronoCurveTab = 0; // 0=Time curve, 1=Vol curve
  int chronoDragPoint = -1; // 0..8 dragged ChronoCut breakpoint index
  int chronoSyncedTimeSlot = -1;
  bool[3] kumiChainSolo = [false, false, false];
  bool[3] kumiChainMute = [false, false, false];
  float[3] kumiChainGain = [0.75f, 0.75f, 0.75f];
  float[3] kumiChainPan = [0.5f, 0.5f, 0.5f];
  float[3] kumiChainDryWet = [1.0f, 1.0f, 1.0f];
  int[3] kumiChainLatencySamples = [0, 0, 0];
  int[8] kumiMacroAssignCount = [2, 1, 1, 0, 0, 0, 0, 0];
  int kumiSelectedChain = 0;
  int chronoSyncedVolSlot = -1;
  float[9] chronoTimePts = [
    0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f
  ];
  float[9] chronoVolPts = [1.0f, 1.0f, 1.0f, 1.0f, 1.0f, 1.0f, 1.0f, 1.0f, 1.0f];
  int prismEnvTab = 0; // 0=Env1(Amp), 1=Env2(Mod), 2=Env3(Mod)

  int activeDragParamId = -1;
  int dragStartY = 0;
  float dragStartVal = 0.0f;
  float dragDefaultVal = 0.5f;
  Rect activeDragSliderRc;
  bool dragIsVerticalSlider = false;
  bool dragInvertVertical = false;
}

/// Interactive knob descriptor built during device layout for uniform rendering and hit-testing.
struct DeviceKnobSpec {
  uint paramId;
  string label;
  float defaultVal;
  uint accent;
  Rect cellRc;
  int cx;
  int cy;
  int r;
  string formattedVal;
  int knobStyle = 0; // 0=FlPalette dark knob, 1=TB-303 brushed silver+red ring, 2=light text on dark
  bool lightBg = false;
}

/// Interactive pill/toggle button descriptor built during layout.
struct DevicePillSpec {
  Rect rc;
  string label;
  bool active;
  uint activeColor;
  int actionKind; // 0=set param to targetVal, 1=toggle param 0/1, 2=ui tab, 3=virtual note, 4=load wav, 5=step param delta
  uint paramId;
  float targetVal;
  int uiTabVal;
  bool visibleButton = true;
}

package float clamp01(float v) pure nothrow @safe {
  if (v < 0.0f)
    return 0.0f;
  if (v > 1.0f)
    return 1.0f;
  return v;
}

float readPlugParam(const(PluginSlotState)* plug, uint paramId, float fallback = 0.5f) pure nothrow @safe {
  if (!plug)
    return fallback;
  foreach (const ref pm; plug.params) {
    if (pm.id == paramId)
      return clamp01(pm.currentValue);
  }
  if (paramId < plug.params.length && plug.params[paramId].id == paramId) {
    return clamp01(plug.params[paramId].currentValue);
  }
  return fallback;
}

void writePlugParam(PluginSlotState* plug, uint paramId, float value,
    float defaultVal = 0.5f, string label = null) @safe {
  if (!plug)
    return;
  const float v = clamp01(value);
  foreach (ref pm; plug.params) {
    if (pm.id == paramId) {
      pm.currentValue = v;
      return;
    }
  }
  plug.params ~= ParamItemState(paramId, label.length > 0 ? label : format("P%d",
      paramId), clamp01(defaultVal), v);
}

package float normalizeDb(float db, float minDb, float maxDb) pure nothrow @safe {
  if (maxDb <= minDb)
    return 0.0f;
  return clamp01((db - minDb) / (maxDb - minDb));
}

// =========================================================================
// EQ Eight Math (mirrors EqDevicePanel.java & BuiltinEq)
// =========================================================================

package float eqNormToFreq(float norm) nothrow @safe {
  return 20.0f * powf(1000.0f, clamp01(norm));
}

package float eqFreqToNorm(float freq) nothrow @safe {
  if (freq <= 20.0f)
    return 0.0f;
  if (freq >= 20000.0f)
    return 1.0f;
  return log10f(freq / 20.0f) / 3.0f;
}

package float eqNormToQ(float norm) nothrow @safe {
  return 0.1f * powf(100.0f, clamp01(norm));
}

package float eqQToNorm(float q) nothrow @safe {
  if (q <= 0.1f)
    return 0.0f;
  if (q >= 10.0f)
    return 1.0f;
  return log10f(q / 0.1f) / 2.0f;
}

package float evalFlareTransfer(float x, int curveIdx, float driveNorm, float biasNorm) nothrow @safe {
  const float drive = 1.0f + clamp01(driveNorm) * 15.0f;
  const float bias = (clamp01(biasNorm) - 0.5f) * 1.2f;
  const float v = x * drive + bias;
  switch (curveIdx) {
  case 0: // Soft Clip
    return tanhf(v);
  case 1: // Tube Bias
    return tanhf(v + 0.35f * v * v);
  case 2: // Tape
    return (2.0f / 3.14159265f) * atanf(v * 1.4f);
  case 3: // Hard Clip
    return v > 1.0f ? 1.0f : (v < -1.0f ? -1.0f : v);
  case 4: // Wavefold
    return sinf(v * 1.8f);
  case 5: // Bit Rectify
    return v >= 0.0f ? tanhf(v) : -0.35f * tanhf(-v);
  default: // Diode
    return v >= 0.0f ? tanhf(v * 1.3f) : 0.6f * tanhf(v * 0.7f);
  }
}

package float evalVeloFilterMagDb(float freq, int mode, float cutoffHz, float resoNorm,
    float morph) nothrow @safe {
  const float fc = cutoffHz > 20.0f ? cutoffHz : 20.0f;
  const float r = freq / fc;
  const float logR = log10f(r > 1e-4f ? r : 1e-4f);
  const float q = 0.5f + clamp01(resoNorm) * 14.0f;
  const float resPeak = (q > 0.7f) ? (10.0f * log10f(q) * expf(-(logR * logR) / 0.025f)) : 0.0f;
  float db = 0.0f;
  switch (mode) {
  case 0: // LP12
    db = (r > 1.0f ? -12.0f * (logR / 0.30103f) : 0.0f) + resPeak;
    break;
  case 1: // LP24
    db = (r > 1.0f ? -24.0f * (logR / 0.30103f) : 0.0f) + resPeak * 1.2f;
    break;
  case 2: // HP12
    db = (r < 1.0f ? 12.0f * (logR / 0.30103f) : 0.0f) + resPeak;
    break;
  case 3: // HP24
    db = (r < 1.0f ? 24.0f * (logR / 0.30103f) : 0.0f) + resPeak * 1.2f;
    break;
  case 4: // BP12
    db = -12.0f * (logR >= 0.0f ? logR : -logR) / 0.30103f + resPeak * 0.8f;
    break;
  case 5: // BP24
    db = -20.0f * (logR >= 0.0f ? logR : -logR) / 0.30103f + resPeak;
    break;
  case 6: // Notch
    db = -22.0f * expf(-(logR * logR) / (0.04f / (0.5f + resoNorm * 2.5f)));
    break;
  case 7: // Comb
    db = (3.0f + resoNorm * 9.0f) * cosf(6.2831853f * freq / fc);
    break;
  default: { // Morph: LP -> BP -> HP -> Notch
      const float m = clamp01(morph) * 3.0f;
      const float lp = (r > 1.0f ? -12.0f * (logR / 0.30103f) : 0.0f) + resPeak;
      const float bp = -12.0f * (logR >= 0.0f ? logR : -logR) / 0.30103f + resPeak * 0.8f;
      const float hp = (r < 1.0f ? 12.0f * (logR / 0.30103f) : 0.0f) + resPeak;
      const float nt = -20.0f * expf(-(logR * logR) / 0.03f);
      if (m < 1.0f)
        db = lp * (1.0f - m) + bp * m;
      else if (m < 2.0f)
        db = bp * (2.0f - m) + hp * (m - 1.0f);
      else
        db = hp * (3.0f - m) + nt * (m - 2.0f);
      break;
    }
  }
  if (db < -28.0f)
    db = -28.0f;
  else if (db > 20.0f)
    db = 20.0f;
  return db;
}

package int eqNormToTypeIdx(float norm) pure nothrow @safe {
  if (norm < 0.1f)
    return 0; // Off
  if (norm < 0.3f)
    return 1; // LP
  if (norm < 0.5f)
    return 2; // HP
  if (norm < 0.7f)
    return 3; // LS
  if (norm < 0.9f)
    return 4; // HS
  return 5; // Bell
}

package float eqTypeIdxToNorm(int idx) pure nothrow @safe {
  static immutable float[6] TYPE_NORMS = [0.0f, 0.2f, 0.4f, 0.6f, 0.8f, 1.0f];
  if (idx < 0 || idx >= 6)
    return 0.0f;
  return TYPE_NORMS[idx];
}

package float eqBandGainDbAtFreq(const(PluginSlotState)* plug, int b, float freq) nothrow @safe {
  const int typeIdx = eqNormToTypeIdx(readPlugParam(plug, cast(uint)b, 0.0f));
  if (typeIdx == 0)
    return 0.0f;
  static immutable float[8] DEF_FREQS = [
    30, 80, 250, 700, 2000, 5000, 10000, 16000
  ];
  const float bandFreq = eqNormToFreq(readPlugParam(plug, cast(uint)(8 + b),
      eqFreqToNorm(DEF_FREQS[b])));
  const float gainDb = (readPlugParam(plug, cast(uint)(16 + b), 0.5f) - 0.5f) * 48.0f;
  const float q = eqNormToQ(readPlugParam(plug, cast(uint)(24 + b), 0.425f));
  const float ratio = freq / (bandFreq > 1.0f ? bandFreq : 1.0f);
  const float logR = log10f(ratio > 1e-4f ? ratio : 1e-4f);

  switch (typeIdx) {
  case 1: // LP
    if (ratio <= 1.0f)
      return 0.0f;
    return -12.0f * (logR / 0.30103f);
  case 2: // HP
    if (ratio >= 1.0f)
      return 0.0f;
    return 12.0f * (logR / 0.30103f);
  case 3: { // Low Shelf
      const float t = 1.0f / (1.0f + powf(ratio, 2.0f * (q > 0.5f ? q : 0.5f)));
      return gainDb * t;
    }
  case 4: { // High Shelf
      const float t = powf(ratio, 2.0f * (q > 0.5f ? q : 0.5f)) / (
          1.0f + powf(ratio, 2.0f * (q > 0.5f ? q : 0.5f)));
      return gainDb * t;
    }
  default: { // Bell
      const float bw = 0.5f / (q > 0.2f ? q : 0.2f);
      return gainDb * expf(-(logR * logR) / (2.0f * bw * bw));
    }
  }
}

package float eqCompositeDbAtFreq(const(PluginSlotState)* plug, float freq) nothrow @safe {
  float total = 0.0f;
  foreach (b; 0 .. 8) {
    total += eqBandGainDbAtFreq(plug, b, freq);
  }
  return total;
}

package string formatDb(float db) @safe {
  return format("%+.1fdB", db);
}

package string formatFreq(float hz) @safe {
  return hz >= 1000.0f ? format("%.1fk", hz / 1000.0f) : format("%.0fHz", hz);
}

package string formatPercent(float n) @safe {
  return format("%d%%", cast(int)(clamp01(n) * 100.0f + 0.5f));
}

package string formatMsFromExp(float n, float minMs, float maxRatio) @safe {
  const float ms = minMs * powf(maxRatio, clamp01(n));
  return ms >= 1000.0f ? format("%.2fs", ms / 1000.0f) : format("%.0fms", ms);
}

package string formatRatio(float n) @safe {
  const float r = 1.0f + clamp01(n) * 19.0f;
  return r >= 19.5f ? "inf:1" : format("%.1f:1", r);
}

package string midiNoteToChromaticName(int note) @safe {
  static immutable string[12] NAMES = [
    "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"
  ];
  if (note < 0 || note > 127)
    return "--";
  const int oct = (note / 12) - 1;
  return format("%s%d", NAMES[note % 12], oct);
}

struct DeviceSliderSpec {
  Rect rc;
  uint paramId;
  string label;
  float defaultVal;
  uint accent;
}

struct DeviceLayout {
  BuiltinDeviceKind kind = BuiltinDeviceKind.GENERIC;
  Rect panelRc;
  Rect canvasRc;
  Rect footerRc;
  Rect auxRc;
  Rect filmMatrixRc;
  DeviceKnobSpec[] knobs;
  DevicePillSpec[] pills;
  DeviceSliderSpec[] sliders; // Vertical fader bars (0=bottom -> 1=top)
  Rect[] drawbarRcs; // Organ drawbars 0..8
  Rect[] padRcs; // Drum Machine pads 0..15
  Rect[] bandMeterRcs;
  Rect[3] hottBarRcs;
  Rect[3] hottInspectorRcs;
  Rect[72] filmMatrixCells;
  Rect[10] sylphDeckRcs; // [0..2]=OscA,FiltA,EnvA; [3..5]=OscB,FiltB,EnvB; [6..8]=FxSel,Sub/Mod,LFO; [9]=ChainLCD
  Rect[4] sylphFxBlockRcs; // Serial FX routing blocks inside central LCD
  Rect[4] sylphFxPowerRcs; // Individual ON/OFF LED switches inside each FX block
  Rect[4] sylphEnvCurveRcs; // [0]=AmpA, [1]=FiltA, [2]=AmpB, [3]=FiltB mini ADSR silhouettes
  Rect[2] prismOscCanvasRcs; // PrismWT Osc A / Osc B wavetable frame preview canvases
  Rect[3] prismEnvCurveRcs; // PrismWT Env 1/2/3 mini ADSR silhouettes
  Rect prismModMatrixRc; // PrismWT 8-slot Mod Matrix summary bar
}

package float chronoPresetTimeNorm(int slot, float phase, float cycleBeats) pure nothrow @safe {
  const float tb = phase * cycleBeats;
  float offBeats = 0.0f;
  switch (slot) {
  case 1: // Half-Time
    offBeats = 0.5f * tb;
    break;
  case 2: // 1/2 Stutter
    offBeats = cast(int)(tb / 0.5f) * 0.5f;
    break;
  case 3: // Reverse
    offBeats = 2.0f * (tb - cast(int)tb);
    break;
  case 4: // Tape Stop
    offBeats = 0.5f * cycleBeats * phase * phase;
    break;
  case 5: // Vinyl Scratch
    offBeats = 0.25f * (1.0f - cosf(6.2831853f * phase * 4.0f));
    break;
  case 6: // Quarter-Time
    offBeats = 0.75f * tb;
    break;
  case 7: // 1/4 Stutter
    offBeats = cast(int)(tb / 0.25f) * 0.25f;
    break;
  case 8: // 1/8 Glitch Roll
    offBeats = cast(int)(tb / 0.125f) * 0.125f;
    break;
  case 9: // Reverse Half-Time
    offBeats = 1.5f * (tb - cast(int)(tb * 0.5f) * 2.0f);
    break;
  case 10: { // Fast Tape Stop
      const float u = (tb - cast(int)(tb * 0.5f) * 2.0f) * 0.5f;
      offBeats = u * u * 2.0f;
      break;
    }
  case 11: // 2x Speed
    offBeats = (1.0f - phase) * cycleBeats;
    break;
  default:
    offBeats = 0.0f;
    break;
  }
  return clamp01(1.0f - offBeats / (cycleBeats > 0.0f ? cycleBeats : 8.0f));
}

package float chronoPresetVolNorm(int slot, float phase, float cycleBeats) pure nothrow @safe {
  static immutable ubyte[16] SYNC_GATE = [
    1, 0, 1, 1, 0, 1, 1, 0, 1, 0, 1, 0, 1, 1, 0, 1
  ];
  const float tb = phase * cycleBeats;
  switch (slot) {
  case 1: { // Sidechain Pump
      const float b = tb - cast(int)tb;
      const float g = clamp01(b * 1.4f);
      return g * g;
    }
  case 2:
  case 6: { // 1/8 Gate / Chop
      const float s = (tb * 2.0f) - cast(int)(tb * 2.0f);
      return s < 0.5f ? 1.0f : 0.0f;
    }
  case 3: { // 1/16 Gate
      const float s = (tb * 4.0f) - cast(int)(tb * 4.0f);
      return s < 0.5f ? 1.0f : 0.0f;
    }
  case 4: // Syncopated Gate
    return SYNC_GATE[cast(int)(tb * 4.0f) & 15] ? 1.0f : 0.0f;
  case 5: // Half-Bar Swell
    return (tb * 0.5f) - cast(int)(tb * 0.5f);
  case 7: { // 1/16 Chop
      const float s = (tb * 4.0f) - cast(int)(tb * 4.0f);
      return s < 0.25f ? 1.0f : 0.0f;
    }
  case 8: { // Offbeat Duck
      const float b = (tb + 0.5f) - cast(int)(tb + 0.5f);
      return clamp01(b * 1.6f);
    }
  case 9: { // Triplet Gate
      const float s = (tb * 3.0f) - cast(int)(tb * 3.0f);
      return s < 0.5f ? 1.0f : 0.0f;
    }
  case 10: // Bar Fade-Out
    return clamp01(1.0f - phase);
  case 11: // Mute
    return 0.0f;
  default:
    return 1.0f;
  }
}

package void syncChronoCutBreakpoints(ref BuiltinDeviceUiState ui,
    const(PluginSlotState)* plug, bool forceReset = false) pure nothrow @safe {
  const float cycleBeats = readPlugParam(plug, 4, 1.0f) >= 0.5f ? 8.0f : 4.0f;
  const int tSlot = cast(int)(readPlugParam(plug, 0, 0.0f) * 11.0f + 0.5f);
  const int vSlot = cast(int)(readPlugParam(plug, 1, 0.0f) * 11.0f + 0.5f);
  if (forceReset || ui.chronoSyncedTimeSlot != tSlot) {
    foreach (i; 0 .. 9) {
      ui.chronoTimePts[i] = chronoPresetTimeNorm(tSlot, cast(float)i / 8.0f, cycleBeats);
    }
    ui.chronoSyncedTimeSlot = tSlot;
  }
  if (forceReset || ui.chronoSyncedVolSlot != vSlot) {
    foreach (i; 0 .. 9) {
      ui.chronoVolPts[i] = chronoPresetVolNorm(vSlot, cast(float)i / 8.0f, cycleBeats);
    }
    ui.chronoSyncedVolSlot = vSlot;
  }
}

package void drawPanelGrid(DrawBuf buf, Rect rc, const ref FlPalette pal) {
  buf.fillRect(Rect(rc.left, rc.middley, rc.right, rc.middley + dp(1)), pal
      .borderSubtle);
  buf.fillRect(Rect(rc.left + rc.width / 4, rc.top, rc.left + rc.width / 4 + dp(1),
      rc.bottom), pal.borderSubtle);
  buf.fillRect(Rect(rc.middlex, rc.top, rc.middlex + dp(1), rc.bottom), pal
      .borderSubtle);
  buf.fillRect(Rect(rc.left + (rc.width * 3) / 4, rc.top,
      rc.left + (rc.width * 3) / 4 + dp(1), rc.bottom), pal.borderSubtle);
}

package void drawDbMeterBar(DrawBuf buf, Rect rc, float db, float minDb,
    float maxDb, uint col, string label, FontRef fnt, const ref FlPalette pal) {
  drawThemeCard(buf, rc, pal.bgWindow, pal.borderSubtle, pal, 1.5f, true);
  const float n = normalizeDb(db, minDb, maxDb);
  const int fh = cast(int)(n * (rc.height - dp(2)));
  if (fh > 0) {
    buf.fillRect(Rect(rc.left + dp(1), rc.bottom - dp(1) - fh, rc.right - dp(1), rc
        .bottom - dp(1)), col);
  }
  if (label.length > 0 && rc.width >= dp(14)) {
    drawCenteredText(buf, fnt, Rect(rc.left, rc.bottom - dp(12), rc.right,
        rc.bottom), toUTF32(label), pal.fgMuted);
  }
}

package uint lerpColorRgb(uint a, uint b, float t) pure nothrow @safe {
  const float u = clamp01(t);
  const int ar = (a >> 16) & 0xFF, ag = (a >> 8) & 0xFF, ab = a & 0xFF;
  const int br = (b >> 16) & 0xFF, bg = (b >> 8) & 0xFF, bb = b & 0xFF;
  const uint r = cast(uint)(ar + (br - ar) * u + 0.5f) & 0xFF;
  const uint g = cast(uint)(ag + (bg - ag) * u + 0.5f) & 0xFF;
  const uint bl = cast(uint)(ab + (bb - ab) * u + 0.5f) & 0xFF;
  return (a & 0xFF000000u) | (r << 16) | (g << 8) | bl;
}

package void drawVGradientRect(DrawBuf buf, Rect rc, uint topCol, uint botCol) {
  if (rc.width <= 0 || rc.height <= 0)
    return;
  const int h = rc.height;
  const int step = (h > 48) ? 2 : 1;
  for (int dy = 0; dy < h; dy += step) {
    const float t = (h > 1) ? cast(float)dy / cast(float)(h - 1) : 0.0f;
    const uint col = lerpColorRgb(topCol, botCol, t);
    const int y1 = (dy + step < h) ? (rc.top + dy + step) : rc.bottom;
    buf.fillRect(Rect(rc.left, rc.top + dy, rc.right, y1), col);
  }
}

package void drawAcidLed(DrawBuf buf, float cx, float cy, float r, bool lit) {
  if (lit) {
    drawFilledCircle(buf, cx, cy, r * 1.9f, 0xA8FF3333, COLOR_TRANSPARENT);
    drawFilledCircle(buf, cx, cy, r, 0x00FF3333, 0x00555555);
    drawFilledCircle(buf, cx - r * 0.25f, cy - r * 0.25f, r * 0.35f, 0x40FFFFFF, COLOR_TRANSPARENT);
  } else {
    drawFilledCircle(buf, cx, cy, r, 0x00480808, 0x00666666);
    drawFilledCircle(buf, cx - r * 0.25f, cy - r * 0.25f, r * 0.28f, 0xC8FFFFFF, COLOR_TRANSPARENT);
  }
}

package void drawTb303Knob(DrawBuf buf, int cx, int cy, int r, float normVal) {
  if (r < 4)
    return;
  const float v = clamp01(normVal);
  // 11 radial tick marks around knob perimeter (135 deg -> 405 deg)
  foreach (i; 0 .. 11) {
    const float deg = 135.0f + cast(float)i * 27.0f;
    const float rad = deg * 0.0174532925f;
    const float cs = cosf(rad);
    const float sn = sinf(rad);
    drawThickLine(buf, cx + cs * (r + dpf(1.2f)), cy + sn * (r + dpf(1.2f)),
        cx + cs * (r + dpf(4.0f)), cy + sn * (r + dpf(4.0f)), dpf(1.1f), 0x00333333);
  }
  // Outer brushed silver aluminum skirt + dark inner cap + glowing red value arc + white pointer
  drawFilledCircle(buf, cx + dpf(1.0f), cy + dpf(1.5f), r, 0xB8000000, COLOR_TRANSPARENT);
  drawFilledCircle(buf, cx, cy, r, 0x00D0D4DA, 0x0044484E);
  const float innerR = r * 0.72f;
  drawFilledCircle(buf, cx, cy, innerR, 0x0022262C, COLOR_TRANSPARENT);
  if (v > 0.01f) {
    drawOpenArc(buf, cx, cy, innerR - dpf(1.6f), 135.0f, 135.0f + 270.0f * v, dpf(
        1.6f), 0x00FF3333);
  }
  const float ptrRad = (135.0f + 270.0f * v) * 0.0174532925f;
  drawThickLine(buf, cx, cy, cx + cosf(ptrRad) * (r - dpf(1.5f)),
      cy + sinf(ptrRad) * (r - dpf(1.5f)), dpf(1.8f), 0x00FFFFFF);
}
