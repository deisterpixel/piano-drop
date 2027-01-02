import AVFoundation

/// Plays a MIDI file with the piano that comes with macOS, as loud as the recording it was made from.
/// That piano alone is far quieter than most recordings.
@MainActor
final class MidiSound {
    private let engine = AVAudioEngine(), piano = MidiSound.makePiano(), gain = AVAudioUnitEQ(numberOfBands: 1)
    private let limiter = AVAudioUnitEffect(audioComponentDescription: MidiSound.component(kAudioUnitType_Effect, kAudioUnitSubType_PeakLimiter))
    private let sequencer: AVAudioSequencer
    private let pedal: [(down: Double, up: Double)]
    private var matching: Task<Void, Never>?
    private(set) var isPlaying = false

    init(_ url: URL, pedal: [(down: Double, up: Double)], recording: URL, offset: Double, duration: Double) throws {
        self.pedal = pedal
        gain.bands[0].bypass = true
        for unit in [piano, gain, limiter] { engine.attach(unit) }
        engine.connect(piano, to: gain, format: nil)
        engine.connect(gain, to: limiter, format: nil)
        engine.connect(limiter, to: engine.mainMixerNode, format: nil)
        sequencer = AVAudioSequencer(audioEngine: engine)
        try sequencer.load(from: url, options: [])
        for track in sequencer.tracks { track.destinationAudioUnit = piano }
        sequencer.prepareToPlay()
        gain.globalGain = Self.usual
        matching = Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { Self.match(url, recording: recording, offset: offset, duration: duration) }.value
            if let found, !Task.isCancelled { self?.gain.globalGain = found }
        }
    }

    deinit { matching?.cancel(); sequencer.stop(); engine.stop() }

    var rate: Float { get { sequencer.rate } set { sequencer.rate = newValue } }
    /// Seconds from the start of the file.
    var position: Double { get { sequencer.currentPositionInSeconds } set { sequencer.currentPositionInSeconds = newValue } }

    func play() -> Bool {
        let now = position
        do {
            if !engine.isRunning { try engine.start() }
            try sequencer.start()
        } catch { return false }
        if pedal.contains(where: { $0.down <= now && now < $0.up }) { for channel in 0..<16 { piano.sendController(64, withValue: 127, onChannel: UInt8(channel)) } }
        isPlaying = true
        return true
    }

    func stop() {
        sequencer.stop()
        // Notes that are still held or ringing must not go on.
        for channel in 0..<16 { for control in [64, 123, 120] { piano.sendController(UInt8(control), withValue: 0, onChannel: UInt8(channel)) } }
        engine.pause()
        isPlaying = false
    }

    /// Whether the sound still comes out. It stops when headphones are plugged in or out.
    var running: Bool { engine.isRunning }

    // MARK: Loudness

    /// Decibels for the piano if there is nothing to compare it with.
    private nonisolated static let usual: Float = 15
    private nonisolated static let rate = 44100.0

    private nonisolated static func component(_ type: OSType, _ kind: OSType) -> AudioComponentDescription {
        AudioComponentDescription(componentType: type, componentSubType: kind, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
    }

    private nonisolated static func makePiano() -> AVAudioUnitMIDIInstrument {
        AVAudioUnitMIDIInstrument(audioComponentDescription: component(kAudioUnitType_MusicDevice, kAudioUnitSubType_DLSSynth))
    }

    /// How many decibels the piano needs to be as loud as the recording, judged by the same minute of both.
    nonisolated static func match(_ midi: URL, recording: URL, offset: Double, duration: Double) -> Float? {
        guard let notes = try? MidiFile(Data(contentsOf: midi)).notes, let first = notes.first?.start else { return nil }
        let from = max(first - 0.1, 0), seconds = min(duration - from, 60)
        guard seconds > 0.5, let piano = try? render(midi, from: from, seconds: seconds), let sound = try? read(recording, from: offset + from, seconds: seconds),
              let quiet = loudness(piano), let loud = loudness(sound) else { return nil }
        return Float(min(max(loud - quiet, 0), 24))
    }

    /// The mean level in decibels of everything that is not much quieter than the loudest moment.
    private nonisolated static func loudness(_ blocks: [Double]) -> Double? {
        guard let most = blocks.max(), most > 1e-9 else { return nil }
        let heard = blocks.filter { $0 > most / 100 }
        return 10 * log10(heard.reduce(0, +) / Double(heard.count))
    }

    /// The power of the left and right channel together, for every 0.4 seconds.
    private nonisolated static func add(_ buffer: AVAudioPCMBuffer, to sums: inout [Double], at frame: Int, block: Int) {
        guard let data = buffer.floatChannelData else { return }
        let channels = Int(buffer.format.channelCount), scale = 1 / Double(channels * block)
        for c in 0..<channels {
            for i in 0..<Int(buffer.frameLength) where (frame + i) / block < sums.count { sums[(frame + i) / block] += Double(data[c][i] * data[c][i]) * scale }
        }
    }

    private nonisolated static func read(_ url: URL, from: Double, seconds: Double) throws -> [Double] {
        let file = try AVAudioFile(forReading: url), rate = file.processingFormat.sampleRate, block = Int(rate * 0.4)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 32768) else { return [] }
        file.framePosition = min(AVAudioFramePosition(max(from, 0) * rate), file.length)
        var sums = [Double](repeating: 0, count: Int((seconds / 0.4).rounded(.up))), frame = 0
        while frame < Int(seconds * rate), file.framePosition < file.length {
            try file.read(into: buffer)
            if buffer.frameLength == 0 { break }
            add(buffer, to: &sums, at: frame, block: block)
            frame += Int(buffer.frameLength)
        }
        return sums
    }

    /// Plays the file without a sound, as fast as the Mac can.
    private nonisolated static func render(_ url: URL, from: Double, seconds: Double) throws -> [Double] {
        let engine = AVAudioEngine(), piano = makePiano()
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2), let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else { return [] }
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        engine.attach(piano)
        engine.connect(piano, to: engine.mainMixerNode, format: format)
        let sequencer = AVAudioSequencer(audioEngine: engine)
        try sequencer.load(from: url, options: [])
        for track in sequencer.tracks { track.destinationAudioUnit = piano }
        sequencer.currentPositionInSeconds = from
        try engine.start()
        sequencer.prepareToPlay()
        try sequencer.start()
        defer { sequencer.stop(); engine.stop() }
        let block = Int(rate * 0.4)
        var sums = [Double](repeating: 0, count: Int((seconds / 0.4).rounded(.up))), frame = 0
        while frame < Int(seconds * rate) {
            guard try engine.renderOffline(4096, to: buffer) == .success else { break }
            add(buffer, to: &sums, at: frame, block: block)
            frame += Int(buffer.frameLength)
        }
        return sums
    }
}
