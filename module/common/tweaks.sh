#!/system/bin/sh
# HSIN - tweaks: fitur global (bukan per game) yang belum ditangani engine.
# Library (di-source), bukan CLI. Pintu CLI ada di hsinctl.sh: "tweak ...".
#
# Kategori (dipakai UI): display, perf, tools.
#   display : refresh, night_light, font_scale, density
#   perf    : turbo, mali, thermal_trip, cpuidle
#   tools   : dac_gain, bypass_charging, led
#
# Scan kemampuan device SEKALI (device_profile.env). Apply hanya membaca hasil scan.
# Per game TIDAK ditangani di sini; opsi per game tetap di gamehooks/gamefx.

TW_STATE="${HSIN_STATE_DIR:-/data/adb/hsin}"
TW_CAPS="$TW_STATE/device_profile.env"
TW_CONF="$TW_STATE/tweaks.conf"
TW_ORIG="$TW_STATE/.tweaks_orig"
TW_LOG="${HSIN_LOG_FILE:-$TW_STATE/hsin.log}"

tw_rd() { [ -r "$1" ] && tr -d '\r\n' < "$1" 2>/dev/null; }
tw_num() { case "$1" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }
tw_wr() { [ -e "$1" ] || return 1; echo "$2" > "$1" 2>/dev/null; }
tw_log() { printf '[%s] [TWEAK] [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || date)" "$1" "$2" >> "$TW_LOG" 2>/dev/null; }

tw_has() {
    [ -f "$TW_CAPS" ] || return 1
    _th=$(sed -n "s/^$1=//p" "$TW_CAPS" 2>/dev/null | tail -n 1)
    [ "$_th" = "1" ]
}

# ---------------------------------------------------------------- scan sekali
tw_caps_scan() {
    mkdir -p "$TW_STATE" 2>/dev/null
    _tmp="$TW_CAPS.tmp.$$"
    {
        echo "# HSIN device capability - di-scan sekali, jangan diedit manual"
        echo "CAPS_VER=3"
        echo "# $(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || date)"
        printf 'SOC=%s\n' "$(getprop ro.board.platform 2>/dev/null)"
        printf 'ANDROID=%s\n' "$(getprop ro.build.version.release 2>/dev/null)"

        if command -v settings >/dev/null 2>&1; then echo "HAS_SETTINGS=1"; else echo "HAS_SETTINGS=0"; fi
        echo "HAS_REFRESH=1"
        _maxhz=60
        command -v dumpsys >/dev/null 2>&1 && _maxhz=$(dumpsys display 2>/dev/null | grep -oE 'fps=[0-9]+' | cut -d= -f2 | sort -n | tail -n 1)
        tw_num "$_maxhz" || _maxhz=60
        printf 'REFRESH_MAX=%s\n' "$_maxhz"

        if command -v tinymix >/dev/null 2>&1 && tinymix -D 0 >/dev/null 2>&1; then echo "HAS_AUDIO_MIXER=1"; else echo "HAS_AUDIO_MIXER=0"; fi
        if [ -w /sys/class/leds/sc27xx:red/brightness ]; then echo "HAS_LED=1"; else echo "HAS_LED=0"; fi
        if [ -w /sys/kernel/turbo/common/turbo_enable ]; then echo "HAS_TURBO=1"; else echo "HAS_TURBO=0"; fi
        if [ -w /sys/module/mali_kbase/parameters/gpu_boost_level2 ]; then echo "HAS_MALI=1"; else echo "HAS_MALI=0"; fi

        _z=/sys/class/thermal/thermal_zone0
        if [ -w "$_z/trip_point_0_temp" ]; then
            echo "HAS_TRIP=1"
            printf 'TRIP0=%s\n' "$(tw_rd "$_z/trip_point_0_temp")"
            printf 'TRIP1=%s\n' "$(tw_rd "$_z/trip_point_1_temp")"
        else
            echo "HAS_TRIP=0"
        fi

        if [ -w /sys/devices/system/cpu/cpu6/cpuidle/state1/disable ]; then echo "HAS_CPUIDLE=1"; else echo "HAS_CPUIDLE=0"; fi
        if settings get global game_bypass_charging >/dev/null 2>&1; then echo "HAS_BYPASS=1"; else echo "HAS_BYPASS=0"; fi

        _sc=""
        for _n in /sys/class/power_supply/*/stop_chg /sys/devices/platform/*/stop_chg; do
            [ -w "$_n" ] && { _sc=$_n; break; }
        done
        if [ -n "$_sc" ]; then
            echo "HAS_STOPCHG=1"
            printf 'STOPCHG_NODE=%s\n' "$_sc"
        else
            echo "HAS_STOPCHG=0"
        fi

        if settings get secure night_display_activated >/dev/null 2>&1; then echo "HAS_NIGHT=1"; else echo "HAS_NIGHT=0"; fi
        if command -v wm >/dev/null 2>&1; then echo "HAS_WM=1"; else echo "HAS_WM=0"; fi

        # v6: memori virtual, read-ahead, batas CPU, thermal, Vulkan
        if [ -w /proc/sys/vm/swappiness ] && [ -w /proc/sys/vm/vfs_cache_pressure ] && [ -w /proc/sys/vm/dirty_ratio ]; then echo "HAS_VM=1"; else echo "HAS_VM=0"; fi
        _ra=0
        for _n in /sys/block/*/queue/read_ahead_kb; do
            case "$_n" in */loop*|*/ram*|*/zram*) continue ;; esac
            [ -w "$_n" ] && { _ra=1; break; }
        done
        echo "HAS_RA=$_ra"
        if [ -w /sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq ]; then echo "HAS_CPUCAP=1"; else echo "HAS_CPUCAP=0"; fi
        _to=0
        for _z in /sys/class/thermal/thermal_zone*; do [ -w "$_z/mode" ] && { _to=1; break; }; done
        echo "HAS_THERMALOFF=$_to"
        _vk=0
        _sdk=$(getprop ro.build.version.sdk 2>/dev/null)
        if tw_num "$_sdk" && [ "$_sdk" -ge 28 ]; then
            if [ -n "$(getprop ro.hardware.vulkan 2>/dev/null)" ] || [ "$(getprop ro.hwui.use_vulkan 2>/dev/null)" = true ] \
               || ls /vendor/lib64/hw/vulkan.*.so /vendor/lib/hw/vulkan.*.so >/dev/null 2>&1; then _vk=1; fi
        fi
        echo "HAS_VULKAN=$_vk"
    } > "$_tmp" 2>/dev/null && mv -f "$_tmp" "$TW_CAPS" 2>/dev/null
    chmod 600 "$TW_CAPS" 2>/dev/null
    tw_log SCAN "device_profile.env diperbarui"
}

