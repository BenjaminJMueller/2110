import AppKit
import ST2110Core
import ST2110Kit
import SwiftUI

/// Bildschirmfoto- und Funktionsdurchlauf (`2110 Studio --render-screenshots DIR`):
/// spielt die wichtigsten Abläufe durch, speichert Fenster als PNG und
/// schreibt einen Bericht. Läuft im macOS-CI; dient der Usability-Prüfung und
/// der Webseite.
@MainActor
enum SnapshotRunner {
    static var outputDir: URL?
    private static var report = ""

    static func run(model: AppModel, dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        log("2110 Studio \(model.appVersion), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        await wait(2)
        if let w = mainWindow { w.setContentSize(NSSize(width: 1440, height: 900)); w.center() }

        for (ap, name) in [(1, "hell"), (2, "dunkel")] {
            model.settings.appearance = ap
            for p in 0..<ExplainerView.pageCount {
                model.explainerPage = p
                model.showOnboarding = true
                await wait(1.2)
                shotSheet("erklaerung-\(p + 1)-\(name)")
            }
            model.showOnboarding = false
            await wait(0.6)
        }
        model.finishOnboarding()

        // Leerer Zustand und Einstellungen
        model.settings.appearance = 1
        await wait(0.8)
        shot("empfangen-leer-hell")
        model.mode = .analyze
        await wait(0.8)
        shot("analysieren-leer-hell")
        model.mode = .receive
        await shotSettings(model)

        // Empfang: Demo
        for (ap, name) in [(2, "dunkel"), (1, "hell")] {
            model.settings.appearance = ap
            model.mode = .receive
            if model.selection != .demo { model.selection = .demo } else if !model.player.isActive { model.activate(.demo) }
            await wait(3)
            shot("empfangen-demo-\(name)")
        }
        model.inspectorShown = true
        await wait(1)
        shot("empfangen-demo-diagnose-hell")
        model.inspectorShown = false

        // Videoskope und Untertitel
        for (ap, name) in [(1, "hell"), (2, "dunkel")] {
            model.settings.appearance = ap
            model.settings.scopes = [.waveform, .parade, .vector]
            model.settings.showCaptions = true
            await wait(3)
            shot("empfangen-videoskope-\(name)")
        }
        model.settings.scopes = ScopeKind.allCases
        model.inspectorShown = true
        await wait(2)
        shot("empfangen-videoskope-alle-dunkel")
        if let a = model.player.anc { log("Zusatzdaten: Timecode \(a.timecode ?? "–"), \(a.afd ?? "–"), Untertitel \(a.captions ?? "–")") } else { log("Zusatzdaten: keine") }
        model.inspectorShown = false
        model.settings.scopes = []
        model.settings.showCaptions = false
        model.player.stop()

        // Senden (Unicast über Loopback, damit kein Netz nötig ist)
        let s = model.sender
        s.source = .bars
        s.format = .p1080_25
        s.audioChannels = 2
        s.videoAddress = "127.0.0.1"
        s.audioAddress = "127.0.0.1"
        s.port = 47100
        s.audioPort = 47102
        s.usePTP = false
        s.announceNMOS = true
        model.mode = .send
        // Bilder der Webseite: eingerichtet, kurz vor dem Start. Laufend zeigt die Seite auf
        // dem virtuellen CI-Mac verspätete Pakete (Zeitgeber zu ungenau), das wäre irreführend.
        model.settings.appearance = 1
        await wait(1)
        shot("senden-hell")
        model.settings.appearance = 2
        await wait(0.8)
        shot("senden-dunkel")
        await s.start()
        await wait(3)
        shot("senden-aktiv-dunkel")
        if let st = s.stats { log(String(format: "Sender: %llu Bilder, %.0f Mbit/s, verspätet %llu, Fehler %llu %@", st.frames_sent, st.video_mbps, st.late_packets, st.send_errors, cString(st.last_error))) }
        if let m = s.message { log("Sender-Meldung: \(m)") }

        s.faultLoss = 0.5
        s.faultAudioOffset = 80
        await wait(2)
        shot("senden-fehler-dunkel")
        if let st = s.stats { log("Fehlersimulation: ausgelassen Video \(st.dropped_video), Audio \(st.dropped_audio)") }
        s.faultLoss = 0
        s.faultAudioOffset = 0

        // Eigenen Strom empfangen
        var src = SavedSource(name: "Eigener 2110-Studio-Strom (Loopback)", origin: .sdp, videoSDP: s.videoSDP, audioSDP: s.audioSDP)
        src.id = UUID()
        model.upsert(src)
        model.mode = .receive
        model.selection = .saved(src.id)
        await wait(6)
        shot("empfangen-eigener-strom-dunkel")
        if let st = model.player.stats {
            log(String(format: "Empfang: Zustand %@, %.3f B/s, %d×%d, Pakete %llu, verloren %llu, gezeigt %llu, Audio %llu, Sync n=%llu Ø %+.2f ms",
                       String(cString: st_state_name(st.state)), st.v_fps_measured, st.v_width_seen, st.v_height_seen,
                       st.v_packets, st.v_lost, st.v_frames_rendered, st.a_packets, st.sync_measurements, st.sync_offset_avg_ms))
        } else {
            log("Empfang: keine Statistik")
        }
        model.inspectorShown = true
        await wait(1.5)
        shot("empfangen-diagnose-dunkel")
        model.inspectorShown = false
        await wait(0.5)

        // Bild im Fenster, im Vollbild und auf der Bildschirmausgabe: wirklich sichtbar?
        if let w = mainWindow {
            log(String(format: "Helligkeit Fenster: %.3f", brightness(window: w)))
            model.toggleFullScreen()
            await wait(4)
            log("Vollbild aktiv: \(model.isFullScreen)")
            if let fw = mainWindow {
                log(String(format: "Helligkeit Vollbild: %.3f", brightness(window: fw)))
                save(fw, "vollbild")
            }
            model.toggleFullScreen()
            await wait(3)
            model.output.refresh()
            if let d = model.output.displays.first {
                model.showOutput(on: d.id)
                await wait(3)
                log(String(format: "Helligkeit Ausgabe (%@): %.3f", d.name, brightness(screen: d.id)))
                log("Ausgabe: " + model.output.debugSummary)
                if let n = model.output.windowNumber {
                    log(String(format: "Helligkeit Ausgabefenster: %.3f", brightness(args: ["-x", "-o", "-l", String(n)])))
                }
                log("Hauptbild: " + model.player.renderer.debugSummary)
                saveScreen(d.id, "ausgabe")
                model.output.hide()
                await wait(1)
            } else {
                log("Ausgabe: kein Bildschirm")
            }
        }

        // Aufzeichnen und analysieren
        model.recordAndAnalyze(seconds: 4)
        for _ in 0..<60 where model.analysis.entries.isEmpty || model.analysis.busyFile != nil { await wait(1) }
        s.stop()
        model.player.stop()
        logAnalysis(model, "Analyse")

        // Für die Webseite: idealer Beispielmitschnitt (scripts/make-demo-capture.py) statt der
        // Loopback-Aufnahme, deren Zeitverhalten auf einem ausgelasteten CI-Rechner schwankt.
        if let demo = ProcessInfo.processInfo.environment["ST2110_DEMO_CAPTURE"],
           FileManager.default.fileExists(atPath: demo) {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(tr("Beispielmitschnitt.pcap"))
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.copyItem(at: URL(fileURLWithPath: demo), to: url)
            for e in model.analysis.entries { model.analysis.remove(e.id) }
            model.analysis.open(url)
            for _ in 0..<120 where model.analysis.entries.isEmpty || model.analysis.busyFile != nil { await wait(1) }
            logAnalysis(model, "Beispielmitschnitt")
        }

        model.mode = .analyze
        await wait(1.5)
        shot("analysieren-dunkel")
        model.settings.appearance = 1
        await wait(0.8)
        shot("analysieren-hell")
        if let key = model.analysis.selected?.report?.defaultSelection {
            model.analysis.selectedStream = key
            await wait(0.8)
            shot("analysieren-strom-hell")
            model.settings.appearance = 2
            await wait(0.8)
            shot("analysieren-strom-dunkel")
            model.settings.appearance = 1
        }
        model.analysis.selectedStream = AnalysisModel.network
        await wait(0.8)
        shot("analysieren-netz-hell")

        // Vergleich: Beispielmitschnitt mit demselben Bild, zwei Bilder später
        if let demo = ProcessInfo.processInfo.environment["ST2110_COMPARE_CAPTURE"], FileManager.default.fileExists(atPath: demo) {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(tr("Vor und nach dem Gerät.pcap"))
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.copyItem(at: URL(fileURLWithPath: demo), to: url)
            model.analysis.open(url)
            let n = model.analysis.entries.count
            for _ in 0..<120 where model.analysis.entries.count == n || model.analysis.busyFile != nil { await wait(1) }
            logAnalysis(model, "Vergleichsmitschnitt")
            for (ap, name) in [(1, "hell"), (2, "dunkel")] {
                model.settings.appearance = ap
                await wait(0.5)
                if ap == 1 { shot("analysieren-vergleich-uebersicht-hell") }
                model.analysis.selectedStream = AnalysisModel.compare
                for _ in 0..<60 where model.analysis.selected?.comparison?.result == nil && model.analysis.selected?.comparison?.error == nil { await wait(0.5) }
                await wait(1)
                shot("analysieren-vergleich-\(name)")
            }
            let c = model.analysis.selected?.comparison
            log("Vergleich: " + (c?.result?.findings.map(\.text).joined(separator: " | ") ?? c?.error ?? "kein Ergebnis"))
        }

        model.mode = .receive
        model.settings.appearance = 0
        try? report.write(to: dir.appendingPathComponent("bericht.txt"), atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }

    private static func logAnalysis(_ model: AppModel, _ label: String) {
        if let r = model.analysis.selected?.report {
            for st in r.streams {
                log("\(label): \(st.kindTitle) \(st.summary) \(st.destination), Pakete \(st.packets), verloren \(st.lost), Befunde: \(st.findings.map(\.text).joined(separator: " | "))")
            }
        } else {
            log("\(label): \(model.analysis.selected?.error ?? "kein Ergebnis")")
        }
    }

    /// Mittlere Helligkeit (0…1) eines Fensters bzw. Bildschirms laut Window Server.
    private static func brightness(window w: NSWindow) -> Double {
        brightness(args: ["-x", "-o", "-l", String(w.windowNumber)])
    }

    private static func brightness(screen id: CGDirectDisplayID) -> Double {
        let index = NSScreen.screens.firstIndex { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id } ?? 0
        return brightness(args: ["-x", "-D", String(index + 1)])
    }

    private static func saveScreen(_ id: CGDirectDisplayID, _ name: String) {
        guard let dir = outputDir else { return }
        let index = NSScreen.screens.firstIndex { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id } ?? 0
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-D", String(index + 1), dir.appendingPathComponent("\(name).png").path]
        if (try? p.run()) != nil { p.waitUntilExit(); log("Bild: \(name).png (Bildschirm)") }
    }

    private static func brightness(args: [String]) -> Double {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hell-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = args + [url.path]
        guard (try? p.run()) != nil else { return -1 }
        p.waitUntilExit()
        guard let img = NSImage(contentsOf: url), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return -1 }
        let w = 64, h = 36
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return -1 }
        var sum = 0.0
        for i in stride(from: 0, to: px.count, by: 4) {
            sum += 0.2126 * Double(px[i]) + 0.7152 * Double(px[i + 1]) + 0.0722 * Double(px[i + 2])
        }
        return sum / Double(w * h) / 255
    }

