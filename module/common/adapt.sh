#!/system/bin/sh
# HSIN ADAPT - beban adaptif untuk semua aplikasi (ide "adaptasi tanpa batas").
#
# Ringkas:
#   - Modul mengukur kondisi nyata: kelancaran layar, tekanan CPU/IO, sisa RAM,
#     dan suhu. Bukan nama aplikasi, bukan daftar tetap.
#   - Tiap aplikasi punya catatan sendiri (adapt/<paket>.conf), dan catatan itu
#     DIGABUNG dari sesi ke sesi (satu baris per aplikasi, bukan per sesi).
#   - Tersendat terus -> beban naik. Lancar terus -> beban turun. 4 tingkat.
#   - Beban = parameter Mali kbase (domain milik modul). Batas tertinggi:
#     game 3, aplikasi biasa 2.
#   - Berhenti menaikkan bila suhu >= 50 C atau baterai <= 10%.
#   - Bantuan dilepas saat pindah aplikasi, layar mati, atau aplikasi ditutup.
#   - Bank/e-wallet dan kamera tidak disentuh. Saat ada panggilan, modul diam.
#
# Penulis kbase tetap satu: gb_kbase_apply() di gameboost.sh. Saat game,
# gameboost yang memulihkan nilai asli; di luar game, adapt.sh menyimpan dan
# memulihkan sendiri.

AD_DIR="${HSIN_CONF_DIR:-/data/adb/hsin}/adapt"
AD_STATE="${HSIN_CONF_DIR:-/data/adb/hsin}"
# Dir common/ yang benar. monitor.sh mengeset MODDIR=.../common, service.sh
# mengeset MODDIR=akar modul, jadi jangan langsung tempel "/common" ke MODDIR.
AD_COMMON="${AD_COMMON:-${MODDIR:-/data/adb/modules/hsin}/common}"
[ -f "$AD_COMMON/hsinctl.sh" ] || AD_COMMON="${MODDIR:-/data/adb/modules/hsin}"
# AI (ai.sh): tingkat awal dari bukti + prediksi panas. Tanpa berkas itu perilaku lama.
AI_ON=0
[ -f "$AD_COMMON/ai.sh" ] && . "$AD_COMMON/ai.sh" 2>/dev/null
AD_TARGET_P1="${AD_TARGET_P1:-20}"
AD_AVG_MIN="${AD_AVG_MIN:-15}"
AD_STALL_JANK="${AD_STALL_JANK:-300}"
AD_STALL_LOADING="${AD_STALL_LOADING:-1500}"   # jeda >= ini = loading/pindah area, bukan render
AD_P1_RATIO="${AD_P1_RATIO:-65}"     # 1% low < 65% rata-rata = frame pacing patah
AD_PSI_CPU="${AD_PSI_CPU:-60}"
AD_PSI_IO="${AD_PSI_IO:-20}"
AD_MEM_MIN_KB="${AD_MEM_MIN_KB:-400000}"
AD_TEMP_MAX="${AD_TEMP_MAX:-48000}"   # 48 C: berhenti menaikkan beban
AD_TEMP_CRIT="${AD_TEMP_CRIT:-50000}" # 50 C: langsung turunkan beban
# Suhu otak HP (thermal zone) dipakai sebagai pengaman tambahan: sensor baterai
# jarang naik di atas 42 C walau SoC sudah 69 C, jadi tanpa ini penahan panas
# tidak pernah bekerja saat main lama.
AD_SOC_USER_MAX="${AD_SOC_MAX:-}"; AD_SOC_USER_CRIT="${AD_SOC_CRIT:-}"
AD_SOC_MAX="${AD_SOC_MAX:-70000}"     # berhenti menaikkan beban (diganti ad_soc_limits dari trip point)
AD_SOC_CRIT="${AD_SOC_CRIT:-75000}"   # langsung turunkan beban
AD_BATT_MIN="${AD_BATT_MIN:-15}"
AD_RAISE_SECS="${AD_RAISE_SECS:-15}"
AD_LOWER_SECS="${AD_LOWER_SECS:-60}"
AD_MAX_RAISE="${AD_MAX_RAISE:-2}"     # maksimal kenaikan per sesi
AD_RAISE_RESET="${AD_RAISE_RESET:-600}"  # tiap 10 menit main: jatah naik diisi ulang
AD_LOAD_FPS="${AD_LOAD_FPS:-10}"         # jendela dengan FPS rata-rata di bawah ini = kandidat loading
AD_LOAD_LIMIT_DEF="${AD_LOAD_LIMIT_DEF:-60}"   # batas awal (dtk): lebih lama dari ini dianggap drop sungguhan
AD_LOAD_MIN_LEARN="${AD_LOAD_MIN_LEARN:-15}"   # rentang rendah >= ini (dtk) dipelajari sebagai loading game itu
AD_FIRST_WARM="${AD_FIRST_WARM:-300}"          # sesi pertama game: shader dibangun, abaikan 5 menit awal
AD_WARM_SECS="${AD_WARM_SECS:-90}"     # awal sesi game: loading tidak memakai jatah naik
AD_FPS_HOLD="${AD_FPS_HOLD:-92}"       # 1% low harus >= 92% kandidat FPS supaya dinilai sanggup
AD_CHG_GAP="${AD_CHG_GAP:-30}"        # jeda minimal antar perubahan beban
AD_SAMP_GAP="${AD_SAMP_GAP:-10}"       # satu sampel statistik per jendela ukur 10 dtk (fpsd), bukan tiap tick
AD_HIST_MAX="${AD_HIST_MAX:-2000}"     # riwayat dibatasi: lebih dari ini diskalakan, rata-rata dan persen tetap
AD_MIGRATE="${AD_MIGRATE:-1}"          # 0 = jangan migrasi data lama (uji)
AD_LAST_SAMP_TS=0
AD_SAVE_EVERY="${AD_SAVE_EVERY:-60}"   # simpan sampel tiap 60 dtk supaya crash/reboot tidak menghilangkannya
AD_LAST_SAVE_TS=0
AD_EVAL_N="${AD_EVAL_N:-4}"           # sampel minimal sebelum menilai kenaikan
AD_HELP_JR="${AD_HELP_JR:-100}"       # jank <= 100/1000 = sudah cukup lancar
AD_NONGAME_MAX="${AD_NONGAME_MAX:-1}"
AD_GAME_LOWER="${AD_GAME_LOWER:-1}"   # 1: beban game boleh turun saat sudah lancar
AD_CHG_MAX="${AD_CHG_MAX:-2}"       # batas beban saat mengisi daya

# Nilai kbase per beban: "boost poll upthreshold". Beban 0 = nilai bawaan
# kernel di HP uji (0/8/88), jadi beban 0 berarti tidak mengubah apa pun.
AD_KBASE_0="0 8 88"
AD_KBASE_1="0 4 75"
AD_KBASE_2="1 2 55"
AD_KBASE_3="1 1 30"

AD_PKG=""
AD_BEBAN=""
AD_BKEY=beban
AD_IS_GAME=0
AD_LEAVE_T0=0                          # detik saat game ditinggalkan (0 = game masih di depan)
AD_GRACE_SEC="${HSIN_AD_GRACE:-25}"    # grace keluar game: 20-30 dtk (tarik notifikasi, pindah app sebentar)
AD_OPEN=0
AD_KBASE_OWN=0
AD_KB_SAVE1=""
AD_KB_SAVE2=""
AD_KB_SAVE3=""
AD_LAST_TS=0
AD_OPEN_TS=0
AD_LAST_RESET=0
AD_LAST_CHG=0
AD_RAISE_N=0
AD_PREV_JR=-1    # jank per 1000 sampel sebelum kenaikan terakhir
AD_WN=0          # sampel jendela sejak perubahan beban terakhir
AD_WJ=0          # sampel jendela yang tersendat
AD_GOT_SAMPLE=0  # sesi ini sudah mencatat minimal satu sampel
AD_NOSAMP_WARN=0 # peringatan "tanpa sampel" sudah dicetak sesi ini
AD_FPS_TRIED=0   # batas FPS sudah dipilih sesi ini
AD_TRIED_LVL=""  # tingkat hasil kenaikan yang sedang dinilai
AD_HELP_LVL=0    # tingkat tertinggi yang terbukti menolong sesi ini
AD_BAD_LVL=0     # tingkat yang terbukti tidak menolong sesi ini
AD_JANK_SECS=0
AD_CALM_SECS=0
AD_SN=0
AD_SS=0
AD_SJ=0
AD_SMIN=""
AD_SSTALL=0
AD_SA=0; AD_SNA=0               # jumlah FPS rata-rata jendela dan banyaknya (untuk fps_avg)
AD_SESS_N=0; AD_SESS_SA=0; AD_SESS_SJ=0   # ringkasan sesi (tidak ikut direset saat simpan berkala)
AD_LRUN=0; AD_LLIM=0; AD_LREAL=0; AD_LTAIL=0; AD_LOADSECS=0; AD_WARM_EFF=90
AD_LAST_MENTOK=0

# Hsin memegang frekuensi CPU/GPU selama game (spek "Adapt pengendali penuh").
# Penanda .adapt_own = Adapt satu-satunya penulis frekuensi; nilai asli di
# .adapt_prev; pid uperf/fas-rs yang dibekukan di .adapt_stopped.
AD_CPUFREQ="${HSIN_SYS_CPUFREQ:-/sys/devices/system/cpu/cpufreq}"
AD_DEVFREQ="${HSIN_SYS_DEVFREQ:-/sys/class/devfreq}"
AD_OWN_FILE="$AD_STATE/.adapt_own"
AD_OWN_PREV="$AD_STATE/.adapt_prev"
AD_OWN_STOP="$AD_STATE/.adapt_stopped"
AD_OWN=0         # 1 = sesi ini memegang frekuensi
AD_LCP=0         # lantai CPU sekarang (persen)
AD_LGPU=0        # lantai GPU sekarang (persen)
AD_OWN_LAST=0    # epoch perubahan lantai terakhir
AD_OWN_N=0       # jumlah perubahan lantai sesi ini
AD_OWN_FZ_TS=0   # epoch terakhir memeriksa pid yang lahir ulang
AD_OWN_T0=0      # epoch awal sesi memegang frekuensi
AD_OWN_HOLD=""   # persen lantai yang sedang ditahan (supaya log tidak berulang)
AD_OWN_UNK=0     # sudah memakai satu kenaikan saat suhu tidak terbaca

ad_log() {
    if type monitor_log >/dev/null 2>&1; then
        monitor_log "ADAPT" "$1"
    else
        printf '[%s] [ADAPT] %s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || date)" "$1" \
            >> "${HSIN_LOG_FILE:-/data/adb/hsin/hsin.log}" 2>/dev/null
    fi
}

ad_cget() {   # $1=pkg $2=key
    _acg=""
    if [ -r "$AD_DIR/$1.conf" ]; then
        while IFS= read -r _acgl || [ -n "$_acgl" ]; do
            case "$_acgl" in "$2="*) _acg=${_acgl#*=} ;; esac   # baris terakhir menang
        done < "$AD_DIR/$1.conf"
    fi
    # Buang spasi kiri-kanan (nilai ditulis dengan angka, tapi berkas bisa diedit tangan)
    _acg=${_acg#"${_acg%%[![:space:]]*}"}
    _acg=${_acg%"${_acg##*[![:space:]]}"}
    echo -n "$_acg"
}

ad_cset() {   # $1=pkg $2=key $3=val  (ganti satu baris, sisanya tetap)
    [ -d "$AD_DIR" ] || mkdir -p "$AD_DIR" 2>/dev/null
    _f="$AD_DIR/$1.conf"
    _at="$_f.tmp.$$"
    : > "$_at"
    if [ -r "$_f" ]; then
        while IFS= read -r _asl || [ -n "$_asl" ]; do
            case "$_asl" in "$2="*) continue ;; esac   # baris lama dibuang
            echo "$_asl" >> "$_at"
        done < "$_f"
    fi
    echo "$2=$3" >> "$_at"
    mv -f "$_at" "$_f" 2>/dev/null
}

ad_kbase_set() {   # $1=beban -> titip ke gameboost (satu penulis)
    case "$1" in
        0) _kv=$AD_KBASE_0 ;;
        1) _kv=$AD_KBASE_1 ;;
        2) _kv=$AD_KBASE_2 ;;
        3) _kv=$AD_KBASE_3 ;;
        *) return 0 ;;
    esac
    GB_KBASE_BOOST=${_kv%% *}
    _rest=${_kv#* }
    GB_KBASE_POLL=${_rest%% *}
    GB_KBASE_UP=${_rest##* }
}

# ---- Hsin memegang frekuensi: simpan asli, bekukan uperf/fas-rs, pulihkan ----
ad_rd() { _adv=""; [ -r "$1" ] && read -r _adv < "$1" 2>/dev/null; printf '%s' "$_adv"; }
ad_wr() { echo "$2" > "$1" 2>/dev/null; }

ad_own_enabled() {   # sakelar: file ADAPT_OWN berisi "off" = mati
    [ "$(cat "$AD_STATE/ADAPT_OWN" 2>/dev/null | tr -d '[:space:]')" != "off" ]
}

ad_gpu_dir() {
    for _agd in "$AD_DEVFREQ"/*gpu* "$AD_DEVFREQ"/*mali* "$AD_DEVFREQ"/*kgsl* "$AD_DEVFREQ"/*ged* "$AD_DEVFREQ"/*pvr* "$AD_DEVFREQ"/*3d0*; do
        [ -f "$_agd/min_freq" ] && [ -f "$_agd/max_freq" ] && [ -f "$_agd/available_frequencies" ] && { printf '%s' "$_agd"; return 0; }
    done
    return 1
}

# Batas per game dari gamehooks (opsi cpu / batas GPU). $1 = direktori policy atau GPU -> max sebelum dibatasi;
# status 1 = tidak sedang dibatasi. Selama dibatasi, Adapt tidak menulis max dan lantainya dijepit di bawahnya.
ad_cap_asli() {
    case "${1##*/}" in policy*) _cap_f="$AD_STATE/.gh_cpucap_prev" ;; *) _cap_f="$AD_STATE/.gh_gpucap_prev" ;; esac
    [ -f "$_cap_f" ] || return 1
    while IFS='|' read -r _cap_d _cap_m _cap_x || [ -n "$_cap_d" ]; do
        [ "${_cap_d##*/}" = "${1##*/}" ] && { printf '%s' "$_cap_m"; return 0; }
    done < "$_cap_f"
    return 1
}

ad_own_freeze() {   # bekukan uperf/fas-rs; pid yang lahir ulang ikut dibekukan
    # Daftar ditulis (tmp+mv) SEBELUM kill -STOP: kalau monitor mati di antaranya, pid sudah
    # tercatat dan dilanjutkan oleh ad_own_thaw. Urutan lama (STOP lalu tulis) bisa
    # meninggalkan proses beku yang tidak ada di daftar mana pun.
    _owz=$(cat "$AD_OWN_STOP" 2>/dev/null)
    _own_new=""
    for _own in uperf fas-rs; do
        for _owp in $(pidof "$_own" 2>/dev/null); do
            case " $_owz " in *" $_owp "*) continue ;; esac
            _owz="$_owz $_owp"; _own_new="$_own_new $_owp"
        done
    done
    [ -n "$_own_new" ] || return 0
    printf '%s\n' "$_owz" > "$AD_OWN_STOP.tmp" 2>/dev/null && mv -f "$AD_OWN_STOP.tmp" "$AD_OWN_STOP" 2>/dev/null || return 0
    for _owp in $_own_new; do kill -STOP "$_owp" 2>/dev/null; done
}

