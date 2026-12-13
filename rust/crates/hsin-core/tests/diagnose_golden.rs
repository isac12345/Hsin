use hsin_core::diagnose::*;

const GOLDEN: &str = include_str!("golden/diagnose/diagnose.golden");

#[test]
fn golden_dari_hsinctl_asli() {
    let d = parse_diagnose(GOLDEN);
    assert_eq!(d.0.len(), 21, "semua baris key=value terbaca");
    assert_eq!(d.get("diag"), Some("1"));
    assert_eq!(d.get("profile"), Some("adapt"));
    assert_eq!(d.get("cpu_owner"), Some("hsin"));
    assert_eq!(d.get("game_pkg"), Some("com.game.normal"));
    assert_eq!(d.get("soc_temp_c"), Some("58"));
    assert_eq!(d.get("batt_temp_c"), Some("37"));
    assert_eq!(d.get("fps_avg"), Some("53"));
    assert_eq!(d.get("fps_p1"), Some("59"));
    assert_eq!(d.get("stall_ms"), Some("136"));
    assert_eq!(d.get("apply_failed"), Some("1"));
    assert_eq!(d.get("sessions_last"), Some("2026-12-02 19:05 com.game.normal hsin 1800"), "nilai memuat spasi");
    assert_eq!(d.get("warn"), Some("none"));
}

#[test]
fn urutan_kunci_dipertahankan() {
    let d = parse_diagnose(GOLDEN);
    let keys: Vec<&str> = d.0.iter().map(|(k, _)| k.as_str()).collect();
    assert_eq!(&keys[..4], ["diag", "ver", "profile", "active"]);
    assert_eq!(*keys.last().unwrap(), "warn");
}

#[test]
fn tanpa_diag_1_tidak_valid() {
    assert!(parse_diagnose("profile=adapt\nactive=adapt\n").is_empty());
    assert!(parse_diagnose("diag=0\nprofile=x\n").is_empty());
    assert!(parse_diagnose("").is_empty());
}

#[test]
fn baris_sampah_dilewati() {
    let d = parse_diagnose("diag=1\n=x\nada spasi=1\n  \nbukan kv\nkey = nilai \nkey2=a=b\n");
    assert_eq!(d.get("key"), Some("nilai"));
    assert_eq!(d.get("key2"), Some("a=b"), "nilai boleh memuat tanda sama dengan");
    assert_eq!(d.get("ada spasi"), None);
    assert_eq!(d.0.len(), 3);
}

#[test]
fn kunci_ganda_menimpa() {
    let d = parse_diagnose("diag=1\nx=1\ny=2\nx=3\n");
    assert_eq!(d.get("x"), Some("3"));
    assert_eq!(d.0[1].0, "x", "posisi kemunculan pertama");
}

#[test]
fn klasifikasi_kode() {
    assert_eq!(classify_diagnose(-3, GOLDEN), Err(DiagError::Module));
    assert_eq!(classify_diagnose(-1, GOLDEN), Err(DiagError::Timeout));
    assert_eq!(classify_diagnose(-2, GOLDEN), Err(DiagError::Root));
    assert_eq!(classify_diagnose(0, "bukan diagnose"), Err(DiagError::Invalid));
    assert!(classify_diagnose(0, GOLDEN).is_ok());
}

#[test]
fn nilai_na_dan_satuan() {
    let d = parse_diagnose("diag=1\na=na\nb=\nc=42\n");
    assert_eq!(diag_val(&d, "a", "C").as_deref(), Some("N/A"));
    assert_eq!(diag_val(&d, "b", "C").as_deref(), Some("N/A"));
    assert_eq!(diag_val(&d, "c", " C").as_deref(), Some("42 C"));
    assert_eq!(diag_val(&d, "hilang", ""), None);
}

#[test]
fn teks_laporan_sama_dengan_keluaran_asli() {
    let d = parse_diagnose(GOLDEN);
    assert_eq!(diag_report_text(&d, "2026-12-13 10:00"), format!("# HSIN diagnose 2026-12-13 10:00\n{GOLDEN}"));
}

#[test]
fn kelas_hp() {
    assert_eq!(tier_target(None), None);
    assert_eq!(tier_target(Some("")), None);
    assert_eq!(tier_target(Some("low")), Some(30));
    assert_eq!(tier_target(Some("mid")), Some(60));
    assert_eq!(tier_target(Some("high")), Some(60));
}
