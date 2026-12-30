#!/bin/sh
# Cek statis: sintaks semua skrip modul, dan fungsi tidak dipanggil sebelum didefinisikan (kasus thermal_kernel_cap).
D="$(cd "$(dirname "$0")" && pwd)"; . "$D/lib.sh"
bad=""; for f in "$REPO"/module/*.sh "$C"/*.sh; do "$SH" -n "$f" 2>/dev/null || bad="$bad ${f##*/}"; done
chk "sintaks semua skrip" "$bad" ""
def=$(grep -n '^thermal_kernel_cap[a-z_]*() *{' "$C/monitor.sh" | head -n 1 | cut -d: -f1)
call=$(grep -n '^thermal_kernel_cap[a-z_]*[^(]*>/dev/null' "$C/monitor.sh" | head -n 1 | cut -d: -f1)
chk "panggilan thermal_kernel_cap setelah definisinya" "$([ -z "$call" ] || [ "$call" -gt "${def:-0}" ] && echo ya)" ya
selesai
