module gui_d.device_panels;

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

private float clamp01(float v) pure nothrow @safe {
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

private float normalizeDb(float db, float minDb, float maxDb) pure nothrow @safe {
  if (maxDb <= minDb)
    return 0.0f;
  return clamp01((db - minDb) / (maxDb - minDb));
}

// =========================================================================
// EQ Eight Math (mirrors EqDevicePanel.java & BuiltinEq)
// =========================================================================

private float eqNormToFreq(float norm) nothrow @safe {
  return 20.0f * powf(1000.0f, clamp01(norm));
}

private float eqFreqToNorm(float freq) nothrow @safe {
  if (freq <= 20.0f)
    return 0.0f;
  if (freq >= 20000.0f)
    return 1.0f;
  return log10f(freq / 20.0f) / 3.0f;
}

private float eqNormToQ(float norm) nothrow @safe {
  return 0.1f * powf(100.0f, clamp01(norm));
}

private float eqQToNorm(float q) nothrow @safe {
  if (q <= 0.1f)
    return 0.0f;
  if (q >= 10.0f)
    return 1.0f;
  return log10f(q / 0.1f) / 2.0f;
}

private float evalFlareTransfer(float x, int curveIdx, float driveNorm, float biasNorm) nothrow @safe {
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

private float evalVeloFilterMagDb(float freq, int mode, float cutoffHz, float resoNorm,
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

private int eqNormToTypeIdx(float norm) pure nothrow @safe {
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

private float eqTypeIdxToNorm(int idx) pure nothrow @safe {
  static immutable float[6] TYPE_NORMS = [0.0f, 0.2f, 0.4f, 0.6f, 0.8f, 1.0f];
  if (idx < 0 || idx >= 6)
    return 0.0f;
  return TYPE_NORMS[idx];
}

private float eqBandGainDbAtFreq(const(PluginSlotState)* plug, int b, float freq) nothrow @safe {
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

private float eqCompositeDbAtFreq(const(PluginSlotState)* plug, float freq) nothrow @safe {
  float total = 0.0f;
  foreach (b; 0 .. 8) {
    total += eqBandGainDbAtFreq(plug, b, freq);
  }
  return total;
}

private string formatDb(float db) @safe {
  return format("%+.1fdB", db);
}

private string formatFreq(float hz) @safe {
  return hz >= 1000.0f ? format("%.1fk", hz / 1000.0f) : format("%.0fHz", hz);
}

private string formatPercent(float n) @safe {
  return format("%d%%", cast(int)(clamp01(n) * 100.0f + 0.5f));
}

private string formatMsFromExp(float n, float minMs, float maxRatio) @safe {
  const float ms = minMs * powf(maxRatio, clamp01(n));
  return ms >= 1000.0f ? format("%.2fs", ms / 1000.0f) : format("%.0fms", ms);
}

private string formatRatio(float n) @safe {
  const float r = 1.0f + clamp01(n) * 19.0f;
  return r >= 19.5f ? "inf:1" : format("%.1f:1", r);
}

private string midiNoteToChromaticName(int note) @safe {
  static immutable string[12] NAMES = [
    "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"
  ];
  if (note < 0 || note > 127)
    return "--";
  const int oct = (note / 12) - 1;
  return format("%s%d", NAMES[note % 12], oct);
}

/// Curated factory patch names for Sylph (`builtin://sylph`).
public immutable string[6] SYLPH_PRESET_NAMES = [
  "Trance Lead", "Hard Kick", "909 Punch", "Pluck", "Hive Pad", "Psy Bass",
];

/// Applies built-in factory preset `presetIdx` directly into `plug.params`.
bool applyBuiltinDevicePreset(PluginSlotState* plug, ref BuiltinDeviceUiState ui, int presetIdx) @safe {
  if (!plug)
    return false;
  const int idx = ((presetIdx % 6) + 6) % 6;
  const auto kind = resolveBuiltinDeviceKind(plug);
  if (kind == BuiltinDeviceKind.SYLPH) {
    ui.sylphPresetIdx = idx;
    foreach (uint pid; 0 .. 71) {
      writePlugParam(plug, pid, SYLPH_PRESETS[idx][pid], SYLPH_PRESETS[0][pid]);
    }
    return true;
  }
  if (kind == BuiltinDeviceKind.PRISM_WT) {
    // Initialize all 80 PrismWT parameters to clean defaults then apply curated overrides
    foreach (uint pid; 0 .. 80) {
      float defVal = 0.0f;
      if (pid == 4 || pid == 5 || pid == 6 || pid == 8 || pid == 13 || pid == 14 ||
          pid == 15 || pid == 17 || pid == 19 || pid == 26 || pid == 56 || pid == 59 ||
          pid == 62 || pid == 65 || pid == 68 || pid == 71 || pid == 74 || pid == 77)
        defVal = 0.5f;
      else if (pid == 7)
        defVal = 0.8f;
      else if (pid == 25 || pid == 27 || pid == 37 || pid == 39)
        defVal = 0.25f;
      else if (pid == 28)
        defVal = 0.85f;
      else if (pid == 29)
        defVal = 0.15f;
      else if (pid == 32 || pid == 79)
        defVal = 1.0f;
      else if (pid == 36)
        defVal = 0.02f;
      else if (pid == 38 || pid == 78)
        defVal = 0.8f;
      writePlugParam(plug, pid, defVal, defVal);
    }
    switch (idx) {
    case 0: // Saw Morph Lead
      writePlugParam(plug, 0, 0.0f, 0.0f);
      writePlugParam(plug, 1, 0.65f, 0.0f);
      writePlugParam(plug, 7, 0.85f, 0.8f);
      writePlugParam(plug, 9, 0.2f, 0.0f);
      writePlugParam(plug, 10, 0.35f, 0.0f);
      writePlugParam(plug, 16, 0.55f, 0.0f);
      writePlugParam(plug, 23, 3.0f / 7.0f, 0.0f);
      writePlugParam(plug, 25, 0.35f, 0.25f);
      writePlugParam(plug, 26, 0.70f, 0.5f);
      writePlugParam(plug, 27, 0.25f, 0.25f);
      writePlugParam(plug, 28, 0.78f, 0.85f);
      writePlugParam(plug, 29, 0.22f, 0.15f);
      writePlugParam(plug, 54, 2.0f / 7.0f, 0.0f);
      writePlugParam(plug, 55, 7.0f / 12.0f, 0.0f);
      writePlugParam(plug, 56, 0.675f, 0.5f);
      break;
    case 1: // Warm Analog Pad
      writePlugParam(plug, 0, 0.2f, 0.0f);
      writePlugParam(plug, 1, 0.25f, 0.0f);
      writePlugParam(plug, 7, 0.75f, 0.8f);
      writePlugParam(plug, 9, 0.2f, 0.0f);
      writePlugParam(plug, 10, 0.70f, 0.0f);
      writePlugParam(plug, 16, 0.65f, 0.0f);
      writePlugParam(plug, 23, 5.0f / 7.0f, 0.0f);
      writePlugParam(plug, 24, 1.0f / 3.0f, 0.0f);
      writePlugParam(plug, 25, 0.45f, 0.25f);
      writePlugParam(plug, 26, 0.90f, 0.5f);
      writePlugParam(plug, 27, 0.0f, 0.25f);
      writePlugParam(plug, 28, 0.58f, 0.85f);
      writePlugParam(plug, 29, 0.18f, 0.15f);
      writePlugParam(plug, 36, 0.12f, 0.02f);
      writePlugParam(plug, 37, 0.35f, 0.25f);
      writePlugParam(plug, 38, 0.88f, 0.8f);
      writePlugParam(plug, 39, 0.55f, 0.25f);
      break;
    case 2: // Vocal Choir
      writePlugParam(plug, 0, 0.6f, 0.0f);
      writePlugParam(plug, 1, 0.45f, 0.0f);
      writePlugParam(plug, 7, 0.85f, 0.8f);
      writePlugParam(plug, 9, 0.6f, 0.0f);
      writePlugParam(plug, 10, 0.75f, 0.0f);
      writePlugParam(plug, 16, 0.60f, 0.0f);
      writePlugParam(plug, 23, 4.0f / 7.0f, 0.0f);
      writePlugParam(plug, 24, 1.0f, 0.0f);
      writePlugParam(plug, 25, 0.30f, 0.25f);
      writePlugParam(plug, 26, 0.85f, 0.5f);
      writePlugParam(plug, 35, 0.5f, 0.0f);
      writePlugParam(plug, 28, 0.72f, 0.85f);
      writePlugParam(plug, 29, 0.25f, 0.15f);
      writePlugParam(plug, 31, 0.75f, 0.0f);
      writePlugParam(plug, 32, 0.65f, 1.0f);
      writePlugParam(plug, 33, 0.20f, 0.0f);
      writePlugParam(plug, 36, 0.10f, 0.02f);
      writePlugParam(plug, 39, 0.45f, 0.25f);
      break;
    case 3: // FM Glass Bell
      writePlugParam(plug, 0, 0.8f, 0.0f);
      writePlugParam(plug, 1, 0.35f, 0.0f);
      writePlugParam(plug, 2, 1.0f, 0.0f);
      writePlugParam(plug, 3, 0.35f, 0.0f);
      writePlugParam(plug, 7, 0.85f, 0.8f);
      writePlugParam(plug, 9, 0.4f, 0.0f);
      writePlugParam(plug, 10, 0.60f, 0.0f);
      writePlugParam(plug, 16, 0.45f, 0.0f);
      writePlugParam(plug, 27, 0.0f, 0.25f);
      writePlugParam(plug, 28, 0.88f, 0.85f);
      writePlugParam(plug, 36, 0.005f, 0.02f);
      writePlugParam(plug, 37, 0.45f, 0.25f);
      writePlugParam(plug, 38, 0.25f, 0.8f);
      writePlugParam(plug, 39, 0.55f, 0.25f);
      break;
    case 4: // Sub Wobble Bass
      writePlugParam(plug, 0, 0.0f, 0.0f);
      writePlugParam(plug, 1, 0.85f, 0.0f);
      writePlugParam(plug, 2, 0.4f, 0.0f);
      writePlugParam(plug, 3, 0.40f, 0.0f);
      writePlugParam(plug, 4, 0.25f, 0.5f);
      writePlugParam(plug, 7, 0.85f, 0.8f);
      writePlugParam(plug, 19, 0.25f, 0.5f);
      writePlugParam(plug, 20, 0.75f, 0.0f);
      writePlugParam(plug, 28, 0.45f, 0.85f);
      writePlugParam(plug, 29, 0.45f, 0.15f);
      writePlugParam(plug, 30, 0.35f, 0.0f);
      writePlugParam(plug, 49, 0.45f, 0.0f);
      writePlugParam(plug, 54, 4.0f / 7.0f, 0.0f);
      writePlugParam(plug, 55, 7.0f / 12.0f, 0.0f);
      writePlugParam(plug, 56, 0.70f, 0.5f);
      writePlugParam(plug, 78, 0.82f, 0.8f);
      break;
    default: // Digital Acid
      writePlugParam(plug, 0, 0.4f, 0.0f);
      writePlugParam(plug, 1, 0.75f, 0.0f);
      writePlugParam(plug, 2, 0.2f, 0.0f);
      writePlugParam(plug, 3, 0.45f, 0.0f);
      writePlugParam(plug, 7, 0.90f, 0.8f);
      writePlugParam(plug, 28, 0.48f, 0.85f);
      writePlugParam(plug, 29, 0.62f, 0.15f);
      writePlugParam(plug, 30, 0.40f, 0.0f);
      writePlugParam(plug, 38, 0.55f, 0.8f);
      writePlugParam(plug, 41, 0.18f, 0.0f);
      writePlugParam(plug, 42, 0.10f, 0.0f);
      writePlugParam(plug, 54, 2.0f / 7.0f, 0.0f);
      writePlugParam(plug, 55, 7.0f / 12.0f, 0.0f);
      writePlugParam(plug, 56, 0.775f, 0.5f);
      break;
    }
    return true;
  }
  if (kind == BuiltinDeviceKind.NEBULA) {
    static immutable float[19][6] NB_PRESETS = [
      [
        1.0f, 0.30f, 0.35f, 0.45f, 0.65f, 0.50f, 0.12f, 0.0f, 0.80f, 0.0f,
        0.08f, 0.30f, 0.85f, 0.50f, 0.85f, 0.15f, 0.47f, 0.82f, 1.0f
      ],
      [
        0.5f, 0.45f, 0.08f, 0.65f, 0.55f, 0.50f, 0.04f, 1.0f / 3.0f, 0.65f,
        0.0f, 0.12f, 0.30f, 0.90f, 0.60f, 0.72f, 0.12f, 0.47f, 0.80f, 1.0f
      ],
      [
        0.0f, 0.20f, 0.18f, 0.15f, 0.75f, 0.50f, 0.08f, 1.0f, 0.60f, 0.0f,
        0.005f, 0.25f, 0.65f, 0.20f, 0.90f, 0.20f, 0.47f, 0.85f, 1.0f
      ],
      [
        1.0f, 0.55f, 0.45f, 0.28f, 0.50f, 0.48f, 0.18f, 2.0f / 3.0f, 0.55f,
        0.0f, 0.06f, 0.30f, 0.80f, 0.35f, 0.58f, 0.22f, 0.47f, 0.82f, 1.0f
      ],
      [
        1.0f, 0.35f, 0.28f, 0.50f, 0.70f, 0.75f, 0.05f, 0.0f, 0.90f, 0.0f,
        0.10f, 0.25f, 0.85f, 0.55f, 0.82f, 0.18f, 0.47f, 0.80f, 1.0f
      ],
      [
        0.5f, 0.25f, 0.12f, 0.75f, 0.60f, 0.25f, 0.02f, 1.0f / 3.0f, 0.70f,
        0.0f, 0.10f, 0.30f, 0.92f, 0.50f, 0.62f, 0.25f, 0.47f, 0.84f, 1.0f
      ],
    ];
    foreach (uint pid; 0 .. 19)
      writePlugParam(plug, pid, NB_PRESETS[idx][pid], NB_PRESETS[0][pid]);
    return true;
  }
  if (kind == BuiltinDeviceKind.RESONA) {
    static immutable float[16][6] RS_PRESETS = [
      [
        0.0f, 1.0f / 3.0f, 0.88f, 0.55f, 0.18f, 0.25f, 0.75f, 0.68f, 0.35f,
        0.0f, 0.02f, 0.50f, 0.45f, 0.50f, 0.82f, 1.0f
      ],
      [
        1.0f, 0.0f, 0.90f, 0.42f, 0.15f, 0.35f, 0.68f, 0.62f, 0.30f,
        1.0f / 3.0f, 0.05f, 0.48f, 0.55f, 0.50f, 0.84f, 1.0f
      ],
      [
        1.0f, 0.0f, 0.92f, 0.85f, 0.10f, 0.12f, 0.88f, 0.88f, 0.65f,
        2.0f / 3.0f, 0.22f, 0.55f, 0.70f, 0.50f, 0.80f, 1.0f
      ],
      [
        0.0f, 1.0f, 0.85f, 0.45f, 0.65f, 0.28f, 0.62f, 0.75f, 0.45f, 0.0f,
        0.0f, 0.50f, 0.50f, 0.50f, 0.82f, 1.0f
      ],
      [
        1.0f, 2.0f / 3.0f, 0.88f, 0.78f, 0.22f, 0.18f, 0.82f, 0.80f, 0.55f,
        1.0f, 0.35f, 0.65f, 0.80f, 0.50f, 0.80f, 1.0f
      ],
      [
        0.0f, 0.0f, 0.85f, 0.25f, 0.20f, 0.55f, 0.42f, 0.48f, 0.22f, 0.0f,
        0.0f, 0.45f, 0.35f, 0.50f, 0.85f, 1.0f
      ],
    ];
    foreach (uint pid; 0 .. 16)
      writePlugParam(plug, pid, RS_PRESETS[idx][pid], RS_PRESETS[0][pid]);
    return true;
  }
  if (kind == BuiltinDeviceKind.HARMONIA) {
    static immutable float[18][6] HM_PRESETS = [
      [
        0.82f, 0.12f, 0.50f, 0.50f, 0.50f, 0.20f, 0.50f, 0.30f, 0.0f, 0.0f,
        0.55f, 0.01f, 0.20f, 0.90f, 0.25f, 0.45f, 0.80f, 1.0f
      ],
      [
        0.76f, 0.28f, 0.45f, 0.55f, 0.68f, 0.45f, 0.65f, 0.40f, 0.20f, 0.30f,
        0.62f, 0.10f, 0.35f, 0.85f, 0.55f, 0.80f, 0.78f, 1.0f
      ],
      [
        0.64f, 0.20f, 0.55f, 0.60f, 0.50f, 0.85f, 0.10f, 0.0f, 0.05f, 0.05f,
        0.42f, 0.03f, 0.25f, 0.82f, 0.25f, 0.35f, 0.82f, 1.0f
      ],
      [
        0.70f, 0.35f, 0.40f, 0.45f, 0.52f, 0.75f, 0.72f, 0.85f, 0.18f, 0.25f,
        0.50f, 0.08f, 0.30f, 0.88f, 0.48f, 0.75f, 0.80f, 1.0f
      ],
      [
        0.68f, 0.15f, 0.60f, 0.40f, 0.54f, 0.35f, 0.55f, 0.25f, 0.35f, 0.45f,
        0.48f, 0.12f, 0.30f, 0.90f, 0.55f, 0.85f, 0.80f, 1.0f
      ],
      [
        0.88f, 0.42f, 0.35f, 0.65f, 0.82f, 0.60f, 0.80f, 0.65f, 0.10f, 0.35f,
        0.70f, 0.01f, 0.35f, 0.65f, 0.50f, 0.90f, 0.78f, 1.0f
      ],
    ];
    foreach (uint pid; 0 .. 18)
      writePlugParam(plug, pid, HM_PRESETS[idx][pid], HM_PRESETS[0][pid]);
    return true;
  }
  if (kind == BuiltinDeviceKind.FLARE) {
    static immutable float[22][6] FL_PRESETS = [
      [
        0.0f, 0.5f, 1.0f / 6.0f, 0.35f, 0.56f, 1.0f, 0.0f, 0.20f, 0.5f, 0.0f,
        0.0f, 0.20f, 0.5f, 0.0f, 0.35f, 0.50f, 0.0f, 0.5f, 0.2f, 0.50f, 0.75f,
        1.0f
      ],
      [
        0.2f, 0.5f, 2.0f / 6.0f, 0.48f, 0.52f, 1.0f, 0.0f, 0.30f, 0.5f, 0.60f,
        0.0f, 0.20f, 0.5f, 0.0f, 0.35f, 0.50f, 0.0f, 0.5f, 0.2f, 0.48f, 0.85f,
        1.0f
      ],
      [
        0.4f, 0.5f, 3.0f / 6.0f, 0.65f, 0.50f, 0.80f, 1.0f, 0.55f, 0.55f, 0.70f,
        0.0f, 0.25f, 0.5f, 0.40f, 0.35f, 0.50f, 0.0f, 0.5f, 0.2f, 0.46f, 0.65f,
        1.0f
      ],
      [
        0.6f, 1.0f, 2.0f / 6.0f, 0.30f, 0.50f, 0.75f, 1.0f / 6.0f, 0.40f, 0.54f,
        0.80f, 0.0f, 0.45f, 0.50f, 0.70f, 0.30f, 0.62f, 0.0f, 0.5f, 0.2f, 0.50f,
        0.80f, 1.0f
      ],
      [
        0.8f, 0.5f, 1.0f / 6.0f, 0.32f, 0.52f, 0.80f, 1.0f, 0.52f, 0.58f, 0.85f,
        0.0f, 0.20f, 0.5f, 0.50f, 0.35f, 0.50f, 0.0f, 0.5f, 0.2f, 0.50f, 0.75f,
        1.0f
      ],
      [
        0.2f, 1.0f, 4.0f / 6.0f, 0.72f, 0.55f, 1.0f, 3.0f / 6.0f, 0.50f, 0.50f,
        0.65f, 0.0f, 0.20f, 0.5f, 0.0f, 0.35f, 0.50f, 0.0f, 0.5f, 0.2f, 0.45f,
        0.90f, 1.0f
      ],
    ];
    foreach (uint pid; 0 .. 22)
      writePlugParam(plug, pid, FL_PRESETS[idx][pid], FL_PRESETS[0][pid]);
    return true;
  }
  if (kind == BuiltinDeviceKind.CHRONOCUT) {
    static immutable float[8][6] CC_PRESETS = [
      [1.0f / 11.0f, 0.0f, 1.0f, 0.0f, 1.0f, 0.25f, 1.0f, 1.0f],
      [0.0f, 2.0f / 11.0f, 0.0f, 1.0f, 0.0f, 0.15f, 1.0f, 1.0f],
      [4.0f / 11.0f, 0.0f, 1.0f, 0.0f, 0.0f, 0.20f, 1.0f, 1.0f],
      [3.0f / 11.0f, 5.0f / 11.0f, 0.85f, 0.65f, 1.0f, 0.30f, 0.90f, 1.0f],
      [7.0f / 11.0f, 7.0f / 11.0f, 0.80f, 0.70f, 0.0f, 0.12f, 0.90f, 1.0f],
      [0.0f, 1.0f / 11.0f, 0.0f, 0.90f, 0.0f, 0.20f, 1.0f, 1.0f],
    ];
    foreach (uint pid; 0 .. 8)
      writePlugParam(plug, pid, CC_PRESETS[idx][pid], CC_PRESETS[0][pid]);
    ui.chronoSyncedTimeSlot = -1;
    ui.chronoSyncedVolSlot = -1;
    return true;
  }
  if (kind == BuiltinDeviceKind.AETHERVERB) {
    static immutable float[13][6] AV_PRESETS = [
      [
        0.0f, 0.55f, 0.78f, 0.35f, 0.0f, 1.0f, 0.0f, 0.12f, 0.0f, 0.25f, 0.0f,
        0.42f, 1.0f
      ],
      [
        1.0f / 3.0f, 0.70f, 0.86f, 0.22f, 0.65f, 1.0f, 0.0f, 0.15f, 0.0f,
        0.40f, 0.10f, 0.50f, 1.0f
      ],
      [
        2.0f / 3.0f, 0.85f, 0.90f, 0.45f, 0.55f, 0.0f, 0.0f, 0.10f, 0.0f,
        0.35f, 0.0f, 0.55f, 1.0f
      ],
      [
        1.0f, 0.20f, 0.35f, 0.40f, 0.0f, 1.0f, 0.0f, 0.04f, 0.0f, 0.10f, 0.0f,
        0.30f, 1.0f
      ],
      [
        0.0f, 0.65f, 0.95f, 0.20f, 0.40f, 1.0f, 1.0f, 0.08f, 0.0f, 0.50f, 0.0f,
        0.60f, 1.0f
      ],
      [
        1.0f / 3.0f, 0.60f, 0.68f, 0.28f, 0.15f, 1.0f, 0.0f, 0.35f, 1.0f,
        0.22f, 0.55f, 0.45f, 1.0f
      ],
    ];
    foreach (uint pid; 0 .. 13)
      writePlugParam(plug, pid, AV_PRESETS[idx][pid], AV_PRESETS[0][pid]);
    return true;
  }
  if (kind == BuiltinDeviceKind.KASSET) {
    static immutable float[15][6] KS_PRESETS = [
      [
        0.0f, 1.0f, 10.0f / 15.0f, 10.0f / 15.0f, 0.45f, 0.35f, 0.22f, 0.15f,
        0.18f, 0.15f, 0.72f, 0.12f, 0.0f, 0.38f, 1.0f
      ],
      [
        0.5f, 1.0f, 9.0f / 15.0f, 10.0f / 15.0f, 0.55f, 0.28f, 0.18f, 0.12f,
        0.25f, 0.20f, 0.78f, 0.15f, 0.20f, 0.42f, 1.0f
      ],
      [
        0.0f, 0.0f, 0.32f, 0.38f, 0.50f, 0.72f, 0.75f, 0.65f, 0.30f, 0.30f,
        0.48f, 0.25f, 0.0f, 0.50f, 1.0f
      ],
      [
        0.5f, 1.0f, 10.0f / 15.0f, 12.0f / 15.0f, 0.76f, 0.58f, 0.35f, 0.25f,
        0.45f, 0.32f, 0.58f, 0.52f, 0.35f, 0.48f, 1.0f
      ],
      [
        1.0f, 0.0f, 0.14f, 0.22f, 0.25f, 0.40f, 0.15f, 0.10f, 0.10f, 0.18f,
        0.80f, 0.10f, 0.0f, 0.35f, 1.0f
      ],
      [
        0.0f, 1.0f, 7.0f / 15.0f, 9.0f / 15.0f, 0.68f, 0.30f, 0.28f, 0.20f,
        0.85f, 0.22f, 0.68f, 0.18f, 0.40f, 0.52f, 1.0f
      ],
    ];
    foreach (uint pid; 0 .. 15)
      writePlugParam(plug, pid, KS_PRESETS[idx][pid], KS_PRESETS[0][pid]);
    return true;
  }
  return false;
}

/// Interactive vertical fader bar descriptor (bottom=0.0 -> top=1.0).
struct DeviceSliderSpec {
  Rect rc;
  uint paramId;
  string label;
  float defaultVal;
  uint accent;
}

private immutable float[71][6] SYLPH_PRESETS = [
  // 0: Trance Anthem Lead
  [
    0.00f, 0.50f, 0.50f, 1.00f, 0.38f, 0.88f, 0.00f, 0.86f, 0.00f, 0.70f,
    0.22f, 0.18f, 0.72f, 0.15f, 0.72f, 0.78f, 0.58f, 0.10f, 0.70f, 0.44f,
    0.58f, 0.00f, 0.75f, 0.50f, 0.67f, 0.46f, 0.92f, 0.00f, 0.58f, 0.35f,
    0.84f, 0.28f, 0.12f, 0.64f, 0.12f, 0.68f, 0.72f, 0.56f, 0.08f, 0.66f,
    0.40f, 0.56f, 0.00f, 0.50f, 0.24f, 0.08f, 0.50f, 0.25f, 0.25f, 0.32f,
    0.05f, 0.12f, 0.00f, 0.06f, 0.75f, 0.00f, 0.20f, 0.60f, 0.25f, 1.00f,
    0.35f, 0.55f, 0.36f, 1.00f, 0.58f, 0.44f, 0.32f, 1.00f, 0.72f, 0.28f, 0.30f,
  ],
  // 1: Hard EDM Kick
  [
    0.85f, 0.50f, 0.50f, 0.00f, 0.00f, 0.00f, 1.00f, 0.96f, 0.00f, 0.42f,
    0.18f, 0.54f, 0.82f, 0.00f, 0.64f, 0.00f, 0.44f, 0.00f, 0.55f, 0.10f,
    0.42f, 0.55f, 0.50f, 0.50f, 0.00f, 0.00f, 0.00f, 1.00f, 0.42f, 0.62f,
    0.56f, 0.34f, 0.62f, 0.78f, 0.00f, 0.38f, 0.00f, 0.30f, 0.00f, 0.36f,
    0.00f, 0.28f, 0.00f, 0.85f, 0.56f, 0.58f, 0.94f, 0.36f, 0.16f, 0.20f,
    0.00f, 0.00f, 0.50f, 0.00f, 0.84f, 1.00f, 0.52f, 0.42f, 0.58f, 0.00f,
    0.30f, 0.40f, 0.20f, 0.00f, 0.40f, 0.30f, 0.20f, 0.00f, 0.40f, 0.50f, 0.15f,
  ],
  // 2: Tight 909 Punch
  [
    0.85f, 0.25f, 0.50f, 0.00f, 0.00f, 0.00f, 1.00f, 0.94f, 0.00f, 0.38f,
    0.24f, 0.64f, 0.84f, 0.00f, 0.68f, 0.00f, 0.48f, 0.00f, 0.58f, 0.08f,
    0.45f, 0.28f, 0.25f, 0.50f, 0.00f, 0.00f, 0.00f, 1.00f, 0.32f, 0.62f,
    0.52f, 0.30f, 0.68f, 0.76f, 0.00f, 0.42f, 0.00f, 0.32f, 0.00f, 0.40f,
    0.00f, 0.30f, 0.00f, 0.50f, 0.38f, 0.48f, 0.88f, 0.44f, 0.28f, 0.18f,
    0.00f, 0.00f, 0.50f, 0.00f, 0.84f, 1.00f, 0.58f, 0.38f, 0.62f, 0.00f,
    0.30f, 0.40f, 0.20f, 0.00f, 0.40f, 0.30f, 0.20f, 0.00f, 0.40f, 0.50f, 0.15f,
  ],
  // 3: Euphoric Pluck
  [
    0.00f, 0.50f, 0.50f, 0.67f, 0.32f, 0.78f, 0.00f, 0.82f, 0.00f, 0.28f,
    0.26f, 0.16f, 0.90f, 0.00f, 0.68f, 0.08f, 0.56f, 0.00f, 0.62f, 0.10f,
    0.54f, 0.28f, 0.75f, 0.50f, 0.50f, 0.38f, 0.82f, 0.00f, 0.48f, 0.35f,
    0.42f, 0.22f, 0.14f, 0.86f, 0.00f, 0.58f, 0.04f, 0.48f, 0.00f, 0.54f,
    0.06f, 0.46f, 0.00f, 0.50f, 0.18f, 0.05f, 0.54f, 0.18f, 0.10f, 0.38f,
    0.00f, 0.08f, 0.00f, 0.00f, 0.78f, 0.00f, 0.20f, 0.55f, 0.20f, 1.00f,
    0.30f, 0.48f, 0.30f, 1.00f, 0.62f, 0.48f, 0.46f, 1.00f, 0.76f, 0.26f, 0.34f,
  ],
  // 4: Hive Supersaw Pad
  [
    0.00f, 0.50f, 0.50f, 1.00f, 0.54f, 1.00f, 0.00f, 0.76f, 0.00f, 0.54f,
    0.18f, 0.12f, 0.64f, 0.68f, 0.80f, 0.84f, 0.72f, 0.64f, 0.78f, 0.52f,
    0.70f, 0.00f, 0.50f, 0.65f, 1.00f, 0.48f, 1.00f, 0.00f, 0.62f, 0.62f,
    0.66f, 0.28f, 0.10f, 0.58f, 0.74f, 0.82f, 0.80f, 0.74f, 0.68f, 0.80f,
    0.48f, 0.72f, 0.35f, 0.50f, 0.30f, 0.12f, 0.50f, 0.20f, 0.25f, 0.24f,
    0.08f, 0.28f, 0.00f, 0.18f, 0.72f, 0.00f, 0.15f, 0.50f, 0.15f, 1.00f,
    0.28f, 0.68f, 0.52f, 1.00f, 0.55f, 0.40f, 0.26f, 1.00f, 0.86f, 0.22f, 0.52f,
  ],
  // 5: Rolling Psy Bass
  [
    0.00f, 0.25f, 0.50f, 0.00f, 0.00f, 0.00f, 1.00f, 0.88f, 0.00f, 0.24f,
    0.34f, 0.38f, 0.86f, 0.00f, 0.54f, 0.32f, 0.40f, 0.00f, 0.52f, 0.05f,
    0.40f, 0.28f, 0.25f, 0.50f, 0.00f, 0.00f, 0.00f, 1.00f, 0.28f, 0.62f,
    0.48f, 0.28f, 0.42f, 0.78f, 0.00f, 0.42f, 0.15f, 0.30f, 0.00f, 0.44f,
    0.00f, 0.32f, 0.00f, 0.25f, 0.45f, 0.04f, 0.50f, 0.22f, 0.15f, 0.30f,
    0.00f, 0.00f, 0.80f, 0.12f, 0.80f, 1.00f, 0.38f, 0.46f, 0.42f, 0.00f,
    0.30f, 0.40f, 0.20f, 0.00f, 0.40f, 0.30f, 0.20f, 0.00f, 0.40f, 0.50f, 0.15f,
  ],
];

// =========================================================================
// Layout Builder for Controls per Builtin Device Kind
// =========================================================================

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

private void appendKnobRow(ref DeviceKnobSpec[] dst, Rect area,
    const(PluginSlotState)* plug, const(uint)[] paramIds, const(string)[] labels,
    const(float)[] defaults, const(string)[] formattedVals, const(
      uint)[] accents, const ref FlPalette pal, int knobStyle = 0, bool lightBg = false) @safe {
  const size_t n = paramIds.length;
  if (n == 0 || area.width < dp(24) || area.height < dp(24))
    return;
  const int cw = area.width / cast(int)n;
  const int maxR = (area.height - dp(24)) / 2;
  int r = (cw - dp(12)) / 2;
  if (maxR < r)
    r = maxR;
  if (r > dp(16))
    r = dp(16);
  if (r < dp(8))
    r = dp(8);
  const int cy = area.top + dp(11) + r;
  foreach (i; 0 .. n) {
    const int x0 = area.left + cast(int)i * cw;
    const int cx = x0 + cw / 2;
    const uint col = (i < accents.length) ? accents[i] : ((i % 2 == 0) ?
        pal.accentOrange : pal.accentCyan);
    const float dv = (i < defaults.length) ? defaults[i] : 0.5f;
    const string fv = (i < formattedVals.length && formattedVals[i].length > 0) ? formattedVals[i] : formatPercent(
        readPlugParam(plug, paramIds[i], dv));
    dst ~= DeviceKnobSpec(paramIds[i], labels[i], dv, col, Rect(x0, area.top,
        x0 + cw, area.bottom), cx, cy, r, fv, knobStyle, lightBg);
  }
}

/// Computes widget sub-rectangles, knob specs, and interactive pills inside `bodyRc`.
DeviceLayout buildBuiltinDeviceLayout(Rect bodyRc, const(PluginSlotState)* plug,
    const ref BuiltinDeviceUiState ui, const FlPalette pal) @safe {
  DeviceLayout dl;
  dl.kind = resolveBuiltinDeviceKind(plug);
  if (bodyRc.width < dp(160) || bodyRc.height < dp(120))
    return dl;

  Rect fitted = fitDeviceBodyRect(bodyRc, dl.kind);
  dl.panelRc = fitted;
  const int pad = dp(8);
  Rect inner = Rect(fitted.left + pad, fitted.top + dp(5), fitted.right - pad,
      fitted.bottom - dp(5));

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

      const int botH = dp(40);
      const int inspW = (inner.width > dp(340)) ? dp(96) : dp(82);
      Rect topRc = Rect(inner.left, inner.top, inner.right, inner.bottom - botH - dp(
          4));
      dl.canvasRc = Rect(topRc.left, topRc.top, topRc.right - inspW - dp(5), topRc
          .bottom);
      dl.auxRc = Rect(dl.canvasRc.right + dp(5), topRc.top, topRc.right, topRc
          .bottom);
      dl.footerRc = Rect(inner.left, topRc.bottom + dp(4), inner.right, inner
          .bottom);

      // Bottom 8 rainbow band strip columns (rendered cleanly like EqDevicePanel.java)
      const int bw = dl.footerRc.width / 8;
      foreach (b; 0 .. 8) {
        const int bx = dl.footerRc.left + b * bw;
        const int ti = eqNormToTypeIdx(readPlugParam(plug, cast(uint)b, 0.0f));
        const bool sel = (ui.eqSelectedBand == b);
        dl.pills ~= DevicePillSpec(Rect(bx + dp(1), dl.footerRc.top,
            bx + bw - dp(1), dl.footerRc.bottom), TYPE_NAMES[ti], sel || ti > 0,
            sel ? BAND_COLS[b] : adjustColorBrightness(BAND_COLS[b], -24), 2,
            cast(uint)b, 0.0f, b, false);
      }

      // Right selected-band inspector: Type cycler pill + De-Esser preset + 5 knobs (Freq, Gain, Q, Dyn Thr, Dyn Rng)
      const int sb = (ui.eqSelectedBand >= 0 && ui.eqSelectedBand < 8) ? ui
        .eqSelectedBand : 0;
      const int curType = eqNormToTypeIdx(readPlugParam(plug, cast(uint)sb, 0.0f));
      dl.pills ~= DevicePillSpec(Rect(dl.auxRc.left + dp(3),
          dl.auxRc.top + dp(18), dl.auxRc.right - dp(3), dl.auxRc.top + dp(34)), "Type: " ~ TYPE_NAMES[curType],
          curType > 0, BAND_COLS[sb], 0, cast(uint)sb, eqTypeIdxToNorm((curType + 1) % 6),
          sb, true);
      dl.pills ~= DevicePillSpec(Rect(dl.auxRc.left + dp(3),
          dl.auxRc.top + dp(36), dl.auxRc.right - dp(3), dl.auxRc.top + dp(51)), "De-Esser",
          false, pal.accentOrange, 7, 0u, 0.0f, 0, true);

      const float fNorm = readPlugParam(plug, cast(uint)(8 + sb), eqFreqToNorm(DEF_FREQS[sb]));
      const float gNorm = readPlugParam(plug, cast(uint)(16 + sb), 0.5f);
      const float qNorm = readPlugParam(plug, cast(uint)(24 + sb), 0.425f);
      const float dynThrNorm = readPlugParam(plug, cast(uint)(33 + sb), 1.0f);
      const float dynRngNorm = readPlugParam(plug, cast(uint)(41 + sb), 0.5f);
      Rect kZone = Rect(dl.auxRc.left + dp(2), dl.auxRc.top + dp(53),
          dl.auxRc.right - dp(2), dl.auxRc.bottom);
      const uint[5] pids = [
        cast(uint)(8 + sb), cast(uint)(16 + sb), cast(uint)(24 + sb),
        cast(uint)(33 + sb), cast(uint)(41 + sb)
      ];
      const string[5] klbls = ["Freq", "Gain", "Q", "DynThr", "DynRng"];
      const float[5] kdefs = [
        eqFreqToNorm(DEF_FREQS[sb]), 0.5f, 0.425f, 1.0f, 0.5f
      ];
      const string[5] kvals = [
        formatFreq(eqNormToFreq(fNorm)), formatDb((gNorm - 0.5f) * 48.0f),
        format("%.2f", eqNormToQ(qNorm)),
        format("%.0fdB", dynThrNorm * 60.0f - 60.0f),
        formatDb((dynRngNorm - 0.5f) * 48.0f)
      ];
      const int row1H = kZone.height / 2;
      appendKnobRow(dl.knobs, Rect(kZone.left, kZone.top, kZone.right,
          kZone.top + row1H), plug, [pids[0], pids[1], pids[2]], [
        klbls[0], klbls[1], klbls[2]
      ], [kdefs[0], kdefs[1], kdefs[2]], [kvals[0], kvals[1], kvals[2]],
          [BAND_COLS[sb], BAND_COLS[sb], BAND_COLS[sb]], pal);
      appendKnobRow(dl.knobs, Rect(kZone.left, kZone.top + row1H, kZone.right,
          kZone.bottom), plug, [pids[3], pids[4]], [klbls[3], klbls[4]],
          [kdefs[3], kdefs[4]], [kvals[3], kvals[4]], [
            pal.accentOrange, pal.accentCyan
      ], pal);
      break;
    }
  case BuiltinDeviceKind.COMPRESSOR: {
      const int knobH = dp(68);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      const float th = readPlugParam(plug, 0, 1.0f);
      const float rt = readPlugParam(plug, 1, 0.0f);
      const float at = readPlugParam(plug, 2, 0.3f);
      const float rl = readPlugParam(plug, 3, 0.3f);
      const float kn = readPlugParam(plug, 4, 0.0f);
      const float mk = readPlugParam(plug, 5, 0.0f);
      const float ut = readPlugParam(plug, 7, 0.0f);
      const float ur = readPlugParam(plug, 8, 0.0f);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 2u, 3u, 4u, 5u, 7u, 8u],
          [
            "Thresh", "Ratio", "Attack", "Release", "Knee", "Makeup", "UpThr",
            "UpRat"
      ], [1.0f, 0.0f, 0.3f, 0.3f, 0.0f, 0.0f, 0.0f, 0.0f],
          [
            formatDb((th - 1.0f) * 60.0f), formatRatio(rt),
            formatMsFromExp(at, 0.1f, 1000.0f), formatMsFromExp(rl, 10.0f,
              100.0f), format("%.0fdB", kn * 24.0f), format("+%.1fdB",
              mk * 24.0f), formatDb((ut - 1.0f) * 60.0f), formatRatio(ur)
      ], [
            pal.accentAmber, pal.accentOrange, pal.accentCyan, pal.accentCyan,
            pal.fgMuted, pal.accentGreen, pal.accentPurple, pal.accentPurple
      ], pal);
      break;
    }
  case BuiltinDeviceKind.LIMITER: {
      const int knobH = dp(68);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      const float ce = readPlugParam(plug, 0, 1.0f);
      const float rl = readPlugParam(plug, 1, 0.3f);
      const float la = readPlugParam(plug, 2, 0.5f);
      const float gn = readPlugParam(plug, 3, 0.0f);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 2u, 3u], [
        "Ceiling", "Release", "Lookahead", "Gain"
      ], [1.0f, 0.3f, 0.5f, 0.0f], [
        formatDb(ce * 12.0f - 12.0f), formatMsFromExp(rl, 10.0f, 100.0f),
        format("%.1fms", la * 10.0f), format("+%.1fdB", gn * 24.0f)
      ], [pal.accentRed, pal.accentCyan, pal.accentAmber, pal.accentOrange], pal);
      break;
    }
  case BuiltinDeviceKind.HOTT: {
      // Authentic 3-column Xfer OTT / Swing HottDevicePanel layout:
      // Top banner + [Left: Split Freqs + SoftKnee/RMS] [Center: 3-Band Up/Down Comp Meters + T/B/A] [Right: 2x3 Out/Depth]
      const int hdrH = dp(18);
      dl.footerRc = Rect(inner.left, inner.top, inner.right, inner.top + hdrH);
      Rect body = Rect(inner.left, dl.footerRc.bottom + dp(4), inner.right, inner
          .bottom);

      const int leftW = (body.width >= dp(440)) ? dp(78) : dp(64);
      const int rightW = (body.width >= dp(440)) ? dp(164) : dp(136);
      Rect leftCol = Rect(body.left, body.top, body.left + leftW, body.bottom);
      Rect rightCol = Rect(body.right - rightW, body.top, body.right, body.bottom);
      dl.auxRc = leftCol;
      dl.canvasRc = Rect(leftCol.right + dp(4), body.top, rightCol.left - dp(4), body
          .bottom);

      // Left column: HiFreq, LoFreq knobs + Soft Knee, RMS toggles
      const float hiF = readPlugParam(plug, 1, 0.436f);
      const float loF = readPlugParam(plug, 0, 0.461f);
      const float hiHz = 500.0f * powf(40.0f, hiF);
      const float loHz = 20.0f * powf(25.0f, loF);
      const int btnAreaH = dp(38);
      const int splH = (leftCol.height - dp(14) - btnAreaH) / 2;
      appendKnobRow(dl.knobs, Rect(leftCol.left, leftCol.top + dp(12),
          leftCol.right, leftCol.top + dp(12) + splH), plug, [1u], ["HiFreq"],
          [0.436f], [format("%.2fk", hiHz / 1000.0f)], [0x0000D4FF], pal);
      appendKnobRow(dl.knobs, Rect(leftCol.left, leftCol.top + dp(12) + splH,
          leftCol.right, leftCol.bottom - btnAreaH - dp(2)), plug, [0u],
          ["LoFreq"], [0.461f], [format("%.0fHz", loHz)], [0x0000D4FF], pal);

      const bool softKnee = readPlugParam(plug, 15, 1.0f) >= 0.5f;
      const bool rmsMode = readPlugParam(plug, 16, 1.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(leftCol.left + dp(2),
          leftCol.bottom - dp(36), leftCol.right - dp(2), leftCol.bottom - dp(19)),
          "Soft Knee", softKnee, 0x0000D4FF, 1, 15, 1.0f, 0);
      dl.pills ~= DevicePillSpec(Rect(leftCol.left + dp(2),
          leftCol.bottom - dp(17), leftCol.right - dp(2), leftCol.bottom),
          "RMS", rmsMode, 0x0010B981, 1, 16, 1.0f, 0);

      // Center meter panel rows & [T] [B] [A] tabs
      Rect c = dl.canvasRc;
      const int cPad = dp(6);
      const int tabH = dp(18);
      const int topRulerH = dp(12);
      const int inspW = (c.width >= dp(230)) ? dp(68) : dp(54);
      const int meterW = c.width - cPad * 2 - inspW - dp(4);
      const int bandsTop = c.top + topRulerH + dp(2);
      const int bandsBot = c.bottom - tabH - dp(2);
      const int bandGap = dp(4);
      const int bandH = ((bandsBot - bandsTop) - bandGap * 2) / 3;
      foreach (bi; 0 .. 3) {
        const int ry0 = bandsTop + bi * (bandH + bandGap);
        const int ry1 = ry0 + bandH;
        dl.hottBarRcs[bi] = Rect(c.left + cPad, ry0, c.left + cPad + meterW, ry1);
        dl.hottInspectorRcs[bi] = Rect(c.left + cPad + meterW + dp(4), ry0, c
            .right - cPad, ry1);
      }

      static immutable string[3] TABS = ["T", "B", "A"];
      const int tbW = dp(20);
      const int tbGap = dp(2);
      const int tabX0 = c.right - cPad - 3 * tbW - 2 * tbGap;
      const int tabY0 = c.bottom - tabH;
      foreach (ti; 0 .. 3) {
        const int x0 = tabX0 + ti * (tbW + tbGap);
        dl.pills ~= DevicePillSpec(Rect(x0, tabY0, x0 + tbW, c.bottom - dp(2)),
            TABS[ti], ui.hottTab == ti, 0x0000D4FF, 2, 0, 0.0f, ti);
      }

      // Right column: 2x3 OTT cyan knobs (HiOut/MidOut/LoOut + Output/Time/Depth)
      const int rHalf = rightCol.height / 2;
      const float lo = readPlugParam(plug, 5, 0.715f);
      const float md = readPlugParam(plug, 6, 0.619f);
      const float hi = readPlugParam(plug, 7, 0.715f);
      const float outV = readPlugParam(plug, 4, 0.5f);
      const float tm = readPlugParam(plug, 3, 1.0f);
      const float amt = readPlugParam(plug, 2, 1.0f);
      appendKnobRow(dl.knobs, Rect(rightCol.left, rightCol.top, rightCol.right,
          rightCol.top + rHalf), plug, [7u, 6u, 5u], [
        "Hi Out", "Mid Out", "Lo Out"
      ], [0.715f, 0.619f, 0.715f], [
        formatDb(hi * 48.0f - 24.0f), formatDb(md * 48.0f - 24.0f),
        formatDb(lo * 48.0f - 24.0f)
      ], [0x0000D4FF, 0x0000D4FF, 0x0000D4FF], pal);
      appendKnobRow(dl.knobs, Rect(rightCol.left, rightCol.top + rHalf,
          rightCol.right, rightCol.bottom), plug, [4u, 3u, 2u], [
        "Output", "Time", "Amount"
      ], [0.5f, 1.0f, 1.0f], [
        formatDb(outV * 48.0f - 24.0f), formatPercent(tm), formatPercent(amt)
      ], [0x0000D4FF, 0x0000D4FF, 0x0000D4FF], pal);
      break;
    }
  case BuiltinDeviceKind.MAXIM: {
      const int tabH = dp(20);
      const int knobH = dp(66);
      Rect tabRc = Rect(inner.left, inner.top, inner.right, inner.top + tabH);
      static immutable string[5] BTABS = [
        "LOW", "MID", "HIGH", "MASTER", "XOVER"
      ];
      static immutable uint[5] BCOLS = [
        0x00E25822, 0x0010B981, 0x003B82F6, 0x00F59E0B, 0x008B5CF6
      ];
      const int bw = tabRc.width / 5;
      foreach (ti; 0 .. 5) {
        dl.pills ~= DevicePillSpec(Rect(tabRc.left + ti * bw, tabRc.top,
            tabRc.left + (ti + 1) * bw - dp(2), tabRc.bottom), BTABS[ti],
            ui.maximBandTab == ti, BCOLS[ti], 2, 0, 0.0f, ti);
      }
      dl.canvasRc = Rect(inner.left, tabRc.bottom + dp(4), inner.right,
          inner.bottom - knobH - dp(4));
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      if (ui.maximBandTab == 4) {
        appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 2u], [
          "Low Xover", "High Xover", "Lookahead"
        ], [0.461f, 0.436f, 0.2f], null, [BCOLS[0], BCOLS[2], BCOLS[4]], pal);
      } else {
        const uint base = cast(uint)(4 + ui.maximBandTab * 10);
        const uint col = BCOLS[ui.maximBandTab];
        appendKnobRow(dl.knobs, kArea, plug, [
          base + 0, base + 1, base + 4, base + 5, base + 7, base + 8, base + 9
        ], ["Pre", "Post", "Thresh", "Ratio", "Attack", "Release", "Ceiling"],
          [
            0.5f, 0.5f, 1.0f, 0.0f, 0.3f, 0.3f, ui.maximBandTab == 3 ? 0.975f : 1.0f
        ], null, [col, col, col, col, col, col, pal.accentRed], pal);
      }
      break;
    }
  case BuiltinDeviceKind.DELAY: {
      const int knobH = dp(66);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      const bool synced = readPlugParam(plug, 8, 1.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(dl.canvasRc.right - dp(56),
          dl.canvasRc.top + dp(4), dl.canvasRc.right - dp(4), dl.canvasRc.top + dp(
          20)), synced ? "SYNC" : "FREE", synced, pal.accentCyan, 1, 8, 1.0f, 0);
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 2u, 3u, 4u, 5u, 6u],
          ["Time L", "Time R", "Feedbk", "Mix", "HPF", "LPF", "X-Talk"], [
            0.6f, 0.6f, 0.4f, 0.3f, 0.15f, 0.75f, 1.0f
      ], null, [
            pal.accentCyan, pal.accentCyan, pal.accentOrange, pal.accentGreen,
            pal.fgMuted, pal.fgMuted, pal.accentAmber
      ], pal);
      break;
    }
  case BuiltinDeviceKind.REVERB: {
      const int knobH = dp(66);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 2u, 3u, 4u, 5u, 6u],
          ["Size", "Damp", "Mix", "PreDly", "HPF", "LPF", "Width"], [
            0.5f, 0.5f, 0.3f, 0.1f, 0.15f, 0.85f, 1.0f
      ], null, [
            pal.accentPurple, pal.accentPurple, pal.accentGreen,
            pal.accentCyan, pal.fgMuted, pal.fgMuted, pal.accentOrange
      ], pal);
      break;
    }
  case BuiltinDeviceKind.PHASER: {
      const int knobH = dp(66);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      const bool synced = readPlugParam(plug, 10, 0.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(dl.canvasRc.right - dp(56),
          dl.canvasRc.top + dp(4), dl.canvasRc.right - dp(4), dl.canvasRc.top + dp(
          20)), synced ? "SYNC" : "FREE", synced, pal.accentCyan, 1, 10, 1.0f, 0);
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 2u, 3u, 4u, 5u, 8u, 9u],
          [
            "Rate", "Depth", "Feedbk", "Stages", "Mix", "Stereo", "Center",
            "Spread"
      ], [0.3f, 0.7f, 0.4f, 0.33f, 0.5f, 0.5f, 0.5f, 0.3f], null,
          [
            pal.accentCyan, pal.accentOrange, pal.accentAmber,
            pal.accentPurple,
            pal.accentGreen, pal.accentCyan, pal.fgMuted, pal.fgMuted
      ], pal);
      break;
    }
  case BuiltinDeviceKind.CHORUS: {
      const int knobH = dp(68);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 2u, 3u, 4u], [
        "Rate", "Depth", "Delay", "Feedbk", "Wet/Dry"
      ], [0.25f, 0.5f, 0.4f, 0.25f, 0.5f], null, [
        pal.accentCyan, pal.accentOrange, pal.accentAmber, pal.accentPurple,
        pal.accentGreen
      ], pal);
      break;
    }
  case BuiltinDeviceKind.BITCRUSHER: {
      const int knobH = dp(68);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      const float bits = 1.0f + readPlugParam(plug, 0, 0.5f) * 23.0f;
      const float sr = 20.0f * powf(2205.0f, readPlugParam(plug, 1, 0.8f));
      const float dr = readPlugParam(plug, 2, 0.2f);
      const float mx = readPlugParam(plug, 3, 1.0f);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 2u, 3u], [
        "Bits", "SampleRt", "Drive", "Mix"
      ], [0.5f, 0.8f, 0.2f, 1.0f], [
        format("%.1fb", bits), formatFreq(sr), format("+%.1fdB", dr * 24.0f),
        formatPercent(mx)
      ], [pal.accentOrange, pal.accentCyan, pal.accentRed, pal.accentGreen], pal);
      break;
    }
  case BuiltinDeviceKind.ENVELOPE_SHAPER: {
      const int knobH = dp(66);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      const float mVal = readPlugParam(plug, 3, 0.0f);
      const int modeIdx = (mVal < 0.2f) ? 0 : (mVal < 0.45f ? 1 : (mVal < 0.75f ? 2 : 3));
      static immutable string[4] MODES = ["GAIN", "HPF", "BPF", "LPF"];
      static immutable float[4] M_NORMS = [0.0f, 0.33f, 0.5f, 1.0f];
      dl.pills ~= DevicePillSpec(Rect(dl.canvasRc.right - dp(62),
          dl.canvasRc.top + dp(4), dl.canvasRc.right - dp(4), dl.canvasRc.top + dp(
          20)), MODES[modeIdx], true, pal.accentOrange, 0, 3, M_NORMS[(modeIdx + 1) % 4],
          0);
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 2u], [
        "Mix", "Rate", "Smooth"
      ], [1.0f, 0.5f, 0.5f], null, [
        pal.accentGreen, pal.accentCyan, pal.accentAmber
      ], pal);
      break;
    }
  case BuiltinDeviceKind.CONVOLVER: {
      const int knobH = dp(68);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 2u], [
        "Dry", "Wet", "PreDelay"
      ], [0.0f, 1.0f, 0.0f], null, [
        pal.fgMuted, pal.accentCyan, pal.accentOrange
      ], pal);
      break;
    }
  case BuiltinDeviceKind.VOCODEY: {
      const int knobH = dp(66);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 2u, 3u, 4u, 5u, 6u, 7u],
          ["Atk", "Dec", "BW", "Bleed", "Detune", "Dry", "Wet", "Vol"], [
            0.15f, 0.25f, 0.35f, 0.3f, 0.15f, 0.0f, 1.0f, 0.7f
      ], null, null, pal);
      break;
    }
  case BuiltinDeviceKind.STEREO_WIDTH: {
      const int knobH = dp(68);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      const bool rightCh = readPlugParam(plug, 1, 0.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(dl.canvasRc.right - dp(68),
          dl.canvasRc.top + dp(4), dl.canvasRc.right - dp(4), dl.canvasRc.top + dp(
          20)), rightCh ? "Ch: R" : "Ch: L", rightCh, pal.accentCyan, 1, 1, 1.0f, 0);
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 2u, 3u], [
        "Delay", "MonoHz", "Width"
      ], [0.2f, 0.25f, 0.5f], null, [
        pal.accentCyan, pal.accentAmber, pal.accentOrange
      ], pal);
      break;
    }
  case BuiltinDeviceKind.ACID_BASS: {
      // Authentic Roland TB-303 brushed silver face:
      // Top charcoal badge | 8 silver vertical bays (Waveform + 7 dials) | Lower keyboard/step bay
      const int hdrH = dp(16);
      dl.auxRc = Rect(inner.left, inner.top, inner.right, inner.top + hdrH);
      const int remH = inner.bottom - dl.auxRc.bottom;
      const int upperH = (remH * 55) / 100;
      Rect mainRc = Rect(inner.left, dl.auxRc.bottom, inner.right, dl.auxRc
          .bottom + upperH);
      Rect kbdRc = Rect(inner.left, mainRc.bottom, inner.right, inner.bottom);
      dl.canvasRc = mainRc;
      dl.footerRc = kbdRc;

      // Col 0: WAVEFORM SAW/SQR switch; Cols 1..7: 7 TB-303 silver dials
      const int colW = mainRc.width / 8;
      const bool isSq = readPlugParam(plug, 0, 0.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(mainRc.left + dp(4), mainRc.top + dp(18),
          mainRc.left + colW - dp(4), mainRc.bottom - dp(16)), isSq ?
          "SQR" : "SAW", isSq, 0x00FF3333, 1, 0, 1.0f, 0, false);

      Rect kArea = Rect(mainRc.left + colW, mainRc.top + dp(4),
          mainRc.left + colW * 8, mainRc.bottom - dp(2));
      const float cut = readPlugParam(plug, 1, 0.3f);
      const float dec = readPlugParam(plug, 4, 0.2f);
      appendKnobRow(dl.knobs, kArea, plug, [1u, 2u, 3u, 4u, 5u, 6u, 7u],
          [
            "CUTOFF", "RESONANCE", "ENV MOD", "DECAY", "ACCENT", "OVERDRIVE",
            "VOLUME"
      ], [0.3f, 0.6f, 0.5f, 0.2f, 0.0f, 0.1f, 0.7f],
          [
            formatFreq(100.0f * powf(30.0f, cut)),
            formatPercent(readPlugParam(plug, 2, 0.6f)),
            formatPercent(readPlugParam(plug, 3, 0.5f)),
            formatMsFromExp(dec, 50.0f, 60.0f),
            formatPercent(readPlugParam(plug, 5, 0.0f)),
            formatPercent(readPlugParam(plug, 6, 0.1f)),
            formatPercent(readPlugParam(plug, 7, 0.7f))
      ], [
            0x00FF3333, 0x00FF3333, 0x00FF3333, 0x00FF3333, 0x00FF3333, 0x00FF3333,
            0x00FF3333
      ], pal, 1, true);

      // Lower keyboard bay: Left Octave ◀/▶ | Center 12 staggered silver keys | Right SLIDE/ACCENT
      const int octVal = 1 + cast(int)(readPlugParam(plug, 8, 0.5f) * 4.0f + 0.5f);
      const uint baseMidi = cast(uint)(24 + octVal * 12);
      const int octW = dp(82);
      const int modW = dp(78);
      const int keySpanW = kbdRc.width - octW - modW;
      const int keyStart = kbdRc.left + octW + dp(4);
      const int wStep = (keySpanW - dp(8)) / 7;
      const int kw = (wStep > dp(18)) ? dp(14) : (wStep - dp(3));
      const int kh = (kbdRc.height >= dp(88)) ? dp(26) : dp(20);

      // Octave Down / Up circular buttons
      const int octBtnY = kbdRc.top + dp(34);
      dl.pills ~= DevicePillSpec(Rect(kbdRc.left + dp(10), octBtnY - dp(9),
          kbdRc.left + dp(28), octBtnY + dp(9)), "<", false, 0x00CCCCCC, 5, 8, -0.25f,
          0, false);
      dl.pills ~= DevicePillSpec(Rect(kbdRc.left + dp(52), octBtnY - dp(9),
          kbdRc.left + dp(70), octBtnY + dp(9)), ">", false, 0x00CCCCCC, 5, 8, 0.25f,
          0, false);

      // 5 Black keys (upper row: C#, D#, F#, G#, A#)
      static immutable int[5] BLK_OFF = [1, 3, 6, 8, 10];
      static immutable float[5] BLK_MULT = [0.5f, 1.5f, 3.5f, 4.5f, 5.5f];
      static immutable string[5] BLK_LBL = ["C#", "D#", "F#", "G#", "A#"];
      const int blkCenterY = kbdRc.top + (kbdRc.height * 32) / 100;
      foreach (bi; 0 .. 5) {
        const int kx = keyStart + wStep / 2 + cast(int)(BLK_MULT[bi] * wStep);
        dl.pills ~= DevicePillSpec(Rect(kx - kw / 2, blkCenterY - kh / 2, kx + kw / 2,
            blkCenterY + kh / 2), BLK_LBL[bi], true, 0x00111111, 3,
            baseMidi + BLK_OFF[bi], 1.0f, BLK_OFF[bi], false);
      }

      // 7 White keys (lower row: C, D, E, F, G, A, B)
      static immutable int[7] WHT_OFF = [0, 2, 4, 5, 7, 9, 11];
      static immutable string[7] WHT_LBL = ["C", "D", "E", "F", "G", "A", "B"];
      const int whtCenterY = kbdRc.top + (kbdRc.height * 68) / 100;
      foreach (wi; 0 .. 7) {
        const int kx = keyStart + wStep / 2 + wi * wStep;
        dl.pills ~= DevicePillSpec(Rect(kx - kw / 2, whtCenterY - kh / 2, kx + kw / 2,
            whtCenterY + kh / 2), WHT_LBL[wi], false, 0x00FAFAFA, 3,
            baseMidi + WHT_OFF[wi], 1.0f, WHT_OFF[wi], false);
      }

      // Right SLIDE & ACCENT brushed buttons with glowing Red LEDs
      const bool slideOn = readPlugParam(plug, 9, 0.0f) >= 0.5f;
      const bool accOn = readPlugParam(plug, 10, 0.0f) >= 0.5f;
      const int rModY = kbdRc.middley;
      const int slideCx = kbdRc.right - dp(54);
      const int accCx = kbdRc.right - dp(20);
      dl.pills ~= DevicePillSpec(Rect(slideCx - dp(10), rModY - dp(10),
          slideCx + dp(10), rModY + dp(10)), "SLIDE", slideOn, 0x00FF3333, 1, 9, 1.0f,
          0, false);
      dl.pills ~= DevicePillSpec(Rect(accCx - dp(10), rModY - dp(10), accCx + dp(
          10), rModY + dp(10)), "ACCENT", accOn, 0x00FF3333, 1, 10, 1.0f, 0, false);
      break;
    }
  case BuiltinDeviceKind.THREE_OSC: {
      // 3 stacked Oscillator rows + compact bottom Envelope/Filter row
      const int rowH = (inner.height - dp(72)) / 3;
      static immutable string[4] WAVES = ["Sin", "Saw", "Sq", "Tri"];
      static immutable uint[3] OCOLS = [0x004080E0, 0x0040B040, 0x00E07020];
      foreach (osc; 0 .. 3) {
        const int ry0 = inner.top + osc * rowH;
        Rect rRc = Rect(inner.left, ry0, inner.right, ry0 + rowH - dp(3));
        const uint base = cast(uint)(osc * 5);
        const float wVal = readPlugParam(plug, base, 0.0f);
        const int wi = (wVal < 0.2f) ? 0 : (wVal < 0.5f ? 1 : (wVal < 0.85f ? 2 : 3));
        static immutable float[4] WNORMS = [0.0f, 0.33f, 0.67f, 1.0f];
        dl.pills ~= DevicePillSpec(Rect(rRc.left + dp(4), rRc.top + dp(10),
            rRc.left + dp(68), rRc.bottom - dp(10)), format("O%d:%s", osc + 1,
            WAVES[wi]), true, OCOLS[osc], 0, base, WNORMS[(wi + 1) % 4], osc);
        appendKnobRow(dl.knobs, Rect(rRc.left + dp(72), rRc.top, rRc.right,
            rRc.bottom), plug, [base + 1, base + 2, base + 3, base + 4], [
          "Coarse", "Fine", "Vol", "Pan"
        ], [0.5f, 0.5f, osc == 0 ? 1.0f : 0.0f, 0.5f], null, [
          OCOLS[osc], OCOLS[osc], OCOLS[osc], pal.accentCyan
        ], pal);
      }
      Rect botRc = Rect(inner.left, inner.top + 3 * rowH + dp(2), inner.right, inner
          .bottom);
      dl.canvasRc = Rect(botRc.left, botRc.top, botRc.left + dp(96), botRc.bottom);
      appendKnobRow(dl.knobs, Rect(botRc.left + dp(100), botRc.top, botRc.right,
          botRc.bottom), plug, [15u, 17u, 18u, 20u, 21u, 27u], [
        "Atk", "Sus", "Rel", "Cutoff", "Res", "Vol"
      ], [0.0f, 0.7f, 0.3f, 1.0f, 0.0f, 0.8f], null, [
        pal.accentGreen, pal.accentGreen, pal.accentGreen, pal.accentOrange,
        pal.accentOrange, pal.accentCyan
      ], pal);
      break;
    }
  case BuiltinDeviceKind.SAMPLER: {
      const int knobH = dp(66);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      dl.pills ~= DevicePillSpec(Rect(dl.canvasRc.right - dp(78),
          dl.canvasRc.top + dp(4), dl.canvasRc.right - dp(4), dl.canvasRc.top + dp(
          22)), "LOAD WAV", true, pal.accentOrange, 4, 0, 1.0f, 0);
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 3u, 4u, 6u, 8u, 9u, 15u],
          ["Start", "End", "Atk", "Dec", "Rel", "Cutoff", "Res", "Vol"], [
            0.0f, 1.0f, 0.0f, 0.0f, 0.3f, 1.0f, 0.0f, 0.8f
      ], null, null, pal);
      break;
    }
  case BuiltinDeviceKind.KIZAMI: {
      const int knobH = dp(68);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      const bool multiZone = readPlugParam(plug, 0, 0.0f) >= 0.5f;
      const bool revOn = readPlugParam(plug, 21, 0.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(dl.canvasRc.right - dp(78),
          dl.canvasRc.top + dp(4), dl.canvasRc.right - dp(4), dl.canvasRc.top + dp(
          22)), "LOAD WAV", true, pal.accentOrange, 4, 0, 1.0f, 0);
      dl.pills ~= DevicePillSpec(Rect(dl.canvasRc.right - dp(152),
          dl.canvasRc.top + dp(4), dl.canvasRc.right - dp(82), dl.canvasRc.top + dp(
          22)), multiZone ? "ZONES" : "SLICE", multiZone, pal.accentCyan, 1, 0, 1.0f,
          0);
      dl.pills ~= DevicePillSpec(Rect(dl.canvasRc.right - dp(198),
          dl.canvasRc.top + dp(4), dl.canvasRc.right - dp(156), dl.canvasRc.top + dp(
          22)), "REV", revOn, pal.accentAmber, 1, 21, 1.0f, 0);
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      appendKnobRow(dl.knobs, kArea, plug, [1u, 2u, 3u, 17u, 18u, 19u, 23u,
        12u], [
        "Sens", "MinMs", "Warp", "SlPitch", "SlPan", "SlLP", "Choke", "Vol"
      ], [0.55f, 0.12f, 0.0f, 0.5f, 0.5f, 1.0f, 0.0f, 0.85f], null, null, pal);
      break;
    }
  case BuiltinDeviceKind.EPIANO: {
      const int knobH = dp(66);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u, 2u, 3u, 4u, 7u, 11u, 12u],
          ["Decay", "Rel", "Hard", "Treble", "Trem", "Width", "Drive", "Vol"],
          [0.5f, 0.4f, 0.5f, 0.5f, 0.3f, 0.5f, 0.1f, 0.8f], null, null, pal);
      break;
    }
  case BuiltinDeviceKind.ORGAN: {
      // 9 Hammond Drawbars + Rotary/Perc/Vol knobs at right
      const int rightW = dp(110);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right - rightW - dp(6), inner
          .bottom);
      const int dw = dl.canvasRc.width / 9;
      foreach (d; 0 .. 9) {
        const int dx = dl.canvasRc.left + d * dw;
        dl.drawbarRcs ~= Rect(dx + dp(3), dl.canvasRc.top + dp(18),
            dx + dw - dp(3), dl.canvasRc.bottom - dp(18));
      }
      const bool percOn = readPlugParam(plug, 9, 1.0f) >= 0.5f;
      const bool fastOn = readPlugParam(plug, 11, 0.0f) >= 0.5f;
      Rect rCol = Rect(dl.canvasRc.right + dp(6), inner.top, inner.right, inner
          .bottom);
      dl.pills ~= DevicePillSpec(Rect(rCol.left, rCol.top + dp(4), rCol.right,
          rCol.top + dp(26)), "PERC", percOn, pal.accentOrange, 1, 9, 1.0f, 0);
      dl.pills ~= DevicePillSpec(Rect(rCol.left, rCol.top + dp(30), rCol.right,
          rCol.top + dp(52)), fastOn ? "LESLIE: FAST" : "LESLIE: SLOW", fastOn,
          pal.accentCyan, 1, 11, 1.0f, 0);
      appendKnobRow(dl.knobs, Rect(rCol.left, rCol.top + dp(58), rCol.right,
          rCol.bottom), plug, [10u, 12u], ["PercDec", "Vol"], [0.4f, 0.8f],
          null, [pal.accentAmber, pal.accentGreen], pal);
      break;
    }
  case BuiltinDeviceKind.DRUM_MACHINE: {
      // 4x2 (8 pad) grid on top + Pad preview / right-click Load WAV hint
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.top + dp(34));
      Rect gridRc = Rect(inner.left, dl.canvasRc.bottom + dp(6), inner.right, inner
          .bottom);
      const int cols = 4;
      const int rows = 2;
      const int gap = dp(5);
      const int pw = (gridRc.width - (cols - 1) * gap) / cols;
      const int ph = (gridRc.height - (rows - 1) * gap) / rows;
      foreach (pi; 0 .. 8) {
        const int col = pi % cols;
        const int row = pi / cols;
        const int x0 = gridRc.left + col * (pw + gap);
        const int y0 = gridRc.top + row * (ph + gap);
        dl.padRcs ~= Rect(x0, y0, x0 + pw, y0 + ph);
      }
      break;
    }
  case BuiltinDeviceKind.DR8_MODULE: {
      const int knobH = dp(68);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - knobH - dp(
          4));
      dl.pills ~= DevicePillSpec(Rect(dl.canvasRc.right - dp(62),
          dl.canvasRc.top + dp(4), dl.canvasRc.right - dp(4), dl.canvasRc.top + dp(
          22)), "HIT", true, pal.accentOrange, 3, 60, 1.0f, 0);
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      const size_t cnt = plug ? (plug.params.length > 6 ? 6 : plug.params.length) : 0;
      uint[] ids;
      string[] lbls;
      float[] defs;
      foreach (i; 0 .. cnt) {
        ids ~= plug.params[i].id;
        lbls ~= plug.params[i].name;
        defs ~= plug.params[i].defaultValue;
      }
      appendKnobRow(dl.knobs, kArea, plug, ids, lbls, defs, null, null, pal);
      break;
    }
  case BuiltinDeviceKind.FILM: {
      // Sytrus-inspired FilM 6-Op FM Synth: Left tabbed MAIN/OP1..6/F1..3 | Right 6x12 Mod Matrix
      const int hdrH = dp(18);
      dl.auxRc = Rect(inner.left, inner.top, inner.right, inner.top + hdrH);
      Rect body = Rect(inner.left, dl.auxRc.bottom + dp(4), inner.right, inner
          .bottom);
      const int leftW = (body.width * 53) / 100;
      Rect leftRc = Rect(body.left, body.top, body.left + leftW, body.bottom);
      Rect rightRc = Rect(leftRc.right + dp(6), body.top, body.right, body.bottom);

      // Left Top Tab Row (MAIN, OP1..6, F1..3)
      const int tabH = dp(19);
      const int tabW = leftRc.width / 10;
      static immutable string[10] FTABS = [
        "MAIN", "OP1", "OP2", "OP3", "OP4", "OP5", "OP6", "F1", "F2", "F3"
      ];
      foreach (ti; 0 .. 10) {
        const uint tc = (ti == 0 || ti <= 6) ? 0x00D4B84A : 0x009B7EC8;
        dl.pills ~= DevicePillSpec(Rect(leftRc.left + ti * tabW, leftRc.top,
            leftRc.left + (ti + 1) * tabW - dp(1), leftRc.top + tabH),
            FTABS[ti], ui.filmTab == ti, tc, 2, 0, 0.0f, ti);
      }
      Rect leftBody = Rect(leftRc.left, leftRc.top + tabH + dp(4), leftRc.right, leftRc
          .bottom);
      if (ui.filmTab == 0) {
        // MAIN tab: Global knobs (Vol, Algo, Porta, Voices, Detune, Spread) + OP1 Gain Env
        const int kH = (leftBody.height * 46) / 100;
        appendKnobRow(dl.knobs, Rect(leftBody.left, leftBody.top,
            leftBody.right, leftBody.top + kH), plug, [
          265u, 264u, 270u, 267u, 268u, 269u
        ], ["Vol", "Algo", "Porta", "Voices", "Detune", "Spread"], [
          0.8f, 0.0f, 0.0f, 0.0f, 0.0f, 0.5f
        ], null, [
          0x00D4B84A, 0x00D4B84A, 0x00D4B84A, 0x009B7EC8, 0x009B7EC8, 0x009B7EC8
        ], pal);
        dl.canvasRc = Rect(leftBody.left, leftBody.top + kH + dp(4),
            leftBody.right, leftBody.bottom);
      } else if (ui.filmTab >= 1 && ui.filmTab <= 6) {
        // OP1..6 tab: Waveform buttons + Level/Ratio/Fine/FB/Pan + ADSR knobs & Env curve
        const int op = ui.filmTab - 1;
        const uint opBase = cast(uint)(op * 38);
        static immutable string[5] WAVES = ["Sin", "Saw", "Sq", "Tri", "Nse"];
        static immutable float[5] WNORMS = [0.0f, 0.3f, 0.5f, 0.7f, 0.9f];
        const float wVal = readPlugParam(plug, opBase + 0, 0.0f);
        const int curW = (wVal < 0.15f) ? 0 : (wVal < 0.4f ? 1 : (wVal < 0.6f ? 2 : (
            wVal < 0.8f ? 3 : 4)));
        const int ww = leftBody.width / 5;
        foreach (wi; 0 .. 5) {
          dl.pills ~= DevicePillSpec(Rect(leftBody.left + wi * ww, leftBody.top,
              leftBody.left + (wi + 1) * ww - dp(2), leftBody.top + dp(18)),
              WAVES[wi], curW == wi, 0x00D4B84A, 0, opBase + 0, WNORMS[wi], wi);
        }
        const int kTop = leftBody.top + dp(21);
        const int kH = (leftBody.bottom - kTop) / 2;
        appendKnobRow(dl.knobs, Rect(leftBody.left, kTop, leftBody.right,
            kTop + kH), plug, [
          opBase + 1, opBase + 2, opBase + 3, opBase + 8, opBase + 9
        ], ["Level", "Ratio", "Fine", "FB", "Pan"], [
          op == 0 ? 1.0f : 0.0f, 0.5f, 0.5f, 0.0f, 0.5f
        ], null, [0x00D4B84A, 0x00D4B84A, 0x00D4B84A, 0x009B7EC8, 0x009B7EC8], pal);
        const int envTop = kTop + kH + dp(2);
        const int envW = (leftBody.width * 38) / 100;
        dl.canvasRc = Rect(leftBody.left, envTop, leftBody.left + envW, leftBody
            .bottom);
        appendKnobRow(dl.knobs, Rect(dl.canvasRc.right + dp(4), envTop,
            leftBody.right, leftBody.bottom), plug, [
          opBase + 4, opBase + 5, opBase + 6, opBase + 7
        ], ["Atk", "Dec", "Sus", "Rel"], [0.0f, 0.2f, 0.7f, 0.3f], null,
            [0x00D4B84A, 0x00D4B84A, 0x00D4B84A, 0x00D4B84A], pal);
      } else {
        // F1..F3 tab: Filter Type + Cutoff/Res/EnvDpt/Mix + Filter Env curve
        const int f = ui.filmTab - 7;
        const uint fBase = cast(uint)(228 + f * 12);
        static immutable string[6] FNAMES = [
          "LP", "HP", "BP", "LS", "HS", "Bell"
        ];
        static immutable float[6] FNORMS = [0.0f, 0.2f, 0.4f, 0.6f, 0.8f, 1.0f];
        const float ft = readPlugParam(plug, fBase + 0, 0.0f);
        const int curFt = (ft < 0.1f) ? 0 : (ft < 0.3f ? 1 : (ft < 0.5f ?
            2 : (ft < 0.7f ? 3 : (ft < 0.9f ? 4 : 5))));
        const int fw = leftBody.width / 6;
        foreach (fi; 0 .. 6) {
          dl.pills ~= DevicePillSpec(Rect(leftBody.left + fi * fw, leftBody.top,
              leftBody.left + (fi + 1) * fw - dp(2), leftBody.top + dp(18)),
              FNAMES[fi], curFt == fi, 0x009B7EC8, 0, fBase + 0, FNORMS[fi], fi);
        }
        const int kTop = leftBody.top + dp(22);
        const int kH = (leftBody.bottom - kTop) / 2;
        appendKnobRow(dl.knobs, Rect(leftBody.left, kTop, leftBody.right,
            kTop + kH), plug, [fBase + 1, fBase + 2, fBase + 7, fBase + 8],
            ["Cutoff", "Reso", "EnvDpt", "Mix"], [1.0f, 0.0f, 0.5f, 1.0f],
            null, [0x009B7EC8, 0x009B7EC8, 0x00D4B84A, 0x009B7EC8], pal);
        dl.canvasRc = Rect(leftBody.left, kTop + kH + dp(4), leftBody.right, leftBody
            .bottom);
      }

      // Right half: Sytrus 6x12 Modulation Matrix + FM/RM switch
      dl.filmMatrixRc = rightRc;
      const bool isRm = readPlugParam(plug, 271, 0.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(rightRc.right - dp(46),
          rightRc.top + dp(2), rightRc.right - dp(4), rightRc.top + dp(18)),
          isRm ? "RM" : "FM", isRm, 0x00FF6644, 1, 271, 1.0f, 0);
      const int lblW = dp(16);
      const int hdrRowH = dp(16);
      const int gridX0 = rightRc.left + lblW + dp(2);
      const int gridY0 = rightRc.top + dp(20) + hdrRowH;
      const int gridW = rightRc.width - lblW - dp(6);
      const int gridH = rightRc.bottom - dp(6) - gridY0;
      const int cw = gridW / 12;
      const int ch = gridH / 6;
      foreach (r; 0 .. 6) {
        foreach (col; 0 .. 12) {
          const int x0 = gridX0 + col * cw;
          const int y0 = gridY0 + r * ch;
          dl.filmMatrixCells[r * 12 + col] = Rect(x0, y0, x0 + cw - dp(1), y0 + ch - dp(
              1));
        }
      }
      break;
    }
  case BuiltinDeviceKind.SYLPH: {
      // Hive / Sylenth1 dual-layer chassis (zero redundant preset bar; preset lives in wrapper dropdown):
      // [Left: PART A (Osc A + Filter A + AmpA/FiltA ADSR Bars)]
      // [Center: Serial FX Chain LCD + Selected FX Knobs + Sub/Punch/PlayMode/LFO/Master]
      // [Right: PART B (Osc B + Filter B + AmpB/FiltB ADSR Bars)]
      const uint CYAN = 0x0032B8FF;
      const uint AMBER = 0x00F59E0B;
      const uint GREEN = 0x0034D399;
      const uint PURPLE = 0x00A78BFA;

      // 3 Main Columns directly from inner.top: Part A (33%) | Center FX+Punch (34%) | Part B (33%)
      Rect colsRc = inner;
      const int sideW = (colsRc.width * 33) / 100;
      Rect colARc = Rect(colsRc.left, colsRc.top, colsRc.left + sideW, colsRc
          .bottom);
      Rect colBRc = Rect(colsRc.right - sideW, colsRc.top, colsRc.right, colsRc
          .bottom);
      Rect colCRc = Rect(colARc.right + dp(6), colsRc.top, colBRc.left - dp(6), colsRc
          .bottom);

      // Build Part A (colARc, base Osc=0, Filt=8, AmpEnv=13, FiltEnv=17) & Part B (colBRc, 21, 29, 34, 38)
      static immutable string[4] WAVES = ["SAW", "SQR", "TRI", "SIN"];
      static immutable float[4] WNORMS = [0.0f, 0.35f, 0.62f, 0.90f];
      static immutable string[4] FTYPES = ["LP24", "LP12", "BP12", "HP12"];
      static immutable float[4] FTNORMS = [0.0f, 0.35f, 0.62f, 0.88f];
      static immutable string[4] ADSR_LBLS = ["A", "D", "S", "R"];

      foreach (pi; 0 .. 2) {
        Rect pRc = (pi == 0) ? colARc : colBRc;
        const uint col = (pi == 0) ? CYAN : AMBER;
        const uint envCol = (pi == 0) ? GREEN : PURPLE;
        const uint oscB = (pi == 0) ? 0u : 21u;
        const uint fltB = (pi == 0) ? 8u : 29u;
        const uint ampB = (pi == 0) ? 13u : 34u;
        const uint fenB = (pi == 0) ? 17u : 38u;

        const int oscH = (pRc.height * 34) / 100;
        const int fltH = (pRc.height * 21) / 100;
        Rect oscCard = Rect(pRc.left, pRc.top, pRc.right, pRc.top + oscH);
        Rect fltCard = Rect(pRc.left, oscCard.bottom + dp(4), pRc.right,
            oscCard.bottom + dp(4) + fltH);
        Rect envCard = Rect(pRc.left, fltCard.bottom + dp(4), pRc.right, pRc
            .bottom);
        dl.sylphDeckRcs[pi * 3 + 0] = oscCard;
        dl.sylphDeckRcs[pi * 3 + 1] = fltCard;
        dl.sylphDeckRcs[pi * 3 + 2] = envCard;

        // OSC A / B pills + 2x3 knobs
        const float wv = readPlugParam(plug, oscB + 0, 0.0f);
        const int wi = (wv < 0.25f) ? 0 : (wv < 0.50f ? 1 : (wv < 0.75f ? 2 : 3));
        const bool retOn = readPlugParam(plug, oscB + 6, 0.0f) >= 0.5f;
        const int barTop = oscCard.top + dp(18);
        const int halfW = (oscCard.width - dp(12)) / 2;
        dl.pills ~= DevicePillSpec(Rect(oscCard.left + dp(4), barTop,
            oscCard.left + dp(4) + halfW, barTop + dp(17)), WAVES[wi], true,
            col, 0, oscB + 0, WNORMS[(wi + 1) % 4], wi);
        dl.pills ~= DevicePillSpec(Rect(oscCard.right - dp(4) - halfW, barTop,
            oscCard.right - dp(4), barTop + dp(17)), retOn ? "RETRIG" : "FREE",
            retOn, retOn ? AMBER : col, 1, oscB + 6, 1.0f, 0);

        const float octN = readPlugParam(plug, oscB + 1, pi == 0 ? 0.5f : 0.75f);
        const int octShow = cast(int)((octN - 0.5f) * 4.0f + (octN >= 0.5f ? 0.5f : -0.5f));
        const float semiN = readPlugParam(plug, oscB + 2, 0.5f);
        const int semiShow = cast(int)((semiN - 0.5f) * 24.0f + (semiN >= 0.5f ? 0.5f : -0.5f));
        const int uniShow = cast(int)(readPlugParam(plug, oscB + 3, pi == 0 ? 1.0f : 0.67f) * 6.0f + 0.5f) + 1;
        const int kTop = barTop + dp(19);
        const int kRowH = (oscCard.bottom - dp(3) - kTop) / 2;
        appendKnobRow(dl.knobs, Rect(oscCard.left + dp(2), kTop,
            oscCard.right - dp(2), kTop + kRowH), plug, [
          oscB + 1, oscB + 2, oscB + 3
        ], ["Oct", "Semi", "Unison"], [
          pi == 0 ? 0.5f : 0.75f, 0.5f, pi == 0 ? 1.0f : 0.67f
        ], [
          format("%+d", octShow), format("%+d", semiShow), format("%dv", uniShow)
        ], [col, col, col], pal);
        appendKnobRow(dl.knobs, Rect(oscCard.left + dp(2), kTop + kRowH,
            oscCard.right - dp(2), oscCard.bottom - dp(2)), plug, [
          oscB + 4, oscB + 5, oscB + 7
        ], ["Detune", "Stereo", "Vol"], [
          pi == 0 ? 0.38f : 0.46f, pi == 0 ? 0.88f : 0.92f, pi == 0 ? 0.86f : 0.58f
        ], null, [col, col, col], pal);

        // Independent FILTER A / FILTER B pill + 4 knobs
        const float ftv = readPlugParam(plug, fltB + 0, pi == 0 ? 0.0f : 0.35f);
        const int fti = (ftv < 0.25f) ? 0 : (ftv < 0.50f ? 1 : (ftv < 0.75f ? 2 : 3));
        const int fPillW = dp(40);
        Rect fBody = Rect(fltCard.left + dp(3), fltCard.top + dp(17),
            fltCard.right - dp(3), fltCard.bottom - dp(2));
        dl.pills ~= DevicePillSpec(Rect(fBody.left, fBody.middley - dp(10),
            fBody.left + fPillW, fBody.middley + dp(10)), FTYPES[fti], true,
            col, 0, fltB + 0, FTNORMS[(fti + 1) % 4], fti);
        const float fCutDef = pi == 0 ? 0.70f : 0.84f;
        const float fCutHz = 20.0f * powf(900.0f, readPlugParam(plug, fltB + 1, fCutDef));
        const float fEnvPct = (readPlugParam(plug, fltB + 4, pi == 0 ? 0.72f : 0.64f) - 0.5f) * 200.0f;
        appendKnobRow(dl.knobs, Rect(fBody.left + fPillW + dp(2), fBody.top,
            fBody.right, fBody.bottom), plug, [
          fltB + 1, fltB + 2, fltB + 3, fltB + 4
        ], ["Cutoff", "Reso", "Drive", "Env"], [
          fCutDef, pi == 0 ? 0.22f : 0.28f, pi == 0 ? 0.18f : 0.12f,
          pi == 0 ? 0.72f : 0.64f
        ], [formatFreq(fCutHz), null, null, format("%+.0f%%", fEnvPct)], [
          col, col, AMBER, col
        ], pal);

        // Visual ADSR Fader Bars (AMP Env & FILT Env side-by-side)
        const int envGap = dp(5);
        const int halfEnvW = (envCard.width - dp(8) - envGap) / 2;
        foreach (ei; 0 .. 2) {
          const uint eBase = (ei == 0) ? ampB : fenB;
          const uint barCol = (ei == 0) ? envCol : col;
          const int ex0 = envCard.left + dp(4) + ei * (halfEnvW + envGap);
          Rect eBox = Rect(ex0, envCard.top + dp(17), ex0 + halfEnvW, envCard
              .bottom - dp(4));
          const int crvH = dp(32);
          dl.sylphEnvCurveRcs[pi * 2 + ei] = Rect(eBox.left + dp(2), eBox.top,
              eBox.right - dp(2), eBox.top + crvH);
          Rect slArea = Rect(eBox.left + dp(2), eBox.top + crvH + dp(4),
              eBox.right - dp(2), eBox.bottom - dp(13));
          const int sw = slArea.width / 4;
          static immutable float[4] DEF_AMP = [0.15f, 0.72f, 0.78f, 0.58f];
          static immutable float[4] DEF_FLT = [0.10f, 0.70f, 0.44f, 0.58f];
          foreach (si; 0 .. 4) {
            const int sx0 = slArea.left + si * sw + dp(3);
            const int sx1 = slArea.left + (si + 1) * sw - dp(3);
            dl.sliders ~= DeviceSliderSpec(Rect(sx0, slArea.top, sx1,
                slArea.bottom), eBase + cast(uint)si, ADSR_LBLS[si], (ei == 0) ?
                DEF_AMP[si] : DEF_FLT[si], barCol);
          }
        }
      }

      // --- Center Column: Serial FX Chain LCD + Selected FX Controls + Sub/Punch/LFO/Master ---
      const int fxLcdH = (colCRc.height * 34) / 100;
      const int fxCtrlH = (colCRc.height * 21) / 100;
      Rect fxLcdCard = Rect(colCRc.left, colCRc.top, colCRc.right, colCRc.top + fxLcdH);
      Rect fxCtrlCard = Rect(colCRc.left, fxLcdCard.bottom + dp(4),
          colCRc.right, fxLcdCard.bottom + dp(4) + fxCtrlH);
      Rect punchCard = Rect(colCRc.left, fxCtrlCard.bottom + dp(4), colCRc.right, colCRc
          .bottom);
      dl.sylphDeckRcs[6] = fxLcdCard;
      dl.sylphDeckRcs[7] = fxCtrlCard;
      dl.sylphDeckRcs[8] = punchCard;

      // FX Chain LCD interior (`dl.canvasRc`) & 4 clickable routing blocks + Power LEDs
      dl.canvasRc = Rect(fxLcdCard.left + dp(5), fxLcdCard.top + dp(17),
          fxLcdCard.right - dp(5), fxLcdCard.bottom - dp(4));
      const int laneH = dp(42);
      Rect laneRc = Rect(dl.canvasRc.left + dp(4), dl.canvasRc.top + dp(4),
          dl.canvasRc.right - dp(4), dl.canvasRc.top + dp(4) + laneH);
      const int arrowW = dp(10);
      const int blkW = (laneRc.width - arrowW * 3) / 4;
      foreach (fi; 0 .. 4) {
        const int bx0 = laneRc.left + fi * (blkW + arrowW);
        Rect bRc = Rect(bx0, laneRc.top, bx0 + blkW, laneRc.bottom);
        dl.sylphFxBlockRcs[fi] = bRc;
        dl.sylphFxPowerRcs[fi] = Rect(bRc.right - dp(16), bRc.top + dp(2),
            bRc.right - dp(2), bRc.top + dp(15));
      }

      // Selected FX Controls Card (1 toggle pill + 3 dedicated knobs for ui.sylphFxTab)
      const int fxSel = (ui.sylphFxTab >= 0 && ui.sylphFxTab < 4) ? ui.sylphFxTab : 0;
      const uint fxBase = cast(uint)(55 + fxSel * 4);
      const bool fxOn = readPlugParam(plug, fxBase, fxSel > 0 ? 1.0f : 0.0f) >= 0.5f;
      static immutable uint[4] FX_COLS = [
        0x00F59E0B, 0x0032B8FF, 0x0034D399, 0x00A78BFA
      ];
      static immutable string[3][4] FX_KNOB_NAMES = [
        ["Drive", "Tone", "Mix"], ["Rate", "Depth", "Mix"], [
          "Time", "Fdbk", "Mix"
        ], ["Size", "Damp", "Mix"],
      ];
      static immutable float[3][4] FX_KNOB_DEFS = [
        [0.20f, 0.60f, 0.25f], [0.35f, 0.55f, 0.36f], [0.58f, 0.44f, 0.32f],
        [0.72f, 0.28f, 0.30f],
      ];
      Rect fxBody = Rect(fxCtrlCard.left + dp(4), fxCtrlCard.top + dp(17),
          fxCtrlCard.right - dp(4), fxCtrlCard.bottom - dp(2));
      const int fxPillW = dp(48);
      dl.pills ~= DevicePillSpec(Rect(fxBody.left, fxBody.middley - dp(10),
          fxBody.left + fxPillW, fxBody.middley + dp(10)), fxOn ?
          "ON" : "BYPASS", fxOn, FX_COLS[fxSel], 1, fxBase, 1.0f, 0);
      appendKnobRow(dl.knobs, Rect(fxBody.left + fxPillW + dp(4), fxBody.top,
          fxBody.right, fxBody.bottom), plug, [fxBase + 1, fxBase + 2,
        fxBase + 3],
          FX_KNOB_NAMES[fxSel], FX_KNOB_DEFS[fxSel], null, [
            FX_COLS[fxSel], FX_COLS[fxSel], FX_COLS[fxSel]
      ], pal);

      // Bottom Center Card: Sub / Click / Kick Pitch Snap + LFO / Glide / Vol + PlayMode pill in header
      const float pmVal = readPlugParam(plug, 52, 0.0f);
      const int pmIdx = (pmVal < 0.34f) ? 0 : (pmVal < 0.67f ? 1 : 2);
      static immutable string[3] PMODES = ["POLY", "MONO", "LEGA"];
      static immutable float[3] PMODE_NORMS = [0.0f, 0.50f, 0.85f];
      dl.pills ~= DevicePillSpec(Rect(punchCard.right - dp(48),
          punchCard.top + dp(3), punchCard.right - dp(4), punchCard.top + dp(17)),
          PMODES[pmIdx], pmIdx > 0, AMBER, 0, 52, PMODE_NORMS[(pmIdx + 1) % 3], pmIdx);
      Rect pBody = Rect(punchCard.left + dp(4), punchCard.top + dp(18),
          punchCard.right - dp(4), punchCard.bottom - dp(2));
      const int pRowH = pBody.height / 2;
      Rect rPunch = Rect(pBody.left, pBody.top, pBody.right, pBody.top + pRowH);
      Rect rMod = Rect(pBody.left, rPunch.bottom, pBody.right, pBody.bottom);

      const float swv = readPlugParam(plug, 42, 0.0f);
      const int swi = (swv < 0.34f) ? 0 : (swv < 0.67f ? 1 : 2);
      static immutable string[3] SUBWAVES = ["SIN", "TRI", "SQR"];
      static immutable float[3] SUBNORMS = [0.0f, 0.50f, 0.85f];
      const int subPW = dp(38);
      dl.pills ~= DevicePillSpec(Rect(rPunch.left, rPunch.middley - dp(10),
          rPunch.left + subPW, rPunch.middley + dp(10)), SUBWAVES[swi], true,
          AMBER, 0, 42, SUBNORMS[(swi + 1) % 3], swi);
      const int pSt = cast(int)((readPlugParam(plug, 46, 0.5f) - 0.5f) * 96.0f + 0.5f);
      const float pDecMs = 4.0f * powf(125.0f, readPlugParam(plug, 47, 0.25f));
      appendKnobRow(dl.knobs, Rect(rPunch.left + subPW + dp(2), rPunch.top,
          rPunch.right, rPunch.bottom), plug, [44u, 45u, 46u, 47u, 48u],
          ["Sub", "Click", "P.Amt", "P.Dec", "P.Crv"], [
            0.24f, 0.08f, 0.50f, 0.25f, 0.25f
      ], [null, null, format("%+dst", pSt), format("%.0fms", pDecMs), null],
          [AMBER, AMBER, AMBER, AMBER, AMBER], pal);

      appendKnobRow(dl.knobs, rMod, plug, [49u, 50u, 51u, 53u, 54u], [
        "LFO", "L>Pit", "L>Cut", "Glide", "Vol"
      ], [0.32f, 0.05f, 0.12f, 0.06f, 0.75f], null, [
        PURPLE, PURPLE, PURPLE, CYAN, AMBER
      ], pal);
      break;
    }
  case BuiltinDeviceKind.AUX: {
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.top + dp(56));
      Rect kArea = Rect(inner.left, dl.canvasRc.bottom + dp(6), inner.right, inner
          .bottom);
      appendKnobRow(dl.knobs, kArea, plug, [0u, 1u], ["Gain", "Pan"], [
        0.8f, 0.5f
      ], null, [pal.accentCyan, pal.accentOrange], pal);
      break;
    }
  case BuiltinDeviceKind.FLARE: {
      // Top bar: 6 routing topology pills + 3 oversampling pills (1x/2x/4x)
      static immutable string[6] ROUTE_NAMES = [
        "Single", "Serial", "Parallel", "3-Band", "M-S", "Feedback"
      ];
      static immutable string[3] OS_NAMES = ["1x", "2x", "4x"];
      static immutable string[7] CURVE_NAMES = [
        "Soft", "Tube", "Tape", "Hard", "Fold", "Bit", "Diode"
      ];
      static immutable uint[3] STAGE_COLS = [0x00F59E0B, 0x00F97316, 0x0038BDF8];

      const int topH = dp(22);
      const int botH = dp(58);
      Rect topBar = Rect(inner.left, inner.top, inner.right, inner.top + topH);
      const int osW = dp(104);
      Rect routeRc = Rect(topBar.left, topBar.top, topBar.right - osW - dp(6), topBar
          .bottom);
      Rect osRc = Rect(routeRc.right + dp(6), topBar.top, topBar.right, topBar
          .bottom);

      const int curRoute = cast(int)(readPlugParam(plug, 0, 0.0f) * 5.0f + 0.5f);
      const int rw = routeRc.width / 6;
      foreach (ri; 0 .. 6) {
        const int rx = routeRc.left + ri * rw;
        dl.pills ~= DevicePillSpec(Rect(rx + dp(1), routeRc.top, rx + rw - dp(1),
            routeRc.bottom), ROUTE_NAMES[ri], curRoute == ri, pal.accentOrange,
            0, 0u, cast(float)ri / 5.0f, ri, true);
      }
      const int curOs = cast(int)(readPlugParam(plug, 1, 0.5f) * 2.0f + 0.5f);
      const int ow = osRc.width / 3;
      foreach (oi; 0 .. 3) {
        const int ox = osRc.left + oi * ow;
        dl.pills ~= DevicePillSpec(Rect(ox + dp(1), osRc.top, ox + ow - dp(1),
            osRc.bottom), OS_NAMES[oi], curOs == oi, pal.accentCyan, 0, 1u,
            cast(float)oi * 0.5f, oi, true);
      }

      // Middle: 3 side-by-side Saturation Stage Cards (each has curve cycler pill + canvas + 3 knobs)
      dl.canvasRc = Rect(inner.left, topBar.bottom + dp(5), inner.right,
          inner.bottom - botH - dp(4));
      const int stageW = dl.canvasRc.width / 3;
      foreach (s; 0 .. 3) {
        const int sx0 = dl.canvasRc.left + s * stageW + dp(2);
        const int sx1 = dl.canvasRc.left + (s + 1) * stageW - dp(2);
        const uint basePid = cast(uint)(2 + s * 4);
        const int cIdx = cast(int)(readPlugParam(plug, basePid, 0.0f) * 6.0f + 0.5f);
        const int safeC = (cIdx >= 0 && cIdx < 7) ? cIdx : 0;
        dl.pills ~= DevicePillSpec(Rect(sx1 - dp(54), dl.canvasRc.top + dp(3),
            sx1 - dp(3), dl.canvasRc.top + dp(19)), CURVE_NAMES[safeC], true,
            STAGE_COLS[s], 0, basePid, cast(float)((safeC + 1) % 7) / 6.0f, s, true);
        Rect sKnobRc = Rect(sx0 + dp(2), dl.canvasRc.bottom - dp(52), sx1 - dp(2),
            dl.canvasRc.bottom - dp(2));
        const float drv = readPlugParam(plug, basePid + 1, s == 0 ? 0.35f : 0.0f);
        const float bias = readPlugParam(plug, basePid + 2, 0.5f);
        const float mix = readPlugParam(plug, basePid + 3, s == 0 ? 1.0f : 0.0f);
        appendKnobRow(dl.knobs, sKnobRc, plug, [
          basePid + 1, basePid + 2, basePid + 3
        ], ["Drive", "Bias", "Mix"], [
          s == 0 ? 0.35f : 0.0f, 0.5f, s == 0 ? 1.0f : 0.0f
        ], [
          formatPercent(drv), format("%+.0f%%", (bias - 0.5f) * 200.0f),
          formatPercent(mix)
        ], [STAGE_COLS[s], STAGE_COLS[s], STAGE_COLS[s]], pal);
      }

      // Bottom global strip: Output Gain, Dry/Wet + Routing-specific Xover or Feedback knobs
      dl.footerRc = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);
      const float outG = readPlugParam(plug, 19, 0.5f);
      const float dryWet = readPlugParam(plug, 20, 1.0f);
      if (curRoute == 3) {
        const float xl = readPlugParam(plug, 14, 0.3f);
        const float xh = readPlugParam(plug, 15, 0.7f);
        appendKnobRow(dl.knobs, dl.footerRc, plug, [14u, 15u, 19u, 20u],
            ["Xover Lo", "Xover Hi", "Output", "Dry/Wet"], [
              0.3f, 0.7f, 0.5f, 1.0f
        ], [
              formatFreq(50.0f * powf(20.0f, xl)),
              formatFreq(500.0f * powf(20.0f, xh)),
              formatDb((outG - 0.5f) * 36.0f), formatPercent(dryWet)
        ], [pal.accentCyan, pal.accentCyan, pal.accentOrange, pal.accentGreen], pal);
      } else if (curRoute == 5) {
        const float fb = readPlugParam(plug, 16, 0.0f);
        const float fbf = readPlugParam(plug, 17, 0.5f);
        appendKnobRow(dl.knobs, dl.footerRc, plug, [16u, 17u, 19u, 20u],
            ["Feedback", "FB Freq", "Output", "Dry/Wet"], [
              0.0f, 0.5f, 0.5f, 1.0f
        ], [
              formatPercent(fb), formatFreq(eqNormToFreq(fbf)),
              formatDb((outG - 0.5f) * 36.0f), formatPercent(dryWet)
        ], [pal.accentRed, pal.accentRed, pal.accentOrange, pal.accentGreen], pal);
      } else {
        appendKnobRow(dl.knobs, dl.footerRc, plug, [19u, 20u], [
          "Output", "Dry/Wet"
        ], [0.5f, 1.0f], [formatDb((outG - 0.5f) * 36.0f),
          formatPercent(dryWet)], [pal.accentOrange, pal.accentGreen], pal);
      }
      break;
    }
  case BuiltinDeviceKind.VELOFILTER: {
      static immutable string[9] MODE_NAMES = [
        "LP12", "LP24", "HP12", "HP24", "BP12", "BP24", "Notch", "Comb", "Morph"
      ];
      const int topH = dp(20);
      const int botH = dp(116);
      Rect topBar = Rect(inner.left, inner.top, inner.right, inner.top + topH);
      const int curMode = cast(int)(readPlugParam(plug, 0, 0.0f) * 8.0f + 0.5f);
      const int mw = topBar.width / 9;
      foreach (mi; 0 .. 9) {
        const int mx = topBar.left + mi * mw;
        dl.pills ~= DevicePillSpec(Rect(mx + dp(1), topBar.top, mx + mw - dp(1),
            topBar.bottom), MODE_NAMES[mi], curMode == mi, pal.accentCyan, 0,
            0u, cast(float)mi / 8.0f, mi, true);
      }

      dl.canvasRc = Rect(inner.left, topBar.bottom + dp(5), inner.right,
          inner.bottom - botH - dp(4));
      dl.footerRc = Rect(inner.left, dl.canvasRc.bottom + dp(4), inner.right, inner
          .bottom);

      const int rowH = dl.footerRc.height / 2;
      Rect row1 = Rect(dl.footerRc.left, dl.footerRc.top, dl.footerRc.right,
          dl.footerRc.top + rowH);
      Rect row2 = Rect(dl.footerRc.left, dl.footerRc.top + rowH,
          dl.footerRc.right, dl.footerRc.bottom);

      // Row 1: Filter core (Cutoff, Resonance, Drive, Morph, Dry/Wet)
      const float cut = readPlugParam(plug, 1, 0.75f);
      const float res = readPlugParam(plug, 2, 0.15f);
      const float drv = readPlugParam(plug, 3, 0.0f);
      const float mrp = readPlugParam(plug, 4, 0.0f);
      const float mix = readPlugParam(plug, 13, 1.0f);
      appendKnobRow(dl.knobs, row1, plug, [1u, 2u, 3u, 4u, 13u], [
        "Cutoff", "Reso", "Drive", "Morph", "Mix"
      ], [0.75f, 0.15f, 0.0f, 0.0f, 1.0f], [
        formatFreq(eqNormToFreq(cut)), formatPercent(res),
        format("+%.1fdB", drv * 24.0f), formatPercent(mrp), formatPercent(mix)
      ], [
        pal.accentCyan, pal.accentOrange, pal.accentRed, pal.accentPurple,
        pal.accentGreen
      ], pal);

      // Row 2: LFO Sync pill + LFO (Rate, Depth, Phase) + EnvFollower (Amount, Attack, Release)
      const bool syncOn = readPlugParam(plug, 6, 0.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(row2.left + dp(2), row2.top + dp(14),
          row2.left + dp(44), row2.top + dp(34)), "Sync", syncOn,
          pal.accentOrange, 1, 6u, syncOn ? 0.0f : 1.0f, 0, true);
      Rect modKnobs = Rect(row2.left + dp(48), row2.top, row2.right, row2.bottom);
      const float lfoR = readPlugParam(plug, 5, 0.25f);
      const float lfoA = readPlugParam(plug, 7, 0.5f);
      const float lfoP = readPlugParam(plug, 8, 0.0f);
      const float envA = readPlugParam(plug, 9, 0.5f);
      const float envAtk = readPlugParam(plug, 10, 0.1f);
      const float envRel = readPlugParam(plug, 11, 0.3f);
      appendKnobRow(dl.knobs, modKnobs, plug, [5u, 7u, 8u, 9u, 10u, 11u],
          ["LFO Rate", "LFO Amt", "Phase", "Env Amt", "Env Atk", "Env Rel"],
          [0.25f, 0.5f, 0.0f, 0.5f,
            0.1f, 0.3f], [
            format("%.1fHz", 0.1f * powf(200.0f, lfoR)),
            format("%+.0f%%", (lfoA - 0.5f) * 200.0f),
            format("%.0f°", lfoP * 360.0f),
            format("%+.0f%%", (envA - 0.5f) * 200.0f),
            formatMsFromExp(envAtk, 1.0f, 100.0f),
            formatMsFromExp(envRel, 10.0f, 100.0f)
      ], [
            pal.accentOrange, pal.accentOrange, pal.accentOrange,
            pal.accentGreen, pal.accentGreen, pal.accentGreen
      ], pal);
      break;
    }
  case BuiltinDeviceKind.GATOR: {
      const int botH = dp(116);
      const int rightW = dp(86);
      Rect topRc = Rect(inner.left, inner.top, inner.right, inner.bottom - botH - dp(
          4));
      dl.canvasRc = Rect(topRc.left, topRc.top, topRc.right - rightW - dp(6), topRc
          .bottom);
      dl.auxRc = Rect(dl.canvasRc.right + dp(6), topRc.top, topRc.right, topRc
          .bottom);
      dl.footerRc = Rect(inner.left, topRc.bottom + dp(4), inner.right, inner
          .bottom);

      // Right toggle column: Flip & Lookahead toggles
      const bool flipOn = readPlugParam(plug, 8, 0.0f) >= 0.5f;
      const bool laOn = readPlugParam(plug, 7, 0.0f) >= 0.1f;
      dl.pills ~= DevicePillSpec(Rect(dl.auxRc.left + dp(3),
          dl.auxRc.top + dp(24), dl.auxRc.right - dp(3), dl.auxRc.top + dp(44)), "Flip Duck",
          flipOn, pal.accentOrange, 1, 8u, flipOn ? 0.0f : 1.0f, 0, true);
      dl.pills ~= DevicePillSpec(Rect(dl.auxRc.left + dp(3),
          dl.auxRc.top + dp(48), dl.auxRc.right - dp(3), dl.auxRc.top + dp(68)), laOn ? "LA: 5ms" : "LA: Off",
          laOn, pal.accentCyan, 0, 7u, laOn ? 0.0f : 0.5f, 1, true);

      const int rowH = dl.footerRc.height / 2;
      Rect row1 = Rect(dl.footerRc.left, dl.footerRc.top, dl.footerRc.right,
          dl.footerRc.top + rowH);
      Rect row2 = Rect(dl.footerRc.left, dl.footerRc.top + rowH,
          dl.footerRc.right, dl.footerRc.bottom);
      const float thr = readPlugParam(plug, 0, 0.625f);
      const float ret = readPlugParam(plug, 1, 0.25f);
      const float rat = readPlugParam(plug, 2, 1.0f);
      const float flr = readPlugParam(plug, 3, 0.0f);
      const float atk = readPlugParam(plug, 4, 0.1f);
      const float hld = readPlugParam(plug, 5, 0.1f);
      const float rel = readPlugParam(plug, 6, 0.25f);
      const float la = readPlugParam(plug, 7, 0.0f);
      const float hpf = readPlugParam(plug, 9, 0.0f);
      const float lpf = readPlugParam(plug, 10, 1.0f);
      appendKnobRow(dl.knobs, row1, plug, [0u, 1u, 2u, 3u, 4u], [
        "Thresh", "Return", "Ratio", "Floor", "Attack"
      ], [0.625f, 0.25f, 1.0f, 0.0f, 0.1f], [
        format("%.0fdB", thr * 80.0f - 80.0f), format("%.1fdB", ret * 24.0f),
        formatRatio(rat), format("%.0fdB", flr * 80.0f - 80.0f),
        formatMsFromExp(atk, 0.1f, 1000.0f)
      ], [
        pal.accentGreen, pal.accentCyan, pal.accentOrange, pal.accentRed,
        pal.accentOrange
      ], pal);
      appendKnobRow(dl.knobs, row2, plug, [5u, 6u, 7u, 9u, 10u], [
        "Hold", "Release", "Lookahd", "SC HPF", "SC LPF"
      ], [0.1f, 0.25f, 0.0f, 0.0f, 1.0f], [
        format("%.0fms", hld * 500.0f), formatMsFromExp(rel, 5.0f, 400.0f),
        format("%.1fms", la * 10.0f), formatFreq(20.0f * powf(100.0f, hpf)),
        formatFreq(500.0f * powf(40.0f, lpf))
      ], [
        pal.accentOrange, pal.accentOrange, pal.accentCyan, pal.accentPurple,
        pal.accentPurple
      ], pal);
      break;
    }
  case BuiltinDeviceKind.TRIM: {
      static immutable string[4] CH_NAMES = ["Stereo", "Left", "Right", "Swap"];
      const int topH = dp(22);
      const int midH = dp(28);
      Rect topBar = Rect(inner.left, inner.top, inner.right, inner.top + topH);
      const int phW = dp(86);
      Rect chRc = Rect(topBar.left, topBar.top, topBar.right - phW - dp(6), topBar
          .bottom);
      Rect phRc = Rect(chRc.right + dp(6), topBar.top, topBar.right, topBar
          .bottom);

      const int chMode = cast(int)(readPlugParam(plug, 3, 0.0f) * 3.0f + 0.5f);
      const int cw = chRc.width / 4;
      foreach (ci; 0 .. 4) {
        const int cx = chRc.left + ci * cw;
        dl.pills ~= DevicePillSpec(Rect(cx + dp(1), chRc.top, cx + cw - dp(1),
            chRc.bottom), CH_NAMES[ci], chMode == ci, pal.accentCyan, 0, 3u,
            cast(float)ci / 3.0f, ci, true);
      }
      const bool invL = readPlugParam(plug, 1, 0.0f) >= 0.5f;
      const bool invR = readPlugParam(plug, 2, 0.0f) >= 0.5f;
      const int pw = phRc.width / 2;
      dl.pills ~= DevicePillSpec(Rect(phRc.left + dp(1), phRc.top,
          phRc.left + pw - dp(1), phRc.bottom), "Ø L", invL, pal.accentOrange,
          1, 1u, invL ? 0.0f : 1.0f, 0, true);
      dl.pills ~= DevicePillSpec(Rect(phRc.left + pw + dp(1), phRc.top,
          phRc.right - dp(1), phRc.bottom), "Ø R", invR, pal.accentOrange, 1,
          2u, invR ? 0.0f : 1.0f, 1, true);

      // Middle utility strip: Bass Mono toggle + DC HPF toggle + compact Gain/Width LCD
      Rect midBar = Rect(inner.left, topBar.bottom + dp(6), inner.right,
          topBar.bottom + dp(6) + midH);
      const bool bmOn = readPlugParam(plug, 5, 0.0f) >= 0.5f;
      const bool dcOn = readPlugParam(plug, 7, 0.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(midBar.left, midBar.top + dp(3),
          midBar.left + dp(78), midBar.bottom - dp(3)), "Bass Mono", bmOn,
          pal.accentGreen, 1, 5u, bmOn ? 0.0f : 1.0f, 2, true);
      dl.pills ~= DevicePillSpec(Rect(midBar.left + dp(82), midBar.top + dp(3),
          midBar.left + dp(146), midBar.bottom - dp(3)), "DC HPF", dcOn,
          pal.accentCyan, 1, 7u, dcOn ? 0.0f : 1.0f, 3, true);
      dl.canvasRc = Rect(midBar.left + dp(152), midBar.top, midBar.right, midBar
          .bottom);

      // Bottom studio knob strip: Gain (±36 dB), Width (0-400%), Bass Mono Hz
      dl.footerRc = Rect(inner.left, midBar.bottom + dp(6), inner.right, inner
          .bottom);
      const float g = readPlugParam(plug, 0, 0.5f);
      const float w = readPlugParam(plug, 4, 0.25f);
      const float bmHz = readPlugParam(plug, 6, 0.3f);
      appendKnobRow(dl.knobs, dl.footerRc, plug, [0u, 4u, 6u], [
        "Gain", "Width", "Bass Hz"
      ], [0.5f, 0.25f, 0.3f], [
        formatDb((g - 0.5f) * 72.0f), format("%.0f%%", w * 400.0f),
        formatFreq(50.0f * powf(10.0f, bmHz))
      ], [pal.accentOrange, pal.accentCyan, pal.accentGreen], pal);
      break;
    }
  case BuiltinDeviceKind.SPECTRA: {
      const int meterW = dp(136);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right - meterW - dp(6), inner
          .bottom);
      dl.auxRc = Rect(dl.canvasRc.right + dp(6), inner.top, inner.right, inner
          .bottom);
      const bool frozen = readPlugParam(plug, 0, 0.0f) >= 0.5f;
      const int btnY = dl.auxRc.bottom - dp(24);
      const int halfW = (dl.auxRc.width - dp(8)) / 2;
      dl.pills ~= DevicePillSpec(Rect(dl.auxRc.left + dp(3), btnY,
          dl.auxRc.left + dp(3) + halfW, dl.auxRc.bottom - dp(3)), "Freeze",
          frozen, pal.accentCyan, 1, 0u, frozen ? 0.0f : 1.0f, 0, true);
      dl.pills ~= DevicePillSpec(Rect(dl.auxRc.left + dp(5) + halfW, btnY,
          dl.auxRc.right - dp(3), dl.auxRc.bottom - dp(3)), "Reset", false,
          pal.accentOrange, 1, 1u, 1.0f, 1, true);
      break;
    }
  case BuiltinDeviceKind.CHROMA: {
      const int botH = dp(62);
      dl.canvasRc = Rect(inner.left, inner.top, inner.right, inner.bottom - botH - dp(
          5));
      dl.footerRc = Rect(inner.left, dl.canvasRc.bottom + dp(5), inner.right, inner
          .bottom);
      const float refN = readPlugParam(plug, 0, 0.5f);
      const float refHz = 415.0f + refN * 50.0f;
      Rect knobRc = Rect(dl.footerRc.left, dl.footerRc.top,
          dl.footerRc.left + dp(120), dl.footerRc.bottom);
      appendKnobRow(dl.knobs, knobRc, plug, [0u], ["Ref A4"], [0.5f],
          [format("%.1fHz", refHz)], [pal.accentCyan], pal);
      dl.pills ~= DevicePillSpec(Rect(knobRc.right + dp(8),
          dl.footerRc.top + dp(18), knobRc.right + dp(82), dl.footerRc.top + dp(40)),
          "440 Hz", (refHz >= 439.5f && refHz <= 440.5f), pal.accentGreen, 0, 0u, 0.5f,
          0, true);
      break;
    }
  case BuiltinDeviceKind.CHRONOCUT: {
      static immutable string[12] TIME_PRESETS = [
        "Bypass", "Half-Time", "1/2 Stut", "Reverse", "Tape Stop", "Scratch",
        "1/4 Time", "1/4 Stut", "1/8 Glitch", "Rev Half", "Fast Stop", "2x Fast"
      ];
      static immutable string[12] VOL_PRESETS = [
        "Flat", "Sidechain", "1/8 Gate", "1/16 Gate", "Sync Gate",
        "Half Swell",
        "1/8 Chop", "1/16 Chop", "Offbt Duck", "Triplet", "Fade Out", "Mute"
      ];
      const int topH = dp(20);
      const int padGridH = dp(48);
      const int botH = dp(60);

      // Top bar: Time/Vol curve view tabs (left) + 1 Bar / 2 Bars cycle sync (right)
      Rect topBar = Rect(inner.left, inner.top, inner.right, inner.top + topH);
      dl.pills ~= DevicePillSpec(Rect(topBar.left, topBar.top,
          topBar.left + dp(82), topBar.bottom), "Time Curve",
          ui.chronoCurveTab == 0, pal.accentCyan, 2, 0u, 0.0f, 0, true);
      dl.pills ~= DevicePillSpec(Rect(topBar.left + dp(86), topBar.top,
          topBar.left + dp(164), topBar.bottom), "Vol Curve",
          ui.chronoCurveTab == 1, pal.accentOrange, 2, 0u, 0.0f, 1, true);

      const bool twoBars = readPlugParam(plug, 4, 1.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(topBar.right - dp(112), topBar.top,
          topBar.right - dp(58), topBar.bottom), "1 Bar", !twoBars,
          pal.accentGreen, 0, 4u, 0.0f, 0, true);
      dl.pills ~= DevicePillSpec(Rect(topBar.right - dp(54), topBar.top,
          topBar.right, topBar.bottom), "2 Bars", twoBars, pal.accentGreen, 0, 4u,
          1.0f, 1, true);

      // Interactive 2-bar breakpoint curve editor canvas
      dl.canvasRc = Rect(inner.left, topBar.bottom + dp(5), inner.right,
          inner.bottom - padGridH - botH - dp(10));

      // 12-slot preset trigger pad grid (2 rows x 6 cols)
      dl.auxRc = Rect(inner.left, dl.canvasRc.bottom + dp(5), inner.right,
          dl.canvasRc.bottom + dp(5) + padGridH);
      const bool isVol = (ui.chronoCurveTab == 1);
      const uint slotPid = isVol ? 1u : 0u;
      const int activeSlot = cast(int)(readPlugParam(plug, slotPid, 0.0f) * 11.0f + 0.5f);
      const int padW = dl.auxRc.width / 6;
      const int padH = dl.auxRc.height / 2;
      foreach (si; 0 .. 12) {
        const int col = si % 6;
        const int row = si / 6;
        const int px0 = dl.auxRc.left + col * padW + dp(1);
        const int py0 = dl.auxRc.top + row * padH + dp(1);
        const int px1 = (col == 5) ? (dl.auxRc.right - dp(1)) : (px0 + padW - dp(
            2));
        const int py1 = py0 + padH - dp(2);
        const string lbl = isVol ? VOL_PRESETS[si] : TIME_PRESETS[si];
        dl.pills ~= DevicePillSpec(Rect(px0, py0, px1, py1), lbl,
            activeSlot == si, isVol ? pal.accentOrange : pal.accentCyan, 0,
            slotPid, cast(float)si / 11.0f, si, true);
      }

      // Bottom Mix / Smoothing controls
      dl.footerRc = Rect(inner.left, dl.auxRc.bottom + dp(5), inner.right, inner
          .bottom);
      const float tMix = readPlugParam(plug, 2, 1.0f);
      const float vMix = readPlugParam(plug, 3, 1.0f);
      const float sm = readPlugParam(plug, 5, 0.2f);
      const float dw = readPlugParam(plug, 6, 1.0f);
      appendKnobRow(dl.knobs, dl.footerRc, plug, [2u, 3u, 5u, 6u], [
        "Time Mix", "Vol Mix", "Smooth", "Dry/Wet"
      ], [1.0f, 1.0f, 0.2f, 1.0f], [
        formatPercent(tMix), formatPercent(vMix),
        format("%.1fms", 0.5f + sm * 19.5f), formatPercent(dw)
      ], [pal.accentCyan, pal.accentOrange, pal.accentPurple, pal.accentGreen], pal);
      break;
    }
  case BuiltinDeviceKind.AETHERVERB: {
      static immutable string[4] AV_MODES = [
        "Serial", "Parallel", "Algo", "Conv"
      ];
      static immutable string[8] PD_DIVS = [
        "1/64", "1/32", "1/32D", "1/16", "1/16D", "1/8", "1/8D", "1/4"
      ];
      const int topH = dp(20);
      const int botH = dp(116);
      const int auxW = dp(82);

      // Top bar: Routing mode selector (left) + Freeze / Shimmer ±12st / PD Sync toggles (right)
      Rect topBar = Rect(inner.left, inner.top, inner.right, inner.top + topH);
      const int modeAreaW = dp(216);
      const int curMode = cast(int)(readPlugParam(plug, 0, 0.0f) * 3.0f + 0.5f);
      const int mw = modeAreaW / 4;
      foreach (mi; 0 .. 4) {
        const int mx = topBar.left + mi * mw;
        dl.pills ~= DevicePillSpec(Rect(mx + dp(1), topBar.top, mx + mw - dp(1),
            topBar.bottom), AV_MODES[mi], curMode == mi, pal.accentPurple, 0,
            0u, cast(float)mi / 3.0f, mi, true);
      }

      const bool freezeOn = readPlugParam(plug, 6, 0.0f) >= 0.5f;
      const bool shimUp = readPlugParam(plug, 5, 1.0f) >= 0.5f;
      const bool pdSync = readPlugParam(plug, 8, 0.0f) >= 0.5f;
      const int rRight = topBar.right;
      dl.pills ~= DevicePillSpec(Rect(rRight - dp(188), topBar.top,
          rRight - dp(128), topBar.bottom), "Freeze", freezeOn, pal.accentCyan,
          1, 6u, freezeOn ? 0.0f : 1.0f, 0, true);
      dl.pills ~= DevicePillSpec(Rect(rRight - dp(124), topBar.top,
          rRight - dp(64), topBar.bottom), shimUp ? "+12 st" : "-12 st", shimUp,
          pal.accentOrange, 1, 5u, shimUp ? 0.0f : 1.0f, 1, true);
      dl.pills ~= DevicePillSpec(Rect(rRight - dp(60), topBar.top, rRight,
          topBar.bottom), "PD Sync", pdSync, pal.accentGreen, 1, 8u, pdSync ? 0.0f : 1.0f,
          2, true);

      // Middle: Reverb decay/shimmer canvas (left) + IR/FDN blend vertical fader & ducking card (right)
      Rect midRc = Rect(inner.left, topBar.bottom + dp(5), inner.right, inner
          .bottom - botH - dp(5));
      dl.canvasRc = Rect(midRc.left, midRc.top, midRc.right - auxW - dp(6), midRc
          .bottom);
      dl.auxRc = Rect(dl.canvasRc.right + dp(6), midRc.top, midRc.right, midRc
          .bottom);

      Rect blendFaderRc = Rect(dl.auxRc.left + dp(10), dl.auxRc.top + dp(18),
          dl.auxRc.left + dp(32), dl.auxRc.bottom - dp(16));
      dl.sliders ~= DeviceSliderSpec(blendFaderRc, 1u, "IR/FDN", 0.5f, pal
          .accentPurple);

      // Bottom: 2 rows of knobs (Row 1: Decay, Damping, Shimmer, Mod; Row 2: Pre-Delay, Ducking, Mix)
      dl.footerRc = Rect(inner.left, midRc.bottom + dp(5), inner.right, inner
          .bottom);
      const int rowH = dl.footerRc.height / 2;
      Rect row1 = Rect(dl.footerRc.left, dl.footerRc.top, dl.footerRc.right,
          dl.footerRc.top + rowH);
      Rect row2 = Rect(dl.footerRc.left, dl.footerRc.top + rowH,
          dl.footerRc.right, dl.footerRc.bottom);

      const float dec = readPlugParam(plug, 2, 0.7f);
      const float dmp = readPlugParam(plug, 3, 0.3f);
      const float shm = readPlugParam(plug, 4, 0.0f);
      const float mod = readPlugParam(plug, 9, 0.25f);
      const float pd = readPlugParam(plug, 7, 0.05f);
      const float dck = readPlugParam(plug, 10, 0.0f);
      const float mix = readPlugParam(plug, 11, 0.4f);

      int pdIdx = cast(int)(pd * 7.0f + 0.5f);
      if (pdIdx < 0)
        pdIdx = 0;
      if (pdIdx > 7)
        pdIdx = 7;
      const string pdStr = pdSync ? PD_DIVS[pdIdx] : format("%.0fms", pd * 250.0f);

      appendKnobRow(dl.knobs, row1, plug, [2u, 3u, 4u, 9u], [
        "Decay", "Damping", "Shimmer", "Mod"
      ], [0.7f, 0.3f, 0.0f, 0.25f], [
        formatPercent(dec), formatPercent(dmp), formatPercent(shm),
        formatPercent(mod)
      ], [pal.accentPurple, pal.accentCyan, pal.accentOrange, pal.accentGreen], pal);
      appendKnobRow(dl.knobs, row2, plug, [7u, 10u, 11u], [
        "Pre-Dly", "Ducking", "Mix"
      ], [0.05f, 0.0f, 0.4f], [pdStr, formatPercent(dck), formatPercent(mix)],
        [pal.accentCyan, pal.accentOrange, pal.accentGreen], pal);
      break;
    }
  case BuiltinDeviceKind.KASSET: {
      static immutable string[3] KS_MODES = ["Dual", "Ping-Pong", "M-S"];
      static immutable string[16] KS_DIVS = [
        "1/32T", "1/32", "1/16T", "1/32D", "1/16", "1/8T", "1/16D", "1/8",
        "1/4T", "1/8D", "1/4", "1/2T", "1/4D", "1/2", "3/4", "1 Bar"
      ];
      const int topH = dp(20);
      const int botH = dp(116);

      // Top bar: Routing selector (Dual / Ping-Pong / M-S) + Tempo Sync toggle
      Rect topBar = Rect(inner.left, inner.top, inner.right, inner.top + topH);
      const int curMode = cast(int)(readPlugParam(plug, 0, 0.0f) * 2.0f + 0.5f);
      const int modeAreaW = dp(216);
      const int mw = modeAreaW / 3;
      foreach (mi; 0 .. 3) {
        const int mx = topBar.left + mi * mw;
        dl.pills ~= DevicePillSpec(Rect(mx + dp(1), topBar.top, mx + mw - dp(1),
            topBar.bottom), KS_MODES[mi], curMode == mi, pal.accentOrange, 0,
            0u, cast(float)mi / 2.0f, mi, true);
      }
      const bool syncOn = readPlugParam(plug, 1, 1.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(topBar.right - dp(72), topBar.top,
          topBar.right, topBar.bottom), "Sync", syncOn, pal.accentGreen, 1, 1u,
          syncOn ? 0.0f : 1.0f, 0, true);

      // Middle: Tape deck aesthetic window
      dl.canvasRc = Rect(inner.left, topBar.bottom + dp(5), inner.right,
          inner.bottom - botH - dp(5));

      // Bottom: 2 rows of 6 knobs
      dl.footerRc = Rect(inner.left, dl.canvasRc.bottom + dp(5), inner.right, inner
          .bottom);
      const int rowH = dl.footerRc.height / 2;
      Rect row1 = Rect(dl.footerRc.left, dl.footerRc.top, dl.footerRc.right,
          dl.footerRc.top + rowH);
      Rect row2 = Rect(dl.footerRc.left, dl.footerRc.top + rowH,
          dl.footerRc.right, dl.footerRc.bottom);

      const float tL = readPlugParam(plug, 2, 10.0f / 15.0f);
      const float tR = readPlugParam(plug, 3, 10.0f / 15.0f);
      const float fb = readPlugParam(plug, 4, 0.45f);
      const float sat = readPlugParam(plug, 5, 0.3f);
      const float wow = readPlugParam(plug, 6, 0.2f);
      const float flt = readPlugParam(plug, 7, 0.15f);
      const float dif = readPlugParam(plug, 8, 0.2f);
      const float hp = readPlugParam(plug, 9, 0.15f);
      const float lp = readPlugParam(plug, 10, 0.75f);
      const float res = readPlugParam(plug, 11, 0.1f);
      const float dck = readPlugParam(plug, 12, 0.0f);
      const float mix = readPlugParam(plug, 13, 0.35f);

      int idxL = cast(int)(tL * 15.0f + 0.5f);
      int idxR = cast(int)(tR * 15.0f + 0.5f);
      if (idxL < 0)
        idxL = 0;
      if (idxL > 15)
        idxL = 15;
      if (idxR < 0)
        idxR = 0;
      if (idxR > 15)
        idxR = 15;
      const string strL = syncOn ? KS_DIVS[idxL] : format("%.0fms", powf(2000.0f, tL));
      const string strR = syncOn ? KS_DIVS[idxR] : format("%.0fms", powf(2000.0f, tR));

      appendKnobRow(dl.knobs, row1, plug, [2u, 3u, 4u, 5u, 6u, 7u], [
        "Time L", "Time R", "Feedbk", "Tape Sat", "Wow", "Flutter"
      ], [10.0f / 15.0f, 10.0f / 15.0f, 0.45f, 0.3f, 0.2f, 0.15f], [
        strL, strR, formatPercent(fb * 0.95f), formatPercent(sat),
        formatPercent(wow), formatPercent(flt)
      ], [
        pal.accentOrange, pal.accentOrange, pal.accentRed, pal.accentOrange,
        pal.accentCyan, pal.accentCyan
      ], pal);
      appendKnobRow(dl.knobs, row2, plug, [8u, 9u, 10u, 11u, 12u, 13u],
          ["Diffuse", "HP Freq", "LP Freq", "Reso", "Ducking", "Mix"], [
            0.2f, 0.15f, 0.75f, 0.1f, 0.0f, 0.35f
      ], [
            formatPercent(dif), formatFreq(20.0f * powf(100.0f, hp)),
            formatFreq(1000.0f * powf(20.0f, lp)), formatPercent(res),
            formatPercent(dck), formatPercent(mix)
      ], [
            pal.accentPurple, pal.accentCyan, pal.accentCyan, pal.accentOrange,
            pal.accentOrange, pal.accentGreen
      ], pal);
      break;
    }
  case BuiltinDeviceKind.DRIFTSHIFT: {
      static immutable string[3] DS_MODES = ["Pitch", "Freq", "Ring"];
      const int topH = dp(20);
      const int botH = dp(66);

      // Top bar: Mode tabs (Pitch / Freq / Ring) + MIDI Track toggle
      Rect topBar = Rect(inner.left, inner.top, inner.right, inner.top + topH);
      const int curMode = cast(int)(readPlugParam(plug, 0, 0.0f) * 2.0f + 0.5f);
      const int modeAreaW = dp(210);
      const int mw = modeAreaW / 3;
      foreach (mi; 0 .. 3) {
        const int mx = topBar.left + mi * mw;
        dl.pills ~= DevicePillSpec(Rect(mx + dp(1), topBar.top, mx + mw - dp(1),
            topBar.bottom), DS_MODES[mi], curMode == mi, pal.accentCyan, 0, 0u,
            cast(float)mi / 2.0f, mi, true);
      }
      const bool midiTrk = readPlugParam(plug, 5, 0.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(topBar.right - dp(86), topBar.top,
          topBar.right, topBar.bottom), "MIDI Track", midiTrk,
          pal.accentOrange, 1, 5u, midiTrk ? 0.0f : 1.0f, 0, true);

      // Middle: Large Semitone / Hz LCD readout canvas
      dl.canvasRc = Rect(inner.left, topBar.bottom + dp(5), inner.right,
          inner.bottom - botH - dp(5));

      // Bottom: 6 knobs (Semitones, Fine, Formant, Freq Hz, Feedback, Mix)
      dl.footerRc = Rect(inner.left, dl.canvasRc.bottom + dp(5), inner.right, inner
          .bottom);
      const float stN = readPlugParam(plug, 1, 0.5f);
      const float fnN = readPlugParam(plug, 2, 0.5f);
      const float fmN = readPlugParam(plug, 3, 0.0f);
      const float fqN = readPlugParam(plug, 4, 0.5f);
      const float fbN = readPlugParam(plug, 6, 0.0f);
      const float mxN = readPlugParam(plug, 7, 1.0f);

      const float stVal = (stN - 0.5f) * 48.0f;
      const float ctVal = (fnN - 0.5f) * 200.0f;
      const float fqVal = (curMode == 2) ? (fqN * 2000.0f) : ((fqN - 0.5f) * 2000.0f);
      const string fqStr = (curMode == 2) ? format("%.0fHz", fqVal) : format("%+.0fHz",
          fqVal);

      appendKnobRow(dl.knobs, dl.footerRc, plug, [1u, 2u, 3u, 4u, 6u, 7u],
          ["Semi", "Fine", "Formant", "Freq Hz", "Feedbk", "Mix"], [
            0.5f, 0.5f, 0.0f, 0.5f, 0.0f, 1.0f
      ], [
            format("%+.1fst", stVal), format("%+.0fct", ctVal),
            formatPercent(fmN),
            fqStr, formatPercent(fbN * 0.85f), formatPercent(mxN)
      ], [
            pal.accentCyan, pal.accentCyan, pal.accentPurple, pal.accentOrange,
            pal.accentRed, pal.accentGreen
      ], pal);
      break;
    }
  case BuiltinDeviceKind.PRISM_WT: {
      static immutable string[6] PW_BANKS = [
        "Basic", "Analog", "Digital", "Vocal", "FM", "Custom"
      ];
      static immutable string[6] PW_WARPS = [
        "None", "Sync", "Fold", "Bend", "PWM", "FM"
      ];
      static immutable string[4] PW_UNI_MODES = [
        "Classic", "Shimmer", "Noise", "Phase"
      ];
      static immutable string[3] PW_ROUTES = ["Serial", "Parallel", "Split"];
      static immutable string[5] PW_FTYPES = [
        "LP12", "LP24", "HP12", "BP12", "Notch"
      ];

      const int gap = dp(6);
      const int topOscH = dp(164);
      const int midRowH = dp(122);
      const int modBarH = dp(32);

      // Top Row: Osc A (left half) + Osc B (right half)
      Rect topRow = Rect(inner.left, inner.top, inner.right, inner.top + topOscH);
      const int halfW = (topRow.width - gap) / 2;
      Rect[2] oscCards = [
        Rect(topRow.left, topRow.top, topRow.left + halfW, topRow.bottom),
        Rect(topRow.left + halfW + gap, topRow.top, topRow.right, topRow.bottom)
      ];
      foreach (oi; 0 .. 2) {
        const uint base = oi == 0 ? 0u : 9u;
        const uint accent = oi == 0 ? pal.accentCyan : pal.accentOrange;
        Rect oc = oscCards[oi];
        const int curBank = cast(int)(readPlugParam(plug, base + 0u, 0.0f) * 5.0f + 0.5f);
        const int bankW = (oc.width - dp(8)) / 6;
        foreach (bi; 0 .. 6) {
          const int bx = oc.left + dp(4) + bi * bankW;
          dl.pills ~= DevicePillSpec(Rect(bx + dp(1), oc.top + dp(16),
              bx + bankW - dp(1), oc.top + dp(32)), PW_BANKS[bi], curBank == bi,
              accent, 0, base + 0u, cast(float)bi / 5.0f, bi, true);
        }
        dl.prismOscCanvasRcs[oi] = Rect(oc.left + dp(6), oc.top + dp(35),
            oc.right - dp(6), oc.bottom - dp(56));
        Rect knobArea = Rect(oc.left + dp(4), oc.bottom - dp(54),
            oc.right - dp(4), oc.bottom - dp(2));
        const float pos = readPlugParam(plug, base + 1u, 0.0f);
        const float wmN = readPlugParam(plug, base + 2u, 0.0f);
        const int wmIdx = cast(int)(wmN * 5.0f + 0.5f);
        const float wAmt = readPlugParam(plug, base + 3u, 0.0f);
        const float lvl = readPlugParam(plug, base + 7u, oi == 0 ? 0.8f : 0.0f);
        appendKnobRow(dl.knobs, knobArea, plug, [
          base + 1u, base + 2u, base + 3u, base + 7u
        ], ["Morph", "Warp", "W.Amt", "Level"], [
          0.0f, 0.0f, 0.0f, oi == 0 ? 0.8f : 0.0f
        ], [
          formatPercent(pos), PW_WARPS[wmIdx < 6 ? wmIdx : 0],
          formatPercent(wAmt), formatPercent(lvl)
        ], [accent, pal.accentPurple, pal.accentPurple, pal.accentGreen], pal);
      }

      // Middle Row: Left = Dual ZDF Filter A/B, Right = 3 ADSR Envelopes + Unison bar
      Rect midRow = Rect(inner.left, topRow.bottom + gap, inner.right,
          topRow.bottom + gap + midRowH);
      const int filtW = (midRow.width * 52) / 100;
      dl.canvasRc = Rect(midRow.left, midRow.top, midRow.left + filtW, midRow
          .bottom);
      dl.auxRc = Rect(dl.canvasRc.right + gap, midRow.top, midRow.right, midRow
          .bottom);

      // Dual ZDF Filter routing pills + Filter 1 & 2 knobs
      const int curRoute = cast(int)(readPlugParam(plug, 35u, 0.0f) * 2.0f + 0.5f);
      const int rPillW = dp(56);
      foreach (ri; 0 .. 3) {
        const int rx = dl.canvasRc.right - dp(4) - (3 - ri) * (rPillW + dp(2));
        dl.pills ~= DevicePillSpec(Rect(rx, dl.canvasRc.top + dp(3), rx + rPillW,
            dl.canvasRc.top + dp(19)), PW_ROUTES[ri], curRoute == ri,
            pal.accentGreen, 0, 35u, cast(float)ri / 2.0f, ri, true);
      }
      const int f1Type = cast(int)(readPlugParam(plug, 27u, 0.25f) * 4.0f + 0.5f);
      const int f2Type = cast(int)(readPlugParam(plug, 31u, 0.0f) * 4.0f + 0.5f);
      const float f1Cut = readPlugParam(plug, 28u, 0.85f);
      const float f1Res = readPlugParam(plug, 29u, 0.15f);
      const float f1Drv = readPlugParam(plug, 30u, 0.0f);
      const float f2Cut = readPlugParam(plug, 32u, 1.0f);
      const float f2Res = readPlugParam(plug, 33u, 0.0f);
      const float f2Drv = readPlugParam(plug, 34u, 0.0f);
      Rect fRow1 = Rect(dl.canvasRc.left + dp(4), dl.canvasRc.top + dp(22),
          dl.canvasRc.right - dp(4), dl.canvasRc.top + dp(70));
      Rect fRow2 = Rect(dl.canvasRc.left + dp(4), dl.canvasRc.top + dp(71),
          dl.canvasRc.right - dp(4), dl.canvasRc.bottom - dp(2));
      appendKnobRow(dl.knobs, fRow1, plug, [27u, 28u, 29u, 30u], [
        "F1 Typ", "F1 Cut", "F1 Res", "F1 Drv"
      ], [0.25f, 0.85f, 0.15f, 0.0f], [
        PW_FTYPES[f1Type < 5 ? f1Type : 0],
        formatFreq(20.0f * powf(1000.0f, f1Cut)), formatPercent(f1Res),
        formatPercent(f1Drv)
      ], [pal.accentCyan, pal.accentCyan, pal.accentOrange, pal.accentRed], pal);
      appendKnobRow(dl.knobs, fRow2, plug, [31u, 32u, 33u, 34u], [
        "F2 Typ", "F2 Cut", "F2 Res", "F2 Drv"
      ], [0.0f, 1.0f, 0.0f, 0.0f], [
        PW_FTYPES[f2Type < 5 ? f2Type : 0],
        formatFreq(20.0f * powf(1000.0f, f2Cut)), formatPercent(f2Res),
        formatPercent(f2Drv)
      ], [pal.accentPurple, pal.accentPurple, pal.accentOrange, pal.accentRed], pal);

      // Right card: 3 ADSR mini-envelopes + tab pills + A/D/S/R knobs for selected env
      const int eSel = (ui.prismEnvTab >= 0 && ui.prismEnvTab < 3) ? ui
        .prismEnvTab : 0;
      const int eTabW = (dl.auxRc.width - dp(12)) / 3;
      foreach (ei; 0 .. 3) {
        const int ex = dl.auxRc.left + dp(6) + ei * eTabW;
        dl.pills ~= DevicePillSpec(Rect(ex + dp(1), dl.auxRc.top + dp(4),
            ex + eTabW - dp(1), dl.auxRc.top + dp(20)), format("Env %d",
            ei + 1),
            eSel == ei, ei == 0 ? pal.accentGreen : (ei == 1 ? pal.accentCyan
              : pal.accentPurple), 2, 0u, 0.0f, ei, true);
        dl.prismEnvCurveRcs[ei] = Rect(ex + dp(2), dl.auxRc.top + dp(23),
            ex + eTabW - dp(2), dl.auxRc.top + dp(62));
      }
      const uint eBase = cast(uint)(36 + eSel * 4);
      const float ea = readPlugParam(plug, eBase + 0u, 0.02f);
      const float ed = readPlugParam(plug, eBase + 1u, 0.25f);
      const float es = readPlugParam(plug, eBase + 2u, 0.8f);
      const float er = readPlugParam(plug, eBase + 3u, 0.25f);
      Rect eKnobRc = Rect(dl.auxRc.left + dp(4), dl.auxRc.top + dp(65),
          dl.auxRc.right - dp(4), dl.auxRc.bottom - dp(2));
      appendKnobRow(dl.knobs, eKnobRc, plug, [
        eBase + 0u, eBase + 1u, eBase + 2u, eBase + 3u
      ], ["Attack", "Decay", "Sustain", "Release"], [0.02f, 0.25f, 0.8f,
        0.25f], [
        formatPercent(ea), formatPercent(ed), formatPercent(es), formatPercent(er)
      ], [pal.accentGreen, pal.accentCyan, pal.accentOrange, pal.accentPurple], pal);

      // Bottom: Unison bar + Sub/Noise/Master knobs + 8-slot Mod Matrix summary bar
      dl.prismModMatrixRc = Rect(inner.left, inner.bottom - modBarH, inner.right, inner
          .bottom);
      dl.footerRc = Rect(inner.left, midRow.bottom + gap, inner.right,
          dl.prismModMatrixRc.top - gap);
      const float uV = readPlugParam(plug, 23u, 0.0f);
      const float uM = readPlugParam(plug, 24u, 0.0f);
      const float uD = readPlugParam(plug, 25u, 0.25f);
      const float uS = readPlugParam(plug, 26u, 0.5f);
      const float subL = readPlugParam(plug, 20u, 0.0f);
      const float noiL = readPlugParam(plug, 22u, 0.0f);
      const float vol = readPlugParam(plug, 78u, 0.75f);
      const int uVoices = 1 + cast(int)(uV * 7.0f + 0.5f);
      const int uModeIdx = cast(int)(uM * 3.0f + 0.5f);
      appendKnobRow(dl.knobs, dl.footerRc, plug, [
        23u, 24u, 25u, 26u, 20u, 22u, 78u
      ], ["Voices", "U.Mode", "Detune", "Spread", "Sub", "Noise", "Volume"],
        [0.0f, 0.0f, 0.25f, 0.5f, 0.0f, 0.0f, 0.75f], [
          format("%dv", uVoices), PW_UNI_MODES[uModeIdx < 4 ? uModeIdx : 0],
          formatPercent(uD), formatPercent(uS), formatPercent(subL),
          formatPercent(noiL), formatPercent(vol)
      ], [
          pal.accentCyan, pal.accentPurple, pal.accentOrange, pal.accentCyan,
          pal.accentGreen, pal.accentOrange, pal.accentGreen
      ], pal);
      break;
    }
  case BuiltinDeviceKind.NEBULA: {
      static immutable string[3] NB_MODES = ["Classic", "Loop", "Cloud"];
      static immutable string[4] NB_WINS = ["Hann", "Tukey", "Tri", "Perc"];
      const int topH = dp(20);
      const int botH = dp(116);

      // Top bar: Mode tabs (Classic / Loop / Cloud), Window shape pills, Live Capture arm button
      Rect topBar = Rect(inner.left, inner.top, inner.right, inner.top + topH);
      const int curMode = cast(int)(readPlugParam(plug, 0u, 0.0f) * 2.0f + 0.5f);
      const int mw = dp(56);
      foreach (mi; 0 .. 3) {
        const int mx = topBar.left + mi * (mw + dp(2));
        dl.pills ~= DevicePillSpec(Rect(mx, topBar.top, mx + mw, topBar.bottom),
            NB_MODES[mi], curMode == mi, pal.accentCyan, 0, 0u, cast(float)mi / 2.0f,
            mi, true);
      }
      const int curWin = cast(int)(readPlugParam(plug, 7u, 0.0f) * 3.0f + 0.5f);
      const int ww = dp(44);
      const int winStart = topBar.left + dp(180);
      foreach (wi; 0 .. 4) {
        const int wx = winStart + wi * (ww + dp(2));
        dl.pills ~= DevicePillSpec(Rect(wx, topBar.top, wx + ww, topBar.bottom),
            NB_WINS[wi], curWin == wi, pal.accentPurple, 0, 7u, cast(float)wi / 3.0f,
            wi, true);
      }
      const bool liveCap = readPlugParam(plug, 9u, 0.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(topBar.right - dp(76), topBar.top,
          topBar.right, topBar.bottom), "Live Cap", liveCap, pal.accentRed, 1,
          9u, liveCap ? 0.0f : 1.0f, 0, true);

      // Center: Sample waveform + Grain Position & Spray overlay canvas
      dl.canvasRc = Rect(inner.left, topBar.bottom + dp(5), inner.right,
          inner.bottom - botH - dp(5));

      // Bottom: 2 rows of 6 knobs
      dl.footerRc = Rect(inner.left, dl.canvasRc.bottom + dp(5), inner.right, inner
          .bottom);
      const int rowH = dl.footerRc.height / 2;
      Rect row1 = Rect(dl.footerRc.left, dl.footerRc.top, dl.footerRc.right,
          dl.footerRc.top + rowH);
      Rect row2 = Rect(dl.footerRc.left, dl.footerRc.top + rowH,
          dl.footerRc.right, dl.footerRc.bottom);

      const float pos = readPlugParam(plug, 1u, 0.25f);
      const float spr = readPlugParam(plug, 2u, 0.1f);
      const float gsz = readPlugParam(plug, 3u, 0.35f);
      const float den = readPlugParam(plug, 4u, 0.45f);
      const float pit = readPlugParam(plug, 5u, 0.5f);
      const float pRnd = readPlugParam(plug, 6u, 0.0f);
      const float pan = readPlugParam(plug, 8u, 0.5f);
      const float cut = readPlugParam(plug, 14u, 0.9f);
      const float res = readPlugParam(plug, 15u, 0.1f);
      const float atk = readPlugParam(plug, 10u, 0.1f);
      const float rel = readPlugParam(plug, 13u, 0.35f);
      const float vol = readPlugParam(plug, 17u, 0.8f);

      appendKnobRow(dl.knobs, row1, plug, [1u, 2u, 3u, 4u, 5u, 6u], [
        "Pos", "Spray", "Size", "Density", "Pitch", "P.Rand"
      ], [0.25f, 0.1f, 0.35f, 0.45f, 0.5f, 0.0f], [
        formatPercent(pos), formatPercent(spr),
        format("%.0fms", 10.0f + gsz * 490.0f), format("%.1fHz",
            1.0f + den * 59.0f), format("%+.1fst", (pit - 0.5f) * 48.0f),
        formatPercent(pRnd)
      ], [
        pal.accentCyan, pal.accentPurple, pal.accentOrange, pal.accentGreen,
        pal.accentCyan, pal.accentPurple
      ], pal);
      appendKnobRow(dl.knobs, row2, plug, [8u, 14u, 15u, 10u, 13u, 17u],
          ["PanSprd", "Cutoff", "Reso", "Attack", "Release", "Volume"], [
            0.5f, 0.9f, 0.1f, 0.1f, 0.35f, 0.8f
      ], [
            formatPercent(pan), formatFreq(20.0f * powf(1000.0f, cut)),
            formatPercent(res), formatPercent(atk), formatPercent(rel),
            formatPercent(vol)
      ], [
            pal.accentCyan, pal.accentOrange, pal.accentRed, pal.accentGreen,
            pal.accentGreen, pal.accentGreen
      ], pal);
      break;
    }
  case BuiltinDeviceKind.RESONA: {
      static immutable string[4] RS_EXCITERS = [
        "Mallet", "Pick", "Noise", "Bow"
      ];
      static immutable string[4] RS_MATS = ["Harm", "Marimba", "Bell", "Plate"];
      const int topH = dp(20);
      const int botH = dp(116);

      // Top bar: Resonator mode (String / 16-Mode), Exciter (Mallet/Pick/Noise/Bow), Material
      Rect topBar = Rect(inner.left, inner.top, inner.right, inner.top + topH);
      const bool isModal = readPlugParam(plug, 0u, 0.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(topBar.left, topBar.top,
          topBar.left + dp(52), topBar.bottom), "String", !isModal,
          pal.accentCyan, 0, 0u, 0.0f, 0, true);
      dl.pills ~= DevicePillSpec(Rect(topBar.left + dp(54), topBar.top,
          topBar.left + dp(112), topBar.bottom), "16-Mode", isModal,
          pal.accentOrange, 0, 0u, 1.0f, 1, true);

      const int curExc = cast(int)(readPlugParam(plug, 1u, 0.0f) * 3.0f + 0.5f);
      const int ew = dp(46);
      const int excStart = topBar.left + dp(122);
      foreach (ei; 0 .. 4) {
        const int ex = excStart + ei * (ew + dp(2));
        dl.pills ~= DevicePillSpec(Rect(ex, topBar.top, ex + ew, topBar.bottom),
            RS_EXCITERS[ei], curExc == ei, pal.accentGreen, 0, 1u, cast(float)ei / 3.0f,
            ei, true);
      }

      const int curMat = cast(int)(readPlugParam(plug, 9u, 0.0f) * 3.0f + 0.5f);
      const int mw = dp(48);
      const int matStart = topBar.right - 4 * (mw + dp(2)) + dp(2);
      foreach (mi; 0 .. 4) {
        const int mx = matStart + mi * (mw + dp(2));
        dl.pills ~= DevicePillSpec(Rect(mx, topBar.top, mx + mw, topBar.bottom),
            RS_MATS[mi], curMat == mi, pal.accentPurple, 0, 9u, cast(float)mi / 3.0f,
            mi, true);
      }

      // Center: 16-mode modal partial bargraph / string waveguide display
      dl.canvasRc = Rect(inner.left, topBar.bottom + dp(5), inner.right,
          inner.bottom - botH - dp(5));

      // Bottom: 2 rows of 6 knobs
      dl.footerRc = Rect(inner.left, dl.canvasRc.bottom + dp(5), inner.right, inner
          .bottom);
      const int rowH = dl.footerRc.height / 2;
      Rect row1 = Rect(dl.footerRc.left, dl.footerRc.top, dl.footerRc.right,
          dl.footerRc.top + rowH);
      Rect row2 = Rect(dl.footerRc.left, dl.footerRc.top + rowH,
          dl.footerRc.right, dl.footerRc.bottom);

      const float eLvl = readPlugParam(plug, 2u, 0.8f);
      const float hard = readPlugParam(plug, 3u, 0.5f);
      const float eTm = readPlugParam(plug, 4u, 0.25f);
      const float dmp = readPlugParam(plug, 5u, 0.3f);
      const float brt = readPlugParam(plug, 6u, 0.7f);
      const float dec = readPlugParam(plug, 7u, 0.65f);
      const float rel = readPlugParam(plug, 8u, 0.35f);
      const float inh = readPlugParam(plug, 10u, 0.0f);
      const float spr = readPlugParam(plug, 11u, 0.5f);
      const float wid = readPlugParam(plug, 12u, 0.4f);
      const float tun = readPlugParam(plug, 13u, 0.5f);
      const float vol = readPlugParam(plug, 14u, 0.8f);

      appendKnobRow(dl.knobs, row1, plug, [2u, 3u, 4u, 5u, 6u, 7u], [
        "Exc Lvl", "Hardns", "Exc Tm", "Damping", "Bright", "Decay"
      ], [0.8f, 0.5f, 0.25f, 0.3f, 0.7f, 0.65f], [
        formatPercent(eLvl), formatPercent(hard), formatPercent(eTm),
        formatPercent(dmp), formatPercent(brt), formatPercent(dec)
      ], [
        pal.accentGreen, pal.accentOrange, pal.accentCyan, pal.accentCyan,
        pal.accentOrange, pal.accentPurple
      ], pal);
      appendKnobRow(dl.knobs, row2, plug, [8u, 10u, 11u, 12u, 13u, 14u],
          ["Release", "Inharm", "Spread", "Width", "Tune", "Volume"], [
            0.35f, 0.0f, 0.5f, 0.4f, 0.5f, 0.8f
      ], [
            formatPercent(rel), formatPercent(inh), formatPercent(spr),
            formatPercent(wid), format("%+.0fct", (tun - 0.5f) * 200.0f),
            formatPercent(vol)
      ], [
            pal.accentPurple, pal.accentRed, pal.accentOrange, pal.accentCyan,
            pal.accentCyan, pal.accentGreen
      ], pal);
      break;
    }
  case BuiltinDeviceKind.HARMONIA: {
      const int topH = dp(20);
      const int botH = dp(116);

      // Top bar: Resynthesize action button (actionKind 4 -> onLoadSample)
      Rect topBar = Rect(inner.left, inner.top, inner.right, inner.top + topH);
      dl.pills ~= DevicePillSpec(Rect(topBar.right - dp(98), topBar.top,
          topBar.right, topBar.bottom), "Resynthesize", true, pal.accentOrange,
          4, 0u, 0.0f, 0, true);

      // Center: 128-partial harmonic spectrum bargraph + Spectral Filter curve overlay
      dl.canvasRc = Rect(inner.left, topBar.bottom + dp(5), inner.right,
          inner.bottom - botH - dp(5));

      // Bottom: 2 rows of 7 knobs
      dl.footerRc = Rect(inner.left, dl.canvasRc.bottom + dp(5), inner.right, inner
          .bottom);
      const int rowH = dl.footerRc.height / 2;
      Rect row1 = Rect(dl.footerRc.left, dl.footerRc.top, dl.footerRc.right,
          dl.footerRc.top + rowH);
      Rect row2 = Rect(dl.footerRc.left, dl.footerRc.top + rowH,
          dl.footerRc.right, dl.footerRc.bottom);

      const float cut = readPlugParam(plug, 0u, 0.75f);
      const float res = readPlugParam(plug, 1u, 0.15f);
      const float wid = readPlugParam(plug, 2u, 0.5f);
      const float slp = readPlugParam(plug, 3u, 0.5f);
      const float tlt = readPlugParam(plug, 10u, 0.5f);
      const float blA = readPlugParam(plug, 8u, 0.0f);
      const float blR = readPlugParam(plug, 9u, 0.0f);

      const float prs = readPlugParam(plug, 4u, 0.5f);
      const float hMx = readPlugParam(plug, 5u, 0.0f);
      const float hEO = readPlugParam(plug, 6u, 0.5f);
      const float hOc = readPlugParam(plug, 7u, 0.0f);
      const float atk = readPlugParam(plug, 11u, 0.02f);
      const float rel = readPlugParam(plug, 14u, 0.3f);
      const float vol = readPlugParam(plug, 16u, 0.8f);

      appendKnobRow(dl.knobs, row1, plug, [0u, 1u, 2u, 3u, 10u, 8u, 9u],
          ["Cutoff", "Reso", "Width", "Slope", "Tilt", "Blur A", "Blur R"],
          [0.75f, 0.15f, 0.5f, 0.5f, 0.5f,
            0.0f, 0.0f], [
            formatFreq(40.0f * powf(400.0f, cut)), formatPercent(res),
            formatPercent(wid), formatPercent(slp),
            format("%+.0f%%", (tlt - 0.5f) * 200.0f), formatPercent(blA),
            formatPercent(blR)
      ], [
            pal.accentCyan, pal.accentOrange, pal.accentCyan, pal.accentPurple,
            pal.accentOrange, pal.accentPurple, pal.accentPurple
      ], pal);
      appendKnobRow(dl.knobs, row2, plug, [4u, 5u, 6u, 7u, 11u, 14u, 16u],
          ["Prism", "HrmMix", "EvnOdd", "Octave", "Attack", "Release", "Volume"], [
            0.5f, 0.0f, 0.5f, 0.0f, 0.02f, 0.3f, 0.8f
      ], [
            format("%+.0f%%", (prs - 0.5f) * 200.0f), formatPercent(hMx),
            format("%+.0f%%", (hEO - 0.5f) * 200.0f), formatPercent(hOc),
            formatPercent(atk), formatPercent(rel), formatPercent(vol)
      ], [
            pal.accentOrange, pal.accentCyan, pal.accentCyan, pal.accentPurple,
            pal.accentGreen, pal.accentGreen, pal.accentGreen
      ], pal);
      break;
    }
  case BuiltinDeviceKind.KUMI: {
      // Top header bar: 8 Macro Knobs (M1..M8, params 0..7)
      const int macroH = dp(76);
      const int routeH = dp(24);
      const int ctrlH = dp(64);
      Rect macroRc = Rect(inner.left, inner.top, inner.right, inner.top + macroH);
      uint[8] mIds = [0u, 1u, 2u, 3u, 4u, 5u, 6u, 7u];
      string[8] mLbls = ["M1", "M2", "M3", "M4", "M5", "M6", "M7", "M8"];
      float[8] mDefs = [0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f];
      string[8] mVals;
      uint[8] mCols = [
        pal.accentOrange, pal.accentCyan, pal.accentGreen, pal.accentPurple,
        pal.accentOrange, pal.accentCyan, pal.accentGreen, pal.accentPurple
      ];
      foreach (mi; 0 .. 8) {
        const float mv = readPlugParam(plug, cast(uint)mi, 0.0f);
        mVals[mi] = formatPercent(mv);
      }
      appendKnobRow(dl.knobs, macroRc, plug, mIds, mLbls, mDefs, mVals, mCols, pal);

      // Middle bar: Routing Mode tabs (Parallel / Serial / 3-Band Split) + Enable toggle
      Rect routeBar = Rect(inner.left, macroRc.bottom + dp(4), inner.right,
          macroRc.bottom + dp(4) + routeH);
      const int routeIdx = cast(int)(readPlugParam(plug, 8u, 0.0f) * 2.0f + 0.5f);
      static immutable string[3] ROUTE_LBLS = [
        "Parallel", "Serial", "3-Band Split"
      ];
      static immutable float[3] ROUTE_VALS = [0.0f, 0.5f, 1.0f];
      const int tabW = dp(92);
      foreach (ri; 0 .. 3) {
        Rect tRc = Rect(routeBar.left + ri * (tabW + dp(4)), routeBar.top,
            routeBar.left + ri * (tabW + dp(4)) + tabW, routeBar.bottom);
        dl.pills ~= DevicePillSpec(tRc, ROUTE_LBLS[ri], routeIdx == ri, ri == 2 ?
            pal.accentCyan : pal.accentOrange, 0, 8u, ROUTE_VALS[ri], ri, true);
      }
      const bool kumiEn = readPlugParam(plug, 13u, 1.0f) >= 0.5f;
      dl.pills ~= DevicePillSpec(Rect(routeBar.right - dp(68), routeBar.top,
          routeBar.right, routeBar.bottom), kumiEn ? "ON" : "BYPASS", kumiEn,
          pal.accentGreen, 1, 13u, 1.0f, 0, true);

      // Crossover & Master controls row (Low-Mid Freq, Mid-High Freq, Dry/Wet, Output Gain)
      dl.footerRc = Rect(inner.left, routeBar.bottom + dp(4), inner.right,
          routeBar.bottom + dp(4) + ctrlH);
      const float lmNorm = readPlugParam(plug, 9u, 0.5f);
      const float mhNorm = readPlugParam(plug, 10u, 0.5f);
      const float dwNorm = readPlugParam(plug, 11u, 1.0f);
      const float ogNorm = readPlugParam(plug, 12u, 0.5f);
      const float lmHz = 20.0f * powf(100.0f, lmNorm);
      const float mhHz = 500.0f * powf(32.0f, mhNorm);
      const float ogDb = (ogNorm - 0.5f) * 48.0f;
      appendKnobRow(dl.knobs, dl.footerRc, plug, [9u, 10u, 11u, 12u],
          ["Low-Mid", "Mid-High", "Dry/Wet", "Out Gain"], [
            0.5f, 0.5f, 1.0f, 0.5f
      ], [
            formatFreq(lmHz), formatFreq(mhHz), formatPercent(dwNorm),
            format("%+.1fdB", ogDb)
      ], [
            routeIdx == 2 ? pal.accentCyan : pal.fgMuted,
            routeIdx == 2 ? pal.accentCyan : pal.fgMuted, pal.accentOrange,
            pal.accentGreen
      ], pal);

      // Bottom Rack Area: 3 per-chain strips (Solo, Mute, Gain, Pan, Dry/Wet, nested summary, PDC)
      dl.canvasRc = Rect(inner.left, dl.footerRc.bottom + dp(5), inner.right, inner
          .bottom);
      const int chainGap = dp(6);
      const int chainW = (dl.canvasRc.width - chainGap * 2) / 3;
      const int stripTop = dl.canvasRc.top + dp(18);
      foreach (ci; 0 .. 3) {
        const int cx0 = dl.canvasRc.left + ci * (chainW + chainGap);
        Rect cRc = Rect(cx0, stripTop, cx0 + chainW, dl.canvasRc.bottom - dp(4));
        // Solo ('S') and Mute ('M') pills at top-right of each chain strip
        Rect soloRc = Rect(cRc.right - dp(46), cRc.top + dp(4), cRc.right - dp(26),
            cRc.top + dp(20));
        Rect muteRc = Rect(cRc.right - dp(24), cRc.top + dp(4), cRc.right - dp(4),
            cRc.top + dp(20));
        dl.pills ~= DevicePillSpec(soloRc, "S", ui.kumiChainSolo[ci],
            pal.accentAmber, 8, 0u, 0.0f, ci, true);
        dl.pills ~= DevicePillSpec(muteRc, "M", ui.kumiChainMute[ci],
            pal.accentRed, 9, 0u, 0.0f, ci, true);
      }
      break;
    }
  default:
    break;
  }
  return dl;
}

