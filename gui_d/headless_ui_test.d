module gui_d.headless_ui_test;

import dlangui;
import dlangui.core.events : KeyAction, KeyCode, KeyEvent, KeyFlag, MouseAction,
  MouseButton, MouseEvent, MouseFlag;
import dlangui.graphics.drawbuf : ColorDrawBuf;
import dlangui.graphics.fonts : _gamma256, FontManager, FontRef, glyph_gamma_table;
import dlangui.graphics.ftfonts : FreeTypeFontManager;
import dlangui.graphics.resources : drawableCache, DrawableCache;
import dlangui.widgets.styles : createDefaultTheme, currentTheme;
import dlangui.widgets.widget : Visibility;
import gui_d.browser_panel : BrowserPanel;
import gui_d.channel_rack : ChannelRackWidget;
import gui_d.device_panels : applyBuiltinDevicePreset, buildBuiltinDeviceLayout,
  BuiltinDeviceKind,
  BuiltinDeviceUiState, deleteUserDevicePreset, drawBuiltinDevicePanel,
  handleBuiltinDeviceMouse,
  listUserDevicePresets, loadUserDevicePreset,
  preferredDeviceBodySize, resolveBuiltinDeviceKind, saveUserDevicePreset;
import gui_d.mixer_view : MixerCanvasWidget;
import gui_d.piano_roll : PianoRollCanvasWidget;
import gui_d.plugin_window : PluginWrapperWidget, WrapperTargetKind;
import gui_d.theme : getFlPalette, registerBundledDawFonts;
import gui_d.timeline_view : TimelineCanvasWidget;
import gui_d.toolbar : FlToolbarWidget;
import gui_d.transport_model : ParamItemState, PluginSlotState, TransportModel;
import gui_d.workspace : DesktopLayoutPreset, FlDesktopCanvas, FlWindowFrame;

private __gshared FontManager gPinnedFontManager;

private void initHeadlessFonts() {
  if (_gamma256 is null) {
    _gamma256 = new glyph_gamma_table!256(1.0);
  }
  if (FontManager.instance is null) {
    FontManager.instance = new FreeTypeFontManager();
  }
  gPinnedFontManager = FontManager.instance;
  registerBundledDawFonts();
  if (drawableCache is null) {
    drawableCache = new DrawableCache();
  }
  if (currentTheme is null) {
    currentTheme = createDefaultTheme();
  }
}

private void sendClick(Widget w, int x, int y, MouseButton btn = MouseButton.Left,
    ushort flags = 0) {
  auto down = new MouseEvent(MouseAction.ButtonDown, btn, flags, cast(short)x, cast(
      short)y, 0);
  auto up = new MouseEvent(MouseAction.ButtonUp, btn, flags, cast(short)x, cast(short)y,
      0);
  w.onMouseEvent(down);
  w.onMouseEvent(up);
}

private void sendDrag(Widget w, int x0, int y0, int x1, int y1,
    MouseButton btn = MouseButton.Left, ushort flags = MouseFlag.LButton) {
  auto down = new MouseEvent(MouseAction.ButtonDown, btn, flags, cast(short)x0, cast(
      short)y0, 0);
  auto moveMid = new MouseEvent(MouseAction.Move, btn, flags,
      cast(short)((x0 + x1) / 2), cast(short)((y0 + y1) / 2), 0);
  auto moveEnd = new MouseEvent(MouseAction.Move, btn, flags, cast(short)x1, cast(
      short)y1, 0);
  auto up = new MouseEvent(MouseAction.ButtonUp, btn, 0, cast(short)x1, cast(short)y1,
      0);
  w.onMouseEvent(down);
  w.onMouseEvent(moveMid);
  w.onMouseEvent(moveEnd);
  w.onMouseEvent(up);
}

private void sendWheel(Widget w, int x, int y, short delta, ushort flags = 0) {
  auto ev = new MouseEvent(MouseAction.Wheel, MouseButton.None, flags,
      cast(short)x, cast(short)y, delta);
  w.onMouseEvent(ev);
}

private bool bufferHasNonUniformPixels(ColorDrawBuf buf, Rect rc) {
  if (buf is null || rc.width <= 2 || rc.height <= 2)
    return false;
  const int x0 = rc.left < 0 ? 0 : rc.left;
  const int y0 = rc.top < 0 ? 0 : rc.top;
  const int x1 = rc.right > buf.width ? buf.width : rc.right;
  const int y1 = rc.bottom > buf.height ? buf.height : rc.bottom;
  if (x1 <= x0 || y1 <= y0)
    return false;
  uint first = buf.scanLine(y0)[x0];
  for (int y = y0; y < y1; y += 4) {
    auto row = buf.scanLine(y);
    for (int x = x0; x < x1; x += 4) {
      if (row[x] != first)
        return true;
    }
  }
  return false;
}

