#!/bin/sh
# T12: hsin.log dirotasi juga saat HP jalan lama, tanpa memutus proses yang sedang menulis dengan >>.
D="$(cd "$(dirname "$0")" && pwd)"; . "$D/lib.sh"
fungsi "$C/watchdog.sh" wd_rotate_log > "$T/fn.sh"; . "$T/fn.sh"
command -v wd_rotate_log >/dev/null 2>&1 || { chk "watchdog punya rotasi log" tidak ada; selesai; exit 1; }
WD_LOG="$T/hsin.log"; WD_LOG_MAX=1000
head -c 2000 /dev/zero | tr '\0' x > "$WD_LOG"
exec 9>>"$WD_LOG"
wd_rotate_log
chk "isi lama disimpan di .1" "$(wc -c < "$WD_LOG.1" | tr -d ' ')" 2000
chk "log aktif dikosongkan" "$(wc -c < "$WD_LOG" | tr -d ' ')" 0
echo y >&9
chk "penulis lama tetap menulis ke log aktif" "$(cat "$WD_LOG")" y
wd_rotate_log
chk "log kecil tidak dirotasi" "$(cat "$WD_LOG")" y
exec 9>&-
selesai
