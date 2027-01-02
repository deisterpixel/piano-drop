import SwiftUI

/// A range of piano keys and where each one is drawn.
struct Keyboard: Equatable {
    let whites: [Int]
    static let full = Keyboard(21, 108)

    init(_ low: Int, _ high: Int) { whites = (low...high).filter(Self.isWhite) }

    static func isWhite(_ pitch: Int) -> Bool { [0, 2, 4, 5, 7, 9, 11].contains(pitch % 12) }
    static func label(_ pitch: Int, german: Bool, fifths: Int) -> String {
        Spelling.name(pitch % 12, fifths: fifths, german: german) + "\(pitch / 12 - 1)"
    }

    var range: ClosedRange<Int> { whites[0]...whites[whites.count - 1] }

    /// The white key's column, or for a black key the one to its left.
    func column(_ pitch: Int) -> Int {
        let octave = whites[0] / 12, step = [0, 0, 1, 1, 2, 3, 3, 4, 4, 5, 5, 6]
        return (pitch / 12 - octave) * 7 + step[pitch % 12] - step[whites[0] % 12]
    }

    /// Left edge and width of a falling note, for a keyboard `width` wide.
    func note(_ pitch: Int, width: Double) -> (x: Double, width: Double) {
        let key = width / Double(whites.count), column = Double(column(pitch))
        return Self.isWhite(pitch) ? ((column + 0.1) * key, key * 0.8) : ((column + 0.7) * key, key * 0.6)
    }

    func draw(in context: GraphicsContext, _ rect: CGRect, lit: [Int: Color], labels: Bool = false,
              name: ((Int) -> String)? = nil) {
        let key = rect.width / Double(whites.count), blackHeight = rect.height * 0.6
        for (k, pitch) in whites.enumerated() {
            let area = CGRect(x: rect.minX + Double(k) * key, y: rect.minY, width: key - 1, height: rect.height)
            context.fill(Path(area), with: .color(lit[pitch] ?? Palette.text))
            if let name, lit[pitch] != nil {
                context.draw(Text(name(pitch)).font(.system(size: 12, weight: .heavy)).foregroundStyle(Palette.background), at: CGPoint(x: area.midX, y: rect.maxY - 11))
            } else if labels, key >= 14, pitch % 12 == 0 {
                context.draw(Text("C\(pitch / 12 - 1)").font(.system(size: 9, weight: .bold)).foregroundStyle(Palette.outline),
                             at: CGPoint(x: area.midX, y: rect.maxY - 8))
            }
        }
        for pitch in range where !Self.isWhite(pitch) {
            let area = CGRect(x: rect.minX + (Double(column(pitch)) + 0.7) * key, y: rect.minY, width: key * 0.6, height: blackHeight)
            let shape = Path(roundedRect: area, cornerRadii: RectangleCornerRadii(bottomLeading: 3, bottomTrailing: 3))
            context.fill(shape, with: .color(lit[pitch] ?? Palette.background))
            if lit[pitch] != nil {
                context.stroke(shape, with: .color(Palette.background), lineWidth: 1)
                if let name {
                    let sizes = [10, 9, 8, 7].map { context.resolve(Text(name(pitch)).font(.system(size: $0, weight: .heavy)).foregroundStyle(Palette.background)) }
                    context.draw(sizes.first { $0.measure(in: rect.size).width <= area.width - 1 } ?? sizes[3], at: CGPoint(x: area.midX, y: area.maxY - 9))
                }
            }
        }
        context.fill(Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 3)), with: .color(Palette.accent))
    }
}

struct StageLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 11, weight: .bold)).tracking(1.1).foregroundStyle(Palette.muted)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4).fill(Palette.panel))
    }
}

/// The window without a piece. It stays still, so that nothing looks like sound coming in. Only while
/// a file is converted, sound turns into notes: the waveform, the pitches in it, and falling notes.
struct SpectrumStage: View {
    let busy: Bool
    private let keyboard = Keyboard.full
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var clock = Clock()

    /// Keeps its own time, so that it goes on evenly.
    final class Clock {
        var time = 40.0, last: Date?
        func advance(to now: Date) {
            time += min(now.timeIntervalSince(last ?? now), 0.1) * 2
            last = now
        }
    }

    static let waveHeight = 72.0, pitchHeight = 58.0, keyboardHeight = 58.0
    private static let hits = [1, 3, 4, 6, 8, 10, 11, 13, 15, 17, 18, 20]

    var body: some View {
        if busy { conversion } else { quiet }
    }

