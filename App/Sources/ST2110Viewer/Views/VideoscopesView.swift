import ST2110Core
import SwiftUI

/// Videoskope neben dem laufenden Bild. Gemessen wird im empfangenen Signal
/// (10 Bit YCbCr), nicht im für den Bildschirm umgerechneten Bild.
enum ScopeKind: Int, Codable, CaseIterable, Identifiable {
    case waveform = 0, parade = 1, vector = 2, histogram = 3
    var id: Int { rawValue }

    var title: String {
        switch self {
        case .waveform: return "Waveform"
        case .parade: return "RGB-Parade"
        case .vector: return "Vektorskop"
        case .histogram: return "Histogramm"
        }
    }

    var info: String {
        switch self {
        case .waveform: return "Helligkeit (Y) über die Bildbreite. 0 % ist Schwarz, 100 % ist Weiß."
        case .parade: return "Rot, Grün und Blau nebeneinander, jeweils über die Bildbreite. Unterschiedliche Höhen in einer grauen Fläche zeigen einen Farbstich."
        case .vector: return "Farbart: Die Richtung vom Mittelpunkt zeigt den Farbton, der Abstand die Sättigung. Farbbalken mit 75 % treffen die Kästchen, Grau liegt in der Mitte."
        case .histogram: return "Häufigkeit der Werte von Rot, Grün und Blau. Links Schwarz, rechts Weiß."
        }
    }

    /// Größe des berechneten Messbilds
    var pixels: (Int, Int) { self == .vector ? (400, 400) : (640, 320) }
    var core: st_scope_kind { st_scope_kind(rawValue: UInt32(rawValue)) }
}

/// Berechnet die Messbilder abseits des Hauptthreads aus dem neuesten Bild.
final class ScopeWorker: @unchecked Sendable {
    struct Result {
        var images: [ScopeKind: CGImage] = [:]
        var yMin = 0.0, yMax = 0.0      // in Prozent
        var gamut = 0.0
        var fullRange = false
        var targets: [CGPoint] = []     // R, Mg, B, Cy, G, Yl in 0…1
    }

    private let queue = DispatchQueue(label: "st2110.scopes", qos: .utility)
    private var pixels: [UInt8] = []
    private var serial: UInt64 = 0
    private var lastKinds: [ScopeKind] = []

    /// nil, wenn seit dem letzten Aufruf kein neues Bild kam.
    func render(_ sink: VideoFrameSink, kinds: [ScopeKind]) async -> Result? {
        await withCheckedContinuation { c in
            queue.async { c.resume(returning: self.compute(sink, kinds)) }
        }
    }

    private func compute(_ sink: VideoFrameSink, _ kinds: [ScopeKind]) -> Result? {
        if kinds != lastKinds { serial = 0; lastKinds = kinds }
        guard let f = sink.copyLatest(after: serial, into: &pixels) else { return nil }
        serial = f.serial
        var r = Result()
        r.fullRange = f.fullRange
        pixels.withUnsafeBufferPointer { buf in
            var v = st_video_frame()
            v.data = buf.baseAddress
            v.size = buf.count
            v.width = Int32(f.width)
            v.height = Int32(f.height)
            v.stride = Int32(f.stride)
            v.pixfmt = st_pixfmt(rawValue: f.pixfmt)
            v.colorimetry_bt601 = f.bt601 ? 1 : 0
            v.full_range = f.fullRange ? 1 : 0
            for k in kinds {
                let (w, h) = k.pixels
                var out = [UInt8](repeating: 0, count: w * h * 4)
                if st_scope_render(k.core, &v, &out, Int32(w), Int32(h)) == 0 { r.images[k] = Self.image(out, w, h) }
            }
            var lo: Int32 = 0, hi: Int32 = 0, g = 0.0
            st_scope_levels(&v, &lo, &hi, &g)
            r.yMin = Self.percent(Int(lo), full: f.fullRange)
            r.yMax = Self.percent(Int(hi), full: f.fullRange)
            r.gamut = g
        }
        var t = [Float](repeating: 0, count: 12)
        st_scope_targets(f.bt601 ? 1 : 0, &t)
        r.targets = (0..<6).map { CGPoint(x: Double(t[$0 * 2]) / 1023, y: 1 - Double(t[$0 * 2 + 1]) / 1023) }
        return r
    }

