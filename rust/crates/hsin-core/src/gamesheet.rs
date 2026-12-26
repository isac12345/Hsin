//! Lembar per-game dan pemilih app (port `screen_game.cpp`: drawGameSheet, drawPicker). Sama seperti Setting:
//! fungsi murni membangun daftar `Row`, fungsi lain menerapkan kejadian dan mengirim perintah ke Kotlin.

use crate::settings::{kind, Ev, Row};
use crate::uibus::{atoi, Model};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PickItem { pub key: String, pub label: String, pub on: bool }

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Picker {
    /// "add" | "dex" | "freeze"
    pub id: String,
    pub items: Vec<PickItem>,
    pub dex_mode: String,
    /// jumlah app saat daftar dibangun (untuk membangun ulang saat daftar app tiba)
    src: i32,
    /// app yang beku saat daftar dibangun (untuk mengetahui pilihan mana yang diubah pengguna)
    base: Vec<String>,
}

#[derive(Clone, Debug, PartialEq, Eq, Default)]
pub enum Sheet {
    #[default]
    None,
    Game { pkg: String, confirm: bool },
    Pick(Picker),
}

/// Isi lembar: judul, baris, dan tombol bawah (kosong = tidak ada).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct SheetView {
    pub title: String,
    pub rows: Vec<Row>,
    pub foot_a: String,
    pub foot_b: String,
    pub foot_go: String,
    pub go_busy: bool,
    pub go_dim: bool,
}

fn row(k: u8) -> Row { Row { kind: k, enabled: true, ..Default::default() } }

const DEX_MODES: [&str; 5] = ["speed-profile", "speed", "everything", "verify", "reset"];

pub fn open_add(m: &mut Model) -> Sheet {
    m.cmd(&["apps.request"]);
    Sheet::Pick(Picker { id: "add".into(), items: vec![], dex_mode: "speed-profile".into(), src: -1, base: vec![] })
}

/// `apps.request` sudah dikirim oleh `settings::event` (tombol "Bekukan app latar"), jadi tidak diulang di sini.
pub fn open_freeze() -> Sheet {
    Sheet::Pick(Picker { id: "freeze".into(), items: vec![], dex_mode: "speed-profile".into(), src: -1, base: vec![] })
}

/// Tombol "Optimasi app" di halaman Game: semua game, tidak ada yang dicentang. None bila belum ada game.
pub fn open_dex_all(m: &mut Model) -> Option<Sheet> {
    if m.games.is_empty() {
        m.toast = Some((m.l("Belum ada game untuk dioptimasi", "No games to optimize").into(), true));
        return None;
    }
    let items = m.games.iter().map(|g| PickItem { key: g.pkg.clone(), label: g.label.clone(), on: false }).collect();
    Some(Sheet::Pick(Picker { id: "dex".into(), items, dex_mode: "speed-profile".into(), src: -1, base: vec![] }))
}

/// Dexopt satu game (dari lembar game): hanya game itu yang tercentang.
pub fn open_dex_one(m: &Model, pkg: &str) -> Sheet {
    let items = m.games.iter().map(|g| PickItem { key: g.pkg.clone(), label: g.label.clone(), on: g.pkg == pkg }).collect();
    Sheet::Pick(Picker { id: "dex".into(), items, dex_mode: "speed-profile".into(), src: -1, base: vec![] })
}

