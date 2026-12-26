#!/bin/sh
# Daftar game pengguna tidak hilang saat flash modul baru: sh test_carry.sh
D="$(cd "$(dirname "$0")" && pwd)"
M="$(cd "${MODULE_DIR:-$D/../../module}" && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/carry.XXXXXX"); trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
chk() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; else FAIL=$((FAIL+1)); printf '  FAIL %s (dapat=[%s] harap=[%s])\n' "$1" "$2" "$3"; fi; }
list() { awk '/^\[game_list\]/{f=1;next} /^\[/{f=0} f && /^"/' "$1" | tr '\n' ';'; }
printf '[config]\nkeep_std = true\n\n[game_list]\n# komentar\n"com.garena.game.mho" = [30, 60]\n\n[powersave]\nmargin_fps = 3.0\n' > "$T/new.toml"
printf '[config]\nkeep_std = false\n\n[game_list]\n"com.kurogame.wutheringwaves.global" = [30]\n"com.garena.game.mho" = [45]\n\n[powersave]\nmargin_fps = 9.0\n' > "$T/old.toml"
cp "$T/new.toml" "$T/asli.toml"
sh "$M/common/carry_games.sh" "$T/old.toml" "$T/new.toml" >/dev/null 2>&1
chk "daftar pengguna terbawa" "$(list "$T/new.toml")" '"com.kurogame.wutheringwaves.global" = [30];"com.garena.game.mho" = [45];'
chk "setelan modul baru tetap" "$(grep -c -e 'keep_std = true' -e 'margin_fps = 3.0' "$T/new.toml")" 2
cp "$T/asli.toml" "$T/new.toml"; printf '[game_list]\n\n[powersave]\n' > "$T/kosong.toml"
sh "$M/common/carry_games.sh" "$T/kosong.toml" "$T/new.toml" >/dev/null 2>&1
chk "daftar lama kosong: bawaan tetap" "$(list "$T/new.toml")" '"com.garena.game.mho" = [30, 60];'
sh "$M/common/carry_games.sh" "$T/tidakada" "$T/new.toml" >/dev/null 2>&1; chk "tanpa modul lama: aman" "$?" 0
chk "dipanggil installer" "$(grep -c 'carry_games.sh' "$M/customize.sh")" 1
printf '\nPASS=%s FAIL=%s\n' "$PASS" "$FAIL"; [ "$FAIL" -eq 0 ]
