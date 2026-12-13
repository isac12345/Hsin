//! Hasil `hsinctl diagnose`. Padanan logika murni `Diagnose.kt`: parse key=value, klasifikasi galat, nilai N/A,
//! teks laporan, dan kelas HP. Teks tampilan berbahasa (tx) ikut pindah bersama layarnya, bukan di sini.

/// Pasangan kunci=nilai; urutan kemunculan pertama dipertahankan, kunci ganda menimpa nilainya.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Diag(pub Vec<(String, String)>);

impl Diag {
    pub fn get(&self, k: &str) -> Option<&str> {
        self.0.iter().find(|(key, _)| key == k).map(|(_, v)| v.as_str())
    }
    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }
}

/// Keluaran tanpa `diag=1` dianggap tidak valid (hasil kosong).
pub fn parse_diagnose(text: &str) -> Diag {
    let mut m: Vec<(String, String)> = Vec::new();
    for line in text.lines() {
        let i = match line.find('=') {
            Some(i) if i > 0 => i,
            _ => continue,
        };
        let k = line[..i].trim();
        if k.is_empty() || k.chars().any(char::is_whitespace) {
            continue;
        }
        let v = line[i + 1..].trim();
        if let Some(e) = m.iter_mut().find(|(key, _)| key == k) {
            e.1 = v.to_string();
        } else {
            m.push((k.to_string(), v.to_string()));
        }
    }
    let d = Diag(m);
    if d.get("diag") == Some("1") { d } else { Diag::default() }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DiagError {
    /// Modul tidak ada (kode -3).
    Module,
    /// Waktu habis (kode -1).
    Timeout,
    /// Root atau exec gagal (kode -2).
    Root,
    /// Keluaran tanpa `diag=1`.
    Invalid,
}

/// Kode keluar Root.Res: -3 modul tidak ada, -1 timeout, -2 root/exec gagal.
pub fn classify_diagnose(code: i32, out: &str) -> Result<Diag, DiagError> {
    match code {
        -3 => return Err(DiagError::Module),
        -1 => return Err(DiagError::Timeout),
        -2 => return Err(DiagError::Root),
        _ => {}
    }
    let d = parse_diagnose(out);
    if d.is_empty() { Err(DiagError::Invalid) } else { Ok(d) }
}

/// Nilai "na" atau kosong tampil N/A, bukan 0. Kunci hilang: `None`.
pub fn diag_val(m: &Diag, k: &str, unit: &str) -> Option<String> {
    let v = m.get(k)?;
    if v.trim().is_empty() || v == "na" {
        return Some("N/A".to_string());
    }
    Some(format!("{v}{unit}"))
}

/// Teks laporan polos untuk Salin dan Simpan.
pub fn diag_report_text(m: &Diag, stamp: &str) -> String {
    let mut s = format!("# HSIN diagnose {stamp}\n");
    for (k, v) in &m.0 {
        s.push_str(k);
        s.push('=');
        s.push_str(v);
        s.push('\n');
    }
    s
}

/// Kelas HP dari DEVICE_TIER modul: low -> 30 FPS, selain itu 60. `None` bila modul belum memberi tier.
pub fn tier_target(tier: Option<&str>) -> Option<i32> {
    match tier {
        None | Some("") => None,
        Some("low") => Some(30),
        Some(_) => Some(60),
    }
}
