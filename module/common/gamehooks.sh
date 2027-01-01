#!/system/bin/sh
# HSIN - gamehooks: ekstra yang jalan selama game terdaftar di foreground.
# File ini LIBRARY (di-source oleh monitor.sh dan hsinctl.sh), bukan CLI.
#
#   gh_foreground <pkg> <profil_peta>  tiap pindah foreground; profil_peta kosong = bukan game
#   gh_tick                            tiap siklus monitor: grace keluar game, prioritas ulang, bersih-bersih
#   gh_start <pkg> | gh_stop           dipanggil gh_foreground / gh_tick
#   gh_recover                         pulihkan semua state (boot, uninstall, monitor restart)
#   gh_launch <pkg>                    pasang render per game lalu buka game
#   gh_render_get|gh_render_set|gh_render_list   render per game (file game_render.conf)
#
# Isi yang dikerjakan:
#   1. Prioritas proses game (nice, ionice, oom_score_adj)  : default AKTIF, matikan dengan flag GAME_PRIO_OFF
#   2. DND otomatis                                         : default MATI, aktifkan dengan flag GAME_DND_ON
#   3. Refresh rate saat game                               : conf GAME_REFRESH_HZ (off | angka Hz), default off
#                                                              (SF backdoor + settings; GAME_REFRESH_SF_IDX=<n> memaksa indeks SF)
#   4. Render per game (hanya lewat tombol Luncurkan)       : file game_render.conf "package:backend"
#   5. Opsi per game (prioritas/DND/mode ringan)            : file game_opts.conf "package:KEY=nilai"
#        PRIO=on|off, DND=on|off (kosong = ikut global), LITE=1 (matikan semua ekstra untuk game ini),
#        HZ=off|<Hz> (refresh rate khusus game; kosong = ikut GAME_REFRESH_HZ global),
#        OVD=on (Suhsin otomatis tiap game ini dibuka, lihat overdrive.sh)
#
# Semua perubahan disimpan nilai aslinya dan dikembalikan saat keluar game (setelah grace).

GH_STATE="${HSIN_STATE_DIR:-/data/adb/hsin}"
GH_MARK="$GH_STATE/.gh_active"
GH_PEND="$GH_STATE/.gh_pending"
GH_DND_PREV="$GH_STATE/.gh_dnd_prev"
GH_REF_PREV="$GH_STATE/.gh_refresh_prev"
GH_SF_MARK="$GH_STATE/.gh_sf_set"
GH_REND_PREV="$GH_STATE/.gh_render_prev"
GH_PRIO_T="$GH_STATE/.gh_prio_t"
GH_RENDER_MAP="$GH_STATE/game_render.conf"
GH_OPTS="$GH_STATE/game_opts.conf"
GH_CPU_PREV="$GH_STATE/.gh_cpucap_prev"
GH_CPU_CAP="$GH_STATE/.cpu_cap"
GH_GPU_PREV="$GH_STATE/.gh_gpucap_prev"
GH_GPU_CAP="$GH_STATE/.gpu_cap"
GH_MIT="$GH_STATE/device_mitigation.conf"
GH_GM_MARK="$GH_STATE/.gh_gm_pkg"
GH_PIN="$GH_STATE/.gh_pin"                    # "pid tid" thread render yang sudah dipin (hilang sendiri bersama game)
GH_GM_REARM="$GH_STATE/.gh_gm_rearm"   # game yang overridenya harus dipasang ulang begitu prosesnya mati
GH_ANGLE_PREV="$GH_STATE/.gh_angle_prev"
GH_PRELOAD_T="$GH_STATE/.gh_preload_t"
GH_CONF="$GH_STATE/app.conf"
GH_SCR_PREV="$GH_STATE/.gh_screen_prev"        # pkg|persen|size override|density override|waktu
GH_GRACE="${HSIN_GB_GRACE:-1}"
GH_PRIO_EVERY=45
GH_RENDER_TIMEOUT=90

_gh_now() {
    if command -v monitor_epoch_now >/dev/null 2>&1; then monitor_epoch_now; printf '%s\n' "$MONITOR_NOW"
    else date +%s 2>/dev/null; fi
}

_gh_log() {
    printf '[%s] [GAMEHOOK] [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)" "$1" "$2" \
        >> "${HSIN_LOG_FILE:-$GH_STATE/hsin.log}" 2>/dev/null
}

_gh_num() { case "$1" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }

_gh_conf() {
    _ghc_v=""
    [ -f "$GH_CONF" ] && _ghc_v=$(sed -n "s/^$1=//p" "$GH_CONF" 2>/dev/null | tail -n 1)
    [ -n "$_ghc_v" ] && printf '%s' "$_ghc_v" || printf '%s' "$2"
}

# ---------------------------------------------------------------- 0. mitigasi per perangkat
# device_mitigation.conf: satu aturan per baris, "<pola> <fitur>", pola = glob (huruf besar/kecil sama)
# yang dicocokkan ke model/device/board/hardware perangkat. Fitur: prio dnd refresh gamemode
# downscale angle render, atau "all". Contoh:  m5* refresh   |   *t606* angle   |   rmx3* all
# Fitur juga bisa dimatikan sementara lewat file FEAT_<fitur>_OFF di folder state.
_gh_device_ids() {
    if [ -z "$_GH_IDS" ]; then
        _GH_IDS=$(for _ghp in ro.product.model ro.product.device ro.product.name ro.board.platform \
            ro.hardware ro.soc.model ro.product.board; do
            _ghv=$(getprop "$_ghp" 2>/dev/null | tr 'A-Z' 'a-z')
            [ -n "$_ghv" ] && printf '%s\n' "$_ghv"
        done)
    fi
    printf '%s\n' "$_GH_IDS"
}

# return 0 = fitur $1 DILARANG oleh aturan mitigasi
# Hasil per fitur disimpan 300 dtk (dulu tiap panggilan = printf+tr+pipa, belasan proses; dipanggil
# tiap tick lewat memfx). Tanpa jam monitor (hsinctl, tes) tidak ada cache.
gh_mit_hit() {
    [ -f "$GH_MIT" ] || return 1
    if command -v monitor_epoch_now >/dev/null 2>&1; then
        monitor_epoch_now
        eval "_ghm_ct=\${_GHMC_T_$1:-0}; _ghm_cv=\${_GHMC_V_$1:-}"
        if [ -n "$MONITOR_NOW" ] && [ -n "$_ghm_cv" ] && [ $((MONITOR_NOW - _ghm_ct)) -lt 300 ] 2>/dev/null; then
            [ "$_ghm_cv" = 1 ]; return $?
        fi
        _gh_mit_scan "$1"; _ghm_r=$?
        eval "_GHMC_T_$1=\${MONITOR_NOW:-0}; _GHMC_V_$1=\$((_ghm_r == 0))"
        return $_ghm_r
    fi
    _gh_mit_scan "$1"
}
_gh_mit_scan() {
    while read -r _ghm_pat _ghm_ft _ghm_rest; do
        case "$_ghm_pat" in ''|'#'*) continue ;; esac
        case "$_ghm_ft" in "$1"|all) ;; *) continue ;; esac
        _ghm_pat=$(printf '%s' "$_ghm_pat" | tr 'A-Z' 'a-z')
        _gh_device_ids | while read -r _ghm_id; do
            case "$_ghm_id" in $_ghm_pat) exit 7 ;; esac
        done
        [ $? -eq 7 ] && return 0
    done < "$GH_MIT"
    return 1
}

# return 0 = fitur $1 BOLEH jalan
gh_feat_ok() {
    [ -f "$GH_STATE/FEAT_$1_OFF" ] && return 1
    gh_mit_hit "$1" && return 1
    return 0
}

gh_mit_list() { [ -f "$GH_MIT" ] && grep -v '^[[:space:]]*#' "$GH_MIT" | grep -v '^[[:space:]]*$'; return 0; }

gh_mit_add() {
    case "$1" in ''|*[!A-Za-z0-9._*?-]*) echo "ERROR: pola tidak valid (huruf, angka, . _ - * ?)"; return 1 ;; esac
    case "$2" in prio|dnd|refresh|gamemode|downscale|angle|render|preload|mglru|memclean|trim|all) ;;
        *) echo "ERROR: fitur harus salah satu: prio dnd refresh gamemode downscale angle render preload mglru memclean trim all"; return 1 ;; esac
    touch "$GH_MIT" 2>/dev/null
    # -F: pola berisi * dan ? harus dibaca apa adanya, bukan sebagai regex
    grep -Fqx "$1 $2" "$GH_MIT" 2>/dev/null || printf '%s %s\n' "$1" "$2" >> "$GH_MIT"
    echo "OK: $1 $2"
}

gh_mit_remove() {
    [ -f "$GH_MIT" ] || { echo "OK: tidak ada aturan"; return 0; }
    grep -Fvx "$1 $2" "$GH_MIT" > "$GH_MIT.tmp.$$" 2>/dev/null
    mv -f "$GH_MIT.tmp.$$" "$GH_MIT"
    echo "OK: dihapus $1 $2"
}

# fitur apa saja yang dimatikan di perangkat ini
gh_mit_check() {
    for _ghc in prio dnd refresh gamemode downscale angle render preload mglru memclean trim; do
        gh_feat_ok "$_ghc" || echo "off:$_ghc"
    done
    return 0
}

# ---------------------------------------------------------------- 0. opsi per game
# File game_opts.conf: satu baris "package:KEY=nilai". Tidak ada baris = ikut pengaturan global.
_gh_opt() {
    [ -f "$GH_OPTS" ] || return 0
    sed -n "s/^$(_gh_re "$1"):$2=//p" "$GH_OPTS" 2>/dev/null | tail -n 1 | tr -d '[:space:]'
}

# $1=pkg $2=PRIO|DND -> status 0 bila fitur itu aktif untuk game ini
_gh_enabled() {
    [ "$(_gh_opt "$1" LITE)" = "1" ] && return 1
    case "$(_gh_opt "$1" "$2")" in
        on) return 0 ;;
        off) return 1 ;;
    esac
    case "$2" in
        PRIO) [ -f "$GH_STATE/GAME_PRIO_OFF" ] && return 1; return 0 ;;
        DND) [ -f "$GH_STATE/GAME_DND_ON" ]; return $? ;;
    esac
    return 1
}