tw_caps_ensure() {
    if [ ! -f "$TW_CAPS" ] || ! grep -q '^CAPS_VER=3$' "$TW_CAPS" 2>/dev/null; then
        tw_caps_scan
    fi
}

# ---------------------------------------------------------------- penulis nilai
tw_refresh_set() {
    _hz="$1"; tw_num "$_hz" || return 0
    [ "$_hz" -ge 30 ] && [ "$_hz" -le 240 ] || return 0
    _mx=$(sed -n 's/^REFRESH_MAX=//p' "$TW_CAPS" 2>/dev/null | tail -n 1)
    tw_num "$_mx" && [ "$_hz" -gt "$_mx" ] && _hz="$_mx"
    # Jangan menulis Hz yang tidak ada di panel: turunkan ke nilai panel tertinggi yang tidak melebihi permintaan.
    if command -v gh_refresh_list >/dev/null 2>&1; then
        _rl=$(gh_refresh_list 2>/dev/null | tr '\n' ' ')
        if [ -n "$_rl" ]; then
            case " $_rl " in
                *" $_hz "*) ;;
                *)
                    _pick=""
                    for _x in $_rl; do
                        tw_num "$_x" || continue
                        [ "$_x" -le "$_hz" ] && _pick="$_x"
                    done
                    [ -n "$_pick" ] || _pick=$(printf '%s\n' $_rl | sort -n | head -n 1)
                    [ -n "$_pick" ] && _hz="$_pick"
                    ;;
            esac
        fi
    fi
    settings put system peak_refresh_rate "$_hz" >/dev/null 2>&1
    settings put system min_refresh_rate "$_hz" >/dev/null 2>&1
    settings put system tran_refresh_mode "$_hz" >/dev/null 2>&1
    _sz=$(wm size 2>/dev/null | sed -n 's/.*: //p' | tail -n 1)
    _w=${_sz%x*}; _h=${_sz#*x}
    if tw_num "$_w" && tw_num "$_h"; then
        cmd display set-user-preferred-display-mode "$_w" "$_h" "$_hz" >/dev/null 2>&1
    fi
}

tw_dac_set() {
    _v="$1"; tw_num "$_v" || return 0
    [ "$_v" -ge 0 ] && [ "$_v" -le 127 ] || return 0
    command -v tinymix >/dev/null 2>&1 || return 0
    _id=$(tinymix -D 0 2>/dev/null | awk '/VBC DAC0 DG Set/{print $1; exit}')
    tw_num "$_id" || return 0
    tinymix -D 0 "$_id" "$_v" "$_v" >/dev/null 2>&1
}

tw_trip_set() { # $1=offset derajat (0 atau 10000)
    _off="$1"; tw_num "$_off" || return 0
    _z=/sys/class/thermal/thermal_zone0
    [ -f "$TW_ORIG" ] || {
        printf 'TRIP0=%s\nTRIP1=%s\n' "$(tw_rd "$_z/trip_point_0_temp")" "$(tw_rd "$_z/trip_point_1_temp")" > "$TW_ORIG" 2>/dev/null
    }
    _b0=$(sed -n 's/^TRIP0=//p' "$TW_ORIG" 2>/dev/null)
    _b1=$(sed -n 's/^TRIP1=//p' "$TW_ORIG" 2>/dev/null)
    tw_num "$_b0" || _b0=70000
    tw_num "$_b1" || _b1=85000
    tw_wr "$_z/trip_point_0_temp" "$((_b0 + _off))"
    tw_wr "$_z/trip_point_1_temp" "$((_b1 + _off))"
}

tw_idle_set() { # $1=0/1
    _v="$1"; tw_num "$_v" || return 0
    for _c in 6 7; do
        tw_wr "/sys/devices/system/cpu/cpu$_c/cpuidle/state1/disable" "$_v"
    done
}

