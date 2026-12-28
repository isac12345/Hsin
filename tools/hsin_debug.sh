#!/system/bin/sh
# Debug HSIN sekali jalan (shell sudah root). Hasil: /sdcard/hsin_debug.txt
G=com.garena.game.mho
C=/data/adb/modules/hsin/common/hsinctl.sh
D=/data/adb/hsin
engine() { ps -A -o PID,STAT,NAME | grep -E "uperf|fas-rs"; }
top_act() { dumpsys activity activities | grep -m1 -E "topResumedActivity|mResumedActivity"; }
s() { echo; echo "== $*"; }
{
  date; s "modul/apk"; grep -E "^version" /data/adb/modules/hsin/module.prop; dumpsys package com.hsin | grep -m2 -E "versionName|lastUpdateTime"
  s "am start MainActivity (harus jadi SlintActivity)"; am start -n com.hsin/.MainActivity >/dev/null 2>&1; sleep 4; top_act
  am force-stop com.hsin </dev/null >/dev/null 2>&1
  s "matikan Suhsin sisa"; sh $C ovd stop; sleep 3; sh $C ovd status | head -2; engine
  s "awal"; engine; sh $C gameopt list $G; sh $C ovd status
  OLD=$(sh $C gameopt list $G | sed -n 's/^OVD=//p')
  sh $C gameopt set $G OVD on
  s "buka game (tunggu 40 dtk)"; am start -n $G/com.epicgames.unreal.SplashActivity 2>&1 | grep -E "Status|Error"; sleep 40
  sh $C ovd status; engine
  s "notifikasi"; dumpsys notification --noredact | grep -i -B2 -A2 suhsin | head -20
  s "tutup game"; am force-stop $G </dev/null >/dev/null 2>&1; echo "rc=$?"
  for t in 10 30 60; do sleep $((t - ${prev:-0})); prev=$t; echo "-- +${t} dtk"; engine; sh $C ovd status | head -3; done
  sh $C gameopt set $G OVD "${OLD:-default}"
  s "opsi MHO akhir"; sh $C gameopt list $G; sh $C gamefx get $G
  s "log"; tail -n 80 $D/hsin.log
  s "crash"; logcat -d -t 400 AndroidRuntime:E HSINICON:W '*:S' | tail -n 30
} > /sdcard/hsin_debug.txt 2>&1
echo "SELESAI: /sdcard/hsin_debug.txt"
