//! Tes wajib arahan 02: pengatur hsind (logika murni).
use hsin_core::governor::{decide, Action, Config, Sample, State};

fn s(fps: f32) -> Sample {
    Sample { fps: Some(fps), worst_ms: 20, gpu_busy: None, temp_mc: Some(50_000), batt_dc: Some(360), charging: false }
}
fn cfg() -> Config {
    Config { target_fps: 60.0, soft_mc: Some(70_000), crit_mc: Some(85_000), ..Config::default() }
}
/// Jalankan tiap 100 ms pada [dari, sampai); kembalikan (waktu, aksi).
fn run(st: &mut State, smp: Sample, c: &Config, from: u64, to: u64) -> Vec<(u64, Action)> {
    let mut out = Vec::new();
    let mut t = from;
    while t < to {
        out.extend(decide(st, &smp, c, t).into_iter().map(|a| (t, a)));
        t += 100;
    }
    out
}
fn floors(v: &[(u64, Action)]) -> Vec<(u64, u8, u8)> {
    v.iter().filter_map(|(t, a)| match a { Action::Floor { cpu, gpu } => Some((*t, *cpu, *gpu)), _ => None }).collect()
}
fn caps(v: &[(u64, Action)]) -> Vec<(u64, u8)> {
    v.iter().filter_map(|(t, a)| match a { Action::Cap { pct } => Some((*t, *pct)), _ => None }).collect()
}

#[test]
fn drop_naik_di_bawah_1500ms() {
    let (mut st, c) = (State::default(), cfg());
    assert!(floors(&run(&mut st, s(60.0), &c, 0, 3000)).is_empty());
    let f = floors(&run(&mut st, s(40.0), &c, 3000, 6000));
    assert!(f[0].0 - 3000 < 1500, "{:?}", f);
    assert_eq!((f[0].1, f[0].2), (50, 50));
}

#[test]
fn hanya_yang_mentok_dinaikkan() {
    let (mut st, c) = (State::default(), cfg());
    let f = floors(&run(&mut st, Sample { gpu_busy: Some(95), ..s(40.0) }, &c, 0, 1200));
    assert_eq!((f[0].1, f[0].2), (0, 50));
    let mut st = State::default();
    let f = floors(&run(&mut st, Sample { gpu_busy: Some(30), ..s(40.0) }, &c, 0, 1200));
    assert_eq!((f[0].1, f[0].2), (50, 0));
}

#[test]
fn spike_boost() {
    let (mut st, c) = (State::default(), cfg());
    run(&mut st, s(60.0), &c, 0, 1000);
    let f = floors(&run(&mut st, Sample { worst_ms: 150, ..s(58.0) }, &c, 1000, 1100));
    assert_eq!((f[0].1, f[0].2), (90, 90));
    let f = floors(&run(&mut st, s(60.0), &c, 1100, 3000));
    assert_eq!((f[0].1, f[0].2), (0, 0));
    assert!(f[0].0 >= 2000 && f[0].0 <= 2200, "{:?}", f);
}

#[test]
fn lancar_turun_setelah_8s() {
    let (mut st, c) = (State::default(), cfg());
    run(&mut st, s(40.0), &c, 0, 1200);
    let f = floors(&run(&mut st, s(60.0), &c, 1200, 12_000));
    assert_eq!(f.len(), 1, "{:?}", f);
    assert!(f[0].0 >= 9200 && f[0].0 <= 9400, "{:?}", f);
    assert_eq!((f[0].1, f[0].2), (0, 0));
}

#[test]
fn tanpa_kuota_naik() {
    let (mut st, c) = (State::default(), cfg());
    let mut t = 0;
    for _ in 0..10 {
        assert!(floors(&run(&mut st, s(40.0), &c, t, t + 1200)).iter().any(|f| f.1 > 0));
        run(&mut st, s(60.0), &c, t + 1200, t + 30_000);
        t += 30_000;
    }
}

#[test]
fn loading_bukan_jank() {
    let (mut st, c) = (State::default(), cfg());
    let f = floors(&run(&mut st, Sample { worst_ms: 900, ..s(2.0) }, &c, 0, 90_000));
    let boost: Vec<_> = f.iter().filter(|x| x.0 >= 1000).collect();
    assert_eq!((boost[0].1, boost[0].2), (90, 90));
    let lepas = f.iter().find(|x| x.0 > 1500 && x.1 == 0).expect("boost loading harus dilepas");
    assert!(lepas.0 <= 61_200, "{:?}", f);
    assert!(f.iter().all(|x| x.0 <= lepas.0), "{:?}", f);
}

