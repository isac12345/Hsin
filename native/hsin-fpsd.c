/*
 * hsin-fpsd: daemon kecil pengambil waktu frame untuk HSIN.
 *
 * Membaca `SurfaceFlinger --latency <layer>` langsung lewat binder (AIBinder_dump), tanpa fork `dumpsys`
 * dan tanpa parsing shell. Hasil tiap detik ditulis ke <dir>/fpsd.out dalam format yang sama dengan
 * baris `lat=` milik hud_sample.sh, jadi aplikasi (Kotlin) tidak perlu diubah untuk membacanya.
 *
 *   hsin-fpsd <dir>         jalan terus (daemon). Game yang dipantau = isi <dir>/fpsd.pkg
 *                           (ditulis hud_sample.sh tiap detik). Berkas pkg lebih tua dari 8 dtk = tidur.
 *   hsin-fpsd --selftest    uji sekali: cetak OK/GAGAL dan alasannya, lalu keluar.
 *   hsin-fpsd --calc        (uji host) baca timestamp ns dari stdin, cetak statistik jendela 10 dtk.
 *   hsin-fpsd --rank        (uji host) baca "nama|ts ts ..." per baris dari stdin, cetak layer yang dipilih.
 *
 * Berkas di <dir>: fpsd.pkg (masuk), fpsd.out (keluar), fpsd.status (ok | binder-fail | dump-fail), fpsd.pid
 */
#define _GNU_SOURCE
#include <ctype.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define MAXTS 150              /* frame terakhir per dump (cukup untuk 120 Hz) */
#define HIST 1200              /* riwayat frame untuk 1% low: ~10 dtk @120 Hz */
#define WINDOW_NS 10000000000LL
#define OUTBUF (256 * 1024)
/* Pemilihan layer dan statistik (lihat komentar di fungsi masing-masing). */
#define IDLE_NS 1000000000LL       /* jeda antar frame > 1 dtk = layar diam, bukan frame lambat */
#define FRESH_NS 3000000000LL      /* layer yang frame terakhirnya lebih tua dari ini tidak dipilih */
#define RATE_WIN_NS 2000000000LL   /* laju layer dihitung dari 2 dtk terakhir */
#define MIN_DT_NS 2000000LL        /* selisih < 2 ms = frame ganda dalam satu vsync, bukan frame baru */
#define MIN_ACTIVE 8               /* frame aktif minimum dalam jendela agar statistik dipercaya */
#define MAXCAND 16
#define REPICK_SECS 15             /* cek ulang layer terbaik tiap 15 dtk */

/* Header binder_manager.h tidak ada di semua NDK, jadi libbinder_ndk.so dimuat saat jalan (dlopen) dan
 * hanya dua fungsi yang dipakai. Tipe dideklarasikan sendiri (cocok dengan NDK: AIBinder opak, status int32). */
typedef struct AIBinder AIBinder;
typedef int32_t binder_status_t;
#define STATUS_OK 0
typedef AIBinder *(*check_service_fn)(const char *);
typedef binder_status_t (*dump_fn)(AIBinder *, int, const char **, uint32_t);
static check_service_fn p_check = NULL;
static dump_fn p_dump = NULL;

static int bind_lib(void) {
    if (p_check && p_dump) return 0;
    void *h = dlopen("libbinder_ndk.so", RTLD_NOW);
    if (!h) return -1;
    p_check = (check_service_fn)dlsym(h, "AServiceManager_checkService");
    p_dump = (dump_fn)dlsym(h, "AIBinder_dump");
    return (p_check && p_dump) ? 0 : -1;
}

static volatile sig_atomic_t g_stop = 0;
static void on_sig(int s) { (void)s; g_stop = 1; }

static AIBinder *g_sf = NULL;

/* Riwayat frame lintas dump. Tanpa ini fpsd.out hanya berisi ~1 dtk terakhir,
 * sehingga "1% low" cuma frame terburuk dalam 1 dtk, bukan angka yang jujur. */
