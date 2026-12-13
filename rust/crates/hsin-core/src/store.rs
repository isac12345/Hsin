//! Penyimpanan status atomik untuk `/data/adb/hsin/*`.
//! Format berkas TIDAK berubah (satu nilai teks per berkas, dibaca juga oleh skrip shell): jalur "format lama" =
//! membaca berkas yang sudah ada apa adanya. Yang baru: tulis lewat berkas sementara + rename, sehingga mati di
//! tengah tulis, disk penuh, atau gagal rename tidak pernah merusak nilai lama.

use std::fs;
use std::io::{self, Write};
use std::path::{Path, PathBuf};

/// Batas baca (byte): berkas status HSIN kecil; yang lebih besar dianggap rusak/bukan miliknya.
pub const MAX_READ: u64 = 64 * 1024;

/// Operasi berkas yang bisa disuntik galat pada uji.
pub trait FsOps {
    fn write_tmp(&self, path: &Path, data: &[u8]) -> io::Result<()>;
    fn rename(&self, from: &Path, to: &Path) -> io::Result<()>;
    fn remove(&self, path: &Path) -> io::Result<()>;
}

pub struct RealFs;

impl FsOps for RealFs {
    fn write_tmp(&self, path: &Path, data: &[u8]) -> io::Result<()> {
        let mut f = fs::File::create(path)?;
        f.write_all(data)?;
        f.sync_all()?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            fs::set_permissions(path, fs::Permissions::from_mode(0o644))?;
        }
        Ok(())
    }
    fn rename(&self, from: &Path, to: &Path) -> io::Result<()> {
        fs::rename(from, to)
    }
    fn remove(&self, path: &Path) -> io::Result<()> {
        fs::remove_file(path)
    }
}

#[derive(Debug, PartialEq, Eq)]
pub enum StoreError {
    BadName,
    TooBig,
    Io(io::ErrorKind),
}

impl From<io::Error> for StoreError {
    fn from(e: io::Error) -> Self {
        StoreError::Io(e.kind())
    }
}

/// Nama berkas harus polos: tanpa '/', tanpa "..", tidak kosong, tidak diawali "." ganda, huruf/angka/._- saja.
pub fn valid_name(n: &str) -> bool {
    !n.is_empty()
        && n.len() <= 64
        && n != "."
        && n != ".."
        && !n.ends_with(".tmp")
        && n.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'.' || b == b'_' || b == b'-')
}

pub struct Store<F: FsOps = RealFs> {
    dir: PathBuf,
    ops: F,
}

impl Store<RealFs> {
    pub fn new(dir: impl Into<PathBuf>) -> Self {
        Store { dir: dir.into(), ops: RealFs }
    }
}

impl<F: FsOps> Store<F> {
    pub fn with_ops(dir: impl Into<PathBuf>, ops: F) -> Self {
        Store { dir: dir.into(), ops }
    }

    fn path(&self, name: &str) -> Result<PathBuf, StoreError> {
        if valid_name(name) {
            Ok(self.dir.join(name))
        } else {
            Err(StoreError::BadName)
        }
    }

    /// Nilai berkas (baris pertama kosong dipangkas ujungnya). `Ok(None)` bila tidak ada.
    pub fn get(&self, name: &str) -> Result<Option<String>, StoreError> {
        let p = self.path(name)?;
        let md = match fs::metadata(&p) {
            Ok(m) => m,
            Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(None),
            Err(e) => return Err(e.into()),
        };
        if md.len() > MAX_READ {
            return Err(StoreError::TooBig);
        }
        let raw = fs::read(&p)?;
        Ok(Some(String::from_utf8_lossy(&raw).trim_end().to_string()))
    }

    /// Tulis atomik. Bila tulis/rename gagal, berkas sementara dibuang dan nilai lama tetap utuh.
    pub fn set(&self, name: &str, value: &str) -> Result<(), StoreError> {
        let p = self.path(name)?;
        if value.len() as u64 > MAX_READ {
            return Err(StoreError::TooBig);
        }
        let tmp = self.dir.join(format!("{}.tmp", name));
        let mut data = value.as_bytes().to_vec();
        if !data.ends_with(b"\n") {
            data.push(b'\n');
        }
        if let Err(e) = self.ops.write_tmp(&tmp, &data) {
            let _ = self.ops.remove(&tmp);
            return Err(e.into());
        }
        if let Err(e) = self.ops.rename(&tmp, &p) {
            let _ = self.ops.remove(&tmp);
            return Err(e.into());
        }
        Ok(())
    }

    pub fn remove(&self, name: &str) -> Result<(), StoreError> {
        let p = self.path(name)?;
        match self.ops.remove(&p) {
            Ok(()) => Ok(()),
            Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(()),
            Err(e) => Err(e.into()),
        }
    }

    /// Buang sisa `*.tmp` (proses mati di tengah tulis). Return jumlah yang dibuang.
    pub fn sweep_tmp(&self) -> usize {
        let Ok(rd) = fs::read_dir(&self.dir) else { return 0 };
        let mut n = 0;
        for e in rd.flatten() {
            if e.file_name().to_string_lossy().ends_with(".tmp") && self.ops.remove(&e.path()).is_ok() {
                n += 1;
            }
        }
        n
    }
}