    private var quiet: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                Image(systemName: "waveform").font(.system(size: 30, weight: .semibold)).foregroundStyle(Palette.outline).accessibilityHidden(true)
                Text("Drop a recording here").font(.system(size: 17, weight: .heavy))
                Text("Or click Live Input to see live what an app or a microphone plays.").font(.system(size: 13)).foregroundStyle(Palette.muted)
            }
            .multilineTextAlignment(.center).padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Canvas { context, size in keyboard.draw(in: context, CGRect(origin: .zero, size: size), lit: [:], labels: true) }
                .frame(height: Self.keyboardHeight).accessibilityHidden(true)
        }
    }

    private var conversion: some View {
        ZStack(alignment: .topLeading) {
            TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion)) { timeline in
                Canvas { context, size in
                    clock.advance(to: timeline.date)
                    draw(context, size)
                }
            }
            StageLabel("AUDIO").offset(x: 10, y: 8)
            StageLabel("PITCHES").offset(x: 10, y: Self.waveHeight + 8)
            StageLabel("MIDI NOTES").offset(x: 10, y: Self.waveHeight + Self.pitchHeight + 10)
        }
        .accessibilityHidden(true)
    }

    private func color(_ key: Int) -> Color {
        key < keyboard.whites.count * 3 / 7 ? Palette.teal : key % 3 == 0 ? Palette.peach : Palette.accent
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        let t = clock.time, width = size.width
        let keys = keyboard.whites.count, key = width / Double(keys)

        // Waveform, scrolling to the left.
        var wave = Path()
        for x in stride(from: 0.0, through: width, by: 2) {
            let u = x + t * 80
            let envelope = 0.25 + 0.75 * abs(sin(u / 640 * .pi * 3)) * (0.7 + 0.3 * sin(u / 640 * .pi * 10))
            let point = CGPoint(x: x, y: Self.waveHeight / 2 + 30 * envelope * sin(u / 640 * .pi * 2 * 47))
            if x == 0 { wave.move(to: point) } else { wave.addLine(to: point) }
        }
        context.stroke(wave, with: .color(Palette.text.opacity(0.85)), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        context.stroke(Path { $0.move(to: CGPoint(x: 0, y: Self.waveHeight)); $0.addLine(to: CGPoint(x: width, y: Self.waveHeight)) },
                       with: .color(Palette.line), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

        // Pitches: one bar above every key.
        let floor = Self.waveHeight + Self.pitchHeight
        let gap = keys > 30 ? 2.0 : 3.0, bar = (width - 4 - gap * Double(keys - 1)) / Double(keys)
        var pitches = context
        pitches.opacity = 0.75
        for i in 0..<keys {
            let level = 0.3 + 0.7 * (0.5 + 0.5 * sin(t * (2.2 + Double(i % 4) * 0.5) + Double(i) * 1.3))
            let height = (24 + Double(i * 37 % 34)) * level
            let rect = CGRect(x: 2 + Double(i) * (bar + gap), y: floor - height, width: bar, height: height)
            pitches.fill(Path(roundedRect: rect, cornerRadii: RectangleCornerRadii(topLeading: 3, topTrailing: 3)),
                         with: .color(color(i)))
        }
        context.fill(Path(CGRect(x: 0, y: floor, width: width, height: 2)), with: .color(Palette.accent.opacity(0.45)))

        // Notes falling from the pitches onto the keys.
        let keysTop = size.height - Self.keyboardHeight
        let zone = keysTop - floor - 2
        var lit: [Int: Color] = [:]
        var notes = context
        notes.clip(to: Path(CGRect(x: 0, y: floor + 2, width: width, height: max(zone, 0))))
        for (j, hit) in Self.hits.enumerated() {
            let column = hit * keys / 21, length = 24 + Double(j * 13 % 34)
            let phase = (t / (4.2 + Double(j % 3) * 0.6) + Double(j) * 0.37).truncatingRemainder(dividingBy: 1)
            let top = floor + 2 - length + phase * (zone + 60)
            if top + length >= keysTop, top < keysTop { lit[keyboard.whites[column]] = color(column) }
            notes.opacity = min(phase / 0.08, 1)
            let rect = CGRect(x: Double(column) * key + key * 0.08, y: top, width: key * 0.88, height: length)
            notes.fill(Path(roundedRect: rect, cornerRadius: 5), with: .color(color(column)))
        }
        keyboard.draw(in: context, CGRect(x: 0, y: keysTop, width: width, height: Self.keyboardHeight), lit: lit)
    }
}

extension Palette {
    /// Colour of a MIDI velocity: soft notes teal, medium ones peach, loud ones pink.
    static func velocity(_ velocity: Int) -> Color {
        let stops: [(Double, (Double, Double, Double))] = [(25, (0x6E, 0xC6, 0xB8)), (55, (0xF7, 0xC5, 0x9F)), (85, (0xF2, 0x8F, 0xAB))]
        let v = min(max(Double(velocity), stops[0].0), stops[2].0)
        let (a, b) = v < stops[1].0 ? (stops[0], stops[1]) : (stops[1], stops[2])
        let t = (v - a.0) / (b.0 - a.0)
        return Color(red: (a.1.0 + (b.1.0 - a.1.0) * t) / 255, green: (a.1.1 + (b.1.1 - a.1.1) * t) / 255, blue: (a.1.2 + (b.1.2 - a.1.2) * t) / 255)
    }
}

/// The title of the falling notes with the colours of soft and loud.
struct NotesLabel: View {
    var body: some View {
        HStack(spacing: 8) {
            StageLabel("MIDI NOTES")
            LoudnessScale()
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4).fill(Palette.panel))
        }
        .offset(x: 10, y: 8)
    }
}