#[test]
fn panas_turun_bertahap_maks_70() {
    let (mut st, c) = (State::default(), cfg());
    let k = caps(&run(&mut st, Sample { temp_mc: Some(75_000), ..s(60.0) }, &c, 0, 60_000));
    assert_eq!(k.iter().map(|x| x.1).collect::<Vec<_>>(), [95, 90, 85, 80, 75, 70]);
    assert!(k.windows(2).all(|w| w[1].0 - w[0].0 >= 5000));
    // 69C belum cukup dingin (harus turun 2C), 67C pulih bertahap
    assert!(caps(&run(&mut st, Sample { temp_mc: Some(69_000), ..s(60.0) }, &c, 60_000, 90_000)).is_empty());
    let k = caps(&run(&mut st, Sample { temp_mc: Some(67_000), ..s(60.0) }, &c, 90_000, 130_000));
    assert_eq!(k.iter().map(|x| x.1).collect::<Vec<_>>(), [75, 80, 85, 90, 95, 100]);
    // tanpa trip: baterai 42C mulai
    let c = Config { soft_mc: None, ..cfg() };
    let mut st = State::default();
    assert_eq!(caps(&run(&mut st, Sample { batt_dc: Some(425), ..s(60.0) }, &c, 0, 100))[0].1, 95);
    let mut st = State::default();
    assert_eq!(caps(&run(&mut st, Sample { batt_dc: Some(452), ..s(60.0) }, &c, 0, 100))[0].1, 90);
}

#[test]
fn kritis_restore() {
    let (mut st, c) = (State::default(), cfg());
    run(&mut st, s(40.0), &c, 0, 1200);
    let a = run(&mut st, Sample { batt_dc: Some(481), ..s(40.0) }, &c, 1200, 20_000);
    assert_eq!(a, vec![(1200, Action::Restore)]);
    assert!(floors(&run(&mut st, Sample { batt_dc: Some(470), ..s(40.0) }, &c, 20_000, 25_000)).is_empty());
    assert!(!floors(&run(&mut st, s(40.0), &c, 25_000, 28_000)).is_empty());
    let mut st = State::default();
    let a = run(&mut st, Sample { temp_mc: Some(86_000), ..s(60.0) }, &c, 0, 500);
    assert_eq!(a, vec![(0, Action::Restore)]);
}

#[test]
fn sensor_hilang_aman() {
    let (mut st, c) = (State::default(), cfg());
    let buta = Sample { temp_mc: None, batt_dc: None, ..s(30.0) };
    assert!(run(&mut st, buta, &c, 0, 20_000).is_empty(), "tanpa suhu tidak boleh mendorong");
    let mut st = State::default();
    assert!(run(&mut st, Sample { fps: None, ..s(0.0) }, &c, 0, 20_000).is_empty(), "tanpa frame: diam");
}

#[test]
fn target_60_fps_32_dianggap_jank() {
    let (mut st, c) = (State::default(), cfg());
    assert!(!floors(&run(&mut st, s(32.0), &c, 0, 1500)).is_empty());
    let c = Config { target_fps: 30.0, ..cfg() };
    let mut st = State::default();
    assert!(floors(&run(&mut st, s(30.0), &c, 0, 5000)).is_empty());
}

#[test]
fn statistik_frame_jendela_500ms() {
    use hsin_core::governor::frame_stats;
    let ms = |v: &[i64]| v.iter().map(|x| x * 1_000_000).collect::<Vec<_>>();
    // 60 fps lama lalu 20 fps: hanya jendela terakhir yang dihitung
    let mut t: Vec<i64> = (0..60).map(|i| i * 50 / 3).collect();
    t.extend((1..=12).map(|i| 983 + i * 50));
    let (fps, worst) = frame_stats(&ms(&t), 500).unwrap();
    assert!((fps - 20.0).abs() < 0.5, "{fps}");
    assert_eq!(worst, 50);
    // satu frame macet lebih panjang dari jendela tetap terlihat
    let (fps, worst) = frame_stats(&ms(&[0, 16, 900]), 500).unwrap();
    assert!(fps < 3.0 && worst == 884, "{fps} {worst}");
    assert!(frame_stats(&ms(&[5]), 500).is_none());
}

