/*
 * st2110-compare – vergleicht zwei Ströme gleicher Art (Laufzeit, Unterschiede).
 *
 *   st2110-compare --a vorher.sdp --b nachher.sdp mitschnitt.pcapng
 *   st2110-compare --a vorher.sdp --b nachher.sdp --record 5 --iface-addr IP ausgabe.pcapng
 */
#include "st2110analyze.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int load(const char *path, st_sdp_media *out)
{
    char buf[16384], err[256];
    FILE *f = fopen(path, "rb");
    if (!f) { fprintf(stderr, "%s nicht lesbar\n", path); return -1; }
    size_t n = fread(buf, 1, sizeof buf - 1, f);
    fclose(f);
    buf[n] = 0;
    if (st_sdp_parse(buf, out, 1, err, sizeof err) < 1) { fprintf(stderr, "%s: %s\n", path, err); return -1; }
    return 0;
}

int main(int argc, char **argv)
{
    st_sdp_media m[2];
    int have[2] = { 0, 0 };
    double record = 0;
    const char *iface = "", *addr = "", *file = NULL;
    for (int i = 1; i < argc; i++) {
        const char *a = argv[i], *v = i + 1 < argc ? argv[i + 1] : "";
        if (!strcmp(a, "--a") && ++i) { if (load(v, &m[0])) return 2; have[0] = 1; }
        else if (!strcmp(a, "--b") && ++i) { if (load(v, &m[1])) return 2; have[1] = 1; }
        else if (!strcmp(a, "--record") && ++i) record = atof(v);
        else if (!strcmp(a, "--iface") && ++i) iface = v;
        else if (!strcmp(a, "--iface-addr") && ++i) addr = v;
        else if (a[0] != '-') file = a;
        else { have[0] = 0; break; }
    }
    if (!have[0] || !have[1] || !file || m[0].kind != m[1].kind || (m[0].kind != ST_MEDIA_VIDEO && m[0].kind != ST_MEDIA_AUDIO)) {
        fprintf(stderr, "st2110-compare --a A.sdp --b B.sdp [--record SEKUNDEN --iface en7 --iface-addr IP] DATEI\n"
                        "Beide SDPs müssen dieselbe Art beschreiben (Video oder Audio).\n");
        return 2;
    }
    char err[512];
    if (record > 0 && st_capture_streams(m, 2, iface, addr, 1, record, file, NULL, NULL, err, sizeof err) != 0) {
        fprintf(stderr, "%s\n", err);
        return 1;
    }
    char dst[2][96];
    st_compare_stream s[2];
    memset(s, 0, sizeof s);
    for (int i = 0; i < 2; i++) {
        snprintf(dst[i], sizeof dst[i], "%s:%d", m[i].dest_addr, m[i].port);
        s[i].path = file;
        s[i].destination = dst[i];
        s[i].width = m[i].width; s[i].height = m[i].height;
        s[i].pgroup = m[i].depth == 8 ? 4 : 5;
        s[i].interlaced = m[i].interlaced;
        s[i].channels = m[i].channels;
        s[i].bytes_per_sample = !strcmp(m[i].encoding, "L16") ? 2 : 3;
    }
    char *js = st_compare_streams(&s[0], &s[1], m[0].kind == ST_MEDIA_AUDIO, NULL, NULL, err, sizeof err);
    if (!js) { fprintf(stderr, "%s\n", err); return 1; }
    puts(js);
    st_string_free(js);
    return 0;
}
