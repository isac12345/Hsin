use hsin_core::adapt::parse_adapt_list;

const GOLDEN: &str = include_str!("golden/adapt/adapt_list.golden");

#[test]
fn golden_dari_hsinctl_asli() {
    let rows = parse_adapt_list(GOLDEN);
    let pkgs: Vec<&str> = rows.iter().map(|r| r.pkg.as_str()).collect();
    // terakhir menurun; seri (berat dan kembar) mempertahankan urutan masuk; tanpa tanggal paling bawah
    assert_eq!(
        pkgs,
        ["com.game.berat", "com.game.kembar", "com.game.normal", "com.game.baru", "com.game.tanpa.tanggal"]
    );
}

#[test]
fn nilai_lengkap() {
    let rows = parse_adapt_list(GOLDEN);
    let n = rows.iter().find(|r| r.pkg == "com.game.normal").unwrap();
    assert_eq!(n.beban(), Some(2));
    assert_eq!(n.beban_cas(), None, "cas=- berarti belum pernah saat mengisi daya");
    assert_eq!(n.sesi(), Some(14));
    assert_eq!(n.p1_min(), Some(48));
    assert_eq!(n.rata(), Some(55));
    assert_eq!(n.fps(), Some(58));
    assert_eq!(n.jank(), Some(3), "tersendat=3% tanpa tanda persen");
    assert_eq!(n.stall_ms(), Some(210), "stall=210ms tanpa ms");
    assert_eq!(n.terakhir(), "2026-12-01 21:40", "tanggal dan jam memuat spasi");
    let b = rows.iter().find(|r| r.pkg == "com.game.berat").unwrap();
    assert_eq!(b.beban_cas(), Some(1));
    let k = rows.iter().find(|r| r.pkg == "com.game.kembar").unwrap();
    assert_eq!(k.beban_cas(), Some(0), "cas=0 beda dengan tidak ada");
}

#[test]
fn kolom_kosong_jadi_none() {
    let rows = parse_adapt_list(GOLDEN);
    let b = rows.iter().find(|r| r.pkg == "com.game.baru").unwrap();
    assert_eq!(b.p1_min(), None);
    assert_eq!(b.rata(), None);
    assert_eq!(b.fps(), None);
    assert_eq!(b.jank(), None, "tersendat=% kosong");
    assert_eq!(b.stall_ms(), None, "stall=ms kosong");
    assert_eq!(b.beban(), Some(1));
    let t = rows.iter().find(|r| r.pkg == "com.game.tanpa.tanggal").unwrap();
    assert_eq!(t.terakhir(), "");
    assert_eq!(t.p1_min(), None);
    assert_eq!(t.rata(), Some(60));
}

#[test]
fn baris_sampah_dilewati() {
    let txt = "adapt=belum ada data (buka aplikasi sekali)\n\n  \nlauncher beban=1\n=x y=1\ncom.ok beban=2 terakhir=\n";
    let rows = parse_adapt_list(txt);
    // baris pertama: "adapt=belum" bukan paket (tanpa titik); "launcher" tanpa titik; "=x" tanpa titik
    assert_eq!(rows.len(), 1);
    assert_eq!(rows[0].pkg, "com.ok");
    assert_eq!(rows[0].beban(), Some(2));
}

#[test]
fn fallback_jank_dan_kunci_ganda() {
    let rows = parse_adapt_list("com.a beban=1 jank=4 beban=3 tersendat=x\n");
    let r = &rows[0];
    assert_eq!(r.beban(), Some(3), "kunci ganda: nilai terakhir menang");
    assert_eq!(r.jank(), Some(4), "tersendat tidak terbaca angka: jatuh ke jank");
}

#[test]
fn keluaran_kosong() {
    assert!(parse_adapt_list("").is_empty());
}
