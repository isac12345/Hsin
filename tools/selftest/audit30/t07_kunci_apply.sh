#!/bin/sh
# T07: kunci apply yang baru dibuat proses lain (pid belum sempat ditulis) tidak boleh dianggap basi. (~10 dtk)
D="$(cd "$(dirname "$0")" && pwd)"; . "$D/lib.sh"; buat_sysfs
echo balanced > "$T/st/current_state"; mkdir "$T/st/apply.lock"
HSIN_DRYRUN=1 "$SH" "$C/apply_now.sh" performance monitor >/dev/null 2>&1
chk "tidak menyerobot kunci yang baru dibuat" "$(baca $T/st/current_state)" balanced
selesai