ad_own_mark() {   # penanda: paket, epoch mulai, lantai CPU/GPU sekarang (dibaca hsinctl status)
    [ -f "$AD_OWN_FILE" ] || return 0
    printf '%s\n%s\n%s/%s\n' "$AD_PKG" "${AD_OWN_T0:-0}" "$AD_LCP" "$AD_LGPU" > "$AD_OWN_FILE.tmp" 2>/dev/null \
        && mv -f "$AD_OWN_FILE.tmp" "$AD_OWN_FILE" 2>/dev/null
}

ad_own_thaw() {
    # Suhsin yang membeku ulang memegang pid-nya sendiri; ENGINE_MODE=off membekukan permanen.
    if [ ! -f "$AD_STATE/.ovd_stopped" ] && [ "$(cat "$AD_STATE/ENGINE_MODE" 2>/dev/null | tr -d '[:space:]')" != "off" ]; then
        # Pid di daftar plus pid uperf/fas-rs yang hidup sekarang: CONT pada proses yang
        # tidak beku tidak berbuat apa-apa, jadi aman dan menutup sisa dari crash.
        for _owp in $(cat "$AD_OWN_STOP" 2>/dev/null) $(pidof uperf fas-rs 2>/dev/null); do kill -CONT "$_owp" 2>/dev/null; done
    fi
    rm -f "$AD_OWN_STOP" "$AD_OWN_STOP.tmp"
}

# hsind mode aktif dan prosesnya hidup = dia satu-satunya penulis frekuensi.
hsind_aktif() {
    _hs="${HSIN_STATE_DIR:-/data/adb/hsin}"
    [ -f "$_hs/hsind.live" ] && [ -r "$_hs/hsind.pid" ] || return 1
    read -r _hp _hr < "$_hs/hsind.pid"
    [ -n "$_hp" ] && [ -r "/proc/$_hp/cmdline" ] || return 1
    case "$(tr '\000' ' ' < "/proc/$_hp/cmdline" 2>/dev/null)" in *hsind*) return 0 ;; esac
    return 1
}

# Nilai sebelum GameBoost (dicatat _gb_snap_pre): dipakai supaya lantai boost tidak tersimpan sebagai "asli".
ad_pre() {   # $1=dir $2=min|max -> nilai sebelum boost (status 1 bila tidak ada)
    [ -f "$AD_STATE/.gb_pre" ] || return 1
    while IFS='|' read -r _apd _apmn _apmx; do
        [ "${_apd##*/}" = "${1##*/}" ] || continue
        case "$2" in min) _apv=$_apmn ;; *) _apv=$_apmx ;; esac
        case "$_apv" in ''|*[!0-9]*) return 1 ;; esac
        printf '%s' "$_apv"; return 0
    done < "$AD_STATE/.gb_pre"
    return 1
}
ad_own_on() {   # $1=pkg; return 0 = Hsin memegang frekuensi sesi ini
    [ "$AD_OWN" = "1" ] && return 0
    ad_own_enabled || return 1
    hsind_aktif && return 1
    [ -f "$AD_STATE/.ovd_active" ] && return 1
    # Proses game sudah mati (mis. Suhsin baru memulihkan, depan belum ter-update): jangan bekukan apa pun.
    [ -n "$(pidof "$1" 2>/dev/null)" ] || return 1
    # sisa sesi lama (crash): pulihkan dulu supaya nilai asli yang tersimpan benar
    if [ -f "$AD_OWN_FILE" ] || [ -f "$AD_OWN_PREV" ] || [ -f "$AD_OWN_STOP" ]; then ad_own_off recover; fi
    printf '' > "$AD_OWN_PREV.tmp" 2>/dev/null || { ad_log "[OWN] gagal menyimpan nilai asli, jalan seperti biasa"; return 1; }
    _owok=0
    for _owd in "$AD_CPUFREQ"/policy*; do
        [ -f "$_owd/scaling_min_freq" ] && [ -f "$_owd/scaling_max_freq" ] || continue
        [ -w "$_owd/scaling_min_freq" ] && [ -w "$_owd/scaling_max_freq" ] && _owok=1
        _owx=$(ad_cap_asli "$_owd") || _owx=$(ad_pre "$_owd" max) || _owx=$(ad_rd "$_owd/scaling_max_freq")
        _owmn=$(ad_pre "$_owd" min) || _owmn=$(ad_rd "$_owd/scaling_min_freq")
        printf 'cpu|%s|%s|%s\n' "$_owd" "$_owmn" "$_owx" >> "$AD_OWN_PREV.tmp"
    done
    if _owg=$(ad_gpu_dir); then
        _owx=$(ad_cap_asli "$_owg") || _owx=$(ad_pre "$_owg" max) || _owx=$(ad_rd "$_owg/max_freq")
        _owmn=$(ad_pre "$_owg" min) || _owmn=$(ad_rd "$_owg/min_freq")
        printf 'gpu|%s|%s|%s\n' "$_owg" "$_owmn" "$_owx" >> "$AD_OWN_PREV.tmp"
    fi
    if [ "$_owok" != "1" ]; then
        rm -f "$AD_OWN_PREV.tmp"
        ad_log "[OWN] node frekuensi CPU tidak bisa ditulis, jalan seperti biasa (tabel profil + gameboost)"
        return 1
    fi
    mv -f "$AD_OWN_PREV.tmp" "$AD_OWN_PREV" 2>/dev/null
    rm -f "$AD_STATE/.gb_pre"   # sudah dipakai
    AD_OWN_T0=$(date +%s 2>/dev/null)
    printf '%s\n%s\n0/0\n' "$1" "$AD_OWN_T0" > "$AD_OWN_FILE" 2>/dev/null
    ad_own_freeze
    AD_OWN=1; AD_LCP=0; AD_LGPU=0; AD_OWN_LAST=0; AD_OWN_N=0; AD_OWN_HOLD=""; AD_OWN_UNK=0
    AD_OWN_FZ_TS=$(date +%s 2>/dev/null)
    ad_log "[OWN] mulai $1 lantai=0/0"
    return 0
}

ad_own_off() {   # $1=alasan (opsional); pulihkan nilai asli, lanjutkan uperf/fas-rs, hapus penanda
    _owsaw=$AD_OWN
    if [ -f "$AD_OWN_PREV" ]; then
        while IFS='|' read -r _owt _owd _owmn _owmx; do
            [ -n "$_owd" ] && [ -d "$_owd" ] || continue
            ad_cap_asli "$_owd" >/dev/null && _owmx=""   # batas per game masih berlaku: jangan dilepas
            case "$_owt" in
                cpu) case "$_owmn" in ''|*[!0-9]*) ;; *) ad_wr "$_owd/scaling_min_freq" "$_owmn" ;; esac   # turunkan min dulu, baru max
                     case "$_owmx" in ''|*[!0-9]*) ;; *) ad_wr "$_owd/scaling_max_freq" "$_owmx" ;; esac ;;
                gpu) case "$_owmn" in ''|*[!0-9]*) ;; *) ad_wr "$_owd/min_freq" "$_owmn" ;; esac
                     case "$_owmx" in ''|*[!0-9]*) ;; *) ad_wr "$_owd/max_freq" "$_owmx" ;; esac ;;
            esac
        done < "$AD_OWN_PREV"
    fi
    ad_own_thaw
    rm -f "$AD_OWN_FILE" "$AD_OWN_PREV"
    if [ "$_owsaw" = "1" ] || [ "${1:-}" = "recover" ]; then
        _owtm=$(ad_temp_mc); case "$_owtm" in ''|*[!0-9]*) _owtm=0 ;; esac
        ad_log "[OWN] selesai ${AD_PKG:-sisa lama} (${AD_OWN_N} perubahan, suhu $((_owtm / 1000))C)${1:+ [$1]}"
    fi
    AD_OWN=0; AD_LCP=0; AD_LGPU=0; AD_OWN_LAST=0; AD_OWN_N=0
}

ad_own_recover() {   # penanda tanpa sesi terbuka = sisa lama (crash/monitor mulai ulang)
    [ "$AD_OPEN" = "1" ] || rm -f "$AD_STATE/.adapt_now" 2>/dev/null   # penanda sesi lama (APK membaca)
    [ "$AD_OWN" = "1" ] && return 0
    [ -f "$AD_OWN_FILE" ] || [ -f "$AD_OWN_PREV" ] || [ -f "$AD_OWN_STOP" ] || return 0
    ad_own_off recover
}

# ---- lantai CPU/GPU dari beban (semua angka dari daftar frekuensi HP) ----
ad_own_pct() {   # beban -> persen lantai; 0 = tidak menulis lantai (biarkan kernel)
    case "$1" in 1) printf 50 ;; 2) printf 70 ;; 3) printf 90 ;; *) printf 0 ;; esac
}

# $1=persen $2=direktori policy CPU atau devfreq GPU -> frekuensi tersedia terkecil
# yang >= persen dari frekuensi tertinggi. Amplop: tidak di bawah cpuinfo_min_freq
# dan tidak di atas cpuinfo_max_freq (bila node itu ada).
ad_own_floor() {
    _ofd=$2
    _ofl=$(cat "$_ofd/scaling_available_frequencies" 2>/dev/null)
    [ -n "$_ofl" ] || _ofl=$(cat "$_ofd/available_frequencies" 2>/dev/null)
    _ofhi=$(ad_rd "$_ofd/cpuinfo_max_freq"); _oflo=$(ad_rd "$_ofd/cpuinfo_min_freq")
    case "$_ofhi" in ''|*[!0-9]*) _ofhi="" ;; esac
    case "$_oflo" in ''|*[!0-9]*) _oflo="" ;; esac
    _ofmax=""
    for _off in $_ofl; do
        case "$_off" in ''|*[!0-9]*) continue ;; esac
        [ -n "$_ofhi" ] && [ "$_off" -gt "$_ofhi" ] && continue
        [ -n "$_oflo" ] && [ "$_off" -lt "$_oflo" ] && continue
        if [ -z "$_ofmax" ] || [ "$_off" -gt "$_ofmax" ]; then _ofmax=$_off; fi
    done
    [ -n "$_ofmax" ] || return 1
    _oft=$(( (_ofmax / 100) * $1 ))
    _ofbest=""
    for _off in $_ofl; do
        case "$_off" in ''|*[!0-9]*) continue ;; esac
        [ -n "$_ofhi" ] && [ "$_off" -gt "$_ofhi" ] && continue
        [ -n "$_oflo" ] && [ "$_off" -lt "$_oflo" ] && continue
        [ "$_off" -ge "$_oft" ] || continue
        if [ -z "$_ofbest" ] || [ "$_off" -lt "$_ofbest" ]; then _ofbest=$_off; fi
    done
    printf '%s' "${_ofbest:-$_ofmax}"
}

ad_own_orig() {   # $1=direktori $2=min|max -> nilai asli dari .adapt_prev
    while IFS='|' read -r _oot _ood _oomn _oomx; do
        [ "$_ood" = "$1" ] || continue
        if [ "$2" = "min" ]; then printf '%s' "$_oomn"; else printf '%s' "$_oomx"; fi
        return 0
    done < "$AD_OWN_PREV"
    return 1
}

# $1=node min $2=node max $3=target min $4=batas max. Naik: tulis max dulu lalu min.
# Turun: tulis min saja (max tetap; nilai asli dipulihkan di ad_own_off).
ad_own_put() {
    _opc=$(ad_rd "$2")
    case "$_opc" in ''|*[!0-9]*) _opc=0 ;; esac
    [ "$3" -gt "$_opc" ] && ad_wr "$2" "$4"
    ad_wr "$1" "$3"
    [ "$(ad_rd "$1")" = "$3" ]
}

# Kenaikan lantai ditahan oleh suhu, baterai, atau pembacaan yang tidak ada.
# Alasan diisi ke AD_OWN_WHY, return 0 bila harus ditahan. Jangan dipanggil
# lewat $(...): AD_OWN_UNK harus tersimpan di shell induk (satu kenaikan saja).
ad_own_block_raise() {
    AD_OWN_WHY=""
    _obt=$(ad_temp_mc); _obs=$(ad_soc_temp_mc); _obb=$(ad_batt_pct)
    case "$_obt" in ''|*[!0-9]*) _obt=0 ;; esac
    case "$_obs" in ''|*[!0-9]*) _obs=0 ;; esac
    case "$_obb" in ''|*[!0-9]*) _obb=100 ;; esac
    if [ "$_obt" -ge "$AD_TEMP_MAX" ]; then AD_OWN_WHY="baterai $((_obt / 1000))C"; return 0; fi
    if [ "$_obs" -ge "$AD_SOC_MAX" ]; then AD_OWN_WHY="SoC $((_obs / 1000))C"; return 0; fi
    if [ "$_obb" -le "$AD_BATT_MIN" ] && ! ad_charging; then AD_OWN_WHY="baterai ${_obb}%"; return 0; fi
    if [ "$_obt" -eq 0 ] && [ "$_obs" -eq 0 ]; then
        # suhu tidak terbaca: anggap normal, tapi hanya satu kenaikan per sesi
        if [ "${AD_OWN_UNK:-0}" = "1" ]; then AD_OWN_WHY="suhu tidak terbaca"; return 0; fi
        AD_OWN_UNK=1
    fi
    return 1
}

