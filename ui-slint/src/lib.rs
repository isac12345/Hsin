//! HSIN UI (Slint). Berbicara dengan backend Kotlin lewat bus teks yang sama dengan UI C++ (`hsin_core::uibus`),
//! jadi `UiBackend.kt` tidak berubah: Kotlin mendorong status, UI mengembalikan perintah bertab.

use hsin_core::gamesheet::{self, Sheet};
use hsin_core::settings::{self, Ev, Row, View};
use hsin_core::uibus::Model;
use slint::{ComponentHandle, Model as _, ModelRc, SharedString, VecModel};
use std::cell::RefCell;
use std::collections::{HashMap, HashSet};
use std::rc::Rc;

slint::include_modules!();

/// Tab terakhir yang dibuka. Hidup sepanjang proses, jadi Activity yang dibuat ulang kembali ke halaman yang sama.
static LAST_TAB: std::sync::atomic::AtomicI32 = std::sync::atomic::AtomicI32::new(0);
/// Jam animasi (ms). Di Android dari Instant; uji host menyetelnya sendiri (jam palsu).
static FAKE_MS: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(u64::MAX);
pub fn set_test_clock(ms: u64) { FAKE_MS.store(ms, std::sync::atomic::Ordering::Relaxed); }
fn now_ms() -> u64 {
    let f = FAKE_MS.load(std::sync::atomic::Ordering::Relaxed);
    if f != u64::MAX { return f; }
    static T0: std::sync::OnceLock<std::time::Instant> = std::sync::OnceLock::new();
    T0.get_or_init(std::time::Instant::now).elapsed().as_millis() as u64
}

/// Jalankan animasi selama `dur_ms`: tiap 16 ms panggil `tick(detik)`; `tick` mengembalikan false untuk berhenti.
/// Timer disimpan di `St` supaya hidup selama animasi.
fn run_anim(st: &Rc<RefCell<St>>, mut tick: impl FnMut(f32) -> bool + 'static) {
    let t0 = now_ms();
    let timer = Rc::new(slint::Timer::default());
    let t2 = timer.clone();
    timer.start(slint::TimerMode::Repeated, std::time::Duration::from_millis(16), move || {
        let e = (now_ms().saturating_sub(t0)) as f32 / 1000.0;
        if !tick(e) { t2.stop(); }
    });
    let mut s = st.borrow_mut();
    s.anims.retain(|t| t.running());
    s.anims.push(timer);
}

#[derive(Clone, Copy)]
enum Anim { Enter, Perm, Stamp }
const PERM_KEYS: [&str; 4] = ["root", "overlay", "notif", "mic"];

/// Animasi masuk tab / layar izin / cap izin. Semuanya digerakkan jam sendiri, jadi tetap jalan saat skala animasi HP 0.
fn play(st: &Rc<RefCell<St>>, ui: &AppWindow, a: Anim) {
    if !ui.get_anim() {
        ui.set_slide(ui.get_tab() as f32);
        ui.set_enter_e(1.0);
        ui.set_perm_e(1.0);
        ui.set_perm_stamp(1.0);
        return;
    }
    let w = ui.as_weak();
    let from = ui.get_slide();
    match a {
        Anim::Enter => ui.set_enter_e(0.0),
        Anim::Perm => ui.set_perm_e(0.0),
        Anim::Stamp => ui.set_perm_stamp(0.0),
    }
    run_anim(st, move |e| {
        let Some(ui) = w.upgrade() else { return false };
        match a {
            Anim::Enter => {
                let t = (e / 0.28).min(1.0);
                ui.set_enter_e(t);
                let q = 1.0 - (1.0 - t) * (1.0 - t);
                ui.set_slide(from + (ui.get_tab() as f32 - from) * q);
                t < 1.0
            }
            Anim::Perm => { ui.set_perm_e(e.min(1.0)); e < 1.0 }
            Anim::Stamp => { let t = (e / 0.35).min(1.0); ui.set_perm_stamp(t); t < 1.0 }
        }
    });
}

/// Layar izin: teks dan status dari Kotlin (`perm.*`).
fn sync_perm(m: &Model, ui: &AppWindow, st: &Rc<RefCell<St>>) {
    let show = m.flag("perm.show", false);
    let was = ui.get_perm_on();
    ui.set_perm_on(show);
    if !show { return; }
    let got: Vec<bool> = PERM_KEYS.iter().map(|k| m.flag(&format!("perm.{}", k), false)).collect();
    let old: Vec<bool> = ui.get_perm_got().iter().collect();
    let text = |v: [&str; 4]| ModelRc::new(VecModel::from(v.iter().map(|s| SharedString::from(*s)).collect::<Vec<_>>()));
    ui.set_perm_names(text([m.l("Akses root", "Root access"), m.l("Tampil di atas app lain", "Display over other apps"), m.l("Notifikasi", "Notifications"), m.l("Mikrofon", "Microphone")]));
    ui.set_perm_needs(text([m.l("wajib", "required"), m.l("wajib", "required"), m.l("disarankan", "recommended"), m.l("opsional", "optional")]));
    ui.set_perm_whys(text([
        m.l("Untuk atur CPU/GPU. Beri di KernelSU / Magisk.", "To tune CPU/GPU. Grant it in KernelSU / Magisk."),
        m.l("Biar orb dan panel muncul di atas game.", "So the orb and panel can show over games."),
        m.l("Layanan tetap hidup dan orb bisa dimunculkan lagi.", "Keeps the service alive; lets you bring the orb back."),
        m.l("Hanya untuk suara saat merekam layar.", "Only for sound while screen recording."),
    ]));
    let allow = m.l("Izinkan", "Allow");
    ui.set_perm_buttons(text([m.l("Cek lagi", "Check again"), allow, allow, allow]));
    ui.set_perm_title(m.l("Sebelum mulai", "Before we start").into());
    ui.set_perm_done_text(m.l("DIBERI", "GRANTED").into());
    ui.set_perm_note(m.l("Rekam layar: Android selalu bertanya tiap mulai merekam.", "Screen capture: Android asks every time you start recording.").into());
    ui.set_perm_enter(m.l("Masuk", "Enter").into());
    ui.set_perm_later(m.l("Nanti saja", "Later").into());
    let n = got.iter().filter(|g| **g).count();
    let ready = got[0] && got[1];
    ui.set_perm_ready(ready);
    ui.set_perm_frac(n as f32 / 4.0);
    ui.set_perm_msg(if n == 4 { m.l("Semua beres. Hsin siap.", "All set. Hsin is ready.").to_string() }
        else if ready { m.l("Yang wajib sudah. Sisanya boleh nanti.", "Required ones done. The rest can wait.").to_string() }
        else { format!("{} {}", n, m.l("dari 4 izin. Dua yang pertama wajib.", "of 4 granted. The first two are required.")) }.into());
    let newly = (0..4).find(|&i| was && got[i] && !old.get(i).copied().unwrap_or(false));
    ui.set_perm_got(ModelRc::new(VecModel::from(got)));
    if let Some(i) = newly {
        ui.set_perm_stamp_row(i as i32);
        play(st, ui, Anim::Stamp);
    }
    if !was && !ui.get_intro_on() { play(st, ui, Anim::Perm); }
}