# $1=pkg $2=PRIO|DND|LITE $3=on|off|1|default (default = hapus, ikut global)
gh_opt_set() {
    case "$1" in ''|*[!A-Za-z0-9._]*) echo "ERROR: package tidak valid"; return 1 ;; esac
    case "$2" in
        PRIO|DND) case "$3" in on|off|default) ;; *) echo "ERROR: nilai $2 harus on|off|default"; return 1 ;; esac ;;
        LITE) case "$3" in 1|default) ;; *) echo "ERROR: nilai LITE harus 1|default"; return 1 ;; esac ;;
        OVD) case "$3" in on|off|default) ;; *) echo "ERROR: nilai OVD harus on|off|default"; return 1 ;; esac ;;
        HZ)
            case "$3" in
                off|default) ;;
                ''|*[!0-9]*) echo "ERROR: nilai HZ harus off|default|30-240"; return 1 ;;
                *) [ "$3" -ge 30 ] && [ "$3" -le 240 ] || { echo "ERROR: rentang HZ 30-240"; return 1; } ;;
            esac ;;
        gamemode)
            case "$3" in off|default|standard|performance|battery) ;; *) echo "ERROR: gamemode = off|standard|performance|battery"; return 1 ;; esac ;;
        downscale)
            # Rentang 0.10-1.00, maksimal 2 desimal; API Game Mode Android sendiri membatasi 0.1-1.0.
            case "$3" in off|default|0.[1-9]|0.[1-9][0-9]|1|1.0|1.00) ;; *) echo "ERROR: downscale = off atau 0.10 sampai 1.00"; return 1 ;; esac ;;
        fps)
            case "$3" in off|default) ;; ''|*[!0-9]*) echo "ERROR: fps = off atau angka 10 sampai 240"; return 1 ;;
                *) [ "$3" -ge 10 ] && [ "$3" -le 240 ] || { echo "ERROR: fps = off atau angka 10 sampai 240"; return 1; } ;; esac ;;
        preload)
            case "$3" in off|default|on) ;; *) echo "ERROR: preload = off|on"; return 1 ;; esac ;;
        screen)
            case "$3" in off|default|on) ;; *) echo "ERROR: screen = off|on"; return 1 ;; esac ;;
        cpu)
            # batas frekuensi CPU maksimum per game, dalam persen urutan frekuensi (30-99); off = tanpa batas
            case "$3" in off|default) ;; ''|*[!0-9]*) echo "ERROR: cpu = off atau 20 sampai 100"; return 1 ;;
                *) [ "$3" -ge 20 ] && [ "$3" -le 100 ] || { echo "ERROR: cpu = off atau 20 sampai 100"; return 1; } ;; esac ;;
        PRESET)
            case "$3" in grafik|stabil|performa|auto|default) ;; *) echo "ERROR: PRESET = grafik|stabil|performa|auto|default"; return 1 ;; esac ;;
        AUTO)
            case "$3" in on|off|default) ;; *) echo "ERROR: AUTO = on|off"; return 1 ;; esac ;;
        MRES|MFPS)   # penanda resolusi/FPS manual, ditulis hsinctl
            case "$3" in on|default) ;; *) echo "ERROR: $2 = on|default"; return 1 ;; esac ;;
        *) echo "ERROR: opsi tidak dikenal (PRIO|DND|LITE|HZ|OVD|gamemode|downscale|fps|preload|cpu|screen|PRESET|AUTO)"; return 1 ;;
    esac
    touch "$GH_OPTS" 2>/dev/null || { echo "ERROR: gagal tulis"; return 1; }
    grep -av -e "^$(_gh_re "$1"):$2=" "$GH_OPTS" > "$GH_OPTS.tmp.$$" 2>/dev/null
    _gos_rm=0
    [ "$3" = "default" ] && _gos_rm=1
    case "$2" in gamemode|downscale|fps|preload|OVD|cpu|screen) [ "$3" = off ] && _gos_rm=1 ;; esac
    [ "$2" = cpu ] && [ "$3" = 100 ] && _gos_rm=1   # 100% = tanpa batas
    [ "$_gos_rm" = 1 ] || printf '%s:%s=%s\n' "$1" "$2" "$3" >> "$GH_OPTS.tmp.$$"
    mv -f "$GH_OPTS.tmp.$$" "$GH_OPTS" && echo "OK: $1 $2=$3"
}

# $1=pkg $2=kunci $3=bawaan -> nilai opsi (atau bawaan bila tidak diset)
gh_opt_get() {
    _gho=$(_gh_opt "$1" "$2")
    [ -n "$_gho" ] && printf '%s' "$_gho" || printf '%s' "$3"
}

# $1=pkg -> baris "KEY=nilai" untuk opsi yang diset khusus game ini
gh_opt_list() {
    [ -f "$GH_OPTS" ] || return 0
    [ -n "$1" ] || { cat "$GH_OPTS" 2>/dev/null; return 0; }
    sed -n "s/^$(_gh_re "$1")://p" "$GH_OPTS" 2>/dev/null
}

# ---------------------------------------------------------------- 1. prioritas
# nice thread dari /proc/<pid>/task/<tid>/stat (kolom 19). Nama proses bisa
# mengandung spasi/kurung, jadi buang semuanya sampai ") " terakhir dulu.
# Nice dari /proc/<tid>/stat tanpa fork (dulu $(sed|cut) + printf = 4-5 proses per thread).
# Hasil di _GHN; setelah ") " field ke-17 adalah nice.
_gh_nice_v() {
    _GHN=""
    [ -r "$1" ] || return 1
    read -r _ghn_l < "$1" 2>/dev/null || [ -n "$_ghn_l" ] || return 1
    _ghn_l=${_ghn_l##*) }
    set -- $_ghn_l
    _GHN=${17}
    case "$_GHN" in ''|*[!0-9-]*) _GHN=""; return 1 ;; esac
}
_gh_nice_of() { _gh_nice_v "$1" || return 1; echo -n "$_GHN"; }

# Terapkan hanya bila nice sekarang masih di atas target. Aman dipanggil
# berulang, dan tidak menumpuk walau renice versi ini memakai increment relatif.
_gh_renice_tid() {
    _gh_nice_v "/proc/$1/stat" || return 0
    [ "$_GHN" -gt "$2" ] 2>/dev/null || return 0
    renice -n "$2" -p "$1" >/dev/null 2>&1
}

_gh_prio_apply() {
    _gh_enabled "$1" PRIO || return 0
    gh_feat_ok prio || return 0
    _ghp_pids=$(pidof "$1" 2>/dev/null)
    [ -n "$_ghp_pids" ] || return 0
    for _ghp_pid in $_ghp_pids; do
        [ -d "/proc/$_ghp_pid" ] || continue
        _gh_renice_tid "$_ghp_pid" -10
        ionice -c 2 -n 0 -p "$_ghp_pid" >/dev/null 2>&1
        if [ -w "/proc/$_ghp_pid/oom_score_adj" ]; then
            _ghp_oom=""; read -r _ghp_oom < "/proc/$_ghp_pid/oom_score_adj" 2>/dev/null
            case "$_ghp_oom" in ''|*[!0-9-]*) ;; *)
                [ "$_ghp_oom" -gt -300 ] 2>/dev/null && echo "-300" 2>/dev/null > "/proc/$_ghp_pid/oom_score_adj"
            ;; esac
        fi
        # thread render/game saja, bukan semua thread (thread kerja lain biarkan scheduler)
        for _ghp_t in /proc/"$_ghp_pid"/task/*; do
            [ -r "$_ghp_t/comm" ] || continue
            _ghp_tid=${_ghp_t##*/}
            [ "$_ghp_tid" = "$_ghp_pid" ] && continue
            read -r _ghp_c < "$_ghp_t/comm" 2>/dev/null
            case "$_ghp_c" in
                RenderThread*|UnityMain*|UnityGfx*|GameThread*|RHIThread*|RenderingThread*|Thread-*Render*)
                    _gh_renice_tid "$_ghp_tid" -8 ;;
            esac
        done
    done
}

# ---------------------------------------------------------------- 2. DND
_gh_dnd_on() {
    _gh_enabled "$1" DND || return 0
    gh_feat_ok dnd || return 0
    [ -f "$GH_DND_PREV" ] && return 0
    command -v settings >/dev/null 2>&1 || return 0
    _ghd=$(settings get global zen_mode 2>/dev/null | tr -d '\r\n[:space:]')
    # DND sudah dinyalakan pengguna sendiri: jangan disentuh dan jangan dimatikan nanti.
    [ "$_ghd" = "0" ] || [ -z "$_ghd" ] || [ "$_ghd" = "null" ] || return 0
    printf '%s\n' "0" > "$GH_DND_PREV" 2>/dev/null
    if cmd notification set_dnd priority >/dev/null 2>&1; then
        _gh_log APPLIED "DND prioritas aktif"
    elif settings put global zen_mode 1 >/dev/null 2>&1; then
        _gh_log APPLIED "DND prioritas aktif (settings)"
    else
        rm -f "$GH_DND_PREV"
        _gh_log WARN "DND gagal diaktifkan"
    fi
}

_gh_dnd_off() {
    [ -f "$GH_DND_PREV" ] || return 0
    rm -f "$GH_DND_PREV"
    command -v settings >/dev/null 2>&1 || return 0
    _ghd=$(settings get global zen_mode 2>/dev/null | tr -d '\r\n[:space:]')
    # Hanya matikan bila masih mode yang kita pasang (1). Kalau pengguna sudah
    # mengubahnya sendiri selama game, biarkan.
    [ "$_ghd" = "1" ] || return 0
    cmd notification set_dnd off >/dev/null 2>&1 || settings put global zen_mode 0 >/dev/null 2>&1
    _gh_log RESTORED "DND dimatikan"
}

# ---------------------------------------------------------------- 3. refresh rate
# Cara utama = backdoor SurfaceFlinger (service call 1035 i32 <indeks mode>, -1 = auto), sama
# seperti Rairin. Pelapis = settings system min/peak_refresh_rate. Nilai settings asli disimpan
# dan dikembalikan; saat SF dipakai, restore juga menendang ke 60Hz sebentar supaya
# DisplayManager menghitung ulang (urutan yang sama dengan Rairin refresh.sh).

# Pembulatan "119.99" -> 120, "60.000004" -> 60
_gh_round_hz() {
    _gr_i=${1%%.*}
    case "$_gr_i" in ''|*[!0-9]*) return 1 ;; esac
    case "$1" in
        *.*) _gr_f=${1#*.}; _gr_f=${_gr_f%"${_gr_f#?}"}
             case "$_gr_f" in [5-9]) _gr_i=$((_gr_i + 1)) ;; esac ;;
    esac
    printf '%s' "$_gr_i"
}

# "<id> <hz>" per mode, tanpa duplikat, dari `dumpsys SurfaceFlinger`. Format baris DisplayMode
# beda antar versi Android (vsyncRate=90.0 Hz / refreshRate=90.0 / fps=90.0), jadi dibaca longgar.
gh_sf_modes() {
    command -v dumpsys >/dev/null 2>&1 || return 0
    _gm_seen=" "
    dumpsys SurfaceFlinger 2>/dev/null | grep 'DisplayMode' | grep -v 'activeMode' | while read -r _gm_l; do
        _gm_id=$(printf '%s\n' "$_gm_l" | sed -n 's/.*[( ,{]id=\([0-9][0-9]*\).*/\1/p' | head -n 1)
        [ -n "$_gm_id" ] || continue
        case "$_gm_seen" in *" $_gm_id "*) continue ;; esac
        _gm_v=$(printf '%s\n' "$_gm_l" | sed -n 's/.*\(vsyncRate\|refreshRate\|fps\)=\([0-9][0-9]*\(\.[0-9]*\)\{0,1\}\).*/\2/p' | head -n 1)
        [ -n "$_gm_v" ] || _gm_v=$(printf '%s\n' "$_gm_l" | sed -n 's/.*[ =]\([0-9][0-9]*\(\.[0-9]*\)\{0,1\}\) Hz.*/\1/p' | head -n 1)
        [ -n "$_gm_v" ] || continue
        _gm_hz=$(_gh_round_hz "$_gm_v") || continue
        _gm_seen="$_gm_seen$_gm_id "
        printf '%s %s\n' "$_gm_id" "$_gm_hz"
    done
}