ad_own_apply() {   # pasang lantai dari AD_BEBAN (dipanggil tiap perubahan beban dan tiap tick)
    [ "$AD_OWN" = "1" ] || return 0
    [ -f "$AD_OWN_FILE" ] || return 0
    _oap=$(ad_own_pct "$AD_BEBAN")
    [ "$_oap" = "$AD_LCP" ] && return 0
    _oan=$(date +%s 2>/dev/null); case "$_oan" in ''|*[!0-9]*) _oan=0 ;; esac
    # Kenaikan: jeda >=20 dtk dan batas suhu/baterai (tanpa kuota per sesi: AD_OWN_N hanya untuk log).
    # Turun selalu boleh. Pasangan awal sesi (AD_OWN_LAST=0) sampai 50% tidak ditahan.
    if [ "$_oap" -gt "$AD_LCP" ] && ! { [ "$AD_OWN_LAST" = "0" ] && [ "$_oap" -le 50 ]; }; then
        if [ "$AD_OWN_LAST" != "0" ] && [ $((_oan - AD_OWN_LAST)) -lt 20 ]; then return 0; fi
        if ad_own_block_raise; then
            [ "$AD_OWN_HOLD" != "$_oap" ] && ad_log "[OWN] lantai ${AD_LCP}%->${_oap}% ditahan ($AD_OWN_WHY)"
            AD_OWN_HOLD=$_oap
            return 0
        fi
    fi
    _oaok=0; _oabad=0
    for _oad in "$AD_CPUFREQ"/policy*; do
        [ -f "$_oad/scaling_min_freq" ] && [ -w "$_oad/scaling_min_freq" ] || continue
        if [ "$_oap" -le 0 ]; then
            _oat=$(ad_own_orig "$_oad" min)
        else
            _oat=$(ad_own_floor "$_oap" "$_oad")
        fi
        case "$_oat" in ''|*[!0-9]*) continue ;; esac
        _oac=$(ad_rd "$_oad/cpuinfo_max_freq"); [ -n "$_oac" ] || _oac=$(ad_own_floor 100 "$_oad")
        if ad_cap_asli "$_oad" >/dev/null; then
            _oac=$(ad_rd "$_oad/scaling_max_freq"); [ "$_oat" -gt "$_oac" ] && _oat=$_oac
        fi
        if ad_own_put "$_oad/scaling_min_freq" "$_oad/scaling_max_freq" "$_oat" "$_oac"; then
            _oaok=$((_oaok + 1)); ad_log "[CPU] ${_oad##*/} ${AD_LCP}%->${_oap}% =$_oat"
        else
            _oabad=$((_oabad + 1)); ad_log "[CPU] ${_oad##*/} ditolak kernel (target $_oat)"
        fi
    done
    _oagd=$(ad_gpu_dir)
    if [ -n "$_oagd" ] && [ -w "$_oagd/min_freq" ]; then
        if [ "$_oap" -le 0 ]; then _oat=$(ad_own_orig "$_oagd" min); else _oat=$(ad_own_floor "$_oap" "$_oagd"); fi
        case "$_oat" in ''|*[!0-9]*) ;; *)
            _oac=$(ad_own_floor 100 "$_oagd")
            if ad_cap_asli "$_oagd" >/dev/null; then
                _oac=$(ad_rd "$_oagd/max_freq"); [ "$_oat" -gt "$_oac" ] && _oat=$_oac
            fi
            if ad_own_put "$_oagd/min_freq" "$_oagd/max_freq" "$_oat" "$_oac"; then
                ad_log "[GPU] ${AD_LGPU}%->${_oap}% =$_oat"; AD_LGPU=$_oap
            else
                ad_log "[GPU] ditolak kernel (target $_oat)"
            fi ;;
        esac
    fi
    if [ "$_oaok" -eq 0 ] && [ "$_oabad" -gt 0 ]; then
        # Semua policy menolak: sesi ini jatuh ke perilaku lama (tabel profil + gameboost).
        ad_own_off "gagal menulis"
        ad_log "[OWN] kernel menolak lantai, sesi ini memakai tabel profil + gameboost"
        return 1
    fi
    AD_LCP=$_oap
    AD_OWN_HOLD=""
    [ "$AD_OWN_LAST" != "0" ] && AD_OWN_N=$((AD_OWN_N + 1))
    AD_OWN_LAST=$_oan
    ad_own_mark
    return 0
}

# --- aplikasi yang tidak boleh disentuh ------------------------------------
# Daftar pola, satu per baris, dicocokkan ke nama paket (format case sh).
# User bisa menambah di $AD_STATE/adapt_deny.conf.
ad_deny_list() {
    # Satu pola per baris. Bawaan: kamera, bank, e-wallet, video call. Ini
    # pola nama, bukan daftar aplikasi tetap; salah tebak cukup tambah/hapus
    # baris di $AD_STATE/adapt_deny.conf (satu pola per baris).
    cat <<'ADSEED'
*camera*
*gcam*
*bank*
*wallet*
*dana*
*gopay*
*ovo*
*shopeepay*
*linkaja*
id.co.bri*
id.co.bni*
id.co.mandiri*
id.co.permata*
id.co.cimb*
id.co.btpn*
*zoom*
*meet*
*teams*
ADSEED
    [ -f "$AD_STATE/adapt_deny.conf" ] && cat "$AD_STATE/adapt_deny.conf"
}

# Epoch detik tanpa fork bila monitor.sh menyediakan monitor_epoch_now (uptime + offset);
# selain itu (uji, hsinctl) jatuh ke date.
ad_now() {
    if command -v monitor_epoch_now >/dev/null 2>&1; then
        monitor_epoch_now; AD_NOW=$MONITOR_NOW
    else
        AD_NOW=$(date +%s 2>/dev/null)
    fi
}

ad_denied() {   # $1=pkg; return 0 = jangan disentuh
    # Hasil di-cache per paket: daftar tolak (heredoc + cat) hanya dibaca saat paket berganti.
    AD_DENY_N=$(( ${AD_DENY_N:-0} + 1 ))
    if [ "$1" = "${AD_DENY_PKG:-}" ] && [ -n "${AD_DENY_RES:-}" ] && [ "$AD_DENY_N" -lt 30 ]; then
        [ "$AD_DENY_RES" = "1" ]; return
    fi
    AD_DENY_N=0
    AD_DENY_PKG="$1"
    if ad_denied_scan "$1"; then AD_DENY_RES=1; else AD_DENY_RES=0; fi
    [ "$AD_DENY_RES" = "1" ]
}

ad_denied_scan() {
    while IFS= read -r _pat; do
        case "$_pat" in ''|'#'*) continue ;; esac
        # shellcheck disable=SC2254
        case "$1" in $_pat) return 0 ;; esac
    done <<ADEOF
$(ad_deny_list)
ADEOF
    return 1
}

# Panggilan telepon/video aktif = jangan sentuh apa pun.
ad_in_call() {
    # dumpsys audio | grep = dua proses (~68 ms). Panggilan tidak berubah dalam
    # hitungan detik, jadi hasilnya dipakai 30 dtk. Uptime dibaca tanpa fork.
    _ic_u=""; read -r _ic_u _ 2>/dev/null < /proc/uptime
    _ic_u=${_ic_u%%.*}
    case "$_ic_u" in ''|*[!0-9]*) _ic_u="" ;; esac
    if [ -n "$_ic_u" ] && [ -n "${AD_INCALL_AT:-}" ] && [ "$_ic_u" -lt "$AD_INCALL_AT" ]; then
        [ "${AD_INCALL_V:-0}" = "1" ]
        return
    fi
    # Dump juga menyimpan riwayat setMode: kalau ada baris "Actual mode", hanya baris itu yang
    # dihitung. ROM tanpa baris itu memakai cara lama (cari di seluruh dump).
    _ic_o=$(dumpsys audio 2>/dev/null | grep -E 'Actual mode|MODE_IN_COMMUNICATION|MODE_IN_CALL')
    case "$_ic_o" in
        *'Actual mode'*) _ic_o=${_ic_o##*Actual mode}; _ic_o=${_ic_o#*[=:]}; _ic_o=${_ic_o# }; _ic_o=${_ic_o%%[!A-Z_]*} ;;
    esac
    case "$_ic_o" in *MODE_IN_CALL*|*MODE_IN_COMMUNICATION*) AD_INCALL_V=1 ;; *) AD_INCALL_V=0 ;; esac
    [ -n "$_ic_u" ] && AD_INCALL_AT=$((_ic_u + 30))
    [ "$AD_INCALL_V" = "1" ]
}

# --- pengukuran -------------------------------------------------------------
# Pembacaan sensor tanpa proses anak (read bawaan shell): dipanggil tiap tick monitor.
# Pembaca sensor per tick: hasil di AD_R, TANPA subshell. Di HP ini satu fork proses monitor
# (heap besar) mahal; enam `$(ad_*)` per tick adalah sebagian besar biaya Adapt. Versi tanpa
# akhiran _v tetap ada (pembungkus echo) untuk pemanggil lain dan tes.
ad_psi_v() {   # $1=cpu|io -> some avg10 (bulat)
    AD_R=""; _apl=""
    [ -r "/proc/pressure/$1" ] || return 0
    read -r _apl 2>/dev/null < "/proc/pressure/$1" || [ -n "$_apl" ] || return 0
    case "$_apl" in "some avg10="*) ;; *) return 0 ;; esac
    _apl=${_apl#some avg10=}; _apl=${_apl%% *}; _apl=${_apl%%.*}
    case "$_apl" in ''|*[!0-9]*) return 0 ;; esac
    AD_R=$_apl
}
ad_psi() { ad_psi_v "$1"; echo -n "$AD_R"; }

ad_memavail_v() {
    AD_R=""
    while read -r _amk _amv _ 2>/dev/null; do
        [ "$_amk" = "MemAvailable:" ] || continue
        case "$_amv" in ''|*[!0-9]*) return 0 ;; esac
        AD_R=$_amv; return 0
    done < /proc/meminfo
    return 0
}
ad_memavail_kb() { ad_memavail_v; echo -n "$AD_R"; }

# Temp baterai dibaca dalam 0,1 C (mis. 361 = 36,1 C), lalu disimpan milli-C
# supaya sama dengan ambang AD_TEMP_MAX (50000 = 50 C).
ad_temp_v() {
    _t=""; _ad_f="${SYSFS_POWER_PREFIX:-/sys/class/power_supply}/battery/temp"; [ -r "$_ad_f" ] && read -r _t 2>/dev/null < "$_ad_f"
    _t=${_t%%[[:space:]]*}
    case "$_t" in ''|*[!0-9]*) AD_R=0; return 0 ;; esac
    AD_R=$((_t * 100))
}
ad_temp_mc() { ad_temp_v; echo -n "$AD_R"; }

# Zona CPU/GPU/SoC dipilih dari nama `type` (dihitung sekali per prefix).
AD_ZONES=""; AD_ZONES_KEY=""
ad_zones_v() {
    _zt="${SYSFS_THERMAL_PREFIX:-/sys/class/thermal}"
    [ "$AD_ZONES_KEY" = "$_zt" ] && return 0
    AD_ZONES=""; AD_ZONES_KEY=$_zt
    for _z in "$_zt"/thermal_zone*; do
        _ty=""; [ -r "$_z/type" ] && read -r _ty 2>/dev/null < "$_z/type"
        case "$_ty" in
            *cpu*|*CPU*|*gpu*|*GPU*|*soc*|*SOC*|*core*|*ape*|*cluster*|*tsens*|*mtktsAP*) AD_ZONES="$AD_ZONES $_z" ;;
        esac
    done
}

# Suhu terpanas zona CPU/GPU/SoC (mili-C). Tanpa zona cocok: suhu baterai.
ad_soc_temp_v() {
    ad_zones_v
    _mx=0
    for _z in $AD_ZONES; do
        [ -r "$_z/temp" ] || continue
        _v=""; read -r _v 2>/dev/null < "$_z/temp"
        _v=${_v%%[[:space:]]*}
        case "$_v" in ''|*[!0-9]*) continue ;; esac
        [ "$_v" -lt 1000 ] 2>/dev/null && _v=$((_v * 1000))   # sebagian kernel pakai 0,1 C
        # Sebagian zona melaporkan angka ngawur (930 C, 114 C). Batas wajar SoC: di bawah 105 C.
        [ "$_v" -gt 105000 ] 2>/dev/null && continue
        [ "$_v" -gt "$_mx" ] && _mx=$_v
    done
    if [ "$_mx" -eq 0 ]; then ad_temp_v; return 0; fi
    AD_R=$_mx
}
# Batas panas dari trip point perangkat: tahan di passive-5C, turunkan di passive
# (tidak lebih dekat dari 5C ke critical). Tanpa trip yang wajar: 70/75C.
ad_soc_limits() {
    ad_zones_v
    _lp=0; _lc=0
    for _z in $AD_ZONES; do
        for _tf in "$_z"/trip_point_*_type; do
            [ -r "$_tf" ] || continue
            _tt=""; read -r _tt 2>/dev/null < "$_tf"
            _tv=""; read -r _tv 2>/dev/null < "${_tf%_type}_temp"
            case "$_tv" in ''|*[!0-9]*) continue ;; esac
            [ "$_tv" -ge 60000 ] && [ "$_tv" -le 110000 ] || continue
            case "$_tt" in
                passive) { [ "$_lp" -eq 0 ] || [ "$_tv" -lt "$_lp" ]; } && _lp=$_tv ;;
                critical) { [ "$_lc" -eq 0 ] || [ "$_tv" -lt "$_lc" ]; } && _lc=$_tv ;;
            esac
        done
    done
    AD_SOC_MAX=70000; AD_SOC_CRIT=75000
    if [ "$_lp" -gt 0 ]; then
        AD_SOC_MAX=$((_lp - 5000)); AD_SOC_CRIT=$_lp
        if [ "$_lc" -gt 0 ] && [ "$AD_SOC_CRIT" -gt $((_lc - 5000)) ]; then AD_SOC_CRIT=$((_lc - 5000)); fi
        [ "$AD_SOC_MAX" -ge "$AD_SOC_CRIT" ] && AD_SOC_MAX=$((AD_SOC_CRIT - 3000))
    fi
    [ -n "$AD_SOC_USER_MAX" ] && AD_SOC_MAX=$AD_SOC_USER_MAX
    [ -n "$AD_SOC_USER_CRIT" ] && AD_SOC_CRIT=$AD_SOC_USER_CRIT
    return 0
}

ad_soc_temp_mc() { ad_soc_temp_v; echo -n "$AD_R"; }

ad_batt_v() {
    _abp=""; _ad_f="${SYSFS_POWER_PREFIX:-/sys/class/power_supply}/battery/capacity"; [ -r "$_ad_f" ] && read -r _abp 2>/dev/null < "$_ad_f"
    AD_R=${_abp%%[[:space:]]*}
}
ad_batt_pct() { ad_batt_v; echo -n "$AD_R"; }

# --- kbase milik sendiri (di luar game) ------------------------------------
ad_gb_active() {
    [ -n "${GB_ACTIVE_FILE:-}" ] && [ -f "$GB_ACTIVE_FILE" ] && \
        [ "$(cat "$GB_ACTIVE_FILE" 2>/dev/null)" = "1" ]
}

ad_kbase_own_apply() {
    command -v gb_kbase_apply >/dev/null 2>&1 || return 0
    _kb="${SYSFS_MODULE_PREFIX:-/sys/module}/mali_kbase/parameters"
    [ -d "$_kb" ] || return 0
    ad_gb_active && return 0
    if [ "$AD_KBASE_OWN" != "1" ]; then
        AD_KB_SAVE1=$(cat "$_kb/gpu_boost_level2" 2>/dev/null | tr -d '[:space:]')
        AD_KB_SAVE2=$(cat "$_kb/gpu_pollingtime" 2>/dev/null | tr -d '[:space:]')
        AD_KB_SAVE3=$(cat "$_kb/gpu_upthreshold" 2>/dev/null | tr -d '[:space:]')
    fi
    gb_kbase_apply
    AD_KBASE_OWN=1
}

