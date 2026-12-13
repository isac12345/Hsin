//! Fungsi murni Adapt (padanan `module/common/adapt.sh`), diuji terhadap keluaran skrip aslinya lewat golden.
//! Keadaan Adapt (tick, sesi, I/O sysfs) belum dipindah: yang ada di sini hanya perhitungannya.

pub const FPS_HOLD: i64 = 92;
pub const EVAL_N: i64 = 4;
pub const HELP_JR: i64 = 100;
pub const LOAD_LIMIT_DEF: i64 = 60;
pub const CHG_MAX: i64 = 2;

fn digits(s: &str) -> bool {
    !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit())
}

/// beban -> persen lantai frekuensi; 0 = tidak menulis lantai.
pub fn own_pct(beban: &str) -> i64 {
    match beban {
        "1" => 50,
        "2" => 70,
        "3" => 90,
        _ => 0,
    }
}

/// Frekuensi tersedia terkecil yang >= pct% dari yang tertinggi; amplop cpuinfo_{min,max}. `None` = tak ada kandidat.
/// `hi`/`lo`: isi mentah baris pertama node (bukan angka = diabaikan).
pub fn own_floor(pct: i64, freqs: &[&str], hi: Option<&str>, lo: Option<&str>) -> Option<u64> {
    let hi = hi.filter(|s| digits(s)).and_then(|s| s.parse::<u64>().ok());
    let lo = lo.filter(|s| digits(s)).and_then(|s| s.parse::<u64>().ok());
    let cands: Vec<u64> = freqs
        .iter()
        .filter(|f| digits(f))
        .filter_map(|f| f.parse::<u64>().ok())
        .filter(|f| hi.map_or(true, |h| *f <= h) && lo.map_or(true, |l| *f >= l))
        .collect();
    let max = *cands.iter().max()?;
    let target = (max / 100) as i64 * pct;
    let best = cands.iter().filter(|f| (**f as i64) >= target).min();
    Some(*best.unwrap_or(&max))
}

/// Refresh tertinggi yang 1% low-nya >= 92% darinya (tidak melewati refresh maksimum layar).
pub fn fps_pick(refresh_max: Option<&str>, p1: i64) -> Option<i64> {
    let mx: i64 = refresh_max.filter(|s| digits(s))?.parse().ok()?;
    [144i64, 120, 90, 60, 30].into_iter().find(|r| *r <= mx && p1 >= r * FPS_HOLD / 100)
}

/// Tangga FPS 30 45 60 90 120; naik tidak melewati refresh maksimum (bawaan 60 bila tak terbaca).
pub fn fps_step(up: bool, fps: i64, refresh_max: Option<&str>) -> i64 {
    let mx: i64 = refresh_max.filter(|s| digits(s)).and_then(|s| s.parse().ok()).unwrap_or(60);
    let (mut prev, mut res) = (30i64, fps);
    for t in [30i64, 45, 60, 90, 120] {
        if t > mx {
            break;
        }
        if up && t > fps {
            res = t;
            break;
        }
        if !up && t >= fps {
            res = prev;
            break;
        }
        prev = t;
    }
    res
}

/// Nilai downscale game_opts -> persen (string, bisa "05"; kosong/off/tak dikenal = "100").
pub fn ds_pct(v: &str) -> String {
    match v {
        "" | "off" | "default" | "1" | "1.0" | "1.00" => "100".into(),
        _ => {
            let b = v.as_bytes();
            if b.len() == 3 && b[0] == b'0' && b[1] == b'.' && b[2].is_ascii_digit() {
                format!("{}0", &v[2..])
            } else if b.len() == 4 && b[0] == b'0' && b[1] == b'.' && b[2].is_ascii_digit() && b[3].is_ascii_digit() {
                v[2..].to_string()
            } else {
                "100".into()
            }
        }
    }
}

pub fn ds_fmt(pct: i64) -> String {
    if pct >= 100 {
        "off".into()
    } else {
        format!("{}.{:02}", pct / 100, pct % 100)
    }
}

/// Jank per 1000 sampel jendela (-1 = belum ada).
pub fn wj_r(wj: i64, wn: i64) -> i64 {
    if wn > 0 {
        wj * 1000 / wn
    } else {
        -1
    }
}

/// 1 = kenaikan terakhir menolong, 0 = tidak, -1 = sampel belum cukup.
pub fn raise_helped(wn: i64, wj: i64, prev_jr: i64) -> i64 {
    if wn < EVAL_N {
        return -1;
    }
    let r = wj_r(wj, wn);
    if r <= HELP_JR || (prev_jr >= 0 && r < prev_jr) {
        1
    } else {
        0
    }
}

/// Batas "masih loading" (dtk): 2x rata-rata + 20, minimal terpanjang + 15, dibatasi 45..180; <3 data = bawaan.
pub fn load_limit(n: i64, sum: i64, max: i64) -> i64 {
    if n < 3 {
        return LOAD_LIMIT_DEF;
    }
    let avg = sum / n;
    let mut v = avg * 2 + 20;
    if v < max + 15 {
        v = max + 15;
    }
    v.clamp(45, 180)
}

/// Beban awal aplikasi tanpa riwayat.
pub fn tier_beban(is_game: bool, active_profile: &str) -> i64 {
    if !is_game {
        0
    } else if active_profile.trim() == "performance" {
        3
    } else {
        1
    }
}

/// Beban tertinggi yang boleh dicoba: game 3, lainnya `nongame_max`; tingkat terbukti tak menolong dikeluarkan; batas saat mengisi daya.
pub fn max_beban(is_game: bool, nongame_max: i64, bad_lvl: i64, charging: bool) -> i64 {
    let mut m = if is_game { 3 } else { nongame_max };
    if bad_lvl >= 2 && m >= bad_lvl {
        m = bad_lvl - 1;
    }
    if charging && m > CHG_MAX {
        m = CHG_MAX;
    }
    m
}
