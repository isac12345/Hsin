#!/bin/sh
# Uji perbaikan audit stutter (1 Des): sumber FPS (hsin-fpsd.c, build host), prearm Game Mode tanpa PRESET,
# sesi game mode Hsin tercatat (.game_t0 + sessions.log): sh test_audit.sh
D="$(cd "$(dirname "$0")" && pwd)"
R="$D/../.."
C="${COMMON_DIR:-$R/module/common}"
T=$(mktemp -d "${TMPDIR:-/tmp}/audit.XXXXXX"); trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
chk() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; else FAIL=$((FAIL+1)); printf '  FAIL %s (dapat=[%s] harap=[%s])\n' "$1" "$2" "$3"; fi; }
has() { case "$2" in *"$3"*) PASS=$((PASS+1)); printf '  ok   %s\n' "$1" ;; *) FAIL=$((FAIL+1)); printf '  FAIL %s (tidak ada [%s] di [%s])\n' "$1" "$3" "$2" ;; esac; }
hasnt() { case "$2" in *"$3"*) FAIL=$((FAIL+1)); printf '  FAIL %s (ada [%s])\n' "$1" "$3" ;; *) PASS=$((PASS+1)); printf '  ok   %s\n' "$1" ;; esac; }

echo "== hsin-fpsd: statistik jendela dan pemilihan layer (build host)"
F="$T/fpsd_host"
if ! command -v gcc >/dev/null 2>&1; then
    # Di HP biasanya tidak ada compiler: bagian ini dilewati, bukan dihitung gagal (CI tetap mengujinya).
    printf '  LEWAT gcc tidak ada\n'
elif gcc -std=gnu11 -Wall -Wextra -O1 -o "$F" "$R/native/hsin-fpsd.c" -ldl 2>"$T/gcc.err"; then
    chk "kompilasi tanpa peringatan" "$(wc -c < "$T/gcc.err" | tr -d ' ')" "0"
    # 60 FPS mulus 10 dtk
    awk 'BEGIN{for(i=0;i<600;i++)printf "%d\n", 1000000000+i*16666667}' > "$T/steady.txt"
    chk "60 FPS mulus: p1 avg stall" "$("$F" --calc < "$T/steady.txt" | sed -n 1p)" "st=59 59 16"
    # 60 FPS lalu layar diam 1.4 dtk lalu lanjut: avg tidak boleh jatuh karena jeda, tetapi stall tetap terlihat
    awk 'BEGIN{t=1000000000;for(i=0;i<300;i++){printf "%d\n",t;t+=16666667} t+=1400000000;for(i=0;i<300;i++){printf "%d\n",t;t+=16666667}}' > "$T/freeze.txt"
    _o=$("$F" --calc < "$T/freeze.txt" | sed -n 1p); _avg=$(echo "$_o" | cut -d' ' -f2); _stall=$(echo "$_o" | cut -d' ' -f3)
    chk "jeda 1.4 dtk: avg tetap 59 (dulu 52)" "$_avg" "59"
    chk "jeda 1.4 dtk: stall tetap tercatat" "$([ "$_stall" -ge 1400 ] && echo ya)" "ya"
    # UI jarang update (layar diam): tidak dilaporkan sebagai game lambat
    awk 'BEGIN{t=1000000000;for(i=0;i<6;i++){printf "%d\n",t;t+=1700000000}}' > "$T/sparse.txt"
    _o=$("$F" --calc < "$T/sparse.txt" | head -n 1); case "$_o" in invalid*) _o=invalid ;; esac
    chk "layar diam: tidak ada statistik FPS palsu" "$_o" "invalid"
    # pemilihan layer: layer game (BLAST) 60 FPS menang atas overlay kecil dan layer mati
    awk -v n=2000000000 'function row(name,start,step,cnt,  i,s){s=name "|";for(i=0;i<cnt;i++)s=s (start+i*step) " ";print s}
        BEGIN{
          print "now=10000000000";
          row("SurfaceView[com.g.a/com.g.a.Main](BLAST)#0",9000000000,16666667,60);
          row("com.g.a/com.g.a.Main#0",5000000000,500000000,2);
          row("Overlay[com.g.a]#0",9500000000,200000000,3);
          row("Background for SurfaceView[com.g.a/com.g.a.Main]#0",9000000000,16666667,60);
        }' > "$T/rank1.txt"
    chk "layer game dipilih, bukan overlay/mati/background" "$("$F" --rank < "$T/rank1.txt")" "SurfaceView[com.g.a/com.g.a.Main](BLAST)#0"
    awk 'function row(name,start,step,cnt,  i,s){s=name "|";for(i=0;i<cnt;i++)s=s (start+i*step) " ";print s}
        BEGIN{ print "now=20000000000"; row("com.g.a/com.g.a.Main#0",1000000000,16666667,60); row("Overlay[com.g.a]#0",2000000000,200000000,5) }' > "$T/rank2.txt"
    chk "semua layer basi: tidak ada yang dipilih" "$("$F" --rank < "$T/rank2.txt")" "none"
