module gui_dplug.dplug_daw_view;

import core.stdc.math : expf, powf, sinf, tanhf;
import dplug.canvas : Canvas;
import dplug.graphics.color : RGBA;
import dplug.graphics.image : ImageRef, OwnedImage, toRef;
import gui_d.transport_model : ChannelState, ParamItemState, PlaybackMode,
  PluginSlotState, TransportModel;
import gui_dplug.dplug_theme : clamp01, DFontBank, DPalette, drawHardwareCard,
  drawLedDot, drawPbrKnob,
  drawRoundedRect, drawSegment,
  drawTextCenter, drawTextLeft, drawVerticalFaderBar, DRect, withAlpha;
import std.format : format;

/// Curated factory presets for Sylph v2 (`builtin://sylph`), matching `builtin_sylph.d`.
public immutable string[6] DPLUG_SYLPH_PRESET_NAMES = [
  "Trance Lead", "Hard Kick", "909 Punch", "Pluck", "Hive Pad", "Psy Bass",
];

public immutable float[71][6] DPLUG_SYLPH_PRESETS = [
  [
    0.00f, 0.50f, 0.50f, 1.00f, 0.38f, 0.88f, 0.00f, 0.86f, 0.00f, 0.70f,
    0.22f, 0.18f, 0.72f, 0.15f, 0.72f, 0.78f, 0.58f, 0.10f, 0.70f, 0.44f,
    0.58f, 0.00f, 0.75f, 0.50f, 0.67f, 0.46f, 0.92f, 0.00f, 0.58f, 0.35f,
    0.84f, 0.28f, 0.12f, 0.64f, 0.12f, 0.68f, 0.72f, 0.56f, 0.08f, 0.66f,
    0.40f, 0.56f, 0.00f, 0.50f, 0.24f, 0.08f, 0.50f, 0.25f, 0.25f, 0.32f,
    0.05f, 0.12f, 0.00f, 0.06f, 0.75f, 0.00f, 0.20f, 0.60f, 0.25f, 1.00f,
    0.35f, 0.55f, 0.36f, 1.00f, 0.58f, 0.44f, 0.32f, 1.00f, 0.72f, 0.28f, 0.30f,
  ],
  [
    0.85f, 0.50f, 0.50f, 0.00f, 0.00f, 0.00f, 1.00f, 0.96f, 0.00f, 0.42f,
    0.18f, 0.54f, 0.82f, 0.00f, 0.64f, 0.00f, 0.44f, 0.00f, 0.55f, 0.10f,
    0.42f, 0.55f, 0.50f, 0.50f, 0.00f, 0.00f, 0.00f, 1.00f, 0.42f, 0.62f,
    0.56f, 0.34f, 0.62f, 0.78f, 0.00f, 0.38f, 0.00f, 0.30f, 0.00f, 0.36f,
    0.00f, 0.28f, 0.00f, 0.85f, 0.56f, 0.58f, 0.94f, 0.36f, 0.16f, 0.20f,
    0.00f, 0.00f, 0.50f, 0.00f, 0.84f, 1.00f, 0.52f, 0.42f, 0.58f, 0.00f,
    0.30f, 0.40f, 0.20f, 0.00f, 0.40f, 0.30f, 0.20f, 0.00f, 0.40f, 0.50f, 0.15f,
  ],
  [
    0.85f, 0.25f, 0.50f, 0.00f, 0.00f, 0.00f, 1.00f, 0.94f, 0.00f, 0.38f,
    0.24f, 0.64f, 0.84f, 0.00f, 0.68f, 0.00f, 0.48f, 0.00f, 0.58f, 0.08f,
    0.45f, 0.28f, 0.25f, 0.50f, 0.00f, 0.00f, 0.00f, 1.00f, 0.32f, 0.62f,
    0.52f, 0.30f, 0.68f, 0.76f, 0.00f, 0.42f, 0.00f, 0.32f, 0.00f, 0.40f,
    0.00f, 0.30f, 0.00f, 0.50f, 0.38f, 0.48f, 0.88f, 0.44f, 0.28f, 0.18f,
    0.00f, 0.00f, 0.50f, 0.00f, 0.84f, 1.00f, 0.58f, 0.38f, 0.62f, 0.00f,
    0.30f, 0.40f, 0.20f, 0.00f, 0.40f, 0.30f, 0.20f, 0.00f, 0.40f, 0.50f, 0.15f,
  ],
  [
    0.00f, 0.50f, 0.50f, 0.67f, 0.32f, 0.78f, 0.00f, 0.82f, 0.00f, 0.28f,
    0.26f, 0.16f, 0.90f, 0.00f, 0.68f, 0.08f, 0.56f, 0.00f, 0.62f, 0.10f,
    0.54f, 0.28f, 0.75f, 0.50f, 0.50f, 0.38f, 0.82f, 0.00f, 0.48f, 0.35f,
    0.42f, 0.22f, 0.14f, 0.86f, 0.00f, 0.58f, 0.04f, 0.48f, 0.00f, 0.54f,
    0.06f, 0.46f, 0.00f, 0.50f, 0.18f, 0.05f, 0.54f, 0.18f, 0.10f, 0.38f,
    0.00f, 0.08f, 0.00f, 0.00f, 0.78f, 0.00f, 0.20f, 0.55f, 0.20f, 1.00f,
    0.30f, 0.48f, 0.30f, 1.00f, 0.62f, 0.48f, 0.46f, 1.00f, 0.76f, 0.26f, 0.34f,
  ],
  [
    0.00f, 0.50f, 0.50f, 1.00f, 0.54f, 1.00f, 0.00f, 0.76f, 0.00f, 0.54f,
    0.18f, 0.12f, 0.64f, 0.68f, 0.80f, 0.84f, 0.72f, 0.64f, 0.78f, 0.52f,
    0.70f, 0.00f, 0.50f, 0.65f, 1.00f, 0.48f, 1.00f, 0.00f, 0.62f, 0.62f,
    0.66f, 0.28f, 0.10f, 0.58f, 0.74f, 0.82f, 0.80f, 0.74f, 0.68f, 0.80f,
    0.48f, 0.72f, 0.35f, 0.50f, 0.30f, 0.12f, 0.50f, 0.20f, 0.25f, 0.24f,
    0.08f, 0.28f, 0.00f, 0.18f, 0.72f, 0.00f, 0.15f, 0.50f, 0.15f, 1.00f,
    0.28f, 0.68f, 0.52f, 1.00f, 0.55f, 0.40f, 0.26f, 1.00f, 0.86f, 0.22f, 0.52f,
  ],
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

struct KnobHit {
  DRect rc;
  float cx;
  float cy;
  float r;
  uint paramId;
  float defaultVal;
  string label;
  string readout;
  RGBA accent;
}

struct SliderHit {
  DRect rc;
  uint paramId;
  float defaultVal;
  string label;
  RGBA accent;
}

struct PillHit {
  DRect rc;
  string label;
  bool active;
  RGBA activeCol;
  int kind; // 0=setParam, 1=toggleParam, 2=transport, 3=fxTab, 4=fxPower, 5=presetPrev, 6=presetNext, 7=presetMenu, 8=addSylph, 9=auditionNote, 10=patSong
  uint paramId;
  float targetVal;
  int auxIdx;
}

struct MixerStripHit {
  int trackIdx;
  DRect faderRc;
  DRect muteRc;
  DRect soloRc;
}

/// Interactive callbacks bridging `DplugDawView` to `EngineProcessClient` (`hbk-play`).
struct DplugDawCallbacks {
  void delegate(int action) onTransport; // 0=play, 1=stop, 2=rec
  void delegate(double bpm) onSetBpm;
  void delegate(PlaybackMode mode) onSetPlaybackMode;
  void delegate(int trackIdx, int pluginIdx, uint paramId, float value) onSetParam;
  void delegate(int chIdx, int stepIdx, bool active) onStepToggle;
  void delegate(int trackIdx, float vol) onMixerVolume;
  void delegate(int trackIdx, bool mute) onMixerMute;
  void delegate(int trackIdx, bool solo) onMixerSolo;
  void delegate() onAddSylphChannel;
  void delegate(int chIdx, uint midiNote) onAuditionNote;
}

/// Complete `dplug:canvas`-rendered DAW shell (Toolbar + Channel Strip + Sylph v2 + Studio Mixer).
class DplugDawView {
  TransportModel* model;
  DplugDawCallbacks cb;
  DPalette pal;
  DFontBank fonts;

  int selectedFxTab = 0; // 0=DIST, 1=CHORUS, 2=DELAY, 3=REVERB
  bool presetDropdownOpen = false;
  int hoverX = -1;
  int hoverY = -1;

  // Active drag state
  int dragKind = 0; // 0=none, 1=knob, 2=slider, 3=mixerFader, 4=bpm
  uint dragParamId = 0;
  float dragDefaultVal = 0.5f;
  float dragStartVal = 0.0f;
  int dragStartY = 0;
  DRect dragTrackRc;
  int dragMixerTrack = -1;

  // Cached hit regions rebuilt on every render/layout
  KnobHit[] knobs;
  SliderHit[] sliders;
  PillHit[] pills;
  MixerStripHit[] mixerStrips;
  DRect bpmRc;
  DRect presetBoxRc;
  DRect[] presetItemRcs;
  DRect[] channelRowRcs;
  DRect[16] stepRcs;

  this(TransportModel* m) {
    model = m;
    fonts.ensureLoaded();
  }

  /// Returns active channel's generator plugin slot (or null).
  PluginSlotState* activeGenerator() @safe {
    if (!model || model.channels.length == 0)
      return null;
    int idx = model.selectedChannelIndex;
    if (idx < 0 || idx >= cast(int)model.channels.length)
      idx = 0;
    return &model.channels[idx].generatorPlugin;
  }

  int activeGeneratorTrackIdx() const pure nothrow @safe {
    if (!model || model.channels.length == 0)
      return 100;
    int idx = model.selectedChannelIndex;
    if (idx < 0 || idx >= cast(int)model.channels.length)
      idx = 0;
    return 100 + idx;
  }

  private static float readParam(const(PluginSlotState)* plug, uint id, float fallback) pure nothrow @safe {
    if (!plug)
      return fallback;
    foreach (const ref pm; plug.params) {
      if (pm.id == id)
        return clamp01(pm.currentValue);
    }
    return fallback;
  }

  private static void writeParam(PluginSlotState* plug, uint id, float val, float defVal = 0.5f) @safe {
    if (!plug)
      return;
    const float v = clamp01(val);
    foreach (ref pm; plug.params) {
      if (pm.id == id) {
        pm.currentValue = v;
        return;
      }
    }
    plug.params ~= ParamItemState(id, format("P%d", id), clamp01(defVal), v);
  }

  /// Applies Sylph preset `presetIdx` (0..5) and notifies engine via `cb.onSetParam`.
  void applySylphPreset(int presetIdx) {
    auto plug = activeGenerator();
    if (!plug)
      return;
    const int idx = ((presetIdx % 6) + 6) % 6;
    plug.presetIndex = idx;
    const int trk = activeGeneratorTrackIdx();
    foreach (uint pid; 0 .. 71) {
      const float pv = DPLUG_SYLPH_PRESETS[idx][pid];
      writeParam(plug, pid, pv, DPLUG_SYLPH_PRESETS[0][pid]);
      if (cb.onSetParam !is null)
        cb.onSetParam(trk, plug.pluginIndex, pid, pv);
    }
    if (model)
      model.hintText = format("Sylph Preset: %s", DPLUG_SYLPH_PRESET_NAMES[idx]);
  }

  private void emitParam(uint pid, float val, float defVal) {
    auto plug = activeGenerator();
    if (!plug)
      return;
    const float nv = clamp01(val);
    writeParam(plug, pid, nv, defVal);
    if (cb.onSetParam !is null) {
      cb.onSetParam(activeGeneratorTrackIdx(), plug.pluginIndex, pid, nv);
    }
  }

  private void addKnobRow(DRect area, const(PluginSlotState)* plug,
      const(uint)[] pids, const(string)[] labels, const(float)[] defs,
      const(string)[] readouts, const(RGBA)[] accents) {
    const int n = cast(int)pids.length;
    if (n <= 0 || area.width < 20 || area.height < 24)
      return;
    const int cw = area.width / n;
    float r = (cw - 14) * 0.5f;
    const float maxR = (area.height - 26) * 0.5f;
    if (maxR < r)
      r = maxR;
    if (r > 17.0f)
      r = 17.0f;
    if (r < 9.0f)
      r = 9.0f;
    const float cy = area.top + 13.0f + r;
    foreach (i; 0 .. n) {
      const int x0 = area.left + i * cw;
      const float val = readParam(plug, pids[i], defs[i]);
      const string ro = (i < readouts.length && readouts[i].length > 0) ? readouts[i] : format(
          "%d%%", cast(int)(val * 100.0f + 0.5f));
      knobs ~= KnobHit(DRect(x0, area.top, x0 + cw, area.bottom), x0 + cw * 0.5f,
          cy, r, pids[i], defs[i], labels[i], ro, accents[i]);
    }
  }

  /// Renders the full DAW UI onto `surf` (`OwnedImage!RGBA.toRef()`) using `dplug:canvas`.
  void render(ImageRef!RGBA surf) {
    if (surf.w < 320 || surf.h < 240)
      return;
    fonts.ensureLoaded();
    knobs.length = 0;
    sliders.length = 0;
    pills.length = 0;
    mixerStrips.length = 0;
    presetItemRcs.length = 0;
    channelRowRcs.length = 0;

    Canvas c;
    c.initialize(surf);

    // Background obsidian gradient
    auto bgG = c.createLinearGradient(0, 0, 0, surf.h);
    bgG.addColorStop(0.0f, RGBA(18, 22, 30, 255));
    bgG.addColorStop(1.0f, RGBA(11, 14, 20, 255));
    c.fillStyle(bgG);
    c.fillRect(0, 0, surf.w, surf.h);

    const int pad = 8;
    const int topH = 46;
    const int mixerH = surf.h > 640 ? 176 : 136;
    DRect topRc = DRect(pad, pad, surf.w - pad, pad + topH);
    DRect botRc = DRect(pad, surf.h - pad - mixerH, surf.w - pad, surf.h - pad);
    DRect midRc = DRect(pad, topRc.bottom + 8, surf.w - pad, botRc.top - 8);

    // 1. Top Transport & Oscilloscope Bar
    renderTopBar(c, surf, topRc);

    // 2. Middle Stage: Left Channel Rack (215px) + Right Sylph v2 Hardware Synth
    const int rackW = midRc.width > 980 ? 220 : 185;
    DRect rackRc = DRect(midRc.left, midRc.top, midRc.left + rackW, midRc.bottom);
    DRect synthRc = DRect(rackRc.right + 8, midRc.top, midRc.right, midRc.bottom);
    renderChannelRack(c, surf, rackRc);
    renderSylphPanel(c, surf, synthRc);

    // 3. Bottom Studio Mixer Dock
    renderMixerDock(c, surf, botRc);

    // 4. Floating Preset Dropdown Overlay (rendered last on top of everything)
    if (presetDropdownOpen && presetBoxRc.width > 0) {
      renderPresetDropdownOverlay(c, surf);
    }
  }

  private void renderTopBar(ref Canvas c, ImageRef!RGBA surf, DRect rc) {
    drawHardwareCard(c, rc, pal.bgPanelTop, pal.bgPanelBot, pal.borderSubtle, 7.0f);
    drawTextLeft(surf, fonts.bold, DRect(rc.left + 8, rc.top, rc.left + 150,
        rc.bottom), "HIBIKI // DPLUG", 13.5f, pal.accentCyan, 4.0f);

    const bool playing = model && model.isPlaying;
    const bool recording = model && model.isRecording;
    const bool isSong = model && model.playbackMode == PlaybackMode.SONG;

    int bx = rc.left + 154;
    const int by0 = rc.top + 9;
    const int by1 = rc.bottom - 9;
    DRect playRc = DRect(bx, by0, bx + 54, by1);
    DRect stopRc = DRect(bx + 58, by0, bx + 112, by1);
    DRect recRc = DRect(bx + 116, by0, bx + 166, by1);
    DRect modeRc = DRect(bx + 174, by0, bx + 228, by1);

    pills ~= PillHit(playRc, "PLAY", playing, pal.accentGreen, 2, 0, 0.0f, 0);
    pills ~= PillHit(stopRc, "STOP", !playing && !recording, pal.accentAmber, 2, 0,
        0.0f, 1);
    pills ~= PillHit(recRc, "REC", recording, pal.accentRed, 2, 0, 0.0f, 2);
    pills ~= PillHit(modeRc, isSong ? "SONG" : "PAT", isSong, pal.accentCyan, 10, 0,
        0.0f, 0);

    foreach (const ref pl; pills[$ - 4 .. $]) {
      drawPill(c, surf, pl);
    }

    // BPM OLED readout (vertical drag adjusts tempo)
    bpmRc = DRect(modeRc.right + 10, rc.top + 7, modeRc.right + 108, rc.bottom - 7);
    drawHardwareCard(c, bpmRc, pal.bgOled, pal.bgOled, pal.borderSubtle, 5.0f, true);
    const double bpm = model ? model.bpm : 128.0;
    drawTextCenter(surf, fonts.bold, bpmRc, format("%.1f BPM", bpm), 12.0f, pal
        .accentAmber);

    // Live Oscilloscope OLED
    const int scopeW = rc.width > 860 ? 180 : 120;
    DRect scopeRc = DRect(bpmRc.right + 10, rc.top + 7, bpmRc.right + 10 + scopeW,
        rc.bottom - 7);
    drawHardwareCard(c, scopeRc, pal.bgOled, pal.bgOled, pal.borderSubtle, 5.0f, true);
    const float midY = scopeRc.midY;
    c.fillStyle(RGBA(40, 52, 70, 140));
    c.fillRect(scopeRc.left + 4, midY, scopeRc.width - 8, 1.0f);
    if (model && model.oscilloscopeSamples.length >= 2) {
      const size_t n = model.oscilloscopeSamples.length;
      const float sw = scopeRc.width - 8;
      const float sh = (scopeRc.height - 8) * 0.45f;
      float px = scopeRc.left + 4;
      float py = midY - model.oscilloscopeSamples[0] * sh;
      foreach (i; 1 .. n) {
        const float nx = scopeRc.left + 4 + (cast(float)i / cast(float)(n - 1)) * sw;
        float s = model.oscilloscopeSamples[i];
        if (s < -1.0f)
          s = -1.0f;
        else if (s > 1.0f)
          s = 1.0f;
        const float ny = midY - s * sh;
        drawSegment(c, px, py, nx, ny, 1.6f, pal.accentCyan);
        px = nx;
        py = ny;
      }
    }

    // Hint bar & Audition button on right
    DRect audRc = DRect(rc.right - 84, by0, rc.right - 8, by1);
    pills ~= PillHit(audRc, "TEST C4", false, pal.accentPurple, 9, 0, 0.0f, 60);
    drawPill(c, surf, pills[$ - 1]);

    DRect hintRc = DRect(scopeRc.right + 10, rc.top, audRc.left - 8, rc.bottom);
    if (hintRc.width > 40 && model) {
      const string status = model.hintText.length > 0 ? model.hintText
        : format("CPU %d%%  |  dplug:canvas HiDPI", model.cpuPercent);
      drawTextLeft(surf, fonts.regular, hintRc, status, 11.0f, pal.fgMuted, 2.0f);
    }
  }

  private void renderChannelRack(ref Canvas c, ImageRef!RGBA surf, DRect rc) {
    drawHardwareCard(c, rc, pal.bgCardTop, pal.bgCardBot, pal.borderSubtle, 7.0f);
    c.fillStyle(pal.accentCyan);
    c.fillRect(rc.left + 2, rc.top + 1, rc.width - 4, 2.0f);
    drawTextLeft(surf, fonts.bold, DRect(rc.left + 6, rc.top + 4, rc.right - 74,
        rc.top + 24), "CHANNELS", 11.5f, pal.accentCyan, 2.0f);

    DRect addRc = DRect(rc.right - 72, rc.top + 5, rc.right - 6, rc.top + 23);
    pills ~= PillHit(addRc, "+ SYLPH", true, pal.accentAmber, 8, 0, 0.0f, 0);
    drawPill(c, surf, pills[$ - 1]);

    // Channel list
    const int listTop = rc.top + 28;
    const int stepAreaH = 84;
    const int listBot = rc.bottom - stepAreaH - 6;
    const int rowH = 28;
    if (model) {
      foreach (ci, const ref ch; model.channels) {
        const int ry0 = listTop + cast(int)ci * (rowH + 3);
        if (ry0 + rowH > listBot)
          break;
        DRect rRc = DRect(rc.left + 6, ry0, rc.right - 6, ry0 + rowH);
        channelRowRcs ~= rRc;
        const bool sel = (cast(int)ci == model.selectedChannelIndex);
        drawHardwareCard(c, rRc, sel ? RGBA(46, 62, 86, 255) : RGBA(30, 36, 48,
            255), sel ? RGBA(34, 46, 66, 255) : RGBA(24, 28, 38, 255), sel ?
            pal.accentCyan : pal.borderSubtle, 5.0f);
        drawLedDot(c, rRc.left + 11, rRc.midY, 3.5f, !ch.muted, sel ?
            pal.accentCyan : pal.accentGreen);
        drawTextLeft(surf, sel ? fonts.bold : fonts.regular, DRect(rRc.left + 18,
            rRc.top, rRc.right - 34, rRc.bottom), ch.name, 11.5f, sel ?
            pal.fgText : pal.fgMuted, 2.0f);
        drawTextCenter(surf, fonts.regular, DRect(rRc.right - 32, rRc.top,
            rRc.right - 4, rRc.bottom), format("I%d", ch.mixerInsert), 10.0f, pal
            .accentAmber);
      }
    }

    // 16-Step Sequencer Grid for active channel at bottom of rack
    DRect sBox = DRect(rc.left + 6, listBot + 4, rc.right - 6, rc.bottom - 6);
    drawHardwareCard(c, sBox, pal.bgOled, pal.bgOled, pal.borderSubtle, 5.0f, true);
    drawTextLeft(surf, fonts.bold, DRect(sBox.left + 4, sBox.top + 2,
        sBox.right - 4, sBox.top + 16), "16-STEP PATTERN", 9.5f, pal.fgMuted, 2.0f);
    const int sw = (sBox.width - 10) / 8;
    const int sh = (sBox.height - 24) / 2;
    const int selCh = model ? model.selectedChannelIndex : 0;
    const bool validCh = model && selCh >= 0 && selCh < cast(int)model.channels
      .length;
    foreach (si; 0 .. 16) {
      const int col = si % 8;
      const int row = si / 8;
      const int sx0 = sBox.left + 5 + col * sw + 1;
      const int sy0 = sBox.top + 18 + row * (sh + 2);
      DRect prc = DRect(sx0, sy0, sx0 + sw - 3, sy0 + sh - 2);
      stepRcs[si] = prc;
      const bool on = validCh && si < model.channels[selCh].steps.length &&
        model.channels[selCh].steps[si];
      const RGBA baseCol = ((si / 4) % 2 == 0) ? RGBA(44, 52, 68, 255) : RGBA(58, 46,
          54, 255);
      drawRoundedRect(c, prc, 3.0f, on ? pal.accentAmber : baseCol);
    }
  }

  private void renderSylphPanel(ref Canvas c, ImageRef!RGBA surf, DRect rc) {
    drawHardwareCard(c, rc, pal.bgPanelTop, pal.bgPanelBot, pal.borderLight, 8.0f);
    auto plug = activeGenerator();

    // Header bar: Brand + Unified Preset Dropdown (< Trance Lead ▾ >) + PlayMode
    DRect hdr = DRect(rc.left + 8, rc.top + 6, rc.right - 8, rc.top + 32);
    const string title = plug ? format("%s  //  DUAL SUPERSAW & PUNCH ENGINE", plug
        .name) : "SYLPH v2";
    drawTextLeft(surf, fonts.bold, DRect(hdr.left, hdr.top, hdr.left + 320,
        hdr.bottom), title, 12.5f, pal.accentCyan, 2.0f);

    // Unified single Preset Selector (< Preset ▾ >)
    const int pIdx = (plug && plug.presetIndex >= 0 && plug.presetIndex < 6) ? plug
      .presetIndex : 0;
    DRect prevRc = DRect(hdr.right - 252, hdr.top + 2, hdr.right - 230, hdr
        .bottom - 2);
    presetBoxRc = DRect(hdr.right - 228, hdr.top + 2, hdr.right - 92, hdr.bottom - 2);
    DRect nextRc = DRect(hdr.right - 90, hdr.top + 2, hdr.right - 68, hdr.bottom - 2);
    DRect playModeRc = DRect(hdr.right - 60, hdr.top + 2, hdr.right, hdr.bottom - 2);

    pills ~= PillHit(prevRc, "<", false, pal.accentCyan, 5, 0, 0.0f, 0);
    pills ~= PillHit(presetBoxRc, DPLUG_SYLPH_PRESET_NAMES[pIdx],
        presetDropdownOpen, pal.accentCyan, 7, 0, 0.0f, pIdx);
    pills ~= PillHit(nextRc, ">", false, pal.accentCyan, 6, 0, 0.0f, 0);

    const float pmVal = readParam(plug, 52, 0.0f);
    const int pmIdx = (pmVal < 0.34f) ? 0 : (pmVal < 0.67f ? 1 : 2);
    static immutable string[3] PMODES = ["POLY", "MONO", "LEGA"];
    static immutable float[3] PMNORMS = [0.0f, 0.50f, 0.85f];
    pills ~= PillHit(playModeRc, PMODES[pmIdx], pmIdx > 0, pal.accentAmber, 0,
        52, PMNORMS[(pmIdx + 1) % 3], pmIdx);
    foreach (const ref pl; pills[$ - 4 .. $]) {
      drawPill(c, surf, pl);
    }
    // Crisp vector dropdown chevron inside preset button
    {
      const float cx = presetBoxRc.right - 11.0f;
      const float cy = presetBoxRc.midY;
      c.fillStyle(presetDropdownOpen ? RGBA(12, 16, 22, 255) : pal.fgMuted);
      c.beginPath();
      c.moveTo(cx - 3.5f, cy - 1.5f);
      c.lineTo(cx + 3.5f, cy - 1.5f);
      c.lineTo(cx, cy + 2.5f);
      c.closePath();
      c.fill();
    }

    // 3 Columns: Part A (33%) | Center Serial FX Chain + Punch (34%) | Part B (33%)
    DRect body = DRect(rc.left + 8, hdr.bottom + 6, rc.right - 8, rc.bottom - 8);
    const int sideW = (body.width * 33) / 100;
    DRect colA = DRect(body.left, body.top, body.left + sideW, body.bottom);
    DRect colB = DRect(body.right - sideW, body.top, body.right, body.bottom);
    DRect colC = DRect(colA.right + 8, body.top, colB.left - 8, body.bottom);

    renderSynthPart(c, surf, colA, plug, 0, pal.accentCyan, pal.accentGreen);
    renderSynthPart(c, surf, colB, plug, 1, pal.accentAmber, pal.accentPurple);
    renderCenterFxAndPunch(c, surf, colC, plug);
  }

  private void renderSynthPart(ref Canvas c, ImageRef!RGBA surf, DRect colRc,
      const(PluginSlotState)* plug, int partIdx, RGBA col, RGBA envCol) {
    const uint oscB = (partIdx == 0) ? 0u : 21u;
    const uint fltB = (partIdx == 0) ? 8u : 29u;
    const uint ampB = (partIdx == 0) ? 13u : 34u;
    const uint fenB = (partIdx == 0) ? 17u : 38u;

    const int oscH = (colRc.height * 36) / 100;
    const int fltH = (colRc.height * 22) / 100;
    DRect oscCard = DRect(colRc.left, colRc.top, colRc.right, colRc.top + oscH);
    DRect fltCard = DRect(colRc.left, oscCard.bottom + 6, colRc.right, oscCard
        .bottom + 6 + fltH);
    DRect envCard = DRect(colRc.left, fltCard.bottom + 6, colRc.right, colRc
        .bottom);

    // 1. OSC Card
    drawHardwareCard(c, oscCard, pal.bgCardTop, pal.bgCardBot, pal.borderSubtle, 6.0f);
    c.fillStyle(col);
    c.fillRect(oscCard.left + 3, oscCard.top + 1, oscCard.width - 6, 2.0f);
    drawTextLeft(surf, fonts.bold, DRect(oscCard.left + 6, oscCard.top + 4,
        oscCard.right - 110, oscCard.top + 22), partIdx == 0 ?
        "OSC A · SUPERSAW" : "OSC B · HARMONIC", 10.5f, col, 2.0f);

    static immutable string[4] WAVES = ["SAW", "SQR", "TRI", "SIN"];
    static immutable float[4] WNORMS = [0.0f, 0.35f, 0.62f, 0.90f];
    const float wv = readParam(plug, oscB + 0, 0.0f);
    const int wi = (wv < 0.25f) ? 0 : (wv < 0.50f ? 1 : (wv < 0.75f ? 2 : 3));
    const bool retOn = readParam(plug, oscB + 6, 0.0f) >= 0.5f;
    DRect wavRc = DRect(oscCard.right - 104, oscCard.top + 5, oscCard.right - 56, oscCard
        .top + 22);
    DRect retRc = DRect(oscCard.right - 52, oscCard.top + 5, oscCard.right - 6, oscCard
        .top + 22);
    pills ~= PillHit(wavRc, WAVES[wi], true, col, 0, oscB + 0, WNORMS[(wi + 1) % 4],
        wi);
    pills ~= PillHit(retRc, retOn ? "LOCK" : "FREE", retOn, retOn ?
        pal.accentAmber : col, 1, oscB + 6, 1.0f, 0);
    drawPill(c, surf, pills[$ - 2]);
    drawPill(c, surf, pills[$ - 1]);

    const float octN = readParam(plug, oscB + 1, partIdx == 0 ? 0.5f : 0.75f);
    const int octShow = cast(int)((octN - 0.5f) * 4.0f + (octN >= 0.5f ? 0.5f : -0.5f));
    const float semiN = readParam(plug, oscB + 2, 0.5f);
    const int semiShow = cast(int)((semiN - 0.5f) * 24.0f + (semiN >= 0.5f ? 0.5f : -0.5f));
    const int uniShow = cast(int)(readParam(plug, oscB + 3, partIdx == 0 ? 1.0f : 0.67f) * 6.0f + 0.5f) + 1;

    const int kTop = oscCard.top + 25;
    const int kRowH = (oscCard.bottom - 4 - kTop) / 2;
    const size_t kStart = knobs.length;
    addKnobRow(DRect(oscCard.left + 4, kTop, oscCard.right - 4, kTop + kRowH),
        plug, [oscB + 1,
          oscB + 2, oscB + 3], ["Oct", "Semi", "Unison"], [
          partIdx == 0 ? 0.5f : 0.75f, 0.5f, partIdx == 0 ? 1.0f : 0.67f
    ], [format("%+d", octShow), format("%+d", semiShow), format("%dv", uniShow)], [
          col, col, col
    ]);
    addKnobRow(DRect(oscCard.left + 4, kTop + kRowH, oscCard.right - 4,
        oscCard.bottom - 3), plug, [oscB + 4, oscB + 5, oscB + 7], [
      "Detune", "Stereo", "Vol"
    ], [
      partIdx == 0 ? 0.38f : 0.46f, partIdx == 0 ? 0.88f : 0.92f,
      partIdx == 0 ? 0.86f : 0.58f
    ], null, [col, col, col]);
    renderKnobsRange(c, surf, plug, kStart, knobs.length);

    // 2. Independent FILTER A / B Card
    drawHardwareCard(c, fltCard, pal.bgCardTop, pal.bgCardBot, pal.borderSubtle, 6.0f);
    c.fillStyle(col);
    c.fillRect(fltCard.left + 3, fltCard.top + 1, fltCard.width - 6, 2.0f);
    drawTextLeft(surf, fonts.bold, DRect(fltCard.left + 6, fltCard.top + 4,
        fltCard.right - 64, fltCard.top + 20), partIdx == 0 ?
        "FILTER A" : "FILTER B", 10.5f, col, 2.0f);

    static immutable string[4] FTYPES = ["LP24", "LP12", "BP12", "HP12"];
    static immutable float[4] FTNORMS = [0.0f, 0.35f, 0.62f, 0.88f];
    const float ftv = readParam(plug, fltB + 0, partIdx == 0 ? 0.0f : 0.35f);
    const int fti = (ftv < 0.25f) ? 0 : (ftv < 0.50f ? 1 : (ftv < 0.75f ? 2 : 3));
    DRect ftRc = DRect(fltCard.right - 56, fltCard.top + 4, fltCard.right - 6, fltCard
        .top + 20);
    pills ~= PillHit(ftRc, FTYPES[fti], true, col, 0, fltB + 0, FTNORMS[(fti + 1) % 4],
        fti);
    drawPill(c, surf, pills[$ - 1]);

    const float cutDef = partIdx == 0 ? 0.70f : 0.84f;
    const float cutHz = 20.0f * powf(900.0f, readParam(plug, fltB + 1, cutDef));
    const string cutTxt = cutHz >= 1000.0f ? format("%.1fk", cutHz / 1000.0f)
      : format("%.0fHz", cutHz);
    const size_t fkStart = knobs.length;
    addKnobRow(DRect(fltCard.left + 4, fltCard.top + 22, fltCard.right - 4,
        fltCard.bottom - 2), plug, [fltB + 1, fltB + 2, fltB + 3, fltB + 4],
        ["Cutoff", "Reso", "Drive", "Env"], [
          cutDef, partIdx == 0 ? 0.22f : 0.28f, partIdx == 0 ? 0.18f : 0.12f,
          partIdx == 0 ? 0.72f : 0.64f
    ], [cutTxt, null, null, null], [col, col, pal.accentAmber, col]);
    renderKnobsRange(c, surf, plug, fkStart, knobs.length);

    // 3. Visual ADSR Fader Bars (AMP + FILT side by side with live curves)
    drawHardwareCard(c, envCard, pal.bgCardTop, pal.bgCardBot, pal.borderSubtle, 6.0f);
    c.fillStyle(envCol);
    c.fillRect(envCard.left + 3, envCard.top + 1, envCard.width - 6, 2.0f);
    drawTextLeft(surf, fonts.bold, DRect(envCard.left + 6, envCard.top + 4,
        envCard.right - 6, envCard.top + 20), partIdx == 0 ?
        "AMP A  |  FILT A  ENVELOPES" : "AMP B  |  FILT B  ENVELOPES",
        10.0f, envCol, 2.0f);

    const int halfW = (envCard.width - 18) / 2;
    static immutable string[4] ALBLS = ["A", "D", "S", "R"];
    static immutable float[4] ADEFS = [0.15f, 0.72f, 0.78f, 0.58f];
    static immutable float[4] FDEFS = [0.10f, 0.70f, 0.44f, 0.58f];
    foreach (ei; 0 .. 2) {
      const uint eb = (ei == 0) ? ampB : fenB;
      const RGBA barCol = (ei == 0) ? envCol : col;
      const int ex0 = envCard.left + 6 + ei * (halfW + 6);
      DRect crvRc = DRect(ex0, envCard.top + 22, ex0 + halfW, envCard.top + 54);
      drawHardwareCard(c, crvRc, pal.bgOled, pal.bgOled, pal.borderSubtle, 4.0f, true);

      // Live ADSR silhouette curve
      const float a = readParam(plug, eb + 0, ADEFS[0]) * 0.26f;
      const float d = readParam(plug, eb + 1, ADEFS[1]) * 0.28f;
      const float s = readParam(plug, eb + 2, ADEFS[2]);
      const float r = readParam(plug, eb + 3, ADEFS[3]) * 0.28f;
      const float cw = crvRc.width - 8;
      const float ch = crvRc.height - 8;
      const float x0 = crvRc.left + 4;
      const float yB = crvRc.bottom - 4;
      const float x1 = x0 + a * cw;
      const float x2 = x1 + d * cw;
      const float x3 = crvRc.right - 4 - r * cw;
      const float x4 = crvRc.right - 4;
      const float yS = yB - s * ch;
      drawSegment(c, x0, yB, x1, crvRc.top + 4, 1.8f, barCol);
      drawSegment(c, x1, crvRc.top + 4, x2, yS, 1.8f, barCol);
      drawSegment(c, x2, yS, x3, yS, 1.8f, barCol);
      drawSegment(c, x3, yS, x4, yB, 1.8f, barCol);

      // 4 Vertical Fader Bars
      DRect slArea = DRect(ex0, crvRc.bottom + 4, ex0 + halfW, envCard.bottom - 18);
      const int sw = slArea.width / 4;
      foreach (si; 0 .. 4) {
        DRect fRc = DRect(slArea.left + si * sw + 2, slArea.top,
            slArea.left + (si + 1) * sw - 2, slArea.bottom);
        const float defV = (ei == 0) ? ADEFS[si] : FDEFS[si];
        sliders ~= SliderHit(fRc, eb + cast(uint)si, defV, ALBLS[si], barCol);
        drawVerticalFaderBar(c, fRc, readParam(plug, eb + cast(uint)si, defV), barCol);
        drawTextCenter(surf, fonts.bold, DRect(fRc.left, fRc.bottom + 2,
            fRc.right, fRc.bottom + 16), ALBLS[si], 10.0f, pal.fgMuted);
      }
    }
  }

  private void renderCenterFxAndPunch(ref Canvas c, ImageRef!RGBA surf,
      DRect colRc, const(PluginSlotState)* plug) {
    const int fxLcdH = (colRc.height * 36) / 100;
    const int fxCtrlH = (colRc.height * 22) / 100;
    DRect lcdCard = DRect(colRc.left, colRc.top, colRc.right, colRc.top + fxLcdH);
    DRect ctrlCard = DRect(colRc.left, lcdCard.bottom + 6, colRc.right,
        lcdCard.bottom + 6 + fxCtrlH);
    DRect punchCard = DRect(colRc.left, ctrlCard.bottom + 6, colRc.right, colRc
        .bottom);

    static immutable string[4] FX_SHORT = ["DIST", "CHOR", "DLY", "REV"];
    static immutable string[4] FX_LONG = [
      "FX 1 · DISTORTION", "FX 2 · CHORUS", "FX 3 · PING-PONG DELAY",
      "FX 4 · HALL REVERB",
    ];
    RGBA[4] fxCols = [
      pal.accentAmber, pal.accentCyan, pal.accentGreen, pal.accentPurple
    ];
    const int fxSel = (selectedFxTab >= 0 && selectedFxTab < 4) ? selectedFxTab : 0;

    // 1. Serial FX Chain OLED
    drawHardwareCard(c, lcdCard, pal.bgCardTop, pal.bgCardBot, pal.borderSubtle, 6.0f);
    c.fillStyle(pal.accentCyan);
    c.fillRect(lcdCard.left + 3, lcdCard.top + 1, lcdCard.width - 6, 2.0f);
    drawTextLeft(surf, fonts.bold, DRect(lcdCard.left + 6, lcdCard.top + 4,
        lcdCard.right - 6, lcdCard.top + 20), "SERIAL MASTER FX CHAIN",
        10.5f, pal.accentCyan, 2.0f);

    DRect oled = DRect(lcdCard.left + 6, lcdCard.top + 22, lcdCard.right - 6, lcdCard
        .bottom - 6);
    drawHardwareCard(c, oled, pal.bgOled, pal.bgOled, pal.borderSubtle, 5.0f, true);

    // 4 Connected FX Blocks with Arrows & Individual Power LEDs
    const int arrowW = 12;
    const int blkW = (oled.width - 12 - arrowW * 3) / 4;
    const int blkTop = oled.top + 6;
    const int blkBot = oled.top + 52;
    foreach (fi; 0 .. 4) {
      const int bx0 = oled.left + 6 + fi * (blkW + arrowW);
      DRect bRc = DRect(bx0, blkTop, bx0 + blkW, blkBot);
      DRect pwrRc = DRect(bRc.right - 18, bRc.top + 2, bRc.right - 2, bRc.top + 18);
      const bool on = readParam(plug, cast(uint)(55 + fi * 4), fi > 0 ? 1.0f : 0.0f) >= 0.5f;
      const bool sel = (fi == fxSel);
      const RGBA fCol = fxCols[fi];

      drawHardwareCard(c, bRc, sel ? RGBA(38, 48, 66, 255) : RGBA(22, 28, 38,
          255), sel ? RGBA(26, 34, 48, 255) : RGBA(16, 20, 28, 255), sel ? fCol
          : (on ? pal.borderLight : pal.borderSubtle), 5.0f);
      drawLedDot(c, pwrRc.midX, pwrRc.midY, 4.0f, on, fCol);
      drawTextCenter(surf, fonts.bold, DRect(bRc.left, bRc.top + 18, bRc.right,
          bRc.bottom - 4), FX_SHORT[fi], 11.0f, on ? (sel ? fCol : pal.fgText) : pal
          .fgMuted);

      // Register click hits (power LED first so it takes precedence over block select)
      pills ~= PillHit(pwrRc, "", on, fCol, 4, cast(uint)(55 + fi * 4), 1.0f, fi);
      pills ~= PillHit(bRc, "", sel, fCol, 3, 0, 0.0f, fi);

      if (fi < 3) {
        const float ay = bRc.midY;
        const float ax0 = bRc.right + 1;
        const float ax1 = bRc.right + arrowW - 2;
        const RGBA aCol = on ? fCol : RGBA(54, 66, 84, 255);
        drawSegment(c, ax0, ay, ax1, ay, 1.8f, aCol);
        drawSegment(c, ax1 - 4, ay - 3.5f, ax1, ay, 1.6f, aCol);
        drawSegment(c, ax1 - 4, ay + 3.5f, ax1, ay, 1.6f, aCol);
      }
    }

    // Active FX Live Visualizer inside OLED
    DRect viz = DRect(oled.left + 8, blkBot + 6, oled.right - 8, oled.bottom - 6);
    if (viz.width > 30 && viz.height > 20) {
      const float midY = viz.midY;
      c.fillStyle(RGBA(30, 38, 52, 160));
      c.fillRect(viz.left, midY, viz.width, 1.0f);
      const RGBA vCol = fxCols[fxSel];
      if (fxSel == 0) {
        const float drv = 1.0f + readParam(plug, 56, 0.2f) * 6.5f;
        const float inv = 1.0f / tanhf(drv);
        float px = viz.left;
        float py = viz.bottom - 4;
        foreach (i; 1 .. 33) {
          const float t = cast(float)i / 32.0f;
          const float yOut = tanhf((t * 2.0f - 1.0f) * drv) * inv;
          const float nx = viz.left + t * viz.width;
          const float ny = midY - yOut * (viz.height * 0.44f);
          drawSegment(c, px, py, nx, ny, 2.0f, vCol);
          px = nx;
          py = ny;
        }
      } else if (fxSel == 1) {
        const float dep = 0.2f + readParam(plug, 61, 0.55f) * 0.7f;
        float px = viz.left, pyL = midY, pyR = midY;
        foreach (i; 1 .. 41) {
          const float t = cast(float)i / 40.0f;
          const float nx = viz.left + t * viz.width;
          const float yL = midY - sinf(t * 14.0f) * dep * viz.height * 0.42f;
          const float yR = midY - sinf(t * 14.0f + 1.3f) * dep * viz.height * 0.42f;
          drawSegment(c, px, pyL, nx, yL, 1.8f, pal.accentCyan);
          drawSegment(c, px, pyR, nx, yR, 1.8f, pal.accentAmber);
          px = nx;
          pyL = yL;
          pyR = yR;
        }
      } else if (fxSel == 2) {
        const float fb = readParam(plug, 65, 0.44f);
        const int stepPx = 12 + cast(int)(readParam(plug, 64, 0.58f) * 20.0f);
        float amp = 0.90f;
        int tx = viz.left + 6;
        int tap = 0;
        while (tx + 5 < viz.right && tap < 10) {
          const float bh = amp * viz.height * 0.46f;
          drawRoundedRect(c, DRect(tx, cast(int)(midY - bh), tx + 5, cast(int)(midY + bh)),
              2.0f, (tap % 2 == 0) ? pal.accentGreen : pal.accentCyan);
          amp *= (0.35f + fb * 0.52f);
          tx += stepPx;
          tap++;
        }
      } else {
        const float sz = readParam(plug, 68, 0.72f);
        const float dmp = readParam(plug, 69, 0.28f);
        float px = viz.left, py = viz.top + 4;
        foreach (i; 1 .. 33) {
          const float t = cast(float)i / 32.0f;
          const float env = expf(-t * (5.2f - sz * 3.4f + dmp * 1.2f));
          const float nx = viz.left + t * viz.width;
          const float ny = viz.bottom - 4 - env * (viz.height - 8);
          drawSegment(c, px, py, nx, ny, 2.0f, vCol);
          px = nx;
          py = ny;
        }
      }
    }

    // 2. Selected FX Controls Card (Dedicated 3 PBR Knobs + ON/BYPASS pill)
    const uint fxBase = cast(uint)(55 + fxSel * 4);
    const bool fxOn = readParam(plug, fxBase, fxSel > 0 ? 1.0f : 0.0f) >= 0.5f;
    drawHardwareCard(c, ctrlCard, pal.bgCardTop, pal.bgCardBot, pal.borderSubtle, 6.0f);
    c.fillStyle(fxCols[fxSel]);
    c.fillRect(ctrlCard.left + 3, ctrlCard.top + 1, ctrlCard.width - 6, 2.0f);
    drawTextLeft(surf, fonts.bold, DRect(ctrlCard.left + 6, ctrlCard.top + 4,
        ctrlCard.right - 68, ctrlCard.top + 20), FX_LONG[fxSel], 10.5f, fxCols[fxSel],
        2.0f);

    DRect fxBypRc = DRect(ctrlCard.right - 62, ctrlCard.top + 4,
        ctrlCard.right - 6, ctrlCard.top + 20);
    pills ~= PillHit(fxBypRc, fxOn ? "ACTIVE" : "BYPASS", fxOn, fxCols[fxSel], 1, fxBase,
        1.0f, 0);
    drawPill(c, surf, pills[$ - 1]);

    static immutable string[3][4] FX_KNOBS = [
      ["Drive", "Tone", "Mix"], ["Rate", "Depth", "Mix"], [
        "Time", "Fdbk", "Mix"
      ], ["Size", "Damp", "Mix"],
    ];
    static immutable float[3][4] FX_DEFS = [
      [0.20f, 0.60f, 0.25f], [0.35f, 0.55f, 0.36f], [0.58f, 0.44f, 0.32f],
      [0.72f, 0.28f, 0.30f],
    ];
    const size_t fxkStart = knobs.length;
    addKnobRow(DRect(ctrlCard.left + 6, ctrlCard.top + 22, ctrlCard.right - 6,
        ctrlCard.bottom - 2), plug, [fxBase + 1, fxBase + 2, fxBase + 3],
        FX_KNOBS[fxSel], FX_DEFS[fxSel], null, [
          fxCols[fxSel], fxCols[fxSel], fxCols[fxSel]
    ]);
    renderKnobsRange(c, surf, plug, fxkStart, knobs.length);

    // 3. Sub / Kick Pitch Punch / LFO / Master Card
    drawHardwareCard(c, punchCard, pal.bgCardTop, pal.bgCardBot, pal.borderSubtle,
        6.0f);
    c.fillStyle(pal.accentAmber);
    c.fillRect(punchCard.left + 3, punchCard.top + 1, punchCard.width - 6, 2.0f);
    drawTextLeft(surf, fonts.bold, DRect(punchCard.left + 6, punchCard.top + 4,
        punchCard.right - 6, punchCard.top + 20),
        "SUB · KICK PUNCH · LFO · OUT", 10.5f, pal.accentAmber, 2.0f);

    const int pTop = punchCard.top + 22;
    const int pRowH = (punchCard.bottom - 4 - pTop) / 2;
    const int pSt = cast(int)((readParam(plug, 46, 0.5f) - 0.5f) * 96.0f + 0.5f);
    const float pDecMs = 4.0f * powf(125.0f, readParam(plug, 47, 0.25f));
    const size_t pkStart = knobs.length;
    addKnobRow(DRect(punchCard.left + 4, pTop, punchCard.right - 4, pTop + pRowH),
        plug, [44u, 45u, 46u, 47u, 48u], [
          "Sub", "Click", "P.Amt", "P.Dec", "P.Crv"
    ], [0.24f, 0.08f, 0.50f, 0.25f, 0.25f], [
          null, null, format("%+dst", pSt), format("%.0fms", pDecMs), null
    ], [
          pal.accentAmber, pal.accentAmber, pal.accentAmber, pal.accentAmber,
          pal.accentAmber
    ]);
    addKnobRow(DRect(punchCard.left + 4, pTop + pRowH, punchCard.right - 4,
        punchCard.bottom - 3), plug, [49u, 50u, 51u, 53u, 54u], [
      "LFO", "L>Pit", "L>Cut", "Glide", "Vol"
    ], [0.32f, 0.05f, 0.12f, 0.06f, 0.75f], null, [
      pal.accentPurple, pal.accentPurple, pal.accentPurple, pal.accentCyan,
      pal.accentAmber
    ]);
    renderKnobsRange(c, surf, plug, pkStart, knobs.length);
  }

  private void renderMixerDock(ref Canvas c, ImageRef!RGBA surf, DRect rc) {
    drawHardwareCard(c, rc, pal.bgPanelTop, pal.bgPanelBot, pal.borderSubtle, 7.0f);
    const int numStrips = 13; // Master (0) + Inserts 1..12
    const int sw = (rc.width - 12) / numStrips;
    foreach (si; 0 .. numStrips) {
      const int x0 = rc.left + 6 + si * sw;
      DRect sRc = DRect(x0 + 2, rc.top + 6, x0 + sw - 2, rc.bottom - 6);
      const bool isMaster = (si == 0);
      drawHardwareCard(c, sRc, isMaster ? RGBA(44, 42, 54, 255) : RGBA(28, 33,
          44, 255), RGBA(20, 24, 33, 255), isMaster ? pal.accentAmber : pal
          .borderSubtle, 5.0f);

      float vol = 0.8f;
      float mL = 0.0f;
      float mR = 0.0f;
      bool muted = false;
      bool solo = false;
      string lbl = isMaster ? "MST" : format("I%d", si);
      if (model) {
        foreach (const ref tr; model.tracks) {
          if (tr.index == si) {
            vol = tr.volume;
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
          sRc.top + 18), lbl, 10.0f, isMaster ? pal.accentAmber : pal.accentCyan);

      // Mute / Solo micro buttons
      const int btnY0 = sRc.top + 20;
      const int btnY1 = sRc.top + 36;
      DRect mRc = DRect(sRc.left + 4, btnY0, sRc.midX - 1, btnY1);
      DRect soRc = DRect(sRc.midX + 1, btnY0, sRc.right - 4, btnY1);
      drawRoundedRect(c, mRc, 3.0f, muted ? pal.accentRed : RGBA(42, 48, 62, 255));
      drawRoundedRect(c, soRc, 3.0f, solo ? pal.accentAmber : RGBA(42, 48, 62, 255));
      drawTextCenter(surf, fonts.bold, mRc, "M", 9.0f, muted ? RGBA(15, 18, 24, 255) : pal
          .fgMuted);
      drawTextCenter(surf, fonts.bold, soRc, "S", 9.0f, solo ? RGBA(15, 18, 24, 255) : pal
          .fgMuted);

      // Stereo LED Peak Meter + Vertical Fader
      DRect fArea = DRect(sRc.left + 4, btnY1 + 4, sRc.right - 14, sRc.bottom - 6);
      DRect mArea = DRect(sRc.right - 12, btnY1 + 4, sRc.right - 4, sRc.bottom - 6);
      drawVerticalFaderBar(c, fArea, vol, isMaster ? pal.accentAmber : pal
          .accentCyan);

      // Meter groove + stereo L/R bars
      drawRoundedRect(c, mArea, 2.0f, pal.bgOled);
      const int mh = mArea.height - 2;
      const int hL = cast(int)(clamp01(mL) * mh);
      const int hR = cast(int)(clamp01(mR) * mh);
      if (hL > 0) {
        c.fillStyle(mL > 0.9f ? pal.accentRed : pal.accentGreen);
        c.fillRect(mArea.left + 1, mArea.bottom - 1 - hL, 2.5f, hL);
      }
      if (hR > 0) {
        c.fillStyle(mR > 0.9f ? pal.accentRed : pal.accentGreen);
        c.fillRect(mArea.left + 4.5f, mArea.bottom - 1 - hR, 2.5f, hR);
      }
      mixerStrips ~= MixerStripHit(si, fArea, mRc, soRc);
    }
  }

  private void renderPresetDropdownOverlay(ref Canvas c, ImageRef!RGBA surf) {
    const int itemH = 26;
    const int menuH = 6 * itemH + 8;
    DRect menuRc = DRect(presetBoxRc.left, presetBoxRc.bottom + 3,
        presetBoxRc.right + 28, presetBoxRc.bottom + 3 + menuH);
    drawHardwareCard(c, menuRc, RGBA(28, 34, 46, 252), RGBA(18, 22, 30, 252),
        pal.accentCyan, 6.0f);
    auto plug = activeGenerator();
    const int curIdx = plug ? plug.presetIndex : 0;
    foreach (i; 0 .. 6) {
      DRect ir = DRect(menuRc.left + 4, menuRc.top + 4 + i * itemH,
          menuRc.right - 4, menuRc.top + 4 + (i + 1) * itemH - 2);
      presetItemRcs ~= ir;
      const bool hov = ir.contains(hoverX, hoverY);
      const bool sel = (i == curIdx);
      if (hov || sel) {
        drawRoundedRect(c, ir, 4.0f, hov ? withAlpha(pal.accentCyan,
            70) : withAlpha(pal.accentCyan, 36));
      }
      drawLedDot(c, ir.left + 10, ir.midY, 3.0f, sel, pal.accentCyan);
      drawTextLeft(surf, sel ? fonts.bold : fonts.regular, DRect(ir.left + 18,
          ir.top, ir.right - 4, ir.bottom), DPLUG_SYLPH_PRESET_NAMES[i], 11.5f,
          sel ? pal.accentCyan : pal.fgText, 2.0f);
    }
  }

  private void renderKnobsRange(ref Canvas c, ImageRef!RGBA surf,
      const(PluginSlotState)* plug, size_t fromIdx, size_t toIdx) {
    foreach (i; fromIdx .. toIdx) {
      const auto kn = knobs[i];
      const float val = readParam(plug, kn.paramId, kn.defaultVal);
      drawPbrKnob(c, kn.cx, kn.cy, kn.r, val, kn.accent);
      drawTextCenter(surf, fonts.regular, DRect(kn.rc.left,
          cast(int)(kn.cy - kn.r - 14), kn.rc.right, cast(int)(kn.cy - kn.r - 2)),
          kn.label, 9.5f, pal.fgText);
      drawTextCenter(surf, fonts.regular, DRect(kn.rc.left,
          cast(int)(kn.cy + kn.r + 3), kn.rc.right, cast(int)(kn.cy + kn.r + 15)),
          kn.readout, 9.0f, pal.fgMuted);
    }
  }

  private void drawPill(ref Canvas c, ImageRef!RGBA surf, const ref PillHit pl) {
    const RGBA bg = pl.active ? pl.activeCol : pal.bgControl;
    const RGBA fg = pl.active ? RGBA(12, 16, 22, 255) : pal.fgText;
    drawRoundedRect(c, pl.rc, 4.0f, bg);
    drawTextCenter(surf, fonts.bold, pl.rc, pl.label, 10.0f, fg);
  }

  /// Handles left/right mouse button down. Returns true if UI state changed.
  bool onMouseDown(int x, int y, bool rightButton = false) {
    hoverX = x;
    hoverY = y;

    // 1. Floating Preset Dropdown overlay gets top priority
    if (presetDropdownOpen) {
      foreach (i, ir; presetItemRcs) {
        if (ir.contains(x, y)) {
          presetDropdownOpen = false;
          applySylphPreset(cast(int)i);
          return true;
        }
      }
      presetDropdownOpen = false;
      if (presetBoxRc.contains(x, y))
        return true;
    }

    // 2. Pills & buttons (FX power LEDs, FX tab select, preset arrows/menu, transport, wave/filter)
    foreach (const ref pl; pills) {
      if (!pl.rc.contains(x, y))
        continue;
      if (pl.kind == 0) {
        emitParam(pl.paramId, pl.targetVal, 0.5f);
      } else if (pl.kind == 1 || pl.kind == 4) {
        emitParam(pl.paramId, pl.active ? 0.0f : 1.0f, pl.active ? 1.0f : 0.0f);
      } else if (pl.kind == 2) {
        if (cb.onTransport !is null)
          cb.onTransport(pl.auxIdx);
      } else if (pl.kind == 3) {
        selectedFxTab = pl.auxIdx;
      } else if (pl.kind == 5) {
        auto plug = activeGenerator();
        applySylphPreset((plug ? plug.presetIndex : 0) - 1);
      } else if (pl.kind == 6) {
        auto plug = activeGenerator();
        applySylphPreset((plug ? plug.presetIndex : 0) + 1);
      } else if (pl.kind == 7) {
        presetDropdownOpen = !presetDropdownOpen;
      } else if (pl.kind == 8) {
        if (cb.onAddSylphChannel !is null)
          cb.onAddSylphChannel();
      } else if (pl.kind == 9) {
        if (cb.onAuditionNote !is null)
          cb.onAuditionNote(model ? model.selectedChannelIndex : 0, cast(uint)pl
              .auxIdx);
      } else if (pl.kind == 10 && model) {
        const nextMode = (model.playbackMode == PlaybackMode.PAT) ? PlaybackMode
          .SONG : PlaybackMode.PAT;
        model.playbackMode = nextMode;
        if (cb.onSetPlaybackMode !is null)
          cb.onSetPlaybackMode(nextMode);
      }
      return true;
    }

    // 3. BPM drag
    if (bpmRc.contains(x, y) && model) {
      dragKind = 4;
      dragStartY = y;
      dragStartVal = cast(float)model.bpm;
      return true;
    }

    // 4. Rotary PBR knobs
    foreach (const ref kn; knobs) {
      if (!kn.rc.contains(x, y))
        continue;
      if (rightButton) {
        emitParam(kn.paramId, kn.defaultVal, kn.defaultVal);
      } else {
        dragKind = 1;
        dragParamId = kn.paramId;
        dragDefaultVal = kn.defaultVal;
        dragStartY = y;
        dragStartVal = readParam(activeGenerator(), kn.paramId, kn.defaultVal);
      }
      return true;
    }

    // 5. Vertical ADSR fader bars
    foreach (const ref sl; sliders) {
      DRect hit = DRect(sl.rc.left - 2, sl.rc.top - 4, sl.rc.right + 2, sl.rc
          .bottom + 4);
      if (!hit.contains(x, y))
        continue;
      if (rightButton) {
        emitParam(sl.paramId, sl.defaultVal, sl.defaultVal);
      } else {
        const float v = 1.0f - clamp01(
            cast(float)(y - sl.rc.top) / cast(float)(sl.rc.height > 1 ? sl.rc
            .height : 1));
        emitParam(sl.paramId, v, sl.defaultVal);
        dragKind = 2;
        dragParamId = sl.paramId;
        dragDefaultVal = sl.defaultVal;
        dragTrackRc = sl.rc;
      }
      return true;
    }

    // 6. Channel Rack rows & 16-step pads
    foreach (ci, rRc; channelRowRcs) {
      if (rRc.contains(x, y) && model) {
        model.selectedChannelIndex = cast(int)ci;
        return true;
      }
    }
    foreach (si; 0 .. 16) {
      if (stepRcs[si].contains(x, y) && model && model.selectedChannelIndex >= 0 &&
          model.selectedChannelIndex < cast(int)model.channels.length) {
        auto ch = &model.channels[model.selectedChannelIndex];
        if (si < ch.steps.length) {
          ch.steps[si] = !ch.steps[si];
          if (cb.onStepToggle !is null)
            cb.onStepToggle(model.selectedChannelIndex, si, ch.steps[si]);
          return true;
        }
      }
    }

    // 7. Mixer strips (fader + mute + solo)
    foreach (const ref ms; mixerStrips) {
      if (ms.muteRc.contains(x, y) && model) {
        foreach (ref tr; model.tracks) {
          if (tr.index == ms.trackIdx) {
            tr.muted = !tr.muted;
            if (cb.onMixerMute !is null)
              cb.onMixerMute(ms.trackIdx, tr.muted);
            return true;
          }
        }
      }
      if (ms.soloRc.contains(x, y) && model) {
        foreach (ref tr; model.tracks) {
          if (tr.index == ms.trackIdx) {
            tr.soloed = !tr.soloed;
            if (cb.onMixerSolo !is null)
              cb.onMixerSolo(ms.trackIdx, tr.soloed);
            return true;
          }
        }
      }
      if (ms.faderRc.contains(x, y) && model) {
        const float v = 1.0f - clamp01(
            cast(float)(y - ms.faderRc.top) / cast(float)(ms.faderRc.height > 1 ?
            ms.faderRc.height : 1));
        foreach (ref tr; model.tracks) {
          if (tr.index == ms.trackIdx)
            tr.volume = v;
        }
        if (cb.onMixerVolume !is null)
          cb.onMixerVolume(ms.trackIdx, v);
        dragKind = 3;
        dragMixerTrack = ms.trackIdx;
        dragTrackRc = ms.faderRc;
        return true;
      }
    }

    return false;
  }

  /// Handles mouse motion during active drags or dropdown hover.
  bool onMouseMove(int x, int y) {
    hoverX = x;
    hoverY = y;
    if (dragKind == 1) {
      const float v = clamp01(dragStartVal + cast(float)(dragStartY - y) / 120.0f);
      emitParam(dragParamId, v, dragDefaultVal);
      return true;
    }
    if (dragKind == 2 && dragTrackRc.height > 1) {
      const float v = 1.0f - clamp01(cast(float)(y - dragTrackRc.top) / cast(float)dragTrackRc
          .height);
      emitParam(dragParamId, v, dragDefaultVal);
      return true;
    }
    if (dragKind == 3 && dragTrackRc.height > 1 && model) {
      const float v = 1.0f - clamp01(cast(float)(y - dragTrackRc.top) / cast(float)dragTrackRc
          .height);
      foreach (ref tr; model.tracks) {
        if (tr.index == dragMixerTrack)
          tr.volume = v;
      }
      if (cb.onMixerVolume !is null)
        cb.onMixerVolume(dragMixerTrack, v);
      return true;
    }
    if (dragKind == 4 && model) {
      double nb = dragStartVal + cast(double)(dragStartY - y) * 0.5;
      if (nb < 40.0)
        nb = 40.0;
      if (nb > 260.0)
        nb = 260.0;
      model.bpm = nb;
      if (cb.onSetBpm !is null)
        cb.onSetBpm(nb);
      return true;
    }
    return presetDropdownOpen;
  }

  void onMouseUp() {
    dragKind = 0;
    dragMixerTrack = -1;
  }
}

unittest {
  TransportModel model;
  model.initDefaultTemplate();
  // Switch channel 0 to Sylph so all 71 params & presets are exercised
  model.channels[0].name = "Sylph";
  model.channels[0].uri = "builtin://sylph";
  model.channels[0].generatorPlugin = TransportModel.makeDefaultPluginSlot(
      "Sylph", "builtin://sylph", true, 0);

  auto view = new DplugDawView(&model);
  auto img = new OwnedImage!RGBA();
  img.size(1280, 820, 0, 16);
  view.render(img.toRef());

  assert(view.knobs.length == 33, "Expected 33 PBR knobs across Sylph v2 panel");
  assert(view.sliders.length == 16, "Expected 16 visual ADSR fader bars");
  assert(view.mixerStrips.length == 13, "Expected Master + 12 Mixer Insert strips");

  // Open preset dropdown overlay & click 'Hard Kick' (index 1)
  int paramEmits = 0;
  view.cb.onSetParam = (int t, int p, uint pid, float v) { ++paramEmits; };
  assert(view.onMouseDown(view.presetBoxRc.midX, view.presetBoxRc.midY));
  assert(view.presetDropdownOpen);
  view.render(img.toRef());
  assert(view.presetItemRcs.length == 6);
  assert(view.onMouseDown(view.presetItemRcs[1].midX, view.presetItemRcs[1].midY));
  assert(!view.presetDropdownOpen && paramEmits == 71);
  assert(model.channels[0].generatorPlugin.presetIndex == 1);

  // Drag first ADSR vertical fader bar (AmpA Attack = param 13)
  uint lastPid = 999;
  view.cb.onSetParam = (int t, int p, uint pid, float v) { lastPid = pid; };
  const auto sl0 = view.sliders[0];
  assert(view.onMouseDown(sl0.rc.midX, sl0.rc.midY));
  assert(lastPid == 13);
  view.onMouseUp();
}
