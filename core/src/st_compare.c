/*
 * Vergleich zweier Ströme: Laufzeit und Unterschiede im Inhalt.
 *
 * Video: Je Bild werden ein von der Paketierung unabhängiger Hashwert aller
 * Bildpunkte und ein Raster aus 32×18 Mittelwerten gebildet. Der Bildversatz mit
 * der kleinsten Abweichung im Raster ordnet die Bilder einander zu; die Laufzeit
 * ist der Abstand der Ankunft des jeweils ersten Pakets.
 * Audio: Der Versatz folgt aus der Kreuzkorrelation der Hüllkurve (1 ms) und
 * danach der Abtastwerte, umgerechnet auf die Ankunftszeit.
 */
#include "st2110analyze.h"
#include "st2110core.h"
#include "st_internal.h"

#include <arpa/inet.h>
#include <glib.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define GX 32
#define GY 18
#define MAX_FRAMES 20000
#define MAX_LAG_S 2.0
#define MAX_AUDIO_S 60

typedef struct {
    uint32_t ts;
    double t;                 /* Ankunft erstes Paket */
    int field, marker, slot;
    int lost;
    uint64_t hash, pixels;
    float g[GY][GX][3];
} vframe;

typedef struct {
    const st_compare_stream *c;
    uint32_t src, dst;
    uint16_t sport, dport;
    int any_src;
    int have_seq;
    uint16_t seq;
    uint64_t packets, lost;
    /* Video */
    vframe *f;
    int nf, cap;
    double sum[GY][GX][3];
    uint32_t cnt[GY][GX];
    int open;
    /* Audio */
    float *pcm;               /* Mittel der ersten beiden Kanäle */
    int32_t *raw;             /* Kanal 1 und 2, zum Bitvergleich */
    uint8_t *have;
    size_t n, max;
    uint32_t ts0;
    int have_ts0;
    double off_min;           /* min(Ankunft - Zeitstempel/48000) */
} side;

typedef struct { side s[2]; int audio; } ctx;

static uint16_t rd16(const uint8_t *p) { return (uint16_t)(p[0] << 8 | p[1]); }
static uint32_t rd32(const uint8_t *p) { return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]; }

static int parse_addr(const char *s, uint32_t *ip, uint16_t *port)
{
    char b[64];
    const char *c = s ? strrchr(s, ':') : NULL;
    if (!c || (size_t)(c - s) >= sizeof b) return -1;
    memcpy(b, s, (size_t)(c - s));
    b[c - s] = 0;
    struct in_addr a;
    if (inet_pton(AF_INET, b, &a) != 1) return -1;
    *ip = ntohl(a.s_addr);
    *port = (uint16_t)atoi(c + 1);
    return 0;
}

static void finish_frame(side *s)
{
    if (!s->open) return;
    s->open = 0;
    vframe *f = &s->f[s->nf - 1];
    for (int y = 0; y < GY; y++)
        for (int x = 0; x < GX; x++)
            for (int k = 0; k < 3; k++) f->g[y][x][k] = s->cnt[y][x] ? (float)(s->sum[y][x][k] / s->cnt[y][x]) : -1;
}

static inline uint64_t mix(uint64_t v)
{
    v ^= v >> 31; v *= 0x9e3779b97f4a7c15ULL; v ^= v >> 29; v *= 0xbf58476d1ce4e5b9ULL; v ^= v >> 32;
    return v;
}

