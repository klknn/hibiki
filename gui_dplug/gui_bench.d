module gui_dplug.gui_bench;

import dlangui.core.types : Rect;
import dlangui.graphics.drawbuf : ColorDrawBuf;
import dlangui.graphics.fonts : _gamma256, FontManager, FontRef, glyph_gamma_table;
import dlangui.graphics.ftfonts : FreeTypeFontManager;
import dplug.graphics.color : RGBA;
import dplug.graphics.image : OwnedImage, toRef;
import gui_d.channel_rack : drawChannelRackCanvas;
import gui_d.device_panels : BuiltinDeviceUiState, drawBuiltinDevicePanel;
import gui_d.mixer_view : drawMixerCanvas;
import gui_d.piano_roll : drawPianoRollCanvas;
import gui_d.theme : registerBundledDawFonts;
import gui_d.timeline_view : drawTimelineCanvas;
import gui_d.toolbar : drawToolbarCanvas;
import gui_d.transport_model : TransportModel;
import gui_dplug.dplug_daw_view : DplugDawView;
import std.algorithm : sort;
import std.datetime.stopwatch : AutoStart, StopWatch;
import std.stdio : stdout, writefln, writeln;

private struct BenchStats {
  double firstMs;
  double avgMs;
  double minMs;
  double p95Ms;
  double fps;
}

private BenchStats measureLoop(void delegate() renderOne, int warmup, int iters) {
  auto sw = StopWatch(AutoStart.yes);
  renderOne();
  const double firstMs = cast(double)sw.peek.total!"usecs" / 1000.0;

  foreach (_; 0 .. warmup)
    renderOne();

  double[] times = new double[iters];
  double sum = 0.0;
  foreach (i; 0 .. iters) {
    sw.reset();
    sw.start();
    renderOne();
    sw.stop();
    const double ms = cast(double)sw.peek.total!"usecs" / 1000.0;
    times[i] = ms;
    sum += ms;
  }
  times.sort();
  BenchStats s;
  s.firstMs = firstMs;
  s.avgMs = sum / cast(double)iters;
  s.minMs = times[0];
  s.p95Ms = times[(iters * 95) / 100];
  s.fps = s.avgMs > 0.0 ? (1000.0 / s.avgMs) : 0.0;
  return s;
}

