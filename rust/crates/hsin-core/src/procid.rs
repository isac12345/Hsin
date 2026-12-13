//! Identitas proses yang tahan PID dipakai ulang: pasangan (pid, waktu mulai dari /proc/<pid>/stat).

/// Waktu mulai (jiffies sejak boot, kolom 22) dari isi `/proc/<pid>/stat`. Nama proses boleh memuat spasi dan ')'.
pub fn starttime_from_stat(stat: &str) -> Option<u64> {
    let close = stat.rfind(')')?;
    let rest = stat.get(close + 1..)?;
    // setelah ") " kolom ke-3 dst; starttime = kolom 22 => indeks 19 dari sisa
    rest.split_whitespace().nth(19)?.parse().ok()
}

#[derive(Debug, PartialEq, Eq, Clone, Copy)]
pub struct PidFile {
    pub pid: u32,
    pub start: u64,
}

impl PidFile {
    pub fn encode(&self) -> String {
        format!("{} {}\n", self.pid, self.start)
    }
    /// Format baru "pid start"; format lama "pid" saja dibaca dengan start=0 (tak bisa dibuktikan sama).
    pub fn decode(s: &str) -> Option<PidFile> {
        let mut it = s.split_whitespace();
        let pid: u32 = it.next()?.parse().ok()?;
        let start: u64 = it.next().map_or(Some(0), |v| v.parse().ok())?;
        if pid == 0 {
            return None;
        }
        Some(PidFile { pid, start })
    }
}

pub fn current(pid: u32) -> Option<PidFile> {
    let s = std::fs::read_to_string(format!("/proc/{}/stat", pid)).ok()?;
    Some(PidFile { pid, start: starttime_from_stat(&s)? })
}

/// Apakah berkas pid menunjuk proses yang sama yang masih hidup? PID yang dipakai proses lain => false.
pub fn same_process_alive(pf: &PidFile) -> bool {
    match current(pf.pid) {
        None => false,
        Some(c) => pf.start == 0 || c.start == pf.start,
    }
}
