/*
 * Messbilder. Siehe st2110scope.h.
 */
#include "st2110scope.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

typedef struct { int cb, y0, cr, y1; } pg;

static inline pg read_pg(const uint8_t *p, int uyvp)
{
    pg o;
    if (uyvp) {
        o.cb = p[0] << 2 | p[1] >> 6;
        o.y0 = (p[1] & 0x3f) << 4 | p[2] >> 4;
        o.cr = (p[2] & 0x0f) << 6 | p[3] >> 2;
        o.y1 = (p[3] & 0x03) << 8 | p[4];
    } else {
        o.cb = p[0] << 2; o.y0 = p[1] << 2; o.cr = p[2] << 2; o.y1 = p[3] << 2;
    }
    return o;
}

typedef struct { float rcr, gcb, gcr, bcb, ys, yo, cs; } matrix;

/* Ergebnis auf der Skala 64 = 0 %, 940 = 100 % */
static matrix make_matrix(int bt601, int full)
{
    double kr = bt601 ? 0.299 : 0.2126, kb = bt601 ? 0.114 : 0.0722, kg = 1 - kr - kb;
    double ys = full ? 876.0 / 1023.0 : 1.0, cs = full ? 876.0 / 1023.0 : 876.0 / 896.0;
    matrix m;
    m.ys = (float)ys;
    m.yo = (float)(full ? 64.0 : 0.0);
    m.cs = (float)cs;
    m.rcr = (float)(2 * (1 - kr) * cs);
    m.bcb = (float)(2 * (1 - kb) * cs);
    m.gcb = (float)(2 * (1 - kb) * kb / kg * cs);
    m.gcr = (float)(2 * (1 - kr) * kr / kg * cs);
    return m;
}

static inline void to_rgb(const matrix *m, int y, int cb, int cr, float rgb[3])
{
    float Y = m->yo + m->ys * (float)y, b = (float)(cb - 512), r = (float)(cr - 512);
    rgb[0] = Y + m->rcr * r;
    rgb[1] = Y - m->gcb * b - m->gcr * r;
    rgb[2] = Y + m->bcb * b;
}

static inline int clampi(int v, int lo, int hi) { return v < lo ? lo : v > hi ? hi : v; }

void st_scope_targets(int bt601, float t[12])
{
    static const int rgb[6][3] = { { 1, 0, 0 }, { 1, 0, 1 }, { 0, 0, 1 }, { 0, 1, 1 }, { 0, 1, 0 }, { 1, 1, 0 } };
    double kr = bt601 ? 0.299 : 0.2126, kb = bt601 ? 0.114 : 0.0722, kg = 1 - kr - kb;
    for (int i = 0; i < 6; i++) {
        double r = rgb[i][0] * 0.75, g = rgb[i][1] * 0.75, b = rgb[i][2] * 0.75, y = kr * r + kg * g + kb * b;
        t[2 * i] = (float)(512 + 896 * (b - y) / (2 * (1 - kb)));
        t[2 * i + 1] = (float)(512 + 896 * (r - y) / (2 * (1 - kr)));
    }
}

/* Zeilenschritt: etwa 270 Zeilen genügen für ein ruhiges Messbild. Ungerade,
 * damit bei Zeilensprung beide Halbbilder vorkommen. */
static int line_step(int h) { int s = h / 270; return s < 1 ? 1 : s | 1; }

static int usable(const st_video_frame *f)
{
    int uyvp = f->pixfmt == ST_PIXFMT_UYVP;
    return f->data && f->width >= 2 && f->height >= 1 && f->stride >= f->width / 2 * (uyvp ? 5 : 4) &&
           f->size >= (size_t)f->stride * (size_t)f->height;
}

