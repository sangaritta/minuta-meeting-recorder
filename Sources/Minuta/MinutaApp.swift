import Carbon
import SwiftUI

@main
struct MinutaApp: App {
    @StateObject private var state = AppState.shared

    init() {
        signal(SIGPIPE, SIG_IGN)   // escribir a un ffmpeg ya cerrado no debe matar la app
        // Ctrl + Opt + R: iniciar / detener
        HotKey.register(keyCode: 15, modifiers: UInt32(controlKey | optionKey)) {
            Task { @MainActor in AppState.shared.toggleRecording() }
        }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView().environmentObject(state)
        } label: {
            StatusLabel().environmentObject(state)
        }
        .menuBarExtraStyle(.window)

        Window("Minuta", id: "history") {
            HistoryView().environmentObject(state)
        }
        .defaultSize(width: 900, height: 600)
    }
}
