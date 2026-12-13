//! Protokol daemon HSIN (versi 1): satu baris permintaan, satu balasan berbingkai panjang.
//!
//! Permintaan : `HSIN1 <id> <perintah> [argumen...]\n`   (spasi tunggal, ASCII cetak, <= 512 byte)
//! Balasan    : `HSIN1 <id> OK <panjang>\n<isi>`  atau  `HSIN1 <id> ERR <kode> <panjang>\n<pesan>`
//!
//! Hanya bentuk perintah di `ALLOW` yang diterima; argumen diperiksa per slot dan diteruskan sebagai ARGV
//! (tidak pernah lewat `sh -c`), jadi tidak ada celah injeksi shell.

pub const VERSION: &str = "HSIN1";
pub const MAX_LINE: usize = 512;

#[derive(Debug, Clone, Copy)]
pub enum Tok {
    Lit(&'static str),
    Enum(&'static [&'static str]),
    Pkg,
    Int(u32, u32),
    /// "off" atau angka Hz 30-240
    OffOrHz,
}

use Tok::*;

pub const PROFILES: &[&str] = &["battery", "balanced", "performance", "adapt", "puncak", "overdrive"];

/// Daftar bentuk perintah yang boleh. Kata pertama = subperintah `hsinctl`.
pub const ALLOW: &[&[Tok]] = &[
    &[Lit("status")],
    &[Lit("health")],
    &[Lit("diagnose")],
    &[Lit("games")],
    &[Lit("pause")],
    &[Lit("pause"), Enum(&["on", "off", "get"])],
    &[Lit("profile"), Enum(PROFILES)],
    &[Lit("adapt")],
    &[Lit("adapt"), Lit("list")],
    &[Lit("refresh"), Enum(&["list", "modes", "get"])],
    &[Lit("refresh"), Lit("set"), OffOrHz],
    &[Lit("ovd"), Lit("start")],
    &[Lit("ovd"), Lit("start"), Pkg],
    &[Lit("ovd"), Lit("stop")],
    &[Lit("ovd"), Lit("status")],
    &[Lit("game"), Lit("remove"), Pkg],
    &[Lit("game"), Lit("launch"), Pkg],
    &[Lit("sessions")],
    &[Lit("sessions"), Int(1, 200)],
    &[Lit("log")],
    &[Lit("log"), Int(1, 3000)],
    &[Lit("hud"), Lit("sample"), Pkg],
];

#[derive(Debug, PartialEq, Eq, Clone)]
pub struct Request {
    pub id: String,
    /// argv untuk `hsinctl` (kata pertama = subperintah)
    pub argv: Vec<String>,
}

#[derive(Debug, PartialEq, Eq, Clone, Copy)]
pub enum ProtoErr {
    TooLong,
    BadChar,
    BadVersion,
    BadId,
    Empty,
    NotAllowed,
    BadArg,
}

impl ProtoErr {
    pub fn code(self) -> &'static str {
        match self {
            ProtoErr::TooLong => "too_long",
            ProtoErr::BadChar => "bad_char",
            ProtoErr::BadVersion => "bad_version",
            ProtoErr::BadId => "bad_id",
            ProtoErr::Empty => "empty",
            ProtoErr::NotAllowed => "not_allowed",
            ProtoErr::BadArg => "bad_arg",
        }
    }
}

pub fn valid_pkg(p: &str) -> bool {
    p.len() >= 3
        && p.len() <= 255
        && p.contains('.')
        && !p.starts_with('.')
        && !p.ends_with('.')
        && !p.contains("..")
        && p.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'.' || b == b'_')
}

fn tok_ok(t: &Tok, a: &str) -> bool {
    match t {
        Lit(s) => a == *s,
        Enum(v) => v.contains(&a),
        Pkg => valid_pkg(a),
        Int(lo, hi) => {
            !a.is_empty() && a.len() <= 5 && a.bytes().all(|b| b.is_ascii_digit()) && a.parse::<u32>().map_or(false, |n| n >= *lo && n <= *hi)
        }
        OffOrHz => a == "off" || tok_ok(&Int(30, 240), a),
    }
}

pub fn valid_id(id: &str) -> bool {
    !id.is_empty() && id.len() <= 16 && id.bytes().all(|b| b.is_ascii_alphanumeric())
}

