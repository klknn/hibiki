module gui_dplug.dplug_devices;

import core.stdc.math : cosf, expf, sinf;
import dplug.canvas : Canvas;
import dplug.graphics.color : RGBA;
import dplug.graphics.image : ImageRef;
import gui_d.transport_model : PluginSlotState, TransportModel;
import gui_dplug.dplug_theme : clamp01, DFontBank, DPalette, drawHardwareCard,
  drawLedDot, drawPbrKnob,
  drawRoundedRect, drawSegment, drawTextCenter, drawTextLeft, DRect, withAlpha;
import std.format : format;

/// Interactive hit-test entries emitted by non-Sylph synth/drum panels.
struct DeviceHitLists {
  struct DevKnobHit {
    DRect rc;
    uint paramId;
    float defaultVal;
  }

  struct DevPresetHit {
    DRect rc;
    int presetIdx;
  }

  struct DrumPadHit {
    DRect rc;
    int padIdx;
    uint midiNote;
  }

  DevKnobHit[] knobs;
  DevPresetHit[] presets;
  DrumPadHit[] pads;

  void clear() {
    knobs.length = 0;
    presets.length = 0;
    pads.length = 0;
  }
}

private float readPlugParam(const(PluginSlotState)* plug, uint pid, float defVal) pure nothrow @safe {
  if (plug is null)
    return defVal;
  foreach (const ref p; plug.params) {
    if (p.id == pid)
      return clamp01(p.currentValue);
  }
  return defVal;
}

private void renderHeaderAndPresets(ref Canvas c, ref ImageRef!RGBA surf,
    ref DFontBank fonts,
    ref const DPalette pal, const(PluginSlotState)* plug, DRect rc, string title,
    string subtitle,
    RGBA accent, const(string)[] presetNames, ref DeviceHitLists hits) {
  DRect hdr = DRect(rc.left + 8, rc.top + 6, rc.right - 8, rc.top + 30);
  const string heading = presetNames.length > 0 ? title : (title ~ "  //  " ~ subtitle);
  drawTextLeft(surf, fonts.bold, DRect(hdr.left, hdr.top, hdr.left + 210,
      hdr.bottom), heading, 12.5f, accent, 2.0f);

  // Preset strip on right
  const int nP = cast(int)presetNames.length;
  if (nP > 0) {
    const int pw = 92;
    const int gap = 4;
    const int totalW = nP * pw + (nP - 1) * gap;
    int px = hdr.right - totalW;
    if (px < hdr.left + 260)
      px = hdr.left + 260;
    const int curIdx = plug ? plug.presetIndex : 0;
    foreach (i; 0 .. nP) {
      if (px + pw > hdr.right + 2)
        break;
      DRect pr = DRect(px, hdr.top + 2, px + pw, hdr.bottom - 2);
      const bool on = i == curIdx;
      drawRoundedRect(c, pr, 3.0f, on ? accent : pal.bgControl, on ? accent
          : pal.borderSubtle, 1.0f);
      drawTextCenter(surf, fonts.bold, pr, presetNames[i], 8.5f, on ? RGBA(16,
          18, 22, 255) : pal.fgText);
      hits.presets ~= DeviceHitLists.DevPresetHit(pr, i);
      px += pw + gap;
    }
  }
}

