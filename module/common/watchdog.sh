#!/system/bin/sh
# HSIN v1 - monitor.sh watchdog (cron-like ringan)
# Loop tidur + cek pidfile tiap HSIN_WATCHDOG_INTERVAL (default 180s).
# Kalau monitor.sh mati di luar skenario normal, start ulang otomatis
# persis seperti service.sh (bukan nunggu reboot). Satu-satunya proses
# tambahan: satu sleep loop (ppid 1), nyaris nol overhead.

WATCHDIR="${0%/*}"
STATE_DIR="${HSIN_STATE_DIR:-/data/adb/hsin}"
WD_PID_FILE="$STATE_DIR/watchdog.pid"
MON_PID_FILE="$STATE_DIR/monitor.pid"
WD_INTERVAL="${HSIN_WATCHDOG_INTERVAL:-180}"
WD_LOG="${HSIN_LOG_FILE:-$STATE_DIR/hsin.log}"
WD_STOP=0

wd_log() {
    wd_time=$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || date)
    printf '%s\n' "[$wd_time] [WATCHDOG] [$1] $2" >> "$WD_LOG" 2>/dev/null
}

WD_LOG_MAX="${HSIN_LOG_MAX:-2097152}"
# service.sh hanya merotasi saat boot; HP yang jarang reboot lognya terus tumbuh. Salin lalu kosongkan
# (bukan mv): monitor, hsind, dan uperf memegang berkas ini dengan >>, mv membuat mereka menulis ke .1.
wd_rotate_log() {
    _wsz=$(stat -c %s "$WD_LOG" 2>/dev/null)
    case "$_wsz" in ''|*[!0-9]*) return 0 ;; esac
    [ "$_wsz" -gt "$WD_LOG_MAX" ] || return 0
    cp "$WD_LOG" "$WD_LOG.1" 2>/dev/null && true > "$WD_LOG"
}

wd_cleanup() {
    if [ -f "$WD_PID_FILE" ] && [ "$(cat "$WD_PID_FILE" 2>/dev/null)" = "$$" ]; then
        rm -f "$WD_PID_FILE"
    fi
    WD_STOP=1
}

trap wd_cleanup TERM INT HUP
trap wd_cleanup EXIT

mkdir -p "$STATE_DIR" 2>/dev/null || exit 1

if [ -f "$WD_PID_FILE" ]; then
    wd_old=$(tr -d '[:space:]' < "$WD_PID_FILE" 2>/dev/null)
    if [ -n "$wd_old" ] && [ "$wd_old" != "$$" ] && [ -r "/proc/$wd_old/cmdline" ]; then
        wd_cmd=$(tr '\000' ' ' < "/proc/$wd_old/cmdline" 2>/dev/null)
        case "$wd_cmd" in
            *watchdog.sh*)
                wd_log "SKIPPED" "watchdog already running pid=$wd_old"
                exit 0
                ;;
        esac
    fi
    rm -f "$WD_PID_FILE"
fi

printf '%s\n' "$$" > "$WD_PID_FILE" || exit 1
wd_log "START" "watchdog pid=$$ interval=${WD_INTERVAL}s"

BUBBLE_WANT="$STATE_DIR/.bubble_want"
BUBBLE_PKG="com.hsin"
BUBBLE_TICK="${HSIN_BUBBLE_TICK:-5}"   # 5 dtk: orb/notif kembali cepat setelah ROM membunuh app
wd_n=0
wd_per=$((WD_INTERVAL / BUBBLE_TICK)); [ "$wd_per" -ge 1 ] || wd_per=1

# Floating/HUD harus hidup lagi tanpa membuka app: kalau app menandai ingin aktif (.bubble_want)
# tetapi service-nya mati (dibunuh pembersih ROM), start ulang lewat root (lolos batas background).
bubble_revive() {
    [ -f "$BUBBLE_WANT" ] || return 0
    command -v am >/dev/null 2>&1 || return 0
    # pidof saja tiap 5 dtk (murah). Proses hidup = service hampir pasti hidup; dumpsys
    # tiap 5 dtk terlalu berat untuk cek yang jarang gagal.
    pidof "$BUBBLE_PKG" >/dev/null 2>&1 && return 0   # tanpa $(...): satu fork, bukan dua
    if am start-foreground-service -n "$BUBBLE_PKG/.BubbleService" >/dev/null 2>&1 \
        || am startservice -n "$BUBBLE_PKG/.BubbleService" >/dev/null 2>&1; then
        wd_log REVIVE "floating mati, service dihidupkan ulang"
    else wd_log FAILED "floating mati, start service ditolak"; fi
}

mon_hidup() {
    [ -f "$MON_PID_FILE" ] || return 1
    mon_pid=$(tr -d '[:space:]' < "$MON_PID_FILE" 2>/dev/null)
    [ -n "$mon_pid" ] && [ -r "/proc/$mon_pid/cmdline" ] || return 1
    case "$(tr '\000' ' ' < "/proc/$mon_pid/cmdline" 2>/dev/null)" in *monitor.sh*) return 0 ;; esac
    return 1
}

