#!/bin/sh
# Golden `hsinctl status` dari fixture (jalankan dari root repo). Keluaran ditulis oleh skrip asli.
# Normalisasi: baris yang bergantung mesin/rilis diganti penanda tetap: ver (versionCode), psi_some10_x100 (/proc/pressure),
# mglru (sysfs kernel). Selain itu tidak ada yang diubah. .status.cache dihapus karena status memakai cache 2 detik.
set -e
D="rust/crates/hsin-core/tests/golden/status"
rm -f "$D/state/.status.cache" "$D/state/.status.cache".*
HSIN_STATE_DIR="$D/state" HSIN_LOG_FILE="$D/state/hsin.log" SYSFS_THERMAL_PREFIX="$D/thermal" SYSFS_POWER_PREFIX="$D/power" \
HSIN_FASRS_MODE_NODE="$D/none" sh module/common/hsinctl.sh status \
  | sed -e 's/^ver=.*/ver=<versionCode>/' -e 's/^psi_some10_x100=.*/psi_some10_x100=<mesin>/' -e 's/^mglru=.*/mglru=<mesin>/' > "$D/status.golden"
rm -f "$D/state/.status.cache" "$D/state/.status.cache".*
echo "ditulis: $D/status.golden ($(wc -l < "$D/status.golden") baris)"