# Sisa tingkat boost dari sesi lama (monitor mati mendadak) dibersihkan saat
# tidak ada bantuan yang dibutuhkan, supaya GPU tidak tertinggal panas.
ad_kbase_fix_leftover() {
    command -v gb_kbase_apply >/dev/null 2>&1 || return 0
    _kb="${SYSFS_MODULE_PREFIX:-/sys/module}/mali_kbase/parameters"
    [ -d "$_kb" ] || return 0
    ad_gb_active && return 0
    _cur="$(cat "$_kb/gpu_boost_level2" 2>/dev/null | tr -d '[:space:]') $(cat "$_kb/gpu_pollingtime" 2>/dev/null | tr -d '[:space:]') $(cat "$_kb/gpu_upthreshold" 2>/dev/null | tr -d '[:space:]')"
    # Cocokkan juga pasangan poll+up saja: pernah kejadian node tertinggal
    # campuran (0/2/55) karena penulisan terputus saat monitor dimatikan.
    case "$_cur" in
        "$AD_KBASE_1"|"$AD_KBASE_2"|"$AD_KBASE_3") ;;
        *" ${AD_KBASE_1#* }"|*" ${AD_KBASE_2#* }"|*" ${AD_KBASE_3#* }") ;;
        *) return 0 ;;
    esac
    GB_KBASE_BOOST=${AD_KBASE_0%% *}
    _r0=${AD_KBASE_0#* }
    GB_KBASE_POLL=${_r0%% *}
    GB_KBASE_UP=${_r0#* }
    gb_kbase_apply
    ad_log "pulihkan sisa boost: $_cur -> $AD_KBASE_0"
}

ad_kbase_own_restore() {
    [ "$AD_KBASE_OWN" = "1" ] || return 0
    _kb="${SYSFS_MODULE_PREFIX:-/sys/module}/mali_kbase/parameters"
    AD_KBASE_OWN=0
    case "$AD_KB_SAVE1$AD_KB_SAVE2$AD_KB_SAVE3" in
        ''|*[!0-9]*) return 0 ;;
    esac
    # Kalau nilai "asli" yang tersimpan ternyata salah satu tingkat boost kita
    # sendiri (sisa sesi yang tidak sempat dipulihkan), jangan disalin lagi:
    # kembalikan ke nilai bawaan beban 0. Tanpa ini GPU bisa tertinggal di
    # tingkat 2 padahal tidak ada aplikasi yang sedang dibantu (panas + boros).
    case "$AD_KB_SAVE1 $AD_KB_SAVE2 $AD_KB_SAVE3" in
        "$AD_KBASE_1"|"$AD_KBASE_2"|"$AD_KBASE_3")
            AD_KB_SAVE1=${AD_KBASE_0%% *}
            _r2=${AD_KBASE_0#* }
            AD_KB_SAVE2=${_r2%% *}
            AD_KB_SAVE3=${_r2#* }
            ;;
    esac
    echo "$AD_KB_SAVE1" > "$_kb/gpu_boost_level2" 2>/dev/null
    echo "$AD_KB_SAVE2" > "$_kb/gpu_pollingtime" 2>/dev/null
    echo "$AD_KB_SAVE3" > "$_kb/gpu_upthreshold" 2>/dev/null
}

ad_charging() {
    _ach=""; _ad_f="${SYSFS_POWER_PREFIX:-/sys/class/power_supply}/battery/status"; [ -r "$_ad_f" ] && read -r _ach 2>/dev/null < "$_ad_f"
    case "$_ach" in Charging|Full) return 0 ;; esac
    return 1
}
# --- batas FPS sesuai kemampuan perangkat --------------------------------
ad_fps_cur() {   # batas fps yang sekarang dipasang untuk $1 (kosong = belum ada)
    sed -n "s/^$(printf '%s' "$1" | sed 's/\./\\./g'):fps=//p" \
        "$AD_STATE/game_opts.conf" 2>/dev/null | tail -n 1 | tr -d '[:space:]'
}

# Refresh tertinggi yang 1% low-nya masih >= AD_FPS_HOLD persen: itulah batas
# yang perangkat ini benar-benar sanggup, bukan angka statis per kelas HP.
ad_fps_pick() {   # $1=rata $2=1%low
    _mx=$(sed -n 's/^REFRESH_MAX=//p' "$AD_STATE/device_profile.env" 2>/dev/null | tail -n 1)
    case "$_mx" in ''|*[!0-9]*) return 0 ;; esac
    for _r in 144 120 90 60 30; do
        [ "$_r" -le "$_mx" ] || continue
        [ "$2" -ge $((_r * AD_FPS_HOLD / 100)) ] 2>/dev/null && { printf '%s' "$_r"; return 0; }
    done
}

ad_gamefps_set() {   # $1=pkg $2=fps -> tulis batas fps + refresh lewat hsinctl
    sh "${AD_HSC:-$AD_COMMON/hsinctl.sh}" \
        gamefps set "$1" "$2" 2>&1
}

ad_fps_once() {   # $1=rata $2=1%low; dipakai sekali per sesi game
    case "${1:-}:${2:-}" in *[!0-9:]*|:*|*:) return 0 ;; esac
    _cur=$(ad_fps_cur "$AD_PKG")
    # Batas yang sudah ada (diatur pengguna atau seed) tidak ditimpa.
    [ -z "$_cur" ] || [ "$_cur" = "off" ] || return 0
    _fps=$(ad_fps_pick "$1" "$2")
    [ -n "$_fps" ] || return 0
    _fso=$(ad_gamefps_set "$AD_PKG" "$_fps")
    if [ $? -eq 0 ]; then
        ad_cset "$AD_PKG" fps_auto "$_fps"
        ad_log "fps: batas $_fps dipilih dari ukur (rata=$1 p1=$2), aktif saat game dibuka lagi ($AD_PKG)"
    else
        ad_log "fps: gagal menyimpan batas $_fps untuk $AD_PKG ($_fso)"
    fi
}

ad_wj_r() {   # jank per 1000 sampel sejak perubahan beban terakhir (-1 = belum ada)
    [ "${AD_WN:-0}" -gt 0 ] 2>/dev/null || { printf '%s' "-1"; return 0; }
    printf '%s' $((AD_WJ * 1000 / AD_WN))
}

# 1 = kenaikan terakhir menolong, 0 = tidak, -1 = sampel belum cukup.
# Menolong = jank berkurang sama sekali dibanding sebelum naik (bukan pakai
# ambang persen yang perlu disetel per HP), atau jendela sudah cukup lancar.
ad_raise_helped() {
    [ "${AD_WN:-0}" -ge "$AD_EVAL_N" ] 2>/dev/null || { printf '%s' "-1"; return 0; }
    _r=$(ad_wj_r)
    if [ "$_r" -le "$AD_HELP_JR" ]; then printf '1'; return 0; fi
    if [ "${AD_PREV_JR:--1}" -ge 0 ] 2>/dev/null && [ "$_r" -lt "$AD_PREV_JR" ]; then
        printf '1'; return 0
    fi
    printf '0'
}

ad_max_beban_v() {
    if [ "$AD_IS_GAME" = "1" ]; then _m=3; else _m=$AD_NONGAME_MAX; fi
    # Tingkat yang sudah terbukti tidak menolong tidak dicoba lagi sesi ini.
    if [ "${AD_BAD_LVL:-0}" -ge 2 ] 2>/dev/null && [ "$_m" -ge "$AD_BAD_LVL" ]; then
        _m=$((AD_BAD_LVL - 1))
    fi
    if ad_charging && [ "$_m" -gt "$AD_CHG_MAX" ]; then _m=$AD_CHG_MAX; fi
    AD_R=$_m
}
ad_max_beban() { ad_max_beban_v; echo -n "$AD_R"; }

ad_tier_beban() {   # beban awal aplikasi tanpa riwayat
    if [ "$AD_IS_GAME" = "1" ]; then
        # profil performance: mulai dari beban tertinggi (turun sendiri saat tenang); lainnya mulai 1
        case "$(tr -d '[:space:]' < "$AD_STATE/active_profile" 2>/dev/null)" in
            performance) printf '3' ;;
            *) printf '1' ;;    # game baru mulai di beban 1, naik hanya bila perlu
        esac
    else
        printf '0'    # aplikasi biasa: mulai tanpa bantuan
    fi
}

# Batas "masih loading" (dtk) per game, dari loading yang pernah dipelajari: 2x rata-rata + 20,
# minimal rata-rata terpanjang + 15, dibatasi 45..180. Belum ada data: AD_LOAD_LIMIT_DEF.
ad_load_limit() {
    _lln=$(ad_cget "$AD_PKG" load_n);   case "$_lln" in ''|*[!0-9]*) _lln=0 ;; esac
    _lls=$(ad_cget "$AD_PKG" load_sum); case "$_lls" in ''|*[!0-9]*) _lls=0 ;; esac
    _llm=$(ad_cget "$AD_PKG" load_max); case "$_llm" in ''|*[!0-9]*) _llm=0 ;; esac
    if [ "$_lln" -lt 3 ]; then printf '%s' "$AD_LOAD_LIMIT_DEF"; return 0; fi
    _lla=$((_lls / _lln))
    _llv=$((_lla * 2 + 20))
    [ "$_llv" -lt $((_llm + 15)) ] && _llv=$((_llm + 15))
    [ "$_llv" -lt 45 ] && _llv=45
    [ "$_llv" -gt 180 ] && _llv=180
    printf '%s' "$_llv"
}

ad_load_learn() {   # $1=lama rentang rendah (dtk) yang berakhir normal
    _lln=$(ad_cget "$AD_PKG" load_n);   case "$_lln" in ''|*[!0-9]*) _lln=0 ;; esac
    _lls=$(ad_cget "$AD_PKG" load_sum); case "$_lls" in ''|*[!0-9]*) _lls=0 ;; esac
    _llm=$(ad_cget "$AD_PKG" load_max); case "$_llm" in ''|*[!0-9]*) _llm=0 ;; esac
    _lln=$((_lln + 1)); _lls=$((_lls + $1))
    [ "$1" -gt "$_llm" ] && _llm=$1
    if [ "$_lln" -gt 100 ]; then _lln=$((_lln / 2)); _lls=$((_lls / 2)); fi
    ad_cset "$AD_PKG" load_n "$_lln"; ad_cset "$AD_PKG" load_sum "$_lls"; ad_cset "$AD_PKG" load_max "$_llm"
    ad_log "loading dipelajari: $AD_PKG ${1}s (rata-rata $((_lls / _lln))s, terpanjang ${_llm}s, $_lln kali)"
}

ad_save() {   # tulis catatan GABUNGAN (bukan per sesi)
    [ -n "$AD_PKG" ] || return 0
    mkdir -p "$AD_DIR" 2>/dev/null
    _f="$AD_DIR/$AD_PKG.conf"
    touch "$_f" 2>/dev/null
    _n=$(ad_cget "$AD_PKG" n);        case "$_n" in ''|*[!0-9]*) _n=0 ;; esac
    _sum=$(ad_cget "$AD_PKG" sum_p1); case "$_sum" in ''|*[!0-9]*) _sum=0 ;; esac
    _min=$(ad_cget "$AD_PKG" p1_min); case "$_min" in ''|*[!0-9]*) _min="" ;; esac
    _stm=$(ad_cget "$AD_PKG" stall_max); case "$_stm" in ''|*[!0-9]*) _stm=0 ;; esac
    _jn=$(ad_cget "$AD_PKG" jank_n);  case "$_jn" in ''|*[!0-9]*) _jn=0 ;; esac
    _na=$(ad_cget "$AD_PKG" n_avg);   case "$_na" in ''|*[!0-9]*) _na=0 ;; esac
    _sa=$(ad_cget "$AD_PKG" sum_avg); case "$_sa" in ''|*[!0-9]*) _sa=0 ;; esac
    _na=$((_na + AD_SNA)); _sa=$((_sa + AD_SA))
    _n=$((_n + AD_SN))
    _sum=$((_sum + AD_SS))
    _jn=$((_jn + AD_SJ))
    if [ -n "$AD_SMIN" ]; then
        if [ -z "$_min" ] || [ "$AD_SMIN" -lt "$_min" ]; then _min=$AD_SMIN; fi
    fi
    [ "$AD_SSTALL" -gt "$_stm" ] && _stm=$AD_SSTALL
    # Riwayat dibatasi: rata-rata dan persen tidak berubah, tapi sesi baru tetap bisa menggeser angka.
    if [ "$_n" -gt "$AD_HIST_MAX" ]; then
        _sum=$((_sum * AD_HIST_MAX / _n)); _jn=$((_jn * AD_HIST_MAX / _n)); _n=$AD_HIST_MAX
    fi
    if [ "$_na" -gt "$AD_HIST_MAX" ]; then _sa=$((_sa * AD_HIST_MAX / _na)); _na=$AD_HIST_MAX; fi
    # Clamp: data lama bisa punya jank_n > n (mis. dua monitor sempat jalan
    # bersamaan). Persentase tidak boleh lebih dari 100.
    [ "$_jn" -gt "$_n" ] && _jn=$_n
    _avg=0; _jp=0
    [ "$_n" -gt 0 ] && { _avg=$((_sum / _n)); _jp=$((_jn * 100 / _n)); }
    _fa=0; [ "$_na" -gt 0 ] && _fa=$((_sa / _na))
    : > "$_f.tmp.$$"
    if [ -r "$_f" ]; then
        while IFS= read -r _asl || [ -n "$_asl" ]; do
            case "$_asl" in
                n=*|sum_p1=*|p1_min=*|stall_max=*|jank_n=*|p1_avg=*|jank_pct=*|n_avg=*|sum_avg=*|fps_avg=*) continue ;;
                *) echo "$_asl" >> "$_f.tmp.$$" ;;
            esac
        done < "$_f"
    fi
    {
        echo "n=$_n"; echo "sum_p1=$_sum"; echo "p1_min=${_min:-0}"; echo "stall_max=$_stm"
        echo "jank_n=$_jn"; echo "p1_avg=$_avg"; echo "jank_pct=$_jp"
        echo "n_avg=$_na"; echo "sum_avg=$_sa"; echo "fps_avg=$_fa"
    } >> "$_f.tmp.$$"
    mv -f "$_f.tmp.$$" "$_f" 2>/dev/null
    AD_SN=0; AD_SS=0; AD_SJ=0; AD_SMIN=""; AD_SSTALL=0; AD_SA=0; AD_SNA=0
    if [ "$AI_ON" = 1 ]; then ai_save "$AD_PKG"; fi
}

ad_flush() {
    ad_save
    ad_cset "$AD_PKG" "${AD_BKEY:-beban}" "$AD_BEBAN"
    ad_cset "$AD_PKG" terakhir "$(date '+%Y-%m-%d %H:%M' 2>/dev/null || date)"
}

# Data lama menghitung satu jendela 10 dtk sekitar 5 kali (tiap tick 2 dtk). Sekali saja,
# n/sum_p1/jank_n dibagi 5; p1_avg dan jank_pct tetap karena pembilang dan penyebut sama-sama dibagi.
ad_migrate_v2() {
    [ "$AD_MIGRATE" = "1" ] || return 0
    [ -f "$AD_STATE/.stats_v2" ] && return 0
    # Penanda dibuat DULU: kalau tidak bisa ditulis, berhenti. Lebih baik data tetap skala lama
    # daripada dibagi 5 berulang di tiap aplikasi yang dibuka sampai nol.
    printf '' > "$AD_STATE/.stats_v2" 2>/dev/null || { ad_log "migrasi statistik dilewati: penanda tidak bisa ditulis"; return 0; }
    if [ -d "$AD_DIR" ]; then
        for _mf in "$AD_DIR"/*.conf; do
            [ -f "$_mf" ] || continue
            _mp=${_mf##*/}; _mp=${_mp%.conf}
            for _mk in n sum_p1 jank_n; do
                _mv=$(ad_cget "$_mp" "$_mk"); case "$_mv" in ''|*[!0-9]*) continue ;; esac
                ad_cset "$_mp" "$_mk" $((_mv / 5))
            done
        done
        ad_log "data statistik lama dimigrasi (sampel per jendela 10 dtk)"
    fi
}