else
    printf '  FAIL hsin-fpsd.c gagal dikompilasi: %s\n' "$(head -n 3 "$T/gcc.err" 2>/dev/null)"
    FAIL=$((FAIL+1))
fi

echo "== monitor_fps_stat: berkas idle tidak menghasilkan sampel"
sed -n '/^monitor_fps_stat_core() {/,/^}/p;/^monitor_fps_stat() {/,/^}/p' "$C/monitor.sh" > "$T/fn.sh"; . "$T/fn.sh"
printf 'pkg=com.game.a\nstatus=idle\n' > "$T/idle.out"
chk "status=idle: tidak ada data" "$(monitor_fps_stat "$T/idle.out" com.game.a; echo "rc=$?")" "rc=1"

echo "== gamehooks: prearm tanpa PRESET"
mkdir -p "$T/bin" "$T/st"
cat > "$T/bin/cmd" <<'S'
#!/bin/sh
case "$1" in
 -l) echo "Currently running services:"; echo "  game" ;;
 game)
   echo "cmd $*" >> "$T/calls.log"
   [ "$2" = "list-configs" ] && [ -f "$T/listcfg.txt" ] && cat "$T/listcfg.txt"
   [ "$2" = "set" ] && [ -f "$T/set_fail" ] && exit 1
   exit 0 ;;
esac
S
cat > "$T/bin/pidof" <<'S'
#!/bin/sh
[ -f "$T/running_$1" ] && { echo 4242; exit 0; }
exit 1
S
printf '#!/bin/sh\nexit 0\n' > "$T/bin/getprop"; chmod +x "$T/bin/"*
export T PATH="$T/bin:$PATH" HSIN_STATE_DIR="$T/st" HSIN_LOG_FILE="$T/hsin.log" HSIN_GB_GRACE=0 TMPDIR="$T"
. "$C/gamehooks.sh"
: > "$T/calls.log"; : > "$T/hsin.log"
gh_prearm com.g.a
chk "tanpa opsi: tidak memasang apa pun" "$(grep -c 'game set' "$T/calls.log")" "0"
printf 'com.g.a:fps=60\n' > "$GH_OPTS"
gh_prearm com.g.a
has "fps saja tanpa PRESET: dipasang lebih dulu" "$(cat "$T/calls.log")" "cmd game set --mode 2 --fps 60 com.g.a"
: > "$T/calls.log"; printf 'com.g.a:downscale=0.8\n' > "$GH_OPTS"
gh_prearm com.g.a
has "downscale saja tanpa PRESET: dipasang" "$(cat "$T/calls.log")" "--downscale 0.8 com.g.a"
: > "$T/calls.log"; printf 'com.g.a:gamemode=battery\n' > "$GH_OPTS"
gh_prearm com.g.a
has "gamemode saja: dipasang" "$(cat "$T/calls.log")" "cmd game set --mode 3 com.g.a"
: > "$T/calls.log"; printf 'com.g.a:fps=off\ncom.g.a:downscale=off\n' > "$GH_OPTS"
gh_prearm com.g.a
chk "semua off: tidak dipasang" "$(grep -c 'game set' "$T/calls.log")" "0"
# prearm_all: hanya game yang tidak sedang jalan, termasuk yang tanpa PRESET
: > "$T/calls.log"; printf 'com.g.a:fps=60\ncom.g.b:downscale=0.7\ncom.g.c:fps=off\n' > "$GH_OPTS"; touch "$T/running_com.g.b"
gh_prearm_all
has "prearm_all: game tanpa PRESET dipasang" "$(cat "$T/calls.log")" "com.g.a"
hasnt "prearm_all: game yang sedang jalan dilewati" "$(cat "$T/calls.log")" "com.g.b"
hasnt "prearm_all: opsi off dilewati" "$(cat "$T/calls.log")" "com.g.c"
# _gh_gm_off: override dipertahankan bila masih ada pengaturan, dibuang bila kosong
: > "$T/calls.log"; printf 'com.g.a:fps=60\n' > "$GH_OPTS"; printf 'com.g.a|performance\n' > "$GH_GM_MARK"
_gh_gm_off
chk "game keluar, fps=60: override dipertahankan" "$(grep -c 'game reset' "$T/calls.log")" "0"
has "dan dicatat di log" "$(cat "$T/hsin.log")" "override dipertahankan untuk com.g.a"
: > "$T/calls.log"; printf 'com.g.a:fps=off\n' > "$GH_OPTS"; printf 'com.g.a|performance\n' > "$GH_GM_MARK"
_gh_gm_off
has "game keluar, tanpa pengaturan: override dibuang" "$(cat "$T/calls.log")" "cmd game reset com.g.a"
# gh_rearm_or_unarm
: > "$T/calls.log"; printf 'com.g.a:fps=45\n' > "$GH_OPTS"
gh_rearm_or_unarm com.g.a
has "rearm: pengaturan ada -> dipasang ulang" "$(cat "$T/calls.log")" "--fps 45 com.g.a"
: > "$T/calls.log"; printf 'com.g.a:fps=off\n' > "$GH_OPTS"
gh_rearm_or_unarm com.g.a
has "rearm: pengaturan kosong -> override dibuang" "$(cat "$T/calls.log")" "cmd game reset com.g.a"
# gh_unarm_all menjangkau game tanpa PRESET
: > "$T/calls.log"; printf 'com.g.a:fps=60\ncom.g.b:downscale=0.7\n' > "$GH_OPTS"
gh_unarm_all
chk "unarm_all: dua game dibuang" "$(grep -c 'game reset' "$T/calls.log")" "2"
# lewat hsinctl: mengubah opsi saat game tertutup langsung memasang Game Mode
: > "$T/calls.log"; rm -f "$GH_OPTS" "$T/running_com.g.b"
sh "$C/hsinctl.sh" gameopt set com.g.a fps 60 >/dev/null 2>&1
has "hsinctl gameopt set fps: dipasang saat game tertutup" "$(cat "$T/calls.log")" "--fps 60 com.g.a"
: > "$T/calls.log"; touch "$T/running_com.g.a"
sh "$C/hsinctl.sh" gameopt set com.g.a fps 45 >/dev/null 2>&1
chk "hsinctl gameopt set: game sedang jalan -> tidak dipasang (akan gagal)" "$(grep -c 'game set' "$T/calls.log")" "0"
rm -f "$T/running_com.g.a"

