/*
 * Mitschnitt als pcapng: Schreibfunktionen für Empfänger und Mehrfachmitschnitt.
 */
#include "st2110analyze.h"
#include "st2110core.h"
#include "st_internal.h"

#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <poll.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

static void w32(uint8_t *p, uint32_t v) { memcpy(p, &v, 4); }   /* Host-Bytefolge (pcapng erlaubt beide) */
static void w16(uint8_t *p, uint16_t v) { memcpy(p, &v, 2); }

void st_pcapng_header(FILE *f)
{
    static const char comment[] = "2110 Studio Software-Mitschnitt: Zeitstempel bei Ankunft im Programm (nicht am Netzwerkanschluss); "
                                  "Ethernet-/IP-Köpfe rekonstruiert. Für ST-2110-21-Bewertungen Hardware-Mitschnitt verwenden.";
    uint8_t b[512];
    size_t clen = sizeof comment - 1, cpad = (clen + 3) & ~(size_t)3;
    uint32_t shb_len = (uint32_t)(28 + 4 + cpad + 4);
    w32(b, 0x0A0D0D0A); w32(b + 4, shb_len); w32(b + 8, 0x1A2B3C4D);
    w16(b + 12, 1); w16(b + 14, 0);
    uint64_t sl = (uint64_t)-1; memcpy(b + 16, &sl, 8);
    w16(b + 24, 1); w16(b + 26, (uint16_t)clen);
    memset(b + 28, 0, cpad); memcpy(b + 28, comment, clen);
    size_t o = 28 + cpad;
    w32(b + o, 0); o += 4;           /* opt_endofopt */
    w32(b + o, shb_len); o += 4;
    fwrite(b, 1, o, f);
    /* IDB: Ethernet, Nanosekunden */
    uint8_t i[32];
    w32(i, 1); w32(i + 4, 32); w16(i + 8, 1); w16(i + 10, 0); w32(i + 12, 65535);
    w16(i + 16, 9); w16(i + 18, 1); i[20] = 9; i[21] = i[22] = i[23] = 0;
    w32(i + 24, 0); w32(i + 28, 32);
    fwrite(i, 1, 32, f);
}

/* Ein RTP-Paket mit rekonstruierten Ethernet-, IP- und UDP-Köpfen. Rückgabe: Bytes in der Datei. */
size_t st_pcapng_packet(FILE *f, const st_sdp_media *m, const uint8_t *rtp, size_t n, uint64_t ts_ns)
{
    uint8_t h[28 + 42];
    size_t caplen = 42 + n;
    uint32_t blen = (uint32_t)(28 + ((caplen + 3) & ~(size_t)3) + 4);
    w32(h, 6); w32(h + 4, blen); w32(h + 8, 0);
    w32(h + 12, (uint32_t)(ts_ns >> 32)); w32(h + 16, (uint32_t)ts_ns);
    w32(h + 20, (uint32_t)caplen); w32(h + 24, (uint32_t)caplen);
    uint8_t *e = h + 28;
    struct in_addr dst = { 0 }, src = { 0 };
    inet_pton(AF_INET, m->dest_addr, &dst);
    if (m->source_addr[0]) inet_pton(AF_INET, m->source_addr, &src);
    else if (m->origin_addr[0]) inet_pton(AF_INET, m->origin_addr, &src);
    uint32_t d = ntohl(dst.s_addr);
    uint8_t mac[6] = { 0x01, 0x00, 0x5e, (uint8_t)((d >> 16) & 0x7f), (uint8_t)(d >> 8), (uint8_t)d };
    if (!IN_MULTICAST(d)) memset(mac, 0, 6);
    memcpy(e, mac, 6);
    uint8_t smac[6] = { 0x02, 0x45, 0x53, 0x53, 0x4e, 0x5a };
    memcpy(e + 6, smac, 6);
    e[12] = 0x08; e[13] = 0x00;
    uint8_t *ip = e + 14;
    uint16_t tot = (uint16_t)(20 + 8 + n);
    ip[0] = 0x45; ip[1] = 0; ip[2] = (uint8_t)(tot >> 8); ip[3] = (uint8_t)tot;
    ip[4] = ip[5] = 0; ip[6] = 0x40; ip[7] = 0; ip[8] = 64; ip[9] = 17; ip[10] = ip[11] = 0;
    memcpy(ip + 12, &src.s_addr, 4); memcpy(ip + 16, &dst.s_addr, 4);
    uint32_t sum = 0;
    for (int k = 0; k < 20; k += 2) sum += (uint32_t)(ip[k] << 8 | ip[k + 1]);
    while (sum >> 16) sum = (sum & 0xffff) + (sum >> 16);
    ip[10] = (uint8_t)(~sum >> 8); ip[11] = (uint8_t)~sum;
    uint8_t *udp = ip + 20;
    uint16_t ul = (uint16_t)(8 + n), port = (uint16_t)m->port;
    udp[0] = (uint8_t)(port >> 8); udp[1] = (uint8_t)port; udp[2] = (uint8_t)(port >> 8); udp[3] = (uint8_t)port;
    udp[4] = (uint8_t)(ul >> 8); udp[5] = (uint8_t)ul; udp[6] = udp[7] = 0;
    fwrite(h, 1, sizeof h, f);
    fwrite(rtp, 1, n, f);
    static const uint8_t zero[4] = { 0 };
    fwrite(zero, 1, ((caplen + 3) & ~(size_t)3) - caplen, f);
    uint8_t tail[4];
    w32(tail, blen);
    fwrite(tail, 1, 4, f);
    return blen;
}