    private static func percent(_ v: Int, full: Bool) -> Double {
        full ? Double(v) / 1023 * 100 : (Double(v) - 64) / 876 * 100
    }

    private static func image(_ px: [UInt8], _ w: Int, _ h: Int) -> CGImage? {
        guard let p = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: p, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// Leiste mit den gewählten Videoskopen unter dem Bild.
struct VideoscopesView: View {
    @Environment(AppModel.self) private var model
    @State private var worker = ScopeWorker()
    @State private var result = ScopeWorker.Result()

    static let height: CGFloat = 212

    var body: some View {
        let kinds = model.settings.scopes
        VStack(spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                ForEach(kinds) { k in
                    ScopeTile(kind: k, result: result)
                }
            }
            if result.images.isEmpty == false {
                HStack(spacing: 14) {
                    Text(tr(String(format: "Y %.1f bis %.1f %%", locale: .current, result.yMin, result.yMax)))
                    HStack(spacing: 4) {
                        if result.gamut >= 1 { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                        Text(tr(String(format: "Außerhalb RGB: %.1f %%", locale: .current, result.gamut)))
                        InfoButton(text: "Anteil der Bildpunkte, die umgerechnet unter 0 % oder über 100 % Rot, Grün oder Blau liegen. Solche Farben lassen sich nicht korrekt darstellen.")
                    }
                    Spacer()
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
        .frame(height: Self.height)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color(white: 0.07))
        .environment(\.colorScheme, .dark)
        .task(id: kinds) {
            while !Task.isCancelled {
                if let r = await worker.render(model.player.sink, kinds: kinds), !Task.isCancelled {
                    result = r
                } else if model.player.sink.secondsSinceLastFrame > 2, !result.images.isEmpty {
                    result = ScopeWorker.Result()
                }
                try? await Task.sleep(nanoseconds: 80_000_000)
            }
        }
    }
}

private struct ScopeTile: View {
    let kind: ScopeKind
    let result: ScopeWorker.Result

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(tr(kind.title)).font(.caption.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                InfoButton(text: kind.info)
            }
            Group {
                if kind == .vector {
                    plot.aspectRatio(1, contentMode: .fit)
                } else {
                    plot.padding(.leading, kind == .histogram ? 0 : 24)
                }
            }
            .padding(.bottom, kind == .histogram ? 13 : 0)
        }
        .frame(maxWidth: kind == .vector ? nil : .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(tr(kind.title))
    }

    private var plot: some View {
        ZStack {
            Color.black
            if let i = result.images[kind] {
                Image(decorative: i, scale: 1).resizable().interpolation(.medium)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay {
            // Zeichnet über den Rand hinaus: Beschriftung steht neben dem Messbild
            Canvas { ctx, size in
                switch kind {
                case .vector: vectorGraticule(ctx, size)
                case .histogram: percentLines(ctx, size, horizontal: true)
                default: percentLines(ctx, size, horizontal: false)
                }
            }
            .padding(.leading, kind == .waveform || kind == .parade ? -24 : 0)
            .padding(.bottom, kind == .histogram ? -13 : 0)
            .allowsHitTesting(false)
        }
    }

    /// Lage eines Prozentwerts auf der Skala 0…1023. RGB ist immer auf 64…940 bezogen,
    /// Y folgt dem Wertebereich des Signals.
    private func position(_ percent: Double) -> CGFloat {
        let full = kind == .waveform && result.fullRange
        return CGFloat(full ? percent / 100 : (64 + 8.76 * percent) / 1023)
    }

    private func label(_ s: String) -> Text {
        Text(verbatim: s).font(.system(size: 9, weight: .medium).monospacedDigit()).foregroundStyle(Color.white.opacity(0.6))
    }

    private func percentLines(_ ctx: GraphicsContext, _ size: CGSize, horizontal: Bool) {
        let x0: CGFloat = horizontal ? 0 : 24
        let h = size.height - (horizontal ? 13 : 0)
        for p in [0, 25, 50, 75, 100] {
            let strong = p == 0 || p == 100
            var line = Path()
            if horizontal {
                let x = size.width * position(Double(p))
                line.move(to: CGPoint(x: x, y: 0))
                line.addLine(to: CGPoint(x: x, y: h))
                ctx.draw(label("\(p)"), at: CGPoint(x: x, y: size.height), anchor: .bottom)
            } else {
                let y = h * (1 - position(Double(p)))
                line.move(to: CGPoint(x: x0, y: y))
                line.addLine(to: CGPoint(x: size.width, y: y))
                ctx.draw(label("\(p)"), at: CGPoint(x: x0 - 4, y: y), anchor: .trailing)
            }
            ctx.stroke(line, with: .color(.white.opacity(strong ? 0.4 : 0.15)), lineWidth: strong ? 1 : 0.5)
        }
        if kind == .parade {
            for i in 1...2 {
                var line = Path()
                let x = x0 + (size.width - x0) * CGFloat(i) / 3
                line.move(to: CGPoint(x: x, y: 0))
                line.addLine(to: CGPoint(x: x, y: h))
                ctx.stroke(line, with: .color(.white.opacity(0.25)), lineWidth: 0.5)
            }
        }
    }

    private func vectorGraticule(_ ctx: GraphicsContext, _ size: CGSize) {
        let r = CGRect(origin: .zero, size: size)
        let c = CGPoint(x: r.midX, y: r.midY)
        var cross = Path()
        cross.move(to: CGPoint(x: c.x, y: 0)); cross.addLine(to: CGPoint(x: c.x, y: size.height))
        cross.move(to: CGPoint(x: 0, y: c.y)); cross.addLine(to: CGPoint(x: size.width, y: c.y))
        ctx.stroke(cross, with: .color(.white.opacity(0.2)), lineWidth: 0.5)
        let radius = size.width * 448 / 1023
        ctx.stroke(Path(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2)),
                   with: .color(.white.opacity(0.25)), lineWidth: 0.5)
        for (p, name) in zip(result.targets, ["R", "Mg", "B", "Cy", "G", "Yl"]) {
            let q = CGPoint(x: p.x * size.width, y: p.y * size.height)
            ctx.stroke(Path(CGRect(x: q.x - 5, y: q.y - 5, width: 10, height: 10)), with: .color(.white.opacity(0.6)), lineWidth: 1)
            let out: CGFloat = q.x >= c.x ? 1 : -1
            ctx.draw(label(name), at: CGPoint(x: q.x + out * 8, y: q.y), anchor: out > 0 ? .leading : .trailing)
        }
    }
}

/// Auswahl der Videoskope in der Bedienleiste
struct ScopeMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            ScopeToggles()
        } label: {
            Image(systemName: "waveform.path")
        }
        .controlMenuStyle(indicator: false)
        .fixedSize()
        .help("Videoskope ein- und ausblenden")
        .accessibilityLabel("Videoskope")
    }
}

/// Schalter je Videoskop, für Bedienleiste und Menüleiste
struct ScopeToggles: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ForEach(ScopeKind.allCases) { k in
            Toggle(tr(k.title), isOn: Binding(get: { model.settings.scopes.contains(k) },
                                              set: { model.setScope(k, shown: $0) }))
        }
        Divider()
        Button("Alle ausblenden") { model.settings.scopes = [] }
            .disabled(model.settings.scopes.isEmpty)
    }
}
