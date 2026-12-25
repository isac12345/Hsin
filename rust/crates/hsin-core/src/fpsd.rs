//! Logika daemon FPS (port `native/hsin-fpsd.c`): statistik jendela, pemilihan layer, pelacak per detik.
//! Semua yang bisa diuji di host ada di sini; hanya akses binder/berkas yang tinggal di crate `hsin-fpsd`.
//! Angka sengaja sama persis dengan versi C (pembagian bilangan bulat, pemotongan `(int)(m*0.99)`).

pub const MAXTS: usize = 150;
pub const HIST: usize = 1200;
pub const WINDOW_NS: i64 = 10_000_000_000;
pub const IDLE_NS: i64 = 1_000_000_000;
pub const FRESH_NS: i64 = 3_000_000_000;
pub const RATE_WIN_NS: i64 = 2_000_000_000;
pub const MIN_DT_NS: i64 = 2_000_000;
pub const MIN_ACTIVE: usize = 8;
pub const MAXCAND: usize = 16;
pub const REPICK_SECS: i64 = 15;

/// Jam yang dipakai `actualPresentTime`: dipelajari dari layer hidup.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ClockKind {
    Unknown,
    Monotonic,
    Boottime,
}

/// Sumber waktu (diganti pada uji).
pub trait Clocks {
    fn mono(&self) -> i64;
    fn boot(&self) -> i64;
}

#[derive(Debug, Clone, Copy)]
pub struct ClockState {
    pub kind: ClockKind,
}

impl ClockState {
    pub fn new() -> Self {
        ClockState { kind: ClockKind::Unknown }
    }
    pub fn known(&self) -> bool {
        matches!(self.kind, ClockKind::Monotonic | ClockKind::Boottime)
    }
    /// `now_ns()` bila jam sudah dikenal, selain itu `None`.
    pub fn now(&self, c: &dyn Clocks) -> Option<i64> {
        match self.kind {
            ClockKind::Monotonic => Some(c.mono()),
            ClockKind::Boottime => Some(c.boot()),
            ClockKind::Unknown => None,
        }
    }
    /// Pelajari jam dari timestamp frame terakhir (selisih <= 30 dtk dari jam itu).
    pub fn learn(&mut self, last: i64, c: &dyn Clocks) {
        if self.kind != ClockKind::Unknown || last <= 0 {
            return;
        }
        let m = c.mono();
        let b = c.boot();
        if (m - last).abs() <= 30_000_000_000 {
            self.kind = ClockKind::Monotonic;
        } else if b != 0 && (b - last).abs() <= 30_000_000_000 {
            self.kind = ClockKind::Boottime;
        }
    }
}

impl Default for ClockState {
    fn default() -> Self {
        Self::new()
    }
}

