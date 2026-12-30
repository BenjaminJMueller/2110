import AppKit
import ST2110Kit
import SwiftUI

enum SettingsTab: String {
    case general, network, sync, audio, nmos, about
    static let key = "settings.tab"
}

/// Einstellungen: alle technischen Parameter gebündelt. Öffnet mit dem zuletzt benutzten Bereich.
struct AdvancedSettingsView: View {
    @AppStorage(SettingsTab.key) private var tab = SettingsTab.general

    var body: some View {
        TabView(selection: $tab) {
            GeneralTab().tabItem { Label("Allgemein", systemImage: "gearshape") }.tag(SettingsTab.general)
            NetworkTab().tabItem { Label("Netzwerk", systemImage: "network") }.tag(SettingsTab.network)
            SyncTab().tabItem { Label("Synchronisation", systemImage: "clock.arrow.2.circlepath") }.tag(SettingsTab.sync)
            AudioTab().tabItem { Label("Audio", systemImage: "speaker.wave.2") }.tag(SettingsTab.audio)
            NMOSTab().tabItem { Label("NMOS & Adressen", systemImage: "point.3.connected.trianglepath.dotted") }.tag(SettingsTab.nmos)
            AboutTab().tabItem { Label("Info", systemImage: "info.circle") }.tag(SettingsTab.about)
        }
        .frame(width: 600, height: 480)
        .buttonBorderShape(.capsule)
        .toggleStyle(.switch)
    }
}

private struct GeneralTab: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var model = model
        @Bindable var updates = model.updates
        Form {
            Picker(selection: $model.settings.appearance) {
                Text("Wie System").tag(0)
                Text("Hell").tag(1)
                Text("Dunkel").tag(2)
            } label: {
                InfoLabel("Darstellung", info: "Das Videobild selbst bleibt in jeder Darstellung unverändert.")
            }
            .pickerStyle(.segmented)
            if model.updates.available {
                Toggle("Updates automatisch suchen", isOn: $updates.automaticChecks)
                Button("Nach Updates suchen …") { model.updates.checkNow() }
            }
            Button("Einführung erneut anzeigen") {
                // Die Einführung liegt am Hauptfenster; es muss dafür nach vorn
                model.explainerPage = 0
                model.showOnboarding = true
                openWindow(id: "main")
            }
        }
        .formStyle(.grouped)
    }
}

private struct NetworkTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Picker(selection: $model.settings.interfaceName) {
                Text("Automatisch").tag("")
                ForEach(model.interfaces.interfaces, id: \.name) { i in
                    Text(tr(i.menuTitle)).tag(i.name)
                }
            } label: {
                InfoLabel("Schnittstelle", info: "„Automatisch“ wählt die Schnittstelle im Netz des Senders, sonst die schnellste kabelgebundene. Gilt ab dem nächsten Start einer Quelle.")
            }
            Toggle(isOn: $model.settings.useSourceFilter) {
                InfoLabel("Quellfilter (SSM)", info: "Source-Specific Multicast: empfängt nur Pakete der Sender-IP, wenn die SDP eine nennt.")
            }
            Picker(selection: $model.settings.socketBufferMB) {
                Text("Automatisch").tag(0)
                Text("4 MB").tag(4)
                Text("8 MB").tag(8)
                Text("32 MB").tag(32)
            } label: {
                InfoLabel("Empfangspuffer", info: "„Automatisch“ nutzt so viel, wie macOS erlaubt.")
            }
            Button("Schnittstellen neu einlesen") { model.interfaces.refresh() }
        }
        .formStyle(.grouped)
    }
}

