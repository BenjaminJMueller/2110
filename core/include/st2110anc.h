/*
 * st2110anc – Zusatzdaten nach SMPTE ST 2110-40 (RFC 8331).
 *
 * Wertet Timecode (ATC, ST 12-2), AFD/Bar Data (ST 2016-3), Untertitel
 * (CEA-608 aus CEA-708-CDP oder ST 334-1, Teletext nach OP-47) aus und zählt
 * alle übrigen Pakete nach DID/SDID.
 */
#ifndef ST2110ANC_H
#define ST2110ANC_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define ST_ANC_MAX_ITEMS 24
#define ST_ANC_TEXT 640

typedef struct {
    int did, sdid;
    int line;                 /* Zeile laut Kopf, 0x7FF/0x7FE = ohne feste Zeile */
    uint64_t count;
    uint64_t checksum_errors;
} st_anc_item;

typedef struct {
    uint64_t packets;         /* ANC-Pakete gesamt */
    uint64_t malformed;       /* RTP-Pakete, deren Aufbau nicht passt */
    uint64_t checksum_errors;

    int has_timecode;         /* Bit 0 = LTC, Bit 1 = VITC (Halbbild 1), Bit 2 = VITC (Halbbild 2) */
    char ltc[16];             /* "HH:MM:SS:FF", Drop Frame mit ";" vor den Bildern */
    char vitc[16];
    uint64_t timecode_jumps;  /* nicht fortlaufende Werte */

    int has_afd;
    int afd_code;             /* 0..15 */
    int afd_wide;             /* 1 = kodiertes Bild 16:9, 0 = 4:3 */
    int bar_flags;            /* Bit 3 oben, 2 unten, 1 links, 0 rechts */
    int bar_value1, bar_value2;

    int has_cc608, has_cc708, has_teletext;
    char cc_text[ST_ANC_TEXT];       /* CEA-608, Kanal CC1, Zeilen mit \n */
    char teletext_text[ST_ANC_TEXT];
    int teletext_page;               /* z. B. 0x150 = Seite 150 */

    int n_items;
    st_anc_item items[ST_ANC_MAX_ITEMS];
} st_anc_info;

typedef struct st_anc_decoder st_anc_decoder;

st_anc_decoder *st_anc_decoder_new(void);
void st_anc_decoder_free(st_anc_decoder *d);
/* RTP-Nutzlast (ohne RTP-Kopf). marker = letztes Paket des (Halb-)Bildes. */
void st_anc_decode(st_anc_decoder *d, const uint8_t *payload, size_t len, int marker);
void st_anc_get(const st_anc_decoder *d, st_anc_info *out);

/* Bezeichnung zu DID/SDID (deutsch) oder NULL. */
const char *st_anc_name(int did, int sdid);
/* Bedeutung eines AFD-Codes (deutsch). */
const char *st_afd_name(int code, int wide);

/* --- Erzeugen (Demo, Testsender, Tests) --------------------------- */

typedef struct {
    int did, sdid, line;
    int dc;
    uint8_t udw[255];
} st_anc_packet;

void st_anc_make_timecode(st_anc_packet *p, int h, int m, int s, int f, int drop, int dbb1);
void st_anc_make_afd(st_anc_packet *p, int code, int wide);
/* CEA-708-CDP für 25 B/s mit einem CEA-608-Zeichenpaar (Halbbild 1). */
void st_anc_make_cdp(st_anc_packet *p, uint16_t seq, uint8_t cc1, uint8_t cc2);
/* Schreibt die RFC-8331-Nutzlast. field: 0 = progressiv, 2/3 = Halbbild 1/2. */
size_t st_anc_write(uint8_t *out, size_t cap, uint16_t esn, int field, const st_anc_packet *p, int n);

/* Zeichenfolge als CEA-608-Pop-on-Untertitel: liefert das Zeichenpaar für
 * Bild n des Zyklus (Paare ohne Inhalt sind 0x80 0x80). */
void st_cc608_popon(const char *text, int n, uint8_t *b1, uint8_t *b2);

#ifdef __cplusplus
}
#endif
#endif