/// The colours from soft to loud.
struct LoudnessScale: View {
    var body: some View {
        HStack(spacing: 6) {
            Text("soft")
            LinearGradient(colors: [25, 55, 85].map(Palette.velocity), startPoint: .leading, endPoint: .trailing)
                .frame(width: 52, height: 8).clipShape(RoundedRectangle(cornerRadius: 2))
            Text("loud")
        }
        .font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.muted).fixedSize()
    }
}

/// Key, chord and notes at one moment.
struct HarmonyBar: View {
    typealias Sounding = (pitch: Int, velocity: Int, held: Bool)
    var title = "KEY"
    let key: MusicalKey
    /// Set while the key is still open: said instead of it.
    var undecided: String?
    let chord: Chord?
    /// The notes that sound, all together or by hand.
    let notes: [(title: String, left: Bool?, notes: [Sounding])]
    @AppStorage(Prefs.handColors) private var byHand = true
    @AppStorage(Prefs.german) private var german = false

    static let height = 64.0

    var body: some View {
        HStack(spacing: 0) {
            cell(title, width: 180) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(undecided == nil ? key.name(german: german) : "–").font(.system(size: 19, weight: .heavy))
                    Text(undecided ?? key.detail(german: german)).font(.system(size: 11)).foregroundStyle(Palette.muted)
                }
            }
            cell("CHORD NOW", width: 236) {
                HStack(spacing: 10) {
                    Text(chord?.name(in: key, german: german) ?? "–").font(.system(size: 24, weight: .heavy)).layoutPriority(1)
                    if let chord {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(chord.roman(in: key)).font(.system(size: 13, weight: .bold))
                            Text(chord.tones(in: key, german: german).joined(separator: " ")).font(.system(size: 11))
                        }
                        .foregroundStyle(Palette.muted)
                    }
                }
            }
            ForEach(notes, id: \.title) { group in
                cell(group.title, width: nil) { chips(group.notes, left: group.left) }
                    .overlay(alignment: .leading) { if group.title != notes[0].title { Rectangle().fill(Palette.line).frame(width: 1) } }
            }
        }
        .lineLimit(1)
        .frame(height: Self.height).background(Color(hex: 0x1F1729))
    }

    private func chips(_ notes: [Sounding], left: Bool?) -> some View {
        GeometryReader { geo in
            let room = max(Int((geo.size.width + 5) / 41), 1)
            HStack(spacing: 5) {
                ForEach(notes.prefix(notes.count > room ? room - 1 : room), id: \.pitch) { note in
                    let color = if byHand, let left { Palette.hand(left: left, velocity: note.velocity) } else { Palette.velocity(note.velocity) }
                    Text(Keyboard.label(note.pitch, german: german, fifths: key.fifths))
                        .font(.system(size: 12, weight: .bold)).foregroundStyle(note.held ? Palette.background : Palette.text)
                        .fixedSize().frame(width: 36, height: 24)
                        .background(RoundedRectangle(cornerRadius: 6).fill(color.opacity(note.held ? 1 : 0.35)))
                }
                if notes.count > room {
                    Text("+\(notes.count - room + 1)").font(.system(size: 12, weight: .bold)).foregroundStyle(Palette.muted).fixedSize()
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func cell(_ title: String, width: CGFloat?, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 10, weight: .bold)).tracking(1).foregroundStyle(Palette.muted)
            content().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .frame(width: width).frame(maxWidth: width == nil ? .infinity : nil)
        .overlay(alignment: .trailing) { if width != nil { Rectangle().fill(Palette.line).frame(width: 1) } }
        .accessibilityElement(children: .combine)
    }
}

extension GraphicsContext {
    /// Highest and lowest samples as one shape. `x` places a sample by its index.
    func drawWave(_ peaks: some Collection<(Float, Float)>, middle: Double, height: Double, x: (Int) -> Double) {
        guard !peaks.isEmpty else { return }
        var top: [CGPoint] = [], bottom: [CGPoint] = []
        for (i, (low, high)) in peaks.enumerated() {
            top.append(CGPoint(x: x(i), y: middle - Double(high) * height - 0.75))
            bottom.append(CGPoint(x: x(i), y: middle - Double(low) * height + 0.75))
        }
        fill(Path { $0.addLines(top + bottom.reversed()); $0.closeSubpath() }, with: .color(Palette.text.opacity(0.85)))
    }

    /// One bar per white key at the bottom of the area.
    func drawLevels(_ levels: [Double], size: CGSize, height most: Double) {
        let keys = levels.count, gap = keys > 30 ? 2.0 : 3.0, bar = (size.width - 4 - gap * Double(keys - 1)) / Double(keys)
        for (k, level) in levels.enumerated() {
            let height = 3 + (most - 6) * level
            let rect = CGRect(x: 2 + Double(k) * (bar + gap), y: size.height - height, width: bar, height: height)
            fill(Path(roundedRect: rect, cornerRadii: RectangleCornerRadii(topLeading: 3, topTrailing: 3)), with: .color(Color(hex: 0x8E78C9).opacity(0.75)))
        }
    }

    func drawDivider(y: Double, width: Double, color: Color = Palette.line) {
        stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: width, y: y)) },
               with: .color(color), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
    }

    /// One note as a bar over its key.
    func drawNote(_ note: PianoNote, on keyboard: Keyboard, width: Double, y: Double, height: Double, color: Color) {
        let place = keyboard.note(note.pitch, width: width)
        let bar = Path(roundedRect: CGRect(x: place.x, y: y, width: place.width, height: height), cornerRadius: min(4, place.width / 3))
        // The outline separates black keys from their white neighbours.
        stroke(bar, with: .color(Palette.panel), lineWidth: 2)
        fill(bar, with: .color(color))
    }

    /// The name of a chord on its line at the right edge.
    func drawChord(_ name: String, y: Double, size: CGSize) {
        let name = resolve(Text(name).font(.system(size: 12, weight: .bold)).foregroundStyle(Palette.muted)), text = name.measure(in: size)
        let pill = CGRect(x: size.width - text.width - 24, y: y - text.height - 7, width: text.width + 14, height: text.height + 4)
        fill(Path(roundedRect: pill, cornerRadius: pill.height / 2), with: .color(Palette.background.opacity(0.85)))
        draw(name, at: CGPoint(x: pill.midX, y: pill.midY))
    }
}

