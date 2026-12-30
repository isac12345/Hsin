#!/bin/sh
# T05: batas CPU per game (.cpu_cap) tidak boleh ditimpa saat profil game dipasang (HP tanpa fas-rs).
D="$(cd "$(dirname "$0")" && pwd)"; . "$D/lib.sh"; buat_sysfs
echo 70 > "$T/st/.cpu_cap"; echo balanced > "$T/st/current_state"
# gh_start sudah memasang batas 70% (indeks (n-1)*70/100 dari daftar terurut)
echo 1196000 > "$T/sys/cpu/cpufreq/policy0/scaling_max_freq"
echo 1404000 > "$T/sys/cpu/cpufreq/policy6/scaling_max_freq"
"$SH" "$C/apply_now.sh" performance monitor >/dev/null 2>&1
chk "prasyarat: profil performance terpasang" "$(baca $T/st/current_state)" performance
chk "batas CPU little bertahan" "$(baca $T/sys/cpu/cpufreq/policy0/scaling_max_freq)" 1196000
chk "batas CPU big bertahan" "$(baca $T/sys/cpu/cpufreq/policy6/scaling_max_freq)" 1404000
selesai
