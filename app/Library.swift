import AVFoundation
import SwiftUI

/// A converted piece: the recording, its MIDI file and what is needed to list it.
struct Piece: Codable, Identifiable, Equatable {
    var id = UUID()
    var audio: String
    var midi: String
    var date: Date
    var live: Bool
    /// Seconds of the recording before the MIDI file begins.
    var offset = 0.0
    var duration: Double
    var notes: Int
    var tonic: Int
    var minor: Bool
    /// What the user set for the bars, in place of the estimate.
    var tempo: Double?
    var per: Int?
    var shift: Int?

    var midiURL: URL { URL(filePath: midi) }
    var audioURL: URL { URL(filePath: audio) }
    var name: String { midiURL.deletingPathExtension().lastPathComponent }
    var key: MusicalKey { MusicalKey(tonic: tonic, minor: minor) }
}

/// The open piece with everything the window draws.
struct OpenPiece {
    var piece: Piece
    let midi: MidiFile
    let analysis: Analysis
    /// The same notes with the time the pedal keeps them ringing.
    let ringing: [PianoNote]
    /// For every note whether the left hand plays it, as far as one can tell.
    let left: [Bool]
    /// The lowest and highest sample of every hundredth of a second.
    var wave: [(Float, Float)] = []
    static let waveRate = 100.0
    /// Where the beats and bars are, estimated unless the piece says otherwise.
    var meter: Meter

    init(piece: Piece, midi: MidiFile, analysis: Analysis) {
        self.piece = piece; self.midi = midi; self.analysis = analysis; ringing = midi.sounding; left = Hands.left(midi.notes)
        meter = Self.meter(piece, midi, analysis)
    }

    static func meter(_ piece: Piece, _ midi: MidiFile, _ analysis: Analysis) -> Meter {
        Meter(notes: midi.notes, chords: analysis.chords, tempo: piece.tempo, per: piece.per, shift: piece.shift ?? 0)
    }

    init(_ piece: Piece) throws {
        midi = try MidiFile(Data(contentsOf: piece.midiURL))
        analysis = Analysis(midi)
        ringing = midi.sounding
        left = Hands.left(midi.notes)
        self.piece = piece
        meter = Self.meter(piece, midi, analysis)
    }

    static func readWave(_ piece: Piece) -> [(Float, Float)] {
        guard let file = try? AVAudioFile(forReading: piece.audioURL) else { return [] }
        let rate = file.processingFormat.sampleRate, step = Int(rate / waveRate)
        let start = min(AVAudioFramePosition(piece.offset * rate), file.length)
        guard step > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(step * 1000)) else { return [] }
        file.framePosition = start
        let count = Int(piece.duration * waveRate) + 1
        var wave: [(Float, Float)] = []
        while wave.count < count, (try? file.read(into: buffer)) != nil, buffer.frameLength > 0, let data = buffer.floatChannelData {
            for from in stride(from: 0, to: Int(buffer.frameLength), by: step) {
                var low: Float = 0, high: Float = 0
                for i in from..<min(from + step, Int(buffer.frameLength)) { low = min(low, data[0][i]); high = max(high, data[0][i]) }
                wave.append((low, high))
            }
        }
        // Quiet recordings fill the strip as well.
        let peak = wave.reduce(Float(0.01)) { max($0, -$1.0, $1.1) }
        return wave.map { ($0.0 / peak, $0.1 / peak) }
    }
}

@MainActor
final class Library: ObservableObject {
    static let shared = Library()
    @Published private(set) var pieces: [Piece] = []
    @Published private(set) var open: OpenPiece?
    @Published var problem: String?
    /// The pieces the window asks about: a new name, or whether to delete.
    @Published var renaming: Piece?
    @Published var deleting: Piece?
    /// Whether the lead sheet of the open piece is being exported.
    @Published var exporting = false
    private var selected: UUID?

    private struct Stored: Codable { var pieces: [Piece] }
    /// `-libraryFile PATH` on the command line keeps test runs away from the real library.
    private static let file = UserDefaults.standard.string(forKey: "libraryFile").map { URL(filePath: $0) } ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appending(path: "Piano Drop/library.json")

