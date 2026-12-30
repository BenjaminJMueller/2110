/*
 * st2110analyze – Analyse von Paketmitschnitten (pcap, pcapng) mit
 * ST-2110-Verkehr. Angelehnt an den Funktionsumfang von EBU LIST, aber
 * eigenständig implementiert (kein übernommener Code).
 *
 * Ergebnisse als JSON (für App und Kommandozeile) sowie Vorschaubilder.
 */
#ifndef ST2110ANALYZE_H
#define ST2110ANALYZE_H

#include <stddef.h>
#include <stdint.h>

#include "st2110core.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct st_analysis st_analysis;

/* Fortschritt 0..1; Rückgabe != 0 bricht ab. */
typedef int (*st_progress_fn)(void *user, double fraction);

/* sdp_texts: optionale SDPs (z. B. vom Gerät), um Ströme eindeutig
 * zuzuordnen; NULL-terminiertes Feld oder NULL. */
st_analysis *st_analyze_file(const char *path, const char *const *sdp_texts,
                             st_progress_fn progress, void *user,
                             char *err, size_t err_len);
/* Vollständiger Bericht als JSON (gehört der Analyse). */
const char *st_analysis_json(st_analysis *a);
/* Vorschaubild eines Videostroms (Index wie im JSON) als BGRA, Größe tw×th.
 * Rückgabe 0 bei Erfolg. */
int st_analysis_thumbnail(st_analysis *a, int stream_index, uint8_t *bgra, int tw, int th);
void st_analysis_free(st_analysis *a);

/* ------------------------------------------------------------------ */
/* Mehrere Ströme gleichzeitig mitschneiden                           */

#define ST_CAPTURE_MAX 8

/* Schneidet mehrere Ströme gemeinsam in eine pcapng-Datei mit (blockiert für
 * die angegebene Dauer). Rückgabe 0 bei Erfolg; bei Fehler wird die Datei entfernt. */
int st_capture_streams(const st_sdp_media *media, int count, const char *iface_name, const char *iface_addr,
                       int use_source_filter, double seconds, const char *path,
                       st_progress_fn progress, void *user, char *err, size_t err_len);

/* ------------------------------------------------------------------ */
/* Zwei Ströme vergleichen                                            */

typedef struct {
    const char *path;
    const char *source;       /* „Adresse:Port“ wie im JSON der Analyse; NULL = beliebig */
    const char *destination;
    int width, height;        /* Video */
    int pgroup;               /* Byte je pgroup: 5 (10 Bit) oder 4 (8 Bit) */
    int interlaced;
    int channels;             /* Audio */
    int bytes_per_sample;
} st_compare_stream;

/* Laufzeit von A nach B und Unterschiede im Inhalt, beide Video (audio = 0)
 * oder beide Audio (audio = 1). Ergebnis als JSON, mit st_string_free freigeben;
 * NULL bei Fehler. */
char *st_compare_streams(const st_compare_stream *a, const st_compare_stream *b, int audio,
                         st_progress_fn progress, void *user, char *err, size_t err_len);
void st_string_free(char *s);

#ifdef __cplusplus
}
#endif
#endif