int main() {
  enum int W = 1280;
  enum int H = 820;
  enum int WARMUP = 10;
  enum int ITERS = 100;

  TransportModel model;
  model.initDefaultTemplate();
  model.channels[0].name = "Sylph";
  model.channels[0].uri = "builtin://sylph";
  model.channels[0].generatorPlugin = TransportModel.makeDefaultPluginSlot(
      "Sylph", "builtin://sylph", true, 0);

  writeln("=== Hibiki GUI Render & Startup Benchmark (1280x820, -c opt) ===");
  stdout.flush();

  // 1. Cold init + font registration: gui_d (dlangui + FreeType)
  auto swInitD = StopWatch(AutoStart.yes);
  bool ftOk = false;
  try {
    if (_gamma256 is null) {
      _gamma256 = new glyph_gamma_table!256(1.0);
    }
    if (FontManager.instance is null) {
      FontManager.instance = new FreeTypeFontManager();
    }
    ftOk = registerBundledDawFonts();
  } catch (Throwable e) {
    writeln("FreeType init note: ", e.msg);
    stdout.flush();
  }
  auto dlangBuf = new ColorDrawBuf(W, H);
  const double initDMs = cast(double)swInitD.peek.total!"usecs" / 1000.0;
  writefln("[1] gui_d init done (ftOk=%s, %.2f ms)", ftOk, initDMs);
  stdout.flush();

  // Layout matching DEFAULT_FL (1280x820)
  Rect tbRc = Rect(0, 0, W, 52);
  Rect desk = Rect(208, 56, W - 4, H - 4);
  const int topH = (desk.height * 55) / 100;
  const int plW = (desk.width * 58) / 100;
  const int prW = (desk.width * 50) / 100;
  Rect plRc = Rect(desk.left, desk.top, desk.left + plW, desk.top + topH);
  Rect crRc = Rect(desk.left + plW + 4, desk.top, desk.right, desk.top + topH);
  Rect prRc = Rect(desk.left, desk.top + topH + 4, desk.left + prW, desk.bottom);
  Rect mxRc = Rect(desk.left + prW + 4, desk.top + topH + 4, desk.right, desk
      .bottom);
  Rect sylphRc = Rect(180, 120, 1100, 680);
  BuiltinDeviceUiState devUi;

  void renderDlangWorkspace() {
    dlangBuf.resetClipping();
    drawToolbarCanvas(dlangBuf, tbRc, &model, true, true, true, true, true, false);
    drawTimelineCanvas(dlangBuf, plRc, &model);
    drawChannelRackCanvas(dlangBuf, crRc, &model);
    drawPianoRollCanvas(dlangBuf, prRc, &model);
    drawMixerCanvas(dlangBuf, mxRc, &model);
  }

  void renderDlangWithSylph() {
    renderDlangWorkspace();
    drawBuiltinDevicePanel(dlangBuf, sylphRc, &model,
        &model.channels[0].generatorPlugin, devUi, FontRef.init);
  }

  try {
    const auto stDWork = measureLoop(&renderDlangWorkspace, WARMUP, ITERS);
    const auto stDSylph = measureLoop(&renderDlangWithSylph, WARMUP, ITERS);

    // 2. Cold init + font loading: gui_dplug (dplug:canvas + stb_truetype)
    auto swInitP = StopWatch(AutoStart.yes);
    auto view = new DplugDawView(&model);
    auto fb = new OwnedImage!RGBA();
    fb.size(W, H, 0, 16);
    const double initPMs = cast(double)swInitP.peek.total!"usecs" / 1000.0;

    void renderDplugWorkspace() {
      view.visPlugin = false;
      view.render(fb.toRef());
    }

    void renderDplugWithSylph() {
      view.visPlugin = true;
      view.render(fb.toRef());
    }

    const auto stPWork = measureLoop(&renderDplugWorkspace, WARMUP, ITERS);
    const auto stPSylph = measureLoop(&renderDplugWithSylph, WARMUP, ITERS);

    void renderDplugIdle() {
      view.renderIfDirty(fb.toRef());
    }

    const auto stPIdle = measureLoop(&renderDplugIdle, WARMUP, ITERS);

    writefln("Cold Init + Fonts : gui_d (dlangui/FT) = %6.2f ms | gui_dplug (dplug/stb) = %6.2f ms",
        initDMs, initPMs);
    writefln("First Frame (Work): gui_d = %6.2f ms | gui_dplug = %6.2f ms",
        stDWork.firstMs, stPWork.firstMs);
    writefln("Workspace (100f)  : gui_d = %6.2f ms avg (min %5.2f, p95 %5.2f ms, %6.1f FPS) | gui_dplug = %6.2f ms avg (min %5.2f, p95 %5.2f ms, %6.1f FPS)",
        stDWork.avgMs, stDWork.minMs, stDWork.p95Ms, stDWork.fps,
        stPWork.avgMs, stPWork.minMs, stPWork.p95Ms, stPWork.fps);
    writefln("+ Sylph v2 (100f) : gui_d = %6.2f ms avg (min %5.2f, p95 %5.2f ms, %6.1f FPS) | gui_dplug = %6.2f ms avg (min %5.2f, p95 %5.2f ms, %6.1f FPS)",
        stDSylph.avgMs, stDSylph.minMs, stDSylph.p95Ms, stDSylph.fps,
        stPSylph.avgMs, stPSylph.minMs, stPSylph.p95Ms, stPSylph.fps);
    writefln("Idle Dirty-Skip   : gui_dplug = %6.4f ms avg (p95 %6.4f ms)",
        stPIdle.avgMs, stPIdle.p95Ms);
    stdout.flush();
  } catch (Throwable e) {
    writeln("BENCH ERROR: ", e.toString());
    stdout.flush();
  }
  import core.sys.posix.unistd : _exit;

  _exit(0);
  return 0;
}