    private static var mainWindow: NSWindow? { NSApp.windows.first { $0.isVisible && $0.sheetParent == nil && $0.className.contains("AppKitWindow") } ?? NSApp.windows.first { $0.isVisible && $0.sheetParent == nil } }

    private static func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    private static func log(_ s: String) {
        report += s + "\n"
        print(s)
    }

    /// Einstellungen in einem eigenen Fenster aufnehmen, ein Bild je Bereich.
    private static func shotSettings(_ model: AppModel) async {
        let before = UserDefaults.standard.string(forKey: SettingsTab.key)
        let w = NSWindow(contentViewController: NSHostingController(rootView: AdvancedSettingsView().environment(model)))
        w.isReleasedWhenClosed = false
        w.title = tr("Einstellungen")
        w.center()
        w.makeKeyAndOrderFront(nil)
        for t in [SettingsTab.general, .network, .sync, .audio, .nmos, .about] {
            UserDefaults.standard.set(t.rawValue, forKey: SettingsTab.key)
            await wait(0.8)
            save(w, "einstellungen-\(t.rawValue)-hell")
        }
        w.close()
        UserDefaults.standard.set(before, forKey: SettingsTab.key)
        mainWindow?.makeKeyAndOrderFront(nil)
        await wait(0.4)
    }

