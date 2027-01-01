#!/system/bin/sh
# HSIN - batas pengisian baterai (opsional, tergantung kernel HP).
#   charge.sh caps          jenis kontrol yang tersedia di HP ini
#   charge.sh status        limit, level, status pengisian
#   charge.sh set <50-100>  batasi pengisian (100 = tanpa batas)
#   charge.sh off           matikan batas dan nyalakan pengisian normal
#   charge.sh loop          (internal) penjaga untuk HP tanpa node batas persen
#
# Urutan yang dicoba: node batas persen (paling aman) -> saklar charging aktif/mati dengan penjaga.
STATE="${HSIN_STATE_DIR:-/data/adb/hsin}"
PS="${SYSFS_POWER_PREFIX:-/sys/class/power_supply}"
LIMIT_FILE="$STATE/charge_limit"
PID_FILE="$STATE/.charge_pid"

rd() { [ -r "$1" ] && { read -r _v < "$1"; printf '%s' "$_v"; }; }

# Hasil: CH_KIND (thr|en|susp|none), CH_NODE
detect() {
    CH_KIND=none; CH_NODE=""
    # charge_control_limit(_max) sengaja TIDAK ada: menurut ABI kernel itu batas ARUS (mikroampere), bukan persen
    for n in "$PS/battery/charge_control_end_threshold" "$PS/battery/charge_stop_level"; do
        [ -w "$n" ] && { CH_KIND=thr; CH_NODE="$n"; return 0; }
    done
    for n in "$PS/battery/charging_enabled" "$PS/battery/battery_charging_enabled" "$PS/battery/charge_enable" "$PS/usb/charging_enabled"; do
        [ -w "$n" ] && { CH_KIND=en; CH_NODE="$n"; return 0; }
    done
    for n in "$PS/battery/input_suspend" "$PS/usb/input_suspend"; do
        [ -w "$n" ] && { CH_KIND=susp; CH_NODE="$n"; return 0; }
    done
    # Eksperimen (Transsion/itel): saklar "stop_chg". Nilai normal = nilai awal yang terbaca saat pertama dipakai (tanpa asumsi arah).
    _sr="${SYSFS_ROOT_PREFIX:-/sys}"   # diganti saat tes supaya node asli tidak tersentuh
    for n in "$_sr"/devices/platform/*/stop_chg "$_sr"/class/*/stop_chg "$_sr"/class/*/*/stop_chg "$_sr"/kernel/*/stop_chg "$_sr"/devices/platform/*/*/stop_chg; do
        [ -w "$n" ] && { CH_KIND=stop; CH_NODE="$n"; return 0; }
    done
    return 1
}

STOP_ORIG="$STATE/.stop_chg_orig"
stop_norm() {   # nilai "isi normal"
    if [ ! -s "$STOP_ORIG" ]; then rd "$CH_NODE" > "$STOP_ORIG"; fi
    read -r _so < "$STOP_ORIG"
    case "$_so" in 0|1) printf '%s' "$_so" ;; *) printf '0' ;; esac
}
stop_val() { if [ "$(stop_norm)" = 0 ]; then printf '1'; else printf '0'; fi; }

chg_on()  { case "$CH_KIND" in en) echo 1 > "$CH_NODE" ;; susp) echo 0 > "$CH_NODE" ;; stop) echo "$(stop_norm)" > "$CH_NODE" ;; esac; }
chg_off() { case "$CH_KIND" in en) echo 0 > "$CH_NODE" ;; susp) echo 1 > "$CH_NODE" ;; stop) echo "$(stop_val)" > "$CH_NODE" ;; esac; }

level() { rd "$PS/battery/capacity"; }

stop_loop() {
    # berkas pid bertahan lewat reboot: nomor itu bisa sudah milik proses lain, jadi cek cmdline dulu
    _p=""; [ -r "$PID_FILE" ] && read -r _p < "$PID_FILE"
    if [ -n "$_p" ] && [ -r "/proc/$_p/cmdline" ]; then
        case "$(tr '\000' ' ' < "/proc/$_p/cmdline" 2>/dev/null)" in *charge.sh*loop*) kill "$_p" 2>/dev/null ;; esac
    fi
    rm -f "$PID_FILE"
}

