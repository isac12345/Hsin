use hsin_core::settings::{self, kind, Ev, View};
use hsin_core::uibus::{HistEntry, Model, VidEntry};
use std::collections::{HashMap, HashSet};

fn view<'a>(sub: usize, open: &'a HashMap<String, bool>, h: &'a HashSet<usize>) -> View<'a> { View { sub, open, hist_open: h } }

fn base() -> Model {
    let mut m = Model::default();
    m.push("set mode hsin\nset cap.mali 1\nset f.night 0\nset refresh.list 60,90,120,144\n");
    m
}

#[test]
fn semua_halaman_terbangun_dan_grup_membuka() {
    let m = base();
    let (o, h) = (HashMap::new(), HashSet::new());
    for sub in 0..6 {
        let r = settings::rows(&m, &view(sub, &o, &h));
        assert!(!r.is_empty(), "halaman {sub} kosong");
    }
    // grup tertutup tidak menyumbang isi; saat dibuka muncul
    let closed = settings::rows(&m, &view(3, &o, &h)).len();
    let mut o2 = HashMap::new(); o2.insert("al_app".to_string(), true);
    assert_eq!(settings::rows(&m, &view(3, &o2, &h)).len(), closed + 1);
    // baris pertama/terakhir tiap grup ditandai
    let r = settings::rows(&m, &view(0, &o, &h));
    let gi = r.iter().position(|x| x.kind == kind::GROUP).unwrap();
    assert!(r[gi + 1].first);
    assert!(r.iter().skip(gi + 1).take_while(|x| x.kind != kind::GROUP).last().unwrap().last);
}

#[test]
fn tab_suhsin_terkunci_di_hsin_dan_terbuka_di_suhsin() {
    let mut m = base();
    let (o, h) = (HashMap::new(), HashSet::new());
    assert_eq!(settings::rows(&m, &view(1, &o, &h))[0].kind, kind::LOCK);
    m.push("set mode suhsin\n");
    let r = settings::rows(&m, &view(1, &o, &h));
    assert!(r.iter().any(|x| x.kind == kind::GROUP && x.key == "g:t1cpu"));
}

#[test]
fn refresh_memakai_daftar_hz_nyata_dan_chip_menulis_nilai() {
    let mut m = base();
    let (o, h) = (HashMap::new(), HashSet::new());
    let r = settings::rows(&m, &view(0, &o, &h));
    let rr = r.iter().find(|x| x.key == "f:refresh").unwrap();
    assert_eq!(rr.opts, vec!["Otomatis", "60 Hz", "90 Hz", "120 Hz", "144 Hz"]);
    settings::event(&mut m, "f:refresh", Ev::Chip(3));
    assert_eq!(m.take_cmds(), vec!["feat\trefresh\t120"]);
    assert_eq!(m.str("f.refresh"), "120");
}

#[test]
fn saklar_fitur_dan_perintah_rekam() {
    let mut m = base();
    settings::event(&mut m, "f:night", Ev::Switch(true));
    settings::event(&mut m, "f:rec_res", Ev::Chip(2));
    settings::event(&mut m, "f:bigidle", Ev::Switch(true));
    assert_eq!(m.take_cmds(), vec!["feat\tnight\t1", "rec.set\tres\t720", "feat\tperf_cpuidle\t1"]);
}

#[test]
fn bahasa_mengubah_model_dan_teks() {
    let mut m = base();
    let (o, h) = (HashMap::new(), HashSet::new());
    settings::event(&mut m, "p:lang", Ev::Chip(1));
    assert_eq!(m.lang, 1);
    assert_eq!(m.take_cmds(), vec!["pref\tlang\tEN"]);
    let r = settings::rows(&m, &view(4, &o, &h));
    assert_eq!(r.iter().find(|x| x.key == "p:lang").unwrap().title, "Language");
}

