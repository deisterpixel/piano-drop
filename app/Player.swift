import AVFoundation
import SwiftUI

/// Plays the open piece, either the recording or its MIDI file. Both share one position.
@MainActor
final class Player: ObservableObject {
    static let shared = Player()
    enum Sound { case recording, midi }

    @Published private(set) var playing = false
    @Published private(set) var sound = Sound.recording
    @Published private(set) var hasRecording = false
    /// Whether the practice controls are shown. Without them the piece plays as usual.
    @Published var practising = false { didSet { if !practising { loop = nil; speed = 1 } } }
    /// The part that is played over and over.
    @Published var loop: ClosedRange<Double>? { didSet { if playing, let loop, !loop.contains(position) { seek(loop.lowerBound) } } }
    /// From half to full tempo, at the same pitch.
    @Published var speed = 1.0 { didSet { audio?.rate = Float(speed); midi?.rate = Float(speed) } }
    /// Where playback rests while paused.
    @Published private var resting = 0.0
    private(set) var duration = 0.0
    private var offset = 0.0
    private var audio: AVAudioPlayer?
    private var midi: MidiSound?
    private var watcher: Timer?
    private var preferred = Sound.recording

    var position: Double {
        guard playing else { return resting }
        let now = sound == .midi ? midi?.position ?? 0 : (audio?.currentTime ?? 0) - offset
        return min(max(now, 0), duration)
    }

    func load(_ open: OpenPiece) {
        unload()
        audio = try? AVAudioPlayer(contentsOf: open.piece.audioURL)
        midi = try? MidiSound(open.piece.midiURL, pedal: open.midi.pedal, recording: open.piece.audioURL, offset: open.piece.offset, duration: open.piece.duration)
        audio?.enableRate = true
        audio?.prepareToPlay()
        audio?.rate = Float(speed)
        offset = open.piece.offset
        duration = open.piece.duration
        hasRecording = audio != nil
        sound = hasRecording ? preferred : .midi
        // Skip a long silence before the first note.
        let first = open.midi.notes.first?.start ?? 0
        resting = first > 3 ? first - 0.5 : 0
    }

    func unload() {
        pause()
        loop = nil
        audio = nil; midi = nil; duration = 0; resting = 0; hasRecording = false
    }

    func toggle() { playing ? pause() : play() }

    func play() {
        guard !playing, duration > 0 else { return }
        if resting >= duration - 0.05 { resting = 0 }
        if let loop, resting < loop.lowerBound || resting >= loop.upperBound - 0.05 { resting = loop.lowerBound }
        switch sound {
        case .recording:
            guard let audio else { return }
            audio.currentTime = resting + offset
            guard audio.play() else { return }
        case .midi:
            guard let midi else { return }
            midi.position = resting
            midi.rate = Float(speed)
            guard midi.play() else { return }
        }
        playing = true
        let timer = Timer(timeInterval: 0.02, repeats: true) { _ in MainActor.assumeIsolated { Player.shared.checkEnd() } }
        // Goes on while a menu is open or something is dragged.
        RunLoop.main.add(timer, forMode: .common)
        watcher = timer
    }

    func pause() {
        guard playing else { return }
        let now = position
        watcher?.invalidate(); watcher = nil
        audio?.pause(); midi?.stop()
        playing = false
        resting = now
    }

    private func checkEnd() {
        guard playing else { return }
        // Plugging headphones in or out stops the sound of the MIDI file. It goes on from there.
        if sound == .midi, let midi, !midi.running { let now = position; pause(); resting = now; play(); return }
        let running = sound == .midi ? midi?.isPlaying ?? false : audio?.isPlaying ?? false
        if let loop {
            // A player that has reached the end of its file cannot be sent back, so it turns just before.
            let end = min(loop.upperBound - 0.01, duration - 0.06, sound == .recording ? (audio?.duration ?? 0) - offset - 0.06 : .infinity)
            if running, position >= end { seek(loop.lowerBound) }
            else if !running { audio?.stop(); audio?.prepareToPlay(); pause(); resting = loop.lowerBound; play() }
            return
        }
        if !running || position >= duration - 0.02 { pause(); resting = 0 }
    }

    func seek(_ time: Double) {
        var target = min(max(time, 0), duration)
        // While a part repeats, everything stays inside it.
        if let loop { target = min(max(target, loop.lowerBound), max(loop.upperBound - 0.05, loop.lowerBound)) }
        guard playing else { resting = target; return }
        if sound == .recording { audio?.currentTime = target + offset } else { pause(); resting = target; play() }
    }

    func use(_ next: Sound) {
        guard next != sound, next == .midi || hasRecording else { return }
        let wasPlaying = playing
        pause()
        sound = next
        preferred = next
        if wasPlaying { play() }
    }
}
