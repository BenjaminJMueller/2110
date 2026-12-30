/*
 * Zusatzdaten nach ST 2110-40 / RFC 8331. Siehe st2110anc.h.
 */
#include "st2110anc.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* ------------------------------------------------------------------ */
/* CEA-608 (nur Datenkanal 1, Halbbild 1 = CC1)                        */

#define CC_ROWS 15
#define CC_COLS 32

typedef struct { uint16_t c[CC_ROWS][CC_COLS]; } cc_grid;

typedef struct {
    cc_grid shown, hidden;
    int mode;                 /* 0 aus, 1 Pop-on, 2 Roll-up, 3 Paint-on, 4 Text (ignoriert) */
    int roll;
    int row, col;
    uint8_t last1, last2;     /* zur Erkennung doppelt gesendeter Steuerzeichen */
} cc608;

static uint16_t cc_basic(uint8_t c)
{
    switch (c) {
    case 0x2a: return 0xe1; case 0x5c: return 0xe9; case 0x5e: return 0xed; case 0x5f: return 0xf3;
    case 0x60: return 0xfa; case 0x7b: return 0xe7; case 0x7c: return 0xf7; case 0x7d: return 0xd1;
    case 0x7e: return 0xf1; case 0x7f: return 0x2588;
    default: return c;
    }
}
static const uint16_t cc_special[16] = {
    0xae, 0xb0, 0xbd, 0xbf, 0x2122, 0xa2, 0xa3, 0x266a, 0xe0, 0x20, 0xe8, 0xe2, 0xea, 0xee, 0xf4, 0xfb
};
static const uint16_t cc_ext12[32] = {
    0xc1, 0xc9, 0xd3, 0xda, 0xdc, 0xfc, 0x2018, 0xa1, 0x2a, 0x27, 0x2014, 0xa9, 0x2120, 0x2022, 0x201c, 0x201d,
    0xc0, 0xc2, 0xc7, 0xc8, 0xca, 0xcb, 0xeb, 0xce, 0xcf, 0xef, 0xd4, 0xd9, 0xf9, 0xdb, 0xab, 0xbb
};
static const uint16_t cc_ext13[32] = {
    0xc3, 0xe3, 0xcd, 0xcc, 0xec, 0xd2, 0xf2, 0xd5, 0xf5, 0x7b, 0x7d, 0x5c, 0x5e, 0x5f, 0x7c, 0x7e,
    0xc4, 0xe4, 0xd6, 0xf6, 0xdf, 0xa5, 0xa4, 0x2502, 0xc5, 0xe5, 0xd8, 0xf8, 0x250c, 0x2510, 0x2514, 0x2518
};

static size_t utf8_put(char *o, size_t cap, uint16_t c)
{
    if (c < 0x80) { if (cap < 1) return 0; o[0] = (char)c; return 1; }
    if (c < 0x800) { if (cap < 2) return 0; o[0] = (char)(0xc0 | c >> 6); o[1] = (char)(0x80 | (c & 0x3f)); return 2; }
    if (cap < 3) return 0;
    o[0] = (char)(0xe0 | c >> 12); o[1] = (char)(0x80 | ((c >> 6) & 0x3f)); o[2] = (char)(0x80 | (c & 0x3f));
    return 3;
}

/* Zeilen ohne Leerraum am Rand, leere Zeilen entfallen */
static void grid_text(const uint16_t *c, int rows, int cols, char *out, size_t cap)
{
    size_t n = 0;
    out[0] = '\0';
    for (int r = 0; r < rows; r++) {
        const uint16_t *l = c + r * cols;
        int a = 0, b = cols - 1;
        while (a < cols && (l[a] == 0 || l[a] == ' ')) a++;
        while (b >= a && (l[b] == 0 || l[b] == ' ')) b--;
        if (a > b) continue;
        if (n && n + 1 < cap) out[n++] = '\n';
        int gap = 0;
        for (int i = a; i <= b; i++) {
            uint16_t ch = l[i] ? l[i] : ' ';
            if (ch == ' ') { if (gap) continue; gap = 1; } else gap = 0;
            size_t k = utf8_put(out + n, cap - 1 - n, ch);
            if (!k) break;
            n += k;
        }
    }
    out[n] = '\0';
}

static cc_grid *cc_target(cc608 *s) { return s->mode == 1 ? &s->hidden : &s->shown; }