static long long hist[HIST];
static int hist_n = 0, hist_pos = 0;
static long long hist_last = 0;

static void hist_reset(void) { hist_n = 0; hist_pos = 0; hist_last = 0; }

static void hist_add(long long t) {
    if (t <= hist_last) return;            /* dump berikutnya mengulang frame yang sudah ada */
    hist_last = t;
    hist[hist_pos] = t;
    hist_pos = (hist_pos + 1) % HIST;
    if (hist_n < HIST) hist_n++;
}

static int sf_connect(void) {
    if (g_sf) return 0;
    if (bind_lib() != 0) return -1;
    g_sf = p_check("SurfaceFlinger");
    return g_sf ? 0 : -1;
}

/* Jalankan dump SurfaceFlinger dengan argumen, hasil teks di buf. Return panjang, atau -1. */
static ssize_t sf_dump(const char *a0, const char *a1, char *buf, size_t cap) {
    if (sf_connect() != 0) return -1;
    int fds[2];
    if (pipe2(fds, O_CLOEXEC) != 0) return -1;
#ifdef F_SETPIPE_SZ
    fcntl(fds[1], F_SETPIPE_SZ, 1024 * 1024);
#endif
    const char *args[2];
    uint32_t n = 0;
    args[n++] = a0;
    if (a1) args[n++] = a1;
    binder_status_t st = p_dump(g_sf, fds[1], args, n);
    close(fds[1]);
    if (st != STATUS_OK) { close(fds[0]); return -2; }
    fcntl(fds[0], F_SETFL, O_NONBLOCK);
    size_t len = 0;
    for (;;) {
        ssize_t r = read(fds[0], buf + len, cap - 1 - len);
        if (r <= 0) break;
        len += (size_t)r;
        if (len >= cap - 1) break;
    }
    close(fds[0]);
    buf[len] = 0;
    return (ssize_t)len;
}


/* ---- jam: actualPresentTime memakai CLOCK_MONOTONIC (atau BOOTTIME di sebagian ROM). Dipelajari dari layer
 * yang masih hidup; kalau tidak cocok, pemeriksaan "frame dari masa depan / sudah basi" dilewati. ---- */
static int g_clk = -1;                 /* -1 belum tahu, 0 MONOTONIC, 1 BOOTTIME, 2 tidak cocok */
static long long g_now_override = 0;   /* hanya untuk uji host */

static long long clk_ns(clockid_t c) {
    struct timespec ts;
    if (clock_gettime(c, &ts) != 0) return 0;
    return (long long)ts.tv_sec * 1000000000LL + ts.tv_nsec;
}
static long long now_ns(void) {
    if (g_now_override) return g_now_override;
    return clk_ns(g_clk == 1 ? CLOCK_BOOTTIME : CLOCK_MONOTONIC);
}
static long long llabs_(long long v) { return v < 0 ? -v : v; }
static void clk_learn(long long last) {
    if (g_clk != -1 || last <= 0) return;
    long long m = g_now_override ? g_now_override : clk_ns(CLOCK_MONOTONIC);
    long long b = g_now_override ? 0 : clk_ns(CLOCK_BOOTTIME);
    if (llabs_(m - last) <= 30000000000LL) g_clk = 0;
    else if (b && llabs_(b - last) <= 30000000000LL) g_clk = 1;
    /* terlalu jauh dari keduanya: mungkin layer lama, belum disimpulkan */
}
static int clk_known(void) { return g_clk == 0 || g_clk == 1; }

/* Isi `ts` dengan kolom 2 (actualPresentTime) dari keluaran --latency; return jumlah, last = terbaru.
 * Baris dengan waktu di masa depan (frame yang belum tampil, nilai sampah) dibuang: satu nilai sampah besar
 * membuat hist_add menolak semua frame sesudahnya sampai jam menyusul, dan FPS tampak jatuh. */