#[test]
fn saran_dan_bawaan_massal_melewati_fitur_tak_didukung() {
    let mut m = base();
    m.push("set cap.bigidle 0\nset cap.turbo 0\nset cap.ttrip 0\nset cap.bypass 0\nset cap.vm 1\n");
    let n = settings::bulk(&mut m, 1, false);
    let cmds = m.take_cmds();
    assert_eq!(cmds.len(), n);
    assert!(!cmds.iter().any(|c| c.starts_with("feat\tperf_cpuidle")), "{cmds:?}");
    assert!(cmds.iter().any(|c| c == "feat\tvfs\t100"));
    assert!(m.toast.as_ref().unwrap().0.starts_with("Saran dipakai: "));
    // bawaan mengembalikan nilai bawaan
    settings::bulk(&mut m, 1, true);
    assert_eq!(m.str("f.vfs"), "def");
}

#[test]
fn rekaman_video_dan_sesi() {
    let mut m = base();
    m.vids = vec![VidEntry { id: "/s/a.mp4".into(), name: "a".into(), info: "1 MB".into() }, VidEntry { id: "/s/b.mp4".into(), name: "b".into(), info: "2 MB".into() }];
    m.hist = vec![HistEntry { name: "MHO".into(), avg: 50, low: 20, jank: 3, temp: 40, dur: "5:00".into(), secs: 300, stab: 80, max_ft: 90, big: 0, epoch: 1_797_130_805,
        fps: vec![60, 60, 58, 20, 55, 60, 60, 59, 60, 30, 60, 60, 60, 60, 60, 60], jank_s: vec![0, 0, 0, 2, 0, 0] }];
    let mut o = HashMap::new(); o.insert("rk_hist".to_string(), true);
    let mut hs = HashSet::new();
    let r = settings::rows(&m, &view(2, &o, &hs));
    assert_eq!(r.iter().filter(|x| x.kind == kind::VIDEO).count(), 2);
    assert!(!r.iter().any(|x| x.kind == kind::GRAPH));
    hs.insert(0);
    let r = settings::rows(&m, &view(2, &o, &hs));
    let g = r.iter().find(|x| x.kind == kind::GRAPH).unwrap().graph.as_ref().unwrap();
    assert!(g.line.starts_with("M 0.0 "), "{}", g.line);
    assert_eq!(g.top, 60);
    assert_eq!(g.t_end, "5:00");
    assert!(!g.dips.is_empty() && g.dips.len() <= 3);
    assert!(g.worst.contains("FPS"), "{}", g.worst);
    // hapus video & sesi
    settings::event(&mut m, "v:/s/a.mp4", Ev::Click(2));
    assert_eq!(m.vids.len(), 1);
    settings::event(&mut m, "h:0", Ev::Click(2));
    assert!(m.hist.is_empty());
    assert_eq!(m.take_cmds(), vec!["vid.del\t/s/a.mp4", "hist.del\t0"]);
}

#[test]
fn tanggal_sesi() {
    // 1_797_130_805 = 2026-12-13 03:00:05 UTC -> WIB (+420) 10:00
    assert_eq!(settings::hist_date(1_797_130_805, 0, 420), "13 Des 10:00");
    assert_eq!(settings::hist_date(1_797_130_805, 1, 0), "13 Dec 03:00");
    assert_eq!(settings::hist_date(0, 0, 0), "");
}

#[test]
fn aksi_dan_pemilih() {
    let mut m = base();
    let o = settings::event(&mut m, "a:freezepick", Ev::Click(1));
    assert!(o.open_picker_freeze);
    settings::event(&mut m, "a:logexp", Ev::Click(1));
    settings::event(&mut m, "a:ram", Ev::Click(1));
    assert_eq!(m.take_cmds(), vec!["apps.request", "act\tlogexport", "act\tram"]);
}