private void renderKnobGrid(ref Canvas c, ref ImageRef!RGBA surf,
    ref DFontBank fonts,
    ref const DPalette pal, const(PluginSlotState)* plug, DRect area,
    const(uint)[] pids, const(string)[] labels, const(float)[] defs,
    const(RGBA)[] accents, int cols, ref DeviceHitLists hits) {
  const int n = cast(int)pids.length;
  if (n <= 0 || cols <= 0 || area.width < 40 || area.height < 40)
    return;
  const int rows = (n + cols - 1) / cols;
  const int cw = area.width / cols;
  const int ch = area.height / rows;
  float r = (cw - 18) * 0.42f;
  const float maxR = (ch - 32) * 0.42f;
  if (maxR < r)
    r = maxR;
  if (r > 20.0f)
    r = 20.0f;
  if (r < 10.0f)
    r = 10.0f;

  foreach (i; 0 .. n) {
    const int col = i % cols;
    const int row = i / cols;
    const int x0 = area.left + col * cw;
    const int y0 = area.top + row * ch;
    DRect cell = DRect(x0, y0, x0 + cw, y0 + ch);
    const float cx = cell.midX;
    const float cy = cell.midY;
    const float val = readPlugParam(plug, pids[i], defs[i]);
    const RGBA acc = accents[i % accents.length];
    drawPbrKnob(c, cx, cy, r, val, acc);
    drawTextCenter(surf, fonts.bold, DRect(cell.left, cast(int)(cy - r - 15),
        cell.right, cast(int)(cy - r - 2)), labels[i], 9.5f, pal.fgText);
    drawTextCenter(surf, fonts.regular, DRect(cell.left, cast(int)(cy + r + 3),
        cell.right, cast(int)(cy + r + 16)), format("%d%%",
        cast(int)(val * 100.0f + 0.5f)), 8.8f, pal.fgMuted);
    hits.knobs ~= DeviceHitLists.DevKnobHit(cell, pids[i], defs[i]);
  }
}

/// Renders Prism WT (Wavetable Synth) with live 3-layer morphing wavetable OLED + 12 PBR knobs.
void renderPrismWtPanel(ref Canvas c, ref ImageRef!RGBA surf, ref DFontBank fonts,
    ref const DPalette pal, const(PluginSlotState)* plug, DRect rc, ref DeviceHitLists hits) {
  drawHardwareCard(c, rc, pal.bgPanelTop, pal.bgPanelBot, pal.borderLight, 6.0f);
  auto presets = TransportModel.curatedPresetsForUri("builtin://prism_wt");
  renderHeaderAndPresets(c, surf, fonts, pal, plug, rc, "PRISM WT",
      "WAVETABLE MORPH SYNTHESIZER", pal.accentCyan, presets, hits);

  // Live 3D-style wavetable morph OLED
  DRect oled = DRect(rc.left + 10, rc.top + 38, rc.right - 10, rc.top + 190);
  drawHardwareCard(c, oled, pal.bgOled, pal.bgOled, pal.borderSubtle, 5.0f, true);
  const float morph = readPlugParam(plug, 0, 0.35f);
  const float warp = readPlugParam(plug, 1, 0.25f);
  const float cutoff = readPlugParam(plug, 5, 0.72f);

  // Draw 5 stacked perspective wavetable slices
  const int steps = 72;
  foreach (layer; 0 .. 5) {
    const float lf = cast(float)layer / 4.0f;
    const float baseY = oled.top + 36.0f + lf * 24.0f;
    const float amp = 22.0f + lf * 8.0f;
    RGBA col = layer == 4 ? pal.accentCyan : withAlpha(pal.accentBlue, cast(ubyte)(
        90 + layer * 35));
    float px = oled.left + 12.0f;
    float py = baseY;
    foreach (i; 0 .. steps) {
      const float t = cast(float)i / cast(float)(steps - 1);
      const float ph = t * 6.28318f * (1.0f + warp * 2.0f) + morph * 3.14f + lf * 0.6f;
      const float saw = sinf(ph) + 0.45f * sinf(ph * 2.0f) + 0.25f * morph * sinf(
          ph * 3.0f);
      const float nx = oled.left + 12.0f + t * (oled.width - 24.0f);
      const float ny = baseY - saw * amp * (0.45f + 0.55f * cutoff);
      if (i > 0) {
        drawSegment(c, px, py, nx, ny, layer == 4 ? 2.0f : 1.1f, col);
      }
      px = nx;
      py = ny;
    }
  }
  drawTextLeft(surf, fonts.bold, DRect(oled.left + 8, oled.top + 4,
      oled.left + 220, oled.top + 20), "WAVETABLE POSITION // WARP MATRIX",
      9.0f, pal.fgMuted, 2.0f);

  // 12 PBR knobs (2 rows x 6 cols)
  DRect kArea = DRect(rc.left + 10, oled.bottom + 10, rc.right - 10, rc.bottom - 10);
  drawHardwareCard(c, kArea, pal.bgCardTop, pal.bgCardBot, pal.borderSubtle, 5.0f);
  static immutable uint[12] PIDS = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11];
  static immutable string[12] LBLS = [
    "Morph", "Warp", "Sub", "Unison", "Detune", "Cutoff", "Reso", "Drive",
    "Attack", "Decay", "Sustain", "Release",
  ];
  static immutable float[12] DEFS = [
    0.35f, 0.25f, 0.30f, 0.50f, 0.28f, 0.72f, 0.22f, 0.18f, 0.08f, 0.42f, 0.74f,
    0.36f,
  ];
  const RGBA[6] ACCS = [
    pal.accentCyan, pal.accentCyan, pal.accentBlue, pal.accentBlue,
    pal.accentOrange, pal.accentGreen,
  ];
  renderKnobGrid(c, surf, fonts, pal, plug, DRect(kArea.left + 6, kArea.top + 6,
      kArea.right - 6, kArea.bottom - 6), PIDS, LBLS, DEFS, ACCS, 6, hits);
}

