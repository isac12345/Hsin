#!/bin/sh
# Bandingkan hsin-fpsd Rust dengan versi C di host: --calc dan --rank pada ratusan masukan acak (benih tetap).
# Pakai: sh rust/tools/diff_fpsd.sh   (dari akar repo; perlu gcc dan cargo)
set -u
R="$(cd "$(dirname "$0")/../.." && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/dfpsd.XXXXXX"); trap 'rm -rf "$T"' EXIT
gcc -std=gnu11 -O1 -o "$T/c" "$R/native/hsin-fpsd.c" -ldl || { echo "GAGAL: gcc"; exit 1; }
(cd "$R/rust" && cargo build --release --locked -p hsin-fpsd >/dev/null) || { echo "GAGAL: cargo"; exit 1; }
RS="$R/rust/target/release/hsin-fpsd"
bad=0; n=0
i=1
while [ $i -le 300 ]; do
    awk -v seed=$i 'BEGIN{srand(seed); t=1000000000+int(rand()*5000000000); c=int(rand()*900)+2;
        step=int(rand()*40000000)+1000000; jit=int(rand()*step);
        for(k=0;k<c;k++){ printf "%d\n", t; t+=step+int(rand()*jit);
            if(rand()<0.02) t+=int(rand()*2500000000); if(rand()<0.01) t-=int(rand()*step) }}' > "$T/in.txt"
    a=$("$T/c" --calc < "$T/in.txt"; echo "rc=$?"); b=$("$RS" --calc < "$T/in.txt"; echo "rc=$?")
    n=$((n+1))
    [ "$a" = "$b" ] || { bad=$((bad+1)); echo "BEDA calc seed=$i"; echo " C : $a" | head -3; echo " RS: $b" | head -3; }
    i=$((i+1))
done
i=1
while [ $i -le 200 ]; do
    awk -v seed=$i 'BEGIN{srand(seed+7777); now=20000000000; print "now=" now;
        nl=int(rand()*6)+1;
        for(l=0;l<nl;l++){ nm=(rand()<0.5?"SurfaceView":"")(rand()<0.5?"[BLAST]":"") "L" l "#0";
            c=int(rand()*70); last=now-int(rand()*5000000000); step=int(rand()*60000000)+1000000; s=nm "|";
            for(k=c-1;k>=0;k--) s=s (last-k*step) " "; print s }}' > "$T/rk.txt"
    [ $((i % 3)) = 0 ] && sed -i '/^now=/d' "$T/rk.txt"
    a=$("$T/c" --rank < "$T/rk.txt"); b=$("$RS" --rank < "$T/rk.txt")
    n=$((n+1))
    [ "$a" = "$b" ] || { bad=$((bad+1)); echo "BEDA rank seed=$i: C=[$a] RS=[$b]"; }
    i=$((i+1))
done
echo "dibandingkan $n masukan, beda $bad"
[ "$bad" = 0 ]
