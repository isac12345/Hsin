#!/bin/sh
# Penyelamat FPS, cooldown, batas baterai, batas per game vs lantai adapt, proses beku tanpa pemilik: sh test_monitor.sh
D="$(cd "$(dirname "$0")" && pwd)"
M="$(cd "${MODULE_DIR:-$D/../../module}" && pwd)"; C="$M/common"
T=$(mktemp -d "${TMPDIR:-/tmp}/monitor.XXXXXX")
trap 'for f in "$T"/*.pid "$T"/st/*.pid; do [ -f "$f" ] && kill -CONT $(cat "$f") 2>/dev/null && kill $(cat "$f") 2>/dev/null; done; rm -rf "$T"' EXIT
PASS=0; FAIL=0
chk() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; else FAIL=$((FAIL+1)); printf '  FAIL %s (dapat=[%s] harap=[%s])\n' "$1" "$2" "$3"; fi; }
mkdir -p "$T/st" "$T/pw/battery"; export T C
for f in handle_foreground_event gb_state_load gb_state_save gb_game_level gb_apply_level gb_rescue_aman check_fps_floor check_battery_status check_gb_grace_period _gb_force_level _gb_unforce_level monitor_rd; do
    sed -n "/^$f() *{/,/^}/p" "$C/monitor.sh"
done > "$T/fn.sh"
cat > "$T/stub.sh" <<'EOS'
STATE_DIR="$T/st"; HSIN_CONF_DIR="$T/st"; SYSFS_POWER_PREFIX="$T/pw"; MODDIR="$T"
GB_ACTIVE_FILE="$STATE_DIR/.gb_active"; GB_PENDING_FILE="$STATE_DIR/.gb_pending"; GB_COOLDOWN_COUNT_FILE="$STATE_DIR/.gb_cooldown_count"
FPS_LOW_FILE="$STATE_DIR/.fps_low"; FPS_RESCUE_FILE="$STATE_DIR/.fps_rescue"; FPS_OK_FILE="$STATE_DIR/.fps_ok"
LAST_EVENT_PKG_FILE="$STATE_DIR/.last"; HUD_FOREGROUND_FILE="$STATE_DIR/.hud"; CURRENT_STATE_FILE="$STATE_DIR/current_state"
GAME_T0_FILE="$STATE_DIR/.game_t0"; GAME_SNAP_DONE_FILE="$STATE_DIR/.snap"; LOG_FILE="$STATE_DIR/log"
GB_GRACE=1; GB_SAFETY_INTERVAL=15; GB_SAFETY_LAST=0; GB_COOLDOWN_SECS=60; FPS_OK_NEED=3; MONITOR_NOW=100
GB_FORCED_LEVEL=""; GB_BATT_LEVEL=""
monitor_uptime() { MONITOR_UP=10; }; monitor_log() { :; }; prof_lap() { :; }; check_fpsd_alive() { :; }; fps_drop_cause() { echo cpu; }
monitor_fps_stat_v() { MONITOR_FS="${P1:-10} ${P1:-10} 0"; MFS_AGE=0; }
gb_apply() { cat "$STATE_DIR/GAMEBOOST_LEVEL" 2>/dev/null >> "$T/apply.log" || echo balanced >> "$T/apply.log"; }
gb_restore() { :; }; gb_safety_check() { echo "${SUHU:-50000}"; }; thermal_kernel_cap() { :; }
thermal_user_thr() { TH_BASE_WARM=75000; TH_REL=70000; TH_GUARD_OFF=${GUARD:-0}; }
get_manual_profile() { echo balanced; }; get_game_profile() { case "$1" in com.game.a) echo performance ;; *) return 1 ;; esac; }
is_transient_package() { return 1; }; notify_mode_change() { :; }
EOS
printf '#!/bin/sh\nexit 0\n' > "$T/apply_now.sh"
reset() { rm -rf "$T/st"; mkdir -p "$T/st"; : > "$T/apply.log"; echo 80 > "$T/pw/battery/capacity"; echo Discharging > "$T/pw/battery/status"; : > "$T/st/.game_t0"; : > "$T/st/fpsd.out"; }
run() { dash -c '. "$T/stub.sh"; . "$T/fn.sh"; eval "$1"' _ "$1" 2>/dev/null; }
apply() { tr '\n' ' ' < "$T/apply.log" | sed 's/ $//'; }
tick() { run "check_fps_floor com.game.a"; }

echo "== mode event: keadaan dari proses anak sampai ke loop utama"
reset; run '( handle_foreground_event com.game.a event )'; : > "$T/apply.log"
P1=10 tick; P1=10 tick
chk "penyelamat FPS jalan" "$(apply)" extreme
reset; SUHU=80000 run '( handle_foreground_event com.game.a event )'
chk "level paksa karena panas tersimpan" "$(cat "$T/st/.mon_gb_forced" 2>/dev/null)" performance

