#!/bin/sh
# Uji ujung-ke-ujung hsind di host: soket asli, hsinctl palsu. Pakai: sh rust/tools/test_hsind.sh (akar repo)
R="$(cd "$(dirname "$0")/../.." && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/hsind.XXXXXX")
PASS=0; FAIL=0
chk() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; else FAIL=$((FAIL+1)); printf '  FAIL %s (dapat=[%s] harap=[%s])\n' "$1" "$2" "$3"; fi; }
(cd "$R/rust" && cargo build --release --locked -p hsin-daemon >/dev/null) || { echo "GAGAL: cargo"; exit 1; }
H="$R/rust/target/release/hsind"
mkdir -p "$T/st" "$T/common"
cat > "$T/common/hsinctl.sh" <<'EOS'
#!/bin/sh
[ "$1" = "boom" ] && exit 3
[ "$1" = "slow" ] && sleep 30
echo "ctl:$*"
EOS
"$H" serve "$T/st" "$T/common" & SP=$!
trap 'kill $SP 2>/dev/null; rm -rf "$T"' EXIT
i=0; while [ ! -S "$T/st/hsind.sock" ] && [ $i -lt 50 ]; do sleep 0.1; i=$((i+1)); done
chk "soket terbentuk" "$([ -S "$T/st/hsind.sock" ] && echo ya)" "ya"
chk "pid berisi pid dan waktu mulai" "$(awk '{print NF}' "$T/st/hsind.pid")" "2"
chk "bayangan: dijawab tanpa menjalankan" "$("$H" call "$T/st" profile battery)" "shadow: profile battery"
chk "bayangan dicatat" "$(grep -c 'WOULD profile battery' "$T/st/hsind.shadow.log")" "1"
chk "perintah liar ditolak" "$("$H" call "$T/st" shell id 2>&1; echo rc=$?)" "ERR not_allowed: permintaan ditolak
rc=1"
chk "argumen liar ditolak" "$("$H" call "$T/st" game launch 'com.a;id' 2>&1 | head -1)" "ERR bad_arg: permintaan ditolak"
chk "instans kedua ditolak" "$("$H" serve "$T/st" "$T/common" 2>&1; echo rc=$?)" "hsind sudah jalan (pid $SP)
rc=1"
csw() { awk '/^voluntary_ctxt_switches/ {print $2}' "/proc/$SP/status"; }
a=$(csw); sleep 2; b=$(csw)
chk "diam 2 dtk: hampir tidak bangun (<5)" "$([ $((b - a)) -lt 5 ] && echo ya || echo "$((b - a))x")" "ya"
touch "$T/st/hsind.live"
chk "aktif: menjalankan hsinctl lewat ARGV" "$("$H" call "$T/st" profile battery)" "ctl:profile battery"
chk "aktif: keluaran multi argumen" "$("$H" call "$T/st" refresh set off)" "ctl:refresh set off"
rm -f "$T/st/hsind.live"
chk "kembali ke bayangan" "$("$H" call "$T/st" status)" "shadow: status"
kill $SP; wait $SP 2>/dev/null
chk "soket dibersihkan saat berhenti" "$([ -S "$T/st/hsind.sock" ] && echo ada || echo tidak)" "tidak"
echo "lulus=$PASS gagal=$FAIL"
[ "$FAIL" = 0 ]
