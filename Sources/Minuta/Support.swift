import Foundation

enum Paths {
    static let support = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Minuta")
    static let audio = support.appendingPathComponent("audio")
    static let dbURL = support.appendingPathComponent("minuta.sqlite")
    static var python: URL { support.appendingPathComponent("venv/bin/python") }
}

enum RecordMode: String { case virtual, inPerson }

enum MinutaError: LocalizedError {
    case notSetUp, micDenied, noDisplay, ffmpegMissing, ffmpeg(String), transcribe(String)
    var errorDescription: String? {
        switch self {
        case .notSetUp: return "Falta el motor de transcripción. Ejecuta Scripts/setup.sh."
        case .micDenied: return "Sin permiso de micrófono (Ajustes > Privacidad > Micrófono)."
        case .noDisplay: return "No se encontró ninguna pantalla para capturar audio."
        case .ffmpegMissing: return "Falta ffmpeg (brew install ffmpeg)."
        case .ffmpeg(let m): return "ffmpeg falló: \(m)"
        case .transcribe(let m): return "Transcripción falló: \(m)"
        }
    }
}

func formatTime(_ s: Double) -> String {
    let t = Int(max(0, s))
    return t >= 3600
        ? String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
        : String(format: "%02d:%02d", t / 60, t % 60)
}
