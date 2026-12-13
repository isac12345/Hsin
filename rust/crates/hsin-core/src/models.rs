//! Model data murni dari `Models.kt`: riwayat sesi FPS (format tersimpan di HP), label profil, nilai downscale.
//! `FpsFile` (CSV rekaman lama) tidak dipindah: CSV dihapus total sejak fix 3 dan tidak ada pemanggilnya.

/// Pembulatan Kotlin `Math.round(double)`: setengah naik (bukan menjauhi nol seperti `f64::round`).
fn round_half_up(x: f64) -> i64 {
    (x + 0.5).floor() as i64
}

/// Nilai downscale untuk modul dari persen: 100 -> "off", selain itu dua desimal dengan titik, minimal 10.
pub fn ds_value(pct: i32) -> String {
    if pct >= 100 {
        "off".to_string()
    } else {
        format!("{:.2}", pct.max(10) as f64 / 100.0)
    }
}

pub fn profile_label(p: &str) -> &'static str {
    match p {
        "battery" | "balanced" | "performance" => "Hsin",
        "overdrive" | "puncak" => "Suhsin",
        "adapt" => "Hsin",
        _ => "—",
    }
}

pub fn profile_short(p: &str) -> &'static str {
    match p {
        "battery" => "HEM",
        "balanced" => "SEI",
        "performance" => "PRF",
        _ => "…",
    }
}

pub const PROFILE_KEYS: [&str; 3] = ["battery", "balanced", "performance"];
pub const GAME_KEYS: [&str; 2] = ["adapt", "performance"];

/// Ringkasan FPS satu sesi game. `low1` = rata-rata 1% sampel terburuk (sampel 1 per detik).
#[derive(Debug, Clone, PartialEq, Default)]
pub struct FpsSession {
    pub epoch: i64,
    pub pkg: String,
    pub avg: i32,
    pub low1: i32,
    pub samples: i32,
    pub secs: i32,
    pub ovd_pct: i32,
    pub profile: String,
    pub jank: i32,
    pub big_jank: i32,
    /// frame time terpanjang (ms)
    pub max_ft: i32,
    /// kestabilan FPS 0-100
    pub stab: i32,
    /// daya rata-rata, satuan 0,1 W (0 = tidak diketahui)
    pub watt10: i32,
    /// versi "Gameplay": 5 detik pertama (loading) diabaikan
    pub g_avg: i32,
    pub g_low1: i32,
    pub g_stab: i32,
    pub s_fps: Vec<i32>,
    pub s_temp: Vec<i32>,
    pub s_watt: Vec<i32>,
    pub s_jank: Vec<i32>,
}

fn join(v: &[i32]) -> String {
    v.iter().map(|n| n.to_string()).collect::<Vec<_>>().join(",")
}

fn ints(s: Option<&&str>) -> Vec<i32> {
    match s {
        None => Vec::new(),
        Some(s) if s.is_empty() => Vec::new(),
        Some(s) => s.split(',').filter_map(|t| t.parse().ok()).collect(),
    }
}

impl FpsSession {
    pub fn encode(&self) -> String {
        format!(
            "{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}",
            self.epoch, self.pkg, self.avg, self.low1, self.samples, self.secs, self.ovd_pct, self.profile,
            self.jank, self.big_jank, self.max_ft, self.stab, self.watt10, self.g_avg, self.g_low1, self.g_stab,
            join(&self.s_fps), join(&self.s_temp), join(&self.s_watt), join(&self.s_jank)
        )
    }

    /// Membaca semua versi format yang pernah ditulis: minimal 8 kolom, kolom di belakangnya opsional (bawaan 0/kosong).
    pub fn decode(l: &str) -> Option<FpsSession> {
        let p: Vec<&str> = l.split('|').collect();
        if p.len() < 8 {
            return None;
        }
        let n = |i: usize| -> i32 { p.get(i).and_then(|s| s.parse().ok()).unwrap_or(0) };
        Some(FpsSession {
            epoch: p[0].parse().ok()?,
            pkg: p[1].to_string(),
            avg: p[2].parse().ok()?,
            low1: p[3].parse().ok()?,
            samples: n(4),
            secs: n(5),
            ovd_pct: n(6),
            profile: p[7].to_string(),
            jank: n(8),
            big_jank: n(9),
            max_ft: n(10),
            stab: n(11),
            watt10: n(12),
            g_avg: n(13),
            g_low1: n(14),
            g_stab: n(15),
            s_fps: ints(p.get(16)),
            s_temp: ints(p.get(17)),
            s_watt: ints(p.get(18)),
            s_jank: ints(p.get(19)),
        })
    }
}

/// Memuat semua baris riwayat (baris rusak dilewati), seperti `Prefs.fpsSessions`.
pub fn decode_sessions(raw: &str) -> Vec<FpsSession> {
    raw.lines().filter_map(FpsSession::decode).collect()
}

/// Perkecil deret menjadi maks `n` titik: rata-rata tiap ember (atau jumlah bila `sum`, atau minimum bila `min`).
pub fn down(v: &[f64], n: usize, sum: bool, min: bool) -> Vec<i32> {
    if v.is_empty() {
        return Vec::new();
    }
    if v.len() <= n {
        return v.iter().map(|d| round_half_up(*d) as i32).collect();
    }
    let mut out = Vec::with_capacity(n);
    for i in 0..n {
        let a = i * v.len() / n;
        let b = (a + 1).max((i + 1) * v.len() / n);
        let mut t = 0.0;
        let mut lo = f64::MAX;
        for d in &v[a..b] {
            t += d;
            if *d < lo {
                lo = *d;
            }
        }
        let val = if min { lo } else if sum { t } else { t / (b - a) as f64 };
        out.push(round_half_up(val) as i32);
    }
    out
}

/// Kestabilan 0-100 dari koefisien variasi FPS (CV 0% = 100, CV 40%+ = 0).
pub fn stability(v: &[f32]) -> i32 {
    if v.len() < 5 {
        return 0;
    }
    let m: f64 = v.iter().map(|x| *x as f64).sum::<f64>() / v.len() as f64;
    if m <= 0.0 {
        return 0;
    }
    let ss: f64 = v.iter().map(|x| (*x as f64 - m) * (*x as f64 - m)).sum();
    let cv = (ss / v.len() as f64).sqrt() / m;
    round_half_up((1.0 - cv / 0.4).clamp(0.0, 1.0) * 100.0) as i32
}

/// (rata-rata, 1% terendah) dari daftar FPS; `None` bila kurang dari 10 sampel.
pub fn stats(v: &[f32]) -> Option<(i32, i32)> {
    if v.len() < 10 {
        return None;
    }
    let mut sorted: Vec<f32> = v.to_vec();
    sorted.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
    let n = ((v.len() as f64 * 0.01).ceil() as usize).max(1);
    let low: f64 = sorted[..n].iter().map(|x| *x as f64).sum();
    let avg: f64 = v.iter().map(|x| *x as f64).sum::<f64>() / v.len() as f64;
    Some((round_half_up(avg) as i32, round_half_up(low / n as f64) as i32))
}
