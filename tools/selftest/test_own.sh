#!/bin/sh
# Uji Adapt memegang frekuensi CPU/GPU (adapt.sh: ad_own_*) dengan sysfs palsu: sh test_own.sh
D="$(cd "$(dirname "$0")" && pwd)"
C="${COMMON_DIR:-$D/../../module/common}"
T=$(mktemp -d "${TMPDIR:-/tmp}/own.XXXXXX")
trap 'kill $(cat "$T"/sleep.pid 2>/dev/null) 2>/dev/null; rm -rf "$T"' EXIT
PASS=0; FAIL=0
chk() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; else FAIL=$((FAIL+1)); printf '  FAIL %s (dapat=[%s] harap=[%s])\n' "$1" "$2" "$3"; fi; }

mkdir -p "$T/state" "$T/cf/policy0" "$T/cf/policy6" "$T/df/gpu" "$T/power/battery" "$T/thermal/thermal_zone0" "$T/bin"
# daftar frekuensi palsu (sengaja bukan angka HP tertentu)
for p in policy0 policy6; do
    d="$T/cf/$p"
    if [ "$p" = policy0 ]; then printf '500000 800000 1000000 1300000 1600000 \n' > "$d/scaling_available_frequencies"; mx=1600000
    else printf '700000 1100000 1500000 1900000 2300000\n' > "$d/scaling_available_frequencies"; mx=2300000; fi
    printf '%s\n' "$mx" > "$d/cpuinfo_max_freq"
    printf '%s\n' "$(cut -d' ' -f1 "$d/scaling_available_frequencies")" > "$d/cpuinfo_min_freq"
    cp "$d/cpuinfo_min_freq" "$d/scaling_min_freq"
    printf '%s\n' "$mx" > "$d/scaling_max_freq"
done
printf '200000000 300000000 400000000 500000000 600000000\n' > "$T/df/gpu/available_frequencies"
printf '200000000\n' > "$T/df/gpu/min_freq"; printf '600000000\n' > "$T/df/gpu/max_freq"
printf '361\n' > "$T/power/battery/temp"; printf '80\n' > "$T/power/battery/capacity"
printf '45000\n' > "$T/thermal/thermal_zone0/temp"; printf 'soc-thmzone\n' > "$T/thermal/thermal_zone0/type"
# uperf/fas-rs palsu: proses sleep sungguhan supaya SIGSTOP/SIGCONT bisa diperiksa
sleep 300 >/dev/null 2>&1 & echo $! > "$T/sleep.pid"
cat > "$T/bin/pidof" <<EOP
#!/bin/sh
for a in "\$@"; do case "\$a" in fas-rs) cat "$T/sleep.pid" ;; com.game.*) echo 999999 ;; esac; done
EOP
chmod +x "$T/bin/pidof"; PATH="$T/bin:$PATH"
st() { sed 's/.*) //' "/proc/$(cat "$T/sleep.pid")/stat" 2>/dev/null | cut -c1; }

printf '#!/bin/sh\necho "$*" >> "$T_HUD_LOG"\n' > "$T/hud.sh"
export T_HUD_LOG="$T/hud.log"
export AD_HUD="$T/hud.sh"
export HSIN_CONF_DIR="$T/state" HSIN_LOG_FILE="$T/log" AD_DIR="$T/state/adapt" AD_STATE="$T/state"
export HSIN_STATE_DIR="$T/state" HSIN_SYS_CPUFREQ="$T/cf" HSIN_SYS_DEVFREQ="$T/df"
export SYSFS_POWER_PREFIX="$T/power" SYSFS_THERMAL_PREFIX="$T/thermal" SYSFS_MODULE_PREFIX="$T/mod"
mkdir -p "$T/mod"
. "$C/gameboost.sh" 2>/dev/null
. "$C/adapt.sh"
AD_WARM_SECS=0; AD_FIRST_WARM=0; AD_SAMP_GAP=0; AD_MIGRATE=0
ad_psi() { printf '%s' "${T_PSI:-5}"; }
ad_psi_v() { AD_R=${T_PSI:-5}; }
ad_memavail_kb() { printf '2000000'; }
ad_memavail_v() { AD_R=2000000; }
monitor_fps_stat() { [ "$T_FPS" = none ] || printf '%s' "${T_FPS:-60 60 16}"; }
get_game_profile() { case "$1" in com.game.*) printf 'performance' ;; *) : ;; esac; }
ad_in_call() { return 1; }
date() { if [ -n "$T_NOW" ]; then printf '%s\n' "$T_NOW"; else command date "$@"; fi; }
ad_tier_beban() { printf '1'; }
printf 'balanced\n' > "$AD_STATE/active_profile"
ad_auto_tune() { :; }
ad_preset_learn() { :; }
ad_saran() { :; }
mn() { cat "$T/cf/$1/scaling_min_freq"; }
mx() { cat "$T/cf/$1/scaling_max_freq"; }
in_list() { for _x in $2; do [ "$_x" = "$1" ] && return 0; done; return 1; }