# Hz mode yang sedang aktif menurut SF (kosong bila tidak terbaca)
gh_sf_active_hz() {
    command -v dumpsys >/dev/null 2>&1 || return 0
    _ga_l=$(dumpsys SurfaceFlinger 2>/dev/null | grep 'activeMode' | grep 'DisplayMode' | head -n 1)
    [ -n "$_ga_l" ] || return 0
    _ga_v=$(printf '%s\n' "$_ga_l" | sed -n 's/.*\(vsyncRate\|refreshRate\|fps\)=\([0-9][0-9]*\(\.[0-9]*\)\{0,1\}\).*/\2/p' | head -n 1)
    [ -n "$_ga_v" ] || _ga_v=$(printf '%s\n' "$_ga_l" | sed -n 's/.*[ =]\([0-9][0-9]*\(\.[0-9]*\)\{0,1\}\) Hz.*/\1/p' | head -n 1)
    [ -n "$_ga_v" ] && _gh_round_hz "$_ga_v"
}

_gh_sf_call() {
    command -v service >/dev/null 2>&1 || return 1
    _gs_out=$(service call SurfaceFlinger 1035 i32 "$1" 2>&1) || return 1
    case "$_gs_out" in *xception*|*rror*) return 1 ;; esac
    return 0
}

# Indeks SF untuk Hz target: conf GAME_REFRESH_SF_IDX kalau diisi angka, kalau tidak dicari dari daftar mode.
_gh_sf_index_for() {
    _gi=$(_gh_conf GAME_REFRESH_SF_IDX auto)
    if _gh_num "$_gi"; then printf '%s' "$_gi"; return 0; fi
    gh_sf_modes | while read -r _gi_id _gi_hz; do
        [ "$_gi_hz" = "$1" ] && { printf '%s' "$_gi_id"; break; }
    done
}

_gh_refresh_on() {
    gh_feat_ok refresh || return 0
    # opsi HZ khusus game menimpa pengaturan global (off = game ini tidak dipaksa)
    _ghh=$(_gh_opt "$1" HZ)
    [ -n "$_ghh" ] || _ghh=$(_gh_conf GAME_REFRESH_HZ off)
    _gh_num "$_ghh" || return 0
    [ "$_ghh" -ge 30 ] 2>/dev/null && [ "$_ghh" -le 240 ] 2>/dev/null || return 0
    command -v settings >/dev/null 2>&1 || return 0
    if [ ! -f "$GH_REF_PREV" ]; then
        _ghh_mn=$(settings get system min_refresh_rate 2>/dev/null | tr -d '\r\n[:space:]')
        _ghh_pk=$(settings get system peak_refresh_rate 2>/dev/null | tr -d '\r\n[:space:]')
        _ghh_us=$(settings get system user_refresh_rate 2>/dev/null | tr -d '\r\n[:space:]')
        printf '%s %s %s\n' "${_ghh_mn:-null}" "${_ghh_pk:-null}" "${_ghh_us:-null}" > "$GH_REF_PREV" 2>/dev/null
    fi
    # pelapis: settings
    settings put system min_refresh_rate "${_ghh}.0" >/dev/null 2>&1
    settings put system peak_refresh_rate "${_ghh}.0" >/dev/null 2>&1
    # ROM Transsion (itel) memakai tran_refresh_mode untuk membatasi Hz; tanpa ini peak diabaikan
    if [ ! -f "$GH_REF_PREV.tran" ]; then
        _ghh_tr=$(settings get system tran_refresh_mode 2>/dev/null | tr -d '\r\n[:space:]')
        printf '%s\n' "${_ghh_tr:-null}" > "$GH_REF_PREV.tran" 2>/dev/null
    fi
    settings put system tran_refresh_mode "$_ghh" >/dev/null 2>&1
    # utama: backdoor SurfaceFlinger
    _ghh_idx=$(_gh_sf_index_for "$_ghh")
    if _gh_num "$_ghh_idx" && _gh_sf_call "$_ghh_idx"; then
        printf '' > "$GH_SF_MARK" 2>/dev/null
        # SF butuh waktu pindah mode: tunggu sampai ~1,5 dtk sebelum menyimpulkan indeksnya salah
        _ghh_try=0
        while :; do
            sleep 0.3
            _ghh_act=$(gh_sf_active_hz)
            _gh_num "$_ghh_act" || break
            [ "$_ghh_act" = "$_ghh" ] && break
            _ghh_try=$((_ghh_try + 1))
            [ "$_ghh_try" -ge 5 ] && break
        done
        if _gh_num "$_ghh_act" && [ "$_ghh_act" != "$_ghh" ]; then
            # indeks salah untuk layar ini: batalkan, biarkan pelapis settings yang bekerja
            _gh_sf_call -1
            rm -f "$GH_SF_MARK"
            _gh_log WARN "SF indeks $_ghh_idx menghasilkan ${_ghh_act}Hz, bukan ${_ghh}Hz; dibatalkan, pakai settings saja"
            return 0
        fi
        _gh_log APPLIED "refresh rate dikunci ${_ghh}Hz (SF indeks $_ghh_idx + settings)"
    else
        _gh_log APPLIED "refresh rate dikunci ${_ghh}Hz (settings saja; SF tidak tersedia)"
    fi
}

_gh_refresh_off() {
    [ -f "$GH_REF_PREV" ] || [ -f "$GH_SF_MARK" ] || return 0
    _ghr_mn=null; _ghr_pk=null; _ghr_us=null
    [ -f "$GH_REF_PREV" ] && read -r _ghr_mn _ghr_pk _ghr_us < "$GH_REF_PREV" 2>/dev/null
    : "${_ghr_us:=null}"
    rm -f "$GH_REF_PREV"
    command -v settings >/dev/null 2>&1 || return 0
    if [ -f "$GH_SF_MARK" ]; then
        rm -f "$GH_SF_MARK"
        _gh_sf_call -1
        # tendang ke 60Hz sebentar supaya DisplayManager menghitung ulang (urutan Rairin refresh.sh)
        settings put system peak_refresh_rate "60.0" >/dev/null 2>&1
        settings put system min_refresh_rate "60.0" >/dev/null 2>&1
        sleep 0.2
    fi
    for _ghr_k in min_refresh_rate:"$_ghr_mn" peak_refresh_rate:"$_ghr_pk" user_refresh_rate:"$_ghr_us"; do
        _ghr_key=${_ghr_k%%:*}
        _ghr_val=${_ghr_k#*:}
        case "$_ghr_val" in
            ''|null) settings delete system "$_ghr_key" >/dev/null 2>&1 ;;
            *) settings put system "$_ghr_key" "$_ghr_val" >/dev/null 2>&1 ;;
        esac
    done
    if [ -f "$GH_REF_PREV.tran" ]; then
        read -r _ghr_tr < "$GH_REF_PREV.tran" 2>/dev/null
        rm -f "$GH_REF_PREV.tran"
        case "$_ghr_tr" in ''|null) settings delete system tran_refresh_mode >/dev/null 2>&1 ;; *) settings put system tran_refresh_mode "$_ghr_tr" >/dev/null 2>&1 ;; esac
    fi
    _gh_log RESTORED "refresh rate dikembalikan"
}

# Daftar Hz yang didukung layar, satu per baris, urut naik.
gh_refresh_list() {
    command -v dumpsys >/dev/null 2>&1 || return 0
    _gl=$(gh_sf_modes | while read -r _gl_id _gl_hz; do echo "$_gl_hz"; done | sort -un)
    [ -n "$_gl" ] || _gl=$(dumpsys display 2>/dev/null | grep -o 'fps=[0-9]*' | cut -d= -f2 | sort -un)
    [ -n "$_gl" ] && printf '%s\n' "$_gl"
}

# ---------------------------------------------------------------- 4. render per game
_gh_render_valid() {
    case "$1" in
        skiagl) return 0 ;;
        angle) _gh_angle_supported; return $? ;;
        skiavk)
            _ghv_api=$(getprop ro.build.version.sdk 2>/dev/null)
            _gh_num "$_ghv_api" || return 1
            [ "$_ghv_api" -ge 31 ] || return 1
            [ "$(getprop ro.hwui.use_vulkan 2>/dev/null)" = "true" ] || return 1
            return 0 ;;
        *) return 1 ;;
    esac
}

# stdout: backend khusus game, atau kosong (= ikut global)
gh_render_get() {
    [ -f "$GH_RENDER_MAP" ] || return 0
    sed -n "s/^$(_gh_re "$1")://p" "$GH_RENDER_MAP" 2>/dev/null | tail -n 1 | tr -d '[:space:]'
}

# $1=pkg $2=skiagl|skiavk|default (default = hapus pengaturan khusus)
gh_render_set() {
    case "$1" in ''|*[!A-Za-z0-9._]*) echo "ERROR: package tidak valid"; return 1 ;; esac
    case "$2" in
        default)
            if [ -f "$GH_RENDER_MAP" ]; then
                # grep -v keluar 1 kalau hasilnya kosong, jadi jangan dirantai dengan &&
                grep -v "^$(_gh_re "$1"):" "$GH_RENDER_MAP" > "$GH_RENDER_MAP.tmp.$$" 2>/dev/null
                mv -f "$GH_RENDER_MAP.tmp.$$" "$GH_RENDER_MAP"
            fi
            echo "OK: render $1 -> ikut global"
            return 0 ;;
        skiagl|skiavk|angle)
            gh_feat_ok render || { echo "ERROR: render per game dimatikan oleh mitigasi perangkat"; return 1; }
            _gh_render_valid "$2" || { echo "ERROR: $2 tidak didukung perangkat ini"; return 1; }
            touch "$GH_RENDER_MAP" 2>/dev/null
            grep -v "^$(_gh_re "$1"):" "$GH_RENDER_MAP" > "$GH_RENDER_MAP.tmp.$$" 2>/dev/null
            printf '%s:%s\n' "$1" "$2" >> "$GH_RENDER_MAP.tmp.$$"
            mv -f "$GH_RENDER_MAP.tmp.$$" "$GH_RENDER_MAP" && echo "OK: render $1 -> $2"
            return 0 ;;
        *) echo "ERROR: backend tidak valid (default|skiagl|skiavk|angle)"; return 1 ;;
    esac
}

gh_render_list() {
    [ -f "$GH_RENDER_MAP" ] && cat "$GH_RENDER_MAP"
    return 0
}

_gh_re() { printf '%s' "$1" | sed 's/\./\\./g'; }

