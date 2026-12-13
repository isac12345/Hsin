//! Setiap baris golden dibuat oleh adapt.sh asli (rust/tools/gen_golden_adaptmath.sh); Rust harus menghasilkan keluaran sama.
use hsin_core::adaptmath::*;

fn num(s: &str) -> i64 { if s.is_empty() { 0 } else { s.parse().unwrap() } }
fn opt(s: &str) -> Option<&str> { if s == "-" { None } else { Some(s) } }

#[test]
fn cocok_dengan_adapt_sh() {
    let g = include_str!("golden/adaptmath/adaptmath.golden");
    let mut per_fn: std::collections::BTreeMap<&str, usize> = Default::default();
    for (i, line) in g.lines().enumerate() {
        let f: Vec<&str> = line.split('|').collect();
        let want = *f.last().unwrap();
        let got: String = match f[0] {
            "own_pct" => own_pct(f[1]).to_string(),
            "own_floor" => {
                let freqs: Vec<&str> = f[2].split(',').collect();
                // shell memecah spasi: koma kosong menjadi token kosong yang diabaikan (bukan angka)
                match own_floor(num(f[1]), &freqs, opt(f[3]), opt(f[4])) {
                    Some(v) => format!("ok|{}", v),
                    None => "gagal|".to_string(),
                }
            }
            "fps_pick" => fps_pick(opt(f[1]), num(f[2])).map(|v| v.to_string()).unwrap_or_default(),
            "fps_step" => fps_step(f[2] == "up", num(f[3]), opt(f[1])).to_string(),
            "ds_pct" => ds_pct(f[1]),
            "ds_fmt" => ds_fmt(num(f[1])),
            "raise_helped" => format!("{}|{}", wj_r(num(f[2]), num(f[1])), raise_helped(num(f[1]), num(f[2]), num(f[3]))),
            "load_limit" => load_limit(num(f[1]), num(f[2]), num(f[3])).to_string(),
            "tier_beban" => tier_beban(f[1] == "1", f[2]).to_string(),
            "max_beban" => max_beban(f[1] == "1", num(f[2]), num(f[3]), f[4] == "1").to_string(),
            other => panic!("fungsi tak dikenal {}", other),
        };
        // own_floor: golden "rc|hasil" di dua kolom terakhir
        let want_s = if f[0] == "own_floor" { format!("{}|{}", f[f.len() - 2], want) } else if f[0] == "raise_helped" { format!("{}|{}", f[f.len() - 2], want) } else { want.to_string() };
        assert_eq!(got, want_s, "baris {}: {}", i + 1, line);
        *per_fn.entry(match f[0] { "own_pct" => "own_pct", "own_floor" => "own_floor", "fps_pick" => "fps_pick", "fps_step" => "fps_step", "ds_pct" => "ds_pct", "ds_fmt" => "ds_fmt", "raise_helped" => "raise_helped", "load_limit" => "load_limit", "tier_beban" => "tier_beban", _ => "max_beban" }).or_default() += 1;
    }
    assert_eq!(per_fn.len(), 10, "{:?}", per_fn);
    assert!(g.lines().count() > 1500);
}
