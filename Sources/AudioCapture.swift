import AVFoundation
import Foundation

/// Converts hardware-rate buffers into mono 16 kHz Float32 PCM for TinyASR.
final class PCM16kBuffer {
    static let sampleRate = 16_000
    static let draftSeconds = 15
    private var converter: AVAudioConverter
    private let limit: Int
    private let lock = NSLock()
    private var pcm = Data()
    private var peak: Float = 0
    private var accepting = true
    private var conversionError: Error?

    init(inputFormat: AVAudioFormat, maxSeconds: Int) throws {
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                         sampleRate: Double(Self.sampleRate), channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inputFormat, to: format) else {
            throw DictationError("Unsupported microphone or audio format.")
        }
        self.converter = converter
        self.limit = maxSeconds * Self.sampleRate * MemoryLayout<Float>.size
    }

    func append(_ input: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard accepting, conversionError == nil, pcm.count < limit else { return }
        // A new microphone can have a different sample rate or channel count.
        if input.format != converter.inputFormat {
            guard let next = AVAudioConverter(from: input.format, to: converter.outputFormat) else {
                conversionError = DictationError("Unsupported microphone or audio format.")
                return
            }
            converter = next
        }
        let ratio = converter.outputFormat.sampleRate / input.format.sampleRate
        let capacity = AVAudioFrameCount(ceil(Double(input.frameLength) * ratio)) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity) else { return }
        var sent = false
        var error: NSError?
        let result = converter.convert(to: output, error: &error) { _, status in
            if sent {
                status.pointee = .noDataNow
                return nil
            }
            sent = true
            status.pointee = .haveData
            return input
        }
        if result == .error {
            conversionError = error ?? DictationError("Couldn’t convert audio to 16 kHz.")
            return
        }
        guard let samples = output.floatChannelData?[0] else { return }
        let count = min(Int(output.frameLength) * MemoryLayout<Float>.size, limit - pcm.count)
        for i in 0..<Int(output.frameLength) { peak = max(peak, abs(samples[i])) }
        pcm.append(UnsafeRawPointer(samples).assumingMemoryBound(to: UInt8.self), count: count)
    }

    func poll(draft: Bool) -> (Float, Data) {
        lock.lock()
        defer { lock.unlock() }
        defer { peak = 0 }
        return (peak, draft ? Data(pcm.suffix(Self.draftSeconds * Self.sampleRate * MemoryLayout<Float>.size)) : Data())
    }

    func finish() throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        accepting = false
        if let conversionError { throw conversionError }
        let result = pcm
        pcm = Data()
        return result
    }
}

final class AudioCapture {
    static let maxSeconds = 90
    private static let maxRestarts = 10
    private var engine = AVAudioEngine()
    private var buffer: PCM16kBuffer?
    private var observer: NSObjectProtocol?
    private var restarts = 0
    private var restartPending = false
    /// Called on the main queue when the microphone is lost and can't be replaced.
    var onInterruption: (() -> Void)?

    deinit { stopObserving() }

    func start() throws { try startEngine() }

    private func startEngine() throws {
        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw DictationError("No microphone is available.")
        }
        // Keep what was already recorded when restarting on another device.
        let buffer = try self.buffer ?? PCM16kBuffer(inputFormat: inputFormat, maxSeconds: Self.maxSeconds)
        input.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { input, _ in
            buffer.append(input)
        }
        do {
            engine.prepare()
            try engine.start()
            self.buffer = buffer
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            self?.scheduleRestart()
        }
    }

    private func stopObserving() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    /// The engine stops itself when the audio device changes. Give the new device a moment to settle.
    private func scheduleRestart() {
        guard buffer != nil, !restartPending else { return }
        restartPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            self.restartPending = false
            guard self.buffer != nil else { return }
            self.restarts += 1
            guard self.restarts <= Self.maxRestarts else { self.onInterruption?(); return }
            self.stopObserving()
            self.engine.inputNode.removeTap(onBus: 0)
            self.engine.stop()
            self.engine = AVAudioEngine()
            do { try self.startEngine() } catch { self.scheduleRestart() }
        }
    }

    func poll(draft: Bool) -> (Float, Data) {
        buffer?.poll(draft: draft) ?? (0, Data())
    }

    func stop() throws -> Data {
        guard let buffer else { return Data() }
        stopObserving()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.buffer = nil
        return try buffer.finish()
    }

    // Smoke-test the same converter as live recording, without microphone permissions.
    static func readFile(_ url: URL, testDraft: Language? = nil) throws -> Data {
        let file = try AVAudioFile(forReading: url)
        guard Double(file.length) / file.processingFormat.sampleRate <= Double(maxSeconds),
              let chunk = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 2048) else {
            throw DictationError("Test audio must be at most \(maxSeconds) seconds.")
        }
        let buffer = try PCM16kBuffer(inputFormat: file.processingFormat, maxSeconds: maxSeconds)
        var tested = false
        while file.framePosition < file.length {
            try file.read(into: chunk)
            if chunk.frameLength == 0 { break }
            buffer.append(chunk)
            if let testDraft, !tested, Double(file.framePosition) >= file.processingFormat.sampleRate * 1.25 {
                let (peak, draft) = buffer.poll(draft: true)
                guard peak > 0.003, try !TinyASR.transcribe(draft, language: testDraft).isEmpty else {
                    throw DictationError("Missing input levels or draft.")
                }
                tested = true
            }
        }
        if testDraft != nil && !tested { throw DictationError("Audio too short for draft.") }
        return try buffer.finish()
    }
}
