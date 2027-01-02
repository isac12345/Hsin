#!/bin/sh
# Uji AI adaptif HSIN di Linux biasa (tanpa HP): adapt.sh asli, sensor dan jam disimulasikan.
#   sh test_ai.sh <dir modul>          jalankan semua cek
#   sh test_ai.sh <dir modul> trace    cetak log skenario tetap (AI mati), untuk banding dengan versi lama
M=${1:-$(cd "$(dirname "$0")/../../module" && pwd)}
T=$(mktemp -d); HSIN_CONF_DIR="$T/conf"; mkdir -p "$HSIN_CONF_DIR/adapt"
LOG="$T/log"; : > "$LOG"; : > "$HSIN_CONF_DIR/active_profile"
SIM_NOW=1000000; SIM_NEED=2; SIM_SOC=50000; SIM_RISE=0

date() { case "$*" in +%s) echo "$SIM_NOW" ;; *) command date "$@" ;; esac; }
monitor_log() { echo "[$1] $2" >> "$LOG"; }
get_game_profile() { case "$1" in com.game*) echo balanced ;; esac; }
AD_COMMON="$M/common"; AD_MIGRATE=0
. "$M/common/adapt.sh"

ad_now() { AD_NOW=$SIM_NOW; }
ad_psi_v() { AD_R=0; }
ad_memavail_v() { AD_R=2000000; }
ad_temp_v() { AD_R=35000; }
ad_soc_temp_v() { AD_R=$SIM_SOC; }
ad_batt_v() { AD_R=80; }
ad_soc_limits() { :; }
ad_denied() { return 1; }
ad_in_call() { return 1; }
ad_charging() { return 1; }
ad_own_on() { return 1; }
ad_own_recover() { :; }
ad_kbase_own_apply() { :; }
ad_kbase_own_restore() { :; }
ad_kbase_fix_leftover() { :; }
ad_fpsd_point() { :; }
ad_seed_game() { :; }
ad_fps_once() { :; }
ad_fps_cur() { :; }
ad_saran() { :; }
ad_preset_learn() { :; }
ad_auto_tune() { :; }
# game butuh beban >= SIM_NEED supaya lancar
monitor_fps_stat_v() { if [ "${AD_BEBAN:-0}" -ge "$SIM_NEED" ]; then MONITOR_FS="28 30 50"; else MONITOR_FS="12 24 80"; fi; }

main_for() {   # $1=paket $2=detik
    _e=$((SIM_NOW + $2))
    while [ "$SIM_NOW" -lt "$_e" ]; do SIM_NOW=$((SIM_NOW + 2)); SIM_SOC=$((SIM_SOC + SIM_RISE)); ad_tick "$1"; done
}
selesai() { ad_end; SIM_NOW=$((SIM_NOW + 600)); }
conf() { sed -n "s/^$2=//p" "$HSIN_CONF_DIR/adapt/$1.conf" 2>/dev/null | tail -n 1; }
setconf() { ad_cset "$1" "$2" "$3"; }

if [ "$2" = trace ]; then
    echo off > "$HSIN_CONF_DIR/AI"
    SIM_NEED=2; main_for com.game 300; selesai
    SIM_NEED=3; main_for com.game 900; selesai
    SIM_NEED=1; SIM_SOC=60000; SIM_RISE=100; main_for com.game 200; SIM_RISE=0; SIM_SOC=50000; main_for com.other 120; selesai
    SIM_NEED=4; main_for com.game 300; selesai
    sed 's/[0-9]\{4\}-[0-9-]* [0-9:]*//' "$LOG"; cat "$HSIN_CONF_DIR"/adapt/*.conf | grep -v -E '^(terakhir|ai)'
    rm -rf "$T"; exit 0
fi

GAGAL=0
cek() { if eval "$2"; then echo "OK    $1"; else echo "GAGAL $1"; GAGAL=$((GAGAL + 1)); fi; }

# 1. belajar: game butuh beban 2
main_for com.game 600; selesai
cek "bukti per tingkat tersimpan" '[ -n "$(conf com.game ai1)" ] && [ -n "$(conf com.game ai2)" ]'
cek "beban 2 tercatat lancar" 'v=$(conf com.game ai2); n=${v%%:*}; r=${v#*:}; j=${r%%:*}; [ "$n" -ge 12 ] && [ $((j * 100)) -le $((n * 10)) ]'

# 2. nilai terakhir basi (beban 1), bukti bilang 2
setconf com.game beban 1; : > "$LOG"; main_for com.game 10
cek "mulai dari tingkat terbukti, bukan nilai terakhir" '[ "$AD_BEBAN" = 2 ] && grep -q "AI: .*terbukti lancar" "$LOG"'
selesai

# 3. AI dimatikan: perilaku lama
echo off > "$HSIN_CONF_DIR/AI"; setconf com.game beban 1; main_for com.game 10
cek "AI off memakai nilai terakhir" '[ "$AD_BEBAN" = 1 ]'
selesai; rm -f "$HSIN_CONF_DIR/AI"

# 4. panas: sudah lancar, suhu naik terus -> turun sebelum menyentuh batas 70C
setconf com.game2 sesi 1; setconf com.game2 beban 3; : > "$LOG"
SIM_NEED=1; SIM_SOC=58000; SIM_RISE=150; main_for com.game2 118; SIM_RISE=0
cek "turun dini karena prediksi panas" 'grep -q "AI: turun dini" "$LOG" && [ "$AD_BEBAN" = 2 ]'
cek "turun terjadi di bawah 70C" '[ "$(sed -n "s/.*turun dini.*sekarang \([0-9]*\)C.*/\1/p" "$LOG" | head -n 1)" -lt 70 ]'
selesai; SIM_SOC=50000

