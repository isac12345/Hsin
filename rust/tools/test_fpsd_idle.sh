#!/bin/sh
# fpsd saat nganggur: tidak bangun berkala, tetapi langsung bangun saat fpsd.pkg ditulis. Di host binder tidak
# ada, jadi "bangun dan bekerja" terlihat sebagai fpsd.status=binder-fail. Pakai: sh rust/tools/test_fpsd_idle.sh
R="$(cd "$(dirname "$0")/../.." && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/fpsidle.XXXXXX")
PASS=0; FAIL=0
chk() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; else FAIL=$((FAIL+1)); printf '  FAIL %s (dapat=[%s] harap=[%s])\n' "$1" "$2" "$3"; fi; }
(cd "$R/rust" && cargo build --release --locked -p hsin-fpsd >/dev/null) || { echo "GAGAL: cargo"; exit 1; }
"$R/rust/target/release/hsin-fpsd" "$T" & P=$!
trap 'kill $P 2>/dev/null; rm -rf "$T"' EXIT
csw() { awk '/^voluntary_ctxt_switches/ {print $2}' /proc/$P/status; }
bekerja() { sleep 0.7; [ "$(cat "$T/fpsd.status" 2>/dev/null)" = binder-fail ] && echo ya || echo tidak; }
diam() { rm -f "$T/fpsd.status"; touch -d '1 minute ago' "$T/fpsd.pkg" 2>/dev/null; sleep 7; }
sleep 0.5; a=$(csw); sleep 6; b=$(csw)
chk "tanpa fpsd.pkg: tidak bangun berkala" "$((b - a))" 0
echo com.x.game > "$T/fpsd.pkg"; chk "fpsd.pkg dibuat: langsung bekerja" "$(bekerja)" ya
diam; a=$(csw); sleep 6; b=$(csw); chk "paket basi: tidak bangun berkala" "$((b - a))" 0
echo com.x.game > "$T/fpsd.pkg"; chk "ditulis ulang di tempat: langsung bekerja" "$(bekerja)" ya
diam; echo com.x.game > "$T/baru"; mv "$T/baru" "$T/fpsd.pkg"; chk "diganti lewat mv: langsung bekerja" "$(bekerja)" ya
diam; kill $P; sleep 0.3; chk "SIGTERM saat tidur: langsung berhenti" "$(kill -0 $P 2>/dev/null && case "$(sed 's/.*) //' /proc/$P/stat)" in Z*) echo mati ;; *) echo hidup ;; esac || echo mati)" mati
echo "lulus=$PASS gagal=$FAIL"; [ "$FAIL" = 0 ]
