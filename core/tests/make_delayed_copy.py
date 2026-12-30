#!/usr/bin/env python3
"""Baut aus einem pcapng-Mitschnitt (2110 Studio) eine pcap-Datei mit zwei Fassungen jedes
Stroms: Original und Kopie an anderer Adresse, um eine feste Zeit verzögert.

Aufruf: make_delayed_copy.py EIN AUS VERZOEGERUNG_MS [--change]
Zieladresse der Kopie: letztes Oktett + 100. --change erhöht Y um 20 Stufen (nur 10 Bit)."""
import struct, sys

src, dst, delay = sys.argv[1], sys.argv[2], int(float(sys.argv[3]) * 1e6)
change = "--change" in sys.argv
d = open(src, "rb").read()
pos, pk = 0, []
while pos + 12 <= len(d):
    t, n = struct.unpack_from("<II", d, pos)
    if t == 6:
        hi, lo, cap = struct.unpack_from("<III", d, pos + 12)
        pk.append((hi << 32 | lo, d[pos + 28:pos + 28 + cap]))
    pos += n

def copy(p):
    b = bytearray(p)
    b[33] += 100
    ts = (struct.unpack_from(">I", b, 46)[0] + (delay * 90000 // 10**9 if b[43] & 0x7f == 96 else delay * 48000 // 10**9)) & 0xffffffff
    struct.pack_into(">I", b, 46, ts)
    if change and b[43] & 0x7f == 96:
        for i in range(62, len(b) - 4, 5):
            v = int.from_bytes(b[i:i + 5], "big")
            y0, y1 = min(1019, (v >> 20 & 1023) + 20), min(1019, (v & 1023) + 20)
            b[i:i + 5] = (v & ~(1023 << 20 | 1023) | y0 << 20 | y1).to_bytes(5, "big")
    return bytes(b)

all_ = sorted([(t, 0, p) for t, p in pk] + [(t + delay, 1, copy(p)) for t, p in pk], key=lambda x: x[:2])
with open(dst, "wb") as f:
    f.write(struct.pack("<IHHiIII", 0xa1b23c4d, 2, 4, 0, 0, 65535, 1))
    for t, _, p in all_:
        f.write(struct.pack("<IIII", t // 10**9, t % 10**9, len(p), len(p)) + p)
