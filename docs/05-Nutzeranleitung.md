# 2110 Studio – Kurzanleitung

[English](en/user-guide.md)

Für alle, die Bild und Ton von Blackmagic-ST-2110-Geräten am Mac sehen und hören möchten. Programmierkenntnisse sind nicht nötig.

## Installieren (einmalig)

1. `2110-Studio-….dmg` doppelklicken.
2. **2110 Studio** auf **Programme** ziehen.
3. Die App aus „Programme“ öffnen. Meldet macOS, die App könne nicht überprüft werden, unter **Systemeinstellungen › Datenschutz & Sicherheit** auf **„Dennoch öffnen“** klicken. Das ist nur beim ersten Mal nötig.
4. Fragt macOS nach dem **lokalen Netzwerk**, bitte erlauben. Ohne diese Erlaubnis findet die App keine Geräte und empfängt nichts.

## Bild sehen und Ton hören

1. Den Mac über einen 10-GbE-Adapter (zum Beispiel für Thunderbolt) per Netzwerkkabel mit dem ST-2110-Switch verbinden oder direkt mit der Buchse „10G Ethernet“ am 2110 IP Converter 3x3G.
2. Die App öffnen.
3. Links unter **„Im Netzwerk“** erscheinen die Blackmagic-Eingänge, zum Beispiel „Studio Converter – SDI 1“. Einen davon anklicken.
4. Bild und Ton laufen jetzt. Unten in der Leiste zeigt ein grünes Häkchen „Empfang, mit PTP synchronisiert“ oder „Empfang, zeitlich abgestimmt“.

| Bedienelement | Funktion | Tastatur |
|---|---|---|
| Start/Stopp | Wiedergabe | Leertaste, ⌘↩ |
| Kopfhörer-Menü | Kanalpaar (1+2, 3+4 …), Einzelkanal oder frei wählbares Paar | ⌘[ / ⌘] |
| Lautsprecher-Symbol, Regler | Stumm, Lautstärke | M, ⌘↑ / ⌘↓ |
| HiFi-Symbol | Audioausgabegerät (Standard: Systemausgang) | |
| Wellen-Symbol | Videoskope unter dem Bild: Waveform, RGB-Parade, Vektorskop, Histogramm | |
| Sprechblasen-Symbol | Untertitel im Bild, sobald der Strom welche enthält | |
| Pfeile oder Doppelklick aufs Bild | Vollbild (Esc beendet); die Symbolleiste erscheint am oberen Rand | ⌃⌘F |
| Zweiter Bildschirm (Symbolleiste) | Bild randlos auf Monitor oder Beamer, Bedienung bleibt im Hauptfenster | ⌘⇧B |
| Diagnose (Symbolleiste) | Formate, Paketverluste, Synchronisation, PTP, Aufzeichnen | ⌘I |
| Modus | Empfangen, Senden, Analysieren | ⌘1, ⌘2, ⌘3 |
| Hilfe (Menüleiste) | Erklärung „So funktioniert ST 2110“ | |
| Einstellungen (Symbolleiste) | Darstellung, Netzwerk, Synchronisation, Audio, NMOS, Adressbereiche | ⌘, |

Die Pegelanzeige zeigt alle Kanäle in dBFS: grün bis −18 (Referenzpegel), gelb bis −9 (Höchstpegel nach EBU R 68), darüber rot. Abgehörte Kanäle sind umrandet.

## Videoskope

Das Wellen-Symbol in der Leiste blendet Messbilder unter dem Video ein. Gemessen wird im empfangenen 10-Bit-Signal, nicht im Bild auf dem Schirm. Darunter stehen der Bereich der Helligkeitswerte und der Anteil der Bildpunkte außerhalb des RGB-Bereichs. Im Vollbild und auf dem zweiten Bildschirm erscheint nur das Video.

## Timecode, Untertitel und AFD

Gehört zur Quelle ein Strom nach ST 2110-40, empfängt die App ihn mit. Der Timecode steht bei genügend Fensterbreite in der Leiste, alle Zusatzdaten unter **Diagnose › Zusatzdaten**: Untertitel (CEA-608, Teletext nach OP-47), Bildformat (AFD) und die enthaltenen Datenarten. Bei NMOS-Quellen geschieht das von selbst; bei SDP-Dateien die Zusatzdaten-SDP mit ins Fenster ziehen oder im Fenster „Neue Quelle“ unter „Zusatzdaten“ eintragen.

## Ausgabe auf einem zweiten Bildschirm

Monitor oder Beamer anschließen und in *Systemeinstellungen › Displays* „Erweitern“ (nicht „Spiegeln“) wählen. In der Symbolleiste **Zweiter Bildschirm** den Bildschirm wählen. Dort erscheint nur das Videobild, randlos und ohne Mauszeiger, im richtigen Seitenverhältnis mit schwarzen Rändern. Start, Kanäle, Lautstärke und Diagnose bleiben im Hauptfenster. ⌘⇧B schaltet die Ausgabe ein und aus (zuletzt benutzter Bildschirm). Wird der Bildschirm getrennt, schaltet sich die Ausgabe ab.

## Senden

