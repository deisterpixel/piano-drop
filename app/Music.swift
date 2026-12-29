import Foundation

// Notes, chords and keys. Knows nothing about windows or audio.

struct PianoNote: Equatable {
    var pitch: Int
    var start: Double
    var end: Double
    var velocity: Int
}

/// The parts of a standard MIDI file this app needs.
struct MidiFile {
    var notes: [PianoNote] = []
    /// Times at which the sustain pedal is down.
    var pedal: [(down: Double, up: Double)] = []

    init(notes: [PianoNote]) { self.notes = notes }

    /// One message to an instrument, with its time in seconds.
    private typealias Event = (time: Double, status: UInt8, a: Int, b: Int)

    private static func isOff(_ e: Event) -> Bool { e.status >> 4 == 8 || (e.status >> 4 == 9 && e.b == 0) }

    /// All messages in order, the resolution of the file and whether it has markers.
    private static func read(_ data: Data) throws -> (events: [Event], division: Int, marked: Bool) {
        let b = [UInt8](data)
        func number(_ at: Int, _ count: Int) throws -> Int {
            guard at >= 0, at + count <= b.count else { throw CocoaError(.fileReadCorruptFile) }
            return b[at..<at + count].reduce(0) { $0 << 8 | Int($1) }
        }
        guard b.count > 14, b.starts(with: Array("MThd".utf8)) else { throw CocoaError(.fileReadCorruptFile) }
        let division = try number(12, 2)
        guard division > 0, division < 0x8000 else { throw CocoaError(.fileReadCorruptFile) }

        var tempos: [(tick: Int, micros: Int)] = []
        var events: [(tick: Int, status: UInt8, a: Int, b: Int)] = [], marked = false
        var chunk = 8 + (try number(4, 4))
        while chunk + 8 <= b.count {
            let end = min(chunk + 8 + (try number(chunk + 4, 4)), b.count)
            guard b[chunk..<chunk + 4].elementsEqual("MTrk".utf8) else { chunk = end; continue }
            var i = chunk + 8, tick = 0, running: UInt8 = 0
            func variable() throws -> Int {
                var value = 0
                for _ in 0..<4 {
                    guard i < end else { throw CocoaError(.fileReadCorruptFile) }
                    let byte = b[i]; i += 1
                    value = value << 7 | Int(byte & 0x7F)
                    if byte < 0x80 { break }
                }
                return value
            }
            while i < end {
                tick += try variable()
                guard i < end else { break }
                if b[i] >= 0x80 { running = b[i]; i += 1 }
                switch running {
                case 0xFF:
                    guard i < end else { throw CocoaError(.fileReadCorruptFile) }
                    let type = b[i]; i += 1
                    let length = try variable()
                    if type == 0x51, length == 3 { tempos.append((tick, try number(i, 3))) }
                    if type == 0x06 { marked = true }
                    i += length
                case 0xF0, 0xF7: i += try variable()
                case 0x80...0xEF:
                    let two = !(0xC0...0xDF).contains(running)
                    let first = try number(i, 1), second = two ? try number(i + 1, 1) : 0
                    events.append((tick, running, first, second))
                    i += two ? 2 : 1
                default: throw CocoaError(.fileReadCorruptFile)
                }
            }
            chunk = end
        }

        tempos.sort { $0.tick < $1.tick }
        func seconds(_ tick: Int) -> Double {
            var time = 0.0, last = 0, micros = 500_000
            for tempo in tempos where tempo.tick < tick {
                time += Double(tempo.tick - last) * Double(micros)
                last = tempo.tick; micros = tempo.micros
            }
            return (time + Double(tick - last) * Double(micros)) / Double(division) / 1e6
        }
        let timed = events.map { (tick: $0.tick, event: Event(seconds($0.tick), $0.status, $0.a, $0.b)) }
        // Note-offs first, so a repeated note ends before it starts again.
        let ordered = timed.enumerated().sorted {
            ($0.element.tick, isOff($0.element.event) ? 0 : 1, $0.offset) < ($1.element.tick, isOff($1.element.event) ? 0 : 1, $1.offset)
        }.map(\.element.event)
        return (ordered, division, marked)
    }

