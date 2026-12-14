//! HSIN UI (Slint). Berbicara dengan backend Kotlin lewat bus teks yang sama dengan UI C++ (`hsin_core::uibus`),
//! jadi `UiBackend.kt` tidak berubah: Kotlin mendorong status, UI mengembalikan perintah bertab.

use hsin_core::uibus::Model;
use slint::{ComponentHandle, ModelRc, SharedString, VecModel};
use std::cell::RefCell;
use std::rc::Rc;

slint::include_modules!();

/// Tab terakhir yang dibuka. Hidup sepanjang proses, jadi Activity yang dibuat ulang kembali ke halaman yang sama.
static LAST_TAB: std::sync::atomic::AtomicI32 = std::sync::atomic::AtomicI32::new(0);

pub struct Shell {
    pub ui: AppWindow,
    pub model: Rc<RefCell<Model>>,
}

fn fmt_gb(mb: i32) -> String {
    format!("{:.1}", mb as f64 / 1024.0)
}

/// Salin keadaan model ke properti Slint (port logika teks `App::drawMode` / kartu game).
pub fn apply(m: &Model, ui: &AppWindow) {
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

    ui.set_games_empty(m.l("Belum ada game. Tambahkan lewat UI lama (Game > Tambah).", "No games yet. Add them from the old UI (Game > Add).").into());
    let rows: Vec<GameRow> = m
        .games
        .iter()
        .map(|g| GameRow {
            pkg: g.pkg.clone().into(),
            label: g.label.clone().into(),
            initial: g.label.chars().next().map(|c| c.to_uppercase().to_string()).unwrap_or_else(|| "?".into()).into(),
            suhsin: g.mode == "suhsin",
            info: if g.fps >= 240 { format!("{} \u{b7} {}%", m.l("bebas", "free"), g.res) } else { format!("{} FPS \u{b7} {}%", g.fps, g.res) }.into(),
        })
        .collect();
    ui.set_games(ModelRc::new(VecModel::from(rows)));

    match &m.toast {
        Some((msg, bad)) => {
            ui.set_toast(msg.as_str().into());
            ui.set_toast_bad(*bad);
        }
        None => ui.set_toast("".into()),
    }
}

impl Shell {
    pub fn new() -> Result<Shell, slint::PlatformError> {
        let ui = AppWindow::new()?;
        let model = Rc::new(RefCell::new(Model::default()));
        {
            let (m, w) = (model.clone(), ui.as_weak());
            ui.on_mode_picked(move |mode| {
                let mut m = m.borrow_mut();
                log::info!("mode dipilih: {}", mode);
                m.set("mode", &mode);
                m.cmd(&["mode", &mode]);
                if let Some(ui) = w.upgrade() { apply(&m, &ui); }
            });
        }
        {
            let (m, w) = (model.clone(), ui.as_weak());
            ui.on_thermal_toggled(move |on| {
                let mut m = m.borrow_mut();
                let v = if on { "1" } else { "0" };
                m.set("f.thermaloff", v);
                m.cmd(&["feat", "thermaloff", v]);
                if let Some(ui) = w.upgrade() { apply(&m, &ui); }
            });
        }
        {
            let (m, w) = (model.clone(), ui.as_weak());
            ui.on_tab_clicked(move |i| {
                if let Some(ui) = w.upgrade() {
                    LAST_TAB.store(i, std::sync::atomic::Ordering::Relaxed);
                    log::info!("tab -> {}", i);
                    ui.set_tab(i);
                    apply(&m.borrow(), &ui);
                }
            });
        }
        {
            let (m, w) = (model.clone(), ui.as_weak());
            ui.on_tile_clicked(move |i| {
                let mut m = m.borrow_mut();
                match i {
                    0 => {
                        let pkg = m.str("lastgame.pkg").to_string();
                        if !pkg.is_empty() && m.game(&pkg).is_some() {
                            m.cmd(&["game.launch", &pkg]);
                        } else {
                            m.toast = Some((m.l("Belum ada game terakhir", "No last game yet").to_string(), true));
                        }
                    }
                    2 => m.cmd(&["act", "ram"]),
                    _ => {
                        if let Some(ui) = w.upgrade() { ui.set_tab(2); }
                    }
                }
                if let Some(ui) = w.upgrade() { apply(&m, &ui); }
            });
        }
        {
            let m = model.clone();
            ui.on_game_launch(move |pkg| {
                log::info!("luncurkan game: {}", pkg);
                m.borrow_mut().cmd(&["game.launch", pkg.as_str()]);
            });
        }
        ui.set_tab(LAST_TAB.load(std::sync::atomic::Ordering::Relaxed));
        apply(&model.borrow(), &ui);
        Ok(Shell { ui, model })
    }

    /// Terima teks status dari Kotlin dan segarkan tampilan.
    pub fn push(&self, text: &str) {
        let mut m = self.model.borrow_mut();
        m.push(text);
        apply(&m, &self.ui);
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
    static OUTBOX: Mutex<Vec<String>> = Mutex::new(Vec::new());

    #[unsafe(no_mangle)]
    pub extern "system" fn Java_com_hsin_SlintBridge_push(mut env: JNIEnv, _c: JClass, text: JString) {
        if let Ok(s) = env.get_string(&text) {
            if let Ok(mut q) = INBOX.lock() {
                q.push(s.into());
            }
        }
    }

    /// Perintah yang menunggu Kotlin, satu per baris ("\n" memisahkan perintah; argumen dipisah tab). Kosong = tidak ada.
    #[unsafe(no_mangle)]
    pub extern "system" fn Java_com_hsin_SlintBridge_pollCmds(env: JNIEnv, _c: JClass) -> jstring {
        let out = OUTBOX.lock().map(|mut q| std::mem::take(&mut *q)).unwrap_or_default();
        env.new_string(out.join("\n")).map(|s| s.into_raw()).unwrap_or(std::ptr::null_mut())
    }

    #[unsafe(no_mangle)]
    fn android_main(app: slint::android::AndroidApp) {
        android_logger::init_once(android_logger::Config::default().with_max_level(log::LevelFilter::Info).with_tag("HSINUI"));
        std::panic::set_hook(Box::new(|info| log::error!("panic: {}", info)));
        log::info!("android_main mulai (hsin_ui {})", env!("CARGO_PKG_VERSION"));
        slint::android::init(app).expect("slint init gagal");
        let shell = Shell::new().expect("Shell::new gagal");
        log::info!("Shell siap, tab awal {}", LAST_TAB.load(std::sync::atomic::Ordering::Relaxed));
        let timer = slint::Timer::default();
        {
            let m = shell.model.clone();
            let w = shell.ui.as_weak();
            timer.start(slint::TimerMode::Repeated, std::time::Duration::from_millis(50), move || {
                let batch: Vec<String> = INBOX.lock().map(|mut q| std::mem::take(&mut *q)).unwrap_or_default();
                if !batch.is_empty() {
                    log::debug!("status masuk: {} paket", batch.len());
                    let mut mm = m.borrow_mut();
                    for t in &batch {
                        mm.push(t);
                    }
                    if let Some(ui) = w.upgrade() {
                        apply(&mm, &ui);
                    }
                }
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