echo "== ad_own_floor: hasil selalu ada di daftar dan >= target"
okall=1
for pct in 0 10 25 50 70 90 100; do
    for p in policy0 policy6; do
        f=$(ad_own_floor $pct "$T/cf/$p"); L=$(cat "$T/cf/$p/scaling_available_frequencies"); M=$(cat "$T/cf/$p/cpuinfo_max_freq")
        tgt=$(( (M / 100) * pct ))
        in_list "$f" "$L" || okall=0
        [ "$f" -ge "$tgt" ] || okall=0
    done
done
chk "semua persen snap ke daftar" "$okall" "1"
chk "50% policy0" "$(ad_own_floor 50 "$T/cf/policy0")" "800000"
chk "100% = frekuensi tertinggi" "$(ad_own_floor 100 "$T/cf/policy6")" "2300000"
chk "GPU 70%" "$(ad_own_floor 70 "$T/df/gpu")" "500000000"
printf '9999999\n' > "$T/cf/policy0/cpuinfo_max_freq"
chk "amplop: tidak melewati cpuinfo_max" "$(ad_own_floor 100 "$T/cf/policy0")" "1600000"
printf '1600000\n' > "$T/cf/policy0/cpuinfo_max_freq"

echo "== ad_own_on / ad_own_off memulihkan persis"
T_NOW=1000
ad_own_on com.game.a; r=$?
chk "ad_own_on berhasil" "$r" "0"
chk "penanda ada" "$([ -f "$AD_OWN_FILE" ] && echo ada)" "ada"
chk "fas-rs dibekukan (T)" "$(st)" "T"
AD_BEBAN=3; AD_PKG=com.game.a; ad_own_apply
chk "beban 3: min policy0 90%" "$(mn policy0)" "1600000"
chk "beban 3: min policy6 90%" "$(mn policy6)" "2300000"
chk "beban 3: min GPU 90%" "$(cat "$T/df/gpu/min_freq")" "600000000"
ad_own_off selesai
chk "min policy0 kembali" "$(mn policy0)" "500000"
chk "max policy0 kembali" "$(mx policy0)" "1600000"
chk "min GPU kembali" "$(cat "$T/df/gpu/min_freq")" "200000000"
chk "penanda hilang" "$([ -f "$AD_OWN_FILE" ] || [ -f "$AD_OWN_PREV" ] || [ -f "$AD_OWN_STOP" ] && echo ada || echo hilang)" "hilang"
chk "fas-rs dilanjutkan" "$([ "$(st)" = T ] && echo beku || echo jalan)" "jalan"

