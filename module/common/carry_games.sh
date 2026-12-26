#!/system/bin/sh
# Bawa daftar game pengguna ke games.toml modul baru (flash menimpa folder modul).
#   carry_games.sh <games.toml lama> <games.toml baru>
# Hanya isi [game_list] yang diganti; setelan lain tetap milik modul baru. Daftar lama kosong = tidak diubah.
[ -f "$1" ] && [ -f "$2" ] || exit 0
_cg_list=$(awk '/^\[game_list\]/{f=1;next} /^\[/{f=0} f && /^[[:space:]]*"/' "$1")
[ -n "$_cg_list" ] || exit 0
CG_LIST="$_cg_list" awk '
    /^\[game_list\]/ { print; print ENVIRON["CG_LIST"]; f=1; next }
    /^\[/ { if (f) print ""; f=0 }
    f { next }
    { print }
' "$2" > "$2.tmp" && [ -s "$2.tmp" ] && mv -f "$2.tmp" "$2" || rm -f "$2.tmp"