/// Renders Nebula (Granular Cloud Synth) with live grain scatter OLED + 12 PBR knobs.
void renderNebulaPanel(ref Canvas c, ref ImageRef!RGBA surf, ref DFontBank fonts,
    ref const DPalette pal, const(PluginSlotState)* plug, DRect rc, ref DeviceHitLists hits) {
  drawHardwareCard(c, rc, pal.bgPanelTop, pal.bgPanelBot, pal.borderLight, 6.0f);
  auto presets = TransportModel.curatedPresetsForUri("builtin://nebula");
  renderHeaderAndPresets(c, surf, fonts, pal, plug, rc, "NEBULA",
      "GRANULAR CLOUD & SHIMMER ENGINE", pal.accentPurple, presets, hits);

  DRect oled = DRect(rc.left + 10, rc.top + 38, rc.right - 10, rc.top + 190);
  drawHardwareCard(c, oled, pal.bgOled, pal.bgOled, pal.borderSubtle, 5.0f, true);
  const float pos = readPlugParam(plug, 0, 0.45f);
  const float spray = readPlugParam(plug, 1, 0.35f);
  const float density = readPlugParam(plug, 3, 0.62f);

  // Underlying sample envelope + glowing grain dots
  const float midY = oled.midY;
  foreach (i; 0 .. 80) {
    const float t = cast(float)i / 79.0f;
    const float gx = oled.left + 12.0f + t * (oled.width - 24.0f);
    const float env = 12.0f + 36.0f * expf(-((t - 0.5f) * (t - 0.5f)) * 5.0f) * (
        0.55f + 0.45f * sinf(t * 28.0f));
    c.fillStyle(withAlpha(pal.accentPurple, 70));
    c.fillRect(gx, midY - env, 2.0f, env * 2.0f);
  }
  // Playhead scan bar
  const float px = oled.left + 12.0f + pos * (oled.width - 24.0f);
  c.fillStyle(withAlpha(pal.accentCyan, 200));
  c.fillRect(px, oled.top + 8, 2.0f, oled.height - 16);

  // Scattered luminous grains around `pos`
  const int nGrains = 10 + cast(int)(density * 22.0f);
  foreach (g; 0 .. nGrains) {
    const float gf = cast(float)g / cast(float)nGrains;
    const float dx = sinf(gf * 41.3f) * spray * (oled.width * 0.28f);
    const float dy = cosf(gf * 27.7f) * (oled.height * 0.34f);
    float gx = px + dx;
    if (gx < oled.left + 10)
      gx = oled.left + 10;
    if (gx > oled.right - 10)
      gx = oled.right - 10;
    drawLedDot(c, gx, midY + dy, 3.0f + (g % 3), true, (g & 1) == 0 ?
        pal.accentPurple : pal.accentCyan);
  }
  drawTextLeft(surf, fonts.bold, DRect(oled.left + 8, oled.top + 4,
      oled.left + 220, oled.top + 20), "GRAIN CLOUD // DENSITY FIELD", 9.0f, pal
      .fgMuted, 2.0f);

  DRect kArea = DRect(rc.left + 10, oled.bottom + 10, rc.right - 10, rc.bottom - 10);
  drawHardwareCard(c, kArea, pal.bgCardTop, pal.bgCardBot, pal.borderSubtle, 5.0f);
  static immutable uint[12] PIDS = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11];
  static immutable string[12] LBLS = [
    "Position", "Spray", "Size", "Density", "Pitch", "Shimmer", "Feedback",
    "Cutoff", "Attack", "Release", "Space", "Mix",
  ];
  static immutable float[12] DEFS = [
    0.45f, 0.35f, 0.50f, 0.62f, 0.50f, 0.40f, 0.30f, 0.78f, 0.25f, 0.65f, 0.70f,
    0.80f,
  ];
  const RGBA[6] ACCS = [
    pal.accentPurple, pal.accentPurple, pal.accentCyan, pal.accentCyan,
    pal.accentAmber, pal.accentGreen,
  ];
  renderKnobGrid(c, surf, fonts, pal, plug, DRect(kArea.left + 6, kArea.top + 6,
      kArea.right - 6, kArea.bottom - 6), PIDS, LBLS, DEFS, ACCS, 6, hits);
}

