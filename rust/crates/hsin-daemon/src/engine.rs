//! Pengatur hsind: sensor, deteksi game, penulis node. Keputusan ada di hsin_core::governor.
//!
//! Tanpa game: tidur di inotify. Ada game: tick 100 ms. Node hanya ditulis bila hsind.live ada;
//! tanpa itu (bayangan) keputusan hanya dicatat ke hsind.gov.log.
//! Nilai asli disimpan ke .hsind_prev SEBELUM tulisan pertama dan dipulihkan saat keluar game,
//! Suhsin aktif, layar diam, suhu kritis, daemon berhenti, atau saat start setelah mati paksa.

use hsin_core::adaptmath::own_floor;
use hsin_core::governor::{decide, frame_stats, Action, Config, Sample, State};
use std::fs;
use std::io::Write;
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant, SystemTime};

const TICK: Duration = Duration::from_millis(100);
const NO_FRAME_RELEASE: Duration = Duration::from_secs(5);

/// Satu node sysfs.
pub trait Node {
    fn read(&self) -> Option<String>;
    fn write(&mut self, v: &str) -> std::io::Result<()>;
}

struct FileNode(PathBuf);

impl Node for FileNode {
    fn read(&self) -> Option<String> {
        rd(&self.0)
    }
    fn write(&mut self, v: &str) -> std::io::Result<()> {
        fs::write(&self.0, format!("{}\n", v))
    }
}

fn rd(p: impl AsRef<Path>) -> Option<String> {
    fs::read_to_string(p).ok().map(|s| s.trim().to_string())
}
fn rd_num<T: std::str::FromStr>(p: impl AsRef<Path>) -> Option<T> {
    rd(p)?.parse().ok()
}
fn env_dir(k: &str, def: &str) -> PathBuf {
    std::env::var_os(k).map(PathBuf::from).unwrap_or_else(|| PathBuf::from(def))
}
fn entries(dir: &Path, pred: impl Fn(&str) -> bool) -> Vec<PathBuf> {
    let mut v: Vec<PathBuf> = fs::read_dir(dir)
        .map(|r| r.flatten().filter(|e| pred(&e.file_name().to_string_lossy())).map(|e| e.path()).collect())
        .unwrap_or_default();
    v.sort();
    v
}

fn log(state: &Path, msg: &str) {
    let p = state.join("hsind.gov.log");
    if fs::metadata(&p).map_or(false, |m| m.len() > 256 * 1024) {
        let _ = fs::rename(&p, state.join("hsind.gov.log.1"));
    }
    if let Ok(mut f) = fs::OpenOptions::new().create(true).append(true).open(&p) {
        let now = SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
        let _ = writeln!(f, "{} {}", now, msg);
    }
}

// ---------------------------------------------------------------- penulis node

struct Domain {
    min: PathBuf,
    max: PathBuf,
    freqs: Vec<String>,
    hi: Option<String>,
    lo: Option<String>,
    gpu: bool,
}

impl Domain {
    /// Frekuensi terendah >= pct% (lantai) atau tertinggi <= pct% (batas atas).
    fn freq(&self, pct: u8, ceil: bool) -> Option<u64> {
        let f: Vec<&str> = self.freqs.iter().map(|s| s.as_str()).collect();
        if !ceil {
            return own_floor(pct as i64, &f, self.hi.as_deref(), self.lo.as_deref());
        }
        let all: Vec<u64> = f.iter().filter_map(|x| x.parse().ok()).collect();
        let top = *all.iter().max()?;
        let lim = top / 100 * pct as u64;
        all.iter().copied().filter(|x| *x <= lim).max().or_else(|| all.iter().copied().min())
    }
}

fn domains() -> Vec<Domain> {
    let mut out = Vec::new();
    let words = |p: PathBuf| rd(p).map(|s| s.split_whitespace().map(String::from).collect::<Vec<_>>()).unwrap_or_default();
    for p in entries(&env_dir("HSIN_SYS_CPUFREQ", "/sys/devices/system/cpu/cpufreq"), |n| n.starts_with("policy")) {
        let freqs = words(p.join("scaling_available_frequencies"));
        if !freqs.is_empty() {
            out.push(Domain { min: p.join("scaling_min_freq"), max: p.join("scaling_max_freq"), freqs, hi: rd(p.join("cpuinfo_max_freq")), lo: rd(p.join("cpuinfo_min_freq")), gpu: false });
        }
    }
    let is_gpu = |n: &str| ["gpu", "mali", "kgsl", "ged", "pvr", "3d0"].iter().any(|k| n.contains(k));
    if let Some(g) = entries(&env_dir("HSIN_SYS_DEVFREQ", "/sys/class/devfreq"), is_gpu).into_iter().next() {
        let freqs = words(g.join("available_frequencies"));
        if !freqs.is_empty() {
            out.push(Domain { min: g.join("min_freq"), max: g.join("max_freq"), freqs, hi: None, lo: None, gpu: true });
        }
    }
    out
}

