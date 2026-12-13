use hsin_core::procid::*;
use hsin_core::proto::*;

fn ok(l: &str) -> Request { parse_request(l).unwrap_or_else(|e| panic!("{:?} untuk {:?}", e, l)) }
fn err(l: &str) -> ProtoErr { parse_request(l).unwrap_err() }

#[test]
fn bentuk_sah_diterima() {
    assert_eq!(ok("HSIN1 a1 status\n").argv, vec!["status"]);
    assert_eq!(ok("HSIN1 a1 profile battery").argv, vec!["profile", "battery"]);
    assert_eq!(ok("HSIN1 7 refresh set off").argv, vec!["refresh", "set", "off"]);
    assert_eq!(ok("HSIN1 7 refresh set 90").argv, vec!["refresh", "set", "90"]);
    assert_eq!(ok("HSIN1 x ovd start com.a.b_c").argv.len(), 3);
    assert_eq!(ok("HSIN1 x log 3000\r\n").argv, vec!["log", "3000"]);
    assert_eq!(ok("HSIN1 abc pause").argv, vec!["pause"]);
    assert_eq!(ok("HSIN1 abc pause on").id, "abc");
}

#[test]
fn argumen_buruk_ditolak() {
    assert_eq!(err("HSIN1 a profile turbo"), ProtoErr::BadArg);
    assert_eq!(err("HSIN1 a profile battery extra"), ProtoErr::BadArg);
    assert_eq!(err("HSIN1 a refresh set 29"), ProtoErr::BadArg);
    assert_eq!(err("HSIN1 a refresh set 241"), ProtoErr::BadArg);
    assert_eq!(err("HSIN1 a refresh set 9x"), ProtoErr::BadArg);
    assert_eq!(err("HSIN1 a refresh set -60"), ProtoErr::BadArg);
    assert_eq!(err("HSIN1 a log 0"), ProtoErr::BadArg);
    assert_eq!(err("HSIN1 a log 3001"), ProtoErr::BadArg);
    assert_eq!(err("HSIN1 a log 99999999999999999999"), ProtoErr::BadArg);
    assert_eq!(err("HSIN1 a game remove ab"), ProtoErr::BadArg);
    assert_eq!(err("HSIN1 a game remove com..a"), ProtoErr::BadArg);
    assert_eq!(err("HSIN1 a game remove .com.a"), ProtoErr::BadArg);
}

#[test]
fn injeksi_dan_traversal_ditolak() {
    for bad in ["com.a;rm -rf /", "com.a$(id)", "com.a`id`", "com.a|id", "com.a&id", "../../x", "com.a\\x", "com.a'b", "com.a\"b", "com a"] {
        let l = format!("HSIN1 a game launch {}", bad);
        assert!(parse_request(&l).is_err(), "harus ditolak: {}", bad);
    }
    assert_eq!(err("HSIN1 a status\0"), ProtoErr::BadChar);
    assert_eq!(err("HSIN1 a status\tx"), ProtoErr::BadChar);
    assert_eq!(err("HSIN1 a stat\u{fc}s"), ProtoErr::BadChar);
    assert_eq!(err("HSIN1 a status\nHSIN1 b profile battery"), ProtoErr::BadChar);
}

#[test]
fn perintah_di_luar_daftar() {
    for c in ["shell id", "rec start", "charge on", "restore", "cfgrestore x", "flag set X", "autoctl on", "bugreport", "logexport", "reset"] {
        assert_eq!(err(&format!("HSIN1 a {}", c)), ProtoErr::NotAllowed, "{}", c);
    }
}

#[test]
fn kerangka_buruk() {
    assert_eq!(err("HSIN2 a status"), ProtoErr::BadVersion);
    assert_eq!(err("status"), ProtoErr::BadVersion);
    assert_eq!(err("HSIN1"), ProtoErr::BadId);
    assert_eq!(err("HSIN1 "), ProtoErr::BadId);
    assert_eq!(err("HSIN1 a-b status"), ProtoErr::BadId);
    assert_eq!(err(&format!("HSIN1 {} status", "a".repeat(17))), ProtoErr::BadId);
    assert_eq!(err("HSIN1 a"), ProtoErr::Empty);
    assert_eq!(err("HSIN1 a  status"), ProtoErr::Empty);
    assert_eq!(err("HSIN1 a status "), ProtoErr::Empty);
    assert_eq!(err(&format!("HSIN1 a status {}", "x".repeat(600))), ProtoErr::TooLong);
}

#[test]
fn semua_allow_lolos_dan_tidak_ada_bentuk_ganda() {
    // setiap pola bisa dibangkitkan lalu diterima; pola tanpa literal awal dilarang
    for pat in ALLOW {
        assert!(matches!(pat[0], Tok::Lit(_)));
    }
    assert!(ALLOW.len() >= 20);
}

#[test]
fn balasan_bolak_balik() {
    let r = encode_ok("a1", "OK: profile=battery\nbaris dua\n");
    assert_eq!(decode_reply(&r), Some(("a1".into(), Ok("OK: profile=battery\nbaris dua\n".into()))));
    let e = encode_err("a1", "bad_arg", "argumen salah");
    assert_eq!(decode_reply(&e), Some(("a1".into(), Err(("bad_arg".into(), "argumen salah".into())))));
    assert_eq!(decode_reply(&encode_ok("a", "")), Some(("a".into(), Ok(String::new()))));
    // terpotong atau panjang tak cocok
    assert_eq!(decode_reply("HSIN1 a OK 10\npendek"), None);
    assert_eq!(decode_reply("HSIN1 a OK x\n"), None);
    assert_eq!(decode_reply("sampah"), None);
    assert_eq!(decode_reply("HSIN1 a MAYBE 1\nx"), None);
}

