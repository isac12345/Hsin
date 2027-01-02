#!/system/bin/sh
# HSIN AI - otak kecil di atas adapt.sh. Library (di-source adapt.sh), bukan CLI.
#   1. Ingat bukti per tingkat beban tiap game: jumlah sampel, yang tersendat, suhu.
#   2. Pilih tingkat awal dari bukti: tingkat TERENDAH yang terbukti lancar (paling adem);
#      belum ada: yang paling sedikit tersendat. Sesekali coba satu tingkat lebih adem.
#   3. Prediksi panas 60 dtk ke depan: bila sedang lancar, turun satu tingkat SEBELUM kena batas.
#   Bila semua tingkat sama-sama tersendat: pilih 1% low rata-rata tertinggi (selisih >= AI_P1_GAIN).
# Catatan di adapt/<paket>.conf: ai1..ai3=sampel:tersendat:jumlah_suhu_C:jumlah_1%low (aic1..aic3 saat mengisi daya).
# Matikan: hsinctl ai off (berkas $AD_STATE/AI berisi "off"), berlaku sesi game berikutnya.

AI_MIN_N="${AI_MIN_N:-12}"       # sampel (10 dtk) minimal sebelum tingkat dinilai: 2 menit
AI_CAP="${AI_CAP:-360}"          # ~1 jam; lebih dari ini dibagi dua supaya yang baru lebih berpengaruh
AI_JANK_OK="${AI_JANK_OK:-10}"   # persen sampel tersendat yang masih dianggap lancar
AI_P1_GAIN="${AI_P1_GAIN:-2}"    # FPS 1% low: tingkat lebih panas baru dipilih bila unggul sebanyak ini
AI_PROBE="${AI_PROBE:-5}"        # tiap sesi ke-5 boleh mencoba satu tingkat lebih adem
AI_HORIZON="${AI_HORIZON:-60}"   # prediksi suhu sejauh ini (dtk)
AI_NEAR="${AI_NEAR:-8000}"       # prediksi hanya dipakai bila suhu sudah dekat batas (mC)
AI_CALM="${AI_CALM:-20}"         # harus lancar selama ini sebelum turun dini (dtk)
AI_PRE_GAP="${AI_PRE_GAP:-300}"  # jeda antar turun dini (dtk)
AI_ON=0

ai_enabled() { _aiv=""; [ -r "$AD_STATE/AI" ] && read -r _aiv < "$AD_STATE/AI"; [ "$_aiv" != "off" ]; }

ai_zero() { AI_N1=0; AI_J1=0; AI_T1=0; AI_P1=0; AI_N2=0; AI_J2=0; AI_T2=0; AI_P2=0; AI_N3=0; AI_J3=0; AI_T3=0; AI_P3=0; AI_DIRTY=0; }

ai_get() { eval "_n=\$AI_N$1; _j=\$AI_J$1; _t=\$AI_T$1; _q=\$AI_P$1"; }   # $1=tingkat 1..3

ai_open() {   # $1=pkg $2=beban|beban_cas
    AI_ON=0
    ai_enabled || return 0
    AI_ON=1
    case "$2" in *_cas) AI_K=aic ;; *) AI_K=ai ;; esac
    ai_zero
    AI_T0=0; AI_C0=0; AI_C=0; AI_SLOPE=0; AI_UP=0; AI_PRED=0; AI_PRE_T=0; AI_WHY=""
    [ -r "$AD_DIR/$1.conf" ] || return 0
    while IFS='=' read -r _aik _aiv || [ -n "$_aik" ]; do
        case "$_aik" in "${AI_K}1"|"${AI_K}2"|"${AI_K}3") ;; *) continue ;; esac
        _ail=${_aik#"$AI_K"}
        _ain=${_aiv%%:*}; _air=${_aiv#*:}; _aij=${_air%%:*}; _ait=${_air#*:}
        case "$_ait" in *:*) _aip=${_ait#*:}; _ait=${_ait%%:*} ;; *) _aip=0 ;; esac   # catatan lama: tanpa 1% low
        case "$_ain$_aij$_ait$_aip" in ''|*[!0-9]*) continue ;; esac   # baris rusak dilewati
        eval "AI_N$_ail=\$_ain AI_J$_ail=\$_aij AI_T$_ail=\$_ait AI_P$_ail=\$_aip"
    done < "$AD_DIR/$1.conf"
}