struct Writer {
    state: PathBuf,
    saved: Vec<(PathBuf, String)>,
    stopped: Vec<i32>,
}

impl Writer {
    fn prev(&self) -> PathBuf {
        self.state.join(".hsind_prev")
    }

    /// Sisa sesi yang tidak sempat dipulihkan (daemon dibunuh paksa).
    fn recover(state: &Path) {
        let mut w = Writer { state: state.to_path_buf(), saved: Vec::new(), stopped: Vec::new() };
        for line in rd(w.prev()).unwrap_or_default().lines() {
            if let Some((p, v)) = line.split_once('|') {
                w.saved.push((PathBuf::from(p), v.to_string()));
            }
        }
        w.stopped = rd(state.join(".hsind_stopped")).unwrap_or_default().split_whitespace().filter_map(|x| x.parse().ok()).collect();
        if !w.saved.is_empty() || !w.stopped.is_empty() {
            log(state, "memulihkan sisa sesi sebelumnya");
            w.restore();
        }
    }

    fn set(&mut self, path: &Path, val: u64) {
        let mut n = FileNode(path.to_path_buf());
        let Some(cur) = n.read() else { return };
        if cur == val.to_string() {
            return;
        }
        if !self.saved.iter().any(|s| s.0 == path) {
            self.saved.push((path.to_path_buf(), cur));
            let body: String = self.saved.iter().map(|(p, v)| format!("{}|{}\n", p.display(), v)).collect();
            if fs::write(self.prev(), body).is_err() {
                self.saved.pop();
                return; // tidak bisa menyimpan nilai asli = tidak menulis
            }
        }
        let _ = n.write(&val.to_string());
        if n.read().as_deref() != Some(val.to_string().as_str()) {
            log(&self.state, &format!("ditolak kernel: {} <- {}", path.display(), val));
        }
    }

    fn original(&self, path: &Path) -> Option<u64> {
        self.saved.iter().find(|s| s.0 == path)?.1.parse().ok()
    }

    /// Terapkan lantai dan batas (persen). 0 / 100 = nilai asli.
    fn apply(&mut self, doms: &[Domain], cpu: u8, gpu: u8, cap: u8) {
        for d in doms {
            let pct = if d.gpu { gpu } else { cpu };
            let orig_max = self.original(&d.max).or_else(|| rd_num(&d.max));
            let max = if cap < 100 { d.freq(cap, true).map(|c| orig_max.map_or(c, |o| o.min(c))) } else { self.original(&d.max) };
            if let Some(m) = max {
                // turunkan min dulu kalau batas baru di bawahnya
                if rd_num::<u64>(&d.min).map_or(false, |v| v > m) {
                    self.set(&d.min, m);
                }
                self.set(&d.max, m);
            }
            let ceil = rd_num::<u64>(&d.max);
            let min = if pct > 0 { d.freq(pct, false) } else { self.original(&d.min) };
            if let Some(v) = min {
                self.set(&d.min, ceil.map_or(v, |c| v.min(c)));
            }
        }
    }

    /// Hentikan governor lain supaya hanya ada satu penulis.
    fn freeze(&mut self) {
        for name in ["uperf", "fas-rs"] {
            for pid in pidof(name) {
                if !self.stopped.contains(&pid) && unsafe { libc::kill(pid, libc::SIGSTOP) } == 0 {
                    self.stopped.push(pid);
                }
            }
        }
        let body: Vec<String> = self.stopped.iter().map(|p| p.to_string()).collect();
        let _ = fs::write(self.state.join(".hsind_stopped"), body.join(" "));
    }

    fn holding(&self) -> bool {
        !self.saved.is_empty() || !self.stopped.is_empty()
    }

    fn restore(&mut self) {
        // max dulu supaya min asli tidak terjepit batas sementara
        self.saved.sort_by_key(|s| !s.0.to_string_lossy().contains("max"));
        for (p, v) in self.saved.drain(..) {
            let _ = FileNode(p).write(&v);
        }
        for pid in self.stopped.drain(..) {
            unsafe { libc::kill(pid, libc::SIGCONT) };
        }
        let _ = fs::remove_file(self.prev());
        let _ = fs::remove_file(self.state.join(".hsind_stopped"));
    }
}