echo "== gamehooks: pasang saat game keluar / sebelum mulai, cek list-configs"
rm -f "$T/set_fail" "$T/listcfg.txt" "$GH_GM_REARM" "$T/running_com.g.a"
printf 'com.g.a:fps=60\ncom.g.a:downscale=0.85\n' > "$GH_OPTS"
# game sedang jalan, override sudah terpasang sebelumnya: list-configs cocok -> tidak mencoba cmd game set
printf 'com.g.a: GameModeConfiguration\n  Mode:2 Scaling:0.85 FPS:60\n' > "$T/listcfg.txt"; touch "$T/running_com.g.a"; : > "$T/calls.log"; : > "$T/hsin.log"; rm -f "$GH_GM_MARK"
_gh_gm_on com.g.a
chk "game jalan + list-configs cocok: tanpa cmd game set" "$(grep -c 'game set' "$T/calls.log")" "0"
has "dicatat terpasang lebih dulu" "$(cat "$T/hsin.log")" "sudah terpasang untuk com.g.a"
chk "tanda game mode dibuat" "$(cut -d'|' -f1 "$GH_GM_MARK")" "com.g.a"
# list-configs tidak cocok (ROM membuang override): coba set; gagal saat game jalan -> antre pasang ulang
printf 'com.g.a: GameModeConfiguration\n  Mode:2 Scaling:1.0 FPS:30\n' > "$T/listcfg.txt"; touch "$T/set_fail"; : > "$T/calls.log"; : > "$T/hsin.log"; rm -f "$GH_GM_MARK" "$GH_GM_REARM"
_gh_gm_on com.g.a
has "tidak cocok: dicoba pasang" "$(cat "$T/calls.log")" "cmd game set"
chk "gagal saat game jalan: diantre" "$(cat "$GH_GM_REARM" 2>/dev/null)" "com.g.a"
has "alasan di log" "$(cat "$T/hsin.log")" "dipasang setelah game keluar"
# gh_tick: game masih jalan -> antrean tetap; sudah mati -> terpasang
rm -f "$T/set_fail"; : > "$T/calls.log"
gh_tick
chk "tick: game masih jalan, belum dipasang" "$(grep -c 'game set' "$T/calls.log")" "0"
chk "antrean tetap" "$(cat "$GH_GM_REARM" 2>/dev/null)" "com.g.a"
rm -f "$T/running_com.g.a"
gh_tick
has "tick: game mati -> cmd game set dipasang" "$(cat "$T/calls.log")" "--downscale 0.85"
has "dan fps 60" "$(cat "$T/calls.log")" "--fps 60"
chk "antrean dibersihkan" "$([ -f "$GH_GM_REARM" ] && echo ada || echo kosong)" "kosong"
# game keluar (gh_stop -> _gh_gm_off): proses sudah mati -> dipasang langsung untuk buka berikutnya
printf 'com.g.a|1\n' > "$GH_GM_MARK"; : > "$T/calls.log"
_gh_gm_off
has "game keluar: override dipasang ulang dengan nilai terbaru" "$(cat "$T/calls.log")" "--fps 60 com.g.a"
chk "game keluar: tidak ada reset" "$(grep -c 'game reset' "$T/calls.log")" "0"
# game keluar tetapi proses masih hidup: ditunda
touch "$T/running_com.g.a"; printf 'com.g.a|1\n' > "$GH_GM_MARK"; : > "$T/calls.log"
_gh_gm_off
chk "proses masih hidup: tidak ada cmd game saat itu" "$(grep -c 'cmd game' "$T/calls.log")" "0"
chk "ditunda lewat antrean" "$(cat "$GH_GM_REARM" 2>/dev/null)" "com.g.a"
rm -f "$T/running_com.g.a" "$GH_GM_REARM" "$T/listcfg.txt"
# list-configs: fps tidak dikenali di keluaran ROM -> hanya downscale yang dicek
printf 'Mode:2 Scaling:0.85\n' > "$T/listcfg.txt"
_gh_gm_listed com.g.a 0.85 60; chk "ROM tanpa kata fps: cocok bila downscale cocok" "$?" "0"
_gh_gm_listed com.g.a 0.7 60; chk "downscale beda: tidak cocok" "$?" "1"
printf 'Mode:2 Scaling:0.85 FPS:30\n' > "$T/listcfg.txt"
_gh_gm_listed com.g.a 0.85 60; chk "fps beda: tidak cocok" "$?" "1"
rm -f "$T/listcfg.txt"; _gh_gm_listed com.g.a 0.85 60; chk "keluaran kosong: tidak cocok" "$?" "1"
# ROM membuang nol di ujung: Scaling:0.7 untuk 0.70 (MHGU), Scaling:1 untuk 1.00
printf 'Mode:2 Scaling:0.7 Fps:60\n' > "$T/listcfg.txt"
_gh_gm_listed com.g.a 0.70 60; chk "Scaling:0.7 cocok dengan 0.70" "$?" "0"
_gh_gm_listed com.g.a 0.7 60;  chk "Scaling:0.7 cocok dengan 0.7" "$?" "0"
_gh_gm_listed com.g.a 0.75 60; chk "Scaling:0.7 tidak cocok dengan 0.75" "$?" "1"
printf 'Mode:2 Scaling:0.70 Fps:60\n' > "$T/listcfg.txt"
_gh_gm_listed com.g.a 0.7 60;  chk "Scaling:0.70 cocok dengan 0.7" "$?" "0"
printf 'Mode:2 Scaling:1 Fps:60\n' > "$T/listcfg.txt"
_gh_gm_listed com.g.a 1.00 60; chk "Scaling:1 cocok dengan 1.00" "$?" "0"
printf 'Mode:2 Scaling:0.85 Fps:60\n' > "$T/listcfg.txt"
_gh_gm_listed com.g.a 0.8 60;  chk "0.85 tidak cocok dengan 0.8" "$?" "1"
rm -f "$T/listcfg.txt"
rm -f "$GH_OPTS"