/// Sumber hidup: daftar app tiba belakangan dari Kotlin, jadi daftar dibangun ulang saat jumlahnya berubah.
pub fn refresh(m: &Model, s: &mut Sheet) {
    match s {
        Sheet::Game { pkg, .. } => { if m.game(pkg).is_none() { *s = Sheet::None; } }
        Sheet::Pick(p) => {
            let n = (m.apps.len() + m.frozen.len() * 100_000) as i32;
            if p.id == "add" && n != p.src {
                let keep: std::collections::HashMap<String, bool> = p.items.iter().map(|i| (i.key.clone(), i.on)).collect();
                p.items = m.apps.iter().filter(|a| m.game(&a.pkg).is_none())
                    .map(|a| PickItem { key: a.pkg.clone(), label: a.label.clone(), on: *keep.get(&a.pkg).unwrap_or(&false) }).collect();
                p.src = n;
            } else if p.id == "freeze" && n != p.src {
                // daftar beku bisa tiba belakangan dari Kotlin: bangun ulang, pilihan yang sudah diubah pengguna dipertahankan
                let touched: std::collections::HashMap<String, bool> = p.items.iter().filter(|i| i.on != p.base.contains(&i.key)).map(|i| (i.key.clone(), i.on)).collect();
                p.base = m.frozen.iter().map(|f| f.pkg.clone()).collect();
                p.items = m.apps.iter().map(|a| PickItem { key: a.pkg.clone(), label: a.label.clone(), on: *touched.get(&a.pkg).unwrap_or(&m.frozen.iter().any(|f| f.pkg == a.pkg)) }).collect();
                p.src = n;
            }
        }
        Sheet::None => {}
    }
}

fn dex_hint(m: &Model, mode: &str) -> &'static str {
    match (mode, m.lang) {
        ("speed-profile", 0) => "Memakai pola pemakaianmu dan hemat storage. Disarankan.",
        ("speed-profile", _) => "Uses your usage pattern and saves storage. Recommended.",
        ("speed", 0) => "Kompilasi penuh kode yang dipakai. Lebih cepat, storage bertambah.",
        ("speed", _) => "Full compile of used code. Faster, uses more storage.",
        ("everything", 0) => "Kompilasi semuanya. Paling cepat, storage paling besar.",
        ("everything", _) => "Compile everything. Fastest, largest storage.",
        ("verify", 0) => "Hanya verifikasi. Storage kecil, tidak mempercepat.",
        ("verify", _) => "Verify only. Small storage, no speed-up.",
        (_, 0) => "Kembali ke kompilasi bawaan sistem.",
        (_, _) => "Back to the system default compile.",
    }
}

fn finish(mut rows: Vec<Row>) -> Vec<Row> {
    if let Some(f) = rows.first_mut() { f.first = true; }
    if let Some(l) = rows.last_mut() { l.last = true; l.gap = true; }
    rows
}

/// "Turun 30%: 576p jadi 402p." (dibulatkan genap seperti modul); tanpa ukuran layar hanya persennya.
fn res_desc(m: &Model, pct: i32) -> String {
    let short = m.num("screen.short", 0);
    if pct >= 100 || pct <= 0 {
        let now = if short > 0 { format!(" ({}p)", short) } else { String::new() };
        return format!("{}{}. {}", m.l("Resolusi asli", "Native resolution"), now, m.l("Turunkan hanya bila FPS kurang.", "Lower only if FPS is short."));
    }
    let cut = format!("{} {}%", m.l("Turun", "Down"), 100 - pct);
    if short <= 0 { return format!("{}.", cut); }
    format!("{}: {}p {} {}p.", cut, short, m.l("jadi", "to"), short * pct / 100 / 2 * 2)
}

pub fn view(m: &Model, s: &Sheet) -> SheetView {
    match s {
        Sheet::None => SheetView::default(),
        Sheet::Game { pkg, confirm } => game_view(m, pkg, *confirm),
        Sheet::Pick(p) => pick_view(m, p),
    }
}