fn pidof(name: &str) -> Vec<i32> {
    Command::new("pidof")
        .arg(name)
        .stderr(Stdio::null())
        .output()
        .map(|o| String::from_utf8_lossy(&o.stdout).split_whitespace().filter_map(|x| x.parse().ok()).filter(|p| *p > 1).collect())
        .unwrap_or_default()
}

// ---------------------------------------------------------------- sensor

struct Sensors {
    soc: Vec<PathBuf>,
    batt: PathBuf,
    load: Option<PathBuf>,
}

impl Sensors {
    fn new() -> (Self, Option<i32>, Option<i32>) {
        let zones = entries(&env_dir("SYSFS_THERMAL_PREFIX", "/sys/class/thermal"), |n| n.starts_with("thermal_zone"));
        let soc: Vec<PathBuf> = zones
            .into_iter()
            .filter(|z| {
                let t = rd(z.join("type")).unwrap_or_default().to_ascii_lowercase();
                ["cpu", "gpu", "soc", "core", "ape", "cluster", "tsens", "mtktsap"].iter().any(|k| t.contains(k))
            })
            .collect();
        let (mut passive, mut critical): (Option<i32>, Option<i32>) = (None, None);
        for z in &soc {
            for tf in entries(z, |n| n.starts_with("trip_point_") && n.ends_with("_type")) {
                let temp = PathBuf::from(tf.to_string_lossy().trim_end_matches("_type").to_string() + "_temp");
                let Some(v) = rd_num::<i32>(temp).filter(|v| (60_000..=110_000).contains(v)) else { continue };
                match rd(&tf).as_deref() {
                    Some("passive") => passive = Some(passive.map_or(v, |p| p.min(v))),
                    Some("critical") => critical = Some(critical.map_or(v, |p| p.min(v))),
                    _ => {}
                }
            }
        }
        let batt = env_dir("SYSFS_POWER_PREFIX", "/sys/class/power_supply").join("battery");
        let devfreq = env_dir("HSIN_SYS_DEVFREQ", "/sys/class/devfreq");
        let load = entries(&devfreq, |n| n.contains("gpu") || n.contains("mali"))
            .into_iter()
            .flat_map(|g| [g.join("load"), g.join("utilization")])
            .find(|p| p.exists());
        (Sensors { soc, batt, load }, passive.map(|p| p - 5000), critical)
    }

    fn temp_mc(&self) -> Option<i32> {
        self.soc
            .iter()
            .filter_map(|z| rd_num::<i32>(z.join("temp")))
            .map(|v| if v < 1000 { v * 1000 } else { v })
            .filter(|v| (1000..=110_000).contains(v))
            .max()
    }

    fn gpu_busy(&self) -> Option<u8> {
        let s = rd(self.load.as_ref()?)?;
        let n: u8 = s.split(|c: char| !c.is_ascii_digit()).next()?.parse().ok()?;
        (n <= 100).then_some(n)
    }
}

/// Timestamp frame untuk `pkg` dari fpsd.out; None bila basi/idle/paket lain.
fn frames(state: &Path, pkg: &str) -> Option<(Vec<i64>, SystemTime)> {
    let p = state.join("fpsd.out");
    let written = fs::metadata(&p).ok()?.modified().ok()?;
    if written.elapsed().map_or(false, |e| e > Duration::from_secs(2)) {
        return None;
    }
    let text = fs::read_to_string(p).ok()?;
    let mut ok = false;
    let mut ts = None;
    for l in text.lines() {
        if let Some(v) = l.strip_prefix("pkg=") {
            if v != pkg {
                return None;
            }
        } else if l == "status=ok" {
            ok = true;
        } else if let Some(v) = l.strip_prefix("lat=") {
            ts = Some(v.split_whitespace().filter_map(|x| x.parse().ok()).collect());
        }
    }
    ts.filter(|_| ok).map(|t| (t, written))
}

