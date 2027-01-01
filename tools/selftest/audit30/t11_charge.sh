#!/bin/sh
# T11: node batas ARUS bukan batas persen; tulisan yang tidak terbaca kembali = gagal; pid basi tidak dibunuh.
D="$(cd "$(dirname "$0")" && pwd)"; . "$D/lib.sh"
mkdir -p "$T/power/battery" "$T/st" "$T/sysroot"
# SYSFS_ROOT_PREFIX: supaya pencarian stop_chg tidak pernah menyentuh /sys asli
export HSIN_STATE_DIR="$T/st" SYSFS_POWER_PREFIX="$T/power" SYSFS_ROOT_PREFIX="$T/sysroot"
CH="$C/charge.sh"; B="$T/power/battery"
echo 50 > "$B/capacity"; echo Discharging > "$B/status"
limit() { [ -f "$T/st/charge_limit" ] && cat "$T/st/charge_limit" || echo tidak; }
hidup() { [ -r "/proc/$1/status" ] && ! grep -q '^State:[[:space:]]*Z' "/proc/$1/status"; }

echo 2000000 > "$B/charge_control_limit_max"
"$SH" "$CH" set 80 >/dev/null 2>&1
chk "node arus (uA) tidak ditulis" "$(baca "$B/charge_control_limit_max")" 2000000
chk "limit tidak disimpan" "$(limit)" tidak
rm -f "$B/charge_control_limit_max" "$T/st/charge_limit"

ln -s /dev/null "$B/charge_control_end_threshold"
out=$("$SH" "$CH" set 80 2>&1); case "$out" in OK*) r=ok ;; *) r=error ;; esac
chk "tulisan diabaikan kernel = error" "$r" error
chk "limit tidak disimpan saat gagal" "$(limit)" tidak

rm -f "$B/charge_control_end_threshold" "$T/st/charge_limit"; echo 100 > "$B/charge_control_end_threshold"
"$SH" "$CH" set 80 >/dev/null 2>&1
chk "node persen ditulis" "$(baca "$B/charge_control_end_threshold")" 80
chk "limit disimpan" "$(limit)" 80

sleep 30 & lain=$!
echo "$lain" > "$T/st/.charge_pid"
"$SH" "$CH" off >/dev/null 2>&1
if hidup "$lain"; then r=hidup; else r=mati; fi
chk "pid basi milik proses lain tidak dibunuh" "$r" hidup
kill "$lain" 2>/dev/null

rm -f "$B/charge_control_end_threshold"; echo 1 > "$B/charging_enabled"; echo 80 > "$T/st/charge_limit"
( "$SH" "$CH" loop >/dev/null 2>&1 & )
i=0; while [ $i -lt 20 ] && [ ! -s "$T/st/.charge_pid" ]; do sleep 0.1; i=$((i+1)); done
p=$(cat "$T/st/.charge_pid" 2>/dev/null)
"$SH" "$CH" off >/dev/null 2>&1
i=0; while [ $i -lt 20 ] && [ -n "$p" ] && hidup "$p"; do sleep 0.1; i=$((i+1)); done
if [ -n "$p" ] && ! hidup "$p"; then r=berhenti; else r=jalan; fi
chk "penjaga charge asli tetap dihentikan" "$r" berhenti
selesai