_gh_render_restore() {
    [ -f "$GH_REND_PREV" ] || return 0
    _ghl1=$(sed -n '1p' "$GH_REND_PREV" 2>/dev/null)
    _ghx=${_ghl1%%\|*}
    # Pilihan global pengguna (render_backend.conf) adalah nilai yang HARUS berlaku di luar game; bila penanda
    # kosong tapi global bukan default, pulihkan ke global (bukan ke kosong).
    _ghg=$(tr -d '[:space:]' < "${HSIN_RENDER_CONF:-$GH_STATE/render_backend.conf}" 2>/dev/null)
    case "$_ghg" in skiagl|skiavk) [ -n "$_ghx" ] || _ghx="$_ghg" ;; esac
    _gh_log INFO "render restore: penanda='$_ghl1' global='$_ghg' target='$_ghx'"
    if ! command -v setprop >/dev/null 2>&1; then
        _gh_log WARN "render restore: setprop tidak ditemukan di PATH ($PATH), coba lagi nanti"
        return 0
    fi
    # Nilai awal KOSONG = renderer bawaan sistem; tetap harus ditulis balik (kosong), kalau tidak
    # renderer pilihan game tertinggal untuk semua app sampai reboot.
    setprop debug.hwui.renderer "$_ghx" >/dev/null 2>&1
    if [ -z "$_ghx" ] && [ -n "$(getprop debug.hwui.renderer 2>/dev/null)" ]; then
        command -v resetprop >/dev/null 2>&1 && resetprop -n debug.hwui.renderer "" >/dev/null 2>&1
    fi
    # verifikasi: file penanda baru dihapus bila nilai benar-benar kembali (kalau gagal, dicoba lagi di siklus berikut)
    _ghy=$(getprop debug.hwui.renderer 2>/dev/null)
    if [ "$_ghy" = "$_ghx" ]; then
        rm -f "$GH_REND_PREV"
        _gh_log RESTORED "debug.hwui.renderer dikembalikan ke '${_ghx:-bawaan}'"
    else
        _gh_log WARN "render restore: setelah setprop nilai masih '$_ghy' (target '$_ghx'), diulang di siklus berikut"
    fi
}

# ---------------------------------------------------------------- 0a. downscale layar (cadangan Game Mode)
# Untuk game yang mengabaikan `cmd game --downscale`: seluruh layar diperkecil lewat `wm size`, dan `wm density`
# diturunkan sebanding supaya ukuran tampilan (dp) tetap. Ukuran asal disimpan SEBELUM mengubah apa pun.
# Persen dihitung dari ukuran yang sedang dipakai (override pengguna bila ada).
_gh_screen_wanted() { [ "$(_gh_opt "$1" screen)" = on ] && [ "$(_gh_opt "$1" LITE)" != "1" ]; }

_gh_wm_get() {   # $1=size|density $2=Physical|Override
    wm "$1" 2>/dev/null | sed -n "s/^$2 $1: *//p" | tail -n 1 | tr -d '\r'
}

_gh_screen_on() {
    _gh_screen_wanted "$1" || return 0
    _gsp=$(_gh_opt "$1" downscale)
    case "$_gsp" in 0.[0-9]) _gsp=${_gsp#0.}0 ;; 0.[0-9][0-9]) _gsp=${_gsp#0.}; _gsp=${_gsp#0} ;; *) return 0 ;; esac
    _gh_num "$_gsp" && [ "$_gsp" -ge 30 ] && [ "$_gsp" -le 99 ] || return 0
    if [ -f "$GH_SCR_PREV" ]; then
        case "$(cat "$GH_SCR_PREV" 2>/dev/null)" in "$1|$_gsp|"*) return 0 ;; esac
        _gh_screen_off
        [ -f "$GH_SCR_PREV" ] && return 0
    fi
    command -v wm >/dev/null 2>&1 || return 0
    _gso=$(_gh_wm_get size Override); _gsz=${_gso:-$(_gh_wm_get size Physical)}
    _gdo=$(_gh_wm_get density Override); _gdn=${_gdo:-$(_gh_wm_get density Physical)}
    _gsw=${_gsz%x*}; _gsh=${_gsz#*x}
    _gh_num "$_gsw" && _gh_num "$_gsh" && _gh_num "$_gdn" || { _gh_log WARN "layar: wm size/density tidak terbaca"; return 0; }
    if [ "$_gsw" -le "$_gsh" ]; then _gss=$_gsw; else _gss=$_gsh; fi
    _gns=$(( (_gss * _gsp / 100) / 2 * 2 ))
    _gnw=$(( (_gsw * _gns / _gss) / 2 * 2 )); _gnh=$(( (_gsh * _gns / _gss) / 2 * 2 ))
    _gnd=$(( (_gdn * _gns + _gss / 2) / _gss ))
    [ "$_gns" -ge 240 ] && [ "$_gnd" -ge 72 ] || return 0
    printf '%s|%s|%s|%s|%s\n' "$1" "$_gsp" "$_gso" "$_gdo" "$(_gh_now)" > "$GH_SCR_PREV" 2>/dev/null || return 0
    wm size "${_gnw}x${_gnh}" >/dev/null 2>&1
    wm density "$_gnd" >/dev/null 2>&1
    if [ "$(_gh_wm_get size Override)" != "${_gnw}x${_gnh}" ]; then
        _gh_log WARN "layar: wm size ${_gnw}x${_gnh} ditolak"
        _gh_screen_off
        return 0
    fi
    _gh_log APPLIED "layar ${_gsp}% untuk $1: ${_gsz} -> ${_gnw}x${_gnh}, density ${_gdn} -> ${_gnd}"
}

_gh_screen_off() {
    [ -f "$GH_SCR_PREV" ] || return 0
    IFS='|' read -r _gsk _gsq _gso _gdo _gst < "$GH_SCR_PREV"
    case "$_gso" in ''|[0-9]*x[0-9]*) ;; *) _gso="" ;; esac
    case "$_gdo" in *[!0-9]*) _gdo="" ;; esac
    command -v wm >/dev/null 2>&1 || return 0
    if [ -n "$_gso" ]; then wm size "$_gso" >/dev/null 2>&1; else wm size reset >/dev/null 2>&1; fi
    _gsa=$?
    if [ -n "$_gdo" ]; then wm density "$_gdo" >/dev/null 2>&1; else wm density reset >/dev/null 2>&1; fi
    _gsb=$?
    # penanda baru dihapus bila benar kembali; kalau gagal (mis. saat boot) dicoba lagi oleh gh_tick
    if [ "$_gsa" = 0 ] && [ "$_gsb" = 0 ] && [ "$(_gh_wm_get size Override)" = "$_gso" ]; then
        rm -f "$GH_SCR_PREV"
        _gh_log RESTORED "layar dikembalikan ke ${_gso:-ukuran fisik}"
    else
        printf '%s|%s|%s|%s|0\n' "$_gsk" "$_gsq" "$_gso" "$_gdo" > "$GH_SCR_PREV" 2>/dev/null   # waktu 0 = coba lagi di tick berikut
        _gh_log WARN "layar belum bisa dikembalikan, dicoba lagi"
    fi
}

# monkey mengembalikan kode 0 walau tidak ada activity; hasilnya hanya terbaca dari teks keluarannya.
_gh_monkey_launch() {
    _ghm_o=$(monkey -p "$1" -c android.intent.category.LAUNCHER 1 2>&1)
    case "$_ghm_o" in
        *"No activities found"*|*"monkey aborted"*|*"Error"*) return 1 ;;
    esac
    return 0
}

