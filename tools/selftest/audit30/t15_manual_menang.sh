#!/bin/sh
# T15: resolusi/FPS yang diisi pengguna (menu/CLI) tidak digeser penyetel otomatis mode Hsin.
D="$(cd "$(dirname "$0")" && pwd)"; . "$D/lib.sh"
buat_sysfs
printf '#!/bin/sh\nexit 0\n' > "$T/bin/cmd"; cp "$T/bin/cmd" "$T/bin/am"
printf '#!/bin/sh\necho null\n' > "$T/bin/settings"; chmod +x "$T/bin/cmd" "$T/bin/am" "$T/bin/settings"
PATH="$T/bin:$PATH"
mkdir -p "$T/st/adapt"
export HSIN_STATE_DIR="$T/st" HSIN_CONF_DIR="$T/st" HSIN_LOG_FILE="$T/log" AD_STATE="$T/st" AD_DIR="$T/st/adapt" AD_HSC="$C/hsinctl.sh"
export HSIN_SYS_CPUFREQ="$T/nocpu" HSIN_SYS_DEVFREQ="$T/nodev"
. "$C/gameboost.sh" 2>/dev/null
. "$C/adapt.sh"
T_FPS=""; ad_fps_cur() { printf '%s' "$T_FPS"; }
G=com.x.uji; O="$T/st/game_opts.conf"
nilai() { sed -n "s/^$G:$1=//p" "$O" 2>/dev/null | tail -n 1; }
sesi_berat() { printf 'ses_n_last=300\nn=500\np1_avg=15\njank_pct=52\nstall_max=900\n' > "$AD_DIR/$G.conf"; }
ctl() { "$SH" "$C/hsinctl.sh" "$@" >/dev/null 2>&1; }

echo "== resolusi manual, FPS otomatis"
: > "$O"; ctl gamefx set $G downscale 0.80; T_FPS=60; sesi_berat; ad_auto_tune $G
chk "resolusi pilihan tetap" "$(nilai downscale)" "0.80"
chk "FPS masih disetel otomatis" "$(nilai fps)" "45"

echo "== 100% juga pilihan pengguna"
: > "$O"; ctl gamefx set $G downscale off; T_FPS=""; sesi_berat; ad_auto_tune $G
chk "resolusi 100% tidak diturunkan" "$(nilai downscale)" ""

echo "== dua-duanya manual"
: > "$O"; ctl gameopt set $G downscale 0.90; ctl gamefps set $G 60; T_FPS=60; sesi_berat; ad_auto_tune $G
chk "resolusi tetap" "$(nilai downscale)" "0.90"
chk "FPS tetap" "$(nilai fps)" "60"
chk "data sesi tidak dibuang" "$(sed -n 's/^n=//p' "$AD_DIR/$G.conf")" "500"

echo "== FPS manual saja"
: > "$O"; ctl gamefps set $G 60; T_FPS=60; sesi_berat; ad_auto_tune $G
chk "FPS tetap" "$(nilai fps)" "60"
chk "resolusi masih disetel otomatis" "$(nilai downscale)" "0.95"

echo "== preset yang dipilih pengguna = manual"
: > "$O"; printf 'pre_stabil=0.80,45,performance\n' > "$AD_DIR/$G.conf"; ctl gamepreset set $G stabil
T_FPS=45; sesi_berat; ad_auto_tune $G
chk "resolusi preset tetap" "$(nilai downscale)" "0.80"
chk "FPS preset tetap" "$(nilai fps)" "45"

echo "== auto dinyalakan lagi"
ctl gameauto mode $G on; sesi_berat; ad_auto_tune $G
chk "kembali disetel otomatis" "$(nilai downscale)" "0.75"

echo "== benih game baru"
ad_dev_seed() { return 0; }
printf 'AD_DS_SEED=70\nAD_FPS_SEED=45\n' > "$T/st/device_profile.env"
: > "$O"; ad_seed_game $G
chk "tanpa pilihan: benih dipasang" "$(nilai downscale)" "0.70"
: > "$O"; ctl gamefx set $G downscale off; ad_seed_game $G
chk "sudah pilih 100%: tanpa benih" "$(nilai downscale)" ""
selesai
