//! hsind: daemon HSIN (root). Soket Unix + protokol HSIN1 (lihat hsin-core::proto).
//!
//!   hsind serve <statedir> <commondir>   jalan terus
//!   hsind call  <statedir> <perintah...> klien: kirim satu permintaan, cetak isi balasan
//!
//! Mode: BAYANGAN (bawaan) tidak menjalankan apa pun, hanya mencatat ke <statedir>/hsind.shadow.log.
//! Mode AKTIF hanya bila berkas <statedir>/hsind.live ada. Berkas lain: hsind.sock, hsind.pid ("pid waktu-mulai").

mod engine;

use hsin_core::proto::{decode_reply, handle, packages_list_uid, Exec, MAX_LINE};
use hsin_core::procid;
use std::fs;
use std::io::{BufRead, BufReader, Read, Write};
use std::os::unix::fs::PermissionsExt;
use std::os::unix::io::AsRawFd;
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, AtomicI32, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

const MAX_CONN: usize = 4;
const EXEC_TIMEOUT: Duration = Duration::from_secs(15);
const MAX_OUT: usize = 64 * 1024;
const APP_PKG: &str = "com.hsin";

static STOP: AtomicBool = AtomicBool::new(false);
static WAKE_W: AtomicI32 = AtomicI32::new(-1);
extern "C" fn on_sig(_: libc::c_int) {
    STOP.store(true, Ordering::SeqCst);
    // bangunkan pengatur yang sedang tidur (write aman dipanggil dari penangan sinyal)
    unsafe { libc::write(WAKE_W.load(Ordering::SeqCst), [1u8].as_ptr() as *const libc::c_void, 1) };
}

struct Runner {
    common: PathBuf,
    state: PathBuf,
}

impl Exec for Runner {
    fn run(&mut self, argv: &[String]) -> Result<String, String> {
        let mut child = Command::new("sh")
            .arg(self.common.join("hsinctl.sh"))
            .args(argv) // ARGV langsung, tanpa sh -c: argumen sudah divalidasi allowlist
            .env("HSIN_STATE_DIR", &self.state)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .map_err(|e| format!("spawn: {}", e))?;
        let mut so = child.stdout.take().unwrap();
        let reader = std::thread::spawn(move || {
            let mut buf = Vec::new();
            let _ = (&mut so).take(MAX_OUT as u64).read_to_end(&mut buf);
            let mut sink = [0u8; 4096];
            while so.read(&mut sink).map_or(false, |n| n > 0) {} // kuras sisa supaya anak tidak macet
            buf
        });
        let t0 = Instant::now();
        let status = loop {
            match child.try_wait() {
                Ok(Some(s)) => break s,
                Ok(None) if t0.elapsed() > EXEC_TIMEOUT => {
                    let _ = child.kill();
                    let _ = child.wait();
                    return Err("timeout".into());
                }
                Ok(None) => std::thread::sleep(Duration::from_millis(20)),
                Err(e) => return Err(format!("wait: {}", e)),
            }
        };
        let out = reader.join().unwrap_or_default();
        let text = String::from_utf8_lossy(&out).into_owned();
        if status.success() {
            Ok(text)
        } else {
            Err(format!("rc={} {}", status.code().unwrap_or(-1), text.lines().next().unwrap_or("")))
        }
    }

    fn shadow_log(&mut self, argv: &[String]) {
        let p = self.state.join("hsind.shadow.log");
        // log dibatasi: lewat 256 KB dipotong agar tidak menumpuk
        if fs::metadata(&p).map_or(false, |m| m.len() > 256 * 1024) {
            let _ = fs::remove_file(&p);
        }
        if let Ok(mut f) = fs::OpenOptions::new().create(true).append(true).open(&p) {
            let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
            let _ = writeln!(f, "{} WOULD {}", now, argv.join(" "));
        }
    }
}

fn peer_uid(s: &UnixStream) -> Option<u32> {
    let mut cred = libc::ucred { pid: 0, uid: u32::MAX, gid: 0 };
    let mut len = std::mem::size_of::<libc::ucred>() as libc::socklen_t;
    let rc = unsafe { libc::getsockopt(s.as_raw_fd(), libc::SOL_SOCKET, libc::SO_PEERCRED, &mut cred as *mut _ as *mut libc::c_void, &mut len) };
    (rc == 0).then_some(cred.uid)
}

fn app_uid() -> Option<u32> {
    packages_list_uid(&fs::read_to_string("/data/system/packages.list").ok()?, APP_PKG)
}

fn serve_conn(mut s: UnixStream, state: PathBuf, common: PathBuf) {
    let _ = s.set_read_timeout(Some(Duration::from_secs(2)));
    let _ = s.set_write_timeout(Some(Duration::from_secs(2)));
    let uid = peer_uid(&s).unwrap_or(u32::MAX); // tidak terbaca = tidak diizinkan
    let mut line = String::new();
    let n = BufReader::new((&s).take(MAX_LINE as u64 + 2)).read_line(&mut line).unwrap_or(0);
    let reply = if n == 0 {
        return;
    } else {
        let shadow = !state.join("hsind.live").exists();
        let mut r = Runner { common, state };
        handle(&line, uid, unsafe { libc::geteuid() }, app_uid(), shadow, &mut r)
    };
    let _ = s.write_all(reply.as_bytes());
}