# 5. panas tapi tingkat bawah terbukti tersendat: jangan turun (utamakan tidak patah)
setconf com.game3 sesi 1; setconf com.game3 beban 2; setconf com.game3 ai1 "30:25:1500"; setconf com.game3 ai2 "30:0:1800"; : > "$LOG"
SIM_NEED=2; SIM_SOC=58000; SIM_RISE=150; main_for com.game3 118; SIM_RISE=0
cek "tidak turun ke tingkat yang terbukti patah" '! grep -q "turun dini" "$LOG" && [ "$AD_BEBAN" = 2 ]'
selesai; SIM_SOC=50000

# 6. sesi ke-5: coba lebih adem bila tingkat bawah belum ada bukti
setconf com.game4 sesi 5; setconf com.game4 beban 2; setconf com.game4 ai2 "40:0:2000"; : > "$LOG"
main_for com.game4 10
cek "coba tingkat lebih adem" '[ "$AD_BEBAN" = 1 ] && grep -q "coba lebih adem" "$LOG"'
selesai

# 7. belum ada bukti: sama seperti dulu
setconf com.game5 beban 2; main_for com.game5 10
cek "tanpa bukti tidak mengubah apa pun" '[ "$AD_BEBAN" = 2 ]'
selesai

# 8. level 1 dan 2 terbukti tersendat, 3 belum pernah dicoba: coba 3
setconf com.game6 sesi 1; setconf com.game6 beban 1; setconf com.game6 ai1 "30:25:1500"; setconf com.game6 ai2 "30:25:1500"
main_for com.game6 10
cek "coba level lebih tinggi yang belum pernah dicoba" '[ "$AD_BEBAN" = 3 ]'
selesai

# 9. semua tingkat tersendat: pilih yang 1% low-nya paling tinggi (format sampel:tersendat:suhu:jumlah_1%low)
setconf com.game7 sesi 1; setconf com.game7 beban 1; setconf com.game7 ai1 "30:30:1800:240"; setconf com.game7 ai2 "30:30:1800:360"; setconf com.game7 ai3 "30:30:1900:540"
main_for com.game7 10
cek "semua patah: pilih 1% low tertinggi" '[ "$AD_BEBAN" = 3 ]'
selesai

# 10. beda 1% low cuma sedikit: tetap yang paling adem
setconf com.game8 sesi 1; setconf com.game8 beban 2; setconf com.game8 ai1 "30:30:1800:330"; setconf com.game8 ai2 "30:30:1800:360"; setconf com.game8 ai3 "30:30:1900:360"
main_for com.game8 10
cek "beda tipis: tetap tingkat adem" '[ "$AD_BEBAN" = 1 ]'
selesai

# 11. catatan lama tanpa 1% low tetap dipakai dan dilengkapi
setconf com.game9 ai1 "30:25:1500"; ai_open com.game9 beban; ai_note 1 1 60000 12; ai_save com.game9
cek "catatan lama dilengkapi" '[ "$(conf com.game9 ai1)" = "31:26:1560:372" ]'

# 12. ai status tanpa error walau sebagian tingkat belum punya catatan
printf 'ai1=34:34:2176\n' > "$HSIN_CONF_DIR/adapt/com.st.conf"
HSIN_STATE_DIR="$HSIN_CONF_DIR" MODDIR="$M" sh "$M/common/hsinctl.sh" ai status com.st > "$T/st" 2>&1
cek "ai status bersih" '[ "$(grep -c beban= "$T/st")" = 1 ] && ! grep -q "Illegal\|integer" "$T/st"'

rm -rf "$T"
echo "gagal=$GAGAL"; [ "$GAGAL" = 0 ]
