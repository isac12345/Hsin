#!/bin/sh
# hsinctl games: paket yang sudah dicopot tidak boleh muncul di daftar (kartu mati). Jalankan dari root repo atau mana saja.
D="$(cd "$(dirname "$0")/../.." && pwd)"
T=$(mktemp -d /tmp/games_inst.XXXXXX); trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
chk() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; else FAIL=$((FAIL+1)); printf '  FAIL %s (dapat=[%s] harap=[%s])\n' "$1" "$2" "$3"; fi; }
mkdir -p "$T/bin" "$T/st"
printf '#!/bin/sh\n[ "$1 $2" = "list packages" ] && cat "%s/pm.txt"\nexit 0\n' "$T" > "$T/bin/pm"; chmod +x "$T/bin/pm"
printf 'com.a.game:balanced\ncom.gone.game:performance\ncom.x.y:adapt\n' > "$T/st/game_profile_map.conf"
run() { PATH="$T/bin:$PATH" HSIN_STATE_DIR="$T/st" HSIN_LOG_FILE="$T/st/log" sh "$D/module/common/hsinctl.sh" games; }
printf 'package:com.a.game\npackage:com.x.y\n' > "$T/pm.txt"
chk "paket hilang disaring" "$(run | grep -c com.gone.game)" "0"
chk "paket terpasang tetap ada" "$(run | grep -o 'com\.[a-z.]*"' | tr -d '"' | tr '\n' ' ')" "com.a.game com.x.y "
: > "$T/pm.txt"
chk "pm kosong: tidak menyaring (daftar tidak hilang)" "$(run | grep -c com.gone.game)" "1"
echo "games-installed: $PASS lolos, $FAIL gagal"; [ "$FAIL" = 0 ]