# uperf/fas-rs beku padahal monitor mati = tidak ada yang akan melepasnya. Selama tidak ada penanda beku ini
# cuma dua uji berkas (bawaan shell, tanpa proses baru), di detak yang memang sudah ada.
# Status 0 = monitor mati dan sisa sudah dipulihkan.
beku_urus() {
    [ -f "$STATE_DIR/.adapt_stopped" ] || [ -f "$STATE_DIR/.ovd_stopped" ] || return 1
    mon_hidup && return 1
    # Suhsin punya penjaga sendiri: recover tidak berbuat apa-apa selama penjaganya hidup.
    [ -f "$STATE_DIR/.ovd_stopped" ] && [ -f "$WATCHDIR/overdrive.sh" ] && HSIN_STATE_DIR="$STATE_DIR" sh "$WATCHDIR/overdrive.sh" recover >/dev/null 2>&1
    [ -f "$STATE_DIR/.adapt_stopped" ] || return 1
    ( AD_STATE="$STATE_DIR"; HSIN_STATE_DIR="$STATE_DIR"; HSIN_CONF_DIR="$STATE_DIR"; HSIN_LOG_FILE="$WD_LOG"
      . "$WATCHDIR/adapt.sh" && ad_own_recover ) >/dev/null 2>&1
    wd_log "BEKU" "monitor mati saat uperf/fas-rs beku: dilepas"
    return 0
}

hsind_urus() {
    _hp=""; [ -r "$STATE_DIR/hsind.pid" ] && read -r _hp _hr < "$STATE_DIR/hsind.pid"
    if [ -n "$_hp" ] && [ -r "/proc/$_hp/cmdline" ]; then
        case "$(tr '\000' ' ' < "/proc/$_hp/cmdline" 2>/dev/null)" in *"hsind"*" serve "*) return 0 ;; esac
    fi
    HSIN_STATE_DIR="$STATE_DIR" sh "$WATCHDIR/hsind_pulihkan.sh"
    wd_log "HSIND" "daemon mati, node dipulihkan"
    [ -f "$STATE_DIR/hsind.enable" ] || return 0
    case "$(uname -m)" in aarch64|arm64) _ha=arm64 ;; *) _ha=arm32 ;; esac
    [ -x "$WATCHDIR/../bin/hsind-$_ha" ] || return 0
    nohup "$WATCHDIR/../bin/hsind-$_ha" serve "$STATE_DIR" "$WATCHDIR" >> "$WD_LOG" 2>&1 &
    wd_log "HSIND" "daemon dihidupkan lagi"
}

while [ "$WD_STOP" -eq 0 ]; do
    sleep "$BUBBLE_TICK" 2>/dev/null || sleep 5
    [ "$WD_STOP" -eq 0 ] || break
    bubble_revive
    # thermal dimatikan user: periksa suhu, nyalakan lagi bila melewati batas
    [ -f "$STATE_DIR/.tw_thermal_prev" ] && HSIN_STATE_DIR="$STATE_DIR" sh -c '. "$1/tweaks.sh"; tw_thermal_guard' _ "$WATCHDIR" >/dev/null 2>&1
    # hsind mati tanpa memulihkan: pulihkan dulu, baru hidupkan lagi
    if [ -f "$STATE_DIR/.hsind_prev" ] || [ -f "$STATE_DIR/.hsind_stopped" ]; then hsind_urus; fi
    wd_n=$((wd_n + 1))
    beku_urus && wd_n=$wd_per   # sekalian hidupkan monitor sekarang, tanpa menunggu interval
    [ "$wd_n" -ge "$wd_per" ] || continue
    wd_n=0
    wd_rotate_log
    [ -s "$STATE_DIR/.cpu_target" ] && HSIN_STATE_DIR="$STATE_DIR" sh -c '. "$1/cpu_reassert.sh"; cpu_reassert' _ "$WATCHDIR" >/dev/null 2>&1
    mon_ok=0; mon_hidup && mon_ok=1
    if [ "$mon_ok" -ne 1 ]; then
        wd_log "RESTART" "monitor.sh mati/hilang, start ulang"
        rm -f "$MON_PID_FILE" 2>/dev/null
        HSIN_STATE_DIR="$STATE_DIR"
        HSIN_LOG_FILE="${HSIN_LOG_FILE:-$STATE_DIR/hsin.log}"
        HSIN_CONF_DIR="${HSIN_CONF_DIR:-$STATE_DIR}"
        export HSIN_STATE_DIR HSIN_LOG_FILE HSIN_CONF_DIR
        nohup sh "$WATCHDIR/monitor.sh" >> "$WD_LOG" 2>&1 &
        wd_new=$!
        printf '%s\n' "$wd_new" > "$MON_PID_FILE"
        wd_log "RESTART" "monitor.sh started pid=$wd_new"
    fi
done

wd_log "STOP" "watchdog stopped"
exit 0