/// Intro hanya sekali per proses (Activity yang dibuat ulang tidak memutarnya lagi).
static INTRO_DONE: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
/// Uji host: matikan intro supaya screenshot tidak tertutup.
pub static HIDE_INTRO: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
static LAST_SUB: std::sync::atomic::AtomicI32 = std::sync::atomic::AtomicI32::new(0);

/// Timer berulang milik layar. Saat Activity tidak terlihat semuanya dihentikan supaya proses tidur (C3).
static VISIBLE: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(true);
thread_local! { static TICKS: RefCell<Vec<Rc<slint::Timer>>> = const { RefCell::new(Vec::new()) }; }

/// Dipanggil di thread UI.
pub fn set_visible(v: bool) {
    VISIBLE.store(v, std::sync::atomic::Ordering::Relaxed);
    TICKS.with(|t| {
        for timer in t.borrow().iter() {
            if v { timer.restart(); } else { timer.stop(); }
        }
    });
}

/// Jumlah timer berulang yang sedang hidup (untuk tes dan log).
pub fn running_ticks() -> usize {
    TICKS.with(|t| t.borrow().iter().filter(|x| x.running()).count())
}

/// Tab yang dipulihkan bila layar dibuat ulang.
pub fn last_tab() -> i32 {
    LAST_TAB.load(std::sync::atomic::Ordering::Relaxed)
}

pub struct Shell {
    pub ui: AppWindow,
    pub model: Rc<RefCell<Model>>,
    st: Rc<RefCell<St>>,
}

/// Keadaan layar yang tidak ada di bus teks: sub-tab Setting, grup terbuka, sesi FPS terbuka, dan model baris yang
/// dipertahankan supaya Slint hanya memperbarui baris yang berubah (sentuhan yang sedang berjalan tidak putus).
struct St {
    sub: usize,
    open: HashMap<String, bool>,
    hist_open: HashSet<usize>,
    last: Vec<Row>,
    rows: Rc<VecModel<SRow>>,
    toast_seen: Option<(String, bool)>,
    toast_age_ms: u32,
    games: Rc<VecModel<GameRow>>,
    sheet_id: String,
    sheet: Sheet,
    sheet_last: Vec<Row>,
    sheet_rows: Rc<VecModel<SRow>>,
    icons: HashMap<String, slint::Image>,
    launching: bool,
    anims: Vec<Rc<slint::Timer>>,
}

/// Ikon game (RGBA) yang datang dari Kotlin. Hidup sepanjang proses supaya Activity baru tidak kehilangan ikon.
static ICONS: std::sync::Mutex<Vec<(String, u32, u32, Vec<u8>)>> = std::sync::Mutex::new(Vec::new());

fn make_image(w: u32, h: u32, rgba: &[u8]) -> Option<slint::Image> {
    if w == 0 || h == 0 || rgba.len() as u64 != w as u64 * h as u64 * 4 { return None; }
    let mut buf = slint::SharedPixelBuffer::<slint::Rgba8Pixel>::new(w, h);
    buf.make_mut_bytes().copy_from_slice(rgba);
    Some(slint::Image::from_rgba8(buf))
}

fn to_srow(r: &Row) -> SRow {
    let g = r.graph.clone().unwrap_or_default();
    SRow {
        kind: r.kind as i32, key: r.key.as_str().into(), title: r.title.as_str().into(), desc: r.desc.as_str().into(), tag: r.tag.as_str().into(),
        warn: r.warn, gap: r.gap, enabled: r.enabled, on: r.on, value: r.value.as_str().into(), note: r.note.as_str().into(), can_rec: r.can_rec,
        opts: ModelRc::new(VecModel::from(r.opts.iter().map(|o| SharedString::from(o.as_str())).collect::<Vec<_>>())),
        sel: r.sel, lo: r.lo, hi: r.hi, step: r.step, val: r.val, unit: r.unit.as_str().into(),
        btn: r.btn.as_str().into(), btn2: r.btn2.as_str().into(), busy: r.busy, first: r.first, last: r.last,
        graph: SGraph {
            line: g.line.as_str().into(), avg: g.avg.as_str().into(), jank: g.jank.as_str().into(),
            dip_x: ModelRc::new(VecModel::from(g.dips.iter().map(|d| d.0).collect::<Vec<_>>())),
            dip_y: ModelRc::new(VecModel::from(g.dips.iter().map(|d| d.1).collect::<Vec<_>>())),
            top: g.top, t_mid: g.t_mid.as_str().into(), t_end: g.t_end.as_str().into(),
            stats: g.stats.as_str().into(), worst: g.worst.as_str().into(), legend: g.legend.as_str().into(),
        },
    }
}