# Layanan performa vendor (turbopower, tran_perf, sched) bisa mengembalikan deep idle saat game/layar berganti:
# tulis ulang pilihan user kalau nilainya berubah. Murah: dua pembacaan file.
tw_idle_reassert() {
    [ -f "${HSIN_STATE_DIR:-/data/adb/hsin}/.gh_idle_prev" ] && return 0
    _ci=$(tw_conf_get CPUIDLE); [ -n "$_ci" ] || return 0
    [ "$(tw_rd /sys/devices/system/cpu/cpu6/cpuidle/state1/disable)" = "$_ci" ] || tw_idle_set "$_ci"
}

tw_bypass_set() { settings put global game_bypass_charging "$1" >/dev/null 2>&1; }
tw_night_set() { settings put secure night_display_activated "$1" >/dev/null 2>&1; }
tw_turbo_set() { tw_wr /sys/kernel/turbo/common/turbo_enable "$1"; }
tw_font_set() { settings put system font_scale "$1" >/dev/null 2>&1; }
tw_density_set() { wm density "$1" >/dev/null 2>&1; }

tw_led_set() { # $1=off|red|green|blue
    case "$1" in
        off) for _c in red green blue; do tw_wr "/sys/class/leds/sc27xx:$_c/brightness" 0; done ;;
        red|green|blue)
            for _c in red green blue; do [ "$_c" = "$1" ] || tw_wr "/sys/class/leds/sc27xx:$_c/brightness" 0; done
            _l="/sys/class/leds/sc27xx:$1"
            _mx=$(tw_rd "$_l/max_brightness"); tw_num "$_mx" || _mx=1
            tw_wr "$_l/brightness" "$_mx" ;;
    esac
}

# ---- v6: VM, read-ahead, thermal. Nilai asli disimpan sekali; unset mengembalikannya.
tw_vm_set() { # $1=swappiness|vfs|dirty $2=nilai
    case "$1" in
        swappiness) _vn=/proc/sys/vm/swappiness ;;
        vfs) _vn=/proc/sys/vm/vfs_cache_pressure ;;
        dirty) _vn=/proc/sys/vm/dirty_ratio ;;
        *) return 0 ;;
    esac
    tw_num "$2" || return 0
    [ -w "$_vn" ] || return 0
    tw_keep_orig "vm_$1" "$(tw_rd "$_vn")"
    tw_wr "$_vn" "$2"
}
tw_vm_restore() { # $1=swappiness|vfs|dirty
    case "$1" in
        swappiness) _vn=/proc/sys/vm/swappiness ;;
        vfs) _vn=/proc/sys/vm/vfs_cache_pressure ;;
        dirty) _vn=/proc/sys/vm/dirty_ratio ;;
        *) return 0 ;;
    esac
    _o=$(tw_orig_of "vm_$1")
    tw_num "$_o" && tw_wr "$_vn" "$_o"
    rm -f "$TW_STATE/.tw_orig_vm_$1" 2>/dev/null
}
TW_RA_ORIG="$TW_STATE/.tw_ra_orig"
tw_ra_set() { # $1=KB
    tw_num "$1" || return 0
    [ -f "$TW_RA_ORIG" ] || {
        : > "$TW_RA_ORIG.tmp" 2>/dev/null || return 0
        for _n in /sys/block/*/queue/read_ahead_kb; do
            case "$_n" in */loop*|*/ram*|*/zram*) continue ;; esac
            [ -w "$_n" ] && printf '%s|%s\n' "$_n" "$(tw_rd "$_n")" >> "$TW_RA_ORIG.tmp"
        done
        mv -f "$TW_RA_ORIG.tmp" "$TW_RA_ORIG" 2>/dev/null
    }
    while IFS='|' read -r _n _o; do [ -w "$_n" ] && tw_wr "$_n" "$1"; done < "$TW_RA_ORIG"
}
tw_ra_restore() {
    [ -f "$TW_RA_ORIG" ] || return 0
    while IFS='|' read -r _n _o; do tw_num "$_o" && [ -w "$_n" ] && tw_wr "$_n" "$_o"; done < "$TW_RA_ORIG"
    rm -f "$TW_RA_ORIG" 2>/dev/null
}
# Thermal: zona kernel dimatikan (mode=disabled) dan step-down HSIN ikut mati. Sengaja TIDAK permanen:
# tidak disimpan di tweaks.conf. Zona yang punya trip critical tidak pernah disentuh, dan ada jalan keluar
# berdasarkan suhu (tw_thermal_guard, dipanggil watchdog): baterai 48C atau SoC mendekati critical.
TW_THERM_PREV="$TW_STATE/.tw_thermal_prev"
TW_THERM_DIR="${SYSFS_THERMAL_PREFIX:-/sys/class/thermal}"
TW_POWER_DIR="${SYSFS_POWER_PREFIX:-/sys/class/power_supply}"

tw_zone_critical() {
    for _tc in "$1"/trip_point_*_type; do [ "$(tw_rd "$_tc")" = critical ] && return 0; done
    return 1
}