unittest {
  initHeadlessFonts();

  TransportModel model;
  model.initDefaultTemplate();
  model.channels[0].name = "Sylph";
  model.channels[0].uri = "builtin://sylph";
  model.channels[0].generatorPlugin = TransportModel.makeDefaultPluginSlot(
      "Sylph", "builtin://sylph", true, 0);

  auto buf = new ColorDrawBuf(1440, 900);

  // 1. Full FlDesktopCanvas + FlWindowFrame layout presets, Z-order, drag & resize
  auto desktop = new FlDesktopCanvas("desktop", &model);
  auto timeline = new TimelineCanvasWidget("timeline", &model);
  auto channelRack = new ChannelRackWidget("channel_rack", &model);
  auto pianoRoll = new PianoRollCanvasWidget("piano_roll", &model);
  auto mixer = new MixerCanvasWidget("mixer", &model);
  auto pluginWrap = new PluginWrapperWidget("plugin_wrapper", &model);
  auto toolbar = new FlToolbarWidget("toolbar", &model);
  auto browser = new BrowserPanel("browser", &model);

  auto winPl = new FlWindowFrame("playlist", "Playlist", &model, timeline, Rect(0,
      0, 620, 420));
  auto winCr = new FlWindowFrame("channel_rack", "Channel Rack", &model,
      channelRack, Rect(624, 0, 1060, 420));
  auto winPr = new FlWindowFrame("piano_roll", "Piano Roll", &model,
      pianoRoll, Rect(0, 424, 540, 760));
  auto winMx = new FlWindowFrame("mixer", "Mixer", &model, mixer, Rect(544, 424, 1060,
      760));
  auto winPlug = new FlWindowFrame("plugin", "Plugin", &model, pluginWrap,
      Rect(120, 80, 920, 620));

  desktop.addWindow(winPl);
  desktop.addWindow(winCr);
  desktop.addWindow(winPr);
  desktop.addWindow(winMx);
  desktop.addWindow(winPlug);

  // Exercise all desktop layout presets across multiple viewport sizes
  const Rect[] viewports = [
    Rect(0, 52, 1280, 820), Rect(0, 52, 1440, 900), Rect(0, 52, 800, 600),
  ];
  const DesktopLayoutPreset[] presets = [
    DesktopLayoutPreset.DEFAULT_FL, DesktopLayoutPreset.TILE_ALL,
    DesktopLayoutPreset.PRODUCTION, DesktopLayoutPreset.MIXING,
    DesktopLayoutPreset.FOCUS_PLAYLIST,
  ];
  foreach (vp; viewports) {
    foreach (preset; presets) {
      desktop.measure(vp.width, vp.height);
      desktop.layout(vp);
      desktop.applyLayoutPreset(preset);
      desktop.measure(vp.width, vp.height);
      desktop.layout(vp);
      buf.resetClipping();
      buf.fill(0x1E2228);
      desktop.onDraw(buf);
      assert(bufferHasNonUniformPixels(buf, vp),
          "Expected FlDesktopCanvas to render visible workspace pixels");
    }
  }

  // Restore standard 1280x820 layout for interactive widget tests
  const Rect stdDesk = Rect(208, 52, 1280, 820);
  desktop.measure(stdDesk.width, stdDesk.height);
  desktop.layout(stdDesk);
  desktop.applyLayoutPreset(DesktopLayoutPreset.DEFAULT_FL);
  desktop.measure(stdDesk.width, stdDesk.height);
  desktop.layout(stdDesk);

  // Window Z-order, toggle, show, drag titlebar, resize edge
  desktop.bringToFront(winPr);
  assert(winPr.isActive);
  desktop.toggleWindow("mixer");
  assert(winMx.visibility == Visibility.Gone);
  desktop.showWindow("mixer");
  assert(winMx.visibility == Visibility.Visible && winMx.isActive);

  // Drag window titlebar & bottom-right resize corner
  Rect prPos = winPr.pos;
  sendDrag(winPr, prPos.left + 40, prPos.top + 10, prPos.left + 90, prPos.top + 30);
  sendDrag(winPr, prPos.right - 3, prPos.bottom - 3, prPos.right + 20, prPos
      .bottom + 15);
  desktop.relayoutWindow(winPr);

  // 2. Toolbar interactions (clicks across transport, BPM drag, mode buttons)
  const Rect tbRc = Rect(0, 0, 1280, 52);
  toolbar.measure(tbRc.width, tbRc.height);
  toolbar.layout(tbRc);
  buf.resetClipping();
  toolbar.onDraw(buf);
  assert(bufferHasNonUniformPixels(buf, tbRc));
  for (int x = 20; x < 1200; x += 36) {
    sendClick(toolbar, x, 24);
  }
  sendDrag(toolbar, 260, 24, 260, 8);
  sendWheel(toolbar, 260, 24, 1);
  buf.resetClipping();
  toolbar.onDraw(buf);

  // 3. Browser panel layout & draw
  const Rect brRc = Rect(0, 52, 208, 820);
  browser.measure(brRc.width, brRc.height);
  browser.layout(brRc);
  buf.resetClipping();
  browser.onDraw(buf);
  assert(bufferHasNonUniformPixels(buf, brRc));

  // 4. Channel Rack interactions (step toggles, right-click erase, graph editor, swing, wheel)
  const Rect crRc = Rect(0, 0, 620, 380);
  channelRack.measure(crRc.width, crRc.height);
  channelRack.layout(crRc);
  buf.resetClipping();
  channelRack.onDraw(buf);
  assert(bufferHasNonUniformPixels(buf, crRc));
  for (int x = 220; x < 580; x += 24) {
    sendClick(channelRack, x, 72);
  }
  sendClick(channelRack, 232, 72, MouseButton.Right); // right-click erase step
  sendClick(channelRack, 110, 72); // select channel
  sendDrag(channelRack, 160, 72, 160, 52); // drag pan/vol knob
  // Exercise header buttons (filter, swing, pattern length, graph editor toggle)
  for (int hx = 24; hx < 600; hx += 48) {
    sendClick(channelRack, hx, 16);
  }
  // Enable Graph Editor explicitly, switch modes, and drag bars inside it
  model.graphEditorOpen = true;
  buf.resetClipping();
  channelRack.onDraw(buf);
  for (int mx = 30; mx < 320; mx += 44) {
    sendClick(channelRack, mx, crRc.bottom - 92);
  }
  sendDrag(channelRack, 250, crRc.bottom - 30, 360, crRc.bottom - 55);
  sendWheel(channelRack, 300, 150, -1);
  buf.resetClipping();
  channelRack.onDraw(buf);

  // 5. Piano Roll interactions (note paint, drag, right-click erase, velocity lane, keys, wheel)
  const Rect prRc = Rect(0, 0, 680, 400);
  pianoRoll.measure(prRc.width, prRc.height);
  pianoRoll.layout(prRc);
  buf.resetClipping();
  pianoRoll.onDraw(buf);
  assert(bufferHasNonUniformPixels(buf, prRc));
  sendClick(pianoRoll, 160, 140);
  sendDrag(pianoRoll, 220, 160, 280, 160);
  sendClick(pianoRoll, 160, 140, MouseButton.Right);
  sendDrag(pianoRoll, 220, 360, 220, 340);
  sendWheel(pianoRoll, 300, 200, 1);
  sendWheel(pianoRoll, 300, 200, -1, MouseFlag.Control);
  pianoRoll.onKeyEvent(new KeyEvent(KeyAction.KeyDown, KeyCode.KEY_A, KeyFlag
      .Control));
  pianoRoll.onKeyEvent(new KeyEvent(KeyAction.KeyDown, KeyCode.UP, 0));
  pianoRoll.onKeyEvent(new KeyEvent(KeyAction.KeyDown, KeyCode.DOWN, 0));
  buf.resetClipping();
  pianoRoll.onDraw(buf);

  // 6. Timeline interactions (playhead scrub, clip paint/drag, zoom wheel)
  const Rect tlRc = Rect(0, 0, 760, 420);
  timeline.measure(tlRc.width, tlRc.height);
  timeline.layout(tlRc);
  buf.resetClipping();
  timeline.onDraw(buf);
  assert(bufferHasNonUniformPixels(buf, tlRc));
  sendClick(timeline, 240, 20); // ruler scrub
  sendClick(timeline, 260, 100);
  sendDrag(timeline, 260, 100, 340, 100);
  sendWheel(timeline, 300, 180, 1, MouseFlag.Control);
  sendWheel(timeline, 300, 180, -1);
  buf.resetClipping();
  timeline.onDraw(buf);

  // 7. Mixer interactions (insert select, fader drag, mute/solo, FX slot click)
  const Rect mxRc = Rect(0, 0, 760, 360);
  mixer.measure(mxRc.width, mxRc.height);
  mixer.layout(mxRc);
  buf.resetClipping();
  mixer.onDraw(buf);
  assert(bufferHasNonUniformPixels(buf, mxRc));
  sendClick(mixer, 120, 100);
  sendDrag(mixer, 120, 220, 120, 180);
  sendClick(mixer, 120, 290);
  sendClick(mixer, 680, 90);
  sendWheel(mixer, 300, 180, -1);
  buf.resetClipping();
  mixer.onDraw(buf);

  // 8. PluginWrapperWidget + ALL 40+ BuiltinDeviceKind panels render & mouse interaction smoke test
  const string[] allBuiltinUris = [
    "builtin://eq", "builtin://compressor", "builtin://limiter", "builtin://hott",
    "builtin://maxim", "builtin://delay", "builtin://reverb",
    "builtin://phaser", "builtin://chorus", "builtin://bitcrusher",
    "builtin://envelope_shaper", "builtin://convolver", "builtin://vocodey",
    "builtin://stereo_width", "builtin://acid_bass", "builtin://3xosc",
    "builtin://sampler", "builtin://kizami", "builtin://epiano",
    "builtin://organ", "builtin://drum_machine", "builtin://dr8_kick",
    "builtin://film", "builtin://sylph", "builtin://aux", "builtin://flare",
    "builtin://velofilter", "builtin://gator", "builtin://trim",
    "builtin://spectra", "builtin://chroma", "builtin://chronocut",
    "builtin://aetherverb", "builtin://kasset", "builtin://driftshift",
    "builtin://prism_wt", "builtin://nebula", "builtin://resona",
    "builtin://harmonia", "builtin://kumi", "builtin://unknown_generic",
  ];

  int paramChanges = 0;
  foreach (uri; allBuiltinUris) {
    PluginSlotState slot = TransportModel.makeDefaultPluginSlot(uri, uri, true, 0);
    // Ensure a rich set of parameters so every device layout resolves real indices
    if (slot.params.length < 36) {
      const size_t startIdx = slot.params.length;
      foreach (i; startIdx .. 36) {
        ParamItemState p;
        p.id = cast(uint)i;
        p.name = "Param";
        p.currentValue = 0.5f;
        p.defaultValue = 0.5f;
        slot.params ~= p;
      }
    }

    // Populate realistic live DSP telemetry so telemetry render paths are exercised
    slot.hasMetering = true;
    slot.meterInDb = -14.0f;
    slot.meterOutDb = -10.5f;
    slot.meterGrDb = -4.2f;
    slot.meterLowInDb = -12.0f;
    slot.meterMidInDb = -15.0f;
    slot.meterHighInDb = -18.0f;
    slot.meterLowGrDb = -3.0f;
    slot.meterMidGrDb = -2.5f;
    slot.meterHighGrDb = -1.5f;
    slot.specOutDb = new float[32];
    foreach (si; 0 .. 32) {
      slot.specOutDb[si] = -42.0f + cast(float)(si % 8) * 4.5f;
    }

    const auto kind = resolveBuiltinDeviceKind(&slot);
    if (uri != "builtin://unknown_generic") {
      assert(kind != BuiltinDeviceKind.GENERIC, "Expected custom BuiltinDeviceKind for URI: " ~ uri);
    }

    const auto pref = preferredDeviceBodySize(kind);
    const int w = pref.width > 0 ? pref.width : 520;
    const int h = pref.height > 0 ? pref.height : 340;
    const Rect bodyRc = Rect(0, 0, w > 1400 ? 1400 : w, h > 860 ? 860 : h);

    BuiltinDeviceUiState ui;
    auto layout = buildBuiltinDeviceLayout(bodyRc, &slot, ui, getFlPalette());
    buf.resetClipping();
    buf.fill(0x16191E);
    drawBuiltinDevicePanel(buf, bodyRc, &model, &slot, ui, FontRef.init);
    if (kind != BuiltinDeviceKind.GENERIC) {
      assert(bufferHasNonUniformPixels(buf, bodyRc),
          "Expected non-blank render for device UI: " ~ uri);
    }

    // Exercise mouse drag on the first knob (and click on first pill) if present
    auto onParam = delegate void(int trkIdx, int pluginIdx, uint pid, float val) {
      ++paramChanges;
    };
    auto onPad = delegate void(int trkIdx, uint pitch) {};
    auto onPromptPad = delegate void(int trkIdx, int pluginIdx, int padIdx) {};
    auto onLoadSample = delegate void(int trkIdx, int pluginIdx) {};
    auto onHint = delegate void(string msg) {};
    if (layout.knobs.length > 0) {
      const int cx = layout.knobs[0].cx;
      const int cy = layout.knobs[0].cy;
      handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
          MouseButton.Left,
          MouseFlag.LButton, cast(short)cx, cast(short)cy, 0), bodyRc, &model,
          &slot, ui, 0, onParam, onPad, onPromptPad, onLoadSample, onHint);
      handleBuiltinDeviceMouse(new MouseEvent(MouseAction.Move,
          MouseButton.Left,
          MouseFlag.LButton, cast(short)cx, cast(short)(cy - 24), 0), bodyRc,
          &model,
          &slot, ui, 0, onParam, onPad, onPromptPad, onLoadSample, onHint);
      handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonUp,
          MouseButton.Left, 0, cast(short)cx, cast(short)(cy - 24), 0), bodyRc,
          &model,
          &slot, ui, 0, onParam, onPad, onPromptPad, onLoadSample, onHint);
    }
    if (layout.pills.length > 0) {
      const Rect pRc = layout.pills[0].rc;
      const int px = (pRc.left + pRc.right) / 2;
      const int py = (pRc.top + pRc.bottom) / 2;
      handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonDown,
          MouseButton.Left,
          MouseFlag.LButton, cast(short)px, cast(short)py, 0), bodyRc, &model,
          &slot, ui, 0, onParam, onPad, onPromptPad, onLoadSample, onHint);
      handleBuiltinDeviceMouse(new MouseEvent(MouseAction.ButtonUp,
          MouseButton.Left, 0, cast(short)px, cast(short)py, 0), bodyRc,
          &model,
          &slot, ui, 0, onParam, onPad, onPromptPad, onLoadSample, onHint);
    }

    // Exercise preset application
    applyBuiltinDevicePreset(&slot, ui, 0);
  }
  assert(paramChanges > 0, "Expected mouse drags across built-in device UIs to trigger parameter changes");

  // Also test PluginWrapperWidget hosting Sylph
  const Rect wrapRc = Rect(0, 0, 880, 560);
  pluginWrap.setTargetChannel(0);
  pluginWrap.measure(wrapRc.width, wrapRc.height);
  pluginWrap.layout(wrapRc);
  buf.resetClipping();
  pluginWrap.onDraw(buf);
  assert(bufferHasNonUniformPixels(buf, wrapRc));
  sendClick(pluginWrap, 180, 16); // preset prev/next/header area
  sendClick(pluginWrap, 860, 16); // bypass button

  // 9. User Preset Save -> List -> Load round-trip persistence test
  {
    import std.file : exists, rmdirRecurse, tempDir;
    import std.path : buildPath;

    const string tmpPresets = buildPath(tempDir(), "hibiki_headless_user_presets_test");
    if (exists(tmpPresets))
      rmdirRecurse(tmpPresets);
    scope (exit) {
      if (exists(tmpPresets))
        rmdirRecurse(tmpPresets);
    }

    PluginSlotState s = TransportModel.makeDefaultPluginSlot("Sylph", "builtin://sylph",
        true, 0);
    ParamItemState p0;
    p0.id = 0;
    p0.currentValue = 0.77f;
    ParamItemState p1;
    p1.id = 5;
    p1.currentValue = 0.23f;
    s.params = [p0, p1];

    assert(saveUserDevicePreset(&s, "Warm Lead", tmpPresets));
    auto listed = listUserDevicePresets("builtin://sylph", tmpPresets);
    assert(listed.length == 1 && listed[0] == "Warm Lead");

    s.params[0].currentValue = 0.1f;
    s.params[1].currentValue = 0.9f;
    int restoredCount = 0;
    assert(loadUserDevicePreset(&s, "Warm Lead", true, delegate void(uint pid, float val) {
        ++restoredCount;
      }, tmpPresets));
    assert(restoredCount == 2);
    assert(s.params[0].currentValue > 0.76f && s.params[0].currentValue < 0.78f);
    assert(s.params[1].currentValue > 0.22f && s.params[1].currentValue < 0.24f);
    assert(deleteUserDevicePreset("builtin://sylph", "Warm Lead", tmpPresets));
    assert(listUserDevicePresets("builtin://sylph", tmpPresets).length == 0);
  }
}