/// Ambil kolom ke-2 (actualPresentTime) dari keluaran `--latency`. Baris pertama (periode) dilewati,
/// nilai nol/INT64_MAX/masa depan dibuang. Return (timestamp maks MAXTS terakhir, yang terbaru).
pub fn parse_latency(txt: &str, now_if_known: Option<i64>) -> (Vec<i64>, i64) {
    let cap = now_if_known.map(|n| n + 1_000_000_000);
    let mut ts: Vec<i64> = Vec::new();
    let mut last = 0i64;
    for (i, line) in txt.split('\n').enumerate() {
        if i == 0 || line.is_empty() {
            continue;
        }
        let mut it = line.split_whitespace();
        let (a, b, c) = (it.next(), it.next(), it.next());
        let (Some(a), Some(b), Some(c)) = (a, b, c) else { continue };
        if a.parse::<i64>().is_err() || c.parse::<i64>().is_err() {
            continue;
        }
        let Ok(b) = b.parse::<i64>() else { continue };
        if b > 0 && b != i64::MAX && cap.map_or(true, |c| b <= c) {
            if ts.len() == MAXTS {
                ts.remove(0);
            }
            ts.push(b);
            last = b;
        }
    }
    (ts, last)
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct Stats {
    pub p1: i64,
    pub avg: i64,
    pub stall_ms: i64,
    pub idle_ms: i64,
    pub active: usize,
}

/// Statistik jendela (lihat komentar versi C): jeda > 1 dtk tidak ikut rata-rata, tetap tampil sebagai stall.
/// `None` bila frame aktif < MIN_ACTIVE; isi `Stats` tetap dikembalikan lewat `calc_stats_full`.
pub fn calc_stats_full(t: &[i64]) -> (bool, Stats) {
    let mut dt: Vec<i64> = Vec::new();
    let (mut sum, mut maxd, mut idle) = (0i64, 0i64, 0i64);
    for i in 1..t.len() {
        let d = t[i] - t[i - 1];
        if d <= 0 {
            continue;
        }
        if d > maxd {
            maxd = d;
        }
        if d > IDLE_NS {
            idle += d;
            continue;
        }
        if d < MIN_DT_NS {
            continue;
        }
        if dt.len() < HIST {
            dt.push(d);
        }
        sum += d;
    }
    let m = dt.len();
    let mut s = Stats { stall_ms: maxd / 1_000_000, idle_ms: idle / 1_000_000, active: m, ..Default::default() };
    if m < MIN_ACTIVE || sum <= 0 {
        return (false, s);
    }
    dt.sort_unstable();
    let mut idx = (m as f64 * 0.99) as usize;
    if idx < 1 {
        idx = 1;
    }
    if idx > m {
        idx = m;
    }
    s.p1 = 1_000_000_000 / dt[idx - 1];
    s.avg = (m as i64) * 1_000_000_000 / sum;
    (true, s)
}

pub fn calc_stats(t: &[i64]) -> Option<Stats> {
    let (ok, s) = calc_stats_full(t);
    ok.then_some(s)
}

/// Riwayat frame lintas dump (cincin HIST).
pub struct History {
    buf: Vec<i64>,
    n: usize,
    pos: usize,
    pub last: i64,
}

impl History {
    pub fn new() -> Self {
        History { buf: vec![0; HIST], n: 0, pos: 0, last: 0 }
    }
    pub fn reset(&mut self) {
        self.n = 0;
        self.pos = 0;
        self.last = 0;
    }
    pub fn add(&mut self, t: i64) {
        if t <= self.last {
            return;
        }
        self.last = t;
        self.buf[self.pos] = t;
        self.pos = (self.pos + 1) % HIST;
        if self.n < HIST {
            self.n += 1;
        }
    }
    /// Jendela 10 dtk terakhir (minimal 3 frame dipertahankan).
    pub fn window(&self) -> Vec<i64> {
        let mut start = (self.pos + HIST - self.n) % HIST;
        let mut cnt = self.n;
        let oldest = self.last - WINDOW_NS;
        while cnt > 3 && self.buf[start] < oldest {
            start = (start + 1) % HIST;
            cnt -= 1;
        }
        (0..cnt).map(|i| self.buf[(start + i) % HIST]).collect()
    }
}

impl Default for History {
    fn default() -> Self {
        Self::new()
    }
}

#[derive(Debug, Clone)]
pub struct Cand {
    pub name: String,
    pub last: i64,
    pub score: f64,
    pub rate: f64,
    pub n: usize,
    pub prio: u8,
}

pub fn layer_prio(ln: &str) -> u8 {
    let sv = ln.contains("SurfaceView");
    let bl = ln.contains("BLAST");
    match (sv, bl) {
        (true, true) => 0,
        (true, false) => 1,
        (false, true) => 2,
        _ => 3,
    }
}

pub fn cand_new(name: &str, ts: &[i64], last: i64) -> Cand {
    let k = ts.iter().filter(|t| **t > last - RATE_WIN_NS).count();
    let prio = layer_prio(name);
    let rate = k as f64 * 1e9 / RATE_WIN_NS as f64;
    let w = match prio {
        0 => 1.15,
        1 => 1.10,
        2 => 1.05,
        _ => 1.0,
    };
    Cand { name: name.to_string(), last, score: rate * w, rate, n: ts.len(), prio }
}

pub fn choose_cand(c: &[Cand], now_if_known: Option<i64>) -> Option<usize> {
    let newest = c.iter().map(|x| x.last).max().unwrap_or(0);
    let now = now_if_known.unwrap_or(0);
    let mut best: Option<usize> = None;
    for (i, x) in c.iter().enumerate() {
        if x.n < 3 {
            continue;
        }
        if newest - x.last > FRESH_NS {
            continue;
        }
        if now != 0 && now - x.last > FRESH_NS {
            continue;
        }
        match best {
            None => best = Some(i),
            Some(b) => {
                if x.score > c[b].score || (x.score == c[b].score && x.last > c[b].last) {
                    best = Some(i);
                }
            }
        }
    }
    best
}

/// Mode uji `--calc`: timestamp (maks 8192) dari stdin -> baris keluaran.
pub fn calc_mode(input: &str) -> (i32, String) {
    let all: Vec<i64> = input.split_whitespace().map_while(|t| t.parse::<i64>().ok()).take(8192).collect();
    let n = all.len();
    if n < 2 {
        return (1, "invalid\n".into());
    }
    let last = all[n - 1];
    let mut start = 0usize;
    while start + 3 < n && all[start] < last - WINDOW_NS {
        start += 1;
    }
    let (ok, s) = calc_stats_full(&all[start..]);
    if !ok {
        return (1, format!("invalid active={}\n", s.active));
    }
    (0, format!("st={} {} {}\nact={} {}\n", s.p1, s.avg, s.stall_ms, s.active, s.idle_ms))
}

/// Mode uji `--rank`: baris "now=<ns>" dan "nama|ts ts ...".
pub fn rank_mode(input: &str) -> String {
    let mut cs: Vec<Cand> = Vec::new();
    let mut now: Option<i64> = None;
    for line in input.lines() {
        if cs.len() >= MAXCAND {
            break;
        }
        if let Some(v) = line.strip_prefix("now=") {
            now = Some(v.trim().parse().unwrap_or(0));
            continue;
        }
        let Some(bar) = line.find('|') else { continue };
        let name = &line[..bar];
        let mut ts: Vec<i64> = Vec::new();
        for tok in line[bar + 1..].split_whitespace() {
            let Ok(v) = tok.parse::<i64>() else { break };
            if ts.len() == MAXTS {
                ts.remove(0);
            }
            ts.push(v);
        }
        if ts.len() < 3 {
            continue;
        }
        let last = *ts.last().unwrap();
        cs.push(cand_new(name, &ts, last));
    }
    match choose_cand(&cs, now) {
        Some(b) => format!("{}\n", cs[b].name),
        None => "none\n".into(),
    }
}

/// Dump layanan SurfaceFlinger: `Ok(teks)` atau `Err(kode)` (-1 tidak tersambung, -2 ditolak).
pub trait Dumper {
    fn connected(&mut self) -> bool;
    fn dump(&mut self, a0: &str, a1: Option<&str>) -> Result<String, i32>;
}

#[derive(Debug, Default, PartialEq, Eq)]
pub struct TickResult {
    /// isi baru fpsd.out
    pub out: Option<String>,
    /// isi baru fpsd.status (tanpa baris baru)
    pub status: Option<&'static str>,
}

pub fn idle_out(pkg: &str) -> String {
    format!("pkg={}\nstatus=idle\n", pkg)
}

pub fn ok_out(pkg: &str, win: &[i64], st: &Stats) -> String {
    let mut o = format!("pkg={}\nstatus=ok\nlat=", pkg);
    for t in win {
        o.push(' ');
        o.push_str(&t.to_string());
    }
    o.push('\n');
    o.push_str(&format!("st={} {} {}\nact={} {}\n", st.p1, st.avg, st.stall_ms, st.active, st.idle_ms));
    o
}

/// Keadaan pelacak per game (sama dengan variabel lokal loop `main` versi C).
pub struct Tracker {
    pub cur_pkg: String,
    pub layer: String,
    pub stale: u32,
    pub fail_run: u32,
    /// putaran tanpa frame baru sebelum layer dianggap beku (≈3 dtk; dinaikkan saat mode cepat)
    pub stale_max: u32,
    pub prevlast: i64,
    pub next_pick: i64,
    pub repick_at: i64,
    pub hist: History,
    pub clock: ClockState,
}

impl Tracker {
    pub fn new() -> Self {
        Tracker {
            cur_pkg: String::new(),
            layer: String::new(),
            stale: 0,
            fail_run: 0,
            stale_max: 3,
            prevlast: 0,
            next_pick: 0,
            repick_at: 0,
            hist: History::new(),
            clock: ClockState::new(),
        }
    }

    /// Tidak ada game dipantau (fpsd.pkg kosong/basi).
    pub fn clear_pkg(&mut self) {
        self.cur_pkg.clear();
        self.layer.clear();
    }

    pub fn set_pkg(&mut self, pkg: &str) {
        if self.cur_pkg != pkg {
            self.cur_pkg = pkg.to_string();
            self.layer.clear();
            self.stale = 0;
            self.prevlast = 0;
            self.next_pick = 0;
            self.repick_at = 0;
            self.hist.reset();
        }
    }

    fn gather(&mut self, d: &mut dyn Dumper, pkg: &str, clk: &dyn Clocks) -> Vec<Cand> {
        let mut cs = Vec::new();
        let list = match d.dump("--list", None) {
            Ok(s) if !s.is_empty() => s,
            _ => return cs,
        };
        for ln in list.split('\n') {
            if cs.len() >= MAXCAND {
                break;
            }
            if ln.is_empty() || !ln.contains(pkg) {
                continue;
            }
            if ln.contains("Background for") || ln.contains("Bounds for") {
                continue;
            }
            let name = ln.trim_end_matches(|c| c == '\r' || c == ' ');
            let txt = match d.dump("--latency", Some(name)) {
                Ok(s) if !s.is_empty() => s,
                _ => continue,
            };
            let (ts, last) = parse_latency(&txt, self.clock.now(clk));
            if ts.len() < 3 {
                continue;
            }
            self.clock.learn(last, clk);
            cs.push(cand_new(name, &ts, last));
        }
        cs
    }

    /// Satu putaran per detik. `now_s` = detik epoch. Pemanggil sudah memastikan binder tersambung.
    pub fn tick(&mut self, d: &mut dyn Dumper, now_s: i64, clk: &dyn Clocks) -> TickResult {
        let pkg = self.cur_pkg.clone();
        let due = if self.layer.is_empty() { now_s >= self.next_pick } else { now_s >= self.repick_at };
        if due {
            let cs = self.gather(d, &pkg, clk);
            let bi = choose_cand(&cs, self.clock.now(clk));
            let ci = if self.layer.is_empty() { None } else { cs.iter().position(|c| c.name == self.layer) };
            match bi {
                Some(b) if ci.is_none() || (Some(b) != ci && cs[b].score >= cs[ci.unwrap()].score * 1.3) => {
                    self.layer = cs[b].name.clone();
                    self.hist.reset();
                    self.stale = 0;
                    self.prevlast = 0;
                }
                None if self.layer.is_empty() => self.next_pick = now_s + 3,
                _ => {}
            }
            self.repick_at = now_s + REPICK_SECS;
        }
        let (mut ts, mut last) = (Vec::new(), 0i64);
        let mut frozen = false;
        if !self.layer.is_empty() {
            let l = self.layer.clone();
            if let Ok(txt) = d.dump("--latency", Some(&l)) {
                if !txt.is_empty() {
                    let (t, la) = parse_latency(&txt, self.clock.now(clk));
                    ts = t;
                    last = la;
                }
            }
            if ts.len() < 3 {
                self.layer.clear();
            } else if last == self.prevlast {
                self.stale += 1;
                if self.stale >= self.stale_max {
                    self.layer.clear();
                    self.stale = 0;
                    self.next_pick = 0;
                    frozen = true;
                }
            } else {
                self.stale = 0;
            }
        }
        let mut r = TickResult::default();
        if ts.len() >= 3 {
            self.fail_run = 0;
            self.prevlast = last;
            self.clock.learn(last, clk);
            for t in &ts {
                self.hist.add(*t);
            }
            let win = self.hist.window();
            let (ok, st) = calc_stats_full(&win);
            let stale_clock = self.clock.now(clk).map_or(false, |n| n - self.hist.last > FRESH_NS);
            if !ok || frozen || stale_clock {
                r.out = Some(idle_out(&self.cur_pkg));
                r.status = Some("idle");
            } else {
                r.out = Some(ok_out(&self.cur_pkg, &win, &st));
                r.status = Some("ok");
            }
        } else {
            self.fail_run += 1;
            if self.fail_run == 5 {
                r.status = Some("dump-fail");
            }
            if self.fail_run >= 2 {
                r.out = Some(idle_out(&self.cur_pkg));
            }
        }
        r
    }
}

impl Default for Tracker {
    fn default() -> Self {
        Self::new()
    }
}

/// Nama paket valid untuk fpsd.pkg: hanya alfanumerik, '.', '_', panjang > 2.
pub fn valid_pkg(raw: &str) -> Option<String> {
    let first = raw.lines().next().unwrap_or("");
    let p = first.trim_end();
    if p.len() > 2 && p.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'.' || b == b'_') {
        Some(p.to_string())
    } else {
        None
    }
}
