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
