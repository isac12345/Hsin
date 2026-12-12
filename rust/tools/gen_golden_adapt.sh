#!/bin/sh
# Membuat golden keluaran asli `hsinctl adapt list` dari fixture state (jalankan dari root repo).
# Keluaran ini ditulis OLEH SKRIP SHELL ASLI, bukan dikarang: kalau format hsinctl berubah, golden harus dibuat ulang
# dan tes Rust akan menunjukkan apa yang berubah.
set -e
D="rust/crates/hsin-core/tests/golden/adapt"
HSIN_STATE_DIR="$D/state" sh module/common/hsinctl.sh adapt list > "$D/adapt_list.golden"
echo "ditulis: $D/adapt_list.golden ($(wc -l < "$D/adapt_list.golden") baris)"
