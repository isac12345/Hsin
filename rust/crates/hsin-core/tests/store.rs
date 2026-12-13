use hsin_core::store::*;
use std::fs;
use std::io;
use std::path::Path;

fn tmpdir(tag: &str) -> std::path::PathBuf {
    let d = std::env::temp_dir().join(format!("hsin-store-{}-{}", tag, std::process::id()));
    let _ = fs::remove_dir_all(&d);
    fs::create_dir_all(&d).unwrap();
    d
}

#[test]
fn tulis_baca_dan_format_lama() {
    let d = tmpdir("rw");
    // berkas buatan skrip shell lama (tanpa newline / dengan CRLF di ujung) dibaca apa adanya
    fs::write(d.join("profile"), "balanced").unwrap();
    fs::write(d.join(".gb_active"), "1\n").unwrap();
    let s = Store::new(&d);
    assert_eq!(s.get("profile").unwrap().as_deref(), Some("balanced"));
    assert_eq!(s.get(".gb_active").unwrap().as_deref(), Some("1"));
    assert_eq!(s.get("tidak_ada").unwrap(), None);
    s.set("profile", "performance").unwrap();
    assert_eq!(fs::read_to_string(d.join("profile")).unwrap(), "performance\n"); // shell tetap bisa baca
    assert!(!d.join("profile.tmp").exists());
    let _ = fs::remove_dir_all(&d);
}

#[test]
fn nama_berbahaya_ditolak() {
    let d = tmpdir("name");
    let s = Store::new(&d);
    for n in ["", "..", ".", "../etc/passwd", "a/b", "x.tmp", "spasi nama", "a\0b"] {
        assert_eq!(s.set(n, "x"), Err(StoreError::BadName), "nama {:?}", n);
        assert_eq!(s.get(n), Err(StoreError::BadName));
    }
    assert!(!valid_name(&"a".repeat(65)));
    let _ = fs::remove_dir_all(&d);
}

#[test]
fn berkas_terlalu_besar_ditolak() {
    let d = tmpdir("big");
    fs::write(d.join("besar"), vec![b'a'; 70_000]).unwrap();
    let s = Store::new(&d);
    assert_eq!(s.get("besar"), Err(StoreError::TooBig));
    assert_eq!(s.set("x", &"a".repeat(70_000)), Err(StoreError::TooBig));
    let _ = fs::remove_dir_all(&d);
}

/// Mati di tengah tulis: separuh data masuk berkas sementara lalu proses "mati" (galat), rename tak pernah jalan.
struct CrashMid;
impl FsOps for CrashMid {
    fn write_tmp(&self, path: &Path, data: &[u8]) -> io::Result<()> {
        fs::write(path, &data[..data.len() / 2])?;
        Err(io::Error::new(io::ErrorKind::Other, "mati"))
    }
    fn rename(&self, f: &Path, t: &Path) -> io::Result<()> { fs::rename(f, t) }
    fn remove(&self, p: &Path) -> io::Result<()> { fs::remove_file(p) }
}

/// Disk penuh saat tulis, dan tidak bisa menghapus (sisa tmp tertinggal).
struct DiskFull;
impl FsOps for DiskFull {
    fn write_tmp(&self, path: &Path, data: &[u8]) -> io::Result<()> {
        fs::write(path, &data[..1])?;
        Err(io::Error::from_raw_os_error(28)) // ENOSPC
    }
    fn rename(&self, f: &Path, t: &Path) -> io::Result<()> { fs::rename(f, t) }
    fn remove(&self, _p: &Path) -> io::Result<()> { Err(io::Error::new(io::ErrorKind::PermissionDenied, "tidak bisa hapus")) }
}

struct RenameFail;
impl FsOps for RenameFail {
    fn write_tmp(&self, path: &Path, data: &[u8]) -> io::Result<()> { fs::write(path, data) }
    fn rename(&self, _f: &Path, _t: &Path) -> io::Result<()> { Err(io::Error::new(io::ErrorKind::Other, "rename gagal")) }
    fn remove(&self, p: &Path) -> io::Result<()> { fs::remove_file(p) }
}

#[test]
fn mati_di_tengah_tulis_nilai_lama_utuh() {
    let d = tmpdir("crash");
    fs::write(d.join("profile"), "balanced\n").unwrap();
    let s = Store::with_ops(&d, CrashMid);
    assert!(s.set("profile", "performance").is_err());
    assert_eq!(fs::read_to_string(d.join("profile")).unwrap(), "balanced\n");
    assert!(!d.join("profile.tmp").exists(), "sisa tmp dibersihkan setelah galat");
    let _ = fs::remove_dir_all(&d);
}

#[test]
fn disk_penuh_nilai_lama_utuh_dan_sisa_tmp_disapu() {
    let d = tmpdir("full");
    fs::write(d.join("profile"), "battery\n").unwrap();
    let s = Store::with_ops(&d, DiskFull);
    assert!(matches!(s.set("profile", "performance"), Err(StoreError::Io(_))));
    assert_eq!(fs::read_to_string(d.join("profile")).unwrap(), "battery\n");
    assert!(d.join("profile.tmp").exists()); // penghapusan juga gagal pada skenario ini
    let real = Store::new(&d);
    assert_eq!(real.sweep_tmp(), 1);
    assert!(!d.join("profile.tmp").exists());
    assert_eq!(real.get("profile").unwrap().as_deref(), Some("battery"));
    let _ = fs::remove_dir_all(&d);
}

#[test]
fn rename_gagal_nilai_lama_utuh() {
    let d = tmpdir("ren");
    fs::write(d.join("profile"), "battery\n").unwrap();
    let s = Store::with_ops(&d, RenameFail);
    assert!(s.set("profile", "x").is_err());
    assert_eq!(fs::read_to_string(d.join("profile")).unwrap(), "battery\n");
    assert!(!d.join("profile.tmp").exists());
    let _ = fs::remove_dir_all(&d);
}

#[test]
fn direktori_tidak_ada_atau_read_only() {
    let s = Store::new("/tidak/ada/sama/sekali");
    assert!(matches!(s.set("a", "b"), Err(StoreError::Io(_))));
    assert_eq!(s.get("a").unwrap(), None);
    assert_eq!(s.sweep_tmp(), 0);
}

#[test]
fn remove_idempoten() {
    let d = tmpdir("rm");
    let s = Store::new(&d);
    s.set("a", "1").unwrap();
    s.remove("a").unwrap();
    s.remove("a").unwrap();
    assert_eq!(s.get("a").unwrap(), None);
    let _ = fs::remove_dir_all(&d);
}
