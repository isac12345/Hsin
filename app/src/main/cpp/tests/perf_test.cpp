// Perf probe: counts primitives, painted area (overdraw) and CPU time of the UI logic per frame, per scenario.
// Rasterisation is skipped on purpose: the cost that matters on the phone is the number of vertices, the
// painted area (fill rate on the GPU) and the CPU time spent building the frame.
#include "../engine/soft_canvas.h"
#include "../app/app.h"
#include <fstream>
#include <cstdio>
#include <chrono>
#include <algorithm>
#include <map>
#include <execinfo.h>
using namespace hs;

static std::vector<uint8_t> rd(const std::string& p) { std::ifstream f(p, std::ios::binary); return std::vector<uint8_t>((std::istreambuf_iterator<char>(f)), {}); }

struct CountCanvas : SoftCanvas {
  std::map<int, int> fmt;                  // texture id -> format
  int cur = 0, flushNow = 0, a8 = 0, rgba = 0, flushTwoUnits = 0, clips = 0;
  void tex(int id) {                       // current policy: any texture change flushes
    if (id != cur) { flushNow++; cur = id; }
    if (id == 0) return;
    int& slot = fmt[id] == TEX_A8 ? a8 : rgba;
    if (slot != id) { if (slot != 0) flushTwoUnits++; slot = id; }
  }
  int texCreate(int w, int h, TexFmt f, const uint8_t* d) override { int id = SoftCanvas::texCreate(w, h, f, d); fmt[id] = f; return id; }
  void pushClip(Rect r) override { clips++; SoftCanvas::pushClip(r); }
  long prims = 0, quads = 0, lines = 0, culled = 0; double area = 0;
  struct Big { double a; char kind; float x, y, w, h; };
  std::vector<Big> big; bool keepBig = false;
  void reset() { prims = quads = lines = culled = 0; area = 0; big.clear(); flushNow = flushTwoUnits = clips = 0; cur = 0; a8 = rgba = 0; }
  void acc(Rect r) {
    Rect s = toStage(r), c = curClipStage();
    float x0 = std::max(s.x, c.x), y0 = std::max(s.y, c.y), x1 = std::min(s.x + s.w, c.x + c.w), y1 = std::min(s.y + s.h, c.y + c.h);
    if (x1 > x0 && y1 > y0) { double a = (double)(x1 - x0) * (y1 - y0) * baseS_ * baseS_; area += a; if (keepBig) big.push_back({a, kind_, s.x, s.y, s.w, s.h}); }
    else culled++;
  }
  char kind_ = 'r'; bool trace = false; std::map<void*, int> callers;
  void rrect(float x, float y, float w, float h, float rad, Col c, float stroke = 0) override { tex(0); prims++; kind_ = stroke > 0 ? 's' : 'r'; acc(Rect(x, y, w, h)); (void)rad; (void)c; (void)stroke; }
  void line(float x0, float y0, float x1, float y1, float w, Col c) override {
    tex(0); lines++; prims++; kind_ = 'l'; if (trace) { void* bt[4]; int n = backtrace(bt, 4); if (n > 2) callers[bt[2]]++; } float x = std::min(x0, x1) - w, y = std::min(y0, y1) - w; acc(Rect(x, y, std::abs(x1 - x0) + 2 * w, std::abs(y1 - y0) + 2 * w)); (void)c;
  }
  void quad(int tx, Rect dst, Rect src, Col tint, float rad = -1) override { tex(tx); quads++; prims++; kind_ = 'q'; acc(dst); (void)src; (void)tint; (void)rad; }
};

#include "seed.h"

static CountCanvas cv; static Fonts* fn; static App* app; static double T = 1.0; static int W = 1280, H = 576;
static float SC() { return H / 360.f; }
struct Stat { double ms = 0, msMax = 0; long prims = 0, quads = 0, lines = 0; double area = 0; int n = 0; };

