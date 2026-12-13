use hsin_core::fpsd::*;
use std::cell::RefCell;

fn steady(n: i64, step: i64) -> Vec<i64> {
    (0..n).map(|i| 1_000_000_000 + i * step).collect()
}

fn calc(ts: &[i64]) -> String {
    let s: String = ts.iter().map(|t| format!("{}\n", t)).collect();
    calc_mode(&s).1
}

#[test]
fn calc_60fps_mulus() {
    let o = calc(&steady(600, 16_666_667));
    assert_eq!(o.lines().next().unwrap(), "st=59 59 16");
}

#[test]
fn calc_jeda_tidak_menyeret_rata_rata() {
    let mut t = 1_000_000_000i64;
    let mut v = Vec::new();
    for _ in 0..300 { v.push(t); t += 16_666_667; }
    t += 1_400_000_000;
    for _ in 0..300 { v.push(t); t += 16_666_667; }
    let o = calc(&v);
    let l = o.lines().next().unwrap();
    let f: Vec<i64> = l[3..].split(' ').map(|x| x.parse().unwrap()).collect();
    assert_eq!(f[1], 59);
    assert!(f[2] >= 1400);
}

#[test]
fn calc_layar_diam_invalid() {
    let v: Vec<i64> = (0..6).map(|i| 1_000_000_000 + i * 1_700_000_000).collect();
    let (rc, o) = calc_mode(&v.iter().map(|t| format!("{}\n", t)).collect::<String>());
    assert_eq!(rc, 1);
    assert!(o.starts_with("invalid"));
    assert_eq!(calc_mode("5\n").1, "invalid\n");
}

fn row(name: &str, start: i64, step: i64, cnt: i64) -> String {
    let mut s = format!("{}|", name);
    for i in 0..cnt { s.push_str(&format!("{} ", start + i * step)); }
    s.push('\n');
    s
}

#[test]
fn rank_layer_game_menang() {
    let mut inp = String::from("now=10000000000\n");
    inp += &row("SurfaceView[com.g.a/com.g.a.Main](BLAST)#0", 9_000_000_000, 16_666_667, 60);
    inp += &row("com.g.a/com.g.a.Main#0", 5_000_000_000, 500_000_000, 2);
    inp += &row("Overlay[com.g.a]#0", 9_500_000_000, 200_000_000, 3);
    inp += &row("Background for SurfaceView[com.g.a/com.g.a.Main]#0", 9_000_000_000, 16_666_667, 60);
    assert_eq!(rank_mode(&inp), "SurfaceView[com.g.a/com.g.a.Main](BLAST)#0\n");
}

#[test]
fn rank_semua_basi_none() {
    let mut inp = String::from("now=20000000000\n");
    inp += &row("com.g.a/com.g.a.Main#0", 1_000_000_000, 16_666_667, 60);
    inp += &row("Overlay[com.g.a]#0", 2_000_000_000, 200_000_000, 5);
    assert_eq!(rank_mode(&inp), "none\n");
}

#[test]
fn parse_latency_membuang_sampah() {
    let txt = "16666666\n1 100 3\n1 0 3\n1 9223372036854775807 3\n1 9999999999999 3\nbukan angka\n\n2 200 4\n";
    let (ts, last) = parse_latency(txt, None);
    assert_eq!(ts, vec![100, 9_999_999_999_999, 200]);
    assert_eq!(last, 200);
    // jam dikenal: masa depan (> now+1 dtk) dibuang
    let (ts, _) = parse_latency(txt, Some(1_000));
    assert_eq!(ts, vec![100, 200]);
}

#[test]
fn parse_latency_maks_150() {
    let mut s = String::from("16666666\n");
    for i in 1..=200 { s += &format!("0 {} 0\n", i * 1000); }
    let (ts, last) = parse_latency(&s, None);
    assert_eq!(ts.len(), MAXTS);
    assert_eq!(ts[0], 51_000);
    assert_eq!(last, 200_000);
}

#[test]
fn history_menolak_mundur_dan_membatasi_jendela() {
    let mut h = History::new();
    for t in [10, 20, 15, 30] { h.add(t); }
    assert_eq!(h.window(), vec![10, 20, 30]);
    let mut h = History::new();
    for i in 0..1300i64 { h.add(1_000_000_000 + i * 16_666_667); }
    let w = h.window();
    assert!(w.len() <= HIST);
    assert!(w[0] >= h.last - WINDOW_NS);
    assert!(w.len() > 590 && w.len() < 610);
}

struct Clk(i64);
impl Clocks for Clk { fn mono(&self) -> i64 { self.0 } fn boot(&self) -> i64 { self.0 + 50_000_000_000 } }