# Tombol Luncurkan: pasang backend khusus game, lalu buka game. Backend baru
# hanya terbaca proses yang baru dimulai, jadi game yang sedang jalan tidak disentuh.
gh_launch() {
    case "$1" in ''|*[!A-Za-z0-9._]*) echo "ERROR: package tidak valid"; return 1 ;; esac
    if pidof "$1" >/dev/null 2>&1; then
        echo "ERROR: game sedang jalan, tutup dulu lalu luncurkan lagi dari sini"
        return 1
    fi
    _ghl_be=$(gh_render_get "$1")
    if [ -n "$_ghl_be" ] && gh_feat_ok render && _gh_render_valid "$_ghl_be"; then
        case "$_ghl_be" in
            angle)
                _gh_angle_on "$1" || _ghl_be=""
                ;;
            *)
                if [ ! -f "$GH_REND_PREV" ]; then
                    printf '%s|%s\n' "$(getprop debug.hwui.renderer 2>/dev/null)" "$(_gh_now)" > "$GH_REND_PREV" 2>/dev/null
                fi
                setprop debug.hwui.renderer "$_ghl_be" >/dev/null 2>&1
                _gh_log APPLIED "render $_ghl_be untuk $1 (peluncuran)"
                ;;
        esac
    else
        _ghl_be=""
    fi
    # Game Mode API (mode + downscale) juga hanya efektif penuh bila dipasang sebelum proses game mulai
    _gh_screen_on "$1"
    _gh_gm_on "$1"
    _gh_preload "$1"
    _ghl_c=$(cmd package resolve-activity --brief -c android.intent.category.LAUNCHER "$1" 2>/dev/null | tail -n 1 | tr -d '\r')
    # game dengan beberapa activity launcher (mis. Roblox): resolve-activity mengembalikan chooser sistem
    # (ResolverActivity), bukan game; lewat monkey sistem memilih activity utama sendiri
    case "$_ghl_c" in *[Rr]esolver*|*[Cc]hooser*) _ghl_c="" ;; esac
    # Hasil peluncuran diperiksa: "OK" palsu membuat app menampilkan sukses padahal tidak ada game yang terbuka
    # (paket sudah dicopot, tidak punya activity launcher).
    _ghl_ok=0
    case "$_ghl_c" in
        */*)
            _ghl_o=$(am start -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -n "$_ghl_c" 2>&1)
            case "$_ghl_o" in
                *Error*|*"does not exist"*|*Exception*)
                    _gh_log WARN "am start gagal untuk $1 ($_ghl_c), coba monkey"
                    _gh_monkey_launch "$1" && _ghl_ok=1 ;;
                *) _ghl_ok=1 ;;
            esac
            ;;
        *) _gh_monkey_launch "$1" && _ghl_ok=1 ;;
    esac
    if [ "$_ghl_ok" != 1 ]; then
        _gh_log WARN "launch gagal untuk $1: tidak ada activity yang bisa dibuka"
        _gh_screen_off
        echo "ERROR: game tidak bisa dibuka ($1 tidak terpasang atau tidak punya activity launcher)"
        return 1
    fi
    echo "OK: launch $1${_ghl_be:+ render=$_ghl_be}"
}

# ---------------------------------------------------------------- 0c. Game Mode API (cmd game)
# Android 12+: `cmd game set --mode <m> [--downscale <r>] <pkg>`; `cmd game reset <pkg>` membuang override.
# Downscale dibaca sistem saat proses game DIMULAI, jadi baru terasa kalau game dibuka lewat tombol Luncurkan.
# PERHATIAN: `reset` membuang SEMUA override game itu, termasuk yang kamu atur sendiri di Game Dashboard.
_gh_gamecmd_ok() {
    command -v cmd >/dev/null 2>&1 || return 1
    cmd -l 2>/dev/null </dev/null | grep -q '^[[:space:]]*game$'
}

_gh_gm_on() {
    _ghg_pkg="$1"
    _ghg_mode=$(gh_opt_get "$_ghg_pkg" gamemode off)
    _ghg_ds=$(gh_opt_get "$_ghg_pkg" downscale off)
    _ghg_fps=$(gh_opt_get "$_ghg_pkg" fps off)
    _gh_screen_wanted "$_ghg_pkg" && _ghg_ds=off   # layar sudah diperkecil, jangan dobel
    [ "$_ghg_mode" = off ] && [ "$_ghg_ds" = off ] && [ "$_ghg_fps" = off ] && return 0
    gh_feat_ok gamemode || return 0
    gh_feat_ok downscale || _ghg_ds=off
    [ "$_ghg_mode" = off ] && [ "$_ghg_ds" = off ] && [ "$_ghg_fps" = off ] && return 0
    if [ -f "$GH_GM_MARK" ] && [ "$(sed -n '1p' "$GH_GM_MARK" 2>/dev/null | cut -d'|' -f1)" = "$_ghg_pkg" ]; then
        return 0
    fi
    _gh_gamecmd_ok || { _gh_log WARN "cmd game tidak tersedia di perangkat ini (Android < 12?)"; return 0; }
    # downscale dan fps butuh mode; default performance
    [ "$_ghg_mode" = off ] && _ghg_mode=performance
    # Game sudah jalan (dipanggil saat game masuk foreground): `cmd game set` ditolak ROM. Kalau pemasangan lebih dulu
    # (gh_prearm) sudah berhasil, list-configs membuktikannya dan tidak perlu mencoba lagi.
    if pidof "$_ghg_pkg" >/dev/null 2>&1 && _gh_gm_listed "$_ghg_pkg" "$_ghg_ds" "$_ghg_fps"; then
        printf '%s|%s\n' "$_ghg_pkg" "$(_gh_now)" > "$GH_GM_MARK" 2>/dev/null
        _gh_log INFO "game mode sudah terpasang untuk $_ghg_pkg (list-configs cocok: downscale=$_ghg_ds fps=$_ghg_fps)"
        return 0
    fi
    case "$_ghg_mode" in
        standard) _ghg_mn=1 ;; performance) _ghg_mn=2 ;; battery) _ghg_mn=3 ;; custom) _ghg_mn=4 ;;
        [1-4]) _ghg_mn=$_ghg_mode ;; *) _ghg_mn=2 ;;
    esac
    _ghg_ok=0
    _gh_gm_try "$_ghg_mn" "$_ghg_ds" "$_ghg_fps" && _ghg_ok=1
    if [ "$_ghg_ok" = 0 ] && [ "$_ghg_fps" != off ]; then
        if _gh_gm_try "$_ghg_mn" "$_ghg_ds" off; then
            _ghg_ok=1
            _gh_log WARN "fps $_ghg_fps ditolak ROM untuk $_ghg_pkg, mode + downscale tetap dipasang"
            _ghg_fps=off
        fi
    fi
    if [ "$_ghg_ok" = 0 ]; then
        _gh_gm_try "$_ghg_mode" "$_ghg_ds" "$_ghg_fps" && _ghg_ok=1
    fi
    if [ "$_ghg_ok" = 1 ]; then
        printf '%s|%s\n' "$_ghg_pkg" "$(_gh_now)" > "$GH_GM_MARK" 2>/dev/null
        _gh_log APPLIED "game mode $_ghg_mode($_ghg_mn) downscale=$_ghg_ds fps=$_ghg_fps untuk $_ghg_pkg"
    else
        _gh_log WARN "cmd game set gagal untuk $_ghg_pkg"
        # Gagal biasanya karena game sudah jalan: pasang ulang begitu prosesnya mati supaya buka berikutnya benar.
        pidof "$_ghg_pkg" >/dev/null 2>&1 && _gh_gm_defer "$_ghg_pkg"
    fi
}

# 0 bila list-configs game ini memuat downscale dan fps yang diminta. Format keluaran beda antar ROM: yang tidak
# bisa dipastikan (tidak ada kata fps) tidak dihitung salah. Keluaran kosong = belum terpasang.
_gh_gm_listed() {   # $1=pkg $2=downscale|off $3=fps|off
    _ghq_o=$(cmd game list-configs "$1" </dev/null 2>/dev/null)
    [ -n "$_ghq_o" ] || return 1
    # ROM menulis Scaling:0.7 untuk 0.70; bandingkan sebagai angka (nol di ujung diabaikan), bukan teks.
    if [ "$2" != off ]; then
        _ghq_w=$(_gh_ds_norm "$2"); _ghq_ok=1
        for _ghq_t in $(printf '%s\n' "$_ghq_o" | grep -o 'Scaling:[0-9.]*'); do
            [ "$(_gh_ds_norm "${_ghq_t#Scaling:}")" = "$_ghq_w" ] && { _ghq_ok=0; break; }
        done
        [ "$_ghq_ok" -eq 0 ] || return 1
    fi
    if [ "$3" != off ] && printf '%s\n' "$_ghq_o" | grep -qi 'fps'; then
        printf '%s\n' "$_ghq_o" | grep -qiE "fps[^0-9]*$3([^0-9]|$)" || return 1
    fi
    return 0
}

# 0.70 -> 0.7, 1.00 -> 1, 0.85 -> 0.85 (tanpa nol di ujung)
_gh_ds_norm() {
    case "$1" in *.*) _ghq_n=${1%"${1##*[!0]}"}; _ghq_n=${_ghq_n%.} ;; *) _ghq_n=$1 ;; esac
    printf '%s' "${_ghq_n:-0}"
}

# Antri pemasangan ulang untuk game yang masih berjalan; gh_tick memasangnya saat prosesnya sudah mati.
_gh_gm_defer() {   # $1=pkg
    printf '%s\n' "$1" > "$GH_GM_REARM" 2>/dev/null
    _gh_log INFO "game mode untuk $1 dipasang setelah game keluar (cmd game set ditolak saat game jalan)"
}

# 0 bila game ini punya pengaturan Game Mode yang harus dipasang lebih dulu: PRESET, atau gamemode/downscale/fps yang diset
# langsung (tanpa preset). Dulu hanya PRESET yang dipasang sebelum game dibuka, jadi game dengan fps=60 saja baru
# dipasang saat sudah jalan, dan `cmd game set` ditolak untuk game yang sedang foreground.
_gh_armed() {   # $1=pkg
    for _gha_k in PRESET gamemode downscale fps; do
        _gha_v=$(_gh_opt "$1" "$_gha_k")
        case "$_gha_v" in ''|off|default) ;; *) return 0 ;; esac
    done
    return 1
}

# Pasang Game Mode (mode + downscale + fps) SEBELUM game dibuka, supaya berlaku walau game dibuka dari
# launcher biasa. Tanpa tanda GH_GM_MARK: override ini sengaja tidak dibuang saat game keluar.
gh_prearm() {   # $1=pkg
    _ghg_pkg="$1"
    case "$_ghg_pkg" in ''|*[!A-Za-z0-9._]*) return 1 ;; esac
    _gh_armed "$_ghg_pkg" || return 0
    gh_feat_ok gamemode || return 0
    _gh_gamecmd_ok || return 0
    _ghg_mode=$(gh_opt_get "$_ghg_pkg" gamemode performance)
    _ghg_ds=$(gh_opt_get "$_ghg_pkg" downscale off)
    _ghg_fps=$(gh_opt_get "$_ghg_pkg" fps off)
    gh_feat_ok downscale || _ghg_ds=off
    _gh_screen_wanted "$_ghg_pkg" && _ghg_ds=off
    case "$_ghg_mode" in
        standard) _ghg_mn=1 ;; performance) _ghg_mn=2 ;; battery) _ghg_mn=3 ;; *) _ghg_mn=2 ;;
    esac
    if _gh_gm_try "$_ghg_mn" "$_ghg_ds" "$_ghg_fps" || _gh_gm_try "$_ghg_mn" "$_ghg_ds" off; then
        _gh_log APPLIED "game mode dipasang lebih dulu untuk $_ghg_pkg (preset=$(_gh_opt "$_ghg_pkg" PRESET) mode $_ghg_mode downscale=$_ghg_ds fps=$_ghg_fps)"
    else
        _gh_log WARN "game mode gagal dipasang lebih dulu untuk $_ghg_pkg"
    fi
}

gh_prearm_all() {
    [ -f "$GH_OPTS" ] || return 0
    sed -n 's/^\([^:]*\):\(PRESET\|gamemode\|downscale\|fps\)=.*/\1/p' "$GH_OPTS" 2>/dev/null | sort -u | while IFS= read -r _gpa; do
        pidof "$_gpa" >/dev/null 2>&1 && continue   # sedang jalan: biarkan, berlaku di buka berikutnya
        gh_prearm "$_gpa"
    done
}

# Buang override semua game berpreset (uninstall / preset dimatikan).
gh_unarm() {   # $1=pkg
    case "$1" in ''|*[!A-Za-z0-9._]*) return 1 ;; esac
    _gh_gamecmd_ok && cmd game reset "$1" </dev/null >/dev/null 2>&1
    return 0
}

gh_unarm_all() {
    [ -f "$GH_OPTS" ] || return 0
    sed -n 's/^\([^:]*\):\(PRESET\|gamemode\|downscale\|fps\)=.*/\1/p' "$GH_OPTS" 2>/dev/null | sort -u | while IFS= read -r _gpu; do gh_unarm "$_gpu"; done
}

# Setelah opsi game diubah: masih ada pengaturan Game Mode -> pasang ulang; sudah kosong -> buang override.
gh_rearm_or_unarm() {   # $1=pkg
    if _gh_armed "$1"; then gh_prearm "$1"; else gh_unarm "$1"; fi
}

_gh_gm_try() {   # $1=mode (angka/nama) $2=downscale|off $3=fps|off; paket dari $_ghg_pkg
    _ghg_tm="$1"; _ghg_td="$2"; _ghg_tf="$3"
    set -- --mode "$_ghg_tm"
    [ "$_ghg_td" != off ] && set -- "$@" --downscale "$_ghg_td"
    [ "$_ghg_tf" != off ] && set -- "$@" --fps "$_ghg_tf"
    cmd game set "$@" "$_ghg_pkg" </dev/null >/dev/null 2>&1
}

_gh_gm_off() {
    [ -f "$GH_GM_MARK" ] || return 0
    _ghg_p=$(sed -n '1p' "$GH_GM_MARK" 2>/dev/null)
    rm -f "$GH_GM_MARK"
    _ghg_p=${_ghg_p%%\|*}
    [ -n "$_ghg_p" ] || return 0
    # Game dengan pengaturan Game Mode (preset, atau gamemode/downscale/fps): override dipertahankan supaya buka
    # berikutnya (dari launcher) sudah memakainya.
    if _gh_armed "$_ghg_p"; then
        _gh_log INFO "game mode override dipertahankan untuk $_ghg_p (preset=$(_gh_opt "$_ghg_p" PRESET) fps=$(_gh_opt "$_ghg_p" fps))"
        # Game keluar = saat paling aman memasang `cmd game set` untuk buka berikutnya (nilai terbaru, termasuk bila
        # ROM membuang override). Proses masih hidup: tunda sampai mati.
        if pidof "$_ghg_p" >/dev/null 2>&1; then _gh_gm_defer "$_ghg_p"; else gh_prearm "$_ghg_p"; fi
        return 0
    fi
    _gh_gamecmd_ok && cmd game reset "$_ghg_p" </dev/null >/dev/null 2>&1
    _gh_log RESTORED "game mode override dibuang untuk $_ghg_p"
}

