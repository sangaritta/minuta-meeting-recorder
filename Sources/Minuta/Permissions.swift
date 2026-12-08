import AVFoundation
import ApplicationServices
import CoreGraphics
import AppKit

/// Pide todos los permisos en el primer arranque, uno tras otro, para no apilar diálogos.
enum Permissions {
    static var micOK: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }
    static var screenOK: Bool { CGPreflightScreenCaptureAccess() }
    static var axOK: Bool { AXIsProcessTrusted() }
    static var allOK: Bool { micOK && screenOK && axOK }

    @MainActor static func requestMissing() async {
        let d = UserDefaults.standard
        NSApp.activate(ignoringOtherApps: true)
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        }
        // macOS solo muestra estos diálogos una vez; si ya se pidieron, no insistimos
        if !screenOK, !d.bool(forKey: "askedScreen") {
            d.set(true, forKey: "askedScreen")
            _ = CGRequestScreenCaptureAccess()
            try? await Task.sleep(for: .seconds(2))
        }
        if !axOK, !d.bool(forKey: "askedAX") {
            d.set(true, forKey: "askedAX")
            _ = SpeakerWatcher.requestAccess()
        }
    }

    /// Lista legible de lo que falta, para mostrarlo en el menú.
    static var missing: [String] {
        var m: [String] = []
        if !micOK { m.append("Micrófono") }
        if !screenOK { m.append("Grabación de pantalla y audio del sistema") }
        if !axOK { m.append("Accesibilidad (nombres en Teams)") }
        return m
    }

    static func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy")!)
    }
}
