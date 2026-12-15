//! Katalog Rust harus sama dengan catalog.cpp (tier, grup, id, jenis, jumlah pilihan, nilai bawaan/saran)
//! selama UI C++ dan Slint hidup berdampingan. Berkas C++ dibaca langsung dari repo.
use hsin_core::catalog::{CATALOG, K};

fn cpp_entries() -> Vec<(i32, String, String, String)> {
    let p = concat!(env!("CARGO_MANIFEST_DIR"), "/../../../app/src/main/cpp/app/catalog.cpp");
    let s = std::fs::read_to_string(p).expect("catalog.cpp");
    let mut out = vec![];
    for l in s.lines() {
        let t = l.trim_start();
        if !t.starts_with('{') || t.starts_with("{{") { continue; }
        // {0, "layar", "refresh", FK_CHIPS, ...
        let parts: Vec<&str> = t[1..].splitn(5, ',').collect();
        if parts.len() < 5 { continue; }
        let tier = match parts[0].trim().parse::<i32>() { Ok(v) => v, Err(_) => continue };
        let kind = parts[3].trim();
        if !kind.starts_with("FK_") { continue; }
        out.push((tier, parts[1].trim().trim_matches('"').to_string(), parts[2].trim().trim_matches('"').to_string(), kind.to_string()));
    }
    out
}

#[test]
fn daftar_fitur_sama_dengan_cpp() {
    let c = cpp_entries();
    assert_eq!(c.len(), CATALOG.len(), "jumlah fitur beda");
    for (i, (tier, grp, id, kind)) in c.iter().enumerate() {
        let f = &CATALOG[i];
        assert_eq!((f.tier, f.grp, f.id), (*tier, grp.as_str(), id.as_str()), "fitur ke-{i}");
        let k = match f.kind { K::Sw => "FK_SW", K::Chips => "FK_CHIPS", K::Info => "FK_INFO", K::Act => "FK_ACT", K::Slider => "FK_SLIDER" };
        assert_eq!(k, kind, "jenis {id}");
    }
}

#[test]
fn nilai_tiap_fitur_masuk_akal() {
    for f in CATALOG {
        match f.kind {
            K::Chips => {
                assert!(!f.opts.is_empty(), "{} chips tanpa pilihan", f.id);
                if let Some(d) = f.def { assert!(f.opts.iter().any(|o| o.v == d), "{} bawaan {} bukan pilihan", f.id, d); }
                if let Some(r) = f.rec { assert!(f.opts.iter().any(|o| o.v == r), "{} saran {} bukan pilihan", f.id, r); }
            }
            K::Slider => assert!(f.hi > f.lo && f.step > 0, "{} slider", f.id),
            _ => {}
        }
        if f.rec.is_some() { assert!(f.why_id.is_some() && f.why_en.is_some(), "{} saran tanpa alasan", f.id); }
    }
}