/// The open piece: its waveform and pitches, key, chord and notes at this moment,
/// and the MIDI notes falling onto their keys in time with the sound.
struct PieceStage: View {
    let open: OpenPiece
    let keyboard: Keyboard
    @ObservedObject var player = Player.shared
    @ObservedObject var library = Library.shared
    @AppStorage(Prefs.german) private var german = false

    @AppStorage(Prefs.keyHeight) private var keyHeight = KeySize.small
    @AppStorage(Prefs.handColors) private var byHand = true
    @AppStorage(Prefs.shownHands) private var hands = ShownHands.both
    @AppStorage(Prefs.largeChord) private var large = false
    @State private var bars = HandBars()

    static let waveHeight = 48.0, pitchHeight = 36.0
    /// Seconds a note takes from the top to the keys.
    static let fall = 3.0
    /// The sound with its line, and key, chord and controls with theirs.
    private static let sound = waveHeight + pitchHeight + 2
    private var lines: Double { (large ? ChordBand.height : HarmonyBar.height) + StageControls.height + 2 }

    var body: some View {
        GeometryReader { geo in
            // In a small window tall keys take the place of the sound, and never all of the notes.
            let trimming = library.trimming != nil, sound = trimming ? TrimStage.height + 2 : Self.sound
            let rest = geo.size.height - lines - (byHand ? HandBars.height : 0), roomy = trimming || rest - sound - keyHeight >= 80
            let keys = min(keyHeight, max(rest - (roomy ? sound : 0) - 80, KeySize.small))
            VStack(spacing: 0) {
                if let range = library.trimming {
                    // SwiftUI may still ask for the range after it is gone.
                    TrimStage(open: open, range: Binding(get: { library.trimming ?? range }, set: { if library.trimming != nil { library.trimming = $0 } }))
                    Rectangle().fill(Palette.accent.opacity(0.45)).frame(height: 2)
                } else if roomy {
                    TimelineView(.animation(minimumInterval: 1 / 60, paused: !player.playing)) { _ in
                        let now = player.position
                        Canvas { drawSound($0, $1, now) }
                    }
                    .frame(height: Self.waveHeight + Self.pitchHeight)
                    .accessibilityHidden(true)
                    .overlay(alignment: .topLeading) {
                        HStack(spacing: 8) { StageLabel("AUDIO"); TrimButton(piece: open.piece) }.offset(x: 10, y: 6)
                    }
                    Rectangle().fill(Palette.accent.opacity(0.45)).frame(height: 2)
                }
                TimelineView(.animation(minimumInterval: 1 / 15, paused: !player.playing)) { _ in
                    if large { ChordBand(moment: ChordMoment(open, at: player.position)) } else { harmony(player.position) }
                }
                Rectangle().fill(Palette.line).frame(height: 1)
                StageControls { grow($0, in: geo.size.height) }
                Rectangle().fill(Palette.line).frame(height: 1)
                TimelineView(.animation(minimumInterval: 1 / 60, paused: !player.playing)) { _ in
                    let now = player.position
                    Canvas { drawNotes($0, $1, now, keys: keys) }
                }
                .accessibilityHidden(true)
                .overlay(alignment: .bottom) { KeyGrip(shown: keys).offset(y: 13 - keys) }
            }
            .onChange(of: large) { if large { grow(keyHeight, in: geo.size.height) } }
        }
    }

