use hsin_core::log::{log_matches, parse_log};
use hsin_core::models::*;

#[test]
fn ds_value_batas() {
    assert_eq!(ds_value(100), "off");
    assert_eq!(ds_value(150), "off");
    assert_eq!(ds_value(70), "0.70");
    assert_eq!(ds_value(5), "0.10");
    assert_eq!(ds_value(55), "0.55");
}

#[test]
fn label_profil() {
    assert_eq!(profile_label("overdrive"), "Suhsin");
    assert_eq!(profile_label("adapt"), "Hsin");
    assert_eq!(profile_label("x"), "—");
    assert_eq!(profile_short("battery"), "HEM");
    assert_eq!(profile_short("zzz"), "…");
}

fn sample() -> FpsSession {
    FpsSession {
        epoch: 1765600000000, pkg: "com.a.b".into(), avg: 58, low1: 41, samples: 120, secs: 125, ovd_pct: 70,
        profile: "adapt".into(), jank: 3, big_jank: 1, max_ft: 88, stab: 91, watt10: 27, g_avg: 59, g_low1: 44, g_stab: 93,
        s_fps: vec![60, 59, 30], s_temp: vec![40, 41], s_watt: vec![25], s_jank: vec![0, 1],
    }
}

#[test]
fn sesi_bolak_balik() {
    let s = sample();
    let enc = s.encode();
    assert_eq!(FpsSession::decode(&enc), Some(s));
}

#[test]
fn sesi_format_lama_8_kolom() {
    let s = FpsSession::decode("1700000000000|pkg|55|30|100|110|80|battery").unwrap();
    assert_eq!(s.avg, 55);
    assert_eq!(s.profile, "battery");
    assert_eq!(s.jank, 0);
    assert!(s.s_fps.is_empty());
}

#[test]
fn sesi_rusak_dilewati() {
    assert!(FpsSession::decode("a|b|c").is_none());
    assert!(FpsSession::decode("x|pkg|1|2|3|4|5|p").is_none());
    let raw = format!("{}\nsampah\n1|p|1|1|1|1|1|x\n", sample().encode());
    assert_eq!(decode_sessions(&raw).len(), 2);
}

#[test]
fn down_dan_pembulatan() {
    assert_eq!(down(&[], 5, false, false), Vec::<i32>::new());
    assert_eq!(down(&[1.5, 2.5], 5, false, false), vec![2, 3]); // setengah naik
    let v: Vec<f64> = (1..=10).map(|x| x as f64).collect();
    assert_eq!(down(&v, 5, false, false), vec![2, 4, 6, 8, 10]); // rata-rata 1.5,3.5.. -> half-up
    assert_eq!(down(&v, 5, true, false), vec![3, 7, 11, 15, 19]);
    assert_eq!(down(&v, 5, false, true), vec![1, 3, 5, 7, 9]);
}

#[test]
fn stabilitas_dan_statistik() {
    assert_eq!(stability(&[60.0; 4]), 0);
    assert_eq!(stability(&[60.0; 10]), 100);
    assert_eq!(stability(&[0.0; 10]), 0);
    let mix = [60.0f32, 20.0, 60.0, 20.0, 60.0, 20.0];
    assert_eq!(stability(&mix), 0); // CV 0.5 -> 0
    assert!(stats(&[60.0; 9]).is_none());
    let mut v = vec![60.0f32; 99];
    v.push(10.0);
    let (avg, low) = stats(&v).unwrap();
    assert_eq!(avg, 60); // 59.5 -> half-up 60
    assert_eq!(low, 10);
}

#[test]
fn log_tiga_bentuk() {
    let raw = "[2026-12-13 10:00:05] [GAME] [OK] adapt mulai\n[CPU] [WARN] panas\n\nteks bebas saja\n[GAME] tanpa status\n";
    let l = parse_log(raw, 7 * 3600);
    assert_eq!(l.len(), 4);
    assert_eq!(l[0].cat, "GAME");
    assert_eq!(l[0].status, "OK");
    assert_eq!(l[0].msg, "adapt mulai");
    // 2026-12-13 10:00:05 WIB = 03:00:05 UTC
    assert_eq!(l[0].time_ms, Some(1_797_130_805_000));
    assert_eq!(l[1].time_ms, None);
    assert_eq!(l[1].status, "WARN");
    assert_eq!(l[2].cat, "LOG");
    assert_eq!(l[2].msg, "teks bebas saja");
    assert_eq!(l[3].status, "");
    assert_eq!(l[3].msg, "tanpa status");
}

#[test]
fn log_waktu_menggulung() {
    let l = parse_log("[2026-13-32 25:61:61] [X] [Y] z", 0);
    // bulan 13 -> Jan 2027, hari 32 -> 1 Feb, 25:61:61 -> 02:02:01 hari berikut
    let base = parse_log("[2027-02-02 02:02:01] [X] [Y] z", 0);
    assert_eq!(l[0].time_ms, base[0].time_ms);
}

#[test]
fn log_filter() {
    let l = parse_log("[CPU0] [OK] a\n[GAME] [ERROR] b\n[SESSION] [OK] c\n[INPUT] [OK] d\n[X] [OK] gagal ERROR di sini\n", 0);
    let f = |k: &str| l.iter().filter(|x| log_matches(x, k)).count();
    assert_eq!(f("CPU"), 1);
    assert_eq!(f("GAME"), 2);
    assert_eq!(f("INPUT"), 1);
    assert_eq!(f("ERROR"), 2);
    assert_eq!(f("SEMUA"), 5);
}
