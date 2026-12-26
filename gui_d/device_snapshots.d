module gui_d.device_snapshots;

import dlangui.core.types : Rect;
import dlangui.graphics.drawbuf : ColorDrawBuf;
import dlangui.graphics.fonts : _gamma256, FontManager, FontRef, glyph_gamma_table;
import dlangui.graphics.ftfonts : FreeTypeFontManager;
import dlangui.graphics.resources : drawableCache, DrawableCache;
import dlangui.widgets.styles : createDefaultTheme, currentTheme;
import gui_d.browser_panel : BrowserPanel;
import gui_d.device_panels : BuiltinDeviceUiState, drawBuiltinDevicePanel,
  preferredDeviceBodySize, resolveBuiltinDeviceKind;
import gui_d.mixer_view : MixerCanvasWidget;
import gui_d.theme : registerBundledDawFonts;
import gui_d.timeline_view : generateAutomationShapePoints, TimelineCanvasWidget;
import gui_d.toolbar : FlToolbarWidget;
import gui_d.transport_model : GlobalModifierState, ModDestState,
  ParamItemState, PlaybackMode, PlaylistClipKind,
  PluginSlotState, TimelineClipState, TransportModel, WarpMarkerState;
import pb.core : PbProject = Project;
import pb.dproto : Arena, decodeProto;
import std.bitmanip : nativeToBigEndian;
import std.digest.crc : crc32Of;
import std.file : exists, mkdirRecurse, read, write;
import std.path : buildPath;
import std.stdio : writefln;
import std.zlib : compress;

private __gshared FontManager gPinnedFm;

private void writePngChunk(ref ubyte[] dst, const(char)[4] tag, const(ubyte)[] data) {
  dst ~= nativeToBigEndian(cast(uint)data.length)[];
  const size_t tagStart = dst.length;
  dst ~= cast(const(ubyte)[])tag[];
  dst ~= data;
  auto crc = crc32Of(dst[tagStart .. $]);
  // crc32Of returns little-endian bytes; PNG expects big-endian uint32
  dst ~= [crc[3], crc[2], crc[1], crc[0]];
}

private void saveColorDrawBufPng(ColorDrawBuf buf, int w, int h, string path) {
  ubyte[] raw;
  raw.reserve(cast(size_t)h * (1 + cast(size_t)w * 4));
  foreach (y; 0 .. h) {
    raw ~= 0; // filter type 0 (None)
    auto row = buf.scanLine(y);
    foreach (x; 0 .. w) {
      // dlangui ColorDrawBuf stores 0xAARRGGBB where AA=0 is opaque
      const uint px = row[x];
      const ubyte r = cast(ubyte)((px >> 16) & 0xFF);
      const ubyte g = cast(ubyte)((px >> 8) & 0xFF);
      const ubyte b = cast(ubyte)(px & 0xFF);
      raw ~= r;
      raw ~= g;
      raw ~= b;
      raw ~= 0xFF;
    }
  }

  ubyte[] png = [137, 80, 78, 71, 13, 10, 26, 10];
  ubyte[13] ihdr;
  ihdr[0 .. 4] = nativeToBigEndian(cast(uint)w)[];
  ihdr[4 .. 8] = nativeToBigEndian(cast(uint)h)[];
  ihdr[8] = 8; // bit depth
  ihdr[9] = 6; // RGBA
  ihdr[10] = 0;
  ihdr[11] = 0;
  ihdr[12] = 0;
  writePngChunk(png, "IHDR", ihdr[]);
  auto zdata = cast(const(ubyte)[])compress(raw, 6);
  writePngChunk(png, "IDAT", zdata);
  writePngChunk(png, "IEND", []);
  write(path, png);
}

private PluginSlotState makeRichSlot(string name, string uri) {
  PluginSlotState slot = TransportModel.makeDefaultPluginSlot(name, uri, true, 0);
  if (slot.params.length < 40) {
    const size_t startIdx = slot.params.length;
    foreach (i; startIdx .. 40) {
      ParamItemState p;
      p.id = cast(uint)i;
      p.name = "Param";
      p.defaultValue = 0.5f;
      p.currentValue = 0.5f;
      slot.params ~= p;
    }
  }
  return slot;
}