void st_scope_levels(const st_video_frame *f, int *y_min, int *y_max, double *gamut)
{
    *y_min = *y_max = 0;
    *gamut = 0;
    if (!usable(f)) return;
    int uyvp = f->pixfmt == ST_PIXFMT_UYVP, sz = uyvp ? 5 : 4, lo = 1023, hi = 0;
    matrix m = make_matrix(f->colorimetry_bt601, f->full_range);
    uint64_t n = 0, bad = 0;
    for (int y = 0; y < f->height; y += line_step(f->height)) {
        const uint8_t *p = f->data + (size_t)y * (size_t)f->stride;
        for (int x = 0; x + 1 < f->width; x += 2, p += sz) {
            pg v = read_pg(p, uyvp);
            int a = v.y0 < v.y1 ? v.y0 : v.y1, b = v.y0 < v.y1 ? v.y1 : v.y0;
            if (a < lo) lo = a;
            if (b > hi) hi = b;
            float c[3];
            to_rgb(&m, v.y0, v.cb, v.cr, c);
            n++;
            /* 1 % Toleranz wie bei EBU R 103 üblich: Rundung erzeugt kleine Überschreitungen */
            for (int i = 0; i < 3; i++) if (c[i] < 64 - 9 || c[i] > 940 + 9) { bad++; break; }
        }
    }
    *y_min = lo;
    *y_max = hi;
    *gamut = n ? 100.0 * (double)bad / (double)n : 0;
}