/// Segarkan layar dari model: halaman Mode/Game lewat `apply`, halaman Setting lewat daftar baris.
fn sync(m: &Model, ui: &AppWindow, st: &Rc<RefCell<St>>) {
    sync_perm(m, ui, st);
    let mut st = st.borrow_mut();
    apply(m, ui, &st.icons, &st.games);
    ui.set_sub(st.sub as i32);
    ui.set_sub_names(ModelRc::new(VecModel::from(settings::sub_names(m).iter().map(|s| SharedString::from(s.as_str())).collect::<Vec<_>>())));
    sync_sheet(m, ui, &mut st);
    if ui.get_tab() != 2 { return; }
    let rows = settings::rows(m, &View { sub: st.sub, open: &st.open, hist_open: &st.hist_open });
    let same_shape = rows.len() == st.last.len() && rows.iter().zip(st.last.iter()).all(|(a, b)| a.key == b.key && a.kind == b.kind);
    if same_shape {
        for (i, (a, b)) in rows.iter().zip(st.last.iter()).enumerate() {
            if a != b { st.rows.set_row_data(i, to_srow(a)); }
        }
    } else {
        st.rows.set_vec(rows.iter().map(to_srow).collect::<Vec<_>>());
    }
    st.last = rows;
}

/// Segarkan lembar (per-game / pemilih): sumber hidup, lalu baris yang berubah saja.
fn sync_sheet(m: &Model, ui: &AppWindow, st: &mut St) {
    gamesheet::refresh(m, &mut st.sheet);
    let on = st.sheet != Sheet::None;
    if !on {
        st.sheet_id.clear(); st.sheet_last.clear();
        if ui.get_sheet_on() && ui.get_anim() && !ui.get_sheet_closing() {
            // tutup dengan meluncur turun 200 ms; isi baris dibiarkan sampai panel dilepas
            ui.set_sheet_closing(true);
            let w = ui.as_weak();
            slint::Timer::single_shot(std::time::Duration::from_millis(210), move || {
                if let Some(ui) = w.upgrade() { if ui.get_sheet_closing() { ui.set_sheet_on(false); ui.set_sheet_closing(false); } }
            });
        } else if !ui.get_sheet_closing() {
            ui.set_sheet_on(false);
            if st.sheet_rows.row_count() > 0 { st.sheet_rows.set_vec(vec![]); }
        }
        return;
    }
    ui.set_sheet_closing(false);
    ui.set_sheet_on(true);
    let v = gamesheet::view(m, &st.sheet);
    // jenis lembar berganti (mis. lembar game -> pemilih dexopt): panel dibuat baru supaya gulir dan animasi mulai dari awal
    let id = match &st.sheet { Sheet::Game { pkg, .. } => format!("g:{}", pkg), Sheet::Pick(p) => format!("p:{}", p.id), Sheet::None => String::new() };
    if id != st.sheet_id {
        if !st.sheet_id.is_empty() { ui.set_sheet_on(false); ui.set_sheet_on(true); }
        st.sheet_id = id;
        st.sheet_last.clear();
    }
    ui.set_sheet_title(v.title.as_str().into());
    ui.set_foot_a(v.foot_a.as_str().into());
    ui.set_foot_b(v.foot_b.as_str().into());
    ui.set_foot_go(v.foot_go.as_str().into());
    ui.set_go_busy(v.go_busy);
    ui.set_go_dim(v.go_dim);
    let same = v.rows.len() == st.sheet_last.len() && v.rows.iter().zip(st.sheet_last.iter()).all(|(a, b)| a.key == b.key && a.kind == b.kind);
    if same {
        for (i, (a, b)) in v.rows.iter().zip(st.sheet_last.iter()).enumerate() { if a != b { st.sheet_rows.set_row_data(i, to_srow(a)); } }
    } else {
        st.sheet_rows.set_vec(v.rows.iter().map(to_srow).collect::<Vec<_>>());
    }
    st.sheet_last = v.rows;
}

/// Tombol Back: tutup lembar bila terbuka; kalau tidak, minta Kotlin memindahkan app ke belakang.
fn handle_back(m: &mut Model, st: &Rc<RefCell<St>>) {
    if !m.back { return; }
    m.back = false;
    let mut s = st.borrow_mut();
    if s.sheet != Sheet::None { s.sheet = Sheet::None; m.cmd(&["snd", "close"]); } else { m.cmd(&["back"]); }
}

fn sheet_event(m: &Rc<RefCell<Model>>, ui: &slint::Weak<AppWindow>, st: &Rc<RefCell<St>>, key: &str, ev: Ev) {
    log::info!("lembar {} {:?}", key, ev);
    let mut mm = m.borrow_mut();
    {
        let mut s = st.borrow_mut();
        let mut sheet = std::mem::take(&mut s.sheet);
        let close = gamesheet::event(&mut mm, &mut sheet, key, ev);
        s.sheet = if close { Sheet::None } else { sheet };
    }
    if let Some(ui) = ui.upgrade() { sync(&mm, &ui, st); }
}

fn open_sheet(m: &Rc<RefCell<Model>>, ui: &slint::Weak<AppWindow>, st: &Rc<RefCell<St>>, f: impl FnOnce(&mut Model) -> Option<Sheet>) {
    let mut mm = m.borrow_mut();
    if let Some(sh) = f(&mut mm) {
        log::info!("buka lembar {:?}", match &sh { Sheet::Game { pkg, .. } => pkg.clone(), Sheet::Pick(p) => p.id.clone(), Sheet::None => String::new() });
        st.borrow_mut().sheet = sh;
        mm.cmd(&["snd", "open"]);
    }
    if let Some(ui) = ui.upgrade() { sync(&mm, &ui, st); }
}

