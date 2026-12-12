//! Spike: Slint hidup di dalam Activity Kotlin (turunan NativeActivity) bersama service dan notifikasi.
//! Dipakai hanya untuk membuktikan integrasi di HP; tidak ada logika HSIN di sini.

slint::include_modules!();

#[cfg(target_os = "android")]
use std::path::PathBuf;

/// Tulis atomik: file sementara lalu rename, jadi mati di tengah tulis tidak merusak hitungan.
#[cfg_attr(not(target_os = "android"), allow(dead_code))]
fn save_count(dir: &std::path::Path, n: i32) {
    let tmp = dir.join("count.txt.tmp");
    let fin = dir.join("count.txt");
    if std::fs::write(&tmp, n.to_string()).and_then(|_| std::fs::rename(&tmp, &fin)).is_err() {
        log::warn!("gagal menyimpan hitungan");
    }
}

#[cfg_attr(not(target_os = "android"), allow(dead_code))]
fn load_count(dir: &std::path::Path) -> i32 {
    std::fs::read_to_string(dir.join("count.txt")).ok().and_then(|s| s.trim().parse().ok()).unwrap_or(0)
}

#[cfg(target_os = "android")]
#[unsafe(no_mangle)]
fn android_main(app: slint::android::AndroidApp) {
    android_logger::init_once(
        android_logger::Config::default().with_max_level(log::LevelFilter::Info).with_tag("HSINSPIKE"),
    );
    log::info!("android_main mulai");
    let dir: PathBuf = app.internal_data_path().unwrap_or_else(|| PathBuf::from("/data/local/tmp"));
    slint::android::init(app).expect("slint init gagal");
    let ui = Main::new().expect("Main::new gagal");
    let start = load_count(&dir);
    log::info!("hitungan dipulihkan dari file: {start}");
    ui.set_count(start);
    ui.on_bumped(move |n| {
        save_count(&dir, n);
        log::info!("hitungan disimpan: {n}");
    });
    ui.run().expect("run gagal");
    log::info!("android_main selesai");
}
