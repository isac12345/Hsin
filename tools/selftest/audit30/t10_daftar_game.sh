#!/bin/sh
# T10: games.toml tanpa [game_list] jangan dilaporkan OK; titik di nama paket bukan wildcard.
D="$(cd "$(dirname "$0")" && pwd)"; . "$D/lib.sh"
M="$T/mod"; mkdir -p "$M/common" "$M/fasrs" "$T/wk"
cp "$C/game_add.sh" "$C/engine_manager.sh" "$C/game_manager.sh" "$M/common/"
# jangan sentuh /sdcard asli
sed -i "s#^FASRS_DIR=.*#FASRS_DIR=\"$T/fasrsdir\"#" "$M/common/game_add.sh"
export HSIN_WORK_DIR="$T/wk" HSIN_STATE_DIR="$T/wk"
ok_atau_error() { case "$1" in OK*) echo ok ;; *) echo error ;; esac; }

printf '[config]\nmode = 1\n' > "$M/fasrs/games.toml"
out=$("$SH" "$M/common/game_add.sh" add com.foo.game 60 balanced 2>&1)
chk "game_add tanpa [game_list] = error" "$(ok_atau_error "$out")" error
chk "game_add tidak mengubah games.toml" "$(grep -c com.foo.game "$M/fasrs/games.toml")" 0
out=$("$SH" "$M/common/engine_manager.sh" add com.foo.game 60 2>&1)
chk "engine_manager tanpa [game_list] = error" "$(ok_atau_error "$out")" error

isi() {
    printf '[game_list]\n"com_foo.game" = 60\n"com.foo.game" = 60\n' > "$M/fasrs/games.toml"
    printf 'com_foo.game:balanced\ncom.foo.game:battery\n' > "$T/wk/game_profile_map.conf"
}
isi; "$SH" "$M/common/game_add.sh" remove com.foo.game >/dev/null 2>&1
chk "game_add remove: paket mirip tetap di toml" "$(grep -cF '"com_foo.game"' "$M/fasrs/games.toml")" 1
chk "game_add remove: paket mirip tetap di map" "$(grep -c '^com_foo.game:' "$T/wk/game_profile_map.conf")" 1
chk "game_add remove: paket yang diminta hilang" "$(grep -cF '"com.foo.game"' "$M/fasrs/games.toml")" 0
isi; "$SH" "$M/common/engine_manager.sh" remove com.foo.game >/dev/null 2>&1
chk "engine_manager remove: paket mirip tetap ada" "$(grep -cF '"com_foo.game"' "$M/fasrs/games.toml")" 1
isi; "$SH" "$M/common/game_manager.sh" add com.foo.game performance >/dev/null 2>&1
chk "game_manager add: paket mirip tetap ada" "$(grep -c '^com_foo.game:' "$T/wk/game_profile_map.conf")" 1
isi; "$SH" "$M/common/game_add.sh" add com.foo.game 90 balanced >/dev/null 2>&1
chk "game_add update: baris paket mirip tidak ikut ditimpa" "$(grep -cxF '"com_foo.game" = 60' "$M/fasrs/games.toml")" 1
chk "game_add update: fps paket yang diminta berubah" "$(grep -cxF '"com.foo.game" = 90' "$M/fasrs/games.toml")" 1
selesai
