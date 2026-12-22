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

/// What the window shows while recording: the latest samples and how strongly
/// each white key of the drawn keyboard (C3 to B5) sounds. Written on the audio
/// thread, read when drawing.
final class LiveMeter: @unchecked Sendable {
    static let keys = 21
    private let lock = NSLock()
    private var samples = [Float](repeating: 0, count: 2048)
    private var levels = [Double](repeating: 0, count: keys)

    func snapshot() -> (samples: [Float], levels: [Double]) {
        lock.lock(); defer { lock.unlock() }
        return (samples, levels)
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        samples = [Float](repeating: 0, count: samples.count)
        levels = [Double](repeating: 0, count: Self.keys)
    }

    /// MIDI numbers of the white keys from C3, and the black key above each where there is one.
    private static let whites: [(Int, Int?)] = (0..<keys).map { k in
        let step = [0, 2, 4, 5, 7, 9, 11][k % 7], note = 48 + 12 * (k / 7) + step
        return (note, [0, 2, 5, 7, 9].contains(step) ? note + 1 : nil)
    }

    func update(_ mono: [Float], rate: Double) {
        let recent = Array(mono.suffix(samples.count))
        let window = Array(mono.suffix(4096))
        var magnitudes = Self.whites.map { white, black -> Double in
            max(Self.magnitude(window, note: white, rate: rate), black.map { Self.magnitude(window, note: $0, rate: rate) } ?? 0)
        }
        let loudest = magnitudes.max() ?? 0
        let loudness = min(max((20 * log10(max(loudest, 1e-9)) + 60) / 45, 0), 1)
        magnitudes = magnitudes.map { loudest > 0 ? pow($0 / loudest, 2) * loudness : 0 }
        lock.lock(); defer { lock.unlock() }
        samples = Array(samples.dropFirst(recent.count)) + recent
        levels = magnitudes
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

/// Records the chosen input to a WAV file in Music/Piano Drop. Stopping hands the
/// file to the converter, which writes the MIDI file next to it.
@MainActor
final class LiveRecorder: ObservableObject {
    static let shared = LiveRecorder()
    @Published private(set) var started: Date?
    @Published private(set) var deviceName = ""
    @Published var problem: String?
    @Published private(set) var inputs: [InputDevice] = []
    let meter = LiveMeter()

    var recording: Bool { started != nil }
    private var engine: AVAudioEngine?
    private var writer: Writer?
    private var url: URL?

    /// Owns the file; the audio thread writes, the main thread closes.
    final class Writer: @unchecked Sendable {
        private let lock = NSLock()
        private var file: AVAudioFile?
        private(set) var frames: AVAudioFramePosition = 0
        let stereo: AVAudioFormat

        init(url: URL, rate: Double) throws {
            stereo = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
            file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            ], commonFormat: .pcmFormatFloat32, interleaved: false)
        }

        func write(_ buffer: AVAudioPCMBuffer) {
            lock.lock(); defer { lock.unlock() }
            try? file?.write(from: buffer)
            frames += AVAudioFramePosition(buffer.frameLength)
        }

        func close() {
            lock.lock(); defer { lock.unlock() }
            file = nil
        }
    }

    func refreshInputs() { inputs = AudioInputs.all() }

    func start(_ device: InputDevice) {
        guard !recording else { return }
        problem = nil
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: begin(device)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                Task { @MainActor in
                    if granted { self.begin(device) } else { self.denied() }
                }
            }
        default: denied()
        }
    }

    private func denied() {
        problem = "Piano Drop may not use audio inputs. Allow it in System Settings › Privacy & Security › Microphone."
    }

    private func begin(_ device: InputDevice) {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        var id = device.id
        if let unit = input.audioUnit {
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                 &id, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            problem = "\(device.name) sends no audio."
            return
        }
        do {
            let folder = try Self.folder()
            let stamp = Date().formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) at \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
                                                   timeZone: .current, calendar: .current))
            let url = folder.appending(path: "Live Recording \(stamp).wav")
            let writer = try Writer(url: url, rate: format.sampleRate)
            let meter = meter, rate = format.sampleRate
            meter.reset()
            input.installTap(onBus: 0, bufferSize: 4096, format: format, block: Self.tap(writer: writer, meter: meter, rate: rate))
            try engine.start()
            self.engine = engine
            self.writer = writer
            self.url = url
            deviceName = device.name
            started = Date()
            UserDefaults.standard.set(device.uid, forKey: "inputDevice")
        } catch {
            input.removeTap(onBus: 0)
            problem = "Recording from \(device.name) didn’t start: \(error.localizedDescription)"
        }
    }

    /// Runs on the audio thread, so it must not belong to the main actor.
    nonisolated static func tap(writer: Writer, meter: LiveMeter, rate: Double) -> AVAudioNodeTapBlock {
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
            writer.write(out)
            meter.update((0..<n).map { (target[0][$0] + target[1][$0]) / 2 }, rate: rate)
        }
    }

    /// Ends the recording and returns the file, or nil if it was too short to use.
    func stop() -> URL? {
        guard let engine, let writer, let url else { return nil }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        writer.close()
        let seconds = Double(writer.frames) / writer.stereo.sampleRate
        self.engine = nil; self.writer = nil; self.url = nil
        started = nil
        meter.reset()
        if seconds < 1 {
            try? FileManager.default.removeItem(at: url)
            problem = "The recording was too short."
            return nil
        }
        return url
    }

    func cancel() {
        if let url = stop() { try? FileManager.default.removeItem(at: url) }
        problem = nil
    }

    var lastDeviceUID: String? { UserDefaults.standard.string(forKey: "inputDevice") }

    static func folder() throws -> URL {
        let music = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0]
        let folder = music.appending(path: "Piano Drop")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}