echo "== gameboost: latency_sensitive 1 saat game, balik 0"
export DEV_CPUCTL_PREFIX="$T/cpuctl" HSIN_LOG_FILE="$T/hsin.log"
. "$C/gameboost.sh" 2>/dev/null
GB_LATSENS_PREV="$T/st/.latsens_prev"; HSIN_STATE_DIR="$T/st"
LN="$T/cpuctl/top-app/cpu.uclamp.latency_sensitive"
rd1() { tr -d '[:space:]' < "$1"; }
mkdir -p "$T/cpuctl/top-app"; printf '0\n' > "$LN"
gb_latsens_on; chk "game mulai: latency_sensitive 1" "$(rd1 "$LN")" "1"
chk "nilai asli disimpan" "$(rd1 "$GB_LATSENS_PREV")" "0"
gb_latsens_on; chk "dua kali on: tetap 1, asli tidak tertimpa" "$(rd1 "$GB_LATSENS_PREV")" "0"
gb_latsens_off; chk "game selesai: kembali 0" "$(rd1 "$LN")" "0"
chk "berkas simpanan dibuang" "$([ -f "$GB_LATSENS_PREV" ] && echo ada || echo kosong)" "kosong"
gb_latsens_off; chk "off tanpa simpanan: tidak ada efek" "$(rd1 "$LN")" "0"
printf '1\n' > "$LN"; gb_latsens_on; gb_latsens_off
chk "sudah 1 dari pihak lain: tidak disentuh dan tidak di-nol-kan" "$(rd1 "$LN")" "1"
printf '0\n' > "$LN"; gb_latsens_on; printf '0\n' > "$LN"; gb_latsens_off
chk "diubah pihak lain saat game: tidak ditimpa" "$(rd1 "$LN")" "0"
rm -f "$LN"; gb_latsens_on; chk "tanpa node: tanpa efek dan tanpa berkas" "$([ -f "$GB_LATSENS_PREV" ] && echo ada || echo kosong)" "kosong"
# lewat siklus game (gh_start / gh_stop), sakelar LATENCY_SENS=off
printf '0\n' > "$LN"; rm -f "$GH_OPTS" "$GH_GM_MARK" "$GH_GM_REARM"
gh_start com.g.a >/dev/null 2>&1; chk "gh_start: nyala" "$(rd1 "$LN")" "1"
gh_stop >/dev/null 2>&1; chk "gh_stop: mati" "$(rd1 "$LN")" "0"
printf 'LATENCY_SENS=off\n' > "$GH_CONF"
gh_start com.g.a >/dev/null 2>&1; chk "sakelar off: tidak ada efek" "$(rd1 "$LN")" "0"
gh_stop >/dev/null 2>&1; rm -f "$GH_CONF"

