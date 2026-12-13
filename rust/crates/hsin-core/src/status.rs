//! Keluaran `hsinctl status`. Padanan `Status` dan `Hsin.status()` (Kotlin), termasuk nilai bawaan tiap kolom
//! yang hilang. Hasil `None` bila keluaran kosong atau tidak memuat `profile`.

use crate::kv::{parse_kv, Kv};

#[derive(Debug, Clone, PartialEq)]
pub struct Status {
    pub profile: String,
    pub active: String,
    pub monitor: bool,
    pub watchdog: bool,
    pub auto: bool,
    pub fasrs_node: bool,
    pub fasrs_mode: String,
    pub cpu_owner: String,
    pub temp_c: f32,
    pub soc_temp_c: f32,
    pub batt: i32,
    pub batt_status: String,
    pub game_pkg: String,
    pub game_secs: i64,
    pub hud_pkg: String,
    pub rec: bool,
    pub ovd: bool,
    pub ovd_level: String,
    pub ovd_last: String,
    pub thermal_warm_c: i32,
    pub ver: i32,
    /// paket|beban|game|epoch dari modul saat adapt aktif; kosong bila tidak.
    pub adapt_now: String,
    pub saran_pkg: String,
    pub saran_nilai: String,
    pub saran_why: String,
    pub adapt_own: bool,
    pub adapt_own_pkg: String,
    /// lantai CPU/GPU sekarang dalam persen, format "cpu/gpu".
    pub adapt_cpu: String,
    pub adapt_ds: String,
    pub adapt_fps: String,
    pub adapt_tier: String,
    pub fps_rescue: String,
    /// ok, dead, none, binder-fail, dump-fail.
    pub fpsd_state: String,
    /// "Hsin pegang frekuensi": true = nyala (bawaan).
    pub adapt_own_switch: bool,
    pub engine_off: bool,
    pub paused: bool,
}

impl Default for Status {
    fn default() -> Self {
        Status {
            profile: "none".into(),
            active: "none".into(),
            monitor: false,
            watchdog: false,
            auto: false,
            fasrs_node: false,
            fasrs_mode: String::new(),
            cpu_owner: String::new(),
            temp_c: 0.0,
            soc_temp_c: 0.0,
            batt: -1,
            batt_status: String::new(),
            game_pkg: String::new(),
            game_secs: 0,
            hud_pkg: String::new(),
            rec: false,
            ovd: false,
            ovd_level: String::new(),
            ovd_last: String::new(),
            thermal_warm_c: 75,
            ver: 0,
            adapt_now: String::new(),
            saran_pkg: String::new(),
            saran_nilai: String::new(),
            saran_why: String::new(),
            adapt_own: false,
            adapt_own_pkg: String::new(),
            adapt_cpu: String::new(),
            adapt_ds: String::new(),
            adapt_fps: String::new(),
            adapt_tier: String::new(),
            fps_rescue: String::new(),
            fpsd_state: String::new(),
            adapt_own_switch: true,
            engine_off: false,
            paused: false,
        }
    }
}

fn s(m: &Kv, k: &str) -> String {
    m.get(k).unwrap_or("").to_string()
}
fn b(m: &Kv, k: &str) -> bool {
    m.get(k) == Some("1")
}
fn i32_or(m: &Kv, k: &str, d: i32) -> i32 {
    m.get(k).and_then(|v| v.parse().ok()).unwrap_or(d)
}
fn i64_or(m: &Kv, k: &str, d: i64) -> i64 {
    m.get(k).and_then(|v| v.parse().ok()).unwrap_or(d)
}

pub fn parse_status(text: &str) -> Option<Status> {
    let m = parse_kv(text);
    if m.is_empty() || !m.contains("profile") {
        return None;
    }
    Some(Status {
        profile: m.get("profile").unwrap_or("none").to_string(),
        active: m.get("active").unwrap_or("none").to_string(),
        monitor: b(&m, "monitor"),
        watchdog: b(&m, "watchdog"),
        auto: b(&m, "auto"),
        fasrs_node: b(&m, "fasrs_node"),
        fasrs_mode: s(&m, "fasrs_mode"),
        cpu_owner: s(&m, "cpu_owner"),
        temp_c: i64_or(&m, "temp_mc", 0) as f32 / 1000.0,
        soc_temp_c: i64_or(&m, "soc_temp_mc", 0) as f32 / 1000.0,
        batt: i32_or(&m, "batt", -1),
        batt_status: s(&m, "batt_status"),
        game_pkg: s(&m, "game_pkg"),
        game_secs: i64_or(&m, "game_secs", 0),
        hud_pkg: s(&m, "hud_pkg"),
        rec: b(&m, "rec"),
        ovd: b(&m, "ovd"),
        ovd_level: s(&m, "ovd_level"),
        ovd_last: s(&m, "ovd_last"),
        thermal_warm_c: i32_or(&m, "thermal_warm_c", 75),
        ver: i32_or(&m, "ver", 0),
        adapt_now: s(&m, "adapt_now"),
        saran_pkg: s(&m, "saran_pkg"),
        saran_nilai: s(&m, "saran_nilai"),
        saran_why: s(&m, "saran_why"),
        adapt_own: b(&m, "adapt_own"),
        adapt_own_pkg: s(&m, "adapt_own_pkg"),
        adapt_cpu: s(&m, "adapt_cpu"),
        adapt_ds: s(&m, "adapt_ds"),
        adapt_fps: s(&m, "adapt_fps"),
        adapt_tier: s(&m, "adapt_tier"),
        fps_rescue: s(&m, "fps_rescue"),
        fpsd_state: s(&m, "fpsd_state"),
        adapt_own_switch: m.get("adapt_own_switch") != Some("off"),
        engine_off: m.get("engine_mode") == Some("off"),
        paused: m.get("paused") == Some("1"),
    })
}
