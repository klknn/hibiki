module gui_dplug.dplug_daw_view;

import core.stdc.math : expf, powf, sinf, tanhf;
import dplug.canvas : Canvas;
import dplug.graphics.color : RGBA;
import dplug.graphics.image : ImageRef, OwnedImage, toRef;
import gui_d.transport_model : BrowserCategory, ChannelState, ParamItemState,
  PlaybackMode, PluginSlotState, TransportModel;
import gui_dplug.dplug_theme : clamp01, DFontBank, DPalette, drawHardwareCard,
  drawLedDot, drawPbrKnob, drawRoundedRect,
  drawSegment, drawTextCenter,
  drawTextLeft, drawVerticalFaderBar, drawWindowFrame, DRect, withAlpha;
import gui_dplug.dplug_views : renderBrowserPanel, renderChannelRackView,
  renderMixerView, renderPianoRollView, renderPlaylistView, ViewHitLists;
import pb.core : MidiEvent;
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

  // FL Studio 2026 workspace window visibility (matches `gui_d.workspace.DEFAULT_FL`)
  bool visPlaylist = true;
  bool visChannelRack = true;
  bool visPianoRoll = true;
  bool visBrowser = true;
  bool visMixer = true;
  bool visPlugin = false;
  int activeWinId = 0; // 0=PL, 1=CR, 2=PR, 3=BR, 4=MX, 5=SYLPH
  BrowserCategory activeBrowserCat = BrowserCategory.ALL;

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
  ViewHitLists viewHits;
  DRect bpmRc;
  DRect presetBoxRc;
  DRect[] presetItemRcs;
  DRect sylphWinRc;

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

  /// Renders the full FL Studio 2026 DAW shell onto `surf` (`OwnedImage!RGBA.toRef()`) using `dplug:canvas`.
  void render(ImageRef!RGBA surf) {
    if (surf.w < 320 || surf.h < 240)
      return;
    fonts.ensureLoaded();
    if (model) {
      pal = DPalette.fromFlPalette(model.palette());
    }
    knobs.length = 0;
    sliders.length = 0;
    pills.length = 0;
    viewHits.clear();
    presetItemRcs.length = 0;
    sylphWinRc = DRect.init;

    Canvas c;
    c.initialize(surf);

    // Authentic FL Studio 2026 desktop background
    c.fillStyle(pal.bgRoot);
    c.fillRect(0, 0, surf.w, surf.h);

    const int topH = 48;
    DRect topRc = DRect(0, 0, surf.w, topH);
    renderTopBar(c, surf, topRc);

    const int pad = 4;
    const int gap = 4;
    DRect workRc = DRect(pad, topRc.bottom + pad, surf.w - pad, surf.h - pad);

    // Left docked Browser (204px)
    DRect deskRc = workRc;
    if (visBrowser && workRc.width > 560) {
      const int brW = workRc.width > 1100 ? 204 : 176;
      DRect brRc = DRect(workRc.left, workRc.top, workRc.left + brW, workRc
          .bottom);
      renderBrowserPanel(c, surf, fonts, pal, model, brRc, activeWinId == 3,
          activeBrowserCat, viewHits);
      deskRc.left = brRc.right + gap;
    }

    // Main Desktop: Authentic `DEFAULT_FL` 4-quadrant tiling (Playlist | Channel Rack / Piano Roll | Mixer)
    const bool hasTop = visPlaylist || visChannelRack;
    const bool hasBot = visPianoRoll || visMixer;
    const int topRowH = (hasTop && hasBot) ? ((deskRc.height - gap) * 55) / 100 : (
        hasTop ? deskRc.height : 0);
    DRect topRow = DRect(deskRc.left, deskRc.top, deskRc.right, deskRc.top + topRowH);
    DRect botRow = DRect(deskRc.left, hasTop ? topRow.bottom + gap : deskRc.top,
        deskRc.right, deskRc.bottom);

    if (visPlaylist && visChannelRack) {
      const int plW = ((topRow.width - gap) * 58) / 100;
      renderPlaylistView(c, surf, fonts, pal, model, DRect(topRow.left,
          topRow.top, topRow.left + plW, topRow.bottom), activeWinId == 0, viewHits);
      renderChannelRackView(c, surf, fonts, pal, model,
          DRect(topRow.left + plW + gap, topRow.top, topRow.right, topRow.bottom),
          activeWinId == 1, viewHits);
    } else if (visPlaylist) {
      renderPlaylistView(c, surf, fonts, pal, model, topRow, activeWinId == 0, viewHits);
    } else if (visChannelRack) {
      renderChannelRackView(c, surf, fonts, pal, model, topRow, activeWinId == 1, viewHits);
    }

    if (visPianoRoll && visMixer) {
      const int prW = ((botRow.width - gap) * 50) / 100;
      renderPianoRollView(c, surf, fonts, pal, model, DRect(botRow.left,
          botRow.top, botRow.left + prW, botRow.bottom), activeWinId == 2, viewHits);
      renderMixerView(c, surf, fonts, pal, model, DRect(botRow.left + prW + gap,
          botRow.top, botRow.right, botRow.bottom), activeWinId == 4, viewHits);
    } else if (visPianoRoll) {
      renderPianoRollView(c, surf, fonts, pal, model, botRow, activeWinId == 2, viewHits);
    } else if (visMixer) {
      renderMixerView(c, surf, fonts, pal, model, botRow, activeWinId == 4, viewHits);
    }

    // Floating Sylph v2 Hardware Synth Window (toggled via Toolbar `SYN` or clicking Sylph channel pill)
    if (visPlugin) {
      const int sw = surf.w > 1040 ? 980 : (surf.w - 36);
      const int sh = surf.h > 660 ? 590 : (surf.h - 76);
      const int sx = (surf.w - sw) / 2;
      const int sy = topRc.bottom + (surf.h - topRc.bottom - sh) / 2;
      sylphWinRc = DRect(sx, sy, sx + sw, sy + sh);
      c.fillStyle(RGBA(0, 0, 0, 120));
      c.fillRect(sx + 6, sy + 8, sw, sh);
      DRect closeRc;
      DRect sBody = drawWindowFrame(c, surf, fonts, sylphWinRc,
          "Sylph v2 — Dual Supersaw & Punch Engine",
          activeWinId == 5, pal.accentCyan, pal, closeRc);
      viewHits.windowCloses ~= ViewHitLists.WindowCloseHit(closeRc, 5);
      renderSylphPanel(c, surf, DRect(sBody.left + 4, sBody.top + 4,
          sBody.right - 4, sBody.bottom - 4));
    }

    // Floating Preset Dropdown Overlay (rendered last on top of everything)
    if (visPlugin && presetDropdownOpen && presetBoxRc.width > 0) {
      renderPresetDropdownOverlay(c, surf);
    }
  }

  private void renderTopBar(ref Canvas c, ImageRef!RGBA surf, DRect rc) {
    c.fillStyle(pal.bgToolbar);
    c.fillRect(rc.left, rc.top, rc.width, rc.height);
    c.fillStyle(pal.borderStrong);
    c.fillRect(rc.left, rc.bottom - 1, rc.width, 1.0f);

    const int top = rc.top + 6;
    const int bot = rc.bottom - 6;
    const int midY = (top + bot) / 2;
    int x = rc.left + 8;

    // 1. Master Vol & Pitch knobs
    const float mVol = model ? model.masterVolume : 0.82f;
    const float mPit = model ? (model.masterPitch / 24.0f + 0.5f) : 0.5f;
    drawPbrKnob(c, x + 13.0f, midY, 11.0f, clamp01(mVol), pal.accentOrange, false);
    drawPbrKnob(c, x + 42.0f, midY, 11.0f, clamp01(mPit), pal.accentCyan, true);
    x += 62;

    // 2. Unified Transport + Tempo/Time cluster
    const bool playing = model && model.isPlaying;
    const bool recording = model && model.isRecording;
    const bool isSong = model && model.playbackMode == PlaybackMode.SONG;
    const bool loopOn = model && model.loopEnabled;

    DRect transWell = DRect(x, top, x + 324, bot);
    drawRoundedRect(c, transWell, 4.0f, pal.bgToolbarWell, pal.borderSubtle, 1.0f);

    DRect modeRc = DRect(x + 3, top + 3, x + 53, bot - 3);
    DRect playRc = DRect(x + 56, top + 3, x + 98, bot - 3);
    DRect stopRc = DRect(x + 101, top + 3, x + 143, bot - 3);
    DRect recRc = DRect(x + 146, top + 3, x + 184, bot - 3);
    pills ~= PillHit(modeRc, isSong ? "SONG" : "PAT", isSong, pal.accentOrange, 10,
        0, 0.0f, 0);
    pills ~= PillHit(playRc, "PLAY", playing, pal.accentGreen, 2, 0, 0.0f, 0);
    pills ~= PillHit(stopRc, "STOP", !playing && !recording, pal.accentAmber, 2, 0,
        0.0f, 1);
    pills ~= PillHit(recRc, "REC", recording, pal.accentRed, 2, 0, 0.0f, 2);
    foreach (const ref pl; pills[$ - 4 .. $]) {
      drawPill(c, surf, pl);
    }

    // BPM LCD readout (vertical drag adjusts tempo)
    bpmRc = DRect(x + 188, top + 3, x + 250, bot - 3);
    drawHardwareCard(c, bpmRc, pal.bgOled, pal.bgOled, pal.borderSubtle, 3.0f, true);
    const double bpm = model ? model.bpm : 140.0;
    drawTextCenter(surf, fonts.bold, bpmRc, format("%.1f", bpm), 11.5f, pal
        .accentOrange);

    // Bar:Beat LCD readout
    DRect timeRc = DRect(x + 254, top + 3, x + 321, bot - 3);
    drawHardwareCard(c, timeRc, pal.bgOled, pal.bgOled, pal.borderSubtle, 3.0f, true);
    const double sec = model ? model.playheadPosSec : 0.0;
    const double beats = sec * (bpm / 60.0);
    const int bar = cast(int)(beats / 4.0) + 1;
    const int beat = (cast(int)beats % 4) + 1;
    drawTextCenter(surf, fonts.bold, timeRc, format("%03d:%02d", bar, beat),
        11.0f, loopOn ? pal.accentGreen : pal.fgText);
    x = transWell.right + 8;

    // 3. Pattern Selector (< Pattern 1 >)
    DRect patWell = DRect(x, top, x + 146, bot);
    drawRoundedRect(c, patWell, 4.0f, pal.bgToolbarWell, pal.borderSubtle, 1.0f);
    DRect pPrev = DRect(x + 2, top + 3, x + 22, bot - 3);
    DRect pLbl = DRect(x + 24, top + 3, x + 122, bot - 3);
    DRect pNext = DRect(x + 124, top + 3, x + 144, bot - 3);
    pills ~= PillHit(pPrev, "<", false, pal.accentOrange, 12, 0, 0.0f, -1);
    pills ~= PillHit(pNext, ">", false, pal.accentOrange, 12, 0, 0.0f, 1);
    drawPill(c, surf, pills[$ - 2]);
    drawPill(c, surf, pills[$ - 1]);
    const string patName = (model && model.selectedPatternIndex >= 0 &&
        model.selectedPatternIndex < cast(int)model.patterns.length) ? model
      .patterns[model.selectedPatternIndex].name : "Pattern 1";
    drawHardwareCard(c, pLbl, pal.bgOled, pal.bgOled, pal.borderSubtle, 3.0f, true);
    drawTextCenter(surf, fonts.bold, pLbl, patName, 10.0f, pal.fgText);
    x = patWell.right + 8;

    // 4. FL Studio 2026 Workspace Window Switchers (PL | CR | PR | BR | MX | SYN)
    DRect winWell = DRect(x, top, x + 210, bot);
    drawRoundedRect(c, winWell, 4.0f, pal.bgToolbarWell, pal.borderSubtle, 1.0f);
    static immutable string[6] W_LBLS = ["PL", "CR", "PR", "BR", "MX", "SYN"];
    const bool[6] wVis = [
      visPlaylist, visChannelRack, visPianoRoll, visBrowser, visMixer, visPlugin
    ];
    const RGBA[6] wCols = [
      pal.accentGreen, pal.accentOrange, pal.noteFill, pal.accentAmber,
      pal.accentCyan, pal.accentPurple
    ];
    foreach (i; 0 .. 6) {
      DRect wr = DRect(x + 3 + cast(int)i * 34, top + 3, x + 3 + cast(int)i * 34 + 32,
          bot - 3);
      pills ~= PillHit(wr, W_LBLS[i], wVis[i], wCols[i], 11, 0, 0.0f, cast(int)i);
      drawPill(c, surf, pills[$ - 1]);
    }
    x = winWell.right + 8;

    // 5. Right-aligned Test C4 button + Live Oscilloscope & CPU monitor
    DRect audRc = DRect(rc.right - 78, top + 3, rc.right - 8, bot - 3);
    pills ~= PillHit(audRc, "TEST C4", false, pal.accentPurple, 9, 0, 0.0f, 60);
    drawPill(c, surf, pills[$ - 1]);

    if (audRc.left - x > 90) {
      DRect scopeRc = DRect(x, top + 1, audRc.left - 8, bot - 1);
      drawHardwareCard(c, scopeRc, pal.bgOled, pal.bgOled, pal.borderSubtle, 4.0f,
          true);
      const float smidY = scopeRc.midY;
      c.fillStyle(withAlpha(pal.borderSubtle, 120));
      c.fillRect(scopeRc.left + 4, smidY, scopeRc.width - 8, 1.0f);
      if (model && model.oscilloscopeSamples.length >= 2) {
        const size_t n = model.oscilloscopeSamples.length;
        const float sw = scopeRc.width - 54;
        if (sw > 10.0f) {
          const float sh = (scopeRc.height - 8) * 0.45f;
          float px = scopeRc.left + 4;
          float py = smidY - model.oscilloscopeSamples[0] * sh;
          foreach (i; 1 .. n) {
            const float nx = scopeRc.left + 4 + (cast(float)i / cast(float)(n - 1)) * sw;
            float s = model.oscilloscopeSamples[i];
            if (s < -1.0f)
              s = -1.0f;
            else if (s > 1.0f)
              s = 1.0f;
            const float ny = smidY - s * sh;
            drawSegment(c, px, py, nx, ny, 1.5f, pal.accentGreen);
            px = nx;
            py = ny;
          }
        }
      }
      const int cpu = model ? model.cpuPercent : 0;
      drawTextCenter(surf, fonts.bold, DRect(scopeRc.right - 48, scopeRc.top,
          scopeRc.right - 2, scopeRc.bottom), format("CPU %d%%", cpu), 9.0f, pal
          .fgMuted);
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
      } else if (pl.kind == 11) {
        // Workspace window switcher buttons (PL, CR, PR, BR, MX, SYN)
        if (pl.auxIdx == 0)
          visPlaylist = !visPlaylist;
        else if (pl.auxIdx == 1)
          visChannelRack = !visChannelRack;
        else if (pl.auxIdx == 2)
          visPianoRoll = !visPianoRoll;
        else if (pl.auxIdx == 3)
          visBrowser = !visBrowser;
        else if (pl.auxIdx == 4)
          visMixer = !visMixer;
        else if (pl.auxIdx == 5) {
          visPlugin = !visPlugin;
          presetDropdownOpen = false;
        }
        activeWinId = pl.auxIdx;
      } else if (pl.kind == 12 && model && model.patterns.length > 0) {
        int np = model.selectedPatternIndex + pl.auxIdx;
        if (np < 0)
          np = cast(int)model.patterns.length - 1;
        else if (np >= cast(int)model.patterns.length)
          np = 0;
        model.selectedPatternIndex = np;
      }
      return true;
    }

    // 2b. Window close buttons (top-right 'x' in FL sub-window headers)
    foreach_reverse (const ref wc; viewHits.windowCloses) {
      if (!wc.rc.contains(x, y))
        continue;
      if (wc.winId == 0)
        visPlaylist = false;
      else if (wc.winId == 1)
        visChannelRack = false;
      else if (wc.winId == 2)
        visPianoRoll = false;
      else if (wc.winId == 3)
        visBrowser = false;
      else if (wc.winId == 4)
        visMixer = false;
      else if (wc.winId == 5) {
        visPlugin = false;
        presetDropdownOpen = false;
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

    // 4. Rotary PBR knobs (inside Sylph v2 floating window)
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
      activeWinId = 5;
      return true;
    }

    // 5. Vertical ADSR fader bars (inside Sylph v2 floating window)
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
      activeWinId = 5;
      return true;
    }

    // If click falls inside floating Sylph window, absorb it so background views don't fire
    if (visPlugin && sylphWinRc.contains(x, y)) {
      activeWinId = 5;
      return true;
    }

    // 6. Browser tabs & items
    foreach (const ref bt; viewHits.browserTabs) {
      if (bt.rc.contains(x, y)) {
        activeBrowserCat = bt.cat;
        activeWinId = 3;
        return true;
      }
    }
    foreach (const ref bi; viewHits.browserItems) {
      if (bi.rc.contains(x, y) && model) {
        activeWinId = 3;
        if (bi.uri == "builtin://sylph") {
          visPlugin = true;
          activeWinId = 5;
        }
        model.hintText = "Selected: " ~ bi.name;
        return true;
      }
    }

    // 7. Playlist tools & track mutes
    foreach (const ref pt; viewHits.playlistTools) {
      if (pt.rc.contains(x, y) && model) {
        model.playlistTool = pt.tool;
        activeWinId = 0;
        return true;
      }
    }
    foreach (const ref pm; viewHits.playlistMutes) {
      if (pm.rc.contains(x, y) && model) {
        foreach (ref tr; model.tracks) {
          if (tr.index == pm.trackIdx) {
            tr.muted = !tr.muted;
            if (cb.onMixerMute !is null)
              cb.onMixerMute(pm.trackIdx, tr.muted);
            activeWinId = 0;
            return true;
          }
        }
      }
    }

    // 8. Channel Rack (+ SYLPH, channel pill/mute, and 16-step sequencer per row)
    if (viewHits.channelAddBtnRc.contains(x, y)) {
      if (cb.onAddSylphChannel !is null)
        cb.onAddSylphChannel();
      activeWinId = 1;
      return true;
    }
    foreach (const ref cr; viewHits.channelRows) {
      if (cr.muteRc.contains(x, y) && model && cr.channelIdx < cast(int)model
          .channels.length) {
        model.channels[cr.channelIdx].muted = !model.channels[cr.channelIdx]
          .muted;
        activeWinId = 1;
        return true;
      }
      if (cr.pillRc.contains(x, y) && model && cr.channelIdx < cast(int)model
          .channels.length) {
        const bool wasSel = model.selectedChannelIndex == cr.channelIdx;
        model.selectedChannelIndex = cr.channelIdx;
        if (wasSel || model.channels[cr.channelIdx].uri == "builtin://sylph") {
          visPlugin = true;
          activeWinId = 5;
        } else {
          activeWinId = 1;
        }
        return true;
      }
    }
    foreach (const ref st; viewHits.steps) {
      if (st.rc.contains(x, y) && model && st.channelIdx >= 0 &&
          st.channelIdx < cast(int)model.channels.length) {
        auto ch = &model.channels[st.channelIdx];
        if (st.stepIdx < ch.steps.length) {
          ch.steps[st.stepIdx] = !ch.steps[st.stepIdx];
          if (cb.onStepToggle !is null)
            cb.onStepToggle(st.channelIdx, st.stepIdx, ch.steps[st.stepIdx]);
          activeWinId = 1;
          return true;
        }
      }
    }

    // 9. Piano Roll grid click (toggle/add MIDI note)
    if (viewHits.pianoGridRc.contains(x, y) && model && viewHits.pianoRowH > 0) {
      const int row = (y - viewHits.pianoGridRc.top) / viewHits.pianoRowH;
      const int pitch = viewHits.pianoBaseNote - row;
      const int step = ((x - viewHits.pianoGridRc.left) * 16) / (
          viewHits.pianoGridRc.width > 1 ? viewHits.pianoGridRc.width : 1);
      const uint res = model.activeMidi.resolution > 0 ? model.activeMidi
        .resolution : 480;
      const uint tick = cast(uint)(step * (res / 4));
      if (pitch >= 24 && pitch <= 108) {
        MidiEvent ev;
        ev.pitch = cast(uint)pitch;
        ev.tick = tick;
        ev.duration_ticks = res / 4;
        ev.velocity = 104;
        model.activeMidi.events ~= ev;
        activeWinId = 2;
        return true;
      }
    }

    // 10. Mixer strips (select + fader + mute + solo)
    foreach (const ref ms; viewHits.mixerStrips) {
      if (ms.selectRc.contains(x, y) && model) {
        model.selectedMixerInsert = ms.trackIdx;
        activeWinId = 4;
        return true;
      }
      if (ms.muteRc.contains(x, y) && model) {
        foreach (ref tr; model.tracks) {
          if (tr.index == ms.trackIdx) {
            tr.muted = !tr.muted;
            if (cb.onMixerMute !is null)
              cb.onMixerMute(ms.trackIdx, tr.muted);
            activeWinId = 4;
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
            activeWinId = 4;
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
        activeWinId = 4;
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

  // 1. Default FL Studio 2026 workspace (Browser + Playlist + Channel Rack + Piano Roll + Mixer)
  view.render(img.toRef());
  assert(view.viewHits.browserTabs.length == 4, "Expected 4 Browser category tabs");
  assert(view.viewHits.playlistTools.length == 5, "Expected 5 Playlist tools");
  assert(view.viewHits.channelRows.length >= 4, "Expected Channel Rack rows");
  assert(view.viewHits.steps.length >= 64, "Expected 16-step sequencer per channel row");
  assert(view.viewHits.mixerStrips.length >= 5, "Expected Studio Mixer strips");

  // 2. Open floating Sylph v2 hardware synth window and exercise preset dropdown + ADSR fader
  view.visPlugin = true;
  view.render(img.toRef());
  assert(view.knobs.length == 33, "Expected 33 PBR knobs across Sylph v2 panel");
  assert(view.sliders.length == 16, "Expected 16 visual ADSR fader bars");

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
