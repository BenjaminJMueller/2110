import AppKit
import ST2110Core
import SwiftUI

/// Einstieg: „--selftest“ prüft ohne Oberfläche die eingebettete
/// Medienkomponente (für Abnahme und CI), sonst startet die App.
@main
enum Entry {
    static func main() {
        if CommandLine.arguments.contains("--selftest") {
            GStreamerEnvironment.setUp()
            if let e = GStreamerEnvironment.initError {
                print("FEHLER \(e)")
                exit(1)
            }
            var out = [CChar](repeating: 0, count: 16384)
            let fails = st_selftest(5, GStreamerEnvironment.bundled ? 1 : 0, &out, out.count)
            print(String(cString: out), terminator: "")
            print("Bundle: \(GStreamerEnvironment.bundled ? "eingebettetes GStreamer" : "Entwicklungsumgebung")")
            exit(fails == 0 ? 0 : 1)
        }
        if let i = CommandLine.arguments.firstIndex(of: "--render-screenshots"), i + 1 < CommandLine.arguments.count {
            SnapshotRunner.outputDir = URL(fileURLWithPath: CommandLine.arguments[i + 1])
        }
        ViewerApp.main()
    }
}

struct ViewerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("2110 Studio", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 960, minHeight: 600)
        }
        .defaultSize(width: 1400, height: 860)
        .commands { AppCommands(model: model) }

        Window("Über 2110 Studio", id: "about") {
            AboutView().environment(model)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .defaultPosition(.center)

        Settings {
            AdvancedSettingsView()
                .environment(model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct AppCommands: Commands {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("Über 2110 Studio") { openWindow(id: "about") }
            Button("Nach Updates suchen …") { model.updates.checkNow() }
                .disabled(!model.updates.available)
        }
        CommandGroup(replacing: .newItem) {
            Button("Neue Quelle …") { model.newSource() }
                .keyboardShortcut("n")
            Button("SDP-Datei öffnen …") { model.showImporter = true }
                .keyboardShortcut("o")
            Button("SDP aus Zwischenablage einfügen") { model.pasteSDP() }
                .keyboardShortcut("v", modifiers: [.command, .shift])
            Button("Mitschnitt öffnen …") { model.openCapture() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Divider()
            Button("Manuelle Eingabe (Experte) …") { model.showManualEntry = true }
            Button("NMOS-Gerät per Adresse hinzufügen …") { model.showAddNode = true }
        }
        CommandGroup(after: .sidebar) {
            Button("Empfangen") { model.mode = .receive }.keyboardShortcut("1", modifiers: [.command])
            Button("Senden") { model.mode = .send }.keyboardShortcut("2", modifiers: [.command])
            Button("Analysieren") { model.mode = .analyze }.keyboardShortcut("3", modifiers: [.command])
            Divider()
        }
        CommandMenu("Wiedergabe") {
            // ⌘↩ gilt für den sichtbaren Bereich: Empfang oder Senden
            if model.mode == .send {
                Button(tr(model.sender.isSending ? "Senden beenden" : "Senden starten")) { model.toggleSending() }
                    .keyboardShortcut(.return, modifiers: [.command])
                    .disabled(model.sender.isStarting)
            } else {
                Button(tr(model.player.isActive ? "Stopp" : "Start")) { model.togglePlay() }
                    .keyboardShortcut(.return, modifiers: [.command])
            }
            Button("Demo: Testbild und Testton") {
                model.mode = .receive
                if model.selection == .demo { model.activate(.demo) } else { model.selection = .demo }
            }
            Divider()
            Button(tr(model.settings.muted ? "Ton einschalten" : "Stummschalten")) {
                model.settings.muted.toggle()
                model.player.setMute(model.settings.muted)
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])
            Button("Lauter") {
                model.settings.volume = min(1.5, model.settings.volume + 0.1)
                model.player.setVolume(model.settings.volume)
            }
            .keyboardShortcut(.upArrow, modifiers: [.command])
            Button("Leiser") {
                model.settings.volume = max(0, model.settings.volume - 0.1)
                model.player.setVolume(model.settings.volume)
            }
            .keyboardShortcut(.downArrow, modifiers: [.command])
            Button("Nächstes Kanalpaar") { model.player.nextPair(1) }
                .keyboardShortcut("]", modifiers: [.command])
            Button("Vorheriges Kanalpaar") { model.player.nextPair(-1) }
                .keyboardShortcut("[", modifiers: [.command])
            Divider()
            Button(tr(model.inspectorShown ? "Diagnose ausblenden" : "Diagnose einblenden")) { model.inspectorShown.toggle() }
                .keyboardShortcut("i", modifiers: [.command])
            Menu("Videoskope") { ScopeToggles().environment(model) }
            Toggle("Untertitel im Bild", isOn: Binding(get: { model.settings.showCaptions }, set: { model.settings.showCaptions = $0 }))
            Button("Vollbild") { model.toggleFullScreen() }
                .keyboardShortcut("f", modifiers: [.command, .control])
            Button(tr(model.output.isActive ? "Ausgabe auf zweitem Bildschirm beenden" : "Ausgabe auf zweitem Bildschirm")) { model.toggleOutput() }
                .keyboardShortcut("b", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .help) {
            Button("So funktioniert ST 2110") { model.explainerPage = 1; model.showOnboarding = true }
            Button("Erste Schritte und Berechtigungen") { model.explainerPage = ExplainerView.pageCount - 1; model.showOnboarding = true }
        }
    }
}
