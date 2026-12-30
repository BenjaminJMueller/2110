import AppKit
import Foundation
import ST2110Core
import ST2110Kit

/// Bericht des Analysators (JSON aus st_analysis_json).
struct AnalysisReport: Decodable {
    struct Finding: Decodable, Hashable { let level: Int; let text: String }
    struct Stat: Decodable, Hashable { let min: Double; let avg: Double; let max: Double; let n: Int }
    struct Series: Decodable { let t: [Double]; let v: [Double?] }
    struct Capture: Decodable {
        let format: String
        let linktype: Int
        let packets: Int
        let udp_packets: Int
        let fragments: Int
        let truncated: Int
        let duration_s: Double
        let timestamp_resolution_ns: Int
        let software_capture: Bool
        let comment: String
        let findings: [Finding]?
    }
    struct Video: Decodable {
        let width: Int, height: Int, interlaced: Bool, pgroup_bytes: Int
        let fps: Double?
        let frames: Int, frames_without_marker: Int
        let packets_per_frame: Stat, frame_duration_ms: Stat, frame_interval_ms: Stat, rtp_latency_ms: Stat, cinst: Stat, vrx: Stat
        let limits: [String: Double?]
        let st2110_21_class: String
        let vrx_underflow_frames: Int
        let thumbnail: Bool
        let series: [String: Series]
    }
    struct Audio: Decodable {
        let samples_per_packet: Int, channels: Int, channels_from_sdp: Bool, bytes_per_sample: Int, payload_bytes: Int
        let ptime_ms: Double?
        let tsdf_us: Stat, rtp_latency_ms: Stat
        let series: [String: Series]
    }
    struct Anc: Decodable {
        struct D: Decodable, Hashable { let did: Int; let sdid: Int; let count: Int }
        let did_sdid: [D]
        let timecode: String?, captions: String?, teletext: String?
    }
    struct Stream: Decodable, Identifiable {
        let index: Int
        let kind: String
        let source: String
        let destination: String
        let ssrc: UInt32
        let payload_type: Int
        let packets: Int
        let bytes: Int
        let duration_s: Double?
        let rate_mbps: Double?
        let lost: Int, duplicates: Int, reordered: Int, ssrc_changes: Int
        let sdp_matched: Bool
        let iat_us: Stat
        let iat_histogram: [Int]
        let video: Video?
        let audio: Audio?
        let anc: Anc?
        let findings: [Finding]
        var id: Int { index }

        var kindTitle: String {
            switch kind {
            case "video": return "Video (ST 2110-20)"
            case "audio": return "Audio (ST 2110-30)"
            case "anc": return "Zusatzdaten (ST 2110-40)"
            default: return "Unbekannter RTP-Strom"
            }
        }
        var summary: String {
            if let v = video, v.width > 0 {
                // Zeilensprung wie üblich mit der Halbbildrate, z. B. 1080i50
                let r = (v.fps ?? 0) * (v.interlaced ? 2 : 1)
                let f = r.rounded() == r ? String(Int(r)) : String(format: "%.2f", r)
                return "\(v.width)×\(v.height)\(v.interlaced ? "i" : "p")\(f)"
            }
            if let a = audio { return "\(a.channels) Kanäle, \(String(format: "%g", a.ptime_ms ?? 0)) ms" }
            return kindTitle
        }
        var worstLevel: Int { findings.map(\.level).max() ?? 0 }
        /// Bleibt über Abschnitte und Mitschnitte gleich (anders als „index“).
        var key: String { "\(kind) \(destination)" }
        var kindOrder: Int { ["video": 0, "audio": 1, "anc": 2][kind] ?? 3 }
    }
    struct PTP: Decodable, Identifiable {
        let domain: Int, grandmaster: String, masters: Int
        let announce: Int, sync: Int, follow_up: Int, delay_req: Int, delay_resp: Int
        let two_step: Bool
        let priority1: Int, priority2: Int, clock_class: Int, clock_accuracy: Int, time_source: Int, utc_offset: Int, steps_removed: Int
        let sync_rate: Double?, announce_rate: Double?
        var id: Int { domain }
    }
    struct IGMP: Decodable {
        struct Group: Decodable, Hashable { let group: String; let joins: Int; let leaves: Int }
        let queries: Int, v3_queries: Int, querier: String, groups: [Group]
    }
    let capture: Capture
    let streams: [Stream]
    let ptp: [PTP]
    let igmp: IGMP