static void on_video(side *s, const uint8_t *pl, size_t n, uint32_t ts, int marker, int gap, double t)
{
    if (n < 8) return;
    if (!s->open || s->f[s->nf - 1].ts != ts) {
        finish_frame(s);
        if (s->nf >= MAX_FRAMES) return;
        if (s->nf == s->cap) {
            int c = s->cap ? s->cap * 2 : 128;
            vframe *q = realloc(s->f, (size_t)c * sizeof *q);
            if (!q) return;
            s->f = q;
            s->cap = c;
        }
        vframe *f = &s->f[s->nf++];
        memset(f, 0, sizeof *f);
        f->ts = ts;
        f->t = t;
        f->field = pl[4] >> 7;
        memset(s->sum, 0, sizeof s->sum);
        memset(s->cnt, 0, sizeof s->cnt);
        s->open = 1;
    }
    vframe *f = &s->f[s->nf - 1];
    if (gap) f->lost = 1;
    if (marker) f->marker = 1;
    const uint8_t *p = pl + 2, *end = pl + n, *hdr[16];
    int nh = 0;
    while (p + 6 <= end && nh < 16) {
        hdr[nh++] = p;
        int cont = p[4] >> 7;
        p += 6;
        if (!cont) break;
    }
    int W = s->c->width, H = s->c->interlaced ? s->c->height / 2 : s->c->height, pg = s->c->pgroup == 4 ? 4 : 5;
    for (int i = 0; i < nh; i++) {
        int len = rd16(hdr[i]), line = (hdr[i][2] & 0x7f) << 8 | hdr[i][3], off = (hdr[i][4] & 0x7f) << 8 | hdr[i][5];
        if (p + len > end) break;
        if (line < H) {
            int gy = line * GY / H;
            uint64_t h = 0;
            const uint8_t *q = p;
            for (int x = off; q + pg <= p + len && x < W; x += 2, q += pg) {
                uint64_t v;
                int cb, y0, cr, y1;
                if (pg == 5) {
                    v = (uint64_t)q[0] << 32 | (uint64_t)q[1] << 24 | (uint64_t)q[2] << 16 | (uint64_t)q[3] << 8 | q[4];
                    cb = (int)(v >> 30) & 0x3ff; y0 = (int)(v >> 20) & 0x3ff; cr = (int)(v >> 10) & 0x3ff; y1 = (int)v & 0x3ff;
                } else {
                    cb = q[0] << 2; y0 = q[1] << 2; cr = q[2] << 2; y1 = q[3] << 2;
                    /* als 10 Bit ablegen, damit 8 und 10 Bit vergleichbar sind */
                    v = (uint64_t)cb << 30 | (uint64_t)y0 << 20 | (uint64_t)cr << 10 | (uint64_t)y1;
                }
                h += mix(v | (uint64_t)(line * 4096 + x / 2) << 40);
                int gx = x * GX / W;
                s->sum[gy][gx][0] += (y0 + y1) * 0.5;
                s->sum[gy][gx][1] += cb;
                s->sum[gy][gx][2] += cr;
                s->cnt[gy][gx]++;
                f->pixels += 2;
            }
            f->hash += h;
        }
        p += len;
    }
}

static void on_audio(side *s, const uint8_t *pl, size_t n, uint32_t ts, double t)
{
    int ch = s->c->channels > 0 ? s->c->channels : 1, bps = s->c->bytes_per_sample == 2 ? 2 : 3;
    size_t fr = n / (size_t)(ch * bps);
    if (!s->have_ts0) { s->have_ts0 = 1; s->ts0 = ts; s->off_min = 1e18; }
    int64_t pos = (int32_t)(ts - s->ts0);
    if (pos < 0) return;
    double off = t - (double)pos / 48000.0;
    if (off < s->off_min) s->off_min = off;
    for (size_t i = 0; i < fr; i++) {
        size_t k = (size_t)pos + i;
        if (k >= s->max) return;
        const uint8_t *q = pl + i * (size_t)(ch * bps);
        int32_t v[2] = { 0, 0 };
        for (int c = 0; c < 2; c++) {
            const uint8_t *z = q + (c < ch ? c : 0) * bps;
            v[c] = bps == 3 ? (int32_t)((uint32_t)z[0] << 24 | (uint32_t)z[1] << 16 | (uint32_t)z[2] << 8) >> 8
                            : (int32_t)((uint32_t)z[0] << 24 | (uint32_t)z[1] << 16) >> 8;
        }
        s->raw[2 * k] = v[0];
        s->raw[2 * k + 1] = v[1];
        s->pcm[k] = (float)(((double)v[0] + v[1]) / 2 / 8388608.0);
        s->have[k] = 1;
        if (k + 1 > s->n) s->n = k + 1;
    }
}