static Stat run(const char* name, int frames, bool reportWant = true) {
  Stat s; int want[3] = {0, 0, 0};
  for (int i = 0; i < frames; i++) {
    T += 0.0167; cv.reset();
    auto t0 = std::chrono::steady_clock::now();
    app->frame(T, W, H);
    double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
    s.ms += ms; s.msMax = std::max(s.msMax, ms); s.prims += cv.prims; s.quads += cv.quads; s.lines += cv.lines; s.area += cv.area; s.n++;
    want[app->wantFrame()]++;
  }
  double screen = (double)W * H;
  printf("%-26s frames=%3d  cpu avg %.2f ms (max %.2f)  prims/frame %5ld (quads %4ld, lines %4ld, clipped %3ld)  flushes now %d -> 2 units %d, clips %d  painted %.1fx screen  want idle/amb/anim %d/%d/%d\n",
         name, s.n, s.ms / s.n, s.msMax, s.prims / s.n, s.quads / s.n, s.lines / s.n, cv.culled, cv.flushNow, cv.flushTwoUnits, cv.clips, s.area / s.n / screen, want[0], want[1], want[2]);
  if (getenv("BIG")) {
    cv.keepBig = true; cv.reset(); T += .0167; app->frame(T, W, H); cv.keepBig = false;
    std::sort(cv.big.begin(), cv.big.end(), [](auto& a, auto& b) { return a.a > b.a; });
    for (int i = 0; i < 8 && i < (int)cv.big.size(); i++) printf("      big %c %.2fx  stage (%.0f,%.0f %.0fx%.0f)\n", cv.big[i].kind, cv.big[i].a / screen, cv.big[i].x, cv.big[i].y, cv.big[i].w, cv.big[i].h);
  }
  (void)reportWant;
  return s;
}
static void tap(float sx, float sy) { app->touch(0, sx * SC(), sy * SC(), T); run("  (tap down)", 2); app->touch(2, sx * SC(), sy * SC(), T); }
static void drag(float x0, float y0, float x1, float y1, int steps, const char* name) {
  app->touch(0, x0 * SC(), y0 * SC(), T); T += .0167; app->frame(T, W, H);
  Stat tot; int n = 0;
  for (int i = 1; i <= steps; i++) {
    app->touch(1, (x0 + (x1 - x0) * i / steps) * SC(), (y0 + (y1 - y0) * i / steps) * SC(), T);
    T += 0.0167; cv.reset();
    auto t0 = std::chrono::steady_clock::now(); app->frame(T, W, H);
    double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
    tot.ms += ms; tot.msMax = std::max(tot.msMax, ms); tot.prims += cv.prims; tot.area += cv.area; n++;
  }
  printf("%-26s frames=%3d  cpu avg %.2f ms (max %.2f)  prims/frame %5ld  painted %.1fx screen\n", name, n, tot.ms / n, tot.msMax, tot.prims / n, tot.area / n / ((double)W * H));
  app->touch(2, x1 * SC(), y1 * SC(), T);
  run("  (inertia)", 40);
}

int main(int, char** argv) {
  std::string root = argv[1], imgDir = argv[2];
  fn = new Fonts(&cv); std::vector<std::vector<uint8_t>> keep;
  for (const char* f : {"disp", "body", "bold"}) { keep.push_back(rd(root + "/fonts/" + f + ".ttf")); fn->add(keep.back().data(), keep.back().size()); }
  app = new App(&cv, fn);
  const char* names[] = {"bgMode", "bgGame", "bgSet", "av0", "av1", "av2", "av3", "avS"};
  for (int i = 0; i < 8; i++) { std::ifstream sz(imgDir + "/" + names[i] + ".txt"); int w = 0, h = 0; if (!(sz >> w >> h)) continue; auto d = rd(imgDir + "/" + names[i] + ".rgba"); app->setImage(i, w, h, d.data()); }
  seed(*app);
  if (getenv("TRACE")) {
    for (int i = 0; i < 80; i++) { T += .0167; app->frame(T, W, H); }
    app->touch(0, 38 * SC(), 176 * SC(), T); app->touch(2, 38 * SC(), 176 * SC(), T);
    for (int i = 0; i < 80; i++) { T += .0167; app->frame(T, W, H); }
    cv.trace = true; cv.reset(); T += .0167; app->frame(T, W, H);
    for (auto& k : cv.callers) printf("CALLER %p %d\n", k.first, k.second);
    return 0;
  }
  run("warmup", 60);
  printf("--- Mode tab\n");
  run("mode idle (ambient)", 120);
  tap(38, 176); run("-> Game: sweep", 40); run("game idle", 90);
  drag(600, 140, 150, 140, 10, "game shelf swipe");
  tap(38, 250); run("-> Setting: sweep", 40); run("setting idle", 90);
  const float sx[6] = {146, 251, 355, 460, 565, 669};
  const char* nm[6] = {"set Fitur", "set Fitur2 (Suhsin)", "set Rekam", "set Alat", "set Umum", "set Info"};
  for (int i = 1; i < 6; i++) { tap(sx[i], 84); char b[64]; snprintf(b, sizeof b, "-> %s", nm[i]); run(b, 30); drag(400, 300, 400, 120, 10, "   scroll"); }
  tap(38, 100); run("-> Mode: sweep", 40);
  return 0;
}