echo "== urutan tulis: naik max dulu lalu min; turun min saja"
printf '800000\n' > "$T/cf/policy0/scaling_max_freq"   # max sedang diturunkan (mis. thermal)
ad_own_on com.game.b
WL="$T/wr.log"; : > "$WL"
ad_wr() { printf '%s %s\n' "$1" "$2" >> "$WL"; printf '%s' "$2" > "$1" 2>/dev/null; }
AD_BEBAN=2; AD_OWN_LAST=0; ad_own_apply
L=$(grep policy0 "$WL" | sed 's#.*/##' | cut -d' ' -f1 | tr '\n' ' ')
chk "naik: max lalu min" "$L" "scaling_max_freq scaling_min_freq "
: > "$WL"; T_NOW=1100; AD_BEBAN=1; ad_own_apply
L=$(grep policy0 "$WL" | sed 's#.*/##' | cut -d' ' -f1 | tr '\n' ' ')
chk "turun: hanya min" "$L" "scaling_min_freq "
ad_own_off selesai
chk "max asli (800000) dipulihkan" "$(mx policy0)" "800000"
printf '1600000\n' > "$T/cf/policy0/scaling_max_freq"
ad_wr() { printf '%s' "$2" > "$1" 2>/dev/null; }

echo "== suhu dan baterai menahan kenaikan"
T_NOW=2000; ad_own_on com.game.c; AD_BEBAN=1; AD_OWN_LAST=0; ad_own_apply
printf '490\n' > "$T/power/battery/temp"     # 49 C
T_NOW=2100; AD_BEBAN=3; ad_own_apply
chk "49 C: lantai tidak naik" "$(mn policy0)" "800000"
printf '361\n' > "$T/power/battery/temp"
printf '71000\n' > "$T/thermal/thermal_zone0/temp"
T_NOW=2200; ad_own_apply
chk "SoC 71 C: lantai tidak naik" "$(mn policy0)" "800000"
printf '45000\n' > "$T/thermal/thermal_zone0/temp"
printf '10\n' > "$T/power/battery/capacity"
T_NOW=2300; ad_own_apply
chk "baterai 10%: lantai tidak naik" "$(mn policy0)" "800000"
printf '80\n' > "$T/power/battery/capacity"
T_NOW=2400; ad_own_apply
chk "normal lagi: naik ke 90%" "$(mn policy0)" "1600000"
printf '510\n' > "$T/power/battery/temp"     # 51 C: turun selalu boleh
T_NOW=2401; AD_BEBAN=1; ad_own_apply
chk "51 C: turun tidak ditahan" "$(mn policy0)" "800000"
printf '361\n' > "$T/power/battery/temp"
T_NOW=2405; AD_BEBAN=3; ad_own_apply
chk "jeda <20 dtk menahan" "$(mn policy0)" "800000"
T_NOW=2425; ad_own_apply
chk "jeda terpenuhi: naik" "$(mn policy0)" "1600000"
ad_own_off selesai

echo "== suhu tidak terbaca: hanya satu kenaikan per sesi"
T_NOW=3000; ad_own_on com.game.d; AD_BEBAN=1; AD_OWN_LAST=0; ad_own_apply
chk "lantai awal 50%" "$(mn policy0)" "800000"
rm -f "$T/power/battery/temp" "$T/thermal/thermal_zone0/temp"
T_NOW=3100; AD_BEBAN=2; ad_own_apply
chk "tak terbaca: kenaikan pertama boleh" "$(mn policy0)" "1300000"
T_NOW=3200; AD_BEBAN=3; ad_own_apply
chk "tak terbaca: kenaikan kedua ditahan" "$(mn policy0)" "1300000"
ad_own_off selesai
printf '361\n' > "$T/power/battery/temp"; printf '45000\n' > "$T/thermal/thermal_zone0/temp"

echo "== tanpa kuota naik per sesi (arahan A1)"
T_NOW=3000; ad_own_on com.game.d; AD_BEBAN=1; AD_OWN_LAST=0; ad_own_apply
for i in 1 2 3 4 5 6; do
    T_NOW=$((T_NOW + 50)); AD_BEBAN=2; ad_own_apply
    T_NOW=$((T_NOW + 50)); AD_BEBAN=3; ad_own_apply
    T_NOW=$((T_NOW + 50)); AD_BEBAN=1; ad_own_apply
done
chk "perubahan tercatat <= batas+turun" "$([ "$AD_OWN_N" -ge 3 ] && echo ok)" "ok"
T_NOW=$((T_NOW + 50)); AD_BEBAN=3; ad_own_apply
chk "tetap bisa naik setelah banyak perubahan" "$(mn policy0)" "1600000"
ad_own_off selesai