    init(_ data: Data) throws {
        var open: [Int: [(Double, Int)]] = [:], down: Double?
        for event in try Self.read(data).events {
            let time = event.time
            if Self.isOff(event) {
                if var starts = open[event.a], !starts.isEmpty {
                    let (start, velocity) = starts.removeFirst()
                    open[event.a] = starts
                    notes.append(PianoNote(pitch: event.a, start: start, end: max(time, start + 0.02), velocity: velocity))
                }
            } else if event.status >> 4 == 9 {
                open[event.a, default: []].append((time, event.b))
            } else if event.status >> 4 == 0xB, event.a == 64 {
                if event.b >= 64 { down = down ?? time }
                else if let start = down { pedal.append((start, time)); down = nil }
            }
        }
        if let start = down { pedal.append((start, max(start, notes.map(\.end).max() ?? start))) }
        notes.sort { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
    }

    var end: Double { notes.map(\.end).max() ?? 0 }

    /// The part of a file between two times, as a file of its own at 120 beats per minute. Notes struck
    /// before the start are left out, those that sound beyond the end stop there.
    static func trimming(_ data: Data, from: Double, to: Double) throws -> Data {
        let (events, division, marked) = try read(data)
        var out: [(tick: Int, bytes: [UInt8])] = []
        func add(_ time: Double, _ status: UInt8, _ a: Int, _ b: Int) {
            let tick = max(Int(((min(time, to) - from) * 2 * Double(division)).rounded()), 0)
            out.append((tick, [status, UInt8(a)] + ((0xC0...0xDF).contains(status) ? [] : [UInt8(b)])))
        }
        struct Place: Hashable { var status: UInt8, number: Int }
        // How each controller, program and so on stands, and the notes that are down.
        var settings: [Place: Event] = [:], order: [Place] = [], held: [Place: Int] = [:], begun = false
        func begin() {
            guard !begun else { return }
            begun = true
            for place in order { if let e = settings[place] { add(from, e.status, e.a, e.b) } }
        }
        for event in events {
            let time = event.time, kind = event.status >> 4, note = Place(status: event.status & 15, number: event.a)
            if time >= from - 0.0005 { begin() }
            if isOff(event) {
                if let count = held[note], count > 0 { held[note] = count - 1; add(time, event.status, event.a, event.b) }
            } else if kind == 9 {
                if time >= from - 0.0005, time < to { held[note, default: 0] += 1; add(time, event.status, event.a, event.b) }
            } else if time < to {
                let place = Place(status: event.status, number: kind == 0xB || kind == 0xA ? event.a : 0)
                if settings[place] == nil { order.append(place) }
                settings[place] = event
                if time >= from - 0.0005 { add(time, event.status, event.a, event.b) }
            }
        }
        begin()
        for (note, count) in held { for _ in 0..<count { add(to, 0x80 | note.status, note.number, 0) } }
        // Pedals come up at the end, or players would let the last notes ring on.
        for place in order where place.status >> 4 == 0xB && [64, 66, 67].contains(place.number) && settings[place]!.b > 0 { add(to, place.status, place.number, 0) }

        func variable(_ value: Int) -> [UInt8] {
            var out = [UInt8(value & 0x7F)], rest = value >> 7
            while rest > 0 { out.insert(UInt8(rest & 0x7F) | 0x80, at: 0); rest >>= 7 }
            return out
        }
        func four(_ n: Int) -> [UInt8] { [24, 16, 8, 0].map { UInt8(n >> $0 & 255) } }
        var track: [UInt8] = [], last = 0
        for event in out.enumerated().sorted(by: { ($0.element.tick, $0.offset) < ($1.element.tick, $1.offset) }).map(\.element) {
            track += variable(event.tick - last) + event.bytes
            last = event.tick
        }
        track += [1, 0xFF, 0x2F, 0]
        let first: [UInt8] = [0, 0xFF, 0x51, 3, 0x07, 0xA1, 0x20, 0, 0xFF, 0x58, 4, 4, 2, 24, 8, 1, 0xFF, 0x2F, 0]
        let file = Data(Array("MThd".utf8) + four(6) + [0, 1, 0, 2, UInt8(division >> 8), UInt8(division & 255)]
            + Array("MTrk".utf8) + four(first.count) + first + Array("MTrk".utf8) + four(track.count) + track)
        return marked ? try addingMarkers(Analysis(MidiFile(file)), to: file) : file
    }

    /// Takes over a line of `listen.py`, without its first word: what is known from a time on
    /// replaces everything there was. Returns how much of the recording has been heard.
    mutating func take(live fields: some Collection<String>) -> Double? {
        let head = fields.prefix(2).compactMap(Double.init)
        guard head.count == 2 else { return nil }
        notes.removeAll { $0.start >= head[0] }
        pedal.removeAll { $0.down >= head[0] }
        for field in fields.dropFirst(2) {
            let n = field.split(separator: ":").compactMap { Double($0) }
            guard n.count == 4 else { continue }
            if n[0] < 0 { pedal.append((n[1], n[2])) }
            else { notes.append(PianoNote(pitch: Int(n[0]), start: n[1], end: max(n[2], n[1] + 0.02), velocity: Int(n[3]))) }
        }
        notes.sort { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
        return head[1]
    }

    /// The notes as they sound: held on by the pedal until it goes up or the key is struck again.
    var sounding: [PianoNote] {
        var next: [Int: Double] = [:]
        var result = notes
        for i in result.indices.reversed() {
            let note = result[i]
            if let span = pedal.first(where: { $0.down <= note.end && note.end < $0.up }) {
                result[i].end = min(span.up, next[note.pitch] ?? .infinity)
            }
            next[note.pitch] = note.start
        }
        return result
    }

    /// Adds the key signature and one marker per chord to the first track, where music software
    /// looks for them. Made for the files Transkun writes: 120 beats per minute throughout, and a
    /// first track that holds nothing but the tempo at the very start.
    static func addingMarkers(_ analysis: Analysis, to data: Data) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.count > 22, bytes[14..<18].elementsEqual("MTrk".utf8) else { throw CocoaError(.fileReadCorruptFile) }
        let division = Int(bytes[12]) << 8 | Int(bytes[13])
        let length = bytes[18..<22].reduce(0) { $0 << 8 | Int($1) }, end = 22 + length
        guard length >= 4, end <= bytes.count, bytes[end - 3..<end].elementsEqual([0xFF, 0x2F, 0]) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        func variable(_ value: Int) -> [UInt8] {
            var out = [UInt8(value & 0x7F)], rest = value >> 7
            while rest > 0 { out.insert(UInt8(rest & 0x7F) | 0x80, at: 0); rest >>= 7 }
            return out
        }
        // Everything before the end-of-track event, then ours.
        var track = Array(bytes[22..<end - 4])
        track += [0, 0xFF, 0x59, 2, UInt8(bitPattern: Int8(analysis.key.fifths)), analysis.key.minor ? 1 : 0]
        var last = 0
        for span in analysis.chords {
            let tick = max(Int((span.start * 2 * Double(division)).rounded()), last)
            let text = Array(span.chord.name(in: analysis.key, german: false)
                .replacingOccurrences(of: "♯", with: "#").replacingOccurrences(of: "♭", with: "b").utf8)
            track += variable(tick - last) + [0xFF, 0x06] + variable(text.count) + text
            last = tick
        }
        track += [1, 0xFF, 0x2F, 0]
        let n = track.count
        return Data(bytes[..<18] + [UInt8(n >> 24 & 255), UInt8(n >> 16 & 255), UInt8(n >> 8 & 255), UInt8(n & 255)] + track + bytes[end...])
    }
}

/// Spelling of single pitches, for example E♭ rather than D♯ in G major.
enum Spelling {
    private static let letters = [0, 2, 4, 5, 7, 9, 11]
    private static let names = Array("CDEFGAB").map(String.init)