    /// Makes the window taller if keys of this height would leave too little for the rest.
    private func grow(_ keys: Double, in height: Double) {
        let lacking = keys + lines + Self.sound + HandBars.height + 130 - height
        if lacking > 0 { resizeWindow(height: lacking) }
    }

    private func color(_ note: PianoNote, left: Bool) -> Color {
        byHand ? Palette.hand(left: left, velocity: note.velocity) : Palette.velocity(note.velocity)
    }

    // MARK: Key, chord and notes

    private func harmony(_ now: Double) -> some View {
        HarmonyBar(key: open.analysis.key, chord: open.analysis.chord(at: now)?.chord,
                   notes: [true, false].filter(hands.shows).map { ($0 ? "LEFT HAND" : "RIGHT HAND", $0, sounding(now, left: $0)) })
    }

    /// Every pitch of a hand that sounds now, from low to high. Notes only the pedal keeps ringing are not held.
    private func sounding(_ now: Double, left: Bool) -> [HarmonyBar.Sounding] {
        var notes: [Int: HarmonyBar.Sounding] = [:]
        for (i, note) in open.midi.notes.enumerated() where note.start <= now && open.left[i] == left {
            let ringing = open.ringing[i]
            let held = now < max(note.end, note.start + 0.12)
            // After a few seconds a ringing string is hardly audible any more.
            if held || now < min(ringing.end, note.start + 4) { notes[note.pitch] = (note.pitch, note.velocity, held) }
        }
        return notes.values.sorted { $0.pitch < $1.pitch }
    }

    // MARK: Drawing

    private func drawSound(_ context: GraphicsContext, _ size: CGSize, _ now: Double) {
        // Six seconds of the recording with this moment in the middle.
        let middle = Self.waveHeight / 2, seconds = 6.0
        if !open.wave.isEmpty {
            // Nothing is drawn before the start and after the end, it would look like silence.
            func x(_ time: Double) -> Double { (time - now + seconds / 2) / seconds * size.width }
            for area in [(0, x(0)), (x(player.duration), size.width)] where area.1 > area.0 {
                context.fill(Path(CGRect(x: area.0, y: 0, width: area.1 - area.0, height: Self.waveHeight)), with: .color(Palette.background.opacity(0.75)))
            }
            let first = max(Int((now - seconds / 2) * OpenPiece.waveRate), 0), last = min(Int((now + seconds / 2) * OpenPiece.waveRate) + 1, open.wave.count)
            let peaks = first < last ? open.wave[first..<last] : []
            context.drawWave(peaks, middle: middle, height: 20) { (Double(first + $0) / OpenPiece.waveRate - now + seconds / 2) / seconds * size.width }
        }
        context.fill(Path(CGRect(x: size.width / 2 - 1, y: 0, width: 2, height: Self.waveHeight)), with: .color(Palette.accent))
        context.drawDivider(y: Self.waveHeight, width: size.width)

        // One bar per white key, high when struck and fading while held.
        let keys = keyboard.whites.count
        var levels = [Double](repeating: 0, count: keys)
        for note in open.midi.notes where note.start <= now && now < note.end + 0.6 && keyboard.range ~= note.pitch {
            let release = max(now - note.end, 0)
            let level = Double(note.velocity) / 100 * exp(-(now - note.start) / 1.5 - release * 5)
            let column = keyboard.column(note.pitch)
            levels[column] = max(levels[column], min(level, 1))
        }
        context.drawLevels(levels, size: size, height: Self.pitchHeight)
    }

