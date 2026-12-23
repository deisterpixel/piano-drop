import AVFoundation
import CoreAudio
import SwiftUI

/// An audio input of this Mac: a microphone, an interface or a virtual device
/// such as the ones OSX Patchbay or other routing apps create.
struct InputDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let isDefault: Bool
}

enum AudioInputs {
    static func all() -> [InputDevice] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        let fallback = defaultInput()
        return ids.filter { inputChannels($0) > 0 }.compactMap { id in
            guard let name = string(id, kAudioObjectPropertyName), let uid = string(id, kAudioDevicePropertyDeviceUID)
            else { return nil }
            return InputDevice(id: id, uid: uid, name: name, isDefault: id == fallback)
        }
        .sorted { ($0.isDefault ? 0 : 1, $0.name) < ($1.isDefault ? 0 : 1, $1.name) }
    }

    static func defaultInput() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return status == noErr && id != 0 ? id : nil
    }

    private static func inputChannels(_ id: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                                 mScope: kAudioDevicePropertyScopeInput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }
}

/// What the window shows while listening: the waveform, how strongly each white key of a piano
/// (A0 to C8) sounds, and single notes as they are struck. This is a quick look for the eye; the
/// MIDI file is made from the whole recording afterwards. Written on the audio thread, read when
/// drawing.
final class LiveMeter: @unchecked Sendable {
    struct Snapshot {
        /// The last seconds, lowest and highest sample at `OpenPiece.waveRate`.
        let wave: [(Float, Float)]
        let levels: [Double]
        /// Notes of the last seconds; those still sounding end now.
        let notes: [PianoNote]
        let time: Double
    }

    static let keys = 52
    /// Seconds of waveform to keep.
    static let waveSeconds = 6.0
    private struct Note {
        let pitch: Int, start: Double
        var end: Double?, peak: Double
        /// The loudest tone around it, which it is compared with.
        let reference: Double

        /// The velocity is about what the MIDI file will say.
        func piano(_ now: Double) -> PianoNote {
            PianoNote(pitch: pitch, start: start, end: end ?? now, velocity: 25 + Int(60 * min(peak / max(reference, 1e-9), 1)))
        }
    }
    private let lock = NSLock()
    private var wave: [(Float, Float)] = []
    private var levels = [Double](repeating: 0, count: keys)
    private var notes: [Note] = []
    private var time = 0.0
    private var updated = Date.distantPast
    private var held = false

    // Only used on the audio thread. The history is long enough to tell low semitones apart,
    // however small the pieces are in which a source delivers its sound.
    private static let window = 8192
    private var history = [Float]()
    private var waiting = 0
    private var chunk = [Float]()
    private var frames: [[Double]] = []
    private var reference = 0.0
    /// For how many looks in a row a pitch has been clear. An attack is noise at first.
    private var steady = [Int](repeating: 0, count: 88)