    /// Letter (0 = C) and sharps or flats for a pitch class.
    static func parts(_ pc: Int, fifths: Int) -> (letter: Int, accidental: Int) {
        if let i = letters.firstIndex(of: pc) { return (i, 0) }
        let flat: Bool = switch pc {
        case 1, 8: fifths < 0
        case 3, 10: fifths < 3
        default: fifths < -4
        }
        return flat ? (letters.firstIndex(of: pc + 1)!, -1) : (letters.firstIndex(of: pc - 1)!, 1)
    }

    static func text(letter: Int, accidental: Int, german: Bool) -> String {
        if german, letter == 6 {
            if accidental == 0 { return "H" }
            if accidental == -1 { return "B" }
            return "H" + marks(accidental)
        }
        return names[letter] + marks(accidental)
    }

    private static func marks(_ n: Int) -> String { String(repeating: n > 0 ? "♯" : "♭", count: abs(n)) }

    static func name(_ pc: Int, fifths: Int, german: Bool) -> String {
        let p = parts(pc, fifths: fifths)
        return text(letter: p.letter, accidental: p.accidental, german: german)
    }

    /// A chord tone, spelled from the root: the third of E is G♯, the third of C minor is E♭.
    static func tone(_ interval: Int, above root: Int, fifths: Int, german: Bool) -> String {
        let steps = [0: 0, 2: 1, 3: 2, 4: 2, 5: 3, 6: 4, 7: 4, 8: 4, 9: 5, 10: 6, 11: 6]
        let r = parts(root, fifths: fifths), pc = (root + interval) % 12
        guard let step = steps[interval % 12] else { return name(pc, fifths: fifths, german: german) }
        let letter = (r.letter + step) % 7
        var accidental = (pc - letters[letter] + 12) % 12
        if accidental > 6 { accidental -= 12 }
        guard abs(accidental) <= 1 else { return name(pc, fifths: fifths, german: german) }
        return text(letter: letter, accidental: accidental, german: german)
    }
}

struct MusicalKey: Equatable {
    var tonic: Int
    var minor: Bool

