#!/usr/bin/env bash
# Analysator-Tests mit Mitschnitten aus dem eigenen Sender (Software-Mitschnitt
# des Empfängers sowie – falls verfügbar und mit Rechten – tcpdump).
set -u
cd "$(dirname "$0")/.."
B=./build
OUT=${OUT:-$(mktemp -d)}
pass=0; fail=0
q() { python3 -I -c "import json,sys; d=json.load(open(sys.argv[1])); S={s['kind']:s for s in d['streams']}; print(eval(sys.argv[2], {}, {'d':d,'S':S}))" "$1" "$2"; }
ok() { if [ "$(q "$2" "$3")" = True ]; then echo "  OK    $1"; pass=$((pass+1)); else echo "  FEHLER $1 ($3)"; fail=$((fail+1)); fi; }

echo "== Software-Mitschnitt des Empfängers (pcapng)"
$B/st2110-send --size 960x540 --fps 25 --channels 8 --iface-addr 127.0.0.1 --sdp-dir "$OUT" --duration 10 > /dev/null 2>&1 &
SP=$!
sleep 2
$B/st2110-probe --sdp "$OUT/send-video.sdp" --audio-sdp "$OUT/send-audio.sdp" --iface-addr 127.0.0.1 --duration 5 --record "$OUT/rec.pcapng" > /dev/null 2>&1
kill $SP 2>/dev/null; wait $SP 2>/dev/null
$B/st2110-analyze "$OUT/rec.pcapng" --thumb 0 "$OUT/thumb.ppm" > "$OUT/a1.json" 2>/dev/null
ok "pcapng gelesen, als Software-Mitschnitt erkannt" "$OUT/a1.json" "d['capture']['format']=='pcapng' and d['capture']['software_capture']"
ok "Video ohne SDP erkannt: 960x540p25, 10 Bit" "$OUT/a1.json" "S['video']['video']['width']==960 and S['video']['video']['height']==540 and abs(S['video']['video']['fps']-25)<0.01 and S['video']['video']['pgroup_bytes']==5"
ok "Audio erkannt: 8 Kanäle, 1 ms" "$OUT/a1.json" "S['audio']['audio']['channels']==8 and abs(S['audio']['audio']['ptime_ms']-1)<0.01"
ok "keine Verluste" "$OUT/a1.json" "S['video']['lost']==0 and S['audio']['lost']==0"
ok "Bildverteilung über die aktive Zeit (≈ 38 ms bei 25p)" "$OUT/a1.json" "30 < S['video']['video']['frame_duration_ms']['avg'] < 40"
ok "Vorschaubild vorhanden" "$OUT/a1.json" "S['video']['video']['thumbnail']"

if command -v tcpdump >/dev/null && [ "$(id -u)" = 0 ]; then
  echo "== tcpdump-Mitschnitt mit Paketverlust (netsim) und SDP"
  timeout 9 tcpdump -i any -s 1600 -w "$OUT/cap.pcap" -B 65536 udp > /dev/null 2>&1 &
  sleep 1
  $B/st2110-testsender --width 640 --height 360 --fps 25 --channels 2 --loss 0.002 --mtu 1200 --sdp-dir "$OUT" --duration 6 > /dev/null 2>&1
  sleep 3
  $B/st2110-analyze "$OUT/cap.pcap" --sdp "$OUT/video.sdp" --sdp "$OUT/audio.sdp" > "$OUT/a2.json" 2>/dev/null
  ok "Hinweis auf fehlenden PTP" "$OUT/a2.json" "any('PTP' in f['text'] for f in d['capture']['findings'])"
  ok "pcap gelesen, SDP zugeordnet" "$OUT/a2.json" "d['capture']['format']=='pcap' and S['video']['sdp_matched']"
  ok "Verluste erkannt" "$OUT/a2.json" "S['video']['lost'] > 0"
  ok "Burst-Sender als nicht Narrow bewertet" "$OUT/a2.json" "S['video']['video']['st2110_21_class'] != 'N'"