static void cc_putc(cc608 *s, uint16_t ch)
{
    if (s->mode < 1 || s->mode > 3) return;
    cc_target(s)->c[s->row][s->col] = ch;
    if (s->col < CC_COLS - 1) s->col++;
}

static void cc_control(cc608 *s, uint8_t a, uint8_t b)
{
    static const int8_t pac_row[8][2] = { { 10, -1 }, { 0, 1 }, { 2, 3 }, { 11, 12 }, { 13, 14 }, { 4, 5 }, { 6, 7 }, { 8, 9 } };
    if (a & 0x08) return;                          /* Datenkanal 2 (CC2) */
    if (b >= 0x40) {                               /* PAC: Zeile und Einzug */
        int r = pac_row[a & 7][(b >> 5) & 1];
        if (r < 0) return;
        if (s->mode == 2 && r != s->row) {         /* Roll-up: Block mitnehmen */
            cc_grid g;
            memset(&g, 0, sizeof g);
            for (int i = 0; i < s->roll; i++)
                if (s->row - i >= 0 && r - i >= 0) memcpy(g.c[r - i], s->shown.c[s->row - i], sizeof g.c[0]);
            s->shown = g;
        }
        s->row = r;
        s->col = (b & 0x10) ? ((b >> 1) & 7) * 4 : 0;
        return;
    }
    if (a == 0x11 && b >= 0x20 && b < 0x30) { cc_putc(s, ' '); return; }          /* Mid-row */
    if (a == 0x11 && b >= 0x30) { cc_putc(s, cc_special[b & 15]); return; }
    if ((a == 0x12 || a == 0x13) && b >= 0x20) {   /* ersetzt das vorige Zeichen */
        if (s->col > 0) s->col--;
        cc_putc(s, (a == 0x12 ? cc_ext12 : cc_ext13)[b & 31]);
        return;
    }
    if (a == 0x17 && b >= 0x21 && b <= 0x23) {
        s->col += b - 0x20;
        if (s->col > CC_COLS - 1) s->col = CC_COLS - 1;
        return;
    }
    if (a != 0x14 && a != 0x15) return;
    switch (b) {
    case 0x20: s->mode = 1; break;                 /* RCL */
    case 0x21:                                     /* BS */
        if (s->mode >= 1 && s->mode <= 3 && s->col > 0) { s->col--; cc_target(s)->c[s->row][s->col] = 0; }
        break;
    case 0x24:                                     /* DER */
        if (s->mode >= 1 && s->mode <= 3)
            for (int i = s->col; i < CC_COLS; i++) cc_target(s)->c[s->row][i] = 0;
        break;
    case 0x25: case 0x26: case 0x27:               /* RU2..RU4 */
        if (s->mode != 2) { memset(&s->shown, 0, sizeof s->shown); memset(&s->hidden, 0, sizeof s->hidden); s->row = 14; }
        s->mode = 2;
        s->roll = b - 0x23;
        s->col = 0;
        break;
    case 0x29: s->mode = 3; break;                 /* RDC */
    case 0x2a: case 0x2b: s->mode = 4; break;      /* Textdienst */
    case 0x2c: memset(&s->shown, 0, sizeof s->shown); break;      /* EDM */
    case 0x2d:                                     /* CR */
        if (s->mode == 2) {
            int top = s->row - s->roll + 1;
            if (top < 0) top = 0;
            for (int r = 0; r < top; r++) memset(s->shown.c[r], 0, sizeof s->shown.c[r]);
            for (int r = top; r < s->row; r++) memcpy(s->shown.c[r], s->shown.c[r + 1], sizeof s->shown.c[r]);
            memset(s->shown.c[s->row], 0, sizeof s->shown.c[0]);
            s->col = 0;
        }
        break;
    case 0x2e: memset(&s->hidden, 0, sizeof s->hidden); break;    /* ENM */
    case 0x2f: {                                   /* EOC */
        cc_grid t = s->shown;
        s->shown = s->hidden;
        s->hidden = t;
        s->mode = 1;
        break;
    }
    default: break;
    }
}

