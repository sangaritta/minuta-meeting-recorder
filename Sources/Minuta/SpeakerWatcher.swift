import ApplicationServices
import AppKit

/// Lee de Teams (app de escritorio, macOS) quién está hablando, vía Accesibilidad.
/// Teams publica un nodo AXDocumentNote con el texto "<Nombre> is speaking" / "Nobody is speaking"
/// (verificado en Teams 26304). Se guarda cada cambio en speakers.jsonl como {"t": seg, "name": ...}.
final class SpeakerWatcher {
    private var timer: DispatchSourceTimer?
    private var file: FileHandle?
    private var t0 = Date()
    private var last: String??            // nil = aún sin lectura
    private var teamsPID: pid_t?
    private let queue = DispatchQueue(label: "minuta.speakers", qos: .utility)
    private static let suffixes = [" is speaking", " está hablando", " est en train de parler"]
    private static let nobody = ["nobody is speaking", "nadie está hablando", "nadie esta hablando"]

    static func requestAccess() -> Bool {
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    func start(folder: URL) {
        stop()
        let url = folder.appendingPathComponent("speakers.jsonl")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        file = try? FileHandle(forWritingTo: url)
        t0 = Date(); last = nil
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: .milliseconds(700), leeway: .milliseconds(150))
        t.setEventHandler { [weak self] in self?.poll() }
        t.resume(); timer = t
    }

    func stop() {
        timer?.cancel(); timer = nil
        try? file?.close(); file = nil
    }

    private func poll() {
        guard AXIsProcessTrusted(), let name = readSpeaker() else { return }   // nil = no hay llamada visible
        let value: String? = name.isEmpty ? nil : name
        if let l = last, l == value { return }
        last = .some(value)
        let line: [String: Any] = ["t": Date().timeIntervalSince(t0), "name": value as Any? ?? NSNull()]
        if let d = try? JSONSerialization.data(withJSONObject: line) {
            try? file?.write(contentsOf: d + Data("\n".utf8))
        }
    }

    /// "" = nadie habla, nil = no se encontró el indicador.
    private func readSpeaker() -> String? {
        if teamsPID == nil || NSRunningApplication(processIdentifier: teamsPID!) == nil {
            teamsPID = NSRunningApplication.runningApplications(withBundleIdentifier: "com.microsoft.teams2").first?.processIdentifier
        }
        guard let pid = teamsPID else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        var wv: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, "AXWindows" as CFString, &wv) == .success,
              let wins = wv as? [AXUIElement] else { return nil }
        // la ventana "compact view" es pequeña: se revisa primero
        let sorted = wins.sorted { Self.title($0).localizedCaseInsensitiveContains("compact") && !Self.title($1).localizedCaseInsensitiveContains("compact") }
        for w in sorted {
            var budget = 2500
            if let r = Self.find(w, budget: &budget) { return r }
        }
        return nil
    }

    private static func title(_ e: AXUIElement) -> String {
        var v: CFTypeRef?
        AXUIElementCopyAttributeValue(e, "AXTitle" as CFString, &v)
        return (v as? String) ?? ""
    }

    private static func find(_ e: AXUIElement, budget: inout Int) -> String? {
        guard budget > 0 else { return nil }
        budget -= 1
        var sub: CFTypeRef?
        if AXUIElementCopyAttributeValue(e, "AXSubrole" as CFString, &sub) == .success, (sub as? String) == "AXDocumentNote" {
            let t = title(e)
            let low = t.lowercased()
            if nobody.contains(low) { return "" }
            for s in suffixes where low.hasSuffix(s) { return String(t.dropLast(s.count)) }
        }
        var ch: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, "AXChildren" as CFString, &ch) == .success,
              let kids = ch as? [AXUIElement] else { return nil }
        for k in kids { if let r = find(k, budget: &budget) { return r } }
        return nil
    }

    // MARK: Asignación a segmentos

    /// Línea de tiempo (inicio, nombre?) leída de speakers.jsonl.
    static func timeline(folder: URL) -> [(t: Double, name: String?)] {
        guard let s = try? String(contentsOf: folder.appendingPathComponent("speakers.jsonl"), encoding: .utf8) else { return [] }
        return s.split(separator: "\n").compactMap { line in
            guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let t = o["t"] as? Double else { return nil }
            return (t, o["name"] as? String)
        }
    }

    /// Nombre remoto con más solapamiento con [start, end]; "You are speaking" cuenta como tú (se ignora).
    static func name(for start: Double, _ end: Double, in tl: [(t: Double, name: String?)]) -> String? {
        var score: [String: Double] = [:]
        for (i, e) in tl.enumerated() {
            guard let n = e.name, !n.lowercased().hasPrefix("you are") else { continue }
            let a = e.t, b = i + 1 < tl.count ? tl[i + 1].t : .infinity
            let ov = min(end, b) - max(start, a)
            if ov > 0 { score[n, default: 0] += ov }
        }
        return score.max { $0.value < $1.value }?.key
    }
}