    /// Video zuerst, dann Audio, Zusatzdaten, Unbekanntes.
    var orderedStreams: [Stream] {
        streams.sorted { ($0.kindOrder, $0.destination) < ($1.kindOrder, $1.destination) }
    }
    var defaultSelection: String? { orderedStreams.first?.key }

    /// Ströme, zu denen es einen zweiten gleicher Art gibt
    func comparable(_ kind: String) -> [Stream] {
        let s = orderedStreams.filter { $0.kind == kind && ($0.video.map { $0.width > 0 } ?? ($0.audio != nil)) }
        return s.count >= 2 ? s : []
    }
    var canCompare: Bool { !comparable("video").isEmpty || !comparable("audio").isEmpty }
}

struct AnalysisError: LocalizedError { let errorDescription: String? }

private final class ProgressBox: @unchecked Sendable {
    let fn: (Double) -> Void
    var last = -1.0
    init(_ f: @escaping (Double) -> Void) { fn = f }
}

@MainActor
@Observable
final class AnalysisModel {
    struct Entry: Identifiable {
        var id = UUID()
        let url: URL
        let date: Date
        var report: AnalysisReport?
        var thumbnails: [String: NSImage] = [:]
        var error: String?
        var comparison: ComparisonState?
    }

    /// Auswahl und Ergebnis des Stromvergleichs in einem Mitschnitt
    struct ComparisonState {
        var a: String, b: String        // Stream.key
        var progress: Double?
        var result: StreamComparison?
        var error: String?
    }

    private(set) var entries: [Entry] = []
    var selectedID: UUID?
    /// Schlüssel des gewählten Stroms (Stream.key) oder `AnalysisModel.network`.
    var selectedStream: String?
    static let network = "netz"
    static let compare = "vergleich"
    private(set) var progress: Double?
    private(set) var busyFile: String?
    var sdpTexts: [String] = []

    var selected: Entry? { entries.first { $0.id == selectedID } }

    // MARK: Live-Analyse

    /// Läuft gerade eine fortlaufende Analyse des Empfangs?
    private(set) var liveRunning = false
    /// Quelle wird für die Live-Analyse gerade gestartet.
    private(set) var liveStarting = false
    private(set) var liveRounds = 0
    private(set) var liveName = ""
    /// Verlauf je Strom über die Abschnitte der Live-Analyse.
    private(set) var liveTrends: [String: LiveTrend] = [:]
    /// Letzter brauchbarer Stand je Strom; fehlt ein Strom in einem Abschnitt
    /// (z. B. wegen Paketverlust), bleibt er stehen statt zu verschwinden.
    private var liveStreams: [String: AnalysisReport.Stream] = [:]
    private var liveThumbs: [String: NSImage] = [:]
    private var livePTP: [AnalysisReport.PTP] = []
    /// Ströme, die im letzten Abschnitt nicht vorkamen.
    private(set) var liveMissing: Set<String> = []

    /// Führt einen neuen Abschnitt mit dem bisherigen Stand zusammen.
    private func mergeLive(_ r: AnalysisReport, thumbs: [String: NSImage]) -> AnalysisReport {
        let known = Set(liveStreams.values.filter { $0.kind != "unknown" }.map(\.destination))
        var seen = Set<String>()
        for st in r.streams {
            // Ein durch Verluste nicht erkannter Strom ersetzt keinen bekannten
            if st.kind == "unknown", known.contains(st.destination) { continue }
            // Zu wenige Pakete für eine Aussage: alten Stand behalten
            if st.packets < 10, liveStreams[st.key] != nil { seen.insert(st.key); continue }
            liveStreams[st.key] = st
            seen.insert(st.key)
            if let t = thumbs[st.key] { liveThumbs[st.key] = t }
        }
        liveMissing = Set(liveStreams.keys).subtracting(seen)
        if !r.ptp.isEmpty { livePTP = r.ptp }
        return AnalysisReport(capture: r.capture, streams: Array(liveStreams.values), ptp: livePTP, igmp: r.igmp)
    }

    struct LiveTrend: Equatable {
        var rate = LiveSeries()
        var lost = LiveSeries()
        var fps = LiveSeries()
        /// Video: Cinst max., Audio: TS-DF max.
        var timing = LiveSeries()
    }

