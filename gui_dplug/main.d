module gui_dplug.main;

import bindbc.sdl;
import core.stdc.string : memcpy, strlen;
import core.sync.mutex : Mutex;
import dplug.graphics.color : RGBA;
import dplug.graphics.image : OwnedImage, toRef;
import gui_d.ipc_client : EngineProcessClient, makePluginSetParamRequest,
  makeProjectLoadRequest, makeProjectSaveRequest,
  makeSendVirtualMidiRequest, makeSequencerAddChannelRequest,
  makeSequencerModeRequest,
  makeSequencerStepRequest,
  makeSetBpmRequest, makeTrackMuteRequest, makeTrackSoloRequest,
  makeTrackVolumeRequest, makeTransportRequest, makeUndoRedoRequest;
import gui_d.transport_model : ChannelState, PlaybackMode, TransportModel;
import gui_dplug.dplug_daw_view : DplugDawView;
import pb.commands : TransportCmd;
import pb.core : PbPlaybackMode = PlaybackMode;
import pb.notifications : Notification;
import std.file : exists, thisExePath, write;
import std.format : format;
import std.path : buildPath, dirName;
import std.process : environment;
import std.stdio : stderr, writeln;

private string resolveEnginePath() {
  string[] candidates;
  try {
    const exeDir = dirName(thisExePath());
    candidates ~= buildPath(exeDir, "hbk-play");
    candidates ~= buildPath(dirName(exeDir), "engine", "hbk-play");
  } catch (Exception) {
  }
  const rf = environment.get("RUNFILES_DIR", "");
  if (rf.length > 0) {
    candidates ~= buildPath(rf, "_main", "engine", "hbk-play");
  }
  candidates ~= "bazel-bin/engine/hbk-play";
  foreach (c; candidates) {
    if (exists(c))
      return c;
  }
  return "";
}

private void initDefaultModel(ref TransportModel model) {
  model.initDefaultTemplate();
  if (model.channels.length > 0) {
    model.channels[0].name = "Sylph";
    model.channels[0].uri = "builtin://sylph";
    model.channels[0].generatorPlugin = TransportModel.makeDefaultPluginSlot(
        "Sylph", "builtin://sylph", true, 0);
  }
}

private int renderHeadlessScreenshot(string outPath, int w, int h, string openPluginUri = "") {
  TransportModel model;
  initDefaultModel(model);
  model.hintText = "Hibiki DAW // FL Studio 2026 — dplug:canvas";
  auto view = new DplugDawView(&model);
  if (openPluginUri == "modal:settings") {
    view.modal.openSettings();
  } else if (openPluginUri.length > 0 && model.channels.length > 0) {
    model.channels[0].uri = openPluginUri;
    model.channels[0].generatorPlugin = TransportModel.makeDefaultPluginSlot(
        model.channels[0].name, openPluginUri, true, 0);
    view.visPlugin = true;
    view.bringToFront(5);
  }
  auto fb = new OwnedImage!RGBA();
  fb.size(w, h, 0, 16);
  auto surf = fb.toRef();
  view.render(surf);

  const string header = format("P6\n%d %d\n255\n", w, h);
  ubyte[] buf = new ubyte[header.length + cast(size_t)w * cast(size_t)h * 3];
  buf[0 .. header.length] = cast(const(ubyte)[])header;
  size_t off = header.length;
  foreach (y; 0 .. h) {
    auto row = surf.scanline(y);
    foreach (x; 0 .. w) {
      const RGBA px = row[x];
      buf[off++] = px.r;
      buf[off++] = px.g;
      buf[off++] = px.b;
    }
  }
  write(outPath, buf);
  writeln("Wrote screenshot to ", outPath);
  return 0;
}

