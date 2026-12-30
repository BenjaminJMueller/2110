import AppKit
import Foundation
import ST2110Kit
import SwiftUI
import UniformTypeIdentifiers

enum AppMode: String, CaseIterable, Identifiable {
    case receive = "Empfangen", send = "Senden", analyze = "Analysieren"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .receive: return "play.rectangle"
        case .send: return "dot.radiowaves.up.forward"
        case .analyze: return "waveform.path.ecg.rectangle"
        }
    }
}

enum SidebarItem: Hashable {
    case demo
    case saved(UUID)
    case discovered(String)
}

struct EditorRequest: Identifiable {
    let id = UUID()
    var source: SavedSource
    var isNew: Bool
}

@MainActor
@Observable
final class AppModel {
    var settings: AppSettings {
        didSet {
            settings.save()
            if oldValue.appearance != settings.appearance { applyAppearance() }
            if oldValue.mdnsDiscovery != settings.mdnsDiscovery || oldValue.registryURL != settings.registryURL
                || oldValue.manualNodes != settings.manualNodes {
                // Erst nach der Einführung suchen: Dann fragt macOS nach dem lokalen Netzwerk,
        // wenn die Einführung es gerade erklärt hat.
        if settings.onboardingDone { discovery.start(settings: settings) }
            }
        }
    }
    private(set) var saved: [SavedSource]
    var selection: SidebarItem?
    var editor: EditorRequest?
    var showOnboarding = false
    var showManualEntry = false
    var showAddNode = false
    var showImporter = false
    var showMediaImporter = false
    var showCaptureImporter = false
    var showCompareSources = false
    var inspectorShown = false
    var isFullScreen = false
    var alert: String?
    var mode: AppMode = .receive
    var explainerPage = 0

    let store = SourceStore()
    let player = PlayerController()
    let discovery = NMOSDiscovery()
    let interfaces = NetworkInterfaceList()
    let audioDevices = AudioDeviceList()
    let sender = SenderController()
    let analysis = AnalysisModel()
    let updates = Updates()
    let output: ExternalOutput

    @ObservationIgnored private var keyMonitor: Any?

    /// Hinweis, wenn ein manuell gewähltes Gerät (Schnittstelle, Tonausgang) wegfällt oder zurückkommt.
    var deviceNotice: String?
    /// Gute Nachricht (Gerät ist wieder da): grün statt orange, verschwindet von selbst.
    private(set) var deviceNoticeResolved = false
    @ObservationIgnored private var audioNames: [String: String] = [:]
    @ObservationIgnored private var audioMissing = false
    @ObservationIgnored private var interfaceMissing = false