ad_fpsd_point() {   # $1=pkg; arahkan daemon FPS ke game ini (daemon juga dihidupkan bila mati)
    # Tanpa ini daemon tetap mengukur paket terakhir yang diminta HUD, jadi sampel game
    # ditolak (pkg tidak cocok) dan n tetap 0 walau fpsd.status=ok.
    _afo=$(sh "${AD_HUD:-$AD_COMMON/hud_sample.sh}" --fpsd "$1" 2>&1) \
        || ad_log "fps: daemon tidak siap ($_afo); sesi ini tanpa sampel"
}

ad_open() {   # $1=pkg
    AD_PKG="$1"
    AD_IS_GAME=0
    command -v get_game_profile >/dev/null 2>&1 && \
        [ -n "$(get_game_profile "$1")" ] && AD_IS_GAME=1
    AD_OPEN=1
    AD_JANK_SECS=0
    AD_CALM_SECS=0
    AD_RAISE_N=0
    AD_LAST_AVG=""
    AD_LAST_CHG=0
    AD_LAST_TS=$(date +%s 2>/dev/null)
    AD_OPEN_TS=$AD_LAST_TS
    AD_LAST_RESET=$AD_LAST_TS
    AD_WN=0; AD_WJ=0; AD_PREV_JR=-1; AD_FPS_TRIED=0; AD_GOT_SAMPLE=0; AD_NOSAMP_WARN=0; AD_LAST_SAMP_TS=0; AD_LAST_SAVE_TS=$AD_LAST_TS
    ad_migrate_v2
    ad_soc_limits
    AD_TRIED_LVL=""; AD_HELP_LVL=0; AD_BAD_LVL=0
    AD_SN=0; AD_SS=0; AD_SJ=0; AD_SMIN=""; AD_SSTALL=0; AD_SA=0; AD_SNA=0
    AD_SESS_N=0; AD_SESS_SA=0; AD_SESS_SJ=0; AD_LRUN=0; AD_LLIM=0; AD_LREAL=0; AD_LTAIL=0; AD_LOADSECS=0
    AD_WARM_EFF=$AD_WARM_SECS
    if ad_charging; then AD_BKEY=beban_cas; else AD_BKEY=beban; fi
    AD_BEBAN=$(ad_cget "$1" "$AD_BKEY")
    # catatan lama yang patah parah (>=60%): statistiknya meragukan dan dibuang,
    # tetapi beban tersimpan dipertahankan supaya game berat tidak mulai dari beban 1 lagi.
    _jp=$(ad_cget "$1" jank_pct); case "$_jp" in ''|*[!0-9]*) _jp=0 ;; esac
    if [ "$_jp" -ge 60 ] 2>/dev/null; then
        _f="$AD_DIR/$1.conf"
        if [ -f "$_f" ]; then
            grep -v -E '^(n|sum_p1|p1_min|stall_max|jank_n|p1_avg|jank_pct|n_avg|sum_avg|fps_avg)=' "$_f" > "$_f.tmp.$$" 2>/dev/null
            mv -f "$_f.tmp.$$" "$_f" 2>/dev/null
        fi
    fi
    case "$AD_BEBAN" in ''|*[!0-9]*) AD_BEBAN=$(ad_tier_beban) ;; esac
    _max=$(ad_max_beban)
    [ "$AD_BEBAN" -gt "$_max" ] 2>/dev/null && AD_BEBAN=$_max
    _sesi=$(ad_cget "$1" sesi)
    case "$_sesi" in ''|*[!0-9]*) _sesi=0 ;; esac
    ad_cset "$1" sesi $((_sesi + 1))
    # Game yang baru pertama kali dibuka membangun cache shader: FPS awalnya rendah dan
    # bukan kemampuan HP, jadi 5 menit pertama tidak dicatat.
    [ "$_sesi" -eq 0 ] && [ "$AD_FIRST_WARM" -gt "$AD_WARM_EFF" ] && AD_WARM_EFF=$AD_FIRST_WARM
    AI_ON=0
    if [ "$AD_IS_GAME" = "1" ] && command -v ai_open >/dev/null 2>&1; then
        ai_open "$1" "$AD_BKEY"
        if [ "$AI_ON" = 1 ]; then
            ai_pick "$AD_BEBAN" "$_max" "$_sesi"
            AD_BEBAN=$AI_R
            ad_cset "$1" ai_why "$AI_WHY"
            ad_log "AI: $AI_WHY ($1)"
        fi
    fi
    [ "$AD_IS_GAME" = "1" ] && ad_own_on "$1"
    [ "$AD_IS_GAME" = "1" ] && [ "$_sesi" -eq 0 ] && ad_seed_game "$1"
    [ "$AD_IS_GAME" = "1" ] && ad_fpsd_point "$1"
    ad_apply
    ad_log "mulai $1 game=$AD_IS_GAME beban=$AD_BEBAN sesi=$((_sesi + 1))"
}

ad_apply() {   # pasang beban sekarang
    ad_kbase_set "$AD_BEBAN"
    AD_WN=0; AD_WJ=0; AD_TRIED_LVL=""   # jendela penilaian mulai dari sini
    # Penanda untuk APK (notifikasi/orb): paket|beban|game|epoch
    # Ditulis lewat tmp+mv: APK tidak boleh membaca baris separuh.
    printf '%s|%s|%s|%s\n' "$AD_PKG" "$AD_BEBAN" "$AD_IS_GAME" "$(date +%s 2>/dev/null)" \
        > "$AD_STATE/.adapt_now.tmp.$$" 2>/dev/null \
        && mv -f "$AD_STATE/.adapt_now.tmp.$$" "$AD_STATE/.adapt_now" 2>/dev/null
    if [ "$AD_IS_GAME" = "1" ]; then ad_own_apply; return 0; fi   # game: Adapt memasang lantai bila memegang frekuensi; kbase tetap lewat gameboost
    if [ "$AD_BEBAN" -le 0 ] 2>/dev/null; then ad_kbase_own_restore; ad_kbase_fix_leftover; return 0; fi
    ad_kbase_own_apply
}

# ---- benih perangkat: game baru (belum ada riwayat) tidak mulai dari 100% ----
# Kelas perangkat dari jumlah core dan frekuensi CPU tertinggi (kHz). Ambang bebas:
#   low  = core <= 6 atau frekuensi tertinggi < 2,0 GHz
#   high = core >= 8 dan frekuensi tertinggi >= 2,8 GHz
#   mid  = selain itu
# Benih resolusi: HP yang lebih lemah mulai lebih rendah (low 80, mid 85, high 90);
# ad_auto_tune lalu menggeser dari hasil ukur. Benih FPS: refresh layar, satu tangga
# lebih rendah untuk kelas low. Disimpan di device_profile.env (scan ulang tweaks.sh
# menimpa berkas itu, jadi dihitung lagi bila kuncinya hilang).
ad_dev_seed() {
    _dpf="$AD_STATE/device_profile.env"
    grep -q '^AD_DS_SEED=' "$_dpf" 2>/dev/null && return 0
    _dcd="${HSIN_SYS_CPU:-/sys/devices/system/cpu}"
    _dn=0
    for _dc in "$_dcd"/cpu[0-9]*; do [ -d "$_dc" ] && _dn=$((_dn + 1)); done
    _dmx=0
    for _dc in "$AD_CPUFREQ"/policy*; do
        _dv=$(ad_rd "$_dc/cpuinfo_max_freq"); case "$_dv" in ''|*[!0-9]*) continue ;; esac
        [ "$_dv" -gt "$_dmx" ] && _dmx=$_dv
    done
    [ "$_dn" -gt 0 ] && [ "$_dmx" -gt 0 ] || return 1   # tidak terbaca: jangan menebak
    if [ "$_dn" -le 6 ] || [ "$_dmx" -lt 2000000 ]; then _dt=low; _dds=80
    elif [ "$_dn" -ge 8 ] && [ "$_dmx" -ge 2800000 ]; then _dt=high; _dds=90
    else _dt=mid; _dds=85; fi
    _drm=$(sed -n 's/^REFRESH_MAX=//p' "$_dpf" 2>/dev/null | tail -n 1); case "$_drm" in ''|*[!0-9]*) _drm=60 ;; esac
    _dfp=30
    for _dl in 30 45 60 90 120; do [ "$_dl" -le "$_drm" ] && _dfp=$_dl; done
    [ "$_dt" = low ] && _dfp=$(ad_fps_step down "$_dfp")
    { printf 'AD_DEV_TIER=%s\nAD_DS_SEED=%s\nAD_FPS_SEED=%s\n' "$_dt" "$_dds" "$_dfp"; } >> "$_dpf" 2>/dev/null
    ad_log "benih perangkat: kelas=$_dt core=$_dn cpu_max=${_dmx}kHz resolusi=${_dds}% fps=$_dfp"
    return 0
}

# Game mode Suhsin (profil performance/puncak) = pengguna yang mengatur. Penyetel otomatis (resolusi, FPS)
# hanya boleh menyentuh game Hsin; angka yang dipilih pengguna di game Suhsin tidak boleh bergeser sendiri.
ad_game_manual() {   # $1=pkg -> 0 bila game ini mode Suhsin
    _gmp=$(sed -n "s/^$(printf '%s' "$1" | sed 's/\./\\./g'):\(.*\)$/\1/p" "${AD_STATE:-/data/adb/hsin}/game_profile_map.conf" 2>/dev/null | tail -n 1 | tr -d '[:space:]')
    case "$_gmp" in performance|puncak) return 0 ;; esac
    return 1
}

ad_seed_game() {   # $1=pkg game tanpa riwayat: pasang benih resolusi + FPS lewat hsinctl gameauto
    _sgp="$1"
    ad_game_manual "$_sgp" && return 0
    _sgo=$(printf '%s' "$_sgp" | sed 's/\./\\./g')
    [ "$(sed -n "s/^$_sgo:AUTO=//p" "$AD_STATE/game_opts.conf" 2>/dev/null | tail -n 1)" = "off" ] && return 0
    # pilihan yang sudah ada (pengguna atau sesi lama) tidak ditimpa
    grep -q "^$_sgo:\(downscale\|fps\|MRES\|MFPS\)=" "$AD_STATE/game_opts.conf" 2>/dev/null && return 0
    ad_dev_seed || return 0
    _sgd=$(sed -n 's/^AD_DS_SEED=//p' "$AD_STATE/device_profile.env" 2>/dev/null | tail -n 1)
    _sgf=$(sed -n 's/^AD_FPS_SEED=//p' "$AD_STATE/device_profile.env" 2>/dev/null | tail -n 1)
    case "$_sgd" in ''|*[!0-9]*) return 0 ;; esac
    case "$_sgf" in ''|*[!0-9]*) _sgf=keep ;; esac
    _sgo2=$(sh "${AD_HSC:-$AD_COMMON/hsinctl.sh}" \
        gameauto set "$_sgp" "$(ad_ds_fmt "$_sgd")" "$_sgf" 2>&1) \
        || ad_log "benih: $_sgp gagal disimpan ($_sgo2)"
    ad_log "benih: $_sgp resolusi ${_sgd}% fps $_sgf (game baru, berlaku saat dibuka berikutnya)"
}

# ---- guard penyetel otomatis ----
# 0 bila statistik game boleh dipakai untuk mengubah resolusi/FPS/preset. Alasan penolakan di AD_TRUST_WHY.
#  - sesi terakhir terlalu pendek (sampel valid = bukan pemanasan/loading, satu per 10 dtk)
#  - jank >= 90% atau 1% low <= 5 FPS: game yang benar-benar begitu tidak bisa dimainkan; hampir pasti sumber FPS salah
ad_tune_trust() {   # $1=pkg
    AD_TRUST_WHY=""
    _utp="$1"
    _utl=$(ad_cget "$_utp" ses_n_last); case "$_utl" in ''|*[!0-9]*) _utl=0 ;; esac
    if [ "$_utl" -lt "$AD_TUNE_SESS_MIN" ]; then
        AD_TRUST_WHY="sesi terakhir terlalu pendek ($_utl sampel valid, perlu $AD_TUNE_SESS_MIN)"; return 1
    fi
    _utj=$(ad_cget "$_utp" jank_pct); case "$_utj" in ''|*[!0-9]*) _utj=0 ;; esac
    _utq=$(ad_cget "$_utp" p1_avg);   case "$_utq" in ''|*[!0-9]*) _utq=99 ;; esac
    if [ "$_utj" -ge "$AD_TRUST_JANK_MAX" ]; then
        AD_TRUST_WHY="tersendat ${_utj}% hampir sepanjang waktu, pengukuran meragukan"; return 1
    fi
    if [ "$_utq" -le "$AD_TRUST_P1_MIN" ]; then
        AD_TRUST_WHY="1% low rata-rata ${_utq} FPS, pengukuran meragukan"; return 1
    fi
    return 0
}

ad_fps_down_ok() {   # $1=pkg -> 0 bila ada bukti sesi panjang untuk menurunkan batas FPS
    _udl=$(ad_cget "$1" ses_n_last); case "$_udl" in ''|*[!0-9]*) _udl=0 ;; esac
    [ "$_udl" -ge "$AD_FPS_DOWN_MIN" ]
}

# Refresh maksimum layar (dari device_profile.env), dibaca sekali per proses: batas masuk akal untuk FPS terukur.
AD_RMAX=""
ad_rmax_load() {
    AD_RMAX=$(sed -n 's/^REFRESH_MAX=//p' "$AD_STATE/device_profile.env" 2>/dev/null | tail -n 1)
    case "$AD_RMAX" in ''|*[!0-9]*) AD_RMAX=0 ;; esac
}

# ---- saran resolusi (sekali pakai): dihitung di akhir sesi game dari catatan gabungan ----
ad_ds_pct() {   # nilai downscale game_opts -> persen bulat (off/kosong = 100)
    case "$1" in
        ''|off|default|1|1.0|1.00) printf '100' ;;
        0.[0-9]) printf '%s0' "${1#0.}" ;;
        0.[0-9][0-9]) printf '%s' "${1#0.}" ;;
        *) printf '100' ;;
    esac
}