echo "== kernel menolak: jatuh ke perilaku lama"
T_NOW=4000; ad_own_on com.game.e; AD_BEBAN=2; AD_OWN_LAST=0
ad_wr() { :; }
ad_own_apply
chk "AD_OWN mati" "$AD_OWN" "0"
chk "penanda hilang" "$([ -f "$AD_OWN_FILE" ] && echo ada || echo hilang)" "hilang"
chk "fas-rs dilanjutkan" "$([ "$(st)" = T ] && echo beku || echo jalan)" "jalan"
chk "log mencatat" "$(grep -c 'kernel menolak lantai' "$T/log")" "1"
ad_wr() { printf '%s' "$2" > "$1" 2>/dev/null; }

echo "== sakelar ADAPT_OWN=off"
printf 'off\n' > "$AD_STATE/ADAPT_OWN"
ad_own_on com.game.f; r=$?
chk "ad_own_on ditolak" "$r" "1"
chk "tidak ada penanda" "$([ -f "$AD_OWN_FILE" ] && echo ada || echo tidak)" "tidak"
chk "fas-rs tidak dibekukan" "$(st)" "S"
rm -f "$AD_STATE/ADAPT_OWN"

echo "== penanda ada: gameboost dan engine tidak menyentuh frekuensi"
ad_own_on com.game.g
printf '1\n' > "$T/x_node"
mkdir -p "$T/n/cpufreq/policy0"; printf '500000\n' > "$T/n/cpufreq/policy0/scaling_min_freq"
: > "$T/log"
_gb_log() { printf '%s %s\n' "$1" "$2" >> "$T/gblog"; }
_gb_write "$T/n/cpufreq/policy0/scaling_min_freq" 900000 cpu
chk "gameboost tidak menulis" "$(cat "$T/n/cpufreq/policy0/scaling_min_freq")" "500000"
chk "gameboost mencatat SKIPPED" "$(grep -c 'Hsin memegang' "$T/gblog")" "1"
if ( . "$C/engine.sh" >/dev/null 2>&1; type apply_tweak >/dev/null 2>&1 ); then
    ( . "$C/engine.sh" >/dev/null 2>&1; LOG_FILE="$T/elog"; log_msg() { printf '%s %s %s\n' "$1" "$2" "$3" >> "$T/elog"; }
      apply_tweak cpu "$T/n/cpufreq/policy0/scaling_min_freq" 900000 >/dev/null 2>&1 )
    chk "engine tidak menulis" "$(cat "$T/n/cpufreq/policy0/scaling_min_freq")" "500000"
    chk "engine mencatat SKIPPED" "$(grep -c 'Hsin memegang' "$T/elog" 2>/dev/null)" "1"
fi
ad_own_off selesai

echo "== sesi lewat ad_tick: mulai, Puncak menang, selesai"
T_NOW=5000; T_FPS="60 60 16"
ad_tick com.game.h
chk "penanda ada setelah ad_tick" "$([ -f "$AD_OWN_FILE" ] && echo ada || echo tidak)" "ada"
chk "lantai awal 50%" "$(mn policy0)" "800000"
: > "$AD_STATE/.ovd_active"
T_NOW=5010; ad_tick com.game.h
chk "Puncak: penanda hilang" "$([ -f "$AD_OWN_FILE" ] && echo ada || echo hilang)" "hilang"
chk "Puncak: nilai asli kembali" "$(mn policy0)" "500000"
rm -f "$AD_STATE/.ovd_active"
T_NOW=5100; ad_tick com.game.h
chk "sesi baru setelah Puncak" "$([ -f "$AD_OWN_FILE" ] && echo ada || echo tidak)" "ada"
ad_tick com.other.app
chk "pindah app: ditahan dalam grace (sesi belum selesai)" "$([ -f "$AD_OWN_FILE" ] && echo ada || echo hilang)" "ada"
T_NOW=5130; ad_tick com.other.app
chk "pindah app: selesai setelah grace 25 dtk" "$([ -f "$AD_OWN_FILE" ] && echo ada || echo hilang)" "hilang"
chk "nilai asli kembali" "$(mn policy6)" "700000"