echo "== penyelamat FPS dijaga suhu dan baterai"
siap() { reset; echo 1 > "$T/st/.gb_active"; echo 1 > "$T/st/.mon_game_perf"; }
siap; SUHU=80000 P1=10 tick; SUHU=80000 P1=10 tick; chk "panas: tidak boost" "$(apply)" ""
siap; SUHU=0 P1=10 tick; SUHU=0 P1=10 tick; chk "suhu tidak terbaca: tidak boost" "$(apply)" ""
siap; echo 20 > "$T/pw/battery/capacity"; P1=10 tick; P1=10 tick; chk "baterai 20%: tidak boost" "$(apply)" ""
siap; echo 0 > "$T/st/.gb_active"; P1=10 tick; P1=10 tick; chk "GameBoost tidak aktif: tidak boost" "$(apply)" ""
siap; P1=10 tick; P1=10 tick; P1=60 tick; chk "sekali pulih belum diturunkan" "$(apply)" extreme
P1=60 tick; P1=60 tick; chk "pulih stabil: kembali ke level game" "$(apply)" "extreme performance"
siap; P1=10 tick; P1=10 tick; i=0; while [ $i -lt 8 ]; do SUHU=80000 P1=10 tick; i=$((i+1)); done
chk "panas saat boost: diturunkan" "$(apply)" "extreme performance"

echo "== setelah dingin boost kembali ke level game"
siap; echo performance > "$T/st/.mon_gb_forced"; echo 3 > "$T/st/.gb_cooldown_count"
run check_gb_grace_period; chk "bukan balanced" "$(apply)" performance
chk "level paksa dilepas" "$(cat "$T/st/.mon_gb_forced")" ""

echo "== batas baterai"
bat() { echo "$1" > "$T/pw/battery/capacity"; echo "$2" > "$T/pw/battery/status"; run check_battery_status; }
reset
chk "14% = LOW" "$(bat 14 Discharging)" LOW
chk "29% = WARNING" "$(bat 29 Discharging)" WARNING
chk "30% = OK" "$(bat 30 Discharging)" OK
chk "10% mengisi = OK" "$(bat 10 Charging)" OK

echo "== lantai adapt tidak menembus batas per game"
reset; p="$T/cf/policy0"; mkdir -p "$p"; echo "500000 1000000 1600000" > "$p/scaling_available_frequencies"
echo 500000 > "$p/cpuinfo_min_freq"; echo 1600000 > "$p/cpuinfo_max_freq"; echo 500000 > "$p/scaling_min_freq"; echo 1000000 > "$p/scaling_max_freq"
echo "/sys/devices/system/cpu/cpufreq/policy0|1600000" > "$T/st/.gh_cpucap_prev"
adx() { HSIN_STATE_DIR="$T/st" HSIN_CONF_DIR="$T/st" HSIN_LOG_FILE="$T/st/log" dash -c '. "$C/adapt.sh" >/dev/null 2>&1
    AD_STATE="$T/st"; AD_CPUFREQ="$T/cf"; AD_OWN_FILE="$AD_STATE/.adapt_own"; AD_OWN_PREV="$AD_STATE/.adapt_prev"; AD_OWN_STOP="$AD_STATE/.adapt_stopped"
    pidof() { [ "$1" = com.game.a ] && echo 999999; }; ad_gpu_dir() { return 1; }; hsind_aktif() { return 1; }; ad_log() { :; }; ad_temp_mc() { echo 40000; }; ad_soc_temp_mc() { echo 50000; }; ad_batt_pct() { echo 80; }
    AD_OWN=0; ad_own_on com.game.a; AD_BEBAN=3; ad_own_apply; eval "$1"' _ "$1"; }
adx 'echo "$(cat "$AD_CPUFREQ/policy0/scaling_min_freq"),$(cat "$AD_CPUFREQ/policy0/scaling_max_freq")" > "$T/res"'
chk "max tetap di batas game, lantai dijepit" "$(cat "$T/res")" 1000000,1000000
rm -f "$T"/st/.adapt_*; echo 500000 > "$p/scaling_min_freq"
adx 'ad_own_off selesai'; chk "selesai saat batas masih ada: batas tidak dilepas" "$(cat "$p/scaling_max_freq")" 1000000
rm -f "$T"/st/.adapt_*; echo 500000 > "$p/scaling_min_freq"
adx 'rm -f "$AD_STATE/.gh_cpucap_prev"; echo 1600000 > "$AD_CPUFREQ/policy0/scaling_max_freq"; ad_own_off selesai'
chk "batas sudah dilepas gamehooks: max asli tidak tertinggal terbatas" "$(cat "$p/scaling_max_freq")" 1600000

echo "== proses beku tanpa monitor dilepas watchdog"
reset; mkdir -p "$T/wd"; cp "$C/watchdog.sh" "$C/adapt.sh" "$T/wd/"; printf 'sleep 30\n' > "$T/wd/monitor.sh"
sleep 60 >/dev/null 2>&1 & SP=$!; echo $SP > "$T/sp.pid"; kill -STOP $SP; echo " $SP" > "$T/st/.adapt_stopped"
HSIN_STATE_DIR="$T/st" HSIN_LOG_FILE="$T/st/log" HSIN_BUBBLE_TICK=1 HSIN_WATCHDOG_INTERVAL=600 dash "$T/wd/watchdog.sh" >/dev/null 2>&1 & WD=$!
sleep 4
chk "proses dilanjutkan tanpa menunggu interval" "$(sed 's/.*) //' /proc/$SP/stat | cut -c1)" S
chk "monitor dihidupkan lagi" "$([ -f "$T/st/monitor.pid" ] && echo ya || echo tidak)" ya
kill $WD 2>/dev/null; [ -f "$T/st/monitor.pid" ] && kill $(cat "$T/st/monitor.pid") 2>/dev/null; kill -CONT $SP; kill $SP 2>/dev/null

echo "HASIL: $PASS lolos, $FAIL gagal"
[ "$FAIL" = 0 ]