# 0 = terlalu panas ATAU suhu tidak terbaca sama sekali (tidak aman tanpa thermal)
tw_therm_hot() {
    _hr=0; _hm=0; _hc=0
    _hb=$(tw_rd "$TW_POWER_DIR/battery/temp")          # 0,1 C
    if tw_num "$_hb"; then _hr=1; [ "$_hb" -ge 480 ] && return 0; fi
    for _hz in "$TW_THERM_DIR"/thermal_zone*; do
        case "$(tw_rd "$_hz/type")" in *cpu*|*CPU*|*gpu*|*GPU*|*soc*|*SOC*|*core*|*ape*|*cluster*|*tsens*|*mtktsAP*) ;; *) continue ;; esac
        for _tc in "$_hz"/trip_point_*_type; do
            [ "$(tw_rd "$_tc")" = critical ] || continue
            _hv=$(tw_rd "${_tc%_type}_temp"); tw_num "$_hv" || continue
            [ "$_hv" -ge 60000 ] && { [ "$_hc" -eq 0 ] || [ "$_hv" -lt "$_hc" ]; } && _hc=$_hv
        done
        _hv=$(tw_rd "$_hz/temp"); tw_num "$_hv" || continue
        [ "$_hv" -ge 1000 ] && [ "$_hv" -le 110000 ] || continue
        [ "$_hv" -gt "$_hm" ] && _hm=$_hv
    done
    [ "$_hm" -gt 0 ] && _hr=1
    # batas SoC: critical terendah - 10C, dijepit 80..95C; tanpa trip: 90C
    _hl=90000
    [ "$_hc" -gt 0 ] && _hl=$((_hc - 10000))
    [ "$_hl" -gt 95000 ] && _hl=95000
    [ "$_hl" -lt 80000 ] && _hl=80000
    [ "$_hm" -ge "$_hl" ] && return 0
    [ "$_hr" = 1 ] || return 0
    return 1
}

tw_thermal_guard() {
    [ -f "$TW_THERM_PREV" ] || return 0
    tw_therm_hot || return 0
    tw_log RESTORED "suhu melewati batas: thermal dinyalakan lagi"
    tw_thermal_off 0
}

# Dipanggil saat boot: kernel sudah mulai dengan thermal aktif, buang penanda sesi sebelum reboot.
tw_boot_clean() {
    rm -f "$TW_THERM_PREV" "$TW_THERM_PREV.tmp" 2>/dev/null
    [ -f "$TW_STATE/.tw_guard_set" ] && rm -f "$TW_STATE/THERMAL_GUARD_OFF" "$TW_STATE/.tw_guard_set"
    return 0
}

# Status thermal yang dilihat app (PowerManager.getCurrentThermalStatus, Android 11+). Game sering menurunkan kualitas sendiri
# begitu status naik ke THROTTLING; saat thermal dimatikan, status dilaporkan NONE supaya game tidak ikut menurun.
# Murni override di system_server (hilang sendiri saat reboot); 0 = pasang NONE, 1 = lepas ke nilai asli. Gagal/ tidak ada = dilewati.
tw_therm_status() { # $1=1 pasang override NONE | 0 lepas
    command -v cmd >/dev/null 2>&1 || return 0
    case "$1" in
        1) cmd thermalservice override-status 0 >/dev/null 2>&1 && tw_log APPLIED "status thermal untuk app dilaporkan NONE" ;;
        0) cmd thermalservice reset >/dev/null 2>&1 && tw_log RESTORED "status thermal untuk app dikembalikan" ;;
    esac
    return 0
}

tw_thermal_off() { # $1=0|1
    case "$1" in
        1)
            [ -f "$TW_THERM_PREV" ] && return 0
            if tw_therm_hot; then tw_log SKIPPED "thermal tetap aktif: suhu tinggi atau tidak terbaca"; return 1; fi
            : > "$TW_THERM_PREV.tmp" 2>/dev/null || return 1
            _kr=0; _ok=0; _gagal=0
            for _z in "$TW_THERM_DIR"/thermal_zone*; do
                [ -w "$_z/mode" ] || continue
                if tw_zone_critical "$_z"; then _kr=$((_kr + 1)); continue; fi
                _m=$(tw_rd "$_z/mode"); [ -n "$_m" ] || continue
                echo disabled > "$_z/mode" 2>/dev/null
                if [ "$(tw_rd "$_z/mode")" = disabled ]; then
                    _ok=$((_ok + 1)); printf '%s|%s\n' "$_z" "$_m" >> "$TW_THERM_PREV.tmp"
                else _gagal=$((_gagal + 1)); fi
            done
            if [ "$_ok" -eq 0 ] && [ "$_gagal" -gt 0 ]; then
                rm -f "$TW_THERM_PREV.tmp"; tw_log FAILED "thermal tidak bisa dimatikan: kernel menolak di $_gagal zona"; return 1
            fi
            mv -f "$TW_THERM_PREV.tmp" "$TW_THERM_PREV" 2>/dev/null
            [ -f "$TW_STATE/THERMAL_GUARD_OFF" ] || { : > "$TW_STATE/THERMAL_GUARD_OFF"; : > "$TW_STATE/.tw_guard_set"; }
            tw_therm_status 1
            tw_log APPLIED "thermal dimatikan (zona kernel dan penjaga HSIN; $_kr zona ber-trip critical dibiarkan; dimatikan $_ok, ditolak $_gagal)" ;;
        0)
            [ -f "$TW_THERM_PREV" ] || return 0
            while IFS='|' read -r _z _m; do [ -w "$_z/mode" ] && echo "$_m" > "$_z/mode" 2>/dev/null; done < "$TW_THERM_PREV"
            rm -f "$TW_THERM_PREV"
            [ -f "$TW_STATE/.tw_guard_set" ] && rm -f "$TW_STATE/THERMAL_GUARD_OFF" "$TW_STATE/.tw_guard_set"
            tw_therm_status 0
            tw_log RESTORED "thermal dikembalikan" ;;
    esac
}

