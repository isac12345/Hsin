//! Screenshot layar di host (perender perangkat lunak) + uji perilaku. Gambar ditulis ke $HSIN_SNAP_DIR (bawaan target/snap).
//! Satu fungsi uji saja: platform Slint hanya boleh dipasang sekali per proses.
use hsin_ui::*;
use slint::platform::software_renderer::{MinimalSoftwareWindow, RepaintBufferType};
use slint::platform::{Platform, WindowAdapter};
use slint::{ComponentHandle, Model as _, PhysicalSize, Rgb8Pixel, SharedPixelBuffer};
use std::path::PathBuf;
use std::rc::Rc;

thread_local! { static NOW: std::cell::Cell<u64> = const { std::cell::Cell::new(0) }; }
fn advance(ms: u64) { NOW.with(|n| n.set(n.get() + ms)); hsin_ui::set_test_clock(NOW.with(|n| n.get())); }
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

/// Seperti `shot` tetapi tanpa memajukan waktu (untuk animasi yang sedang berjalan).
fn shot_now(win: &Rc<MinimalSoftwareWindow>, w: u32, h: u32, name: &str) {
    let mut buf = SharedPixelBuffer::<Rgb8Pixel>::new(w, h);
    win.draw_if_needed(|r| { r.render(buf.make_mut_slice(), w as usize); });
    let dir = PathBuf::from(std::env::var("HSIN_SNAP_DIR").unwrap_or_else(|_| "target/snap".into()));
    std::fs::create_dir_all(&dir).unwrap();
    let f = std::fs::File::create(dir.join(format!("{}.png", name))).unwrap();
    let mut enc = png::Encoder::new(f, w, h);
    enc.set_color(png::ColorType::Rgb);
    enc.set_depth(png::BitDepth::Eight);
    enc.write_header().unwrap().write_image_data(buf.as_bytes()).unwrap();
}

fn nonblank(b: &SharedPixelBuffer<Rgb8Pixel>) -> usize {
    let px = b.as_slice();
    let first = px[0];
    px.iter().filter(|p| **p != first).count()
}

const STATE: &str = "set lang ID\nset mode hsin\nset beban 2\nset fps 58\nset temp 41\nset ram.free 2310\nset lastgame.pkg com.a.b\nset lastgame.label Monster Hunter Generations Ultimate\nset cap.thermaloff 1\n\
games.clear\ngame com.a.b|Monster Hunter Generations Ultimate|suhsin|60|70|90|default|0|30,60\ngame com.c.d|Honkai Star Rail|hsin|45|100|100|default|0|\ngame com.e.f|Genshin Impact|hsin|240|85|100|default|0|\n\
hist.clear\nhist Game A|58|41|12 mnt|3|44|720|1765600000||0|91|88|1\n";

/// Perintah tanpa bunyi (`snd`), supaya pemeriksaan perilaku tidak bergantung pada efek suara.
/// Lembar menutup dengan animasi 210 ms: tanda `closing` dulu, lalu dilepas setelah jam maju.
fn gone(sh: &Shell) {
    if sh.ui.get_sheet_on() { assert!(sh.ui.get_sheet_closing()); advance(300); slint::platform::update_timers_and_animations(); }
    assert!(!sh.ui.get_sheet_on() && !sh.ui.get_sheet_closing());
}
fn quiet(sh: &Shell) -> Vec<String> { sh.take_cmds().into_iter().filter(|c| !c.starts_with("snd\t")).collect() }