echo "== taskset pin thread render: default mati, hanya bila thread jelas"
cat > "$T/bin/taskset" <<'S'
#!/bin/sh
echo "taskset $*" >> "$T/pin.log"
[ -f "$T/taskset_fail" ] && exit 1
exit 0
S
chmod +x "$T/bin/taskset"
export HSIN_PROC="$T/proc" SYSFS_CPU_PREFIX="$T/cpu"
mkthr() { mkdir -p "$T/proc/4242/task/$1"; printf '%s\n' "$2" > "$T/proc/4242/task/$1/comm"; }
rm -rf "$T/proc" "$T/cpu"
for i in 0 1 2 3 4 5; do mkdir -p "$T/cpu/cpu$i/cpufreq"; echo 1612000 > "$T/cpu/cpu$i/cpufreq/cpuinfo_max_freq"; done
for i in 6 7; do mkdir -p "$T/cpu/cpu$i/cpufreq"; echo 2000000 > "$T/cpu/cpu$i/cpufreq/cpuinfo_max_freq"; done
mkthr 4242 main; mkthr 4250 RenderThread; mkthr 4251 Binder:1
touch "$T/running_com.g.a"; rm -f "$GH_PIN" "$GH_CONF"; : > "$T/pin.log"
_gh_pin_render com.g.a
chk "default mati: taskset tidak dipanggil" "$(wc -l < "$T/pin.log" | tr -d ' ')" "0"
printf 'PIN_RENDER=on\n' > "$GH_CONF"; : > "$T/hsin.log"
_gh_pin_render com.g.a
has "satu RenderThread jelas: dipin ke core besar (mask 0xc0)" "$(cat "$T/pin.log")" "taskset -p c0 4250"
chk "tanda pin ditulis" "$(cat "$GH_PIN")" "4242 4250"
: > "$T/pin.log"; _gh_pin_render com.g.a
chk "sudah dipin: tidak diulang" "$(wc -l < "$T/pin.log" | tr -d ' ')" "0"
rm -f "$GH_PIN"; mkthr 4260 RenderThread; : > "$T/pin.log"; : > "$T/hsin.log"
_gh_pin_render com.g.a
chk "dua RenderThread: dilewati" "$(wc -l < "$T/pin.log" | tr -d ' ')" "0"
has "alasan: thread tidak jelas" "$(cat "$T/hsin.log")" "thread tidak jelas"
rm -rf "$T/proc/4242/task/4260"; mkthr 4270 UnityGfxDevice; : > "$T/pin.log"
_gh_pin_render com.g.a
has "satu thread mesin game didahulukan dari RenderThread HWUI" "$(cat "$T/pin.log")" "taskset -p c0 4270"
rm -f "$GH_PIN"; rm -rf "$T/proc/4242/task/4270" "$T/proc/4242/task/4250"; : > "$T/pin.log"
_gh_pin_render com.g.a
chk "tanpa thread render: dilewati" "$(wc -l < "$T/pin.log" | tr -d ' ')" "0"
mkthr 4250 RenderThread; rm -f "$GH_PIN"
for i in 6 7; do echo 1612000 > "$T/cpu/cpu$i/cpufreq/cpuinfo_max_freq"; done; : > "$T/pin.log"; : > "$T/hsin.log"
_gh_pin_render com.g.a
chk "semua core sama cepat: dilewati" "$(wc -l < "$T/pin.log" | tr -d ' ')" "0"
for i in 6 7; do echo 2000000 > "$T/cpu/cpu$i/cpufreq/cpuinfo_max_freq"; done
touch "$T/taskset_fail"; : > "$T/hsin.log"; _gh_pin_render com.g.a
has "taskset gagal dicatat, tanpa tanda" "$(cat "$T/hsin.log")" "taskset gagal"
chk "gagal: tanpa berkas pin" "$([ -f "$GH_PIN" ] && echo ada || echo kosong)" "kosong"
rm -f "$T/taskset_fail"; rm -f "$GH_PIN" "$GH_CONF" "$T/running_com.g.a"; unset HSIN_PROC SYSFS_CPU_PREFIX

