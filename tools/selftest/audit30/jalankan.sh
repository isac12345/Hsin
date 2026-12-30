#!/bin/sh
# Jalankan semua tes audit (izin_*.sh tidak ikut; jalankan sendiri kalau user sudah setuju).
D="$(cd "$(dirname "$0")" && pwd)"; rc=0
for t in "$D"/statis.sh "$D"/t[0-9]*.sh; do
    echo "== ${t##*/}"; sh "$t" || rc=1
done
[ $rc = 0 ] && echo "SEMUA LULUS" || echo "ADA YANG GAGAL"
exit $rc
