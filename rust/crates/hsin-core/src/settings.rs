//! Baris layar Setting (port `screen_setting.cpp`): satu fungsi murni membangun daftar baris datar dari `Model`,
//! satu fungsi lain menerapkan kejadian baris (saklar, chip, slider, tombol) ke `Model` dan perintah ke Kotlin.
//! Slint hanya menggambar baris; semua keputusan ada di sini sehingga bisa diuji tanpa layar.

use crate::catalog::{self, opt_label, F, K, CATALOG};
use crate::uibus::{HistEntry, Model};
use std::collections::HashMap;

pub const SUBS: usize = 6; // Fitur, Suhsin, Rekaman, Alat, Umum, Info

pub mod kind {
    pub const GROUP: u8 = 0;
    pub const NOTE: u8 = 1;
    pub const SWITCH: u8 = 2;
    pub const CHIPS: u8 = 3;
    pub const SLIDER: u8 = 4;
    pub const INFO: u8 = 5;
    pub const ACTION: u8 = 6;
    pub const TEXT: u8 = 7;
    pub const BULK: u8 = 8;
    pub const DEVICE: u8 = 9;
    pub const ABOUT: u8 = 10;
    pub const LOCK: u8 = 11;
    pub const VIDEO: u8 = 12;
    pub const HIST: u8 = 13;
    pub const GRAPH: u8 = 14;
    pub const EMPTY: u8 = 15;
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Graph {
    pub line: String,   // path M/L dalam kotak 1000 x 96
    pub avg: String,
    pub jank: String,
    pub dips: Vec<(f32, f32)>, // pecahan 0..1 (x, y dari atas)
    pub top: i32,
    pub t_mid: String,
    pub t_end: String,
    pub stats: String,
    pub worst: String,
    pub legend: String,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Row {
    pub kind: u8,
    pub key: String,
    pub title: String,
    pub desc: String,
    pub tag: String,
    pub warn: bool,
    pub enabled: bool,
    pub on: bool,
    pub value: String,
    pub note: String,
    pub can_rec: bool,
    pub opts: Vec<String>,
    pub sel: i32,
    pub lo: i32,
    pub hi: i32,
    pub step: i32,
    pub val: i32,
    pub unit: String,
    pub btn: String,
    pub btn2: String,
    pub busy: bool,
    pub first: bool,
    pub last: bool,
    /// Jarak kosong di bawah baris ini (akhir kartu, catatan, grup tertutup).
    pub gap: bool,
    pub graph: Option<Graph>,
}

pub struct View<'a> {
    pub sub: usize,
    pub open: &'a HashMap<String, bool>,
    pub hist_open: &'a std::collections::HashSet<usize>,
}

fn row(kind: u8) -> Row { Row { kind, enabled: true, ..Default::default() } }

fn clk(sec: i32) -> String { format!("{}:{:02}", sec / 60, sec % 60) }

/// Tanggal sesi "14 Des 07:30". `tz.min` = selisih zona waktu dalam menit (didorong Kotlin).
pub fn hist_date(epoch: i64, lang: u8, tz_min: i32) -> String {
    if epoch <= 0 { return String::new(); }
    let t = epoch + tz_min as i64 * 60;
    let days = t.div_euclid(86400);
    let sod = t.rem_euclid(86400);
    // sipil dari hari (Howard Hinnant)
    let z = days + 719468;
    let era = z.div_euclid(146097);
    let doe = z.rem_euclid(146097);
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let mo = if mp < 10 { mp + 3 } else { mp - 9 } as usize;
    let _ = era;
    const MI: [&str; 12] = ["Jan", "Feb", "Mar", "Apr", "Mei", "Jun", "Jul", "Agu", "Sep", "Okt", "Nov", "Des"];
    const ME: [&str; 12] = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
    let name = if lang == 1 { ME[mo - 1] } else { MI[mo - 1] };
    format!("{} {} {:02}:{:02}", d, name, sod / 3600, (sod % 3600) / 60)
}

/// Titik jatuh: minimum lokal jauh di bawah rata-rata, maksimal 3, saling berjauhan (sama dengan histDips C++).
pub fn hist_dips(s: &HistEntry) -> Vec<usize> {
    let n = s.fps.len();
    let mut out: Vec<usize> = vec![];
    if n < 4 { return out; }
    let mut idx: Vec<usize> = (0..n).collect();
    idx.sort_by_key(|&i| s.fps[i]); // stabil, seperti std::sort untuk nilai sama tidak dijamin; cukup
    let gap = std::cmp::max(2, n / 12);
    for i in idx {
        if (s.fps[i] as f32) >= s.avg as f32 * 0.8 { break; }
        if out.iter().all(|&j| (j as i64 - i as i64).unsigned_abs() as usize >= gap) { out.push(i); }
        if out.len() >= 3 { break; }
    }
    out.sort();
    out
}

fn hist_worst(m: &Model, s: &HistEntry) -> String {
    let n = s.fps.len();
    if n < 2 { return String::new(); }
    let dips = hist_dips(s);
    if dips.is_empty() { return m.l("Tidak ada titik jatuh berarti. Sesi ini mulus.", "No significant drops. This session was smooth.").into(); }
    let mut w = m.l("Paling patah di (menit:detik) ", "Worst at (min:sec) ").to_string();
    for (k, &d) in dips.iter().enumerate() {
        if k > 0 { w.push_str(" \u{b7} "); }
        w.push_str(&format!("{} ({} FPS)", clk((d as i64 * s.secs as i64 / (n as i64 - 1)) as i32), s.fps[d]));
    }
    w
}

pub fn graph(m: &Model, s: &HistEntry) -> Graph {
    let n = s.fps.len();
    let mut g = Graph::default();
    g.stats = format!(
        "{}{} FPS \u{b7} {}{}{}{}{}",
        m.l("Terendah ", "Lowest "), s.low, m.l("patah ", "drops "), s.jank,
        if s.max_ft > 0 { format!(" \u{b7} {}{} ms", m.l("frame terlama ", "slowest frame "), s.max_ft) } else { String::new() },
        if s.temp > 0 { format!(" \u{b7} {}{} \u{b0}C", m.l("suhu maks ", "max temp "), s.temp) } else { String::new() },
        if s.stab > 0 { format!(" \u{b7} {}{}%", m.l("stabil ", "steady "), s.stab) } else { String::new() },
    );
    if n < 2 { g.worst = m.l("Sesi terlalu singkat untuk digambar.", "Session too short to draw.").into(); return g; }
    let mx = s.fps.iter().copied().max().unwrap_or(0);
    let top = std::cmp::max(30, ((mx + 29) / 30) * 30);
    g.top = top;
    let (w, h) = (1000.0f32, 96.0f32);
    let yy = |v: f32| h - (v / top as f32).min(1.0) * h;
    let xx = |i: usize| i as f32 * w / (n - 1) as f32;
    let mut p = String::new();
    for (i, &v) in s.fps.iter().enumerate() {
        p.push_str(&format!("{} {:.1} {:.1} ", if i == 0 { "M" } else { "L" }, xx(i), yy(v.max(0) as f32)));
    }
    g.line = p;
    let ay = yy(s.avg as f32);
    g.avg = format!("M 0 {:.1} L {} {:.1}", ay, w, ay);
    let mut j = String::new();
    for (i, &v) in s.jank_s.iter().enumerate().take(n) {
        if v > 0 { j.push_str(&format!("M {:.1} {} L {:.1} {} ", xx(i), h - 7.0, xx(i), h - 1.0)); }
    }
    g.jank = j;
    g.dips = hist_dips(s).into_iter().map(|i| (xx(i) / w, yy(s.fps[i] as f32) / h)).collect();
    g.t_mid = clk(s.secs / 2);
    g.t_end = clk(s.secs);
    g.worst = hist_worst(m, s);
    g.legend = m.l("Putus-putus = rata-rata \u{b7} bulat = jatuh \u{b7} garis di dasar = patah", "Dashed = average \u{b7} round = drop \u{b7} bar at the bottom = stutter").into();
    g
}

fn feature_value(m: &Model, f: &F) -> String {
    let k = format!("f.{}", f.id);
    let v = m.str(&k);
    if v.is_empty() { f.def.unwrap_or("").to_string() } else { v.to_string() }
}

/// Pilihan chip fitur: nilai + label. "refresh" memakai daftar Hz nyata dari modul.
pub fn feature_opts(m: &Model, f: &F) -> Vec<(String, String)> {
    let mut o: Vec<(String, String)> = f.opts.iter().map(|op| (op.v.to_string(), opt_label(f, op, m.lang))).collect();
    if f.id == "refresh" {
        let rl = m.str("refresh.list");
        if !rl.is_empty() {
            o.clear();
            o.push(("off".into(), m.l("Otomatis", "Auto").into()));
            for t in rl.split(',') {
                let v = crate::uibus::atoi(t);
                if (30..=240).contains(&v) { o.push((t.to_string(), format!("{} Hz", t))); }
            }
        }
    }
    o
}

fn feature_row(m: &Model, f: &F) -> Vec<Row> {
    let lang = m.lang;
    let ok = f.cap.map(|c| m.cap(c, f.cap_def)).unwrap_or(true);
    let cur = feature_value(m, f);
    let mut r = row(match f.kind { K::Sw => kind::SWITCH, K::Chips => kind::CHIPS, K::Slider => kind::SLIDER, _ => kind::INFO });
    r.key = format!("f:{}", f.id);
    r.title = f.name(lang).into();
    r.desc = f.desc(lang).into();
    r.tag = f.tag.map(|t| if lang == 1 { f.tag_en.unwrap_or(t) } else { t }.to_string()).unwrap_or_default();
    r.warn = f.warn;
    r.enabled = ok;
    match f.kind {
        K::Sw => r.on = cur == "1",
        K::Info => r.value = { let v = m.str(&format!("f.{}", f.id)); if v.is_empty() { m.l("Ikut mode", "Follows mode").into() } else { v.to_string() } },
        K::Chips => {
            let o = feature_opts(m, f);
            r.sel = o.iter().position(|(v, _)| *v == cur).map(|i| i as i32).unwrap_or(-1);
            r.opts = o.into_iter().map(|(_, l)| l).collect();
        }
        K::Slider => { r.lo = f.lo; r.hi = f.hi; r.step = f.step; r.val = crate::uibus::atoi(&cur); r.unit = f.unit.unwrap_or("").into(); }
        K::Act => {}
    }
    if let Some(rec) = f.rec {
        let rec_label = if f.opts.is_empty() {
            if f.kind == K::Sw { if rec == "1" { m.l("Hidup", "On").to_string() } else { m.l("Mati", "Off").to_string() } } else { rec.to_string() }
        } else {
            f.opts.iter().find(|o| o.v == rec).map(|o| opt_label(f, o, lang)).unwrap_or_default()
        };
        let same = cur == rec;
        r.note = if ok {
            format!("{}{}{}. {}", if same { "\u{2713} " } else { "" }, m.l("Saran: ", "Suggested: "), rec_label,
                    if lang == 1 { f.why_en } else { f.why_id }.unwrap_or(""))
        } else { m.l("Tidak tersedia di HP atau modul ini.", "Not available on this phone or module.").into() };
        r.can_rec = ok && !same;
        r.btn = m.l("Pakai saran", "Use suggestion").into();
    } else if !ok {
        r.note = m.l("Tidak tersedia di HP atau modul ini.", "Not available on this phone or module.").into();
    }
    vec![r]
}

fn is_open(v: &View, key: &str, def: bool) -> bool { *v.open.get(key).unwrap_or(&def) }

/// Tambahkan grup lipat: header + isi bila terbuka. Isi dibuat malas supaya grup tertutup murah.
fn group(out: &mut Vec<Row>, v: &View, key: &str, name: &str, desc: &str, def: bool, body: impl FnOnce() -> Vec<Row>) {
    let open = is_open(v, key, def);
    let mut h = row(kind::GROUP);
    h.key = format!("g:{}", key);
    h.title = name.into();
    h.desc = desc.into();
    h.on = open;
    out.push(h);
    if open {
        let mut rows = body();
        if let Some(f) = rows.first_mut() { f.first = true; }
        if let Some(l) = rows.last_mut() { l.last = true; }
        if rows.is_empty() { let mut e = row(kind::EMPTY); e.first = true; e.last = true; rows.push(e); }
        out.extend(rows);
    }
}

fn note(m: &Model, id: &str, en: &str) -> Row { let mut r = row(kind::NOTE); r.title = m.l(id, en).into(); r }

fn page_fitur(m: &Model, v: &View, tier: i32) -> Vec<Row> {
    let mut out = vec![];
    out.push(if tier == 0 {
        note(m, "Fitur dasar, aman dipakai di Hsin maupun Suhsin. Tiap fitur punya saran yang cocok untuk HP-mu.", "Basic features, safe in both Hsin and Suhsin. Each one has a suggestion for your phone.")
    } else {
        note(m, "Berlaku untuk seluruh HP dan langsung aktif, termasuk saat game jalan. Pengaturan satu game saja (FPS, resolusi, CPU maks) ada di tab Game. Nyalakan yang perlu; kalau ragu, ikuti saran.",
             "Applies to the whole phone and takes effect at once, also while a game runs. Settings for one game only (FPS, resolution, CPU cap) are in the Game tab. Turn on only what you need; when unsure, follow the suggestion.")
    });
    let dev = { let d = m.str("dev.line"); if d.is_empty() { "itel P65 \u{b7} Unisoc T606 \u{b7} 8 GB \u{b7} 720x1600" } else { d } };
    let mut d = row(kind::DEVICE);
    d.title = format!("{}{}", m.l("HP: ", "Phone: "), dev);
    out.push(d);
    let mut b = row(kind::BULK);
    b.key = format!("b:{}", tier);
    b.btn = m.l("Pakai semua saran", "Use all suggestions").into();
    b.btn2 = m.l("Bawaan", "Defaults").into();
    out.push(b);
    if tier == 0 {
        out.push(note(m, "Resolusi game, renderer, dan optimasi app (dexopt) ada di tab Game, diatur per game.", "Game resolution, renderer, and app optimization (dexopt) are in the Game tab, set per game."));
    }
    let order: &[&str] = if tier == 0 { &["layar", "memori"] } else { &["cpu", "gpu", "vm", "io", "suhu", "daya"] };
    for (gi, g) in order.iter().enumerate() {
        group(&mut out, v, &format!("t{}{}", tier, g), catalog::group_name(g, m.lang), catalog::group_desc(g, m.lang), gi == 0, || {
            CATALOG.iter().filter(|f| f.tier == tier && f.grp == *g).flat_map(|f| feature_row(m, f)).collect()
        });
    }
    out
}

fn page_lock(m: &Model) -> Vec<Row> {
    let mut r = row(kind::LOCK);
    r.title = m.l("Fitur lanjutan khusus Suhsin", "Advanced features for Suhsin only").into();
    r.desc = m.l("Di Suhsin kamu mengatur sendiri CPU, GPU, memori, penyimpanan, dan suhu. Hsin tidak memakai fitur ini karena sudah diatur otomatis.",
                 "In Suhsin you set CPU, GPU, memory, storage, and temperature yourself. Hsin does not use these because it is automatic.").into();
    r.opts = vec!["CPU".into(), "GPU".into(), m.l("Memori", "Memory").into(), m.l("Penyimpanan", "Storage").into(), m.l("Suhu", "Temperature").into(), m.l("Daya", "Power").into()];
    r.btn = m.l("Pindah ke Suhsin", "Switch to Suhsin").into();
    vec![r]
}

fn act_row(m: &Model, key: &str, id: (&str, &str), d: (&str, &str), btn: (&str, &str)) -> Row {
    let mut r = row(kind::ACTION);
    r.key = format!("a:{}", key);
    r.title = m.l(id.0, id.1).into();
    r.desc = m.l(d.0, d.1).into();
    r.btn = m.l(btn.0, btn.1).into();
    r.busy = m.flag(&format!("busy.{}", key), false);
    r
}

fn page_rekam(m: &Model, v: &View) -> Vec<Row> {
    let mut out = vec![];
    group(&mut out, v, "rk_set", m.l("Rekam layar", "Screen recording"), m.l("Pengaturan video. Tombol rekam ada di panel floating.", "Video settings. The record button is in the floating panel."), false, || {
        CATALOG.iter().filter(|f| f.tier == 2 && f.grp == "rekam" && !f.id.starts_with("fpsrec")).flat_map(|f| feature_row(m, f)).collect()
    });
    group(&mut out, v, "rk_vid", m.l("Video rekaman", "Recorded videos"), m.l("Putar atau hapus video yang sudah direkam.", "Play or delete recorded videos."), true, || {
        if m.vids.is_empty() {
            let mut e = row(kind::EMPTY); e.title = m.l("Belum ada video.", "No videos yet.").into(); return vec![e];
        }
        m.vids.iter().map(|vd| {
            let mut r = row(kind::VIDEO);
            r.key = format!("v:{}", vd.id);
            r.title = vd.name.clone(); r.desc = vd.info.clone();
            r.btn = m.l("Putar", "Play").into(); r.btn2 = m.l("Hapus", "Delete").into();
            r
        }).collect()
    });
    group(&mut out, v, "rk_hist", m.l("Grafik FPS", "FPS graphs"), m.l("Hasil tiap sesi game, tersimpan di app (bukan file). Buka Detail untuk lihat titik patahnya.", "Every game session, kept inside the app (no files). Open Details to see where it stuttered."), true, || {
        let mut rows = CATALOG.iter().filter(|f| f.id == "fpsrec").flat_map(|f| feature_row(m, f)).collect::<Vec<_>>();
        if m.hist.is_empty() {
            let mut e = row(kind::EMPTY);
            e.title = m.l("Belum ada sesi. Main game lewat HSIN, grafiknya muncul di sini.", "No sessions yet. Play a game through HSIN and its graph shows up here.").into();
            rows.push(e);
            return rows;
        }
        let tz = m.num("tz.min", 0);
        // daftar pendek: 5 sesi terbaru, sisanya lewat tombol (20 baris membuat halaman sangat panjang)
        let all = is_open(v, "rk_all", false);
        let shown = if all { m.hist.len() } else { m.hist.len().min(5) };
        for (i, s) in m.hist.iter().enumerate().take(shown) {
            let open = v.hist_open.contains(&i);
            let mut r = row(kind::HIST);
            r.key = format!("h:{}", i);
            r.title = s.name.clone();
            r.desc = format!("{} \u{b7} {} FPS \u{b7} {}", hist_date(s.epoch, m.lang, tz), s.avg, s.dur);
            r.on = open;
            r.btn = if open { m.l("Tutup", "Close") } else { m.l("Detail", "Details") }.into();
            r.btn2 = m.l("Hapus", "Delete").into();
            rows.push(r);
            if open { let mut g = row(kind::GRAPH); g.graph = Some(graph(m, s)); rows.push(g); }
        }
        if m.hist.len() > 5 {
            let mut r = row(kind::ACTION);
            r.key = "g:rk_all".into();
            r.on = all;
            r.title = if all { m.l("Hanya 5 terbaru", "Latest 5 only").to_string() } else { format!("{} {}", m.l("Sesi lebih lama:", "Older sessions:"), m.hist.len() - 5) };
            r.btn = if all { m.l("Ringkas", "Collapse") } else { m.l("Lihat semua", "Show all") }.into();
            rows.push(r);
        }
        rows
    });
    out
}

fn page_alat(m: &Model, v: &View) -> Vec<Row> {
    let mut out = vec![note(m, "Alat sekali ketuk. Aman dipakai kapan saja, kecuali saat game sedang berjalan.", "One-tap tools. Safe any time, except while a game is running.")];
    group(&mut out, v, "al_clean", m.l("Pembersih", "Cleaners"), m.l("Membebaskan RAM dan merapikan penyimpanan.", "Frees RAM and tidies storage."), true, || vec![
        act_row(m, "ram", ("Bersihkan RAM", "Clean RAM"), ("Menutup app latar yang menumpuk. App penting tidak disentuh.", "Closes piled-up background apps. Important apps are left alone."), ("Bersihkan", "Clean")),
        act_row(m, "trim", ("Rapikan penyimpanan (trim)", "Tidy storage (trim)"), ("Memberi tahu penyimpanan blok yang tidak dipakai supaya tulis berikutnya tidak melambat.", "Tells storage which blocks are unused so later writes do not slow down."), ("Mulai", "Start")),
    ]);
    group(&mut out, v, "al_power", m.l("Daya dan suhu", "Power and temperature"), m.l("Pengisian baterai dan pemantauan suhu.", "Battery charging and temperature."), true, || {
        let mut rows = vec![];
        if let Some(f) = catalog::find("charge") { rows.extend(feature_row(m, f)); }
        let t = m.num("temp", 0);
        let mut i = row(kind::INFO);
        i.title = m.l("Monitor suhu", "Temperature monitor").into();
        i.desc = m.l("Suhu baterai sekarang.", "Current battery temperature.").into();
        i.value = if t > 0 { format!("{} \u{b0}C", t) } else { "--".into() };
        rows.push(i);
        for id in ["dac", "led"] { if let Some(f) = catalog::find(id) { rows.extend(feature_row(m, f)); } }
        rows
    });
    group(&mut out, v, "al_app", m.l("Aplikasi", "Apps"), m.l("Mengurangi beban dari app yang tidak dipakai.", "Reduces load from apps you are not using."), false, || {
        let mut r = row(kind::ACTION);
        r.key = "a:freezepick".into();
        r.title = m.l("Bekukan app latar", "Freeze background apps").into();
        r.desc = m.l("App yang kamu pilih dimatikan sementara supaya RAM dan CPU tidak terpakai.", "Apps you pick are paused so they stop using RAM and CPU.").into();
        r.btn = format!("{}{}", m.l("Pilih app", "Pick apps"), if m.frozen.is_empty() { String::new() } else { format!(" ({})", m.frozen.len()) });
        vec![r]
    });
    group(&mut out, v, "al_restore", m.l("Pemulihan dan boot", "Restore and boot"), m.l("Mengembalikan setelan dan perilaku saat HP menyala.", "Undo changes and behaviour when the phone starts."), true, || {
        let sw = |key: &str, id: (&str, &str), d: (&str, &str)| {
            let mut r = row(kind::SWITCH);
            r.key = format!("s:{}", key);
            r.title = m.l(id.0, id.1).into(); r.desc = m.l(d.0, d.1).into();
            r.on = m.flag(&format!("sys.{}", key), true);
            r
        };
        vec![
            confirm_row(m, "restore", ("Kembalikan ke normal", "Restore to normal"), ("Melepas semua perubahan HSIN dan memulihkan nilai asli HP.", "Releases every HSIN change and restores the phone's original values."), ("Kembalikan", "Restore")),
            confirm_row(m, "tweakreset", ("Reset semua tweak", "Reset all tweaks"), ("Menghapus pilihan tweak yang kamu atur sendiri.", "Clears the tweak choices you set yourself."), ("Reset", "Reset")),
            sw("bootguard", ("Boot guard", "Boot guard"), ("Kalau HP gagal menyala berkali-kali, tweak HSIN tidak dipasang. Biarkan aktif.", "If the phone keeps failing to boot, HSIN tweaks are not applied. Keep it on.")),
            sw("autostart", ("Jalan saat boot", "Start at boot"), ("Orb atau HUD muncul lagi setelah HP menyala.", "The orb or HUD comes back after the phone starts.")),
        ]
    });
    out
}

/// Tombol yang baru dikirim pada ketukan kedua.
fn confirm_row(m: &Model, key: &str, id: (&str, &str), d: (&str, &str), btn: (&str, &str)) -> Row {
    let b = if m.str("confirm") == key { ("Yakin? Ketuk lagi", "Sure? Tap again") } else { btn };
    act_row(m, key, id, d, b)
}

const THEMES: [&str; 3] = ["system", "light", "dark"];
const SVOLS: [&str; 3] = ["40", "70", "100"];

fn pref_chips(m: &Model, key: &str, id: (&str, &str), d: (&str, &str), vals: &[&str], labels: Vec<String>, cur: &str) -> Row {
    let mut r = row(kind::CHIPS);
    r.key = format!("p:{}", key);
    r.title = m.l(id.0, id.1).into(); r.desc = m.l(d.0, d.1).into();
    r.sel = vals.iter().position(|v| *v == cur).map(|i| i as i32).unwrap_or(-1);
    r.opts = labels;
    r
}
fn pref_sw(m: &Model, key: &str, id: (&str, &str), d: (&str, &str), def: bool) -> Row {
    let mut r = row(kind::SWITCH);
    r.key = format!("p:{}", key);
    r.title = m.l(id.0, id.1).into(); r.desc = m.l(d.0, d.1).into();
    r.on = m.flag(&format!("pref.{}", key), def);
    r
}

fn page_umum(m: &Model, v: &View) -> Vec<Row> {
    let mut out = vec![];
    group(&mut out, v, "um_look", m.l("Tampilan", "Appearance"), m.l("Bahasa, tema, dan gerak.", "Language, theme, and motion."), true, || {
        let mut rows = vec![
            pref_chips(m, "lang", ("Bahasa", "Language"), ("Bahasa yang dipakai di seluruh app.", "Language used across the app."), &["ID", "EN"], vec!["Indonesia".into(), "English".into()], if m.lang == 1 { "EN" } else { "ID" }),
            pref_chips(m, "theme", ("Tema", "Theme"), ("Terang seperti kertas, gelap seperti tinta, atau ikut sistem.", "Light like paper, dark like ink, or follow the system."), &THEMES,
                       vec![m.l("Sistem", "System").into(), m.l("Terang", "Light").into(), m.l("Gelap", "Dark").into()], { let t = m.str("pref.theme"); if t.is_empty() { "system" } else { t } }),
            pref_sw(m, "anim", ("Animasi HSIN", "HSIN animation"), ("Gerak tinta dan peralihan. Mati = lebih hemat baterai dan lebih ringan di HP lemah.", "Ink motion and transitions. Off = saves battery and is lighter on weak phones."), true),
            pref_sw(m, "vib", ("Getar", "Vibration"), ("Getar ringan saat mengganti mode.", "A light buzz when you change mode."), true),
            pref_sw(m, "sound", ("Suara", "Sound"), ("Ketukan bambu, sapuan kuas, dan lonceng kecil saat memakai app. Ringan, tanpa file suara.", "Bamboo taps, brush strokes and a small bell while you use the app. Light, no sound files."), true),
        ];
        if m.flag("pref.sound", true) {
            rows.push(pref_chips(m, "svol", ("Volume suara", "Sound volume"), ("Seberapa keras suara app dan floating.", "How loud the app and floating sounds are."), &SVOLS,
                                 vec![m.l("Pelan", "Soft").into(), m.l("Sedang", "Medium").into(), m.l("Keras", "Loud").into()], { let t = m.str("pref.svol"); if t.is_empty() { "70" } else { t } }));
        }
        let mut o = row(kind::SLIDER);
        o.key = "p:orb".into();
        o.title = m.l("Ukuran orb", "Orb size").into();
        o.desc = m.l("Ukuran bulatan melayang di atas layar.", "Size of the floating orb over the screen.").into();
        o.lo = 60; o.hi = 120; o.step = 4; o.val = m.num("pref.orb", 68); o.unit = " px".into();
        rows.push(o);
        rows
    });
    out
}

fn page_info(m: &Model, v: &View) -> Vec<Row> {
    let mut out = vec![];
    group(&mut out, v, "in_stat", m.l("Status", "Status"), m.l("Kondisi modul dan game.", "State of the module and games."), true, || {
        let info = |id: (&str, &str), d: (&str, &str), val: String| { let mut r = row(kind::INFO); r.title = m.l(id.0, id.1).into(); r.desc = m.l(d.0, d.1).into(); r.value = val; r };
        let ms = m.str("module.state");
        let ver = m.str("ver");
        vec![
            info(("Status modul", "Module status"), ("Modul HSIN di sistem.", "The HSIN module in the system."), if ms.is_empty() { m.l("Memeriksa", "Checking").into() } else { ms.to_string() }),
            info(("Game terdaftar", "Registered games"), ("Jumlah game yang dikenali.", "Number of games recognised."), m.games.len().to_string()),
            info(("Versi", "Version"), ("Versi app.", "App version."), if ver.is_empty() { "6.0 beta".into() } else { ver.to_string() }),
        ]
    });
    group(&mut out, v, "in_diag", m.l("Diagnosa", "Diagnostics"), m.l("Catatan teknis untuk mencari masalah.", "Technical notes for finding problems."), false, || {
        let mut rows = vec![
            act_row(m, "bugreport", ("Laporan bug", "Bug report"), ("Mengumpulkan log dan info HP jadi satu arsip untuk dikirim.", "Packs logs and phone info into one archive to send."), ("Buat", "Make")),
            act_row(m, "copylog", ("Salin log", "Copy log"), ("Menyalin 200 baris log terakhir.", "Copies the last 200 log lines."), ("Salin", "Copy")),
            act_row(m, "logexp", ("Ekspor log", "Export log"), ("Simpan catatan modul ke folder Download untuk dikirim saat melapor masalah.", "Save module notes to the Download folder to send with a bug report."), ("Ekspor", "Export")),
            act_row(m, "caps", ("Cek kemampuan HP", "Check phone abilities"), ("Memeriksa fitur apa saja yang didukung HP ini.", "Checks which features this phone supports."), ("Periksa", "Check")),
        ];
        let caps = m.str("caps.text");
        if !caps.is_empty() { let mut t = row(kind::TEXT); t.title = caps.replace('|', "\n"); rows.push(t); }
        if !m.log_lines.is_empty() {
            let from = m.log_lines.len().saturating_sub(8);
            let mut t = row(kind::TEXT);
            t.title = m.log_lines[from..].join("\n");
            t.tag = "log".into();
            rows.push(t);
        }
        rows
    });
    let mut a = row(kind::ABOUT);
    a.title = m.l("Tentang", "About").into();
    a.desc = m.l("HSIN v6 beta. Hsin menyesuaikan beban sendiri; Suhsin memberi kendali penuh. Cerita singkat keduanya menyusul di versi berikutnya.",
                 "HSIN v6 beta. Hsin adjusts the load by itself; Suhsin gives full control. Their short story follows in a later version.").into();
    out.push(a);
    let mut c = row(kind::NOTE);
    c.title = "Voice: Hsin (Wuthering Waves) - JP voice by Mamiko Noto; audio (c) Kuro Games.".into();
    out.push(c);
    out
}

pub fn rows(m: &Model, v: &View) -> Vec<Row> {
    let mut r = rows_raw(m, v);
    for x in r.iter_mut() {
        x.gap = match x.kind {
            kind::GROUP => !x.on,
            kind::NOTE | kind::DEVICE | kind::BULK | kind::ABOUT | kind::LOCK => true,
            _ => x.last,
        };
    }
    r
}

fn rows_raw(m: &Model, v: &View) -> Vec<Row> {
    let su = m.str("mode") == "suhsin";
    match v.sub {
        0 => page_fitur(m, v, 0),
        1 => if su { page_fitur(m, v, 1) } else { page_lock(m) },
        2 => page_rekam(m, v),
        3 => page_alat(m, v),
        4 => page_umum(m, v),
        _ => page_info(m, v),
    }
}

pub fn sub_names(m: &Model) -> [String; SUBS] {
    [m.l("Fitur", "Features").into(), "Suhsin".into(), m.l("Rekaman", "Recording").into(), m.l("Alat", "Tools").into(), m.l("Umum", "General").into(), "Info".into()]
}

// ------------------------------------------------------------------ kejadian

/// Terapkan nilai fitur: simpan di model dan kirim perintah ke Kotlin (sama dengan `App::featSet`).
pub fn feat_set(m: &mut Model, id: &str, v: &str) {
    m.set(&format!("f.{}", id), v);
    let f = catalog::find(id);
    let key = f.map(|f| f.backend_key()).unwrap_or(id);
    if f.and_then(|f| f.cmd) == Some("rec.set") { m.cmd(&["rec.set", key, v]); } else { m.cmd(&["feat", key, v]); }
}

pub fn pref_set(m: &mut Model, key: &str, v: &str) {
    m.set(&format!("pref.{}", key), v);
    if key == "lang" { m.lang = u8::from(v == "EN"); }
    m.cmd(&["pref", key, v]);
}

/// Pakai saran / bawaan untuk satu tier. Mengembalikan jumlah fitur yang diubah.
pub fn bulk(m: &mut Model, tier: i32, defaults: bool) -> usize {
    let mut n = 0;
    for f in CATALOG.iter().filter(|f| f.tier == tier) {
        let target = if defaults { f.def } else { f.rec };
        let Some(t) = target else { continue };
        if let Some(c) = f.cap { if !m.cap(c, f.cap_def) { continue; } }
        if feature_value(m, f) != t { feat_set(m, f.id, t); n += 1; }
    }
    if defaults { m.toast = Some((m.l("Kembali ke bawaan", "Back to defaults").into(), false)); }
    else { m.toast = Some((format!("{}{} {}", m.l("Saran dipakai: ", "Suggestions applied: "), n, m.l("fitur", "features")), false)); }
    n
}

#[derive(Debug, Clone, PartialEq)]
pub enum Ev { Switch(bool), Chip(usize), Slider(i32), Click(u8), Suggest }

/// Hasil kejadian: perlu menggambar ulang layar atau membuka pemilih app.
#[derive(Debug, Default, PartialEq, Eq)]
pub struct Out { pub open_picker_freeze: bool, pub goto_suhsin: bool, pub toggle_hist: Option<usize>, pub toggle_group: Option<String> }

pub fn event(m: &mut Model, key: &str, ev: Ev) -> Out {
    let mut out = Out::default();
    let (ns, id) = key.split_once(':').unwrap_or(("", key));
    // konfirmasi hanya berlaku untuk ketukan berikutnya
    let confirm = m.str("confirm").to_string();
    if !confirm.is_empty() { m.set("confirm", ""); }
    match (ns, ev) {
        ("g", _) => out.toggle_group = Some(id.to_string()),
        ("f", Ev::Switch(on)) => feat_set(m, id, if on { "1" } else { "0" }),
        ("f", Ev::Slider(v)) => feat_set(m, id, &v.to_string()),
        ("f", Ev::Chip(i)) => {
            if let Some(f) = catalog::find(id) { if let Some((v, _)) = feature_opts(m, f).get(i).cloned() { feat_set(m, id, &v); } }
        }
        ("f", Ev::Suggest) => { if let Some(rec) = catalog::find(id).and_then(|f| f.rec) { feat_set(m, id, rec); } }
        ("p", Ev::Switch(on)) => pref_set(m, id, if on { "1" } else { "0" }),
        ("p", Ev::Slider(v)) => pref_set(m, id, &v.to_string()),
        ("p", Ev::Chip(i)) => {
            let v = match id { "lang" => ["ID", "EN"].get(i).copied(), "theme" => THEMES.get(i).copied(), "svol" => SVOLS.get(i).copied(), _ => None };
            if let Some(v) = v { pref_set(m, id, v); }
        }
        ("a", Ev::Click(_)) => {
            if id == "freezepick" { m.cmd(&["apps.request"]); out.open_picker_freeze = true; }
            else if matches!(id, "ram" | "trim" | "caps" | "bugreport" | "copylog") { m.cmd(&["act", id]); }
            else if matches!(id, "restore" | "tweakreset") {
                if confirm == id { m.cmd(&["act", id]); } else { m.set("confirm", id); }
            }
            else if id == "logexp" { m.cmd(&["act", "logexport"]); }
        }
        ("s", Ev::Switch(on)) => {
            let v = if on { "1" } else { "0" };
            m.set(&format!("sys.{}", id), v);
            m.cmd(&["sys", id, v]);
        }
        ("b", Ev::Click(which)) => { let tier = crate::uibus::atoi(id); bulk(m, tier, which == 2); }
        ("v", Ev::Click(1)) => m.cmd(&["vid.play", id]),
        ("v", Ev::Click(_)) => { m.cmd(&["vid.del", id]); m.vids.retain(|v| v.id != id); }
        ("h", Ev::Click(1)) => { let i = crate::uibus::atoi(id); if i >= 0 { out.toggle_hist = Some(i as usize); } }
        ("h", Ev::Click(_)) => {
            let i = crate::uibus::atoi(id);
            m.cmd(&["hist.del", id]);
            if i >= 0 && (i as usize) < m.hist.len() { m.hist.remove(i as usize); }
            out.toggle_hist = Some(usize::MAX); // tanda: kosongkan semua yang terbuka
        }
        ("l", Ev::Click(_)) => { m.set("mode", "suhsin"); m.cmd(&["mode", "suhsin"]); out.goto_suhsin = true; }
        _ => {}
    }
    out
}