pub fn parse_request(line: &str) -> Result<Request, ProtoErr> {
    let line = line.strip_suffix('\n').unwrap_or(line);
    let line = line.strip_suffix('\r').unwrap_or(line);
    if line.len() > MAX_LINE {
        return Err(ProtoErr::TooLong);
    }
    if !line.bytes().all(|b| (0x20..0x7f).contains(&b)) {
        return Err(ProtoErr::BadChar);
    }
    let parts: Vec<&str> = line.split(' ').collect();
    if parts[0] != VERSION {
        return Err(ProtoErr::BadVersion);
    }
    let id = parts.get(1).copied().unwrap_or("");
    if !valid_id(id) {
        return Err(ProtoErr::BadId);
    }
    let rest = &parts[2..];
    if rest.is_empty() || rest.iter().any(|p| p.is_empty()) {
        return Err(ProtoErr::Empty);
    }
    let mut known_cmd = false;
    for pat in ALLOW {
        if let Lit(first) = pat[0] {
            if first != rest[0] {
                continue;
            }
            known_cmd = true;
        }
        if pat.len() == rest.len() && pat.iter().zip(rest.iter()).all(|(t, a)| tok_ok(t, a)) {
            return Ok(Request { id: id.to_string(), argv: rest.iter().map(|s| s.to_string()).collect() });
        }
    }
    Err(if known_cmd { ProtoErr::BadArg } else { ProtoErr::NotAllowed })
}

pub fn encode_ok(id: &str, payload: &str) -> String {
    format!("{} {} OK {}\n{}", VERSION, id, payload.len(), payload)
}

pub fn encode_err(id: &str, code: &str, msg: &str) -> String {
    format!("{} {} ERR {} {}\n{}", VERSION, id, code, msg.len(), msg)
}

/// Dekode satu balasan lengkap. `Ok((id, Ok(isi) | Err((kode, pesan))))`; `None` bila rusak/tidak lengkap.
pub fn decode_reply(buf: &str) -> Option<(String, Result<String, (String, String)>)> {
    let nl = buf.find('\n')?;
    let head: Vec<&str> = buf[..nl].split(' ').collect();
    let body = &buf[nl + 1..];
    if head.len() < 4 || head[0] != VERSION {
        return None;
    }
    let id = head[1].to_string();
    match head[2] {
        "OK" if head.len() == 4 => {
            let n: usize = head[3].parse().ok()?;
            (body.len() == n).then(|| (id, Ok(body.to_string())))
        }
        "ERR" if head.len() == 5 => {
            let n: usize = head[4].parse().ok()?;
            (body.len() == n).then(|| (id, Err((head[3].to_string(), body.to_string()))))
        }
        _ => None,
    }
}

/// Ambil uid sebuah paket dari isi `/data/system/packages.list` ("nama uid debug dir seinfo gids").
pub fn packages_list_uid(text: &str, pkg: &str) -> Option<u32> {
    text.lines().find_map(|l| {
        let mut it = l.split_whitespace();
        (it.next()? == pkg).then(|| it.next()?.parse().ok()).flatten()
    })
}

/// Siapa boleh menyambung: root, pemilik proses daemon sendiri (tidak menambah hak apa pun), atau uid aplikasi HSIN
/// yang tercatat di packages.list.
pub fn peer_allowed(peer_uid: u32, self_uid: u32, app_uid: Option<u32>) -> bool {
    peer_uid == 0 || peer_uid == self_uid || app_uid == Some(peer_uid)
}

/// Eksekutor perintah (di HP = `sh hsinctl.sh <argv>`; pada uji = palsu).
pub trait Exec {
    fn run(&mut self, argv: &[String]) -> Result<String, String>;
    /// Catat keputusan yang AKAN dijalankan (mode bayangan).
    fn shadow_log(&mut self, argv: &[String]);
}

/// Satu permintaan -> satu balasan lengkap. Urutan pemeriksaan: peer -> sintaks/allowlist -> mode -> eksekusi.
/// Mode bayangan tidak pernah memanggil `run`: hanya mencatat dan menjawab `shadow`.
pub fn handle(line: &str, peer_uid: u32, self_uid: u32, app_uid: Option<u32>, shadow: bool, ex: &mut dyn Exec) -> String {
    if !peer_allowed(peer_uid, self_uid, app_uid) {
        return encode_err("0", "denied", "peer tidak diizinkan");
    }
    let req = match parse_request(line) {
        Ok(r) => r,
        Err(e) => {
            // id hanya dipantulkan bila sah
            let id = line.split(' ').nth(1).filter(|i| valid_id(i)).unwrap_or("0");
            return encode_err(id, e.code(), "permintaan ditolak");
        }
    };
    if shadow {
        ex.shadow_log(&req.argv);
        return encode_ok(&req.id, &format!("shadow: {}\n", req.argv.join(" ")));
    }
    match ex.run(&req.argv) {
        Ok(out) => encode_ok(&req.id, &out),
        Err(m) => encode_err(&req.id, "exec", &m),
    }
}
