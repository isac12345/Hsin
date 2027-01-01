#!/bin/sh
# T14: render_manager, shield allow, dan font_scale: gagal/input aneh tidak boleh mengubah data.
D="$(cd "$(dirname "$0")" && pwd)"; . "$D/lib.sh"
M="$T/mod"; mkdir -p "$M/common" "$T/st/shield" "$T/bin"
cp "$C/render_manager.sh" "$M/common/"    # sengaja tanpa engine.sh
echo skiavk > "$T/st/render.conf"
HSIN_RENDER_CONF="$T/st/render.conf" "$SH" "$M/common/render_manager.sh" set skiagl >/dev/null 2>&1
chk "engine.sh gagal dimuat: config render tetap" "$(cat "$T/st/render.conf")" skiavk

printf 'a.com\naxcom\nb.com\n' > "$T/st/shield/allow.txt"
HSIN_STATE_DIR="$T/st" "$SH" "$C/shield.sh" allow rm -x </dev/null >/dev/null 2>&1
chk "allow rm argumen aneh tidak mengosongkan daftar" "$(wc -l < "$T/st/shield/allow.txt" | tr -d ' ')" 3
HSIN_STATE_DIR="$T/st" "$SH" "$C/shield.sh" allow rm a.com >/dev/null 2>&1
chk "allow rm cocok persis, bukan regex" "$(tr '\n' ' ' < "$T/st/shield/allow.txt")" "axcom b.com "

printf '#!/bin/sh\nexit 0\n' > "$T/bin/settings"; chmod +x "$T/bin/settings"; PATH="$T/bin:$PATH"; export PATH
out=$(HSIN_STATE_DIR="$T/st" "$SH" -c '. "$1"; tw_set_global display_font_scale 1.2.3' _ "$C/tweaks.sh" 2>&1)
case "$out" in ERROR*) r=error ;; *) r=diterima ;; esac
chk "font_scale 1.2.3 ditolak" "$r" error
out=$(HSIN_STATE_DIR="$T/st" "$SH" -c '. "$1"; tw_set_global display_font_scale 1.15' _ "$C/tweaks.sh" 2>&1)
case "$out" in ERROR*) r=error ;; *) r=diterima ;; esac
chk "font_scale 1.15 tetap diterima" "$r" diterima
selesai
