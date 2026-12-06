module gui_dplug.dplug_daw_view;

import core.stdc.math : expf, powf, sinf, tanhf;
import dplug.canvas : Canvas;
import dplug.graphics.color : RGBA;
import dplug.graphics.image : ImageRef, OwnedImage, toRef;
import gui_d.theme : FlThemeId;
import gui_d.transport_model : BrowserCategory, ChannelState, ParamItemState,
  PlaybackMode, PluginSlotState, TransportModel;
import gui_dplug.dplug_devices : DeviceHitLists, renderDrumMachinePanel,
  renderGenericDevicePanel,
  renderHarmoniaPanel, renderNebulaPanel, renderPrismWtPanel, renderResonaPanel;
import gui_dplug.dplug_icons : drawSvgIcon, DSvgIcon;
import gui_dplug.dplug_theme : clamp01, DFontBank, DPalette, drawHardwareCard,
  drawLedDot, drawPbrKnob, drawRoundedRect, drawSegment,
  drawTextCenter, drawTextLeft, drawVerticalFaderBar,
  drawWindowFrame, drawWindowFrameChrome, DRect, fillRectFast, setFastSurface, withAlpha;
import gui_dplug.dplug_views : renderBrowserPanel, renderChannelRackView,
  renderMixerView, renderPianoRollView, renderPlaylistView, ViewHitLists;
import gui_dplug.dplug_widgets : DModalDialog, DModalKind, DTextField;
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
  void delegate(string name, string uri, string category) onAddChannel;
  void delegate(int chIdx, uint midiNote) onAuditionNote;
  void delegate(bool redo) onUndoRedo;
  void delegate() onSaveProject;
  void delegate() onLoadProject;
}

private struct MenuItemEntry {
  string label;
  int actionId;
}

/// Complete `dplug:canvas`-rendered FL Studio 2026 DAW shell with Menu Bar, floating sub-windows, and multi-synth UIs.
class DplugDawView {
  TransportModel* model;
  DplugDawCallbacks cb;
  DPalette pal;
  DFontBank fonts;

  int selectedFxTab = 0; // 0=DIST, 1=CHORUS, 2=DELAY, 3=REVERB
  int selectedDrumPad = 0;
  bool presetDropdownOpen = false;
  int hoverX = -1;
  int hoverY = -1;
  bool dirty = true;
  private Canvas canvas_;
  private int lastSurfW = 0;
  private int lastSurfH = 0;

  void markDirty() nothrow @nogc @safe {
    dirty = true;
  }

  /// Renders only when `dirty` is true (or surface size changed); returns true if redrawn.
  bool renderIfDirty(ImageRef!RGBA surf) {
    const bool animActive = model && (model.isPlaying || model
        .oscilloscopeSamples.length >= 2);
    if (!dirty && !animActive && surf.w == lastSurfW && surf.h == lastSurfH) {
      return false;
    }
    render(surf);
    return true;
  }

  // Top Menu Bar state (`-1` = closed, `0..5` = FILE/EDIT/ADD/VIEW/OPTIONS/HELP)
  int openMenuIdx = -1;
  DRect[6] menuBarRcs;
  DRect[] menuItemRcs;
  MenuItemEntry[] menuItems;

  // FL Studio 2026 workspace window visibility, bounds, maximize, and Z-order
  // Window IDs: 0=Playlist, 1=ChannelRack, 2=PianoRoll, 3=Browser(docked), 4=Mixer, 5=Plugin
  bool visPlaylist = true;
  bool visChannelRack = true;
  bool visPianoRoll = true;
  bool visBrowser = true;
  bool visMixer = true;
  bool visPlugin = false;
  int activeWinId = 0;
  BrowserCategory activeBrowserCat = BrowserCategory.ALL;
  DTextField browserSearch = DTextField("", "Search synths & samples...");
  DModalDialog modal;
  int browserScroll = 0;
  int playlistScroll = 0;
  int pianoTopNote = 74;
  int mixerScroll = 0;
  DRect lastBrowserRc;

  DRect[6] winBounds;
  DRect[6] winRestore;
  bool[6] winMaximized;
  int[] zOrder = [0, 1, 2, 4, 5]; // back -> front (3=Browser is left-docked)
  bool layoutInitialized = false;
  DRect lastDeskRc;

  // Active drag state
  int dragKind = 0; // 0=none, 1=knob, 2=slider, 3=mixerFader, 4=bpm, 5=winMove, 6=winResize
  uint dragParamId = 0;
  float dragDefaultVal = 0.5f;
  float dragStartVal = 0.0f;
  int dragStartX = 0;
  int dragStartY = 0;
  DRect dragTrackRc;
  int dragMixerTrack = -1;
  int dragWinId = -1;
  DRect dragStartBounds;

  // Cached hit regions rebuilt on every render/layout
  KnobHit[] knobs;
  SliderHit[] sliders;
  PillHit[] pills;
  ViewHitLists viewHits;
  DeviceHitLists devHits;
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

  /// Brings floating window `winId` (`0,1,2,4,5`) to the top of Z-order.
  void bringToFront(int winId) {
    activeWinId = winId;
    if (winId == 3)
      return; // Browser is left-docked
    int[] next;
    foreach (id; zOrder) {
      if (id != winId)
        next ~= id;
    }
    next ~= winId;
    zOrder = next;
  }

  /// Applies an FL Studio 2026 workspace layout preset (`0=DEFAULT_FL, 1=TILE_ALL, 2=PRODUCTION, 3=MIXING`).
  void applyLayoutPreset(int preset, DRect desk) {
    if (desk.width < 120 || desk.height < 120)
      return;
    const int g = 4;
    const int W = desk.width;
    const int H = desk.height;
    foreach (i; 0 .. 6)
      winMaximized[i] = false;

    const int plW = ((W - g) * 58) / 100;
    const int prW = ((W - g) * 50) / 100;
    const int topH = ((H - g) * 55) / 100;

    if (preset == 1) {
      // TILE_ALL (equal 2x2)
      const int hw = (W - g) / 2;
      const int hh = (H - g) / 2;
      visPlaylist = true;
      visChannelRack = true;
      visPianoRoll = true;
      visMixer = true;
      winBounds[0] = DRect(desk.left, desk.top, desk.left + hw, desk.top + hh);
      winBounds[1] = DRect(desk.left + hw + g, desk.top, desk.right, desk.top + hh);
      winBounds[2] = DRect(desk.left, desk.top + hh + g, desk.left + hw, desk
          .bottom);
      winBounds[4] = DRect(desk.left + hw + g, desk.top + hh + g, desk.right, desk
          .bottom);
    } else if (preset == 2) {
      // PRODUCTION (Playlist + Channel Rack + Piano Roll, Mixer hidden)
      visPlaylist = true;
      visChannelRack = true;
      visPianoRoll = true;
      visMixer = false;
      winBounds[0] = DRect(desk.left, desk.top, desk.left + plW, desk.top + topH);
      winBounds[1] = DRect(desk.left + plW + g, desk.top, desk.right, desk.top + topH);
      winBounds[2] = DRect(desk.left, desk.top + topH + g, desk.right, desk
          .bottom);
      winBounds[4] = DRect(desk.left + prW + g, desk.top + topH + g, desk.right, desk
          .bottom);
    } else if (preset == 3) {
      // MIXING (Playlist top + full-width Mixer bottom)
      visPlaylist = true;
      visChannelRack = false;
      visPianoRoll = false;
      visMixer = true;
      const int mixTop = desk.top + ((H - g) * 42) / 100;
      winBounds[0] = DRect(desk.left, desk.top, desk.right, mixTop);
      winBounds[4] = DRect(desk.left, mixTop + g, desk.right, desk.bottom);
    } else {
      // DEFAULT_FL (authentic 4-quadrant FL Studio 2026)
      visPlaylist = true;
      visChannelRack = true;
      visPianoRoll = true;
      visMixer = true;
      winBounds[0] = DRect(desk.left, desk.top, desk.left + plW, desk.top + topH);
      winBounds[1] = DRect(desk.left + plW + g, desk.top, desk.right, desk.top + topH);
      winBounds[2] = DRect(desk.left, desk.top + topH + g, desk.left + prW, desk
          .bottom);
      winBounds[4] = DRect(desk.left + prW + g, desk.top + topH + g, desk.right, desk
          .bottom);
    }

    // Centered floating Plugin window default bounds
    const int pw = W > 960 ? 920 : (W - 24 > 340 ? W - 24 : 340);
    const int ph = H > 600 ? 560 : (H - 24 > 280 ? H - 24 : 280);
    const int px = desk.left + (W - pw) / 2;
    const int py = desk.top + (H - ph) / 2;
    winBounds[5] = DRect(px, py, px + pw, py + ph);
    layoutInitialized = true;
    lastDeskRc = desk;
  }