ai_good() {   # $1=tingkat $2=batas suhu C -> 0 bila terbukti lancar dan adem
    ai_get "$1"
    [ "$_n" -ge "$AI_MIN_N" ] && [ $((_j * 100)) -le $((_n * AI_JANK_OK)) ] && [ $((_t / _n)) -lt "$2" ]
}

ai_pick() {   # $1=beban saat ini $2=tingkat maksimum $3=nomor sesi -> AI_R dan AI_WHY
    AI_R=$1
    _lim=$((${AD_SOC_MAX:-70000} / 1000))
    _l=1
    while [ "$_l" -le "$2" ] && [ "$_l" -le 3 ]; do
        if ai_good "$_l" "$_lim"; then
            AI_R=$_l; AI_WHY="beban $_l terbukti lancar (tersendat $((_j * 100 / _n))%, $_n sampel)"
            _p=$((_l - 1))
            if [ "$_p" -ge 1 ] && [ "$3" -gt 0 ] && [ $(($3 % AI_PROBE)) -eq 0 ]; then
                ai_get "$_p"
                if [ "$_n" -lt "$AI_MIN_N" ]; then
                    AI_R=$_p; AI_WHY="coba lebih adem di beban $_p (beban $_l sudah lancar)"
                else
                    # bukti buruk di tingkat bawah dilupakan pelan-pelan, supaya kelak dicoba lagi (game bisa berubah)
                    eval "AI_N$_p=$((_n / 2)) AI_J$_p=$((_j / 2)) AI_T$_p=$((_t / 2)) AI_P$_p=$((_q / 2))"; AI_DIRTY=1
                fi
            fi
            return 0
        fi
        _l=$((_l + 1))
    done
    # belum ada yang terbukti lancar: ambil yang paling sedikit tersendat (seri: tingkat lebih rendah)
    _best=0; _bj=1000; _bq=0; _l=1
    while [ "$_l" -le "$2" ] && [ "$_l" -le 3 ]; do
        ai_get "$_l"
        if [ "$_n" -ge "$AI_MIN_N" ]; then
            _jr=$((_j * 100 / _n)); _qm=$((_q / _n))
            if [ "$_jr" -lt $((_bj - 2)) ]; then
                _best=$_l; _bj=$_jr; _bq=$_qm
            # sama-sama patah: yang 1% low-nya jelas lebih tinggi
            elif [ "$_jr" -le $((_bj + 2)) ] && [ "$_jr" -gt "$AI_JANK_OK" ] && [ "$_bq" -gt 0 ] && [ "$_qm" -ge $((_bq + AI_P1_GAIN)) ]; then
                _best=$_l; _bj=$_jr; _bq=$_qm
            fi
        fi
        _l=$((_l + 1))
    done
    if [ "$_best" -eq 0 ]; then AI_WHY="belum cukup bukti, pakai beban $1"; return 0; fi
    AI_R=$_best; AI_WHY="beban $_best paling sedikit tersendat ($_bj%, 1% low $_bq FPS)"
    [ "$_bj" -gt "$AI_JANK_OK" ] || return 0
    _u=$((_best + 1))   # masih patah: coba tingkat di atasnya yang belum cukup dibuktikan
    while [ "$_u" -le "$2" ] && [ "$_u" -le 3 ]; do
        ai_get "$_u"
        if [ "$_n" -lt "$AI_MIN_N" ]; then AI_R=$_u; AI_WHY="beban $_best masih tersendat $_bj%, coba beban $_u"; return 0; fi
        _u=$((_u + 1))
    done
}