ad_saran() {   # $1=pkg game; tulis saran/saran_why/saran_ts ke catatan, atau hapus bila tidak ada alasan
    _sp="$1"
    _jp=$(ad_cget "$_sp" jank_pct); _pa=$(ad_cget "$_sp" p1_avg)
    _sm=$(ad_cget "$_sp" stall_max); _sn=$(ad_cget "$_sp" n)
    for _v in "$_jp" "$_pa" "$_sm" "$_sn"; do case "$_v" in ''|*[!0-9]*) return 0 ;; esac; done
    if ! ad_tune_trust "$_sp"; then
        ad_cdel "$_sp" saran; ad_cdel "$_sp" saran_why; ad_cdel "$_sp" saran_ts
        return 0
    fi
    _fps=$(ad_fps_cur "$_sp"); case "$_fps" in ''|*[!0-9]*|0) _fps=0 ;; esac
    _cur=$(ad_ds_pct "$(sed -n "s/^$(printf '%s' "$_sp" | sed 's/\./\\./g'):downscale=//p" "$AD_STATE/game_opts.conf" 2>/dev/null | tail -n 1 | tr -d '[:space:]')")
    _new=""; _why=""
    if [ "$_jp" -ge 30 ]; then _new=$((_cur - 5)); _why="sering tersendat (${_jp}%)"
    elif [ "$_fps" -gt 0 ] && [ $((_pa * 100)) -lt $((_fps * 60)) ]; then _new=$((_cur - 5)); _why="1% low rendah (${_pa} fps)"
    elif [ "$_sm" -gt 400 ]; then _new=$((_cur - 5)); _why="ada jeda ${_sm} ms"
    elif [ "$_jp" -le 5 ] && [ "$_fps" -gt 0 ] && [ $((_pa * 100)) -ge $((_fps * 90)) ] && [ "$_sn" -ge 60 ]; then
        _new=$((_cur + 5)); _why="sudah lancar (p1 ${_pa} fps)"
    fi
    if [ -z "$_new" ] || [ "$_new" -lt 10 ] || [ "$_new" -gt 100 ] || [ "$_new" -eq "$_cur" ]; then
        ad_cdel "$_sp" saran; ad_cdel "$_sp" saran_why; ad_cdel "$_sp" saran_ts
        return 0
    fi
    # sudah pernah ditawarkan dan nilainya belum berubah >= 10 poin: tetap dianggap tampil
    _off=$(ad_cget "$_sp" saran_ditawarkan); case "$_off" in ''|*[!0-9]*) _off="" ;; esac
    if [ -n "$_off" ]; then
        _d=$((_new - _off)); [ "$_d" -lt 0 ] && _d=$((0 - _d))
        [ "$_d" -ge 10 ] && ad_cset "$_sp" saran_tampil 0
    fi
    ad_cset "$_sp" saran "$(printf '%d.%02d' $((_new / 100)) $((_new % 100)))"
    ad_cset "$_sp" saran_why "$_why"
    ad_cset "$_sp" saran_ts "$(date +%s 2>/dev/null)"
}

ad_cdel() {   # $1=pkg $2=key
    _f="$AD_DIR/$1.conf"; [ -f "$_f" ] || return 0
    grep -v "^$2=" "$_f" > "$_f.tmp.$$" 2>/dev/null; mv -f "$_f.tmp.$$" "$_f" 2>/dev/null
}

# ---- preset per game (Grafik / Stabil / Performa), dipelajari dari catatan sesi ----
# Dipelajari hanya dari sesi tanpa preset aktif (pengaturan manual), supaya angkanya tidak ikut
# bergeser setiap kali preset dipakai. Aturan sederhana dan transparan, bukan hasil uji bertahap:
#   Stabil   = resolusi sekarang diturunkan 15/10/0 poin menurut jank dan rasio 1% low terhadap batas FPS,
#              tetapi tidak di bawah resolusi yang sengaja dipilih pengguna (< 100%)
#   Performa = Stabil - 15 poin, Game Mode performance
#   Grafik   = Stabil + 15 poin (maks 100), Game Mode standard
ad_preset_learn() {   # $1=pkg game  [$2=resolusi acuan dalam persen; diberikan = hitung ulang paksa]
    _lp="$1"
    case "$2" in ''|*[!0-9]*) _ref="" ;; *) _ref="$2" ;; esac
    [ -z "$_ref" ] && [ -n "$(sed -n "s/^$(printf '%s' "$_lp" | sed 's/\./\\./g'):PRESET=//p" "$AD_STATE/game_opts.conf" 2>/dev/null | tail -n 1)" ] && return 0
    _jp=$(ad_cget "$_lp" jank_pct); _pa=$(ad_cget "$_lp" p1_avg); _sn=$(ad_cget "$_lp" n)
    for _v in "$_jp" "$_pa" "$_sn"; do case "$_v" in ''|*[!0-9]*) return 0 ;; esac; done
    [ "$_sn" -ge 60 ] || return 0
    ad_tune_trust "$_lp" || { ad_log "preset: $_lp tidak dihitung, $AD_TRUST_WHY"; return 0; }
    _fps=$(ad_fps_cur "$_lp"); case "$_fps" in ''|*[!0-9]*|0) _fps=$(ad_cget "$_lp" fps_auto) ;; esac
    case "$_fps" in ''|*[!0-9]*|0) _fps=30 ;; esac
    _cur=$(ad_ds_pct "$(sed -n "s/^$(printf '%s' "$_lp" | sed 's/\./\\./g'):downscale=//p" "$AD_STATE/game_opts.conf" 2>/dev/null | tail -n 1 | tr -d '[:space:]')")
    [ -n "$_ref" ] && _cur=$_ref
    # Resolusi yang sengaja diturunkan pengguna (< 100) dianggap batas bawahnya: preset tidak
    # menurunkan lagi di bawah itu. Bawaan 100 boleh turun sampai 40.
    _floor=40; [ "$_cur" -lt 100 ] && [ "$_cur" -gt 40 ] && _floor=$_cur
    [ "$_cur" -le 40 ] && _floor=$_cur
    _r=$((_pa * 100 / _fps))
    if [ "$_jp" -ge 30 ] || [ "$_r" -lt 60 ]; then _st=$((_cur - 15))
    elif [ "$_jp" -ge 15 ] || [ "$_r" -lt 80 ]; then _st=$((_cur - 10))
    else _st=$_cur; fi
    [ "$_st" -lt "$_floor" ] && _st=$_floor
    [ "$_st" -gt 100 ] && _st=100
    _pf=$((_st - 15)); [ "$_pf" -lt "$_floor" ] && _pf=$_floor
    _gr=$((_st + 15)); [ "$_gr" -gt 100 ] && _gr=100
    # Batas FPS ikut hasil ukur: 1% low >= 92% batas = HP sanggup lebih, Grafik naik satu tangga;
    # 1% low < 60% batas = kewalahan, Stabil dan Performa turun satu tangga (minimal 30).
    # Catatan: selama batas dipasang, ukuran mentok di batas itu; kemampuan penuh baru terlihat
    # kalau game pernah dimainkan tanpa batas (fps_auto dari ad_fps_once dipakai sebagai acuan).
    _fa=$(ad_cget "$_lp" fps_auto); case "$_fa" in ''|*[!0-9]*|0) _fa="" ;; esac
    _base=${_fa:-$_fps}
    _fs=$_base; _fp=$_base; _fg=$_base
    if [ $((_pa * 100)) -ge $((_base * 92)) ]; then _fg=$(ad_fps_step up "$_base")
    elif [ $((_pa * 100)) -lt $((_base * 60)) ]; then
        # menurunkan batas FPS butuh sesi panjang; tanpa itu batas dibiarkan di nilai sekarang
        if ad_fps_down_ok "$_lp"; then _fs=$(ad_fps_step down "$_base"); _fp=$_fs
        else ad_log "preset: $_lp batas FPS tidak diturunkan, bukti sesi belum cukup (perlu $AD_FPS_DOWN_MIN sampel valid)"; fi
    fi
    ad_cset "$_lp" pre_stabil "$(ad_ds_fmt $_st),$_fs,performance"
    ad_cset "$_lp" pre_performa "$(ad_ds_fmt $_pf),$_fp,performance"
    ad_cset "$_lp" pre_grafik "$(ad_ds_fmt $_gr),$_fg,standard"
}

ad_fps_step() {   # $1=up|down $2=fps -> tangga 30 45 60 90 120 (naik tidak melewati refresh maksimum layar)
    _mx=$(sed -n 's/^REFRESH_MAX=//p' "$AD_STATE/device_profile.env" 2>/dev/null | tail -n 1)
    case "$_mx" in ''|*[!0-9]*) _mx=60 ;; esac
    _prev=30; _res=$2
    for _t in 30 45 60 90 120; do
        [ "$_t" -le "$_mx" ] || break
        if [ "$1" = up ] && [ "$_t" -gt "$2" ]; then _res=$_t; break; fi
        if [ "$1" = down ] && [ "$_t" -ge "$2" ]; then _res=$_prev; break; fi
        _prev=$_t
    done
    printf '%s' "$_res"
}

ad_ds_fmt() {   # persen -> nilai downscale (100 = off)
    if [ "$1" -ge 100 ]; then printf 'off'; else printf '%d.%02d' $(($1 / 100)) $(($1 % 100)); fi
}

# ---- penyetelan otomatis resolusi + FPS per game (umpan balik antar sesi) ----
# Setiap sesi game yang datanya cukup: tersendat -> resolusi turun 5 poin (FPS turun satu tangga bila
# parah), sangat lancar -> naik 5 poin (FPS naik satu tangga). Resolusi dibatasi lantai menurut kelas HP
# (low 55, mid 60, high 70) dan 100. Statistik direset setiap ada perubahan supaya sesi berikutnya
# mengukur pengaturan yang baru. Nilai dipasang lebih dulu (pre-arm) dan berlaku di buka berikutnya.
AD_AUTO_MIN_N="${AD_AUTO_MIN_N:-24}"   # 24 sampel x 10 dtk = 4 menit main
# Guard penyetel otomatis (auto tune + preset): dulu satu sesi pendek / data palsu cukup untuk menurunkan resolusi dan
# FPS (audit 1 Des: sampel n=60 jank 100% -> FPS 60->45 dipasang tiap boot padahal game lancar).
AD_TUNE_SESS_MIN="${AD_TUNE_SESS_MIN:-30}"     # sesi TERAKHIR harus punya >= 30 sampel valid (5 menit main, bukan loading)
AD_FPS_DOWN_MIN="${AD_FPS_DOWN_MIN:-120}"      # menurunkan batas FPS: sesi terakhir >= 120 sampel valid (20 menit main)
AD_TRUST_JANK_MAX="${AD_TRUST_JANK_MAX:-90}"   # tersendat >= 90% hampir sepanjang waktu = pengukuran meragukan, bukan game
AD_TRUST_P1_MIN="${AD_TRUST_P1_MIN:-5}"        # 1% low rata-rata <= 5 FPS = idem
ad_auto_tune() {   # $1=pkg game
    _ap="$1"
    ad_game_manual "$_ap" && { ad_log "auto: $_ap mode Suhsin, resolusi/FPS tidak disentuh"; return 0; }
    _ore=$(printf '%s' "$_ap" | sed 's/\./\\./g')
    [ "$(sed -n "s/^$_ore:AUTO=//p" "$AD_STATE/game_opts.conf" 2>/dev/null | tail -n 1)" = "off" ] && return 0
    # resolusi / FPS yang diisi pengguna tidak digeser
    _mr=$(sed -n "s/^$_ore:MRES=//p" "$AD_STATE/game_opts.conf" 2>/dev/null | tail -n 1)
    _mf=$(sed -n "s/^$_ore:MFPS=//p" "$AD_STATE/game_opts.conf" 2>/dev/null | tail -n 1)
    [ "$_mr" = on ] && [ "$_mf" = on ] && { ad_log "auto: $_ap resolusi dan FPS diatur manual, tidak disentuh"; return 0; }
    _jp=$(ad_cget "$_ap" jank_pct); _pa=$(ad_cget "$_ap" p1_avg); _sn=$(ad_cget "$_ap" n)
    for _v in "$_jp" "$_pa" "$_sn"; do case "$_v" in ''|*[!0-9]*) return 0 ;; esac; done
    [ "$_sn" -ge "$AD_AUTO_MIN_N" ] || return 0
    ad_tune_trust "$_ap" || { ad_log "auto: $_ap dilewati, $AD_TRUST_WHY"; return 0; }
    _tier=$(sed -n 's/^DEVICE_TIER=//p' "$AD_STATE/detected.conf" 2>/dev/null | tail -n 1 | tr -d '"[:space:]')
    case "$_tier" in low) _floor=${AD_AUTO_FLOOR_LOW:-55} ;; high) _floor=${AD_AUTO_FLOOR_HIGH:-70} ;; *) _floor=${AD_AUTO_FLOOR_MID:-60} ;; esac
    _cur=$(ad_ds_pct "$(sed -n "s/^$_ore:downscale=//p" "$AD_STATE/game_opts.conf" 2>/dev/null | tail -n 1 | tr -d '[:space:]')")
    _fps=$(ad_fps_cur "$_ap"); case "$_fps" in ''|*[!0-9]*|0) _fps=$(ad_cget "$_ap" fps_auto) ;; esac
    case "$_fps" in ''|*[!0-9]*|0) _fps="" ;; esac
    _nds=$_cur; _nfps=$_fps
    _r=100; [ -n "$_fps" ] && _r=$((_pa * 100 / _fps))
    if [ "$_jp" -ge 30 ] || [ "$_r" -lt 60 ]; then
        _nds=$((_cur - 5))
        if { [ "$_jp" -ge 40 ] || [ "$_r" -lt 50 ]; } && [ -n "$_fps" ]; then
            if ad_fps_down_ok "$_ap"; then _nfps=$(ad_fps_step down "$_fps")
            else ad_log "auto: $_ap batas FPS tidak diturunkan, bukti sesi belum cukup (perlu $AD_FPS_DOWN_MIN sampel valid)"; fi
        fi
    elif [ "$_jp" -le 5 ] && [ "$_r" -ge 92 ]; then
        _nds=$((_cur + 5))
        [ -n "$_fps" ] && _nfps=$(ad_fps_step up "$_fps")
    fi
    [ "$_nds" -lt "$_floor" ] && _nds=$_floor
    [ "$_nds" -gt 100 ] && _nds=100
    _wds=$(ad_ds_fmt "$_nds"); _wfps=${_nfps:-keep}
    [ "$_mr" = on ] && { _nds=$_cur; _wds=keep; }
    [ "$_mf" = on ] && { _nfps=$_fps; _wfps=keep; }
    _chg=0
    [ "$_nds" != "$_cur" ] && _chg=1
    [ "$_nfps" != "$_fps" ] && _chg=1
    _aok=1
    _aset=$(sh "${AD_HSC:-$AD_COMMON/hsinctl.sh}" \
        gameauto set "$_ap" "$_wds" "$_wfps" 2>&1) \
        || { _aok=0; ad_log "auto: $_ap gagal menyimpan pengaturan ($_aset)"; }
    if [ "$_chg" = 1 ] && [ "$_aok" = "1" ]; then
        _f="$AD_DIR/$_ap.conf"
        grep -v -E '^(n|sum_p1|p1_min|stall_max|jank_n|p1_avg|jank_pct|saran|saran_why|saran_ts|ses_n_last)=' "$_f" > "$_f.tmp.$$" 2>/dev/null \
            && mv -f "$_f.tmp.$$" "$_f" 2>/dev/null
        ad_log "auto: $_ap resolusi $_cur%->$_nds% fps ${_fps:--}->${_nfps:--} (jank=${_jp}% p1=${_pa} lantai=$_floor)"
    fi
}