// =========================================================================
// Rendering of Java Swing-Ported Device UIs in FL Studio 2026 Theme Flavor
// =========================================================================

private float chronoPresetTimeNorm(int slot, float phase, float cycleBeats) pure nothrow @safe {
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

private float chronoPresetVolNorm(int slot, float phase, float cycleBeats) pure nothrow @safe {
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

private void syncChronoCutBreakpoints(ref BuiltinDeviceUiState ui,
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

private void drawPanelGrid(DrawBuf buf, Rect rc, const ref FlPalette pal) {
  buf.fillRect(Rect(rc.left, rc.middley, rc.right, rc.middley + dp(1)), pal
      .borderSubtle);
  buf.fillRect(Rect(rc.left + rc.width / 4, rc.top, rc.left + rc.width / 4 + dp(1),
      rc.bottom), pal.borderSubtle);
  buf.fillRect(Rect(rc.middlex, rc.top, rc.middlex + dp(1), rc.bottom), pal
      .borderSubtle);
  buf.fillRect(Rect(rc.left + (rc.width * 3) / 4, rc.top,
      rc.left + (rc.width * 3) / 4 + dp(1), rc.bottom), pal.borderSubtle);
}

private void drawDbMeterBar(DrawBuf buf, Rect rc, float db, float minDb,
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

private uint lerpColorRgb(uint a, uint b, float t) pure nothrow @safe {
  const float u = clamp01(t);
  const int ar = (a >> 16) & 0xFF, ag = (a >> 8) & 0xFF, ab = a & 0xFF;
  const int br = (b >> 16) & 0xFF, bg = (b >> 8) & 0xFF, bb = b & 0xFF;
  const uint r = cast(uint)(ar + (br - ar) * u + 0.5f) & 0xFF;
  const uint g = cast(uint)(ag + (bg - ag) * u + 0.5f) & 0xFF;
  const uint bl = cast(uint)(ab + (bb - ab) * u + 0.5f) & 0xFF;
  return (a & 0xFF000000u) | (r << 16) | (g << 8) | bl;
}

private void drawVGradientRect(DrawBuf buf, Rect rc, uint topCol, uint botCol) {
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

private void drawAcidLed(DrawBuf buf, float cx, float cy, float r, bool lit) {
  if (lit) {
    drawFilledCircle(buf, cx, cy, r * 1.9f, 0xA8FF3333, COLOR_TRANSPARENT);
    drawFilledCircle(buf, cx, cy, r, 0x00FF3333, 0x00555555);
    drawFilledCircle(buf, cx - r * 0.25f, cy - r * 0.25f, r * 0.35f, 0x40FFFFFF, COLOR_TRANSPARENT);
  } else {
    drawFilledCircle(buf, cx, cy, r, 0x00480808, 0x00666666);
    drawFilledCircle(buf, cx - r * 0.25f, cy - r * 0.25f, r * 0.28f, 0xC8FFFFFF, COLOR_TRANSPARENT);
  }
}

private void drawTb303Knob(DrawBuf buf, int cx, int cy, int r, float normVal) {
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
            drawThickLine(buf, prevX, prevY, x, y, dpf(2.0f),
                dl.kind == BuiltinDeviceKind.LIMITER ?
                pal.accentRed : pal.accentAmber);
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
      drawThemeCard(buf, dl.footerRc, 0x001A6B8A, 0x0000A8CC, pal, 2.0f, false);
      drawVCenteredText(buf, uiFnt, dl.footerRc.left + dp(8), dl.footerRc,
          "⚡ HOTT  ·  OTT MULTIBAND COMPRESSOR"d, 0x0000D4FF);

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
      drawThemeCard(buf, c, pal.bgLcd, pal.borderSubtle, pal, 2.0f, true);
      drawPanelGrid(buf, c, pal);
      static immutable uint[4] MCOLS = [
        0x00E25822, 0x0010B981, 0x003B82F6, 0x00F59E0B
      ];
      const uint col = (ui.maximBandTab >= 0 && ui.maximBandTab < 4) ? MCOLS[ui
          .maximBandTab] : pal.accentPurple;
      if (ui.maximBandTab == 4) {
        const float lx = c.left + dp(8) + readPlugParam(plug, 0, 0.461f) * (c
            .width - dp(16));
        const float hx = c.left + dp(8) + readPlugParam(plug, 1, 0.436f) * (c
            .width - dp(16));
        drawThickLine(buf, lx, c.top + dp(6), lx, c.bottom - dp(6), dpf(2.0f), MCOLS[0]);
        drawThickLine(buf, hx, c.top + dp(6), hx, c.bottom - dp(6), dpf(2.0f), MCOLS[2]);
        drawCenteredText(buf, uiFnt, c, "3-Band Linkwitz-Riley Crossover"d, pal
            .fgMuted);
      } else {
        const uint base = cast(uint)(4 + ui.maximBandTab * 10);
        const float ceilN = readPlugParam(plug, base + 9, 0.975f);
        const float cy = c.bottom - dp(6) - ceilN * (c.height - dp(12));
        drawThickLine(buf, c.left + dp(6), c.bottom - dp(6), c.right - dp(6), cy, dpf(
            2.0f), col);
        drawThickLine(buf, c.left + dp(6), cy, c.right - dp(6), cy, dpf(1.2f), pal
            .accentRed);
      }
      break;
    }
  case BuiltinDeviceKind.DELAY: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, pal.bgLcd, pal.borderSubtle, pal, 2.0f, true);
      const float tl = readPlugParam(plug, 0, 0.6f);
      const float tr = readPlugParam(plug, 1, 0.6f);
      const float fb = readPlugParam(plug, 2, 0.4f);
      const int baseY = c.bottom - dp(8);
      const int spanH = c.height - dp(16);
      const int spanW = c.width - dp(20);
      float amp = 1.0f;
      foreach (tap; 0 .. 8) {
        const float tFrac = (tap + 1) * (0.04f + 0.08f * ((tap % 2 == 0) ? tl : tr));
        if (tFrac > 1.0f)
          break;
        const int tx = c.left + dp(10) + cast(int)(tFrac * spanW);
        const int th = cast(int)(amp * spanH);
        const uint col = (tap % 2 == 0) ? pal.accentCyan : pal.accentOrange;
        drawThickLine(buf, tx, baseY, tx, baseY - th, dpf(3.0f), col);
        amp *= fb;
      }
      break;
    }
  case BuiltinDeviceKind.REVERB:
  case BuiltinDeviceKind.CONVOLVER: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, pal.bgLcd, pal.borderSubtle, pal, 2.0f, true);
      const float room = (dl.kind == BuiltinDeviceKind.REVERB) ? readPlugParam(plug,
          0, 0.5f) : readPlugParam(plug, 1, 1.0f);
      const float damp = (dl.kind == BuiltinDeviceKind.REVERB) ? readPlugParam(plug,
          1, 0.5f) : 0.3f;
      const float pre = (dl.kind == BuiltinDeviceKind.REVERB) ? readPlugParam(plug,
          3, 0.1f) : readPlugParam(plug, 2, 0.0f);
      const int pad = dp(8);
      const int x0 = c.left + pad + cast(int)(pre * 0.25f * (c.width - pad * 2));
      const int rw = c.right - pad - x0;
      const int rh = c.height - pad * 2;
      if (rw > dp(12) && rh > dp(10)) {
        float px = x0;
        float py = c.top + pad;
        const float rate = 1.5f + (1.0f - room) * 4.5f + damp * 1.5f;
        foreach (i; 1 .. 33) {
          const float t = cast(float)i / 32.0f;
          const float x = x0 + t * rw;
          const float y = (c.bottom - pad) - expf(-t * rate) * rh;
          drawThickLine(buf, px, py, x, y, dpf(2.0f),
              dl.kind == BuiltinDeviceKind.REVERB ? pal.accentPurple : pal
                .accentCyan);
          px = x;
          py = y;
        }
      }
      break;
    }
  case BuiltinDeviceKind.PHASER: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, pal.bgLcd, pal.borderSubtle, pal, 2.0f, true);
      const int pad = dp(8);
      const int sw = c.width - pad * 2;
      const int sh = c.height - pad * 2;
      const float midY = c.top + pad + sh * 0.5f;
      if (plug.scopeL.length > 1 && plug.scopeR.length > 1) {
        const size_t n = plug.scopeL.length < plug.scopeR.length ?
          plug.scopeL.length : plug.scopeR.length;
        foreach (i; 1 .. n) {
          const float x0 = c.left + pad + cast(float)(i - 1) / (n - 1) * sw;
          const float x1 = c.left + pad + cast(float)i / (n - 1) * sw;
          drawThickLine(buf, x0, midY - plug.scopeL[i - 1] * sh * 0.44f, x1,
              midY - plug.scopeL[i] * sh * 0.44f, dpf(1.5f), pal.accentCyan);
          drawThickLine(buf, x0, midY - plug.scopeR[i - 1] * sh * 0.44f, x1,
              midY - plug.scopeR[i] * sh * 0.44f, dpf(1.2f), pal.accentOrange);
        }
      } else {
        const float rate = 1.0f + readPlugParam(plug, 0, 0.3f) * 6.0f;
        const float depth = readPlugParam(plug, 1, 0.7f);
        float px = c.left + pad;
        float py = midY;
        foreach (i; 1 .. 41) {
          const float t = cast(float)i / 40.0f;
          const float x = c.left + pad + t * sw;
          const float y = midY - sinf(t * 6.28318f * rate) * depth * sh * 0.42f;
          drawThickLine(buf, px, py, x, y, dpf(1.8f), pal.accentCyan);
          px = x;
          py = y;
        }
      }
      break;
    }
  case BuiltinDeviceKind.BITCRUSHER: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, pal.bgLcd, pal.borderSubtle, pal, 2.0f, true);
      drawPanelGrid(buf, c, pal);
      const int steps = cast(int)(2 + readPlugParam(plug, 0, 0.5f) * 14.0f);
      const int pad = dp(8);
      const int sw = c.width - pad * 2;
      const int sh = c.height - pad * 2;
      float px = c.left + pad;
      float py = c.bottom - pad;
      foreach (i; 1 .. 49) {
        const float t = cast(float)i / 48.0f;
        const float q = cast(float)(cast(int)(t * steps)) / cast(float)steps;
        const float x = c.left + pad + t * sw;
        const float y = c.bottom - pad - q * sh;
        drawThickLine(buf, px, py, x, y, dpf(2.0f), pal.accentOrange);
        px = x;
        py = y;
      }
      break;
    }
  case BuiltinDeviceKind.CHORUS:
  case BuiltinDeviceKind.VOCODEY:
  case BuiltinDeviceKind.STEREO_WIDTH:
  case BuiltinDeviceKind.EPIANO: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, pal.bgLcd, pal.borderSubtle, pal, 2.0f, true);
      drawPanelGrid(buf, c, pal);
      const float p0 = readPlugParam(plug, 0, 0.4f);
      const float p1 = readPlugParam(plug, 1, 0.5f);
      const int pad = dp(8);
      const float midY = c.middley;
      const int sw = c.width - pad * 2;
      const int sh = c.height - pad * 2;
      float px = c.left + pad;
      float py = midY;
      foreach (i; 1 .. 41) {
        const float t = cast(float)i / 40.0f;
        const float x = c.left + pad + t * sw;
        const float y = midY - sinf(t * 6.28318f * (1.5f + p0 * 4.0f)) * (0.25f + p1 * 0.2f) * sh;
        drawThickLine(buf, px, py, x, y, dpf(1.8f), pal.accentCyan);
        px = x;
        py = y;
      }
      break;
    }
  case BuiltinDeviceKind.ENVELOPE_SHAPER: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, pal.bgLcd, pal.borderSubtle, pal, 2.0f, true);
      drawPanelGrid(buf, c, pal);
      const int pad = dp(8);
      const int sw = c.width - pad * 2;
      const int sh = c.height - pad * 2;
      int nPts = 2 + cast(int)(readPlugParam(plug, 21, 0.14f) * 14.0f + 0.5f);
      if (nPts < 2)
        nPts = 2;
      if (nPts > 16)
        nPts = 16;
      float px = c.left + pad;
      float py = c.bottom - pad - readPlugParam(plug, 5, 0.5f) * sh;
      foreach (pi; 0 .. nPts) {
        const float x = c.left + pad + (cast(float)pi / cast(float)(nPts - 1)) * sw;
        const float y = c.bottom - pad - readPlugParam(plug, cast(uint)(5 + pi), 0.5f) * sh;
        if (pi > 0)
          drawThickLine(buf, px, py, x, y, dpf(2.0f), pal.accentAmber);
        drawFilledCircle(buf, x, y, dpf(4.0f), pal.accentOrange, pal.bgLcd);
        px = x;
        py = y;
      }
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
        drawCenteredText(buf, valFnt, Rect(mp.rc.left - dp(8),
            mp.rc.bottom + dp(2), mp.rc.right + dp(8), mp.rc.bottom + dp(13)),
            toUTF32(mp.label), 0x00222222);
      }
      break;
    }
  case BuiltinDeviceKind.THREE_OSC: {
      drawThemeCard(buf, dl.canvasRc, pal.bgLcd, pal.borderSubtle, pal, 2.0f, true);
      const int pad = dp(5);
      const int w = dl.canvasRc.width - pad * 2;
      const int h = dl.canvasRc.height - pad * 2;
      const float a = readPlugParam(plug, 15, 0.0f) * 0.25f;
      const float d = readPlugParam(plug, 16, 0.2f) * 0.25f;
      const float s = readPlugParam(plug, 17, 0.7f);
      const float r = readPlugParam(plug, 18, 0.3f) * 0.3f;
      const float x0 = dl.canvasRc.left + pad;
      const float yBase = dl.canvasRc.bottom - pad;
      const float x1 = x0 + a * w;
      const float x2 = x1 + d * w;
      const float x3 = dl.canvasRc.right - pad - r * w;
      const float x4 = dl.canvasRc.right - pad;
      drawThickLine(buf, x0, yBase, x1, dl.canvasRc.top + pad, dpf(1.6f), pal
          .accentGreen);
      drawThickLine(buf, x1, dl.canvasRc.top + pad, x2, yBase - s * h, dpf(1.6f), pal
          .accentGreen);
      drawThickLine(buf, x2, yBase - s * h, x3, yBase - s * h, dpf(1.6f), pal
          .accentGreen);
      drawThickLine(buf, x3, yBase - s * h, x4, yBase, dpf(1.6f), pal.accentGreen);
      break;
    }
  case BuiltinDeviceKind.SAMPLER: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, pal.bgLcd, pal.borderSubtle, pal, 2.0f, true);
      const int pad = dp(6);
      const int sw = c.width - pad * 2;
      const int sh = c.height - pad * 2;
      if (plug.sampleWaveform.length > 0 && sw > dp(16)) {
        const int midY = c.middley;
        const int halfH = sh / 2;
        foreach (i, amp; plug.sampleWaveform) {
          const int px = c.left + pad + cast(int)(cast(double)i / plug
              .sampleWaveform.length * sw);
          float a = amp < 0.0f ? -amp : amp;
          if (a > 1.0f)
            a = 1.0f;
          int bh = cast(int)(a * halfH);
          if (bh < 1)
            bh = 1;
          buf.fillRect(Rect(px, midY - bh, px + dp(2), midY + bh), pal.accentCyan);
        }
      }
      const int sx = c.left + pad + cast(int)(readPlugParam(plug, 0, 0.0f) * sw);
      const int ex = c.left + pad + cast(int)(readPlugParam(plug, 1, 1.0f) * sw);
      buf.fillRect(Rect(sx, c.top + dp(3), sx + dp(2), c.bottom - dp(3)), pal
          .accentGreen);
      buf.fillRect(Rect(ex - dp(2), c.top + dp(3), ex, c.bottom - dp(3)), pal
          .accentRed);
      const string sLbl = plug.sampleName.length > 0 ? format("%s (%.2fs)",
          plug.sampleName, plug.sampleDurationSec) : "Sampler (No Sample Loaded)";
      drawVCenteredText(buf, uiFnt, c.left + dp(8), Rect(c.left, c.top + dp(2),
          c.right - dp(84), c.top + dp(20)), toUTF32(truncateLabel(sLbl, 28)), pal
          .fgText);
      break;
    }
  case BuiltinDeviceKind.KIZAMI: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, pal.bgLcd, pal.borderSubtle, pal, 2.0f, true);
      const int pad = dp(6);
      const int topOff = dp(24);
      const int sw = c.width - pad * 2;
      const int sh = c.height - topOff - pad;
      const int midY = c.top + topOff + sh / 2;
      const int halfH = sh / 2;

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
        format("Kizami — %s (%.2fs)", plug.sampleName,
            plug.sampleDurationSec) : "Kizami — Default 4-Hit Break (Drag S1..S8)";
      drawVCenteredText(buf, uiFnt, c.left + dp(8), Rect(c.left, c.top + dp(2),
          c.right - dp(204), c.top + dp(22)), toUTF32(truncateLabel(kLbl, 34)), pal
          .fgText);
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
        }
        drawCenteredText(buf, valFnt, Rect(rc.left, rc.bottom + dp(2), rc.right,
            rc.bottom + dp(16)), toUTF32(DB_NAMES[d]), pal.fgMuted);
      }
      break;
    }
  case BuiltinDeviceKind.DRUM_MACHINE: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, pal.bgLcd, pal.borderSubtle, pal, 2.0f, true);
      const int sp = (ui.drumSelPad >= 0 && ui.drumSelPad < cast(int)plug
          .drumPads.length) ? ui.drumSelPad : 0;
      const string sName = (sp < cast(int)plug.drumPads.length &&
          plug.drumPads[sp].sampleName.length > 0) ? plug.drumPads[sp]
        .sampleName
        : format("Pad %d — Left-click trigger, Right-click load .wav",
            sp + 1);
      drawVCenteredText(buf, uiFnt, c.left + dp(8), c,
          toUTF32(truncateLabel(sName, 44)), pal.accentCyan);
      foreach (pi, prc; dl.padRcs) {
        bool active = false;
        string lbl = format("Pad %d", pi + 1);
        if (pi < plug.drumPads.length) {
          active = plug.drumPads[pi].activeFlash;
          if (plug.drumPads[pi].sampleName.length > 0)
            lbl = truncateLabel(plug.drumPads[pi].sampleName, 8);
        }
        const bool sel = (cast(int)pi == ui.drumSelPad);
        drawThemeCard(buf, prc, active ? pal.accentOrange : (sel ?
            pal.bgControlHover
            : pal.bgControl), sel ? pal.accentOrange : pal.borderStrong, pal,
            2.0f, pal.retroBevel);
        drawCenteredText(buf, uiFnt, prc, toUTF32(lbl), active ? pal.bgWindow : pal
            .fgText);
      }
      break;
    }
  case BuiltinDeviceKind.DR8_MODULE: {
      Rect c = dl.canvasRc;
      drawThemeCard(buf, c, pal.bgLcd, pal.borderSubtle, pal, 2.0f, true);
      const float p0 = readPlugParam(plug, 0, 0.5f);
      const float p1 = readPlugParam(plug, 1, 0.4f);
      const int pad = dp(8);
      const int sw = c.width - pad * 2;
      const int sh = c.height - pad * 2;
      const float midY = c.middley;
      float px = c.left + pad;
      float py = midY;
      foreach (i; 1 .. 49) {
        const float t = cast(float)i / 48.0f;
        const float env = expf(-t * (2.5f + (1.0f - p1) * 6.0f));
        const float y = midY - env * sinf(t * 28.0f * (0.4f + p0)) * sh * 0.44f;
        const float x = c.left + pad + t * sw;
        drawThickLine(buf, px, py, x, y, dpf(1.8f), pal.accentOrange);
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
      drawThemeCard(buf, c, pal.bgLcd, pal.borderSubtle, pal, 2.0f, true);
      const int pad = dp(6);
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
        const float x1 = x0 + a * ew;
        const float x2 = x1 + d * ew;
        const float x3 = c.right - pad - r * ew;
        const float x4 = c.right - pad;
        drawThickLine(buf, x0, yBase, x1, c.top + pad, dpf(1.8f), envCol);
        drawThickLine(buf, x1, c.top + pad, x2, yBase - s * eh, dpf(1.8f), envCol);
        drawThickLine(buf, x2, yBase - s * eh, x3, yBase - s * eh, dpf(1.8f), envCol);
        drawThickLine(buf, x3, yBase - s * eh, x4, yBase, dpf(1.8f), envCol);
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
          buf.fillRect(cr, 0x0024242C);
          const uint pid = cast(uint)(272 + idx);
          const float defV = (col == 11 && r == 0) ? 0.75f : 0.5f;
          const float val = readPlugParam(plug, pid, defV);
          const float diff = val - 0.5f;
          const bool inactive = (diff > -0.015f && diff < 0.015f);
          const float rDial = (cr.width < cr.height ? cr.width : cr.height) * 0.36f;
          if (rDial >= 3.0f) {
            const uint arcCol = (r == col) ? OP_COLS[r] : (col < 6 ? 0x00D4B84A : 0x009B7EC8);
            if (inactive) {
              drawOpenArc(buf, cr.middlex, cr.middley, rDial, 135.0f, 405.0f,
                  dpf(1.3f), 0x00444450);
            } else {
              drawOpenArc(buf, cr.middlex, cr.middley, rDial, 135.0f, 405.0f,
                  dpf(1.3f), 0x002E2E38);
              drawOpenArc(buf, cr.middlex, cr.middley, rDial, 135.0f,
                  135.0f + 270.0f * val, dpf(1.6f), arcCol);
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
        "ENVELOPES A (AMP | FILT)",
        "OSC B · HARMONIC", "FILTER B · INDEPENDENT",
        "ENVELOPES B (AMP | FILT)",
        "SERIAL MASTER FX CHAIN", "", "SUB · KICK PUNCH · MOD · OUT",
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
      const int sw = c.width - pad * 2;
      const int sh = c.height - pad * 2;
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
          buf.fillRect(Rect(gx, c.top + dp(2), gx + dp(1), c.bottom - dp(2)), col);
          if (bi < numBeats) {
            drawVCenteredText(buf, valFnt, gx + dp(3), Rect(gx,
                c.bottom - dp(13), gx + dp(20), c.bottom - dp(1)),
                toUTF32(format("%d", bi + 1)), 0x88FFFFFF);
          }
        }
        // Horizontal quarter lines
        foreach (hi; 1 .. 4) {
          const int gy = c.top + pad + (sh * hi) / 4;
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

        // Draw active editable curve with translucent fill + thick polyline + draggable nodes
        const float[9] actPts = isVol ? vPts : tPts;
        const uint actCol = isVol ? pal.accentOrange : pal.accentCyan;
        const uint fillCol = isVol ? 0xD4F97316 : 0xD438BDF8;
        foreach (i; 0 .. 8) {
          const float x0 = c.left + pad + (cast(float)i / 8.0f) * sw;
          const float y0 = c.bottom - pad - clamp01(actPts[i]) * sh;
          const float x1 = c.left + pad + (cast(float)(i + 1) / 8.0f) * sw;
          const float y1 = c.bottom - pad - clamp01(actPts[i + 1]) * sh;
          const int fy = cast(int)((y0 + y1) * 0.5f);
          if (fy < c.bottom - pad) {
            buf.fillRect(Rect(cast(int)x0, fy, cast(int)x1, c.bottom - pad), fillCol);
          }
          drawThickLine(buf, x0, y0, x1, y1, dpf(2.2f), actCol);
        }
        foreach (i; 0 .. 9) {
          const int nx = c.left + pad + cast(int)((cast(float)i / 8.0f) * sw);
          const int ny = c.bottom - pad - cast(int)(clamp01(actPts[i]) * sh);
          const bool grabbed = (ui.chronoDragPoint == i);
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
            const float y = midY - s * (gh * 0.44f);
            if (i > 0)
              drawThickLine(buf, prevX, prevY, x, y, dpf(1.75f), accent);
            prevX = x;
            prevY = y;
          }
        }
        drawVCenteredText(buf, valFnt, c.left + dp(6), Rect(c.left + dp(2),
            c.top - dp(16), c.right - dp(4), c.top - dp(2)), toUTF32(oi == 0 ?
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
          drawThickLine(buf, x0, y0, xA, yA, dpf(1.5f), col);
          drawThickLine(buf, xA, yA, xD, yS, dpf(1.5f), col);
          drawThickLine(buf, xD, yS, xS > xD ? xS : xD, yS, dpf(1.5f), col);
          drawThickLine(buf, xS > xD ? xS : xD, yS, xR, y0, dpf(1.5f), col);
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

        // Grain position cursor
        const int posX = c.left + pad + cast(int)(pos * gw);
        buf.fillRect(Rect(posX - dp(1), topY, posX + dp(1), topY + gh), pal
            .accentCyan);

        // Deterministic grain cloud dots inside spray window
        const int numDots = 4 + cast(int)(dens * 12.0f);
        foreach (gi; 0 .. numDots) {
          const float u = ((gi * 37) % 100) / 100.0f - 0.5f;
          const float v = ((gi * 61) % 100) / 100.0f - 0.5f;
          const int gx = c.left + pad + cast(int)(clamp01(pos + u * spray * 0.9f) * gw);
          const int gy = midY + cast(int)(v * panSprd * (gh * 0.72f));
          drawFilledCircle(buf, gx, gy, dp(3), gi % 2 == 0 ? pal.accentCyan : pal
              .accentOrange);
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
      foreach (ci; 0 .. 3) {
        const int cx0 = c.left + ci * (chainW + chainGap);
        Rect sRc = Rect(cx0, stripTop, cx0 + chainW, c.bottom - dp(4));
        const bool muted = ui.kumiChainMute[ci] || (anySolo && !ui.kumiChainSolo[ci]);
        drawThemeCard(buf, sRc, muted ? pal.bgWindow : pal.bgPanelAlt,
            ui.kumiChainSolo[ci] ? pal.accentAmber : pal.borderSubtle, pal, 2.0f, false);
        const string chTitle = (routeIdx == 2) ? MB_NAMES[ci] : PAR_NAMES[ci];
        drawVCenteredText(buf, uiFnt, sRc.left + dp(6), Rect(sRc.left,
            sRc.top + dp(3), sRc.right - dp(48), sRc.top + dp(21)),
            toUTF32(chTitle), muted ? pal.fgMuted : pal.accentOrange);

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

unittest {
  import dlangui.graphics.drawbuf : ColorDrawBuf;
  import gui_d.transport_model : DrumPadSlotState;

  TransportModel model;
  model.initDefaultTemplate();
  auto buf = new ColorDrawBuf(440, 260);
  Rect bodyRc = Rect(0, 32, 440, 260);

  // 1. Test every builtin URI maps to non-GENERIC device UI & renders cleanly across modern & WIN95 themes
  static immutable string[24] URIS = [
    "builtin://eq", "builtin://compressor", "builtin://limiter", "builtin://hott",
    "builtin://maxim", "builtin://delay", "builtin://reverb",
    "builtin://phaser", "builtin://chorus", "builtin://bitcrusher",
    "builtin://envelope_shaper", "builtin://convolver", "builtin://vocodey",
    "builtin://stereo_width", "builtin://acid_bass", "builtin://3xosc",
    "builtin://sampler", "builtin://kizami", "builtin://epiano",
    "builtin://organ",
    "builtin://dr8_kick", "builtin://film", "builtin://sylph", "builtin://aux"
  ];
  foreach (u; URIS) {
    PluginSlotState slot;
    slot.uri = u;
    slot.name = u;
    assert(hasCustomBuiltinDeviceUi(&slot), "Expected custom Swing-ported UI for " ~ u);
    BuiltinDeviceUiState ui;
    drawBuiltinDevicePanel(buf, bodyRc, &model, &slot, ui, FontRef.init);
  }

  // Verify per-device preferred dimensions differ meaningfully (no uniform-box distortion)
  const limSz = preferredDeviceBodySize(BuiltinDeviceKind.LIMITER);
  const acidSz = preferredDeviceBodySize(BuiltinDeviceKind.ACID_BASS);
  const sampSz = preferredDeviceBodySize(BuiltinDeviceKind.SAMPLER);
  const filmSz = preferredDeviceBodySize(BuiltinDeviceKind.FILM);
  assert(limSz.width < acidSz.width && acidSz.height < sampSz.height &&
      filmSz.width > acidSz.width,
      "Expected distinct device proportions per Swing device panel");
  const fittedLim = fitDeviceBodyRect(Rect(0, 0, 800, 600), BuiltinDeviceKind
      .LIMITER);
  assert(fittedLim.width < 500 && fittedLim.height < 350,
      "Expected oversized window not to stretch compact Limiter device");

  // Also test DrumMachine + WIN95 retro theme
  model.themeId = FlThemeId.WIN95;
  PluginSlotState dm;
  dm.uri = "builtin://drum_machine";
  dm.name = "Drum Machine";
  dm.drumPads = [
    DrumPadSlotState(0, "Kick", "bd.wav"), DrumPadSlotState(1, "Snare", "sd.wav")
  ];
  assert(hasCustomBuiltinDeviceUi(&dm));
  BuiltinDeviceUiState dmUi;
  drawBuiltinDevicePanel(buf, bodyRc, &model, &dm, dmUi, FontRef.init);

  // 2. Test interactive EQ band knob / pill & Acid Bass virtual key click
  model.themeId = FlThemeId.DEFAULT_DARK;
  PluginSlotState eqSlot;
  eqSlot.uri = "builtin://eq";
  eqSlot.name = "Parametric EQ";
  BuiltinDeviceUiState eqUi;
  int lastPid = -1;
  float lastVal = -1.0f;
  const dlEq = buildBuiltinDeviceLayout(bodyRc, &eqSlot, eqUi, model.palette());
  assert(dlEq.knobs.length == 5 && dlEq.pills.length >= 10);
  auto k0 = dlEq.knobs[0];
  handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
      MouseButton.Left, MouseFlag.LButton, cast(short)k0.cx, cast(short)k0.cy),
      bodyRc, &model, &eqSlot, eqUi, 1, (int t, int p, uint pid, float v) {
    lastPid = cast(int)pid;
    lastVal = v;
  }, null, null, null, null);
  handleBuiltinDeviceMouse(new MouseEvent(MouseAction.Move, MouseButton.None,
      MouseFlag.LButton, cast(short)k0.cx, cast(short)(k0.cy - 22)), bodyRc,
      &model, &eqSlot, eqUi, 1, (int t, int p, uint pid, float v) {
    lastPid = cast(int)pid;
    lastVal = v;
  }, null, null, null, null);
  assert(lastPid == 8 && lastVal > 0.0f, "Expected EQ Freq knob drag to emit param 8");

  PluginSlotState acidSlot;
  acidSlot.uri = "builtin://acid_bass";
  acidSlot.name = "Acid Bass";
  BuiltinDeviceUiState acidUi;
  const dlAcid = buildBuiltinDeviceLayout(bodyRc, &acidSlot, acidUi, model
      .palette());
  assert(dlAcid.knobs.length == 7 && dlAcid.pills.length == 17);
  uint triggeredNote = 0;
  // Pill index 8 in TB-303 Acid Bass is lower key 'C' (offset 0, C3 at default octave 3 = MIDI note 60)
  const auto c3Pill = dlAcid.pills[8];
  handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
      MouseButton.Left,
      MouseFlag.LButton, cast(short)c3Pill.rc.middlex, cast(short)c3Pill.rc
      .middley), bodyRc, &model, &acidSlot, acidUi, 103, null, (int t, uint note) {
    triggeredNote = note;
  }, null, null, null);
  assert(triggeredNote == 60 && acidUi.acidActiveNote == 0, "Expected TB-303 Acid Bass C key click to trigger MIDI note 60 and light its LED");

  // 3. Test HOTT (OTT) interactive band threshold bar drag in center BandMeterPanel
  PluginSlotState hottSlot;
  hottSlot.uri = "builtin://hott";
  hottSlot.name = "Hott";
  BuiltinDeviceUiState hottUi;
  const dlHott = buildBuiltinDeviceLayout(Rect(0, 32, 520, 290), &hottSlot,
      hottUi, model.palette());
  assert(dlHott.knobs.length == 8);
  int hottPid = -1;
  handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
      MouseButton.Left,
      MouseFlag.LButton, cast(short)dlHott.hottBarRcs[0].middlex,
      cast(short)dlHott.hottBarRcs[0].middley), Rect(0, 32, 520, 290), &model,
      &hottSlot, hottUi, 4, (int t, int p, uint pid, float v) {
    hottPid = cast(int)pid;
  }, null, null, null, null);
  assert(hottPid == 11 || hottPid == 14,
      "Expected OTT High band bar click to adjust High Down/Up threshold param");

  // 4. Test FilM (FM Synth) tabs & 6x12 modulation matrix vertical drag
  PluginSlotState filmSlot;
  filmSlot.uri = "builtin://film";
  filmSlot.name = "FilM";
  BuiltinDeviceUiState filmUi;
  Rect filmRc = Rect(0, 32, 740, 412);
  auto filmBuf = new ColorDrawBuf(740, 420);
  drawBuiltinDevicePanel(filmBuf, filmRc, &model, &filmSlot, filmUi, FontRef.init);
  const dlFilm = buildBuiltinDeviceLayout(filmRc, &filmSlot, filmUi, model
      .palette());
  int filmPid = -1;
  const auto cell0 = dlFilm.filmMatrixCells[0];
  handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
      MouseButton.Left,
      MouseFlag.LButton, cast(short)cell0.middlex, cast(short)cell0.middley),
      filmRc, &model, &filmSlot, filmUi, 100, (int t, int p, uint pid, float v) {
    filmPid = cast(int)pid;
  }, null, null, null, null);
  handleBuiltinDeviceMouse(new MouseEvent(MouseAction.Move, MouseButton.None,
      MouseFlag.LButton, cast(short)cell0.middlex, cast(short)(cell0.middley - 20)),
      filmRc, &model, &filmSlot, filmUi, 100, (int t, int p, uint pid, float v) {
    filmPid = cast(int)pid;
  }, null, null, null, null);
  assert(filmPid == 272, "Expected FilM matrix cell[0,0] drag to emit param 272");

  // 5. Test Sylph v2 UI: dual Filter A/B, 16 ADSR fader bars, Serial FX Chain LCD selection & ON/OFF, applyBuiltinDevicePreset
  PluginSlotState sylphSlot;
  sylphSlot.uri = "builtin://sylph";
  sylphSlot.name = "Sylph";
  BuiltinDeviceUiState sylphUi;
  Rect sylphRc = Rect(0, 32, 860, 488);
  auto sylphBuf = new ColorDrawBuf(860, 500);
  drawBuiltinDevicePanel(sylphBuf, sylphRc, &model, &sylphSlot, sylphUi, FontRef
      .init);
  const dlSylph = buildBuiltinDeviceLayout(sylphRc, &sylphSlot, sylphUi, model
      .palette());
  assert(dlSylph.knobs.length == 33 && dlSylph.sliders.length == 16, "Expected 33 rotary controls (incl Filter A/B + selected FX) and 16 visual ADSR fader bars");
  assert(applyBuiltinDevicePreset(&sylphSlot, sylphUi, 1) && sylphUi
      .sylphPresetIdx == 1, "Expected HARD KICK preset to apply cleanly without duplicate inline preset strip");
  assert(readPlugParam(&sylphSlot, 6, 0.0f) >= 0.5f && readPlugParam(
      &sylphSlot, 46, 0.5f) > 0.85f && readPlugParam(&sylphSlot, 55, 0.0f) >= 0.5f,
      "Expected HARD KICK preset to enable OscA Retrig, high Pitch Snap, and Dist FX");

  // Click DELAY block in serial FX Chain LCD -> switches selected FX controls to DELAY
  const auto delayBlk = dlSylph.sylphFxBlockRcs[2];
  handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
      MouseButton.Left,
      MouseFlag.LButton, cast(short)(delayBlk.left + 4), cast(short)(delayBlk
      .bottom - 6)), sylphRc, &model, &sylphSlot, sylphUi, 100, null, null, null, null,
      null);
  assert(sylphUi.sylphFxTab == 2, "Expected FX Chain LCD click to select DELAY block");

  // Drag first visual ADSR fader bar (Amp A Attack, paramId 13)
  int sliderPid = -1;
  const auto envBar0 = dlSylph.sliders[0];
  handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
      MouseButton.Left,
      MouseFlag.LButton, cast(short)envBar0.rc.middlex, cast(short)envBar0.rc
      .middley), sylphRc, &model, &sylphSlot, sylphUi, 100, (int t, int p, uint pid,
      float v) { sliderPid = cast(int)pid; }, null, null, null, null);
  assert(sliderPid == 13,
      "Expected visual ADSR fader bar click/drag to emit AmpA Attack (param 13)");

  // 6. Test Kizami Slicer UI: waveform with slice markers & interactive marker dragging
  PluginSlotState kizamiSlot;
  kizamiSlot.uri = "builtin://kizami";
  kizamiSlot.name = "Kizami";
  kizamiSlot.sampleName = "break_120.wav";
  kizamiSlot.sampleDurationSec = 2.0f;
  writePlugParam(&kizamiSlot, 24, 0.0f, 0.0f, "Marker 1");
  writePlugParam(&kizamiSlot, 25, 0.25f, 0.25f, "Marker 2");
  writePlugParam(&kizamiSlot, 26, 0.50f, 0.50f, "Marker 3");
  writePlugParam(&kizamiSlot, 27, 0.75f, 0.75f, "Marker 4");
  assert(hasCustomBuiltinDeviceUi(&kizamiSlot), "Expected custom Kizami slicer device UI");
  BuiltinDeviceUiState kizamiUi;
  Rect kizRc = Rect(0, 32, 540, 352);
  auto kizBuf = new ColorDrawBuf(540, 360);
  drawBuiltinDevicePanel(kizBuf, kizRc, &model, &kizamiSlot, kizamiUi, FontRef
      .init);
  const dlKiz = buildBuiltinDeviceLayout(kizRc, &kizamiSlot, kizamiUi, model
      .palette());
  const int kPad = dp(6);
  const int kSw = dlKiz.canvasRc.width - kPad * 2;
  const int m1X = dlKiz.canvasRc.left + kPad + cast(int)(0.25f * kSw);
  const int m1Y = dlKiz.canvasRc.middley;
  int kizPid = -1;
  float kizVal = -1.0f;
  handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
      MouseButton.Left,
      MouseFlag.LButton, cast(short)m1X, cast(short)m1Y), kizRc, &model,
      &kizamiSlot, kizamiUi, 100, (int t, int p, uint pid, float v) {
    kizPid = cast(int)pid;
    kizVal = v;
  }, null, null, null, null);
  handleBuiltinDeviceMouse(new MouseEvent(MouseAction.Move, MouseButton.None,
      MouseFlag.LButton, cast(short)(m1X + 40), cast(short)m1Y), kizRc,
      &model, &kizamiSlot, kizamiUi, 100, (int t, int p, uint pid, float v) {
    kizPid = cast(int)pid;
    kizVal = v;
  }, null, null, null, null);
  assert(kizPid == 25 && kizVal > 0.30f, "Expected dragging Kizami slice marker 2 right to emit param 25 with increased value");

  // 7. v2.2 Phase 1: Flare custom panel (3-stage cards, routing pills, 1x/2x/4x oversampling)
  {
    PluginSlotState flareSlot;
    flareSlot.uri = "builtin://flare";
    flareSlot.name = "Flare";
    assert(hasCustomBuiltinDeviceUi(&flareSlot), "Expected custom Flare device UI");
    BuiltinDeviceUiState flareUi;
    Rect flareRc = Rect(0, 32, 560, 322);
    auto flareBuf = new ColorDrawBuf(560, 330);
    drawBuiltinDevicePanel(flareBuf, flareRc, &model, &flareSlot, flareUi, FontRef
        .init);
    const dlFlare = buildBuiltinDeviceLayout(flareRc, &flareSlot, flareUi, model
        .palette());
    assert(dlFlare.pills.length >= 12, "Expected 6 routing + 3 oversample + 3 stage curve pills");
    assert(dlFlare.knobs.length >= 11, "Expected 9 stage knobs + global output/mix knobs");
    int flarePid = -1;
    float flareVal = -1.0f;
    // Click '3-Band' routing pill (index 3 -> param 0 = 0.6)
    const auto band3Pill = dlFlare.pills[3];
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left,
        MouseFlag.LButton, cast(short)band3Pill.rc.middlex, cast(short)band3Pill
        .rc.middley), flareRc, &model, &flareSlot, flareUi, 1, (int t, int p, uint pid,
        float v) { flarePid = cast(int)pid; flareVal = v; }, null, null, null, null);
    assert(flarePid == 0 && flareVal > 0.55f && flareVal < 0.65f,
        "Expected 3-Band routing pill to emit param 0 = 0.6");
    // Click '4x' oversampling pill (index 8 -> param 1 = 1.0)
    const auto os4Pill = dlFlare.pills[8];
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left,
        MouseFlag.LButton, cast(short)os4Pill.rc.middlex, cast(short)os4Pill.rc
        .middley), flareRc, &model, &flareSlot, flareUi, 1, (int t, int p, uint pid,
        float v) { flarePid = cast(int)pid; flareVal = v; }, null, null, null, null);
    assert(flarePid == 1 && flareVal > 0.95f, "Expected 4x oversample pill to emit param 1 = 1.0");
  }

  // 8. v2.2 Phase 1: VeloFilter custom panel (mode pills, live curve + env telemetry, LFO/Env knobs)
  {
    PluginSlotState vfSlot;
    vfSlot.uri = "builtin://velofilter";
    vfSlot.name = "VeloFilter";
    vfSlot.telemetry.hasTelemetry = true;
    vfSlot.telemetry.envLevel = 0.65f;
    assert(hasCustomBuiltinDeviceUi(&vfSlot), "Expected custom VeloFilter device UI");
    BuiltinDeviceUiState vfUi;
    Rect vfRc = Rect(0, 32, 500, 307);
    auto vfBuf = new ColorDrawBuf(500, 315);
    drawBuiltinDevicePanel(vfBuf, vfRc, &model, &vfSlot, vfUi, FontRef.init);
    const dlVf = buildBuiltinDeviceLayout(vfRc, &vfSlot, vfUi, model.palette());
    assert(dlVf.pills.length >= 10, "Expected 9 filter mode pills + LFO Sync toggle");
    assert(dlVf.knobs.length >= 10, "Expected filter core + LFO + Env knobs");
    int vfPid = -1;
    float vfVal = -1.0f;
    // Click 'Comb' mode pill (index 7 -> param 0 = 7/8 = 0.875)
    const auto combPill = dlVf.pills[7];
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left,
        MouseFlag.LButton, cast(short)combPill.rc.middlex, cast(short)combPill.rc
        .middley), vfRc, &model, &vfSlot, vfUi, 1, (int t, int p, uint pid, float v) {
      vfPid = cast(int)pid;
      vfVal = v;
    }, null, null, null, null);
    assert(vfPid == 0 && vfVal > 0.85f && vfVal < 0.90f,
        "Expected Comb mode pill to emit param 0 = 0.875");
  }

  // 9. v2.2 Phase 1: Gator custom panel (hysteresis meter, gate LED + GR telemetry, Flip/LA toggles)
  {
    PluginSlotState gatorSlot;
    gatorSlot.uri = "builtin://gator";
    gatorSlot.name = "Gator";
    gatorSlot.telemetry.hasTelemetry = true;
    gatorSlot.telemetry.gateOpen = true;
    gatorSlot.telemetry.gainReductionDb = -12.0f;
    assert(hasCustomBuiltinDeviceUi(&gatorSlot), "Expected custom Gator device UI");
    BuiltinDeviceUiState gatorUi;
    Rect gatorRc = Rect(0, 32, 440, 277);
    auto gatorBuf = new ColorDrawBuf(440, 285);
    drawBuiltinDevicePanel(gatorBuf, gatorRc, &model, &gatorSlot, gatorUi, FontRef
        .init);
    const dlGator = buildBuiltinDeviceLayout(gatorRc, &gatorSlot, gatorUi, model
        .palette());
    assert(dlGator.pills.length >= 2, "Expected Flip & Lookahead toggle pills");
    assert(dlGator.knobs.length >= 10, "Expected dynamics + timing + SC HPF/LPF knobs");
    int gatorPid = -1;
    float gatorVal = -1.0f;
    const auto flipPill = dlGator.pills[0];
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left,
        MouseFlag.LButton, cast(short)flipPill.rc.middlex, cast(short)flipPill.rc
        .middley), gatorRc, &model, &gatorSlot, gatorUi, 1, (int t, int p, uint pid,
        float v) { gatorPid = cast(int)pid; gatorVal = v; }, null, null, null, null);
    assert(gatorPid == 8 && gatorVal > 0.5f, "Expected Flip pill click to toggle param 8 on");
  }

  // 10. v2.2 Phase 1: Dynamic EQ Eight De-Esser preset button + dynamic threshold/range indicators
  {
    PluginSlotState dynEqSlot;
    dynEqSlot.uri = "builtin://eq";
    dynEqSlot.name = "EQ Eight";
    BuiltinDeviceUiState dynEqUi;
    Rect dynEqRc = Rect(0, 32, 460, 287);
    auto dynEqBuf = new ColorDrawBuf(460, 295);
    const dlDynEq = buildBuiltinDeviceLayout(dynEqRc, &dynEqSlot, dynEqUi, model
        .palette());
    bool clickedDeEsser = false;
    int emittedCount = 0;
    foreach (const ref pl; dlDynEq.pills) {
      if (pl.label == "De-Esser") {
        clickedDeEsser = true;
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            dynEqRc, &model, &dynEqSlot, dynEqUi, 1, (int t, int p, uint pid, float v) {
          ++emittedCount;
        }, null, null, null, null);
        break;
      }
    }
    assert(clickedDeEsser && emittedCount >= 6, "Expected De-Esser preset button to exist and emit dynamic EQ band parameters");
    assert(dynEqUi.eqSelectedBand == 5, "Expected De-Esser preset to select Band 6 (index 5)");
    assert(readPlugParam(&dynEqSlot, 5, 0.0f) > 0.9f, "Expected Band 6 type = Bell");
    assert(readPlugParam(&dynEqSlot, 46, 0.5f) < 0.30f, "Expected Band 6 Dyn Range (param 46) set to downward attenuation (-12 dB)");
    drawBuiltinDevicePanel(dynEqBuf, dynEqRc, &model, &dynEqSlot, dynEqUi, FontRef
        .init);
  }

  // 11. v2.2 Phase 1: Trim custom panel (utility strip, phase invert, channel mode, width, bass mono, DC HPF)
  {
    PluginSlotState trimSlot;
    trimSlot.uri = "builtin://trim";
    trimSlot.name = "Trim";
    assert(hasCustomBuiltinDeviceUi(&trimSlot), "Expected custom Trim device UI");
    BuiltinDeviceUiState trimUi;
    Rect trimRc = Rect(0, 32, 360, 242);
    auto trimBuf = new ColorDrawBuf(360, 250);
    drawBuiltinDevicePanel(trimBuf, trimRc, &model, &trimSlot, trimUi, FontRef
        .init);
    const dlTrim = buildBuiltinDeviceLayout(trimRc, &trimSlot, trimUi, model
        .palette());
    assert(dlTrim.pills.length >= 8, "Expected 4 channel mode + 2 phase + Bass Mono + DC HPF pills");
    assert(dlTrim.knobs.length == 3, "Expected Gain, Width, Bass Mono Hz knobs");
    int trimPid = -1;
    float trimVal = -1.0f;
    // Click 'Ø L' phase invert pill (index 4 -> param 1)
    const auto invLPill = dlTrim.pills[4];
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left,
        MouseFlag.LButton, cast(short)invLPill.rc.middlex, cast(short)invLPill.rc
        .middley), trimRc, &model, &trimSlot, trimUi, 1, (int t, int p, uint pid, float v) {
      trimPid = cast(int)pid;
      trimVal = v;
    }, null, null, null, null);
    assert(trimPid == 1 && trimVal > 0.5f, "Expected Ø L pill click to toggle param 1");
  }

  // 12. v2.2 Phase 1: Spectra custom panel (FFT analyzer + LUFS/True-Peak telemetry + Freeze/Reset)
  {
    PluginSlotState specSlot;
    specSlot.uri = "builtin://spectra";
    specSlot.name = "Spectra";
    specSlot.telemetry.hasTelemetry = true;
    specSlot.telemetry.pluginUri = "builtin://spectra";
    specSlot.telemetry.spectrumBins = new float[64];
    foreach (i; 0 .. 64)
      specSlot.telemetry.spectrumBins[i] = -60.0f + cast(float)i * 0.7f;
    specSlot.telemetry.lufsMomentary = -14.2f;
    specSlot.telemetry.lufsShortTerm = -15.0f;
    specSlot.telemetry.lufsIntegrated = -16.1f;
    specSlot.telemetry.truePeakDb = -0.8f;
    assert(hasCustomBuiltinDeviceUi(&specSlot), "Expected custom Spectra device UI");
    BuiltinDeviceUiState specUi;
    Rect specRc = Rect(0, 32, 520, 287);
    auto specBuf = new ColorDrawBuf(520, 295);
    drawBuiltinDevicePanel(specBuf, specRc, &model, &specSlot, specUi, FontRef
        .init);
    const dlSpec = buildBuiltinDeviceLayout(specRc, &specSlot, specUi, model
        .palette());
    assert(dlSpec.pills.length >= 2, "Expected Freeze & Reset pills");
    int specPid = -1;
    float specVal = -1.0f;
    const auto freezePill = dlSpec.pills[0];
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left, MouseFlag.LButton,
        cast(short)freezePill.rc.middlex, cast(short)freezePill.rc.middley),
        specRc, &model, &specSlot, specUi, 1, (int t, int p, uint pid, float v) {
      specPid = cast(int)pid;
      specVal = v;
    }, null, null, null, null);
    assert(specPid == 0 && specVal > 0.5f, "Expected Freeze pill click to toggle param 0");
  }

  // 13. v2.2 Phase 1: Chroma custom panel (chromatic note LCD + cent-deviation needle + Hz telemetry)
  {
    PluginSlotState chSlot;
    chSlot.uri = "builtin://chroma";
    chSlot.name = "Chroma";
    chSlot.telemetry.hasTelemetry = true;
    chSlot.telemetry.pluginUri = "builtin://chroma";
    chSlot.telemetry.pitchValid = true;
    chSlot.telemetry.pitchHz = 440.0f;
    chSlot.telemetry.pitchMidiNote = 69;
    chSlot.telemetry.pitchCents = 3.2f;
    assert(hasCustomBuiltinDeviceUi(&chSlot), "Expected custom Chroma device UI");
    BuiltinDeviceUiState chUi;
    Rect chRc = Rect(0, 32, 360, 257);
    auto chBuf = new ColorDrawBuf(360, 265);
    drawBuiltinDevicePanel(chBuf, chRc, &model, &chSlot, chUi, FontRef.init);
    const dlCh = buildBuiltinDeviceLayout(chRc, &chSlot, chUi, model.palette());
    assert(dlCh.knobs.length >= 1 && dlCh.pills.length >= 1,
        "Expected Ref A4 knob and 440Hz reset pill");
    int chPid = -1;
    float chVal = -1.0f;
    const auto refPill = dlCh.pills[0];
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left,
        MouseFlag.LButton, cast(short)refPill.rc.middlex, cast(short)refPill.rc
        .middley), chRc, &model, &chSlot, chUi, 1, (int t, int p, uint pid, float v) {
      chPid = cast(int)pid;
      chVal = v;
    }, null, null, null, null);
    assert(chPid == 0 && chVal > 0.45f && chVal < 0.55f,
        "Expected 440Hz pill to set Ref A4 param 0 to 0.5");
  }

  // 14. v2.2 Phase 2: ChronoCut custom panel (2-bar breakpoint curve editor + 12-slot preset pads + playhead)
  {
    PluginSlotState ccSlot;
    ccSlot.uri = "builtin://chronocut";
    ccSlot.name = "ChronoCut";
    assert(hasCustomBuiltinDeviceUi(&ccSlot), "Expected custom ChronoCut device UI");
    model.bpm = 120.0;
    model.playheadPosSec = 1.25;
    BuiltinDeviceUiState ccUi;
    Rect ccRc = Rect(0, 32, 560, 352);
    auto ccBuf = new ColorDrawBuf(560, 360);
    drawBuiltinDevicePanel(ccBuf, ccRc, &model, &ccSlot, ccUi, FontRef.init);
    const dlCc = buildBuiltinDeviceLayout(ccRc, &ccSlot, ccUi, model.palette());
    assert(dlCc.pills.length >= 16, "Expected Time/Vol curve tabs, 1/2 Bar sync toggles, and 12 preset trigger pads");
    assert(dlCc.knobs.length == 4, "Expected Time Mix, Vol Mix, Smooth, Dry/Wet knobs");

    // Click 'Half-Time' Time preset pad (slot 1 -> param 0 = 1/11)
    int ccPid = -1;
    float ccVal = -1.0f;
    bool clickedHalfTime = false;
    foreach (const ref pl; dlCc.pills) {
      if (pl.label == "Half-Time") {
        clickedHalfTime = true;
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            ccRc, &model, &ccSlot, ccUi, 1, (int t, int p, uint pid, float v) {
          ccPid = cast(int)pid;
          ccVal = v;
        }, null, null, null, null);
        break;
      }
    }
    assert(clickedHalfTime && ccPid == 0 && ccVal > 0.08f && ccVal < 0.10f,
        "Expected Half-Time pad click to emit param 0 = 1/11");

    // Switch to Vol Curve tab and click 'Sidechain' Vol preset pad (slot 1 -> param 1 = 1/11)
    foreach (const ref pl; dlCc.pills) {
      if (pl.label == "Vol Curve") {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            ccRc, &model, &ccSlot, ccUi, 1, null, null, null, null, null);
        break;
      }
    }
    assert(ccUi.chronoCurveTab == 1, "Expected Vol Curve tab click to switch chronoCurveTab to 1");
    const dlCcVol = buildBuiltinDeviceLayout(ccRc, &ccSlot, ccUi, model.palette());
    ccPid = -1;
    ccVal = -1.0f;
    bool clickedSc = false;
    foreach (const ref pl; dlCcVol.pills) {
      if (pl.label == "Sidechain") {
        clickedSc = true;
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            ccRc, &model, &ccSlot, ccUi, 1, (int t, int p, uint pid, float v) {
          ccPid = cast(int)pid;
          ccVal = v;
        }, null, null, null, null);
        break;
      }
    }
    assert(clickedSc && ccPid == 1 && ccVal > 0.08f && ccVal < 0.10f,
        "Expected Sidechain pad click to emit param 1 = 1/11");

    // Click and drag a breakpoint on the 2-bar curve canvas
    const int dragX = dlCcVol.canvasRc.middlex;
    const int dragY0 = dlCcVol.canvasRc.top + dp(14);
    const int dragY1 = dlCcVol.canvasRc.bottom - dp(16);
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left,
        MouseFlag.LButton, cast(short)dragX, cast(short)dragY0), ccRc, &model,
        &ccSlot, ccUi, 1, null, null, null, null, null);
    assert(ccUi.chronoDragPoint >= 0 && ccUi.chronoDragPoint < 9,
        "Expected canvas click to grab nearest breakpoint");
    const int grabbedIdx = ccUi.chronoDragPoint;
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.Move, MouseButton.None,
        MouseFlag.LButton, cast(short)dragX, cast(short)dragY1), ccRc, &model,
        &ccSlot, ccUi, 1, null, null, null, null, null);
    assert(ccUi.chronoVolPts[grabbedIdx] < 0.35f,
        "Expected dragging breakpoint downward to lower curve point Y value");
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonUp,
        MouseButton.Left, 0, cast(short)dragX, cast(short)dragY1), ccRc,
        &model, &ccSlot, ccUi, 1, null, null, null, null, null);
    assert(ccUi.chronoDragPoint == -1, "Expected ButtonUp to release breakpoint drag");
    drawBuiltinDevicePanel(ccBuf, ccRc, &model, &ccSlot, ccUi, FontRef.init);
  }

  // 15. v2.2 Phase 2: AetherVerb custom panel (routing selector, IR/FDN blend fader, Shimmer/Freeze/PD Sync)
  {
    PluginSlotState avSlot;
    avSlot.uri = "builtin://aetherverb";
    avSlot.name = "AetherVerb";
    assert(hasCustomBuiltinDeviceUi(&avSlot), "Expected custom AetherVerb device UI");
    BuiltinDeviceUiState avUi;
    Rect avRc = Rect(0, 32, 520, 322);
    auto avBuf = new ColorDrawBuf(520, 330);
    drawBuiltinDevicePanel(avBuf, avRc, &model, &avSlot, avUi, FontRef.init);
    const dlAv = buildBuiltinDeviceLayout(avRc, &avSlot, avUi, model.palette());
    assert(dlAv.pills.length >= 7,
        "Expected 4 routing pills + Freeze + Shimmer Pitch + PD Sync pills");
    assert(dlAv.sliders.length >= 1, "Expected IR/FDN vertical Blend fader");
    assert(dlAv.knobs.length >= 7, "Expected Decay/Damping/Shimmer/Mod/Pre-Delay/Ducking/Mix knobs");

    // Click 'Parallel' routing pill (index 1 -> param 0 = 1/3)
    int avPid = -1;
    float avVal = -1.0f;
    const auto parPill = dlAv.pills[1];
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left,
        MouseFlag.LButton, cast(short)parPill.rc.middlex, cast(short)parPill.rc
        .middley), avRc, &model, &avSlot, avUi, 1, (int t, int p, uint pid, float v) {
      avPid = cast(int)pid;
      avVal = v;
    }, null, null, null, null);
    assert(avPid == 0 && avVal > 0.30f && avVal < 0.36f,
        "Expected Parallel pill click to emit param 0 = 1/3");

    // Click Freeze toggle pill (param 6)
    avPid = -1;
    avVal = -1.0f;
    foreach (const ref pl; dlAv.pills) {
      if (pl.label == "Freeze") {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            avRc, &model, &avSlot, avUi, 1, (int t, int p, uint pid, float v) {
          avPid = cast(int)pid;
          avVal = v;
        }, null, null, null, null);
        break;
      }
    }
    assert(avPid == 6 && avVal > 0.5f, "Expected Freeze pill click to toggle param 6 on");

    // Drag IR/FDN Blend fader (param 1)
    avPid = -1;
    const auto blendSl = dlAv.sliders[0];
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left,
        MouseFlag.LButton, cast(short)blendSl.rc.middlex, cast(short)(blendSl.rc
        .top + dp(4))), avRc, &model, &avSlot, avUi, 1, (int t, int p, uint pid, float v) {
      avPid = cast(int)pid;
      avVal = v;
    }, null, null, null, null);
    assert(avPid == 1 && avVal > 0.7f, "Expected Blend fader click near top to emit param 1 > 0.7");
    drawBuiltinDevicePanel(avBuf, avRc, &model, &avSlot, avUi, FontRef.init);
  }

  // 16. v2.2 Phase 2: Kasset custom panel (tape deck aesthetic, Dual/Ping-Pong/M-S, Sync, 12 knobs)
  {
    PluginSlotState ksSlot;
    ksSlot.uri = "builtin://kasset";
    ksSlot.name = "Kasset";
    assert(hasCustomBuiltinDeviceUi(&ksSlot), "Expected custom Kasset device UI");
    BuiltinDeviceUiState ksUi;
    Rect ksRc = Rect(0, 32, 540, 332);
    auto ksBuf = new ColorDrawBuf(540, 340);
    drawBuiltinDevicePanel(ksBuf, ksRc, &model, &ksSlot, ksUi, FontRef.init);
    const dlKs = buildBuiltinDeviceLayout(ksRc, &ksSlot, ksUi, model.palette());
    assert(dlKs.pills.length >= 4, "Expected Dual/Ping-Pong/M-S routing pills + Sync toggle");
    assert(dlKs.knobs.length == 12, "Expected 12 Kasset knobs (Time L/R, FB, Sat, Wow, Flut, Diff, HP, LP, Res, Duck, Mix)");

    // Click 'Ping-Pong' pill (index 1 -> param 0 = 0.5)
    int ksPid = -1;
    float ksVal = -1.0f;
    const auto ppPill = dlKs.pills[1];
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left,
        MouseFlag.LButton, cast(short)ppPill.rc.middlex, cast(short)ppPill.rc
        .middley), ksRc, &model, &ksSlot, ksUi, 1, (int t, int p, uint pid, float v) {
      ksPid = cast(int)pid;
      ksVal = v;
    }, null, null, null, null);
    assert(ksPid == 0 && ksVal > 0.45f && ksVal < 0.55f,
        "Expected Ping-Pong pill click to emit param 0 = 0.5");

    // Click 'Sync' toggle pill (param 1)
    ksPid = -1;
    foreach (const ref pl; dlKs.pills) {
      if (pl.label == "Sync") {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            ksRc, &model, &ksSlot, ksUi, 1, (int t, int p, uint pid, float v) {
          ksPid = cast(int)pid;
          ksVal = v;
        }, null, null, null, null);
        break;
      }
    }
    assert(ksPid == 1 && ksVal < 0.5f, "Expected Sync pill click to toggle param 1 off");
    drawBuiltinDevicePanel(ksBuf, ksRc, &model, &ksSlot, ksUi, FontRef.init);
  }

  // 17. v2.2 Phase 2: DriftShift custom panel (Pitch/Freq/Ring tabs, LCD readout, MIDI Track, 6 knobs)
  {
    PluginSlotState dsSlot;
    dsSlot.uri = "builtin://driftshift";
    dsSlot.name = "DriftShift";
    assert(hasCustomBuiltinDeviceUi(&dsSlot), "Expected custom DriftShift device UI");
    BuiltinDeviceUiState dsUi;
    Rect dsRc = Rect(0, 32, 440, 292);
    auto dsBuf = new ColorDrawBuf(440, 300);
    drawBuiltinDevicePanel(dsBuf, dsRc, &model, &dsSlot, dsUi, FontRef.init);
    const dlDs = buildBuiltinDeviceLayout(dsRc, &dsSlot, dsUi, model.palette());
    assert(dlDs.pills.length >= 4, "Expected Pitch/Freq/Ring mode tabs + MIDI Track toggle");
    assert(dlDs.knobs.length == 6,
        "Expected Semitones, Fine, Formant, Freq Hz, Feedback, Mix knobs");

    // Click 'Ring' mode tab (index 2 -> param 0 = 1.0)
    int dsPid = -1;
    float dsVal = -1.0f;
    const auto ringPill = dlDs.pills[2];
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left,
        MouseFlag.LButton, cast(short)ringPill.rc.middlex, cast(short)ringPill.rc
        .middley), dsRc, &model, &dsSlot, dsUi, 1, (int t, int p, uint pid, float v) {
      dsPid = cast(int)pid;
      dsVal = v;
    }, null, null, null, null);
    assert(dsPid == 0 && dsVal > 0.95f, "Expected Ring mode tab click to emit param 0 = 1.0");

    // Click 'MIDI Track' toggle pill (param 5)
    dsPid = -1;
    dsVal = -1.0f;
    foreach (const ref pl; dlDs.pills) {
      if (pl.label == "MIDI Track") {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            dsRc, &model, &dsSlot, dsUi, 1, (int t, int p, uint pid, float v) {
          dsPid = cast(int)pid;
          dsVal = v;
        }, null, null, null, null);
        break;
      }
    }
    assert(dsPid == 5 && dsVal > 0.5f, "Expected MIDI Track pill click to toggle param 5 on");
    drawBuiltinDevicePanel(dsBuf, dsRc, &model, &dsSlot, dsUi, FontRef.init);
  }

  // 18. v2.2 Phase 3: PrismWT custom panel (dual WT canvases, Unison bar, Dual ZDF Filter A/B, 3 ADSR, 8-slot Mod Matrix)
  {
    PluginSlotState pwSlot;
    pwSlot.uri = "builtin://prism_wt";
    pwSlot.name = "PrismWT";
    assert(hasCustomBuiltinDeviceUi(&pwSlot), "Expected custom PrismWT device UI");
    BuiltinDeviceUiState pwUi;
    Rect pwRc = Rect(0, 32, 780, 472);
    auto pwBuf = new ColorDrawBuf(780, 480);
    drawBuiltinDevicePanel(pwBuf, pwRc, &model, &pwSlot, pwUi, FontRef.init);
    const dlPw = buildBuiltinDeviceLayout(pwRc, &pwSlot, pwUi, model.palette());
    assert(dlPw.pills.length >= 10, "Expected Osc A/B bank & warp pills, Filter routing pills, and Env 1/2/3 tab pills");
    assert(dlPw.knobs.length >= 16, "Expected Osc A/B, Unison, Dual Filter A/B, and ADSR knobs");

    // Click 'Analog' bank pill for Osc A (param 0 = 1/5 = 0.2)
    int pwPid = -1;
    float pwVal = -1.0f;
    foreach (const ref pl; dlPw.pills) {
      if (pl.label == "Analog" && pl.paramId == 0u) {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            pwRc, &model, &pwSlot, pwUi, 1, (int t, int p, uint pid, float v) {
          pwPid = cast(int)pid;
          pwVal = v;
        }, null, null, null, null);
        break;
      }
    }
    assert(pwPid == 0 && pwVal > 0.15f && pwVal < 0.25f,
        "Expected PrismWT Osc A Analog bank pill to emit param 0 = 0.2");

    // Click 'Parallel' filter routing pill (param 35 = 0.5)
    pwPid = -1;
    pwVal = -1.0f;
    foreach (const ref pl; dlPw.pills) {
      if (pl.label == "Parallel" && pl.paramId == 35u) {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            pwRc, &model, &pwSlot, pwUi, 1, (int t, int p, uint pid, float v) {
          pwPid = cast(int)pid;
          pwVal = v;
        }, null, null, null, null);
        break;
      }
    }
    assert(pwPid == 35 && pwVal > 0.45f && pwVal < 0.55f,
        "Expected PrismWT Parallel routing pill to emit param 35 = 0.5");

    // Switch ADSR envelope tab to Env 2
    foreach (const ref pl; dlPw.pills) {
      if (pl.label == "Env 2") {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            pwRc, &model, &pwSlot, pwUi, 1, null, null, null, null, null);
        break;
      }
    }
    assert(pwUi.prismEnvTab == 1, "Expected Env 2 pill click to switch prismEnvTab to 1");
    drawBuiltinDevicePanel(pwBuf, pwRc, &model, &pwSlot, pwUi, FontRef.init);
  }

  // 19. v2.2 Phase 3: Nebula custom panel (waveform + grain pos/spray overlay, Classic/Loop/Cloud, Live Capture)
  {
    PluginSlotState nbSlot;
    nbSlot.uri = "builtin://nebula";
    nbSlot.name = "Nebula";
    assert(hasCustomBuiltinDeviceUi(&nbSlot), "Expected custom Nebula device UI");
    BuiltinDeviceUiState nbUi;
    Rect nbRc = Rect(0, 32, 560, 352);
    auto nbBuf = new ColorDrawBuf(560, 360);
    drawBuiltinDevicePanel(nbBuf, nbRc, &model, &nbSlot, nbUi, FontRef.init);
    const dlNb = buildBuiltinDeviceLayout(nbRc, &nbSlot, nbUi, model.palette());
    assert(dlNb.pills.length >= 8, "Expected Classic/Loop/Cloud mode tabs, Hann/Tukey/Tri/Perc window pills, and Live Capture arm button");
    assert(dlNb.knobs.length >= 10,
        "Expected Position/Spray/Size/Density/Pitch/Pan Spread/Filter/Amp knobs");

    // Click 'Cloud' mode tab (param 0 = 1.0)
    int nbPid = -1;
    float nbVal = -1.0f;
    foreach (const ref pl; dlNb.pills) {
      if (pl.label == "Cloud") {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            nbRc, &model, &nbSlot, nbUi, 1, (int t, int p, uint pid, float v) {
          nbPid = cast(int)pid;
          nbVal = v;
        }, null, null, null, null);
        break;
      }
    }
    assert(nbPid == 0 && nbVal > 0.95f, "Expected Nebula Cloud tab click to emit param 0 = 1.0");

    // Click 'Live Cap' arm button (param 9 toggle)
    nbPid = -1;
    nbVal = -1.0f;
    foreach (const ref pl; dlNb.pills) {
      if (pl.label == "Live Cap") {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            nbRc, &model, &nbSlot, nbUi, 1, (int t, int p, uint pid, float v) {
          nbPid = cast(int)pid;
          nbVal = v;
        }, null, null, null, null);
        break;
      }
    }
    assert(nbPid == 9 && nbVal > 0.5f, "Expected Nebula Live Cap click to toggle param 9 on");
    drawBuiltinDevicePanel(nbBuf, nbRc, &model, &nbSlot, nbUi, FontRef.init);
  }

  // 20. v2.2 Phase 3: Resona custom panel (Exciter selector, String vs 16-Mode Modal, 16-mode bargraph)
  {
    PluginSlotState rsSlot;
    rsSlot.uri = "builtin://resona";
    rsSlot.name = "Resona";
    assert(hasCustomBuiltinDeviceUi(&rsSlot), "Expected custom Resona device UI");
    BuiltinDeviceUiState rsUi;
    Rect rsRc = Rect(0, 32, 560, 342);
    auto rsBuf = new ColorDrawBuf(560, 350);
    drawBuiltinDevicePanel(rsBuf, rsRc, &model, &rsSlot, rsUi, FontRef.init);
    const dlRs = buildBuiltinDeviceLayout(rsRc, &rsSlot, rsUi, model.palette());
    assert(dlRs.pills.length >= 10, "Expected String/16-Mode Modal toggle, Mallet/Pick/Noise/Bow exciters, and 4 Material pills");
    assert(dlRs.knobs.length >= 10, "Expected Exciter, Damping, Brightness, Decay, Inharmonicity, Spread, Width, Volume knobs");

    // Click '16-Mode' toggle pill (param 0 = 1.0)
    int rsPid = -1;
    float rsVal = -1.0f;
    foreach (const ref pl; dlRs.pills) {
      if (pl.label == "16-Mode") {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            rsRc, &model, &rsSlot, rsUi, 1, (int t, int p, uint pid, float v) {
          rsPid = cast(int)pid;
          rsVal = v;
        }, null, null, null, null);
        break;
      }
    }
    assert(rsPid == 0 && rsVal > 0.95f, "Expected Resona 16-Mode pill to emit param 0 = 1.0");

    // Click 'Bow' exciter pill (param 1 = 1.0)
    rsPid = -1;
    rsVal = -1.0f;
    foreach (const ref pl; dlRs.pills) {
      if (pl.label == "Bow") {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            rsRc, &model, &rsSlot, rsUi, 1, (int t, int p, uint pid, float v) {
          rsPid = cast(int)pid;
          rsVal = v;
        }, null, null, null, null);
        break;
      }
    }
    assert(rsPid == 1 && rsVal > 0.95f, "Expected Resona Bow pill to emit param 1 = 1.0");
    drawBuiltinDevicePanel(rsBuf, rsRc, &model, &rsSlot, rsUi, FontRef.init);
  }

  // 21. v2.2 Phase 3: Harmonia custom panel (128-partial spectrum bargraph, Spectral Filter curve, Prism/Harmonizer/Blur, Resynthesize)
  {
    PluginSlotState hmSlot;
    hmSlot.uri = "builtin://harmonia";
    hmSlot.name = "Harmonia";
    assert(hasCustomBuiltinDeviceUi(&hmSlot), "Expected custom Harmonia device UI");
    BuiltinDeviceUiState hmUi;
    Rect hmRc = Rect(0, 32, 580, 362);
    auto hmBuf = new ColorDrawBuf(580, 370);
    drawBuiltinDevicePanel(hmBuf, hmRc, &model, &hmSlot, hmUi, FontRef.init);
    const dlHm = buildBuiltinDeviceLayout(hmRc, &hmSlot, hmUi, model.palette());
    assert(dlHm.pills.length >= 1, "Expected Resynthesize action button pill");
    assert(dlHm.knobs.length >= 12,
        "Expected Spectral Filter, Prism, Harmonizer, Blur, Tilt, and Env knobs");

    // Click 'Resynthesize' action button (actionKind == 4 -> onLoadSample)
    bool resynthCalled = false;
    foreach (const ref pl; dlHm.pills) {
      if (pl.label == "Resynthesize") {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            hmRc, &model, &hmSlot, hmUi, 1, null, null, null, (int t, int p) {
          resynthCalled = true;
        }, null);
        break;
      }
    }
    assert(resynthCalled, "Expected Harmonia Resynthesize button to invoke onLoadSample hook");
    drawBuiltinDevicePanel(hmBuf, hmRc, &model, &hmSlot, hmUi, FontRef.init);
  }

  // 22. v2.2 Phase 4: Kumi Modular Rack custom panel (8 Macros, Parallel/Serial/3-Band routing, crossovers, chain solo/mute/gain/pan/PDC)
  {
    PluginSlotState kmSlot;
    kmSlot.uri = "builtin://kumi";
    kmSlot.name = "Kumi";
    assert(hasCustomBuiltinDeviceUi(&kmSlot), "Expected custom Kumi device UI");
    assert(resolveBuiltinDeviceKind(&kmSlot) == BuiltinDeviceKind.KUMI);
    BuiltinDeviceUiState kmUi;
    Rect kmRc = Rect(0, 32, 640, 392);
    auto kmBuf = new ColorDrawBuf(640, 400);
    drawBuiltinDevicePanel(kmBuf, kmRc, &model, &kmSlot, kmUi, FontRef.init);
    const dlKm = buildBuiltinDeviceLayout(kmRc, &kmSlot, kmUi, model.palette());
    assert(dlKm.knobs.length >= 12, "Expected 8 Macro knobs + Low-Mid/Mid-High crossover + Dry/Wet + Output Gain knobs");
    assert(dlKm.pills.length >= 10, "Expected Parallel/Serial/3-Band Split routing tabs, Enable, and per-chain Solo/Mute pills");

    // Sweep Macro 1 knob (param 0) via vertical mouse drag
    int kmPid = -1;
    float kmVal = -1.0f;
    const auto m1 = dlKm.knobs[0];
    assert(m1.paramId == 0u, "Expected first Kumi knob to be Macro 1 (param 0)");
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
        MouseButton.Left, MouseFlag.LButton, cast(short)m1.cx, cast(short)m1.cy), kmRc,
        &model, &kmSlot, kmUi, 1, (int t, int p, uint pid, float v) {
      kmPid = cast(int)pid;
      kmVal = v;
    }, null, null, null, null);
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.Move, MouseButton.None,
        MouseFlag.LButton, cast(short)m1.cx, cast(short)(m1.cy - 40)), kmRc,
        &model, &kmSlot, kmUi, 1, (int t, int p, uint pid, float v) {
      kmPid = cast(int)pid;
      kmVal = v;
    }, null, null, null, null);
    handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonUp,
        MouseButton.Left, 0, cast(short)m1.cx, cast(short)(m1.cy - 40)), kmRc,
        &model, &kmSlot, kmUi, 1, null, null, null, null, null);
    assert(kmPid == 0 && kmVal > 0.25f,
        "Expected dragging Kumi Macro 1 knob to emit param 0 > 0.25");

    // Click '3-Band Split' routing mode tab (param 8 = 1.0)
    kmPid = -1;
    kmVal = -1.0f;
    foreach (const ref pl; dlKm.pills) {
      if (pl.label == "3-Band Split") {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            kmRc, &model, &kmSlot, kmUi, 1, (int t, int p, uint pid, float v) {
          kmPid = cast(int)pid;
          kmVal = v;
        }, null, null, null, null);
        break;
      }
    }
    assert(kmPid == 8 && kmVal > 0.95f, "Expected clicking 3-Band Split tab to emit P_ROUTING_MODE (param 8) = 1.0");

    // Toggle Chain 1 Solo ('S') and Chain 2 Mute ('M')
    bool clickedSolo = false;
    bool clickedMute = false;
    foreach (const ref pl; dlKm.pills) {
      if (!clickedSolo && pl.label == "S" && pl.uiTabVal == 0) {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            kmRc, &model, &kmSlot, kmUi, 1, null, null, null, null, null);
        clickedSolo = true;
      } else if (!clickedMute && pl.label == "M" && pl.uiTabVal == 1) {
        handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
            MouseButton.Left,
            MouseFlag.LButton, cast(short)pl.rc.middlex, cast(short)pl.rc.middley),
            kmRc, &model, &kmSlot, kmUi, 1, null, null, null, null, null);
        clickedMute = true;
      }
    }
    assert(clickedSolo && kmUi.kumiChainSolo[0],
        "Expected clicking Chain 1 Solo pill to toggle kumiChainSolo[0]");
    assert(clickedMute && kmUi.kumiChainMute[1],
        "Expected clicking Chain 2 Mute pill to toggle kumiChainMute[1]");
    drawBuiltinDevicePanel(kmBuf, kmRc, &model, &kmSlot, kmUi, FontRef.init);
  }
}