    func snapshot() -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        // Sound comes in steps; the clock in between keeps the notes moving evenly.
        let now = held ? time : time + min(Date().timeIntervalSince(updated), 0.15)
        return Snapshot(wave: wave, levels: levels, notes: notes.map { $0.piano(now) }, time: now)
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        levels = [Double](repeating: 0, count: Self.keys)
        wave = []; chunk = []; steady = [Int](repeating: 0, count: 88)
        notes = []; time = 0; history = []; waiting = 0; frames = []; reference = 0; held = false
    }

    /// While paused the picture stands still.
    func hold() {
        lock.lock(); defer { lock.unlock() }
        levels = [Double](repeating: 0, count: Self.keys)
        for i in notes.indices where notes[i].end == nil { notes[i].end = time }
        history = []; frames = []
        // Nothing moves on: the clock only runs with new sound.
        held = true
    }

    func update(_ mono: [Float], rate: Double) {
        history = (history + mono).suffix(Self.window)
        waiting += mono.count
        chunk += mono
        let size = max(Int(rate / OpenPiece.waveRate), 1), ready = chunk.count / size
        if ready > 0 {
            let peaks = (0..<ready).map { i in
                chunk[i * size..<(i + 1) * size].reduce(into: (Float.infinity, -Float.infinity)) { $0 = (min($0.0, $1), max($0.1, $1)) }
            }
            chunk.removeFirst(ready * size)
            lock.lock()
            wave = (wave + peaks).suffix(Int(Self.waveSeconds * OpenPiece.waveRate))
            lock.unlock()
        }
        // About 25 times a second is enough for the eye.
        guard Double(waiting) >= rate / 25 else { return }
        let step = Double(waiting) / rate
        waiting = 0
        let window = Array(history)
        let all = Keyboard.full.range.map { Self.magnitude(window, note: $0, rate: rate) }
        reference = max(all.max() ?? 0, reference * pow(0.75, step))
        let clear = Self.fundamentals(all, floor: max(reference * 0.15, 0.0015))
        for i in all.indices { steady[i] = clear[i] ? steady[i] + 1 : 0 }
        let before = frames.count >= 4 ? frames[frames.count - 4] : frames.first ?? all.map { _ in 0 }
        frames = (frames + [all]).suffix(5)

        lock.lock(); defer { lock.unlock() }
        time += step
        updated = Date()
        held = false
        for i in all.indices {
            let pitch = i + 21, level = all[i]
            if let n = notes.lastIndex(where: { $0.pitch == pitch && $0.end == nil }) {
                notes[n].peak = max(notes[n].peak, level)
                if level < notes[n].peak * 0.25 || level < 0.001 { notes[n].end = time }
                else if steady[i] >= 2, level > before[i] * 1.8, time - notes[n].start > 0.2 {
                    // Struck again while still sounding.
                    notes[n].end = time - 0.03
                    notes.append(Note(pitch: pitch, start: time, end: nil, peak: level, reference: reference))
                }
            } else if steady[i] == 2, level > before[i] * 1.5 {
                notes.append(Note(pitch: pitch, start: time, end: nil, peak: level, reference: reference))
            }
        }
        notes.removeAll { $0.end.map { time - $0 > LiveStage.seconds + 1 } ?? false }
        let loudness = min(max((20 * log10(max(reference, 1e-9)) + 60) / 45, 0), 1)
        var white = [Double](repeating: 0, count: Self.keys)
        for i in all.indices where clear[i] {
            let column = Keyboard.full.column(i + 21)
            white[column] = max(white[column], min(all[i] / max(reference, 1e-9), 1) * loudness)
        }
        levels = white
    }

    /// The pitches that are tones of their own: louder than their neighbours, and not just an
    /// overtone of a lower one.
    private static func fundamentals(_ all: [Double], floor: Double) -> [Bool] {
        var clear = [Bool](repeating: false, count: all.count)
        for i in all.indices where all[i] > floor {
            let peak = (i == 0 || all[i] > all[i - 1]) && (i + 1 == all.count || all[i] >= all[i + 1])
            guard peak else { continue }
            let overtone = [12, 19, 24, 28, 31, 34, 36].contains { step in
                // The peak of a stretched overtone may land one key higher.
                [i - step, i - step - 1].contains { $0 >= 0 && clear[$0] && all[i] < all[$0] * ($0 < 27 ? 2.5 : 1.2) }
            }
            clear[i] = !overtone
        }
        return clear
    }

    /// Goertzel: the strength of one frequency in the window, scaled to about 1 for a full-scale sine.
    private static func magnitude(_ x: [Float], note: Int, rate: Double) -> Double {
        guard !x.isEmpty else { return 0 }
        let w = 2 * Double.pi * 440 * pow(2, Double(note - 69) / 12) / rate, c = 2 * cos(w)
        var s1 = 0.0, s2 = 0.0
        for (i, v) in x.enumerated() {
            let hann = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(x.count - 1))
            let s = Double(v) * hann + c * s1 - s2
            s2 = s1; s1 = s
        }
        return sqrt(max(s1 * s1 + s2 * s2 - c * s1 * s2, 0)) * 4 / Double(x.count)
    }
}

/// Listens to the chosen source and shows what it hears. When recording, it also writes a WAV file
/// into the library folder; stopping hands that to the converter, which puts the MIDI file next to it.
@MainActor
final class LiveRecorder: ObservableObject {
    static let shared = LiveRecorder()
    @Published private(set) var started: Date?
    @Published private(set) var deviceName = ""
    @Published var problem: String?
    @Published private(set) var inputs: [InputDevice] = []
    @Published private(set) var apps: [AudioApp] = []
    let meter = LiveMeter()
    /// Works out notes, key and chords while listening.
    private(set) var listener: Listener?
    private(set) var harmony = LiveHarmony()

    /// Whether sound comes in, recorded or not.
    var live: Bool { started != nil }
    @Published private(set) var recording = false
    /// Chosen in the window with `choose(_:)`.
    @Published var source: Source?
    @Published private(set) var paused = false

    enum Source: Identifiable {
        case input(InputDevice), app(AudioApp)
        var id: String { switch self { case .input(let device): device.uid; case .app(let app): app.id } }
        var name: String { switch self { case .input(let device): device.name; case .app(let app): app.name } }
    }

    private var engine: AVAudioEngine?
    private var tap: AnyObject?
    private var writer: Writer?
    private var url: URL?