static void on_rtp_side(side *s, int audio, const uint8_t *u, size_t n, double t)
{
    if (n < 12 || (u[0] >> 6) != 2) return;
    size_t off = 12 + 4u * (u[0] & 15);
    if (u[0] & 0x10) {
        if (n < off + 4) return;
        off += 4 + 4u * rd16(u + off + 2);
    }
    if (off > n) return;
    uint16_t seq = rd16(u + 2);
    int gap = 0;
    if (s->have_seq) {
        uint16_t d = (uint16_t)(seq - (uint16_t)(s->seq + 1));
        if (d >= 0x8000) return;                   /* Duplikat oder verspätet */
        if (d) { s->lost += d; gap = 1; }
    }
    s->have_seq = 1;
    s->seq = seq;
    s->packets++;
    if (audio) on_audio(s, u + off, n - off, rd32(u + 4), t);
    else on_video(s, u + off, n - off, rd32(u + 4), u[1] >> 7, gap, t);
}

static void on_rtp(void *user, uint32_t src, uint32_t dst, uint16_t sp, uint16_t dp, const uint8_t *u, size_t n, double t)
{
    ctx *c = user;
    for (int i = 0; i < 2; i++) {
        side *s = &c->s[i];
        if (!s->c) continue;
        if (dst == s->dst && dp == s->dport && (s->any_src || (src == s->src && sp == s->sport))) on_rtp_side(s, c->audio, u, n, t);
    }
}

typedef struct { st_progress_fn fn; void *user; double a, b; } prog;
static int prog_cb(void *u, double f) { prog *p = u; return p->fn ? p->fn(p->user, p->a + (p->b - p->a) * f) : 0; }

/* ------------------------------------------------------------------ */

static double ts_step(const side *s)
{
    /* häufigster Abstand der Zeitstempel */
    uint32_t best = 0;
    int bc = 0;
    for (int i = 1; i < s->nf && i < 60; i++) {
        uint32_t d = s->f[i].ts - s->f[i - 1].ts;
        int c = 0;
        for (int k = 1; k < s->nf && k < 60; k++) if (s->f[k].ts - s->f[k - 1].ts == d) c++;
        if (c > bc) { bc = c; best = d; }
    }
    /* gebrochene Raten: die Zeitstempel wechseln zwischen zwei Werten */
    if (best == 1501 || best == 1502) return 1501.5;
    if (best == 3753 || best == 3754) return 3753.75;
    return best;
}

/* Bilder nach Zeitstempel nummerieren und unvollständige Randbilder entfernen */
static int number_frames(side *s, double step)
{
    finish_frame(s);
    int a = 0, b = s->nf;
    if (b > 2) a = 1;                              /* erstes Bild meist angeschnitten */
    if (b > a && !s->f[b - 1].marker) b--;
    memmove(s->f, s->f + a, (size_t)(b - a) * sizeof *s->f);
    s->nf = b - a;
    for (int i = 0; i < s->nf; i++) s->f[i].slot = (int)(((double)(int32_t)(s->f[i].ts - s->f[0].ts)) / step + 0.5);
    return s->nf;
}

/* mittlere Abweichung zweier Raster in 10-Bit-Stufen; comp < 0: alle drei */
static double grid_diff(const vframe *a, const vframe *b, double *y, double *c, double *shift)
{
    double sy = 0, sc = 0, sh = 0;
    int n = 0;
    for (int i = 0; i < GY; i++)
        for (int k = 0; k < GX; k++) {
            if (a->g[i][k][0] < 0 || b->g[i][k][0] < 0) continue;
            double d = b->g[i][k][0] - a->g[i][k][0];
            sy += fabs(d);
            sh += d;
            sc += (fabs(b->g[i][k][1] - a->g[i][k][1]) + fabs(b->g[i][k][2] - a->g[i][k][2])) / 2;
            n++;
        }
    if (!n) return 1e9;
    if (y) *y = sy / n;
    if (c) *c = sc / n;
    if (shift) *shift = sh / n;
    return (sy + sc) / n;
}

