import SwiftUI
import ST2110Kit

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selection) {
            Section {
                if model.discovery.sources.isEmpty {
                    DiscoveryEmptyRow()
                } else {
                    ForEach(model.discovery.sources) { s in
                        DiscoveredRow(source: s)
                            .tag(SidebarItem.discovered(s.id))
                    }
                }
            } header: {
                HStack {
                    Text("Im Netzwerk")
                    Spacer()
                    if model.discovery.isScanning { ProgressView().controlSize(.mini) }
                }
            }

            Section("Zuletzt verwendet") {
                if model.saved.isEmpty {
                    Label("SDP-Datei hierher ziehen", systemImage: "arrow.down.doc")
                        .foregroundStyle(.secondary)
                        .help("SDP-Dateien ins Fenster ziehen oder mit ＋ hinzufügen")
                } else {
                    ForEach(model.saved) { s in
                        SavedRow(source: s) { model.delete(s.id, undo: undoManager) }
                            .tag(SidebarItem.saved(s.id))
                            .contextMenu {
                                Button("Bearbeiten …") { model.edit(s.id) }
                                Button("Duplizieren") { model.duplicate(s.id) }
                                Divider()
                                Button("Entfernen", role: .destructive) { model.delete(s.id, undo: undoManager) }
                            }
                    }
                }
            }

            Section("Ausprobieren") {
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Testbild und Testton")
                        Text("Ohne Netzwerk")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "tv")
                }
                .tag(SidebarItem.demo)
            }
        }
        .listStyle(.sidebar)
        .onDeleteCommand {
            if case .saved(let id) = model.selection { model.delete(id, undo: undoManager) }
        }
        .toolbar {
            ToolbarItem {
                Menu {
                    Button("SDP-Datei öffnen …") { model.showImporter = true }
                    Button("SDP aus Zwischenablage einfügen") { model.pasteSDP() }
                    Button("Neue Quelle (Video- und Audio-SDP) …") { model.newSource() }
                    Divider()
                    Button("NMOS-Gerät per Adresse hinzufügen …") { model.showAddNode = true }
                    Button("Manuelle Eingabe (Experte) …") { model.showManualEntry = true }
                } label: {
                    Label("Quelle hinzufügen", systemImage: "plus")
                }
                .help("Quelle hinzufügen")
            }
        }
    }
}

private struct DiscoveryEmptyRow: View {
    @Environment(AppModel.self) private var model
    /// Nach einigen Sekunden ohne Fund steht hier ein Ergebnis statt einer endlosen Suchanzeige.
    @State private var searching = true

    var body: some View {
        let state = model.discovery.browserState
        let off = state.hasPrefix("aus")
        let problem = state != "aktiv" && !off
        let nothing = model.discovery.endpoints.isEmpty
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if problem {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                } else if nothing && searching && !off {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "antenna.radiowaves.left.and.right.slash").foregroundStyle(.secondary)
                }
                Text(tr(!nothing ? "Geräte gefunden, aber keine Sender"
                        : off ? "Suche ausgeschaltet" : searching ? "Suche nach Geräten …" : "Keine Geräte gefunden"))
                    .foregroundStyle(.secondary)
                if nothing && !searching && !off && !problem {
                    InfoButton(text: "Die App sucht weiter. Prüfen: Kabel und Switch, Mac und Gerät im selben Netz, Erlaubnis für das lokale Netzwerk in den Systemeinstellungen.")
                }
            }
            if problem {
                Text(tr(state)).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Datenschutz-Einstellungen öffnen") { SystemSettings.openLocalNetwork() }
                    .buttonStyle(.link)
                    .font(.callout)
            }
            if off {
                OpenSettingsButton(title: "Suche einschalten …", tab: .nmos)
                    .buttonStyle(.link)
                    .font(.callout)
            }
            Button("Per Adresse hinzufügen …") { model.showAddNode = true }
                .buttonStyle(.link)
                .font(.callout)
        }
        .padding(.vertical, 4)
        .task(id: model.discovery.startedAt) {
            let rest = 12 - Date().timeIntervalSince(model.discovery.startedAt)
            searching = rest > 0
            if rest > 0 { try? await Task.sleep(nanoseconds: UInt64(rest * 1e9)) }
            if !Task.isCancelled { searching = false }
        }
    }
}

private struct DiscoveredRow: View {
    @Environment(AppModel.self) private var model
    let source: DiscoveredSource

    /// Blackmagic nennt Sender schlicht „Transmit0“ und das Gerät nach dem Kanal, z. B. „SDI 1“.
    /// Dann ist der Gerätename die aussagekräftigere Überschrift.
    private var genericLabel: Bool {
        source.title.range(of: #"^(transmit|transmitter|sender|tx|output|out|source)\s*\d*$"#,
                           options: [.regularExpression, .caseInsensitive]) != nil
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: source.video != nil ? "video.fill" : "waveform")
                .foregroundStyle(Color.accentColor)
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(tr(genericLabel ? source.deviceLabel : source.title))
                Text(tr([genericLabel ? source.title : source.deviceLabel, source.formatSummary,
                         source.audio.isEmpty ? nil : "\(source.audio.count) Audio"]
                        .compactMap { $0 }.joined(separator: ", ")))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if source.videoFlow?.isInterlaced == true {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .help("Zeilensprungformat wird nicht unterstützt. Am SDI-Quellgerät ein progressives Format einstellen.")
                    .accessibilityLabel("Format nicht unterstützt")
            }
        }
        .contextMenu {
            if source.audio.count > 1 || !otherAudio.isEmpty {
                Menu("Mit Audio von …") {
                    ForEach(source.audio + otherAudio, id: \.id) { a in
                        Button(tr(a.label ?? a.id)) {
                            Task { await model.playDiscovered(source, audioSenderID: a.id) }
                        }
                    }
                }
            }
            if !source.pairingCertain && source.video != nil && !source.audio.isEmpty {
                Text("Audio wurde über die Bezeichnung zugeordnet (vermutet).")
            }
        }
    }

    /// Audiosender anderer Gruppen (freie Zuordnung)
    private var otherAudio: [NMOSSender] {
        model.discovery.sources.filter { $0.id != source.id }.flatMap { $0.audio }
            .filter { a in !source.audio.contains(where: { $0.id == a.id }) }
    }
}

private struct SavedRow: View {
    let source: SavedSource
    let onDelete: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(Color.accentColor)
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(tr(source.name)).lineLimit(1)
                Text(tr(subtitle))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button(action: onDelete) {
                Image(systemName: "xmark.circle.fill")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .opacity(hovering ? 1 : 0)
            .help("Aus der Liste entfernen")
            .accessibilityLabel("Entfernen")
        }
        .onHover { hovering = $0 }
    }

    private var icon: String {
        switch source.origin {
        case .nmos: return "network"
        case .manual: return "slider.horizontal.3"
        case .sdp: return "doc.text.fill"
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let v = source.videoSDP, let m = SDPMedia.parse(v).media.first(where: { $0.kind == .video }) { parts.append(m.summary) }
        if let a = source.audioSDP, let m = SDPMedia.parse(a).media.first(where: { $0.kind == .audio }) { parts.append("\(m.channels) Kanäle") }
        if source.origin == .nmos { parts.append("NMOS") }
        return parts.joined(separator: ", ")
    }
}