# Meninggalkan game sekarang ditahan grace 20-30 dtk: tes yang ingin sesi selesai menunggu melewatinya.
leave_app() { ad_tick com.other.app; T_NOW=$((T_NOW + 31)); ad_tick com.other.app; }

echo "== benih perangkat dan game baru"
mkdir -p "$T/cpu"; for i in 0 1 2 3 4 5 6 7; do mkdir -p "$T/cpu/cpu$i"; done
export HSIN_SYS_CPU="$T/cpu"
printf 'REFRESH_MAX=90\n' > "$AD_STATE/device_profile.env"
ad_dev_seed
chk "kelas mid (8 core, 2,3 GHz)" "$(sed -n 's/^AD_DEV_TIER=//p' "$AD_STATE/device_profile.env")" "mid"
chk "benih resolusi mid" "$(sed -n 's/^AD_DS_SEED=//p' "$AD_STATE/device_profile.env")" "85"
chk "benih FPS = refresh layar" "$(sed -n 's/^AD_FPS_SEED=//p' "$AD_STATE/device_profile.env")" "90"
printf 'REFRESH_MAX=90\n' > "$AD_STATE/device_profile.env"; rm -rf "$T/cpu/cpu4" "$T/cpu/cpu5" "$T/cpu/cpu6" "$T/cpu/cpu7"
ad_dev_seed
chk "kelas low (4 core)" "$(sed -n 's/^AD_DEV_TIER=//p' "$AD_STATE/device_profile.env")" "low"
chk "benih resolusi low lebih rendah" "$(sed -n 's/^AD_DS_SEED=//p' "$AD_STATE/device_profile.env")" "80"
chk "benih FPS low turun satu tangga" "$(sed -n 's/^AD_FPS_SEED=//p' "$AD_STATE/device_profile.env")" "60"
cat > "$T/hsc.sh" <<'EOH'
#!/bin/sh
echo "$*" >> "$T_HSC_LOG"
EOH
export AD_HSC="$T/hsc.sh" T_HSC_LOG="$T/hsc.log"; : > "$T_HSC_LOG"
ad_seed_game com.game.baru
chk "game baru diberi benih" "$(cat "$T_HSC_LOG")" "gameauto set com.game.baru 0.80 60"
: > "$T_HSC_LOG"; printf 'com.game.punya:downscale=0.60\n' > "$AD_STATE/game_opts.conf"
ad_seed_game com.game.punya
chk "pilihan yang ada tidak ditimpa" "$(cat "$T_HSC_LOG")" ""
printf 'com.game.mati:AUTO=off\n' >> "$AD_STATE/game_opts.conf"
ad_seed_game com.game.mati
chk "AUTO=off tidak diberi benih" "$(cat "$T_HSC_LOG")" ""
rm -f "$AD_STATE/game_opts.conf"
rm -rf "$AD_DIR"; T_NOW=9000; ad_tick com.game.pertama
chk "sesi pertama lewat ad_tick: benih" "$(grep '^gameauto' "$T_HSC_LOG")" "gameauto set com.game.pertama 0.80 60"
: > "$T_HSC_LOG"; ad_tick com.other.app; T_NOW=9100; ad_tick com.game.pertama
chk "sesi kedua: tanpa benih lagi" "$(grep '^gameauto' "$T_HSC_LOG")" ""
leave_app
echo "== penanda memuat lantai sekarang; ENGINE_MODE=off tidak dilanjutkan"
T_NOW=9500; ad_own_on com.game.m; AD_BEBAN=2; AD_PKG=com.game.m; AD_OWN_LAST=0; ad_own_apply
chk "penanda baris 3 = lantai CPU/GPU" "$(sed -n 3p "$AD_OWN_FILE")" "70/70"
printf 'off\n' > "$AD_STATE/ENGINE_MODE"
ad_own_off selesai
chk "ENGINE_MODE=off: fas-rs tetap beku" "$(st)" "T"
rm -f "$AD_STATE/ENGINE_MODE"; kill -CONT "$(cat "$T/sleep.pid")"
echo "== audit: reset dari luar, peringatan tanpa sampel, penanda sesi lama"
rm -rf "$AD_DIR"; T_NOW=20000; T_FPS="60 60 16"; AD_WARM_SECS=0
ad_tick com.game.r1; T_NOW=20010; ad_tick com.game.r1; T_NOW=20020; ad_tick com.game.r1
: > "$AD_DIR/com.game.r1.reset"
T_NOW=20030; ad_tick com.game.r1
chk "reset: penanda dihapus monitor" "$([ -f "$AD_DIR/com.game.r1.reset" ] && echo ada || echo hilang)" "hilang"
chk "reset: sampel memori hanya yang sesudahnya" "$AD_SN" "1"
chk "reset: dilog" "$(grep -c 'direset dari luar' "$T/log")" "1"
leave_app
T_FPS=none; T_NOW=21000; ad_tick com.game.r2; T_NOW=21100; ad_tick com.game.r2; T_NOW=21200; ad_tick com.game.r2
chk "tanpa sampel: satu peringatan" "$(grep -c 'r2 belum menghasilkan sampel\|com.game.r2 belum menghasilkan' "$T/log")" "1"
leave_app
printf 'x|1|1|1\n' > "$AD_STATE/.adapt_now"; AD_OPEN=0; ad_own_recover
chk "penanda .adapt_now lama dihapus" "$([ -f "$AD_STATE/.adapt_now" ] && echo ada || echo hilang)" "hilang"
T_FPS="60 60 16"
echo "== sampel per jendela 10 dtk, riwayat dibatasi, migrasi data lama"
AD_SAMP_GAP=10; rm -rf "$AD_DIR"; T_FPS="60 60 16"; T_NOW=30000
ad_tick com.game.s1; ad_tick com.game.s1; T_NOW=30002; ad_tick com.game.s1; T_NOW=30004; ad_tick com.game.s1
chk "empat tick dalam 4 dtk: satu sampel" "$AD_SN" "1"
T_NOW=30012; ad_tick com.game.s1
chk "10 dtk kemudian: sampel kedua" "$AD_SN" "2"
leave_app
AD_SAMP_GAP=0
printf 'n=2400\nsum_p1=144000\njank_n=240\n' > "$AD_DIR/com.game.s2.conf"
AD_PKG=com.game.s2; AD_SN=0; AD_SS=0; AD_SJ=0; ad_save
chk "riwayat dibatasi 2000" "$(ad_cget com.game.s2 n)" "2000"
chk "rata-rata p1 tetap 60" "$(ad_cget com.game.s2 p1_avg)" "60"
chk "jank tetap 10%" "$(ad_cget com.game.s2 jank_pct)" "10"
rm -rf "$AD_DIR" "$AD_STATE/.stats_v2"; mkdir -p "$AD_DIR"; AD_MIGRATE=1
printf 'n=500\nsum_p1=15000\njank_n=50\np1_avg=30\njank_pct=10\n' > "$AD_DIR/com.game.s3.conf"
ad_open com.game.s3; ad_end
chk "migrasi: n dibagi 5" "$(ad_cget com.game.s3 n)" "100"
chk "migrasi: sum_p1 dibagi 5" "$(ad_cget com.game.s3 sum_p1)" "3000"
chk "migrasi: rata-rata tetap" "$(ad_cget com.game.s3 p1_avg)" "30"
ad_open com.game.s3; ad_end
chk "migrasi hanya sekali" "$(ad_cget com.game.s3 n)" "100"
AD_MIGRATE=0
rm -rf "$AD_DIR" "$AD_STATE/.stats_v2"; mkdir -p "$AD_DIR"; AD_MIGRATE=1
printf 'n=500\nsum_p1=15000\njank_n=50\n' > "$AD_DIR/com.game.s4.conf"
mkdir "$AD_STATE/.stats_v2"   # direktori: -f gagal, tulis penanda gagal (meniru penyimpanan tak bisa ditulis)
ad_migrate_v2; chk "penanda gagal ditulis: data tidak dibagi" "$(ad_cget com.game.s4 n)" "500"
rmdir "$AD_STATE/.stats_v2"; AD_MIGRATE=0
echo "== dir common benar walau MODDIR=.../common (seperti monitor.sh)"
chk "MODDIR=common: AD_COMMON tetap dir common" \
    "$( ( unset AD_COMMON; MODDIR="$C"; . "$C/adapt.sh"; printf '%s' "$AD_COMMON" ) )" "$C"
