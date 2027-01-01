#!/bin/sh
# T13: HSIN_DEBUG_MONITOR=1 harus benar-benar menyimpan potongan dump saat foreground tidak terbaca.
D="$(cd "$(dirname "$0")" && pwd)"; . "$D/lib.sh"
mkdir -p "$T/bin"
printf '#!/bin/sh\necho baris-uji-dump\n' > "$T/bin/dumpsys"; chmod +x "$T/bin/dumpsys"; PATH="$T/bin:$PATH"; export PATH
fungsi "$C/monitor.sh" run_dumpsys get_foreground_package > "$T/fn.sh"; . "$T/fn.sh"
STATE_DIR="$T"; LOG_FILE="$T/log"; : > "$LOG_FILE"
monitor_log() { echo "$1 $2" >> "$LOG_FILE"; }
HSIN_DEBUG_MONITOR=1
get_foreground_package >/dev/null; rc=$?
chk "foreground tidak terbaca = rc 1" "$rc" 1
chk "potongan dump masuk log" "$(grep -c '^baris-uji-dump' "$LOG_FILE")" 1
chk "berkas dump sementara dibersihkan" "$(ls "$T" | grep -c monitor-dumpsys)" 0
selesai
