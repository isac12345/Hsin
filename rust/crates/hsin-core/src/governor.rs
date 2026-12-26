//! Pengatur hsind (arahan 02). Logika murni: tidak ada I/O, waktu diberikan pemanggil.
//! Lantai dinyatakan dalam persen dari frekuensi tertinggi, Cap = batas maksimum dalam persen.

const LEVEL_PCT: [u8; 4] = [0, 50, 70, 90];
const TOP: u8 = 3;

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Sample {
    /// FPS jendela terakhir; None = frame tidak terbaca.
    pub fps: Option<f32>,
    pub worst_ms: u32,
    pub gpu_busy: Option<u8>,
    pub temp_mc: Option<i32>,
    pub batt_dc: Option<i32>,
    pub charging: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Action {
    Floor { cpu: u8, gpu: u8 },
    Cap { pct: u8 },
    Restore,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Config {
    pub target_fps: f32,
    pub window_ms: u64,
    pub up_windows: u32,
    pub spike_ms: u32,
    pub spike_hold_ms: u64,
    pub calm_ms: u64,
    pub gpu_busy_hi: u8,
    pub load_fps: f32,
    pub load_after_ms: u64,
    pub load_max_ms: u64,
    /// Batas lunak SoC (trip passive - 5C). None = pakai suhu baterai.
    pub soft_mc: Option<i32>,
    pub crit_mc: Option<i32>,
    pub batt_soft_dc: i32,
    pub batt_hard_dc: i32,
    pub batt_crit_dc: i32,
    pub cool_mc: i32,
    pub cap_every_ms: u64,
    pub cap_step: u8,
    pub cap_min: u8,
    /// Dorongan selama ini tanpa FPS naik 10% = dilepas.
    pub give_up_ms: u64,
    /// Jeda tanpa dorongan sesudah menyerah.
    pub rest_ms: u64,
    /// Jeda tanpa dorongan sesudah batas maksimum diturunkan karena panas.
    pub heat_rest_ms: u64,
}

impl Default for Config {
    fn default() -> Self {
        Config {
            target_fps: 60.0, window_ms: 500, up_windows: 2, spike_ms: 100, spike_hold_ms: 1000,
            calm_ms: 8000, gpu_busy_hi: 85, load_fps: 10.0, load_after_ms: 1000, load_max_ms: 60_000,
            soft_mc: None, crit_mc: None, batt_soft_dc: 420, batt_hard_dc: 450, batt_crit_dc: 480,
            cool_mc: 2000, cap_every_ms: 5000, cap_step: 5, cap_min: 70,
            give_up_ms: 20_000, rest_ms: 60_000, heat_rest_ms: 30_000,
        }
    }
}

impl Config {
    /// Berkas `kunci=nilai` (hsind.conf). Kunci tak dikenal atau nilai di luar rentang diabaikan.
    /// Batas keselamatan hanya boleh diperketat.
    pub fn apply(&mut self, text: &str) {
        for line in text.lines() {
            let Some((k, v)) = line.split_once('=') else { continue };
            let Ok(n) = v.trim().parse::<i64>() else { continue };
            let inr = |lo: i64, hi: i64| (lo..=hi).contains(&n);
            match k.trim() {
                "window_ms" if inr(200, 5000) => self.window_ms = n as u64,
                "up_windows" if inr(1, 10) => self.up_windows = n as u32,
                "spike_ms" if inr(50, 1000) => self.spike_ms = n as u32,
                "spike_hold_ms" if inr(200, 5000) => self.spike_hold_ms = n as u64,
                "calm_ms" if inr(1000, 60_000) => self.calm_ms = n as u64,
                "gpu_busy_hi" if inr(50, 100) => self.gpu_busy_hi = n as u8,
                "load_max_ms" if inr(5000, 180_000) => self.load_max_ms = n as u64,
                "batt_soft_dc" if inr(350, 450) => self.batt_soft_dc = n as i32,
                "batt_hard_dc" if inr(380, 470) => self.batt_hard_dc = n as i32,
                "batt_crit_dc" if inr(400, 480) => self.batt_crit_dc = n as i32,
                "cap_min" if inr(50, 100) => self.cap_min = n as u8,
                "give_up_ms" if inr(5000, 120_000) => self.give_up_ms = n as u64,
                "rest_ms" if inr(10_000, 600_000) => self.rest_ms = n as u64,
                "heat_rest_ms" if inr(5000, 120_000) => self.heat_rest_ms = n as u64,
                _ => {}
            }
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct State {
    cpu: u8,
    gpu: u8,
    sent: (u8, u8),
    cap: u8,
    cap_at: Option<u64>,
    bad: u32,
    win_at: Option<u64>,
    calm_since: Option<u64>,
    spike_until: u64,
    in_spike: bool,
    spiked_at: Option<u64>,
    slow_since: Option<u64>,
    critical: bool,
    /// FPS rata-rata bergerak, dalam mili-FPS (0 = belum ada).
    avg: u32,
    push_since: Option<u64>,
    push_base: u32,
    rest_until: u64,
}

impl Default for State {
    fn default() -> Self {
        State { cpu: 0, gpu: 0, sent: (0, 0), cap: 100, cap_at: None, bad: 0, win_at: None, calm_since: None, spike_until: 0, in_spike: false, spiked_at: None, slow_since: None, critical: false, avg: 0, push_since: None, push_base: 0, rest_until: 0 }
    }
}

pub fn decide(st: &mut State, s: &Sample, c: &Config, now: u64) -> Vec<Action> {
    let mut out = Vec::new();

    // kritis: serahkan ke sistem sampai 2C di bawah batas
    let over = |margin_mc: i32| {
        s.batt_dc.map_or(false, |b| b >= c.batt_crit_dc - margin_mc / 100)
            || matches!((s.temp_mc, c.crit_mc), (Some(t), Some(k)) if t >= k - margin_mc)
    };
    if over(0) || (st.critical && over(c.cool_mc)) {
        if !st.critical {
            *st = State { critical: true, ..State::default() };
            out.push(Action::Restore);
        }
        return out;
    }
    st.critical = false;

    // tanpa sensor suhu sama sekali: tidak mendorong apa pun
    if s.temp_mc.is_none() && s.batt_dc.is_none() {
        return out;
    }

    // panas: turunkan batas maksimum bertahap, pulihkan setelah dingin 2C
    let (hot, hard, cool) = match (c.soft_mc, s.temp_mc) {
        (Some(soft), Some(t)) => (t >= soft, false, t <= soft - c.cool_mc),
        _ => match s.batt_dc {
            Some(b) => (b >= c.batt_soft_dc, b >= c.batt_hard_dc, b <= c.batt_soft_dc - c.cool_mc / 100),
            None => (false, false, false),
        },
    };
    let due = st.cap_at.map_or(true, |t| now.saturating_sub(t) >= c.cap_every_ms);
    if due && hot && st.cap > c.cap_min {
        let step = if hard { c.cap_step * 2 } else { c.cap_step };
        st.cap = st.cap.saturating_sub(step).max(c.cap_min);
        st.cap_at = Some(now);
        out.push(Action::Cap { pct: st.cap });
    } else if due && cool && st.cap < 100 {
        st.cap = (st.cap + c.cap_step).min(100);
        st.cap_at = Some(now);
        out.push(Action::Cap { pct: st.cap });
    }

    // tidak mendorong sambil mengerem: selama (dan beberapa saat sesudah) batas diturunkan, lantai dilepas
    if st.cap < 100 {
        st.rest_until = st.rest_until.max(now + c.heat_rest_ms);
    }
    if now < st.rest_until {
        st.cpu = 0;
        st.gpu = 0;
        st.spike_until = 0;
        st.push_since = None;
        if st.sent != (0, 0) {
            st.sent = (0, 0);
            out.push(Action::Floor { cpu: 0, gpu: 0 });
        }
    }

    let Some(fps) = s.fps else {
        st.bad = 0;
        st.calm_since = None;
        st.win_at = None;
        return out;
    };

    let resting = now < st.rest_until;
    // loading: boost, tidak dihitung tersendat
    let mut boost = false;
    let mut entering = false;
    let slow = fps < c.load_fps;
    if slow {
        let since = *st.slow_since.get_or_insert(now);
        let age = now - since;
        boost = age >= c.load_after_ms && age < c.load_after_ms + c.load_max_ms;
        entering = age < c.load_after_ms; // baru masuk loading: jangan turun dulu lalu naik lagi
        st.bad = 0;
        st.calm_since = None;
        st.win_at = None;
    } else {
        st.slow_since = None;
        let now_mfps = (fps * 1000.0) as u32;
        st.avg = if st.avg == 0 { now_mfps } else { (st.avg * 9 + now_mfps) / 10 };
        let spike = s.worst_ms > c.spike_ms;
        if spike {
            // lonjakan baru yang datang lagi sebelum tenang: tahan selama calm_ms, jangan bolak-balik
            let repeat = !st.in_spike && st.spiked_at.map_or(false, |t| now - t < c.calm_ms);
            let hold = if repeat { c.calm_ms } else { c.spike_hold_ms };
            st.spike_until = st.spike_until.max(now + hold);
            st.spiked_at = Some(now);
        }
        st.in_spike = spike;
        let jank = fps < c.target_fps * 0.9;
        if jank {
            st.calm_since = None;
            let start = *st.win_at.get_or_insert(now);
            if now - start >= c.window_ms {
                st.win_at = Some(now);
                st.bad += 1;
                if st.bad >= c.up_windows {
                    st.bad = 0;
                    let (cpu, gpu) = match s.gpu_busy {
                        Some(g) if g > c.gpu_busy_hi => (false, true),
                        Some(_) => (true, false),
                        None => (true, true),
                    };
                    if cpu {
                        st.cpu = (st.cpu + 1).min(TOP);
                    }
                    if gpu {
                        st.gpu = (st.gpu + 1).min(TOP);
                    }
                }
            }
        } else {
            st.bad = 0;
            st.win_at = None;
            let since = *st.calm_since.get_or_insert(now);
            if now - since >= c.calm_ms {
                st.calm_since = Some(now);
                st.cpu = st.cpu.saturating_sub(1);
                st.gpu = st.gpu.saturating_sub(1);
            }
        }
    }

    // sudah lama mendorong, FPS masih jauh dari target dan tidak membaik: lepas, jangan cuma memanaskan
    if !slow && st.push_since.map_or(false, |t| now - t >= c.give_up_ms) {
        let short = (st.avg as f32) < c.target_fps * 900.0;
        if short && st.avg < st.push_base + st.push_base / 10 {
            st.rest_until = now + c.rest_ms;
            st.cpu = 0;
            st.gpu = 0;
            st.spike_until = 0;
        }
    }

    let want = if resting || now < st.rest_until {
        (0, 0)
    } else if boost || now < st.spike_until {
        (LEVEL_PCT[TOP as usize], LEVEL_PCT[TOP as usize])
    } else if entering && st.sent != (0, 0) {
        st.sent
    } else {
        (LEVEL_PCT[st.cpu as usize], LEVEL_PCT[st.gpu as usize])
    };
    if want == (0, 0) {
        st.push_since = None;
    } else if st.push_since.is_none() {
        st.push_since = Some(now);
        st.push_base = st.avg;
    }
    if want != st.sent {
        st.sent = want;
        out.push(Action::Floor { cpu: want.0, gpu: want.1 });
    }
    out
}

/// (fps, jeda terpanjang ms) pada jendela terakhir dari timestamp frame (ns, naik).
/// Jendela diperluas satu frame ke belakang supaya macet panjang tetap terhitung.
pub fn frame_stats(ts: &[i64], window_ms: u64) -> Option<(f32, u32)> {
    let last = *ts.last()?;
    let from = last - window_ms as i64 * 1_000_000;
    let first = ts.iter().position(|t| *t > from)?.saturating_sub(1);
    let w = &ts[first..];
    let span = last - *w.first()?;
    if w.len() < 2 || span <= 0 {
        return None;
    }
    let worst = w.windows(2).map(|p| p[1] - p[0]).max().unwrap_or(0);
    Some((((w.len() - 1) as f64 * 1e9 / span as f64) as f32, (worst / 1_000_000) as u32))
}
