#!/bin/sh
# Regresi Tahap 1 (arahan 01-bug.md: A1 A2 A4 A5 A6): sh test_tahap1.sh
D="$(cd "$(dirname "$0")" && pwd)"
C="${COMMON_DIR:-$D/../../module/common}"
T=$(mktemp -d "${TMPDIR:-/tmp}/tahap1.XXXXXX")
trap 'kill $(cat "$T"/sleep.pid 2>/dev/null) 2>/dev/null; rm -rf "$T"' EXIT
PASS=0; FAIL=0
chk() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; else FAIL=$((FAIL+1)); printf '  FAIL %s (dapat=[%s] harap=[%s])\n' "$1" "$2" "$3"; fi; }

mkdir -p "$T/state" "$T/cf/policy0" "$T/cf/policy6" "$T/df/gpu" "$T/power/battery" "$T/thermal/thermal_zone0" "$T/bin"
# daftar frekuensi palsu (sengaja bukan angka HP tertentu)
for p in policy0 policy6; do
    d="$T/cf/$p"
    if [ "$p" = policy0 ]; then printf '500000 800000 1000000 1300000 1600000 \n' > "$d/scaling_available_frequencies"; mx=1600000
    else printf '700000 1100000 1500000 1900000 2300000\n' > "$d/scaling_available_frequencies"; mx=2300000; fi
    printf '%s\n' "$mx" > "$d/cpuinfo_max_freq"
    printf '%s\n' "$(cut -d' ' -f1 "$d/scaling_available_frequencies")" > "$d/cpuinfo_min_freq"
    cp "$d/cpuinfo_min_freq" "$d/scaling_min_freq"
    printf '%s\n' "$mx" > "$d/scaling_max_freq"
done
printf '200000000 300000000 400000000 500000000 600000000\n' > "$T/df/gpu/available_frequencies"
printf '200000000\n' > "$T/df/gpu/min_freq"; printf '600000000\n' > "$T/df/gpu/max_freq"
printf '361\n' > "$T/power/battery/temp"; printf '80\n' > "$T/power/battery/capacity"
printf '45000\n' > "$T/thermal/thermal_zone0/temp"
# uperf/fas-rs palsu: proses sleep sungguhan supaya SIGSTOP/SIGCONT bisa diperiksa
sleep 300 >/dev/null 2>&1 & echo $! > "$T/sleep.pid"
cat > "$T/bin/pidof" <<EOP
#!/bin/sh
for a in "\$@"; do case "\$a" in fas-rs) cat "$T/sleep.pid" ;; com.game.*) echo 999999 ;; esac; done
EOP
chmod +x "$T/bin/pidof"; PATH="$T/bin:$PATH"
st() { sed 's/.*) //' "/proc/$(cat "$T/sleep.pid")/stat" 2>/dev/null | cut -c1; }

printf '#!/bin/sh\necho "$*" >> "$T_HUD_LOG"\n' > "$T/hud.sh"
export T_HUD_LOG="$T/hud.log"
export AD_HUD="$T/hud.sh"
export HSIN_CONF_DIR="$T/state" HSIN_LOG_FILE="$T/log" AD_DIR="$T/state/adapt" AD_STATE="$T/state"
export HSIN_STATE_DIR="$T/state" HSIN_SYS_CPUFREQ="$T/cf" HSIN_SYS_DEVFREQ="$T/df"
export SYSFS_POWER_PREFIX="$T/power" SYSFS_THERMAL_PREFIX="$T/thermal" SYSFS_MODULE_PREFIX="$T/mod"
mkdir -p "$T/mod"
. "$C/gameboost.sh" 2>/dev/null
. "$C/adapt.sh"
AD_WARM_SECS=0; AD_FIRST_WARM=0; AD_SAMP_GAP=0; AD_MIGRATE=0
ad_psi() { printf '%s' "${T_PSI:-5}"; }
ad_psi_v() { AD_R=${T_PSI:-5}; }
ad_memavail_kb() { printf '2000000'; }
ad_memavail_v() { AD_R=2000000; }
monitor_fps_stat() { [ "$T_FPS" = none ] || printf '%s' "${T_FPS:-60 60 16}"; }
get_game_profile() { case "$1" in com.game.*) printf 'performance' ;; *) : ;; esac; }
ad_in_call() { return 1; }
date() { if [ -n "$T_NOW" ]; then printf '%s\n' "$T_NOW"; else command date "$@"; fi; }
ad_tier_beban() { printf '1'; }
printf 'balanced\n' > "$AD_STATE/active_profile"
ad_auto_tune() { :; }
ad_preset_learn() { :; }
ad_saran() { :; }
mn() { cat "$T/cf/$1/scaling_min_freq"; }
mx() { cat "$T/cf/$1/scaling_max_freq"; }
in_list() { for _x in $2; do [ "$_x" = "$1" ] && return 0; done; return 1; }