static int parse_latency(const char *txt, long long *ts, long long *last) {
    int n = 0;
    *last = 0;
    long long cap = clk_known() ? now_ns() + 1000000000LL : 0;
    const char *p = txt;
    int line = 0;
    while (*p) {
        const char *e = strchr(p, '\n');
        size_t ll = e ? (size_t)(e - p) : strlen(p);
        if (line++ > 0 && ll > 0) {
            long long a, b, c;
            if (sscanf(p, "%lld %lld %lld", &a, &b, &c) == 3) {
                if (b > 0 && b != 9223372036854775807LL && (!cap || b <= cap)) {
                    if (n == MAXTS) { memmove(ts, ts + 1, sizeof(long long) * (MAXTS - 1)); n--; }
                    ts[n++] = b;
                    *last = b;
                }
            }
        }
        if (!e) break;
        p = e + 1;
    }
    return n;
}

static int has(const char *line, const char *needle) { return strstr(line, needle) != NULL; }

static int cmp_ll(const void *a, const void *b) {
    long long x = *(const long long *)a, y = *(const long long *)b;
    return (x > y) - (x < y);
}

/* ---- statistik jendela ----
 * Masukan: timestamp naik. Jeda > IDLE_NS (layar diam, loading, app ditahan) tidak ikut rata-rata dan 1% low:
 * dulu satu jeda panjang menyeret 1% low ke 2 FPS dan rata-rata ke 27 FPS walau game lancar, lalu Adapt menilai
 * semua jendela tersendat. Jeda itu tetap tampil sebagai `stall_ms` (jeda terpanjang), jadi freeze tidak hilang.
 * Return 0 bila frame aktif kurang dari MIN_ACTIVE (data tidak cukup dipercaya: jangan tulis sampel). */
typedef struct { long long p1, avg, stall_ms, idle_ms; int active; } stats_t;

static int calc_stats(const long long *t, int cnt, stats_t *s) {
    static long long dt[HIST];
    int m = 0;
    long long sum = 0, maxd = 0, idle = 0;
    memset(s, 0, sizeof *s);
    for (int i = 1; i < cnt; i++) {
        long long d = t[i] - t[i - 1];
        if (d <= 0) continue;
        if (d > maxd) maxd = d;
        if (d > IDLE_NS) { idle += d; continue; }
        if (d < MIN_DT_NS) continue;
        if (m < HIST) dt[m++] = d;
        sum += d;
    }
    s->stall_ms = maxd / 1000000LL;
    s->idle_ms = idle / 1000000LL;
    s->active = m;
    if (m < MIN_ACTIVE || sum <= 0) return 0;
    qsort(dt, (size_t)m, sizeof dt[0], cmp_ll);
    int idx = (int)(m * 0.99);
    if (idx < 1) idx = 1;
    if (idx > m) idx = m;
    s->p1 = 1000000000LL / dt[idx - 1];
    s->avg = (long long)m * 1000000000LL / sum;
    return 1;
}

/* ---- pemilihan layer ----
 * Game punya beberapa layer (SurfaceView utama, UI/aktivitas, overlay SDK, iklan). Dulu "frame terbarunya menang":
 * layer kecil yang kebetulan baru update bisa terpilih dan FPS-nya jauh di bawah game sebenarnya. Sekarang layer
 * dipilih dari LAJU (frame dalam 2 dtk terakhir); SurfaceView/BLAST hanya mendapat bonus kecil sebagai pemutus seri. */
typedef struct { char name[512]; long long last; double score; double rate; int n; int prio; } cand_t;

static void cand_fill(cand_t *c, const long long *ts, int n, long long last) {
    int k = 0;
    for (int i = 0; i < n; i++) if (ts[i] > last - RATE_WIN_NS) k++;
    c->n = n;
    c->last = last;
    c->rate = (double)k * 1e9 / (double)RATE_WIN_NS;
    double w = c->prio == 0 ? 1.15 : c->prio == 1 ? 1.10 : c->prio == 2 ? 1.05 : 1.0;
    c->score = c->rate * w;
}

