# Übergabe 2110 Studio (Stand 30.12.2026)

Diese Datei ergänzt `CLAUDE.md` (Regeln) um den Stand des Projekts, die Vorgeschichte und
die Arbeitsweise mit dem Nutzer. Wer das Projekt in einer neuen Claude-Sitzung übernimmt,
liest zuerst `CLAUDE.md`, dann diese Datei.

## Nutzer und Zusammenarbeit

- Prof. Dr. Benjamin Müller, Hochschule Ansbach. Die App ist für die Lehre entstanden.
- Antworten auf Deutsch, kurz und direkt. Er schreibt knapp, oft per Sprachdiktat
  (Tippfehler sinngemäß lesen, nicht nachfragen).
- Er möchte, dass Claude eigenständig arbeitet: Verbesserungen selbst umsetzen, testen,
  über die CI bauen lassen. Leitsatz von ihm: „eigenständig, aber nichts zerschießen“.
- Rückfragen nur, wenn eine Entscheidung wirklich bei ihm liegt (Name, Veröffentlichung
  persönlicher Angaben, Zusammenführen nach main).
- Zusammenführen nach main: erst nach seinem Ja. Bisher hat er das jeweils pro Vorhaben
  freigegeben („du kannst es zusammenführen“).
- Er testet selbst am echten Gerät und schickt Bildschirmfotos. Diese genau lesen; er
  korrigiert falsche Annahmen (z. B. Switch-Ports) und erwartet, dass man sie übernimmt.
- Vorlieben aus dem Verlauf, die weiter gelten:
  - Wenig Text in der App, Erklärungen hinter Info-Buttons, kein „KI-Ton“.
  - Prozentwerte für Paketverlust überall mit 2 Nachkommastellen.
  - Einstellungen: nur Info-Buttons, keine erklärenden Sätze davor.
  - Onboarding: Seite „Alles bereit“ mit Haken bleibt, ohne Testbild-Option.
  - Webseite: nur dunkle Bildschirmfotos, ohne Fehleranzeigen.
  - Öffentliche Doku ohne Platzhalter, interne Namen, MAC-Adressen, Grandmaster-IDs,
    „Erkenntnisse“- oder „Noch offen“-Abschnitte.
  - Über-Fenster: „Entwickelt von Prof. Dr. Benjamin Müller für die Lehre an der
    Hochschule Ansbach.“

## Stand

- Aktuelle Version: **1.3.0** (Release v1.3.0 auf GitHub, mit Sparkle-Appcast).
  `main` = Stand dieses Releases plus Workflow-Korrektur für die Webseite (PR #8).
- Keine offenen Pull Requests, keine offenen Aufträge des Nutzers.
- Name bis 1.2.8 „2110 Viewer“, seit 1.3.0 „2110 Studio“. Bundle-ID
  `io.github.benjaminjmueller.viewer2110` und Programmdatei `ST2110Viewer` bleiben (Updates,
  Einstellungen). Das Release enthält zusätzlich `2110-Viewer.dmg` für alte Links.
- Webseite: https://benjaminjmueller.github.io/2110/ (Workflow `pages.yml`, baut aus `site/`
  bei Push auf main mit Änderungen unter `site/`).
- Das Repository muss `BenjaminJMueller/2110` heißen und öffentlich bleiben. Eine
  Umbenennung bricht die Webseiten-Adresse (Pages leitet nicht um), privat blockiert das
  Actions-Kontingent die macOS-Builds.

## Was die App kann

- **Empfangen:** ST 2110-20 (4:2:2 10/8 Bit), -30 (bis 64 Kanäle), -40; SDP per Datei, Adresse
  oder NMOS IS-04-Suche (mDNS und Registry); PTP (ST 2059) mit Domain-Erkennung; Diagnose
  mit Hinweisen (u. a. „Sender am Gerät ausgeschaltet“ mit „Einschalten“ über IS-05,
  „Leitung zu langsam“); Vollbild und Ausgabe auf zweiten Bildschirm; Demo ohne Netz.
- **Senden:** Testbild, Lippensynchron-Test, Videodatei, Kamera als ST 2110-20/-30, eigener
  NMOS-Node mit IS-05, PTP-Grandmaster wird übernommen, Warnung bei zu langsamer Leitung.
- **Analysieren:** pcap/pcapng (auch live), ST 2110-21 (Cinst, VRX, Narrow/Wide), Verluste,
  RTP-Latenz, Audio TS-DF, PTP- und IGMP-Bericht, angelehnt an EBU LIST.
- Updates über Sparkle 2, zweisprachig (folgt der Systemsprache).

## Technik in Kürze

- `core/` C-Kern auf GStreamer 1.28.8 (eingebettet, LGPL), gemeinsame PTP-Uhr mit
  Referenzzählung (`st_ptp_acquire`/`st_ptp_release`), Analysator `st_analyze.c`.
- `gst-ptp-helper` (Rust, MPL-2.0) wird aus den Quellen gebaut, mit Patch
  `packaging/patches/gst-ptp-helper-priority.patch` (läuft ohne Root weiter).
- App in SwiftUI (Liquid Glass), Swift Charts, Metal. Texte über `tr()` und
  `App/Localization/en.json`.
