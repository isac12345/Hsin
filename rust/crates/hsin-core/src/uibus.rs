//! Bus teks UI <-> Kotlin (port `app/src/main/cpp/app/model.cpp`). Kotlin mendorong status sebagai baris teks;
//! UI mengembalikan perintah sebagai baris bertab. Protokol TIDAK diubah, jadi `UiBackend.kt` tetap dipakai.
//!
//!   set <kunci> <nilai...>      games.clear / game <pkg>|<label>|<mode>|<fps>|<res>|<cpu>|<render>|<dex>|<opsi fps,..>
//!   apps.clear / app <pkg>|<label>      frozen.clear / frozen <pkg>|<label>
//!   hist.clear / hist <nama>|<avg>|<low>|<dur>|<jank>|<suhu>|<detik>|<epoch>|<fps,..>|<jank,..>|<stab>|<maxFt>|<big>
//!   vid.clear / vid <id>|<nama>|<info>      fps <n>      log.clear / log <teks>      toast <teks> / toastbad <teks>

use std::collections::BTreeMap;

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct GameInfo {
    pub pkg: String,
    pub label: String,
    pub mode: String,
    pub render: String,
    pub fps: i32,
    pub res: i32,
    pub cpu: i32,
    pub dex: bool,
    /// true = downscale lewat ukuran layar (wm size), false = Game Mode Android
    pub screen: bool,
    /// maks 5 batas FPS; 0 = bebas
    pub fps_opts: Vec<i32>,
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct AppEntry {
    pub pkg: String,
    pub label: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct HistEntry {
    pub name: String,
    pub avg: i32,
    pub low: i32,
    pub jank: i32,
    pub temp: i32,
    pub dur: String,
    pub secs: i32,
    pub stab: i32,
    pub max_ft: i32,
    pub big: i32,
    pub epoch: i64,
    pub fps: Vec<i32>,
    pub jank_s: Vec<i32>,
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct VidEntry {
    pub id: String,
    pub name: String,
    pub info: String,
}

#[derive(Debug, Default)]
pub struct Model {
    /// 0 = Indonesia, 1 = English
    pub lang: u8,
    pub kv: BTreeMap<String, String>,
    pub games: Vec<GameInfo>,
    pub apps: Vec<AppEntry>,
    pub frozen: Vec<AppEntry>,
    pub hist: Vec<HistEntry>,
    pub vids: Vec<VidEntry>,
    pub fps_live: Vec<i32>,
    pub log_lines: Vec<String>,
    pub toast: Option<(String, bool)>,
    /// tombol Back ditekan di Android (didorong Kotlin); UI menutup lembar dulu, kalau tidak ada baru minta app ke belakang
    pub back: bool,
    /// perintah menunggu Kotlin
    pub out: Vec<String>,
}

/// C `atoi`: spasi depan, tanda, digit; berhenti di karakter pertama bukan digit.
pub fn atoi(s: &str) -> i32 {
    let t = s.trim_start();
    let (neg, d) = match t.as_bytes().first() {
        Some(b'-') => (true, &t[1..]),
        Some(b'+') => (false, &t[1..]),
        _ => (false, t),
    };
    let mut n: i64 = 0;
    for b in d.bytes() {
        if !b.is_ascii_digit() {
            break;
        }
        n = (n * 10 + (b - b'0') as i64).min(i32::MAX as i64 + 1);
    }
    (if neg { -n } else { n }).clamp(i32::MIN as i64, i32::MAX as i64) as i32
}

fn atoll(s: &str) -> i64 {
    let t = s.trim_start();
    let (neg, d) = match t.as_bytes().first() {
        Some(b'-') => (true, &t[1..]),
        Some(b'+') => (false, &t[1..]),
        _ => (false, t),
    };
    let mut n: i64 = 0;
    for b in d.bytes() {
        if !b.is_ascii_digit() {
            break;
        }
        n = n.saturating_mul(10).saturating_add((b - b'0') as i64);
    }
    if neg { -n } else { n }
}

fn at<'a>(v: &[&'a str], i: usize) -> &'a str {
    v.get(i).copied().unwrap_or("")
}

impl Model {
    pub fn str(&self, k: &str) -> &str {
        self.kv.get(k).map(|s| s.as_str()).unwrap_or("")
    }
    pub fn num(&self, k: &str, d: i32) -> i32 {
        match self.kv.get(k) {
            Some(v) if !v.is_empty() => atoi(v),
            _ => d,
        }
    }
    pub fn flag(&self, k: &str, d: bool) -> bool {
        match self.kv.get(k) {
            Some(v) if !v.is_empty() => v == "1" || v == "true",
            _ => d,
        }
    }
    pub fn cap(&self, name: &str, d: bool) -> bool {
        self.flag(&format!("cap.{}", name), d)
    }
    pub fn game(&self, pkg: &str) -> Option<&GameInfo> {
        self.games.iter().find(|g| g.pkg == pkg)
    }
    /// Pilih teks sesuai bahasa: (indonesia, english).
    pub fn l<'a>(&self, id: &'a str, en: &'a str) -> &'a str {
        if self.lang == 1 { en } else { id }
    }

