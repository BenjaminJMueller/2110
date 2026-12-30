#!/usr/bin/env python3
"""Erzeugt einen idealen ST-2110-Mitschnitt (pcap, Nanosekunden) für Bildschirmfotos
und Webseite: 1080p25 Farbbalken (ST 2110-20, 10 Bit 4:2:2, gleichmäßig verteilt wie
ein Narrow-Sender), Audio 8 Kanäle L24 1 ms (ST 2110-30) mit Sinuston, PTP-Grandmaster
(Domain 127) und IGMP-Querier. Keine Verluste, keine Bursts.

Aufruf: make-demo-capture.py <ausgabe.pcap> [Sekunden] [--compare]
--compare: bewegtes Bild, unterbrochener Ton und jeder Strom ein zweites Mal um 65 ms
verzögert von einem anderen Gerät, für den Stromvergleich.
"""
import math
import struct
import sys

COMPARE = "--compare" in sys.argv
ARGS = [a for a in sys.argv[1:] if a != "--compare"]
OUT = ARGS[0]
SECONDS = float(ARGS[1]) if len(ARGS) > 1 else 2.0

W, H, FPS = 1920, 1080, 25
TOTAL_LINES = 1125                       # 1080p: 1125 Zeilen je Bild inklusive Austastung
PIX_PER_PKT = 480                        # 4 Pakete je Zeile, je 1200 Byte Nutzlast
PKT_PER_LINE = W // PIX_PER_PKT
N = H * PKT_PER_LINE                     # Pakete je Bild
T_FRAME = 1.0 / FPS
R_ACTIVE = H / TOTAL_LINES
SPACING = T_FRAME * R_ACTIVE / N         # gleichmäßig über die aktive Bildzeit
TAI_UTC = 37                             # Sekunden
START_TAI = 1_795_000_000.0              # Ende November 2026 (TAI), auf Bildgrenze gerundet
START_TAI = math.floor(START_TAI / T_FRAME) * T_FRAME
LATENCY = 0.0006                         # erstes Paket 0,6 ms nach Bildzeit

SRC = "192.168.10.21"
QUERIER = "192.168.10.1"
V_DST, A_DST, PTP_DST = "239.10.1.1", "239.10.1.2", "224.0.1.129"
SRC2, V_DST2, A_DST2, DELAY2 = "192.168.10.22", "239.10.2.1", "239.10.2.2", 0.065
MAC_SRC = bytes([0x02, 0x21, 0x10, 0x00, 0x00, 0x01])
GM_ID = bytes([0x02, 0x21, 0x10, 0xff, 0xfe, 0x00, 0x00, 0x01])


def ip(s):
    return bytes(int(x) for x in s.split("."))


def mc_mac(addr):
    o = ip(addr)
    return bytes([0x01, 0x00, 0x5e, o[1] & 0x7f, o[2], o[3]])