static void cc608_pair(cc608 *s, uint8_t r1, uint8_t r2)
{
    uint8_t a = r1 & 0x7f, b = r2 & 0x7f;
    if (a == 0 && b == 0) return;
    if (a >= 0x10 && a < 0x20) {
        if (a == s->last1 && b == s->last2) { s->last1 = s->last2 = 0; return; }
        s->last1 = a;
        s->last2 = b;
        cc_control(s, a, b);
        return;
    }
    s->last1 = s->last2 = 0;
    if (a < 0x10) return;                          /* XDS (nur Halbbild 2) */
    cc_putc(s, cc_basic(a));
    if (b >= 0x20) cc_putc(s, cc_basic(b));
}

/* ------------------------------------------------------------------ */
/* Teletext (OP-47 / RDD 8)                                            */

#define TTX_COLS 40
#define TTX_ROWS 25

typedef struct {
    uint16_t work[TTX_ROWS][TTX_COLS], shown[TTX_ROWS][TTX_COLS];
    int page;                 /* -1 = noch keine */
    int subtitle;             /* gewählte Seite trägt die Untertitelkennung */
    int magazine;
    int active;               /* aktuelle Kopfzeile gehört zur gewählten Seite */
    int national;
    int dirty, idle;
} ttx;

static int ham84(uint8_t v)
{
    for (int n = 0; n < 16; n++) {
        int d1 = n & 1, d2 = n >> 1 & 1, d3 = n >> 2 & 1, d4 = n >> 3 & 1;
        int p1 = 1 ^ d1 ^ d3 ^ d4, p2 = 1 ^ d1 ^ d2 ^ d4, p3 = 1 ^ d1 ^ d2 ^ d3;
        int p4 = 1 ^ p1 ^ d1 ^ p2 ^ d2 ^ p3 ^ d3 ^ d4;
        uint8_t c = (uint8_t)(p1 | d1 << 1 | p2 << 2 | d2 << 3 | p3 << 4 | d3 << 5 | p4 << 6 | d4 << 7);
        if (__builtin_popcount((unsigned)(c ^ v)) <= 1) return n;
    }
    return -1;
}

/* Nationale Zeichen (ETSI EN 300 706, Tabelle 36), Reihenfolge der Codes unten */
static const uint8_t nat_code[13] = { 0x23, 0x24, 0x40, 0x5b, 0x5c, 0x5d, 0x5e, 0x5f, 0x60, 0x7b, 0x7c, 0x7d, 0x7e };
static const uint16_t nat_tab[6][13] = {
    { 0xa3, '$', '@', 0x2190, 0xbd, 0x2192, 0x2191, '#', 0x2014, 0xbc, 0x2016, 0xbe, 0xf7 },   /* Englisch */
    { '#', '$', 0xa7, 0xc4, 0xd6, 0xdc, '^', '_', 0xb0, 0xe4, 0xf6, 0xfc, 0xdf },               /* Deutsch */
    { '#', 0xa4, 0xc9, 0xc4, 0xd6, 0xc5, 0xdc, '_', 0xe9, 0xe4, 0xf6, 0xe5, 0xfc },             /* Schwedisch */
    { 0xa3, '$', 0xe9, 0xb0, 0xe7, 0x2192, 0x2191, '#', 0xf9, 0xe0, 0xf2, 0xe8, 0xec },         /* Italienisch */
    { 0xe9, 0xef, 0xe0, 0xeb, 0xea, 0xf9, 0xee, '#', 0xe8, 0xe2, 0xf4, 0xfb, 0xe7 },            /* Französisch */
    { 0xe7, '$', 0xa1, 0xe1, 0xe9, 0xed, 0xf3, 0xfa, 0xbf, 0xfc, 0xf1, 0xe8, 0xe0 },            /* Spanisch */
};

static uint16_t ttx_char(int national, uint8_t c)
{
    if (c < 0x20) return 0;
    if (national < 0 || national > 5) national = 0;
    for (int i = 0; i < 13; i++) if (nat_code[i] == c) return nat_tab[national][i];
    return c == 0x7f ? 0x2588 : c;
}

static void ttx_commit(ttx *t)
{
    memcpy(t->shown, t->work, sizeof t->shown);
    t->dirty = 0;
}