fn game_view(m: &Model, pkg: &str, confirm: bool) -> SheetView {
    let Some(g) = m.game(pkg) else { return SheetView::default() };
    let su = g.mode == "suhsin";
    let mut v = SheetView { title: g.label.clone(), ..Default::default() };
    let mut rows = vec![];

    let mut r = row(kind::CHIPS);
    r.key = "s:mode".into();
    r.title = m.l("Mode game", "Game mode").into();
    r.desc = if su {
        m.l("Suhsin: kamu yang mengatur batas FPS, resolusi, CPU dan renderer.", "Suhsin: you set the FPS limit, resolution, CPU and renderer.")
    } else {
        m.l("Hsin mengatur beban otomatis. Resolusi dan optimasi app boleh kamu atur. Pilih Suhsin untuk kendali penuh.",
            "Hsin adjusts the load automatically. You may set resolution and app optimization. Choose Suhsin for full control.")
    }.into();
    r.opts = vec!["Hsin".into(), "Suhsin".into()];
    r.sel = if su { 1 } else { 0 };
    rows.push(r);

    if su {
        let mut r = row(kind::CHIPS);
        r.key = "s:fps".into();
        r.title = m.l("Batas FPS", "FPS limit").into();
        r.desc = m.l("Saran 60. Batas rendah = lebih dingin.", "Suggest 60. A lower limit runs cooler.").into();
        let opts: Vec<i32> = if g.fps_opts.is_empty() { vec![30, 45, 60, 0] } else { g.fps_opts.clone() };
        let cur = if g.fps >= 240 { 0 } else { g.fps };
        r.sel = opts.iter().position(|&o| o == cur).map(|i| i as i32).unwrap_or(-1);
        r.opts = opts.iter().map(|&o| if o == 0 { m.l("Bebas", "Free").to_string() } else { o.to_string() }).collect();
        rows.push(r);
    }

    let mut r = row(kind::CHIPS);
    r.key = "s:res".into();
    r.title = m.l("Resolusi", "Resolution").into();
    r.tag = m.l("Eksperimen", "Experimental").into();
    r.desc = res_desc(m, g.res);
    r.opts = RES.iter().map(|v| format!("{}%", v)).collect();
    r.sel = RES.iter().position(|&x| x == g.res).map(|i| i as i32).unwrap_or(-1);
    rows.push(r);

    let mut r = row(kind::CHIPS);
    r.key = "s:way".into();
    r.title = m.l("Cara turunkan", "How to lower").into();
    r.desc = if g.screen {
        m.l("Seluruh layar diperkecil saat game ini dibuka, lalu normal lagi saat keluar.", "The whole screen shrinks while this game is open and returns when you leave.")
    } else {
        m.l("Hanya gambar game. Kalau gambarnya tetap tajam, game ini tidak mendukung: pilih Layar.", "Game picture only. If it stays sharp, this game ignores it: pick Screen.")
    }.into();
    r.opts = vec![m.l("Mode game", "Game mode").into(), m.l("Layar", "Screen").into()];
    r.sel = g.screen as i32;
    rows.push(r);

    if su {
        let cap = m.cap("cpucap", false);
        let mut r = row(kind::SLIDER);
        r.key = "s:cpu".into();
        r.title = m.l("CPU maksimum", "CPU maximum").into();
        r.desc = if cap {
            m.l("Saran 90%. Menyisakan ruang agar tidak cepat panas.", "Suggest 90%. Leaves headroom so it stays cool.")
        } else {
            m.l("Belum didukung modul ini (butuh modul baru).", "Not supported by this module yet (needs a newer module).")
        }.into();
        r.enabled = cap;
        r.lo = 50; r.hi = 100; r.step = 5; r.val = g.cpu.clamp(50, 100); r.unit = "%".into();
        rows.push(r);

        let mut r = row(kind::CHIPS);
        r.key = "s:render".into();
        r.title = "Renderer".into();
        r.tag = m.l("Eksperimen", "Experimental").into();
        r.desc = m.l("Saran Bawaan. Vulkan boleh dicoba.", "Suggest Default. You may try Vulkan.").into();
        r.opts = vec![m.l("Bawaan", "Default").into(), "SkiaGL".into(), "Vulkan".into()];
        r.sel = RENDERS.iter().position(|&x| x == g.render).map(|i| i as i32).unwrap_or(0);
        // Vulkan hanya bila didukung; bila tidak, chip ketiga tetap tampil tetapi kejadiannya diabaikan di `event`.
        r.warn = !m.cap("vulkan", true);
        rows.push(r);
    }

    let mut r = row(kind::ACTION);
    r.key = "s:dex".into();
    r.title = m.l("Optimasi app (dexopt)", "App optimization (dexopt)").into();
    r.desc = m.l("Kompilasi ulang game agar terbuka lebih cepat.", "Recompile the game so it opens faster.").into();
    r.btn = m.l("Optimasi game ini", "Optimize this game").into();
    rows.push(r);

    let mut r = row(kind::ACTION);
    r.key = "s:del".into();
    r.title = m.l("Daftar game", "Game list").into();
    r.desc = m.l("Game tetap terpasang di HP.", "The game stays installed on the phone.").into();
    r.btn = if confirm { m.l("Ketuk lagi untuk hapus", "Tap again to remove") } else { m.l("Hapus dari daftar", "Remove from list") }.into();
    rows.push(r);

    v.rows = finish(rows);
    v
}

