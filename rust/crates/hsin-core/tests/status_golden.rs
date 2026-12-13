use hsin_core::kv::parse_kv;
use hsin_core::status::{parse_status, Status};

const GOLDEN: &str = include_str!("golden/status/status.golden");

#[test]
fn golden_dari_hsinctl_asli() {
    let s = parse_status(GOLDEN).expect("status valid");
    assert_eq!(s.profile, "adapt");
    assert_eq!(s.active, "adapt");
    assert!(!s.monitor && !s.watchdog && !s.auto);
    assert!(!s.fasrs_node);
    assert_eq!(s.fasrs_mode, "", "fasrs_mode= kosong");
    assert_eq!(s.cpu_owner, "hsin");
    assert!((s.temp_c - 38.5).abs() < 1e-4, "temp_mc=38500");
    assert!((s.soc_temp_c - 62.0).abs() < 1e-4);
    assert_eq!(s.batt, 73);
    assert_eq!(s.batt_status, "Discharging");
    assert_eq!(s.game_pkg, "");
    assert_eq!(s.game_secs, 0);
    assert_eq!(s.hud_pkg, "com.game.normal");
    assert_eq!(s.adapt_now, "1|com.game.normal|2|1700000000");
    assert!(s.adapt_own);
    assert_eq!(s.adapt_own_pkg, "com.game.normal");
    assert_eq!(s.adapt_cpu, "80/70");
    assert!(s.adapt_own_switch, "adapt_own_switch=on");
    assert!(s.engine_off, "engine_mode=off");
    assert!(!s.paused);
    assert_eq!(s.fpsd_state, "none");
    assert_eq!(s.thermal_warm_c, 75);
    assert!(!s.ovd);
    assert_eq!(s.ver, 0, "ver=<versionCode> di golden bukan angka: bawaan 0");
}

#[test]
fn semua_kunci_golden_terbaca() {
    let m = parse_kv(GOLDEN);
    assert_eq!(m.0.len(), 43, "43 baris key=value");
    assert_eq!(m.0[0].0, "profile");
    assert_eq!(m.0.last().unwrap().0, "ver");
}

#[test]
fn tanpa_profile_atau_kosong_none() {
    assert_eq!(parse_status(""), None);
    assert_eq!(parse_status("active=adapt\nmonitor=1\n"), None);
    assert_eq!(parse_status("sampah tanpa sama dengan\n"), None);
}

#[test]
fn nilai_bawaan_kolom_hilang() {
    let s = parse_status("profile=balanced\n").unwrap();
    assert_eq!(s, Status { profile: "balanced".into(), ..Status::default() });
    assert_eq!(s.active, "none");
    assert_eq!(s.batt, -1);
    assert_eq!(s.thermal_warm_c, 75);
    assert!(s.adapt_own_switch, "tanpa kolom: sakelar nyala");
    assert!(!s.engine_off);
}

#[test]
fn nilai_rusak_jatuh_ke_bawaan() {
    let s = parse_status("profile=a\nbatt=abc\ntemp_mc=x\ngame_secs=-5\nthermal_warm_c=\nver=1.5\n").unwrap();
    assert_eq!(s.batt, -1);
    assert_eq!(s.temp_c, 0.0);
    assert_eq!(s.game_secs, -5, "angka negatif sah (modul sendiri yang membatasi)");
    assert_eq!(s.thermal_warm_c, 75);
    assert_eq!(s.ver, 0);
}

#[test]
fn sakelar_dan_penanda() {
    let s = parse_status("profile=a\nadapt_own_switch=off\nengine_mode=freeze\npaused=1\nrec=1\nmonitor=1\novd=1\n").unwrap();
    assert!(!s.adapt_own_switch);
    assert!(!s.engine_off);
    assert!(s.paused && s.rec && s.monitor && s.ovd);
    let t = parse_status("profile=a\nmonitor=true\nrec=2\n").unwrap();
    assert!(!t.monitor && !t.rec, "hanya \"1\" yang berarti ya");
}

#[test]
fn kv_trim_dan_duplikat() {
    let m = parse_kv(" profile = adapt \nprofile=balanced\n=x\nsatu\nk=a=b\n");
    assert_eq!(m.get("profile"), Some("balanced"));
    assert_eq!(m.get("k"), Some("a=b"));
    assert_eq!(m.0.len(), 2);
}