/* 42 Byte: MRAG (2) und 40 Datenbyte */
static int ttx_packet(ttx *t, const uint8_t *p)
{
    int a = ham84(p[0]), b = ham84(p[1]);
    if (a < 0 || b < 0) return 0;
    int mag = a & 7, row = (a >> 3) | b << 1;
    if (row == 0) {
        int h[8];
        for (int i = 0; i < 8; i++) if ((h[i] = ham84(p[2 + i])) < 0) return 0;
        int page = (mag ? mag : 8) << 8 | h[1] << 4 | h[0];
        int subtitle = h[5] >> 3 & 1, erase = h[3] >> 3 & 1;
        if ((page & 0xff) == 0xff) { if (mag == t->magazine) t->active = 0; return 1; }
        /* Erste Untertitelseite gewinnt; ohne Untertitelkennung die erste Seite */
        if (t->page < 0 || (subtitle && !t->subtitle)) { t->page = page; t->magazine = mag; t->subtitle = subtitle; }
        if (page != t->page) { if (mag == t->magazine) t->active = 0; return 1; }
        if (t->dirty) ttx_commit(t);
        t->active = 1;
        int n = h[7] >> 1 & 7;                     /* C12 C13 C14, C12 zuerst */
        t->national = (n & 1) << 2 | (n & 2) | (n >> 2 & 1);
        if (erase || subtitle) memset(t->work, 0, sizeof t->work);
        t->dirty = 1;
        t->idle = 0;
        return 1;
    }
    if (row < 1 || row > 24 || !t->active || mag != t->magazine) return 1;
    int box = 0, any_box = 0;
    for (int i = 0; i < TTX_COLS; i++) if ((p[2 + i] & 0x7f) == 0x0b) any_box = 1;
    for (int i = 0; i < TTX_COLS; i++) {
        uint8_t c = p[2 + i] & 0x7f;
        if (c == 0x0b) box = 1;
        if (c == 0x0a) box = 0;
        t->work[row][i] = (!any_box || box) ? ttx_char(t->national, c) : 0;
    }
    t->dirty = 1;
    t->idle = 0;
    return 1;
}

/* ------------------------------------------------------------------ */
/* Dekoder                                                            */

struct st_anc_decoder {
    st_anc_info i;
    cc608 cc;
    ttx tt;
    int tc_prev;              /* zuletzt gesehener Bildwert zur Lückenerkennung */
    int tc_have;
};

st_anc_decoder *st_anc_decoder_new(void)
{
    st_anc_decoder *d = calloc(1, sizeof *d);
    if (d) d->tt.page = -1;
    return d;
}

void st_anc_decoder_free(st_anc_decoder *d) { free(d); }

static void on_timecode(st_anc_decoder *d, const uint16_t *u, int dc)
{
    if (dc < 16) return;
    int n[16], dbb1 = 0;
    for (int k = 0; k < 16; k++) n[k] = u[k] >> 4 & 15;
    for (int k = 0; k < 8; k++) dbb1 |= (u[k] >> 3 & 1) << k;
    int f = n[0] + 10 * (n[2] & 3), s = n[4] + 10 * (n[6] & 7), m = n[8] + 10 * (n[10] & 7), h = n[12] + 10 * (n[14] & 3);
    int drop = n[2] >> 2 & 1;
    if (h > 23 || m > 59 || s > 59 || f > 39 || dbb1 > 2) return;
    char *dst = dbb1 == 0 ? d->i.ltc : d->i.vitc;
    if (dbb1 == 2 && (d->i.has_timecode & 2)) { d->i.has_timecode |= 4; return; }  /* VITC 2 wiederholt VITC 1 */
    snprintf(dst, sizeof d->i.ltc, "%02u:%02u:%02u%c%02u", (unsigned)h % 100u, (unsigned)m % 100u, (unsigned)s % 100u, drop ? ';' : ':', (unsigned)f % 100u);
    d->i.has_timecode |= 1 << dbb1;
    /* Sprünge: Sekunden dürfen gleich bleiben oder um eins steigen */
    if (dbb1 == 0 || !(d->i.has_timecode & 1)) {
        int sec = h * 3600 + m * 60 + s;
        if (d->tc_have && sec != d->tc_prev && sec != (d->tc_prev + 1) % 86400) d->i.timecode_jumps++;
        d->tc_prev = sec;
        d->tc_have = 1;
    }
}

static void on_cc_data(st_anc_decoder *d, uint8_t hdr, uint8_t c1, uint8_t c2)
{
    int valid = hdr >> 2 & 1, type = hdr & 3;
    if (!valid) return;
    if (type == 0) {
        d->i.has_cc608 = 1;
        cc608_pair(&d->cc, c1, c2);
    } else if (type >= 2) {
        d->i.has_cc708 = 1;
    }
}