    private func drawNotes(_ context: GraphicsContext, _ size: CGSize, _ now: Double, keys: Double) {
        let zone = size.height - keys - (byHand ? HandBars.height : 0), scale = zone / Self.fall
        func y(_ time: Double) -> Double { zone - (time - now) * scale }
        var air = context
        air.clip(to: Path(CGRect(x: 0, y: 0, width: size.width, height: max(zone, 0))))

        let changes = open.analysis.chords.filter { $0.start >= now && $0.start < now + Self.fall + 0.2 }
        for change in changes {
            air.drawDivider(y: y(change.start), width: size.width, color: Palette.muted.opacity(0.35))
        }
        for (note, left) in zip(open.ringing, open.left) where note.end > now && note.start < now + Self.fall && keyboard.range ~= note.pitch && hands.shows(left: left) {
            // The pedal: a faint trail as long as the string rings.
            let place = keyboard.note(note.pitch, width: size.width), height = min(note.end - note.start, 4) * scale
            air.fill(Path(roundedRect: CGRect(x: place.x, y: y(note.start) - height, width: place.width, height: height), cornerRadius: min(4, place.width / 3)),
                     with: .color(color(note, left: left).opacity(0.16)))
        }
        var lit: [Int: Color] = [:]
        for (note, left) in zip(open.midi.notes, open.left) where note.end + 0.12 > now && note.start < now + Self.fall && hands.shows(left: left) {
            let height = max((note.end - note.start) * scale - 1.5, 5)
            air.drawNote(note, on: keyboard, width: size.width, y: y(note.start) - height, height: height, color: color(note, left: left))
            if note.start <= now, now < max(note.end, note.start + 0.12) { lit[note.pitch] = color(note, left: left) }
        }
        for change in changes { air.drawChord(change.chord.name(in: open.analysis.key, german: german), y: y(change.start), size: size) }
        if byHand {
            bars.draw(in: context, CGRect(x: 0, y: zone, width: size.width, height: HandBars.height), open: open, keyboard: keyboard, now: now, gliding: player.playing, shown: hands)
        }
        let fifths = open.analysis.key.fifths
        keyboard.draw(in: context, CGRect(x: 0, y: size.height - keys, width: size.width, height: keys), lit: lit, labels: true,
                      name: keys < KeySize.named ? nil : { Spelling.name($0 % 12, fifths: fifths, german: german) })
    }
}

/// The view while listening. Nobody knows the next note yet, so the keys are at the top: they light
/// up with the sound, and every note drops out of its key into the last few seconds below.
struct LiveStage: View {
    let meter: LiveMeter
    let listener: Listener?
    @ObservedObject var harmony: LiveHarmony
    let keyboard: Keyboard
    var recording = true
    @State private var bars = Bars()
    /// How long a note takes to the bottom.
    static let seconds = 4.0
    private static let keysTop = PieceStage.pitchHeight
    @AppStorage(Prefs.largeChord) private var large = false
    private var lines: Double { PieceStage.waveHeight + (large ? ChordBand.height : HarmonyBar.height) + 2 }
    @AppStorage(Prefs.keyHeight) private var keyHeight = KeySize.small
    @AppStorage(Prefs.german) private var german = false

    /// Pitch levels that rise at once and sink slowly.
    private final class Bars { var levels = [Double](repeating: 0, count: LiveMeter.keys) }

    var body: some View {
        GeometryReader { geo in
            stage(keys: min(keyHeight, max(geo.size.height - lines - Self.keysTop - 100, KeySize.small)), height: geo.size.height)
                .onChange(of: large) { if large { grow(keyHeight, in: geo.size.height) } }
        }
        .task { if let listener { await harmony.follow(listener) } }
    }

