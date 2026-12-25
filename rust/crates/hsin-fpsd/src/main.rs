//! hsin-fpsd (Rust): daemon pengambil waktu frame. Perilaku dan format berkas sama dengan `native/hsin-fpsd.c`.
//!
//!   hsin-fpsd <dir>         jalan terus; game yang dipantau = isi <dir>/fpsd.pkg (basi > 8 dtk = tidur)
//!   hsin-fpsd --selftest    uji sekali (binder SurfaceFlinger terjangkau?)
//!   hsin-fpsd --calc        (uji host) timestamp ns dari stdin -> statistik jendela 10 dtk
//!   hsin-fpsd --rank        (uji host) "nama|ts ts ..." per baris -> layer terpilih
//!
//! Berkas di <dir>: fpsd.pkg (masuk), fpsd.out, fpsd.status (ok | idle | binder-fail | dump-fail), fpsd.pid

use hsin_core::fpsd::{calc_mode, rank_mode, valid_pkg, Clocks, Dumper, Tracker};
use std::ffi::CString;
use std::fs;
use std::io::{Read, Write};
use std::os::unix::fs::PermissionsExt;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

const OUTBUF: usize = 256 * 1024;

static STOP: AtomicBool = AtomicBool::new(false);
extern "C" fn on_sig(_: libc::c_int) {
    STOP.store(true, Ordering::SeqCst);
}

// ---- binder lewat dlopen (header binder_manager.h tidak ada di semua NDK) ----
type CheckServiceFn = unsafe extern "C" fn(*const libc::c_char) -> *mut libc::c_void;
type DumpFn = unsafe extern "C" fn(*mut libc::c_void, libc::c_int, *mut *const libc::c_char, u32) -> i32;

struct Binder {
    check: Option<CheckServiceFn>,
    dump: Option<DumpFn>,
    sf: *mut libc::c_void,
}

impl Binder {
    fn new() -> Self {
        Binder { check: None, dump: None, sf: std::ptr::null_mut() }
    }

    fn bind_lib(&mut self) -> bool {
        if self.check.is_some() && self.dump.is_some() {
            return true;
        }
        unsafe {
            let name = CString::new("libbinder_ndk.so").unwrap();
            let h = libc::dlopen(name.as_ptr(), libc::RTLD_NOW);
            if h.is_null() {
                return false;
            }
            let c = libc::dlsym(h, CString::new("AServiceManager_checkService").unwrap().as_ptr());
            let d = libc::dlsym(h, CString::new("AIBinder_dump").unwrap().as_ptr());
            if c.is_null() || d.is_null() {
                return false;
            }
            self.check = Some(std::mem::transmute::<*mut libc::c_void, CheckServiceFn>(c));
            self.dump = Some(std::mem::transmute::<*mut libc::c_void, DumpFn>(d));
        }
        true
    }
}

impl Dumper for Binder {
    fn connected(&mut self) -> bool {
        if !self.sf.is_null() {
            return true;
        }
        if !self.bind_lib() {
            return false;
        }
        let name = CString::new("SurfaceFlinger").unwrap();
        self.sf = unsafe { (self.check.unwrap())(name.as_ptr()) };
        !self.sf.is_null()
    }

    fn dump(&mut self, a0: &str, a1: Option<&str>) -> Result<String, i32> {
        if !self.connected() {
            return Err(-1);
        }
        let mut fds = [0 as libc::c_int; 2];
        if unsafe { libc::pipe2(fds.as_mut_ptr(), libc::O_CLOEXEC) } != 0 {
            return Err(-1);
        }
        unsafe {
            libc::fcntl(fds[1], libc::F_SETPIPE_SZ, 1024 * 1024);
        }
        let c0 = CString::new(a0).map_err(|_| -1)?;
        let c1 = match a1 {
            Some(s) => Some(CString::new(s).map_err(|_| -1)?),
            None => None,
        };
        let mut args: Vec<*const libc::c_char> = vec![c0.as_ptr()];
        if let Some(c) = &c1 {
            args.push(c.as_ptr());
        }
        let st = unsafe { (self.dump.unwrap())(self.sf, fds[1], args.as_mut_ptr(), args.len() as u32) };
        unsafe { libc::close(fds[1]) };
        if st != 0 {
            unsafe { libc::close(fds[0]) };
            return Err(-2);
        }
        unsafe { libc::fcntl(fds[0], libc::F_SETFL, libc::O_NONBLOCK) };
        let mut buf = vec![0u8; OUTBUF];
        let mut len = 0usize;
        loop {
            let r = unsafe { libc::read(fds[0], buf.as_mut_ptr().add(len) as *mut libc::c_void, OUTBUF - 1 - len) };
            if r <= 0 {
                break;
            }
            len += r as usize;
            if len >= OUTBUF - 1 {
                break;
            }
        }
        unsafe { libc::close(fds[0]) };
        buf.truncate(len);
        Ok(String::from_utf8_lossy(&buf).into_owned())
    }
}

struct SysClocks;
fn clk_ns(c: libc::clockid_t) -> i64 {
    let mut ts = libc::timespec { tv_sec: 0, tv_nsec: 0 };
    if unsafe { libc::clock_gettime(c, &mut ts) } != 0 {
        return 0;
    }
    ts.tv_sec as i64 * 1_000_000_000 + ts.tv_nsec as i64
}
impl Clocks for SysClocks {
    fn mono(&self) -> i64 {
        clk_ns(libc::CLOCK_MONOTONIC)
    }
    fn boot(&self) -> i64 {
        clk_ns(libc::CLOCK_BOOTTIME)
    }
}

fn now_s() -> i64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0)
}