/// Renders Resona (Modal Physical Modeling) with 12-partial modal resonator bars OLED + 12 PBR knobs.
void renderResonaPanel(ref Canvas c, ref ImageRef!RGBA surf, ref DFontBank fonts,
    ref const DPalette pal, const(PluginSlotState)* plug, DRect rc, ref DeviceHitLists hits) {
  drawHardwareCard(c, rc, pal.bgPanelTop, pal.bgPanelBot, pal.borderLight, 6.0f);
  auto presets = TransportModel.curatedPresetsForUri("builtin://resona");
  renderHeaderAndPresets(c, surf, fonts, pal, plug, rc, "RESONA",
      "MODAL PHYSICAL MODELING ENGINE", pal.accentAmber, presets, hits);

  DRect oled = DRect(rc.left + 10, rc.top + 38, rc.right - 10, rc.top + 190);
  drawHardwareCard(c, oled, pal.bgOled, pal.bgOled, pal.borderSubtle, 5.0f, true);
  const float bright = readPlugParam(plug, 1, 0.64f);
  const float damp = readPlugParam(plug, 4, 0.28f);
  const float inharm = readPlugParam(plug, 6, 0.18f);

  const int nModes = 16;
  const float bw = cast(float)(oled.width - 36) / cast(float)nModes;
  foreach (m; 0 .. nModes) {
    const float mf = cast(float)m / cast(float)(nModes - 1);
    const float amp = expf(-mf * (1.2f + damp * 2.5f)) * (0.45f + 0.55f * bright);
    const float bh = amp * (oled.height - 34.0f);
    const float x = oled.left + 18.0f + m * bw + inharm * mf * 10.0f;
    if (x + bw - 6 > oled.right - 8)
      break;
    c.fillStyle(withAlpha(pal.accentAmber, 60));
    c.fillRect(x, oled.bottom - 12 - bh, bw - 6, bh);
    c.fillStyle(pal.accentAmber);
    c.fillRect(x, oled.bottom - 12 - bh, bw - 6, 3.0f);
  }
  drawTextLeft(surf, fonts.bold, DRect(oled.left + 8, oled.top + 4,
      oled.left + 240, oled.top + 20), "MODAL RESONATOR BANK // 16 PARTIALS",
      9.0f, pal.fgMuted, 2.0f);

  DRect kArea = DRect(rc.left + 10, oled.bottom + 10, rc.right - 10, rc.bottom - 10);
  drawHardwareCard(c, kArea, pal.bgCardTop, pal.bgCardBot, pal.borderSubtle, 5.0f);
  static immutable uint[12] PIDS = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11];
  static immutable string[12] LBLS = [
    "Exciter", "Bright", "Material", "Struct", "Damp", "Decay", "Inharm",
    "Pos", "Body", "Tone", "Space", "Level",
  ];
  static immutable float[12] DEFS = [
    0.55f, 0.64f, 0.42f, 0.50f, 0.28f, 0.62f, 0.18f, 0.40f, 0.58f, 0.66f, 0.34f,
    0.80f,
  ];
  const RGBA[6] ACCS = [
    pal.accentAmber, pal.accentAmber, pal.accentOrange, pal.accentOrange,
    pal.accentCyan, pal.accentGreen,
  ];
  renderKnobGrid(c, surf, fonts, pal, plug, DRect(kArea.left + 6, kArea.top + 6,
      kArea.right - 6, kArea.bottom - 6), PIDS, LBLS, DEFS, ACCS, 6, hits);
}