    /// Sharps (positive) or flats (negative) in the key signature.
    var fifths: Int { [0, -5, 2, -3, 4, -1, 6, 1, -4, 3, -2, 5][(tonic + (minor ? 3 : 0)) % 12] }

    /// Black-key tonics follow the signature: B♭ minor has five flats, F♯ minor three sharps.
    private func tonicName(_ pc: Int, german: Bool) -> String {
        Spelling.name(pc, fifths: fifths < 0 ? -7 : fifths > 0 ? 7 : 0, german: german)
    }
    func name(german: Bool) -> String { tonicName(tonic, german: german) + (minor ? " minor" : " major") }
    func short(german: Bool) -> String { tonicName(tonic, german: german) + (minor ? "m" : "") }
    func detail(german: Bool) -> String {
        let count = abs(fifths), kind = fifths > 0 ? "sharp" : "flat"
        let signs = count == 0 ? "No sharps or flats" : "\(count) \(kind)\(count == 1 ? "" : "s")"
        let relative = tonicName((tonic + (minor ? 3 : 9)) % 12, german: german) + (minor ? " major" : " minor")
        return "\(signs), relative \(relative)"
    }
}

struct Chord: Hashable {
    struct Quality: Hashable {
        let suffix: String
        let intervals: [Int]
        let minor: Bool
    }
    static let qualities: [Quality] = [
        Quality(suffix: "", intervals: [0, 4, 7], minor: false),
        Quality(suffix: "m", intervals: [0, 3, 7], minor: true),
        Quality(suffix: "7", intervals: [0, 4, 7, 10], minor: false),
        Quality(suffix: "maj7", intervals: [0, 4, 7, 11], minor: false),
        Quality(suffix: "m7", intervals: [0, 3, 7, 10], minor: true),
        Quality(suffix: "m7♭5", intervals: [0, 3, 6, 10], minor: true),
        Quality(suffix: "dim7", intervals: [0, 3, 6, 9], minor: true),
        Quality(suffix: "dim", intervals: [0, 3, 6], minor: true),
        Quality(suffix: "aug", intervals: [0, 4, 8], minor: false),
        Quality(suffix: "7♯5", intervals: [0, 4, 8, 10], minor: false),
        Quality(suffix: "sus4", intervals: [0, 5, 7], minor: false),
        Quality(suffix: "sus2", intervals: [0, 2, 7], minor: false),
        Quality(suffix: "6", intervals: [0, 4, 7, 9], minor: false),
        Quality(suffix: "m6", intervals: [0, 3, 7, 9], minor: true),
    ]

