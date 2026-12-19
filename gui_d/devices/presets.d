module gui_d.devices.presets;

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

package immutable float[71][6] SYLPH_PRESETS = [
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
// Per-Device User Preset Persistence (~/.hibiki/presets/<device>/*.json)
// =========================================================================

private string sanitizePresetSlug(string raw) pure nothrow @safe {
  char[] outBuf;
  foreach (char ch; raw) {
    if ((ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || (ch >= '0' &&
        ch <= '9') || ch == '_' || ch == '-') {
      outBuf ~= ch;
    } else if (ch == ' ' || ch == '/' || ch == ':') {
      if (outBuf.length > 0 && outBuf[$ - 1] != '_')
        outBuf ~= '_';
    }
  }
  return outBuf.length > 0 ? outBuf.idup : "device";
}

/// Resolves the per-device user preset directory (`~/.hibiki/presets/<uri_slug>`).
string userDevicePresetDir(string pluginUri, string baseDirOverride = "") {
  import std.path : buildPath;
  import std.process : environment;

  string root = baseDirOverride;
  if (root.length == 0) {
    string home = environment.get("HOME", environment.get("USERPROFILE", ""));
    root = home.length > 0 ? buildPath(home, ".hibiki", "presets") : ".hibiki_presets";
  }
  return buildPath(root, sanitizePresetSlug(pluginUri));
}

/// Saves current plugin parameters as a named JSON user preset.
bool saveUserDevicePreset(const(PluginSlotState)* plug, string presetName,
    string baseDirOverride = "") {
  import std.file : mkdirRecurse, write;
  import std.json : JSONValue;
  import std.path : buildPath;

  if (!plug || plug.uri.length == 0 || presetName.length == 0)
    return false;
  try {
    const string dir = userDevicePresetDir(plug.uri, baseDirOverride);
    mkdirRecurse(dir);
    JSONValue paramsObj = JSONValue(cast(JSONValue[string])null);
    foreach (const ref pm; plug.params) {
      paramsObj[format("%u", pm.id)] = JSONValue(cast(double)pm.currentValue);
    }
    JSONValue root = JSONValue([
      "uri": JSONValue(plug.uri),
      "name": JSONValue(presetName),
      "params": paramsObj,
    ]);
    const string filePath = buildPath(dir, sanitizePresetSlug(presetName) ~ ".json");
    write(filePath, root.toPrettyString() ~ "\n");
    return true;
  } catch (Exception) {
    return false;
  }
}

/// Lists saved user preset names for `pluginUri`, sorted alphabetically.
string[] listUserDevicePresets(string pluginUri, string baseDirOverride = "") {
  import std.algorithm : endsWith, sort;
  import std.file : dirEntries, exists, isDir, readText, SpanMode;
  import std.json : JSONType, parseJSON;
  import std.path : baseName, stripExtension;

  string[] names;
  if (pluginUri.length == 0)
    return names;
  const string dir = userDevicePresetDir(pluginUri, baseDirOverride);
  if (!exists(dir) || !isDir(dir))
    return names;
  try {
    foreach (entry; dirEntries(dir, "*.json", SpanMode.shallow)) {
      string disp = stripExtension(baseName(entry.name));
      try {
        auto j = parseJSON(readText(entry.name));
        if (j.type == JSONType.object && "name" in j && j["name"].type == JSONType
            .string) {
          disp = j["name"].str;
        }
      } catch (Exception) {
      }
      if (disp.length > 0)
        names ~= disp;
    }
    names.sort();
  } catch (Exception) {
  }
  return names;
}

/// Loads a saved user preset by name, firing `onSetParam` (and updating `plug.params` if `applyLocal`).
bool loadUserDevicePreset(PluginSlotState* plug, string presetName,
    bool applyLocal,
    void delegate(uint paramId, float value) onSetParam, string baseDirOverride = "") {
  import std.conv : to;
  import std.file : exists, readText;
  import std.json : JSONType, parseJSON;
  import std.path : buildPath;

  if (!plug || plug.uri.length == 0 || presetName.length == 0)
    return false;
  const string filePath = buildPath(userDevicePresetDir(plug.uri,
      baseDirOverride), sanitizePresetSlug(presetName) ~ ".json");
  if (!exists(filePath))
    return false;
  try {
    auto j = parseJSON(readText(filePath));
    if (j.type != JSONType.object || !("params" in j) || j["params"].type != JSONType
        .object)
      return false;
    foreach (k, v; j["params"].object) {
      uint pid = to!uint(k);
      float fval = (v.type == JSONType.float_) ? cast(float)v.floating
        : (v.type == JSONType.integer ?
            cast(float)v.integer : (v.type == JSONType.uinteger ? cast(float)v
              .uinteger : 0.5f));
      fval = clamp01(fval);
      if (applyLocal) {
        writePlugParam(plug, pid, fval, fval);
      }
      if (onSetParam !is null) {
        onSetParam(pid, fval);
      }
    }
    return true;
  } catch (Exception) {
    return false;
  }
}

/// Deletes a saved user preset by name; returns true if removed.
bool deleteUserDevicePreset(string pluginUri, string presetName, string baseDirOverride = "") {
  import std.file : exists, remove;
  import std.path : buildPath;

  if (pluginUri.length == 0 || presetName.length == 0)
    return false;
  const string filePath = buildPath(userDevicePresetDir(pluginUri,
      baseDirOverride), sanitizePresetSlug(presetName) ~ ".json");
  if (!exists(filePath))
    return false;
  try {
    remove(filePath);
    return true;
  } catch (Exception) {
    return false;
  }
}