# ---------------------------------------------------------------- 0d. ANGLE per game
# ANGLE = OpenGL ES di atas Vulkan. Dipilih per package lewat settings global
# angle_gl_driver_selection_pkgs/values; hanya dibaca proses yang baru dimulai (tombol Luncurkan).
_gh_angle_supported() {
    [ "$(getprop ro.gfx.angle.supported 2>/dev/null)" = "true" ] && return 0
    for _gha_f in /system/lib64/libEGL_angle.so /vendor/lib64/egl/libEGL_angle.so /system/lib64/egl/libEGL_angle.so; do
        [ -f "$_gha_f" ] && return 0
    done
    command -v pm >/dev/null 2>&1 && pm path com.android.angle >/dev/null 2>&1 && return 0
    return 1
}

_gh_angle_on() {
    _gha_pkg="$1"
    command -v settings >/dev/null 2>&1 || return 1
    [ -f "$GH_ANGLE_PREV" ] && return 0
    _gha_pp=$(settings get global angle_gl_driver_selection_pkgs 2>/dev/null | tr -d '\r\n')
    _gha_pv=$(settings get global angle_gl_driver_selection_values 2>/dev/null | tr -d '\r\n')
    case "$_gha_pp" in null) _gha_pp="" ;; esac
    case "$_gha_pv" in null) _gha_pv="" ;; esac
    # sudah dipilih pengguna sendiri: jangan diubah, tidak perlu dipulihkan
    case ",$_gha_pp," in *",$_gha_pkg,"*) return 0 ;; esac
    printf '%s|%s|%s\n' "$_gha_pp" "$_gha_pv" "$(_gh_now)" > "$GH_ANGLE_PREV" 2>/dev/null
    settings put global angle_gl_driver_selection_pkgs "${_gha_pp:+$_gha_pp,}$_gha_pkg" >/dev/null 2>&1
    settings put global angle_gl_driver_selection_values "${_gha_pv:+$_gha_pv,}angle" >/dev/null 2>&1
    _gh_log APPLIED "ANGLE untuk $_gha_pkg (peluncuran)"
}

