# Helper bersama tes audit. Pakai: REPO=/path/ke/Hsin sh tXX_....sh
REPO="${REPO:-/root/Hsin}"
C="$REPO/module/common"
[ -f "$C/monitor.sh" ] || { echo "REPO salah: $REPO (set REPO=/path/ke/Hsin)"; exit 2; }
SH="${TEST_SH:-$(command -v dash || command -v sh)}"
T=$(mktemp -d "${TMPDIR:-/tmp}/hsin-audit.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
chk() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; else FAIL=$((FAIL+1)); printf '  FAIL %s (dapat=[%s] harap=[%s])\n' "$1" "$2" "$3"; fi; }
selesai() { printf 'lulus=%s gagal=%s\n' "$PASS" "$FAIL"; [ "$FAIL" -eq 0 ]; }
# definisi fungsi dari sebuah skrip tanpa menjalankan skripnya: fungsi file nama...
fungsi() { _src="$1"; shift; for _f in "$@"; do sed -n "/^$_f() *{/,/^}/p" "$_src"; done; }

# sysfs/cgroup palsu, topologi 6+2 (angka frekuensi contoh)
buat_sysfs() {
    mkdir -p "$T/st" "$T/sys/cpu/cpufreq/policy0" "$T/sys/cpu/cpufreq/policy6" "$T/sys/devfreq/23100000.gpu" \
        "$T/sys/block" "$T/sys/module" "$T/power/battery" "$T/thermal/thermal_zone0" "$T/proc/sys/kernel" "$T/proc/sys/vm" "$T/proc/sys/net/ipv4" "$T/bin" "$T/debug" "$T/sysroot"
    for g in top-app foreground background system-background; do mkdir -p "$T/dev/cpuset/$g"; done
    echo 0-7 > "$T/dev/cpuset/top-app/cpus"; echo 0-2,4-7 > "$T/dev/cpuset/foreground/cpus"
    echo 0-2 > "$T/dev/cpuset/background/cpus"; echo 0-2 > "$T/dev/cpuset/system-background/cpus"
    for g in top-app foreground; do mkdir -p "$T/dev/cpuctl/$g"; echo 0 > "$T/dev/cpuctl/$g/cpu.uclamp.min"; echo max > "$T/dev/cpuctl/$g/cpu.uclamp.max"; done
    mkdir -p "$T/dev/stune/top-app"; echo 0 > "$T/dev/stune/top-app/schedtune.boost"
    for p in policy0 policy6; do
        d="$T/sys/cpu/cpufreq/$p"
        if [ $p = policy0 ]; then L="614400 768000 936000 1053000 1196000 1352000 1482000 1612000"; R="0 1 2 3 4 5"; mx=1612000
        else L="768000 936000 1053000 1248000 1404000 1612000 1716000 1820000"; R="6 7"; mx=1820000; fi
        echo "$L" > $d/scaling_available_frequencies; echo "$R" > $d/related_cpus; echo "$R" > $d/affinity_cpus
        echo $mx > $d/cpuinfo_max_freq; echo $mx > $d/scaling_max_freq
        echo "${L%% *}" > $d/cpuinfo_min_freq; echo "${L%% *}" > $d/scaling_min_freq
        echo schedutil > $d/scaling_governor; echo "schedutil performance" > $d/scaling_available_governors
    done
    g="$T/sys/devfreq/23100000.gpu"
    echo "384000000 512000000 614400000 768000000" > $g/available_frequencies
    echo 384000000 > $g/min_freq; echo 768000000 > $g/max_freq
    echo simple_ondemand > $g/governor; echo "simple_ondemand performance powersave" > $g/available_governors
    echo 300 > "$T/power/battery/temp"; echo 80 > "$T/power/battery/capacity"; echo Discharging > "$T/power/battery/status"
    echo 45000 > "$T/thermal/thermal_zone0/temp"; echo soc-thmzone > "$T/thermal/thermal_zone0/type"
    printf '#!/bin/sh\nr=1; for a in "$@"; do case "$a" in com.game.*) echo 999999; r=0 ;; esac; done; exit $r\n' > "$T/bin/pidof"
    printf '#!/bin/sh\nexit 0\n' > "$T/bin/getprop"
    printf '#!/bin/sh\nexit 1\n' > "$T/bin/killall"; chmod +x "$T/bin/pidof" "$T/bin/getprop" "$T/bin/killall"
    PATH="$T/bin:$PATH"; export PATH
    export HSIN_CONF_DIR="$T/st" HSIN_STATE_DIR="$T/st" HSIN_LOG_FILE="$T/log" AD_DIR="$T/st/adapt" AD_STATE="$T/st"
    export HSIN_SYS_CPUFREQ="$T/sys/cpu/cpufreq" HSIN_SYS_DEVFREQ="$T/sys/devfreq"
    export SYSFS_CPU_PREFIX="$T/sys/cpu" SYSFS_DEVFREQ_PREFIX="$T/sys/devfreq" SYSFS_BLOCK_PREFIX="$T/sys/block" SYSFS_MODULE_PREFIX="$T/sys/module"
    export SYSFS_POWER_PREFIX="$T/power" SYSFS_THERMAL_PREFIX="$T/thermal" PROC_SYS_PREFIX="$T/proc/sys" SYSFS_DEBUG_PREFIX="$T/debug" GPU_SYSFS_PREFIX="$T/sysroot"
    export DEV_CPUSET_PREFIX="$T/dev/cpuset" DEV_CPUCTL_PREFIX="$T/dev/cpuctl" DEV_STUNE_PREFIX="$T/dev/stune"
    export CPU_POLICIES="policy0 policy6"
}
baca() { tr -d '\n' < "$1" 2>/dev/null; }