    var root: Int
    var quality: Quality
    var bass: Int

    func name(in key: MusicalKey, german: Bool) -> String {
        let top = Spelling.name(root, fifths: key.fifths, german: german) + quality.suffix
        guard bass != root else { return top }
        return top + "/" + bassName(in: key, german: german)
    }

    func bassName(in key: MusicalKey, german: Bool) -> String {
        let interval = (bass - root + 12) % 12
        return quality.intervals.contains(interval)
            ? Spelling.tone(interval, above: root, fifths: key.fifths, german: german)
            : Spelling.name(bass, fifths: key.fifths, german: german)
    }

    func tones(in key: MusicalKey, german: Bool) -> [String] {
        quality.intervals.map { Spelling.tone($0, above: root, fifths: key.fifths, german: german) }
    }

    /// The step in the key, for example vi7 or ♭VII7.
    func roman(in key: MusicalKey) -> String {
        let distance = (root - key.tonic + 12) % 12
        let major = ["I", "♭II", "II", "♭III", "III", "IV", "♯IV", "V", "♭VI", "VI", "♭VII", "VII"]
        let minor = ["I", "♭II", "II", "III", "♭IV", "IV", "♭V", "V", "VI", "♯VI", "VII", "♯VII"]
        let step = (key.minor ? minor : major)[distance]
        let suffix = quality.suffix.hasPrefix("m") && !quality.suffix.hasPrefix("maj") ? String(quality.suffix.dropFirst()) : quality.suffix
        return (quality.minor ? step.lowercased() : step) + suffix
    }

    /// A simple way to play it: the bass in the left hand, the chord in the right, between C3 and B4.
    var grip: (left: Int, right: [Int]) {
        (48 + bass, quality.intervals.map { 60 + (root + $0) % 12 }.sorted())
    }
}

struct ChordSpan: Equatable {
    var start: Double
    var end: Double
    var chord: Chord
}

struct Analysis {
    var key: MusicalKey
    var chords: [ChordSpan]

    init(key: MusicalKey, chords: [ChordSpan]) { self.key = key; self.chords = chords }

    init(_ midi: MidiFile) {
        let sounding = midi.sounding
        chords = Self.findChords(sounding)
        key = Self.findKey(midi.notes, chords)
    }

    /// A recording in progress. Its last chord says nothing about the key yet.
    init(live midi: MidiFile) {
        chords = Self.findChords(midi.sounding)
        key = Self.findKey(midi.notes, [])
    }

    func chord(at time: Double) -> ChordSpan? {
        chords.last { $0.start <= time && time < $0.end }
    }

    /// Every chord once, the most frequent first.
    var summary: [(chord: Chord, count: Int)] {
        counted.enumerated().sorted { (-$0.element.count, $0.offset) < (-$1.element.count, $1.offset) }.map(\.element)
    }

