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
    /// Where playback rests while paused.
    @Published private var resting = 0.0
    private(set) var duration = 0.0
    private var offset = 0.0
    private var audio: AVAudioPlayer?
    private var midi: AVMIDIPlayer?
    private var watcher: Timer?
    private var preferred = Sound.recording

    var position: Double {
        guard playing else { return resting }
        let now = sound == .midi ? midi?.currentPosition ?? 0 : (audio?.currentTime ?? 0) - offset
        return min(max(now, 0), duration)
    }

    func load(_ open: OpenPiece) {
        unload()
        audio = try? AVAudioPlayer(contentsOf: open.piece.audioURL)
        // Without a sound bank macOS uses its own piano.
        midi = try? AVMIDIPlayer(contentsOf: open.piece.midiURL, soundBankURL: nil)
        midi?.prepareToPlay()
        audio?.prepareToPlay()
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
        audio = nil; midi = nil; duration = 0; resting = 0; hasRecording = false
    }

    func toggle() { playing ? pause() : play() }

    func play() {
        guard !playing, duration > 0 else { return }
        if resting >= duration - 0.05 { resting = 0 }
        switch sound {
        case .recording:
            guard let audio else { return }
            audio.currentTime = resting + offset
            guard audio.play() else { return }
        case .midi:
            guard let midi else { return }
            midi.currentPosition = resting
            midi.play()
        }
        playing = true
        watcher = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            Task { @MainActor in Player.shared.checkEnd() }
        }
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
        let running = sound == .midi ? midi?.isPlaying ?? false : audio?.isPlaying ?? false
        if !running || position >= duration - 0.02 { pause(); resting = 0 }
    }

    func seek(_ time: Double) {
        let target = min(max(time, 0), duration)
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
