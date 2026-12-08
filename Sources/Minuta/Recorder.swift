import AVFoundation
import CoreAudio
import AudioToolbox
import ScreenCaptureKit

struct MicDevice: Identifiable, Hashable { let id: String; let name: String }

enum Mics {
    static func list() -> [MicDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified)
            .devices.map { MicDevice(id: $0.uniqueID, name: $0.localizedName) }
    }

    static func deviceID(uid: String) -> AudioDeviceID? {
        var cf = uid as CFString
        var dev = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        let st = withUnsafeMutablePointer(to: &cf) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
                                       UInt32(MemoryLayout<CFString>.size), $0, &size, &dev)
        }
        return st == noErr && dev != 0 ? dev : nil
    }
}

/// Captura audio del sistema + microfono (reunion virtual) o solo microfono (presencial).
/// Sin driver virtual: ScreenCaptureKit (macOS 15+). El video se descarta.
/// Durante la grabacion cada fuente va a su propio FLAC (a prueba de cortes); al detener se
/// mezclan en un solo reunion.opus estereo: canal izquierdo = microfono, derecho = audio del sistema.
final class Recorder: NSObject, SCStreamOutput, SCStreamDelegate {
    struct Result { let audioURL: URL; let duration: TimeInterval }

    private var stream: SCStream?
    private var engine: AVAudioEngine?
    private var sysWriter: StemWriter?
    private var micWriter: StemWriter?
    private var startedAt = Date()
    private var mode: RecordMode = .virtual
    private var folder: URL?
    private var offsetsSaved = false
    private let queue = DispatchQueue(label: "minuta.capture")
    var onError: ((String) -> Void)?

    func start(mode: RecordMode, folder: URL, micID: String?) async throws {
        guard Media.ffmpeg != nil else { throw MinutaError.ffmpegMissing }
        self.mode = mode; self.folder = folder; offsetsSaved = false
        startedAt = Date()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw MinutaError.micDenied }

        switch mode {
        case .virtual:
            sysWriter = StemWriter(url: folder.appendingPathComponent("sistema.flac"))
            micWriter = StemWriter(url: folder.appendingPathComponent("mic.flac"))
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first else { throw MinutaError.noDisplay }
            let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
            let cfg = SCStreamConfiguration()
            cfg.capturesAudio = true
            cfg.excludesCurrentProcessAudio = true
            cfg.captureMicrophone = true
            if let micID { cfg.microphoneCaptureDeviceID = micID }
            cfg.sampleRate = 48_000
            cfg.channelCount = 2
            cfg.width = 2; cfg.height = 2
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: 1)
            let s = SCStream(filter: filter, configuration: cfg, delegate: self)
            try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
            try s.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue)
            try await s.startCapture()
            stream = s

        case .inPerson:
            let w = StemWriter(url: folder.appendingPathComponent("mic.flac"))
            micWriter = w
            let e = AVAudioEngine()
            let input = e.inputNode
            if let micID, let dev = Mics.deviceID(uid: micID), let au = input.audioUnit {
                var d = dev
                AudioUnitSetProperty(au, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                     &d, UInt32(MemoryLayout<AudioDeviceID>.size))
            }
            input.installTap(onBus: 0, bufferSize: 4096, format: input.outputFormat(forBus: 0)) { buf, _ in
                w.append(buf)
            }
            try e.start()
            engine = e
        }
    }

    func stop() async -> Result? {
        if let stream { try? await stream.stopCapture() }
        stream = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        await sysWriter?.finish(); await micWriter?.finish()
        let duration = Date().timeIntervalSince(startedAt)
        var off = (sys: 0.0, mic: 0.0)
        if let s = sysWriter?.firstPTS, let m = micWriter?.firstPTS { off = Self.offsets(s, m) }
        sysWriter = nil; micWriter = nil
        guard let folder else { return nil }
        do {
            let out = try await Media.finalize(folder: folder, virtual: mode == .virtual, offsets: off)
            return Result(audioURL: out, duration: duration)
        } catch {
            onError?("No se pudo generar el audio final (los FLAC siguen en la carpeta): \(error.localizedDescription)")
            return nil
        }
    }

    private static func offsets(_ s: Double, _ m: Double) -> (sys: Double, mic: Double) {
        let base = min(s, m)
        let o = (sys: s - base, mic: m - base)
        return (o.sys > 30 || o.mic > 30) ? (0, 0) : o      // relojes incoherentes
    }

    /// Guarda los desfases en cuanto se conocen, para poder recuperar tras un corte.
    private func saveOffsetsIfReady() {
        guard !offsetsSaved, let f = folder, let s = sysWriter?.firstPTS, let m = micWriter?.firstPTS else { return }
        offsetsSaved = true
        let o = Self.offsets(s, m)
        try? JSONSerialization.data(withJSONObject: ["sys": o.sys, "mic": o.mic])
            .write(to: f.appendingPathComponent("offsets.json"))
    }

    // MARK: SCStreamOutput
    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sb.isValid else { return }
        switch type {
        case .audio: sysWriter?.append(sb); saveOffsetsIfReady()
        case .microphone: micWriter?.append(sb); saveOffsetsIfReady()
        default: break
        }
    }

    // MARK: SCStreamDelegate
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onError?(error.localizedDescription)
    }
}
