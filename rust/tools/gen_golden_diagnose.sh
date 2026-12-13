#!/bin/sh
# Golden `hsinctl diagnose` dari fixture. Keluaran ditulis oleh skrip asli; satu-satunya normalisasi: baris ver=
# (versionCode modul.prop berubah tiap rilis, bukan bagian format). Jalankan dari root repo.
set -e
D="rust/crates/hsin-core/tests/golden/diagnose"
HSIN_STATE_DIR="$D/state" HSIN_LOG_FILE="$D/state/hsin.log" SYSFS_THERMAL_PREFIX="$D/thermal" SYSFS_POWER_PREFIX="$D/power" \
HSIN_FASRS_MODE_NODE="$D/none" sh module/common/hsinctl.sh diagnose | sed 's/^ver=.*/ver=<versionCode>/' > "$D/diagnose.golden"
echo "ditulis: $D/diagnose.golden ($(wc -l < "$D/diagnose.golden") baris)"