/// Renders Harmonia (Additive Harmonic Synth) with 16-harmonic additive bars OLED + 12 PBR knobs.
void renderHarmoniaPanel(ref Canvas c, ref ImageRef!RGBA surf, ref DFontBank fonts,
    ref const DPalette pal, const(PluginSlotState)* plug, DRect rc, ref DeviceHitLists hits) {
  drawHardwareCard(c, rc, pal.bgPanelTop, pal.bgPanelBot, pal.borderLight, 6.0f);
  auto presets = TransportModel.curatedPresetsForUri("builtin://harmonia");
  renderHeaderAndPresets(c, surf, fonts, pal, plug, rc, "HARMONIA",
      "ADDITIVE SPECTRAL SYNTHESIZER", pal.accentGreen, presets, hits);

  DRect oled = DRect(rc.left + 10, rc.top + 38, rc.right - 10, rc.top + 190);
  drawHardwareCard(c, oled, pal.bgOled, pal.bgOled, pal.borderSubtle, 5.0f, true);
  const float oddEven = readPlugParam(plug, 0, 0.50f);
  const float tilt = readPlugParam(plug, 1, 0.60f);
  const float formant = readPlugParam(plug, 4, 0.42f);

  const int nHarm = 24;
  const float bw = cast(float)(oled.width - 32) / cast(float)nHarm;
  foreach (h; 0 .. nHarm) {
    const float hf = cast(float)h / cast(float)(nHarm - 1);
    const float parity = ((h & 1) == 0) ? (1.0f - oddEven * 0.65f) : (0.35f + oddEven * 0.65f);
    const float fPeak = 0.65f + 0.35f * cosf((hf - formant) * 6.28f);
    const float amp = expf(-hf * (2.4f - tilt * 1.6f)) * parity * fPeak;
    const float bh = clamp01(amp) * (oled.height - 34.0f);
    const float x = oled.left + 16.0f + h * bw;
    c.fillStyle((h & 1) == 0 ? pal.accentGreen : pal.accentCyan);
    c.fillRect(x, oled.bottom - 12 - bh, bw - 3, bh);
  }
  drawTextLeft(surf, fonts.bold, DRect(oled.left + 8, oled.top + 4,
      oled.left + 240, oled.top + 20),
      "ADDITIVE HARMONIC SPECTRUM // 24 PARTIALS", 9.0f, pal.fgMuted, 2.0f);

  DRect kArea = DRect(rc.left + 10, oled.bottom + 10, rc.right - 10, rc.bottom - 10);
  drawHardwareCard(c, kArea, pal.bgCardTop, pal.bgCardBot, pal.borderSubtle, 5.0f);
  static immutable uint[12] PIDS = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11];
  static immutable string[12] LBLS = [
    "Odd/Evn", "Tilt", "Harmonic", "Stretch", "Formant", "Blur", "Sub",
    "Cutoff", "Attack", "Decay", "Release", "Gain",
  ];
  static immutable float[12] DEFS = [
    0.50f, 0.60f, 0.72f, 0.14f, 0.42f, 0.22f, 0.30f, 0.80f, 0.12f, 0.45f, 0.50f,
    0.78f,
  ];
  const RGBA[6] ACCS = [
    pal.accentGreen, pal.accentGreen, pal.accentCyan, pal.accentCyan,
    pal.accentPurple, pal.accentAmber,
  ];
  renderKnobGrid(c, surf, fonts, pal, plug, DRect(kArea.left + 6, kArea.top + 6,
      kArea.right - 6, kArea.bottom - 6), PIDS, LBLS, DEFS, ACCS, 6, hits);
}