static int cmp_d(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return x < y ? -1 : x > y; }

static void num(GString *g, const char *key, double v)
{
    if (isfinite(v)) g_string_append_printf(g, "\"%s\":%.6g,", key, v);
    else g_string_append_printf(g, "\"%s\":null,", key);
}

static char *compare_video(ctx *c, char *err, size_t el)
{
    side *A = &c->s[0], *B = &c->s[1];
    double sa = ts_step(A), sb = ts_step(B);
    if (sa <= 0 || sb <= 0) { snprintf(err, el, "Zu wenige Bilder für einen Vergleich."); return NULL; }
    if (fabs(sa - sb) > sa * 0.01) {
        snprintf(err, el, "Unterschiedliche Bildraten (%.2f und %.2f). Ein Vergleich braucht zwei Ströme mit gleicher Bildrate.", 90000.0 / sa, 90000.0 / sb);
        return NULL;
    }
    if (number_frames(A, sa) < 5 || number_frames(B, sb) < 5) { snprintf(err, el, "Zu wenige Bilder für einen Vergleich."); return NULL; }
    int na = A->f[A->nf - 1].slot + 1, nb = B->f[B->nf - 1].slot + 1;
    if (na > MAX_FRAMES * 2 || nb > MAX_FRAMES * 2) { snprintf(err, el, "Sprung in den Zeitstempeln, kein Vergleich möglich."); return NULL; }
    vframe **ia = calloc((size_t)na, sizeof *ia), **ib = calloc((size_t)nb, sizeof *ib);
    for (int i = 0; i < A->nf; i++) if (A->f[i].slot >= 0) ia[A->f[i].slot] = &A->f[i];
    for (int i = 0; i < B->nf; i++) if (B->f[i].slot >= 0) ib[B->f[i].slot] = &B->f[i];
    double T = sa / 90000.0;
    /* Versatz L: Bild i aus A entspricht Bild i + L aus B. base = L bei Laufzeit 0. */
    double base = (A->f[0].t - B->f[0].t) / T;
    int span = (int)(MAX_LAG_S / T);
    int l0 = (int)floor(base) - span, l1 = (int)ceil(base) + span, nl = l1 - l0 + 1;
    double *D = malloc((size_t)nl * sizeof *D), *sorted = malloc((size_t)nl * sizeof *sorted);
    int shorter = A->nf < B->nf ? A->nf : B->nf, need = shorter / 3 < 5 ? 5 : shorter / 3, valid = 0;
    for (int L = l0; L <= l1; L++) {
        double sum = 0;
        int n = 0;
        for (int i = 0; i < na; i++) {
            int j = i + L;
            if (j < 0 || j >= nb || !ia[i] || !ib[j] || ia[i]->lost || ib[j]->lost) continue;
            if (c->s[0].c->interlaced && ia[i]->field != ib[j]->field) continue;
            sum += grid_diff(ia[i], ib[j], NULL, NULL, NULL);
            n++;
        }
        D[L - l0] = n >= need ? sum / n : INFINITY;
        if (n >= need) sorted[valid++] = sum / n;
    }
    char *out = NULL;
    if (!valid) {
        snprintf(err, el, "Die Ströme überlappen sich zeitlich nicht oder enthalten zu viele Verluste.");
        goto done;
    }
    qsort(sorted, (size_t)valid, sizeof *sorted, cmp_d);
    double best = sorted[0], median = sorted[valid / 2], tol = best + 0.05 * (median - best) + 1e-6;
    int L = l0, ties = 0;
    double dist = 1e18;
    for (int k = 0; k < nl; k++)
        if (D[k] <= tol) {
            ties++;
            /* Bei gleichwertigen Treffern (Inhalt wiederholt sich) die kleinste Laufzeit; eine
             * geringfügig negative ist bei gleichem Pfad Messunsicherheit. */
            double x = fabs(l0 + k - base);
            if (x < dist) { dist = x; L = l0 + k; }
        }
    int still = median - best < 0.02;
    int unrelated = !still && best > 8 && best > 0.5 * median;

    GString *g = g_string_new("{\"kind\":\"video\",");
    double dmin = 1e18, dmax = -1e18, dsum = 0, ysum = 0, csum = 0, shsum = 0, ymax = 0;
    int n = 0, same = 0, broken = 0;
    GString *st = g_string_new(NULL), *sv = g_string_new(NULL), *sd = g_string_new(NULL);
    uint32_t rtp_delta = 0;
    int have_rtp = 0, rtp_const = 1, missing = 0;
    for (int i = 0; i < na; i++) {
        int j = i + L;
        if (j < 0 || j >= nb) continue;
        if (!ia[i] || !ib[j]) { missing++; continue; }
        if (ia[i]->lost || ib[j]->lost) broken++;
        double y, cc, sh, d = (ib[j]->t - ia[i]->t) * 1000;
        grid_diff(ia[i], ib[j], &y, &cc, &sh);
        if (d < dmin) dmin = d;
        if (d > dmax) dmax = d;
        dsum += d; ysum += y; csum += cc; shsum += sh;
        if (y > ymax) ymax = y;
        if (ia[i]->hash == ib[j]->hash && ia[i]->pixels == ib[j]->pixels) same++;
        uint32_t r = ib[j]->ts - ia[i]->ts;
        if (!have_rtp) { rtp_delta = r; have_rtp = 1; }
        else if (abs((int32_t)(r - rtp_delta)) > 1) rtp_const = 0;
        g_string_append_printf(st, "%s%.4f", n ? "," : "", ia[i]->t - A->f[0].t);
        g_string_append_printf(sv, "%s%.5g", n ? "," : "", d);
        g_string_append_printf(sd, "%s%.5g", n ? "," : "", y / 8.76);
        n++;
    }
    if (!n) { snprintf(err, el, "Zu wenige gemeinsame Bilder."); g_string_free(g, TRUE); }
    else {
        g_string_append_printf(g, "\"ambiguous\":%s,\"repeating\":%s,\"unrelated\":%s,\"pairs\":%d,\"identical\":%d,\"broken\":%d,\"missing\":%d,\"frame_offset\":%d,",
                               still ? "true" : "false", !still && ties > 1 ? "true" : "false", unrelated ? "true" : "false", n, same, broken, missing,
                               (int)lround(dsum / n / 1000 / T));
        g_string_append_printf(g, "\"rtp_constant\":%s,\"same_size\":%s,", rtp_const ? "true" : "false",
                               A->c->width == B->c->width && A->c->height == B->c->height ? "true" : "false");
        num(g, "frame_ms", T * 1000);
        num(g, "delay_min_ms", dmin); num(g, "delay_avg_ms", dsum / n); num(g, "delay_max_ms", dmax);
        num(g, "rtp_delta_ms", (int32_t)rtp_delta / 90.0);
        num(g, "luma_diff_percent", ysum / n / 8.76); num(g, "luma_diff_max_percent", ymax / 8.76);
        num(g, "luma_shift_percent", shsum / n / 8.76); num(g, "chroma_diff_percent", csum / n / 8.96);
        g_string_append_printf(g, "\"lost_a\":%llu,\"lost_b\":%llu,", (unsigned long long)A->lost, (unsigned long long)B->lost);
        g_string_append_printf(g, "\"series\":{\"delay_ms\":{\"t\":[%s],\"v\":[%s]},\"diff_percent\":{\"t\":[%s],\"v\":[%s]}}}", st->str, sv->str, st->str, sd->str);
        out = g_string_free(g, FALSE);
    }
    g_string_free(st, TRUE); g_string_free(sv, TRUE); g_string_free(sd, TRUE);
done:
    free(ia); free(ib); free(D); free(sorted);
    return out;
}

