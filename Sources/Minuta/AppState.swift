import AppKit
import AVFoundation
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @AppStorage("mode") var modeRaw = RecordMode.virtual.rawValue
    @AppStorage("language") var language = "auto"
    @AppStorage("micID") var micID = "default"
    @AppStorage("engine") var engine = "apple"
    @Published var mics: [MicDevice] = []

    @Published var isRecording = false
    @Published var elapsed: TimeInterval = 0
    @Published var recordings: [Recording] = []
    @Published var selectedID: Int64?
    @Published var search = "" { didSet { reload() } }
    @Published var message: String?
    @Published var permissionHelp = false

    private let db = Database.shared
    private let recorder = Recorder()
    private var timer: Timer?
    private var folder: URL?
    private var currentID: Int64?
    private let speakers = SpeakerWatcher()
    private var activity: NSObjectProtocol?
    private var pending: [Int64] = []
    private var working = false

    private init() {
        db.markInterrupted()
        reload(); refreshMics(); recoverOrphans()
        recorder.onError = { [weak self] m in Task { @MainActor in self?.message = m } }
        Task { await Permissions.requestMissing() }
    }

    var mode: RecordMode { RecordMode(rawValue: modeRaw) ?? .virtual }
    var elapsedString: String { formatTime(elapsed) }
    var engineReady: Bool { engine == "apple" || FileManager.default.isExecutableFile(atPath: Paths.python.path) }
    var transcribingCount: Int { recordings.filter { $0.status == "transcribing" }.count }

    func refreshMics() {
        mics = Mics.list()
        if micID != "default", !mics.contains(where: { $0.id == micID }) { micID = "default" }
    }

    func reload() { recordings = db.recordings(search: search) }

    // MARK: Grabar
    func toggleRecording() { isRecording ? stopRecording() : startRecording() }

    private func newFolder(_ name: String) -> URL {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd_HHmm"
        let safe = name.replacingOccurrences(of: "/", with: "-")
        return Paths.audio.appendingPathComponent("\(f.string(from: Date()))_\(safe)")
    }

    func startRecording() {
        message = nil; permissionHelp = false
        let folder = newFolder(mode == .virtual ? "reunion" : "presencial")
        self.folder = folder
        Task {
            do {
                try await recorder.start(mode: mode, folder: folder, micID: micID == "default" ? nil : micID)
                let df = DateFormatter(); df.dateFormat = "d MMM, HH:mm"
                let virtual = mode == .virtual
                // se registra YA: si el equipo se apaga, la app lo recupera al abrir
                currentID = db.insert(
                    title: (virtual ? "Reunión virtual · " : "Reunión presencial · ") + df.string(from: Date()),
                    source: virtual ? "virtual" : "in_person", duration: 0,
                    audioPath: folder.appendingPathComponent("reunion.opus").path, micPath: nil,
                    audioOffset: 0, micOffset: 0, status: "recording")
                reload()
                activity = ProcessInfo.processInfo.beginActivity(
                    options: [.idleSystemSleepDisabled, .userInitiated], reason: "Grabando reunión")
                isRecording = true
                if virtual { _ = SpeakerWatcher.requestAccess(); speakers.start(folder: folder) }
                elapsed = 0
                let t0 = Date()
                timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                    Task { @MainActor in self?.elapsed = Date().timeIntervalSince(t0) }
                }
            } catch {
                message = error.localizedDescription
                permissionHelp = true
            }
        }
    }

    func stopRecording() {
        timer?.invalidate(); timer = nil
        isRecording = false
        speakers.stop()
        if let a = activity { ProcessInfo.processInfo.endActivity(a); activity = nil }
        Task {
            guard let id = currentID else { return }
            currentID = nil
            guard let r = await recorder.stop() else {
                db.update(id: id, status: "error", error: "No se pudo cerrar la grabación; revisa la carpeta de audio.")
                reload(); selectedID = id; return
            }
            db.finish(id: id, duration: r.duration, audioOffset: 0, micOffset: 0)
            reload(); selectedID = id
            enqueue(id)
        }
    }

    /// Salir sin perder la grabacion en curso.
    func quit() {
        guard isRecording else { NSApp.terminate(nil); return }
        stopRecording()
        Task { try? await Task.sleep(for: .seconds(4)); NSApp.terminate(nil) }
    }

    /// Grabaciones que quedaron a medias (apagon, crash, bateria): une los fragmentos y transcribe.
    private func recoverOrphans() {
        for rec in db.recordings().filter({ $0.status == "recording" }) {
            Task {
                let folder = URL(fileURLWithPath: rec.audioPath).deletingLastPathComponent()
                do {
                    let out = try await Media.finalize(folder: folder, virtual: rec.source == "virtual")
                    let dur = await Media.duration(out)
                    db.finish(id: rec.id, duration: dur, audioOffset: 0, micOffset: 0)
                    message = "Se recuperó una grabación interrumpida."
                    reload(); enqueue(rec.id)
                } catch {
                    db.update(id: rec.id, status: "error", error: "No se pudo recuperar: \(error.localizedDescription)")
                    reload()
                }
            }
        }
    }

    // MARK: Importar
    func importFiles(_ urls: [URL]) {
        for url in urls {
            Task {
                do {
                    message = "Convirtiendo \(url.lastPathComponent)…"
                    let folder = newFolder(url.deletingPathExtension().lastPathComponent)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let out = folder.appendingPathComponent("audio.opus")
                    try await Media.toOpus(url, to: out)
                    let dur = await Media.duration(out)
                    let id = db.insert(title: url.deletingPathExtension().lastPathComponent, source: "import",
                                       duration: dur, audioPath: out.path, micPath: nil,
                                       audioOffset: 0, micOffset: 0, status: "transcribing")
                    message = nil
                    reload(); selectedID = id
                    enqueue(id)
                } catch { message = error.localizedDescription }
            }
        }
    }

    func pickFiles() {
        NSApp.activate(ignoringOtherApps: true)
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.allowedContentTypes = [.audio, .movie]
        if p.runModal() == .OK { importFiles(p.urls) }
    }

    // MARK: Transcribir (una a la vez)
    func enqueue(_ id: Int64) {
        pending.append(id)
        if !working { Task { await drain() } }
    }

    private func drain() async {
        working = true
        while !pending.isEmpty {
            let id = pending.removeFirst()
            if let rec = db.recording(id: id) { await transcribe(rec) }
        }
        working = false
    }

    /// Si el micrófono recogió la voz de los remotos por las bocinas, "Yo" repite lo que dijeron ellos.
    /// Se descarta el segmento de "Yo" cuando casi todas sus palabras están en un segmento remoto que coincide en el tiempo.
    static func dropEcho(_ segs: inout [Segment]) {
        func words(_ t: String) -> [String] {
            t.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 1 }
        }
        let remote = segs.filter { $0.speaker != "Yo" && !$0.speaker.isEmpty }
        segs.removeAll { me in
            guard me.speaker == "Yo" else { return false }
            let w = words(me.text)
            guard w.count >= 3 else { return false }
            let pool = Set(remote.filter { $0.start - 2 < me.end && $0.end + 2 > me.start }.flatMap { words($0.text) })
            guard !pool.isEmpty else { return false }
            return Double(w.filter { pool.contains($0) }.count) / Double(w.count) >= 0.7
        }
    }

    private func transcribe(_ rec: Recording) async {
        db.update(id: rec.id, status: "transcribing"); reload()
        // (archivo, hablante, desfase, canal)
        var inputs: [(String, String, Double, Int?)]
        if rec.source == "virtual", rec.micPath == nil, rec.audioPath.hasSuffix(".opus") {
            inputs = [(rec.audioPath, "Yo", 0, 0), (rec.audioPath, "Otros", 0, 1)]   // L = mic, R = sistema
        } else {
            inputs = [(rec.audioPath, rec.source == "virtual" ? "Otros" : "", rec.audioOffset, nil)]
            if let m = rec.micPath { inputs.append((m, "Yo", rec.micOffset, nil)) }
        }
        do {
            var all: [Segment] = []
            var lang: String?
            for (path, speaker, off, ch) in inputs {
                let r = try await Transcriber.run(audio: URL(fileURLWithPath: path), language: language, channel: ch)
                lang = lang ?? r.language
                all += r.segments.map { Segment(start: $0.start + off, end: $0.end + off, speaker: speaker, text: $0.text) }
            }
            // nombres reales de los remotos (Teams) si hay línea de tiempo
            let tl = SpeakerWatcher.timeline(folder: URL(fileURLWithPath: rec.audioPath).deletingLastPathComponent())
            if !tl.isEmpty {
                for i in all.indices where all[i].speaker == "Otros" {
                    if let n = SpeakerWatcher.name(for: all[i].start, all[i].end, in: tl) { all[i].speaker = n }
                }
            }
            Self.dropEcho(&all)
            all.sort { $0.start < $1.start }
            db.replaceSegments(recordingId: rec.id, all)
            db.update(id: rec.id, status: "done", language: lang)
        } catch {
            db.update(id: rec.id, status: "error", error: error.localizedDescription)
        }
        reload()
    }

    func retranscribe(_ rec: Recording) { enqueue(rec.id) }

    func delete(_ rec: Recording) {
        let dir = URL(fileURLWithPath: rec.audioPath).deletingLastPathComponent()
        try? FileManager.default.trashItem(at: dir, resultingItemURL: nil)
        db.delete(id: rec.id)
        if selectedID == rec.id { selectedID = nil }
        reload()
    }

    func rename(_ rec: Recording, to title: String) {
        db.rename(id: rec.id, title: title); reload()
    }

    func segments(_ id: Int64) -> [Segment] { db.segments(recordingId: id) }

    func transcriptText(_ rec: Recording) -> String {
        segments(rec.id).map { s in
            "[\(formatTime(s.start))]" + (s.speaker.isEmpty ? " " : " \(s.speaker): ") + s.text
        }.joined(separator: "\n")
    }
}