/// Terapkan kejadian baris Setting ke model dan keadaan layar.
fn row_event(m: &Rc<RefCell<Model>>, ui: &slint::Weak<AppWindow>, st: &Rc<RefCell<St>>, key: &str, ev: Ev) {
    log::info!("baris {} {:?}", key, ev);
    let mut mm = m.borrow_mut();
    let out = settings::event(&mut mm, key, ev);
    {
        let mut s = st.borrow_mut();
        if let Some(g) = out.toggle_group {
            let k = format!("g:{}", g);
            let cur = s.last.iter().find(|r| r.key == k).map(|r| r.on).unwrap_or(false);
            s.open.insert(g, !cur);
        }
        match out.toggle_hist {
            Some(usize::MAX) => s.hist_open.clear(),
            Some(i) => { if !s.hist_open.remove(&i) { s.hist_open.insert(i); } }
            None => {}
        }
    }
    if out.open_picker_freeze { st.borrow_mut().sheet = gamesheet::open_freeze(); }
    if let Some(ui) = ui.upgrade() { sync(&mm, &ui, st); }
}

fn fmt_gb(mb: i32) -> String {
    format!("{:.1}", mb as f64 / 1024.0)
}

/// Salin keadaan model ke properti Slint (port logika teks `App::drawMode` / kartu game).
pub fn apply(m: &Model, ui: &AppWindow, icons: &HashMap<String, slint::Image>, games: &VecModel<GameRow>) {
    let su = m.str("mode") == "suhsin";
    let tab = ui.get_tab();
    // "system" ikut tema sistem: Kotlin mengirim pref.dark.sys (0/1) bersama pref.theme
    let dark = match m.str("pref.theme") {
        "dark" => true,
        "light" => false,
        _ => m.flag("pref.dark.sys", false),
    };
    ui.set_dark(dark);
    ui.global::<Th>().set_dark(dark);
    ui.set_suhsin(su);
    ui.set_beban(m.num("beban", 1).clamp(0, 3));
    ui.set_thermal_supported(m.cap("thermaloff", false));
    ui.set_thermal_on(m.flag("f.thermaloff", false));

    let names = [m.l("Mode", "Mode"), m.l("Game", "Game"), m.l("Setting", "Settings")];
    ui.set_tab_names(ModelRc::new(VecModel::from(names.iter().map(|s| SharedString::from(*s)).collect::<Vec<_>>())));
    ui.set_header_title(names[tab.clamp(0, 2) as usize].into());

    ui.set_hsin_sub(m.l("Beban diatur otomatis", "Load adjusts automatically").into());
    ui.set_suhsin_sub(m.l("Semua diatur manual", "Everything set by hand").into());
    ui.set_active_text(m.l("AKTIF", "ACTIVE").into());
    ui.set_standby_text(m.l("Siaga", "Standby").into());
    ui.set_load_text(m.l("Beban", "Load").into());
    ui.set_thermal_text(m.l("Matikan thermal", "Disable thermal").into());

    let last = m.str("lastgame.label");
    ui.set_t_resume(m.l("Lanjut", "Resume").into());
    ui.set_s_resume(if last.is_empty() { m.l("Belum ada game", "No game yet").to_string() } else { last.to_string() }.into());
    ui.set_t_rec(m.l("Rekaman FPS", "FPS records").into());
    ui.set_s_rec(match m.hist.first() {
        Some(h) => format!("{} FPS \u{b7} {}", h.avg, h.dur),
        None => m.l("Belum ada sesi", "No sessions yet").to_string(),
    }.into());
    ui.set_t_ram(m.l("Bersihkan RAM", "Clean RAM").into());
    let ram = m.num("ram.free", 0);
    ui.set_s_ram(if ram > 0 { format!("{} GB {}", fmt_gb(ram), m.l("bebas", "free")) } else { m.l("Tutup app latar", "Close background apps").to_string() }.into());
    ui.set_t_temp(m.l("Suhu", "Temperature").into());
    let t = m.num("temp", 0);
    ui.set_s_temp(if t > 0 { format!("{} \u{b0}C", t) } else { "--".to_string() }.into());
    ui.set_note(if su {
        m.l("Suhsin: kamu yang mengatur. Pilihan lanjutan ada di Setting > Suhsin dan di tiap game.", "Suhsin: you are in control. Advanced options are in Settings > Suhsin and in each game.")
    } else {
        m.l("Hsin menyesuaikan beban tiap game sendiri supaya FPS tetap stabil. Tidak perlu diatur.", "Hsin adjusts the load for each game by itself to keep FPS steady. Nothing to set.")
    }.into());

    ui.set_play_text(m.l("Main", "Play").into());
    ui.set_add_text(m.l("Tambah game", "Add game").into());
    ui.set_opt_text(m.l("Optimasi app", "Optimize apps").into());
    ui.set_anim(m.flag("pref.anim", true));
    ui.set_bg_move(m.flag("pref.anim", true));
    let rows: Vec<GameRow> = m
        .games
        .iter()
        .map(|g| GameRow {
            pkg: g.pkg.clone().into(),
            label: g.label.clone().into(),
            initial: g.label.chars().next().map(|c| c.to_uppercase().to_string()).unwrap_or_else(|| "?".into()).into(),
            suhsin: g.mode == "suhsin",
            info: if g.mode == "suhsin" {
                if g.fps >= 240 { format!("{}{} \u{b7} {}%", m.l("Batas ", "Limit "), m.l("bebas", "free"), g.res) } else { format!("{}{} FPS \u{b7} {}%", m.l("Batas ", "Limit "), g.fps, g.res) }
            } else { m.l("Otomatis, FPS stabil", "Auto, steady FPS").to_string() }.into(),
            icon: icons.get(&g.pkg).cloned().unwrap_or_default(),
            has_icon: icons.contains_key(&g.pkg),
        })
        .collect();
    // model dipertahankan: hanya kartu yang berubah yang diperbarui, supaya ketukan yang sedang berjalan tidak putus
    if games.row_count() == rows.len() && (0..rows.len()).all(|i| games.row_data(i).map(|g| g.pkg == rows[i].pkg).unwrap_or(false)) {
        for (i, r) in rows.into_iter().enumerate() {
            if games.row_data(i).map(|g| g.label != r.label || g.suhsin != r.suhsin || g.info != r.info || g.has_icon != r.has_icon).unwrap_or(true) { games.set_row_data(i, r); }
        }
    } else {
        games.set_vec(rows);
    }

    match &m.toast {
        Some((msg, bad)) => {
            ui.set_toast(msg.as_str().into());
            ui.set_toast_bad(*bad);
        }
        None => ui.set_toast("".into()),
    }
}

