import ST2110Core
import ST2110Kit
import SwiftUI

/// Vergleich zweier Ströme eines Mitschnitts, z. B. vor und hinter einem Gerät:
/// Laufzeit von A nach B und Unterschiede im Inhalt.
struct ComparisonReport: View {
    @Environment(AppModel.self) private var model
    let entry: AnalysisModel.Entry
    let report: AnalysisReport

    var body: some View {
        let c = entry.comparison
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                IconTile(symbol: "square.split.2x1", tint: .orange, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Ströme vergleichen").font(.title.weight(.semibold))
                        InfoButton(text: "A ist der Strom vor dem Gerät, B der dahinter. Die App sucht in B den Inhalt von A und misst den Abstand der Ankunftszeiten. Beide Ströme müssen im selben Mitschnitt liegen, damit sie dieselbe Uhr haben.")
                    }
                    Text("Laufzeit von A nach B und Unterschiede im Inhalt").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
            }

            HStack(spacing: 10) {
                streamPicker("A", key: c?.a, slot: \.a)
                Button { if let c { model.analysis.compare(entry.id, a: c.b, b: c.a) } } label: { Image(systemName: "arrow.left.arrow.right") }
                    .iconButtonStyle()
                    .help("A und B tauschen")
                    .accessibilityLabel("A und B tauschen")
                streamPicker("B", key: c?.b, slot: \.b)
            }
            .padding(14)
            .cardBackground()

            if let p = c?.progress {
                ProgressView(value: p) { Text("Vergleiche …") }.frame(maxWidth: 360)
            } else if let e = c?.error {
                FindingRow(finding: .init(level: 2, text: e))
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).cardBackground()
            } else if let r = c?.result {
                results(r)
            }
        }
        .onAppear { if entry.comparison == nil { model.analysis.compare(entry.id) } }
    }

    /// B bietet nur Ströme gleicher Art wie A an; wechselt A die Art, folgt B.
    private func streamPicker(_ title: String, key: String?, slot: KeyPath<AnalysisModel.ComparisonState, String>) -> some View {
        let kindA = report.streams.first { $0.key == entry.comparison?.a }?.kind ?? "video"
        let isA = slot == \AnalysisModel.ComparisonState.a
        let list = isA ? report.comparable("video") + report.comparable("audio") : report.comparable(kindA)
        return HStack(spacing: 8) {
            Text(verbatim: title).font(.headline)
            Picker(title, selection: Binding(get: { key ?? "" }, set: { choose($0, isA: isA) })) {
                ForEach(list, id: \.key) { s in Text(tr(s.summary) + ", " + s.destination).tag(s.key) }
            }
            .labelsHidden()
            .accessibilityLabel(tr("Strom \(title)"))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func choose(_ key: String, isA: Bool) {
        guard let c = entry.comparison, key != (isA ? c.a : c.b) else { return }
        // Denselben Strom auf beiden Seiten: tauschen
        if key == (isA ? c.b : c.a) { model.analysis.compare(entry.id, a: c.b, b: c.a); return }
        guard isA else { model.analysis.compare(entry.id, a: c.a, b: key); return }
        let kind = report.streams.first { $0.key == key }?.kind ?? ""
        let sameKind = report.streams.first { $0.key == c.b }?.kind == kind
        model.analysis.compare(entry.id, a: key, b: sameKind ? c.b : report.comparable(kind).first { $0.key != key }?.key)
    }

    @ViewBuilder
    private func results(_ r: StreamComparison) -> some View {
        FactsBar(facts: facts(r))
        VStack(alignment: .leading, spacing: 10) {
            Text("Befunde").font(.headline)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(r.findings, id: \.self) { FindingRow(finding: .init(level: $0.level, text: $0.text)) }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardBackground()
        }
        if !r.unrelated, let s = r.series {
            chart("Laufzeit", s["delay_ms"], "ms")
            if r.identical < r.compared { chart("Abweichung der Helligkeit", s["diff_percent"], "%") }
        }
    }

    @ViewBuilder
    private func chart(_ title: String, _ s: StreamComparison.Series?, _ unit: String) -> some View {
        if let s {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr(title)).font(.headline)
                MainChart(series: .init(t: s.t, v: s.v), limits: [], unit: unit)
                    .frame(height: 200)
                    .padding(16)
                    .cardBackground()
            }
        }
    }

    private func facts(_ r: StreamComparison) -> [Fact] {
        func f(_ format: String, _ v: Double?) -> String { v.map { String(format: format, locale: .current, $0) } ?? "–" }
        let known = !r.unrelated && r.silent != true
        var out = [Fact(label: "Laufzeit", value: known ? f("%.2f ms", r.delay_avg_ms) : "–",
                        note: known ? r.frame_ms.flatMap { t in r.delay_avg_ms.map { String(format: "%.1f Bilder", locale: .current, $0 / t) } } : nil,
                        info: "Abstand zwischen der Ankunft desselben Bildes bzw. Samples in A und in B, im Mittel.",
                        warn: known && r.ambiguous)]
        if r.isVideo {
            out.append(Fact(label: "Schwankung", value: known ? f("%.2f ms", r.delay_max_ms.flatMap { hi in r.delay_min_ms.map { hi - $0 } }) : "–",
                            note: known ? f("%.2f", r.delay_min_ms) + " – " + f("%.2f ms", r.delay_max_ms) : nil))
            out.append(Fact(label: "Bitgenau gleich", value: String(format: "%.2f %%", locale: .current, r.identicalPercent),
                            note: tr("\(r.identical.formatted()) von \(r.compared.formatted()) Bildern")))
            out.append(Fact(label: "Abweichung", value: known ? f("%.2f %%", r.luma_diff_percent) : "–",
                            note: "Helligkeit im Mittel",
                            info: "Mittlerer Unterschied der Helligkeit in Prozent des Aussteuerungsbereichs, gemessen in einem groben Raster über das ganze Bild."))
        } else {
            out.append(Fact(label: "Bitgenau gleich", value: String(format: "%.2f %%", locale: .current, r.identicalPercent),
                            note: tr("\(r.compared.formatted()) Samples verglichen")))
            out.append(Fact(label: "Pegelunterschied", value: known ? f("%+.1f dB", r.level_diff_db) : "–", note: "B gegenüber A"))
            out.append(Fact(label: "Ähnlichkeit", value: known && !r.ambiguous ? f("%.1f %%", r.correlation.map { $0 * 100 }) : "–",
                            info: "Korrelation der Samples. 100 % bedeutet: gleicher Verlauf, auch bei anderem Pegel. Verglichen werden die Kanäle 1 und 2."))
        }
        return out
    }
}