    private func grow(_ keys: Double, in height: Double) {
        let lacking = keys + lines + Self.keysTop + 160 - height
        if lacking > 0 { resizeWindow(height: lacking) }
    }

    private func stage(keys: Double, height: Double) -> some View {
        let notesTop = Self.keysTop + keys
        return VStack(spacing: 0) {
            TimelineView(.animation(minimumInterval: 1 / 60)) { timeline in Canvas { [date = timeline.date] in drawSound($0, $1, date) } }
                .frame(height: PieceStage.waveHeight)
                .overlay(alignment: .topLeading) { StageLabel("AUDIO").offset(x: 10, y: 6) }
                .accessibilityHidden(true)
            Rectangle().fill(Palette.line).frame(height: 1)
            TimelineView(.animation(minimumInterval: 1 / 15)) { _ in
                if large { ChordBand(moment: ChordMoment(harmony, at: meter.snapshot().time)) } else { bar }
            }
            Rectangle().fill(Palette.line).frame(height: 1)
            TimelineView(.animation(minimumInterval: 1 / 60)) { timeline in Canvas { [date = timeline.date] in drawNotes($0, $1, date, keys: keys) } }
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 8) {
                        NotesLabel()
                        if recording {
                            Text("Preview. Analyzed again in more detail after you stop.")
                                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.accent)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(RoundedRectangle(cornerRadius: 4).fill(Palette.panel))
                                .offset(x: 10, y: 8)
                        }
                    }
                    .padding(.top, notesTop)
                }
                .overlay(alignment: .topTrailing) {
                    HStack(spacing: 8) {
                        LargeChordButton()
                        KeySizeChoice { grow($0, in: height) }
                    }
                    .padding(8).padding(.top, notesTop)
                }
                .overlay(alignment: .top) { KeyGrip(shown: keys, hanging: true).offset(y: notesTop - 13) }
        }
    }

    private var bar: some View {
        let now = meter.snapshot()
        var sounding: [Int: HarmonyBar.Sounding] = [:]
        for note in harmony.notes(now) where Self.held(note, now.time) { sounding[note.pitch] = (note.pitch, note.velocity, true) }
        return HarmonyBar(title: "KEY SO FAR", key: harmony.key, undecided: harmony.settled ? nil : harmony.failed ? "Not available" : "Listening…",
                          chord: harmony.chord(at: now.time), notes: [("NOTES NOW", nil, sounding.values.sorted { $0.pitch < $1.pitch })])
    }

    private static func held(_ note: PianoNote, _ now: Double) -> Bool { now < max(note.end + 0.05, note.start + 0.12) }

    private func drawSound(_ context: GraphicsContext, _ size: CGSize, _ date: Date) {
        let now = meter.snapshot(), points = LiveMeter.waveSeconds * OpenPiece.waveRate
        let peak = now.wave.reduce(Float(0.02)) { max($0, -$1.0, $1.1) }
        // The newest sound is at the right edge.
        context.drawWave(now.wave, middle: PieceStage.waveHeight / 2, height: 20 / Double(peak)) {
            size.width * (1 - Double(now.wave.count - 1 - $0) / points)
        }
    }

    private func drawNotes(_ context: GraphicsContext, _ size: CGSize, _ date: Date, keys: Double) {
        let now = meter.snapshot(), notesTop = Self.keysTop + keys
        let first = Keyboard.full.whites.firstIndex(of: keyboard.whites[0])!
        for i in bars.levels.indices { bars.levels[i] = max(now.levels[i], bars.levels[i] * 0.9) }
        context.drawLevels(Array(bars.levels[first..<first + keyboard.whites.count]),
                           size: CGSize(width: size.width, height: Self.keysTop), height: PieceStage.pitchHeight)

        let scale = max(size.height - notesTop, 0) / Self.seconds
        func y(_ time: Double) -> Double { notesTop + (now.time - time) * scale }
        var air = context
        air.clip(to: Path(CGRect(x: 0, y: notesTop, width: size.width, height: max(size.height - notesTop, 0))))
        let changes = harmony.chords.filter { $0.start > now.time - Self.seconds - 0.5 }
        for change in changes { air.drawDivider(y: y(change.start), width: size.width, color: Palette.muted.opacity(0.35)) }
        var lit: [Int: Color] = [:]
        for note in harmony.notes(now) where note.end > now.time - Self.seconds {
            // A note that still sounds hangs on its key.
            let held = Self.held(note, now.time), top = held ? notesTop - 4 : y(note.end)
            air.drawNote(note, on: keyboard, width: size.width, y: top, height: max(y(note.start) - top - 1.5, 5), color: Palette.velocity(note.velocity))
            if held { lit[note.pitch] = Palette.velocity(note.velocity) }
        }
        for change in changes { air.drawChord(change.chord.name(in: harmony.key, german: german), y: y(change.start), size: size) }
        keyboard.draw(in: context, CGRect(x: 0, y: Self.keysTop, width: size.width, height: keys), lit: lit, labels: true,
                      name: keys < KeySize.named ? nil : { [fifths = harmony.key.fifths] in Spelling.name($0 % 12, fifths: fifths, german: german) })
    }
}

