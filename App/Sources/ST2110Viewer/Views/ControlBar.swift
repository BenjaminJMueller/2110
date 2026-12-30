import AppKit
import ST2110Core
import SwiftUI

struct ControlBar: View {
    @Environment(AppModel.self) private var model
    /// Verfügbare Breite; bei schmalem Fenster treten Nebensächliches zurück,
    /// statt die Seitenleisten aus dem Fenster zu drücken.
    @State private var width: CGFloat = 1000

    var body: some View {
        @Bindable var model = model
        let p = model.player
        GlassGroup(spacing: 10) {
            VStack(spacing: 8) {
                if p.channelCount > 0 {
                    LevelMeters(levels: p.levels, channels: p.channelCount, left: p.monitorLeft, right: p.monitorRight)
                        .frame(height: LevelMeters.height(channels: p.channelCount))
                        .padding(.horizontal, 2)
                }
                HStack(spacing: 12) {
                    Button {
                        model.togglePlay()
                    } label: {
                        Label(tr(p.isActive ? "Stopp" : "Start"), systemImage: p.isActive ? "stop.fill" : "play.fill")
                            .contentTransition(.symbolEffect(.replace))
                            .frame(minWidth: 76)
                    }
                    .controlButtonStyle(prominent: !p.isActive)
                    .disabled(p.current == nil && model.selection == nil)
                    .help(tr(p.isActive ? "Wiedergabe stoppen (Leertaste)" : "Wiedergabe starten (Leertaste)"))

                    StatusPill(dotOnly: width < 560)

                    if width >= 620, let t = p.anc?.timecode, p.isActive {
                        Text(verbatim: t).font(.callout.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
                            .help("Timecode aus den Zusatzdaten (ST 2110-40)")
                            .accessibilityLabel("Timecode")
                            .accessibilityValue(t)
                    }

                    Spacer(minLength: 8)

                    MonitorPicker()

                    Button {
                        model.settings.muted.toggle()
                        p.setMute(model.settings.muted)
                    } label: {
                        Image(systemName: model.settings.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 18, height: 18)
                    }
                    .iconButtonStyle()
                    .accessibilityLabel(tr(model.settings.muted ? "Stummschaltung aufheben" : "Stummschalten"))
                    .help("Stummschalten (M)")

                    if width >= 680 {
                        Slider(value: Binding(get: { model.settings.volume }, set: {
                            model.settings.volume = $0
                            p.setVolume($0)
                        }), in: 0...1.5)
                        .frame(minWidth: 60, maxWidth: 120)
                        .accessibilityLabel("Lautstärke")
                        .accessibilityValue(tr("\(Int(model.settings.volume * 100)) Prozent"))
                        .help(tr("Lautstärke: \(Int((model.settings.volume * 100).rounded())) %"))
                    }

                    if width >= 600 { OutputPicker() }

                    if p.showsVideo && !model.isFullScreen { ScopeMenu() }

                    if p.isActive, p.anc?.hasCaptions == true {
                        Toggle(isOn: Binding(get: { model.settings.showCaptions }, set: { model.settings.showCaptions = $0 })) {
                            Image(systemName: model.settings.showCaptions ? "captions.bubble.fill" : "captions.bubble")
                                .frame(width: 18, height: 18)
                        }
                        .toggleStyle(.button)
                        .iconButtonStyle()
                        .help("Untertitel im Bild zeigen")
                        .accessibilityLabel("Untertitel im Bild zeigen")
                    }

                    Button {
                        model.toggleFullScreen()
                    } label: {
                        Image(systemName: model.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .frame(width: 18, height: 18)
                    }
                    .iconButtonStyle()
                    .accessibilityLabel(tr(model.isFullScreen ? "Vollbild beenden" : "Vollbild"))
                    .help("Vollbild (⌃⌘F)")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .controlSurface(cornerRadius: 22)
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { width = g.size.width }
                    .onChange(of: g.size.width) { _, w in width = w }
            })
        }
    }
}

private struct StatusPill: View {
    @Environment(AppModel.self) private var model
    var dotOnly = false

    var body: some View {
        let (kind, text) = status
        HStack(spacing: 6) {
            StatusIcon(kind: kind).accessibilityHidden(true)
            if !dotOnly { Text(tr(text)).font(.callout).lineLimit(1).truncationMode(.tail) }
        }
        .layoutPriority(-1)
        .help(tr(text))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(tr("Status: \(text)"))
    }

    private var status: (StatusKind, String) {
        let p = model.player
        if p.isDemo && p.isActive { return (.demo, "Demo läuft") }
        if case .failed = p.phase { return (.error, "Nicht abspielbar") }
        if !p.isActive { return (.idle, p.current == nil ? "Keine Quelle" : "Gestoppt") }
        switch p.coreState {
        case ST_STATE_STARTING: return (.waiting, "Verbinde …")
        case ST_STATE_WAITING: return (.waiting, "Warte auf Signal")
        case ST_STATE_STALLED: return (.error, "Signal unterbrochen")
        case ST_STATE_ERROR: return (.error, "Fehler")
        case ST_STATE_RECEIVING:
            guard let s = p.stats else { return (.ok, "Empfang") }
            switch s.sync_active {
            case ST_SYNC_PTP: return (.ok, "Empfang, mit PTP synchronisiert")
            case ST_SYNC_RTP_ALIGNED: return (.ok, "Empfang, zeitlich abgestimmt (ohne PTP)")
            default: return (.note, "Vorschau, nicht lippensynchron")
            }
        default: return (.idle, "–")
        }
    }
}

/// Abhörauswahl: Stereopaare, Einzelkanäle oder freies Paar.
private struct MonitorPicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let p = model.player
        let n = p.channelCount
        Menu {
            if n >= 2 {
                Section("Stereopaar") {
                    ForEach(Array(stride(from: 0, to: n, by: 2)), id: \.self) { i in
                        choice(i + 1 < n ? "Kanäle \(i + 1) + \(i + 2)" : "Kanal \(i + 1)",
                               selected: p.monitorLeft == i && p.monitorRight == (i + 1 < n ? i + 1 : -1)) { p.selectPair(i) }
                    }
                }
            }
            // Bei vielen Kanälen als Untermenü, damit die Liste auf den Bildschirm passt
            if n > 8 {
                Menu("Einzelkanal (auf beiden Seiten)") { singles(n) }
            } else {
                Section("Einzelkanal (auf beiden Seiten)") { singles(n) }
            }
            if n >= 2 {
                Section("Frei wählbares Paar") {
                    Menu("Links") {
                        ForEach(0..<n, id: \.self) { i in choice("Kanal \(i + 1)", selected: p.monitorLeft == i) { p.monitorLeft = i } }
                    }
                    Menu("Rechts") {
                        ForEach(0..<n, id: \.self) { i in choice("Kanal \(i + 1)", selected: p.monitorRight == i) { p.monitorRight = i } }
                    }
                }
            }
        } label: {
            Label(tr(label(n: n)), systemImage: "headphones")
        }
        .controlMenuStyle()
        .fixedSize()
        .disabled(n == 0)
        .help("Abhören: Kanalpaar oder Einzelkanal wählen (⌘[ / ⌘])")
        .accessibilityLabel(tr("Abhörauswahl: \(label(n: n))"))
    }

