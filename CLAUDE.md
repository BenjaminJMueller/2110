# 2110 Studio – Hinweise für Claude

Native macOS-App, die ST 2110 empfängt, sendet und analysiert. Entstanden für die Lehre an der
Hochschule Ansbach (Prof. Dr. Benjamin Müller). MIT-Lizenz, öffentlich auf GitHub
(BenjaminJMueller/2110), Webseite über GitHub Pages aus `site/`.

Stand, Vorgeschichte und Arbeitsweise mit dem Nutzer: `.claude/UEBERGABE.md` (bei Übernahme
in einer neuen Sitzung zuerst lesen und bei größeren Änderungen aktuell halten).

## Sprache und Ton

- Mit dem Nutzer auf Deutsch sprechen.
- Texte in App, Doku und Webseite: knapp, sachlich, fachlich korrekt. Kein Werbe- oder KI-Ton,
  keine Mittelpunkte als Trenner, keine Füllsätze. In der App lieber Info-Buttons als lange Texte.
- Alles Sichtbare gibt es auf Deutsch und Englisch. Die App folgt der Systemsprache:
  deutsche Texte im Code, Übersetzung in `App/Localization/en.json` (Schlüssel sortiert,
  Einrückung 1 Leerzeichen), Aufruf über `tr()`.
- Doku zweisprachig: `docs/*.md` (deutsch) und `docs/en/*.md`, README.de.md und README.md.

## Aufbau

- `core/` – C-Kern (SDP, Empfang, Senden, PTP, Analyse) auf GStreamer 1.28.8. Tests laufen
  unter Linux: `cd core && make test` sowie `tests/run_analyzer_tests.sh` und
  `tests/run_sender_tests.sh`. Die 1080p25-Loopback-Tests können in kleinen Containern wegen
  Last scheitern; im Zweifel mit main vergleichen.
- `App/` – SwiftUI-App (Liquid Glass, Swift Charts, Metal), Paket `ST2110Kit` mit Unit-Tests.
  Bundle-ID `io.github.benjaminjmueller.viewer2110` und Programmdatei `ST2110Viewer` bleiben
  trotz neuem Namen unverändert (sonst brechen Updates und Einstellungen).
- `scripts/` – Build (`build-app.sh`), DMG, Lizenzprüfung (`audit-bundle.py`), Appcast,
  Beispielmitschnitt für Bildschirmfotos (`make-demo-capture.py`).
- `packaging/` – Info.plist, Lizenztexte, Patches, Versionshinweise
  (`release-notes/<Version>.de.html` und `.en.html`).
- macOS-Build gibt es nur in der CI (`.github/workflows/macos.yml`): Linux-Kerntests,
  macOS-Build, Selbsttest, Lizenzprüfung, Bildschirmfotos (`--render-screenshots`).

## Git und Veröffentlichung

- Auf dem vorgegebenen Arbeitszweig entwickeln, nie direkt auf main.
- Ablauf: Commit, Push, CI grün, Pull Request, Zusammenführen nur nach Freigabe durch den Nutzer,
  danach Arbeitszweig auf `origin/main` zurücksetzen.
- Release: Version in `VERSION` erhöhen, Versionshinweise anlegen, dann den Workflow per
  `workflow_dispatch` mit `release: true` auf dem Arbeitszweig starten. Erst veröffentlichen,
  dann nach main zusammenführen (README und Webseite verlinken
  `releases/latest/download/2110-Studio.dmg`).
- Updates laufen über Sparkle 2. Der private Schlüssel existiert nur als GitHub-Secret
  `SPARKLE_PRIVATE_KEY`; nie ausgeben, nie in Dateien schreiben.
- Das Repository muss öffentlich bleiben, sonst blockiert das Actions-Kontingent die Builds.

## Lizenzen

- Keine Herstellerdateien (SDKs, Firmware, Logos, Beispieldateien) ohne geklärtes
  Weiterverteilungsrecht übernehmen. Das gilt auch für den Inhalt der fertigen DMG.
- Neue Drittanbieter-Bestandteile in `THIRD_PARTY_NOTICES.md` und in der Lizenzprüfung
  (`scripts/audit-bundle.py`) eintragen; LGPL-Quellen bereitstellen (`docs/LGPL-Quellen.md`).

## Öffentliche Doku und Webseite

- Keine Platzhalter wie „bitte ergänzen“, keine internen Gerätenamen, keine MAC-Adressen,
  Grandmaster-IDs oder Seriennummern, keine internen „Erkenntnisse“ oder „Noch offen“-Listen.
- Webseite zeigt nur Bildschirmfotos im dunklen Erscheinungsbild. Sie stammen aus dem
  CI-Artefakt `2110-Studio-screenshots` (deutsch im Hauptordner, englisch unter `en/`) und
  zeigen keine Fehler; die Analyse-Bilder nutzen den idealen Beispielmitschnitt.
- Getestet mit Blackmagic 2110 IP Converter 3x3G (Converters 12.4.2), 1080p25, Switch MikroTik
  CRS305-1G-4S+, MacBook Pro 16″ M4 Pro 24 GB. Der 3x3G braucht zwingend eine 10-Gbit/s-Verbindung.
