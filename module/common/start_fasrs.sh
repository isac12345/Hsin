#!/system/bin/sh
# /sdcard baru tersedia setelah HP dibuka kuncinya. Bila saat boot service belum ada, tunggu di latar belakang
# (tanpa batas, cek tiap beberapa detik) lalu jalankan fas-rs, bukan menyerah sampai reboot berikutnya.
#   start_fasrs.sh <moddir> <log>
MODDIR="$1"; LOG="$2"
FASRS_DIR="${FASRS_DIR:-/sdcard/Android/fas-rs}"
WORK_DIR="${HSIN_STATE_DIR:-/data/adb/hsin}"
until [ -d "$FASRS_DIR" ]; do sleep "${STORAGE_WAIT:-5}"; done
[ "$(tr -d '[:space:]' < "$WORK_DIR/ENGINE_MODE" 2>/dev/null)" = "off" ] && exit 0
[ -f "$MODDIR/disable" ] || [ -f "$MODDIR/remove" ] && exit 0
if [ -f "$FASRS_DIR/.need_merge" ]; then
    "$MODDIR/fasrs/fas-rs" merge "$MODDIR/fasrs/games.toml" > "$FASRS_DIR/.update_games.toml" 2>/dev/null \
        && mv -f "$FASRS_DIR/.update_games.toml" "$FASRS_DIR/games.toml"
    rm -f "$FASRS_DIR/.need_merge"
fi
# sudah dihidupkan jalur lain (mis. pengguna mengganti mesin) = jangan dobel
pidof fas-rs >/dev/null 2>&1 && exit 0
RUST_BACKTRACE=1 nohup "$MODDIR/fasrs/fas-rs" run "$MODDIR/fasrs/games.toml" >> "$FASRS_DIR/fas_log.txt" 2>&1 &
echo "[INFO] fas-rs distart setelah storage siap, pid=$!" >> "$LOG"