tw_conf_get() { sed -n "s/^TW_$1=//p" "$TW_CONF" 2>/dev/null | tail -n 1; }

# ---------------------------------------------------------------- profil
# Nilai default per profil. thermal_trip TIDAK otomatis di Puncak: harus
# diaktifkan user lewat Performance (risiko overheat).
# $2=force: terapkan refresh walau game aktif (dipakai Puncak saat game tidak punya Hz sendiri).
tw_apply_profile() {
    _p="$1"; _force="$2"
    case "$_p" in battery|balanced|performance|peak) ;; *) return 0 ;; esac
    tw_caps_ensure

    case "$_p" in
        battery)     _r=60;  _d=28; _t=0 ;;
        balanced)    _r=90;  _d=28; _t=0 ;;
        performance) _r=60;  _d=32; _t=0 ;;
        peak)        _r=144; _d=36; _t=1 ;;
    esac

    # Baca override tanpa source file (tidak ada variabel bocor / eksekusi shell).
    _v=$(tw_conf_get REFRESH_HZ); [ -n "$_v" ] && _r="$_v"
    _v=$(tw_conf_get DAC_GAIN);  [ -n "$_v" ] && _d="$_v"
    _v=$(tw_conf_get TURBO);     [ -n "$_v" ] && _t="$_v"

    # Refresh per mode; saat game aktif refresh dipegang gamehooks.
    if command -v settings >/dev/null 2>&1 && { [ "$_force" = force ] || [ ! -f "$TW_STATE/.gh_active" ]; }; then tw_refresh_set "$_r"; fi
    tw_has HAS_AUDIO_MIXER && tw_dac_set "$_d"
    tw_has HAS_TURBO && tw_turbo_set "$_t"
    # kbase Mali TIDAK ditulis di sini: satu penulis = engine.sh (profil) dan gameboost (saat game).

    _v=$(tw_conf_get NIGHT);      [ -n "$_v" ] && tw_night_set "$_v"
    _v=$(tw_conf_get FONT_SCALE); [ -n "$_v" ] && tw_font_set "$_v"
    _v=$(tw_conf_get DENSITY);    [ -n "$_v" ] && tw_density_set "$_v"
    _v=$(tw_conf_get LED);        [ -n "$_v" ] && tw_led_set "$_v"
    _v=$(tw_conf_get BYPASS);     [ -n "$_v" ] && tw_bypass_set "$_v"
    _v=$(tw_conf_get CPUIDLE);    [ -n "$_v" ] && tw_idle_set "$_v"
    _v=$(tw_conf_get VM_SWAPPINESS); [ -n "$_v" ] && tw_vm_set swappiness "$_v"
    _v=$(tw_conf_get VM_VFS);        [ -n "$_v" ] && tw_vm_set vfs "$_v"
    _v=$(tw_conf_get VM_DIRTY);      [ -n "$_v" ] && tw_vm_set dirty "$_v"
    _v=$(tw_conf_get RA_KB);         [ -n "$_v" ] && tw_ra_set "$_v"

    # Thermal trip hanya kalau user menyalakannya (default 0), dengan batas aman.
    _tr=$(tw_conf_get TRIP)
    tw_num "$_tr" && [ "$_tr" -gt 0 ] && [ "$_tr" -le 20000 ] && tw_has HAS_TRIP && tw_trip_set "$_tr"

    tw_log APPLIED "profile=$_p refresh=$_r dac=$_d turbo=$_t"
}