  /// Snaps a dragged floating window rectangle to desktop bounds and visible sibling edges (10px threshold).
  private DRect snapWindowBounds(int winId, DRect cand) const nothrow @safe {
    const DRect desk = lastDeskRc;
    const int w = cand.width;
    const int h = cand.height;
    int x = cand.left;
    int y = cand.top;
    const int snapDist = 10;

    static int iabs(int v) pure nothrow @safe {
      return v < 0 ? -v : v;
    }

    int bestDx = snapDist + 1;
    int snappedX = x;
    void tryX(int target, bool rightEdge) {
      const int cur = rightEdge ? (x + w) : x;
      const int d = iabs(cur - target);
      if (d <= snapDist && d < bestDx) {
        bestDx = d;
        snappedX = rightEdge ? (target - w) : target;
      }
    }

    int bestDy = snapDist + 1;
    int snappedY = y;
    void tryY(int target, bool botEdge) {
      const int cur = botEdge ? (y + h) : y;
      const int d = iabs(cur - target);
      if (d <= snapDist && d < bestDy) {
        bestDy = d;
        snappedY = botEdge ? (target - h) : target;
      }
    }

    tryX(desk.left, false);
    tryX(desk.right, true);
    tryY(desk.top, false);
    tryY(desk.bottom, true);

    foreach (id; zOrder) {
      if (id == winId || !isWindowVisible(id))
        continue;
      const DRect s = winBounds[id];
      tryX(s.left, false);
      tryX(s.left, true);
      tryX(s.right, false);
      tryX(s.right, true);
      tryY(s.top, false);
      tryY(s.top, true);
      tryY(s.bottom, false);
      tryY(s.bottom, true);
    }
    x = snappedX;
    y = snappedY;

    if (x < desk.left)
      x = desk.left;
    if (x + w > desk.right)
      x = desk.right - w;
    if (x < desk.left)
      x = desk.left;
    if (y < desk.top)
      y = desk.top;
    if (y + h > desk.bottom)
      y = desk.bottom - h;
    if (y < desk.top)
      y = desk.top;
    return DRect(x, y, x + w, y + h);
  }

  private bool isWindowVisible(int winId) const pure nothrow @safe {
    if (winId == 0)
      return visPlaylist;
    if (winId == 1)
      return visChannelRack;
    if (winId == 2)
      return visPianoRoll;
    if (winId == 3)
      return visBrowser;
    if (winId == 4)
      return visMixer;
    if (winId == 5)
      return visPlugin;
    return false;
  }

  private void setWindowVisible(int winId, bool v) nothrow @safe {
    if (winId == 0)
      visPlaylist = v;
    else if (winId == 1)
      visChannelRack = v;
    else if (winId == 2)
      visPianoRoll = v;
    else if (winId == 3)
      visBrowser = v;
    else if (winId == 4)
      visMixer = v;
    else if (winId == 5) {
      visPlugin = v;
      if (!v)
        presetDropdownOpen = false;
    }
  }

  private void toggleWindowMaximize(int winId) {
    if (winId < 0 || winId >= 6 || winId == 3)
      return;
    if (winMaximized[winId]) {
      winBounds[winId] = winRestore[winId];
      winMaximized[winId] = false;
    } else {
      winRestore[winId] = winBounds[winId];
      winBounds[winId] = lastDeskRc;
      winMaximized[winId] = true;
    }
    bringToFront(winId);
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
    devHits.clear();
    presetItemRcs.length = 0;
    menuItemRcs.length = 0;
    menuItems.length = 0;
    sylphWinRc = DRect.init;

    lastSurfW = surf.w;
    lastSurfH = surf.h;
    dirty = false;
    setFastSurface(surf);

    canvas_.initialize(surf);
    alias c = canvas_;

    // Authentic FL Studio 2026 desktop background (fast direct scanline fill)
    fillRectFast(surf, 0, 0, surf.w, surf.h, pal.bgRoot);

    // 1. Top Menu Bar (24px)
    const int menuH = 24;
    DRect menuRc = DRect(0, 0, surf.w, menuH);
    renderMenuBar(c, surf, menuRc);

    // 2. FL Studio 2026 Modular Transport Toolbar (46px)
    const int topH = 46;
    DRect topRc = DRect(0, menuRc.bottom, surf.w, menuRc.bottom + topH);
    renderTopBar(c, surf, topRc);

    const int pad = 4;
    const int gap = 4;
    DRect workRc = DRect(pad, topRc.bottom + pad, surf.w - pad, surf.h - pad);

    // 3. Left docked Browser (204px) with live search & scrollbar
    DRect deskRc = workRc;
    lastBrowserRc = DRect.init;
    if (visBrowser && workRc.width > 560) {
      const int brW = workRc.width > 1100 ? 204 : 176;
      DRect brRc = DRect(workRc.left, workRc.top, workRc.left + brW, workRc
          .bottom);
      lastBrowserRc = brRc;
      renderBrowserPanel(c, surf, fonts, pal, model, brRc, activeWinId == 3,
          activeBrowserCat, browserSearch, browserScroll, viewHits);
      deskRc.left = brRc.right + gap;
    }

    // Initialize or adapt floating sub-window bounds when desktop size changes
    if (!layoutInitialized || deskRc.width != lastDeskRc.width ||
        deskRc.height != lastDeskRc.height || deskRc.left != lastDeskRc.left) {
      applyLayoutPreset(0, deskRc);
    }

    // 4. Render all visible floating sub-windows in back-to-front Z-order
    foreach (winId; zOrder) {
      if (!isWindowVisible(winId))
        continue;
      DRect wRc = winMaximized[winId] ? deskRc : winBounds[winId];
      const bool act = activeWinId == winId;
      if (winId == 0) {
        renderPlaylistView(c, surf, fonts, pal, model, wRc, act, viewHits, playlistScroll);
      } else if (winId == 1) {
        renderChannelRackView(c, surf, fonts, pal, model, wRc, act, viewHits);
      } else if (winId == 2) {
        renderPianoRollView(c, surf, fonts, pal, model, wRc, act, viewHits, pianoTopNote);
      } else if (winId == 4) {
        renderMixerView(c, surf, fonts, pal, model, wRc, act, viewHits, mixerScroll);
      } else if (winId == 5) {
        sylphWinRc = wRc;
        renderActivePluginWindow(c, surf, wRc, act);
      }
    }

    // 5. Floating Preset Dropdown Overlay (rendered on top of plugin window)
    if (visPlugin && presetDropdownOpen && presetBoxRc.width > 0) {
      renderPresetDropdownOverlay(c, surf);
    }

    // 6. Top Menu Dropdown Overlay
    if (openMenuIdx >= 0 && openMenuIdx < 6) {
      renderMenuDropdown(c, surf, openMenuIdx);
    }

    // 7. Modal Dialog Overlay (Save / Load / Rename / Studio Settings)
    if (modal.isOpen()) {
      modal.render(c, surf, fonts, pal, model);
    }
  }