    private static func shot(_ name: String) {
        guard let w = mainWindow else { log("Kein Fenster für \(name)"); return }
        save(w, name)
    }

    private static func shotSheet(_ name: String) {
        guard let w = mainWindow?.attachedSheet ?? NSApp.windows.first(where: { $0.sheetParent != nil }) else { log("Kein Blatt für \(name)"); return }
        save(w, name)
    }

    private static func save(_ w: NSWindow, _ name: String) {
        guard let view = w.contentView?.superview ?? w.contentView, let dir = outputDir else { return }
        view.layoutSubtreeIfNeeded()
        // Bevorzugt das Systemwerkzeug: nimmt das Fenster so auf, wie der Window Server
        // es zeigt (Liquid Glass, Metal, Schatten). cacheDisplay ist nur der Rückfall.
        let url = dir.appendingPathComponent("\(name).png")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l", String(w.windowNumber), url.path]
        if (try? p.run()) != nil {
            p.waitUntilExit()
            if p.terminationStatus == 0, let img = NSImage(contentsOf: url), img.size.width > 0 {
                log("Bild: \(name).png (\(Int(img.size.width))×\(Int(img.size.height)), screencapture)")
                return
            }
        }
        let rect = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: rect) else { return }
        view.cacheDisplay(in: rect, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: dir.appendingPathComponent("\(name).png"))
            log("Bild: \(name).png (\(Int(rect.width))×\(Int(rect.height)))")
        }
    }
}