fi
echo "== Zeilensprung und Zusatzdaten"
$B/st2110-send --size 640x360 --fps 25 --interlaced --channels 2 --iface-addr 127.0.0.1 --sdp-dir "$OUT" --duration 9 > /dev/null 2>&1 &
S1=$!
$B/st2110-ancsend --iface-addr 127.0.0.1 --sdp "$OUT/anc.sdp" --start 23:59:58 --text "Hallo" --duration 9 &
S2=$!
sleep 1.5
$B/st2110-probe --sdp "$OUT/send-video.sdp" --sdp "$OUT/send-audio.sdp" --data-sdp "$OUT/anc.sdp" --iface-addr 127.0.0.1 --duration 5 --record "$OUT/il.pcapng" --json > "$OUT/il.txt" 2>&1
kill $S1 $S2 2>/dev/null; wait $S1 $S2 2>/dev/null
grep '^{' "$OUT/il.txt" | tail -1 > "$OUT/il.json"
p() { if [ "$(python3 -I -c "import json,sys; print(eval(sys.argv[2], {}, json.load(open(sys.argv[1]))))" "$2" "$3")" = True ]; then echo "  OK    $1"; pass=$((pass+1)); else echo "  FEHLER $1 ($3)"; cat "$2"; fail=$((fail+1)); fi; }
p "Empfang 1080i: Halbbilder verwoben, 25 Vollbilder/s" "$OUT/il.json" "interlaced==1 and v_width==640 and v_height==360 and abs(v_fps-25)<0.1 and v_rendered > 100"
p "Empfang ST 2110-40: Timecode über Mitternacht, AFD, Untertitel" "$OUT/il.json" "timecode.startswith('00:00:0') and tc_jumps==0 and afd==10 and caption=='Hallo' and anc_errors==0"
$B/st2110-analyze "$OUT/il.pcapng" > "$OUT/a3.json" 2>/dev/null
ok "Analyse: 640x360i, 50 Halbbilder/s" "$OUT/a3.json" "S['video']['video']['interlaced'] and S['video']['video']['height']==360 and abs(S['video']['video']['fps']-50)<0.1"
ok "Analyse: Timecode und Untertitel" "$OUT/a3.json" "S['anc']['anc']['timecode'].startswith('00:00:0') and S['anc']['anc']['captions']=='Hallo'"

echo "== Stromvergleich (Kopie um 62,5 ms verzögert)"
$B/st2110-send --size 640x360 --fps 25 --channels 2 --sync-pattern --iface-addr 127.0.0.1 --sdp-dir "$OUT" --duration 9 > /dev/null 2>&1 &
S1=$!
sleep 1.5
$B/st2110-probe --sdp "$OUT/send-video.sdp" --sdp "$OUT/send-audio.sdp" --iface-addr 127.0.0.1 --duration 5 --record "$OUT/cmp.pcapng" > /dev/null 2>&1
kill $S1 2>/dev/null; wait $S1 2>/dev/null
for k in video audio; do sed 's/239\.20\.0\.\([12]\)/239.20.0.10\1/' "$OUT/send-$k.sdp" > "$OUT/copy-$k.sdp"; done
python3 -I tests/make_delayed_copy.py "$OUT/cmp.pcapng" "$OUT/cmp1.pcap" 62.5
python3 -I tests/make_delayed_copy.py "$OUT/cmp.pcapng" "$OUT/cmp2.pcap" 160 --change
$B/st2110-compare --a "$OUT/send-video.sdp" --b "$OUT/copy-video.sdp" "$OUT/cmp1.pcap" > "$OUT/c1.json"
$B/st2110-compare --a "$OUT/send-audio.sdp" --b "$OUT/copy-audio.sdp" "$OUT/cmp1.pcap" > "$OUT/c2.json"
$B/st2110-compare --a "$OUT/send-video.sdp" --b "$OUT/copy-video.sdp" "$OUT/cmp2.pcap" > "$OUT/c3.json"
$B/st2110-compare --a "$OUT/copy-audio.sdp" --b "$OUT/send-audio.sdp" "$OUT/cmp2.pcap" > "$OUT/c4.json"
p "Video: Laufzeit 62,5 ms, alle Bilder gleich" "$OUT/c1.json" "abs(delay_avg_ms-62.5)<0.1 and identical==pairs and pairs>80 and not ambiguous and abs(rtp_delta_ms-62.5)<0.1"
p "Audio: Laufzeit 62,5 ms, alle Abtastwerte gleich" "$OUT/c2.json" "abs(delay_avg_ms-62.5)<0.1 and identical==samples and not ambiguous"
p "Video: Laufzeit 160 ms, Pegelunterschied erkannt" "$OUT/c3.json" "abs(delay_avg_ms-160)<0.1 and identical==0 and 1.5 < luma_shift_percent < 2.5"
p "Audio: umgekehrte Richtung ergibt -160 ms" "$OUT/c4.json" "abs(delay_avg_ms+160)<0.1"

echo "== Zwei Ströme gleichzeitig mitschneiden und vergleichen"
$B/st2110-send --size 640x360 --fps 25 --channels 2 --iface-addr 127.0.0.1 --sdp-dir "$OUT" --duration 7 > /dev/null 2>&1 &
S1=$!
mkdir -p "$OUT/b"
$B/st2110-send --size 640x360 --fps 25 --channels 2 --iface-addr 127.0.0.1 --video-addr 239.20.0.101 --audio-addr 239.20.0.102 --sdp-dir "$OUT/b" --duration 7 > /dev/null 2>&1 &
S2=$!
sleep 1.5
$B/st2110-compare --a "$OUT/send-video.sdp" --b "$OUT/b/send-video.sdp" --record 3 --iface-addr 127.0.0.1 "$OUT/two.pcapng" > "$OUT/c5.json"
kill $S1 $S2 2>/dev/null; wait $S1 $S2 2>/dev/null
p "Gleiches Testbild aus zwei Sendern: Laufzeit unter 5 ms, Inhalt gleich" "$OUT/c5.json" "abs(delay_avg_ms)<5 and identical > 0.9*(pairs-broken) and pairs>50"
echo "Ergebnis: $pass bestanden, $fail fehlgeschlagen"
[ $fail -eq 0 ]