/// Zwei Quellen gemeinsam aufnehmen und gleich vergleichen.
struct CompareSourcesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var a: SidebarItem?
    @State private var b: SidebarItem?
    @State private var progress: Double?
    @State private var problem: String?

    private static let seconds = 3.0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Text("Quellen vergleichen").font(.title2.weight(.semibold))
                InfoButton(text: "Nimmt beide Quellen 3 Sekunden lang gemeinsam auf und vergleicht sie danach. Quelle A ist das Signal vor dem Gerät, Quelle B das Signal dahinter. Die Leitung muss beide Ströme gleichzeitig tragen, bei 1080p25 zusammen etwa 2,3 Gbit/s.")
            }
            Form {
                picker("Quelle A", $a)
                picker("Quelle B", $b)
            }
            .disabled(progress != nil)
            if let problem {
                Label(tr(problem), systemImage: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor).font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let progress { ProgressView(value: progress) { Text("Aufnahme läuft …") } }
            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(progress != nil)
                Button("Aufnehmen und vergleichen") { Task { await run() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(a == nil || b == nil || a == b || progress != nil)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear {
            if a == nil, let c = model.player.current, !model.player.isDemo, model.saved.contains(where: { $0.id == c.id }) { a = .saved(c.id) }
        }
    }

    private func picker(_ title: String, _ sel: Binding<SidebarItem?>) -> some View {
        Picker(tr(title), selection: sel) {
            Text("Bitte wählen").tag(SidebarItem?.none)
            if !model.discovery.sources.isEmpty {
                Section("Im Netzwerk") {
                    ForEach(model.discovery.sources) { d in Text(verbatim: d.deviceLabel + " – " + d.title).tag(SidebarItem?.some(.discovered(d.id))) }
                }
            }
            if !model.saved.isEmpty {
                Section("Zuletzt verwendet") {
                    ForEach(model.saved) { s in Text(tr(s.name)).tag(SidebarItem?.some(.saved(s.id))) }
                }
            }
        }
    }

    private func source(_ item: SidebarItem?) async -> SavedSource? {
        switch item {
        case .saved(let id): return model.saved.first { $0.id == id }
        case .discovered(let id):
            guard let d = model.discovery.sources.first(where: { $0.id == id }) else { return nil }
            var s = SavedSource(name: d.title, origin: .nmos)
            if let v = d.video { s.videoSDP = try? await model.discovery.client.sdp(for: v, connectionAPI: d.connectionAPI) }
            if let x = d.audio.first { s.audioSDP = try? await model.discovery.client.sdp(for: x, connectionAPI: d.connectionAPI) }
            return s
        default: return nil
        }
    }

    private func run() async {
        problem = nil
        progress = 0
        defer { progress = nil }
        guard let sa = await source(a), let sb = await source(b) else { problem = "Die Quelle ist nicht mehr verfügbar."; return }
        let (va, aa, _, _) = PlayerController.selectMedia(sa)
        let (vb, ab, _, _) = PlayerController.selectMedia(sb)
        // Nur aufnehmen, was sich vergleichen lässt
        var pairs: [(SDPMedia, SDPMedia)] = []
        if let va, let vb { pairs.append((va, vb)) }
        if let aa, let ab { pairs.append((aa, ab)) }
        guard let first = pairs.first else { problem = "Für einen Vergleich brauchen beide Quellen einen Videostrom oder beide einen Audiostrom."; return }
        func address(_ m: SDPMedia) -> String { "\(m.destination):\(m.port)" }
        pairs.removeAll { address($0.0) == address($0.1) }
        guard !pairs.isEmpty else { problem = "Beide Quellen haben dieselbe Zieladresse."; return }
        let pick = pairs.first ?? first

        let list = model.interfaces.interfaces
        let iface = list.first { $0.name == model.settings.interfaceName }
            ?? InterfaceChoice.preferred(list, senderAddresses: [pick.0.senderAddress, pick.1.senderAddress].compactMap { $0 })
        let dir = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("2110-Studio-Mitschnitte", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let url = dir.appendingPathComponent(tr("Vergleich") + "_" + f.string(from: Date()) + ".pcapng")
        let media = pairs.flatMap { [$0.0.raw, $0.1.raw] }
        let filter = model.settings.useSourceFilter, seconds = Self.seconds
        let error = await Task.detached(priority: .userInitiated) {
            AnalysisModel.capture(media, interface: iface, useSourceFilter: filter, seconds: seconds, to: url) { p in
                Task { @MainActor in if progress != nil { progress = p } }
            }
        }.value
        if let error { problem = error; return }
        model.analysis.sdpTexts = [sa.videoSDP, sa.audioSDP, sb.videoSDP, sb.audioSDP].compactMap { $0 }
        model.mode = .analyze
        model.analysis.open(url, compare: (address(pick.0), address(pick.1)))
        dismiss()
    }
}