# ---------------------------------------------------------------- status
tw_list() {
    tw_caps_ensure
    printf 'display_refresh=%s\n' "$(settings get system peak_refresh_rate 2>/dev/null | tr -d '\r\n')"
    printf 'display_night=%s\n' "$(settings get secure night_display_activated 2>/dev/null | tr -d '\r\n')"
    printf 'display_font_scale=%s\n' "$(settings get system font_scale 2>/dev/null | tr -d '\r\n')"
    printf 'display_density=%s\n' "$(wm density 2>/dev/null | sed -n 's/Override density: //p' | tail -n 1)"
    printf 'perf_turbo=%s\n' "$(tw_rd /sys/kernel/turbo/common/turbo_enable)"
    printf 'perf_mali=%s:%s:%s\n' "$(tw_rd /sys/module/mali_kbase/parameters/gpu_boost_level2)" "$(tw_rd /sys/module/mali_kbase/parameters/gpu_pollingtime)" "$(tw_rd /sys/module/mali_kbase/parameters/gpu_upthreshold)"
    printf 'perf_trip=%s\n' "$(tw_rd /sys/class/thermal/thermal_zone0/trip_point_0_temp)"
    # pilihan user dipertahankan: kalau kernel/ROM mengembalikan nilainya, tulis ulang lalu laporkan nilai sebenarnya
    _ci=$(tw_conf_get CPUIDLE); _cl=$(tw_rd /sys/devices/system/cpu/cpu6/cpuidle/state1/disable)
    if [ -n "$_ci" ] && [ -n "$_cl" ] && [ "$_ci" != "$_cl" ]; then
        tw_idle_set "$_ci"; _cl=$(tw_rd /sys/devices/system/cpu/cpu6/cpuidle/state1/disable)
        tw_log IDLE "dipulihkan ke $_ci, terbaca $_cl"
    fi
    printf 'perf_cpuidle=%s\n' "$_cl"
    printf 'tools_dac=%s\n' "$(tinymix -D 0 2>/dev/null | awk '/VBC DAC0 DG Set/{print $NF; exit}')"
    printf 'tools_bypass=%s\n' "$(settings get global game_bypass_charging 2>/dev/null | tr -d '\r\n')"
    _tl=$(tw_conf_get LED); printf 'tools_led=%s\n' "${_tl:-off}"
    # selisih trip yang dipasang HSIN (0 = tidak dinaikkan). Dipakai app untuk saklar +10 C.
    _t0=$(sed -n 's/^TRIP0=//p' "$TW_ORIG" 2>/dev/null); _tn=$(tw_rd /sys/class/thermal/thermal_zone0/trip_point_0_temp)
    if tw_num "$_t0" && tw_num "$_tn" && [ "$_tn" -gt "$_t0" ]; then printf 'perf_trip_offset=%s\n' "$((_tn - _t0))"; else printf 'perf_trip_offset=0\n'; fi
    # nilai VM/read-ahead hanya dilaporkan bila user mengubahnya (tidak ada baris = otomatis)
    _v=$(tw_conf_get VM_SWAPPINESS); [ -n "$_v" ] && printf 'vm_swappiness=%s\n' "$_v"
    _v=$(tw_conf_get VM_VFS);        [ -n "$_v" ] && printf 'vm_vfs=%s\n' "$_v"
    _v=$(tw_conf_get VM_DIRTY);      [ -n "$_v" ] && printf 'vm_dirty=%s\n' "$_v"
    _v=$(tw_conf_get RA_KB);         [ -n "$_v" ] && printf 'io_readahead=%s\n' "$_v"
    if [ -f "$TW_THERM_PREV" ]; then printf 'thermal_off=1\n'; else printf 'thermal_off=0\n'; fi
    sed -n 's/^\(HAS_[A-Z_]*\)=\(.*\)/\1=\2/p' "$TW_CAPS" 2>/dev/null
}

# Simpan nilai asli sekali (sebelum override pertama) supaya "otomatis" mengembalikan nilai user.
tw_keep_orig() { # $1=nama $2=nilai sekarang
    [ -f "$TW_STATE/.tw_orig_$1" ] || printf '%s\n' "$2" > "$TW_STATE/.tw_orig_$1" 2>/dev/null
}
tw_orig_of() { sed -n '1p' "$TW_STATE/.tw_orig_$1" 2>/dev/null | tr -d '\r\n'; }