/// Ritual luncur (port `App::startLaunch`): tinta tumbuh dari titik ketuk, perintah dikirim di 0,3 dtk, selesai di 2,7 dtk.
/// Gerak digambar Slint (animasi properti, jam platform); Rust hanya mengatur kapan perintah keluar.
fn start_launch(m: &Rc<RefCell<Model>>, ui: &slint::Weak<AppWindow>, st: &Rc<RefCell<St>>, pkg: &str, x: f32, y: f32) {
    if st.borrow().launching { return; }
    let Some(ui_) = ui.upgrade() else { return };
    let (name, anim) = {
        let mm = m.borrow();
        (mm.game(pkg).map(|g| g.label.clone()).unwrap_or_else(|| pkg.to_string()), mm.flag("pref.anim", true))
    };
    if !anim {
        m.borrow_mut().cmd(&["game.launch", pkg]);
        return;
    }
    st.borrow_mut().launching = true;
    m.borrow_mut().cmd(&["snd", "launch"]);
    ui_.set_launch_name(name.as_str().into());
    ui_.set_launch_text(m.borrow().l("MENYIAPKAN", "PREPARING").into());
    ui_.set_launch_x(x);
    ui_.set_launch_y(y);
    ui_.set_launch_e(0.0);
    ui_.set_launch_on(true);
    let pkg = pkg.to_string();
    let (m2, w, st2) = (m.clone(), ui.clone(), st.clone());
    let mut sent = false;
    let mut splashed = false;
    let mut last_log = 0.0f32;
    run_anim(st, move |e| {
        let Some(ui) = w.upgrade() else { return false };
        if e >= 2.7 {
            st2.borrow_mut().launching = false;
            ui.set_launch_on(false);
            ui.set_launch_e(0.0);
            return false;
        }
        if !sent && e >= 0.3 {
            sent = true;
            log::info!("ritual: kirim game.launch {}", pkg);
            m2.borrow_mut().cmd(&["game.launch", &pkg]);
        }
        if !splashed && e >= 1.3 {
            splashed = true;
            if VISIBLE.load(std::sync::atomic::Ordering::Relaxed) { m2.borrow_mut().cmd(&["snd", "splash"]); }
        }
        if e - last_log >= 0.5 { last_log = e; log::info!("ritual e={:.2}", e); }
        ui.set_launch_e(e);
        true
    });
}


/// Simpan ikon tanpa menggambar ulang; true bila gambarnya jadi.
fn icon_store(st: &Rc<RefCell<St>>, pkg: &str, w: u32, h: u32, rgba: &[u8]) -> bool {
    if let Ok(mut v) = ICONS.lock() {
        v.retain(|e| e.0 != pkg);
        v.push((pkg.to_string(), w, h, rgba.to_vec()));
    }
    match make_image(w, h, rgba) {
        Some(img) => { st.borrow_mut().icons.insert(pkg.to_string(), img); true }
        None => false,
    }
}

/// Ikon asli game dari Kotlin (RGBA 8 bit). Disimpan untuk Activity berikutnya dan langsung ditampilkan.
fn icon_in(m: &Rc<RefCell<Model>>, ui: &slint::Weak<AppWindow>, st: &Rc<RefCell<St>>, pkg: &str, w: u32, h: u32, rgba: &[u8]) {
    if icon_store(st, pkg, w, h, rgba) {
        if let Some(ui) = ui.upgrade() { sync(&m.borrow(), &ui, st); }
    }
}

/// Satu gelombang ikon: simpan semua dulu, layar disinkronkan sekali saja (bukan sekali per ikon).
#[cfg_attr(not(target_os = "android"), allow(dead_code))]
fn icons_in(m: &Rc<RefCell<Model>>, ui: &slint::Weak<AppWindow>, st: &Rc<RefCell<St>>, list: Vec<(String, u32, u32, Vec<u8>)>) {
    let mut ada = false;
    for (p, w, h, d) in list {
        log::info!("ikon masuk: {} {}x{}", p, w, h);
        ada |= icon_store(st, &p, w, h, &d);
    }
    if ada {
        if let Some(ui) = ui.upgrade() { sync(&m.borrow(), &ui, st); }
    }
}