/// Renders DR-8 Drum Machine (4x4 illuminated velocity pads + right-side pad inspector knobs).
void renderDrumMachinePanel(ref Canvas c, ref ImageRef!RGBA surf,
    ref DFontBank fonts,
    ref const DPalette pal, const(PluginSlotState)* plug, DRect rc,
    int selectedPad, ref DeviceHitLists hits) {
  drawHardwareCard(c, rc, pal.bgPanelTop, pal.bgPanelBot, pal.borderLight, 6.0f);
  DRect hdr = DRect(rc.left + 8, rc.top + 6, rc.right - 8, rc.top + 30);
  drawTextLeft(surf, fonts.bold, DRect(hdr.left, hdr.top, hdr.right,
      hdr.bottom), "DR-8  //  16-PAD ANALOG & SAMPLE DRUM MACHINE", 12.0f, pal
      .accentOrange, 2.0f);

  static immutable string[16] PAD_NAMES = [
    "KICK 909", "SNARE", "CLAP", "RIMSHOT", "CH HAT", "OH HAT", "TOM LO",
    "TOM MID", "TOM HI", "CRASH", "RIDE", "PERC 1", "PERC 2", "COWBELL", "SHAKER",
    "FX HIT",
  ];
  const RGBA[4] ROW_COLS = [
    pal.accentOrange, pal.accentCyan, pal.accentGreen, pal.accentPurple,
  ];

  // Left: 4x4 Pad Matrix (62% width)
  const int padAreaW = ((rc.width - 28) * 62) / 100;
  DRect padArea = DRect(rc.left + 10, rc.top + 36, rc.left + 10 + padAreaW, rc
      .bottom - 10);
  const int gap = 6;
  const int pw = (padArea.width - gap * 3) / 4;
  const int ph = (padArea.height - gap * 3) / 4;

  foreach (p; 0 .. 16) {
    const int col = p % 4;
    const int row = p / 4;
    DRect pr = DRect(padArea.left + col * (pw + gap), padArea.top + row * (ph + gap),
        padArea.left + col * (pw + gap) + pw, padArea.top + row * (ph + gap) + ph);
    const bool sel = p == selectedPad;
    const RGBA colAcc = ROW_COLS[row];
    drawHardwareCard(c, pr, sel ? withAlpha(colAcc, 80) : pal.bgCardTop,
        pal.bgCardBot, sel ? colAcc : pal.borderSubtle, 5.0f);
    c.fillStyle(colAcc);
    c.fillRect(pr.left + 4, pr.top + 4, pr.width - 8, 3.0f);
    drawTextCenter(surf, fonts.bold, DRect(pr.left, pr.midY - 12, pr.right,
        pr.midY + 4), PAD_NAMES[p], 10.5f, pal.fgText);
    drawTextCenter(surf, fonts.regular, DRect(pr.left, pr.midY + 6, pr.right,
        pr.bottom - 4), format("NOTE %d", 36 + p), 8.5f, pal.fgMuted);
    hits.pads ~= DeviceHitLists.DrumPadHit(pr, p, cast(uint)(36 + p));
  }

  // Right: Selected Pad Inspector + 4 PBR Knobs
  DRect insp = DRect(padArea.right + 8, rc.top + 36, rc.right - 10, rc.bottom - 10);
  drawHardwareCard(c, insp, pal.bgCardTop, pal.bgCardBot, pal.borderSubtle, 5.0f);
  const int sp = (selectedPad >= 0 && selectedPad < 16) ? selectedPad : 0;
  drawTextLeft(surf, fonts.bold, DRect(insp.left + 8, insp.top + 6,
      insp.right - 8, insp.top + 24), format("PAD %d — %s", sp + 1,
      PAD_NAMES[sp]), 11.0f, pal.accentOrange, 2.0f);

  // Pad transient preview OLED
  DRect pOled = DRect(insp.left + 8, insp.top + 28, insp.right - 8, insp.top + 132);
  drawHardwareCard(c, pOled, pal.bgOled, pal.bgOled, pal.borderSubtle, 4.0f, true);
  const float midY = pOled.midY;
  foreach (i; 0 .. 64) {
    const float t = cast(float)i / 63.0f;
    const float env = expf(-t * (4.0f + (sp % 4) * 1.8f));
    const float s = env * sinf(t * (26.0f + sp * 4.0f));
    const float h = (s < 0 ? -s : s) * 38.0f;
    c.fillStyle(pal.accentOrange);
    c.fillRect(pOled.left + 6 + t * (pOled.width - 12), midY - h, 2.0f, h * 2.0f + 1.0f);
  }

  static immutable uint[4] PIDS = [0, 1, 2, 3];
  static immutable string[4] LBLS = ["Volume", "Pan", "Tune", "Decay"];
  static immutable float[4] DEFS = [0.82f, 0.50f, 0.50f, 0.48f];
  const RGBA[4] ACCS = [
    pal.accentOrange, pal.accentCyan, pal.accentAmber, pal.accentGreen
  ];
  renderKnobGrid(c, surf, fonts, pal, plug, DRect(insp.left + 6,
      pOled.bottom + 12, insp.right - 6, insp.bottom - 10), PIDS, LBLS, DEFS, ACCS,
      2, hits);
}