    /// Reads the saved list and adds pieces from the recordings folder that are not in it yet.
    func load() {
        if let data = try? Data(contentsOf: Self.file), let stored = try? JSONDecoder().decode(Stored.self, from: data) {
            pieces = stored.pieces
        }
        scan()
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(Stored(pieces: pieces)).write(to: Self.file, options: .atomic)
        } catch { problem = "The library could not be saved: \(error.localizedDescription)" }
    }

    /// Pieces whose MIDI file is still there. Others stay in the list, their disk may be missing.
    var available: [Piece] {
        pieces.filter { FileManager.default.fileExists(atPath: $0.midi) }.sorted { $0.date > $1.date }
    }

    func scan() {
        let folder = Prefs.folder, known = Set(pieces.map(\.midi))
        Task {
            let found = await Task.detached { Self.findPieces(in: folder, except: known) }.value
            let new = found.filter { piece in !pieces.contains { $0.midi == piece.midi } }
            guard !new.isEmpty else { return }
            pieces += new
            save()
        }
    }

    private nonisolated static func findPieces(in folder: URL, except known: Set<String>) -> [Piece] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return files.filter { $0.pathExtension.lowercased() == "mid" && !known.contains($0.path) }.compactMap { midi in
            guard let audio = files.first(where: {
                ["wav", "aif", "aiff", "m4a", "mp3", "flac"].contains($0.pathExtension.lowercased())
                    && $0.deletingPathExtension().lastPathComponent == midi.deletingPathExtension().lastPathComponent
            }), let sound = try? AVAudioFile(forReading: audio) else { return nil }
            let date = (try? midi.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .now
            return try? makePiece(audio: audio, midi: midi, live: audio.lastPathComponent.hasPrefix("Live Recording"), date: date, offset: 0,
                                  duration: Double(sound.length) / sound.processingFormat.sampleRate)
        }
    }

    private nonisolated static func makePiece(audio: URL, midi: URL, live: Bool, date: Date, offset: Double, duration: Double) throws -> Piece {
        let file = try MidiFile(Data(contentsOf: midi)), key = Analysis(file).key
        return Piece(audio: audio.path, midi: midi.path, date: date, live: live, offset: offset,
                     duration: max(duration, file.end), notes: file.notes.count, tonic: key.tonic, minor: key.minor)
    }

    /// Finishes a conversion: cuts a live recording, writes the chords and lists the piece.
    nonisolated static func finish(audio: URL, midi: URL, live: Bool, cutting: Bool, from: Double, to: Double, markers: Bool) async throws -> Piece {
        var offset = from
        if cutting, (try? cut(audio, from: from, to: to)) != nil { offset = 0 }
        if markers {
            let data = try Data(contentsOf: midi)
            // The MIDI file is complete without them, so a problem here is no reason to fail.
            if let marked = try? MidiFile.addingMarkers(Analysis(MidiFile(data)), to: data) { try? marked.write(to: midi, options: .atomic) }
        }
        return try makePiece(audio: audio, midi: midi, live: live, date: .now, offset: offset, duration: to - from)
    }

    /// Keeps only the given seconds of a recording. The original is replaced once the copy is complete.
    nonisolated static func cut(_ url: URL, from: Double, to: Double) throws {
        let source = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let rate = source.processingFormat.sampleRate
        let start = AVAudioFramePosition(max(from, 0) * rate), end = min(AVAudioFramePosition(to * rate), source.length)
        guard end > start, start > 0 || end < source.length else { return }
        let copy = url.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).\(url.pathExtension)")
        defer { try? FileManager.default.removeItem(at: copy) }
        do {
            let target = try AVAudioFile(forWriting: copy, settings: source.fileFormat.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: source.processingFormat, frameCapacity: 65536) else { throw CocoaError(.fileWriteUnknown) }
            source.framePosition = start
            while source.framePosition < end {
                try source.read(into: buffer, frameCount: AVAudioFrameCount(min(65536, end - source.framePosition)))
                if buffer.frameLength == 0 { throw CocoaError(.fileReadCorruptFile) }
                try target.write(from: buffer)
            }
        }  // closing the file writes its header
        _ = try FileManager.default.replaceItemAt(url, withItemAt: copy)
    }

    /// Copies a file into the app's folder, under a name that is free for the recording and its MIDI file.
    nonisolated static func takeIn(_ url: URL) throws -> URL {
        let manager = FileManager.default, folder = Prefs.folder
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let taken = Set(try manager.contentsOfDirectory(atPath: folder.path).map { ($0 as NSString).deletingPathExtension.lowercased() })
        let stem = url.deletingPathExtension().lastPathComponent
        var name = stem, n = 2
        while taken.contains(name.lowercased()) { name = "\(stem) \(n)"; n += 1 }
        let copy = folder.appending(path: url.pathExtension.isEmpty ? name : "\(name).\(url.pathExtension)")
        try manager.copyItem(at: url, to: copy)
        return copy
    }

    func add(_ piece: Piece) {
        pieces.append(piece)
        save()
    }

    /// Whether the app's copy of the recording belongs to this piece alone.
    func ownsRecording(_ piece: Piece) -> Bool {
        piece.audioURL.deletingLastPathComponent().path == Prefs.folder.path && FileManager.default.fileExists(atPath: piece.audio) && !pieces.contains { $0.id != piece.id && $0.audio == piece.audio }
    }

    /// Renames the MIDI file, and the recording unless another piece uses it too.
    func rename(_ piece: Piece, to text: String) {
        let name = String(text.trimmingCharacters(in: .whitespacesAndNewlines).map { "/:".contains($0) ? "-" : $0 }.drop { $0 == "." })
        guard !name.isEmpty, name != piece.name, let index = pieces.firstIndex(where: { $0.id == piece.id }) else { return }
        let manager = FileManager.default
        func target(_ url: URL) -> URL { url.deletingLastPathComponent().appending(path: "\(name).\(url.pathExtension)") }
        var moves = [(piece.midiURL, target(piece.midiURL))]
        if ownsRecording(piece) { moves.append((piece.audioURL, target(piece.audioURL))) }
        // Changing only capitals finds the file itself.
        if moves.contains(where: { $0.path.lowercased() != $1.path.lowercased() && manager.fileExists(atPath: $1.path) }) {
            problem = "There is already a file called “\(name)” in that folder."
            return
        }
        var done: [(URL, URL)] = []
        do {
            for (from, to) in moves { try manager.moveItem(at: from, to: to); done.append((from, to)) }
        } catch {
            for (from, to) in done.reversed() { try? manager.moveItem(at: to, to: from) }
            problem = "“\(piece.name)” could not be renamed: \(error.localizedDescription)"
            return
        }
        pieces[index].midi = moves[0].1.path
        if moves.count > 1 { pieces[index].audio = moves[1].1.path }
        if open?.piece.id == piece.id { open?.piece = pieces[index] }
        save()
    }

    /// Moves the MIDI file to the Trash, and the recording unless another piece uses it too.
    func delete(_ piece: Piece) {
        let files = [piece.midiURL] + (ownsRecording(piece) ? [piece.audioURL] : [])
        if selected == piece.id { close() }
        do {
            for file in files { try FileManager.default.trashItem(at: file, resultingItemURL: nil) }
            pieces.removeAll { $0.id == piece.id }
            save()
        } catch { problem = "“\(piece.name)” could not be deleted: \(error.localizedDescription)" }
    }

    func select(_ piece: Piece) {
        LiveRecorder.shared.stopListening()
        guard selected != piece.id else { return }
        close()
        selected = piece.id
        Task {
            do {
                let opened = try await Task.detached { try OpenPiece(piece) }.value
                guard selected == piece.id else { return }
                show(opened)
                let wave = await Task.detached { OpenPiece.readWave(piece) }.value
                if selected == piece.id { open?.wave = wave }
            } catch {
                guard selected == piece.id else { return }
                close()
                problem = "\(piece.name) could not be opened: \(error.localizedDescription)"
            }
        }
    }

    /// Sets tempo, beats in a bar and the start of the bars for the open piece. `nil` means the estimate.
    func setMeter(tempo: Double?, per: Int?, shift: Int) {
        guard var opened = open, let index = pieces.firstIndex(where: { $0.id == opened.piece.id }) else { return }
        pieces[index].tempo = tempo.map { min(max($0, 30), 240) }
        pieces[index].per = per
        pieces[index].shift = shift == 0 ? nil : shift
        opened.piece = pieces[index]
        opened.meter = OpenPiece.meter(opened.piece, opened.midi, opened.analysis)
        open = opened
        save()
    }

    func show(_ opened: OpenPiece) {
        selected = opened.piece.id
        open = opened
        Player.shared.load(opened)
    }

    func close() {
        selected = nil
        open = nil
        exporting = false
        Player.shared.unload()
    }
}