/// Target FPS: batas yang dipasang untuk game ini, lalu hasil ukur, dibatasi refresh layar.
/// Tidak diketahui = 30, supaya game yang dikunci 30 tidak didorong terus-menerus.
fn target_fps(state: &Path, pkg: &str) -> f32 {
    let opts = rd(state.join("game_opts.conf")).unwrap_or_default();
    let get = |k: &str| {
        let key = format!("{}:{}=", pkg, k);
        opts.lines().filter_map(|l| l.strip_prefix(key.as_str())).last().and_then(|v| v.trim().parse::<f32>().ok()).filter(|v| *v >= 20.0)
    };
    let t = get("fps").or_else(|| get("fps_auto")).unwrap_or(30.0);
    let rmax = rd(state.join("device_profile.env"))
        .and_then(|s| s.lines().find_map(|l| l.strip_prefix("REFRESH_MAX=").and_then(|v| v.trim().parse::<f32>().ok())));
    rmax.filter(|r| *r >= 30.0).map_or(t, |r| t.min(r))
}

// ---------------------------------------------------------------- loop

fn valid_pkg(s: String) -> Option<String> {
    hsin_core::fpsd::valid_pkg(&s)
}

/// `engine=fasrs` di hsind.conf: fas-rs yang menulis frekuensi, hsind hanya mengamati. Bawaan: governor
/// hsind sendiri (proses fas-rs yang hidup belum membuktikan dia bekerja di kernel itu).
fn fasrs_writes(conf: &str) -> bool {
    conf.lines().rev().find_map(|l| l.strip_prefix("engine=")).map(str::trim) == Some("fasrs")
}

struct Watch(libc::c_int);

impl Watch {
    fn new(dir: &Path) -> Watch {
        let fd = unsafe { libc::inotify_init1(libc::IN_NONBLOCK | libc::IN_CLOEXEC) };
        if let Ok(c) = std::ffi::CString::new(dir.as_os_str().as_bytes()) {
            unsafe { libc::inotify_add_watch(fd, c.as_ptr(), libc::IN_CREATE | libc::IN_MOVED_TO | libc::IN_DELETE) };
        }
        Watch(fd)
    }
    /// Tidur sampai ada berkas muncul/hilang di statedir atau `wake` terbaca (sinyal berhenti).
    /// Batas 30 dtk hanya cadangan bila inotify tidak jalan.
    fn wait(&self, wake: libc::c_int) {
        let mut p = [libc::pollfd { fd: self.0, events: libc::POLLIN, revents: 0 }, libc::pollfd { fd: wake, events: libc::POLLIN, revents: 0 }];
        unsafe { libc::poll(p.as_mut_ptr(), 2, 30_000) };
        let mut sink = [0u8; 1024];
        while unsafe { libc::read(self.0, sink.as_mut_ptr() as *mut libc::c_void, sink.len()) } > 0 {}
    }
}

struct Session {
    pkg: String,
    cfg: Config,
    conf: String,
    st: State,
    want: (u8, u8, u8),
    observe: bool,
    started: Instant,
    last_frame: Instant,
    last_ts: i64,
    /// waktu fpsd.out yang pertama kali memuat frame terakhir
    last_written: SystemTime,
    second: Instant,
}