  private void renderActivePluginWindow(ref Canvas c, ImageRef!RGBA surf, DRect rc,
      bool active) {
    string uri = "builtin://sylph";
    string chName = "Sylph v2";
    auto plug = activeGenerator();
    if (model && model.selectedChannelIndex >= 0 &&
        model.selectedChannelIndex < cast(int)model.channels.length) {
      uri = model.channels[model.selectedChannelIndex].uri;
      chName = model.channels[model.selectedChannelIndex].name;
    }
    RGBA acc = pal.accentCyan;
    string winTitle = chName ~ " — Studio Device";
    if (uri == "builtin://sylph") {
      winTitle = "Sylph v2 — Dual Supersaw & Punch Engine";
      acc = pal.accentCyan;
    } else if (uri == "builtin://prism_wt") {
      winTitle = "Prism WT — Wavetable Morph Synthesizer";
      acc = pal.accentCyan;
    } else if (uri == "builtin://nebula") {
      winTitle = "Nebula — Granular Cloud Engine";
      acc = pal.accentPurple;
    } else if (uri == "builtin://resona") {
      winTitle = "Resona — Modal Physical Modeling";
      acc = pal.accentAmber;
    } else if (uri == "builtin://harmonia") {
      winTitle = "Harmonia — Additive Spectral Synth";
      acc = pal.accentGreen;
    } else if (uri == "builtin://drum_machine") {
      winTitle = "DR-8 — 16-Pad Drum Machine";
      acc = pal.accentOrange;
    }

    auto ch = drawWindowFrameChrome(c, surf, fonts, rc, winTitle, active, acc, pal,
        true);
    viewHits.windowCloses ~= ViewHitLists.WindowCloseHit(ch.closeRc, 5);
    viewHits.windowChromes ~= ViewHitLists.WindowChromeHit(5, rc, ch.headerRc,
        ch.maxRc, ch.closeRc, ch.resizeRc);
    DRect inner = DRect(ch.bodyRc.left + 4, ch.bodyRc.top + 4,
        ch.bodyRc.right - 4, ch.bodyRc.bottom - 4);

    if (uri == "builtin://sylph") {
      renderSylphPanel(c, surf, inner);
    } else if (uri == "builtin://prism_wt") {
      renderPrismWtPanel(c, surf, fonts, pal, plug, inner, devHits);
    } else if (uri == "builtin://nebula") {
      renderNebulaPanel(c, surf, fonts, pal, plug, inner, devHits);
    } else if (uri == "builtin://resona") {
      renderResonaPanel(c, surf, fonts, pal, plug, inner, devHits);
    } else if (uri == "builtin://harmonia") {
      renderHarmoniaPanel(c, surf, fonts, pal, plug, inner, devHits);
    } else if (uri == "builtin://drum_machine") {
      renderDrumMachinePanel(c, surf, fonts, pal, plug, inner, selectedDrumPad, devHits);
    } else {
      renderGenericDevicePanel(c, surf, fonts, pal, plug, inner, devHits);
    }
  }

  private void renderMenuBar(ref Canvas c, ImageRef!RGBA surf, DRect rc) {
    c.fillStyle(pal.bgWindowHeader);
    c.fillRect(rc.left, rc.top, rc.width, rc.height);
    c.fillStyle(pal.borderStrong);
    c.fillRect(rc.left, rc.bottom - 1, rc.width, 1.0f);

    static immutable string[6] MENUS = [
      "FILE", "EDIT", "ADD", "VIEW", "OPTIONS", "HELP"
    ];
    int mx = rc.left + 6;
    foreach (i; 0 .. 6) {
      const int mw = cast(int)MENUS[i].length * 7 + 16;
      DRect mr = DRect(mx, rc.top + 2, mx + mw, rc.bottom - 2);
      menuBarRcs[i] = mr;
      const bool open = openMenuIdx == cast(int)i;
      const bool hov = mr.contains(hoverX, hoverY);
      if (open || hov) {
        drawRoundedRect(c, mr, 3.0f, open ? pal.accentOrange : pal.bgControl);
      }
      drawTextCenter(surf, fonts.bold, mr, MENUS[i], 9.5f, open ? RGBA(16, 18,
          22, 255) : pal.fgText);
      mx += mw + 2;
    }

    // Right-aligned project & theme indicator
    const string themeName = model ? model.palette().name : "FL Default Dark";
    const string hint = (model && model.hintText.length > 0) ? model.hintText
      : "Hibiki DAW // FL Studio 2026 — dplug:canvas";
    drawTextLeft(surf, fonts.regular, DRect(mx + 14, rc.top, rc.right - 140,
        rc.bottom), hint, 9.5f, pal.fgMuted, 2.0f);
    drawTextCenter(surf, fonts.bold, DRect(rc.right - 134, rc.top + 2,
        rc.right - 6, rc.bottom - 2), themeName, 9.0f, pal.accentOrange);
  }