Oben in der Symbolleiste **Senden** wählen (⌘2). Links oder in der Karte „Quelle“ Testbild, Lippensynchron-Test, Videodatei oder Kamera wählen, Format und Ziel einstellen, **Senden starten** (⌘↩). Unter „Empfänger“ lässt sich ein Blackmagic-Ausgang direkt verbinden; ansonsten den 2110-Studio-Strom am Gerät auswählen. Unter „Fehler senden“ lassen sich Paketverlust und Tonversatz einstellen, um ihre Wirkung zu zeigen. Details: [09-Senden](09-Senden.md).

## Analysieren

**Analysieren** (⌘3) öffnet pcap- oder pcapng-Mitschnitte (z. B. aus Wireshark), auch mit ⇧⌘O oder durch Ziehen ins Fenster. Beim Empfang erstellt **Diagnose › Mitschnitt › 10 s** einen Mitschnitt und öffnet ihn sofort. Links stehen die gefundenen Ströme, rechts Kennzahlen, Befunde und ein Diagramm. **Quellen vergleichen** nimmt zwei Quellen gemeinsam auf und misst Laufzeit und Unterschiede, etwa vor und hinter einem Gerät. Details: [08-Analyse](08-Analyse.md).

## Darstellung

Hell, Dunkel oder wie das System: Einstellungen (⌘,) › Allgemein. Das Videobild bleibt unverändert.

## Wenn keine Quelle erscheint

* **„Gerät per Adresse hinzufügen …“** (Plus-Menü): IP-Adresse des 3x3G eintragen. Sie steht am Gerät im LCD-Menü unter Setup › Netzwerk.
* Oder eine **SDP-Datei** ins Fenster ziehen. Getrennte Video- und Audio-SDPs lassen sich zusammen ziehen bzw. im Fenster „Neue Quelle“ den Feldern **Video-SDP** und **Audio-SDP** zuordnen.
* Unter **Einstellungen › NMOS & Adressen** kann ein Adressbereich (z. B. `192.168.10.1-254`) durchsucht werden.

Zuletzt verwendete Quellen erscheinen beim nächsten Start unter „Zuletzt verwendet“; das × beim Überfahren mit der Maus oder die Löschtaste entfernt sie, ⌘Z holt sie zurück.

## Wenn kein Bild kommt

Die App zeigt im Bild und unter der Leiste, was sie **gemessen** hat (z. B. „Keine Daten empfangen“) und was **vermutlich** die Ursache ist (gekennzeichnet mit „vermutet“). Häufige Ursachen:

| Meldung | Was tun |
|---|---|
| Möglicherweise falsche Netzwerkschnittstelle | Einstellungen › Netzwerk › Schnittstelle wählen, die im Netz der Blackmagic-Geräte liegt |
| WLAN ausgewählt | Kabelverbindung (10 GbE) verwenden |
| Sender ist am Gerät deaktiviert | Unter dem Bild auf **Einschalten …** klicken. Blackmagic-Converter liefern ihre Sender teils ausgeschaltet aus; das Display zeigt dann „N/C“. |
| Display des 3x3G zeigt „N/C“ | Der 3x3G braucht eine **10-Gbit/s-Verbindung**. Mit 1 oder 2,5 Gbit/s sendet er nicht. Am Switch ein 10GBASE-T-Modul verwenden; danach den Sender unter dem Bild einschalten. |
| Verbindung zu langsam für diesen Strom | Kleineres Format am Quellgerät (1080p25 statt 1080p50/60) oder schnellere Verbindung. Auch Switch-Ports prüfen: Ein 1-Gbit-SFP-Modul bremst auf 1 Gbit/s. |
| Keine Daten empfangen | Am Switch IGMP-Snooping mit Querier prüfen; Sender aktiv? Lokales Netzwerk erlaubt? |
| Zeilensprung (1080i) | Wird empfangen und für die Anzeige in Vollbilder umgerechnet. Zeigt das Bild trotzdem Fehler, Kamera oder Mischer auf **1080p25** oder **1080p50** umstellen |
| RGB 4:4:4 nicht unterstützt | Quellgerät auf YUV 4:2:2 umstellen |
| Ohne PTP wiedergegeben | Bild und Ton bleiben lippensynchron; nur die Ausrichtung am Studiotakt fehlt |

Für Rückmeldungen: **Diagnose › Bericht kopieren** und den Text an die Betreuung schicken.

## Demo-Modus

**„Testbild und Testton“** (Seitenleiste unter „Ausprobieren“) zeigt Farbbalken und einen Ton-Tick pro Sekunde, gleichzeitig mit einem weißen Blitz. Oben links steht „Demo ohne Netzwerk“. So lassen sich Bildschirm, Ton und Bedienung ohne Netzwerk prüfen.

## Für die Lehre: Vorschau vs. synchron

Unter Einstellungen › Synchronisation lässt sich „Einfache Vorschau“ wählen. Dann wird jeder Strom bei Ankunft ausgegeben. Mit einem Blitz/Piep-Testsignal zeigt die Diagnose, dass Bild und Ton dann **nicht** lippensynchron sind; im Modus „Automatisch“ sind sie es.