impl Shell {
    pub fn new() -> Result<Shell, slint::PlatformError> {
        let ui = AppWindow::new()?;
        let model = Rc::new(RefCell::new(Model::default()));
        let rows = Rc::new(VecModel::<SRow>::default());
        ui.set_srows(ModelRc::from(rows.clone()));
        let games_model = Rc::new(VecModel::<GameRow>::default());
        ui.set_games(ModelRc::from(games_model.clone()));
        let sheet_rows = Rc::new(VecModel::<SRow>::default());
        ui.set_sheet_rows(ModelRc::from(sheet_rows.clone()));
        let icons: HashMap<String, slint::Image> = ICONS.lock().map(|v| v.iter().filter_map(|(p, w, h, d)| make_image(*w, *h, d).map(|i| (p.clone(), i))).collect()).unwrap_or_default();
        let st = Rc::new(RefCell::new(St { sub: LAST_SUB.load(std::sync::atomic::Ordering::Relaxed) as usize, open: HashMap::new(), hist_open: HashSet::new(), last: vec![], rows, toast_seen: None, toast_age_ms: 0, games: games_model, sheet_id: String::new(), sheet: Sheet::None, sheet_last: vec![], sheet_rows, icons, launching: false, anims: vec![] }));
        {
            let (m, w, st) = (model.clone(), ui.as_weak(), st.clone());
            ui.on_mode_picked(move |mode| {
                let mut m = m.borrow_mut();
                log::info!("mode dipilih: {}", mode);
                m.set("mode", &mode);
                m.cmd(&["mode", &mode]);
                if let Some(ui) = w.upgrade() { sync(&m, &ui, &st); }
            });
        }
        {
            let (m, w, st) = (model.clone(), ui.as_weak(), st.clone());
            ui.on_thermal_toggled(move |on| {
                let mut m = m.borrow_mut();
                let v = if on { "1" } else { "0" };
                m.set("f.thermaloff", v);
                m.cmd(&["feat", "thermaloff", v]);
                if let Some(ui) = w.upgrade() { sync(&m, &ui, &st); }
            });
        }
        {
            let (m, w, st) = (model.clone(), ui.as_weak(), st.clone());
            ui.on_tab_clicked(move |i| {
                if let Some(ui) = w.upgrade() {
                    LAST_TAB.store(i, std::sync::atomic::Ordering::Relaxed);
                    log::info!("tab -> {}", i);
                    if ui.get_tab() != i { m.borrow_mut().cmd(&["snd", "tab"]); }
                    st.borrow_mut().sheet = Sheet::None;
                    let changed = ui.get_tab() != i;
                    ui.set_tab(i);
                    if changed { play(&st, &ui, Anim::Enter); }
                    sync(&m.borrow(), &ui, &st);
                }
            });
        }
        {
            let (m, w, st) = (model.clone(), ui.as_weak(), st.clone());
            ui.on_tile_clicked(move |i| {
                if i == 0 {
                    let pkg = m.borrow().str("lastgame.pkg").to_string();
                    if !pkg.is_empty() && m.borrow().game(&pkg).is_some() {
                        if let Some(ui) = w.upgrade() {
                            let sz = ui.window().size();
                            let sf = ui.window().scale_factor();
                            start_launch(&m, &w, &st, &pkg, sz.width as f32 / sf / 2.0, sz.height as f32 / sf / 2.0);
                        }
                        return;
                    }
                }
                let mut m = m.borrow_mut();
                match i {
                    0 => {
                        m.toast = Some((m.l("Belum ada game terakhir", "No last game yet").to_string(), true));
                    }
                    2 => m.cmd(&["act", "ram"]),
                    _ => {
                        // Rekaman -> sub-tab Rekaman (2), Suhu -> Alat (3), sama seperti UI C++
                        let sub = if i == 1 { 2 } else { 3 };
                        LAST_TAB.store(2, std::sync::atomic::Ordering::Relaxed);
                        LAST_SUB.store(sub, std::sync::atomic::Ordering::Relaxed);
                        st.borrow_mut().sub = sub as usize;
                        if let Some(ui) = w.upgrade() { ui.set_tab(2); }
                    }
                }
                if let Some(ui) = w.upgrade() { sync(&m, &ui, &st); }
            });
        }
        {
            let (m, w, st) = (model.clone(), ui.as_weak(), st.clone());
            ui.on_game_launch(move |pkg, x, y| {
                log::info!("luncurkan game: {}", pkg);
                start_launch(&m, &w, &st, pkg.as_str(), x, y);
            });
        }
        {
            let (m, w, st) = (model.clone(), ui.as_weak(), st.clone());
            ui.on_game_open(move |pkg| open_sheet(&m, &w, &st, |_| Some(Sheet::Game { pkg: pkg.to_string(), confirm: false })));
        }
        {
            let (m, w, st) = (model.clone(), ui.as_weak(), st.clone());
            ui.on_game_add(move || open_sheet(&m, &w, &st, |m| Some(gamesheet::open_add(m))));
        }
        {
            let (m, w, st) = (model.clone(), ui.as_weak(), st.clone());
            ui.on_game_opt(move || open_sheet(&m, &w, &st, gamesheet::open_dex_all));
        }
        {
            let (m, w, st) = (model.clone(), ui.as_weak(), st.clone());
            ui.on_sheet_switch(move |k, v| { m.borrow_mut().cmd(&["snd", if v { "on" } else { "off" }]); sheet_event(&m, &w, &st, k.as_str(), Ev::Switch(v)) });
        }
        {
            let (m, w, st) = (model.clone(), ui.as_weak(), st.clone());
            ui.on_sheet_chip(move |k, i| sheet_event(&m, &w, &st, k.as_str(), Ev::Chip(i.max(0) as usize)));
        }
        {
            let (m, w, st) = (model.clone(), ui.as_weak(), st.clone());
            ui.on_sheet_slide(move |k, v| sheet_event(&m, &w, &st, k.as_str(), Ev::Slider(v)));
        }
        {
            let (m, w, st) = (model.clone(), ui.as_weak(), st.clone());
            ui.on_sheet_click(move |k, which| sheet_event(&m, &w, &st, k.as_str(), Ev::Click(which.clamp(0, 2) as u8)));
        }
        {
            let (m, w, st) = (model.clone(), ui.as_weak(), st.clone());
            ui.on_sheet_foot(move |k| sheet_event(&m, &w, &st, k.as_str(), Ev::Click(1)));
        }
        {
            let (m, w, st) = (model.clone(), ui.as_weak(), st.clone());
            ui.on_sheet_close(move || { m.borrow_mut().cmd(&["snd", "close"]); sheet_event(&m, &w, &st, "close", Ev::Click(1)) });
        }
        {
            let (m, w, st) = (model.clone(), ui.as_weak(), st.clone());
            ui.on_sub_picked(move |i| {
                LAST_SUB.store(i, std::sync::atomic::Ordering::Relaxed);
                st.borrow_mut().sub = i.max(0) as usize;
                st.borrow_mut().hist_open.clear();
                log::info!("sub-tab -> {}", i);
                m.borrow_mut().cmd(&["snd", "tab"]);
                if let Some(ui) = w.upgrade() { sync(&m.borrow(), &ui, &st); }
            });
        }
        {
            let (m, w, st) = (model.clone(), ui.as_weak(), st.clone());
            ui.on_ev_switch(move |k, v| { m.borrow_mut().cmd(&["snd", if v { "on" } else { "off" }]); row_event(&m, &w, &st, k.as_str(), Ev::Switch(v)) });
        }
        {
            let (m, w, st) = (model.clone(), ui.as_weak(), st.clone());
            ui.on_ev_chip(move |k, i| { m.borrow_mut().cmd(&["snd", "tap"]); row_event(&m, &w, &st, k.as_str(), Ev::Chip(i.max(0) as usize)) });
        }
        {
            let (m, w, st) = (model.clone(), ui.as_weak(), st.clone());
            ui.on_ev_slide(move |k, v| row_event(&m, &w, &st, k.as_str(), Ev::Slider(v)));
        }
        {
            let (m, w, st) = (model.clone(), ui.as_weak(), st.clone());
            ui.on_ev_click(move |k, which| { m.borrow_mut().cmd(&["snd", "tap"]); row_event(&m, &w, &st, k.as_str(), Ev::Click(which.clamp(0, 2) as u8)) });
        }
        {
            let (m, w, st) = (model.clone(), ui.as_weak(), st.clone());
            ui.on_ev_suggest(move |k| row_event(&m, &w, &st, k.as_str(), Ev::Suggest));
        }
        // toast hilang sendiri: 2,5 dtk (hijau) atau 4 dtk (merah), dihitung sejak pesan baru muncul
        let toast_timer = Rc::new(slint::Timer::default());
        {
            let (m, w, st) = (model.clone(), ui.as_weak(), st.clone());
            toast_timer.start(slint::TimerMode::Repeated, std::time::Duration::from_millis(250), move || {
                let mut mm = m.borrow_mut();
                let cur = mm.toast.clone();
                let expired = {
                    let mut s = st.borrow_mut();
                    if s.toast_seen != cur { s.toast_seen = cur.clone(); s.toast_age_ms = 0; }
                    match &cur {
                        Some((_, bad)) => { s.toast_age_ms += 250; s.toast_age_ms >= if *bad { 4000 } else { 2500 } }
                        None => false,
                    }
                };
                if expired {
                    mm.toast = None;
                    st.borrow_mut().toast_seen = None;
                    if let Some(ui) = w.upgrade() { sync(&mm, &ui, &st); }
                }
            });
        }
        if !INTRO_DONE.swap(true, std::sync::atomic::Ordering::Relaxed) && !HIDE_INTRO.load(std::sync::atomic::Ordering::Relaxed) {
            ui.set_intro_e(0.0);
            ui.set_intro_on(true);
            let w = ui.as_weak();
            let st2 = st.clone();
            run_anim(&st, move |e| {
                let Some(ui) = w.upgrade() else { return false };
                if !ui.get_intro_on() { return false; }
                if e >= 2.3 {
                    ui.set_intro_on(false);
                    if ui.get_perm_on() { play(&st2, &ui, Anim::Perm); }
                    return false;
                }
                ui.set_intro_e(e);
                true
            });
        }
        {
            let (w, st) = (ui.as_weak(), st.clone());
            ui.on_intro_skip(move || {
                if let Some(ui) = w.upgrade() {
                    ui.set_intro_on(false);
                    if ui.get_perm_on() { play(&st, &ui, Anim::Perm); }
                }
            });
        }
        {
            let m = model.clone();
            ui.on_perm_grant(move |i| {
                let key = PERM_KEYS[(i.max(0) as usize).min(3)];
                m.borrow_mut().cmd(&["perm", key]);
            });
        }
        {
            let (m, w, st) = (model.clone(), ui.as_weak(), st.clone());
            ui.on_perm_close(move || {
                let mut mm = m.borrow_mut();
                mm.cmd(&["perm", "done"]);
                mm.set("perm.show", "0");
                if let Some(ui) = w.upgrade() { sync(&mm, &ui, &st); play(&st, &ui, Anim::Enter); }
            });
        }
        ui.set_tab(LAST_TAB.load(std::sync::atomic::Ordering::Relaxed));
        ui.set_slide(ui.get_tab() as f32);
        sync(&model.borrow(), &ui, &st);
        TICKS.with(|t| t.borrow_mut().push(toast_timer));
        Ok(Shell { ui, model, st })
    }