static void on_cdp(st_anc_decoder *d, const uint8_t *b, int n)
{
    if (n < 11 || b[0] != 0x96 || b[1] != 0x69) return;
    int len = b[2] < n ? b[2] : n, o = 7;
    while (o + 2 <= len) {
        if (b[o] == 0x71) { o += 5; continue; }
        if (b[o] == 0x72) {
            int cnt = b[o + 1] & 31;
            o += 2;
            for (int k = 0; k < cnt && o + 3 <= len; k++, o += 3) on_cc_data(d, b[o], b[o + 1], b[o + 2]);
            continue;
        }
        if (b[o] == 0x73) { o += 2 + 7 * (b[o + 1] & 15); continue; }
        break;                                     /* 0x74 = Fuß, sonst unbekannt */
    }
}

static void on_op47(st_anc_decoder *d, const uint8_t *b, int n)
{
    if (n < 13 || b[0] != 0x51 || b[1] != 0x15 || b[3] != 0x02) return;
    int o = 9;
    for (int k = 0; k < 5; k++) {
        if (!b[4 + k]) continue;
        if (o + 45 > n) return;
        if (b[o] == 0x55 && b[o + 1] == 0x55 && b[o + 2] == 0x27 && ttx_packet(&d->tt, b + o + 3)) d->i.has_teletext = 1;
        o += 45;
    }
}

static uint16_t bits10(const uint8_t *p, size_t bit)
{
    size_t o = bit / 8;
    unsigned sh = (unsigned)(bit % 8);
    return (uint16_t)(((unsigned)(p[o] << 8 | p[o + 1]) >> (6 - sh)) & 0x3ff);
}

void st_anc_decode(st_anc_decoder *d, const uint8_t *pl, size_t n, int marker)
{
    if (n < 8) { d->i.malformed++; return; }
    size_t length = (size_t)(pl[2] << 8 | pl[3]);
    int count = pl[4];
    if (length + 8 > n) { d->i.malformed++; return; }
    const uint8_t *p = pl + 8, *end = pl + 8 + length;
    for (int k = 0; k < count; k++) {
        if (p + 8 > end) { d->i.malformed++; break; }
        int line = (p[0] & 0x7f) << 4 | p[1] >> 4;
        int did = bits10(p, 32) & 0xff, sdid = bits10(p, 42) & 0xff, dc = bits10(p, 52) & 0xff;
        size_t bytes = (32 + (size_t)(dc + 4) * 10 + 31) / 32 * 4;
        if (p + bytes > end) { d->i.malformed++; break; }
        uint16_t u[256];
        uint8_t b[256];
        unsigned sum = (bits10(p, 32) & 0x1ffu) + (bits10(p, 42) & 0x1ffu) + (bits10(p, 52) & 0x1ffu);
        for (int i = 0; i < dc; i++) {
            u[i] = bits10(p, 62 + (size_t)i * 10);
            b[i] = (uint8_t)u[i];
            sum += u[i] & 0x1ffu;
        }
        /* Prüfsumme liegt am Paketende; bits10 liest höchstens ein Byte weiter, das
         * durch die Auffüllung auf 32 Bit noch zum Paket gehört. */
        size_t cb = 62 + (size_t)dc * 10;
        unsigned cs = (cb / 8 + 1 < bytes) ? bits10(p, cb) & 0x1ffu : 0;
        int bad = cs != (sum & 0x1ffu);
        d->i.packets++;
        if (bad) d->i.checksum_errors++;
        st_anc_item *it = NULL;
        for (int i = 0; i < d->i.n_items; i++) if (d->i.items[i].did == did && d->i.items[i].sdid == sdid) it = &d->i.items[i];
        if (!it && d->i.n_items < ST_ANC_MAX_ITEMS) {
            it = &d->i.items[d->i.n_items++];
            it->did = did;
            it->sdid = sdid;
        }
        if (it) { it->line = line; it->count++; it->checksum_errors += (uint64_t)bad; }
        p += bytes;
        if (bad) continue;
        if (did == 0x60 && sdid == 0x60) on_timecode(d, u, dc);
        else if (did == 0x41 && sdid == 0x05 && dc >= 8) {
            d->i.has_afd = 1;
            d->i.afd_code = b[0] >> 3 & 15;
            d->i.afd_wide = b[0] >> 2 & 1;
            d->i.bar_flags = b[3] >> 4;
            d->i.bar_value1 = b[4] << 8 | b[5];
            d->i.bar_value2 = b[6] << 8 | b[7];
        }
        else if (did == 0x61 && sdid == 0x01) on_cdp(d, b, dc);
        else if (did == 0x61 && sdid == 0x02 && dc >= 3) {
            d->i.has_cc608 = 1;
            if (b[0] & 0x80) cc608_pair(&d->cc, b[1], b[2]);   /* Bit 7 = Halbbild 1 */
        }
        else if (did == 0x43 && sdid == 0x02) on_op47(d, b, dc);
    }
    if (marker && d->tt.dirty && ++d->tt.idle >= 3) ttx_commit(&d->tt);
}

