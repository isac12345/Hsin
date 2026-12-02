// ink-fx test (host): tap ripple, title clip, SUHSIN cap, toast underline. Counts primitives/clips/transforms per
// frame through a counting canvas, heap allocations through a global operator new hook, and CPU time per frame.
// Usage: fx_test <root-with-fonts> <imgdir> [outdir]   (prints "KEY value" lines + ok/FAIL checks)
#include "../engine/soft_canvas.h"
#include "../app/app.h"
#include <fstream>
#include <cstdio>
#include <cstdlib>
#include <chrono>
#include <new>
using namespace hs;

static long g_allocs = 0;
void* operator new(size_t n) { g_allocs++; void* p = std::malloc(n ? n : 1); if (!p) throw std::bad_alloc(); return p; }
void operator delete(void* p) noexcept { std::free(p); }
void operator delete(void* p, size_t) noexcept { std::free(p); }
void* operator new[](size_t n) { g_allocs++; void* p = std::malloc(n ? n : 1); if (!p) throw std::bad_alloc(); return p; }
void operator delete[](void* p) noexcept { std::free(p); }
void operator delete[](void* p, size_t) noexcept { std::free(p); }

static std::vector<uint8_t> rd(const std::string& p) { std::ifstream f(p, std::ios::binary); return std::vector<uint8_t>((std::istreambuf_iterator<char>(f)), {}); }

struct CCanvas : SoftCanvas {
  long rrects = 0, lines = 0, clips = 0, scaled = 0;
  float lastScale = 1.f, minHeaderClipW = 1e9f, maxHeaderClipW = 0; int headerClips = 0;
  void rrect(float x, float y, float w, float h, float rad, Col c, float stroke = 0) override { rrects++; SoftCanvas::rrect(x, y, w, h, rad, c, stroke); }
  void line(float x0, float y0, float x1, float y1, float w, Col c) override { lines++; SoftCanvas::line(x0, y0, x1, y1, w, c); }
  void pushClip(Rect r) override {
    clips++;
    if (r.y == 14.f && r.h == 40.f) { headerClips++; minHeaderClipW = std::fmin(minHeaderClipW, r.w); maxHeaderClipW = std::fmax(maxHeaderClipW, r.w); }
    SoftCanvas::pushClip(r);
  }
  void pushT(float dx, float dy, float s = 1.f) override { if (s != 1.f && s != .985f) { scaled++; lastScale = s; } SoftCanvas::pushT(dx, dy, s); }
  void reset() { rrects = lines = clips = scaled = 0; headerClips = 0; minHeaderClipW = 1e9f; maxHeaderClipW = 0; lastScale = 1.f; }
};

static CCanvas cv; static Fonts* fn; static App* app; static double T = 1.0; static int W = 1280, H = 576, fails = 0, checks = 0;
static float SC() { return H / 360.f; }
#define CHECK(c, msg) do { checks++; if (!(c)) { fails++; printf("FAIL: %s\n", msg); } else printf("ok:   %s\n", msg); } while (0)
#include "seed.h"

struct Fr { long rr, ln, cl, sc, al; double ms; int hc; float hmin, hmax, ls; };
static Fr frame1() {
  cv.reset(); long a0 = g_allocs; T += 0.0167;
  auto t0 = std::chrono::steady_clock::now(); app->frame(T, W, H);
  double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
  return {cv.rrects, cv.lines, cv.clips, cv.scaled, g_allocs - a0, ms, cv.headerClips, cv.minHeaderClipW, cv.maxHeaderClipW, cv.lastScale};
}
static void frames(int n) { for (int i = 0; i < n; i++) frame1(); }
static void tapUp(float sx, float sy) { app->touch(0, sx * SC(), sy * SC(), T); frame1(); app->touch(2, sx * SC(), sy * SC(), T); }

