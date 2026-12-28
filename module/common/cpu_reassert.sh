#!/system/bin/sh
# Pasang lagi batas CPU pilihan profil bila ada yang menaikkannya (vendor uscfreq dsb).
# Hanya MENURUNKAN: batas yang lebih rendah (thermal/vendor) dibiarkan. Diam saat jalur lain memegang frekuensi.
cpu_reassert() {
    _cr="${HSIN_STATE_DIR:-/data/adb/hsin}"
    [ -s "$_cr/.cpu_target" ] || return 0
    for _cf in .gh_active .game_t0 .adapt_own boost_level .hsind_prev .ovd_prev; do [ -e "$_cr/$_cf" ] && return 0; done
    while read -r _cn _cv; do
        [ -w "$_cn" ] || continue
        read -r _cc < "$_cn" 2>/dev/null || continue
        [ "$_cc" -gt "$_cv" ] 2>/dev/null && echo "$_cv" > "$_cn" 2>/dev/null
    done < "$_cr/.cpu_target"
    return 0
}