const RES: [i32; 5] = [100, 85, 70, 60, 50];
const RENDERS: [&str; 3] = ["default", "skiagl", "skiavk"];

fn pick_view(m: &Model, p: &Picker) -> SheetView {
    let title = match p.id.as_str() {
        "add" => m.l("Tambah game", "Add games"),
        "dex" => m.l("Optimasi app (dexopt)", "App optimization (dexopt)"),
        _ => m.l("Bekukan app latar", "Freeze background apps"),
    };
    let action = match p.id.as_str() {
        "add" => m.l("Tambah", "Add"),
        "dex" => m.l("Mulai", "Start"),
        _ => m.l("Terapkan", "Apply"),
    };
    let cnt = p.items.iter().filter(|i| i.on).count();
    let mut v = SheetView { title: title.into(), ..Default::default() };
    let mut rows = vec![];
    if p.id == "dex" {
        let mut r = row(kind::CHIPS);
        r.key = "pm".into();
        r.title = m.l("Cara optimasi", "Method").into();
        r.desc = dex_hint(m, &p.dex_mode).into();
        r.opts = vec![m.l("Seimbang", "Balanced").into(), m.l("Cepat", "Fast").into(), m.l("Maksimal", "Maximum").into(), m.l("Ringan", "Light").into(), "Reset".into()];
        r.sel = DEX_MODES.iter().position(|&x| x == p.dex_mode).map(|i| i as i32).unwrap_or(0);
        rows.push(r);
    }
    if p.items.is_empty() {
        let mut r = row(kind::EMPTY);
        r.title = if p.id == "add" { m.l("Mencari app terpasang...", "Looking for installed apps...") } else { m.l("Daftar kosong.", "The list is empty.") }.into();
        rows.push(r);
    }
    for (i, it) in p.items.iter().enumerate() {
        let mut r = row(kind::SWITCH);
        r.key = format!("k:{}", i);
        r.title = it.label.clone();
        r.desc = it.key.clone();
        r.on = it.on;
        rows.push(r);
    }
    v.rows = finish(rows);
    let all = cnt == p.items.len() && !p.items.is_empty();
    v.foot_a = if all { m.l("Kosongkan", "Clear") } else { m.l("Pilih semua", "Select all") }.into();
    if p.id == "add" { v.foot_b = m.l("Cari otomatis", "Auto detect").into(); }
    let prog = m.str("dex.progress");
    let busy = p.id == "dex" && !prog.is_empty();
    v.go_busy = busy;
    v.go_dim = !busy && cnt == 0 && p.id != "freeze";
    v.foot_go = if busy { format!("{}{}", m.l("Mengoptimasi ", "Optimizing "), prog) } else if cnt > 0 { format!("{} ({})", action, cnt) } else { action.into() };
    v
}