_gh_angle_restore() {
    [ -f "$GH_ANGLE_PREV" ] || return 0
    _gha_l=$(sed -n '1p' "$GH_ANGLE_PREV" 2>/dev/null)
    rm -f "$GH_ANGLE_PREV"
    command -v settings >/dev/null 2>&1 || return 0
    _gha_pp=${_gha_l%%\|*}; _gha_r=${_gha_l#*\|}; _gha_pv=${_gha_r%%\|*}
    if [ -n "$_gha_pp" ]; then
        settings put global angle_gl_driver_selection_pkgs "$_gha_pp" >/dev/null 2>&1
        settings put global angle_gl_driver_selection_values "$_gha_pv" >/dev/null 2>&1
    else
        settings delete global angle_gl_driver_selection_pkgs >/dev/null 2>&1
        settings delete global angle_gl_driver_selection_values >/dev/null 2>&1
    fi
    _gh_log RESTORED "ANGLE dikembalikan"
}

# ---------------------------------------------------------------- 0d2. preload page cache per game
# Membaca berkas game ke page cache lebih dulu (kode terkompilasi, library native, APK) supaya loading awal
# tidak menunggu flash. Page cache bisa dibuang kernel kapan saja, jadi aman bagi RAM; biayanya satu lonjakan I/O.
# Urutan: oat/*.odex|vdex (kode terkompilasi) -> lib/*/*.so -> base.apk -> split APK, sampai batas ukuran.
# Batas = 1/4 dari MemAvailable saat itu (bukan angka tetap); PRELOAD_MAX_MB di app.conf bisa menurunkannya.
# Sekali per PRELOAD_COOLDOWN detik (default 600) per game. Manfaat belum terukur: uji dengan waktu loading sendiri.
_gh_meminfo_kb() { sed -n "s/^$1:[[:space:]]*\([0-9]*\).*/\1/p" "${HSIN_MEMINFO:-/proc/meminfo}" 2>/dev/null | head -n 1; }

_gh_preload() {
    _gpl_pkg="$1"
    [ "$(gh_opt_get "$_gpl_pkg" preload off)" = on ] || return 0
    gh_feat_ok preload || return 0
    # Keputusan #75: di HP lemah page cache preload memakan RAM yang dibutuhkan game.
    [ "${DEVICE_TIER:-mid}" = "low" ] && { _gh_log SKIPPED "preload $_gpl_pkg dilewati: DEVICE_TIER=low"; return 0; }
    command -v pm >/dev/null 2>&1 || return 0
    _gpl_now=$(_gh_now); _gh_num "$_gpl_now" || return 0
    _gpl_cd=$(_gh_conf PRELOAD_COOLDOWN 600); _gh_num "$_gpl_cd" || _gpl_cd=600
    if [ -f "$GH_PRELOAD_T" ]; then
        _gpl_l=$(sed -n '1p' "$GH_PRELOAD_T" 2>/dev/null)
        if [ "${_gpl_l%%\|*}" = "$_gpl_pkg" ]; then
            _gpl_t=${_gpl_l#*\|}
            _gh_num "$_gpl_t" && [ $((_gpl_now - _gpl_t)) -lt "$_gpl_cd" ] && return 0
        fi
    fi
    _gpl_kb=$(_gh_meminfo_kb MemAvailable); _gh_num "$_gpl_kb" || return 0
    _gpl_cap=$((_gpl_kb / 4 / 1024))
    # RAM bebas terlalu kecil -> lewati (pengecekan SEBELUM batas pengguna, supaya PRELOAD_MAX_MB kecil tetap dihormati)
    if [ "$_gpl_cap" -lt 16 ]; then _gh_log WARN "preload $_gpl_pkg dilewati: RAM bebas terlalu kecil (${_gpl_cap} MB)"; return 0; fi
    _gpl_max=$(_gh_conf PRELOAD_MAX_MB 0)
    if _gh_num "$_gpl_max" && [ "$_gpl_max" -gt 0 ] && [ "$_gpl_max" -lt "$_gpl_cap" ]; then _gpl_cap=$_gpl_max; fi
    _gpl_paths=$(pm path "$_gpl_pkg" 2>/dev/null | sed -n 's/^package://p' | tr -d '\r')
    [ -n "$_gpl_paths" ] || return 0
    printf '%s|%s\n' "$_gpl_pkg" "$_gpl_now" > "$GH_PRELOAD_T" 2>/dev/null
    (
        _gpl_left=$_gpl_cap; _gpl_n=0
        _gpl_dir=$(dirname "$(printf '%s\n' "$_gpl_paths" | head -n 1)")
        for _gpl_f in "$_gpl_dir"/oat/*/*.odex "$_gpl_dir"/oat/*/*.vdex "$_gpl_dir"/lib/*/*.so $_gpl_paths; do
            [ "$_gpl_left" -gt 0 ] || break
            [ -f "$_gpl_f" ] || continue
            _gpl_sz=$(wc -c < "$_gpl_f" 2>/dev/null | tr -d '[:space:]'); _gh_num "$_gpl_sz" || continue
            _gpl_mb=$(( (_gpl_sz + 1048575) / 1048576 )); [ "$_gpl_mb" -gt 0 ] || _gpl_mb=1
            [ "$_gpl_mb" -le "$_gpl_left" ] || _gpl_mb=$_gpl_left
            if command -v ionice >/dev/null 2>&1; then
                ionice -c2 -n7 dd if="$_gpl_f" of=/dev/null bs=1048576 count="$_gpl_mb" >/dev/null 2>&1
            else
                dd if="$_gpl_f" of=/dev/null bs=1048576 count="$_gpl_mb" >/dev/null 2>&1
            fi
            _gpl_left=$((_gpl_left - _gpl_mb)); _gpl_n=$((_gpl_n + _gpl_mb))
        done
        _gh_log APPLIED "preload $_gpl_pkg: $_gpl_n MB dibaca (batas $_gpl_cap MB)"
    ) >/dev/null 2>&1 &
}

# Grace keluar game (detik) yang bisa diatur: app.conf GAME_GRACE_SEC, 3-120; default = GH_GRACE (12).
_gh_grace() {
    _ggr=$(_gh_conf GAME_GRACE_SEC "$GH_GRACE")
    if _gh_num "$_ggr" && [ "$_ggr" -ge 3 ] && [ "$_ggr" -le 120 ]; then printf '%s' "$_ggr"; else printf '%s' "$GH_GRACE"; fi
}

# ---------------------------------------------------------------- 0e. peta kemampuan
gh_caps() {
    _ghk_sdk=$(getprop ro.build.version.sdk 2>/dev/null)
    printf 'sdk=%s\n' "$_ghk_sdk"
    printf 'settings=%s\n' "$(command -v settings >/dev/null 2>&1 && echo 1 || echo 0)"
    printf 'cmd_game=%s\n' "$(_gh_gamecmd_ok && echo 1 || echo 0)"
    printf 'sf_service=%s\n' "$(command -v service >/dev/null 2>&1 && echo 1 || echo 0)"
    printf 'sf_modes=%s\n' "$(gh_sf_modes | wc -l | tr -d '[:space:]')"
    printf 'refresh_list=%s\n' "$(gh_refresh_list | tr '\n' ',' | sed 's/,$//')"
    printf 'angle=%s\n' "$(_gh_angle_supported && echo 1 || echo 0)"
    printf 'vulkan=%s\n' "$(_gh_render_valid skiavk && echo 1 || echo 0)"
    printf 'screenrecord=%s\n' "$(command -v screenrecord >/dev/null 2>&1 && echo 1 || echo 0)"
    printf 'dnd_cmd=%s\n' "$(command -v cmd >/dev/null 2>&1 && cmd -l 2>/dev/null </dev/null | grep -q '^[[:space:]]*notification$' && echo 1 || echo 0)"
    printf 'hosts_mount=%s\n' "$(command -v mount >/dev/null 2>&1 && [ -e /system/etc/hosts ] && echo 1 || echo 0)"
    printf 'mitigated=%s\n' "$(gh_mit_check | sed 's/^off://' | tr '\n' ',' | sed 's/,$//')"
}

# ---------------------------------------------------------------- Suhsin (mesin sendiri, overdrive.sh)
_gh_ovd_sh() {
    for _gc in "${COMMON:-/nonexistent}/overdrive.sh" "${MODDIR:-/nonexistent}/overdrive.sh" \
               "${HSIN_MOD_DIR:-/nonexistent}/common/overdrive.sh" \
               /data/adb/modules/hsin/common/overdrive.sh; do
        [ -f "$_gc" ] && { printf '%s' "$_gc"; return 0; }
    done
    return 1
}

_gh_ovd_exists() {
    [ -f "$GH_STATE/.ovd_active" ] || [ -f "$GH_STATE/.ovd_prev" ] || [ -f "$GH_STATE/.ovd_stopped" ]
}

_gh_ovd() {   # $1=start|stop|recover  $2=pkg/alasan
    _gos=$(_gh_ovd_sh) || return 0
    HSIN_STATE_DIR="$GH_STATE" sh "$_gos" "$1" "$2" >/dev/null 2>&1
}

# ---------------------------------------------------------------- siklus hidup
# Performa stabil: inti besar tanpa deep idle selama game (nilai asli dikembalikan saat game selesai).
GH_IDLE_PREV="$GH_STATE/.gh_idle_prev"
_gh_idle_on() {
    [ -f "$GH_IDLE_PREV" ] && return 0
    [ -w /sys/devices/system/cpu/cpu6/cpuidle/state1/disable ] || return 0
    _ghi=$(tr -d '[:space:]' < /sys/devices/system/cpu/cpu6/cpuidle/state1/disable 2>/dev/null)
    _ghi7=$(tr -d '[:space:]' < /sys/devices/system/cpu/cpu7/cpuidle/state1/disable 2>/dev/null)
    echo "${_ghi:-0} ${_ghi7:-${_ghi:-0}}" > "$GH_IDLE_PREV" 2>/dev/null
    for _ghc in 6 7; do echo 1 > "/sys/devices/system/cpu/cpu$_ghc/cpuidle/state1/disable" 2>/dev/null; done
    _gh_log APPLIED "deep idle inti besar dimatikan selama game"
}
_gh_idle_off() {
    [ -f "$GH_IDLE_PREV" ] || return 0
    read -r _ghi _ghi7 < "$GH_IDLE_PREV" 2>/dev/null; rm -f "$GH_IDLE_PREV"
    case "$_ghi" in 0|1) ;; *) _ghi=0 ;; esac
    case "$_ghi7" in 0|1) ;; *) _ghi7=$_ghi ;; esac
    echo "$_ghi" > /sys/devices/system/cpu/cpu6/cpuidle/state1/disable 2>/dev/null
    echo "$_ghi7" > /sys/devices/system/cpu/cpu7/cpuidle/state1/disable 2>/dev/null
}

# ---------------------------------------------------------------- batas CPU per game (opsi cpu)
# Memakai urutan frekuensi (bukan hitungan): /system/bin/sh 32-bit tidak aman untuk frekuensi besar.
_gh_cpu_on() {
    _gcp=$(_gh_opt "$1" cpu)
    case "$_gcp" in ''|*[!0-9]*) return 0 ;; esac
    [ "$_gcp" -ge 20 ] && [ "$_gcp" -le 99 ] || return 0
    [ -f "$GH_CPU_PREV" ] && return 0
    : > "$GH_CPU_PREV.tmp" 2>/dev/null || return 0
    for _gcpp in /sys/devices/system/cpu/cpufreq/policy*; do
        [ -w "$_gcpp/scaling_max_freq" ] || continue
        _gcav=$(tr -s ' \n' ' ' < "$_gcpp/scaling_available_frequencies" 2>/dev/null)
        [ -n "$_gcav" ] || continue
        _gcl=$(printf '%s\n' $_gcav | sort -n | tr '\n' ' ')
        set -- $_gcl
        _gcn=$#; _gci=$(( ((_gcn - 1) * _gcp) / 100 )); _gck=0; _gct=""
        for _gcf in "$@"; do [ "$_gck" -eq "$_gci" ] && { _gct=$_gcf; break; }; _gck=$((_gck + 1)); done
        [ -n "$_gct" ] || continue
        printf '%s|%s\n' "$_gcpp" "$(tr -d '[:space:]' < "$_gcpp/scaling_max_freq")" >> "$GH_CPU_PREV.tmp"
        # turunkan min dulu bila lebih tinggi dari batas baru, lalu max
        _gcm=$(tr -d '[:space:]' < "$_gcpp/scaling_min_freq" 2>/dev/null)
        [ -n "$_gcm" ] && [ "$(printf '%s\n%s\n' "$_gcm" "$_gct" | sort -n | tail -n 1)" = "$_gcm" ] && [ "$_gcm" != "$_gct" ] && echo "$_gct" > "$_gcpp/scaling_min_freq" 2>/dev/null
        echo "$_gct" > "$_gcpp/scaling_max_freq" 2>/dev/null
    done
    if [ -s "$GH_CPU_PREV.tmp" ]; then
        mv -f "$GH_CPU_PREV.tmp" "$GH_CPU_PREV"
        printf '%s\n' "$_gcp" > "$GH_CPU_CAP" 2>/dev/null
        _gh_log APPLIED "batas CPU $_gcp% dipasang untuk $1"
    else
        rm -f "$GH_CPU_PREV.tmp"
    fi
}
_gh_cpu_off() {
    [ -f "$GH_CPU_PREV" ] || return 0
    rm -f "$GH_CPU_CAP"
    while IFS='|' read -r _gcpp _gcmx; do
        [ -w "$_gcpp/scaling_max_freq" ] && case "$_gcmx" in ''|*[!0-9]*) ;; *) echo "$_gcmx" > "$_gcpp/scaling_max_freq" 2>/dev/null ;; esac
    done < "$GH_CPU_PREV"
    rm -f "$GH_CPU_PREV"
    _gh_log RESTORED "batas CPU dikembalikan"
}


# ---------------------------------------------------------------- batas GPU + atur langsung saat main
# Batas GPU hanya berlaku selama game ini main (tidak disimpan): dikembalikan di gh_stop.
_gh_gpu_dir() {
    for _ggd in /sys/class/devfreq/*gpu* /sys/class/devfreq/*mali* /sys/class/devfreq/*kgsl* /sys/class/devfreq/*ged* /sys/class/devfreq/*pvr* /sys/class/devfreq/*3d0* /sys/class/kgsl/kgsl-3d0/devfreq; do
        [ -f "$_ggd/min_freq" ] && [ -w "$_ggd/max_freq" ] && [ -f "$_ggd/available_frequencies" ] && { printf '%s' "$_ggd"; return 0; }
    done
    return 1
}
_gh_gpu_off() {
    [ -f "$GH_GPU_PREV" ] || return 0
    rm -f "$GH_GPU_CAP"
    IFS='|' read -r _ggp _ggmx _ggmn < "$GH_GPU_PREV"
    # max dulu, baru min: min tidak boleh di atas max
    if [ -w "$_ggp/max_freq" ]; then
        case "$_ggmx" in ''|*[!0-9]*) ;; *) echo "$_ggmx" > "$_ggp/max_freq" 2>/dev/null ;; esac
    fi
    if [ -w "$_ggp/min_freq" ]; then
        case "$_ggmn" in ''|*[!0-9]*) ;; *) echo "$_ggmn" > "$_ggp/min_freq" 2>/dev/null ;; esac
    fi
    rm -f "$GH_GPU_PREV"
    _gh_log RESTORED "batas GPU dikembalikan"
}
_gh_gpu_on() {   # $1=persen 20..99
    _ggd=$(_gh_gpu_dir) || return 1
    _ggav=$(tr -s ' \n' ' ' < "$_ggd/available_frequencies" 2>/dev/null)
    [ -n "$_ggav" ] || return 1
    _ggl=$(printf '%s\n' $_ggav | sort -n | tr '\n' ' ')
    set -- "$1" $_ggl
    _ggp=$1; shift
    _ggn=$#; _ggi=$(( ((_ggn - 1) * _ggp) / 100 )); _ggk=0; _ggt=""
    for _ggf in "$@"; do [ "$_ggk" -eq "$_ggi" ] && { _ggt=$_ggf; break; }; _ggk=$((_ggk + 1)); done
    [ -n "$_ggt" ] || return 1
    [ -f "$GH_GPU_PREV" ] || printf '%s|%s|%s\n' "$_ggd" "$(tr -d '[:space:]' < "$_ggd/max_freq")" "$(tr -d '[:space:]' < "$_ggd/min_freq")" > "$GH_GPU_PREV" 2>/dev/null
    _ggm=$(tr -d '[:space:]' < "$_ggd/min_freq" 2>/dev/null)
    [ -n "$_ggm" ] && [ "$(printf '%s\n%s\n' "$_ggm" "$_ggt" | sort -n | tail -n 1)" = "$_ggm" ] && [ "$_ggm" != "$_ggt" ] && echo "$_ggt" > "$_ggd/min_freq" 2>/dev/null
    echo "$_ggt" > "$_ggd/max_freq" 2>/dev/null
    # baca balik: di atas target = tulisan diabaikan/ditolak kernel, jangan diakui terpasang.
    # Di bawah target dianggap terpasang (kernel bisa melaporkan batas thermal yang lebih rendah).
    _ggr=$(tr -d '[:space:]' < "$_ggd/max_freq" 2>/dev/null)
    case "$_ggr" in ''|*[!0-9]*) _ggr="" ;; esac
    if [ -z "$_ggr" ] || [ "$_ggr" -gt "$_ggt" ]; then
        _gh_log FAILED "batas GPU $_ggp% tidak diterima kernel (target $_ggt, terbaca ${_ggr:-kosong})"
        _gh_gpu_off
        return 1
    fi
    printf '%s\n' "$_ggp" > "$GH_GPU_CAP" 2>/dev/null
    _gh_log APPLIED "batas GPU $_ggp% dipasang ($_ggt Hz)"
}

# $1=pkg $2=cpu|gpu $3=persen. CPU disimpan sebagai opsi game (ikut dipakai buka berikutnya); GPU hanya sesi ini.
gh_live_set() {
    _glp="$1"; _glk="$2"; _glv="$3"
    case "$_glv" in ''|*[!0-9]*) echo "ERROR: nilai = angka persen"; return 1 ;; esac
    [ "$_glv" -ge 20 ] && [ "$_glv" -le 100 ] || { echo "ERROR: persen 20 sampai 100"; return 1; }
    _glact=0; [ "$(cat "$GH_MARK" 2>/dev/null)" = "$_glp" ] && _glact=1
    case "$_glk" in
        cpu)
            [ "$_glact" = 1 ] && _gh_cpu_off
            gh_opt_set "$_glp" cpu "$_glv" >/dev/null || return 1
            if [ "$_glact" = 1 ]; then
                [ "$_glv" -lt 100 ] && _gh_cpu_on "$_glp"
                echo "OK: batas CPU $_glv% langsung dipasang"
            else
                echo "OK: batas CPU $_glv% tersimpan, berlaku saat game dibuka"
            fi ;;
        gpu)
            [ "$_glact" = 1 ] || { echo "ERROR: game tidak sedang main"; return 1; }
            if [ "$_glv" -ge 100 ]; then _gh_gpu_off; echo "OK: batas GPU dilepas"
            else _gh_gpu_on "$_glv" && echo "OK: batas GPU $_glv% dipasang sampai game ditutup" || { echo "ERROR: GPU HP ini tidak menerima batas itu"; return 1; }; fi ;;
        *) echo "ERROR: kunci = cpu|gpu"; return 1 ;;
    esac
}

# Pin thread render game ke core besar (taskset). DEFAULT MATI: app.conf PIN_RENDER=on. Hanya bila thread render
# JELAS: tepat satu thread khusus mesin game (UnityGfxDevice/RHIThread/RenderingThread), atau bila tidak ada,
# tepat satu RenderThread HWUI. Nol atau lebih dari satu = dilewati (tidak menebak). Tanpa core besar yang jelas
# (semua core sama cepat) juga dilewati. Pin hilang sendiri saat proses game mati; tidak ada yang perlu dipulihkan.
_gh_pin_render() {   # $1=pkg
    [ "$(_gh_conf PIN_RENDER off)" = "on" ] || return 0
    command -v taskset >/dev/null 2>&1 || return 0
    _ghn_pr="${HSIN_PROC:-/proc}"
    if [ -f "$GH_PIN" ]; then
        _ghn_old=""; read -r _ghn_pid _ghn_old < "$GH_PIN" 2>/dev/null
        [ -n "$_ghn_old" ] && [ -d "$_ghn_pr/$_ghn_pid/task/$_ghn_old" ] && return 0
        rm -f "$GH_PIN"
    fi
    _ghn_pid=$(pidof "$1" 2>/dev/null | cut -d' ' -f1)
    case "$_ghn_pid" in ''|*[!0-9]*) return 0 ;; esac
    _ghn_eng=""; _ghn_ne=0; _ghn_hw=""; _ghn_nh=0
    for _ghn_t in "$_ghn_pr/$_ghn_pid"/task/*; do
        [ -r "$_ghn_t/comm" ] || continue
        _ghn_tid=${_ghn_t##*/}
        read -r _ghn_c < "$_ghn_t/comm" 2>/dev/null
        case "$_ghn_c" in
            UnityGfxDevice*|RHIThread*|RenderingThread*) _ghn_eng=$_ghn_tid; _ghn_ne=$((_ghn_ne + 1)) ;;
            RenderThread) _ghn_hw=$_ghn_tid; _ghn_nh=$((_ghn_nh + 1)) ;;
        esac
    done
    _ghn_tid=""
    if [ "$_ghn_ne" -eq 1 ]; then _ghn_tid=$_ghn_eng
    elif [ "$_ghn_ne" -eq 0 ] && [ "$_ghn_nh" -eq 1 ]; then _ghn_tid=$_ghn_hw
    else
        _gh_log INFO "pin thread render dilewati untuk $1: thread tidak jelas (mesin=$_ghn_ne render=$_ghn_nh)"
        return 0
    fi
    # core besar = core dengan cpuinfo_max_freq tertinggi; kalau semua sama, tidak ada "besar"
    _ghn_max=0; _ghn_min=999999999; _ghn_mask=0
    for _ghn_f in "${SYSFS_CPU_PREFIX:-/sys/devices/system/cpu}"/cpu[0-9]*/cpufreq/cpuinfo_max_freq; do
        [ -r "$_ghn_f" ] || continue
        read -r _ghn_v < "$_ghn_f" 2>/dev/null
        _gh_num "$_ghn_v" || continue
        [ "$_ghn_v" -gt "$_ghn_max" ] && _ghn_max=$_ghn_v
        [ "$_ghn_v" -lt "$_ghn_min" ] && _ghn_min=$_ghn_v
    done
    if [ "$_ghn_max" -le "$_ghn_min" ]; then
        _gh_log INFO "pin thread render dilewati untuk $1: tidak ada core besar yang jelas"
        return 0
    fi
    for _ghn_f in "${SYSFS_CPU_PREFIX:-/sys/devices/system/cpu}"/cpu[0-9]*/cpufreq/cpuinfo_max_freq; do
        [ -r "$_ghn_f" ] || continue
        read -r _ghn_v < "$_ghn_f" 2>/dev/null
        [ "$_ghn_v" = "$_ghn_max" ] || continue
        _ghn_n=${_ghn_f%/cpufreq/*}; _ghn_n=${_ghn_n##*/cpu}
        _gh_num "$_ghn_n" || continue
        _ghn_mask=$((_ghn_mask | (1 << _ghn_n)))
    done
    [ "$_ghn_mask" -gt 0 ] || return 0
    _ghn_hex=$(printf '%x' "$_ghn_mask")
    if taskset -p "$_ghn_hex" "$_ghn_tid" >/dev/null 2>&1; then
        printf '%s %s\n' "$_ghn_pid" "$_ghn_tid" > "$GH_PIN" 2>/dev/null
        _gh_log APPLIED "pin thread render $_ghn_tid ($1) ke core besar mask 0x$_ghn_hex"
    else
        _gh_log WARN "taskset gagal untuk thread render $_ghn_tid ($1)"
    fi
}

