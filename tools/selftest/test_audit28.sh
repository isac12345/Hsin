#!/bin/sh
# Regresi audit 28 Des (baca balik thermal, batas CPU, versi companion, rearm gamefx, rapikan): sh test_audit28.sh
D="$(cd "$(dirname "$0")" && pwd)"
M="$(cd "${MODULE_DIR:-$D/../../module}" && pwd)"; C="$M/common"
T=$(mktemp -d "${TMPDIR:-/tmp}/audit28.XXXXXX"); trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
chk() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; else FAIL=$((FAIL+1)); printf '  FAIL %s (dapat=[%s] harap=[%s])\n' "$1" "$2" "$3"; fi; }
ada() { [ -e "$1" ] && echo ada || echo tidak; }
mkdir -p "$T/bin" "$T/st"
for c in wm settings am pm input service setprop resetprop; do printf '#!/bin/sh\nexit 0\n' > "$T/bin/$c"; done
printf '#!/bin/sh\nexit 1\n' > "$T/bin/pidof"
printf '#!/bin/sh\n[ "$1" = -l ] && echo game\necho "$*" >> "%s/cmd.log"\nexit 0\n' "$T" > "$T/bin/cmd"
printf '#!/bin/sh\ncat "%s/dumpsys.txt" 2>/dev/null\n' "$T" > "$T/bin/dumpsys"
printf '#!/bin/sh\n[ "$1" = ro.build.version.sdk ] && echo 34\n[ "$1" = sys.boot_completed ] && echo 1\nexit 0\n' > "$T/bin/getprop"
chmod +x "$T"/bin/*; PATH="$T/bin:$PATH"
export HSIN_STATE_DIR="$T/st" HSIN_WORK_DIR="$T/st" HSIN_CONF_DIR="$T/st" HSIN_LOG_FILE="$T/st/log"

echo "== thermal: kernel menolak tulisan"
mkdir -p "$T/th/thermal_zone0" "$T/pw/battery"; echo 360 > "$T/pw/battery/temp"
echo soc-thermal > "$T/th/thermal_zone0/type"; ln -s /proc/self/oom_score_adj "$T/th/thermal_zone0/mode"   # bisa dibuka tulis, "disabled" ditolak (root maupun bukan)
SYSFS_THERMAL_PREFIX="$T/th" SYSFS_POWER_PREFIX="$T/pw" dash -c '. "$1/tweaks.sh"; tw_thermal_off 1' _ "$C" >/dev/null 2>&1
chk "tidak mengaku berhasil" "$(grep -c 'APPLIED. thermal dimatikan' "$T/st/log")" 0
chk "tidak meninggalkan penanda" "$(ada "$T/st/.tw_thermal_prev"),$(ada "$T/st/THERMAL_GUARD_OFF")" tidak,tidak

echo "== batas CPU dipasang ulang bila ditimpa"
p="$T/cpu/policy0"; mkdir -p "$p"; echo 1612000 > "$p/scaling_max_freq"
echo "$p/scaling_max_freq 1378000" > "$T/st/.cpu_target"
reassert() { dash -c '. "$1/cpu_reassert.sh" 2>/dev/null; cpu_reassert' _ "$C" >/dev/null 2>&1; }
reassert; chk "nilai naik diturunkan lagi" "$(cat "$p/scaling_max_freq")" 1378000
echo 1000000 > "$p/scaling_max_freq"; reassert
chk "batas vendor yang lebih rendah dibiarkan" "$(cat "$p/scaling_max_freq")" 1000000
for f in .gh_active .game_t0 .adapt_own boost_level .hsind_prev .ovd_prev; do
    echo 1612000 > "$p/scaling_max_freq"; : > "$T/st/$f"; reassert
    chk "diam saat ada $f" "$(cat "$p/scaling_max_freq")" 1612000; rm -f "$T/st/$f"
done
chk "watchdog memanggilnya" "$(grep -c 'cpu_reassert' "$C/watchdog.sh" | awk '{print ($1>0)}')" 1

echo "== apply ulang profil yang sama dari pengguna"
echo balanced > "$T/st/current_state"; : > "$T/st/log"
mkdir -p "$T/ap"; cp "$C/apply_now.sh" "$T/ap/"   # tanpa modul lain: cukup lihat apakah lolos dari SKIPPED
dash "$T/ap/apply_now.sh" balanced manual >/dev/null 2>&1
chk "manual tidak dilewati" "$(grep -c 'already current' "$T/st/log")" 0
: > "$T/st/log"; dash "$T/ap/apply_now.sh" balanced monitor >/dev/null 2>&1
chk "monitor tetap dilewati" "$(grep -c 'already current' "$T/st/log")" 1

echo "== adapt tidak membekukan uperf/fas-rs untuk game yang prosesnya sudah mati"
own() {   # $1=rc pidof game -> "own,beku"
    rm -f "$T"/st/.adapt_own "$T"/st/.adapt_prev "$T"/st/.adapt_stopped "$T"/st/.ovd_active
    mkdir -p "$T/ow/policy0"; echo 500000 > "$T/ow/policy0/scaling_min_freq"; echo 1612000 > "$T/ow/policy0/scaling_max_freq"
    AD_CPUFREQ="$T/ow" G="$1" dash -c '. "$1/adapt.sh" >/dev/null 2>&1; AD_STATE="$HSIN_STATE_DIR"; AD_CPUFREQ="$T/ow"
        AD_OWN_FILE="$AD_STATE/.adapt_own"; AD_OWN_PREV="$AD_STATE/.adapt_prev"; AD_OWN_STOP="$AD_STATE/.adapt_stopped"; AD_OWN=0
        pidof() { case "$1" in com.contoh.game) [ "$G" = 0 ] && echo 1234 ;; *) return 1 ;; esac; }
        ad_gpu_dir() { return 1; }; hsind_aktif() { return 1; }; ad_log() { :; }; ad_own_freeze() { : > "$AD_OWN_STOP"; }
        ad_own_on com.contoh.game; echo "$AD_OWN,$([ -e "$AD_OWN_STOP" ] && echo beku || echo bebas)"' _ "$C"
}
export T
chk "game hidup: adapt memegang" "$(own 0)" 1,beku
chk "game mati: adapt diam" "$(own 1)" 0,bebas
rm -f "$T"/st/.adapt_own "$T"/st/.adapt_prev "$T"/st/.adapt_stopped

echo "== Suhsin membekukan lagi engine yang terbangun (pid sama)"
sleep 60 >/dev/null 2>&1 & SP=$!
r=$(SP=$SP T="$T" dash -c 'eval "$(sed -n "/^keep_frozen()/,/^}/p" "$1/overdrive.sh")"
    OVD_STOPPED="$T/st/.ovd_stopped"; echo " $SP" > "$OVD_STOPPED"
    pidof() { [ "$1" = fas-rs ] && echo "$SP"; }
    keep_frozen; sleep 0.2; sed "s/.*) //" /proc/$SP/stat | cut -c1' _ "$C")
chk "pid terdaftar yang jalan lagi dibekukan" "$r" T
kill -CONT $SP 2>/dev/null; kill $SP 2>/dev/null; rm -f "$T/st/.ovd_stopped"

echo "== versionCode companion"
echo '    versionCode=50 minSdk=26 targetSdk=34' > "$T/dumpsys.txt"
chk "hanya angka versionCode" "$(dash -c '. "$1/companion_install.sh"; hsin_companion_installed_code' _ "$C")" 50

echo "== gamefx set memasang Game Mode sebelum game dibuka"
: > "$T/cmd.log"
dash "$C/hsinctl.sh" gamefx set com.contoh.game downscale 0.7 >/dev/null 2>&1
chk "cmd game set dipanggil" "$(grep -c '^game set .*--downscale 0.7.*com.contoh.game' "$T/cmd.log" | awk '{print ($1>0)}')" 1

echo "== rapikan"
printf 'a.b:fps=60\n\000sampah\n' > "$T/st/game_opts.conf"
dash "$C/hsinctl.sh" gamefx set com.contoh.game cpu 80 >/dev/null 2>&1
chk "tidak menulis 'Binary file'" "$(grep -ac 'Binary file' "$T/st/game_opts.conf")" 0
chk "opsi lama tetap ada" "$(grep -ac '^a.b:fps=60' "$T/st/game_opts.conf")" 1
led=$(dash -c 'tw_wr() { echo "$1=$2"; }; tw_rd() { echo 255; }; tw_num() { :; }; eval "$(sed -n "/^tw_led_set()/,/^}/p" "$1/tweaks.sh")"; tw_led_set green' _ "$C")
chk "LED lain dimatikan" "$(echo "$led" | grep -c '=0$')" 2

echo "== cmd game dari dalam loop event (stdin = pipa/FIFO ditolak Android)"
printf '#!/bin/sh\n[ -p /dev/stdin ] && exit 1\n[ "$1" = -l ] && { echo "  game"; exit 0; }\n[ "$2" = list-configs ] && echo "{2=[Game Mode:2,Scaling:0.75]}"\nexit 0\n' > "$T/bin/cmd"
gm() { echo event | dash -c '. "$1/gamehooks.sh"; shift; "$@" && echo ya || echo tidak' _ "$C" "$@" 2>/dev/null | tail -n 1; }
chk "daftar Game Mode terbaca" "$(gm _gh_gm_listed com.contoh.game 0.75 off)" ya
chk "cmd game dikenali" "$(gm _gh_gamecmd_ok)" ya
chk "set diterima" "$(gm eval '_ghg_pkg=com.contoh.game; _gh_gm_try 2 0.75 off')" ya
chk "monitor tidak meneruskan FIFO ke penanganan event" "$(grep -c 'handle_foreground_event "$EVENT_PKG" "event" </dev/null' "$C/monitor.sh")" 1

echo "== Suhsin keluar di baterai 50C"
ts() { dash -c 'eval "$(sed -n "/^temp_state()/,/^}/p" "$1/overdrive.sh")"; num() { :; }; conf_int() { echo "$2"; }
    soc_temp_c() { echo 60; }; batt_temp_dc() { echo "$2"; }; t=$2; batt_temp_dc() { echo "$t"; }; temp_state; echo $?' _ "$C" "$1"; }
chk "49C: lanjut" "$(ts 490)" 0
chk "50C: keluar" "$(ts 500)" 2

printf '\nPASS=%s FAIL=%s\n' "$PASS" "$FAIL"; [ "$FAIL" -eq 0 ]