#[test]
fn spike_berulang_tidak_bolak_balik() {
    // laporan HP 25 Des: lonjakan tiap beberapa detik membuat lantai 0<->90 terus
    let (mut st, c) = (State::default(), cfg());
    let mut semua = Vec::new();
    for i in 0..8u64 {
        let t = i * 3000;
        semua.extend(run(&mut st, Sample { worst_ms: 150, ..s(58.0) }, &c, t, t + 500));
        semua.extend(run(&mut st, s(60.0), &c, t + 500, t + 3000));
    }
    let f = floors(&semua);
    assert!(f.len() <= 3, "{:?}", f);
    assert_eq!(f.last().map(|x| (x.1, x.2)), Some((90, 90)), "{:?}", f);
    // setelah tenang: dilepas sekitar 8 dtk sesudah lonjakan terakhir
    let f = floors(&run(&mut st, s(60.0), &c, 24_000, 40_000));
    assert_eq!(f.len(), 1, "{:?}", f);
    assert!(f[0].0 >= 28_000 && f[0].0 <= 30_000, "{:?}", f);
}

#[test]
fn dorongan_yang_tidak_membantu_dilepas() {
    // laporan HP 26 Des: lantai 90% bertahan 7 menit, FPS tetap 21-25 dari target 30
    let c = Config { target_fps: 30.0, ..cfg() };
    let mut st = State::default();
    let f = floors(&run(&mut st, s(23.0), &c, 0, 40_000));
    let lepas = f.iter().find(|x| x.1 == 0 && x.2 == 0).expect("dorongan tidak pernah dilepas");
    assert!(lepas.0 <= 25_000, "{:?}", f);
    assert!(f.iter().all(|x| x.0 <= lepas.0), "didorong lagi terlalu cepat: {:?}", f);
    // lonjakan selama jeda juga tidak mendorong
    assert!(floors(&run(&mut st, Sample { worst_ms: 150, ..s(23.0) }, &c, 40_000, 50_000)).is_empty());
    // sesudah jeda boleh mencoba lagi
    assert!(floors(&run(&mut st, s(23.0), &c, 100_000, 104_000)).iter().any(|x| x.1 > 0));
}

#[test]
fn dorongan_yang_membantu_dipertahankan() {
    let c = Config { target_fps: 60.0, ..cfg() };
    let mut st = State::default();
    run(&mut st, s(30.0), &c, 0, 3000);
    let f = floors(&run(&mut st, s(50.0), &c, 3000, 22_000));
    assert!(f.iter().all(|x| x.1 > 0), "{:?}", f);
}

#[test]
fn tidak_mendorong_sambil_mengerem() {
    let c = Config { target_fps: 30.0, ..cfg() };
    let mut st = State::default();
    assert!(floors(&run(&mut st, s(23.0), &c, 0, 3000)).iter().any(|x| x.1 > 0));
    let a = run(&mut st, Sample { temp_mc: Some(72_000), ..s(23.0) }, &c, 3000, 3200);
    assert!(!caps(&a).is_empty());
    assert_eq!(floors(&a).last().map(|x| (x.1, x.2)), Some((0, 0)), "{:?}", a);
    // suhu naik-turun di sekitar batas tidak membuat lantai bolak-balik
    let mut semua = Vec::new();
    for i in 0..6u64 {
        let t = 3200 + i * 10_000;
        semua.extend(run(&mut st, Sample { temp_mc: Some(72_000), ..s(23.0) }, &c, t, t + 5000));
        semua.extend(run(&mut st, Sample { temp_mc: Some(60_000), ..s(23.0) }, &c, t + 5000, t + 10_000));
    }
    assert!(floors(&semua).is_empty(), "{:?}", floors(&semua));
}

#[test]
fn masuk_loading_tidak_turun_dulu() {
    let (mut st, c) = (State::default(), cfg());
    run(&mut st, Sample { worst_ms: 150, ..s(58.0) }, &c, 0, 100);
    run(&mut st, s(60.0), &c, 100, 900);
    let f = floors(&run(&mut st, s(4.0), &c, 900, 5000));
    assert!(f.is_empty(), "lantai turun lalu naik lagi: {:?}", f);
}