/* Normierte Korrelation von a[i] mit b[i + lag] */
static double corr(const float *a, size_t na, const float *b, size_t nb, int64_t lag, size_t stride)
{
    double xy = 0, xx = 0, yy = 0;
    size_t n = 0;
    int64_t i0 = lag < 0 ? -lag : 0;
    for (int64_t i = i0; i < (int64_t)na && i + lag < (int64_t)nb; i += (int64_t)stride, n++) {
        double x = a[i], y = b[i + lag];
        xy += x * y; xx += x * x; yy += y * y;
    }
    return n > 32 && xx > 0 && yy > 0 ? xy / sqrt(xx * yy) : 0;
}

static char *compare_audio(ctx *c, char *err, size_t el)
{
    side *A = &c->s[0], *B = &c->s[1];
    if (A->n < 24000 || B->n < 24000) { snprintf(err, el, "Zu wenig Ton für einen Vergleich (mindestens 0,5 s)."); return NULL; }
    /* Lage gleicher Ankunftszeit: Probe i aus A kommt mit Probe i + base aus B an */
    double base = (A->off_min - B->off_min) * 48000.0;
    /* Hüllkurve in 1-ms-Schritten, Mittelwert abgezogen */
    size_t ea = A->n / 48, eb = B->n / 48;
    float *ha = calloc(ea, sizeof *ha), *hb = calloc(eb, sizeof *hb);
    double ma = 0, mb = 0, va = 0, vb = 0;
    for (size_t i = 0; i < ea; i++) { double s = 0; for (int k = 0; k < 48; k++) s += fabs(A->pcm[i * 48 + (size_t)k]); ha[i] = (float)(s / 48); ma += ha[i]; }
    for (size_t i = 0; i < eb; i++) { double s = 0; for (int k = 0; k < 48; k++) s += fabs(B->pcm[i * 48 + (size_t)k]); hb[i] = (float)(s / 48); mb += hb[i]; }
    ma /= (double)ea; mb /= (double)eb;
    for (size_t i = 0; i < ea; i++) { ha[i] -= (float)ma; va += ha[i] * ha[i]; }
    for (size_t i = 0; i < eb; i++) { hb[i] -= (float)mb; vb += hb[i] * hb[i]; }
    int silent = ma < 1e-5 || mb < 1e-5;
    /* gleichförmiger Ton (z. B. 1 kHz): Hüllkurve ohne Struktur */
    int flat = silent || sqrt(va / (double)ea) < 0.02 * ma || sqrt(vb / (double)eb) < 0.02 * mb;
    int64_t lag = (int64_t)llround(base);
    double r = 0;
    if (!flat) {
        double best = -2, dist = 1e18;
        int64_t b0 = (int64_t)llround(base / 48), bl = b0, w = (int64_t)(MAX_LAG_S * 1000);
        double *R = malloc((size_t)(2 * w + 1) * sizeof *R);
        for (int64_t k = -w; k <= w; k++) {
            int64_t l = b0 + k, ov = (l < 0 ? (int64_t)ea + l : (int64_t)ea) < (int64_t)eb - l ? (l < 0 ? (int64_t)ea + l : (int64_t)ea) : (int64_t)eb - l;
            R[k + w] = ov < (int64_t)(ea < eb ? ea : eb) / 3 ? -2 : corr(ha, ea, hb, eb, l, 1);
            if (R[k + w] > best) best = R[k + w];
        }
        for (int64_t k = -w; k <= w; k++) if (R[k + w] >= best - 0.02 && llabs(k) < dist) { dist = (double)llabs(k); bl = b0 + k; }
        /* innerhalb der gewählten Spitze das Maximum nehmen */
        int64_t c0 = bl - b0;
        for (int64_t k = c0 - 20; k <= c0 + 20; k++) if (k >= -w && k <= w && R[k + w] > R[bl - b0 + w]) bl = b0 + k;
        free(R);
        double rb = -2;
        for (int64_t l = bl * 48 - 96; l <= bl * 48 + 96; l++) { double q = corr(A->pcm, A->n, B->pcm, B->n, l, 7); if (q > rb) { rb = q; lag = l; } }
        r = corr(A->pcm, A->n, B->pcm, B->n, lag, 1);
    }
    double delay = ((double)lag - base) / 48.0;
    uint64_t n = 0, same = 0;
    double ea2 = 0, eb2 = 0;
    for (int64_t i = lag < 0 ? -lag : 0; i < (int64_t)A->n && i + lag < (int64_t)B->n; i++) {
        int64_t j = i + lag;
        if (!A->have[i] || !B->have[j]) continue;
        n++;
        if (A->raw[2 * i] == B->raw[2 * j] && A->raw[2 * i + 1] == B->raw[2 * j + 1]) same++;
        ea2 += (double)A->pcm[i] * A->pcm[i];
        eb2 += (double)B->pcm[j] * B->pcm[j];
    }
    GString *g = g_string_new("{\"kind\":\"audio\",");
    g_string_append_printf(g, "\"ambiguous\":%s,\"silent\":%s,\"unrelated\":%s,\"samples\":%llu,\"identical\":%llu,", flat ? "true" : "false", silent ? "true" : "false",
                           !flat && r < 0.5 ? "true" : "false", (unsigned long long)n, (unsigned long long)same);
    num(g, "delay_avg_ms", delay);
    num(g, "rtp_delta_ms", ((double)(int32_t)(B->ts0 - A->ts0) + (double)lag) / 48.0);
    num(g, "correlation", r);
    num(g, "level_diff_db", ea2 > 0 && eb2 > 0 ? 10 * log10(eb2 / ea2) : NAN);
    g_string_append_printf(g, "\"lost_a\":%llu,\"lost_b\":%llu}", (unsigned long long)A->lost, (unsigned long long)B->lost);
    free(ha); free(hb);
    return g_string_free(g, FALSE);
}