/// Satu slot koneksi; dilepas saat drop, termasuk bila thread panik.
struct Slot(Arc<AtomicUsize>);
impl Slot {
    fn take(active: &Arc<AtomicUsize>) -> Slot {
        active.fetch_add(1, Ordering::SeqCst);
        Slot(active.clone())
    }
}
impl Drop for Slot {
    fn drop(&mut self) {
        self.0.fetch_sub(1, Ordering::SeqCst);
    }
}

/// Tidur sampai ada koneksi atau sinyal. Batas 5 dtk hanya jaring pengaman bila sinyal datang
/// tepat di antara pemeriksaan STOP dan poll.
fn wait_readable(fd: libc::c_int) {
    let mut p = libc::pollfd { fd, events: libc::POLLIN, revents: 0 };
    unsafe { libc::poll(&mut p, 1, 5000) };
}

fn serve(state: &str, common: &str) -> i32 {
    let mut wake = [-1 as libc::c_int; 2];
    unsafe {
        libc::pipe2(wake.as_mut_ptr(), libc::O_CLOEXEC | libc::O_NONBLOCK);
        WAKE_W.store(wake[1], Ordering::SeqCst);
        libc::signal(libc::SIGTERM, on_sig as *const () as usize);
        libc::signal(libc::SIGINT, on_sig as *const () as usize);
        libc::signal(libc::SIGHUP, libc::SIG_IGN);
        libc::signal(libc::SIGPIPE, libc::SIG_IGN);
    }
    let sock = PathBuf::from(state).join("hsind.sock");
    let pidf = PathBuf::from(state).join("hsind.pid");
    // instans lain masih hidup (pid sama + waktu mulai sama)? jangan dobel
    if let Some(pf) = fs::read_to_string(&pidf).ok().and_then(|t| procid::PidFile::decode(&t)) {
        if pf.pid != std::process::id() && procid::same_process_alive(&pf) {
            eprintln!("hsind sudah jalan (pid {})", pf.pid);
            return 1;
        }
    }
    let _ = fs::remove_file(&sock);
    let l = match UnixListener::bind(&sock) {
        Ok(l) => l,
        Err(e) => {
            eprintln!("bind gagal: {}", e);
            return 2;
        }
    };
    let _ = fs::set_permissions(&sock, fs::Permissions::from_mode(0o666)); // akses dibatasi SO_PEERCRED, bukan mode berkas
    if let Some(me) = procid::current(std::process::id()) {
        let tmp = PathBuf::from(state).join("hsind.pid.tmp");
        if fs::write(&tmp, me.encode()).is_ok() {
            let _ = fs::rename(&tmp, &pidf);
        }
    }
    l.set_nonblocking(true).ok();
    let gov = {
        let (st, cm) = (PathBuf::from(state), PathBuf::from(common));
        let rfd = wake[0];
        std::thread::spawn(move || engine::run(&st, &cm, &STOP, rfd))
    };
    let active = Arc::new(AtomicUsize::new(0));
    let _guard = Arc::new(Mutex::new(()));
    while !STOP.load(Ordering::SeqCst) {
        match l.accept() {
            Ok((s, _)) => {
                s.set_nonblocking(false).ok();
                if active.load(Ordering::SeqCst) >= MAX_CONN {
                    let _ = (&s).write_all(b"HSIN1 0 ERR busy 5\nsibuk");
                    continue;
                }
                let slot = Slot::take(&active);
                let (st, cm) = (PathBuf::from(state), PathBuf::from(common));
                std::thread::spawn(move || {
                    let _slot = slot;
                    serve_conn(s, st, cm);
                });
            }
            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => wait_readable(l.as_raw_fd()),
            Err(_) => std::thread::sleep(Duration::from_millis(200)),
        }
    }
    let _ = gov.join(); // pengatur memulihkan semua node sebelum selesai
    let _ = fs::remove_file(&sock);
    0
}

fn call(state: &str, args: &[String]) -> i32 {
    let sock = PathBuf::from(state).join("hsind.sock");
    let mut s = match UnixStream::connect(&sock) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("tidak bisa menyambung: {}", e);
            return 3;
        }
    };
    let _ = s.set_read_timeout(Some(Duration::from_secs(20)));
    let id = format!("c{}", std::process::id());
    if s.write_all(format!("HSIN1 {} {}\n", id, args.join(" ")).as_bytes()).is_err() {
        return 3;
    }
    let mut buf = Vec::new();
    let _ = s.read_to_end(&mut buf);
    match decode_reply(&String::from_utf8_lossy(&buf)) {
        Some((_, Ok(body))) => {
            print!("{}", body);
            0
        }
        Some((_, Err((code, msg)))) => {
            eprintln!("ERR {}: {}", code, msg);
            1
        }
        None => {
            eprintln!("balasan rusak");
            4
        }
    }
}

fn main() {
    let a: Vec<String> = std::env::args().collect();
    let rc = match (a.get(1).map(|s| s.as_str()), a.len()) {
        (Some("serve"), 4) => serve(&a[2], &a[3]),
        (Some("call"), n) if n >= 4 => call(&a[2], &a[3..]),
        _ => {
            eprintln!("pakai: hsind serve <statedir> <commondir> | hsind call <statedir> <perintah...>");
            64
        }
    };
    std::process::exit(rc);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn slot_dilepas_walau_thread_panik() {
        let active = Arc::new(AtomicUsize::new(0));
        let slot = Slot::take(&active);
        assert_eq!(active.load(Ordering::SeqCst), 1);
        let r = std::thread::spawn(move || {
            let _slot = slot;
            panic!("sengaja");
        })
        .join();
        assert!(r.is_err());
        assert_eq!(active.load(Ordering::SeqCst), 0);
    }
}