pub fn run(state: &Path, common: &Path, stop: &AtomicBool, wake: libc::c_int) {
    Writer::recover(state);
    let watch = Watch::new(state);
    let mut w = Writer { state: state.to_path_buf(), saved: Vec::new(), stopped: Vec::new() };
    let mut doms = Vec::new();
    let mut sensors = None;
    let mut ses: Option<Session> = None;
    let fast = state.join("fpsd.fast");
    let mut was_live = false;
    while !stop.load(Ordering::SeqCst) {
        // Suhsin memegang frekuensi = hsind lepas tangan
        let ovd = [".ovd_active", ".ovd_prev", ".hsind_hold"].iter().any(|f| state.join(f).exists());
        let pkg = rd(state.join(".gh_active")).and_then(valid_pkg).filter(|_| !ovd);
        if ses.as_ref().map(|s| &s.pkg) != pkg.as_ref() {
            if let Some(s) = ses.as_ref() {
                log(state, &format!("{} selesai: semua dilepas{}", s.pkg, if ovd { " (Suhsin mengambil alih)" } else { "" }));
            }
            w.restore();
            ses = None;
            let _ = fs::remove_file(&fast);
        }
        let Some(pkg) = pkg else {
            // .ovd_active dihapus juga memicu inotify, jadi tidak perlu polling pendek
            watch.wait(wake);
            continue;
        };
        let now = Instant::now();
        if ses.is_none() {
            doms = domains();
            let (sn, soft, crit) = Sensors::new();
            sensors = Some(sn);
            let conf = rd(state.join("hsind.conf")).unwrap_or_default();
            let mut cfg = Config { target_fps: target_fps(state, &pkg), soft_mc: soft, crit_mc: crit, ..Config::default() };
            cfg.apply(&conf);
            let observe = fasrs_writes(&conf);
            let _ = fs::write(&fast, "1\n");
            let _ = Command::new("sh")
                .arg(common.join("hud_sample.sh"))
                .args(["--fpsd", &pkg])
                .env("HSIN_STATE_DIR", state)
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .status();
            log(state, &format!("game {} target={} soft={:?} crit={:?} mesin={}", pkg, cfg.target_fps, soft, crit, if observe { "fas-rs (hsind mengamati)" } else { "hsind" }));
            ses = Some(Session { pkg: pkg.clone(), cfg, conf, st: State::default(), want: (0, 0, 100), observe, started: now, last_frame: now, last_ts: 0, last_written: SystemTime::UNIX_EPOCH, second: now - Duration::from_secs(1) });
        }
        let (Some(s), Some(sn)) = (ses.as_mut(), sensors.as_ref()) else { continue };
        let live = state.join("hsind.live").exists() && !s.observe;
        if was_live != live {
            if !live {
                w.restore();
            }
            s.st = State::default();
            s.want = (0, 0, 100);
            was_live = live;
        }
        if now.duration_since(s.second) >= Duration::from_secs(1) {
            s.second = now;
            // fpsd hanya mengukur selama berkas paketnya segar
            let _ = fs::write(state.join("fpsd.pkg"), format!("{}\n", s.pkg));
            let conf = rd(state.join("hsind.conf")).unwrap_or_default();
            if conf != s.conf {
                s.conf = conf;
                s.cfg.apply(&s.conf);
            }
            s.cfg.target_fps = target_fps(state, &s.pkg);
        }
        let ts = frames(state, &s.pkg);
        // macet = fpsd menulis LAGI (>500 ms kemudian) dan tetap tidak ada frame baru.
        // Berkas yang sekadar telat ditulis (dump lambat saat game berat) bukan macet.
        let mut stalled_ms = 0;
        if let Some((t, written)) = ts.as_ref() {
            if let Some(last) = t.last().copied() {
                if last != s.last_ts {
                    s.last_ts = last;
                    s.last_written = *written;
                    s.last_frame = now;
                }
                stalled_ms = written.duration_since(s.last_written).map_or(0, |d| d.as_millis() as u32);
            }
        }
        // frame tidak bertambah > 5 dtk (layar mati/diam) = lepas semuanya
        let quiet = now.duration_since(s.last_frame);
        if quiet >= NO_FRAME_RELEASE && now.duration_since(s.started) >= NO_FRAME_RELEASE {
            if w.holding() {
                log(state, "tidak ada frame 5 dtk: dilepas");
                w.restore();
            }
            s.st = State::default();
            s.want = (0, 0, 100);
            std::thread::sleep(Duration::from_secs(1));
            continue;
        }
        let stat = ts.as_ref().and_then(|(t, _)| frame_stats(t, s.cfg.window_ms));
        let (fps, worst) = match stat {
            Some(_) if stalled_ms > 500 => (Some(0.0), stalled_ms),
            Some((f, g)) => (Some(f), g),
            None => (None, 0),
        };
        let sample = Sample {
            fps,
            worst_ms: worst,
            gpu_busy: sn.gpu_busy(),
            temp_mc: sn.temp_mc(),
            batt_dc: rd_num(sn.batt.join("temp")),
            charging: rd(sn.batt.join("status")).as_deref() == Some("Charging"),
        };
        for a in decide(&mut s.st, &sample, &s.cfg, now.duration_since(s.started).as_millis() as u64) {
            log(state, &format!("{}{:?} fps={:?} suhu={:?} batt={:?}", if live { "" } else { "WOULD " }, a, sample.fps.map(|f| f.round()), sample.temp_mc, sample.batt_dc));
            match a {
                Action::Floor { cpu, gpu } => {
                    s.want.0 = cpu;
                    s.want.1 = gpu;
                }
                Action::Cap { pct } => s.want.2 = pct,
                Action::Restore => {
                    s.want = (0, 0, 100);
                    w.restore();
                    continue;
                }
            }
            if live {
                if !w.holding() {
                    w.freeze();
                }
                w.apply(&doms, s.want.0, s.want.1, s.want.2);
            }
        }
        std::thread::sleep(TICK);
    }
    w.restore();
    let _ = fs::remove_file(&fast);
}
