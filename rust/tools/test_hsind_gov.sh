#!/bin/sh
# Uji pengatur hsind di host: sysfs, fpsd.out, dan uperf palsu. Pakai: sh rust/tools/test_hsind_gov.sh
R="$(cd "$(dirname "$0")/../.." && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/hsgov.XXXXXX")
PASS=0; FAIL=0
chk() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; else FAIL=$((FAIL+1)); printf '  FAIL %s (dapat=[%s] harap=[%s])\n' "$1" "$2" "$3"; fi; }
(cd "$R/rust" && cargo build --release --locked -p hsin-daemon >/dev/null) || { echo "GAGAL: cargo"; exit 1; }
H="$R/rust/target/release/hsind"
S="$T/st"; C="$T/cf/policy0"; G="$T/df/gpu"; TH="$T/th/thermal_zone0"
mkdir -p "$S" "$T/common" "$C" "$G" "$TH" "$T/pw/battery" "$T/bin"
echo "500000 800000 1000000 1300000 1600000" > "$C/scaling_available_frequencies"
echo 500000 > "$C/cpuinfo_min_freq"; echo 1600000 > "$C/cpuinfo_max_freq"
echo 500000 > "$C/scaling_min_freq"; echo 1600000 > "$C/scaling_max_freq"
echo "200000000 400000000 600000000" > "$G/available_frequencies"; echo 200000000 > "$G/min_freq"; echo 600000000 > "$G/max_freq"
echo soc-thermal > "$TH/type"; echo 50000 > "$TH/temp"; echo passive > "$TH/trip_point_0_type"; echo 75000 > "$TH/trip_point_0_temp"
echo 360 > "$T/pw/battery/temp"
printf '#!/bin/sh\necho hz=60; echo fps=60\n' > "$T/common/hsinctl.sh"; printf '#!/bin/sh\n' > "$T/common/hud_sample.sh"
echo "com.x.game:fps=60" > "$S/game_opts.conf"
sleep 300 >/dev/null 2>&1 & UP=$!
printf '#!/bin/sh\n[ "$1" = uperf ] && echo %s\n' "$UP" > "$T/bin/pidof"; chmod +x "$T/bin/pidof"
export PATH="$T/bin:$PATH" HSIN_SYS_CPUFREQ="$T/cf" HSIN_SYS_DEVFREQ="$T/df" SYSFS_THERMAL_PREFIX="$T/th" SYSFS_POWER_PREFIX="$T/pw"
stat1() { sed 's/.*) //' "/proc/$UP/stat" | cut -c1; }
# penulis frame palsu: $T/fps berisi fps yang dipalsukan
echo 40 > "$T/fps"
( while :; do
    m=$(cat "$T/mode" 2>/dev/null)
    [ "$m" = pause ] && { sleep 0.2; continue; }
    [ "$m" = freeze ] && { [ -f "$S/fpsd.out" ] && cp "$S/fpsd.out" "$S/fpsd.tmp" && mv "$S/fpsd.tmp" "$S/fpsd.out"; sleep 0.2; continue; }
    f=$(cat "$T/fps" 2>/dev/null); now=$(awk '{printf "%d", $1*1000}' /proc/uptime)
    [ -f "$S/.gh_active" ] && [ "$f" -gt 0 ] 2>/dev/null && awk -v n="$now" -v f="$f" 'BEGIN{printf "pkg=com.x.game\nstatus=ok\nlat="; for(i=40;i>=0;i--) printf " %.0f", (n - i*1000/f)*1000000; printf "\n"}' > "$S/fpsd.tmp" && mv "$S/fpsd.tmp" "$S/fpsd.out"
    sleep 0.2
  done ) & FP=$!
