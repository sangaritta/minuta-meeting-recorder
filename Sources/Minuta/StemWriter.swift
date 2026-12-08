import AVFoundation
import CoreMedia

/// Manda PCM a un ffmpeg que escribe FLAC en vivo (mono). FLAC no tiene indice final: si la app muere,
/// ffmpeg recibe EOF y cierra limpio; si se va la luz, el archivo se lee hasta el ultimo frame.
final class StemWriter {
    let url: URL
    private var proc: Process?
    private var handle: FileHandle?
    private var closed = false
    private let lock = NSLock()
    private(set) var firstPTS: Double?

    init(url: URL) { self.url = url }

    func append(_ sb: CMSampleBuffer) {
        guard let pcm = Self.pcmBuffer(from: sb) else { return }
        let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sb))
        lock.lock(); defer { lock.unlock() }
        if firstPTS == nil { firstPTS = pts }
        write(pcm)
    }

    func append(_ pcm: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        write(pcm)
    }

    private func write(_ pcm: AVAudioPCMBuffer) {
        guard !closed, let data = Self.interleaved(pcm) else { return }
        if proc == nil { launch(rate: pcm.format.sampleRate, channels: Int(pcm.format.channelCount)) }
        try? handle?.write(contentsOf: data)
    }

    private func launch(rate: Double, channels: Int) {
        guard let ff = Media.ffmpeg else { closed = true; return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ff)
        p.arguments = ["-hide_banner", "-loglevel", "error", "-y",
                       "-f", "f32le", "-ar", "\(Int(rate))", "-ac", "\(channels)", "-i", "pipe:0",
                       "-ac", "1", "-c:a", "flac", "-compression_level", "2", url.path]
        let pipe = Pipe()
        p.standardInput = pipe
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { closed = true; return }
        proc = p; handle = pipe.fileHandleForWriting
    }

    /// Cierra la entrada y espera a que ffmpeg termine de escribir.
    func finish() async {
        lock.lock()
        closed = true
        let p = proc, h = handle
        lock.unlock()
        try? h?.close()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async { p?.waitUntilExit(); c.resume() }
        }
    }

    static func interleaved(_ pcm: AVAudioPCMBuffer) -> Data? {
        let n = Int(pcm.frameLength), ch = Int(pcm.format.channelCount)
        guard n > 0, let cd = pcm.floatChannelData else { return nil }
        if pcm.format.isInterleaved { return Data(bytes: cd[0], count: n * ch * 4) }
        var out = [Float](repeating: 0, count: n * ch)
        for c in 0..<ch { let src = cd[c]; for i in 0..<n { out[i * ch + c] = src[i] } }
        return out.withUnsafeBytes { Data($0) }
    }

    static func pcmBuffer(from sb: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let desc = CMSampleBufferGetFormatDescription(sb),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc) else { return nil }
        var sd = asbd.pointee
        guard let format = AVAudioFormat(streamDescription: &sd) else { return nil }
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sb))
        guard frames > 0, let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buf.frameLength = frames
        let st = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sb, at: 0, frameCount: Int32(frames), into: buf.mutableAudioBufferList)
        return st == noErr ? buf : nil
    }
}
