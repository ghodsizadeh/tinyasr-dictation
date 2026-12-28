import Darwin
import Foundation

struct DictationError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum Language: String, CaseIterable {
    case en, fa
    var title: String { self == .en ? "English" : "فارسی" }
}

enum TinyASR {
    private struct Word: Decodable { let text: String }

    static func transcribe(_ pcm: Data, language: Language, timeout: TimeInterval = 20) throws -> String {
        guard !pcm.isEmpty else { return "" }
        guard let helper = Bundle.main.url(forAuxiliaryExecutable: "pi-voice-tinyasr"),
              let model = Bundle.main.url(forResource: "en-fa", withExtension: "tzf"),
              let vad = Bundle.main.url(forResource: "silero_vad", withExtension: "onnx") else {
            throw DictationError("The TinyASR helper or model is missing. Rebuild the app.")
        }
        let task = Process()
        let input = Pipe()
        let output = Pipe()
        let errors = Pipe()
        task.executableURL = helper
        task.arguments = [model.path, vad.path, language.rawValue]
        task.standardInput = input
        task.standardOutput = output
        task.standardError = errors
        try task.run()
        // Killing the helper closes its pipes, which unblocks the reads and writes below.
        let deadline = DispatchWorkItem { if task.isRunning { kill(task.processIdentifier, SIGKILL) } }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout, execute: deadline)
        let started = ProcessInfo.processInfo.systemUptime
        let io = DispatchGroup()
        var message = Data()
        DispatchQueue.global(qos: .userInitiated).async(group: io) {
            message = errors.fileHandleForReading.readDataToEndOfFile()
        }
        DispatchQueue.global(qos: .userInitiated).async(group: io) {
            defer { try? input.fileHandleForWriting.close() }
            do { try input.fileHandleForWriting.write(contentsOf: pcm) }
            catch { if task.isRunning { task.terminate() } }
        }
        let response = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        deadline.cancel()
        io.wait()
        if task.terminationReason == .uncaughtSignal, ProcessInfo.processInfo.systemUptime - started >= timeout {
            throw DictationError("TinyASR stopped responding. Try again.")
        }
        guard task.terminationStatus == 0 else {
            throw DictationError("TinyASR failed. " + String(decoding: message.prefix(120), as: UTF8.self))
        }
        let decoder = JSONDecoder()
        return try response.split(separator: 10).flatMap { try decoder.decode([Word].self, from: Data($0)) }
            .map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Words recognized so far. The tail is the newest guess and may still change.
struct LiveText: Equatable {
    var settled = ""
    var tail = ""
    var isEmpty: Bool { settled.isEmpty && tail.isEmpty }
}

/// Streams a recording to a helper process and reports words while the user is still speaking.
final class LiveTranscriber {
    private struct Word: Decodable { let text: String }
    private struct Event: Decodable {
        let type: String
        let words: [Word]?
        let open: [Word]?
        let tail: [Word]?
    }

    /// Called on the main queue.
    var onUpdate: ((LiveText) -> Void)?
    private(set) var bytesSent = 0
    private let task = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let writes = DispatchQueue(label: "local.tinyasr.dictation.live", qos: .userInitiated)
    // Used only by the reading handler, which runs serially.
    private var unread = Data()
    private var committed: [String] = []
    private var last = LiveText()

    init(language: Language) throws {
        guard let helper = Bundle.main.url(forAuxiliaryExecutable: "tinyasr-live"),
              let model = Bundle.main.url(forResource: "en-fa", withExtension: "tzf"),
              let vad = Bundle.main.url(forResource: "silero_vad", withExtension: "onnx") else {
            throw DictationError("The live TinyASR helper or model is missing. Rebuild the app.")
        }
        task.executableURL = helper
        task.arguments = [model.path, vad.path, language.rawValue]
        task.standardInput = input
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let self else { handle.readabilityHandler = nil; return }
            self.read(data)
        }
        do { try task.run() } catch {
            output.fileHandleForReading.readabilityHandler = nil
            throw error
        }
    }

    deinit { stop() }

    /// Never blocks. If the helper falls behind, audio waits in the queue.
    func feed(_ pcm: Data) {
        guard !pcm.isEmpty else { return }
        bytesSent += pcm.count
        let handle = input.fileHandleForWriting
        writes.async { try? handle.write(contentsOf: pcm) }
    }

    /// Ends right away. The final transcript comes from a separate pass over the whole recording.
    func stop() {
        output.fileHandleForReading.readabilityHandler = nil
        if task.isRunning { kill(task.processIdentifier, SIGKILL) }
    }

    private func read(_ data: Data) {
        unread.append(data)
        var text = last
        while let end = unread.firstIndex(of: 10) {
            let line = Data(unread[..<end])
            unread = Data(unread[(end + 1)...])
            guard let events = try? JSONDecoder().decode([Event].self, from: line) else { continue }
            for event in events {
                let words = (event.words ?? []).map(\.text)
                switch event.type {
                case "commit":
                    committed += words
                    text = LiveText(settled: committed.joined(separator: " "))
                case "partial":
                    // The model guesses an ending for unfinished sentences. Hide it until it is final.
                    let open = (event.open ?? []).map(\.text).joined(separator: " ")
                        .trimmingCharacters(in: CharacterSet(charactersIn: ".?!؟…"))
                    text = LiveText(settled: (committed + (open.isEmpty ? [] : [open])).joined(separator: " "),
                                    tail: (event.tail ?? []).map(\.text).joined(separator: " "))
                default: break
                }
            }
        }
        guard text != last else { return }
        last = text
        DispatchQueue.main.async { [weak self] in self?.onUpdate?(text) }
    }
}