    private func singles(_ n: Int) -> some View {
        let p = model.player
        return ForEach(0..<n, id: \.self) { i in
            choice("Kanal \(i + 1)", selected: p.monitorLeft == i && p.monitorRight < 0) { p.monitorLeft = i; p.monitorRight = -1 }
        }
    }

    /// Menüeintrag mit Häkchen bei der aktuellen Auswahl
    private func choice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Toggle(tr(title), isOn: Binding(get: { selected }, set: { _ in action() }))
    }

    private func label(n: Int) -> String {
        let p = model.player
        guard n > 0 else { return "Kein Audio" }
        if p.monitorRight < 0 { return "Kanal \(p.monitorLeft + 1)" }
        return "Kanäle \(p.monitorLeft + 1) + \(p.monitorRight + 1)"
    }
}

private struct OutputPicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            Button {
                choose("")
            } label: {
                if model.settings.audioDeviceUID.isEmpty { Label("Systemausgang", systemImage: "checkmark") } else { Text("Systemausgang") }
            }
            Divider()
            ForEach(model.audioDevices.devices) { d in
                Button {
                    choose(d.uid)
                } label: {
                    if model.settings.audioDeviceUID == d.uid { Label(tr(d.name), systemImage: "checkmark") } else { Text(tr(d.name)) }
                }
            }
        } label: {
            Image(systemName: "hifispeaker")
        }
        .controlMenuStyle(indicator: false)
        .fixedSize()
        .help(tr("Audioausgabegerät: \(currentName)"))
        .accessibilityLabel(tr("Audioausgabegerät: \(currentName)"))
    }

    private var currentName: String {
        model.audioDevices.device(uid: model.settings.audioDeviceUID)?.name ?? "Systemausgang"
    }

    private func choose(_ uid: String) {
        guard uid != model.settings.audioDeviceUID else { return }
        model.settings.audioDeviceUID = uid
        // Gerätewechsel erfordert einen Neustart der Audiokette
        if model.player.isActive, let c = model.player.current {
            if model.player.isDemo { model.player.playDemo(settings: model.settings) } else { model.player.play(c, settings: model.settings) }
        }
    }
}

/// Pegelanzeige aller Kanäle in dBFS; abgehörte Kanäle sind umrandet.
/// Farbgrenzen nach EBU R 68: −18 dBFS Referenzpegel, −9 dBFS Höchstpegel.
/// Bis zwei Kanäle liegen die Balken waagerecht, sonst stehen sie nebeneinander.
struct LevelMeters: View {
    let levels: [Float]
    let channels: Int
    let left: Int
    let right: Int

    private struct Zone { let from: CGFloat, to: CGFloat, color: Color }
    private static let floorDB: CGFloat = -60
    private static let zones = [Zone(from: -60, to: -18, color: .green),
                                Zone(from: -18, to: -9, color: .yellow),
                                Zone(from: -9, to: 0, color: .red)]

