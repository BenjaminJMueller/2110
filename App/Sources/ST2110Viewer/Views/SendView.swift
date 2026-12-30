import AVFoundation
import ST2110Core
import ST2110Kit
import SwiftUI
import UniformTypeIdentifiers

/// Senden: Testbild, Datei oder Kamera als ST 2110-20/-30 ins Netz, als NMOS-Quelle
/// angeboten und auf Wunsch per IS-05 mit einem Empfänger verbunden.
struct SendView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmTarget: DiscoveredDestination?
    @State private var showNetwork = false

    var body: some View {
        @Bindable var s = model.sender
        @Bindable var app = model
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header(s)

                // Signalweg: Quelle → Format → Ziel
                HStack(spacing: 0) {
                    station(locked: s.isSending) {
                        Menu {
                            Button { model.chooseSendSource("bars") } label: { Label("Testbild mit 1-kHz-Ton", systemImage: "chart.bar.fill") }
                            Button { model.chooseSendSource("sync") } label: { Label("Lippensynchron-Test", systemImage: "bolt.fill") }
                            Button { model.chooseSendSource("file") } label: { Label("Videodatei …", systemImage: "film.fill") }
                            if !CaptureFeeder.cameras.isEmpty {
                                Divider()
                                ForEach(CaptureFeeder.cameras, id: \.uniqueID) { c in
                                    Button { model.chooseSendSource("cam:" + c.uniqueID) } label: { Label(tr(c.localizedName), systemImage: "video.fill") }
                                }
                            }
                        } label: { sourceCard(s) }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                    } card: { sourceCard(s) }

                    PathConnector(active: s.isSending)

                    station(locked: s.isSending) {
                        Menu {
                            Picker("Video", selection: $s.format) {
                                ForEach(SenderController.Format.allCases) { f in Text(f.rawValue).tag(f) }
                            }
                            .pickerStyle(.inline)
                            Divider()
                            Picker("Audiokanäle", selection: $s.audioChannels) {
                                Text("aus").tag(0)
                                ForEach([2, 4, 8, 16], id: \.self) { n in Text(tr("\(n) Kanäle")).tag(n) }
                            }
                            Toggle("Paketzeit 0,125 ms", isOn: ptimeBinding)
                                .disabled(s.audioChannels > 8 || s.audioChannels == 0)
                        } label: { formatCard(s) }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                    } card: { formatCard(s) }

                    PathConnector(active: s.isSending)

                    station(locked: s.isSending) {
                        Button { showNetwork = true } label: { destinationCard(s) }
                            .buttonStyle(.plain)
                            .popover(isPresented: $showNetwork, arrowEdge: .bottom) { networkForm(s).frame(width: 340).padding(16) }
                    } card: { destinationCard(s) }
                }

                if let m = s.message {
                    Label(tr(m), systemImage: "exclamationmark.triangle.fill").font(.callout)
                        .symbolRenderingMode(.multicolor)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if s.isSending {
                    HStack(spacing: 12) {
                        LiveChartTile(title: "Datenrate", unit: "Mbit/s", series: s.live.rate)
                        LiveChartTile(title: "Verspätet", unit: "Pakete/s", series: s.live.late, warnAbove: 100,
                                      info: "Pakete, die nicht zum geplanten Zeitpunkt hinausgingen. Gelegentliche Werte sind normal, dauerhaft hohe deuten auf einen ausgelasteten Mac hin.")
                        if s.audioChannels > 0 {
                            LiveChartTile(title: "Audiopuffer", unit: "ms", series: s.live.audioBuffer, tint: .green)
                        }
                    }
                    .transition(.opacity)
                }

                FaultCard(sender: s)

                card("Empfänger") {
                    HStack {
                        Label("Dieser Mac", systemImage: "laptopcomputer").font(.callout)
                        Spacer()
                        if model.player.isActive, model.player.current?.name == "Eigener 2110-Studio-Strom" {
                            Button("Empfang stoppen") { model.player.stop() }
                                .controlSize(.small)
                        } else {
                            Button("Empfangen") { model.receiveOwnStream() }
                                .controlSize(.small)
                                .disabled(!s.isSending)
                                .help("Öffnet den eigenen Strom im Modus Empfangen")
                        }
                    }
                    ForEach(model.discovery.destinations) { d in
                        Divider()
                        HStack {
                            Label(tr(d.deviceLabel + " – " + d.title), systemImage: "rectangle.connected.to.line.below").font(.callout)
                                .lineLimit(1)
                            Spacer()
                            if s.connectedDestination == d.deviceLabel + " – " + d.title {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            }
                            Button("Verbinden") { confirmTarget = d }
                                .controlSize(.small)
                                .disabled(!s.isSending)
                        }
                    }
                    if model.discovery.destinations.isEmpty {
                        HStack(spacing: 4) {
                            Text("Keine NMOS-Empfänger gefunden").font(.caption).foregroundStyle(.secondary)
                            InfoButton(text: "Ohne NMOS den Strom am Blackmagic-Gerät im LCD-Menü unter „Outputs“ oder in Converters Setup wählen, sobald 2110 Studio sendet. Alternativ die SDP-Datei weitergeben.")
                        }
                    }
                }

                if let v = s.videoSDP {
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(([v] + (s.audioSDP.map { [$0] } ?? [])).joined(separator: "\n"))
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            HStack {
                                Button("Kopieren") { s.copySDP() }.controlSize(.small)
                                Button("Als Dateien sichern …") { s.saveSDP() }.controlSize(.small)
                            }
                        }
                        .padding(.top, 8)
                    } label: { Label("SDP", systemImage: "doc.text").font(.callout) }
                    .padding(14)
                    .cardBackground()
                }
                if !s.log.isEmpty {
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(s.log.suffix(8).reversed(), id: \.self) { Text(tr($0)).font(.caption.monospacedDigit()).lineLimit(2) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 8)
                    } label: { Label("Ereignisse", systemImage: "list.bullet").font(.callout) }
                    .padding(14)
                    .cardBackground()
                }
            }
            .frame(maxWidth: 900)
            .padding(28)
            .frame(maxWidth: .infinity)
            .animation(.smooth, value: s.isSending)
        }
        .fileImporter(isPresented: $app.showMediaImporter, allowedContentTypes: [.movie, .video, .audiovisualContent]) { r in
            if case .success(let u) = r {
                _ = u.startAccessingSecurityScopedResource()
                s.source = .file(u)
            }
        }
        .confirmationDialog("Gerät mit 2110 Studio verbinden?", isPresented: Binding(get: { confirmTarget != nil }, set: { if !$0 { confirmTarget = nil } }), presenting: confirmTarget) { d in
            Button("Verbinden") { Task { await s.connect(d, client: model.discovery.client) } }
        } message: { d in
            Text(tr("„\(d.deviceLabel) – \(d.title)“ gibt danach den 2110-Studio-Strom aus. Das ändert das Routing des Geräts für alle (IS-05)."))
        }
        .onAppear {
            if s.videoAddress.isEmpty { s.suggestAddresses(range: model.settings.multicastRange, interface: chosenInterface) }
        }
    }

    /// Station im Signalweg: vor dem Start ein Menü, beim Senden nur noch Anzeige (gut lesbar statt ausgegraut).
    @ViewBuilder
    private func station<Control: View, Card: View>(locked: Bool, @ViewBuilder control: () -> Control,
                                                    @ViewBuilder card: () -> Card) -> some View {
        // Ohne Überblendung, sonst liegen beide Karten beim Start kurz übereinander
        if locked {
            card().help("Während des Sendens nicht änderbar").transition(.identity)
        } else {
            control().transition(.identity)
        }
    }

    private func sourceCard(_ s: SenderController) -> some View {
        PathCard(step: "Quelle", icon: sourceIcon(s), value: sourceTitle(s), detail: sourceDetail(s), active: s.isSending)
    }

    private func formatCard(_ s: SenderController) -> some View {
        PathCard(step: "Format", icon: "rectangle.on.rectangle", value: s.format.rawValue,
                 detail: formatDetail(s), active: s.isSending, warn: rateWarning)
    }

    private func destinationCard(_ s: SenderController) -> some View {
        PathCard(step: "Ziel", icon: "network", value: s.videoAddress.isEmpty ? "–" : s.videoAddress,
                 detail: destinationSummary(s), active: s.isSending, warn: addressProblem(s) != nil)
    }

    /// Fehler in den Zieladressen schon bei der Eingabe zeigen, nicht erst beim Start.
    private func addressProblem(_ s: SenderController) -> String? {
        for (a, n) in [(s.videoAddress, "Video"), (s.audioAddress, "Audio")] where !a.isEmpty {
            guard let ip = IPv4(a) else { return "\(n): „\(a)“ ist keine gültige IPv4-Adresse." }
            if ip.isMulticast, let rs = AddressRange.parseList(model.settings.multicastRange), !rs.isEmpty,
               !rs.contains(where: { $0.contains(ip) }) {
                return "\(n): \(a) liegt außerhalb des eingestellten Multicast-Bereichs (\(model.settings.multicastRange))."
            }
        }
        if s.audioChannels > 0, s.audioPort == nil, !s.videoAddress.isEmpty, s.videoAddress == s.audioAddress {
            return "Video und Audio haben dieselbe Adresse."
        }
        return nil
    }

    private func sourceIcon(_ s: SenderController) -> String {
        switch s.source {
        case .bars: return "chart.bar.fill"
        case .syncTest: return "bolt.fill"
        case .file: return "film.fill"
        case .camera: return "video.fill"
        }
    }

    private func sourceTitle(_ s: SenderController) -> String {
        switch s.source {
        case .bars: return "Testbild"
        case .syncTest: return "Lippensynchron"
        case .file(let u): return u.deletingPathExtension().lastPathComponent
        case .camera: return cameraName(s) ?? "Kamera"
        }
    }

    private func sourceDetail(_ s: SenderController) -> String {
        switch s.source {
        case .bars: return "Farbbalken, 1 kHz"
        case .syncTest: return "Blitz und Piep"
        case .file: return "Videodatei in Schleife"
        case .camera: return "Kamera und Mikrofon"
        }
    }

    private func formatDetail(_ s: SenderController) -> String {
        let audio = s.audioChannels == 0 ? "ohne Ton" : "\(s.audioChannels) Kanäle"
        return audio + String(format: ", %.1f Gbit/s", locale: .current, s.format.gbps)
    }

    private func destinationSummary(_ s: SenderController) -> String {
        var parts = ["Port \(s.port)"]
        if s.usePTP { parts.append("PTP") }
        if s.announceNMOS { parts.append("NMOS") }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private func networkForm(_ sender: SenderController) -> some View {
        @Bindable var s = sender
        VStack(alignment: .leading, spacing: 10) {
            Text("Ziel").font(.headline)
            SettingRow("Video an") {
                TextField("Multicast-Adresse", text: $s.videoAddress).frame(width: 150).monospacedDigit().multilineTextAlignment(.trailing)
            }
            SettingRow("Audio an") {
                TextField("Multicast-Adresse", text: $s.audioAddress).frame(width: 150).monospacedDigit().multilineTextAlignment(.trailing)
            }
            SettingRow("Port") {
                TextField("Port", value: $s.port, format: .number.grouping(.never)).frame(width: 70).multilineTextAlignment(.trailing)
            }
            if let p = addressProblem(s) {
                Label(tr(p), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Adressen vorschlagen") { s.suggestAddresses(range: model.settings.multicastRange, interface: chosenInterface) }
                .controlSize(.small)
            Divider()
            SwitchRow("Zeit vom PTP-Grandmaster", isOn: $s.usePTP)
            SwitchRow("Als NMOS-Quelle anbieten", isOn: $s.announceNMOS)
            SettingRow("Name im Netz") {
                TextField("Name", text: $s.label).frame(width: 170)
            }
            if case .camera = s.source {
                Divider()
                Picker("Mikrofon", selection: sMicrophone) {
                    Text("Standard").tag(String?.none)
                    ForEach(CaptureFeeder.microphones, id: \.uniqueID) { m in Text(tr(m.localizedName)).tag(Optional(m.uniqueID)) }
                }
            }
            Label(tr(rateText), systemImage: rateWarning ? "exclamationmark.triangle.fill" : "speedometer")
                .font(.caption).foregroundStyle(rateWarning ? .orange : .secondary)
        }
    }

    private var sMicrophone: Binding<String?> {
        let sender: SenderController = model.sender
        return Binding<String?>(get: { sender.microphoneID }, set: { sender.microphoneID = $0 })
    }

    private func cameraName(_ s: SenderController) -> String? {
        if case .camera(let id) = s.source { return CaptureFeeder.cameras.first { $0.uniqueID == id }?.localizedName }
        return nil
    }

    private var ptimeBinding: Binding<Bool> {
        let sender: SenderController = model.sender
        return Binding<Bool>(get: { sender.ptime125 || sender.audioChannels > 8 }, set: { sender.ptime125 = $0 })
    }

    private var chosenInterface: InterfaceSnapshot? {
        let list = model.interfaces.interfaces
        return model.settings.interfaceName.isEmpty ? InterfaceChoice.preferred(list, senderAddresses: [])
            : list.first { $0.name == model.settings.interfaceName }
    }

    private var rateText: String {
        let g = model.sender.format.gbps
        var t = String(format: "Datenrate ca. %.1f Gbit/s", locale: .current, g)
        if let i = chosenInterface { t += " über \(i.displayName)\(i.speedText.map { " (\($0))" } ?? "")" }
        if rateWarning { t += ". Die Verbindung ist dafür zu langsam." }
        return t
    }

    private var rateWarning: Bool {
        guard let i = chosenInterface else { return false }
        return i.isWireless || (i.linkSpeedBps > 0 && Double(i.linkSpeedBps) < model.sender.format.gbps * 1.1e9)
    }

    private func header(_ s: SenderController) -> some View {
        HStack(spacing: 16) {
            Image(systemName: "dot.radiowaves.up.forward")
                .font(.system(size: 30, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(s.isSending ? Color.accentColor : Color.secondary)
                .symbolEffect(.variableColor.iterative, options: .repeating, isActive: s.isSending)
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(tr(s.isSending ? "Sendet" : "Bereit zum Senden")).font(.title2.weight(.semibold))
                Text(tr(s.isSending ? s.format.rawValue + " an " + s.videoAddress : "Quelle, Format und Ziel wählen."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if s.isStarting { ProgressView().controlSize(.small) }
            Button {
                model.toggleSending()
            } label: {
                Label(tr(s.isSending ? "Beenden" : "Senden starten"), systemImage: s.isSending ? "stop.fill" : "play.fill")
                    .contentTransition(.symbolEffect(.replace))
                    .frame(minWidth: 100)
            }
            .controlButtonStyle(prominent: !s.isSending)
            .controlSize(.extraLarge)
            .disabled(s.isStarting)
            .help(tr(s.isSending ? "Senden beenden (⌘↩)" : "Senden starten (⌘↩)"))
        }
        .padding(16)
        .cardBackground(cornerRadius: 16)
    }

    private func card<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        GroupedBox(title) { content() }
    }
}


/// Fehler gezielt senden: zeigt, wie sich Paketverlust und Tonversatz beim Empfänger auswirken.
private struct FaultCard: View {
    @Bindable var sender: SenderController

    /// Regler mit feiner Auflösung bei kleinen Werten: 0 bis 10 %, quadratisch
    private var lossPosition: Binding<Double> {
        Binding(get: { (sender.faultLoss / 10).squareRoot() },
                set: { sender.faultLoss = ($0 * $0 * 1000).rounded() / 100 })
    }

    private var offsetPosition: Binding<Double> {
        Binding(get: { Double(sender.faultAudioOffset) }, set: { sender.faultAudioOffset = Int(($0 / 5).rounded()) * 5 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("Fehler senden").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                InfoButton(text: "Baut Fehler absichtlich in den Strom ein, um ihre Wirkung beim Empfänger und in der Analyse zu zeigen. Paketverlust lässt zufällige Video- und Audiopakete aus. Tonversatz verschiebt die Zeitstempel des Tons; ein Empfänger, der nach Zeitstempeln wiedergibt, spielt ihn versetzt.")
                Spacer()
                if sender.hasFaults {
                    Button("Zurücksetzen") { sender.faultLoss = 0; sender.faultAudioOffset = 0 }.controlSize(.small)
                }
            }
            .padding(.leading, 4)
            .frame(height: 20)
            VStack(alignment: .leading, spacing: 10) {
                if sender.hasFaults && sender.isSending {
                    Label(tr(sender.stats.map { "Fehler aktiv, bisher \(($0.dropped_video + $0.dropped_audio).formatted()) Pakete ausgelassen" } ?? "Fehler aktiv"),
                          systemImage: "exclamationmark.triangle.fill")
                        .symbolRenderingMode(.multicolor)
                        .font(.callout.monospacedDigit())
                }
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                    GridRow {
                        Text("Paketverlust")
                        Slider(value: lossPosition, in: 0...1) { Text("Paketverlust") }
                            .labelsHidden()
                            .accessibilityValue(lossText)
                        Text(verbatim: lossText).monospacedDigit().foregroundStyle(sender.faultLoss > 0 ? Color.primary : Color.secondary)
                            .frame(width: 100, alignment: .trailing)
                    }
                    GridRow {
                        Text("Tonversatz")
                        Slider(value: offsetPosition, in: -500...500) { Text("Tonversatz") }
                            .labelsHidden()
                            .accessibilityValue(tr(offsetText))
                        Text(tr(offsetText)).monospacedDigit().foregroundStyle(sender.faultAudioOffset != 0 ? Color.primary : Color.secondary)
                            .frame(width: 100, alignment: .trailing)
                    }
                    .disabled(sender.audioChannels == 0)
                }
                .font(.callout)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .cardBackground()
        }
    }

    private var lossText: String { String(format: "%.2f %%", locale: .current, sender.faultLoss) }
    private var offsetText: String { sender.faultAudioOffset == 0 ? "0 ms" : "\(abs(sender.faultAudioOffset)) ms \(sender.faultAudioOffset > 0 ? "später" : "früher")" }
}

/// Station im Signalweg (Quelle, Format, Ziel).
private struct PathCard: View {
    let step: String
    let icon: String
    let value: String
    let detail: String
    let active: Bool
    var warn: Bool = false
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(tr(step)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if !active {
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                        .foregroundStyle(hovering ? .primary : .secondary)
                }
            }
            ZStack {
                Circle().fill((active ? Color.accentColor : Color.secondary).opacity(0.14))
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(active ? Color.accentColor : Color.primary)
            }
            .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(tr(value)).font(.title3.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 4) {
                    if warn { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                    Text(tr(detail)).lineLimit(1)
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(nsColor: .quaternarySystemFill).opacity(hovering && !active ? 1.6 : 1),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(active ? Color.accentColor.opacity(0.5) : Color(nsColor: .separatorColor).opacity(0.5), lineWidth: active ? 1.5 : 0.5))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
    }
}

/// Verbindung zwischen zwei Stationen; beim Senden laufen Punkte darauf.
private struct PathConnector: View {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: !active || reduceMotion)) { ctx in
            Canvas { g, size in
                let y = size.height / 2
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: size.width, y: y))
                g.stroke(line, with: .color(active ? .accentColor : .secondary.opacity(0.4)), lineWidth: 2)
                if active && !reduceMotion {
                    let t = ctx.date.timeIntervalSinceReferenceDate
                    for i in 0..<3 {
                        let f = (t * 0.8 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                        let x = size.width * f
                        g.fill(Path(ellipseIn: CGRect(x: x - 3, y: y - 3, width: 6, height: 6)), with: .color(.accentColor))
                    }
                }
            }
        }
        .frame(width: 36, height: 20)
        .accessibilityHidden(true)
    }
}