    /// Owns the file; the audio thread writes, the main thread opens and closes. Without a file it
    /// only notes whether there is sound.
    final class Writer: @unchecked Sendable {
        private let lock = NSLock()
        private var file: AVAudioFile?
        private(set) var frames: AVAudioFramePosition = 0
        private var loudest: Float = 0
        private var paused = false
        private var faded = false
        let stereo: AVAudioFormat

        init(rate: Double) { stereo = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)! }

        func open(_ url: URL) throws {
            let new = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: stereo.sampleRate, AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            ], commonFormat: .pcmFormatFloat32, interleaved: false)
            lock.lock(); defer { lock.unlock() }
            file = new
            // In the middle of the music it starts softly, like after a pause.
            faded = loudest > 0
            loudest = 0
        }

        func pause(_ on: Bool) { lock.lock(); defer { lock.unlock() }; paused = on }
        var seconds: Double { lock.lock(); defer { lock.unlock() }; return Double(frames) / stereo.sampleRate }

        /// Returns false while paused.
        @discardableResult
        func write(_ buffer: AVAudioPCMBuffer) -> Bool {
            lock.lock(); defer { lock.unlock() }
            if paused, faded { return false }
            // Fade out into a pause and back in, so that the joint does not click.
            if paused != faded, let data = buffer.floatChannelData {
                let n = Int(buffer.frameLength)
                for i in 0..<n {
                    let gain = Float(paused ? n - 1 - i : i) / Float(max(n - 1, 1))
                    data[0][i] *= gain; data[1][i] *= gain
                }
                faded = paused
            }
            if let file {
                try? file.write(from: buffer)
                frames += AVAudioFramePosition(buffer.frameLength)
            }
            if let data = buffer.floatChannelData {
                for i in 0..<Int(buffer.frameLength) { loudest = max(loudest, abs(data[0][i]), abs(data[1][i])) }
            }
            return true
        }

        /// Whether nothing but digital silence has arrived.
        var silent: Bool { lock.lock(); defer { lock.unlock() }; return loudest < 0.00003 }

        func close() {
            lock.lock(); defer { lock.unlock() }
            file = nil
        }
    }

    /// True as long as no sound has come in.
    var silent: Bool { writer?.silent ?? false }

    func refreshSources() {
        inputs = AudioInputs.all()
        apps = AudioApp.all()
    }

    var seconds: Double { writer?.seconds ?? 0 }

    /// Takes this source and shows at once what it plays.
    func choose(_ new: Source) {
        guard !recording, !(live && new.id == source?.id) else { return }
        stopListening()
        source = new
        listen()
    }

    /// Shows what the chosen source plays without saving anything.
    func listen() { begin(recording: false) }

    /// Records the chosen source. While listening it goes on from there.
    func record() {
        guard Store.shared.unlocked || Store.shared.left > 0 else { Store.shared.offer(); return }
        guard listening, let writer else { return begin(recording: true) }
        do {
            url = try Self.open(writer)
            harmony.restart(at: meter.snapshot().time)
            started = Date()
            recording = true
        } catch { problem = "Recording from \(deviceName) didn’t start: \(error.localizedDescription)" }
    }

    var listening: Bool { live && !recording }

    func stopListening() {
        guard listening else { return }
        _ = stop()
        problem = nil
    }

    /// Starts with the chosen source, if it is still there.
    private func begin(recording: Bool) {
        guard !live, let source else { return }
        refreshSources()
        Player.shared.pause()  // or it would be heard as well
        switch source {
        case .input(let device):
            guard let now = inputs.first(where: { $0.uid == device.uid }) else { return missing("\(device.name) is not connected.") }
            start(now, recording: recording)
        case .app(let app):
            guard let now = apps.first(where: { $0.id == app.id }) else { return missing("\(app.name) is not open.") }
            start(now, recording: recording)
        }
    }

    private func missing(_ text: String) {
        problem = text
        source = nil
    }

    func togglePause() {
        guard recording, let writer else { return }
        paused.toggle()
        writer.pause(paused)
    }

    /// Takes what an open app plays. The app stays audible.
    func start(_ app: AudioApp, recording: Bool) {
        guard !live, #available(macOS 14.2, *) else { return }
        problem = nil
        var file: URL?, opened: Writer?, listener: Listener?
        do {
            let meter = meter
            meter.reset()
            let tap = try AppTap(app: app) { rate in
                let writer = Writer(rate: rate)
                if recording { file = try Self.open(writer) }
                let ear = Listener(rate: rate)
                opened = writer
                listener = ear
                return Self.tap(writer: writer, meter: meter, listener: ear, rate: rate)
            }
            self.tap = tap
            began(app.name, writer: opened, listener: listener, url: file)
        } catch {
            listener?.stop()
            if let file { try? FileManager.default.removeItem(at: file) }
            missing("Listening to \(app.name) didn’t start: \(error.localizedDescription)")
        }
    }

    private func began(_ name: String, writer: Writer?, listener: Listener?, url: URL?) {
        self.writer = writer
        self.listener = listener
        self.url = url
        harmony = LiveHarmony()
        deviceName = name
        recording = url != nil
        started = Date()
    }

    /// Gives the writer a new file.
    private static func open(_ writer: Writer) throws -> URL {
        let url = try newFile()
        try writer.open(url)
        return url
    }

    private static func newFile() throws -> URL {
        let stamp = Date().formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) at \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
                                               timeZone: .current, calendar: .current))
        return try folder().appending(path: "Live Recording \(stamp).wav")
    }

    func start(_ device: InputDevice, recording: Bool) {
        guard !live else { return }
        problem = nil
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: begin(device, recording: recording)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                Task { @MainActor in
                    if granted { self.begin(device, recording: recording) } else { self.denied() }
                }
            }
        default: denied()
        }
    }

    private func denied() {
        source = nil
        problem = "Piano Drop may not use audio inputs. Allow it in System Settings › Privacy & Security › Microphone."
    }

    private func begin(_ device: InputDevice, recording: Bool) {
        guard !live else { return }  // answered the question about the microphone twice
        let engine = AVAudioEngine()
        let input = engine.inputNode
        var id = device.id
        if let unit = input.audioUnit {
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                 &id, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            missing("\(device.name) sends no audio.")
            return
        }
        do {
            let writer = Writer(rate: format.sampleRate)
            let url = recording ? try Self.open(writer) : nil
            let meter = meter, rate = format.sampleRate
            meter.reset()
            let listener = Listener(rate: rate)
            input.installTap(onBus: 0, bufferSize: 4096, format: format, block: Self.tap(writer: writer, meter: meter, listener: listener, rate: rate))
            do { try engine.start() } catch {
                listener.stop()
                if let url { try? FileManager.default.removeItem(at: url) }
                throw error
            }
            self.engine = engine
            began(device.name, writer: writer, listener: listener, url: url)
        } catch {
            input.removeTap(onBus: 0)
            missing("Listening to \(device.name) didn’t start: \(error.localizedDescription)")
        }
    }

    /// Runs on the audio thread, so it must not belong to the main actor.
    nonisolated static func tap(writer: Writer, meter: LiveMeter, listener: Listener, rate: Double) -> AVAudioNodeTapBlock {
        { buffer, _ in
            guard let channels = buffer.floatChannelData, buffer.frameLength > 0,
                  let out = AVAudioPCMBuffer(pcmFormat: writer.stereo, frameCapacity: buffer.frameLength),
                  let target = out.floatChannelData else { return }
            let n = Int(buffer.frameLength), count = Int(buffer.format.channelCount)
            out.frameLength = buffer.frameLength
            // Keep the first two channels; a mono input goes to both sides.
            for side in 0..<2 {
                target[side].update(from: channels[min(side, count - 1)], count: n)
            }
            guard writer.write(out) else { return meter.hold() }
            let mono = (0..<n).map { (target[0][$0] + target[1][$0]) / 2 }
            meter.update(mono, rate: rate)
            listener.hear(mono)
        }
    }

    /// Ends listening and returns the recording, or nil if there is nothing to convert.
    func stop() -> URL? {
        guard let writer else { return nil }
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        if #available(macOS 14.2, *) { (tap as? AppTap)?.stop() }
        writer.close()
        listener?.stop()
        listener = nil
        let seconds = writer.seconds, silent = writer.silent, fromApp = tap != nil, url = url
        engine = nil; tap = nil; self.writer = nil; self.url = nil
        // A moment without sound is no reason to complain when nothing was recorded.
        let heardNothing = url == nil && silent && fromApp && -(started?.timeIntervalSinceNow ?? 0) > 3
        started = nil
        recording = false
        paused = false
        meter.reset()
        guard url != nil || heardNothing else { return nil }
        if let url {
            if seconds >= 1, !silent { return url }
            try? FileManager.default.removeItem(at: url)
        }
        problem = url != nil && (!silent || seconds < 1) ? "The recording was too short."
            : fromApp ? "No sound came from \(deviceName). Check System Settings › Privacy & Security › Screen & System Audio Recording."
            : "No sound came from \(deviceName)."
        return nil
    }

    func cancel() {
        if let url = stop() { try? FileManager.default.removeItem(at: url) }
        problem = nil
    }

    static func folder() throws -> URL {
        let folder = Prefs.folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}
