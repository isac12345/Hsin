#!/bin/sh
# Downscale cadangan lewat wm size + density per game: sh test_screen.sh
D="$(cd "$(dirname "$0")" && pwd)"
C="$(cd "${MODULE_DIR:-$D/../../module}" && pwd)/common"
T=$(mktemp -d "${TMPDIR:-/tmp}/screen.XXXXXX"); trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
chk() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; else FAIL=$((FAIL+1)); printf '  FAIL %s (dapat=[%s] harap=[%s])\n' "$1" "$2" "$3"; fi; }
mkdir -p "$T/st" "$T/bin"
for c in settings am pm dumpsys getprop setprop service monkey taskset ionice renice; do printf '#!/bin/sh\nexit 0\n' > "$T/bin/$c"; done
printf '#!/bin/sh\n[ "$1" = -l ] && { echo game; exit 0; }\necho "$*" >> "%s/cmd.log"\n' "$T" > "$T/bin/cmd"
cat > "$T/bin/wm" <<W
#!/bin/sh
f="$T/wm.\$1"
[ -f "$T/wm.rusak" ] && [ -n "\$2" ] && exit 1
case "\$2" in
  "") if [ "\$1" = size ]; then echo "Physical size: 720x1600"; [ -f "\$f" ] && echo "Override size: \$(cat "\$f")"; else echo "Physical density: 320"; [ -f "\$f" ] && echo "Override density: \$(cat "\$f")"; fi ;;
  reset) rm -f "\$f" ;;
  *) echo "\$2" > "\$f" ;;
esac
exit 0
W
printf "#!/bin/sh\nexit 1\n" > "$T/bin/pidof"
chmod +x "$T"/bin/*; PATH="$T/bin:$PATH"
export HSIN_STATE_DIR="$T/st" HSIN_LOG_FILE="$T/st/log"
G=com.x.game
gh() { sh -c '. "$1/gamehooks.sh"; shift; "$@"' _ "$C" "$@" >/dev/null 2>&1; }
now() { echo "$(cat "$T/wm.size" 2>/dev/null || echo -),$(cat "$T/wm.density" 2>/dev/null || echo -)"; }
opts() { printf '%s:downscale=%s\n%s:screen=%s\n' "$G" "$1" "$G" "$2" > "$T/st/game_opts.conf"; }
awal() { rm -f "$T/st"/.gh_* "$T/cmd.log" "$T/wm.rusak"; echo 576x1280 > "$T/wm.size"; echo 256 > "$T/wm.density"; }

echo "== pasang dan pulihkan"
awal; opts 0.50 on; gh gh_start "$G"; chk "50% dari override 576: 288p, density sebanding" "$(now)" 288x640,128
gh gh_start "$G"; chk "dipanggil lagi: tidak mengecil dua kali" "$(now)" 288x640,128
gh gh_stop; chk "keluar game: kembali ke override semula" "$(now)" 576x1280,256
awal; opts 0.70 on; gh gh_start "$G"; chk "70%: angka genap" "$(now)" 402x892,179
gh gh_recover; chk "boot/crash: dipulihkan" "$(now)" 576x1280,256
awal; rm -f "$T/wm.size" "$T/wm.density"; opts 0.50 on; gh gh_start "$G"; chk "tanpa override: dari ukuran fisik" "$(now)" 360x800,160
gh gh_stop; chk "tanpa override: direset, bukan ditimpa" "$(now)" -,-

echo "== tidak diminta = tidak disentuh"
awal; opts 0.50 off; gh gh_start "$G"; chk "cara mode game: layar tetap" "$(now)" 576x1280,256
awal; opts 1.00 on; gh gh_start "$G"; chk "100%: layar tetap" "$(now)" 576x1280,256

echo "== tidak dobel dengan mode game"
awal; opts 0.50 on; gh gh_start "$G"; chk "cmd game set tanpa --downscale" "$(grep -c -- --downscale "$T/cmd.log" 2>/dev/null || true)" 0

echo "== dibuka dari tombol HSIN"
awal; opts 0.50 on; gh gh_launch "$G"; chk "dipasang sebelum game terdeteksi" "$(now)" 288x640,128
gh gh_tick; chk "masih menunggu game muncul: tidak dibatalkan" "$(now)" 288x640,128
sed -i 's/|[0-9]*$/|100/' "$T/st/.gh_screen_prev"; gh gh_tick; chk "game tidak pernah muncul: dipulihkan" "$(now)" 576x1280,256

echo "== gagal"
awal; opts 0.50 on; gh gh_start "$G"; : > "$T/wm.rusak"; gh gh_stop; chk "wm gagal: nilai asli tetap disimpan" "$([ -f "$T/st/.gh_screen_prev" ] && echo ada)" ada
rm -f "$T/wm.rusak"; gh gh_tick; chk "dicoba lagi di siklus berikut" "$(now)" 576x1280,256

echo "== opsi"
awal; rm -f "$T/st/game_opts.conf"
sh "$C/hsinctl.sh" gamefx set "$G" screen on >/dev/null 2>&1; chk "hsinctl menyimpan cara layar" "$(sh "$C/hsinctl.sh" gamefx get "$G" 2>/dev/null | sed -n 's/^screen=//p')" on
printf '\nPASS=%s FAIL=%s\n' "$PASS" "$FAIL"; [ "$FAIL" -eq 0 ]