    static func height(channels: Int) -> CGFloat { channels <= 2 ? CGFloat(channels) * 14 + 12 : 54 }

    var body: some View {
        Canvas { ctx, size in
            if channels <= 2 { drawRows(ctx, size) } else { drawColumns(ctx, size) }
        }
        .help("Spitzenpegel in dBFS. Grün bis −18 (Referenzpegel), gelb bis −9 (Höchstpegel nach EBU R 68), darüber rot.")
        .accessibilityLabel("Pegelanzeige")
        .accessibilityChildren {
            ForEach(0..<channels, id: \.self) { i in
                Rectangle()
                    .accessibilityLabel(tr("Pegel Kanal \(i + 1)\(monitored(i) ? ", wird abgehört" : "")"))
                    .accessibilityValue(tr(level(i) <= -119 ? "kein Signal" : String(format: "%.0f dBFS", Double(level(i)))))
            }
        }
    }

    private func level(_ i: Int) -> CGFloat { i < levels.count ? CGFloat(levels[i]) : -120 }
    private func monitored(_ i: Int) -> Bool { i == left || i == right }

    /// Lage auf der Skala von 0 (−60 dBFS) bis 1 (0 dBFS)
    private static func position(_ db: CGFloat) -> CGFloat { max(0, min(1, (db - floorDB) / -floorDB)) }

    private func label(_ s: String, strong: Bool = false) -> Text {
        Text(verbatim: s)
            .font(.system(size: 9, weight: strong ? .bold : .medium).monospacedDigit())
            .foregroundStyle(strong ? Color.primary : Color.secondary)
    }

    private func scaleText(_ db: CGFloat) -> String { db == 0 ? "0" : "−\(Int(-db))" }

    private func drawRows(_ ctx: GraphicsContext, _ size: CGSize) {
        let x0: CGFloat = 16, w = max(10, size.width - x0)
        for i in 0..<channels {
            let r = CGRect(x: x0, y: CGFloat(i) * 14, width: w, height: 10)
            bar(ctx, r, i, horizontal: true)
            ctx.draw(label("\(i + 1)", strong: monitored(i)), at: CGPoint(x: 0, y: r.midY), anchor: .leading)
        }
        for db in [-60, -50, -40, -30, -18, -9, 0] as [CGFloat] {
            let p = Self.position(db)
            ctx.draw(label(scaleText(db)), at: CGPoint(x: x0 + w * p, y: size.height), anchor: UnitPoint(x: p, y: 1))
        }
    }

    private func drawColumns(_ ctx: GraphicsContext, _ size: CGSize) {
        let n = CGFloat(channels)
        let x0: CGFloat = 24, spacing: CGFloat = channels > 16 ? 2 : 4
        let numbers = channels <= 32
        let h = size.height - (numbers ? 13 : 0)
        let w = min(72, max(3, (size.width - x0 - spacing * (n - 1)) / n))
        for i in 0..<channels {
            let r = CGRect(x: x0 + CGFloat(i) * (w + spacing), y: 0, width: w, height: h)
            bar(ctx, r, i, horizontal: false)
            if numbers {
                ctx.draw(label("\(i + 1)", strong: monitored(i)), at: CGPoint(x: r.midX, y: size.height), anchor: .bottom)
            }
        }
        for db in [-60, -18, 0] as [CGFloat] {
            let p = 1 - Self.position(db)
            ctx.draw(label(scaleText(db)), at: CGPoint(x: x0 - 6, y: h * p), anchor: UnitPoint(x: 1, y: p))
        }
    }

    private func bar(_ ctx: GraphicsContext, _ r: CGRect, _ i: Int, horizontal: Bool) {
        let shape = Path(roundedRect: r, cornerRadius: 3, style: .continuous)
        ctx.fill(shape, with: .color(.primary.opacity(monitored(i) ? 0.16 : 0.07)))
        var inner = ctx
        inner.clip(to: shape)
        func span(_ a: CGFloat, _ b: CGFloat) -> CGRect {
            horizontal ? CGRect(x: r.minX + r.width * a, y: r.minY, width: r.width * (b - a), height: r.height)
                : CGRect(x: r.minX, y: r.maxY - r.height * b, width: r.width, height: r.height * (b - a))
        }
        let top = Self.position(level(i))
        for z in Self.zones {
            let a = Self.position(z.from), b = min(Self.position(z.to), top)
            if b > a { inner.fill(Path(span(a, b)), with: .color(z.color)) }
        }
        // Marken bei −18 und −9 dBFS
        for db in [-18, -9] as [CGFloat] {
            let p = Self.position(db)
            var mark = span(p, p)
            if horizontal { mark.size.width = 1 } else { mark.size.height = 1 }
            inner.fill(Path(mark), with: .color(.primary.opacity(0.3)))
        }
        if monitored(i) {
            ctx.stroke(Path(roundedRect: r.insetBy(dx: 0.75, dy: 0.75), cornerRadius: 2.5, style: .continuous),
                       with: .color(.accentColor), lineWidth: 1.5)
        }
    }
}
