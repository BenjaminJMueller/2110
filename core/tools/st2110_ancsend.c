/*
 * st2110-ancsend – sendet Zusatzdaten nach ST 2110-40 zum Testen:
 * Timecode (Tageszeit), AFD und einen Untertitel (CEA-608 im CEA-708-CDP).
 */
#include "st2110anc.h"
#include "st2110core.h"

#include <arpa/inet.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

int main(int argc, char **argv)
{
    const char *addr = "239.20.0.3", *ifa = "127.0.0.1", *sdp = NULL, *text = "Untertitel im Test";
    int port = 5004, afd = 10, duration = 10, fps = 25, start = -1;
    for (int i = 1; i < argc; i++) {
        const char *a = argv[i], *v = i + 1 < argc ? argv[i + 1] : "";
        if (!strcmp(a, "--addr") && ++i) addr = v;
        else if (!strcmp(a, "--port") && ++i) port = atoi(v);
        else if (!strcmp(a, "--iface-addr") && ++i) ifa = v;
        else if (!strcmp(a, "--sdp") && ++i) sdp = v;
        else if (!strcmp(a, "--text") && ++i) text = v;
        else if (!strcmp(a, "--afd") && ++i) afd = atoi(v);
        else if (!strcmp(a, "--duration") && ++i) duration = atoi(v);
        else if (!strcmp(a, "--start") && ++i) { int h = 0, m = 0, s = 0; sscanf(v, "%d:%d:%d", &h, &m, &s); start = h * 3600 + m * 60 + s; }
        else {
            fprintf(stderr, "st2110-ancsend [--addr 239.20.0.3] [--port 5004] [--iface-addr IP] [--sdp DATEI]\n"
                            "               [--text TEXT] [--afd CODE] [--start HH:MM:SS] [--duration S]\n");
            return 2;
        }
    }
    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    struct in_addr ia;
    if (fd < 0 || inet_pton(AF_INET, ifa, &ia) != 1) return 1;
    setsockopt(fd, IPPROTO_IP, IP_MULTICAST_IF, &ia, sizeof ia);
    unsigned char one = 1;
    setsockopt(fd, IPPROTO_IP, IP_MULTICAST_LOOP, &one, sizeof one);
    struct sockaddr_in sa;
    memset(&sa, 0, sizeof sa);
    sa.sin_family = AF_INET;
    sa.sin_port = htons((uint16_t)port);
    if (inet_pton(AF_INET, addr, &sa.sin_addr) != 1) return 1;
    if (sdp) {
        FILE *f = fopen(sdp, "w");
        if (!f) return 1;
        fprintf(f, "v=0\r\no=- 1 1 IN IP4 %s\r\ns=Zusatzdaten\r\nt=0 0\r\nm=video %d RTP/AVP 100\r\nc=IN IP4 %s/16\r\n"
                   "a=rtpmap:100 smpte291/90000\r\na=ts-refclk:localmac=00-00-00-00-00-00\r\na=mediaclk:direct=0\r\n", ifa, port, addr);
        fclose(f);
    }
    uint32_t seq = 1000;
    for (int n = 0; n < duration * fps; n++) {
        struct timespec ts;
        clock_gettime(CLOCK_REALTIME, &ts);
        uint64_t now = (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec, T = 1000000000ULL / (uint64_t)fps;
        uint64_t next = (now / T + 1) * T;
        struct timespec sl = { 0, (long)(next - now) };
        nanosleep(&sl, NULL);
        int sec = start >= 0 ? (start + n / fps) % 86400 : (int)(next / 1000000000ULL % 86400);
        int fr = start >= 0 ? n % fps : (int)(next % 1000000000ULL / T);
        st_anc_packet p[3];
        st_anc_make_timecode(&p[0], sec / 3600, sec / 60 % 60, sec % 60, fr, 0, 0);
        st_anc_make_afd(&p[1], afd, 1);
        uint8_t c1, c2;
        st_cc608_popon(text, n % (fps * 4), &c1, &c2);
        st_anc_make_cdp(&p[2], (uint16_t)n, c1, c2);
        uint8_t b[1500];
        uint32_t rtp = (uint32_t)st_ns_to_ticks(next + 37000000000ULL, 90000);
        seq++;
        b[0] = 0x80; b[1] = 0x80 | 100; b[2] = (uint8_t)(seq >> 8); b[3] = (uint8_t)seq;
        b[4] = (uint8_t)(rtp >> 24); b[5] = (uint8_t)(rtp >> 16); b[6] = (uint8_t)(rtp >> 8); b[7] = (uint8_t)rtp;
        b[8] = 0x12; b[9] = 0x34; b[10] = 0x56; b[11] = 0x78;
        size_t l = st_anc_write(b + 12, sizeof b - 12, (uint16_t)(seq >> 16), 0, p, 3);
        sendto(fd, b, 12 + l, 0, (struct sockaddr *)&sa, sizeof sa);
    }
    close(fd);
    return 0;
}