/// Terapkan kejadian lembar. Mengembalikan true bila lembar harus ditutup.
pub fn event(m: &mut Model, s: &mut Sheet, key: &str, ev: Ev) -> bool {
    if key == "close" { return true; }
    match s {
        Sheet::None => false,
        Sheet::Game { pkg, confirm } => {
            let pkg = pkg.clone();
            match (key, ev) {
                ("s:mode", Ev::Chip(i)) => {
                    let to = if i == 1 { "suhsin" } else { "hsin" };
                    if let Some(g) = m.games.iter_mut().find(|g| g.pkg == pkg) {
                        if g.mode != to { g.mode = to.into(); m.cmd(&["game.set", &pkg, "mode", to]); }
                    }
                }
                ("s:fps", Ev::Chip(i)) => {
                    let opts: Vec<i32> = match m.game(&pkg) { Some(g) if !g.fps_opts.is_empty() => g.fps_opts.clone(), _ => vec![30, 45, 60, 0] };
                    if let Some(&o) = opts.get(i) {
                        if let Some(g) = m.games.iter_mut().find(|g| g.pkg == pkg) { g.fps = if o == 0 { 240 } else { o }; }
                        m.cmd(&["game.set", &pkg, "fps", &if o == 0 { "off".to_string() } else { o.to_string() }]);
                    }
                }
                ("s:way", Ev::Chip(i)) => {
                    let screen = i == 1;
                    if let Some(g) = m.games.iter_mut().find(|g| g.pkg == pkg) { g.screen = screen; }
                    m.cmd(&["game.set", &pkg, "way", if screen { "screen" } else { "game" }]);
                }
                ("s:res", Ev::Chip(i)) => {
                    if let Some(&r) = RES.get(i) {
                        if let Some(g) = m.games.iter_mut().find(|g| g.pkg == pkg) { g.res = r; }
                        m.cmd(&["game.set", &pkg, "res", &r.to_string()]);
                    }
                }
                ("s:cpu", Ev::Slider(v)) => {
                    if m.cap("cpucap", false) {
                        let v = v.clamp(50, 100);
                        if let Some(g) = m.games.iter_mut().find(|g| g.pkg == pkg) { g.cpu = v; }
                        m.cmd(&["game.set", &pkg, "cpu", &v.to_string()]);
                    }
                }
                ("s:render", Ev::Chip(i)) => {
                    if let Some(&r) = RENDERS.get(i) {
                        if r == "skiavk" && !m.cap("vulkan", true) {
                            m.toast = Some((m.l("Vulkan tidak didukung HP ini", "Vulkan is not supported on this phone").into(), true));
                        } else {
                            if let Some(g) = m.games.iter_mut().find(|g| g.pkg == pkg) { g.render = r.into(); }
                            m.cmd(&["game.set", &pkg, "render", r]);
                        }
                    }
                }
                ("s:dex", Ev::Click(_)) => { *s = open_dex_one(m, &pkg); }
                ("s:del", Ev::Click(_)) => {
                    if !*confirm { *confirm = true; }
                    else { m.cmd(&["game.remove", &pkg]); return true; }
                }
                _ => {}
            }
            false
        }
        Sheet::Pick(p) => {
            match (key, ev) {
                ("pm", Ev::Chip(i)) => { if let Some(x) = DEX_MODES.get(i) { p.dex_mode = (*x).into(); } }
                (k, Ev::Switch(on)) if k.starts_with("k:") => {
                    let i = atoi(&k[2..]);
                    if i >= 0 { if let Some(it) = p.items.get_mut(i as usize) { it.on = on; } }
                }
                ("foot:a", _) => {
                    let all = !p.items.is_empty() && p.items.iter().all(|i| i.on);
                    for it in p.items.iter_mut() { it.on = !all; }
                }
                ("foot:b", _) => {
                    if p.id == "add" { m.cmd(&["game.scan"]); m.toast = Some((m.l("Mencari game di HP...", "Looking for games...").into(), false)); }
                }
                ("foot:go", _) => {
                    let cnt = p.items.iter().filter(|i| i.on).count();
                    let keys: Vec<&str> = p.items.iter().filter(|i| i.on).map(|i| i.key.as_str()).collect();
                    let keys = keys.join(",");
                    match p.id.as_str() {
                        "dex" => {
                            if !m.str("dex.progress").is_empty() || cnt == 0 { return false; }
                            let mode = p.dex_mode.clone();
                            m.cmd(&["dex", &mode, &keys]);
                            m.set("dex.progress", &format!("0/{}", cnt));
                        }
                        "add" => { if cnt == 0 { return false; } m.cmd(&["game.add", &keys]); return true; }
                        _ => {
                            let on: Vec<&str> = p.items.iter().filter(|i| i.on && !m.frozen.iter().any(|f| f.pkg == i.key)).map(|i| i.key.as_str()).collect();
                            let off: Vec<&str> = p.items.iter().filter(|i| !i.on && m.frozen.iter().any(|f| f.pkg == i.key)).map(|i| i.key.as_str()).collect();
                            m.cmd(&["freeze", &on.join(","), &off.join(",")]);
                            return true;
                        }
                    }
                }
                _ => {}
            }
            false
        }
    }
}