void st_anc_get(const st_anc_decoder *d, st_anc_info *o)
{
    *o = d->i;
    grid_text(&d->cc.shown.c[0][0], CC_ROWS, CC_COLS, o->cc_text, sizeof o->cc_text);
    grid_text(&d->tt.shown[0][0], TTX_ROWS, TTX_COLS, o->teletext_text, sizeof o->teletext_text);
    o->teletext_page = d->tt.page > 0 ? d->tt.page : 0;
}

const char *st_anc_name(int did, int sdid)
{
    switch (did << 8 | sdid) {
    case 0x6060: return "Timecode (ATC, ST 12-2)";
    case 0x6061: return "Timecode für hohe Bildraten (ST 12-3)";
    case 0x6101: return "Untertitel (CEA-708)";
    case 0x6102: return "Untertitel (CEA-608)";
    case 0x4105: return "AFD/Bar Data";
    case 0x4101: return "Video Payload ID (ST 352)";
    case 0x4107: return "Werbeauslösung (SCTE 104)";
    case 0x4302: return "Teletext-Untertitel (OP-47)";
    case 0x4303: return "Teletext (OP-47, Multipacket)";
    case 0x4501: return "Audio-Metadaten (ST 2020)";
    default: break;
    }
    if (did == 0x45) return "Audio-Metadaten (ST 2020)";
    return NULL;
}

const char *st_afd_name(int code, int wide)
{
    switch (code) {
    case 2: return "Breitbild 16:9, oben";
    case 3: return "14:9, oben";
    case 4: return "breiter als 16:9, mittig";
    case 8: return "volles Bild";
    case 9: return wide ? "4:3 mittig (Balken links und rechts)" : "volles Bild 4:3";
    case 10: return wide ? "volles Bild 16:9" : "16:9 mittig (Balken oben und unten)";
    case 11: return "14:9 mittig";
    case 13: return "4:3, geschützt auf 14:9";
    case 14: return "16:9, geschützt auf 14:9";
    case 15: return "16:9, geschützt auf 4:3";
    case 0: return "nicht definiert";
    default: return "reserviert";
    }
}

/* ------------------------------------------------------------------ */
/* Erzeugen                                                           */

void st_anc_make_timecode(st_anc_packet *p, int h, int m, int s, int f, int drop, int dbb1)
{
    memset(p, 0, sizeof *p);
    p->did = 0x60; p->sdid = 0x60; p->line = 9; p->dc = 16;
    int n[16] = { f % 10, 0, f / 10 | drop << 2, 0, s % 10, 0, s / 10, 0, m % 10, 0, m / 10, 0, h % 10, 0, h / 10, 0 };
    for (int k = 0; k < 16; k++) p->udw[k] = (uint8_t)(n[k] << 4 | (k < 8 ? (dbb1 >> k & 1) << 3 : 0));
}

void st_anc_make_afd(st_anc_packet *p, int code, int wide)
{
    memset(p, 0, sizeof *p);
    p->did = 0x41; p->sdid = 0x05; p->line = 11; p->dc = 8;
    p->udw[0] = (uint8_t)(code << 3 | wide << 2);
}

