// JNI glue between Kotlin (com.hsin.Native) and the portable HSIN engine.
// Every call except none is made on the GL thread, so no locking is needed.
#include <jni.h>
#include <android/asset_manager.h>
#include <android/asset_manager_jni.h>
#include <android/log.h>
#include <algorithm>
#include <chrono>
#include <memory>
#include <string>
#include <vector>
#include "../engine/gl_canvas.h"
#include "../engine/font.h"
#include "../app/app.h"

#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, "HSIN", __VA_ARGS__)

namespace {

struct Core {
  hs::GlCanvas gl;
  std::unique_ptr<hs::Fonts> fonts;
  std::unique_ptr<hs::App> app;
  std::vector<std::vector<uint8_t>> ttf;  // font blobs must outlive Fonts
  int w = 0, h = 0;
};
Core* g = nullptr;

bool readAsset(AAssetManager* am, const char* path, std::vector<uint8_t>* out) {
  AAsset* a = AAssetManager_open(am, path, AASSET_MODE_BUFFER);
  if (!a) { LOGE("asset missing: %s", path); return false; }
  off_t n = AAsset_getLength(a);
  out->assign((size_t)n, 0);
  AAsset_read(a, out->data(), (size_t)n);
  AAsset_close(a);
  return true;
}

}  // namespace

#define JNI(ret, name) extern "C" JNIEXPORT ret JNICALL Java_com_hsin_Native_##name

// Returns true when a fresh engine was built (or the GL context was recreated).
JNI(jboolean, surfaceCreated)(JNIEnv* env, jobject, jobject assetManager) {
  AAssetManager* am = AAssetManager_fromJava(env, assetManager);
  if (!g) {
    g = new Core();
    if (!g->gl.init()) { LOGE("GL init failed"); return JNI_FALSE; }
    g->fonts.reset(new hs::Fonts(&g->gl));
    for (const char* f : {"fonts/disp.ttf", "fonts/body.ttf", "fonts/bold.ttf"}) {
      g->ttf.emplace_back();
      if (!readAsset(am, f, &g->ttf.back()) || g->fonts->add(g->ttf.back().data(), g->ttf.back().size()) < 0) LOGE("font failed: %s", f);
    }
    g->app.reset(new hs::App(&g->gl, g->fonts.get()));
    return JNI_TRUE;
  }
  g->gl.lost();
  if (!g->gl.init()) { LOGE("GL re-init failed"); return JNI_FALSE; }
  g->fonts->recreate(&g->gl);
  g->app->glLost();
  return JNI_TRUE;
}

JNI(void, surfaceChanged)(JNIEnv*, jobject, jint w, jint h) {
  if (!g) return;
  g->w = w; g->h = h;
}

// Performance log for testing on the phone: `logcat -s HSINPERF`. One line per ~90 consecutive animating frames
// (scrolling, tab sweep, tweens): real fps from the display clock, CPU ms spent building+submitting the frame, draw calls.
struct Perf {
  std::vector<float> cpu;
  long long lastNs = 0; int lastWant = 0; double sumDt = 0; int n = 0; int worstDtMs = 0; int calls = 0;
} perf;

JNI(jint, drawFrame)(JNIEnv*, jobject, jlong nanos) {
  if (!g || g->w <= 0 || g->h <= 0) return 0;
  auto t0 = std::chrono::steady_clock::now();
  g->app->frame((double)nanos * 1e-9, g->w, g->h);
  float ms = std::chrono::duration<float, std::milli>(std::chrono::steady_clock::now() - t0).count();
  int want = g->app->wantFrame();
  if (perf.lastWant == 2 && perf.lastNs > 0) {   // only count frames that follow an animating frame
    double dt = (double)(nanos - perf.lastNs) * 1e-6;
    if (dt > 0 && dt < 200) {
      perf.sumDt += dt; perf.n++; perf.cpu.push_back(ms); perf.calls += g->gl.drawCalls;
      perf.worstDtMs = std::max(perf.worstDtMs, (int)dt);
    }
  }
  if (perf.n >= 90 || (want != 2 && perf.n >= 20)) {
    std::sort(perf.cpu.begin(), perf.cpu.end());
    float avg = 0; for (float v : perf.cpu) avg += v; avg /= perf.cpu.size();
    __android_log_print(ANDROID_LOG_INFO, "HSINPERF", "tab=%d frames=%d fps=%.1f worst_gap=%dms cpu_avg=%.2fms cpu_p95=%.2fms cpu_max=%.2fms draws/frame=%d",
                        g->app->tab, perf.n, 1000.0 * perf.n / perf.sumDt, perf.worstDtMs, avg, perf.cpu[perf.cpu.size() * 95 / 100], perf.cpu.back(), perf.calls / perf.n);
    perf.cpu.clear(); perf.sumDt = 0; perf.n = 0; perf.worstDtMs = 0; perf.calls = 0;
  }
  perf.lastNs = nanos; perf.lastWant = want;
  return want;
}

JNI(void, touch)(JNIEnv*, jobject, jint type, jfloat x, jfloat y, jlong nanos) {
  if (g) g->app->touch(type, x, y, (double)nanos * 1e-9);
}

JNI(void, setImage)(JNIEnv* env, jobject, jint slot, jint w, jint h, jobject buf) {
  if (!g || !buf) return;
  void* p = env->GetDirectBufferAddress(buf);
  if (!p) return;
  g->app->setImage(slot, w, h, (const uint8_t*)p);
}

JNI(void, setGameIcon)(JNIEnv* env, jobject, jstring pkg, jint w, jint h, jobject buf) {
  if (!g || !buf || !pkg) return;
  void* p = env->GetDirectBufferAddress(buf);
  if (!p) return;
  const char* c = env->GetStringUTFChars(pkg, nullptr);
  if (!c) return;
  std::string k(c);
  env->ReleaseStringUTFChars(pkg, c);
  g->app->setGameIcon(k, w, h, (const uint8_t*)p);
}

JNI(void, push)(JNIEnv* env, jobject, jbyteArray text) {
  if (!g || !text) return;
  jsize n = env->GetArrayLength(text);
  std::string s((size_t)n, '\0');
  env->GetByteArrayRegion(text, 0, n, (jbyte*)&s[0]);
  g->app->m.push(s);
}

JNI(jbyteArray, pollCmds)(JNIEnv* env, jobject) {
  std::string joined;
  if (g) {
    for (auto& c : g->app->takeCmds()) { joined += c; joined += '\n'; }
  }
  jbyteArray out = env->NewByteArray((jsize)joined.size());
  if (!joined.empty()) env->SetByteArrayRegion(out, 0, (jsize)joined.size(), (const jbyte*)joined.data());
  return out;
}

JNI(void, setInsets)(JNIEnv*, jobject, jfloat l, jfloat t, jfloat r, jfloat b) {
  if (g) g->app->setInsets(l, t, r, b);
}

JNI(void, setDark)(JNIEnv*, jobject, jboolean d) {
  if (g) g->app->setSystemDark(d == JNI_TRUE);
}

JNI(jboolean, back)(JNIEnv*, jobject) {
  return (g && g->app->back()) ? JNI_TRUE : JNI_FALSE;
}

JNI(void, gotoTab)(JNIEnv*, jobject, jint tab) {
  if (g) g->app->gotoTab(tab);
}