int main(string[] args) {
  foreach (i; 1 .. args.length) {
    if (args[i] == "--screenshot" && i + 1 < args.length) {
      return renderHeadlessScreenshot(args[i + 1], 1280, 820);
    }
    if (args[i] == "--screenshot-plugin" && i + 2 < args.length) {
      return renderHeadlessScreenshot(args[i + 2], 1280, 820, args[i + 1]);
    }
  }

  SDLSupport loaded = loadSDL();
  if (loaded == sdlSupport || loaded >= SDLSupport.v2_0_4) {
    // OK
  } else if (loaded == SDLSupport.noLibrary || loaded == SDLSupport.badLibrary) {
    stderr.writeln("Failed to load SDL2 shared library (install sdl2 via Homebrew/apt)");
    return 1;
  }

  if (SDL_Init(SDL_INIT_VIDEO | SDL_INIT_EVENTS) != 0) {
    stderr.writeln("SDL_Init failed");
    return 1;
  }
  scope (exit)
    SDL_Quit();

  int winW = 1280;
  int winH = 820;
  SDL_Window* win = SDL_CreateWindow("Hibiki DAW (dplug:canvas)",
      SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED,
      winW, winH, SDL_WINDOW_SHOWN | SDL_WINDOW_RESIZABLE | SDL_WINDOW_ALLOW_HIGHDPI);
  if (win is null) {
    stderr.writeln("SDL_CreateWindow failed");
    return 1;
  }
  scope (exit)
    SDL_DestroyWindow(win);

  SDL_Renderer* ren = SDL_CreateRenderer(win, -1,
      SDL_RENDERER_ACCELERATED | SDL_RENDERER_PRESENTVSYNC);
  if (ren is null) {
    ren = SDL_CreateRenderer(win, -1, SDL_RENDERER_SOFTWARE);
  }
  if (ren is null) {
    stderr.writeln("SDL_CreateRenderer failed");
    return 1;
  }
  scope (exit)
    SDL_DestroyRenderer(ren);

  // Initialize model with Sylph as flagship channel 0 + live hbk-play engine IPC
  TransportModel model;
  initDefaultModel(model);

  auto noteMutex = new Mutex();
  Notification[] pendingNotes;
  auto client = new EngineProcessClient((Notification n) {
    synchronized (noteMutex) {
      pendingNotes ~= n;
    }
  });
  const string enginePath = resolveEnginePath();
  if (enginePath.length > 0 && client.start(enginePath)) {
    model.hintText = "Engine connected (" ~ enginePath ~ ")";
    client.sendRequest(makeSetBpmRequest(cast(float)model.bpm));
    foreach (const ref ch; model.channels) {
      client.sendRequest(makeSequencerAddChannelRequest(ch.index, ch.name,
          ch.uri, ch.category, ch.color, ch.mixerInsert));
    }
  } else {
    model.hintText = "Standalone UI mode (hbk-play not found)";
  }
  scope (exit) {
    if (client.isRunning())
      client.stop();
  }

  auto view = new DplugDawView(&model);
  view.cb.onTransport = (int act) {
    if (act == 0) {
      model.isPlaying = true;
      model.isRecording = false;
      client.sendRequest(makeTransportRequest(TransportCmd.Action.ACTION_PLAY));
    } else if (act == 1) {
      model.isPlaying = false;
      model.isRecording = false;
      client.sendRequest(makeTransportRequest(TransportCmd.Action.ACTION_STOP));
    } else {
      model.isPlaying = true;
      model.isRecording = true;
      client.sendRequest(makeTransportRequest(TransportCmd.Action.ACTION_RECORD));
    }
  };
  view.cb.onSetBpm = (double bpm) {
    client.sendRequest(makeSetBpmRequest(cast(float)bpm));
  };
  view.cb.onSetPlaybackMode = (PlaybackMode m) {
    client.sendRequest(makeSequencerModeRequest(m == PlaybackMode.PAT ?
        PbPlaybackMode.PLAYBACK_MODE_PAT : PbPlaybackMode.PLAYBACK_MODE_SONG));
  };
  view.cb.onSetParam = (int trk, int slot, uint pid, float val) {
    client.sendRequest(makePluginSetParamRequest(trk, slot, pid, val));
  };
  view.cb.onStepToggle = (int chIdx, int stepIdx, bool active) {
    client.sendRequest(makeSequencerStepRequest(model.selectedPatternIndex,
        chIdx, stepIdx, active));
  };
  view.cb.onMixerVolume = (int trk, float vol) {
    client.sendRequest(makeTrackVolumeRequest(trk, vol));
  };
  view.cb.onMixerMute = (int trk, bool m) {
    client.sendRequest(makeTrackMuteRequest(trk, m));
  };
  view.cb.onMixerSolo = (int trk, bool s) {
    client.sendRequest(makeTrackSoloRequest(trk, s));
  };
  view.cb.onAddChannel = (string name, string uri, string cat) {
    const int chIdx = cast(int)model.channels.length;
    ChannelState ch;
    ch.initDefaults();
    ch.index = chIdx;
    ch.name = name;
    ch.uri = uri;
    ch.category = cat;
    ch.color = uri == "builtin://drum_machine" ? 0x00FF8F2D : 0x003ED6C4;
    ch.mixerInsert = (chIdx % 11) + 1;
    ch.generatorPlugin = TransportModel.makeDefaultPluginSlot(ch.name, ch.uri, true,
        0);
    model.channels ~= ch;
    model.selectedChannelIndex = chIdx;
    client.sendRequest(makeSequencerAddChannelRequest(ch.index, ch.name,
        ch.uri, ch.category, ch.color, ch.mixerInsert));
  };
  view.cb.onAddSylphChannel = () {
    view.cb.onAddChannel(format("Sylph %d", model.channels.length + 1), "builtin://sylph",
        "Synths");
  };
  view.cb.onUndoRedo = (bool redo) {
    client.sendRequest(makeUndoRedoRequest(redo));
  };
  view.cb.onSaveProject = () {
    client.sendRequest(makeProjectSaveRequest(model.currentProjectPath));
  };
  view.cb.onLoadProject = () {
    client.sendRequest(makeProjectLoadRequest(model.currentProjectPath));
  };
  view.cb.onAuditionNote = (int chIdx, uint note) {
    client.sendRequest(makeSendVirtualMidiRequest(100 + chIdx, note, 100, true));
  };

  auto fb = new OwnedImage!RGBA();
  int fbW = 0;
  int fbH = 0;
  SDL_Texture* tex = null;
  scope (exit) {
    if (tex !is null)
      SDL_DestroyTexture(tex);
  }

  void ensureSurface(int w, int h) {
    if (w < 320)
      w = 320;
    if (h < 240)
      h = 240;
    if (w == fbW && h == fbH && tex !is null)
      return;
    fbW = w;
    fbH = h;
    fb.size(fbW, fbH, 0, 16);
    if (tex !is null)
      SDL_DestroyTexture(tex);
    tex = SDL_CreateTexture(ren, SDL_PIXELFORMAT_ABGR8888, SDL_TEXTUREACCESS_STREAMING,
        fbW, fbH);
  }

  ensureSurface(winW, winH);
  SDL_StartTextInput();
  scope (exit)
    SDL_StopTextInput();

  int mouseX = 0;
  int mouseY = 0;
  bool running = true;
  SDL_Event ev;
  while (running) {
    while (SDL_PollEvent(&ev) != 0) {
      if (ev.type == SDL_QUIT) {
        running = false;
      } else if (ev.type == SDL_WINDOWEVENT && ev.window.event == SDL_WINDOWEVENT_SIZE_CHANGED) {
        winW = ev.window.data1;
        winH = ev.window.data2;
        ensureSurface(winW, winH);
        view.markDirty();
      } else if (ev.type == SDL_MOUSEBUTTONDOWN) {
        mouseX = ev.button.x;
        mouseY = ev.button.y;
        if (view.onMouseDown(mouseX, mouseY, ev.button.button == SDL_BUTTON_RIGHT)) {
          view.markDirty();
        }
      } else if (ev.type == SDL_MOUSEMOTION) {
        mouseX = ev.motion.x;
        mouseY = ev.motion.y;
        if (view.onMouseMove(mouseX, mouseY)) {
          view.markDirty();
        }
      } else if (ev.type == SDL_MOUSEBUTTONUP) {
        view.onMouseUp();
        view.markDirty();
      } else if (ev.type == SDL_MOUSEWHEEL) {
        if (view.onMouseWheel(mouseX, mouseY, ev.wheel.y)) {
          view.markDirty();
        }
      } else if (ev.type == SDL_TEXTINPUT) {
        const size_t len = strlen(ev.text.text.ptr);
        if (len > 0 && view.onTextInput(ev.text.text[0 .. len])) {
          view.markDirty();
        }
      } else if (ev.type == SDL_KEYDOWN) {
        const auto sym = ev.key.keysym.sym;
        const auto mod = ev.key.keysym.mod;
        const bool ctrlCmd = (mod & (KMOD_CTRL | KMOD_GUI)) != 0;
        const bool shift = (mod & KMOD_SHIFT) != 0;
        int kc = 0;
        if (sym == SDLK_BACKSPACE)
          kc = 8;
        else if (sym == SDLK_RETURN || sym == SDLK_KP_ENTER)
          kc = 13;
        else if (sym == SDLK_ESCAPE)
          kc = 27;
        else if (sym == SDLK_SPACE)
          kc = 32;
        else if (sym >= 32 && sym < 127)
          kc = cast(int)sym;
        if (kc != 0 && view.onKeyDown(kc, ctrlCmd, shift)) {
          view.markDirty();
        }
      }
    }

    Notification[] notes;
    synchronized (noteMutex) {
      if (pendingNotes.length > 0) {
        notes = pendingNotes;
        pendingNotes = null;
      }
    }
    foreach (ref n; notes) {
      model.applyNotification(n);
      view.markDirty();
    }

    auto surf = fb.toRef();
    if (view.renderIfDirty(surf) && tex !is null) {
      void* pixels = null;
      int dstPitch = 0;
      if (SDL_LockTexture(tex, null, &pixels, &dstPitch) == 0) {
        const size_t rowBytes = cast(size_t)fbW * 4;
        foreach (y; 0 .. fbH) {
          memcpy(cast(ubyte*)pixels + cast(size_t)y * cast(size_t)dstPitch,
              surf.scanline(y).ptr, rowBytes);
        }
        SDL_UnlockTexture(tex);
      }
      SDL_RenderClear(ren);
      SDL_RenderCopy(ren, tex, null, null);
      SDL_RenderPresent(ren);
    }
    SDL_Delay(16);
  }
  return 0;
}