do_loop() {
    echo "$$" > "$PID_FILE"
    detect || exit 0
    while :; do
        [ -f "$LIMIT_FILE" ] || { chg_on; rm -f "$PID_FILE"; exit 0; }
        read -r _lim < "$LIMIT_FILE"
        _lv=$(level)
        case "$_lim$_lv" in ''|*[!0-9]*) sleep 30; continue ;; esac
        if [ "$_lv" -ge "$_lim" ]; then chg_off
        elif [ "$_lv" -le $((_lim - 3)) ]; then chg_on
        fi
        sleep 30
    done
}

case "$1" in
    caps)
        detect
        echo "kind=$CH_KIND"
        echo "node=$CH_NODE"
        ;;
    status)
        detect
        _lim=100; [ -f "$LIMIT_FILE" ] && read -r _lim < "$LIMIT_FILE"
        echo "kind=$CH_KIND"
        echo "limit=$_lim"
        echo "level=$(level)"
        echo "status=$(rd "$PS/battery/status")"
        ;;
    set)
        case "$2" in ''|*[!0-9]*) echo "ERROR: angka 50-100"; exit 1 ;; esac
        [ "$2" -ge 50 ] && [ "$2" -le 100 ] || { echo "ERROR: rentang 50-100"; exit 1; }
        detect || { echo "ERROR: HP ini tidak punya node kontrol pengisian"; exit 2; }
        if [ "$2" = 100 ]; then exec sh "$0" off; fi
        stop_loop
        if [ "$CH_KIND" = thr ]; then
            _old=$(rd "$CH_NODE")
            echo "$2" > "$CH_NODE" 2>/dev/null || { echo "ERROR: kernel menolak"; exit 3; }
            # banyak node menerima tulisan lalu membulatkan/mengabaikan: baca balik sebelum bilang OK
            _now=$(rd "$CH_NODE")
            if [ "$_now" != "$2" ]; then
                case "$_old" in ''|*[!0-9]*) ;; *) echo "$_old" > "$CH_NODE" 2>/dev/null ;; esac
                echo "ERROR: kernel tidak menerima $2% (terbaca: ${_now:-kosong})"; exit 3
            fi
            printf '%s\n' "$2" > "$LIMIT_FILE"
            echo "OK: batas $2% (node kernel)"
        else
            if [ "$CH_KIND" = stop ]; then
                # uji aman: bila sedang mengisi, saklar harus benar-benar menghentikan pengisian; kalau tidak, batalkan
                _st=$(rd "$PS/battery/status")
                if [ "$_st" = "Charging" ]; then
                    # status baterai di ROM ini bisa lambat berubah: cek status DAN arus, sampai 8 dtk
                    chg_off; _ok=0; _i=0
                    while [ "$_i" -lt 8 ]; do
                        sleep 1; _i=$((_i + 1))
                        [ "$(rd "$PS/battery/status")" != "Charging" ] && { _ok=1; break; }
                        _cur=$(rd "$PS/battery/current_now"); _cur=${_cur#-}
                        case "$_cur" in ''|*[!0-9]*) ;; *) [ "$_cur" -lt 50000 ] && { _ok=1; break; } ;; esac
                    done
                    chg_on
                    # tidak terbukti: tetap simpan, penjaga HSIN yang menegakkan batas; beri tahu user
                    [ "$_ok" = 1 ] || _warn=" (saklar belum terkonfirmasi saat mengisi)"
                fi
            fi
            printf '%s\n' "$2" > "$LIMIT_FILE"
            ( sh "$0" loop >/dev/null 2>&1 & )
            echo "OK: batas $2% (penjaga HSIN$([ "$CH_KIND" = stop ] && printf ', eksperimen'))${_warn}"
        fi
        ;;
    off)
        stop_loop
        detect
        rm -f "$LIMIT_FILE"
        case "$CH_KIND" in thr) echo 100 > "$CH_NODE" 2>/dev/null ;; en|susp|stop) chg_on ;; esac
        echo "OK: pengisian normal"
        ;;
    loop) do_loop ;;
    *) echo "Usage: charge.sh caps|status|set <50-100>|off"; exit 1 ;;
esac