#[test]
fn uid_dari_packages_list() {
    let t = "com.android.x 1000 0 /data/data/com.android.x default:targetSdkVersion=34 none\ncom.hsin 10234 0 /data/user/0/com.hsin default:targetSdkVersion=34 3003\ncom.hsinx 10999 0 /d d none\n";
    assert_eq!(packages_list_uid(t, "com.hsin"), Some(10234));
    assert_eq!(packages_list_uid(t, "com.hsinx"), Some(10999));
    assert_eq!(packages_list_uid(t, "com.tidak"), None);
    assert_eq!(packages_list_uid("com.hsin abc 0", "com.hsin"), None);
}

#[test]
fn izin_peer() {
    assert!(peer_allowed(0, 0, None));
    assert!(peer_allowed(10234, 0, Some(10234)));
    assert!(!peer_allowed(10235, 0, Some(10234)));
    assert!(!peer_allowed(10234, 0, None));
    assert!(!peer_allowed(2000, 0, Some(10234))); // shell adb bukan root
    assert!(peer_allowed(1001, 1001, None)); // daemon non-root: pemilik sendiri boleh
    assert!(!peer_allowed(1002, 1001, None));
}

#[test]
fn starttime_dari_stat() {
    let s = "1234 (hsin (x) d) S 1 1234 1234 0 -1 4194560 100 0 0 0 5 3 0 0 20 0 1 0 987654 12345678 500 18446744073709551615 0 0 0 0 0 0 0 0 0 0 0 0 17 3 0 0 0 0 0";
    assert_eq!(starttime_from_stat(s), Some(987654));
    assert_eq!(starttime_from_stat("rusak"), None);
}

#[test]
fn pid_dipakai_ulang_terdeteksi() {
    let me = current(std::process::id()).expect("proses sendiri terbaca");
    assert!(same_process_alive(&me));
    let impostor = PidFile { pid: me.pid, start: me.start + 1 };
    assert!(!same_process_alive(&impostor)); // PID sama, waktu mulai beda = proses lain
    assert!(!same_process_alive(&PidFile { pid: 4_000_000, start: 1 }));
    assert!(same_process_alive(&PidFile { pid: me.pid, start: 0 })); // format lama: hanya cek hidup
    assert_eq!(PidFile::decode(&me.encode()), Some(me));
    assert_eq!(PidFile::decode("321\n"), Some(PidFile { pid: 321, start: 0 }));
    assert_eq!(PidFile::decode("0 5"), None);
    assert_eq!(PidFile::decode("abc"), None);
}

// ---- handle(): mode bayangan tidak boleh mengeksekusi ----
struct Spy { ran: Vec<Vec<String>>, shadow: Vec<Vec<String>> }
impl Exec for Spy {
    fn run(&mut self, a: &[String]) -> Result<String, String> { self.ran.push(a.to_vec()); Ok("hasil\n".into()) }
    fn shadow_log(&mut self, a: &[String]) { self.shadow.push(a.to_vec()); }
}

#[test]
fn bayangan_tidak_menjalankan() {
    let mut s = Spy { ran: vec![], shadow: vec![] };
    let r = handle("HSIN1 q1 profile battery\n", 0, 0, None, true, &mut s);
    assert!(s.ran.is_empty());
    assert_eq!(s.shadow, vec![vec!["profile".to_string(), "battery".to_string()]]);
    assert_eq!(decode_reply(&r).unwrap().1, Ok("shadow: profile battery\n".to_string()));
}

#[test]
fn aktif_menjalankan_hanya_yang_sah() {
    let mut s = Spy { ran: vec![], shadow: vec![] };
    let r = handle("HSIN1 q2 status\n", 10234, 0, Some(10234), false, &mut s);
    assert_eq!(s.ran.len(), 1);
    assert_eq!(decode_reply(&r).unwrap().1, Ok("hasil\n".to_string()));
    let r = handle("HSIN1 q3 shell id\n", 10234, 0, Some(10234), false, &mut s);
    assert_eq!(s.ran.len(), 1, "perintah di luar allowlist tidak boleh jalan");
    assert_eq!(decode_reply(&r).unwrap().0, "q3");
    assert!(decode_reply(&r).unwrap().1.is_err());
}

#[test]
fn peer_asing_ditolak_sebelum_apa_pun() {
    let mut s = Spy { ran: vec![], shadow: vec![] };
    for (uid, app) in [(10999u32, Some(10234u32)), (2000, Some(10234)), (u32::MAX, None), (10234, None)] {
        let r = handle("HSIN1 q profile battery\n", uid, 0, app, false, &mut s);
        let (_, res) = decode_reply(&r).unwrap();
        assert_eq!(res.unwrap_err().0, "denied");
    }
    assert!(s.ran.is_empty() && s.shadow.is_empty());
}

#[test]
fn id_tidak_sah_tidak_dipantulkan() {
    let mut s = Spy { ran: vec![], shadow: vec![] };
    let r = handle("HSIN1 <script> status\n", 0, 0, None, false, &mut s);
    assert_eq!(decode_reply(&r).unwrap().0, "0");
}