def csum(b):
    if len(b) % 2:
        b += b"\0"
    s = sum(struct.unpack("!%dH" % (len(b) // 2), b))
    while s >> 16:
        s = (s & 0xFFFF) + (s >> 16)
    return (~s) & 0xFFFF


ip_id = 0


def ipv4(src, dst, proto, payload, ttl=64, options=b""):
    global ip_id
    ip_id = (ip_id + 1) & 0xFFFF
    ihl = 5 + len(options) // 4
    hdr = struct.pack("!BBHHHBBH4s4s", 0x40 | ihl, 0xB8, ihl * 4 + len(payload), ip_id, 0x4000, ttl, proto, 0,
                      ip(src), ip(dst)) + options
    hdr = hdr[:10] + struct.pack("!H", csum(hdr)) + hdr[12:]
    return hdr + payload


def udp(src, dst, sport, dport, payload, ttl=64):
    u = struct.pack("!HHHH", sport, dport, 8 + len(payload), 0) + payload
    return ipv4(src, dst, 17, u, ttl)


def eth(dst_mac, payload):
    return dst_mac + MAC_SRC + b"\x08\x00" + payload


packets = []  # (zeit_utc, frame)


def add(t, frame):
    packets.append((t, frame))


# ---- Video: Zeilen mit 75-%-Farbbalken (BT.709), unten Graustufenkeil --------------
def ycbcr(r, g, b):
    y = 0.2126 * r + 0.7152 * g + 0.0722 * b
    cb = (b - y) / 1.8556
    cr = (r - y) / 1.5748
    return (round(64 + 876 * y), round(512 + 896 * cb), round(512 + 896 * cr))


BARS = [(.75, .75, .75), (.75, .75, 0), (0, .75, .75), (0, .75, 0), (.75, 0, .75), (.75, 0, 0), (0, 0, .75)]


def row_bytes(colors_per_pixel):
    out = bytearray()
    for x in range(0, W, 2):
        y0, cb, cr = colors_per_pixel(x)
        y1, _, _ = colors_per_pixel(x + 1)
        v = (cb << 30) | (y0 << 20) | (cr << 10) | y1
        out += v.to_bytes(5, "big")
    return bytes(out)


bars_row = row_bytes(lambda x: ycbcr(*BARS[min(6, x * 7 // W)]))
ramp_row = row_bytes(lambda x: ycbcr(*(3 * [min(1.0, (x // (W // 12)) / 11)])))
black_row = row_bytes(lambda x: (64, 512, 512))


def moving_row(frame):
    x0 = frame * 40 % (W - 160)
    return row_bytes(lambda x: ycbcr(*(3 * [.75 if x0 <= x < x0 + 160 else .1])))


def line_bytes(line, moving):
    if moving and line >= H * 2 // 3 + 200:
        return moving
    if line < H * 2 // 3:
        return bars_row
    if line < H * 2 // 3 + 40:
        return black_row
    return ramp_row


V_SSRC, A_SSRC = 0x2110A001, 0x2110A002
v_seq = 0
frames = int(SECONDS * FPS)
for f in range(frames):
    f_tai = START_TAI + f * T_FRAME
    ts = int(math.floor(f_tai * 90000)) & 0xFFFFFFFF
    t0 = f_tai - TAI_UTC + LATENCY
    k = 0
    moving = moving_row(f) if COMPARE else None
    for line in range(H):
        lb = line_bytes(line, moving)
        for p in range(PKT_PER_LINE):
            off = p * PIX_PER_PKT
            data = lb[off * 5 // 2:(off + PIX_PER_PKT) * 5 // 2]
            last = (k == N - 1)
            rtp = struct.pack("!BBHII", 0x80, (0x80 if last else 0) | 96, v_seq & 0xFFFF, ts, V_SSRC)
            srd = struct.pack("!HHHH", (v_seq >> 16) & 0xFFFF, len(data), line & 0x7FFF, off & 0x7FFF)
            add(t0 + k * SPACING, eth(mc_mac(V_DST), udp(SRC, V_DST, 50000, 5004, rtp + srd + data)))
            if COMPARE:
                rtp = rtp[:8] + struct.pack("!I", V_SSRC + 16)
                add(t0 + DELAY2 + k * SPACING, eth(mc_mac(V_DST2), udp(SRC2, V_DST2, 50000, 5004, rtp + srd + data)))
            v_seq += 1
            k += 1

# ---- Audio: 8 Kanäle L24, 1 ms, 1 kHz auf Kanal 1/2, 440 Hz auf 3/4 ---------------
CH, SPP = 8, 48
a_seq = 0
for i in range(int(SECONDS * 1000)):
    a_tai = START_TAI + i / 1000.0
    ts = int(round(a_tai * 48000)) & 0xFFFFFFFF
    payload = bytearray()
    for s in range(SPP):
        n = i * SPP + s
        for c in range(CH):
            freq = 1000 if c < 2 else (440 if c < 4 else 0)
            if COMPARE and n * 7 // 48000 % 3 == n // 48000 % 2:
                freq = 0                     # Pausen, damit der Ton eine Struktur hat
            v = int(0.25 * 8388607 * math.sin(2 * math.pi * freq * n / 48000)) if freq else 0
            payload += (v & 0xFFFFFF).to_bytes(3, "big")
    rtp = struct.pack("!BBHII", 0x80, 97, a_seq & 0xFFFF, ts, A_SSRC)
    add(a_tai - TAI_UTC + 0.0004, eth(mc_mac(A_DST), udp(SRC, A_DST, 50002, 5004, rtp + bytes(payload))))
    if COMPARE:
        rtp = rtp[:8] + struct.pack("!I", A_SSRC + 16)
        add(a_tai - TAI_UTC + 0.0004 + DELAY2, eth(mc_mac(A_DST2), udp(SRC2, A_DST2, 50002, 5004, rtp + bytes(payload))))
    a_seq += 1

# ---- PTP: Announce (1/s), Sync + Follow_Up (8/s), Domain 127 -----------------------
DOMAIN = 127


def ptp_msg(mtype, length, seq, control, log_ival, body):
    hdr = struct.pack("!BBHBBHq4s8sHHBb", mtype, 2, length, DOMAIN, 0, 0x0200 if mtype == 0 else 0, 0, b"\0" * 4,
                      GM_ID, 1, seq, control, log_ival)
    return hdr + body


def ptp_ts(t):
    sec = int(t)
    return struct.pack("!HIi", sec >> 32, sec & 0xFFFFFFFF, int((t - sec) * 1e9))


n_sync = 0
for i in range(int(SECONDS * 8) + 1):
    t_tai = START_TAI + i / 8.0
    t = t_tai - TAI_UTC
    add(t, eth(mc_mac(PTP_DST), udp(SRC, PTP_DST, 319, 319, ptp_msg(0x0, 44, n_sync, 0, -3, ptp_ts(0)), ttl=1)))
    add(t + 0.00002, eth(mc_mac(PTP_DST), udp(SRC, PTP_DST, 320, 320, ptp_msg(0x8, 44, n_sync, 2, -3, ptp_ts(t_tai)), ttl=1)))
    n_sync += 1
for i in range(int(SECONDS) + 1):
    t_tai = START_TAI + i + 0.05
    body = ptp_ts(t_tai) + struct.pack("!h", TAI_UTC) + b"\0" + bytes([128, 6, 0x21]) + struct.pack("!H", 0x4E5D) \
        + bytes([128]) + GM_ID + struct.pack("!H", 0) + bytes([0x20])
    add(t_tai - TAI_UTC, eth(mc_mac(PTP_DST), udp(SRC, PTP_DST, 320, 320, ptp_msg(0xB, 64, i, 5, 0, body), ttl=1)))

# ---- IGMPv3: Abfrage des Queriers, Beitritt der Empfänger --------------------------
RA = b"\x94\x04\x00\x00"  # Router Alert
q = bytearray(struct.pack("!BBH4sBBH", 0x11, 100, 0, b"\0" * 4, 2, 125, 0))
q[2:4] = struct.pack("!H", csum(bytes(q)))
add(START_TAI - TAI_UTC + 0.3, eth(mc_mac("224.0.0.1"), ipv4(QUERIER, "224.0.0.1", 2, bytes(q), ttl=1, options=RA)))
recs = b"".join(struct.pack("!BBH4s", 4, 0, 0, ip(g)) for g in (V_DST, A_DST))
r = bytearray(struct.pack("!BBHHH", 0x22, 0, 0, 0, 2) + recs)
r[2:4] = struct.pack("!H", csum(bytes(r)))
add(START_TAI - TAI_UTC + 0.35, eth(mc_mac("224.0.0.22"), ipv4("192.168.10.50", "224.0.0.22", 2, bytes(r), ttl=1, options=RA)))

# ---- Schreiben (pcap, Nanosekunden) ------------------------------------------------
packets.sort(key=lambda p: p[0])
with open(OUT, "wb") as fh:
    fh.write(struct.pack("<IHHiIII", 0xA1B23C4D, 2, 4, 0, 0, 65535, 1))
    for t, frame in packets:
        sec = int(t)
        ns = int(round((t - sec) * 1e9))
        if ns >= 1_000_000_000:
            sec, ns = sec + 1, ns - 1_000_000_000
        fh.write(struct.pack("<IIII", sec, ns, len(frame), len(frame)))
        fh.write(frame)
print(f"{OUT}: {len(packets)} Pakete, {frames} Bilder, {SECONDS:g} s")