static int choose_cand(const cand_t *c, int nc) {
    long long newest = 0;
    for (int i = 0; i < nc; i++) if (c[i].last > newest) newest = c[i].last;
    long long now = clk_known() ? now_ns() : 0;
    int best = -1;
    for (int i = 0; i < nc; i++) {
        if (c[i].n < 3) continue;
        if (newest - c[i].last > FRESH_NS) continue;           /* basi dibanding layer lain */
        if (now && now - c[i].last > FRESH_NS) continue;       /* basi dibanding jam sekarang */
        if (best < 0 || c[i].score > c[best].score ||
            (c[i].score == c[best].score && c[i].last > c[best].last)) best = i;
    }
    return best;
}

static int layer_prio(const char *ln) {
    int sv = has(ln, "SurfaceView"), bl = has(ln, "BLAST");
    return (sv && bl) ? 0 : sv ? 1 : bl ? 2 : 3;
}

/* Kumpulkan semua layer milik paket beserta lajunya. Return jumlah kandidat. */
static int gather_cands(const char *pkg, cand_t *cs, char *buf, size_t cap) {
    ssize_t len = sf_dump("--list", NULL, buf, cap);
    if (len <= 0) return 0;
    char *list = strdup(buf);
    if (!list) return 0;
    int nc = 0;
    char *save = NULL;
    for (char *ln = strtok_r(list, "\n", &save); ln && nc < MAXCAND; ln = strtok_r(NULL, "\n", &save)) {
        if (!has(ln, pkg)) continue;
        if (has(ln, "Background for") || has(ln, "Bounds for")) continue;   /* lapisan warna/penanda, bukan konten */
        char name[512];
        snprintf(name, sizeof name, "%s", ln);
        size_t nl = strlen(name);
        while (nl && (name[nl - 1] == '\r' || name[nl - 1] == ' ')) name[--nl] = 0;
        if (sf_dump("--latency", name, buf, cap) <= 0) continue;
        long long ts[MAXTS], last;
        int n = parse_latency(buf, ts, &last);
        if (n < 3) continue;
        clk_learn(last);
        cand_t *c = &cs[nc];
        snprintf(c->name, sizeof c->name, "%s", name);
        c->prio = layer_prio(name);
        cand_fill(c, ts, n, last);
        nc++;
    }
    free(list);
    return nc;
}

static void write_file(const char *dir, const char *name, const char *content) {
    char path[512], tmp[520];
    snprintf(path, sizeof path, "%s/%s", dir, name);
    snprintf(tmp, sizeof tmp, "%s.tmp", path);
    FILE *f = fopen(tmp, "w");
    if (!f) return;
    fputs(content, f);
    fclose(f);
    chmod(tmp, 0644);
    rename(tmp, path);
}


static int read_pkg(const char *dir, char *pkg, size_t sz) {
    char path[512];
    snprintf(path, sizeof path, "%s/fpsd.pkg", dir);
    struct stat st;
    if (stat(path, &st) != 0) return 0;
    if (time(NULL) - st.st_mtime > 8) return 0;
    FILE *f = fopen(path, "r");
    if (!f) return 0;
    if (!fgets(pkg, (int)sz, f)) { fclose(f); return 0; }
    fclose(f);
    size_t n = strlen(pkg);
    while (n && isspace((unsigned char)pkg[n - 1])) pkg[--n] = 0;
    for (size_t i = 0; i < n; i++)
        if (!(isalnum((unsigned char)pkg[i]) || pkg[i] == '.' || pkg[i] == '_')) return 0;
    return n > 2;
}

static int selftest(void) {
    char *buf = malloc(OUTBUF);
    if (!buf) { puts("GAGAL: memori"); return 2; }
    if (sf_connect() != 0) { puts("GAGAL: binder SurfaceFlinger tidak terjangkau (SELinux/ROM)"); return 3; }
    ssize_t n = sf_dump("--list", NULL, buf, OUTBUF);
    if (n <= 0) { printf("GAGAL: dump ditolak (kode %zd)\n", n); return 4; }
    int lines = 0;
    for (ssize_t i = 0; i < n; i++) if (buf[i] == '\n') lines++;
    printf("OK: binder jalan, %d layer terdaftar\n", lines);
    free(buf);
    return 0;
}

