#!/bin/sh
# T02: setelah game selesai, gb_restore menimpa nilai, lalu profil pilihan user HARUS dipasang ulang (bukan di-skip).
D="$(cd "$(dirname "$0")" && pwd)"; . "$D/lib.sh"; buat_sysfs
{ fungsi "$C/monitor.sh" check_gb_grace_period gb_state_load _gb_unforce_level monitor_rd; } > "$T/fn.sh"
printf '#!/bin/sh\necho "$1 $2" >> "%s"\n' "$T/args" > "$T/apply_now.sh"
cat > "$T/run.sh" <<'EOS'
STATE_DIR="$T/st"; MODDIR="$T"; LOG_FILE="$T/log"
GB_ACTIVE_FILE="$T/st/.gb_active"; GB_PENDING_FILE="$T/st/.gb_pending"; GB_GRACE=1; GB_SAFETY_INTERVAL=15; GB_SAFETY_LAST=9999999999
monitor_log() { :; }; prof_lap() { :; }; gb_restore() { :; }; get_manual_profile() { echo balanced; }
. "$T/fn.sh"
echo 1 > "$GB_ACTIVE_FILE"; echo 1000 > "$GB_PENDING_FILE"
check_gb_grace_period
EOS
T="$T" "$SH" "$T/run.sh" 2>/dev/null
read -r prof src < "$T/args" 2>/dev/null
chk "prasyarat: profil manual dipanggil lagi" "$prof" balanced
# jalankan apply_now ASLI dengan argumen yang sama, saat current_state sudah = balanced
echo balanced > "$T/st/current_state"; : > "$T/log"
HSIN_DRYRUN=1 "$SH" "$C/apply_now.sh" balanced "${src:-monitor}" >/dev/null 2>&1
chk "apply_now tidak melewati ('already current')" "$(grep -c 'already current' "$T/log")" 0
selesai
