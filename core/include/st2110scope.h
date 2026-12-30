/*
 * st2110scope – Messbilder aus YCbCr 4:2:2: Waveform, RGB-Parade, Vektorskop
 * und Histogramm. Rechnet im 10-Bit-Raum des Signals, also vor jeder
 * Umrechnung für die Anzeige.
 */
#ifndef ST2110SCOPE_H
#define ST2110SCOPE_H

#include <stddef.h>
#include <stdint.h>

#include "st2110core.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    ST_SCOPE_WAVEFORM = 0,
    ST_SCOPE_PARADE = 1,
    ST_SCOPE_VECTOR = 2,
    ST_SCOPE_HISTOGRAM = 3
} st_scope_kind;

/* Zeichnet das Messbild als BGRA (deckend) in out, Größe ow×oh.
 * Senkrechte Achse von Waveform und Parade sowie waagrechte Achse des
 * Histogramms: 10-Bit-Werte 0..1023 (bei RGB: 64 = 0 %, 940 = 100 %).
 * Vektorskop: waagrecht Cb, senkrecht Cr, je 0..1023, Mitte 512.
 * Rückgabe 0 bei Erfolg. */
int st_scope_render(st_scope_kind kind, const st_video_frame *f, uint8_t *out, int ow, int oh);

/* Sollpunkte der 75-%-Farbbalken im Vektorskop als Cb/Cr (10 Bit) in der
 * Reihenfolge R, Mg, B, Cy, G, Yl. */
void st_scope_targets(int bt601, float cbcr[12]);

/* Kennwerte des Bildes: kleinster und größter Y-Wert (10 Bit) sowie Anteil der
 * Bildpunkte in Prozent, die außerhalb 0..100 % RGB liegen. */
void st_scope_levels(const st_video_frame *f, int *y_min, int *y_max, double *gamut_percent);

#ifdef __cplusplus
}
#endif
#endif