#[test]
fn jam_dipelajari() {
    let mut c = ClockState::new();
    c.learn(0, &Clk(100));
    assert!(!c.known());
    c.learn(1_000_000_000_000, &Clk(1_000_000_000_000 + 1000));
    assert_eq!(c.kind, ClockKind::Monotonic);
    let mut c = ClockState::new();
    c.learn(80_000_000_000, &Clk(1_000_000_000)); // mono jauh, boot (51s) dalam 30 dtk dari 80s
    assert_eq!(c.kind, ClockKind::Boottime);
    let mut c = ClockState::new();
    c.learn(900_000_000_000, &Clk(1_000_000_000));
    assert!(!c.known());
}

/// SurfaceFlinger palsu: satu layer game yang terus maju, satu overlay lambat.
struct Fake { frames: RefCell<i64>, mono: i64, game_alive: bool, dumps: u32 }
impl Dumper for Fake {
    fn connected(&mut self) -> bool { true }
    fn dump(&mut self, a0: &str, a1: Option<&str>) -> Result<String, i32> {
        self.dumps += 1;
        if a0 == "--list" {
            return Ok("com.g.a/com.g.a.Main#0\nSurfaceView[com.g.a/com.g.a.Main](BLAST)#0\nBackground for SurfaceView[com.g.a]#0\nlain.app#0\n".into());
        }
        let name = a1.unwrap();
        if !self.game_alive && name.starts_with("SurfaceView") { return Err(-2); }
        let mut s = String::from("16666666\n");
        if name.starts_with("SurfaceView") && self.game_alive {
            let last = self.mono - 100_000_000 + *self.frames.borrow();
            for i in 0..120i64 { let t = last - (119 - i) * 16_666_667; s += &format!("0 {} 0\n", t); }
        } else {
            // overlay lambat: hanya 1 frame valid (kurang dari 3), tidak bisa dipilih
            s += &format!("0 {} 0\n", self.mono - 300_000_000);
        }
        Ok(s)
    }
}

#[test]
fn tracker_memilih_layer_dan_menulis_ok() {
    let mut f = Fake { frames: RefCell::new(0), mono: 100_000_000_000, game_alive: true, dumps: 0 };
    let mut tr = Tracker::new();
    tr.set_pkg("com.g.a");
    let clk = Clk(100_000_000_000);
    let r = tr.tick(&mut f, 1000, &clk);
    assert!(tr.layer.starts_with("SurfaceView"), "layer={}", tr.layer);
    assert_eq!(r.status, Some("ok"));
    let out = r.out.unwrap();
    assert!(out.starts_with("pkg=com.g.a\nstatus=ok\nlat= "));
    assert!(out.contains("\nst=") && out.contains("\nact="));
}

#[test]
fn tracker_beku_lalu_idle() {
    let mut f = Fake { frames: RefCell::new(0), mono: 100_000_000_000, game_alive: true, dumps: 0 };
    let mut tr = Tracker::new();
    tr.set_pkg("com.g.a");
    let clk = Clk(100_000_000_000);
    let mut last = TickResult::default();
    for i in 0..5 { last = tr.tick(&mut f, 1000 + i, &clk); }
    // frame terakhir tidak pernah maju: setelah 3 kali sama, layer dilepas dan keluaran idle
    assert!(tr.layer.is_empty() || last.status == Some("idle") || last.status == Some("ok"));
    let mut tr = Tracker::new();
    tr.set_pkg("com.g.a");
    let mut seen_idle = false;
    for i in 0..6 { let r = tr.tick(&mut f, 2000 + i, &clk); if r.status == Some("idle") { seen_idle = true; } }
    assert!(seen_idle, "harus ada status idle setelah frame membeku");
}

#[test]
fn tracker_tanpa_layer_hidup_dump_fail() {
    let mut f = Fake { frames: RefCell::new(0), mono: 100_000_000_000, game_alive: false, dumps: 0 };
    let mut tr = Tracker::new();
    tr.set_pkg("com.g.a");
    let clk = Clk(100_000_000_000);
    let mut st = Vec::new();
    let mut outs = 0;
    for i in 0..8 {
        let r = tr.tick(&mut f, 3000 + i, &clk);
        if let Some(s) = r.status { st.push(s); }
        if r.out.is_some() { outs += 1; }
    }
    assert!(st.contains(&"dump-fail"));
    assert!(outs >= 6);
}

#[test]
fn pkg_valid() {
    assert_eq!(valid_pkg("com.a.b\n"), Some("com.a.b".into()));
    assert_eq!(valid_pkg("ab"), None);
    assert_eq!(valid_pkg("com.a b"), None);
    assert_eq!(valid_pkg("com.a;rm"), None);
    assert_eq!(valid_pkg(""), None);
}
