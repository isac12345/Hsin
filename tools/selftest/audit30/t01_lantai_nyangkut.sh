#!/bin/sh
# T01: GameBoost + Hsin (adapt) di game yang sama. Setelah keluar game, lantai CPU/GPU harus kembali ke nilai sebelum boost.
D="$(cd "$(dirname "$0")" && pwd)"; . "$D/lib.sh"; buat_sysfs
cat > "$T/run.sh" <<'EOS'
printf '#!/bin/sh\nexit 0\n' > "$T/hud.sh"; export AD_HUD="$T/hud.sh"
. "$C/gameboost.sh" >/dev/null 2>&1
. "$C/adapt.sh" >/dev/null 2>&1
echo extreme > "$T/st/GAMEBOOST_LEVEL"
gb_apply >/dev/null 2>&1
cat "$T/sys/cpu/cpufreq/policy6/scaling_min_freq" > "$T/boost0"
ad_own_on com.game.a >/dev/null 2>&1; echo $? > "$T/own_rc"
gb_restore >/dev/null 2>&1     # grace GameBoost 1 dtk setelah keluar game
ad_own_off >/dev/null 2>&1     # grace Adapt 25 dtk
EOS
T="$T" C="$C" "$SH" "$T/run.sh"
chk "prasyarat: GameBoost menaikkan lantai" "$([ "$(baca $T/boost0)" -gt 768000 ] && echo ya)" ya
chk "prasyarat: Adapt memegang frekuensi" "$(baca $T/own_rc)" 0
chk "lantai CPU little kembali" "$(baca $T/sys/cpu/cpufreq/policy0/scaling_min_freq)" 614400
chk "lantai CPU big kembali" "$(baca $T/sys/cpu/cpufreq/policy6/scaling_min_freq)" 768000
chk "lantai GPU kembali" "$(baca $T/sys/devfreq/23100000.gpu/min_freq)" 384000000
selesai
