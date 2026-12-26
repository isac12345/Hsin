#!/bin/sh
# Suara diacak: tiap kejadian punya beberapa klip, semua ada di aset: sh test_voice.sh
D="$(cd "$(dirname "$0")" && pwd)"; R="$D/../.."
K="$R/app/src/main/java/com/hsin/SoundFx.kt"; A="$R/app/src/main/assets/voice"
PASS=0; FAIL=0
chk() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; else FAIL=$((FAIL+1)); printf '  FAIL %s (dapat=[%s] harap=[%s])\n' "$1" "$2" "$3"; fi; }
blok=$(awk '/val voiceMap = mapOf\(/{f=1;next} f && /^    \)/{exit} f' "$K")
keys=$(printf '%s\n' "$blok" | grep -c '"i_[a-z_]*" to listOf(')
chk "14 kejadian punya daftar klip" "$keys" 14
chk "tidak ada kejadian berklip tunggal kecuali rekam-berhenti" "$(printf '%s\n' "$blok" | grep 'listOf("[A-Za-z0-9_]*")' | grep -vc '"i_rec_off"')" 0
hilang=""
for n in $(printf '%s\n' "$blok" | grep -o '"[A-Z][A-Za-z0-9_]*"' | tr -d '"'); do [ -s "$A/$n.ogg" ] || hilang="$hilang $n"; done
chk "semua klip ada di aset" "$hilang" ""
besar=$(find "$A" -name '*.ogg' -size +120k | wc -l | tr -d ' ')
chk "hanya klip pendek yang dibawa" "$besar" 0
chk "tidak mengulang klip barusan" "$(grep -c 'filter { it != last' "$K")" 1
printf '\nPASS=%s FAIL=%s\n' "$PASS" "$FAIL"; [ "$FAIL" -eq 0 ]
