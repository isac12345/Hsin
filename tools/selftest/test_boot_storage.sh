#!/bin/sh
# Boot saat /sdcard belum siap (HP belum dibuka kuncinya): sh test_boot_storage.sh
D="$(cd "$(dirname "$0")" && pwd)"
M="$(cd "${MODULE_DIR:-$D/../../module}" && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/boot.XXXXXX"); trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
chk() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; else FAIL=$((FAIL+1)); printf '  FAIL %s (dapat=[%s] harap=[%s])\n' "$1" "$2" "$3"; fi; }
baris() { grep -n "$1" "$2" | head -1 | cut -d: -f1; }
R="$M/uperf/script/run_uperf.sh"
chk "uperf menunggu storage sebelum mencari uperf.json" "$([ "$(baris '^wait_for_storage' "$R")" -lt "$(baris 'USER_PATH/uperf.json' "$R")" ] 2>/dev/null && echo ya)" ya

mkdir -p "$T/mod/fasrs" "$T/work"
printf '#!/bin/sh\nif [ "$1" = merge ]; then echo gabungan; else echo "$*" >> "%s/jalan"; fi\n' "$T" > "$T/mod/fasrs/fas-rs"; chmod +x "$T/mod/fasrs/fas-rs"
printf '#!/bin/sh\nexit 0\n' > "$T/pkill"; : > "$T/mod/fasrs/games.toml"
jalankan() { FASRS_DIR="$T/sd/fas-rs" STORAGE_WAIT=1 HSIN_STATE_DIR="$T/work" sh "$M/common/start_fasrs.sh" "$T/mod" "$T/work/log" >/dev/null 2>&1; }
jalankan & P=$!
sleep 2; chk "selama storage belum ada: belum dijalankan" "$([ -f "$T/jalan" ] && echo jalan || echo tunggu)" tunggu
mkdir -p "$T/sd/fas-rs"; : > "$T/sd/fas-rs/.need_merge"
wait $P 2>/dev/null; sleep 1
chk "storage muncul (berapa lama pun): fas-rs dijalankan" "$(grep -c '^run ' "$T/jalan" 2>/dev/null)" 1
chk "games.toml digabung dulu" "$(cat "$T/sd/fas-rs/games.toml" 2>/dev/null)" gabungan
rm -f "$T/jalan"; echo off > "$T/work/ENGINE_MODE"; jalankan
chk "mesin dimatikan pengguna: tidak dijalankan" "$([ -f "$T/jalan" ] && echo jalan || echo tidak)" tidak
chk "dipakai service.sh" "$(grep -c 'start_fasrs.sh' "$M/service.sh")" 1
printf '\nPASS=%s FAIL=%s\n' "$PASS" "$FAIL"; [ "$FAIL" -eq 0 ]
