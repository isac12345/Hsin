//! Satu baris `hsinctl adapt list`: paket lalu token `kunci=nilai`.
//! Padanan persis `AdaptParse.kt` (Kotlin): kolom baru diabaikan, kolom hilang jadi `None`.

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AdaptRow {
    pub pkg: String,
    /// Urutan kemunculan pertama dipertahankan; kunci ganda menimpa nilainya.
    pub v: Vec<(String, String)>,
}

impl AdaptRow {
    pub fn get(&self, k: &str) -> Option<&str> {
        self.v.iter().find(|(key, _)| key == k).map(|(_, val)| val.as_str())
    }

    /// "12", "7%", "340ms" jadi angka; kosong, "-" atau tidak ada jadi `None`.
    fn num(&self, k: &str) -> Option<i32> {
        let s = self.get(k)?.trim();
        let s = s.strip_suffix('%').unwrap_or(s);
        let s = s.strip_suffix("ms").unwrap_or(s);
        s.parse::<i32>().ok()
    }

    pub fn beban(&self) -> Option<i32> { self.num("beban") }
    /// "-" atau tidak ada = belum pernah saat mengisi daya.
    pub fn beban_cas(&self) -> Option<i32> { self.num("cas") }
    pub fn sesi(&self) -> Option<i32> { self.num("sesi") }
    pub fn p1_min(&self) -> Option<i32> { self.num("p1_min") }
    /// Rata-rata 1% low.
    pub fn rata(&self) -> Option<i32> { self.num("rata") }
    /// FPS rata-rata main (tanpa loading).
    pub fn fps(&self) -> Option<i32> { self.num("fps") }
    pub fn jank(&self) -> Option<i32> { self.num("tersendat").or_else(|| self.num("jank")) }
    pub fn stall_ms(&self) -> Option<i32> { self.num("stall") }
    pub fn terakhir(&self) -> &str { self.get("terakhir").unwrap_or("") }
}

/// Urutan hasil: `terakhir` menurun (stabil, seperti `sortedByDescending` di Kotlin).
pub fn parse_adapt_list(text: &str) -> Vec<AdaptRow> {
    let mut out: Vec<AdaptRow> = Vec::new();
    for raw in text.lines() {
        let line = raw.trim();
        if line.is_empty() {
            continue;
        }
        let sp = match line.find(' ') {
            Some(i) if i > 0 => i,
            _ => continue,
        };
        let pkg = &line[..sp];
        if !pkg.contains('.') || pkg.contains('=') {
            continue;
        }
        let mut m: Vec<(String, String)> = Vec::new();
        let mut put = |k: &str, val: &str| {
            if let Some(e) = m.iter_mut().find(|(key, _)| key == k) {
                e.1 = val.to_string();
            } else {
                m.push((k.to_string(), val.to_string()));
            }
        };
        // nilai "terakhir" memuat spasi (tanggal dan jam): ambil sisa baris
        let rest = &line[sp + 1..];
        let head = match rest.find("terakhir=") {
            Some(ti) => {
                put("terakhir", rest[ti + 9..].trim());
                &rest[..ti]
            }
            None => rest,
        };
        for tok in head.split(' ') {
            if let Some(i) = tok.find('=') {
                if i > 0 {
                    put(&tok[..i], &tok[i + 1..]);
                }
            }
        }
        out.push(AdaptRow { pkg: pkg.to_string(), v: m });
    }
    out.sort_by(|a, b| b.terakhir().cmp(a.terakhir()));
    out
}