private struct SyncTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Picker(selection: $model.settings.sync) {
                ForEach(AppSettings.SyncChoice.allCases) { Text(tr($0.title)).tag($0) }
            } label: {
                InfoLabel("Wiedergabe", info: "Automatisch: Der Mac lauscht als passiver PTP-Follower (nur Slave, wird nie Master) und richtet Bild und Ton an der PTP-Zeit aus. Ohne Grandmaster werden Bild und Ton über ihre RTP-Zeitstempel zueinander ausgerichtet. „Einfache Vorschau“ gibt jeden Strom bei Ankunft wieder und ist nicht lippensynchron.")
            }
            .pickerStyle(.radioGroup)
            Picker(selection: Binding(get: { model.settings.ptpDomain < 0 ? -1 : 1 },
                                      set: { model.settings.ptpDomain = $0 < 0 ? -1 : max(0, model.settings.ptpDomain < 0 ? 127 : model.settings.ptpDomain) })) {
                Text("Automatisch").tag(-1)
                Text("Fest").tag(1)
            } label: {
                InfoLabel("PTP-Domain", info: "Automatisch: beim Empfang aus der SDP der Quelle, beim Senden aus den Geräten im Netz, sonst 127. Blackmagic-Geräte nutzen oft 127, ab Werk teils andere Werte (z. B. 123).")
            }
            .pickerStyle(.segmented)
            if model.settings.ptpDomain >= 0 {
                Stepper(value: $model.settings.ptpDomain, in: 0...127) {
                    Text(tr("Domain \(model.settings.ptpDomain)")).monospacedDigit()
                }
            }
            Stepper(tr("Wartezeit auf PTP: \(model.settings.ptpTimeoutSeconds) s"), value: $model.settings.ptpTimeoutSeconds, in: 1...20)
            HStack {
                Text(tr("Puffer: \(model.settings.latencyMs) ms"))
                Slider(value: Binding(get: { Double(model.settings.latencyMs) }, set: { model.settings.latencyMs = Int($0) }), in: 40...1000, step: 10)
            }
            Toggle(isOn: $model.settings.autoLatency) {
                InfoLabel("Puffer automatisch erhöhen", info: "Erhöht den Puffer, wenn Daten verspätet ankommen.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct AudioTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Picker("Ausgabegerät", selection: $model.settings.audioDeviceUID) {
                Text("Systemausgang").tag("")
                ForEach(model.audioDevices.devices) { Text(tr($0.name)).tag($0.uid) }
            }
            HStack {
                InfoLabel(tr("Tonversatz: \(model.settings.audioDelayMs) ms"), info: "Gleicht z. B. die Verzögerung eines Bildschirms aus. Ersetzt keine korrekte Synchronisation; die Lippensynchron-Messung in der Diagnose erfolgt ohne diesen Versatz.")
                Slider(value: Binding(get: { Double(model.settings.audioDelayMs) }, set: {
                    model.settings.audioDelayMs = Int($0)
                    model.player.setAudioDelay(Int($0))
                }), in: 0...500, step: 5)
            }
            Button("Zurücksetzen") {
                model.settings.audioDelayMs = 0
                model.player.setAudioDelay(0)
            }
            .disabled(model.settings.audioDelayMs == 0)
        }
        .formStyle(.grouped)
    }
}

private struct NMOSTab: View {
    @Environment(AppModel.self) private var model
    @State private var scanResult: String?
    @State private var newNode = ""