void st_anc_make_cdp(st_anc_packet *p, uint16_t seq, uint8_t c1, uint8_t c2)
{
    memset(p, 0, sizeof *p);
    p->did = 0x61; p->sdid = 0x01; p->line = 9;
    uint8_t *b = p->udw;
    int o = 0;
    b[o++] = 0x96; b[o++] = 0x69; b[o++] = 0;
    b[o++] = 3 << 4 | 0x0f;                        /* 25 B/s */
    b[o++] = 0x43;
    b[o++] = (uint8_t)(seq >> 8); b[o++] = (uint8_t)seq;
    b[o++] = 0x72; b[o++] = 0xe0 | 24;
    b[o++] = 0xfc; b[o++] = c1; b[o++] = c2;
    b[o++] = 0xf9; b[o++] = 0x80; b[o++] = 0x80;
    for (int k = 2; k < 24; k++) { b[o++] = 0xfa; b[o++] = 0; b[o++] = 0; }
    b[o++] = 0x74; b[o++] = (uint8_t)(seq >> 8); b[o++] = (uint8_t)seq;
    b[2] = (uint8_t)(o + 1);
    unsigned sum = 0;
    for (int k = 0; k < o; k++) sum += b[k];
    b[o++] = (uint8_t)(256 - (sum & 255));
    p->dc = o;
}

static void put10(uint8_t *p, size_t *bit, unsigned v)
{
    for (int i = 9; i >= 0; i--, (*bit)++) if (v >> i & 1) p[*bit / 8] |= (uint8_t)(0x80 >> (*bit % 8));
}

static unsigned parity10(unsigned v)
{
    unsigned odd = (unsigned)__builtin_parity(v & 0xff);
    return (v & 0xff) | odd << 8 | (odd ^ 1) << 9;
}

size_t st_anc_write(uint8_t *out, size_t cap, uint16_t esn, int field, const st_anc_packet *p, int n)
{
    if (cap < 8) return 0;
    size_t o = 8;
    int cnt = 0;
    for (int k = 0; k < n; k++) {
        size_t bytes = (32 + (size_t)(p[k].dc + 4) * 10 + 31) / 32 * 4;
        if (o + bytes > cap) break;
        uint8_t *q = out + o;
        memset(q, 0, bytes);
        q[0] = (uint8_t)(p[k].line >> 4 & 0x7f); q[1] = (uint8_t)(p[k].line << 4);
        size_t bit = 32;
        unsigned v[3] = { parity10((unsigned)p[k].did), parity10((unsigned)p[k].sdid), parity10((unsigned)p[k].dc) }, sum = 0;
        for (int i = 0; i < 3; i++) { put10(q, &bit, v[i]); sum += v[i] & 0x1ff; }
        for (int i = 0; i < p[k].dc; i++) { unsigned w = parity10(p[k].udw[i]); put10(q, &bit, w); sum += w & 0x1ff; }
        sum &= 0x1ff;
        put10(q, &bit, sum | ((sum >> 8 & 1) ^ 1) << 9);
        o += bytes;
        cnt++;
    }
    size_t len = o - 8;
    out[0] = (uint8_t)(esn >> 8); out[1] = (uint8_t)esn;
    out[2] = (uint8_t)(len >> 8); out[3] = (uint8_t)len;
    out[4] = (uint8_t)cnt;
    out[5] = (uint8_t)(field << 6); out[6] = out[7] = 0;
    return o;
}

static uint8_t odd_parity(uint8_t c) { return (uint8_t)((c & 0x7f) | (__builtin_parity(c & 0x7fu) ? 0 : 0x80)); }

void st_cc608_popon(const char *text, int n, uint8_t *b1, uint8_t *b2)
{
    /* RCL, ENM, PAC Zeile 15, Text, EDM, EOC – Steuerzeichen doppelt */
    static const uint8_t head[6][2] = { { 0x14, 0x20 }, { 0x14, 0x20 }, { 0x14, 0x2e }, { 0x14, 0x2e }, { 0x14, 0x70 }, { 0x14, 0x70 } };
    static const uint8_t tail[4][2] = { { 0x14, 0x2c }, { 0x14, 0x2c }, { 0x14, 0x2f }, { 0x14, 0x2f } };
    int len = (int)strlen(text);
    if (len > CC_COLS) len = CC_COLS;
    int pairs = (len + 1) / 2;
    uint8_t a = 0, b = 0;
    if (n < 6) { a = head[n][0]; b = head[n][1]; }
    else if (n < 6 + pairs) {
        int i = (n - 6) * 2;
        a = (uint8_t)text[i];
        b = i + 1 < len ? (uint8_t)text[i + 1] : 0;
    } else if (n < 10 + pairs) { a = tail[n - 6 - pairs][0]; b = tail[n - 6 - pairs][1]; }
    *b1 = odd_parity(a);
    *b2 = odd_parity(b);
}
