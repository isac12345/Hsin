#!/bin/sh
# Suara diacak: tiap kejadian punya beberapa klip, semua ada di aset: sh test_voice.sh
D="$(cd "$(dirname "$0")" && pwd)"; R="$D/../.."
K="$R/app/src/main/java/com/hsin/SoundFx.kt"; A="$R/app/src/main/assets/voice"
PASS=0; FAIL=0
chk() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; else FAIL=$((FAIL+1)); printf '  FAIL %s (dapat=[%s] harap=[%s])\n' "$1" "$2" "$3"; fi; }
P="$R/assets/voice/hsin-jp/files"
S="$R/app/src/main/assets/voice_short"; L="$R/app/src/main/assets/voice_long.txt"
chk "semua 75 klip dibawa ke APK" "$(ls "$A"/*.ogg | wc -l | tr -d ' ')" "$(ls "$P"/*.ogg | wc -l | tr -d ' ')"
chk "sentuhan mengambil dari klip pendek" "$(grep -c 'assets.list("voice_short")' "$K")" 1
chk "stok klip pendek cukup" "$([ "$(ls "$S"/*.ogg | wc -l)" -ge 60 ] && echo ya)" ya
chk "tidak pakai SoundPool (memotong klip panjang)" "$(grep -c 'SoundPool' "$K")" 0
hilang=""
while read -r n; do [ -z "$n" ] || [ -s "$A/$n.ogg" ] || hilang="$hilang $n"; done < "$L"
chk "klip panjang di daftar ada di aset" "$hilang" ""
printf '\nPASS=%s FAIL=%s\n' "$PASS" "$FAIL"; [ "$FAIL" -eq 0 ]
