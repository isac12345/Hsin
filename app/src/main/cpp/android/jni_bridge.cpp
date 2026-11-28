// JNI glue between Kotlin (com.hsin.Native) and the portable HSIN engine.
// Every call except none is made on the GL thread, so no locking is needed.
#include <jni.h>
#include <android/asset_manager.h>
#include <android/asset_manager_jni.h>
#include <android/log.h>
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

JNI(jint, drawFrame)(JNIEnv*, jobject, jlong nanos) {
  if (!g || g->w <= 0 || g->h <= 0) return 0;
  g->app->frame((double)nanos * 1e-9, g->w, g->h);
  return g->app->wantFrame();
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