int st_scope_render(st_scope_kind kind, const st_video_frame *f, uint8_t *out, int ow, int oh)
{
    if (!usable(f) || !out || ow < 16 || oh < 16) return -1;
    int uyvp = f->pixfmt == ST_PIXFMT_UYVP, sz = uyvp ? 5 : 4, W = f->width, H = f->height;
    size_t np = (size_t)ow * (size_t)oh;
    int planes = kind == ST_SCOPE_WAVEFORM || kind == ST_SCOPE_VECTOR ? 1 : 3;
    uint32_t *acc = kind == ST_SCOPE_HISTOGRAM ? NULL : calloc(np * (size_t)planes, sizeof *acc);
    uint32_t (*hist)[4] = kind == ST_SCOPE_HISTOGRAM ? calloc((size_t)ow, sizeof *hist) : NULL;
    if (!acc && !hist) return -1;
    matrix m = make_matrix(f->colorimetry_bt601, f->full_range);
    int step = line_step(H), third = ow / 3;
    uint64_t samples = 0;
    uint16_t row_of[1024];
    for (int v = 0; v < 1024; v++) row_of[v] = (uint16_t)((1023 - v) * (oh - 1) / 1023);

    for (int y = 0; y < H; y += step) {
        const uint8_t *p = f->data + (size_t)y * (size_t)f->stride;
        for (int x = 0; x + 1 < W; x += 2, p += sz) {
            pg v = read_pg(p, uyvp);
            samples++;
            switch (kind) {
            case ST_SCOPE_WAVEFORM:
                acc[(size_t)row_of[v.y0] * (size_t)ow + (size_t)(x * ow / W)]++;
                acc[(size_t)row_of[v.y1] * (size_t)ow + (size_t)((x + 1) * ow / W)]++;
                break;
            case ST_SCOPE_PARADE: {
                float c[3];
                to_rgb(&m, v.y0, v.cb, v.cr, c);
                int xx = x * third / W;
                for (int i = 0; i < 3; i++) {
                    int q = clampi((int)lroundf(c[i]), 0, 1023);
                    acc[((size_t)row_of[q] * (size_t)ow + (size_t)(i * third + xx)) * 3 + (size_t)i]++;
                }
                break;
            }
            case ST_SCOPE_VECTOR:
                acc[(size_t)row_of[v.cr] * (size_t)ow + (size_t)(v.cb * (ow - 1) / 1023)]++;
                break;
            case ST_SCOPE_HISTOGRAM: {
                float c[3];
                to_rgb(&m, v.y0, v.cb, v.cr, c);
                for (int i = 0; i < 3; i++) hist[clampi((int)lroundf(c[i]), 0, 1023) * (ow - 1) / 1023][i]++;
                hist[v.y0 * (ow - 1) / 1023][3]++;
                break;
            }
            }
        }
    }

    for (size_t i = 0; i < np; i++) { out[i * 4] = out[i * 4 + 1] = out[i * 4 + 2] = 0; out[i * 4 + 3] = 255; }
    if (kind == ST_SCOPE_HISTOGRAM) {
        /* Wurzelskala, damit kleine Anteile neben großen Flächen sichtbar bleiben */
        uint32_t mx = 1;
        for (int x = 0; x < ow; x++) for (int i = 0; i < 4; i++) if (hist[x][i] > mx) mx = hist[x][i];
        for (int x = 0; x < ow; x++) {
            int h[4];
            for (int i = 0; i < 4; i++) h[i] = (int)lround(sqrt((double)hist[x][i] / mx) * (oh - 1));
            for (int y = 0; y < oh; y++) {
                uint8_t *o = out + ((size_t)y * (size_t)ow + (size_t)x) * 4;
                int lvl = oh - 1 - y;
                for (int i = 0; i < 3; i++) if (h[i] && lvl <= h[i]) o[2 - i] = 150;
                if (h[3] && lvl <= h[3] && lvl > h[3] - 2) o[0] = o[1] = o[2] = 255;
            }
        }
        free(hist);
        return 0;
    }

    /* Punkte etwas verbreitern, sonst sind Farbbalken im Vektorskop einzelne Pixel */
    uint32_t *wide = malloc(np * (size_t)planes * sizeof *wide);
    if (wide) {
        memcpy(wide, acc, np * (size_t)planes * sizeof *wide);
        int r = kind == ST_SCOPE_VECTOR ? 1 + ow / 300 : 0, rv = r ? r : 1;
        for (int y = 0; y < oh; y++)
            for (int x = 0; x < ow; x++)
                for (int c = 0; c < planes; c++) {
                    uint32_t n = acc[((size_t)y * (size_t)ow + (size_t)x) * (size_t)planes + (size_t)c];
                    if (!n) continue;
                    for (int dy = -rv; dy <= rv; dy++)
                        for (int dx = -r; dx <= r; dx++) {
                            int yy = y + dy, xx = x + dx, d2 = dx * dx + dy * dy;
                            if (!d2 || d2 > rv * rv + 1 || yy < 0 || yy >= oh || xx < 0 || xx >= ow) continue;
                            uint32_t v = (n + 2) / 3, *w = &wide[((size_t)yy * (size_t)ow + (size_t)xx) * (size_t)planes + (size_t)c];
                            if (v > *w) *w = v;
                        }
                }
        free(acc);
        acc = wide;
    }

    /* Leuchtdichte wie auf einem Phosphor: einzelne Punkte sichtbar, Flächen hell */
    double per = kind == ST_SCOPE_VECTOR ? (double)samples / 6000.0 : (double)samples / (planes == 3 ? third : ow) / 40.0;
    double k = 1.0 / (per > 0.25 ? per : 0.25);
    for (size_t i = 0; i < np; i++) {
        uint8_t *o = out + i * 4;
        if (planes == 3) {
            for (int c = 0; c < 3; c++) {
                uint32_t n = acc[i * 3 + (size_t)c];
                if (!n) continue;
                double a = 0.30 + 0.70 * (1 - exp(-k * n));
                /* leicht entsättigt, damit Blau lesbar bleibt */
                o[2] = (uint8_t)(255 * a * (c == 0 ? 1.0 : 0.30));
                o[1] = (uint8_t)(255 * a * (c == 1 ? 1.0 : 0.38));
                o[0] = (uint8_t)(255 * a * (c == 2 ? 1.0 : 0.30));
            }
            continue;
        }
        uint32_t n = acc[i];
        if (!n) continue;
        double a = 0.30 + 0.70 * (1 - exp(-k * n));
        if (kind == ST_SCOPE_WAVEFORM) {
            o[2] = (uint8_t)(200 * a); o[1] = (uint8_t)(255 * a); o[0] = (uint8_t)(210 * a);
        } else {
            /* Farbe des Punktes selbst */
            int cb = (int)(i % (size_t)ow) * 1023 / (ow - 1), cr = 1023 - (int)(i / (size_t)ow) * 1023 / (oh - 1);
            float c[3];
            to_rgb(&m, 620, cb, cr, c);
            for (int j = 0; j < 3; j++) o[2 - j] = (uint8_t)(clampi((int)((c[j] - 64) / 876 * 255), 40, 255) * a);
        }
    }
    free(acc);
    return 0;
}