printf 'soc-thmzone\n' > "$T/thermal/thermal_zone0/type"
ad_auto_tune() { :; }
ad_fps_cur() { printf '%s' "${T_FPS_CUR:-}"; }
conf() { sed -n "s/^$2=//p" "$AD_DIR/$1.conf" 2>/dev/null | tail -1; }
tick() { T_NOW=$((T_NOW + ${2:-7})); ad_tick "$1"; }
mkdir -p "$AD_DIR"

echo "== A1: lantai tetap bisa naik setelah banyak naik-turun"
T_NOW=1000; ad_own_on com.game.a; AD_PKG=com.game.a
AD_BEBAN=1; ad_own_apply
for i in 1 2 3 4 5; do
    T_NOW=$((T_NOW + 30)); AD_BEBAN=3; ad_own_apply
    T_NOW=$((T_NOW + 30)); AD_BEBAN=1; ad_own_apply
done
T_NOW=$((T_NOW + 30)); AD_BEBAN=3; ad_own_apply
chk "naik ke-6 tetap jalan" "$(mn policy0)" "1600000"
T_NOW=$((T_NOW + 5)); AD_BEBAN=1; ad_own_apply
T_NOW=$((T_NOW + 5)); AD_BEBAN=3; ad_own_apply
chk "jeda 20 dtk tetap berlaku" "$(mn policy0)" "800000"
ad_own_off selesai

echo "== A2: catatan jank parah tidak membuang beban"
printf 'n=10\nsum_p1=150\njank_n=8\njank_pct=80\nbeban=3\n' > "$AD_DIR/com.game.b.conf"
AD_OPEN=0; T_NOW=2000; ad_open com.game.b
chk "mulai dari beban tersimpan" "$AD_BEBAN" "3"
chk "statistik meragukan dibuang" "$(conf com.game.b jank_pct)$(conf com.game.b n)" ""
ad_end

echo "== A4: dibandingkan dengan target FPS game"
T_FPS_CUR=60; T_FPS="28 32 40"; AD_OPEN=0; T_NOW=3000
tick com.game.c; tick com.game.c
chk "target 60, rata 32 -> tersendat" "$([ "$AD_WJ" -ge 1 ] && echo ya || echo tidak)" "ya"
ad_end
T_FPS_CUR=30; T_FPS="28 30 40"; AD_OPEN=0; T_NOW=3500
tick com.game.d; tick com.game.d
chk "target 30, rata 30 -> lancar" "$AD_WJ" "0"
ad_end
T_FPS_CUR=""; T_FPS="28 32 40"; AD_OPEN=0; T_NOW=4000
tick com.game.e; tick com.game.e
chk "tanpa target: aturan lama" "$AD_WJ" "0"
ad_end

echo "== A5: hanya zona CPU/GPU/SoC, cadangan suhu baterai"
mkdir -p "$T/thermal/thermal_zone1"
printf '100000\n' > "$T/thermal/thermal_zone1/temp"; printf 'weird-sensor\n' > "$T/thermal/thermal_zone1/type"
AD_ZONES_KEY=""
chk "zona palsu 100C diabaikan" "$(ad_soc_temp_mc)" "45000"
printf 'mystery\n' > "$T/thermal/thermal_zone0/type"; AD_ZONES_KEY=""
chk "tanpa zona cocok: suhu baterai" "$(ad_soc_temp_mc)" "36100"
printf 'soc-thmzone\n' > "$T/thermal/thermal_zone0/type"; AD_ZONES_KEY=""

echo "== A6: batas panas dari trip point perangkat"
z="$T/thermal/thermal_zone0"
printf 'passive\n' > "$z/trip_point_0_type"; printf '85000\n' > "$z/trip_point_0_temp"
AD_ZONES_KEY=""; ad_soc_limits
chk "profil 1: tahan di passive-5" "$AD_SOC_MAX" "80000"
chk "profil 1: turun di passive" "$AD_SOC_CRIT" "85000"
printf '95000\n' > "$z/trip_point_0_temp"; printf 'critical\n' > "$z/trip_point_1_type"; printf '98000\n' > "$z/trip_point_1_temp"
AD_ZONES_KEY=""; ad_soc_limits
chk "profil 2: tahan" "$AD_SOC_MAX" "90000"
chk "profil 2: turun 5C di bawah critical" "$AD_SOC_CRIT" "93000"
rm -f "$z"/trip_point_*; AD_ZONES_KEY=""; ad_soc_limits
chk "tanpa trip: nilai bawaan" "$AD_SOC_MAX/$AD_SOC_CRIT" "70000/75000"

echo "HASIL: $PASS lolos, $FAIL gagal"
[ "$FAIL" -eq 0 ]