chk "MODDIR=akar modul: AD_COMMON = akar/common" \
    "$( ( unset AD_COMMON; MODDIR="${C%/common}"; . "$C/adapt.sh"; printf '%s' "$AD_COMMON" ) )" "$C"
echo "== daemon FPS diarahkan ke game yang baru dibuka"
rm -f "$T_HUD_LOG"; ad_open com.game.f1; ad_end
chk "game: daemon diarahkan" "$(cat "$T_HUD_LOG")" "--fpsd com.game.f1"
rm -f "$T_HUD_LOG"; ad_open com.other.app; ad_end
chk "bukan game: daemon tidak disentuh" "$(cat "$T_HUD_LOG" 2>/dev/null)" ""
printf '#!/bin/sh\necho "fpsd tidak aktif" >&2\nexit 1\n' > "$T/hud_fail.sh"
AD_HUD="$T/hud_fail.sh"; rm -f "$T/log"; ad_open com.game.f2; ad_end
chk "daemon gagal: dicatat di log" "$(grep -c 'daemon tidak siap' "$T/log")" "1"
AD_HUD="$T/hud.sh"
echo "== simpan berkala: sampel tidak hilang bila monitor mati di tengah sesi"
rm -rf "$AD_DIR"; AD_SAMP_GAP=0; T_FPS="60 60 16"; T_NOW=40000
ad_tick com.game.b1; T_NOW=40010; ad_tick com.game.b1; T_NOW=40030; ad_tick com.game.b1
chk "sebelum 60 dtk: belum tersimpan" "$(ad_cget com.game.b1 n)" ""
T_NOW=40070; ad_tick com.game.b1
chk "setelah 60 dtk: tersimpan tanpa ad_end" "$([ "$(ad_cget com.game.b1 n)" -ge 1 ] && echo ok)" "ok"
chk "memori dikosongkan setelah simpan (tidak dobel)" "$AD_SN" "0"
leave_app
echo "== pola loading: dibuang, dipelajari per game, drop panjang tetap dihitung"
AD_SAMP_GAP=10; AD_SAVE_EVERY=100000; AD_LOAD_LIMIT_DEF=60
rm -rf "$AD_DIR"; mkdir -p "$AD_DIR"; : > "$T/log"
T_NOW=50000; T_FPS="30 40 50"
ad_tick com.game.l1; T_NOW=50010; ad_tick com.game.l1; T_NOW=50020; ad_tick com.game.l1
chk "main normal: 3 sampel" "$AD_SN" "3"
T_FPS="2 6 120"                                   # layar loading: rata-rata 6 fps
for t in 50030 50040 50050 50060; do T_NOW=$t; ad_tick com.game.l1; done
chk "loading 40 dtk: tidak dicatat" "$AD_SN" "3"
chk "loading: tidak dihitung tersendat" "$AD_SJ" "0"
T_FPS="30 40 50"; T_NOW=50070; ad_tick com.game.l1
chk "pulih: loading dipelajari (load_n=1)" "$(ad_cget com.game.l1 load_n)" "1"
chk "pulih: load_max 40" "$(ad_cget com.game.l1 load_max)" "40"
chk "jendela campuran setelah loading dibuang" "$AD_SN" "3"
T_NOW=50082; ad_tick com.game.l1
chk "sesudahnya dicatat lagi" "$AD_SN" "4"
echo "== drop panjang (lebih dari batas) dihitung tersendat"
T_FPS="2 6 120"
for t in 50090 50100 50110 50120 50130 50140 50150 50160 50170 50180 50190 50200; do T_NOW=$t; ad_tick com.game.l1; done
chk "drop panjang: ada sampel tersendat" "$([ "$AD_SJ" -ge 1 ] && echo ya)" "ya"
chk "drop panjang: dilog" "$(grep -c 'drop panjang: com.game.l1' "$T/log")" "1"
T_FPS="30 40 50"; T_NOW=50210; ad_tick com.game.l1
leave_app
echo "== batas loading belajar dari loading game itu"
printf 'load_n=4\nload_sum=360\nload_max=120\n' > "$AD_DIR/com.game.l2.conf"
AD_PKG=com.game.l2; chk "batas dari riwayat (rata 90 -> 200, maks 135, dibatasi 180)" "$(ad_load_limit)" "180"
printf 'load_n=4\nload_sum=120\nload_max=40\n' > "$AD_DIR/com.game.l2.conf"
chk "loading singkat (rata 30 -> 80)" "$(ad_load_limit)" "80"
rm -f "$AD_DIR/com.game.l2.conf"; chk "tanpa riwayat: batas bawaan" "$(ad_load_limit)" "60"
echo "== FPS rata-rata main tanpa loading"
rm -rf "$AD_DIR"; mkdir -p "$AD_DIR"; : > "$T/log"; T_NOW=51000; T_FPS="30 40 50"
ad_tick com.game.f1; T_NOW=51010; ad_tick com.game.f1
T_FPS="1 4 100"; T_NOW=51020; ad_tick com.game.f1; T_NOW=51030; ad_tick com.game.f1
T_FPS="30 20 25"; T_NOW=51040; ad_tick com.game.f1
leave_app
chk "fps_avg = rata-rata jendela main (tanpa loading)" "$(ad_cget com.game.f1 fps_avg)" "40"
chk "n_avg tercatat" "$(ad_cget com.game.f1 n_avg)" "$(ad_cget com.game.f1 n)"
chk "log sesi memuat fps_rata" "$(grep -c 'selesai com.game.f1 .*sesi: fps_rata=40' "$T/log")" "1"
echo "== sesi pertama game: 5 menit awal (shader) tidak dicatat"
rm -rf "$AD_DIR"; mkdir -p "$AD_DIR"; AD_FIRST_WARM=300; AD_WARM_SECS=0; T_FPS="30 25 20"
T_NOW=52000; ad_tick com.game.first; T_NOW=52100; ad_tick com.game.first
chk "100 dtk pertama sesi 1: tidak dicatat" "$AD_SN" "0"
T_NOW=52320; ad_tick com.game.first
chk "lewat 300 dtk: dicatat" "$AD_SN" "1"
leave_app
T_NOW=53000; ad_tick com.game.first
chk "sesi 2: pemanasan normal, langsung dicatat" "$AD_SN" "1"
leave_app
AD_FIRST_WARM=0
echo "== sisa penanda lama (crash) dipulihkan"
ad_own_on com.game.i; AD_OWN=0; AD_OPEN=0
printf '1100000\n' > "$T/cf/policy0/scaling_min_freq"
ad_own_recover
chk "recover: penanda hilang" "$([ -f "$AD_OWN_FILE" ] && echo ada || echo hilang)" "hilang"
chk "recover: nilai asli" "$(mn policy0)" "500000"

echo "== pid beku yang tidak ada di daftar (crash antara STOP dan tulis) tetap dilanjutkan"
ad_own_on com.game.z
chk "dibekukan" "$(st)" "T"
printf '\n' > "$AD_OWN_STOP"            # daftar hilang/kosong, proses tetap beku
chk "masih beku" "$(st)" "T"
ad_own_off selesai
chk "dilanjutkan lewat pidof walau tidak tercatat" "$([ "$(st)" = T ] && echo beku || echo jalan)" "jalan"
echo "== daftar ditulis sebelum STOP (tmp+mv), tanpa berkas .tmp tersisa"
ad_own_on com.game.y
chk "daftar berisi pid" "$(tr -d '[:space:]' < "$AD_OWN_STOP")" "$(cat "$T/sleep.pid")"
chk "tanpa .tmp" "$([ -f "$AD_OWN_STOP.tmp" ] && echo ada || echo tidak)" "tidak"
ad_own_off selesai

echo
echo "HASIL: $PASS lolos, $FAIL gagal"
[ "$FAIL" -eq 0 ]