    /// Every chord once, in the order they come up.
    var counted: [(chord: Chord, count: Int)] {
        var counts: [Chord: Int] = [:], order: [Chord] = []
        for span in chords {
            if counts[span.chord] == nil { order.append(span.chord) }
            counts[span.chord, default: 0] += 1
        }
        return order.map { ($0, counts[$0]!) }
    }

    /// Compares how long each pitch class sounds with the Krumhansl-Kessler key profiles.
    /// The last chord decides between close candidates, since pieces usually end at home.
    private static func findKey(_ notes: [PianoNote], _ chords: [ChordSpan]) -> MusicalKey {
        let major = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
        let minor = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]
        var weight = [Double](repeating: 0, count: 12)
        for note in notes { weight[note.pitch % 12] += min(note.end - note.start, 1.5) * (0.4 + Double(note.velocity) / 127) }
        func correlation(_ profile: [Double], _ tonic: Int) -> Double {
            let x = (0..<12).map { weight[($0 + tonic) % 12] }
            let mx = x.reduce(0, +) / 12, mp = profile.reduce(0, +) / 12
            var xy = 0.0, xx = 0.0, pp = 0.0
            for i in 0..<12 { xy += (x[i] - mx) * (profile[i] - mp); xx += pow(x[i] - mx, 2); pp += pow(profile[i] - mp, 2) }
            return xx > 0 ? xy / sqrt(xx * pp) : 0
        }
        var best = (score: -Double.infinity, key: MusicalKey(tonic: 0, minor: false))
        for tonic in 0..<12 {
            for isMinor in [false, true] {
                var score = correlation(isMinor ? minor : major, tonic)
                if let last = chords.last?.chord, last.root == tonic, last.quality.minor == isMinor { score += 0.06 }
                if score > best.score { best = (score, MusicalKey(tonic: tonic, minor: isMinor)) }
            }
        }
        return best.key
    }