  private void renderMenuDropdown(ref Canvas c, ImageRef!RGBA surf, int idx) {
    if (idx == 0) {
      menuItems = [
        MenuItemEntry("New Project", 100), MenuItemEntry("Save Project...",
            101), MenuItemEntry("Load Project...", 102),
      ];
    } else if (idx == 1) {
      menuItems = [
        MenuItemEntry("Undo (Cmd+Z)", 200),
        MenuItemEntry("Redo (Cmd+Shift+Z)", 201),
        MenuItemEntry("Rename Pattern...", 202),
        MenuItemEntry("Reset Default Layout", 400),
      ];
    } else if (idx == 2) {
      menuItems = [
        MenuItemEntry("+ Sylph v2 (Supersaw)", 300),
        MenuItemEntry("+ Prism WT (Wavetable)", 301),
        MenuItemEntry("+ Nebula (Granular)", 302),
        MenuItemEntry("+ Resona (Modal)", 303),
        MenuItemEntry("+ Harmonia (Additive)", 304),
        MenuItemEntry("+ DR-8 Drum Machine", 305),
      ];
    } else if (idx == 3) {
      menuItems = [
        MenuItemEntry("Layout: Default FL", 400),
        MenuItemEntry("Layout: Tile All (2x2)", 401),
        MenuItemEntry("Layout: Production", 402),
        MenuItemEntry("Layout: Mixing", 403), MenuItemEntry("Toggle Browser",
            404), MenuItemEntry("Toggle Plugin Window", 405),
      ];
    } else if (idx == 4) {
      menuItems = [
        MenuItemEntry("Studio Settings...", 505),
        MenuItemEntry("Theme: FL Default Dark", 500),
        MenuItemEntry("Theme: Ultramarine", 501),
        MenuItemEntry("Theme: Midnight Mint", 502),
        MenuItemEntry("Theme: Warm Amber", 503), MenuItemEntry("Toggle Loop", 504),
      ];
    } else {
      menuItems = [
        MenuItemEntry("Drag headers to move / corners to resize", 600),
        MenuItemEntry("Click SYN or Channel Pill to open Synth", 601),
      ];
    }

    const int itemH = 24;
    const int mw = 224;
    const int mh = cast(int)menuItems.length * itemH + 8;
    const int mx = menuBarRcs[idx].left;
    const int my = menuBarRcs[idx].bottom + 2;
    DRect popRc = DRect(mx, my, mx + mw, my + mh);
    c.fillStyle(RGBA(0, 0, 0, 110));
    c.fillRect(popRc.left + 3, popRc.top + 4, popRc.width, popRc.height);
    drawHardwareCard(c, popRc, pal.bgPanelTop, pal.bgWindowHeader, pal
        .accentOrange, 4.0f);

    foreach (i, const ref item; menuItems) {
      DRect ir = DRect(popRc.left + 4, popRc.top + 4 + cast(int)i * itemH,
          popRc.right - 4, popRc.top + 4 + cast(int)(i + 1) * itemH - 2);
      menuItemRcs ~= ir;
      const bool hov = ir.contains(hoverX, hoverY);
      if (hov) {
        drawRoundedRect(c, ir, 3.0f, withAlpha(pal.accentOrange, 210));
      }
      drawTextLeft(surf, fonts.regular, ir, item.label, 10.0f, hov ? RGBA(16,
          18, 22, 255) : pal.fgText, 8.0f);
    }
  }

  private void addGeneratorChannel(string name, string uri, string cat) {
    if (cb.onAddChannel !is null) {
      cb.onAddChannel(name, uri, cat);
    } else if (model) {
      const int chIdx = cast(int)model.channels.length;
      ChannelState ch;
      ch.initDefaults();
      ch.index = chIdx;
      ch.name = name;
      ch.uri = uri;
      ch.category = cat;
      ch.color = uri == "builtin://drum_machine" ? 0x00FF8F2D : 0x003ED6C4;
      ch.mixerInsert = (chIdx % 11) + 1;
      ch.generatorPlugin = TransportModel.makeDefaultPluginSlot(name, uri, true, 0);
      model.channels ~= ch;
      model.selectedChannelIndex = chIdx;
    }
    visPlugin = true;
    bringToFront(5);
  }

