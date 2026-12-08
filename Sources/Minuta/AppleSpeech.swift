import AVFoundation
import Foundation
import Speech

/// Reconocimiento de voz de Apple (SpeechTranscriber, macOS 26). Todo en el equipo, casi sin memoria:
/// 106 min de audio en ~30 s y ~25 MB. Sin hablantes: eso lo aportan los canales y Teams.
@available(macOS 26.0, *)
enum AppleSpeech {
    static func locale(for language: String) -> Locale {
        switch language {
        case "en": return Locale(identifier: "en-US")
        case "es": return Locale(identifier: "es-MX")
        default: return Locale(identifier: "es-MX")    // Apple no autodetecta; el idioma habitual por defecto
        }
    }

    static func run(audio: URL, language: String) async throws -> TranscriptResult {
        guard SpeechTranscriber.isAvailable else { throw MinutaError.transcribe("El reconocimiento de voz de Apple no está disponible.") }
        let loc = locale(for: language)
        let transcriber = SpeechTranscriber(locale: loc, transcriptionOptions: [],
                                            reportingOptions: [], attributeOptions: [.audioTimeRange])
        // modelo del sistema: macOS lo descarga una vez si falta
        if let req = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await req.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let file = try AVAudioFile(forReading: audio)

        let collector = Task { () -> [TranscriptResult.Seg] in
            var out: [TranscriptResult.Seg] = []
            for try await r in transcriber.results where r.isFinal {
                out += split(r.text)
            }
            return out
        }
        if let last = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            try await analyzer.cancelAndFinishNow()
        }
        let segs = try await collector.value
        return TranscriptResult(language: loc.language.languageCode?.identifier, segments: segs)
    }

    /// Apple entrega bloques largos: se parten en las pausas (>0.8 s), al cerrar una frase o a ~20 s.
    private static func split(_ text: AttributedString) -> [TranscriptResult.Seg] {
        var segs: [TranscriptResult.Seg] = []
        var buf = "", start = 0.0, end = 0.0, open = false
        func flush() {
            let t = buf.trimmingCharacters(in: .whitespacesAndNewlines)
            if open, !t.isEmpty { segs.append(.init(start: start, end: end, text: t)) }
            buf = ""; open = false
        }
        for run in text.runs {
            let piece = String(text[run.range].characters)
            guard let rng = run.audioTimeRange else { buf += piece; continue }
            let s = rng.start.seconds, e = rng.end.seconds
            if open, (s - end > 0.8) || (e - start > 20) || (buf.last.map { ".?!".contains($0) } == true && s - end > 0.3) { flush() }
            if !open { start = s; open = true }
            buf += piece; end = e
        }
        flush()
        if segs.isEmpty {   // sin tiempos: todo el bloque como un segmento
            let t = String(text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { segs.append(.init(start: 0, end: 0, text: t)) }
        }
        return segs
    }
}
