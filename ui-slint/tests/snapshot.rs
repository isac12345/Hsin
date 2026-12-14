//! Screenshot layar di host (perender perangkat lunak) + uji perilaku. Gambar ditulis ke $HSIN_SNAP_DIR (bawaan target/snap).
//! Satu fungsi uji saja: platform Slint hanya boleh dipasang sekali per proses.
use hsin_ui::*;
use slint::platform::software_renderer::{MinimalSoftwareWindow, RepaintBufferType};
use slint::platform::{Platform, WindowAdapter};
use slint::{ComponentHandle, PhysicalSize, Rgb8Pixel, SharedPixelBuffer};
use std::path::PathBuf;
use std::rc::Rc;

thread_local! { static NOW: std::cell::Cell<u64> = const { std::cell::Cell::new(0) }; }
fn advance(ms: u64) { NOW.with(|n| n.set(n.get() + ms)); }
struct P(Rc<MinimalSoftwareWindow>);
impl Platform for P {
    fn duration_since_start(&self) -> std::time::Duration { std::time::Duration::from_millis(NOW.with(|n| n.get())) }
    fn create_window_adapter(&self) -> Result<Rc<dyn WindowAdapter>, slint::PlatformError> {
        Ok(self.0.clone())
    }
}

fn shot(win: &Rc<MinimalSoftwareWindow>, w: u32, h: u32, name: &str) -> SharedPixelBuffer<Rgb8Pixel> {
    // animasi masuk (<= 520 ms) selesai dulu supaya gambar mewakili keadaan akhir
    slint::platform::update_timers_and_animations();
    advance(700);
    slint::platform::update_timers_and_animations();
    let mut buf = SharedPixelBuffer::<Rgb8Pixel>::new(w, h);
    win.draw_if_needed(|r| {
        r.render(buf.make_mut_slice(), w as usize);
    });
    let dir = PathBuf::from(std::env::var("HSIN_SNAP_DIR").unwrap_or_else(|_| "target/snap".into()));
    std::fs::create_dir_all(&dir).unwrap();
    let f = std::fs::File::create(dir.join(format!("{}.png", name))).unwrap();
    let mut enc = png::Encoder::new(f, w, h);
    enc.set_color(png::ColorType::Rgb);
    enc.set_depth(png::BitDepth::Eight);
    enc.write_header().unwrap().write_image_data(buf.as_bytes()).unwrap();
    buf
}

fn nonblank(b: &SharedPixelBuffer<Rgb8Pixel>) -> usize {
    let px = b.as_slice();
    let first = px[0];
    px.iter().filter(|p| **p != first).count()
}

const STATE: &str = "set lang ID\nset mode hsin\nset beban 2\nset fps 58\nset temp 41\nset ram.free 2310\nset lastgame.pkg com.a.b\nset lastgame.label Monster Hunter Generations Ultimate\nset cap.thermaloff 1\n\
games.clear\ngame com.a.b|Monster Hunter Generations Ultimate|suhsin|60|70|90|default|0|30,60\ngame com.c.d|Honkai Star Rail|hsin|45|100|100|default|0|\ngame com.e.f|Genshin Impact|hsin|240|85|100|default|0|\n\
hist.clear\nhist Game A|58|41|12 mnt|3|44|720|1765600000||0|91|88|1\n";

#[test]
fn layar_dan_perilaku() {
    let win = MinimalSoftwareWindow::new(RepaintBufferType::NewBuffer);
    slint::platform::set_platform(Box::new(P(win.clone()))).unwrap();
    let (w, h) = (800u32, 360u32);
    win.set_size(PhysicalSize::new(w, h));
    let sh = Shell::new().unwrap();
    sh.ui.show().unwrap();
    sh.push(STATE);

    // 1. Mode (Hsin aktif)
    let b = shot(&win, w, h, "mode_hsin");
    assert!(nonblank(&b) > 5000, "layar Mode kosong");
    assert_eq!(sh.ui.get_s_ram().as_str(), "2.3 GB bebas");
    assert_eq!(sh.ui.get_s_temp().as_str(), "41 \u{b0}C");
    assert_eq!(sh.ui.get_s_resume().as_str(), "Monster Hunter Generations Ultimate");
    assert_eq!(sh.ui.get_s_rec().as_str(), "58 FPS \u{b7} 12 mnt");

    // 2. pilih Suhsin: perintah keluar + status berubah
    sh.ui.invoke_mode_picked("suhsin".into());
    assert!(sh.ui.get_suhsin());
    assert_eq!(sh.take_cmds(), vec!["mode\tsuhsin".to_string()]);
    shot(&win, w, h, "mode_suhsin");

    // 3. saklar thermal (didukung) -> perintah feat
    sh.ui.invoke_thermal_toggled(true);
    assert_eq!(sh.take_cmds(), vec!["feat\tthermaloff\t1".to_string()]);
    assert!(sh.ui.get_thermal_on());
    shot(&win, w, h, "mode_suhsin_thermal");

    // 4. tile Lanjut -> game.launch untuk game terakhir; tile RAM -> act ram
    sh.ui.invoke_tile_clicked(0);
    sh.ui.invoke_tile_clicked(2);
    assert_eq!(sh.take_cmds(), vec!["game.launch\tcom.a.b".to_string(), "act\tram".to_string()]);

    // 5. tab Game: daftar kartu
    sh.ui.invoke_tab_clicked(1);
    assert_eq!(sh.ui.get_header_title().as_str(), "Game");
    let b = shot(&win, w, h, "game");
    assert!(nonblank(&b) > 5000);
    sh.ui.invoke_game_launch("com.c.d".into());
    assert_eq!(sh.take_cmds(), vec!["game.launch\tcom.c.d".to_string()]);

    // 6. English + tema gelap + toast
    sh.ui.invoke_tab_clicked(0);
    sh.push("set lang EN\nset pref.theme dark\nset mode hsin\ntoast Saved\n");
    assert_eq!(sh.ui.get_header_title().as_str(), "Mode");
    assert_eq!(sh.ui.get_t_resume().as_str(), "Resume");
    assert!(sh.ui.get_dark());
    shot(&win, w, h, "mode_dark_en_toast");

    // 7. toast gagal dan belum ada game terakhir
    sh.push("games.clear\nset lastgame.pkg \nset lastgame.label \ntoastbad Failed\n");
    sh.ui.invoke_tile_clicked(0);
    assert!(sh.take_cmds().is_empty());
    assert!(sh.ui.get_toast_bad());

    // 8. potret kecil / layar sempit tidak meledak
    win.set_size(PhysicalSize::new(640, 300));
    shot(&win, 640, 300, "mode_small");

    // 9. halaman aktif bertahan saat Shell dibuat ulang (Activity dibuat ulang di proses yang sama)
    sh.ui.invoke_tab_clicked(1);
    let sh2 = Shell::new().unwrap();
    assert_eq!(sh2.ui.get_tab(), 1);
    sh2.ui.invoke_tab_clicked(0);
}
