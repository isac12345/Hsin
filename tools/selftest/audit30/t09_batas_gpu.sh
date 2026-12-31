#!/bin/sh
# T09: batas GPU saat main: min_freq harus ikut kembali, dan tulisan yang diabaikan kernel tidak boleh diakui berhasil.
D="$(cd "$(dirname "$0")" && pwd)"; . "$D/lib.sh"
mkdir -p "$T/gpu" "$T/st"
fungsi "$C/gamehooks.sh" _gh_gpu_off _gh_gpu_on > "$T/fn.sh"; . "$T/fn.sh"
_gh_gpu_dir() { printf '%s' "$T/gpu"; }
_gh_log() { :; }
GH_GPU_PREV="$T/st/.gpu_prev"; GH_GPU_CAP="$T/st/.gpu_cap"
echo "384000000 512000000 614400000 768000000" > "$T/gpu/available_frequencies"
echo 614400000 > "$T/gpu/min_freq"; echo 768000000 > "$T/gpu/max_freq"
_gh_gpu_on 30
chk "max diturunkan" "$(baca "$T/gpu/max_freq")" 384000000
chk "min diturunkan supaya tidak di atas max" "$(baca "$T/gpu/min_freq")" 384000000
_gh_gpu_off
chk "max kembali" "$(baca "$T/gpu/max_freq")" 768000000
chk "min kembali" "$(baca "$T/gpu/min_freq")" 614400000
# kernel mengabaikan tulisan (baca balik tidak cocok)
rm -f "$T/gpu/max_freq"; ln -s /dev/null "$T/gpu/max_freq"
if _gh_gpu_on 30; then r=berhasil; else r=gagal; fi
chk "tulisan diabaikan = gagal" "$r" gagal
chk "tidak ada penanda batas" "$([ -f "$GH_GPU_CAP" ] && echo ada || echo tidak)" tidak
selesai
