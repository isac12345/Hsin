#!/bin/sh
# T03: layar mati lalu nyala -> game harus terdeteksi cepat, dan stream event tidak memutar ulang buffer lama.
D="$(cd "$(dirname "$0")" && pwd)"; . "$D/lib.sh"; mkdir -p "$T/st"
{ fungsi "$C/monitor.sh" run_event_supervised_loop; } > "$T/loop.sh"
cat > "$T/run.sh" <<'EOS'
VT=0; STOP_MONITOR=0; STATE_DIR="$T/st"; HUD_FOREGROUND_FILE="$T/st/.hud"
SCREEN_ON_INTERVAL=5; SCREEN_OFF_INTERVAL=60; EVENT_LOOP_SECS_DEFAULT=5; EVENT_IDLE_SECS=5
EVENT_ON_SECS=0; EVENT_VERIFY_AT=999999999; EVENT_FALLBACK_DONE=1; READER_PID=""; LOGCAT_PID=""; MONITOR_LOOP_OVR=""
sleep() { VT=$((VT + ${1%.*})); if [ $VT -gt 900 ]; then exit 3; fi; }
monitor_screen_fast_on() { [ $VT -ge 5 ]; }
get_screen_state() { if [ $VT -ge 5 ]; then echo ON; else echo OFF; fi; }
start_event_stream() { echo $VT > "$T/mulai"; READER_PID=$$; LOGCAT_PID=$$; return 0; }
stop_event_stream() { :; }; ad_release() { :; }; monitor_log() { :; }; prof_lap() { :; }; monitor_epoch_now() { MONITOR_NOW=1; }
monitor_paused() { return 1; }; monitor_rd() { return 1; }; monitor_loop_override() { :; }; get_game_profile_c() { GGP_R=""; }
event_count_get() { EVENT_PARSED=0; }; event_verify_quiet() { return 0; }; run_polling_loop() { :; }
check_gb_grace_period() { :; }; check_fps_floor() { :; }; ad_tick() { :; }
get_foreground_package() { monitor_foreground_package=com.game.a; echo com.game.a; }
handle_foreground_event() { echo "$1" >> "$T/fg"; }
log_game_snapshot() { STOP_MONITOR=1; }
. "$T/loop.sh"
run_event_supervised_loop
EOS
T="$T" "$SH" "$T/run.sh" >/dev/null 2>&1
m=$(baca $T/mulai)
chk "stream mulai <= 10 dtk setelah layar nyala di detik ke-5" "$([ -n "$m" ] && [ "$m" -le 15 ] && echo ya || echo "tidak, detik ke-${m:-?}")" ya
chk "app depan dicek langsung begitu stream jalan" "$(head -n 1 "$T/fg" 2>/dev/null)" com.game.a
# logcat harus mulai dari sekarang (-T), bukan memutar seluruh buffer
{ fungsi "$C/monitor.sh" start_event_stream; } > "$T/start.sh"
cat > "$T/run2.sh" <<'EOS'
STATE_DIR="$T/st"; EVENT_COUNT_FILE="$T/st/.ev"; EVENT_HEALTH_SECS=60
stop_event_stream() { :; }
event_stream_reader() { cat "$EVENT_FIFO" >/dev/null; }
logcat() { echo "$*" > "$T/logcat.args"; command sleep 2; }
. "$T/start.sh"
start_event_stream
wait
EOS
T="$T" "$SH" "$T/run2.sh" >/dev/null 2>&1
chk "logcat memakai -T" "$(grep -c -- '-T' "$T/logcat.args" 2>/dev/null)" 1
selesai