int main(string[] args) {
  string outDir = (args.length > 1) ? args[1] : "/tmp/hibiki_device_snapshots";
  mkdirRecurse(outDir);

  if (_gamma256 is null) {
    _gamma256 = new glyph_gamma_table!256(1.0);
  }
  if (FontManager.instance is null) {
    FontManager.instance = new FreeTypeFontManager();
  }
  gPinnedFm = FontManager.instance;
  registerBundledDawFonts();
  if (drawableCache is null) {
    drawableCache = new DrawableCache();
  }
  if (currentTheme is null) {
    currentTheme = createDefaultTheme();
  }

  TransportModel model;
  model.initDefaultTemplate();

  struct DevEntry {
    string slug;
    string name;
    string uri;
  }

  const DevEntry[] targets = [
    DevEntry("sylph", "Sylph", "builtin://sylph"),
    DevEntry("prism_wt", "Prism WT", "builtin://prism_wt"),
    DevEntry("eq", "Parametric EQ", "builtin://eq"),
    DevEntry("compressor", "Compressor", "builtin://compressor"),
    DevEntry("hott", "HOTT", "builtin://hott"),
    DevEntry("nebula", "Nebula", "builtin://nebula"),
    DevEntry("aetherverb", "AetherVerb", "builtin://aetherverb"),
    DevEntry("chronocut", "ChronoCut", "builtin://chronocut"),
    DevEntry("kumi", "Kumi", "builtin://kumi"),
    DevEntry("dr8_kick", "DR-8 Kick", "builtin://dr8_kick"),
    // Swing-era classic devices
    DevEntry("acid_bass", "Acid Bass", "builtin://acid_bass"),
    DevEntry("film", "FilM", "builtin://film"),
    DevEntry("maxim", "Maxim", "builtin://maxim"),
    DevEntry("drum_machine", "Drum Machine", "builtin://drum_machine"),
    DevEntry("delay", "Delay", "builtin://delay"),
    DevEntry("reverb", "Reverb", "builtin://reverb"),
    DevEntry("phaser", "Phaser", "builtin://phaser"),
    DevEntry("3xosc", "3xOsc", "builtin://3xosc"),
    DevEntry("sampler", "Sampler", "builtin://sampler"),
    DevEntry("envelope_shaper", "Envelope Shaper",
        "builtin://envelope_shaper"),
    DevEntry("vocodey", "Vocodey", "builtin://vocodey"),
    DevEntry("chorus", "Chorus", "builtin://chorus"),
    // Remaining v2.1 / v2.2 devices
    DevEntry("flare", "Flare", "builtin://flare"),
    DevEntry("velofilter", "VeloFilter", "builtin://velofilter"),
    DevEntry("gator", "Gator", "builtin://gator"),
    DevEntry("spectra", "Spectra", "builtin://spectra"),
    DevEntry("chroma", "Chroma", "builtin://chroma"),
    DevEntry("kasset", "Kasset", "builtin://kasset"),
    DevEntry("driftshift", "DriftShift", "builtin://driftshift"),
    DevEntry("resona", "Resona", "builtin://resona"),
    DevEntry("harmonia", "Harmonia", "builtin://harmonia"),
    DevEntry("kizami", "Kizami", "builtin://kizami"),
    // Additional built-ins so all 40 devices are covered
    DevEntry("limiter", "Limiter", "builtin://limiter"),
    DevEntry("bitcrusher", "Bitcrusher", "builtin://bitcrusher"),
    DevEntry("convolver", "Convolver", "builtin://convolver"),
    DevEntry("stereo_width", "Stereo Width", "builtin://stereo_width"),
    DevEntry("epiano", "Electric Piano", "builtin://epiano"),
    DevEntry("organ", "Organ", "builtin://organ"),
    DevEntry("aux", "Aux Send", "builtin://aux"),
    DevEntry("trim", "Trim", "builtin://trim"),
  ];

  // Render individual PNGs
  foreach (t; targets) {
    auto slot = makeRichSlot(t.name, t.uri);
    const auto kind = resolveBuiltinDeviceKind(&slot);
    const auto pref = preferredDeviceBodySize(kind);
    const int w = pref.width > 0 ? pref.width : 540;
    const int h = pref.height > 0 ? pref.height : 340;
    auto buf = new ColorDrawBuf(w, h);
    buf.fill(0x181B20);
    BuiltinDeviceUiState ui;
    drawBuiltinDevicePanel(buf, Rect(0, 0, w, h), &model, &slot, ui, FontRef.init);
    const string path = buildPath(outDir, t.slug ~ ".png");
    saveColorDrawBufPng(buf, w, h, path);
    writefln("Saved %s (%dx%d)", path, w, h);
  }

  // Also render a 2x3 flagship contact sheet (EQ, Compressor, HOTT, Sylph, Prism WT, AetherVerb)
  const int cellW = 640;
  const int cellH = 380;
  const int pad = 12;
  const int sheetW = cellW * 2 + pad * 3;
  const int sheetH = cellH * 3 + pad * 4;
  auto sheet = new ColorDrawBuf(sheetW, sheetH);
  sheet.fill(0x111418);

  const DevEntry[6] sheetDevs = [
    targets[0], targets[1], targets[2], targets[3], targets[4], targets[6],
  ];
  foreach (i, t; sheetDevs) {
    const int col = cast(int)(i % 2);
    const int row = cast(int)(i / 2);
    const int x0 = pad + col * (cellW + pad);
    const int y0 = pad + row * (cellH + pad);
    auto slot = makeRichSlot(t.name, t.uri);
    BuiltinDeviceUiState ui;
    sheet.resetClipping();
    drawBuiltinDevicePanel(sheet, Rect(x0, y0, x0 + cellW, y0 + cellH), &model,
        &slot, ui, FontRef.init);
  }
  const string sheetPath = buildPath(outDir, "contact_sheet.png");
  saveColorDrawBufPng(sheet, sheetW, sheetH, sheetPath);
  writefln("Saved %s (%dx%d)", sheetPath, sheetW, sheetH);

  // Also render a 2x3 Swing-era classics contact sheet (Acid Bass, FilM, Maxim, Drum Machine, Delay, Reverb)
  auto swingSheet = new ColorDrawBuf(sheetW, sheetH);
  swingSheet.fill(0x111418);
  const DevEntry[6] swingDevs = [
    targets[10], targets[11], targets[12], targets[13], targets[14], targets[15],
  ];
  foreach (i, t; swingDevs) {
    const int col = cast(int)(i % 2);
    const int row = cast(int)(i / 2);
    const int x0 = pad + col * (cellW + pad);
    const int y0 = pad + row * (cellH + pad);
    auto slot = makeRichSlot(t.name, t.uri);
    BuiltinDeviceUiState ui;
    swingSheet.resetClipping();
    drawBuiltinDevicePanel(swingSheet, Rect(x0, y0, x0 + cellW, y0 + cellH),
        &model, &slot, ui, FontRef.init);
  }
  const string swingPath = buildPath(outDir, "swing_classics_sheet.png");
  saveColorDrawBufPng(swingSheet, sheetW, sheetH, swingPath);
  writefln("Saved %s (%dx%d)", swingPath, sheetW, sheetH);

  // Also render a 2x3 remaining Swing devices contact sheet (Phaser, 3xOsc, Sampler, EnvShaper, Vocodey, Chorus)
  auto remSheet = new ColorDrawBuf(sheetW, sheetH);
  remSheet.fill(0x111418);
  const DevEntry[6] remDevs = [
    targets[16], targets[17], targets[18], targets[19], targets[20], targets[21],
  ];
  foreach (i, t; remDevs) {
    const int col = cast(int)(i % 2);
    const int row = cast(int)(i / 2);
    const int x0 = pad + col * (cellW + pad);
    const int y0 = pad + row * (cellH + pad);
    auto slot = makeRichSlot(t.name, t.uri);
    BuiltinDeviceUiState ui;
    remSheet.resetClipping();
    drawBuiltinDevicePanel(remSheet, Rect(x0, y0, x0 + cellW, y0 + cellH),
        &model, &slot, ui, FontRef.init);
  }
  const string remPath = buildPath(outDir, "swing_remaining_sheet.png");
  saveColorDrawBufPng(remSheet, sheetW, sheetH, remPath);
  writefln("Saved %s (%dx%d)", remPath, sheetW, sheetH);

  // Also render a 2x3 v2.1/v2.2 FX & Synth sheet (Flare, VeloFilter, Gator, Kasset, Resona, Harmonia)
  auto v2Sheet = new ColorDrawBuf(sheetW, sheetH);
  v2Sheet.fill(0x111418);
  const DevEntry[6] v2Devs = [
    targets[22], targets[23], targets[24], targets[27], targets[29], targets[30],
  ];
  foreach (i, t; v2Devs) {
    const int col = cast(int)(i % 2);
    const int row = cast(int)(i / 2);
    const int x0 = pad + col * (cellW + pad);
    const int y0 = pad + row * (cellH + pad);
    auto slot = makeRichSlot(t.name, t.uri);
    BuiltinDeviceUiState ui;
    v2Sheet.resetClipping();
    drawBuiltinDevicePanel(v2Sheet, Rect(x0, y0, x0 + cellW, y0 + cellH),
        &model, &slot, ui, FontRef.init);
  }
  const string v2Path = buildPath(outDir, "v2_devices_sheet.png");
  saveColorDrawBufPng(v2Sheet, sheetW, sheetH, v2Path);
  writefln("Saved %s (%dx%d)", v2Path, sheetW, sheetH);

  // Render Timeline Audio Features showcase (Auto-Warp BPM/BTS/CPX, REV, Fades & Auto-Crossfade XF)
  {
    import std.math : fabs, sin;

    TransportModel tlModel;
    tlModel.bpm = 128.0;
    tlModel.initDefaultTemplate();
    tlModel.playheadPosSec = 3.2;

    float[] makeWave(size_t n, double freq1, double freq2) {
      float[] w;
      w.length = n;
      foreach (i; 0 .. n) {
        const double t = cast(double)i / cast(double)n;
        double env = 0.35 + 0.65 * fabs(sin(t * freq1));
        w[i] = cast(float)(env * (0.55 + 0.45 * fabs(sin(t * freq2))));
      }
      return w;
    }

    const size_t t1 = tlModel.ensureTrackIndex(1);
    tlModel.tracks[t1].name = "Drums (Auto-Warp + X-Fade)";
    tlModel.tracks[t1].clips = null;
    TimelineClipState c1a;
    c1a.clipIndex = 0;
    c1a.kind = PlaylistClipKind.AUDIO;
    c1a.name = "Breakbeat_128.wav";
    c1a.startTimeSec = 0.0;
    c1a.durationSec = 4.5;
    c1a.warpMode = 2; // BEATS_TRANSIENT (BTS)
    c1a.originalBpm = 128.0;
    c1a.fadeInSec = 0.45;
    c1a.waveform = makeWave(128, 25.0, 95.0);
    c1a.warpMarkers = [
      WarpMarkerState(0.0, 0.0), WarpMarkerState(82687.5, 4.0),
      WarpMarkerState(165375.0, 8.0),
    ];
    TimelineClipState c1b;
    c1b.clipIndex = 1;
    c1b.kind = PlaylistClipKind.AUDIO;
    c1b.name = "DrumFill_128.wav";
    c1b.startTimeSec = 3.5; // 1.0s overlap -> Automatic Equal-Power X-Fade!
    c1b.durationSec = 3.8;
    c1b.warpMode = 2;
    c1b.originalBpm = 128.0;
    c1b.fadeOutSec = 0.55;
    c1b.waveform = makeWave(128, 35.0, 110.0);
    tlModel.tracks[t1].clips ~= c1a;
    tlModel.tracks[t1].clips ~= c1b;

    const size_t t2 = tlModel.ensureTrackIndex(2);
    tlModel.tracks[t2].name = "Vocal Chop (COMPLEX + REV)";
    tlModel.tracks[t2].clips = null;
    TimelineClipState c2;
    c2.clipIndex = 0;
    c2.kind = PlaylistClipKind.AUDIO;
    c2.name = "Vocal_Phrase.wav";
    c2.startTimeSec = 0.5;
    c2.durationSec = 5.2;
    c2.warpMode = 4; // COMPLEX (CPX)
    c2.originalBpm = 120.0;
    c2.reversed = true;
    c2.fadeInSec = 0.75;
    c2.fadeOutSec = 0.95;
    c2.fadeCurve = 2; // S_CURVE
    c2.waveform = makeWave(128, 12.0, 62.0);
    tlModel.tracks[t2].clips ~= c2;

    auto tl = new TimelineCanvasWidget("tl_snap", &tlModel);
    tl.pixelsPerSec = 95.0;
    const int tlW = 1040;
    const int tlH = 340;
    tl.layout(Rect(0, 0, tlW, tlH));
    auto tlBuf = new ColorDrawBuf(tlW, tlH);
    tlBuf.fill(0x161A20);
    tl.onDraw(tlBuf);
    const string tlPath = buildPath(outDir, "timeline_audio_features.png");
    saveColorDrawBufPng(tlBuf, tlW, tlH, tlPath);
    writefln("Saved %s (%dx%d)", tlPath, tlW, tlH);

    // Also render Spectrogram + Hybrid mode showcase with real harmonic sweep data
    float[] makeSpec(double sweepStart, double sweepEnd, bool harmonic) {
      float[] s;
      s.length = 64 * 16;
      foreach (c; 0 .. 64) {
        const double u = cast(double)c / 63.0;
        const double center = sweepStart + (sweepEnd - sweepStart) * u;
        foreach (b; 0 .. 16) {
          const double d1 = fabs(cast(double)b - center);
          double val = (d1 < 2.2) ? (1.0 - d1 / 2.2) : 0.08;
          if (harmonic) {
            const double d2 = fabs(cast(double)b - (center + 4.5));
            if (d2 < 1.8)
              val = val + 0.65 * (1.0 - d2 / 1.8);
            if (b <= 2)
              val = val + 0.35 * fabs(sin(u * 18.0));
          }
          if (val > 1.0)
            val = 1.0;
          s[c * 16 + b] = cast(float)val;
        }
      }
      return s;
    }

    tlModel.tracks[t1].clips[0].spectrogram = makeSpec(2.0, 11.0, true);
    tlModel.tracks[t1].clips[1].spectrogram = makeSpec(11.0, 4.0, true);
    tlModel.tracks[t2].clips[0].spectrogram = makeSpec(4.5, 9.5, true);
    tlModel.audioDisplayMode = 2; // BOTH (Spectrogram + Waveform Hybrid)
    tlModel.freezeMode = 1; // FRZ:PRE
    tlModel.bounceMode = 2; // BNC:NRM
    tlBuf.fill(0x161A20);
    tl.onDraw(tlBuf);
    const string specPath = buildPath(outDir, "timeline_spectrogram_mode.png");
    saveColorDrawBufPng(tlBuf, tlW, tlH, specPath);
    writefln("Saved %s (%dx%d)", specPath, tlW, tlH);

    // Complextro Automation showcase: Hold-step stutter, Sidechain Pump, Sine Wobble + [SIN][PMP][STT][RSR] pills
    TransportModel autoModel;
    autoModel.initDefaultTemplate();
    autoModel.bpm = 128.0;
    const size_t a1 = autoModel.ensureTrackIndex(1);
    autoModel.tracks[a1].name = "PrismWT Growl";
    autoModel.tracks[a1].clips = null;
    TimelineClipState ac1;
    ac1.clipIndex = 0;
    ac1.kind = PlaylistClipKind.AUTOMATION;
    ac1.name = "Cutoff Stutter (Hold)";
    ac1.startTimeSec = 0.0;
    ac1.durationSec = 7.5;
    ac1.autoPoints = generateAutomationShapePoints(2, 4); // STT (hold = true)
    autoModel.tracks[a1].clips ~= ac1;

    const size_t a2 = autoModel.ensureTrackIndex(2);
    autoModel.tracks[a2].name = "Sylph Supersaw";
    autoModel.tracks[a2].clips = null;
    TimelineClipState ac2;
    ac2.clipIndex = 0;
    ac2.kind = PlaylistClipKind.AUTOMATION;
    ac2.name = "Sidechain Pump";
    ac2.startTimeSec = 0.0;
    ac2.durationSec = 7.5;
    ac2.autoPoints = generateAutomationShapePoints(1, 4); // PMP
    autoModel.tracks[a2].clips ~= ac2;

    const size_t a3 = autoModel.ensureTrackIndex(3);
    autoModel.tracks[a3].name = "FilM Metal Pluck";
    autoModel.tracks[a3].clips = null;
    TimelineClipState ac3;
    ac3.clipIndex = 0;
    ac3.kind = PlaylistClipKind.AUTOMATION;
    ac3.name = "Wobble LFO";
    ac3.startTimeSec = 0.0;
    ac3.durationSec = 7.5;
    ac3.autoPoints = generateAutomationShapePoints(0, 4); // SIN
    autoModel.tracks[a3].clips ~= ac3;

    auto autoTl = new TimelineCanvasWidget("tl_auto_snap", &autoModel);
    autoTl.pixelsPerSec = 105.0;
    const int autoW = 1040;
    const int autoH = 340;
    autoTl.layout(Rect(0, 0, autoW, autoH));
    auto autoBuf = new ColorDrawBuf(autoW, autoH);
    autoBuf.fill(0x161A20);
    autoTl.onDraw(autoBuf);
    const string autoPath = buildPath(outDir, "timeline_complextro_auto.png");
    saveColorDrawBufPng(autoBuf, autoW, autoH, autoPath);
    writefln("Saved %s (%dx%d)", autoPath, autoW, autoH);

    // Mixer showcase: BS.1770-4 LUFS & True Peak LCD readout + Global Modifiers Macro Knobs Drawer
    TransportModel mxModel;
    mxModel.initDefaultTemplate();
    mxModel.bpm = 128.0;
    mxModel.showGlobalModDrawer = true;
    mxModel.masterLufsS = -8.4f;
    mxModel.masterLufsI = -9.1f;
    mxModel.masterTruePeakDb = -0.3f;
    const size_t m0 = mxModel.ensureTrackIndex(0);
    mxModel.tracks[m0].peakL = 0.86f;
    mxModel.tracks[m0].peakR = 0.84f;
    const size_t m1 = mxModel.ensureTrackIndex(1);
    mxModel.tracks[m1].name = "Kick";
    mxModel.tracks[m1].peakL = 0.92f;
    mxModel.tracks[m1].peakR = 0.92f;
    const size_t m2 = mxModel.ensureTrackIndex(2);
    mxModel.tracks[m2].name = "Growl";
    mxModel.tracks[m2].peakL = 0.78f;
    mxModel.tracks[m2].peakR = 0.75f;
    const size_t m3 = mxModel.ensureTrackIndex(3);
    mxModel.tracks[m3].name = "Supersaw";
    mxModel.tracks[m3].peakL = 0.72f;
    mxModel.tracks[m3].peakR = 0.74f;
    mxModel.globalModifiers = [
      GlobalModifierState(1, "Drop Macro", 4, true, 0, 1.0f, false, 0,
          [
            ModDestState(2, 0, 10, 0.65f, false, "Cutoff"),
            ModDestState(2, 0, 12, 0.40f, false, "Drive"),
            ModDestState(3, 0, 9, 0.55f, false, "FiltA Cut"),
      ], 0.74f),
      GlobalModifierState(2, "Wobble Amt", 4, true, 0, 1.0f, false, 0,
          [
            ModDestState(2, 0, 18, 0.80f, false, "LFO Rate"),
            ModDestState(3, 0, 51, 0.50f, false, "LFO->Cut"),
      ], 0.38f),
      GlobalModifierState(3, "Filter LFO", 0, true, 0, 4.0f, true, 0,
          [ModDestState(2, 0, 10, 0.35f, true, "Cutoff"),], 0.0f),
    ];

    auto mx = new MixerCanvasWidget("mx_snap", &mxModel);
    const int mxW = 1080;
    const int mxH = 500;
    mx.layout(Rect(0, 0, mxW, mxH));
    auto mxBuf = new ColorDrawBuf(mxW, mxH);
    mxBuf.fill(0x161A20);
    mx.onDraw(mxBuf);
    const string mxPath = buildPath(outDir, "mixer_lufs_macro.png");
    saveColorDrawBufPng(mxBuf, mxW, mxH, mxPath);
    writefln("Saved %s (%dx%d)", mxPath, mxW, mxH);

    // Optional full-DAW workspace screenshot loaded directly from a .hbk project file
    if (args.length > 2 && exists(args[2])) {
      const string hbkPath = args[2];
      auto rawBytes = cast(const(ubyte)[])read(hbkPath);
      PbProject pbProj;
      auto bigArena = Arena.createHeap(64 * 1024 * 1024);
      if (decodeProto(rawBytes, pbProj, bigArena)) {
        TransportModel fullModel;
        fullModel.initDefaultTemplate();
        fullModel.applyFullProjectSnapshot(pbProj);
        fullModel.isPlaying = true;
        fullModel.playbackMode = PlaybackMode.SONG;
        fullModel.playheadPosSec = 15.0; // Right at Drop (Bar 9 @ 128 BPM)
        fullModel.showGlobalModDrawer = true;
        fullModel.masterLufsS = -8.2f;
        fullModel.masterLufsI = -9.1f;
        fullModel.masterTruePeakDb = -0.2f;
        fullModel.selectedMixerInsert = fullModel.tracks.length > 2 ? 2 : 1;
        // Give active playback meters to tracks so the Mixer looks alive
        static immutable float[10] SAMPLE_PEAKS = [
          0.88f, 0.92f, 0.84f, 0.78f, 0.74f, 0.70f, 0.68f, 0.64f, 0.58f, 0.52f
        ];
        foreach (ti, ref trk; fullModel.tracks) {
          const float pk = SAMPLE_PEAKS[ti % SAMPLE_PEAKS.length];
          trk.peakL = pk;
          trk.peakR = pk * 0.96f;
        }
        if (fullModel.globalModifiers.length == 0) {
          fullModel.globalModifiers = [
            GlobalModifierState(1, "Drop Macro", 4, true, 0, 1.0f, false, 0,
                [
                  ModDestState(2, 0, 10, 0.65f, false, "Cutoff"),
                  ModDestState(3, 0, 9, 0.55f, false, "FiltA Cut"),
            ], 0.74f),
            GlobalModifierState(2, "Wobble Amt", 4, true, 0, 1.0f, false, 0,
                [ModDestState(2, 0, 18, 0.80f, false, "LFO Rate"),], 0.42f),
          ];
        }

        const int fullW = 1440;
        const int fullH = 900;
        const int tbH = 46;
        const int brW = 248;
        const int fullTlH = 440;
        auto fullBuf = new ColorDrawBuf(fullW, fullH);
        fullBuf.fill(0x14171D);

        // 1. Top Transport Toolbar
        auto tb = new FlToolbarWidget("full_tb", &fullModel);
        tb.layout(Rect(0, 0, fullW, tbH));
        tb.onDraw(fullBuf);

        // 2. Left Browser Panel
        auto br = new BrowserPanel("full_br", &fullModel);
        br.measure(brW, fullH - tbH);
        br.layout(Rect(0, tbH, brW, fullH));
        br.onDraw(fullBuf);

        // 3. Top-Right Playlist / Timeline (entire 16-bar Complextro arrangement)
        auto fullTl = new TimelineCanvasWidget("full_tl", &fullModel);
        fullTl.pixelsPerSec = 31.0; // Fit full 30s (16 bars @ 128 BPM) cleanly!
        fullTl.layout(Rect(brW + 1, tbH + 1, fullW, tbH + fullTlH));
        fullTl.onDraw(fullBuf);

        // 4. Bottom-Right Mixer + FX Rack + BS.1770-4 LUFS + Macro Drawer
        auto fullMx = new MixerCanvasWidget("full_mx", &fullModel);
        fullMx.layout(Rect(brW + 1, tbH + fullTlH + 1, fullW, fullH));
        fullMx.onDraw(fullBuf);

        // Crisp 1px workspace pane dividers
        fullBuf.fillRect(Rect(0, tbH, fullW, tbH + 1), 0x2A303C);
        fullBuf.fillRect(Rect(brW, tbH, brW + 1, fullH), 0x2A303C);
        fullBuf.fillRect(Rect(brW, tbH + fullTlH, fullW, tbH + fullTlH + 1), 0x2A303C);

        const string fullPath = buildPath(outDir, "complextro_full_project.png");
        saveColorDrawBufPng(fullBuf, fullW, fullH, fullPath);
        writefln("Saved %s (%dx%d) from %s", fullPath, fullW, fullH, hbkPath);
      } else {
        writefln("Failed to decode %s", hbkPath);
      }
    }
  }
  return 0;
}