    static func trendKey(_ s: AnalysisReport.Stream) -> String { "\(s.kind) \(s.destination)" }

    private func recordTrends(_ r: AnalysisReport) {
        for st in r.streams where st.kind != "unknown" && st.packets >= 10 {
            var t = liveTrends[Self.trendKey(st)] ?? LiveTrend()
            t.rate.append(st.rate_mbps ?? 0)
            t.lost.append(Double(st.lost))
            if let v = st.video { t.fps.append(v.fps ?? 0); t.timing.append(v.cinst.max) }
            if let a = st.audio { t.timing.append(a.tsdf_us.max) }
            liveTrends[Self.trendKey(st)] = t
        }
    }
    private var liveID: UUID?
    private var liveTask: Task<Void, Never>?

    /// Zeichnet den Empfang in kurzen Abschnitten auf und analysiert jeden sofort;
    /// der Eintrag „Live“ zeigt immer den neuesten Stand.
    /// Startet die Live-Analyse; mit `source` wird diese Quelle zuerst empfangen.
    func startLive(model: AppModel, source: SidebarItem? = nil) {
        guard !liveRunning else { return }
        if let source {
            liveStarting = true
            if model.selection == source { model.activate(source) } else { model.selection = source }
            Task { [weak self] in
                // Warten, bis der Empfang läuft (NMOS-Abfrage, Pipeline-Start)
                for _ in 0..<60 {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    if model.player.isActive, !model.player.isDemo, model.player.current != nil { break }
                }
                guard let self else { return }
                self.liveStarting = false
                self.startLive(model: model)
            }
            return
        }
        guard model.player.isActive, !model.player.isDemo else { return }
        liveRunning = true
        liveRounds = 0
        liveTrends = [:]
        liveStreams = [:]
        liveThumbs = [:]
        livePTP = []
        liveMissing = []
        liveName = model.player.current?.name ?? tr("Empfang")
        selectedID = nil
        let id = UUID()
        liveID = id
        let sdps = [model.player.current?.videoSDP, model.player.current?.audioSDP, model.player.current?.dataSDP].compactMap { $0 }
        let name = (model.player.current?.name ?? "Empfang")
        liveTask = Task { [weak self] in
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("2110-Studio-Live", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var n = 0
            while let self, self.liveRunning, model.player.isActive, !Task.isCancelled {
                n += 1
                let url = dir.appendingPathComponent("live-\(n % 2).pcapng")
                try? FileManager.default.removeItem(at: url)
                guard model.player.startRecording(to: url, seconds: 3) else { break }
                try? await Task.sleep(nanoseconds: 3_200_000_000)
                model.player.stopRecordingQuietly()
                let result = await Task.detached(priority: .userInitiated) {
                    AnalysisModel.analyze(url: url, sdps: sdps) { _ in }
                }.value
                guard self.liveRunning else { break }
                var e = Entry(url: URL(fileURLWithPath: name + " (Live)"), date: Date())
                e.id = id
                switch result {
                case .success(let (r, thumbs)):
                    let merged = self.mergeLive(r, thumbs: thumbs)
                    e.report = merged; e.thumbnails = self.liveThumbs; self.recordTrends(r)
                case .failure(let err): e.error = err.localizedDescription
                }
                if let i = self.entries.firstIndex(where: { $0.id == id }) {
                    // Ein unlesbarer Abschnitt ersetzt keinen guten Stand
                    if e.report != nil || self.entries[i].report == nil { self.entries[i] = e }
                } else {
                    self.entries.insert(e, at: 0)
                    self.selectedID = id
                    self.selectedStream = nil
                }
                self.liveRounds += 1
            }
            self?.liveRunning = false
        }
    }

    func stopLive() {
        liveRunning = false
        liveTask?.cancel()
        liveTask = nil
    }

    func isLive(_ e: Entry) -> Bool { e.id == liveID && liveRunning }

    // MARK: Ströme vergleichen

    /// Vergleicht zwei Ströme eines Mitschnitts; ohne Angabe die ersten beiden gleicher Art.
    func compare(_ id: UUID, a: String? = nil, b: String? = nil) {
        guard let i = entries.firstIndex(where: { $0.id == id }), let r = entries[i].report else { return }
        let list = r.comparable("video").isEmpty ? r.comparable("audio") : r.comparable("video")
        guard let keyA = a ?? list.first?.key, let keyB = b ?? list.first(where: { $0.key != keyA })?.key,
              let sa = r.streams.first(where: { $0.key == keyA }), let sb = r.streams.first(where: { $0.key == keyB }) else { return }
        entries[i].comparison = ComparisonState(a: keyA, b: keyB, progress: 0)
        let url = entries[i].url
        func update(_ change: (inout ComparisonState) -> Void) {
            // Nur übernehmen, wenn inzwischen nichts anderes gewählt wurde
            guard let k = entries.firstIndex(where: { $0.id == id }), var c = entries[k].comparison, c.a == keyA, c.b == keyB else { return }
            change(&c)
            entries[k].comparison = c
        }
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                AnalysisModel.compareStreams(url: url, sa, sb) { p in
                    Task { @MainActor in update { if $0.progress != nil { $0.progress = p } } }
                }
            }.value
            update {
                $0.progress = nil
                switch result {
                case .success(let c): $0.result = c
                case .failure(let e): $0.error = e.localizedDescription
                }
            }
        }
    }

    nonisolated private static func compareStreams(url: URL, _ a: AnalysisReport.Stream, _ b: AnalysisReport.Stream,
                                                   progress: @escaping (Double) -> Void) -> Result<StreamComparison, Error> {
        var free_: [UnsafeMutablePointer<CChar>?] = []
        defer { free_.forEach { free($0) } }
        func c(_ s: String) -> UnsafePointer<CChar>? {
            let p = strdup(s)
            free_.append(p)
            return p.map { UnsafePointer($0) }
        }
        func side(_ s: AnalysisReport.Stream) -> st_compare_stream {
            var o = st_compare_stream()
            o.path = c(url.path)
            o.source = c(s.source)
            o.destination = c(s.destination)
            if let v = s.video {
                o.width = Int32(v.width); o.height = Int32(v.height)
                o.pgroup = Int32(v.pgroup_bytes); o.interlaced = v.interlaced ? 1 : 0
            }
            if let x = s.audio { o.channels = Int32(x.channels); o.bytes_per_sample = Int32(x.bytes_per_sample) }
            return o
        }
        var sa = side(a), sb = side(b)
        let box = ProgressBox(progress)
        var err = [CChar](repeating: 0, count: 512)
        let js = withExtendedLifetime(box) {
            st_compare_streams(&sa, &sb, a.kind == "audio" ? 1 : 0, { u, f in
                let b = Unmanaged<ProgressBox>.fromOpaque(u!).takeUnretainedValue()
                if f - b.last >= 0.01 || f >= 1 { b.last = f; b.fn(f) }
                return 0
            }, Unmanaged.passUnretained(box).toOpaque(), &err, err.count)
        }
        guard let js else { return .failure(AnalysisError(errorDescription: String(cString: err))) }
        defer { st_string_free(js) }
        do {
            return .success(try JSONDecoder().decode(StreamComparison.self, from: Data(String(cString: js).utf8)))
        } catch {
            return .failure(AnalysisError(errorDescription: "Bericht nicht lesbar: \(error.localizedDescription)"))
        }
    }

    /// Schneidet mehrere Ströme gemeinsam mit (blockiert, daher abseits des Hauptthreads aufrufen).
    nonisolated static func capture(_ media: [st_sdp_media], interface: InterfaceSnapshot?, useSourceFilter: Bool, seconds: Double,
                                    to url: URL, progress: @escaping (Double) -> Void) -> String? {
        let box = ProgressBox(progress)
        var err = [CChar](repeating: 0, count: 512)
        let rc = withExtendedLifetime(box) {
            st_capture_streams(media, Int32(media.count), interface?.name ?? "", interface?.ipv4 ?? "", useSourceFilter ? 1 : 0,
                               seconds, url.path, { u, f in
                let b = Unmanaged<ProgressBox>.fromOpaque(u!).takeUnretainedValue()
                if f - b.last >= 0.01 || f >= 1 { b.last = f; b.fn(f) }
                return 0
            }, Unmanaged.passUnretained(box).toOpaque(), &err, err.count)
        }
        return rc == 0 ? nil : String(cString: err)
    }

    /// `compare`: Zieladressen („Adresse:Port“) zweier Ströme, die danach gleich verglichen werden.
    func open(_ url: URL, compare: (String, String)? = nil) {
        let access = url.startAccessingSecurityScopedResource()
        busyFile = url.lastPathComponent
        progress = 0
        let sdps = sdpTexts
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { [weak self] in
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                return AnalysisModel.analyze(url: url, sdps: sdps) { p in
                    Task { @MainActor in self?.progress = p }
                }
            }.value
            do {
                guard let self else { return }
                var e = Entry(url: url, date: Date())
                switch result {
                case .success(let (r, thumbs)):
                    e.report = r
                    e.thumbnails = thumbs
                case .failure(let err):
                    e.error = err.localizedDescription
                }
                self.entries.insert(e, at: 0)
                self.selectedID = e.id
                self.selectedStream = nil
                self.progress = nil
                self.busyFile = nil
                if let compare, let r = e.report {
                    let known = r.comparable("video") + r.comparable("audio")
                    if let a = known.first(where: { $0.destination == compare.0 }),
                       let b = known.first(where: { $0.destination == compare.1 && $0.key != a.key }) {
                        self.selectedStream = Self.compare
                        self.compare(e.id, a: a.key, b: b.key)
                    }
                }
            }
        }
    }

    nonisolated static func analyze(url: URL, sdps: [String], progress: @escaping (Double) -> Void) -> Result<(AnalysisReport, [String: NSImage]), Error> {
        var cStrings = sdps.map { strdup($0) }
        cStrings.append(nil)
        defer { cStrings.forEach { free($0) } }
        let box = ProgressBox(progress)
        let user = Unmanaged.passUnretained(box).toOpaque()
        var err = [CChar](repeating: 0, count: 512)
        let a: OpaquePointer? = cStrings.withUnsafeBufferPointer { buf in
            buf.baseAddress!.withMemoryRebound(to: UnsafePointer<CChar>?.self, capacity: buf.count) { p in
                st_analyze_file(url.path, p, { u, f in
                    let b = Unmanaged<ProgressBox>.fromOpaque(u!).takeUnretainedValue()
                    if f - b.last >= 0.01 || f >= 1 { b.last = f; b.fn(f) }
                    return 0
                }, user, &err, err.count)
            }
        }
        guard let a else { return .failure(AnalysisError(errorDescription: String(cString: err))) }
        defer { st_analysis_free(a) }
        guard let js = st_analysis_json(a) else { return .failure(AnalysisError(errorDescription: "Kein Bericht.")) }
        let data = Data(String(cString: js).utf8)
        do {
            let r = try JSONDecoder().decode(AnalysisReport.self, from: data)
            var thumbs: [String: NSImage] = [:]
            for s in r.streams where s.video?.thumbnail == true {
                let w = 640, h = s.video!.height > 0 ? 640 * s.video!.height / max(1, s.video!.width) : 360
                var px = [UInt8](repeating: 0, count: w * h * 4)
                if st_analysis_thumbnail(a, Int32(s.index), &px, Int32(w), Int32(h)) == 0,
                   let provider = CGDataProvider(data: Data(px) as CFData),
                   let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                                    space: CGColorSpace(name: CGColorSpace.itur_709) ?? CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                                    provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) {
                    thumbs[s.key] = NSImage(cgImage: cg, size: NSSize(width: w, height: h))
                }
            }
            return .success((r, thumbs))
        } catch {
            return .failure(AnalysisError(errorDescription: "Bericht nicht lesbar: \(error.localizedDescription)"))
        }
    }

    func remove(_ id: UUID) {
        entries.removeAll { $0.id == id }
        if selectedID == id { selectedID = entries.first?.id }
    }

    func exportJSON(_ e: Entry) {
        guard e.report != nil else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = e.url.deletingPathExtension().lastPathComponent + "-analyse.json"
        guard panel.runModal() == .OK, let out = panel.url else { return }
        let sdps = sdpTexts
        Task.detached {
            var cs = sdps.map { strdup($0) }
            cs.append(nil)
            defer { cs.forEach { free($0) } }
            var err = [CChar](repeating: 0, count: 256)
            let a: OpaquePointer? = cs.withUnsafeBufferPointer { b in
                b.baseAddress!.withMemoryRebound(to: UnsafePointer<CChar>?.self, capacity: b.count) { st_analyze_file(e.url.path, $0, nil, nil, &err, err.count) }
            }
            if let a, let js = st_analysis_json(a) {
                try? String(cString: js).write(to: out, atomically: true, encoding: .utf8)
                st_analysis_free(a)
            }
        }
    }
}