/// Jarak bulatan ke tepi saklar menyala (kiri, kanan, atas, bawah). Saklar = blok terang; bulatan = pulau gelap di dalamnya.
fn knob_gaps(buf: &SharedPixelBuffer<Rgb8Pixel>, width: u32, xs: std::ops::Range<usize>, ys: std::ops::Range<usize>) -> (usize, usize, usize, usize) {
    let px = buf.as_slice();
    let lum = |x: usize, y: usize| { let p = px[y * width as usize + x]; (p.r as u32 + p.g as u32 + p.b as u32) / 3 };
    let pts: Vec<(usize, usize)> = ys.clone().flat_map(|y| xs.clone().map(move |x| (x, y))).filter(|&(x, y)| lum(x, y) > 170).collect();
    let (x0, x1) = (pts.iter().map(|p| p.0).min().unwrap(), pts.iter().map(|p| p.0).max().unwrap());
    let (y0, y1) = (pts.iter().map(|p| p.1).min().unwrap(), pts.iter().map(|p| p.1).max().unwrap());
    let dark = |x: usize, y: usize| lum(x, y) < 128;
    // gelap yang tersambung ke tepi kotak = latar di sudut bulat, bukan bulatan
    let mut outside = std::collections::HashSet::new();
    let mut stack: Vec<(usize, usize)> = (x0..=x1).flat_map(|x| [(x, y0), (x, y1)]).chain((y0..=y1).flat_map(|y| [(x0, y), (x1, y)])).collect();
    while let Some((x, y)) = stack.pop() {
        if x < x0 || x > x1 || y < y0 || y > y1 || !dark(x, y) || !outside.insert((x, y)) { continue; }
        stack.extend([(x + 1, y), (x.wrapping_sub(1), y), (x, y + 1), (x, y.wrapping_sub(1))]);
    }
    let knob: Vec<(usize, usize)> = (y0..=y1).flat_map(|y| (x0..=x1).map(move |x| (x, y))).filter(|&(x, y)| dark(x, y) && !outside.contains(&(x, y))).collect();
    let (a, b) = (knob.iter().map(|p| p.0).min().unwrap(), knob.iter().map(|p| p.0).max().unwrap());
    let (c, d) = (knob.iter().map(|p| p.1).min().unwrap(), knob.iter().map(|p| p.1).max().unwrap());
    (a - x0, x1 - b, c - y0, y1 - d)
}

