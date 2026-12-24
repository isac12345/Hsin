#!/bin/sh
# Regresi audit bagian D (thermal mati, sensor suhu Suhsin, uninstall, restore): sh test_audit_d.sh
D="$(cd "$(dirname "$0")" && pwd)"
M="$(cd "${MODULE_DIR:-$D/../../module}" && pwd)"; C="$M/common"
T=$(mktemp -d "${TMPDIR:-/tmp}/auditd.XXXXXX")
trap 'kill $(cat "$T"/*.kill 2>/dev/null) 2>/dev/null; rm -rf "$T"' EXIT
PASS=0; FAIL=0
chk() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; else FAIL=$((FAIL+1)); printf '  FAIL %s (dapat=[%s] harap=[%s])\n' "$1" "$2" "$3"; fi; }
ada() { [ -e "$1" ] && echo ada || echo tidak; }

mkdir -p "$T/bin"
for c in wm settings cmd am pm dumpsys input service setprop resetprop pidof; do printf '#!/bin/sh\nexit 0\n' > "$T/bin/$c"; done
printf '#!/bin/sh\n[ "$1" = sys.boot_completed ] && echo 1\nexit 0\n' > "$T/bin/getprop"
chmod +x "$T"/bin/*; PATH="$T/bin:$PATH"

zona() { # $1=n $2=type $3=temp $4=trip_type $5=trip_temp
    z="$T/th/thermal_zone$1"; mkdir -p "$z"; echo "$2" > "$z/type"; echo "$3" > "$z/temp"; echo enabled > "$z/mode"
    [ -n "$4" ] && { echo "$4" > "$z/trip_point_0_type"; echo "$5" > "$z/trip_point_0_temp"; }
}
siapkan() {
    rm -rf "$T/st" "$T/th" "$T/pw" "$T/cf" "$T/df"; mkdir -p "$T/st" "$T/pw/battery" "$T/cf/policy0" "$T/df/gpu"
    echo 360 > "$T/pw/battery/temp"; echo 80 > "$T/pw/battery/capacity"
    zona 0 soc-thermal 45000 critical 110000
    zona 1 board-thermal 40000 passive 60000
    zona 2 cpu-thermal 46000
    export HSIN_STATE_DIR="$T/st" HSIN_WORK_DIR="$T/st" HSIN_CONF_DIR="$T/st" HSIN_LOG_FILE="$T/st/log"
    export SYSFS_THERMAL_PREFIX="$T/th" SYSFS_POWER_PREFIX="$T/pw" HSIN_SYS_CPUFREQ="$T/cf" HSIN_SYS_DEVFREQ="$T/df"
}
mode() { cat "$T/th/thermal_zone$1/mode"; }
tw() { dash -c '. "$1/tweaks.sh"; shift; "$@"' _ "$C" "$@" >/dev/null 2>&1; }

echo "== matikan thermal: zona kritis tidak disentuh"
siapkan; tw tw_thermal_off 1
chk "zona dengan trip critical tetap aktif" "$(mode 0)" enabled
chk "zona tanpa trip critical dimatikan" "$(mode 1),$(mode 2)" disabled,disabled

echo "== jalan keluar berdasarkan suhu"
echo 481 > "$T/pw/battery/temp"; tw tw_thermal_guard
chk "baterai 48C: thermal aktif lagi" "$(mode 1),$(ada "$T/st/.tw_thermal_prev"),$(ada "$T/st/THERMAL_GUARD_OFF")" enabled,tidak,tidak
siapkan; tw tw_thermal_off 1; echo 101000 > "$T/th/thermal_zone2/temp"; tw tw_thermal_guard
chk "SoC 101C: thermal aktif lagi" "$(mode 1),$(ada "$T/st/.tw_thermal_prev")" enabled,tidak
siapkan; tw tw_thermal_off 1; echo 80000 > "$T/th/thermal_zone2/temp"; tw tw_thermal_guard
chk "SoC 80C: tetap mati" "$(mode 1)" disabled
siapkan; echo 490 > "$T/pw/battery/temp"; tw tw_thermal_off 1
chk "sudah panas: tidak mau dimatikan" "$(mode 1),$(ada "$T/st/.tw_thermal_prev")" enabled,tidak
siapkan; tw tw_thermal_off 1; echo 490 > "$T/pw/battery/temp"
HSIN_BUBBLE_TICK=1 dash "$C/watchdog.sh" >/dev/null 2>&1 & wp=$!; echo "$wp" > "$T/wd.kill"; sleep 3; kill "$wp" 2>/dev/null
chk "watchdog yang memeriksa suhu" "$(mode 1)" enabled

echo "== reboot saat thermal mati"
siapkan; tw tw_thermal_off 1; echo enabled > "$T/th/thermal_zone1/mode"; tw tw_boot_clean
chk "penanda sisa dibuang" "$(ada "$T/st/.tw_thermal_prev"),$(ada "$T/st/THERMAL_GUARD_OFF")" tidak,tidak
tw tw_thermal_off 1; chk "bisa dimatikan lagi" "$(mode 1)" disabled
chk "service.sh memanggil tw_boot_clean" "$(grep -c '^ *tw_boot_clean' "$M/service.sh")" 1
siapkan; : > "$T/st/THERMAL_GUARD_OFF"; tw tw_boot_clean
chk "penjaga yang dimatikan user sendiri dibiarkan" "$(ada "$T/st/THERMAL_GUARD_OFF")" ada

echo "== sensor suhu Suhsin"
soc() { siapkan; zona 3 pa-thermal 108000; zona 4 cpu-little 114000
    dash -c 'eval "$(sed -n "/^soc_temp_c()/,/^}/p" "$1/overdrive.sh")"; THERMAL="$2"; soc_temp_c' _ "$C" "$T/th"; }
chk "zona bukan SoC dan angka ngawur diabaikan" "$(soc)" 46

siapkan_sisa() { # tiruan: thermal mati, Suhsin bebas aktif, Adapt memegang frekuensi, daemon jalan
    siapkan; tw tw_thermal_off 1
    echo _all > "$T/st/.ovd_active"; echo 900000 > "$T/cf/policy0/scaling_min_freq"; echo 1600000 > "$T/cf/policy0/scaling_max_freq"
    printf '%s|500000\n' "$T/cf/policy0/scaling_min_freq" > "$T/ovd.tmp"
    printf 'cpu|%s|500000|1600000\n' "$T/cf/policy0" > "$T/st/.adapt_prev"; : > "$T/st/.adapt_own"
    printf '#!/bin/sh\nsleep 120\n' > "$T/hsin-fpsd-arm64"; printf '#!/bin/sh\nsleep 120\n' > "$T/hsind-arm64"; chmod +x "$T/hsin-fpsd-arm64" "$T/hsind-arm64"
    "$T/hsin-fpsd-arm64" >/dev/null 2>&1 & fp=$!; echo $fp > "$T/st/fpsd.pid"
    "$T/hsind-arm64" >/dev/null 2>&1 & hp=$!; echo "$hp 1" > "$T/st/hsind.pid"
    echo "$fp $hp" > "$T/d.kill"
}
hidup() { kill -0 "$1" 2>/dev/null && case "$(sed 's/.*) //' /proc/$1/stat 2>/dev/null)" in Z*) echo mati ;; *) echo hidup ;; esac || echo mati; }

echo "== uninstall"
siapkan_sisa; sh "$M/uninstall.sh" >/dev/null 2>&1 </dev/null; sleep 0.3
chk "thermal dipulihkan" "$(mode 1),$(mode 2)" enabled,enabled
chk "lantai Adapt dipulihkan" "$(cat "$T/cf/policy0/scaling_min_freq")" 500000
chk "Suhsin bebas dihentikan lewat overdrive" "$(grep -c 'overdrive.sh.*stop' "$M/uninstall.sh")" 1
chk "daemon FPS dan hsind dimatikan" "$(hidup $fp),$(hidup $hp)" mati,mati

echo "== kembalikan semua ke normal"
siapkan_sisa; echo "TW_LED=1" > "$T/st/tweaks.conf"; sh "$C/hsinctl.sh" restore >/dev/null 2>&1
chk "thermal dipulihkan" "$(mode 1),$(mode 2)" enabled,enabled
chk "lantai Adapt dipulihkan" "$(cat "$T/cf/policy0/scaling_min_freq")" 500000
chk "override tweak dihapus" "$(ada "$T/st/tweaks.conf")" tidak
kill $fp $hp 2>/dev/null

printf '\nPASS=%s FAIL=%s\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
