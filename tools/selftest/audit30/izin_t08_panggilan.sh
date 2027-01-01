#!/bin/sh
# T08: dumpsys audio menyimpan riwayat panggilan lama; hanya mode yang SEDANG aktif yang boleh menahan Adapt.
# Belum diperbaiki (menunggu izin user), jadi sengaja GAGAL dan tidak ikut jalankan.sh. Sesudah adapt.sh diubah, ganti nama ke t08_panggilan.sh.
D="$(cd "$(dirname "$0")" && pwd)"; . "$D/lib.sh"
mkdir -p "$T/bin"
printf '#!/bin/sh\ncat "$T_AUDIO"\n' > "$T/bin/dumpsys"; chmod +x "$T/bin/dumpsys"
PATH="$T/bin:$PATH"; T_AUDIO="$T/audio.txt"; export PATH T_AUDIO
fungsi "$C/adapt.sh" ad_in_call > "$T/fn.sh"; . "$T/fn.sh"

cek() { AD_INCALL_AT=""; AD_INCALL_V=""; if ad_in_call; then r=ya; else r=tidak; fi; chk "$1" "$r" "$2"; }
# Potongan format AOSP 14: baris mode aktif, lalu riwayat pemanggilan setMode
audio() {
    cat > "$T_AUDIO" <<EOF
Audio mode: 
- Requested mode = $1
- Actual mode = $1
- Mode owner: 
   None
- Mode owner stack: 
   Empty

Event logs:
setMode(MODE_IN_COMMUNICATION) from package=com.whatsapp pid=4321 selected mode=MODE_IN_COMMUNICATION by pid=4321
setMode(MODE_NORMAL) from package=com.whatsapp pid=4321 selected mode=MODE_NORMAL by pid=0
EOF
}
audio MODE_NORMAL;           cek "riwayat panggilan lama, sekarang normal" tidak
audio MODE_IN_COMMUNICATION; cek "panggilan VoIP aktif" ya
audio MODE_IN_CALL;          cek "telepon aktif" ya
audio MODE_RINGTONE;         cek "dering belum dihitung panggilan" tidak
printf '%s\n' '- Actual mode: MODE_IN_CALL' > "$T_AUDIO";  cek "format titik dua" ya
printf '%s\n' 'mode: MODE_IN_CALL' > "$T_AUDIO";           cek "ROM tanpa baris Actual mode: cara lama" ya
printf '%s\n' 'mode: MODE_NORMAL' > "$T_AUDIO";            cek "ROM tanpa baris Actual mode, normal" tidak
selesai