/// Renders a clean generic auto-grid of PBR knobs for any other built-in or VST3 plugin.
void renderGenericDevicePanel(ref Canvas c, ref ImageRef!RGBA surf,
    ref DFontBank fonts,
    ref const DPalette pal, const(PluginSlotState)* plug, DRect rc, ref DeviceHitLists hits) {
  drawHardwareCard(c, rc, pal.bgPanelTop, pal.bgPanelBot, pal.borderLight, 6.0f);
  const string title = plug ? plug.name : "PLUGIN DEVICE";
  DRect hdr = DRect(rc.left + 8, rc.top + 6, rc.right - 8, rc.top + 30);
  drawTextLeft(surf, fonts.bold, hdr, title ~ "  //  STUDIO DEVICE", 12.0f, pal
      .accentCyan, 2.0f);

  uint[] pids;
  string[] lbls;
  float[] defs;
  if (plug && plug.params.length > 0) {
    foreach (const ref p; plug.params) {
      pids ~= p.id;
      lbls ~= p.name.length > 0 ? p.name : format("P%d", p.id);
      defs ~= p.defaultValue;
      if (pids.length >= 12)
        break;
    }
  } else {
    pids = [0, 1, 2, 3, 4, 5];
    lbls = ["Drive", "Tone", "Cutoff", "Reso", "Space", "Mix"];
    defs = [0.4f, 0.5f, 0.7f, 0.25f, 0.35f, 0.75f];
  }
  const RGBA[4] ACCS = [
    pal.accentCyan, pal.accentOrange, pal.accentGreen, pal.accentPurple
  ];
  renderKnobGrid(c, surf, fonts, pal, plug, DRect(rc.left + 12, rc.top + 40,
      rc.right - 12, rc.bottom - 12), pids, lbls, defs, ACCS, 6, hits);
}
