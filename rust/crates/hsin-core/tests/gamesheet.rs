use hsin_core::gamesheet::*;
use hsin_core::settings::Ev;
use hsin_core::uibus::Model;

fn model() -> Model {
    let mut m = Model::default();
    m.push("set mode suhsin\nset cap.cpucap 1\nset cap.vulkan 0\ngames.clear\ngame com.a|Alpha|suhsin|60|100|100|default|0|30,60,off\ngame com.b|Beta|hsin|60|85|100|default|0|\napps.clear\napp com.a|Alpha\napp com.c|Charlie\napp com.d|Delta\nfrozen.clear\nfrozen com.d|Delta\n");
    m
}
fn keys(v: &SheetView) -> Vec<String> { v.rows.iter().map(|r| r.key.clone()).collect() }

#[test]
fn suhsin_sheet_has_all_controls_hsin_only_res() {
    let m = model();
    let v = view(&m, &Sheet::Game { pkg: "com.a".into(), confirm: false });
    assert_eq!(v.title, "Alpha");
    assert_eq!(keys(&v), ["s:mode", "s:fps", "s:res", "s:way", "s:cpu", "s:render", "s:dex", "s:del"]);
    assert_eq!(v.rows[1].opts, ["30", "60", "Bebas"]);
    assert_eq!(v.rows[1].sel, 1);
    assert!(v.rows[4].enabled);
    let v = view(&m, &Sheet::Game { pkg: "com.b".into(), confirm: false });
    assert_eq!(keys(&v), ["s:mode", "s:res", "s:way", "s:dex", "s:del"]);
    assert_eq!(v.rows[1].sel, 1); // 85%
    assert!(v.rows[0].first && v.rows.last().unwrap().last);
}

#[test]
fn sheet_events_send_commands() {
    let mut m = model();
    let mut s = Sheet::Game { pkg: "com.a".into(), confirm: false };
    assert!(!event(&mut m, &mut s, "s:fps", Ev::Chip(2)));
    assert!(!event(&mut m, &mut s, "s:res", Ev::Chip(2)));
    assert!(!event(&mut m, &mut s, "s:cpu", Ev::Slider(80)));
    assert!(!event(&mut m, &mut s, "s:render", Ev::Chip(1)));
    assert!(!event(&mut m, &mut s, "s:render", Ev::Chip(2))); // vulkan tidak didukung: ditolak
    assert!(!event(&mut m, &mut s, "s:mode", Ev::Chip(0)));
    assert_eq!(m.take_cmds(), [
        "game.set\tcom.a\tfps\toff", "game.set\tcom.a\tres\t70", "game.set\tcom.a\tcpu\t80",
        "game.set\tcom.a\trender\tskiagl", "game.set\tcom.a\tmode\thsin"
    ]);
    assert_eq!(m.game("com.a").unwrap().fps, 240);
    assert!(m.toast.as_ref().unwrap().1);
}

#[test]
fn cpu_slider_blocked_without_cap() {
    let mut m = model();
    m.set("cap.cpucap", "0");
    let mut s = Sheet::Game { pkg: "com.a".into(), confirm: false };
    event(&mut m, &mut s, "s:cpu", Ev::Slider(70));
    assert!(m.take_cmds().is_empty());
}

#[test]
fn delete_needs_two_taps() {
    let mut m = model();
    let mut s = Sheet::Game { pkg: "com.b".into(), confirm: false };
    assert!(!event(&mut m, &mut s, "s:del", Ev::Click(1)));
    assert!(m.take_cmds().is_empty());
    assert_eq!(view(&m, &s).rows.last().unwrap().btn, "Ketuk lagi untuk hapus");
    assert!(event(&mut m, &mut s, "s:del", Ev::Click(1)));
    assert_eq!(m.take_cmds(), ["game.remove\tcom.b"]);
}

#[test]
fn dex_from_sheet_opens_picker_with_that_game() {
    let mut m = model();
    let mut s = Sheet::Game { pkg: "com.b".into(), confirm: false };
    assert!(!event(&mut m, &mut s, "s:dex", Ev::Click(1)));
    let Sheet::Pick(p) = &s else { panic!() };
    assert_eq!(p.id, "dex");
    assert_eq!(p.items.iter().filter(|i| i.on).map(|i| i.key.as_str()).collect::<Vec<_>>(), ["com.b"]);
    event(&mut m, &mut s, "pm", Ev::Chip(1));
    assert!(!event(&mut m, &mut s, "foot:go", Ev::Click(1)));
    assert_eq!(m.take_cmds(), ["dex\tspeed\tcom.b"]);
    assert_eq!(m.str("dex.progress"), "0/1");
    let v = view(&m, &s);
    assert!(v.go_busy);
    assert_eq!(v.foot_go, "Mengoptimasi 0/1");
    // saat sibuk, tombol mulai diabaikan
    event(&mut m, &mut s, "foot:go", Ev::Click(1));
    assert!(m.take_cmds().is_empty());
}

