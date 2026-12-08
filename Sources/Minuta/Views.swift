import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct StatusLabel: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: state.isRecording ? "record.circle.fill" : "waveform.circle")
            if state.isRecording { Text(state.elapsedString).monospacedDigit() }
            else if state.transcribingCount > 0 { Image(systemName: "text.bubble") }
        }
    }
}

struct MenuView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Minuta").font(.headline)
                Spacer()
                Text("⌃⌥R").font(.caption.monospaced()).foregroundStyle(.secondary)
            }

            Picker("", selection: $state.modeRaw) {
                Text("Virtual").tag(RecordMode.virtual.rawValue)
                Text("Presencial").tag(RecordMode.inPerson.rawValue)
            }
            .pickerStyle(.segmented).labelsHidden().disabled(state.isRecording)

            Text(state.mode == .virtual ? "Audio del sistema + tu micrófono (Teams, Zoom, Meet…)"
                                        : "Solo micrófono (reunión en persona)")
                .font(.caption).foregroundStyle(.secondary)

            Picker("Micrófono", selection: $state.micID) {
                Text("Predeterminado del sistema").tag("default")
                ForEach(state.mics) { Text($0.name).tag($0.id) }
            }
            .disabled(state.isRecording)

            Button { state.toggleRecording() } label: {
                HStack {
                    Image(systemName: state.isRecording ? "stop.fill" : "record.circle")
                    Text(state.isRecording ? "Detener · \(state.elapsedString)" : "Iniciar grabación")
                }.frame(maxWidth: .infinity)
            }
            .controlSize(.large).buttonStyle(.borderedProminent)
            .tint(state.isRecording ? .red : .accentColor)

            HStack {
                Button("Importar audio/video…") { state.pickFiles() }
                Spacer()
                Picker("Idioma", selection: $state.language) {
                    Text("Auto").tag("auto"); Text("Español").tag("es"); Text("English").tag("en")
                }.labelsHidden().fixedSize()
            }
            Picker("Motor", selection: $state.engine) {
                Text("Apple (rápido)").tag("apple")
                Text("Whisper (máx. precisión)").tag("whisper")
            }

            if !state.engineReady {
                Label("Falta el motor: ejecuta Scripts/setup.sh", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
            if !Permissions.allOK {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Faltan permisos: " + Permissions.missing.joined(separator: ", "), systemImage: "lock.trianglebadge.exclamationmark")
                        .font(.caption).foregroundStyle(.orange)
                    Button("Abrir ajustes de privacidad") { Permissions.openSettings() }.font(.caption)
                }
            }
            if state.transcribingCount > 0 {
                HStack { ProgressView().controlSize(.small); Text("Transcribiendo (\(state.transcribingCount))…").font(.caption) }
            }
            if let m = state.message {
                Text(m).font(.caption).foregroundStyle(.red)
                if state.permissionHelp {
                    Button("Abrir ajustes de privacidad") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                    }.font(.caption)
                }
            }

            Divider()
            ForEach(state.recordings.prefix(4)) { r in
                Button {
                    state.selectedID = r.id; openHistory()
                } label: {
                    HStack {
                        Text(r.title).lineLimit(1)
                        Spacer()
                        StatusIcon(status: r.status)
                    }
                }.buttonStyle(.plain)
            }
            HStack {
                Button("Historial") { openHistory() }
                Spacer()
                Button("Salir") { state.quit() }
            }
        }
        .padding(14).frame(width: 330)
        .onAppear { state.refreshMics() }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            for p in providers {
                p.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { item, _ in
                    if let d = item as? Data, let url = URL(dataRepresentation: d, relativeTo: nil) {
                        Task { @MainActor in state.importFiles([url]) }
                    }
                }
            }
            return true
        }
    }

    private func openHistory() {
        openWindow(id: "history")
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct StatusIcon: View {
    let status: String
    var body: some View {
        switch status {
        case "done": Image(systemName: "checkmark.circle").foregroundStyle(.green)
        case "error": Image(systemName: "exclamationmark.circle").foregroundStyle(.red)
        default: ProgressView().controlSize(.small)
        }
    }
}

struct HistoryView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        NavigationSplitView {
            List(state.recordings, selection: $state.selectedID) { r in
                VStack(alignment: .leading, spacing: 2) {
                    HStack { Text(r.title).lineLimit(1); Spacer(); StatusIcon(status: r.status) }
                    Text("\(r.createdAt.formatted(date: .abbreviated, time: .shortened)) · \(formatTime(r.duration))")
                        .font(.caption).foregroundStyle(.secondary)
                }.tag(r.id)
            }
            .searchable(text: $state.search, prompt: "Buscar en transcripciones")
            .navigationSplitViewColumnWidth(min: 240, ideal: 280)
        } detail: {
            if let id = state.selectedID, let rec = state.recordings.first(where: { $0.id == id }) {
                RecordingDetail(rec: rec).id("\(rec.id)-\(rec.status)")
            } else {
                Text("Selecciona una grabación").foregroundStyle(.secondary)
            }
        }
        .frame(minWidth: 760, minHeight: 480)
    }
}

struct RecordingDetail: View {
    @EnvironmentObject var state: AppState
    let rec: Recording
    @State private var segments: [Segment] = []
    @State private var title = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Título", text: $title).textFieldStyle(.plain).font(.title2.bold())
                .onSubmit { state.rename(rec, to: title) }
            Text("\(rec.createdAt.formatted(date: .complete, time: .shortened)) · \(formatTime(rec.duration))" +
                 (rec.language.map { " · \($0)" } ?? ""))
                .font(.caption).foregroundStyle(.secondary)

            HStack {
                Button("Copiar") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(state.transcriptText(rec), forType: .string)
                }
                Button("Exportar .txt") { export() }
                Button("Mostrar en Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: rec.audioPath)])
                }
                Button("Re-transcribir") { state.retranscribe(rec) }.disabled(rec.status == "transcribing")
                Spacer()
                Button("Eliminar", role: .destructive) { state.delete(rec) }
            }

            Divider()
            switch rec.status {
            case "recording":
                HStack { ProgressView(); Text("Grabando…") }.frame(maxHeight: .infinity)
            case "transcribing":
                HStack { ProgressView(); Text("Transcribiendo en tu equipo…") }.frame(maxHeight: .infinity)
            case "error":
                Text(rec.error ?? "Error").foregroundStyle(.red).textSelection(.enabled)
            default:
                if segments.isEmpty {
                    Text("Sin voz detectada.").foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(segments) { s in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(formatTime(s.start)).font(.caption.monospaced()).foregroundStyle(.secondary)
                                    VStack(alignment: .leading, spacing: 1) {
                                        if !s.speaker.isEmpty { Text(s.speaker).font(.caption.bold()).foregroundStyle(s.speaker == "Yo" ? .blue : .orange) }
                                        Text(s.text)
                                    }
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    }
                }
            }
        }
        .padding(16)
        .onAppear { title = rec.title; segments = state.segments(rec.id) }
    }

    private func export() {
        let p = NSSavePanel()
        p.nameFieldStringValue = rec.title + ".txt"
        if p.runModal() == .OK, let url = p.url {
            try? state.transcriptText(rec).write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