    pub fn set(&mut self, k: &str, v: &str) {
        self.kv.insert(k.to_string(), v.to_string());
    }
    pub fn cmd(&mut self, parts: &[&str]) {
        self.out.push(parts.join("\t"));
    }
    pub fn take_cmds(&mut self) -> Vec<String> {
        std::mem::take(&mut self.out)
    }

    pub fn push(&mut self, text: &str) {
        for line in text.split('\n') {
            if line.is_empty() {
                continue;
            }
            let (c, r) = match line.find(' ') {
                Some(i) => (&line[..i], &line[i + 1..]),
                None => (line, ""),
            };
            match c {
                "set" => {
                    let (k, v) = match r.find(' ') {
                        Some(i) => (&r[..i], &r[i + 1..]),
                        None => (r, ""),
                    };
                    self.kv.insert(k.to_string(), v.to_string());
                    if k == "lang" {
                        self.lang = u8::from(v == "EN" || v == "1" || v == "en");
                    }
                }
                "games.clear" => self.games.clear(),
                "game" => {
                    let f: Vec<&str> = r.split('|').collect();
                    let mut g = GameInfo {
                        pkg: at(&f, 0).into(),
                        label: at(&f, 1).into(),
                        mode: if at(&f, 2) == "suhsin" { "suhsin".into() } else { "hsin".into() },
                        fps: atoi(at(&f, 3)),
                        res: atoi(at(&f, 4)),
                        cpu: atoi(at(&f, 5)),
                        render: if at(&f, 6).is_empty() { "default".into() } else { at(&f, 6).into() },
                        dex: at(&f, 7) == "1",
                        screen: at(&f, 9) == "1",
                        fps_opts: Vec::new(),
                    };
                    for t in at(&f, 8).split(',') {
                        let mut v = atoi(t);
                        if t == "off" {
                            v = 0;
                        }
                        if (v == 0 && t == "off") || (10..=240).contains(&v) {
                            g.fps_opts.push(v);
                        }
                        if g.fps_opts.len() >= 5 {
                            break;
                        }
                    }
                    if g.fps <= 0 { g.fps = 60; }
                    if g.res <= 0 { g.res = 100; }
                    if g.cpu <= 0 { g.cpu = 100; }
                    self.games.push(g);
                }
                "apps.clear" => self.apps.clear(),
                "app" => {
                    let f: Vec<&str> = r.split('|').collect();
                    self.apps.push(AppEntry { pkg: at(&f, 0).into(), label: at(&f, 1).into() });
                }
                "frozen.clear" => self.frozen.clear(),
                "frozen" => {
                    let f: Vec<&str> = r.split('|').collect();
                    self.frozen.push(AppEntry { pkg: at(&f, 0).into(), label: at(&f, 1).into() });
                }
                "hist.clear" => self.hist.clear(),
                "hist" => {
                    let f: Vec<&str> = r.split('|').collect();
                    let series = |s: &str| -> Vec<i32> { s.split(',').filter(|t| !t.is_empty()).map(atoi).collect() };
                    self.hist.push(HistEntry {
                        name: at(&f, 0).into(),
                        avg: atoi(at(&f, 1)),
                        low: atoi(at(&f, 2)),
                        dur: at(&f, 3).into(),
                        jank: atoi(at(&f, 4)),
                        temp: atoi(at(&f, 5)),
                        secs: atoi(at(&f, 6)),
                        epoch: atoll(at(&f, 7)),
                        fps: series(at(&f, 8)),
                        jank_s: series(at(&f, 9)),
                        stab: atoi(at(&f, 10)),
                        max_ft: atoi(at(&f, 11)),
                        big: atoi(at(&f, 12)),
                    });
                }
                "vid.clear" => self.vids.clear(),
                "vid" => {
                    let f: Vec<&str> = r.split('|').collect();
                    self.vids.push(VidEntry { id: at(&f, 0).into(), name: at(&f, 1).into(), info: at(&f, 2).into() });
                }
                "fps" => {
                    self.fps_live.push(atoi(r));
                    if self.fps_live.len() > 60 {
                        self.fps_live.remove(0);
                    }
                }
                "log.clear" => self.log_lines.clear(),
                "log" => {
                    self.log_lines.push(r.to_string());
                    if self.log_lines.len() > 200 {
                        self.log_lines.remove(0);
                    }
                }
                "back" => self.back = true,
                "toast" => self.toast = Some((r.to_string(), false)),
                "toastbad" => self.toast = Some((r.to_string(), true)),
                _ => {}
            }
        }
    }
}