/* ---- mode uji host (tanpa SurfaceFlinger) ---- */
static int calc_mode(void) {
    static long long all[8192];
    int n = 0;
    long long v;
    while (n < 8192 && scanf("%lld", &v) == 1) all[n++] = v;
    if (n < 2) { puts("invalid"); return 1; }
    long long last = all[n - 1];
    int start = 0;
    while (start < n - 3 && all[start] < last - WINDOW_NS) start++;
    stats_t s;
    if (!calc_stats(all + start, n - start, &s)) { printf("invalid active=%d\n", s.active); return 1; }
    printf("st=%lld %lld %lld\nact=%d %lld\n", s.p1, s.avg, s.stall_ms, s.active, s.idle_ms);
    return 0;
}

static int rank_mode(void) {
    cand_t cs[MAXCAND];
    int nc = 0;
    char *line = malloc(1 << 20);
    if (!line) return 2;
    while (nc < MAXCAND && fgets(line, 1 << 20, stdin)) {
        if (strncmp(line, "now=", 4) == 0) { g_now_override = atoll(line + 4); g_clk = 0; continue; }
        char *bar = strchr(line, '|');
        if (!bar) continue;
        *bar = 0;
        long long ts[MAXTS];
        int n = 0;
        char *p = bar + 1, *e;
        for (;;) {
            long long v = strtoll(p, &e, 10);
            if (e == p) break;
            if (n == MAXTS) { memmove(ts, ts + 1, sizeof(long long) * (MAXTS - 1)); n--; }
            ts[n++] = v;
            p = e;
        }
        if (n < 3) continue;
        snprintf(cs[nc].name, sizeof cs[nc].name, "%s", line);
        cs[nc].prio = layer_prio(line);
        cand_fill(&cs[nc], ts, n, ts[n - 1]);
        nc++;
    }
    free(line);
    int b = choose_cand(cs, nc);
    if (b < 0) puts("none"); else printf("%s\n", cs[b].name);
    return 0;
}