static void side_free(side *s) { free(s->f); free(s->pcm); free(s->raw); free(s->have); }

char *st_compare_streams(const st_compare_stream *a, const st_compare_stream *b, int audio,
                         st_progress_fn progress, void *user, char *err, size_t el)
{
    ctx *c = calloc(1, sizeof *c);
    c->audio = audio;
    const st_compare_stream *in[2] = { a, b };
    char *out = NULL;
    for (int i = 0; i < 2; i++) {
        side *s = &c->s[i];
        /* ohne Quelle genügt das Ziel */
        s->any_src = !in[i]->source || !in[i]->source[0];
        if ((!s->any_src && parse_addr(in[i]->source, &s->src, &s->sport)) || parse_addr(in[i]->destination, &s->dst, &s->dport)) {
            snprintf(err, el, "Ungültige Stromadresse.");
            goto done;
        }
        if (!audio && (in[i]->width < GX || in[i]->height < GY)) { snprintf(err, el, "Bildgröße unbekannt."); goto done; }
        if (audio) {
            s->max = 48000 * MAX_AUDIO_S;
            s->pcm = calloc(s->max, sizeof *s->pcm);
            s->raw = calloc(s->max * 2, sizeof *s->raw);
            s->have = calloc(s->max, 1);
            if (!s->pcm || !s->raw || !s->have) { snprintf(err, el, "Zu wenig Speicher."); goto done; }
        }
    }
    int one = strcmp(a->path, b->path) == 0;
    for (int i = 0; i < (one ? 1 : 2); i++) {
        c->s[0].c = one || i == 0 ? a : NULL;      /* nur Ströme der gerade gelesenen Datei annehmen */
        c->s[1].c = one || i == 1 ? b : NULL;
        prog p = { progress, user, one ? 0 : i * 0.5, one ? 1 : (i + 1) * 0.5 };
        if (st_capture_foreach(in[i]->path, on_rtp, c, prog_cb, &p, err, el) != 0) goto done;
    }
    c->s[0].c = a;
    c->s[1].c = b;
    if (!c->s[0].packets || !c->s[1].packets) { snprintf(err, el, "Ein Strom fehlt im Mitschnitt."); goto done; }
    out = audio ? compare_audio(c, err, el) : compare_video(c, err, el);
done:
    side_free(&c->s[0]);
    side_free(&c->s[1]);
    free(c);
    return out;
}

void st_string_free(char *s) { g_free(s); }