#[test]
fn layar_dan_perilaku() {
    let win = MinimalSoftwareWindow::new(RepaintBufferType::NewBuffer);
    slint::platform::set_platform(Box::new(P(win.clone()))).unwrap();
    let (w, h) = (800u32, 360u32);
    win.set_size(PhysicalSize::new(w, h));
    // intro dites terpisah (scenario 10); screenshot lain tanpa intro
    HIDE_INTRO.store(true, std::sync::atomic::Ordering::Relaxed);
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
    assert_eq!(quiet(&sh), vec!["mode\tsuhsin".to_string()]);
    shot(&win, w, h, "mode_suhsin");

    // 3. saklar thermal (didukung) -> perintah feat
    sh.ui.invoke_thermal_toggled(true);
    assert_eq!(quiet(&sh), vec!["feat\tthermaloff\t1".to_string()]);
    assert!(sh.ui.get_thermal_on());
    shot(&win, w, h, "mode_suhsin_thermal");

    // 4. tile Lanjut -> game.launch untuk game terakhir; tile RAM -> act ram
    sh.ui.invoke_tile_clicked(0);
    sh.ui.invoke_tile_clicked(2);
    assert_eq!(quiet(&sh), vec!["act\tram".to_string()]); // game.launch menunggu ritual (0,3 dtk)
    advance(250); slint::platform::update_timers_and_animations();
    assert!(quiet(&sh).is_empty());
    advance(100); slint::platform::update_timers_and_animations();
    assert_eq!(quiet(&sh), vec!["game.launch\tcom.a.b".to_string()]);
    advance(2500); slint::platform::update_timers_and_animations();
    assert!(!sh.ui.get_launch_on());

    // 4b (C5). tile Rekaman dan Suhu membuka Setting di sub-tab tujuan, dan tab itu diingat
    sh.ui.invoke_tile_clicked(1);
    assert_eq!((sh.ui.get_tab(), sh.ui.get_sub(), hsin_ui::last_tab()), (2, 2, 2));
    sh.ui.invoke_tab_clicked(0);
    sh.ui.invoke_tile_clicked(3);
    assert_eq!((sh.ui.get_tab(), sh.ui.get_sub(), hsin_ui::last_tab()), (2, 3, 2));
    sh.ui.invoke_sub_picked(0);
    sh.ui.invoke_tab_clicked(0);
    let _ = quiet(&sh);

    // 4c (C3). tidak terlihat: tidak ada timer berulang yang hidup
    assert!(hsin_ui::running_ticks() > 0);
    hsin_ui::set_visible(false);
    assert_eq!(hsin_ui::running_ticks(), 0);
    hsin_ui::set_visible(true);
    assert!(hsin_ui::running_ticks() > 0);

    // 5. tab Game: daftar kartu
    sh.ui.invoke_tab_clicked(1);
    assert_eq!(sh.ui.get_header_title().as_str(), "Game");
    let b = shot(&win, w, h, "game");
    assert!(nonblank(&b) > 5000);
    // UI diam lama dulu (jam animasi Slint basi) lalu ketuk: ritual harus tetap mulai dari nol
    advance(10_000);
    sh.ui.invoke_game_launch("com.c.d".into(), 300.0, 200.0);
    assert!(sh.ui.get_launch_on());
    advance(150); slint::platform::update_timers_and_animations();
    let e0 = sh.ui.get_launch_e();
    assert!((0.1..0.25).contains(&e0), "e awal {}", e0);
    shot_now(&win, w, h, "ritual_awal");
    advance(900); slint::platform::update_timers_and_animations();
    let e1 = sh.ui.get_launch_e();
    assert!((0.9..1.2).contains(&e1), "e tengah {}", e1);
    shot_now(&win, w, h, "ritual_tengah");
    assert_eq!(quiet(&sh), vec!["game.launch\tcom.c.d".to_string()]);
    // ketuk Main lagi saat ritual berjalan diabaikan
    sh.ui.invoke_game_launch("com.e.f".into(), 300.0, 200.0);
    assert!(quiet(&sh).is_empty());
    advance(2000); slint::platform::update_timers_and_animations();
    assert!(!sh.ui.get_launch_on());
    // ikon asli: kotak 8x8 biru
    let mut px = vec![0u8; 8 * 8 * 4];
    for c in px.chunks_mut(4) { c.copy_from_slice(&[40, 90, 200, 255]); }
    sh.set_icon("com.c.d", 8, 8, &px);
    shot(&win, w, h, "game_ikon");

    // 5b. lembar per-game (Suhsin): semua kontrol, kirim perintah
    sh.push("set cap.cpucap 1\nset cap.vulkan 1\n");
    sh.ui.invoke_game_open("com.a.b".into());
    assert!(sh.ui.get_sheet_on());
    assert_eq!(sh.ui.get_sheet_title().as_str(), "Monster Hunter Generations Ultimate");
    shot_now(&win, w, h, "lembar_belum");
    advance(30); slint::platform::update_timers_and_animations();
    shot_now(&win, w, h, "lembar_belum2");
    advance(90); slint::platform::update_timers_and_animations();
    shot_now(&win, w, h, "lembar_masuk");
    shot(&win, w, h, "lembar_suhsin");
    sh.ui.invoke_sheet_chip("s:res".into(), 2);
    sh.ui.invoke_sheet_slide("s:cpu".into(), 80);
    sh.ui.invoke_sheet_chip("s:render".into(), 1);
    assert_eq!(quiet(&sh), vec!["game.set\tcom.a.b\tres\t70".to_string(), "game.set\tcom.a.b\tcpu\t80".to_string(), "game.set\tcom.a.b\trender\tskiagl".to_string()]);
    shot(&win, w, h, "lembar_suhsin_set");
    sh.ui.invoke_sheet_close();
    gone(&sh);
    // Back menutup lembar; tanpa lembar, minta Kotlin ke belakang; ganti tab menutup lembar
    sh.ui.invoke_game_open("com.a.b".into());
    sh.push("back\n");
    gone(&sh);
    assert!(quiet(&sh).is_empty());
    sh.push("back\n");
    assert_eq!(quiet(&sh), vec!["back".to_string()]);
    sh.ui.invoke_game_open("com.a.b".into());
    sh.ui.invoke_tab_clicked(0);
    gone(&sh);
    sh.ui.invoke_tab_clicked(1);
    // lembar game -> pemilih dexopt: panel baru (gulir kembali ke atas)
    sh.ui.invoke_game_open("com.a.b".into());
    sh.ui.invoke_sheet_click("s:dex".into(), 1);
    assert_eq!(sh.ui.get_sheet_title().as_str(), "Optimasi app (dexopt)");
    sh.ui.invoke_sheet_close();
    // lembar Hsin lalu hapus dua ketuk
    sh.ui.invoke_game_open("com.c.d".into());
    shot(&win, w, h, "lembar_hsin");
    sh.ui.invoke_sheet_click("s:del".into(), 1);
    assert!(quiet(&sh).is_empty());
    sh.ui.invoke_sheet_click("s:del".into(), 1);
    assert_eq!(quiet(&sh), vec!["game.remove\tcom.c.d".to_string()]);
    gone(&sh);

    // 5c. pemilih: tambah game
    sh.push("apps.clear\napp com.x.1|Zeta Game\napp com.x.2|Omega Racer\napp com.a.b|Monster Hunter Generations Ultimate\n");
    sh.ui.invoke_game_add();
    assert_eq!(quiet(&sh), vec!["apps.request".to_string()]);
    shot(&win, w, h, "picker_tambah");
    sh.ui.invoke_sheet_switch("k:1".into(), true);
    sh.ui.invoke_sheet_foot("foot:go".into());
    assert_eq!(quiet(&sh), vec!["game.add\tcom.x.2".to_string()]);
    gone(&sh);
    // pemilih dexopt dari tombol "Optimasi app"
    sh.ui.invoke_game_opt();
    sh.ui.invoke_sheet_chip("pm".into(), 1);
    sh.ui.invoke_sheet_foot("foot:a".into());
    shot(&win, w, h, "picker_dex");
    sh.ui.invoke_sheet_foot("foot:go".into());
    let c = quiet(&sh);
    assert!(c[0].starts_with("dex\tspeed\t"), "{:?}", c);
    shot(&win, w, h, "picker_dex_jalan");
    sh.ui.invoke_sheet_close();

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
    assert!(quiet(&sh).is_empty());
    assert!(sh.ui.get_toast_bad());

    // 8. potret kecil / layar sempit tidak meledak
    win.set_size(PhysicalSize::new(640, 300));
    shot(&win, 640, 300, "mode_small");

    // 8b. Setting: tiap sub-halaman terbangun dan tergambar; kejadian baris menghasilkan perintah
    sh.push("set mode hsin\nset lang ID\nset refresh.list 60,90,120\nset dev.line itel P65 \u{b7} Unisoc T606 \u{b7} 8 GB\nset module.state Aktif\nset ver 6.0 beta\nset temp 39\nset tz.min 420\n\
        vid.clear\nvid /s/a.mp4|rec_001.mp4|12 MB \u{b7} 0:40\nlog.clear\nlog modul siap\nlog profil hsin\nset caps.text GPU ok|Refresh 120 ok\n");
    win.set_size(PhysicalSize::new(w, h));
    sh.ui.invoke_tab_clicked(2);
    shot(&win, w, h, "setting_fitur");
    assert!(sh.ui.get_srows().row_count() > 5);
    sh.ui.invoke_ev_click("g:t0layar".into(), 1); // tutup grup Layar
    let n_closed = sh.ui.get_srows().row_count();
    sh.ui.invoke_ev_click("g:t0layar".into(), 1); // buka lagi
    assert!(sh.ui.get_srows().row_count() > n_closed);
    sh.ui.invoke_ev_chip("f:refresh".into(), 2);
    sh.ui.invoke_ev_switch("f:night".into(), true);
    sh.ui.invoke_ev_click("b:0".into(), 1);
    let cmds = quiet(&sh);
    assert_eq!(cmds[0], "feat\trefresh\t90");
    assert_eq!(cmds[1], "feat\tnight\t1");
    shot(&win, w, h, "setting_fitur_dipakai");
    for (i, name) in ["setting_suhsin_kunci", "setting_rekam", "setting_alat", "setting_umum", "setting_info"].iter().enumerate() {
        sh.ui.invoke_sub_picked(i as i32 + 1);
        if *name == "setting_rekam" {
            sh.ui.invoke_ev_click("g:rk_set".into(), 1);
        }
        if *name == "setting_info" { sh.ui.invoke_ev_click("g:in_diag".into(), 1); }
        let b = shot(&win, w, h, name);
        assert!(nonblank(&b) > 3000, "{name} kosong");
        win.set_size(PhysicalSize::new(w, 900));
        let tall = shot(&win, w, 900, &format!("{}_tinggi", name));
        // saklar "Animasi HSIN" menyala: bulatan harus di tengah tinggi dan berjarak sama ke tepi kanan
        if *name == "setting_umum" {
            let (l, r, t, b) = knob_gaps(&tall, w, 715..775, 360..395);
            assert!((t as i32 - b as i32).abs() <= 1 && (r as i32 - t as i32).abs() <= 1, "saklar tidak simetris: kiri {l} kanan {r} atas {t} bawah {b}");
        }
        win.set_size(PhysicalSize::new(w, h));
    }
    // grafik sesi FPS: buka detail, ada baris grafik, tutup lagi
    sh.push("hist.clear\nhist MHGU|52|18|9 mnt|7|43|540|1797130805|60,60,59,58,30,55,60,60,59,60,22,58,60,60,57,60,60,59,60,60|0,0,0,0,2,0,0,0,0,0,3,0,0,0,0,0,0,0,0,0|81|120|0\n");
    sh.ui.invoke_sub_picked(2);
    sh.ui.invoke_ev_click("h:0".into(), 1);
    assert!(sh.ui.get_srows().iter().any(|r| r.kind == 14 && !r.graph.line.is_empty() && r.graph.dip_x.row_count() >= 1));
    sh.ui.invoke_ev_click("g:rk_set".into(), 1);
    sh.ui.invoke_ev_click("g:rk_vid".into(), 1);
    win.set_size(PhysicalSize::new(w, 900));
    shot(&win, w, 900, "setting_rekam_grafik");
    sh.ui.invoke_ev_click("g:rk_vid".into(), 1);
    win.set_size(PhysicalSize::new(w, h));
    sh.ui.invoke_ev_click("h:0".into(), 1);
    assert!(!sh.ui.get_srows().iter().any(|r| r.kind == 14));
    // sub-halaman Umum: ganti bahasa mengubah semua teks
    sh.ui.invoke_sub_picked(4);
    sh.ui.invoke_ev_chip("p:lang".into(), 1);
    assert_eq!(quiet(&sh), vec!["pref\tlang\tEN".to_string()]);
    assert_eq!(sh.ui.get_sub_names().row_data(2).unwrap().as_str(), "Recording");
    shot(&win, w, h, "setting_umum_en");
    sh.ui.invoke_ev_chip("p:lang".into(), 0);
    quiet(&sh);
    // Suhsin terbuka di mode Suhsin
    sh.ui.invoke_sub_picked(1);
    sh.ui.invoke_ev_click("l:suhsin".into(), 1);
    assert_eq!(quiet(&sh), vec!["mode\tsuhsin".to_string()]);
    shot(&win, w, h, "setting_suhsin");
    sh.ui.invoke_sub_picked(0);
    sh.ui.invoke_tab_clicked(0);

    // 9. halaman aktif bertahan saat Shell dibuat ulang (Activity dibuat ulang di proses yang sama)
    sh.ui.invoke_tab_clicked(1);
    let sh2 = Shell::new().unwrap();
    assert_eq!(sh2.ui.get_tab(), 1);
    sh2.ui.invoke_tab_clicked(0);

    // 10. layar izin: muncul bila diminta, tombol mengirim perintah, "Masuk" baru aktif setelah yang wajib diberi
    sh2.push("set lang ID\nset perm.show 1\nset perm.root 0\nset perm.overlay 0\nset perm.notif 0\nset perm.mic 0\n");
    for _ in 0..80 { advance(16); slint::platform::update_timers_and_animations(); }
    let b = shot(&win, w, h, "izin_awal");
    assert!(sh2.ui.get_perm_on() && !sh2.ui.get_perm_ready() && nonblank(&b) > 5000);
    quiet(&sh2);
    sh2.ui.invoke_perm_grant(1);
    assert_eq!(quiet(&sh2), vec!["perm\toverlay".to_string()]);
    sh2.push("set perm.root 1\nset perm.overlay 1\n");
    for _ in 0..40 { advance(16); slint::platform::update_timers_and_animations(); }
    assert!(sh2.ui.get_perm_ready());
    shot(&win, w, h, "izin_dua_diberi");
    sh2.ui.invoke_perm_close();
    assert_eq!(quiet(&sh2), vec!["perm\tdone".to_string()]);
    assert!(!sh2.ui.get_perm_on());
    // 11. intro: digambar di tengah jalan, bisa dilewati
    sh2.ui.set_intro_on(true);
    sh2.ui.set_intro_e(1.6);
    shot_now(&win, w, h, "intro_tengah");
    sh2.ui.invoke_intro_skip();
    assert!(!sh2.ui.get_intro_on());
}