  private void executeMenuAction(int actionId) {
    if (actionId == 100 && model) {
      model.initDefaultTemplate();
      model.hintText = "New Project initialized";
    } else if (actionId == 101) {
      modal.openTextPrompt(DModalKind.SAVE_PROJECT, "Save Project",
          "Project file path (.hbk):",
          model ? model.currentProjectPath : "build/hibiki_save.hbk");
      browserSearch.focused = false;
    } else if (actionId == 102) {
      modal.openTextPrompt(DModalKind.LOAD_PROJECT, "Load Project",
          "Project file path (.hbk):",
          model ? model.currentProjectPath : "build/hibiki_save.hbk");
      browserSearch.focused = false;
    } else if (actionId == 200) {
      if (cb.onUndoRedo !is null)
        cb.onUndoRedo(false);
    } else if (actionId == 201) {
      if (cb.onUndoRedo !is null)
        cb.onUndoRedo(true);
    } else if (actionId == 202) {
      const string pName = (model && model.selectedPatternIndex >= 0 &&
          model.selectedPatternIndex < cast(int)model.patterns.length) ? model
        .patterns[model.selectedPatternIndex].name : "Pattern 1";
      modal.openTextPrompt(DModalKind.RENAME_PATTERN, "Rename Pattern", "Pattern name:",
          pName);
      browserSearch.focused = false;
    } else if (actionId == 300) {
      addGeneratorChannel("Sylph", "builtin://sylph", "Synths");
    } else if (actionId == 301) {
      addGeneratorChannel("Prism WT", "builtin://prism_wt", "Synths");
    } else if (actionId == 302) {
      addGeneratorChannel("Nebula", "builtin://nebula", "Synths");
    } else if (actionId == 303) {
      addGeneratorChannel("Resona", "builtin://resona", "Synths");
    } else if (actionId == 304) {
      addGeneratorChannel("Harmonia", "builtin://harmonia", "Synths");
    } else if (actionId == 305) {
      addGeneratorChannel("DR-8", "builtin://drum_machine", "Drums");
    } else if (actionId >= 400 && actionId <= 403) {
      applyLayoutPreset(actionId - 400, lastDeskRc);
    } else if (actionId == 404) {
      visBrowser = !visBrowser;
    } else if (actionId == 405) {
      visPlugin = !visPlugin;
      if (visPlugin)
        bringToFront(5);
    } else if (actionId == 500 && model) {
      model.themeId = FlThemeId.DEFAULT_DARK;
    } else if (actionId == 501 && model) {
      model.themeId = FlThemeId.ULTRAMARINE;
    } else if (actionId == 502 && model) {
      model.themeId = FlThemeId.MIDNIGHT_MINT;
    } else if (actionId == 503 && model) {
      model.themeId = FlThemeId.WARM_AMBER;
    } else if (actionId == 504 && model) {
      model.loopEnabled = !model.loopEnabled;
    } else if (actionId == 505) {
      modal.openSettings();
      browserSearch.focused = false;
    } else if (actionId >= 600 && model) {
      model.hintText = "Drag window title bars to move, bottom-right corner to resize, click SYN for Synth UI";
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

    DRect transWell = DRect(x, top, x + 318, bot);
    drawRoundedRect(c, transWell, 4.0f, pal.bgToolbarWell, pal.borderSubtle, 1.0f);

    DRect modeRc = DRect(x + 3, top + 3, x + 49, bot - 3);
    DRect playRc = DRect(x + 52, top + 3, x + 82, bot - 3);
    DRect stopRc = DRect(x + 85, top + 3, x + 115, bot - 3);
    DRect recRc = DRect(x + 118, top + 3, x + 148, bot - 3);
    DRect loopRc = DRect(x + 151, top + 3, x + 181, bot - 3);
    pills ~= PillHit(modeRc, isSong ? "SONG" : "PAT", isSong, pal.accentOrange, 10,
        0, 0.0f, 0);
    drawPill(c, surf, pills[$ - 1]);

    // SVG icon transport buttons (PLAY, STOP, REC, LOOP)
    pills ~= PillHit(playRc, "", playing, pal.accentGreen, 2, 0, 0.0f, 0);
    pills ~= PillHit(stopRc, "", !playing && !recording, pal.accentAmber, 2, 0, 0.0f,
        1);
    pills ~= PillHit(recRc, "", recording, pal.accentRed, 2, 0, 0.0f, 2);
    pills ~= PillHit(loopRc, "", loopOn, pal.accentCyan, 13, 0, 0.0f, 0);
    const DSvgIcon[4] tIcons = [
      DSvgIcon.PLAY, DSvgIcon.STOP, DSvgIcon.RECORD, DSvgIcon.LOOP
    ];
    foreach (ti; 0 .. 4) {
      const auto pl = pills[$ - 4 + ti];
      drawRoundedRect(c, pl.rc, 4.0f, pl.active ? pl.activeCol : pal.bgControl);
      DRect icRc = DRect(pl.rc.midX - 7, pl.rc.midY - 7, pl.rc.midX + 7, pl.rc
          .midY + 7);
      drawSvgIcon(c, icRc, tIcons[ti], pl.active ? RGBA(16, 18, 22, 255) : pal
          .fgText);
    }

    // BPM LCD readout (vertical drag adjusts tempo)
    bpmRc = DRect(x + 185, top + 3, x + 247, bot - 3);
    drawHardwareCard(c, bpmRc, pal.bgOled, pal.bgOled, pal.borderSubtle, 3.0f, true);
    const double bpm = model ? model.bpm : 140.0;
    drawTextCenter(surf, fonts.bold, bpmRc, format("%.1f", bpm), 11.5f, pal
        .accentOrange);

    // Bar:Beat LCD readout
    DRect timeRc = DRect(x + 250, top + 3, x + 315, bot - 3);
    drawHardwareCard(c, timeRc, pal.bgOled, pal.bgOled, pal.borderSubtle, 3.0f, true);
    const double sec = model ? model.playheadPosSec : 0.0;
    const double beats = sec * (bpm / 60.0);
    const int bar = cast(int)(beats / 4.0) + 1;
    const int beat = (cast(int)beats % 4) + 1;
    drawTextCenter(surf, fonts.bold, timeRc, format("%03d:%02d", bar, beat),
        11.0f, loopOn ? pal.accentGreen : pal.fgText);
    x = transWell.right + 8;

    // 2b. Undo / Redo SVG icon buttons
    DRect histWell = DRect(x, top, x + 64, bot);
    drawRoundedRect(c, histWell, 4.0f, pal.bgToolbarWell, pal.borderSubtle, 1.0f);
    DRect undoRc = DRect(x + 3, top + 3, x + 31, bot - 3);
    DRect redoRc = DRect(x + 33, top + 3, x + 61, bot - 3);
    pills ~= PillHit(undoRc, "", false, pal.accentOrange, 14, 0, 0.0f, 0);
    pills ~= PillHit(redoRc, "", false, pal.accentOrange, 14, 0, 0.0f, 1);
    drawRoundedRect(c, undoRc, 3.0f, pal.bgControl);
    drawRoundedRect(c, redoRc, 3.0f, pal.bgControl);
    drawSvgIcon(c, DRect(undoRc.midX - 7, undoRc.midY - 7, undoRc.midX + 7,
        undoRc.midY + 7), DSvgIcon.UNDO, pal.fgText);
    drawSvgIcon(c, DRect(redoRc.midX - 7, redoRc.midY - 7, redoRc.midX + 7,
        redoRc.midY + 7), DSvgIcon.REDO, pal.fgText);
    x = histWell.right + 8;

    // 3. Pattern Selector (< Pattern 1 >) with SVG chevron icons
    DRect patWell = DRect(x, top, x + 146, bot);
    drawRoundedRect(c, patWell, 4.0f, pal.bgToolbarWell, pal.borderSubtle, 1.0f);
    DRect pPrev = DRect(x + 2, top + 3, x + 22, bot - 3);
    DRect pLbl = DRect(x + 24, top + 3, x + 122, bot - 3);
    DRect pNext = DRect(x + 124, top + 3, x + 144, bot - 3);
    pills ~= PillHit(pPrev, "", false, pal.accentOrange, 12, 0, 0.0f, -1);
    pills ~= PillHit(pNext, "", false, pal.accentOrange, 12, 0, 0.0f, 1);
    drawRoundedRect(c, pPrev, 3.0f, pal.bgControl);
    drawRoundedRect(c, pNext, 3.0f, pal.bgControl);
    drawSvgIcon(c, DRect(pPrev.midX - 6, pPrev.midY - 6, pPrev.midX + 6,
        pPrev.midY + 6), DSvgIcon.CHEVRON_LEFT, pal.fgText);
    drawSvgIcon(c, DRect(pNext.midX - 6, pNext.midY - 6, pNext.midX + 6,
        pNext.midY + 6), DSvgIcon.CHEVRON_RIGHT, pal.fgText);
    const string patName = (model && model.selectedPatternIndex >= 0 &&
        model.selectedPatternIndex < cast(int)model.patterns.length) ? model
      .patterns[model.selectedPatternIndex].name : "Pattern 1";
    drawHardwareCard(c, pLbl, pal.bgOled, pal.bgOled, pal.borderSubtle, 3.0f, true);
    drawTextCenter(surf, fonts.bold, pLbl, patName, 10.0f, pal.fgText);
    x = patWell.right + 8;

    // 4. FL Studio 2026 Workspace Window Switchers (crisp SVG vector icons!)
    DRect winWell = DRect(x, top, x + 194, bot);
    drawRoundedRect(c, winWell, 4.0f, pal.bgToolbarWell, pal.borderSubtle, 1.0f);
    static immutable DSvgIcon[6] W_ICONS = [
      DSvgIcon.WIN_PLAYLIST, DSvgIcon.WIN_CHANNEL_RACK,
      DSvgIcon.WIN_PIANO_ROLL,
      DSvgIcon.WIN_BROWSER, DSvgIcon.WIN_MIXER, DSvgIcon.WIN_PLUGIN,
    ];
    const bool[6] wVis = [
      visPlaylist, visChannelRack, visPianoRoll, visBrowser, visMixer, visPlugin
    ];
    const RGBA[6] wCols = [
      pal.accentGreen, pal.accentOrange, pal.noteFill, pal.accentAmber,
      pal.accentCyan, pal.accentPurple
    ];
    foreach (i; 0 .. 6) {
      DRect wr = DRect(x + 3 + cast(int)i * 31 + 1, top + 3, x + 3 + cast(int)i * 31 + 30,
          bot - 3);
      pills ~= PillHit(wr, "", wVis[i], wCols[i], 11, 0, 0.0f, cast(int)i);
      drawRoundedRect(c, wr, 4.0f, wVis[i] ? wCols[i] : pal.bgControl);
      DRect icRc = DRect(wr.midX - 8, wr.midY - 8, wr.midX + 8, wr.midY + 8);
      drawSvgIcon(c, icRc, W_ICONS[i], wVis[i] ? RGBA(16, 18, 22, 255) : pal
          .fgText);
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

  private void submitModal() {
    if (!modal.isOpen())
      return;
    const auto k = modal.kind;
    const string val = modal.input.text;
    modal.close();
    if (k == DModalKind.SAVE_PROJECT) {
      if (model && val.length > 0)
        model.currentProjectPath = val;
      if (cb.onSaveProject !is null)
        cb.onSaveProject();
      if (model)
        model.hintText = "Saved: " ~ (val.length > 0 ? val : "project");
    } else if (k == DModalKind.LOAD_PROJECT) {
      if (model && val.length > 0)
        model.currentProjectPath = val;
      if (cb.onLoadProject !is null)
        cb.onLoadProject();
      if (model)
        model.hintText = "Loaded: " ~ (val.length > 0 ? val : "project");
    } else if (k == DModalKind.RENAME_PATTERN) {
      if (model && val.length > 0 && model.selectedPatternIndex >= 0 &&
          model.selectedPatternIndex < cast(int)model.patterns.length) {
        model.patterns[model.selectedPatternIndex].name = val;
        model.hintText = "Renamed pattern to: " ~ val;
      }
    }
  }

  /// Handles left/right mouse button down. Returns true if UI state changed.
  bool onMouseDown(int x, int y, bool rightButton = false) {
    hoverX = x;
    hoverY = y;

    // -1. Active Modal Dialog absorbs all pointer events
    if (modal.isOpen()) {
      if (modal.cancelRc.contains(x, y)) {
        modal.close();
        return true;
      }
      if (modal.okRc.width > 0 && modal.okRc.contains(x, y)) {
        submitModal();
        return true;
      }
      if (modal.kind == DModalKind.SETTINGS && model) {
        static immutable FlThemeId[4] TIDS = [
          FlThemeId.DEFAULT_DARK, FlThemeId.ULTRAMARINE,
          FlThemeId.MIDNIGHT_MINT, FlThemeId.WARM_AMBER,
        ];
        foreach (i; 0 .. 4) {
          if (modal.themeRcs[i].contains(x, y)) {
            model.themeId = TIDS[i];
            return true;
          }
        }
        static immutable int[3] LATS = [5, 10, 20];
        foreach (i; 0 .. 3) {
          if (modal.latencyRcs[i].contains(x, y)) {
            model.bufferLatencyMs = LATS[i];
            return true;
          }
        }
        if (modal.ghostRc.contains(x, y)) {
          model.ghostNotesEnabled = !model.ghostNotesEnabled;
          return true;
        }
        if (modal.loopRc.contains(x, y)) {
          model.loopEnabled = !model.loopEnabled;
          return true;
        }
      } else {
        modal.input.focused = modal.input.lastRc.contains(x, y);
      }
      if (!modal.boxRc.contains(x, y)) {
        modal.close();
      }
      return true;
    }

    // Browser search bar focus check
    if (visBrowser && browserSearch.lastRc.contains(x, y)) {
      browserSearch.focused = true;
      activeWinId = 3;
      openMenuIdx = -1;
      return true;
    }
    browserSearch.focused = false;

    // 0. Top Menu Dropdown overlay gets absolute highest priority
    if (openMenuIdx >= 0) {
      foreach (i, ir; menuItemRcs) {
        if (ir.contains(x, y) && i < menuItems.length) {
          const int act = menuItems[i].actionId;
          openMenuIdx = -1;
          executeMenuAction(act);
          return true;
        }
      }
      foreach (i; 0 .. 6) {
        if (menuBarRcs[i].contains(x, y)) {
          openMenuIdx = (openMenuIdx == cast(int)i) ? -1 : cast(int)i;
          return true;
        }
      }
      openMenuIdx = -1;
      return true;
    }

    // 0b. Top Menu Bar buttons
    foreach (i; 0 .. 6) {
      if (menuBarRcs[i].contains(x, y)) {
        openMenuIdx = cast(int)i;
        presetDropdownOpen = false;
        return true;
      }
    }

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
        addGeneratorChannel("Sylph", "builtin://sylph", "Synths");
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
        const bool nextVis = !isWindowVisible(pl.auxIdx);
        setWindowVisible(pl.auxIdx, nextVis);
        if (nextVis)
          bringToFront(pl.auxIdx);
      } else if (pl.kind == 12 && model && model.patterns.length > 0) {
        int np = model.selectedPatternIndex + pl.auxIdx;
        if (np < 0)
          np = cast(int)model.patterns.length - 1;
        else if (np >= cast(int)model.patterns.length)
          np = 0;
        model.selectedPatternIndex = np;
      } else if (pl.kind == 13 && model) {
        model.loopEnabled = !model.loopEnabled;
      } else if (pl.kind == 14) {
        if (cb.onUndoRedo !is null)
          cb.onUndoRedo(pl.auxIdx != 0);
      }
      return true;
    }

    // 2b. Floating window chrome (top-most Z-order first: close, maximize, move header, resize grip)
    foreach_reverse (const ref wc; viewHits.windowChromes) {
      if (wc.closeRc.contains(x, y)) {
        setWindowVisible(wc.winId, false);
        return true;
      }
      if (wc.maxRc.contains(x, y)) {
        toggleWindowMaximize(wc.winId);
        return true;
      }
      if (wc.headerRc.contains(x, y)) {
        bringToFront(wc.winId);
        if (!winMaximized[wc.winId]) {
          dragKind = 5;
          dragWinId = wc.winId;
          dragStartX = x;
          dragStartY = y;
          dragStartBounds = winBounds[wc.winId];
        }
        return true;
      }
      if (wc.resizeRc.contains(x, y)) {
        bringToFront(wc.winId);
        if (!winMaximized[wc.winId]) {
          dragKind = 6;
          dragWinId = wc.winId;
          dragStartX = x;
          dragStartY = y;
          dragStartBounds = winBounds[wc.winId];
        }
        return true;
      }
    }

    // Docked Browser close button
    foreach_reverse (const ref wc; viewHits.windowCloses) {
      if (wc.winId == 3 && wc.rc.contains(x, y)) {
        visBrowser = false;
        return true;
      }
    }

    // 3. BPM drag
    if (bpmRc.contains(x, y) && model) {
      dragKind = 4;
      dragStartY = y;
      dragStartVal = cast(float)model.bpm;
      return true;
    }

    // Determine top-most floating window containing `(x, y)` so background views don't steal clicks
    int hitFloatWin = -1;
    foreach_reverse (const ref wc; viewHits.windowChromes) {
      if (wc.boundsRc.contains(x, y)) {
        hitFloatWin = wc.winId;
        bringToFront(wc.winId);
        break;
      }
    }

    // 4. Floating Plugin window controls (Sylph v2 + Prism/Nebula/Resona/Harmonia/DR-8)
    if (hitFloatWin == 5) {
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
      foreach (const ref pr; devHits.presets) {
        if (!pr.rc.contains(x, y))
          continue;
        auto plug = activeGenerator();
        if (plug !is null)
          plug.presetIndex = pr.presetIdx;
        return true;
      }
      foreach (const ref pd; devHits.pads) {
        if (!pd.rc.contains(x, y))
          continue;
        selectedDrumPad = pd.padIdx;
        if (cb.onAuditionNote !is null) {
          cb.onAuditionNote(model ? model.selectedChannelIndex : 0, pd.midiNote);
        }
        return true;
      }
      foreach (const ref dkn; devHits.knobs) {
        if (!dkn.rc.contains(x, y))
          continue;
        if (rightButton) {
          emitParam(dkn.paramId, dkn.defaultVal, dkn.defaultVal);
        } else {
          dragKind = 1;
          dragParamId = dkn.paramId;
          dragDefaultVal = dkn.defaultVal;
          dragStartY = y;
          dragStartVal = readParam(activeGenerator(), dkn.paramId, dkn.defaultVal);
        }
        return true;
      }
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
        if (bi.isGenerator && bi.uri.length > 0) {
          addGeneratorChannel(bi.name, bi.uri,
              bi.uri == "builtin://drum_machine" ? "Drums" : "Synths");
        }
        model.hintText = "Selected: " ~ bi.name;
        return true;
      }
    }

    // 7. Playlist tools & track mutes
    if (hitFloatWin == 0) {
      foreach (const ref pt; viewHits.playlistTools) {
        if (pt.rc.contains(x, y) && model) {
          model.playlistTool = pt.tool;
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
              return true;
            }
          }
        }
      }
      return true;
    }

    // 8. Channel Rack (+ SYLPH, channel pill/mute, and 16-step sequencer per row)
    if (hitFloatWin == 1) {
      if (viewHits.channelAddBtnRc.contains(x, y)) {
        addGeneratorChannel("Sylph", "builtin://sylph", "Synths");
        return true;
      }
      foreach (const ref cr; viewHits.channelRows) {
        if (cr.muteRc.contains(x, y) && model && cr.channelIdx < cast(int)model
            .channels.length) {
          model.channels[cr.channelIdx].muted = !model.channels[cr.channelIdx]
            .muted;
          return true;
        }
        if (cr.pillRc.contains(x, y) && model && cr.channelIdx < cast(int)model
            .channels.length) {
          model.selectedChannelIndex = cr.channelIdx;
          visPlugin = true;
          bringToFront(5);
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
            return true;
          }
        }
      }
      return true;
    }

    // 9. Piano Roll grid click (toggle/add MIDI note)
    if (hitFloatWin == 2) {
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
          return true;
        }
      }
      return true;
    }

    // 10. Mixer strips (select + fader + mute + solo)
    if (hitFloatWin == 4) {
      foreach (const ref ms; viewHits.mixerStrips) {
        if (ms.selectRc.contains(x, y) && model) {
          model.selectedMixerInsert = ms.trackIdx;
          return true;
        }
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
          const float v = 1.0f - clamp01(cast(float)(y - ms.faderRc.top) / cast(
              float)(ms.faderRc.height > 1 ? ms.faderRc.height : 1));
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
      return true;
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
    if (dragKind == 5 && dragWinId >= 0 && dragWinId < 6) {
      const int dx = x - dragStartX;
      const int dy = y - dragStartY;
      DRect cand = DRect(dragStartBounds.left + dx, dragStartBounds.top + dy,
          dragStartBounds.right + dx, dragStartBounds.bottom + dy);
      winBounds[dragWinId] = snapWindowBounds(dragWinId, cand);
      return true;
    }
    if (dragKind == 6 && dragWinId >= 0 && dragWinId < 6) {
      int nw = dragStartBounds.width + (x - dragStartX);
      int nh = dragStartBounds.height + (y - dragStartY);
      if (nw < 240)
        nw = 240;
      if (nh < 150)
        nh = 150;
      if (dragStartBounds.left + nw > lastDeskRc.right)
        nw = lastDeskRc.right - dragStartBounds.left;
      if (dragStartBounds.top + nh > lastDeskRc.bottom)
        nh = lastDeskRc.bottom - dragStartBounds.top;
      winBounds[dragWinId] = DRect(dragStartBounds.left, dragStartBounds.top,
          dragStartBounds.left + nw, dragStartBounds.top + nh);
      return true;
    }
    return presetDropdownOpen || openMenuIdx >= 0;
  }

  void onMouseUp() {
    dragKind = 0;
    dragMixerTrack = -1;
    dragWinId = -1;
  }

  /// Handles UTF-8 text input (`SDL_TEXTINPUT`) for focused `DTextField` (modal or browser search).
  bool onTextInput(const(char)[] utf8) {
    if (modal.isOpen() && modal.input.focused) {
      modal.input.appendUtf8(utf8);
      return true;
    }
    if (browserSearch.focused) {
      browserSearch.appendUtf8(utf8);
      browserScroll = 0;
      return true;
    }
    return false;
  }

  /// Handles key presses (`Backspace=8`, `Enter=13`, `Escape=27`, `Space=32`, `Cmd/Ctrl+Z`).
  bool onKeyDown(int keyCode, bool ctrlOrCmd = false, bool shift = false) {
    if (modal.isOpen()) {
      if (keyCode == 27) {
        modal.close();
        return true;
      }
      if (keyCode == 13 && modal.kind != DModalKind.SETTINGS) {
        submitModal();
        return true;
      }
      if (keyCode == 8 && modal.input.focused) {
        modal.input.backspace();
        return true;
      }
      return true;
    }
    if (browserSearch.focused) {
      if (keyCode == 27) {
        browserSearch.clear();
        browserSearch.focused = false;
        browserScroll = 0;
        return true;
      }
      if (keyCode == 13) {
        browserSearch.focused = false;
        return true;
      }
      if (keyCode == 8) {
        browserSearch.backspace();
        browserScroll = 0;
        return true;
      }
      return false;
    }
    if (keyCode == 27) {
      if (openMenuIdx >= 0 || presetDropdownOpen) {
        openMenuIdx = -1;
        presetDropdownOpen = false;
        return true;
      }
      return false;
    }
    if (keyCode == 32 && model) {
      if (cb.onTransport !is null)
        cb.onTransport(model.isPlaying ? 1 : 0);
      return true;
    }
    if (ctrlOrCmd && (keyCode == 'z' || keyCode == 'Z')) {
      if (cb.onUndoRedo !is null)
        cb.onUndoRedo(shift);
      return true;
    }
    return false;
  }

  /// Handles mouse wheel scrolling (`deltaY > 0` = scroll up) over Browser, Playlist, Piano Roll, and Mixer.
  bool onMouseWheel(int x, int y, int deltaY) {
    if (deltaY == 0 || modal.isOpen())
      return false;
    const int step = deltaY > 0 ? -1 : 1;
    if (visBrowser && lastBrowserRc.contains(x, y)) {
      browserScroll += step;
      if (browserScroll < 0)
        browserScroll = 0;
      return true;
    }
    foreach_reverse (const ref wc; viewHits.windowChromes) {
      if (!wc.boundsRc.contains(x, y))
        continue;
      if (wc.winId == 0) {
        playlistScroll += step;
        if (playlistScroll < 0)
          playlistScroll = 0;
        if (playlistScroll > 10)
          playlistScroll = 10;
        return true;
      } else if (wc.winId == 2) {
        pianoTopNote -= step * 2;
        if (pianoTopNote < 48)
          pianoTopNote = 48;
        if (pianoTopNote > 96)
          pianoTopNote = 96;
        return true;
      } else if (wc.winId == 4) {
        mixerScroll += step;
        if (mixerScroll < 0)
          mixerScroll = 0;
        if (mixerScroll > 11)
          mixerScroll = 11;
        return true;
      }
      return false;
    }
    return false;
  }
}