/* ------------------------------------------------------------------ */
/* Mehrere Ströme gleichzeitig                                        */

typedef struct {
    const st_sdp_media *m;
    int fd;
    FILE *f;
    pthread_mutex_t *lock;
    volatile int *stop;
    uint64_t packets;
    pthread_t th;
    int ok;
} cap_stream;

static uint64_t wall_ns(void)
{
    struct timespec t;
    clock_gettime(CLOCK_REALTIME, &t);
    return (uint64_t)t.tv_sec * 1000000000ULL + (uint64_t)t.tv_nsec;
}

static void *cap_thread(void *arg)
{
    cap_stream *s = arg;
    uint8_t buf[9216], ctl[256];
    while (!*s->stop) {
        struct pollfd pf = { .fd = s->fd, .events = POLLIN };
        if (poll(&pf, 1, 100) <= 0) continue;
        struct iovec iov = { buf, sizeof buf };
        struct msghdr mh;
        memset(&mh, 0, sizeof mh);
        mh.msg_iov = &iov; mh.msg_iovlen = 1;
        mh.msg_control = ctl; mh.msg_controllen = sizeof ctl;
        ssize_t n = recvmsg(s->fd, &mh, MSG_DONTWAIT);
        if (n <= 0) continue;
        /* Zeitstempel des Kernels: unabhängig davon, wann der Thread an die Reihe kommt */
        uint64_t ts = 0;
        for (struct cmsghdr *c = CMSG_FIRSTHDR(&mh); c; c = CMSG_NXTHDR(&mh, c))
            if (c->cmsg_level == SOL_SOCKET && c->cmsg_type == SCM_TIMESTAMP) {
                struct timeval tv;
                memcpy(&tv, CMSG_DATA(c), sizeof tv);
                ts = (uint64_t)tv.tv_sec * 1000000000ULL + (uint64_t)tv.tv_usec * 1000ULL;
            }
        if (!ts) ts = wall_ns();
        pthread_mutex_lock(s->lock);
        st_pcapng_packet(s->f, s->m, buf, (size_t)n, ts);
        pthread_mutex_unlock(s->lock);
        s->packets++;
    }
    return NULL;
}

int st_capture_streams(const st_sdp_media *media, int count, const char *iface_name, const char *iface_addr,
                       int use_source_filter, double seconds, const char *path,
                       st_progress_fn progress, void *user, char *err, size_t el)
{
    if (count < 1 || count > ST_CAPTURE_MAX) { snprintf(err, el, "Ungültige Anzahl Ströme."); return -1; }
    FILE *f = fopen(path, "wb");
    if (!f) { snprintf(err, el, "Datei kann nicht geschrieben werden: %s", path); return -1; }
    size_t bl = 16 * 1024 * 1024;
    char *fb = malloc(bl);
    if (fb) setvbuf(f, fb, _IOFBF, bl);
    st_pcapng_header(f);
    pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    volatile int stop = 0;
    cap_stream s[ST_CAPTURE_MAX];
    memset(s, 0, sizeof s);
    int rc = 0;
    for (int i = 0; i < count; i++) s[i].fd = -1;
    for (int i = 0; i < count && rc == 0; i++) {
        s[i].m = &media[i];
        s[i].f = f;
        s[i].lock = &lock;
        s[i].stop = &stop;
        int got = 0;
        s[i].fd = st_socket_open(media[i].dest_addr, media[i].port, use_source_filter ? media[i].source_addr : NULL,
                                 iface_name, iface_addr, 0, &got, err, el);
        if (s[i].fd < 0) { rc = -1; break; }
        int one = 1;
        setsockopt(s[i].fd, SOL_SOCKET, SO_TIMESTAMP, &one, sizeof one);
    }
    for (int i = 0; i < count && rc == 0; i++) {
        s[i].ok = pthread_create(&s[i].th, NULL, cap_thread, &s[i]) == 0;
        if (!s[i].ok) { rc = -1; snprintf(err, el, "Mitschnitt konnte nicht gestartet werden."); }
    }
    uint64_t t0 = wall_ns();
    while (rc == 0) {
        double el_s = (double)(wall_ns() - t0) / 1e9;
        if (el_s >= seconds) break;
        if (progress && progress(user, el_s / seconds)) { rc = -1; snprintf(err, el, "Abgebrochen."); break; }
        struct timespec ts = { 0, 50000000 };
        nanosleep(&ts, NULL);
    }
    stop = 1;
    for (int i = 0; i < count; i++) {
        if (s[i].ok) pthread_join(s[i].th, NULL);
        if (s[i].fd >= 0) st_socket_close(s[i].fd);
    }
    if (rc == 0 && (fflush(f) != 0 || ferror(f))) { rc = -1; snprintf(err, el, "Schreiben fehlgeschlagen: %s", strerror(errno)); }
    fclose(f);
    free(fb);
    if (rc == 0)
        for (int i = 0; i < count; i++)
            if (!s[i].packets) {
                rc = -1;
                snprintf(err, el, "Von %s:%d kamen keine Pakete an.", media[i].dest_addr, media[i].port);
                break;
            }
    if (rc != 0) remove(path);
    return rc;
}