    /// Terima teks status dari Kotlin dan segarkan tampilan.
    pub fn push(&self, text: &str) {
        let mut m = self.model.borrow_mut();
        m.push(text);
        handle_back(&mut m, &self.st);
        sync(&m, &self.ui, &self.st);
    }

    pub fn set_icon(&self, pkg: &str, w: u32, h: u32, rgba: &[u8]) {
        icon_in(&self.model, &self.ui.as_weak(), &self.st, pkg, w, h, rgba);
    }

    pub fn take_cmds(&self) -> Vec<String> {
        self.model.borrow_mut().take_cmds()
    }
}

/// Jalur Android: Activity (turunan NativeActivity) memuat pustaka ini; Kotlin memanggil `SlintBridge.push/pollCmds`
/// lewat JNI (dua antrean bermutex), UI Slint mengurasnya dari thread UI tiap 50 ms. Mesin lama (C++) tidak disentuh.
#[cfg(target_os = "android")]
mod android {
    use super::*;
    use jni::objects::{JClass, JString};
    use jni::sys::jstring;
    use jni::JNIEnv;
    use std::sync::Mutex;

    static INBOX: Mutex<Vec<String>> = Mutex::new(Vec::new());
    static ICON_INBOX: Mutex<Vec<(String, u32, u32, Vec<u8>)>> = Mutex::new(Vec::new());
    static OUTBOX: Mutex<Vec<String>> = Mutex::new(Vec::new());