int main(int argc, char** argv) {
  std::string root = argv[1], imgDir = argv[2], out = argc > 3 ? argv[3] : "";
  fn = new Fonts(&cv); std::vector<std::vector<uint8_t>> keep;
  for (const char* f : {"disp", "body", "bold"}) { keep.push_back(rd(root + "/fonts/" + f + ".ttf")); fn->add(keep.back().data(), keep.back().size()); }
  app = new App(&cv, fn); app->m.set("pref.intro", "0");
  const char* names[] = {"bgMode", "bgGame", "bgSet", "av0", "av1", "av2", "av3", "avS"};
  for (int i = 0; i < 8; i++) { std::ifstream sz(imgDir + "/" + names[i] + ".txt"); int w = 0, h = 0; if (!(sz >> w >> h)) continue; auto d = rd(imgDir + "/" + names[i] + ".rgba"); app->setImage(i, w, h, d.data()); }
  seed(*app); frames(60);

  // ---------- tap ripple: +1 rounded rect for 180 ms, nothing before/after, nothing when animations are off
  Fr base = frame1();
  tapUp(400, 150);                       // empty paper on the Mode tab
  int withRipple = 0, after = 0; Fr mid{};
  for (int i = 0; i < 14; i++) { Fr f = frame1(); if (f.rr == base.rr + 1) withRipple++; if (i == 5) mid = f; if (i >= 12 && f.rr == base.rr) after++; }
  printf("RIPPLE frames_with=%d (expect 10..11 at 16.7ms)\n", withRipple);
  CHECK(withRipple >= 10 && withRipple <= 11, "riak tap tampil ~180 ms");
  CHECK(after == 2, "riak hilang setelah 180 ms");
  // drag does not make a ripple
  app->touch(0, 400 * SC(), 150 * SC(), T); frame1(); app->touch(1, 450 * SC(), 150 * SC(), T); frame1(); app->touch(2, 450 * SC(), 150 * SC(), T);
  Fr d = frame1(); CHECK(d.rr == base.rr, "geser tidak membuat riak");
  // 8 quick taps: ring buffer of 8 never grows beyond 8 live ripples
  for (int i = 0; i < 12; i++) { app->touch(0, (300 + i * 10) * SC(), 150 * SC(), T); app->touch(2, (300 + i * 10) * SC(), 150 * SC(), T); }
  Fr many = frame1(); CHECK(many.rr - base.rr <= 8, "buffer riak maksimal 8");
  frames(20);
  // toggle off
  app->m.set("pref.anim", "0"); frames(5); Fr boff = frame1();
  tapUp(400, 150); int offRipple = 0; for (int i = 0; i < 12; i++) { Fr f = frame1(); if (f.rr != boff.rr) offRipple++; }
  CHECK(offRipple == 0, "animasi mati: tanpa riak (tanpa efek)");
  app->m.set("pref.anim", "1"); frames(30);

  // ---------- toast underline
  app->m.toast("Tersimpan", false); Fr t0 = frame1(); frames(2); Fr tEarly = frame1(); frames(30); Fr tLate = frame1();
  printf("TOAST lines early=%ld late=%ld idle=%ld\n", tEarly.ln, tLate.ln, base.ln);
  CHECK(tLate.ln > base.ln + 1, "garis kuas di bawah toast");
  CHECK(tEarly.cl > base.cl, "garis kuas tumbuh lewat clip");
  (void)t0; frames(200);
  app->m.set("pref.anim", "0"); frames(3); app->m.toast("Tersimpan", false); frames(10); Fr toff = frame1();
  printf("TOAST lines anim_on=%ld anim_off=%ld (brush underline = %ld lines), allocs on=%ld off=%ld\n", tLate.ln, toff.ln, tLate.ln - toff.ln, tLate.al, toff.al);
  CHECK(toff.ln < tLate.ln, "animasi mati: toast tanpa garis kuas");
  CHECK(tLate.al <= toff.al, "garis kuas tanpa alokasi heap per frame");
  app->m.set("pref.anim", "1"); frames(300);

  // ---------- bunyi peringatan: toast merah meminta "snd warn", toast biasa tidak
  app->takeCmds(); app->m.toast("Gagal", true); frames(2);
  { auto c = app->takeCmds(); bool w = false; for (auto& x : c) if (x == "snd\twarn") w = true; CHECK(w, "toast merah -> snd warn"); }
  frames(300); app->m.toast("Tersimpan", false); frames(2);
  { auto c = app->takeCmds(); bool w = false; for (auto& x : c) if (x.find("snd") == 0) w = true; CHECK(!w, "toast biasa -> tanpa snd"); }
  frames(300);

  // ---------- SUHSIN cap (mode switch Hsin -> Suhsin)
  app->m.set("mode", "hsin"); frames(40); Fr c0 = frame1();
  app->m.set("mode", "suhsin"); Fr c1 = frame1(); frames(3); Fr c2 = frame1();
  printf("CAP scale first=%.3f later=%.3f\n", c1.ls, c2.ls);
  CHECK(c1.sc >= 1 && c1.ls > 1.08f, "cap SUHSIN mulai ~1.12");
  CHECK(c2.sc >= 1 && c2.ls < c1.ls, "cap mengecil");
  frames(20); Fr c3 = frame1(); CHECK(c3.sc == 0, "cap selesai setelah 160 ms");
  (void)c0;
  app->m.set("pref.anim", "0"); app->m.set("mode", "hsin"); frames(10); app->m.set("mode", "suhsin"); Fr c4 = frame1();
  CHECK(c4.sc == 0, "animasi mati: tanpa cap");
  // stempel SUHSIN = kotak ganda: kartu Suhsin aktif punya 2 roughBox lebih banyak dari Hsin aktif
  app->m.set("mode", "hsin"); frames(40); Fr sh = frame1();
  app->m.set("mode", "suhsin"); frames(40); Fr ss = frame1();
  printf("STAMP lines hsin=%ld suhsin=%ld\n", sh.ln, ss.ln);
  CHECK(ss.ln > sh.ln, "stempel SUHSIN: kotak ganda lebih banyak garis dari AKTIF biasa");
  app->m.set("pref.anim", "1"); app->m.set("mode", "hsin"); frames(60);

  // ---------- title clip after tab change
  tapUp(38, 176); int clipFrames = 0; float lastMax = 0; bool grow = true;
  for (int i = 0; i < 45; i++) { Fr f = frame1(); if (f.hc > 0) { clipFrames++; if (f.hmax < lastMax - .01f) grow = false; lastMax = f.hmax; } }
  printf("TITLE clip frames=%d\n", clipFrames);
  CHECK(clipFrames >= 9 && clipFrames <= 12, "judul di-clip ~180 ms setelah sweep");
  CHECK(grow, "clip judul tumbuh ke kanan");
  app->m.set("pref.anim", "0"); tapUp(38, 100); int offClip = 0; for (int i = 0; i < 45; i++) if (frame1().hc > 0) offClip++;
  CHECK(offClip == 0, "animasi mati: tanpa clip judul");
  app->m.set("pref.anim", "1"); frames(60);

  // ---------- cost per frame while a ripple + toast + cap are all live
  app->m.set("mode", "hsin"); frames(40);
  long al = 0; double ms = 0, mx = 0, idleAlloc = 0; int n = 0;
  app->m.toast("Mode Suhsin aktif", false); app->m.set("mode", "suhsin"); tapUp(400, 150);
  for (int i = 0; i < 10; i++) { Fr f = frame1(); al += f.al; ms += f.ms; mx = std::fmax(mx, f.ms); n++; }
  printf("COST_ALL_ON allocs/frame=%.1f cpu avg=%.3f ms max=%.3f ms\n", (double)al / n, ms / n, mx);
  frames(300);
  { long a = 0; double m2 = 0; int k = 0; for (int i = 0; i < 60; i++) { Fr f = frame1(); a += f.al; m2 += f.ms; k++; }
    idleAlloc = (double)a / k; printf("COST_IDLE allocs/frame=%.1f cpu avg=%.3f ms\n", idleAlloc, m2 / k); }
  // ripple only (the rest idle)
  { long a = 0; double m2 = 0; int k = 0; tapUp(300, 150); for (int i = 0; i < 10; i++) { Fr f = frame1(); a += f.al; m2 += f.ms; k++; }
    printf("COST_RIPPLE_ONLY allocs/frame=%.1f cpu avg=%.3f ms\n", (double)a / k, m2 / k);
    CHECK((double)a / k <= idleAlloc + .5, "riak tanpa alokasi heap per frame (sama dengan idle, toleransi 0.5/frame)"); }
  if (!out.empty()) {
    app->m.set("mode", "hsin"); frames(40); tapUp(480, 150); frames(5); cv.savePng((out + "/fx_ripple.png").c_str());
    app->m.toast("Tersimpan", false); frames(15); cv.savePng((out + "/fx_toast.png").c_str());
    frames(300); app->m.set("mode", "suhsin"); frames(3); cv.savePng((out + "/fx_cap.png").c_str());
    frames(40); tapUp(38, 176); frames(21); cv.savePng((out + "/fx_title_mid.png").c_str());
  }
  printf("%d checks, %d failed\n", checks, fails);
  return fails ? 1 : 0;
}