tw_set_global() { # $1=KEY $2=VALUE
    _k="$1"; _v="$2"
    case "$_k" in
        display_night) _o=$(settings get secure night_display_activated 2>/dev/null | tr -d '\r\n'); case "$_o" in 0|1) tw_keep_orig night "$_o" ;; esac ;;
        display_font_scale) _o=$(settings get system font_scale 2>/dev/null | tr -d '\r\n'); case "$_o" in ''|null) _o=1.0 ;; esac; tw_keep_orig font "$_o" ;;
    esac
    case "$_v" in *[!A-Za-z0-9._,:-]*) echo "ERROR: nilai tidak valid"; return 1 ;; esac
    [ "$_k" = display_font_scale ] && case "$_v" in ''|.*|*[!0-9.]*|*.*.*) echo "ERROR: font_scale harus angka"; return 1 ;; esac
    # saklar +10 C dari app mengirim 1/0; modul memakai selisih dalam miliderajat
    [ "$_k" = perf_trip ] && [ "$_v" = 1 ] && _v=10000
    case "$_k" in
        display_refresh)
            tw_num "$_v" && [ "$_v" -ge 30 ] && [ "$_v" -le 240 ] || { echo "ERROR: refresh 30-240"; return 1; } ;;
        display_night|tools_bypass|perf_turbo|perf_cpuidle)
            case "$_v" in 0|1) ;; *) echo "ERROR: $_k = 0|1"; return 1 ;; esac ;;
        display_font_scale)
            tw_num "${_v%%.*}" || { echo "ERROR: font_scale angka"; return 1; } ;;
        display_density)
            case "$_v" in reset) ;; ''|*[!0-9]*) echo "ERROR: density = reset|angka"; return 1 ;; esac ;;
        perf_trip)
            tw_num "$_v" && [ "$_v" -ge 0 ] && [ "$_v" -le 20000 ] || { echo "ERROR: trip 0-20000"; return 1; } ;;
        perf_mali)
            # Keputusan #15: satu penulis kbase (engine per profil, gameboost saat game).
            echo "ERROR: perf_mali read-only (performance=1/1/30)"; return 1 ;;
        tools_dac)
            tw_num "$_v" && [ "$_v" -ge 0 ] && [ "$_v" -le 127 ] || { echo "ERROR: dac 0-127"; return 1; } ;;
        tools_led)
            case "$_v" in off|red|green|blue) ;; *) echo "ERROR: led = off|red|green|blue"; return 1 ;; esac ;;
        vm_swappiness)
            tw_has HAS_VM || { echo "ERROR: HP ini tidak mendukung pengaturan VM"; return 1; }
            tw_num "$_v" && [ "$_v" -ge 0 ] && [ "$_v" -le 200 ] || { echo "ERROR: swappiness 0-200"; return 1; } ;;
        vm_vfs)
            tw_has HAS_VM || { echo "ERROR: HP ini tidak mendukung pengaturan VM"; return 1; }
            tw_num "$_v" && [ "$_v" -ge 10 ] && [ "$_v" -le 500 ] || { echo "ERROR: vfs 10-500"; return 1; } ;;
        vm_dirty)
            tw_has HAS_VM || { echo "ERROR: HP ini tidak mendukung pengaturan VM"; return 1; }
            tw_num "$_v" && [ "$_v" -ge 1 ] && [ "$_v" -le 60 ] || { echo "ERROR: dirty 1-60"; return 1; } ;;
        io_readahead)
            tw_has HAS_RA || { echo "ERROR: HP ini tidak mendukung read-ahead"; return 1; }
            tw_num "$_v" && [ "$_v" -ge 64 ] && [ "$_v" -le 8192 ] || { echo "ERROR: read-ahead 64-8192 KB"; return 1; } ;;
        thermal_off)
            tw_has HAS_THERMALOFF || { echo "ERROR: HP ini tidak mendukung mematikan thermal"; return 1; }
            case "$_v" in 0|1) ;; *) echo "ERROR: thermal_off = 0|1"; return 1 ;; esac
            tw_thermal_off "$_v" || { echo "ERROR: suhu terlalu tinggi, thermal tetap aktif"; return 1; }
            echo "OK: $_k=$_v"; return 0 ;;
        *) echo "ERROR: KEY tidak dikenal"; return 1 ;;
    esac

    # nama variabel di tweaks.conf
    case "$_k" in
        display_refresh) _sk=REFRESH_HZ ;;
        display_night) _sk=NIGHT ;;
        display_font_scale) _sk=FONT_SCALE ;;
        display_density) _sk=DENSITY ;;
        perf_turbo) _sk=TURBO ;;
        perf_trip) _sk=TRIP ;;
        perf_cpuidle) _sk=CPUIDLE ;;
        tools_dac) _sk=DAC_GAIN ;;
        tools_bypass) _sk=BYPASS ;;
        tools_led) _sk=LED ;;
        vm_swappiness) _sk=VM_SWAPPINESS ;;
        vm_vfs) _sk=VM_VFS ;;
        vm_dirty) _sk=VM_DIRTY ;;
        io_readahead) _sk=RA_KB ;;
    esac

    touch "$TW_CONF" 2>/dev/null || { echo "ERROR: gagal tulis tweaks.conf"; return 1; }
    grep -v "^TW_${_sk}=" "$TW_CONF" > "$TW_CONF.tmp.$$" 2>/dev/null
    printf 'TW_%s=%s\n' "$_sk" "$_v" >> "$TW_CONF.tmp.$$"
    mv -f "$TW_CONF.tmp.$$" "$TW_CONF" 2>/dev/null || { echo "ERROR: gagal simpan"; return 1; }
    chmod 600 "$TW_CONF" 2>/dev/null

    case "$_k" in
        display_refresh)
            tw_refresh_set "$_v" ;;
        display_night) tw_night_set "$_v" ;;
        display_font_scale) tw_font_set "$_v" ;;
        display_density)
            case "$_v" in reset) wm density reset >/dev/null 2>&1 ;; *) tw_density_set "$_v" ;; esac ;;
        perf_turbo) tw_turbo_set "$_v" ;;
        perf_trip) if [ "$_v" = 0 ]; then tw_trip_restore; else tw_trip_set "$_v"; fi ;;
        perf_cpuidle) tw_idle_set "$_v" ;;
        tools_dac) tw_dac_set "$_v" ;;
        tools_bypass) tw_bypass_set "$_v" ;;
        tools_led) tw_led_set "$_v" ;;
        vm_swappiness) tw_vm_set swappiness "$_v" ;;
        vm_vfs) tw_vm_set vfs "$_v" ;;
        vm_dirty) tw_vm_set dirty "$_v" ;;
        io_readahead) tw_ra_set "$_v" ;;
    esac
    echo "OK: $_k=$_v"
}

# Nilai bawaan untuk tweak yang tidak dipegang profil: dikembalikan langsung saat override dihapus.
tw_default_of() {
    case "$1" in
        NIGHT) _o=$(tw_orig_of night); tw_night_set "${_o:-0}"; rm -f "$TW_STATE/.tw_orig_night" ;;
        FONT_SCALE) _o=$(tw_orig_of font); tw_font_set "${_o:-1.0}"; rm -f "$TW_STATE/.tw_orig_font" ;;
        DENSITY) wm density reset >/dev/null 2>&1 ;;
        LED) tw_led_set off ;;
        BYPASS) tw_bypass_set 0 ;;
        CPUIDLE) tw_idle_set 0 ;;
        TRIP) tw_trip_restore ;;
        VM_SWAPPINESS) tw_vm_restore swappiness ;;
        VM_VFS) tw_vm_restore vfs ;;
        VM_DIRTY) tw_vm_restore dirty ;;
        RA_KB) tw_ra_restore ;;
    esac
}