echo "== sesi game mode Hsin tercatat (autoctl ses_tick/ses_end)"
sed -n '/^prof_rank() {/p;/^ses_tick() {/,/^}/p;/^ses_end() {/,/^}/p' "$C/autoctl.sh" > "$T/ses.sh"
STATE_DIR="$T/st"; SYS_POWER="$T/power"; SES_FILE="$T/sessions.log"; SES_MIN_SECS=0
mkdir -p "$T/power/battery"; printf '80\n' > "$T/power/battery/capacity"
rdf() { cat "$1" 2>/dev/null; }
batt_temp_mc() { echo 38000; }
alog() { :; }
SES_PKG=""; SES_T0=0; SES_PEAK=0; SES_B0=0; SES_EPOCH=0; SES_PROF=""; SES_OVD=0; SES_HSIN=0
. "$T/ses.sh"
printf 'battery\n' > "$STATE_DIR/current_state"
printf 'com.g.a:adapt\ncom.g.p:performance\n' > "$STATE_DIR/game_profile_map.conf"
printf '100 com.g.a\n' > "$STATE_DIR/.game_t0"
ses_tick; rm -f "$STATE_DIR/.game_t0"; ses_tick
chk "sesi game Hsin: profil adapt" "$(tail -n 1 "$SES_FILE" | cut -d'|' -f2,7)" "com.g.a|adapt"
printf '100 com.g.p\n' > "$STATE_DIR/.game_t0"
ses_tick; rm -f "$STATE_DIR/.game_t0"; ses_tick
chk "sesi game performance: tetap performance" "$(tail -n 1 "$SES_FILE" | cut -d'|' -f2,7)" "com.g.p|performance"

echo "== monitor.sh: .game_t0 untuk semua game, GameBoost tetap performance saja (cek struktur)"
_h=$(sed -n '/^handle_foreground_event() {/,/^}/p' "$C/monitor.sh")
has ".game_t0 ditulis untuk game apa pun" "$_h" 'if [ "$is_game_any" -eq 1 ] && [ "$_t0pkg" != "$handle_pkg" ]'
has ".game_t0 hanya dibuang untuk non-game" "$_h" 'if [ "$is_game_any" -eq 0 ]'
has "rescue GameBoost hanya performance" "$(sed -n '/^check_fps_floor() {/,/^}/p' "$C/monitor.sh")" 'GAME_IS_PERF'

echo
echo "HASIL: $PASS lolos, $FAIL gagal"
[ "$FAIL" -eq 0 ]
