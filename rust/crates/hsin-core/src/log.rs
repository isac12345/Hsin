//! Baris log modul (`hsin.log`), padanan `Hsin.parseLog` dan `Hsin.logMatches`.
//! Tiga bentuk yang ditulis modul: `[waktu] [kategori] [status] pesan`, `[kategori] [status] pesan`, dan teks bebas.

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LogLine {
    /// Epoch milidetik dalam zona waktu yang diberikan pemanggil; `None` bila baris tanpa waktu.
    pub time_ms: Option<i64>,
    pub cat: String,
    pub status: String,
    pub msg: String,
    pub raw: String,
}

fn days_from_civil(y: i64, m: i64, d: i64) -> i64 {
    let y = if m <= 2 { y - 1 } else { y };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let mp = (m + 9) % 12;
    let doy = (153 * mp + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146097 + doe - 719468
}

/// Epoch ms dari "yyyy-MM-dd HH:mm:ss" dengan selisih zona (detik dari UTC). Longgar seperti `SimpleDateFormat` bawaan:
/// bulan/hari/jam di luar rentang menggulung ke periode berikutnya.
fn parse_time(ts: &str, utc_offset_secs: i64) -> Option<i64> {
    let b = ts.as_bytes();
    if b.len() != 19 {
        return None;
    }
    let num = |a: usize, z: usize| -> Option<i64> { ts.get(a..z)?.parse().ok() };
    let (y, mo, d, h, mi, s) = (num(0, 4)?, num(5, 7)?, num(8, 10)?, num(11, 13)?, num(14, 16)?, num(17, 19)?);
    let m0 = mo - 1;
    let y2 = y + m0.div_euclid(12);
    let m1 = m0.rem_euclid(12) + 1;
    let days = days_from_civil(y2, m1, 1) + (d - 1);
    Some((days * 86400 + h * 3600 + mi * 60 + s - utc_offset_secs) * 1000)
}

fn is_ts(s: &str) -> bool {
    let b = s.as_bytes();
    b.len() == 19
        && b.iter().enumerate().all(|(i, c)| match i {
            4 | 7 => *c == b'-',
            10 => *c == b' ',
            13 | 16 => *c == b':',
            _ => c.is_ascii_digit(),
        })
}

/// "[isi] sisa" -> (isi, sisa) bila isi tidak kosong dan tanpa ']'.
fn bracket(s: &str) -> Option<(&str, &str)> {
    let rest = s.strip_prefix('[')?;
    let end = rest.find(']')?;
    if end == 0 {
        return None;
    }
    let tail = rest[end + 1..].strip_prefix(' ')?;
    Some((&rest[..end], tail))
}

pub fn parse_log(raw: &str, utc_offset_secs: i64) -> Vec<LogLine> {
    let mut out = Vec::new();
    for line in raw.lines() {
        if line.trim().is_empty() {
            continue;
        }
        if let Some((ts, rest)) = bracket(line).filter(|(ts, _)| is_ts(ts)) {
            if let Some((cat, rest2)) = bracket(rest) {
                let (status, msg) = match bracket(rest2) {
                    Some((st, m)) => (st, m),
                    None => ("", rest2),
                };
                out.push(LogLine {
                    time_ms: parse_time(ts, utc_offset_secs),
                    cat: cat.into(),
                    status: status.into(),
                    msg: msg.into(),
                    raw: line.into(),
                });
                continue;
            }
        }
        if let Some((cat, rest)) = bracket(line) {
            let (status, msg) = match bracket(rest) {
                Some((st, m)) => (st, m),
                None => ("", rest),
            };
            out.push(LogLine { time_ms: None, cat: cat.into(), status: status.into(), msg: msg.into(), raw: line.into() });
        } else {
            out.push(LogLine { time_ms: None, cat: "LOG".into(), status: String::new(), msg: line.into(), raw: line.into() });
        }
    }
    out
}

pub fn log_matches(l: &LogLine, f: &str) -> bool {
    let cat = l.cat.to_uppercase();
    match f {
        "ERROR" => matches!(l.status.to_uppercase().as_str(), "ERROR" | "FAILED" | "WARN" | "WARNING") || l.msg.contains("ERROR"),
        "CPU" => cat.starts_with("CPU"),
        "GAME" => cat.starts_with("GAME") || cat == "SESSION",
        "INPUT" => cat.starts_with("INPUT"),
        _ => true,
    }
}