/// Tulis atomik: berkas .tmp lalu rename (pembaca tidak pernah melihat berkas separuh).
fn write_file(dir: &str, name: &str, content: &str) {
    let path = format!("{}/{}", dir, name);
    let tmp = format!("{}.tmp", path);
    let Ok(mut f) = fs::File::create(&tmp) else { return };
    if f.write_all(content.as_bytes()).is_err() {
        return;
    }
    drop(f);
    let _ = fs::set_permissions(&tmp, fs::Permissions::from_mode(0o644));
    let _ = fs::rename(&tmp, &path);
}

fn read_pkg(dir: &str) -> Option<String> {
    let path = format!("{}/fpsd.pkg", dir);
    let md = fs::metadata(&path).ok()?;
    let mt = md.modified().ok()?.duration_since(UNIX_EPOCH).ok()?.as_secs() as i64;
    if now_s() - mt > 8 {
        return None;
    }
    let raw = fs::read_to_string(&path).ok()?;
    valid_pkg(&raw)
}

/// Nganggur: tidur sampai fpsd.pkg dibuat, diganti, atau ditulis lagi (inotify), bukan bangun tiap 2 dtk.
/// Batas 60 dtk hanya cadangan; bila inotify tidak tersedia, kembali ke polling 2 dtk.
fn wait_pkg(dir: &str) {
    let fd = unsafe { libc::inotify_init1(libc::IN_CLOEXEC) };
    let (Ok(d), Ok(f)) = (CString::new(dir), CString::new(format!("{}/fpsd.pkg", dir))) else { return };
    let watched = fd >= 0 && unsafe { libc::inotify_add_watch(fd, d.as_ptr(), libc::IN_CREATE | libc::IN_MOVED_TO) } >= 0;
    if watched {
        let mask = libc::IN_MODIFY | libc::IN_CLOSE_WRITE | libc::IN_ATTRIB | libc::IN_DELETE_SELF | libc::IN_MOVE_SELF;
        unsafe { libc::inotify_add_watch(fd, f.as_ptr(), mask) };
    }
    // ditulis di antara pembacaan terakhir dan pemasangan watch
    if read_pkg(dir).is_none() {
        // tidak ada yang perlu dirapikan: biarkan SIGTERM/SIGINT langsung mematikan (tanpa celah balapan)
        unsafe {
            libc::signal(libc::SIGTERM, libc::SIG_DFL);
            libc::signal(libc::SIGINT, libc::SIG_DFL);
        }
        let mut p = libc::pollfd { fd, events: libc::POLLIN, revents: 0 };
        unsafe { libc::poll(&mut p, if watched { 1 } else { 0 }, if watched { 60_000 } else { 2_000 }) };
        unsafe {
            libc::signal(libc::SIGTERM, on_sig as *const () as usize);
            libc::signal(libc::SIGINT, on_sig as *const () as usize);
        }
    }
    if fd >= 0 {
        unsafe { libc::close(fd) };
    }
}

fn selftest() -> i32 {
    let mut b = Binder::new();
    if !b.connected() {
        println!("GAGAL: binder SurfaceFlinger tidak terjangkau (SELinux/ROM)");
        return 3;
    }
    match b.dump("--list", None) {
        Ok(s) if !s.is_empty() => {
            println!("OK: binder jalan, {} layer terdaftar", s.bytes().filter(|c| *c == b'\n').count());
            0
        }
        Ok(_) => {
            println!("GAGAL: dump ditolak (kode 0)");
            4
        }
        Err(e) => {
            println!("GAGAL: dump ditolak (kode {})", e);
            4
        }
    }
}

fn stdin_all() -> String {
    let mut s = Vec::new();
    let _ = std::io::stdin().read_to_end(&mut s);
    String::from_utf8_lossy(&s).into_owned()
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    match args.get(1).map(|s| s.as_str()) {
        Some("--selftest") => std::process::exit(selftest()),
        Some("--calc") => {
            let (rc, out) = calc_mode(&stdin_all());
            print!("{}", out);
            std::process::exit(rc);
        }
        Some("--rank") => {
            print!("{}", rank_mode(&stdin_all()));
            return;
        }
        _ => {}
    }
    let dir = args.get(1).cloned().unwrap_or_else(|| "/data/adb/hsin".to_string());
    unsafe {
        libc::signal(libc::SIGTERM, on_sig as *const () as usize);
        libc::signal(libc::SIGINT, on_sig as *const () as usize);
        libc::signal(libc::SIGHUP, libc::SIG_IGN);
    }
    write_file(&dir, "fpsd.pid", &format!("{}\n", std::process::id()));

    let mut binder = Binder::new();
    let mut tr = Tracker::new();
    let clocks = SysClocks;
    while !STOP.load(Ordering::SeqCst) {
        let Some(pkg) = read_pkg(&dir) else {
            tr.clear_pkg();
            wait_pkg(&dir);
            continue;
        };
        tr.set_pkg(&pkg);
        // hsind meminta putaran cepat (jendela 500 ms) selama game
        let fast = std::path::Path::new(&dir).join("fpsd.fast").exists();
        tr.stale_max = if fast { 12 } else { 3 };
        if !binder.connected() {
            write_file(&dir, "fpsd.status", "binder-fail\n");
            unsafe { libc::sleep(5) };
            continue;
        }
        let r = tr.tick(&mut binder, now_s(), &clocks);
        if let Some(o) = r.out {
            write_file(&dir, "fpsd.out", &o);
        }
        if let Some(s) = r.status {
            write_file(&dir, "fpsd.status", &format!("{}\n", s));
        }
        unsafe { libc::usleep(if fast { 250_000 } else { 1_000_000 }) };
    }
}