    /// Finds the most likely chord sequence (Viterbi): every tenth of a second each chord gets a
    /// score for how well it explains the sounding notes, and changing the chord costs something.
    private static func findChords(_ notes: [PianoNote]) -> [ChordSpan] {
        guard let first = notes.map(\.start).min(), let last = notes.map(\.end).max(), last > first else { return [] }
        let step = 0.1, frames = min(max(Int(((last - first) / step).rounded(.up)), 1), 100_000)
        let q = Chord.qualities, states = 12 * q.count
        // The root and third say most about a chord, the fifth least.
        let weights: [[Double]] = q.map { quality in
            var w = [Double](repeating: 0, count: 12)
            for (i, interval) in quality.intervals.enumerated() { w[interval] = [1.0, 1.0, 0.7, 0.8][i] }
            let length = sqrt(w.reduce(0) { $0 + $1 * $1 })
            return w.map { $0 / length }
        }
        // Plain triads and sevenths are more common than the rest.
        let common: [String: Double] = ["": 0.03, "m": 0.03, "7": 0.02, "maj7": 0.02, "m7": 0.02, "m7♭5": 0, "7♯5": 0]
        let prior: [Double] = q.map { common[$0.suffix] ?? -0.05 }
        let change = 2.0

        var chroma = [[Double]](repeating: [Double](repeating: 0, count: 12), count: frames)
        var lowest = [Int](repeating: 128, count: frames)
        let basses = notes.filter { $0.pitch < 55 }.map(\.start)
        for note in notes {
            // A short bass note carries the harmony until the next one.
            var end = note.end
            if note.pitch < 55, end - note.start < 2.5 {
                end = max(end, min(note.start + 2.5, basses.first { $0 > note.start + 0.05 } ?? .infinity))
            }
            let a = max(Int((note.start - first) / step), 0), b = min(Int((end - first) / step), frames - 1)
            guard a <= b else { continue }
            for f in a...b {
                let age = Double(f - a) * step
                let loud = (0.3 + Double(note.velocity) / 127) * exp(-age / 2.5)
                if loud < 0.03 { break }
                chroma[f][note.pitch % 12] += loud
                lowest[f] = min(lowest[f], note.pitch)
            }
        }
        var best = [Double](repeating: 0, count: states)
        var from = [[Int32]](repeating: [], count: frames)
        for f in 0..<frames {
            // The root says how loud a pitch is without letting doubled notes take over.
            let c = chroma[f].map { $0.squareRoot() }, length = sqrt(c.reduce(0) { $0 + $1 * $1 })
            let (top, topState) = best.enumerated().reduce((-Double.infinity, 0)) { $1.element > $0.0 ? ($1.element, $1.offset) : $0 }
            var next = best, back = [Int32](repeating: 0, count: states)
            for s in 0..<states {
                if f > 0, top - change > best[s] { next[s] = top - change; back[s] = Int32(topState) } else { back[s] = Int32(s) }
                guard length > 0 else { continue }
                let root = s / q.count, w = weights[s % q.count]
                var score = prior[s % q.count], inside = 0.0
                for pc in 0..<12 where c[pc] > 0 && w[(pc - root + 12) % 12] > 0 {
                    score += c[pc] * w[(pc - root + 12) % 12] / length
                    inside += c[pc] * c[pc]
                }
                // The bass usually is the root, and hardly ever a note outside the chord.
                if lowest[f] < 60 {
                    let interval = (lowest[f] % 12 - root + 12) % 12
                    // It counts less the more notes the chord leaves unexplained or lacks: D/F♯ is not F♯m.
                    let triad = q[s % q.count].intervals.prefix(3).filter { c[(root + $0) % 12] > 0.1 }.count
                    score += interval == 0 ? 0.25 * pow(inside / (length * length) * Double(triad) / 3, 2) : w[interval] == 0 ? -0.25 : 0
                }
                next[s] += score
            }
            best = next
            from[f] = back
        }
        var state = best.indices.max { best[$0] < best[$1] }!, path = [Int](repeating: 0, count: frames)
        for f in stride(from: frames - 1, through: 0, by: -1) { path[f] = state; state = Int(from[f][state]) }

        let onsets = notes.map(\.start)
        var spans: [ChordSpan] = [], f = 0
        while f < frames {
            var g = f
            while g < frames, path[g] == path[f] { g += 1 }
            let root = path[f] / q.count
            // A chord starts with a note, so move the change to the nearest one.
            let raw = first + Double(f) * step
            let start = onsets.min { abs($0 - raw) < abs($1 - raw) }.map { abs($0 - raw) < 0.25 ? $0 : raw } ?? raw
            var time = [Int](repeating: 0, count: 12)
            for i in f..<g where lowest[i] < 60 { time[lowest[i] % 12] += 1 }
            let low = time.indices.max { time[$0] < time[$1] }!
            let bass = time[low] * 2 > g - f ? low : root
            let chord = Chord(root: root, quality: q[path[f] % q.count], bass: bass)
            // One or two different notes are no chord.
            var heard = Set<Int>()
            for i in f..<g { for pc in 0..<12 where chroma[i][pc] > 0.1 { heard.insert(pc) } }
            let tones = chord.quality.intervals.filter { heard.contains((root + $0) % 12) }.count
            // Notes that only fade away do not make a new chord either.
            let until = first + Double(g) * step
            let struck = onsets.contains { $0 > raw - 0.25 && $0 < until }
            if !struck { f = g; continue }
            if heard.count < 3 || tones < 3 {
                if let previous = spans.last { spans[spans.count - 1].end = min(previous.end, max(start, previous.start + step)) }
                f = g
                continue
            }
            if let previous = spans.last {
                if start <= previous.start { f = g; continue }
                if previous.chord == chord { spans[spans.count - 1].end = last; f = g; continue }
                spans[spans.count - 1].end = min(previous.end, start)
            }
            spans.append(ChordSpan(start: start, end: last, chord: chord))
            f = g
        }
        return spans
    }
}