ad_end() {
    [ "$AD_OPEN" = "1" ] || return 0
    _tail=""
    ad_flush
    [ "$AD_IS_GAME" = "1" ] && ad_cset "$AD_PKG" ses_n_last "$AD_SESS_N"
    [ "$AD_IS_GAME" = "1" ] && ad_saran "$AD_PKG"
    [ "$AD_IS_GAME" = "1" ] && ad_preset_learn "$AD_PKG"
    [ "$AD_IS_GAME" = "1" ] && ad_auto_tune "$AD_PKG"
    _sfa=-; _sjp=-
    if [ "$AD_SESS_N" -gt 0 ]; then _sfa=$((AD_SESS_SA / AD_SESS_N)); _sjp=$((AD_SESS_SJ * 100 / AD_SESS_N)); fi
    _tail="sesi: fps_rata=$_sfa tersendat=${_sjp}% sampel=$AD_SESS_N loading=${AD_LOADSECS}s | riwayat: fps_rata=$(ad_cget "$AD_PKG" fps_avg) 1%low_rata=$(ad_cget "$AD_PKG" p1_avg) 1%low_min=$(ad_cget "$AD_PKG" p1_min) tersendat=$(ad_cget "$AD_PKG" jank_pct)%"
    [ "$AD_OWN" = "1" ] && ad_own_off selesai
    ad_kbase_own_restore
    rm -f "$AD_STATE/.adapt_now" 2>/dev/null
    ad_log "selesai $AD_PKG beban=$AD_BEBAN $_tail"
    AD_PKG=""
    AD_OPEN=0
    AD_LEAVE_T0=0
    AD_BEBAN=""
    AD_JANK_SECS=0
    AD_CALM_SECS=0
    AD_WN=0; AD_WJ=0; AD_PREV_JR=-1
    AD_TRIED_LVL=""; AD_HELP_LVL=0; AD_BAD_LVL=0
}

# Profil opsional (didefinisikan monitor.sh); tanpa monitor (tes) jadi kosong.
command -v prof_lap >/dev/null 2>&1 || prof_lap() { :; }

# Grace keluar game: app lain di depan sebentar (tarik notifikasi, balas chat, ganti app) tidak mengakhiri sesi Hsin.
# Beban, lantai, dan statistik tetap; sesi baru berakhir bila game tak kembali dalam AD_GRACE_SEC (20-30 dtk).
# Kembalinya game membatalkan hitungan. Game lain di depan = tidak ditahan. 0 = masih ditahan.
ad_grace_sec() {
    case "$AD_GRACE_SEC" in ''|*[!0-9]*) printf 25; return ;; esac
    if [ "$AD_GRACE_SEC" -lt 20 ]; then printf 20; elif [ "$AD_GRACE_SEC" -gt 30 ]; then printf 30; else printf '%s' "$AD_GRACE_SEC"; fi
}

ad_grace_hold() {   # $1=pkg di depan
    if [ "$AD_OPEN" = "1" ] && [ "$AD_IS_GAME" = "1" ] && [ "$AD_PKG" = "$1" ]; then
        if [ "${AD_LEAVE_T0:-0}" -gt 0 ] 2>/dev/null; then
            ad_now; AD_LAST_TS=$AD_NOW; AD_WN=0; AD_WJ=0
            ad_log "kembali ke $AD_PKG dalam grace, sesi dilanjutkan"
            AD_LEAVE_T0=0
        fi
        return 1
    fi
    if [ "$AD_OPEN" != "1" ] || [ "$AD_IS_GAME" != "1" ]; then AD_LEAVE_T0=0; return 1; fi
    # game lain di depan: tidak ada yang ditahan
    if command -v get_game_profile >/dev/null 2>&1 && [ -n "$(get_game_profile "$1")" ]; then AD_LEAVE_T0=0; return 1; fi
    # Paket sensitif (kamera, bank, e-wallet, video call) atau panggilan aktif: tidak ditahan, langsung berhenti.
    if ad_denied "$1" || ad_in_call; then AD_LEAVE_T0=0; return 1; fi
    # Suhsin menyala atau profil puncak: Adapt memang berhenti di jalur ad_tick di bawah
    [ -f "$AD_STATE/.ovd_active" ] && { AD_LEAVE_T0=0; return 1; }
    ad_now
    if [ "${AD_LEAVE_T0:-0}" -le 0 ] 2>/dev/null; then
        AD_LEAVE_T0=$AD_NOW
        ad_log "$AD_PKG ditinggalkan ($1 di depan): sesi ditahan $(ad_grace_sec) dtk"
        return 0
    fi
    [ $((AD_NOW - AD_LEAVE_T0)) -lt "$(ad_grace_sec)" ] && return 0
    ad_log "grace $(ad_grace_sec) dtk habis: $AD_PKG tidak kembali, sesi diakhiri"
    AD_LEAVE_T0=0
    return 1
}

