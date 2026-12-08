import Foundation

struct TranscriptResult: Decodable {
    struct Seg: Decodable {
        let start: Double; let end: Double; let text: String
        init(start: Double, end: Double, text: String) { self.start = start; self.end = end; self.text = text }
    }
    init(language: String?, segments: [Seg]) { self.language = language; self.segments = segments }
    let language: String?
    let segments: [Seg]
}

enum Transcriber {
    /// Lanza mlx-whisper (large-v3) en un proceso aparte. HF_HUB_OFFLINE=1: nunca toca la red.
    static func run(audio: URL, language: String, channel: Int? = nil) async throws -> TranscriptResult {
        // siempre a WAV 16 kHz mono (un canal si se pide): lo leen igual Apple y Whisper
        let w = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        try await Media.extractChannel(audio, channel: channel ?? 0, to: w, mono: channel == nil)
        let src = w
        defer { try? FileManager.default.removeItem(at: w) }

        if #available(macOS 26.0, *), UserDefaults.standard.string(forKey: "engine") != "whisper" {
            do { return try await AppleSpeech.run(audio: src, language: language) }
            catch {
                // sin motor Whisper no hay respaldo: se informa el error de Apple
                guard FileManager.default.isExecutableFile(atPath: Paths.python.path) else { throw error }
            }
        }
        guard FileManager.default.isExecutableFile(atPath: Paths.python.path),
              let script = Bundle.main.url(forResource: "transcribe", withExtension: "py")
        else { throw MinutaError.notSetUp }

        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let tmp = FileManager.default.temporaryDirectory
                let out = tmp.appendingPathComponent(UUID().uuidString + ".json")
                let errURL = tmp.appendingPathComponent(UUID().uuidString + ".log")
                FileManager.default.createFile(atPath: errURL.path, contents: nil)
                defer { try? FileManager.default.removeItem(at: out); try? FileManager.default.removeItem(at: errURL) }

                let p = Process()
                p.executableURL = Paths.python
                p.arguments = [script.path, src.path, out.path, language]
                var env = ProcessInfo.processInfo.environment
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
                env["HF_HUB_OFFLINE"] = "1"
                p.environment = env
                p.standardOutput = FileHandle.nullDevice
                p.standardError = try? FileHandle(forWritingTo: errURL)
                do { try p.run() } catch { cont.resume(throwing: error); return }
                p.waitUntilExit()

                guard p.terminationStatus == 0, let data = try? Data(contentsOf: out),
                      let res = try? JSONDecoder().decode(TranscriptResult.self, from: data)
                else {
                    let log = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
                    cont.resume(throwing: MinutaError.transcribe(String(log.suffix(400))))
                    return
                }
                cont.resume(returning: res)
            }
        }
    }
}

enum Media {
    static var ffmpeg: String? {
        ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func runFFmpeg(_ args: [String]) async throws {
        guard let ff = ffmpeg else { throw MinutaError.ffmpegMissing }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: ff)
                p.arguments = ["-hide_banner", "-loglevel", "error"] + args
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                do { try p.run() } catch { cont.resume(throwing: error); return }
                p.waitUntilExit()
                p.terminationStatus == 0 ? cont.resume() : cont.resume(throwing: MinutaError.ffmpeg("código \(p.terminationStatus)"))
            }
        }
    }

    /// Audio/video cualquiera -> Opus mono 32 kbps (voz).
    static func toOpus(_ input: URL, to output: URL) async throws {
        try await runFFmpeg(["-y", "-i", input.path, "-vn", "-ac", "1", "-c:a", "libopus",
                             "-b:a", "32k", "-application", "voip", output.path])
    }

    /// Saca un canal (0 = izquierdo/mic, 1 = derecho/sistema) a WAV 16 kHz mono para whisper.
    static func extractChannel(_ input: URL, channel: Int, to output: URL, mono: Bool = false) async throws {
        // mono: mezcla todo a un canal (importaciones); si no, toma solo el canal pedido
        let af = mono ? ["-ac", "1"] : ["-af", "pan=mono|c0=c\(channel)"]
        try await runFFmpeg(["-y", "-i", input.path, "-vn"] + af + ["-ar", "16000", output.path])
    }

    static func duration(_ url: URL) async -> Double {
        guard let ff = ffmpeg else { return 0 }
        let probe = (ff as NSString).deletingLastPathComponent + "/ffprobe"
        return await withCheckedContinuation { cont in
            DispatchQueue.global().async {
                let p = Process(); let out = Pipe()
                p.executableURL = URL(fileURLWithPath: probe)
                p.arguments = ["-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", url.path]
                p.standardOutput = out; p.standardError = FileHandle.nullDevice
                guard (try? p.run()) != nil else { cont.resume(returning: 0); return }
                let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
                cont.resume(returning: Double(String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0)
            }
        }
    }

    static func readOffsets(_ folder: URL) -> (sys: Double, mic: Double) {
        guard let d = try? Data(contentsOf: folder.appendingPathComponent("offsets.json")),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Double] else { return (0, 0) }
        return (j["sys"] ?? 0, j["mic"] ?? 0)
    }

    /// FLAC (mic.flac / sistema.flac) -> reunion.opus. Virtual: estereo, L = micrófono, R = sistema.
    /// Sirve tanto al detener como para recuperar tras un corte. Borra los FLAC solo si todo salio bien.
    static func finalize(folder: URL, virtual: Bool, offsets: (sys: Double, mic: Double)? = nil) async throws -> URL {
        let fm = FileManager.default
        let mic = folder.appendingPathComponent("mic.flac"), sys = folder.appendingPathComponent("sistema.flac")
        let out = folder.appendingPathComponent("reunion.opus")
        let hasMic = fm.fileExists(atPath: mic.path) && ((try? fm.attributesOfItem(atPath: mic.path)[.size] as? Int) ?? 0) > 0
        let hasSys = fm.fileExists(atPath: sys.path) && ((try? fm.attributesOfItem(atPath: sys.path)[.size] as? Int) ?? 0) > 0
        guard hasMic || hasSys else { throw MinutaError.ffmpeg("no hay audio grabado") }

        if virtual && hasMic && hasSys {
            let o = offsets ?? readOffsets(folder)
            let fc = "[0:a]aresample=48000,adelay=\(Int(o.mic * 1000))[l];" +
                     "[1:a]aresample=48000,adelay=\(Int(o.sys * 1000))[r];" +
                     "[l][r]join=inputs=2:channel_layout=stereo:map=0.0-FL|1.0-FR[out]"
            try await runFFmpeg(["-y", "-i", mic.path, "-i", sys.path, "-filter_complex", fc, "-map", "[out]",
                                 "-c:a", "libopus", "-b:a", "64k", "-application", "voip", out.path])
        } else {
            try await runFFmpeg(["-y", "-i", (hasMic ? mic : sys).path, "-ac", "1", "-c:a", "libopus",
                                 "-b:a", "32k", "-application", "voip", out.path])
        }
        try? fm.removeItem(at: mic); try? fm.removeItem(at: sys)
        return out
    }
}