- macOS-Build nur in GitHub Actions (`macos.yml`, Runner `macos-26`). Schritte: Linux-Kerntests,
  Unit-Tests, App bauen (ad hoc signiert), Selbsttest, Lizenzprüfung von App und DMG,
  Bildschirmfotos (`--render-screenshots`, Bericht `bericht.txt` im Artefakt).
- Release: `VERSION` erhöhen, `packaging/release-notes/<V>.de.html` und `.en.html` anlegen,
  pushen, dann Workflow „Build und Tests“ per `workflow_dispatch` mit `release: true` auf dem
  Arbeitszweig starten. Erst wenn das Release online ist, nach main zusammenführen.
- Sparkle: privater Schlüssel nur als Secret `SPARKLE_PRIVATE_KEY` im Repository; öffentlicher
  Schlüssel in `packaging/sparkle-public-key.txt`. Die CI prüft, dass beide zusammenpassen.
- Bildschirmfotos der Webseite: aus dem Artefakt `2110-Studio-screenshots` (dunkel, DE im
  Hauptordner, EN unter `en/`) nach `site/screenshots/` kopieren. Das Willkommensbild
  (`erklaerung-1-dunkel.png`) wird auf den Assistenten zugeschnitten und mittig auf eine
  transparente Fläche 1440×677 gesetzt (CSS-Klasse `sheet`). Die Sendeseite wird vor dem
  Start fotografiert, weil der virtuelle CI-Mac Pakete zu ungenau taktet.

## Hardwaretest (Nov. 2026, erfolgreich)

- Blackmagic 2110 IP Converter 3x3G, Firmware Converters 12.4.2, Format 1080p25.
- Switch MikroTik CRS305-1G-4S+ (10G-SFP+-Ports), MacBook Pro 16″ (M4 Pro, 24 GB, macOS 26.2),
  Netz 192.168.88.x, PTP-Domain am Gerät 123 bzw. 127.
- Erkenntnisse, die in Doku und App eingeflossen sind:
  - Der 3x3G braucht zwingend 10 Gbit/s. Bei 1G/2.5G zeigt er „N/C“ und sendet nicht.
  - Seine Sender sind ab Werk aus (`master_enable` false); die App bietet „Einschalten“.
  - 720p25 lehnt er ab („SDP format refused“).
- Bericht: `docs/10-Testbericht.md` und `docs/en/test-report.md`.

## Fallstricke

- Die 1080p25-Loopback-Tests in `core/tests` scheitern in kleinen Cloud-Containern wegen
  Last (main scheitert dort genauso). In der CI laufen sie mit kleinerer Auflösung durch.
- Nach dem Zusammenführen den Arbeitszweig auf `origin/main` zurücksetzen und pushen.
- `gh api` statt GitHub-MCP verwenden (GraphQL und `gh pr`/`gh repo` gehen in der
  Cloud-Umgebung nicht). Falls Pfade unter `/actions` gesperrt sind, kann Claude Workflows
  nicht starten und keine Logs lesen: dann den Nutzer bitten, unter GitHub › Actions ›
  „Build und Tests“ › „Run workflow“ (Häkchen „release“) zu starten, oder die Ergebnisse
  über die Commit-Checks (`gh api repos/BenjaminJMueller/2110/commits/<sha>/check-runs`) lesen.
- Artefakte der CI liegen auf `productionresultssaN.blob.core.windows.net`; diese Hosts
  müssen in der Cloud-Umgebung erlaubt sein (siehe unten).
- Keine Herstellerdateien von Blackmagic (SDK, Logos, Beispieldateien) ins Repository oder
  ins DMG übernehmen.

## Cloud-Umgebung für Claude Code

Netzwerk „eingeschränkt“, Paketquellen erlaubt, zusätzlich diese Hosts:

```
www.blackmagicdesign.com
documents.blackmagicdesign.com
gstreamer.freedesktop.org
gitlab.freedesktop.org
specs.amwa.tv
productionresultssa1.blob.core.windows.net
productionresultssa2.blob.core.windows.net
productionresultssa7.blob.core.windows.net
productionresultssa8.blob.core.windows.net
productionresultssa12.blob.core.windows.net
productionresultssa14.blob.core.windows.net
productionresultssa31.blob.core.windows.net
productionresultssa32.blob.core.windows.net
```

Setup-Skript (geprüft, richtet die Linux-Kerntests ein):

```bash
apt-get update -qq
apt-get install -y -qq libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev \
  gstreamer1.0-plugins-base gstreamer1.0-plugins-good gstreamer1.0-plugins-bad \
  gstreamer1.0-tools tcpdump
if [ -d 2110 ]; then make -s -C 2110/core; fi
```

## Mögliche nächste Schritte (nicht beauftragt, nur Ideen aus dem Verlauf)

- iPad-Version: diskutiert. Hürde ist Multicast auf iPadOS (Berechtigung
  `com.apple.developer.networking.multicast` nötig, von Apple auf Antrag).
- Notarisierung (Skript `scripts/notarize.sh` vorhanden, braucht Apple-Developer-Konto).