    var body: some View {
        @Bindable var model = model
        Form {
            Section("Erkennung") {
                Toggle(isOn: $model.settings.mdnsDiscovery) {
                    InfoLabel("Automatisch suchen", info: "Findet NMOS-Geräte per mDNS/DNS-SD im lokalen Netz, Peer-to-Peer und ohne Registry.")
                }
                TextField(text: $model.settings.registryURL, prompt: Text("Optional")) {
                    InfoLabel("Registry", info: "Adresse einer NMOS-Registry, z. B. 192.168.10.5 oder eine vollständige URL.")
                }
            }
            Section("Geräteadressen") {
                ForEach(model.settings.manualNodes, id: \.self) { n in
                    HStack {
                        Text(tr(n))
                        Spacer()
                        Button("Entfernen") { model.settings.manualNodes.removeAll { $0 == n } }.controlSize(.small)
                    }
                }
                HStack {
                    TextField("Adresse hinzufügen", text: $newNode, prompt: Text(verbatim: "192.168.10.21"))
                    Button("Hinzufügen") {
                        let t = newNode.trimmingCharacters(in: .whitespaces)
                        if !t.isEmpty, !model.settings.manualNodes.contains(t) { model.settings.manualNodes.append(t) }
                        newNode = ""
                    }
                }
            }
            Section("Adressbereich durchsuchen") {
                TextField(text: $model.settings.scanRanges, prompt: Text(tr("192.168.10.1-254"))) {
                    InfoLabel("Bereiche", info: "Einzelne Bereiche oder Netze, durch Komma getrennt, z. B. 192.168.10.1-254, 10.0.0.0/24")
                }
                TextField("Ports", text: $model.settings.scanPorts)
                HStack {
                    Button("Jetzt durchsuchen") {
                        Task { scanResult = await model.discovery.scan(ranges: model.settings.scanRanges, ports: model.settings.scanPorts) }
                    }
                    .disabled(model.discovery.isScanning || model.settings.scanRanges.isEmpty)
                    if model.discovery.isScanning { ProgressView(value: model.discovery.scanProgress).frame(width: 160) }
                    if let scanResult { Text(tr(scanResult)).font(.caption) }
                }
            }
            Section("Multicast") {
                TextField(text: $model.settings.multicastRange) {
                    InfoLabel("Erlaubter Bereich", info: "Wird bei manueller Eingabe und beim Setzen von Zieladressen über IS-05 geprüft.")
                }
                Toggle(isOn: $model.settings.allowSenderControl) {
                    InfoLabel("Sender per IS-05 steuern", info: "Erlaubt, Sender zu aktivieren und ihre Zieladresse zu setzen. Das wirkt auf das Gerät und damit auf alle Empfänger.")
                }
            }
            Section("Status") {
                Text(tr("mDNS: \(model.discovery.browserState)")).font(.caption)
                ForEach(model.discovery.endpoints, id: \.base) { e in
                    Text(tr("\(e.origin.rawValue): \(e.base.absoluteString)\(model.discovery.errors[e.base].map { " – \($0)" } ?? "")"))
                        .font(.caption)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct AboutTab: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Form {
            LabeledContent("App-Version", value: model.appVersion)
            LabeledContent("GStreamer", value: GStreamerEnvironment.version + (GStreamerEnvironment.bundled ? " (in der App enthalten)" : " (Entwicklungsumgebung)"))
            if !GStreamerEnvironment.missingPlugins.isEmpty {
                LabeledContent("Fehlende Komponenten", value: GStreamerEnvironment.missingPlugins)
            }
            LabeledContent("macOS", value: ProcessInfo.processInfo.operatingSystemVersionString)
            Section("Lizenzen") {
                LicenseLink(name: "2110 Studio", license: "MIT", url: "https://github.com/BenjaminJMueller/2110/blob/main/LICENSE")
                LicenseLink(name: "GStreamer 1.28", license: "LGPL-2.1", url: "https://gstreamer.freedesktop.org/documentation/frequently-asked-questions/licensing.html")
                LicenseLink(name: "GLib", license: "LGPL-2.1", url: "https://gitlab.gnome.org/GNOME/glib/-/blob/main/COPYING")
                LicenseLink(name: "ORC", license: "BSD", url: "https://gitlab.freedesktop.org/gstreamer/orc/-/blob/main/COPYING")
                LicenseLink(name: "libffi", license: "MIT", url: "https://github.com/libffi/libffi/blob/master/LICENSE")
                LicenseLink(name: "PCRE2", license: "BSD", url: "https://github.com/PCRE2Project/pcre2/blob/master/LICENCE.md")
                LicenseLink(name: "zlib", license: "zlib", url: "https://zlib.net/zlib_license.html")
                LicenseLink(name: "Sparkle (Updates)", license: "MIT", url: "https://github.com/sparkle-project/Sparkle/blob/2.x/LICENSE")
                LicenseLink(name: "GNU LGPL 2.1 (Volltext)", license: "", url: "https://www.gnu.org/licenses/old-licenses/lgpl-2.1.html")
                LicenseLink(name: "Drittanbieter-Hinweise", license: "", url: "https://github.com/BenjaminJMueller/2110/blob/main/THIRD_PARTY_NOTICES.md")
                LicenseLink(name: "Quellcode der Bibliotheken", license: "", url: "https://github.com/BenjaminJMueller/2110/releases/latest")
                Button("Lizenztexte in der App zeigen") {
                    let dir = Bundle.main.resourceURL?.appendingPathComponent("Licenses")
                    if let dir, FileManager.default.fileExists(atPath: dir.path) { NSWorkspace.shared.open(dir) }
                }
            }
            Button("Über 2110 Studio") { openWindow(id: "about") }
        }
        .formStyle(.grouped)
    }
}

/// Zeile mit Name, Lizenz und Link.
private struct LicenseLink: View {
    let name: String
    let license: String
    let url: String

    var body: some View {
        HStack {
            Text(tr(name))
            Spacer()
            if !license.isEmpty { Text(license).foregroundStyle(.secondary) }
            if let u = URL(string: url) {
                Link(destination: u) { Image(systemName: "arrow.up.right.square") }
                    .help(url)
            }
        }
    }
}

/// Beschriftung mit Info-Knopf; die Erklärung steht nur im Popover.
struct InfoLabel: View {
    let title: String
    let info: String
    init(_ title: String, info: String) { self.title = title; self.info = info }
    var body: some View {
        HStack(spacing: 4) {
            Text(tr(title))
            InfoButton(text: info)
        }
    }
}

/// Kurzer Hinweis mit Info-Knopf für die ausführliche Erklärung.
struct InfoRow: View {
    let short: String
    let info: String
    init(_ short: String, info: String) { self.short = short; self.info = info }
    var body: some View {
        HStack(spacing: 4) {
            Text(tr(short)).font(.caption).foregroundStyle(.secondary)
            InfoButton(text: info)
        }
    }
}