gh_start() {
    printf '%s\n' "$1" > "$GH_MARK" 2>/dev/null
    if [ ! -f "$GH_STATE/.perf_stable_v1" ]; then printf '' > "$GH_STATE/GAME_DND_ON" 2>/dev/null; printf '' > "$GH_STATE/.perf_stable_v1" 2>/dev/null; fi
    _gh_idle_on
    rm -f "$GH_PEND"
    _gh_log INFO "game aktif: $1"
    _gh_prio_apply "$1"
    _gh_now > "$GH_PRIO_T" 2>/dev/null
    _gh_dnd_on "$1"
    [ "$(_gh_opt "$1" LITE)" = "1" ] || _gh_refresh_on "$1"
    # Suhsin otomatis untuk game ini (opsi OVD=on); mode ringan menimpa.
    if [ "$(_gh_opt "$1" OVD)" = "on" ] && [ "$(_gh_opt "$1" LITE)" != "1" ]; then
        _gh_ovd start "$1"
    fi
    _gh_cpu_on "$1"
    _gh_screen_on "$1"
    _gh_gm_on "$1"
    _gh_preload "$1"
    command -v mf_start_clean >/dev/null 2>&1 && mf_start_clean "$1"
    [ "$(_gh_conf LATENCY_SENS on)" = "off" ] || { command -v gb_latsens_on >/dev/null 2>&1 && gb_latsens_on; }
    _gh_pin_render "$1"
}

gh_stop() {
    _ghs=$(cat "$GH_MARK" 2>/dev/null)
    rm -f "$GH_MARK" "$GH_PEND" "$GH_PRIO_T" "$GH_PIN"
    # Puncak bebas (_all) tidak terikat game: hanya Puncak milik game ini yang ikut ditutup.
    if _gh_ovd_exists && [ "$(sed -n '1p' "$GH_STATE/.ovd_active" 2>/dev/null)" != "_all" ]; then _gh_ovd stop "game selesai"; fi
    _gh_screen_off
    _gh_cpu_off
    _gh_gpu_off
    _gh_dnd_off
    _gh_idle_off
    _gh_refresh_off
    _gh_render_restore
    _gh_angle_restore
    command -v gb_latsens_off >/dev/null 2>&1 && gb_latsens_off
    _gh_gm_off
    [ -n "$_ghs" ] && _gh_log INFO "game selesai: $_ghs"
    return 0
}

gh_recover() {
    gh_stop
}

# $1 = package di foreground, $2 = profil dari game_profile_map (kosong = bukan game)
gh_foreground() {
    _ghf_pkg="$1"
    if [ -n "$2" ]; then
        rm -f "$GH_PEND"
        _ghf_cur=$(cat "$GH_MARK" 2>/dev/null)
        if [ "$_ghf_cur" != "$_ghf_pkg" ]; then
            [ -n "$_ghf_cur" ] && gh_stop
            gh_start "$_ghf_pkg"
        fi
        return 0
    fi
    [ -f "$GH_MARK" ] || return 0
    [ -f "$GH_PEND" ] || _gh_now > "$GH_PEND" 2>/dev/null
    return 0
}

gh_tick() {
    # Tanpa $( ): subshell = satu proses baru (~20 ms) tiap tick.
    if command -v monitor_epoch_now >/dev/null 2>&1; then
        monitor_epoch_now; _ght_now=$MONITOR_NOW
    else
        _ght_now=$(_gh_now)
    fi
    _gh_num "$_ght_now" || return 0
    # Penjaga Suhsin mati tapi uperf/fas-rs masih beku atau frekuensi masih terkunci: pulihkan.
    if _gh_ovd_exists; then
        _gop=""; [ -r "$GH_STATE/.ovd_pid" ] && read -r _gop < "$GH_STATE/.ovd_pid" 2>/dev/null
        if ! _gh_num "$_gop" || [ ! -d "/proc/$_gop" ]; then _gh_ovd recover; fi
    fi
    if [ -f "$GH_GM_REARM" ]; then
        _ght_rp=""; read -r _ght_rp < "$GH_GM_REARM" 2>/dev/null
        case "$_ght_rp" in
            ''|*[!A-Za-z0-9._]*) rm -f "$GH_GM_REARM" ;;
            *) pidof "$_ght_rp" >/dev/null 2>&1 || { rm -f "$GH_GM_REARM"; gh_rearm_or_unarm "$_ght_rp"; } ;;
        esac
    fi
    if [ -f "$GH_MARK" ]; then
        _ght_m=""; read -r _ght_m < "$GH_MARK" 2>/dev/null
        command -v mf_relief_tick >/dev/null 2>&1 && mf_relief_tick "$_ght_m"
        if [ -f "$GH_PEND" ]; then
            _ght_p=""; read -r _ght_p < "$GH_PEND" 2>/dev/null
            if _gh_num "$_ght_p" && [ $((_ght_now - _ght_p)) -ge "$(_gh_grace)" ]; then
                gh_stop
                return 0
            fi
        fi
        _ght_l=""
        [ -r "$GH_PRIO_T" ] && read -r _ght_l < "$GH_PRIO_T" 2>/dev/null
        _gh_num "$_ght_l" || _ght_l=0
        if [ $((_ght_now - _ght_l)) -ge "$GH_PRIO_EVERY" ]; then
            _gh_prio_apply "$_ght_m"
            _gh_pin_render "$_ght_m"   # thread render bisa lahir belakangan; murah bila sudah terpin atau PIN_RENDER mati
            echo "$_ght_now" > "$GH_PRIO_T" 2>/dev/null
        fi
        return 0
    fi
    # Tidak ada game aktif tapi ada sisa state (monitor mati mendadak, peluncuran tanpa masuk game)
    if [ -f "$GH_DND_PREV" ] || [ -f "$GH_REF_PREV" ] || [ -f "$GH_SF_MARK" ]; then
        gh_stop
    fi
    # layar: peluncuran yang tidak pernah masuk game, atau pemulihan yang tadi gagal
    if [ -f "$GH_SCR_PREV" ]; then
        _ght_s=""; read -r _ght_s < "$GH_SCR_PREV" 2>/dev/null
        _ght_s=${_ght_s##*\|}
        if ! _gh_num "$_ght_s" || [ $((_ght_now - _ght_s)) -ge "$GH_RENDER_TIMEOUT" ]; then
            _gh_screen_off
        fi
    fi
    if [ -f "$GH_REND_PREV" ]; then
        _ght_r=$(sed -n '1p' "$GH_REND_PREV" 2>/dev/null)
        _ght_r=${_ght_r#*\|}
        if _gh_num "$_ght_r" && [ $((_ght_now - _ght_r)) -ge "$GH_RENDER_TIMEOUT" ]; then
            _gh_render_restore
        fi
    fi
    # Peluncuran yang tidak pernah masuk foreground: ANGLE dan Game Mode override dibuang setelah timeout yang sama
    if [ -f "$GH_ANGLE_PREV" ]; then
        _ght_a=$(sed -n '1p' "$GH_ANGLE_PREV" 2>/dev/null)
        _ght_a=${_ght_a#*\|}; _ght_a=${_ght_a#*\|}
        if _gh_num "$_ght_a" && [ $((_ght_now - _ght_a)) -ge "$GH_RENDER_TIMEOUT" ]; then
            _gh_angle_restore
        fi
    fi
    if [ -f "$GH_GM_MARK" ]; then
        _ght_g=$(sed -n '1p' "$GH_GM_MARK" 2>/dev/null)
        _ght_g=${_ght_g#*\|}
        if _gh_num "$_ght_g" && [ $((_ght_now - _ght_g)) -ge "$GH_RENDER_TIMEOUT" ]; then
            _gh_gm_off
        fi
    fi
    return 0
}
