use hsin_core::uibus::*;

#[test]
fn set_dan_aksesor() {
    let mut m = Model::default();
    m.push("set mode suhsin\nset fps 58\nset temp 41\nset f.thermaloff 1\nset cap.thermaloff 1\nset dev.line Itel P671L · T606 · 8 GB\nset kosong\n");
    assert_eq!(m.str("mode"), "suhsin");
    assert_eq!(m.num("fps", 0), 58);
    assert_eq!(m.num("tidak_ada", 7), 7);
    assert_eq!(m.num("kosong", 9), 9);
    assert!(m.flag("f.thermaloff", false));
    assert!(m.cap("thermaloff", false));
    assert!(!m.cap("lain", false));
    assert_eq!(m.str("dev.line"), "Itel P671L · T606 · 8 GB"); // spasi dalam nilai tetap utuh
    assert_eq!(m.num("temp", 0), 41);
}

#[test]
fn bahasa() {
    let mut m = Model::default();
    assert_eq!(m.l("Lanjut", "Resume"), "Lanjut");
    m.push("set lang EN\n");
    assert_eq!(m.lang, 1);
    assert_eq!(m.l("Lanjut", "Resume"), "Resume");
    m.push("set lang ID\n");
    assert_eq!(m.l("Lanjut", "Resume"), "Lanjut");
}

#[test]
fn game_dan_blok() {
    let mut m = Model::default();
    m.push("games.clear\ngame com.a.b|Game A|suhsin|60|70|90|vulkan|1|30,60,90,off\ngame com.c.d|Game C|xx|0|0|0||0|\n");
    assert_eq!(m.games.len(), 2);
    let g = &m.games[0];
    assert_eq!((g.pkg.as_str(), g.label.as_str(), g.mode.as_str()), ("com.a.b", "Game A", "suhsin"));
    assert_eq!((g.fps, g.res, g.cpu, g.dex), (60, 70, 90, true));
    assert_eq!(g.render, "vulkan");
    assert_eq!(g.fps_opts, vec![30, 60, 90, 0]);
    let g2 = &m.games[1];
    assert_eq!(g2.mode, "hsin"); // mode tak dikenal -> hsin
    assert_eq!((g2.fps, g2.res, g2.cpu), (60, 100, 100)); // bawaan
    assert_eq!(g2.render, "default");
    // clear lalu isi ulang: tidak menumpuk
    m.push("games.clear\ngame x.y.z|Z|hsin|30|100|100|default|0|\n");
    assert_eq!(m.games.len(), 1);
    assert!(m.game("x.y.z").is_some() && m.game("com.a.b").is_none());
}

#[test]
fn opsi_fps_maks_5_dan_rentang() {
    let mut m = Model::default();
    m.push("game p.q.r|N|hsin|60|100|100|default|0|5,30,45,60,72,90,120,off\n");
    assert_eq!(m.games[0].fps_opts, vec![30, 45, 60, 72, 90]); // 5 pertama; 5 di bawah 10 dibuang
    m.push("games.clear\ngame p.q.r|N|hsin|60|100|100|default|0|999,off,abc\n");
    assert_eq!(m.games[0].fps_opts, vec![0]);
}

#[test]
fn riwayat_dan_video() {
    let mut m = Model::default();
    m.push("hist.clear\nhist Game A|58|41|12 mnt|3|44|720|1765600000|60,59,30|0,1,0|91|88|1\nvid.clear\nvid 7|rec.mp4|720p · 12 MB\n");
    let h = &m.hist[0];
    assert_eq!((h.name.as_str(), h.avg, h.low, h.jank, h.temp, h.secs, h.epoch), ("Game A", 58, 41, 3, 44, 720, 1765600000));
    assert_eq!(h.fps, vec![60, 59, 30]);
    assert_eq!(h.jank_s, vec![0, 1, 0]);
    assert_eq!((h.stab, h.max_ft, h.big), (91, 88, 1));
    assert_eq!(m.vids, vec![VidEntry { id: "7".into(), name: "rec.mp4".into(), info: "720p · 12 MB".into() }]);
    // baris pendek: kolom hilang jadi 0/kosong
    m.push("hist.clear\nhist Cuma Nama\n");
    assert_eq!(m.hist[0].avg, 0);
    assert!(m.hist[0].fps.is_empty());
}

#[test]
fn fps_langsung_dan_log_dibatasi() {
    let mut m = Model::default();
    for i in 0..70 { m.push(&format!("fps {}\n", i)); }
    assert_eq!(m.fps_live.len(), 60);
    assert_eq!(m.fps_live[0], 10);
    for i in 0..210 { m.push(&format!("log baris {}\n", i)); }
    assert_eq!(m.log_lines.len(), 200);
    assert_eq!(m.log_lines[0], "baris 10");
    m.push("log.clear\n");
    assert!(m.log_lines.is_empty());
}

#[test]
fn toast_dan_perintah_keluar() {
    let mut m = Model::default();
    m.push("toast Tersimpan\n");
    assert_eq!(m.toast, Some(("Tersimpan".into(), false)));
    m.push("toastbad Gagal menulis\n");
    assert_eq!(m.toast, Some(("Gagal menulis".into(), true)));
    m.cmd(&["mode", "suhsin"]);
    m.cmd(&["game.set", "com.a.b", "fps", "off"]);
    assert_eq!(m.take_cmds(), vec!["mode\tsuhsin".to_string(), "game.set\tcom.a.b\tfps\toff".to_string()]);
    assert!(m.out.is_empty());
}

#[test]
fn masukan_aneh_tidak_panik() {
    let mut m = Model::default();
    m.push("\n\n   \nset\nset  \ngame\ngame |||\nhist\nbukan_perintah x\nfps abc\nfps -5\n");
    assert_eq!(m.games.len(), 2);
    assert_eq!(m.fps_live, vec![0, -5]);
    assert_eq!(atoi("  12abc"), 12);
    assert_eq!(atoi("-3"), -3);
    assert_eq!(atoi("99999999999"), i32::MAX);
    assert_eq!(atoi(""), 0);
}