tw_trip_restore() {
    [ -s "$TW_ORIG" ] || return 0
    _z=$TW_THERM_DIR/thermal_zone0
    _b0=$(sed -n 's/^TRIP0=//p' "$TW_ORIG" 2>/dev/null)
    _b1=$(sed -n 's/^TRIP1=//p' "$TW_ORIG" 2>/dev/null)
    tw_num "$_b0" && tw_wr "$_z/trip_point_0_temp" "$_b0"
    tw_num "$_b1" && tw_wr "$_z/trip_point_1_temp" "$_b1"
}

# Hapus satu override (kembali ke nilai otomatis per profil).
tw_unset() {
    case "$1" in
        display_refresh) _sk=REFRESH_HZ ;; display_night) _sk=NIGHT ;; display_font_scale) _sk=FONT_SCALE ;;
        display_density) _sk=DENSITY ;; perf_turbo) _sk=TURBO ;; perf_mali) _sk=MALI ;; perf_trip) _sk=TRIP ;;
        perf_cpuidle) _sk=CPUIDLE ;; tools_dac) _sk=DAC_GAIN ;; tools_bypass) _sk=BYPASS ;; tools_led) _sk=LED ;;
        vm_swappiness) _sk=VM_SWAPPINESS ;; vm_vfs) _sk=VM_VFS ;; vm_dirty) _sk=VM_DIRTY ;; io_readahead) _sk=RA_KB ;;
        thermal_off) tw_thermal_off 0; echo "OK: thermal_off otomatis"; return 0 ;;
        *) echo "ERROR: KEY tidak dikenal"; return 1 ;;
    esac
    [ -f "$TW_CONF" ] && { grep -v "^TW_${_sk}=" "$TW_CONF" > "$TW_CONF.tmp.$$" 2>/dev/null; mv -f "$TW_CONF.tmp.$$" "$TW_CONF" 2>/dev/null; chmod 600 "$TW_CONF" 2>/dev/null; }
    tw_default_of "$_sk"
    _p=$(sed -n '1p' "$TW_STATE/active_profile" 2>/dev/null | tr -d '[:space:]')
    case "$_p" in battery|balanced|performance|peak) ;; puncak) _p=performance ;; *) _p=balanced ;; esac
    tw_apply_profile "$_p"
    echo "OK: $1 otomatis"
}

tw_reset() {
    tw_thermal_off 0
    for _rk in $(sed -n 's/^TW_\([A-Z_]*\)=.*/\1/p' "$TW_CONF" 2>/dev/null); do
        tw_default_of "$_rk"
    done
    rm -f "$TW_CONF" 2>/dev/null
    # kembalikan trip thermal ke nilai asli kalau pernah dinaikkan
    if [ -s "$TW_ORIG" ]; then
        _z=$TW_THERM_DIR/thermal_zone0
        _b0=$(sed -n 's/^TRIP0=//p' "$TW_ORIG" 2>/dev/null)
        _b1=$(sed -n 's/^TRIP1=//p' "$TW_ORIG" 2>/dev/null)
        tw_num "$_b0" && tw_wr "$_z/trip_point_0_temp" "$_b0"
        tw_num "$_b1" && tw_wr "$_z/trip_point_1_temp" "$_b1"
        rm -f "$TW_ORIG" 2>/dev/null
    fi
    [ "${1:-}" = noapply ] && return 0       # uninstall: jangan tulis nilai profil lagi
    # terapkan lagi profil yang sedang aktif supaya nilai live ikut kembali
    _p=$(sed -n '1p' "$TW_STATE/active_profile" 2>/dev/null | tr -d '[:space:]')
    case "$_p" in battery|balanced|performance|peak) ;; puncak) _p=performance ;; *) _p=balanced ;; esac
    tw_apply_profile "$_p"
    echo "OK: override global dihapus (kembali ke nilai profil $_p)"
}

# ---------------------------------------------------------------- fps gabung
# Satu nilai FPS untuk game: batas FPS (gamefx) + refresh layar (gameopt HZ).
# Nilai bebas 10..240; "off" menghapus keduanya.
tw_game_fps() {
    _pkg="$1"; _fps="$2"
    command -v gh_opt_set >/dev/null 2>&1 || { echo "ERROR: gamehooks tidak tersedia"; return 1; }
    case "$_fps" in
        off|default)
            gh_opt_set "$_pkg" fps off >/dev/null 2>&1
            gh_opt_set "$_pkg" HZ default >/dev/null 2>&1
            echo "OK: $_pkg fps=off"; return 0 ;;
    esac
    tw_num "$_fps" && [ "$_fps" -ge 10 ] && [ "$_fps" -le 240 ] || { echo "ERROR: fps 10-240 atau off"; return 1; }
    # FPS tidak pernah di atas refresh maksimal layar; di bawah 30 Hz refresh tidak dipaksa, ikut sistem.
    _max=$(sed -n 's/^REFRESH_MAX=//p' "$TW_CAPS" 2>/dev/null | tail -n 1)
    tw_num "$_max" && [ "$_fps" -gt "$_max" ] && _fps="$_max"
    gh_opt_set "$_pkg" fps "$_fps" >/dev/null 2>&1
    _hz="$_fps"
    if [ "$_hz" -ge 30 ]; then
        gh_opt_set "$_pkg" HZ "$_hz" >/dev/null 2>&1
    else
        gh_opt_set "$_pkg" HZ default >/dev/null 2>&1
        _hz=off
    fi
    echo "OK: $_pkg fps=$_fps hz=$_hz"
}