    var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        return "\(v) (\(b))"
    }

    init() {
        GStreamerEnvironment.setUp()
        output = ExternalOutput(sink: player.sink)
        settings = AppSettings.load()
        // Reihenfolge beim Start festlegen; während der Sitzung springen die Zeilen beim Anklicken nicht um.
        saved = store.load().sorted { ($0.lastUsed ?? $0.createdAt) > ($1.lastUsed ?? $1.createdAt) }
        showOnboarding = !settings.onboardingDone
        player.interfacesProvider = { [weak self] in self?.interfaces.interfaces ?? [] }
        player.audioDeviceResolver = { [weak self] uid in
            guard !uid.isEmpty, let d = self?.audioDevices.device(uid: uid) else { return 0 }
            return Int(d.id)
        }
        player.refreshSource = { [weak self] src in await self?.refreshNMOS(src) }
        discovery.start(settings: settings)
        sender.interfacesProvider = { [weak self] in self?.interfaces.interfaces ?? [] }
        sender.settingsProvider = { [weak self] in self?.settings ?? AppSettings() }
        sender.domainProvider = { [weak self] in await self?.ptpDomainHint() }
        applyAppearance()
        // Esc beendet Vollbild und Bildschirmausgabe, egal wo der Fokus liegt
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard e.keyCode == 53 else { return e }
            return MainActor.assumeIsolated {
                guard let self else { return e }
                if self.output.isActive { self.output.hide(); return nil }
                if self.isFullScreen { (NSApp.keyWindow ?? NSApp.mainWindow)?.toggleFullScreen(nil); return nil }
                return e
            }
        }
        if let e = GStreamerEnvironment.initError {
            alert = "Die Medienkomponente (GStreamer) konnte nicht gestartet werden: \(e)"
        } else if !GStreamerEnvironment.missingPlugins.isEmpty {
            alert = "Es fehlen Bestandteile der Medienkomponente: \(GStreamerEnvironment.missingPlugins). Bitte die App neu installieren."
        }
    }

    /// Ende der Einführung; beim ersten Mal startet hier die Gerätesuche.
    func finishOnboarding() {
        let first = !settings.onboardingDone
        settings.onboardingDone = true
        if first { discovery.start(settings: settings) }
    }

    // MARK: PTP-Domain erkennen

    /// Domain aus einer SDP (a=ts-refclk:ptp=IEEE1588-2008:<GM>:<Domain>).
    nonisolated static func ptpDomain(inSDP sdp: String?) -> Int? {
        guard let sdp, let rx = try? NSRegularExpression(pattern: #"ts-refclk:ptp=IEEE1588-20(?:08|19):[0-9A-Fa-f-]+:(\d{1,3})"#),
              let m = rx.firstMatch(in: sdp, range: NSRange(sdp.startIndex..., in: sdp)),
              let r = Range(m.range(at: 1), in: sdp), let d = Int(sdp[r]), (0...127).contains(d) else { return nil }
        return d
    }

    /// Für „Automatisch“ beim Senden: die Domain, in der die Geräte im Netz laufen.
    /// Reihenfolge: laufender Empfang, zuletzt verwendete Quellen, SDP eines gefundenen Geräts.
    func ptpDomainHint() async -> Int? {
        let known = [player.current?.videoSDP, player.current?.audioSDP]
            + saved.sorted { ($0.lastUsed ?? $0.createdAt) > ($1.lastUsed ?? $1.createdAt) }.flatMap { [$0.videoSDP, $0.audioSDP] }
        for s in known { if let d = Self.ptpDomain(inSDP: s) { return d } }
        for d in discovery.sources.prefix(4) {
            guard let v = d.video ?? d.audio.first else { continue }
            if let sdp = try? await discovery.client.sdp(for: v, connectionAPI: d.connectionAPI),
               let dom = Self.ptpDomain(inSDP: sdp) { return dom }
        }
        return nil
    }

    // MARK: Manuell gewählte Geräte überwachen

    /// Aufruf bei jeder Änderung der Audio- oder Netzwerkgeräte. Fällt ein manuell
    /// gewähltes Gerät weg, sagt die App das und weicht aus; kommt es zurück, wird es wieder benutzt.
    func checkDevices() {
        for d in audioDevices.devices { audioNames[d.uid] = d.name }

        let uid = settings.audioDeviceUID
        if !uid.isEmpty {
            let present = audioDevices.device(uid: uid) != nil
            let name = audioNames[uid] ?? tr("Das gewählte Gerät")
            if !present && !audioMissing {
                audioMissing = true
                showNotice(tr("„\(name)“ ist nicht mehr verfügbar. Der Ton läuft über den Systemausgang."), resolved: false)
                player.addLog(.warning, "Tonausgang \(name) getrennt, weiter über den Systemausgang")
                restartPlayback()
            } else if present && audioMissing {
                audioMissing = false
                showNotice(tr("„\(name)“ ist wieder verbunden und wird benutzt."), resolved: true)
                player.addLog(.info, "Tonausgang \(name) wieder verbunden")
                restartPlayback()
            }
        } else {
            audioMissing = false
        }

        let ifName = settings.interfaceName
        if !ifName.isEmpty {
            let present = interfaces.interface(named: ifName)?.ipv4 != nil
            if !present && !interfaceMissing {
                interfaceMissing = true
                showNotice(tr("Die Schnittstelle „\(ifName)“ ist nicht mehr verbunden. Kabel oder Adapter prüfen, oder unter Einstellungen › Netzwerk „Automatisch“ wählen."), resolved: false)
                player.addLog(.warning, "Schnittstelle \(ifName) getrennt")
            } else if present && interfaceMissing {
                interfaceMissing = false
                showNotice(tr("Die Schnittstelle „\(ifName)“ ist wieder verbunden."), resolved: true)
                player.addLog(.info, "Schnittstelle \(ifName) wieder verbunden, Empfang neu gestartet")
                restartPlayback()
            }
        } else {
            interfaceMissing = false
        }
    }

    private func showNotice(_ text: String, resolved: Bool) {
        deviceNotice = text
        deviceNoticeResolved = resolved
        guard resolved else { return }
        Task {
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if deviceNotice == text { deviceNotice = nil }
        }
    }

    private func restartPlayback() {
        guard player.isActive, let c = player.current else { return }
        if player.isDemo { player.playDemo(settings: settings) } else { player.play(c, settings: settings) }
    }

    // MARK: Videoskope

    func setScope(_ k: ScopeKind, shown: Bool) {
        var s = Set(settings.scopes)
        if shown { s.insert(k) } else { s.remove(k) }
        settings.scopes = ScopeKind.allCases.filter(s.contains)
    }

    // MARK: Vollbild und Bildschirmausgabe

    /// Vollbild ein/aus; vor dem ersten Mal ein Hinweis, wie man es wieder verlässt.
    func toggleFullScreen() {
        guard let w = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        if !isFullScreen, !confirmHint(key: "hint.fullscreen", title: "Vollbild",
                                       text: "Beenden mit Esc oder ⌃⌘F. Die Bedienleiste erscheint, sobald Sie die Maus bewegen.",
                                       ok: "Vollbild starten") { return }
        w.toggleFullScreen(nil)
    }

    func toggleOutput() {
        if output.isActive { output.hide(); return }
        if confirmOutputHint() { output.toggle() }
    }

    func showOutput(on id: CGDirectDisplayID) {
        if !output.isActive, !confirmOutputHint() { return }
        output.show(on: id)
    }

    private func confirmOutputHint() -> Bool {
        confirmHint(key: "hint.output", title: "Ausgabe auf Bildschirm",
                    text: "Beenden mit Esc oder ⌘⇧B. Das Bild füllt den gewählten Bildschirm ohne Bedienelemente.",
                    ok: "Ausgabe starten")
    }

    /// Hinweis wie in MadMapper: einmal zeigen, abschaltbar.
    private func confirmHint(key: String, title: String, text: String, ok: String) -> Bool {
        if SnapshotRunner.outputDir != nil || UserDefaults.standard.bool(forKey: key) { return true }
        let a = NSAlert()
        a.messageText = tr(title)
        a.informativeText = tr(text)
        a.icon = NSImage(systemSymbolName: "escape", accessibilityDescription: nil) ?? a.icon
        a.addButton(withTitle: tr(ok))
        a.addButton(withTitle: tr("Abbrechen"))
        a.showsSuppressionButton = true
        a.suppressionButton?.title = tr("Nicht mehr anzeigen")
        let r = a.runModal()
        if a.suppressionButton?.state == .on { UserDefaults.standard.set(true, forKey: key) }
        return r == .alertFirstButtonReturn
    }

    func applyAppearance() {
        switch settings.appearance {
        case 1: NSApp?.appearance = NSAppearance(named: .aqua)
        case 2: NSApp?.appearance = NSAppearance(named: .darkAqua)
        default: NSApp?.appearance = nil
        }
    }

    /// Mitschnitt aufzeichnen und danach automatisch analysieren.
    func recordAndAnalyze(seconds: Int) {
        guard let url = player.startRecording(seconds: seconds) else {
            alert = "Aufzeichnen ist nur während des Empfangs möglich."
            return
        }
        let sdps = [player.current?.videoSDP, player.current?.audioSDP, player.current?.dataSDP].compactMap { $0 }
        Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds + 1) * 1_000_000_000)
            player.stopRecording()
            analysis.sdpTexts = sdps
            analysis.open(url)
            mode = .analyze
        }
    }

    // MARK: Auswahl und Wiedergabe

    func activate(_ item: SidebarItem?) {
        guard let item else { return }
        switch item {
        case .demo:
            player.playDemo(settings: settings)
        case .saved(let id):
            guard var s = saved.first(where: { $0.id == id }) else { return }
            s.lastUsed = Date()
            upsert(s)
            if s.nmos != nil {
                Task {
                    let refreshed = await refreshNMOS(s) ?? s
                    player.play(refreshed, settings: settings)
                    await updateNMOSStatus(refreshed)
                }
            } else {
                player.play(s, settings: settings)
            }
        case .discovered(let id):
            guard let d = discovery.sources.first(where: { $0.id == id }) else { return }
            Task { await playDiscovered(d, audioSenderID: d.audio.first?.id) }
        }
    }

    func togglePlay() {
        if player.isActive { player.stop() } else if player.current != nil {
            player.togglePlay(settings: settings)
        } else {
            activate(selection)
        }
    }

    /// Holt die SDPs eines NMOS-Senders und speichert die Quelle (inkl. NMOS-Bezug,
    /// damit sie beim nächsten Start aktualisiert angeboten wird).
    func playDiscovered(_ d: DiscoveredSource, audioSenderID: String?) async {
        let client = discovery.client
        var videoSDP: String?
        var audioSDP: String?
        var problems: [String] = []
        if let v = d.video {
            do { videoSDP = try await client.sdp(for: v, connectionAPI: d.connectionAPI) } catch { problems.append(error.localizedDescription) }
        }
        let audioSender = d.audio.first(where: { $0.id == audioSenderID }) ?? d.audio.first
        if let a = audioSender {
            do { audioSDP = try await client.sdp(for: a, connectionAPI: d.connectionAPI) } catch { problems.append(error.localizedDescription) }
        }
        // Zusatzdaten sind Beiwerk: Ein Fehler hier verhindert die Wiedergabe nicht
        var dataSDP: String?
        if let x = d.data { dataSDP = try? await client.sdp(for: x, connectionAPI: d.connectionAPI) }
        guard videoSDP != nil || audioSDP != nil else {
            alert = problems.joined(separator: "\n")
            return
        }
        var ref = NMOSReference(apiBase: d.apiBase, connectionAPI: d.connectionAPI, videoSenderID: d.video?.id,
                                audioSenderID: audioSender?.id)
        ref.dataSenderID = d.data?.id
        ref.videoSenderVersion = d.video?.version
        ref.audioSenderVersion = audioSender?.version
        var src = saved.first(where: { $0.nmos?.videoSenderID == ref.videoSenderID && $0.nmos?.audioSenderID == ref.audioSenderID })
            ?? SavedSource(name: "\(d.deviceLabel) – \(d.title)", origin: .nmos)
        src.videoSDP = videoSDP
        src.audioSDP = audioSDP
        src.dataSDP = dataSDP
        src.nmos = ref
        src.lastUsed = Date()
        upsert(src)
        player.play(src, settings: settings)
        for p in problems { player.addLog(.warning, p) }
        await updateNMOSStatus(src)
    }

    /// Lädt die SDPs einer NMOS-Quelle neu. Liefert die Quelle nur zurück,
    /// wenn sich eine SDP geändert hat.
    func refreshNMOS(_ s: SavedSource) async -> SavedSource? {
        guard let ref = s.nmos else { return nil }
        let client = discovery.client
        var updated = s
        var changed = false
        let parts: [(String?, WritableKeyPath<SavedSource, String?>)] =
            [(ref.videoSenderID, \.videoSDP), (ref.audioSenderID, \.audioSDP), (ref.dataSenderID, \.dataSDP)]
        for (id, field) in parts {
            guard let id else { continue }
            guard let sender = try? await client.sender(base: ref.apiBase, id: id),
                  let sdp = try? await client.sdp(for: sender, connectionAPI: ref.connectionAPI) else { continue }
            if sdp != s[keyPath: field] { updated[keyPath: field] = sdp; changed = true }
        }
        guard changed else { return nil }
        upsert(updated)
        return updated
    }

    func updateNMOSStatus(_ s: SavedSource) async {
        guard let ref = s.nmos, let conn = ref.connectionAPI, let id = ref.videoSenderID ?? ref.audioSenderID else {
            player.nmosActive = nil
            return
        }
        player.nmosActive = try? await discovery.client.activeParams(connectionAPI: conn, senderID: id)
    }

    // MARK: Quellen verwalten

    /// Den eigenen Sendestrom auf diesem Mac empfangen (über die eigene Netzwerkschnittstelle bzw. Loopback).
    /// Schaltet Video- und Audiosender der laufenden NMOS-Quelle am Gerät ein (IS-05)
    /// und lädt danach die SDP neu. Eine neue Zieladresse gilt nur für Video.
    func activateCurrentSenders(destinationIP: String? = nil, port: Int? = nil) async -> String {
        guard let src = player.current, let ref = src.nmos, let conn = ref.connectionAPI,
              ref.videoSenderID != nil || ref.audioSenderID != nil else {
            return "Keine Connection API bekannt."
        }
        do {
            if let v = ref.videoSenderID {
                try await discovery.client.activateSender(connectionAPI: conn, senderID: v, enable: true,
                                                          destinationIP: destinationIP, destinationPort: port)
            }
            if let a = ref.audioSenderID {
                try await discovery.client.activateSender(connectionAPI: conn, senderID: a, enable: true,
                                                          destinationIP: nil, destinationPort: nil)
            }
            player.addLog(.info, "Sender am Gerät eingeschaltet (IS-05)")
            await updateNMOSStatus(src)
            if let updated = await refreshNMOS(src) { player.play(updated, settings: settings) }
            return "Übernommen. Die SDP wird neu geladen."
        } catch {
            return error.localizedDescription
        }
    }

    func receiveOwnStream() {
        guard sender.isSending, sender.videoSDP != nil || sender.audioSDP != nil else { return }
        let name = "Eigener 2110-Studio-Strom"
        var src = saved.first(where: { $0.name == name }) ?? SavedSource(name: name, origin: .sdp)
        src.videoSDP = sender.videoSDP
        src.audioSDP = sender.audioSDP
        src.dataSDP = nil
        upsert(src)
        mode = .receive
        if selection == .saved(src.id) { activate(selection) } else { selection = .saved(src.id) }
    }

    func upsert(_ s: SavedSource) {
        if let i = saved.firstIndex(where: { $0.id == s.id }) { saved[i] = s } else { saved.insert(s, at: 0) }
        store.save(saved)
    }

    /// Entfernt eine Quelle; mit `undo` lässt sich das über ⌘Z zurücknehmen.
    func delete(_ id: UUID, undo: UndoManager? = nil) {
        guard let index = saved.firstIndex(where: { $0.id == id }) else { return }
        let removed = saved[index]
        undo?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.saved.insert(removed, at: min(index, target.saved.count))
                target.store.save(target.saved)
            }
        }
        undo?.setActionName(tr("Quelle entfernen"))
        if player.current?.id == id { player.stop() }
        saved.removeAll { $0.id == id }
        store.save(saved)
        if selection == .saved(id) { selection = nil }
    }

    func duplicate(_ id: UUID) {
        guard var s = saved.first(where: { $0.id == id }) else { return }
        s.id = UUID()
        s.name += " (Kopie)"
        s.createdAt = Date()
        upsert(s)
    }

    func newSource() {
        editor = EditorRequest(source: SavedSource(name: "Neue Quelle", origin: .sdp), isNew: true)
    }

    func edit(_ id: UUID) {
        guard let s = saved.first(where: { $0.id == id }) else { return }
        editor = EditorRequest(source: s, isNew: false)
    }

    /// Dateien aus Finder oder Dialog: Mitschnitte in die Analyse, alles andere als SDP.
    func openFiles(_ urls: [URL]) {
        let captures = urls.filter { ["pcap", "pcapng", "cap"].contains($0.pathExtension.lowercased()) }
        let others = urls.filter { !captures.contains($0) }
        if !captures.isEmpty {
            mode = .analyze
            for u in captures { analysis.open(u) }
        }
        if !others.isEmpty { importFiles(others) }
    }

    /// Befehl „Mitschnitt öffnen“: erst in die Analyse wechseln, dann den Dialog zeigen.
    func openCapture() {
        let wait = mode != .analyze
        mode = .analyze
        Task {
            if wait { try? await Task.sleep(nanoseconds: 200_000_000) }
            showCaptureImporter = true
        }
    }

    // MARK: Sendequelle

    /// Kennung der Sendequelle für Listen und Menüs: „bars“, „sync“, „file“ oder „cam:<ID>“.
    var sendSourceTag: String {
        switch sender.source {
        case .bars: return "bars"
        case .syncTest: return "sync"
        case .file: return "file"
        case .camera(let id): return "cam:" + (id ?? "")
        }
    }

    func chooseSendSource(_ tag: String) {
        guard !sender.isSending, !sender.isStarting else { return }
        if tag == "bars" { sender.source = .bars }
        else if tag == "sync" { sender.source = .syncTest }
        else if tag == "file" { showMediaImporter = true }
        else if tag.hasPrefix("cam:") { sender.source = .camera(String(tag.dropFirst(4))) }
    }

    func toggleSending() {
        if sender.isSending { sender.stop() } else if !sender.isStarting { Task { await sender.start() } }
    }

    /// Importiert SDP-Dateien. Video- und Audio-SDPs werden zu einer Quelle
    /// zusammengefasst; der Editor zeigt das Ergebnis zur Kontrolle.
    func importFiles(_ urls: [URL]) {
        var texts: [(name: String, text: String)] = []
        for u in urls {
            let access = u.startAccessingSecurityScopedResource()
            defer { if access { u.stopAccessingSecurityScopedResource() } }
            if let t = (try? String(contentsOf: u, encoding: .utf8)) ?? (try? String(contentsOf: u, encoding: .isoLatin1)) {
                texts.append((name: u.deletingPathExtension().lastPathComponent, text: t))
            }
        }
        guard !texts.isEmpty else {
            alert = "Die Datei konnte nicht gelesen werden."
            return
        }
        importTexts(texts)
    }

    func importTexts(_ texts: [(name: String, text: String)]) {
        var src = SavedSource(name: texts.first?.name ?? "Neue Quelle", origin: .sdp)
        var nonSDP: [String] = []
        for (name, t) in texts {
            guard SDPText.looksLikeSDP(t) else { nonSDP.append(name); continue }
            for sec in SDPText.sections(t) {
                switch sec.kind {
                case .video where src.videoSDP == nil: src.videoSDP = sec.text
                case .audio where src.audioSDP == nil: src.audioSDP = sec.text
                case .data where src.dataSDP == nil: src.dataSDP = sec.text
                default: break
                }
            }
        }
        if src.videoSDP == nil && src.audioSDP == nil {
            alert = nonSDP.isEmpty ? "Keine Video- oder Audiobeschreibung gefunden." : "„\(nonSDP.joined(separator: "“, „"))“ ist keine SDP-Datei."
            return
        }
        if let v = src.videoSDP, let first = SDPMedia.parse(v).media.first, !first.sessionName.isEmpty, texts.count > 1 {
            src.name = first.sessionName
        }
        editor = EditorRequest(source: src, isNew: true)
    }

    func pasteSDP() {
        guard let t = NSPasteboard.general.string(forType: .string), !t.isEmpty else {
            alert = "Die Zwischenablage enthält keinen Text."
            return
        }
        importTexts([("Eingefügte Quelle", t)])
    }
}
