import Foundation

/// Runs `listen.py` next to a recording. It converts the last seconds again and again with the
/// same model as the MIDI file, so key and chords can be shown while recording. About a second
/// behind, but far more reliable than the quick look of `LiveMeter`.
final class Listener: @unchecked Sendable {
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "listener", qos: .userInitiated)
    private var process: Process?
    private var input: FileHandle?
    private var waiting = 0
    private var midi = MidiFile(notes: []), until = 0.0, looks = 0, failed = false

    /// What it has understood so far. `looks` counts the updates.
    struct State { let midi: MidiFile, until: Double, looks: Int, failed: Bool }
    var state: State { lock.lock(); defer { lock.unlock() }; return State(midi: midi, until: until, looks: looks, failed: failed) }

    init(rate: Double, resources: URL = Bundle.main.resourceURL!) {
        let p = Process(), sound = Pipe(), out = Pipe()
        p.executableURL = resources.appending(path: "python/bin/python3")
        p.arguments = ["-I", "-B", resources.appending(path: "app/listen.py").path, String(Int(rate))]
        p.standardInput = sound
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        // If the process ends early, writing to it must fail quietly instead of ending the app.
        _ = fcntl(sound.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do { try p.run() } catch { failed = true; return }
        process = p
        input = sound.fileHandleForWriting
        DispatchQueue.global().async { [weak self] in
            var buffer = Data()
            while case let data = out.fileHandleForReading.availableData, !data.isEmpty {
                buffer.append(data)
                while let end = buffer.firstIndex(of: 10) {
                    self?.read(String(decoding: buffer[..<end], as: UTF8.self))
                    buffer = Data(buffer[(end + 1)...])
                }
            }
            self?.lost()
        }
    }

    private func read(_ line: String) {
        let fields = line.components(separatedBy: "\t")
        guard fields[0] == "NOTES" else { return }
        lock.lock(); defer { lock.unlock() }
        if let time = midi.take(live: fields.dropFirst()) { until = time; looks += 1 }
    }

    private func lost() { lock.lock(); defer { lock.unlock() }; failed = true }

    /// Called on the audio thread, which must not wait for the other process.
    func hear(_ samples: [Float]) {
        lock.lock()
        // Should it hang, a minute of sound is enough to keep.
        let full = failed || waiting > 48_000 * 60
        if full { failed = true } else { waiting += samples.count }
        lock.unlock()
        guard !full else { return }
        queue.async { [self] in
            do { try samples.withUnsafeBytes { try input?.write(contentsOf: Data($0)) } } catch { lost() }
            lock.lock(); waiting -= samples.count; lock.unlock()
        }
    }

    func stop() {
        process?.terminate()
        queue.async { [self] in try? input?.close(); input = nil }
    }
}