    #[unsafe(no_mangle)]
    pub extern "system" fn Java_com_hsin_SlintBridge_push(mut env: JNIEnv, _c: JClass, text: JString) {
        if let Ok(s) = env.get_string(&text) {
            if let Ok(mut q) = INBOX.lock() {
                q.push(s.into());
            }
        }
    }

    /// Ikon game: RGBA 8 bit, w x h. Disimpan di antrean ikon dan dimuat UI pada ketukan timer berikutnya.
    #[unsafe(no_mangle)]
    pub extern "system" fn Java_com_hsin_SlintBridge_pushIcon(mut env: JNIEnv, _c: JClass, pkg: JString, w: jni::sys::jint, h: jni::sys::jint, data: jni::objects::JByteArray) {
        let Ok(p) = env.get_string(&pkg) else { return };
        let Ok(bytes) = env.convert_byte_array(&data) else { return };
        if let Ok(mut q) = ICON_INBOX.lock() { q.push((String::from(p), w.max(0) as u32, h.max(0) as u32, bytes)); }
    }

    /// Perintah yang menunggu Kotlin, satu per baris ("\n" memisahkan perintah; argumen dipisah tab). Kosong = tidak ada.
    #[unsafe(no_mangle)]
    pub extern "system" fn Java_com_hsin_SlintBridge_pollCmds(env: JNIEnv, _c: JClass) -> jstring {
        let out = OUTBOX.lock().map(|mut q| std::mem::take(&mut *q)).unwrap_or_default();
        env.new_string(out.join("\n")).map(|s| s.into_raw()).unwrap_or(std::ptr::null_mut())
    }

    #[unsafe(no_mangle)]
    pub extern "system" fn Java_com_hsin_SlintBridge_setVisible(_env: JNIEnv, _c: JClass, v: jni::sys::jboolean) {
        let v = v != 0;
        // timer hanya boleh disentuh di thread UI
        if let Err(e) = slint::invoke_from_event_loop(move || super::set_visible(v)) { log::warn!("setVisible: {}", e); }
    }

    #[unsafe(no_mangle)]
    fn android_main(app: slint::android::AndroidApp) {
        android_logger::init_once(android_logger::Config::default().with_max_level(log::LevelFilter::Info).with_tag("HSINUI"));
        std::panic::set_hook(Box::new(|info| log::error!("panic: {}", info)));
        log::info!("android_main mulai (hsin_ui {})", env!("CARGO_PKG_VERSION"));
        slint::android::init(app).expect("slint init gagal");
        let shell = Shell::new().expect("Shell::new gagal");
        log::info!("Shell siap, tab awal {}", LAST_TAB.load(std::sync::atomic::Ordering::Relaxed));
        let timer = Rc::new(slint::Timer::default());
        TICKS.with(|t| t.borrow_mut().push(timer.clone()));
        {
            let m = shell.model.clone();
            let st = shell.st.clone();
            let w = shell.ui.as_weak();
            // Ukur kelancaran: selisih antar ketukan timer 50 ms. Ketukan yang telat berarti thread UI tersendat
            // (render atau kerja lain menahan). Dicatat ke HSINUI tiap 5 dtk: jumlah, terlama, dan yang telat > 100 ms.
            let mut last = std::time::Instant::now();
            let mut win_start = last;
            let (mut n, mut worst, mut stalls) = (0u32, 0u128, 0u32);
            timer.start(slint::TimerMode::Repeated, std::time::Duration::from_millis(50), move || {
                let now = std::time::Instant::now();
                // Skala sama dengan UI C++ (app.cpp): tinggi logis 360, lebar minimal 640. Tanpa ini Slint memakai
                // kepadatan layar (1,75) sehingga isi ~14% lebih besar dan terpotong di HP landscape.
                if let Some(ui) = w.upgrade() {
                    let sz = ui.window().size();
                    if sz.width > 0 && sz.height > 0 {
                        let (pw, ph) = (sz.width as f32, sz.height as f32);
                        let mut sc = ph / 360.0;
                        if pw / sc < 640.0 { sc = pw / 640.0; }
                        if (ui.window().scale_factor() - sc).abs() > 0.005 {
                            log::info!("skala {:.3} -> {:.3}", ui.window().scale_factor(), sc);
                            ui.window().dispatch_event(slint::platform::WindowEvent::ScaleFactorChanged { scale_factor: sc });
                        }
                    }
                }
                if let Some(ui) = w.upgrade() { if ui.get_bg_move() { ui.set_bg_t((now_ms() % 3_600_000) as f32 / 1000.0); } }
                let dt = now.duration_since(last).as_millis();
                last = now;
                n += 1; worst = worst.max(dt); if dt > 100 { stalls += 1; }
                if now.duration_since(win_start).as_secs() >= 5 {
                    log::info!("jitter UI: {} ketukan, terlama {} ms, telat>100ms {}x", n, worst, stalls);
                    n = 0; worst = 0; stalls = 0; win_start = now;
                }
                let batch: Vec<String> = INBOX.lock().map(|mut q| std::mem::take(&mut *q)).unwrap_or_default();
                if !batch.is_empty() {
                    log::debug!("status masuk: {} paket", batch.len());
                    let mut mm = m.borrow_mut();
                    for t in &batch {
                        mm.push(t);
                    }
                    handle_back(&mut mm, &st);
                    if let Some(ui) = w.upgrade() {
                        sync(&mm, &ui, &st);
                    }
                }
                let icons: Vec<_> = ICON_INBOX.lock().map(|mut q| std::mem::take(&mut *q)).unwrap_or_default();
                icons_in(&m, &w, &st, icons);
                let cmds = m.borrow_mut().take_cmds();
                if !cmds.is_empty() {
                    for c in &cmds {
                        log::info!("perintah -> Kotlin: {}", c.replace('\t', " "));
                    }
                    if let Ok(mut q) = OUTBOX.lock() {
                        q.extend(cmds);
                    }
                }
            });
        }
        shell.ui.run().expect("run gagal");
    }
}
