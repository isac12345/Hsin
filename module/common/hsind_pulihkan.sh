#!/system/bin/sh
# Pulihkan node yang ditinggalkan hsind (dibunuh paksa / diambil alih). Aman dipanggil kapan saja.
# .hsind_prev = baris "path|nilai_asli"; .hsind_stopped = pid uperf/fas-rs yang dibekukan.
S="${HSIN_STATE_DIR:-/data/adb/hsin}"
if [ -f "$S/.hsind_prev" ]; then
    # batas maksimum dulu supaya lantai asli tidak terjepit
    for _pola in max min; do
        while IFS='|' read -r _p _v; do
            case "${_p##*/}" in *"$_pola"*) [ -w "$_p" ] && printf '%s\n' "$_v" > "$_p" 2>/dev/null ;; esac
        done < "$S/.hsind_prev"
    done
    rm -f "$S/.hsind_prev"
fi
if [ -f "$S/.hsind_stopped" ]; then
    for _pid in $(cat "$S/.hsind_stopped" 2>/dev/null); do kill -CONT "$_pid" 2>/dev/null; done
    rm -f "$S/.hsind_stopped"
fi
exit 0