#[test]
fn add_picker_lists_non_games_and_adds() {
    let mut m = model();
    let mut s = open_add(&mut m);
    assert_eq!(m.take_cmds(), ["apps.request"]);
    refresh(&m, &mut s);
    let v = view(&m, &s);
    assert_eq!(v.rows.iter().map(|r| r.title.as_str()).collect::<Vec<_>>(), ["Charlie", "Delta"]);
    assert!(v.go_dim);
    event(&mut m, &mut s, "k:1", Ev::Switch(true));
    // daftar app diperbarui: pilihan dipertahankan
    m.push("app com.e|Echo\n");
    refresh(&m, &mut s);
    let v = view(&m, &s);
    assert_eq!(v.rows.len(), 3);
    assert!(v.rows[1].on && !v.rows[0].on);
    assert_eq!(v.foot_go, "Tambah (1)");
    assert!(event(&mut m, &mut s, "foot:go", Ev::Click(1)));
    assert_eq!(m.take_cmds(), ["game.add\tcom.d"]);
    event(&mut m, &mut s, "close", Ev::Click(1));
}

#[test]
fn add_select_all_and_scan() {
    let mut m = model();
    let mut s = open_add(&mut m);
    m.take_cmds();
    refresh(&m, &mut s);
    event(&mut m, &mut s, "foot:a", Ev::Click(1));
    assert_eq!(view(&m, &s).foot_a, "Kosongkan");
    assert!(view(&m, &s).rows.iter().all(|r| r.on));
    event(&mut m, &mut s, "foot:a", Ev::Click(1));
    assert!(view(&m, &s).rows.iter().all(|r| !r.on));
    event(&mut m, &mut s, "foot:b", Ev::Click(1));
    assert_eq!(m.take_cmds(), ["game.scan"]);
    // tidak ada yang dipilih: Tambah tidak mengirim apa pun dan tidak menutup
    assert!(!event(&mut m, &mut s, "foot:go", Ev::Click(1)));
    assert!(m.take_cmds().is_empty());
}

#[test]
fn freeze_picker_diffs_against_frozen() {
    let mut m = model();
    let mut s = open_freeze();
    refresh(&m, &mut s);
    let v = view(&m, &s);
    assert_eq!(v.rows.iter().map(|r| r.on).collect::<Vec<_>>(), [false, false, true]);
    assert!(!v.go_dim); // Terapkan boleh tanpa pilihan (untuk mencairkan semua)
    event(&mut m, &mut s, "k:0", Ev::Switch(true)); // com.a dibekukan
    event(&mut m, &mut s, "k:2", Ev::Switch(false)); // com.d dicairkan
    assert!(event(&mut m, &mut s, "foot:go", Ev::Click(1)));
    assert_eq!(m.take_cmds(), ["freeze\tcom.a\tcom.d"]);
}

#[test]
fn dex_all_needs_games() {
    let mut m = Model::default();
    assert!(open_dex_all(&mut m).is_none());
    assert!(m.toast.is_some());
}

#[test]
fn sheet_closes_when_game_removed() {
    let mut m = model();
    let mut s = Sheet::Game { pkg: "com.b".into(), confirm: false };
    m.push("games.clear\ngame com.a|Alpha|suhsin|60|100|100|default|0|\n");
    refresh(&m, &mut s);
    assert_eq!(s, Sheet::None);
}

#[test]
fn freeze_list_arriving_late_keeps_user_changes() {
    let mut m = model();
    m.push("frozen.clear\n");
    let mut s = open_freeze();
    refresh(&m, &mut s); // daftar beku belum tiba: semua mati
    event(&mut m, &mut s, "k:0", Ev::Switch(true)); // pengguna membekukan com.a
    m.push("frozen com.d|Delta\n"); // daftar beku tiba
    refresh(&m, &mut s);
    let v = view(&m, &s);
    assert_eq!(v.rows.iter().map(|r| r.on).collect::<Vec<_>>(), [true, false, true]);
    event(&mut m, &mut s, "foot:go", Ev::Click(1));
    assert_eq!(m.take_cmds(), ["freeze\tcom.a\t"]); // com.d tidak disentuh
}

#[test]
fn resolusi_menyebut_persen_turun_dan_hasilnya() {
    let mut m = model();
    m.push("set screen.short 1080\ngames.clear\ngame com.a|Alpha|hsin|60|50|100|default|0||1\ngame com.b|Beta|suhsin|60|100|100|default|0||0\n");
    let v = view(&m, &Sheet::Game { pkg: "com.a".into(), confirm: false });
    let res = v.rows.iter().find(|r| r.key == "s:res").unwrap();
    assert_eq!(res.opts, ["100%", "85%", "70%", "60%", "50%"]);
    assert_eq!(res.sel, 4);
    assert!(res.desc.contains("Turun 50%") && res.desc.contains("1080p jadi 540p"), "{}", res.desc);
    let way = v.rows.iter().find(|r| r.key == "s:way").unwrap();
    assert_eq!(way.sel, 1);
    let v = view(&m, &Sheet::Game { pkg: "com.b".into(), confirm: false });
    assert_eq!(v.rows.iter().find(|r| r.key == "s:way").unwrap().sel, 0);
    assert!(v.rows.iter().find(|r| r.key == "s:res").unwrap().desc.contains("1080p"));
}

#[test]
fn cara_downscale_dikirim_ke_kotlin() {
    let mut m = model();
    let mut s = Sheet::Game { pkg: "com.a".into(), confirm: false };
    event(&mut m, &mut s, "s:way", Ev::Chip(1));
    event(&mut m, &mut s, "s:way", Ev::Chip(0));
    event(&mut m, &mut s, "s:res", Ev::Chip(4));
    assert_eq!(m.take_cmds(), ["game.set\tcom.a\tway\tscreen", "game.set\tcom.a\tway\tgame", "game.set\tcom.a\tres\t50"]);
}