ad_tick() {   # $1=pkg foreground. Dipanggil tiap tick monitor.
    _pkg="$1"
    case "$_pkg" in ''|*[!A-Za-z0-9._]*) return 0 ;; esac

    ad_now   # panaskan offset epoch di shell ini (dipakai subshell sensor)
    ad_grace_hold "$_pkg" && return 0
    if ad_denied "$_pkg"; then
        [ "$AD_OPEN" = "1" ] && ad_end
        return 0
    fi
    # Hanya Puncak/Suhsin yang aktif mematikan Adapt. Profil performance tetap Adapt
    # (mulai dari beban tinggi, lihat ad_tier_beban) supaya tidak mati selamanya setelah Puncak.
    # Suhsin yang sedang menyala memegang frekuensi: Adapt tidak boleh ikut menulis.
    [ -f "$AD_STATE/.ovd_active" ] && { [ "$AD_OPEN" = "1" ] && ad_end; return 0; }
    _apf=""; [ -r "$AD_STATE/active_profile" ] && read -r _apf 2>/dev/null < "$AD_STATE/active_profile"
    case "$_apf" in
        puncak|overdrive)
            [ "$AD_OPEN" = "1" ] && ad_end
            return 0
            ;;
    esac
    if [ "$AD_OPEN" = "1" ] && [ "$AD_PKG" != "$_pkg" ]; then
        ad_end    # pindah aplikasi: semua kembali normal
    fi
    [ "$AD_OPEN" = "1" ] || { ad_own_recover; ad_open "$_pkg"; }
    prof_lap a_open

    # Hsin memegang frekuensi: pid uperf/fas-rs yang lahir ulang ikut dibekukan (tiap >=20 dtk).
    if [ "$AD_OWN" = "1" ]; then
        if [ ! -f "$AD_OWN_FILE" ]; then
            AD_OWN=0   # penanda dicabut pihak lain (Puncak): jangan menulis frekuensi lagi
        else
            ad_now; _ozn=$AD_NOW
            case "$_ozn" in ''|*[!0-9]*) _ozn=0 ;; esac
            if [ $((_ozn - AD_OWN_FZ_TS)) -ge 20 ]; then
                AD_OWN_FZ_TS=$_ozn
                if [ -n "$(pidof "$AD_PKG" 2>/dev/null)" ]; then ad_own_freeze; else ad_own_off "game mati"; fi
            fi
        fi
    fi

    # Pembersih RAM otomatis saat sempit (memfx: PSI + ambang + jeda sendiri).
    command -v mf_relief_tick >/dev/null 2>&1 && mf_relief_tick "$_pkg"
    prof_lap a_mf

    # --- ukur ---
    _st=""
    if command -v monitor_fps_stat_v >/dev/null 2>&1; then
        # Hasil dibagi dengan check_fps_floor (satu perhitungan per detik, tanpa subshell).
        monitor_fps_stat_v "${AD_STATE}/fpsd.out" "$_pkg" 2>/dev/null && _st=$MONITOR_FS
    elif command -v monitor_fps_stat >/dev/null 2>&1; then
        _st=$(monitor_fps_stat "${AD_STATE}/fpsd.out" "$_pkg" 2>/dev/null)
    fi
    _p1=""; _avg=""; _stall=""
    if [ -n "$_st" ]; then
        _p1=${_st%% *}
        _rest=${_st#* }
        _avg=${_rest%% *}
        _stall=${_rest##* }
    fi
    case "$_p1$_avg$_stall" in
        ''|*[!0-9]*) _p1=""; _avg=""; _stall="" ;;
    esac
    # Validasi terhadap layar: FPS rata-rata di atas refresh maksimum (+20%) mustahil untuk satu game = sumber salah
    # (mis. layer ganda). Sampel dibuang, bukan dipakai menilai.
    if [ -n "$_avg" ]; then
        [ -n "$AD_RMAX" ] || ad_rmax_load
        if [ "$AD_RMAX" -gt 0 ] && [ "$_avg" -gt $((AD_RMAX * 12 / 10)) ]; then
            [ "${AD_RMAX_WARN:-0}" = "1" ] || { AD_RMAX_WARN=1; ad_log "sampel FPS ditolak: $_pkg rata-rata $_avg melebihi refresh layar ${AD_RMAX} Hz"; }
            _p1=""; _avg=""; _stall=""
        fi
    fi
    ad_psi_v cpu; _pc=$AD_R; case "$_pc" in ''|*[!0-9]*) _pc=0 ;; esac
    prof_lap a_psic
    ad_psi_v io; _pi=$AD_R; case "$_pi" in ''|*[!0-9]*) _pi=0 ;; esac
    ad_memavail_v; _mem=$AD_R; case "$_mem" in ''|*[!0-9]*) _mem=99999999 ;; esac
    prof_lap a_mem
    ad_temp_v; _tmp=$AD_R; case "$_tmp" in ''|*[!0-9]*) _tmp=0 ;; esac
    prof_lap a_temp
    ad_soc_temp_v; _soc=$AD_R; case "$_soc" in ''|*[!0-9]*) _soc=0 ;; esac
    prof_lap a_soc
    ad_batt_v; _bat=$AD_R; case "$_bat" in ''|*[!0-9]*) _bat=100 ;; esac
    prof_lap a_bat

    # --- nilai: tersendat atau lancar ---
    _jank=0; _calm=0; _why=""
    _tgt=0
    if [ "$AD_IS_GAME" = "1" ]; then
        _tgt=$(ad_fps_cur "$_pkg")
        case "$_tgt" in ''|*[!0-9]*) _tgt=0 ;; esac
        if [ "$_tgt" -gt 0 ] && [ "${AD_RMAX:-0}" -gt 0 ] && [ "$_tgt" -gt "$AD_RMAX" ]; then _tgt=$AD_RMAX; fi
    fi
    if [ -n "$_avg" ] && [ "$_avg" -ge "$AD_AVG_MIN" ]; then
        if [ "$_p1" -lt "$AD_TARGET_P1" ]; then _jank=1; _why="1%low=$_p1 rata=$_avg"; fi
        # Frame pacing: 1% low jauh di bawah rata-rata = ada drop besar walau
        # FPS rata-rata masih kelihatan bagus (mis. 30 turun ke 15 sebentar).
        if [ $((_p1 * 100)) -lt $((_avg * AD_P1_RATIO)) ]; then
            _jank=1; _why=${_why:-"p1=$_p1 rata=$_avg"}
        fi
        if [ "$_stall" -gt "$AD_STALL_JANK" ]; then _jank=1; _why=${_why:-"jeda=${_stall}ms"}; fi
        # Target FPS game (batas yang dipasang, tidak melebihi refresh layar): rata-rata di bawah 90% = tersendat.
        if [ "$_tgt" -gt 0 ] && [ $((_avg * 100)) -lt $((_tgt * 90)) ]; then
            _jank=1; _why=${_why:-"rata=$_avg target=$_tgt"}
        fi
    fi
    if [ "$_jank" -eq 0 ]; then
        if [ "$_pc" -ge "$AD_PSI_CPU" ]; then _jank=1; _why="tekanan cpu=$_pc"; fi
        if [ "$_pi" -ge "$AD_PSI_IO" ]; then _jank=1; _why=${_why:-"tekanan io=$_pi"}; fi
        if [ "$_mem" -lt "$AD_MEM_MIN_KB" ]; then _jank=1; _why=${_why:-"ram=$((_mem / 1024))MB"}; fi
    fi
    if [ "$_jank" -eq 0 ]; then
        _calm=1
        if [ -n "$_avg" ] && [ "$_avg" -ge "$AD_AVG_MIN" ]; then
            if [ -n "$_p1" ] && [ "$_p1" -lt "$AD_TARGET_P1" ]; then _calm=0; fi
            if [ "$_tgt" -gt 0 ] && [ $((_avg * 100)) -lt $((_tgt * 90)) ]; then _calm=0; fi
            if [ -n "$_p1" ] && [ $((_p1 * 100)) -lt $((_avg * AD_P1_RATIO)) ]; then _calm=0; fi
        fi
        [ "$_pc" -ge 30 ] && _calm=0
        [ "$_pi" -ge 10 ] && _calm=0
        [ "$_mem" -lt 700000 ] && _calm=0
    fi

    [ -n "$_avg" ] && AD_LAST_AVG=$_avg
    AD_WN=$((AD_WN + 1))
    [ "$_jank" -eq 1 ] && AD_WJ=$((AD_WJ + 1))

    # --- akumulasi waktu (bukan jumlah tick: interval game dan app beda) ---
    ad_now; _now=$AD_NOW
    case "$_now" in ''|*[!0-9]*) _now=$AD_LAST_TS ;; esac
    _dt=$((_now - AD_LAST_TS))
    [ "$_dt" -gt 30 ] && _dt=30
    [ "$_dt" -lt 0 ] && _dt=0
    AD_LAST_TS=$_now
    [ "$AI_ON" = 1 ] && ai_heat "$_now" "$_soc"

    # Awal sesi game = loading dan pemanasan. Jangan pakai jatah naik di sini,
    # karena dulu dua kenaikan habis sebelum game benar-benar mulai.
    _warm=0
    if [ "$AD_IS_GAME" = "1" ] && [ $((_now - AD_OPEN_TS)) -lt "$AD_WARM_EFF" ] 2>/dev/null; then
        _jank=0; _calm=0; _warm=1
    fi
    # Loading dikenali dari POLA, bukan angka tetap: jendela dengan FPS rata-rata < AD_LOAD_FPS
    # (atau jeda sangat panjang) yang berlangsung sebentar = loading; dibuang dari statistik.
    # "Sebentar" dipelajari per game dari loading sebelumnya (ad_load_limit). Kalau rendahnya
    # lebih lama dari batas itu, itu drop sungguhan: dicatat sebagai tersendat dan boleh memicu
    # kenaikan beban. Jendela 10 dtk sesudah loading juga dibuang (masih campuran).
    if [ "$AD_IS_GAME" = "1" ] && [ "$_warm" = "0" ] && [ -n "$_avg" ]; then
        if [ "$_avg" -lt "$AD_LOAD_FPS" ] || [ "${_stall:-0}" -ge "$AD_STALL_LOADING" ]; then
            [ "$AD_LRUN" -eq 0 ] && AD_LLIM=$(ad_load_limit)
            AD_LRUN=$((AD_LRUN + _dt))
            if [ "$AD_LRUN" -le "$AD_LLIM" ]; then
                _jank=0; _calm=0; _warm=1; AD_LOADSECS=$((AD_LOADSECS + _dt))
            else
                _jank=1; _calm=0; _why="drop panjang ${AD_LRUN}s fps=$_avg"
                if [ "$AD_LREAL" = "0" ]; then
                    AD_LREAL=1
                    ad_log "drop panjang: $AD_PKG fps=$_avg sudah ${AD_LRUN}s (batas loading game ini ${AD_LLIM}s), dihitung tersendat"
                fi
            fi
        else
            if [ "$AD_LRUN" -gt 0 ]; then
                # pulih: rentang yang cukup panjang dipelajari sebagai loading game ini
                [ "$AD_LRUN" -ge "$AD_LOAD_MIN_LEARN" ] && [ "$AD_LRUN" -le 300 ] && ad_load_learn "$AD_LRUN"
                AD_LTAIL=$((_now + AD_SAMP_GAP)); AD_LRUN=0; AD_LREAL=0
            fi
            if [ "$AD_LTAIL" -gt "$_now" ]; then _jank=0; _calm=0; _warm=1; fi
        fi
    fi
    # Jeda sangat panjang (loading, pindah area, app ditahan) bukan masalah render.
    # Tanpa ini satu freeze 2 detik menurunkan resolusi sesi berikutnya.
    if [ "${_stall:-0}" -ge "$AD_STALL_LOADING" ] 2>/dev/null; then _jank=0; _calm=0; _warm=1; fi

    # --- batas FPS mengikuti kemampuan nyata perangkat (sekali per sesi) ---
    if [ "$AD_IS_GAME" = "1" ] && [ "$AD_FPS_TRIED" = "0" ] && [ -n "$_avg" ] && [ -n "$_p1" ] \
        && [ $((_now - AD_OPEN_TS)) -ge "$AD_WARM_EFF" ] 2>/dev/null; then
        AD_FPS_TRIED=1
        ad_fps_once "$_avg" "$_p1"
    fi
    if [ "$_jank" -eq 1 ]; then
        AD_JANK_SECS=$((AD_JANK_SECS + _dt)); AD_CALM_SECS=0
    elif [ "$_calm" -eq 1 ]; then
        AD_CALM_SECS=$((AD_CALM_SECS + _dt)); AD_JANK_SECS=0
    fi

    # Sesi panjang (main 1-2 jam): jatah naik diisi ulang tiap 10 menit main,
    # tidak perlu menunggu lancar. Tanpa ini jatah habis di menit awal lalu area
    # berat yang datang belakangan tidak pernah ditolong.
    if [ $((_now - AD_LAST_RESET)) -ge "$AD_RAISE_RESET" ] 2>/dev/null; then
        AD_LAST_RESET=$_now
        if [ "$AD_RAISE_N" -gt 0 ]; then
            AD_RAISE_N=0
            ad_log "jatah naik diisi ulang ($(($AD_RAISE_RESET / 60)) menit main, $AD_PKG)"
        fi
        # Satu kesempatan lagi untuk tingkat yang dulu dinilai sia-sia, supaya
        # satu pengukuran keliru (mis. saat loading) tidak mengunci sesi.
        AD_BAD_LVL=0
    fi

    # Reset dari APK/hsinctl (gameauto reset): buang sampel yang masih di memori supaya
    # tidak ditulis balik ke statistik yang baru saja dikosongkan.
    if [ -f "$AD_DIR/$AD_PKG.reset" ]; then
        AD_SN=0; AD_SS=0; AD_SJ=0; AD_SMIN=""; AD_SSTALL=0; AD_SA=0; AD_SNA=0
        rm -f "$AD_DIR/$AD_PKG.reset" 2>/dev/null
        if [ "$AI_ON" = 1 ]; then ai_forget; fi
        ad_log "statistik $AD_PKG direset dari luar, sampel di memori dibuang"
    fi
    # Game sudah lewat pemanasan 60 dtk tanpa satu sampel pun: catat sebabnya (sekali per sesi).
    if [ "$AD_IS_GAME" = "1" ] && [ "$AD_GOT_SAMPLE" = "0" ] && [ "$AD_NOSAMP_WARN" = "0" ] \
        && [ $((_now - AD_OPEN_TS)) -ge $((AD_WARM_EFF + 60)) ] 2>/dev/null; then
        AD_NOSAMP_WARN=1
        ad_log "peringatan: $AD_PKG belum menghasilkan sampel FPS setelah $((_now - AD_OPEN_TS)) dtk; fpsd.status=[$(head -n 1 "$AD_STATE/fpsd.status" 2>/dev/null)]"
    fi

    # --- catat sampel (gabungan) ---
    # Sampel pemanasan/loading tidak dicatat: dulu 1% low-nya menarik rata-rata
    # turun, lalu auto tune menurunkan resolusi karena beban loading, bukan main.
    if [ -n "$_p1" ] && [ "$_warm" = "0" ] && [ $((_now - AD_LAST_SAMP_TS)) -ge "$AD_SAMP_GAP" ]; then
        AD_LAST_SAMP_TS=$_now
        AD_GOT_SAMPLE=1
        AD_SN=$((AD_SN + 1))
        AD_SS=$((AD_SS + _p1))
        AD_SESS_N=$((AD_SESS_N + 1))
        if [ -n "$_avg" ]; then AD_SA=$((AD_SA + _avg)); AD_SNA=$((AD_SNA + 1)); AD_SESS_SA=$((AD_SESS_SA + _avg)); fi
        [ "$_jank" -eq 1 ] && AD_SESS_SJ=$((AD_SESS_SJ + 1))
        if [ -z "$AD_SMIN" ] || [ "$_p1" -lt "$AD_SMIN" ]; then AD_SMIN=$_p1; fi
        [ "${_stall:-0}" -gt "$AD_SSTALL" ] && AD_SSTALL=$_stall
        [ "$_jank" -eq 1 ] && AD_SJ=$((AD_SJ + 1))
        # bukti AI: hanya sampel milik tingkat ini (bukan sisa tingkat lama, bukan patah karena RAM/IO)
        if [ "$AI_ON" = 1 ] && [ $((_now - AD_LAST_CHG)) -ge "$AD_SAMP_GAP" ] && [ -z "$AD_OWN_HOLD" ]; then
            case "$_why" in ram=*|"tekanan io"*) ;; *) ai_note "$AD_BEBAN" "$_jank" "$_soc" "$_p1" ;; esac
        fi
    fi

    # Simpan berkala (hanya bila ada sampel baru, jadi tidak menulis n=0 palsu).
    if [ "$AD_SN" -gt 0 ] && [ $((_now - AD_LAST_SAVE_TS)) -ge "$AD_SAVE_EVERY" ] 2>/dev/null; then
        AD_LAST_SAVE_TS=$_now
        ad_save
    fi

    # --- putuskan ---
    ad_max_beban_v; _max=$AD_R
    _gap_ok=0
    [ $((_now - AD_LAST_CHG)) -ge "$AD_CHG_GAP" ] 2>/dev/null && _gap_ok=1

    # Suhu kritis: menang atas segalanya, langsung turunkan satu tingkat.
    if [ "$_tmp" -ge "$AD_TEMP_CRIT" ] && [ "$AD_BEBAN" -gt 0 ] && [ "$_gap_ok" = "1" ]; then
        AD_BEBAN=$((AD_BEBAN - 1)); AD_LAST_CHG=$_now; AD_CALM_SECS=0; AD_JANK_SECS=0
        ad_apply; ad_flush
        ad_log "turun: suhu baterai $((_tmp / 1000))C kritis, beban=$AD_BEBAN ($AD_PKG)"
        return 0
    fi
    if [ "$_soc" -ge "$AD_SOC_CRIT" ] && [ "$AD_BEBAN" -gt 0 ] && [ "$_gap_ok" = "1" ]; then
        AD_BEBAN=$((AD_BEBAN - 1)); AD_LAST_CHG=$_now; AD_CALM_SECS=0; AD_JANK_SECS=0
        ad_apply; ad_flush
        ad_log "turun: suhu otak HP $((_soc / 1000))C kritis, beban=$AD_BEBAN ($AD_PKG)"
        return 0
    fi

    # AI: diprediksi kena batas panas dan sekarang lancar -> turun satu tingkat lebih dulu.
    if [ "$AI_ON" = 1 ] && [ "$_gap_ok" = "1" ] && [ -z "$AD_TRIED_LVL" ] && [ "$AD_CALM_SECS" -ge "$AI_CALM" ] \
        && ai_preempt "$_now" "$AD_BEBAN" "${AD_HELP_LVL:-0}"; then
        AD_BEBAN=$((AD_BEBAN - 1)); AD_LAST_CHG=$_now; AD_CALM_SECS=0; AD_JANK_SECS=0
        ad_apply; ad_flush
        ad_log "AI: turun dini ke beban $AD_BEBAN, suhu sekarang $((_soc / 1000))C diprediksi $((AI_PRED / 1000))C ($AD_PKG)"
        return 0
    fi

    if [ "$AD_JANK_SECS" -ge "$AD_RAISE_SECS" ] && [ "$_gap_ok" = "1" ]; then
        AD_JANK_SECS=0
        _hlp=-1
        [ -n "$AD_TRIED_LVL" ] && _hlp=$(ad_raise_helped)
        if [ -n "$AD_TRIED_LVL" ] && [ "$_hlp" = "1" ]; then
            # Kenaikan terakhir terbukti menolong di perangkat ini: tingkat itu
            # dipertahankan, tidak diturunkan hanya karena masih ada tersendat.
            AD_HELP_LVL=$AD_TRIED_LVL
            AD_TRIED_LVL=""
            _pv="?"
            [ "${AD_PREV_JR:--1}" -ge 0 ] 2>/dev/null && _pv="${AD_PREV_JR}/1000"
            ad_log "tahan: naik ke $AD_HELP_LVL menolong (jank $(ad_wj_r)/1000, dulu $_pv), tetap beban $AD_BEBAN ($AD_PKG)"
        elif [ -n "$AD_TRIED_LVL" ] && [ "$_hlp" = "0" ]; then
            # Kenaikan tidak menolong: mundur satu tingkat dan catat tingkat itu
            # supaya tidak dicoba lagi sesi ini (dulu naik-turun 1-2-3-1 terus,
            # dan itu sendiri yang bikin gambar patah).
            _bad=$AD_TRIED_LVL; _jr=$(ad_wj_r)
            AD_TRIED_LVL=""
            [ "$_bad" -ge 2 ] 2>/dev/null && AD_BAD_LVL=$_bad
            _msg="turun: naik ke $_bad tidak menolong (jank ${_jr}/1000), beban=$((AD_BEBAN - 1))"
            [ "$AD_BAD_LVL" = "$_bad" ] && _msg="$_msg, beban $_bad dilewati sesi ini"
            if [ "$AD_BEBAN" -gt 0 ] && { [ "$AD_IS_GAME" != "1" ] || [ "$AD_BEBAN" -gt 1 ]; }; then
                AD_BEBAN=$((AD_BEBAN - 1)); AD_LAST_CHG=$_now
                ad_apply; ad_flush
                ad_log "$_msg ($AD_PKG)"
            else
                ad_log "mentok: naik ke $_bad tidak menolong (jank ${_jr}/1000), tetap beban $AD_BEBAN ($AD_PKG)"
            fi
        elif [ -n "$AD_TRIED_LVL" ]; then
            :   # sampel belum cukup untuk menilai; jangan naik lagi dulu
        elif [ "$_tmp" -ge "$AD_TEMP_MAX" ]; then
            ad_log "tahan: suhu baterai $((_tmp / 1000))C, tidak menaikkan beban ($AD_PKG)"
        elif [ "$_soc" -ge "$AD_SOC_MAX" ]; then
            ad_log "tahan: suhu otak HP $((_soc / 1000))C, tidak menaikkan beban ($AD_PKG)"
        elif [ "$_bat" -le "$AD_BATT_MIN" ]; then
            ad_log "tahan: baterai ${_bat}%, tidak menaikkan beban ($AD_PKG)"
        elif ad_in_call; then
            ad_log "tahan: ada panggilan aktif ($AD_PKG)"
        elif [ "${_why#ram=}" != "$_why" ]; then
            # RAM sempit bukan masalah GPU: menaikkan kbase tidak menolong.
            # Pembersihan RAM otomatis lewat mf_relief_tick di atas.
            if [ $((_now - AD_LAST_MENTOK)) -ge 120 ] 2>/dev/null; then
                AD_LAST_MENTOK=$_now
                ad_log "tahan: ram sempit ($_why), tidak menaikkan beban ($AD_PKG)"
            fi
        elif [ "$AD_BEBAN" -lt "$_max" ] && [ "$AD_RAISE_N" -lt "$AD_MAX_RAISE" ]; then
            AD_PREV_JR=$(ad_wj_r)
            AD_BEBAN=$((AD_BEBAN + 1)); AD_RAISE_N=$((AD_RAISE_N + 1)); AD_LAST_CHG=$_now
            ad_apply
            AD_TRIED_LVL=$AD_BEBAN
            ad_flush
            ad_log "naik: $AD_PKG beban=$AD_BEBAN (ke-$AD_RAISE_N/$AD_MAX_RAISE) ($_why) suhu=$((_tmp / 1000))C ram=$((_mem / 1024))MB"
        elif [ "$AD_BEBAN" -gt "${AD_HELP_LVL:-0}" ] \
            && { [ "$AD_IS_GAME" != "1" ] || [ "$AD_BEBAN" -gt 1 ]; }; then
            # Tidak ada kenaikan yang bisa dinilai, tetapi masih tersendat:
            # mundur supaya tidak menambah panas. Tingkat yang sudah terbukti
            # menolong tidak diturunkan. Game berhenti di beban 1.
            AD_BEBAN=$((AD_BEBAN - 1)); AD_LAST_CHG=$_now
            ad_apply
            ad_flush
            ad_log "turun: naik tidak menolong, beban=$AD_BEBAN ($AD_PKG) ($_why)"
        elif [ $((_now - AD_LAST_MENTOK)) -ge 120 ] 2>/dev/null; then
            AD_LAST_MENTOK=$_now
            ad_log "mentok: $AD_PKG beban=$AD_BEBAN ($_why) suhu=$((_tmp / 1000))C"
        fi
    elif [ "$AD_CALM_SECS" -ge "$AD_LOWER_SECS" ] && [ -n "$AD_TRIED_LVL" ]; then
        # Lancar tepat setelah naik = naik itu menolong. Tingkatnya dipakai
        # terus, jangan diturunkan lagi (itu yang bikin naik-turun berulang).
        AD_CALM_SECS=0
        AD_HELP_LVL=$AD_TRIED_LVL; AD_TRIED_LVL=""
        ad_log "tahan: naik ke $AD_HELP_LVL menolong (lancar $AD_LOWER_SECS s), tetap beban $AD_BEBAN ($AD_PKG)"
    elif [ "$AD_CALM_SECS" -ge "$AD_LOWER_SECS" ] && [ "$AD_BEBAN" -gt "${AD_HELP_LVL:-0}" ] && [ "$_gap_ok" = "1" ] \
        && { [ "$AD_IS_GAME" != "1" ] || { [ "$AD_GAME_LOWER" = "1" ] && [ "$AD_BEBAN" -gt 1 ]; }; }; then
        AD_CALM_SECS=0
        AD_BEBAN=$((AD_BEBAN - 1)); AD_LAST_CHG=$_now
        ad_apply
        ad_flush
        ad_log "turun: $AD_PKG beban=$AD_BEBAN (lancar $AD_LOWER_SECS s)"
    fi
    # Lantai yang tertahan (jeda/suhu) dicoba lagi tiap tick; murah bila sudah sama.
    [ "$AD_OWN" = "1" ] && ad_own_apply
    return 0
}

# Dipanggil saat layar mati / monitor berhenti: lepas semua bantuan.
ad_release() {
    [ "$AD_OPEN" = "1" ] && ad_end
    ad_own_recover
    return 0
}