int main(int argc, char **argv) {
    if (argc >= 2 && strcmp(argv[1], "--selftest") == 0) return selftest();
    if (argc >= 2 && strcmp(argv[1], "--calc") == 0) return calc_mode();
    if (argc >= 2 && strcmp(argv[1], "--rank") == 0) return rank_mode();
    const char *dir = argc >= 2 ? argv[1] : "/data/adb/hsin";
    signal(SIGTERM, on_sig);
    signal(SIGINT, on_sig);
    signal(SIGHUP, SIG_IGN);

    char pidbuf[32];
    snprintf(pidbuf, sizeof pidbuf, "%d\n", (int)getpid());
    write_file(dir, "fpsd.pid", pidbuf);

    char *buf = malloc(OUTBUF);
    char *out = malloc((size_t)HIST * 24 + 512);   /* sebelumnya MAXTS*24+256: tidak cukup untuk jendela 10 dtk */
    if (!buf || !out) return 1;
    char pkg[256] = "", cur_pkg[256] = "", layer[512] = "";
    int stale = 0, fail_run = 0;
    long long prevlast = 0;
    time_t next_pick = 0, repick_at = 0;
    static cand_t cs[MAXCAND];
    static long long win[HIST];

    while (!g_stop) {
        if (!read_pkg(dir, pkg, sizeof pkg)) {
            cur_pkg[0] = 0; layer[0] = 0;
            sleep(2);
            continue;
        }
        if (strcmp(pkg, cur_pkg) != 0) {
            snprintf(cur_pkg, sizeof cur_pkg, "%s", pkg);
            layer[0] = 0; stale = 0; prevlast = 0; next_pick = 0; repick_at = 0;
            hist_reset();
        }
        if (sf_connect() != 0) {
            write_file(dir, "fpsd.status", "binder-fail\n");
            sleep(5);
            continue;
        }
        time_t now_s = time(NULL);
        /* Tanpa layer, atau sudah waktunya menilai ulang: pilih layer berlaju tertinggi. Pergantian hanya bila
         * layer baru jelas lebih cepat (x1,3), supaya tidak bolak-balik antar layer yang mirip. */
        if (!layer[0] ? now_s >= next_pick : now_s >= repick_at) {
            int nc = gather_cands(pkg, cs, buf, OUTBUF);
            int bi = choose_cand(cs, nc), ci = -1;
            for (int i = 0; i < nc; i++) if (layer[0] && strcmp(cs[i].name, layer) == 0) ci = i;
            if (bi >= 0 && (ci < 0 || (bi != ci && cs[bi].score >= cs[ci].score * 1.3))) {
                snprintf(layer, sizeof layer, "%s", cs[bi].name);
                hist_reset(); stale = 0; prevlast = 0;
            } else if (bi < 0 && !layer[0]) {
                next_pick = now_s + 3;     /* tidak ada layer hidup: jangan dump terus tiap detik */
            }
            repick_at = now_s + REPICK_SECS;
        }
        long long ts[MAXTS], last = 0;
        int n = 0, frozen = 0;
        if (layer[0]) {
            ssize_t l = sf_dump("--latency", layer, buf, OUTBUF);
            if (l > 0) n = parse_latency(buf, ts, &last);
            if (n < 3) layer[0] = 0;
            else if (last == prevlast) { if (++stale >= 3) { layer[0] = 0; stale = 0; next_pick = 0; frozen = 1; } }
            else stale = 0;
        }
        if (n >= 3) {
            fail_run = 0;
            prevlast = last;
            clk_learn(last);
            for (int i = 0; i < n; i++) hist_add(ts[i]);
            int start = (hist_pos - hist_n + HIST) % HIST;
            int cnt = hist_n;
            long long oldest = hist_last - WINDOW_NS;
            while (cnt > 3 && hist[start] < oldest) { start = (start + 1) % HIST; cnt--; }
            for (int i = 0; i < cnt; i++) win[i] = hist[(start + i) % HIST];
            stats_t st;
            int ok = calc_stats(win, cnt, &st);
            /* Layar tidak update (frame terakhir > 3 dtk lalu menurut jam sistem) atau frame aktif terlalu sedikit:
             * jangan tulis sampel. Berkas berisi status=idle tanpa lat=/st=, jadi pembaca (monitor, HUD) melihatnya
             * sebagai "tidak ada data" dan tidak memakai angka lama sebagai sampel baru. */
            int idle = !ok || frozen || (clk_known() && now_ns() - hist_last > FRESH_NS);
            if (idle) {
                snprintf(out, 300, "pkg=%s\nstatus=idle\n", cur_pkg);
                write_file(dir, "fpsd.out", out);
                write_file(dir, "fpsd.status", "idle\n");
            } else {
                int o = snprintf(out, 128, "pkg=%s\nstatus=ok\nlat=", cur_pkg);
                for (int i = 0; i < cnt; i++)
                    o += snprintf(out + o, 32, " %lld", win[i]);
                out[o++] = '\n'; out[o] = 0;
                /* "st=<1% low fps> <fps rata-rata> <frame terpanjang ms>" dihitung di sini (monitor membacanya
                 * tanpa proses baru). "act=<frame aktif> <ms jeda diam>" tambahan informasi, tidak diparse shell. */
                o += snprintf(out + o, 128, "st=%lld %lld %lld\nact=%d %lld\n", st.p1, st.avg, st.stall_ms, st.active, st.idle_ms);
                write_file(dir, "fpsd.out", out);
                write_file(dir, "fpsd.status", "ok\n");
            }
        } else {
            if (++fail_run == 5) write_file(dir, "fpsd.status", "dump-fail\n");
            if (fail_run >= 2) {   /* tidak ada frame sama sekali: berkas lama jangan terbaca sebagai sampel segar */
                snprintf(out, 300, "pkg=%s\nstatus=idle\n", cur_pkg);
                write_file(dir, "fpsd.out", out);
            }
        }
        usleep(1000 * 1000);
    }
    return 0;
}
