import Foundation

/// Ergebnis des Vergleichs zweier Ströme (JSON aus st_compare_streams):
/// Laufzeit von A nach B und Unterschiede im Inhalt.
public struct StreamComparison: Decodable, Equatable, Sendable {
    public struct Series: Decodable, Equatable, Sendable { public let t: [Double]; public let v: [Double?] }
    public struct Finding: Equatable, Hashable, Sendable {
        public let level: Int       // 0 in Ordnung, 1 Hinweis, 2 Fehler
        public let text: String
    }

    public let kind: String
    public let ambiguous: Bool
    public let unrelated: Bool
    public let delay_avg_ms: Double?
    public let rtp_delta_ms: Double?
    public let lost_a: Int
    public let lost_b: Int
    public let identical: Int
    // Video
    public let repeating: Bool?
    public let pairs: Int?
    public let missing: Int?
    public let rtp_constant: Bool?
    public let same_size: Bool?
    public let frame_ms: Double?
    public let delay_min_ms: Double?
    public let delay_max_ms: Double?
    public let luma_diff_percent: Double?
    public let luma_diff_max_percent: Double?
    public let luma_shift_percent: Double?
    public let chroma_diff_percent: Double?
    public let series: [String: Series]?
    // Audio
    public let silent: Bool?
    public let samples: Int?
    public let correlation: Double?
    public let level_diff_db: Double?

    public var isVideo: Bool { kind == "video" }
    /// Zahl der verglichenen Bilder bzw. Samples
    public var compared: Int { pairs ?? samples ?? 0 }
    /// Anteil bitgenau gleicher Bilder bzw. Samples, nie auf 100 % aufgerundet
    public var identicalPercent: Double {
        guard compared > 0 else { return 0 }
        if identical >= compared { return 100 }
        return min(99.99, Double(identical) / Double(compared) * 100)
    }
    public var worstLevel: Int { findings.map(\.level).max() ?? 0 }

    public var findings: [Finding] {
        if unrelated {
            return [Finding(level: 2, text: isVideo ? "Die Ströme zeigen verschiedene Bilder. Eine Laufzeit lässt sich nicht bestimmen."
                                                    : "Die Ströme enthalten verschiedenen Ton. Eine Laufzeit lässt sich nicht bestimmen.")]
        }
        if silent == true { return [Finding(level: 1, text: "Mindestens ein Strom ist stumm. Eine Laufzeit lässt sich nicht bestimmen.")] }
        var f: [Finding] = []
        func add(_ level: Int, _ text: String) { f.append(Finding(level: level, text: text)) }
        func n(_ v: Double, _ digits: Int = 2) -> String { String(format: "%.\(digits)f", locale: .current, v) }

        if ambiguous {
            add(1, isVideo ? "Das Bild steht still. Die Laufzeit ist deshalb nur bis auf ganze Bilder bestimmt; für eine sichere Messung bewegten Inhalt verwenden."
                           : "Der Ton ist gleichförmig. Die Laufzeit ist deshalb nicht sicher; für eine Messung Sprache, Musik oder den Lippensynchron-Test verwenden.")
        } else if repeating == true {
            add(1, "Der Inhalt wiederholt sich. Angegeben ist die kleinste passende Laufzeit.")
        }
        if let d = delay_avg_ms, d < -1 { add(1, "B kommt \(n(-d, 1)) ms vor A an. Vermutlich sind A und B vertauscht.") }
        if let lo = delay_min_ms, let hi = delay_max_ms, let t = frame_ms, hi - lo > t / 2 {
            add(1, "Die Laufzeit schwankt um \(n(hi - lo, 1)) ms.")
        }

        if isVideo {
            if same_size == false { add(1, "Die Bildgrößen sind verschieden. Verglichen werden die Bilder in einem groben Raster.") }
            if compared > 0, identical == compared {
                add(0, "Alle \(compared) Bilder sind bitgenau gleich.")
            } else if let y = luma_diff_percent, let c = chroma_diff_percent {
                add(y > 1 || c > 1 ? 1 : 0, "Die Bilder weichen im Mittel um \(n(y)) % in der Helligkeit und \(n(c)) % in der Farbe ab.")
            }
            if let s = luma_shift_percent, abs(s) > 0.5 { add(1, "B ist im Mittel \(n(abs(s))) % \(s > 0 ? "heller" : "dunkler") als A.") }
            if let m = missing, m > 0 { add(1, "\(m) Bilder fehlen in einem der Ströme.") }
            if rtp_constant == false { add(1, "Der Abstand der RTP-Zeitstempel ändert sich während der Messung.") }
        } else {
            if compared > 0, identical == compared { add(0, "Alle Samples sind bitgenau gleich.") }
            else if let r = correlation, !ambiguous { add(r < 0.95 ? 1 : 0, "Die Samples sind nicht bitgenau gleich. Ähnlichkeit \(n(r * 100, 1)) %.") }
            if let l = level_diff_db, abs(l) > 0.1 { add(1, "B ist \(n(abs(l), 1)) dB \(l > 0 ? "lauter" : "leiser") als A.") }
        }
        for (name, lost) in [("A", lost_a), ("B", lost_b)] where lost > 0 {
            add(1, "In \(name) fehlen \(lost) Pakete.")
        }
        if let r = rtp_delta_ms, rtp_constant != false, !ambiguous {
            add(0, abs(r) < 0.05 ? "Die RTP-Zeitstempel sind gleich. Die Aufnahmezeit bleibt erhalten."
                                 : "Die RTP-Zeitstempel von B liegen \(n(abs(r))) ms \(r > 0 ? "später" : "früher").")
        }
        return f
    }
}