/// Key, chords and corrected notes of what is being heard.
@MainActor final class LiveHarmony: ObservableObject {
    @Published private(set) var key = MusicalKey(tonic: 0, minor: false)
    /// Whether there has been enough music to name a key.
    @Published private(set) var settled = false
    @Published private(set) var chords: [ChordSpan] = []
    /// Every chord that lasted at least a moment, in the order they came up, so that nothing jumps.
    @Published private(set) var summary: [(chord: Chord, count: Int)] = []
    @Published private(set) var failed = false
    /// Key and chords count from here. Someone may listen for hours, so it moves on after a while.
    private var origin = 0.0
    static let memory = 600.0
    /// The model's notes of the last seconds, and how far it has listened.
    private var recent: [PianoNote] = [], until = 0.0
    /// A new last chord is shown once two looks agree on it, or it would flicker.
    private var candidate: Chord?
    /// A different key has to hold for a while before it is shown.
    private var rival: (key: MusicalKey, since: Double)?

    func follow(_ listener: Listener) async {
        var looks = 0
        while !Task.isCancelled {
            let state = listener.state
            if state.failed != failed { failed = state.failed }
            if state.looks > looks {
                looks = state.looks
                let start = max(origin, state.until - Self.memory)
                var midi = state.midi
                midi.notes.removeAll { $0.start < start }
                let analysis = await Task.detached { [midi] in Analysis(live: midi) }.value
                // Someone may have started over in the meantime.
                if start >= origin { take(analysis, state.midi.notes, from: start, at: state.until) }
            }
            try? await Task.sleep(for: .milliseconds(60))
        }
    }

    /// Forgets key and chords, for the next piece.
    func restart(at time: Double) {
        origin = time
        chords = []; summary = []; settled = false; candidate = nil; rival = nil
    }

    func take(_ analysis: Analysis, _ notes: [PianoNote], from start: Double = 0, at time: Double) {
        recent = notes.filter { $0.end > time - LiveStage.seconds - 2 }
        until = time
        let notes = notes.filter { $0.start >= start }
        guard let first = notes.first else { return }
        let last = analysis.chords.last?.chord
        if last == candidate || last == chords.last?.chord { if analysis.chords != chords {
            chords = analysis.chords
            summary = Analysis(key: key, chords: chords.filter { $0.end - $0.start >= 0.9 }).counted
        } }
        candidate = last
        if analysis.key == key { rival = nil }
        else if !settled || rival.map({ $0.key == analysis.key && time - $0.since > 4 }) == true { key = analysis.key; rival = nil }
        else if rival?.key != analysis.key { rival = (analysis.key, time) }
        if !settled, notes.count >= 12, time - first.start > 8 { settled = true }
    }

    /// The chord at this moment. The last one stays while it fades, but not forever.
    func span(at time: Double) -> ChordSpan? {
        guard let last = chords.last(where: { $0.start <= time }), time - last.end < 2.5 else { return nil }
        return last
    }
    func chord(at time: Double) -> Chord? { span(at: time)?.chord }

    /// The model's notes, and for the last moment, which it has not heard yet, those of the meter.
    func notes(_ now: LiveMeter.Snapshot) -> [PianoNote] {
        // The model needs to hear a little of a note before it is sure.
        let sure = until - 0.3
        var result = recent.map { note in
            var note = note
            // Still sounding when it last listened: the meter says whether it goes on.
            if note.end > until - 0.1 {
                let live = now.notes.last { $0.pitch == note.pitch && abs($0.start - note.start) < 0.4 }
                note.end = max(note.end, live?.end ?? min(now.time, until + 1))
            }
            return note
        }
        result += now.notes.filter { live in
            live.start > sure && !recent.contains { $0.pitch == live.pitch && abs($0.start - live.start) < 0.3 }
        }
        return result
    }
}
