#!/bin/sh
# Suara diacak: tiap kejadian punya beberapa klip, semua ada di aset: sh test_voice.sh
D="$(cd "$(dirname "$0")" && pwd)"; R="$D/../.."
K="$R/app/src/main/java/com/hsin/SoundFx.kt"; A="$R/app/src/main/assets/voice"
PASS=0; FAIL=0
chk() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; else FAIL=$((FAIL+1)); printf '  FAIL %s (dapat=[%s] harap=[%s])\n' "$1" "$2" "$3"; fi; }
blok=$(awk '/val voiceMap = mapOf\(/{f=1;next} f && /^    \)/{exit} f' "$K")
P="$R/assets/voice/hsin-jp/files"
chk "semua 75 klip dibawa ke APK" "$(ls "$A"/*.ogg | wc -l | tr -d ' ')" "$(ls "$P"/*.ogg | wc -l | tr -d ' ')"
chk "sentuhan mengambil dari kocokan semua klip" "$(grep -c 'assets.list("voice")' "$K")" 1
chk "kocokan diisi ulang hanya setelah habis" "$(grep -c 'if (bag.isEmpty())' "$K")" 1
chk "tidak pakai SoundPool (memotong klip panjang)" "$(grep -c 'SoundPool' "$K")" 0
hilang=""
for n in $(printf '%s\n' "$blok" | grep -o '"[A-Z][A-Za-z0-9_-]*"' | tr -d '"'); do [ -s "$A/$n.ogg" ] || hilang="$hilang $n"; done
chk "klip kejadian khusus ada di aset" "$hilang" ""
printf '\nPASS=%s FAIL=%s\n' "$PASS" "$FAIL"; [ "$FAIL" -eq 0 ]