ai_note() {   # $1=tingkat $2=tersendat(0/1) $3=suhu SoC mC $4=1%low
    [ "$AI_ON" = 1 ] || return 0
    case "$1" in 1|2|3) ;; *) return 0 ;; esac
    [ "${4:-0}" -gt 5 ] 2>/dev/null || return 0   # 1% low <= 5 FPS: sumber FPS hampir pasti salah
    ai_get "$1"
    [ "$_q" -gt 0 ] || _q=$((_n * $4))   # catatan lama: anggap sama dengan sampel pertama yang baru
    _n=$((_n + 1)); _j=$((_j + $2)); _t=$((_t + ${3:-0} / 1000)); _q=$((_q + $4))
    if [ "$_n" -gt "$AI_CAP" ]; then _n=$((_n / 2)); _j=$((_j / 2)); _t=$((_t / 2)); _q=$((_q / 2)); fi
    eval "AI_N$1=\$_n AI_J$1=\$_j AI_T$1=\$_t AI_P$1=\$_q"
    AI_DIRTY=1
}

ai_save() {   # $1=pkg
    [ "$AI_ON" = 1 ] && [ "$AI_DIRTY" = 1 ] || return 0
    for _ail in 1 2 3; do
        ai_get "$_ail"
        [ "$_n" -gt 0 ] && ad_cset "$1" "$AI_K$_ail" "$_n:$_j:$_t:$_q"
    done
    AI_DIRTY=0
}

ai_forget() { ai_zero; }   # statistik direset dari luar

ai_heat() {   # $1=epoch $2=suhu SoC mC -> AI_C, AI_PRED (mC), AI_UP (jendela naik berturut-turut)
    AI_C=$2; AI_PRED=$2
    [ "$2" -gt 0 ] 2>/dev/null || return 0
    if [ "$AI_T0" -le 0 ]; then AI_T0=$1; AI_C0=$2; return 0; fi
    _aidt=$(($1 - AI_T0))
    if [ "$_aidt" -ge 30 ]; then
        if [ "$_aidt" -gt 120 ]; then AI_SLOPE=0; AI_UP=0   # lama tidak diukur (layar mati dsb)
        else
            _ais=$((($2 - AI_C0) / _aidt))
            AI_SLOPE=$(((AI_SLOPE + _ais) / 2))
            if [ "$_ais" -gt 0 ]; then AI_UP=$((AI_UP + 1)); else AI_UP=0; fi
        fi
        AI_T0=$1; AI_C0=$2
    fi
    [ "$AI_SLOPE" -gt 0 ] && AI_PRED=$((AI_C + AI_SLOPE * AI_HORIZON))
    return 0
}

ai_preempt() {   # $1=epoch $2=beban $3=tingkat yang terbukti menolong sesi ini -> 0 = turun dini
    [ "$AI_ON" = 1 ] && [ "$2" -gt 1 ] && [ "$AI_UP" -ge 2 ] || return 1
    [ "$AI_PRED" -ge "$AD_SOC_MAX" ] && [ "$AI_C" -ge $((AD_SOC_MAX - AI_NEAR)) ] || return 1
    [ $(($1 - AI_PRE_T)) -ge "$AI_PRE_GAP" ] || return 1
    # tingkat yang terbukti menolong sesi ini dipertahankan, kecuali suhu menuju kritis
    [ $(($2 - 1)) -ge "$3" ] || [ "$AI_PRED" -ge "$AD_SOC_CRIT" ] || return 1
    # jangan turun ke tingkat yang terbukti tersendat: utamakan tidak patah-patah
    ai_get $(($2 - 1))
    [ "$_n" -lt "$AI_MIN_N" ] || [ $((_j * 100)) -le $((_n * AI_JANK_OK)) ] || return 1
    AI_PRE_T=$1
    return 0
}