unittest {
  TransportModel model;
  model.initDefaultTemplate();
  model.channels[0].name = "Sylph";
  model.channels[0].uri = "builtin://sylph";
  model.channels[0].generatorPlugin = TransportModel.makeDefaultPluginSlot(
      "Sylph", "builtin://sylph", true, 0);

  auto view = new DplugDawView(&model);
  auto img = new OwnedImage!RGBA();
  img.size(1280, 820, 0, 16);

  // 1. Default FL Studio 2026 workspace (Menu Bar + Browser + 4 floating tiled windows)
  view.render(img.toRef());
  assert(view.viewHits.browserTabs.length == 4, "Expected 4 Browser category tabs");
  assert(view.viewHits.playlistTools.length == 5, "Expected 5 Playlist tools");
  assert(view.viewHits.channelRows.length >= 4, "Expected Channel Rack rows");
  assert(view.viewHits.steps.length >= 64, "Expected 16-step sequencer per channel row");
  assert(view.viewHits.mixerStrips.length >= 5, "Expected Studio Mixer strips");
  assert(view.viewHits.windowChromes.length == 4, "Expected 4 draggable desktop window chromes");

  // 2. Drag Playlist header to move window & verify bounds updated
  const auto plChrome = view.viewHits.windowChromes[0];
  const int origLeft = view.winBounds[0].left;
  assert(view.onMouseDown(plChrome.headerRc.midX, plChrome.headerRc.midY));
  assert(view.dragKind == 5 && view.dragWinId == 0);
  assert(view.onMouseMove(plChrome.headerRc.midX + 40, plChrome.headerRc.midY + 25));
  assert(view.winBounds[0].left > origLeft);
  view.onMouseUp();

  // 3. Open Top Menu Bar `ADD` (index 2) and add Prism WT synth
  assert(view.onMouseDown(view.menuBarRcs[2].midX, view.menuBarRcs[2].midY));
  assert(view.openMenuIdx == 2);
  view.render(img.toRef());
  assert(view.menuItemRcs.length == 6);
  // Click '+ Prism WT (Wavetable)' (item 1)
  assert(view.onMouseDown(view.menuItemRcs[1].midX, view.menuItemRcs[1].midY));
  assert(view.openMenuIdx == -1 && view.visPlugin);
  view.render(img.toRef());
  assert(view.devHits.knobs.length == 12, "Expected 12 PBR knobs on Prism WT panel");
  assert(view.devHits.presets.length == 6, "Expected 6 curated presets on Prism WT panel");

  // 4. Switch to DR-8 Drum Machine and verify 16 pads + 4 inspector knobs
  view.executeMenuAction(305);
  view.render(img.toRef());
  assert(view.devHits.pads.length == 16, "Expected 16 pads on DR-8 Drum Machine");
  assert(view.devHits.knobs.length == 4, "Expected 4 inspector knobs on DR-8");

  // 5. Switch back to channel 0 (Sylph v2) & exercise preset dropdown + ADSR fader
  model.selectedChannelIndex = 0;
  view.render(img.toRef());
  assert(view.knobs.length == 33, "Expected 33 PBR knobs across Sylph v2 panel");
  assert(view.sliders.length == 16, "Expected 16 visual ADSR fader bars");

  int paramEmits = 0;
  view.cb.onSetParam = (int t, int p, uint pid, float v) { ++paramEmits; };
  assert(view.onMouseDown(view.presetBoxRc.midX, view.presetBoxRc.midY));
  assert(view.presetDropdownOpen);
  view.render(img.toRef());
  assert(view.presetItemRcs.length == 6);
  assert(view.onMouseDown(view.presetItemRcs[1].midX, view.presetItemRcs[1].midY));
  assert(!view.presetDropdownOpen && paramEmits == 71);
  assert(model.channels[0].generatorPlugin.presetIndex == 1);

  uint lastPid = 999;
  view.cb.onSetParam = (int t, int p, uint pid, float v) { lastPid = pid; };
  const auto sl0 = view.sliders[0];
  assert(view.onMouseDown(sl0.rc.midX, sl0.rc.midY));
  assert(lastPid == 13);
  view.onMouseUp();

  // 6. Browser live search typing & filtering
  view.visPlugin = false;
  view.render(img.toRef());
  const size_t allItems = view.viewHits.browserItems.length;
  assert(view.onMouseDown(view.browserSearch.lastRc.midX, view.browserSearch
      .lastRc.midY));
  assert(view.browserSearch.focused);
  assert(view.onTextInput("prism"));
  view.render(img.toRef());
  assert(view.viewHits.browserItems.length == 1, "Expected 'prism' search to filter to 1 item");
  assert(view.onKeyDown(27)); // Escape clears & unfocuses search
  assert(!view.browserSearch.focused && view.browserSearch.text.length == 0);

  // 7. Save Project modal prompt + text edit + Enter submit
  bool savedCalled = false;
  view.cb.onSaveProject = () { savedCalled = true; };
  view.executeMenuAction(101);
  assert(view.modal.isOpen() && view.modal.kind == DModalKind.SAVE_PROJECT);
  view.render(img.toRef());
  view.modal.input.clear();
  assert(view.onTextInput("demo.hbk"));
  assert(view.onKeyDown(13)); // Enter submits modal
  assert(!view.modal.isOpen() && savedCalled && model.currentProjectPath == "demo.hbk");

  // 8. Studio Settings modal + theme switch + mouse wheel scroll
  view.executeMenuAction(505);
  assert(view.modal.isOpen() && view.modal.kind == DModalKind.SETTINGS);
  view.render(img.toRef());
  assert(view.onMouseDown(view.modal.themeRcs[1].midX, view.modal.themeRcs[1]
      .midY));
  assert(model.themeId == FlThemeId.ULTRAMARINE);
  assert(view.onKeyDown(27)); // Escape closes settings
  assert(!view.modal.isOpen());
  view.render(img.toRef());
  const int origTop = view.pianoTopNote;
  assert(view.onMouseWheel(view.winBounds[2].midX, view.winBounds[2].midY, 1));
  assert(view.pianoTopNote == origTop + 2);
}
