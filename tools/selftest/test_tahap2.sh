#!/bin/sh
# Tahap 2: saat hsind aktif, skrip lama tidak menulis frekuensi; sisa node dipulihkan: sh test_tahap2.sh
D="$(cd "$(dirname "$0")" && pwd)"
M="$(cd "${MODULE_DIR:-$D/../../module}" && pwd)"; C="$M/common"
T=$(mktemp -d "${TMPDIR:-/tmp}/tahap2.XXXXXX")
trap 'kill $(cat "$T"/*.kill 2>/dev/null) 2>/dev/null; rm -rf "$T"' EXIT
PASS=0; FAIL=0
chk() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; else FAIL=$((FAIL+1)); printf '  FAIL %s (dapat=[%s] harap=[%s])\n' "$1" "$2" "$3"; fi; }
mkdir -p "$T/st" "$T/cpufreq/policy0" "$T/df/gpu" "$T/bin"
for c in wm settings cmd am pm dumpsys pidof getprop; do printf '#!/bin/sh\nexit 0\n' > "$T/bin/$c"; done; chmod +x "$T"/bin/*; PATH="$T/bin:$PATH"
export HSIN_STATE_DIR="$T/st" HSIN_WORK_DIR="$T/st" HSIN_CONF_DIR="$T/st" HSIN_LOG_FILE="$T/st/log" AD_STATE="$T/st"
export HSIN_SYS_CPUFREQ="$T/cpufreq" HSIN_SYS_DEVFREQ="$T/df" SYSFS_THERMAL_PREFIX="$T/th" SYSFS_POWER_PREFIX="$T/pw"
P="$T/cpufreq/policy0"
reset_node() { echo "500000 1600000" > "$P/scaling_available_frequencies"; echo "${1:-500000}" > "$P/scaling_min_freq"; echo "${2:-1600000}" > "$P/scaling_max_freq"; }
printf '#!/bin/sh\nsleep 60\n' > "$T/hsind-arm64"; chmod +x "$T/hsind-arm64"
"$T/hsind-arm64" >/dev/null 2>&1 & HP=$!; echo "$HP" > "$T/a.kill"
hidup() { echo "$HP 1" > "$T/st/hsind.pid"; : > "$T/st/hsind.live"; }
gbw() { sh -c '. "$1/gameboost.sh" 2>/dev/null; _gb_write "$2" "$3" "$4"' _ "$C" "$P/scaling_min_freq" "$1" "$2" >/dev/null 2>&1; }
own() { sh -c '. "$1/adapt.sh" 2>/dev/null; pidof() { [ "$1" = com.x.game ] && echo 999999; }; ad_own_on com.x.game && echo pegang || echo tidak' _ "$C" 2>/dev/null | tail -n 1; }

echo "== satu penulis"
reset_node; rm -f "$T/st/hsind.live"; gbw 1600000 CPU_FREQ; chk "tanpa hsind: gameboost menulis" "$(cat "$P/scaling_min_freq")" 1600000
reset_node; hidup; gbw 1600000 CPU_FREQ; chk "hsind aktif: gameboost tidak menulis" "$(cat "$P/scaling_min_freq")" 500000
gbw 1600000 CPU_RESTORE; chk "hsind aktif: pemulihan nilai asli tetap boleh" "$(cat "$P/scaling_min_freq")" 1600000
reset_node; chk "hsind aktif: adapt tidak memegang frekuensi" "$(own)" tidak
echo "999999 1" > "$T/st/hsind.pid"; chk "penanda live tanpa proses: adapt jalan seperti biasa" "$(own)" pegang
rm -f "$T/st"/.adapt_*

echo "== sisa node dipulihkan"
sisa() { reset_node 1600000 500000; printf '%s|1600000\n%s|500000\n' "$P/scaling_max_freq" "$P/scaling_min_freq" > "$T/st/.hsind_prev"; }
val() { echo "$(cat "$P/scaling_min_freq"),$(cat "$P/scaling_max_freq"),$([ -f "$T/st/.hsind_prev" ] && echo ada || echo tidak)"; }
rm -f "$T/st/hsind.pid" "$T/st/hsind.live"
sisa; sh "$C/hsinctl.sh" restore >/dev/null 2>&1; chk "kembalikan semua" "$(val)" 500000,1600000,tidak
sisa; sh "$M/uninstall.sh" >/dev/null 2>&1 </dev/null; chk "uninstall" "$(val)" 500000,1600000,tidak
mkdir -p "$T/st"; export HSIN_STATE_DIR="$T/st"
sisa; HSIN_BUBBLE_TICK=1 sh "$C/watchdog.sh" >/dev/null 2>&1 & wp=$!; echo "$HP $wp" > "$T/a.kill"; sleep 3; kill "$wp" 2>/dev/null
chk "watchdog memulihkan bila hsind mati" "$(val)" 500000,1600000,tidak
chk "boot membuang sisa lama" "$(grep -c 'rm -f.*\.hsind_prev' "$M/service.sh")" 1

echo "== Suhsin mengambil alih"
chk "overdrive meminta hsind lepas sebelum menyimpan nilai asli" "$(awk '/hsind_hold/ && !h {h=NR} /save_prev \|\|/ {s=NR} END {print (h && s && h<s) ? "ya" : "tidak"}' "$C/overdrive.sh")" ya
printf '\nPASS=%s FAIL=%s\n' "$PASS" "$FAIL"; [ "$FAIL" -eq 0 ]
