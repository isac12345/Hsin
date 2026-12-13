#!/bin/sh
# Golden fungsi matematika murni Adapt: setiap baris dihasilkan OLEH adapt.sh ASLI (di-source), bukan dikarang.
# Format: fungsi|masukan...|keluaran   (jalankan dari akar repo dengan dash)
set -e
OUT="rust/crates/hsin-core/tests/golden/adaptmath/adaptmath.golden"
T=$(mktemp -d "${TMPDIR:-/tmp}/gam.XXXXXX"); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/state" "$T/fd"
export HSIN_CONF_DIR="$T/state" HSIN_LOG_FILE="$T/log" AD_DIR="$T/state/adapt" AD_STATE="$T/state" AD_MIGRATE=0
export HSIN_SYS_CPUFREQ="$T/nocpu" HSIN_SYS_DEVFREQ="$T/nodev"
. module/common/gameboost.sh 2>/dev/null || true
. module/common/adapt.sh
ad_log() { :; }
: > "$OUT"
o() { printf '%s\n' "$1" >> "$OUT"; }

for b in -1 0 1 2 3 4 x ''; do o "own_pct|$b|$(ad_own_pct "$b")"; done

# own_floor: daftar frekuensi (koma = spasi), batas hi/lo ('-' = berkas tidak ada)
for pct in 0 25 50 70 90 100; do
  for fl in "500000,800000,1200000,1600000,2000000" "2000000,500000,1600000" "100,200,300" "abc,1000000,,2000000" "" "1500000" "600000,xx,1800000"; do
    for hi in - 1600000 2000000 abc; do
      for lo in - 700000 1000000 zz; do
        rm -f "$T/fd/"*
        printf '%s\n' "$fl" | tr ',' ' ' > "$T/fd/scaling_available_frequencies"
        [ "$hi" = - ] || printf '%s\n' "$hi" > "$T/fd/cpuinfo_max_freq"
        [ "$lo" = - ] || printf '%s\n' "$lo" > "$T/fd/cpuinfo_min_freq"
        r=$(ad_own_floor "$pct" "$T/fd" 2>/dev/null) && rc=ok || rc=gagal
        o "own_floor|$pct|$fl|$hi|$lo|$rc|$r"
      done
    done
  done
done

# fps_pick dan fps_step bergantung pada REFRESH_MAX di device_profile.env
for mx in - 30 60 90 120 144 240 abc; do
  rm -f "$T/state/device_profile.env"
  [ "$mx" = - ] || printf 'REFRESH_MAX=%s\n' "$mx" > "$T/state/device_profile.env"
  for p1 in 0 10 27 28 30 54 55 56 60 82 83 84 90 110 111 120 132 133 144 200; do
    o "fps_pick|$mx|$p1|$(ad_fps_pick 60 "$p1")"
  done
  for d in up down; do
    for f in 0 20 29 30 31 44 45 46 59 60 61 89 90 91 119 120 121 150; do
      o "fps_step|$mx|$d|$f|$(ad_fps_step "$d" "$f")"
    done
  done
done

for s in '' off default 1 1.0 1.00 0.5 0.55 0.7 0.70 0.05 0.100 abc 0.5x 2; do o "ds_pct|$s|$(ad_ds_pct "$s")"; done
for p in 10 25 50 55 70 99 100 120; do o "ds_fmt|$p|$(ad_ds_fmt "$p")"; done

for wn in 0 1 3 4 5 20; do for wj in 0 1 2 3 5 20; do for pj in -1 0 50 100 300 900; do
  AD_WN=$wn; AD_WJ=$wj; AD_PREV_JR=$pj
  o "raise_helped|$wn|$wj|$pj|$(ad_wj_r)|$(ad_raise_helped)"
done; done; done

ad_cget() { case "$2" in load_n) printf '%s' "$T_N" ;; load_sum) printf '%s' "$T_S" ;; load_max) printf '%s' "$T_M" ;; esac; }
for n in '' 0 2 3 4 10 101; do for s in '' 0 60 200 900 5000; do for m in '' 0 10 80 200; do
  T_N=$n; T_S=$s; T_M=$m; AD_PKG=x
  o "load_limit|$n|$s|$m|$(ad_load_limit)"
done; done; done

for g in 0 1; do for prof in performance balanced adapt ''; do
  printf '%s\n' "$prof" > "$T/state/active_profile"
  AD_IS_GAME=$g
  o "tier_beban|$g|$prof|$(ad_tier_beban)"
done; done

for g in 0 1; do for ng in 0 1 2; do for bad in 0 1 2 3; do for ch in 0 1; do
  AD_IS_GAME=$g; AD_NONGAME_MAX=$ng; AD_BAD_LVL=$bad
  if [ $ch = 1 ]; then ad_charging() { return 0; }; else ad_charging() { return 1; }; fi
  o "max_beban|$g|$ng|$bad|$ch|$(ad_max_beban)"
done; done; done; done
echo "ditulis: $OUT ($(wc -l < "$OUT") baris)"
