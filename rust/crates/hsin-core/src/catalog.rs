//! Katalog fitur layar Setting (port `app/src/main/cpp/app/catalog.cpp`). Tes `tests/catalog_parity.rs` menjaga
//! daftar id/tier/jenis tetap sama dengan berkas C++ selama kedua UI hidup berdampingan.

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum K { Sw, Chips, Info, Act, Slider }

/// Pilihan chip. `id`/`en` kosong -> label = nilai + satuan.
#[derive(Clone, Copy, Debug)]
pub struct O { pub v: &'static str, pub id: Option<&'static str>, pub en: Option<&'static str> }

#[derive(Clone, Copy, Debug)]
pub struct F {
    pub tier: i32,
    pub grp: &'static str,
    pub id: &'static str,
    pub kind: K,
    pub n_id: &'static str, pub n_en: &'static str,
    pub d_id: &'static str, pub d_en: &'static str,
    pub tag: Option<&'static str>, pub tag_en: Option<&'static str>,
    pub warn: bool,
    pub def: Option<&'static str>,
    pub rec: Option<&'static str>,
    pub why_id: Option<&'static str>, pub why_en: Option<&'static str>,
    pub cmd: Option<&'static str>,
    pub key: Option<&'static str>,
    pub cap: Option<&'static str>, pub cap_def: bool,
    pub opts: &'static [O],
    pub lo: i32, pub hi: i32, pub step: i32,
    pub unit: Option<&'static str>,
}

impl F {
    pub fn name(&self, lang: u8) -> &'static str { if lang == 1 { self.n_en } else { self.n_id } }
    pub fn desc(&self, lang: u8) -> &'static str { if lang == 1 { self.d_en } else { self.d_id } }
    pub fn backend_key(&self) -> &'static str { self.key.unwrap_or(self.id) }
}

pub fn opt_label(f: &F, o: &O, lang: u8) -> String {
    let l = if lang == 1 { o.en } else { o.id };
    match l { Some(s) => s.to_string(), None => format!("{}{}", o.v, f.unit.unwrap_or("")) }
}

pub const GROUP_NAMES: &[(&str, &str, &str)] = &[
    ("layar", "Layar", "Screen"), ("memori", "Memori", "Memory"), ("cpu", "CPU", "CPU"), ("gpu", "GPU", "GPU"),
    ("vm", "Memori (VM)", "Memory (VM)"), ("io", "Penyimpanan (IO)", "Storage (IO)"), ("suhu", "Suhu", "Temperature"), ("daya", "Daya", "Power"),
];
pub const GROUP_DESCS: &[(&str, &str, &str)] = &[
    ("layar", "Kehalusan dan kenyamanan layar.", "Smoothness and comfort of the screen."),
    ("memori", "RAM dibersihkan supaya game tidak ditutup sistem.", "RAM is freed so the system does not close the game."),
    ("cpu", "Otak HP. Makin kencang, makin panas dan boros.", "The brain of the phone. Faster means hotter and thirstier."),
    ("gpu", "Pengolah gambar 3D. Penentu FPS di game.", "Draws 3D graphics. Decides game FPS."),
    ("vm", "Cara HP membagi RAM dan swap. Memengaruhi patah-patah saat RAM menipis.", "How the phone shares RAM and swap. Affects stutter when RAM runs low."),
    ("io", "Cara HP membaca dan menulis data. Memengaruhi waktu loading.", "How the phone reads and writes data. Affects loading time."),
    ("suhu", "Pengaman panas. Melepasnya bisa menaikkan FPS, tapi HP jadi sangat panas.", "Heat protection. Removing it can raise FPS, but the phone gets very hot."),
    ("daya", "Pengaturan listrik saat main.", "Power while playing."),
];

pub fn group_name(key: &str, lang: u8) -> &str {
    GROUP_NAMES.iter().find(|g| g.0 == key).map(|g| if lang == 1 { g.2 } else { g.1 }).unwrap_or(key)
}
pub fn group_desc(key: &str, lang: u8) -> &str {
    GROUP_DESCS.iter().find(|g| g.0 == key).map(|g| if lang == 1 { g.2 } else { g.1 }).unwrap_or("")
}

pub fn find(id: &str) -> Option<&'static F> { CATALOG.iter().find(|f| f.id == id) }

pub const CATALOG: &[F] = &[
    F{tier:0,grp:"layar",id:"refresh",kind:K::Chips,n_id:"Refresh rate layar",n_en:"Screen refresh rate",d_id:"Seberapa sering layar diperbarui. Tinggi = halus, tapi boros baterai.",d_en:"How often the screen redraws. High = smooth, but uses more battery.",tag:None,tag_en:None,warn:false,def:Some("off"),rec:Some("off"),why_id:Some("Otomatis mengikuti mode dan lebih hemat."),why_en:Some("Auto follows the mode and saves power."),cmd:None,key:None,cap:Some("refresh"),cap_def:true,opts:&[O{v:"off",id:Some("Otomatis"),en:Some("Auto")},O{v:"60",id:None,en:None},O{v:"90",id:None,en:None},O{v:"120",id:None,en:None},O{v:"144",id:None,en:None}],lo:0,hi:0,step:0,unit:Some(" Hz")},
    F{tier:0,grp:"layar",id:"night",kind:K::Sw,n_id:"Mode malam",n_en:"Night mode",d_id:"Filter hangat di layar supaya nyaman di mata saat gelap.",d_en:"A warm filter that is easier on the eyes in the dark.",tag:None,tag_en:None,warn:false,def:Some("0"),rec:Some("0"),why_id:Some("Hidupkan hanya kalau perlu."),why_en:Some("Turn on only when needed."),cmd:None,key:None,cap:Some("night"),cap_def:true,opts:&[],lo:0,hi:0,step:0,unit:None},
    F{tier:0,grp:"layar",id:"font",kind:K::Chips,n_id:"Ukuran teks sistem",n_en:"System text size",d_id:"Ukuran teks di seluruh HP.",d_en:"Text size across the whole phone.",tag:None,tag_en:None,warn:false,def:Some("1.0"),rec:Some("1.0"),why_id:Some("Normal paling pas untuk layar 720p."),why_en:Some("Normal fits a 720p screen best."),cmd:None,key:None,cap:Some("font"),cap_def:true,opts:&[O{v:"0.85",id:Some("Kecil"),en:Some("Small")},O{v:"1.0",id:Some("Normal"),en:Some("Normal")},O{v:"1.15",id:Some("Besar"),en:Some("Large")}],lo:0,hi:0,step:0,unit:None},
    F{tier:0,grp:"memori",id:"memclean",kind:K::Sw,n_id:"Bersihkan RAM otomatis",n_en:"Clean RAM automatically",d_id:"Saat game dibuka, app latar yang menumpuk ditutup. App penting tidak disentuh.",d_en:"When a game opens, piled-up background apps are closed. Important apps are left alone.",tag:None,tag_en:None,warn:false,def:Some("1"),rec:Some("1"),why_id:Some("Aman dan membantu game besar."),why_en:Some("Safe and helps big games."),cmd:None,key:None,cap:None,cap_def:true,opts:&[],lo:0,hi:0,step:0,unit:None},
    F{tier:1,grp:"cpu",id:"bigidle",kind:K::Sw,n_id:"Inti besar tetap siaga",n_en:"Keep big cores awake",d_id:"Inti besar (CPU 6 dan 7) tidak masuk tidur dalam. Respons lebih cepat, baterai lebih boros.",d_en:"Big cores (CPU 6 and 7) skip deep sleep. Faster response, more battery use.",tag:None,tag_en:None,warn:false,def:Some("0"),rec:Some("1"),why_id:Some("Cocok dipakai saat game saja."),why_en:Some("Good for gaming sessions only."),cmd:None,key:Some("perf_cpuidle"),cap:Some("bigidle"),cap_def:true,opts:&[],lo:0,hi:0,step:0,unit:None},
    F{tier:1,grp:"cpu",id:"turbo",kind:K::Sw,n_id:"Turbo bawaan vendor",n_en:"Vendor turbo",d_id:"Membuka batas kecepatan CPU dan GPU dari pabrik HP.",d_en:"Unlocks the CPU and GPU speed limits set by the phone maker.",tag:Some("Hati-hati"),tag_en:Some("Careful"),warn:true,def:Some("0"),rec:Some("1"),why_id:Some("Cocok untuk tes performa."),why_en:Some("Good for performance tests."),cmd:None,key:Some("perf_turbo"),cap:Some("turbo"),cap_def:true,opts:&[],lo:0,hi:0,step:0,unit:None},
    F{tier:1,grp:"gpu",id:"mali",kind:K::Info,n_id:"Dorongan GPU (Mali)",n_en:"GPU boost (Mali)",d_id:"Diatur otomatis mengikuti mode. Tidak bisa diubah manual.",d_en:"Set automatically with the mode. It cannot be changed by hand.",tag:None,tag_en:None,warn:false,def:None,rec:None,why_id:None,why_en:None,cmd:None,key:None,cap:Some("mali"),cap_def:true,opts:&[],lo:0,hi:0,step:0,unit:None},
    F{tier:1,grp:"gpu",id:"framepace",kind:K::Sw,n_id:"Perataan frame",n_en:"Frame pacing",d_id:"Jarak antar frame dibuat rata supaya terasa lebih halus.",d_en:"Frame spacing is evened out so it feels smoother.",tag:None,tag_en:None,warn:false,def:Some("1"),rec:Some("1"),why_id:Some("Aman dipakai."),why_en:Some("Safe to use."),cmd:None,key:None,cap:Some("framepace"),cap_def:true,opts:&[],lo:0,hi:0,step:0,unit:None},
    F{tier:1,grp:"vm",id:"swap",kind:K::Chips,n_id:"Pemakaian swap (swappiness)",n_en:"Swap use (swappiness)",d_id:"Seberapa cepat HP memindahkan data RAM ke swap. Rendah = RAM dipakai dulu, game lebih jarang patah.",d_en:"How eagerly the phone moves RAM data to swap. Low = RAM first, fewer stutters.",tag:None,tag_en:None,warn:false,def:Some("def"),rec:Some("40"),why_id:Some("Nilai 40 dipakai profil game di modul."),why_en:Some("40 is what the module game profile uses."),cmd:None,key:None,cap:Some("vm"),cap_def:false,opts:&[O{v:"def",id:Some("Bawaan"),en:Some("Default")},O{v:"30",id:None,en:None},O{v:"40",id:None,en:None},O{v:"60",id:None,en:None},O{v:"100",id:None,en:None}],lo:0,hi:0,step:0,unit:None},
    F{tier:1,grp:"vm",id:"vfs",kind:K::Chips,n_id:"Cache file (vfs cache)",n_en:"File cache (vfs cache)",d_id:"Seberapa lama daftar file disimpan di RAM. Tinggi = cache dibuang lebih cepat.",d_en:"How long the file list stays in RAM. High = cache is dropped sooner.",tag:None,tag_en:None,warn:false,def:Some("def"),rec:Some("100"),why_id:Some("Nilai 100 dipakai profil game di modul."),why_en:Some("100 is what the module game profile uses."),cmd:None,key:None,cap:Some("vm"),cap_def:false,opts:&[O{v:"def",id:Some("Bawaan"),en:Some("Default")},O{v:"50",id:None,en:None},O{v:"100",id:None,en:None},O{v:"150",id:None,en:None}],lo:0,hi:0,step:0,unit:None},
    F{tier:1,grp:"vm",id:"dirty",kind:K::Chips,n_id:"Tulis ke penyimpanan (dirty ratio)",n_en:"Write to storage (dirty ratio)",d_id:"Batas data yang boleh menunggu sebelum ditulis. Rendah = lebih sering tulis, jarang macet.",d_en:"How much data may wait before it is written. Low = writes more often, fewer stalls.",tag:None,tag_en:None,warn:false,def:Some("def"),rec:Some("10"),why_id:Some("Nilai 10 dipakai profil game di modul."),why_en:Some("10 is what the module game profile uses."),cmd:None,key:None,cap:Some("vm"),cap_def:false,opts:&[O{v:"def",id:Some("Bawaan"),en:Some("Default")},O{v:"10",id:None,en:None},O{v:"20",id:None,en:None},O{v:"30",id:None,en:None}],lo:0,hi:0,step:0,unit:Some("%")},
    F{tier:1,grp:"vm",id:"mglru",kind:K::Sw,n_id:"MGLRU",n_en:"MGLRU",d_id:"Cara kernel memilih memori yang dibuang. Tidak semua HP mendukung.",d_en:"How the kernel picks memory to drop. Not every phone supports it.",tag:Some("Eksperimen"),tag_en:Some("Experimental"),warn:false,def:Some("0"),rec:Some("0"),why_id:Some("Biarkan mati kecuali ingin mencoba."),why_en:Some("Leave it off unless you want to try."),cmd:None,key:None,cap:Some("mglru"),cap_def:false,opts:&[],lo:0,hi:0,step:0,unit:None},
    F{tier:1,grp:"io",id:"ra",kind:K::Chips,n_id:"Baca-depan penyimpanan (read-ahead)",n_en:"Storage read-ahead",d_id:"Berapa banyak data dibaca lebih dulu. Besar = loading game lebih cepat.",d_en:"How much data is read in advance. Large = faster game loading.",tag:None,tag_en:None,warn:false,def:Some("def"),rec:Some("2048"),why_id:Some("2048 KB dipakai profil game di modul."),why_en:Some("2048 KB is what the module game profile uses."),cmd:None,key:None,cap:Some("ra"),cap_def:false,opts:&[O{v:"def",id:Some("Bawaan"),en:Some("Default")},O{v:"128",id:None,en:None},O{v:"512",id:None,en:None},O{v:"1024",id:None,en:None},O{v:"2048",id:None,en:None}],lo:0,hi:0,step:0,unit:Some(" KB")},
    F{tier:1,grp:"suhu",id:"thermaloff",kind:K::Sw,n_id:"Matikan thermal",n_en:"Disable thermal",d_id:"Melepas pembatas panas dari kernel. FPS bisa naik, HP bisa sangat panas.",d_en:"Removes the kernel heat limiter. FPS may rise, the phone may get very hot.",tag:Some("Hati-hati"),tag_en:Some("Careful"),warn:true,def:Some("0"),rec:Some("0"),why_id:Some("Hidupkan hanya untuk tes performa maksimal sambil dipantau."),why_en:Some("Use only for max performance tests while watching the temperature."),cmd:None,key:None,cap:Some("thermaloff"),cap_def:false,opts:&[],lo:0,hi:0,step:0,unit:None},
    F{tier:1,grp:"suhu",id:"ttrip",kind:K::Sw,n_id:"Naikkan batas suhu (+10°)",n_en:"Raise temperature limit (+10°)",d_id:"Memberi HP ruang lebih sebelum kecepatan diturunkan. Lebih aman dari mematikan thermal.",d_en:"Gives the phone more room before it slows down. Safer than disabling thermal.",tag:Some("Hati-hati"),tag_en:Some("Careful"),warn:true,def:Some("0"),rec:Some("0"),why_id:Some("Pilih ini dulu kalau butuh lebih kencang."),why_en:Some("Pick this first if you need more speed."),cmd:None,key:Some("perf_trip"),cap:Some("ttrip"),cap_def:true,opts:&[],lo:0,hi:0,step:0,unit:None},
    F{tier:1,grp:"daya",id:"bypass",kind:K::Sw,n_id:"Bypass charging",n_en:"Bypass charging",d_id:"Saat main sambil mengisi, listrik langsung ke HP. Baterai tidak ikut panas.",d_en:"When gaming while charging, power goes straight to the phone. The battery stays cooler.",tag:None,tag_en:None,warn:false,def:Some("0"),rec:Some("1"),why_id:Some("Tersedia di HP-mu."),why_en:Some("Available on your phone."),cmd:None,key:Some("tools_bypass"),cap:Some("bypass"),cap_def:true,opts:&[],lo:0,hi:0,step:0,unit:None},
    F{tier:2,grp:"rekam",id:"rec_res",kind:K::Chips,n_id:"Resolusi video",n_en:"Video resolution",d_id:"Ukuran gambar rekaman. Besar = tajam, file lebih besar.",d_en:"Size of the recorded picture. Large = sharp, bigger files.",tag:None,tag_en:None,warn:false,def:Some("720"),rec:Some("720"),why_id:Some("720p cukup untuk layar HP-mu dan ringan."),why_en:Some("720p suits your screen and stays light."),cmd:Some("rec.set"),key:Some("res"),cap:None,cap_def:true,opts:&[O{v:"0",id:Some("Layar"),en:Some("Screen")},O{v:"1080",id:Some("1080p"),en:Some("1080p")},O{v:"720",id:Some("720p"),en:Some("720p")},O{v:"480",id:Some("480p"),en:Some("480p")}],lo:0,hi:0,step:0,unit:None},
    F{tier:2,grp:"rekam",id:"rec_fps",kind:K::Chips,n_id:"Frame rate video",n_en:"Video frame rate",d_id:"Frame per detik rekaman. 120 hanya jika layar 120 Hz.",d_en:"Frames per second of the recording. 120 only on a 120 Hz screen.",tag:None,tag_en:None,warn:false,def:Some("30"),rec:Some("30"),why_id:Some("30 paling ringan dan stabil."),why_en:Some("30 is the lightest and most stable."),cmd:Some("rec.set"),key:Some("fps"),cap:None,cap_def:true,opts:&[O{v:"24",id:None,en:None},O{v:"30",id:None,en:None},O{v:"60",id:None,en:None},O{v:"90",id:None,en:None},O{v:"120",id:None,en:None}],lo:0,hi:0,step:0,unit:None},
    F{tier:2,grp:"rekam",id:"rec_br",kind:K::Chips,n_id:"Kualitas (bitrate)",n_en:"Quality (bitrate)",d_id:"Data per detik. Besar = lebih bagus, file lebih besar.",d_en:"Data per second. Large = better, bigger files.",tag:None,tag_en:None,warn:false,def:Some("0"),rec:Some("0"),why_id:Some("Otomatis memilih yang pas."),why_en:Some("Auto picks a good value."),cmd:Some("rec.set"),key:Some("br"),cap:None,cap_def:true,opts:&[O{v:"0",id:Some("Auto"),en:Some("Auto")},O{v:"4",id:None,en:None},O{v:"8",id:None,en:None},O{v:"16",id:None,en:None},O{v:"24",id:None,en:None}],lo:0,hi:0,step:0,unit:Some(" Mbps")},
    F{tier:2,grp:"rekam",id:"rec_codec",kind:K::Chips,n_id:"Codec",n_en:"Codec",d_id:"H.264 paling aman dan ringan. HEVC lebih kecil tapi lebih berat.",d_en:"H.264 is safest and lightest. HEVC is smaller but heavier.",tag:None,tag_en:None,warn:false,def:Some("0"),rec:Some("0"),why_id:Some("H.264 paling aman."),why_en:Some("H.264 is the safest."),cmd:Some("rec.set"),key:Some("codec"),cap:None,cap_def:true,opts:&[O{v:"0",id:Some("H.264"),en:Some("H.264")},O{v:"1",id:Some("HEVC"),en:Some("HEVC")}],lo:0,hi:0,step:0,unit:None},
    F{tier:2,grp:"rekam",id:"rec_audio",kind:K::Chips,n_id:"Sumber suara",n_en:"Audio source",d_id:"Internal = suara dari dalam HP, butuh Android 10+. Game yang melarang tetap bisu.",d_en:"Internal = sound from inside the phone, needs Android 10+. Games that block it stay silent.",tag:None,tag_en:None,warn:false,def:Some("0"),rec:Some("2"),why_id:Some("Internal merekam suara game tanpa suara sekitar."),why_en:Some("Internal records game sound without room noise."),cmd:Some("rec.set"),key:Some("audio"),cap:None,cap_def:true,opts:&[O{v:"0",id:Some("Mati"),en:Some("Off")},O{v:"1",id:Some("Mic"),en:Some("Mic")},O{v:"2",id:Some("Internal"),en:Some("Internal")},O{v:"3",id:Some("Mic+Internal"),en:Some("Mic+Internal")}],lo:0,hi:0,step:0,unit:None},
    F{tier:2,grp:"rekam",id:"rec_safe",kind:K::Sw,n_id:"Batas aman otomatis",n_en:"Automatic safe limits",d_id:"Menyesuaikan fps, resolusi, dan bitrate dengan kemampuan HP supaya tidak gagal.",d_en:"Fits fps, resolution, and bitrate to the phone so recording does not fail.",tag:None,tag_en:None,warn:false,def:Some("1"),rec:Some("1"),why_id:Some("Disarankan tetap hidup."),why_en:Some("Recommended to keep on."),cmd:Some("rec.set"),key:Some("safe"),cap:None,cap_def:true,opts:&[],lo:0,hi:0,step:0,unit:None},
    F{tier:2,grp:"rekam",id:"rec_cd",kind:K::Sw,n_id:"Hitung mundur 3 detik",n_en:"3-second countdown",d_id:"Memberi waktu pindah ke game sebelum rekaman mulai.",d_en:"Gives you time to switch to the game before recording starts.",tag:None,tag_en:None,warn:false,def:Some("1"),rec:Some("1"),why_id:Some("Berguna bila merekam dari floating."),why_en:Some("Useful when recording from the floating panel."),cmd:Some("rec.set"),key:Some("cd"),cap:None,cap_def:true,opts:&[],lo:0,hi:0,step:0,unit:None},
    F{tier:2,grp:"rekam",id:"fpsrec",kind:K::Sw,n_id:"Simpan grafik FPS tiap sesi main",n_en:"Save an FPS graph for every game session",d_id:"Disimpan di dalam app, bukan file di memori. Grafiknya ada di bawah.",d_en:"Kept inside the app, not as files on storage. The graphs are below.",tag:None,tag_en:None,warn:false,def:Some("1"),rec:Some("1"),why_id:Some("Hidup supaya tahu bagian mana yang patah."),why_en:Some("Keep on to see where it stuttered."),cmd:None,key:None,cap:None,cap_def:true,opts:&[],lo:0,hi:0,step:0,unit:None},
    F{tier:2,grp:"alat",id:"charge",kind:K::Chips,n_id:"Atur pengisian",n_en:"Charging limit",d_id:"Normal mengisi sampai penuh. 80% menjaga baterai awet.",d_en:"Normal charges to full. 80% keeps the battery healthy.",tag:None,tag_en:None,warn:false,def:Some("100"),rec:Some("80"),why_id:Some("80% baik untuk pemakaian harian."),why_en:Some("80% is good for daily use."),cmd:None,key:None,cap:Some("charge"),cap_def:true,opts:&[O{v:"100",id:Some("Normal"),en:Some("Normal")},O{v:"80",id:Some("80%"),en:Some("80%")}],lo:0,hi:0,step:0,unit:None},
    F{tier:2,grp:"alat",id:"dac",kind:K::Slider,n_id:"Penguat suara",n_en:"Audio gain",d_id:"Menaikkan volume keluaran audio internal. Terlalu tinggi bisa pecah.",d_en:"Raises internal audio output level. Too high may distort.",tag:None,tag_en:None,warn:false,def:Some("0"),rec:None,why_id:None,why_en:None,cmd:Some("feat"),key:Some("tools_dac"),cap:Some("dac"),cap_def:true,opts:&[],lo:0,hi:127,step:1,unit:None},
    F{tier:2,grp:"alat",id:"led",kind:K::Chips,n_id:"Lampu LED",n_en:"LED light",d_id:"Warna lampu LED di HP, bila ada.",d_en:"LED colour on the phone, if present.",tag:None,tag_en:None,warn:false,def:Some("off"),rec:None,why_id:None,why_en:None,cmd:None,key:Some("tools_led"),cap:Some("led"),cap_def:true,opts:&[O{v:"off",id:Some("Mati"),en:Some("Off")},O{v:"red",id:Some("Merah"),en:Some("Red")},O{v:"green",id:Some("Hijau"),en:Some("Green")},O{v:"blue",id:Some("Biru"),en:Some("Blue")}],lo:0,hi:0,step:0,unit:None},
];