#[test]
fn hist_list_is_short_until_show_all() {
    use hsin_core::settings::*;
    let mut m = hsin_core::uibus::Model::default();
    let mut txt = String::from("hist.clear\n");
    for i in 0..9 { txt.push_str(&format!("hist Game {}|55|30|30:00|1|40|1800|17971308{:02}|55,55,55\n", i, i)); }
    m.push(&txt);
    let mut open = std::collections::HashMap::new();
    let ho = std::collections::HashSet::new();
    open.insert("rk_hist".to_string(), true);
    let count = |open: &std::collections::HashMap<String, bool>| {
        let r = rows(&m, &View { sub: 2, open, hist_open: &ho });
        (r.iter().filter(|r| r.key.starts_with("h:")).count(), r.iter().any(|r| r.key == "g:rk_all"))
    };
    assert_eq!(count(&open), (5, true));
    open.insert("rk_all".to_string(), true);
    assert_eq!(count(&open), (9, true));
}

#[test]
fn tombol_pemulihan_butuh_dua_ketukan() {
    let mut m = base();
    let (o, h) = (HashMap::new(), HashSet::new());
    let btn = |m: &Model, k: &str| settings::rows(m, &view(3, &o, &h)).into_iter().find(|x| x.key == k).map(|x| x.btn);
    let awal = btn(&m, "a:restore").expect("tombol kembalikan ke normal hilang");
    assert!(btn(&m, "a:tweakreset").is_some(), "tombol reset tweak hilang");

    // ketukan pertama hanya meminta yakin
    settings::event(&mut m, "a:restore", Ev::Click(1));
    assert!(m.take_cmds().is_empty());
    assert_ne!(btn(&m, "a:restore").unwrap(), awal);
    settings::event(&mut m, "a:restore", Ev::Click(1));
    assert_eq!(m.take_cmds(), vec!["act\trestore"]);
    assert_eq!(btn(&m, "a:restore").unwrap(), awal);

    // menekan yang lain membatalkan konfirmasi
    settings::event(&mut m, "a:tweakreset", Ev::Click(1));
    settings::event(&mut m, "a:ram", Ev::Click(1));
    settings::event(&mut m, "a:tweakreset", Ev::Click(1));
    assert_eq!(m.take_cmds(), vec!["act\tram"]);
    settings::event(&mut m, "a:tweakreset", Ev::Click(1));
    assert_eq!(m.take_cmds(), vec!["act\ttweakreset"]);
}

#[test]
fn saklar_boot_guard_dan_jalan_saat_boot() {
    let mut m = base();
    let (o, h) = (HashMap::new(), HashSet::new());
    let on = |m: &Model, k: &str| settings::rows(m, &view(3, &o, &h)).into_iter().find(|x| x.key == k && x.kind == kind::SWITCH).map(|x| x.on);
    assert_eq!(on(&m, "s:bootguard"), Some(true));
    assert_eq!(on(&m, "s:autostart"), Some(true));
    settings::event(&mut m, "s:bootguard", Ev::Switch(false));
    settings::event(&mut m, "s:autostart", Ev::Switch(false));
    assert_eq!(m.take_cmds(), vec!["sys\tbootguard\t0", "sys\tautostart\t0"]);
    assert_eq!(on(&m, "s:bootguard"), Some(false));
    assert_eq!(on(&m, "s:autostart"), Some(false));
}

#[test]
fn laporan_bug_dan_salin_log_ada_di_diagnosa() {
    let mut m = base();
    let mut o = HashMap::new(); o.insert("in_diag".to_string(), true);
    let h = HashSet::new();
    let r = settings::rows(&m, &view(5, &o, &h));
    for k in ["a:bugreport", "a:copylog"] { assert!(r.iter().any(|x| x.key == k), "{k} hilang"); }
    settings::event(&mut m, "a:bugreport", Ev::Click(1));
    settings::event(&mut m, "a:copylog", Ev::Click(1));
    assert_eq!(m.take_cmds(), vec!["act\tbugreport", "act\tcopylog"]);
}