"$H" serve "$S" "$T/common" 2>"$T/err" & SP=$!
trap 'kill $SP $FP $UP 2>/dev/null; kill -CONT $UP 2>/dev/null; rm -rf "$T"' EXIT
sleep 0.5
csw() { cat /proc/$SP/task/*/status | awk '/^voluntary_ctxt_switches/ {n+=$2} END {print n}'; }
a=$(csw); sleep 2; b=$(csw); chk "tanpa game: tidur (<8 bangun per 2 dtk)" "$([ $((b - a)) -lt 8 ] && echo ya || echo "$((b - a))x")" ya

echo "== bayangan"
echo com.x.game > "$S/.gh_active"; sleep 4
chk "bayangan: node tidak ditulis" "$(cat "$C/scaling_min_freq"),$(cat "$G/min_freq")" 500000,200000000
chk "bayangan: keputusan dicatat" "$(grep -q 'Floor' "$S/hsind.gov.log" && echo ya)" ya
chk "bayangan: uperf tidak dihentikan" "$(stat1)" S
chk "fpsd diminta cepat dan diberi paket" "$([ -f "$S/fpsd.fast" ] && cat "$S/fpsd.pkg")" com.x.game
rm -f "$S/.gh_active"; sleep 1.5

echo "== aktif"
: > "$S/hsind.live"; echo com.x.game > "$S/.gh_active"; sleep 4
chk "drop: lantai CPU naik" "$([ "$(cat "$C/scaling_min_freq")" -gt 500000 ] && echo ya)" ya
chk "drop: lantai GPU naik" "$([ "$(cat "$G/min_freq")" -gt 200000000 ] && echo ya)" ya
chk "nilai asli tersimpan" "$(grep -c "scaling_min_freq|500000" "$S/.hsind_prev")" 1
chk "satu penulis: uperf dihentikan" "$(stat1)" T
nol() { grep -c 'fps=Some(0.0)' "$S/hsind.gov.log"; }
rm -f "$S/.gh_active"; sleep 1; echo 60 > "$T/fps"; echo com.x.game > "$S/.gh_active"; sleep 3
a=$(nol); echo pause > "$T/mode"; sleep 1.75; rm "$T/mode"; sleep 0.5
chk "daemon FPS telat menulis: bukan macet" "$(nol)" "$a"
echo freeze > "$T/mode"; sleep 2.6; rm "$T/mode"; echo 40 > "$T/fps"
chk "frame benar-benar macet: terbaca 0" "$([ "$(nol)" -gt "$a" ] && echo ya)" ya
sleep 1.5
echo 80000 > "$TH/temp"; sleep 2
chk "panas: batas maksimum diturunkan" "$([ "$(cat "$C/scaling_max_freq")" -lt 1600000 ] && echo ya)" ya
echo 50000 > "$TH/temp"
echo 1 > "$S/.ovd_active"; sleep 1.5
chk "Suhsin: hsind melepas semua" "$(cat "$C/scaling_min_freq"),$(cat "$C/scaling_max_freq"),$(stat1)" 500000,1600000,S
rm -f "$S/.ovd_active"; sleep 3
rm -f "$S/.gh_active"; sleep 1.5
chk "keluar game: semua dipulihkan" "$(cat "$C/scaling_min_freq"),$(cat "$C/scaling_max_freq"),$(cat "$G/min_freq"),$(stat1)" 500000,1600000,200000000,S
chk "penutupan sesi dicatat" "$(grep -q 'com.x.game selesai' "$S/hsind.gov.log" && echo ya)" ya
chk "penanda dibersihkan" "$(ls "$S" | grep -c 'hsind_prev\|hsind_stopped\|fpsd.fast')" 0
echo com.x.game > "$S/.gh_active"; sleep 3; kill -TERM $SP; wait $SP 2>/dev/null
chk "daemon dihentikan: semua dipulihkan" "$(cat "$C/scaling_min_freq"),$(cat "$G/min_freq"),$(stat1)" 500000,200000000,S

echo "== daemon mati paksa lalu hidup lagi"
"$H" serve "$S" "$T/common" 2>>"$T/err" & SP=$!; sleep 3; kill -9 $SP; wait $SP 2>/dev/null
rm -f "$S/.gh_active"
"$H" serve "$S" "$T/common" 2>>"$T/err" & SP=$!; sleep 1
chk "sisa sesi dipulihkan saat start" "$(cat "$C/scaling_min_freq"),$(stat1),$([ -f "$S/.hsind_prev" ] && echo ada || echo tidak)" 500000,S,tidak
echo "lulus=$PASS gagal=$FAIL"; [ "$FAIL" = 0 ] || { cat "$T/err"; tail -n 20 "$S/hsind.gov.log" 2>/dev/null; }
[ "$FAIL" = 0 ]
