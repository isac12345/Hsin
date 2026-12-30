#!/bin/sh
# T04: boost diturunkan karena panas TINGGI -> setelah dingin, selama game masih di depan, boost harus kembali.
D="$(cd "$(dirname "$0")" && pwd)"; . "$D/lib.sh"; buat_sysfs
{ fungsi "$C/monitor.sh" check_gb_grace_period gb_state_load gb_state_save gb_game_level gb_apply_level _gb_force_level _gb_unforce_level monitor_rd; } > "$T/fn.sh"
printf '#!/bin/sh\nexit 0\n' > "$T/apply_now.sh"
cat > "$T/run.sh" <<'EOS'
STATE_DIR="$T/st"; MODDIR="$T"; LOG_FILE="$T/log"; CURRENT_STATE_FILE="$T/st/current_state"
GB_ACTIVE_FILE="$T/st/.gb_active"; GB_PENDING_FILE="$T/st/.gb_pending"; GB_COOLDOWN_COUNT_FILE="$T/st/.gb_cooldown_count"
GB_GRACE=1; GB_SAFETY_INTERVAL=15; GB_COOLDOWN_SECS=60; GB_FORCED_LEVEL=""; GB_BATT_LEVEL=""
monitor_log() { :; }; prof_lap() { :; }; sleep() { :; }; gb_restore() { :; }; thermal_kernel_cap() { :; }
gb_apply() { cat "$T/st/GAMEBOOST_LEVEL" 2>/dev/null >> "$T/apply.log" || echo balanced >> "$T/apply.log"; }
gb_safety_check() { echo "$SUHU"; }; thermal_user_thr() { TH_BASE_WARM=75000; TH_REL=70000; TH_GUARD_OFF=0; }
get_manual_profile() { echo balanced; }; get_game_profile() { echo performance; }
. "$T/fn.sh"
echo 1 > "$GB_ACTIVE_FILE"; echo 1 > "$T/st/.mon_game_perf"
SUHU=90000; GB_SAFETY_LAST=0; check_gb_grace_period
: > "$T/apply.log"
SUHU=50000; i=0; while [ $i -lt 8 ]; do GB_SAFETY_LAST=0; check_gb_grace_period; i=$((i+1)); done
EOS
T="$T" "$SH" "$T/run.sh" >/dev/null 2>&1
last=$(tail -n 1 "$T/apply.log" 2>/dev/null)
case "$last" in performance|extreme) last=level-game ;; esac
chk "boost kembali setelah dingin" "$last" level-game
chk "GameBoost tercatat aktif lagi" "$(baca $T/st/.gb_active)" 1
selesai
