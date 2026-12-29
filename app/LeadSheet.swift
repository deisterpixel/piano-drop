import AppKit

/// A piece written down: notes rounded to eighths or sixteenths, split between two hands, with the chords above.
/// A sheet to read and play from, not an exact record of the playing.
struct LeadSheet {
    enum Kind: String, CaseIterable { case piano, melody, chords }

    struct Options: Equatable {
        var kind = Kind.piano
        var title = ""
        var author = ""
        var grips = true
        var numbers = true
        /// Sixteenths where eighths would run notes together.
        var sixteenths = false
        var german = false
    }

    /// Notes struck together, or a rest. `slot` and `length` count sixteenths within the bar.
    struct Event {
        var slot: Int
        var length: Int
        var pitches: [Int]
        /// Tied to the next event.
        var tied = false
        var up = true
        /// How many notes the beam that starts here joins, or 0.
        var beam = 0
        /// The sixteenth of the piece at which these notes were struck.
        var onset = 0
    }

    /// A key struck at a sixteenth of the piece.
    struct Strike: Hashable { var left: Bool, slot: Int, pitch: Int }

    struct Bar {
        var upper: [Event] = [], lower: [Event] = [], melody: [Event] = []
        var chords: [(slot: Int, chord: Chord, new: Bool)] = []
    }

    let bars: [Bar]
    let key: MusicalKey
    let per: Int
    let tempo: Int
    let loud: String
    /// Every chord once, in the order they come up.
    let chords: [Chord]
    /// When the written notes really sound.
    let played: [Strike: (start: Double, end: Double)]

    init(midi: MidiFile, analysis: Analysis, meter: Meter, sixteenths: Bool = false) {
        key = analysis.key
        per = meter.per
        tempo = Int(meter.tempo.rounded())
        chords = analysis.counted.map(\.chord)
        let slots = meter.per * 4, total = meter.bars * slots, count = meter.bars
        let sounding = midi.sounding
        let fine = sixteenths ? Self.fineBeats(sounding, meter) : []
        func eighth(_ time: Double) -> Int { Int((meter.position(time) * 2).rounded()) * 2 }
        func slot(_ time: Double) -> Int {
            let at = meter.position(time)
            return fine.contains(Int(at.rounded(.down))) ? Int((at * 4).rounded()) : eighth(time)
        }
        func struck(_ note: PianoNote) -> Int { min(max(slot(note.start), 0), total - 1) }

        // One voice: every new note ends the ones before it.
        func voice(_ notes: [PianoNote], keep: (Set<Int>) -> [Int]) -> [[Event]] {
            var result = [[Event]](repeating: [], count: count)
            guard total > 0 else { return result }
            var onsets: [Int: (pitches: Set<Int>, end: Int)] = [:]
            for note in notes {
                let a = struck(note)
                var entry = onsets[a] ?? ([], a + (a % 2 == 0 ? 2 : 1))
                entry.pitches.insert(note.pitch)
                entry.end = max(entry.end, eighth(note.end))
                onsets[a] = entry
            }
            func emit(_ from: Int, _ to: Int, _ pitches: [Int]) {
                let onset = from
                var a = from
                while a < to {
                    let bar = a / slots, p = a % slots, room = min(to - a, slots - p)
                    if pitches.isEmpty, p == 0, room == slots { result[bar].append(Event(slot: 0, length: slots, pitches: [])) }
                    else {
                        var q = p
                        while q < p + room {
                            let value = Self.value(at: q, most: p + room - q, slots: slots, rest: pitches.isEmpty)
                            result[bar].append(Event(slot: q, length: value, pitches: pitches, tied: !pitches.isEmpty && a + q - p + value < to, onset: onset))
                            q += value
                        }
                    }
                    a += room
                }
            }
            var cursor = 0
            let starts = onsets.keys.sorted()
            for (i, a) in starts.enumerated() {
                let next = i + 1 < starts.count ? starts[i + 1] : total
                var b = min(onsets[a]!.end, next, a + 2 * slots, total)
                // No rest for a single eighth or less before the next note.
                if next - b <= 2 { b = next }
                if a > cursor { emit(cursor, a, []) }
                emit(a, b, keep(onsets[a]!.pitches))
                cursor = b
            }
            if cursor < total { emit(cursor, total, []) }
            return result
        }

        // The same hands as on the stage.
        let hands = zip(sounding, Hands.left(midi.notes))
        let left = hands.filter(\.1).map(\.0), right = hands.filter { !$0.1 }.map(\.0)
        var played: [Strike: (start: Double, end: Double)] = [:]
        if total > 0 {
            for ((note, isLeft), key) in zip(hands, midi.notes) {
                let strike = Strike(left: isLeft, slot: struck(note), pitch: note.pitch), old = played[strike]
                played[strike] = (min(old?.start ?? key.start, key.start), max(old?.end ?? 0, key.end, key.start + 0.12))
            }
        }
        self.played = played
        var upper = voice(right) { Array($0.sorted().suffix(5)) }
        var lower = voice(left) { Array($0.sorted().prefix(5)) }
        var melody = voice(right) { [$0.max()!] }
        let fifths = analysis.key.fifths, minor = analysis.key.minor, tonic = analysis.key.tonic
        func stems(_ events: inout [Event], middle: Int) {
            func reach(_ event: Event) -> (Int, Int) {
                let steps = event.pitches.map { Self.place($0, fifths: fifths, minor: minor, tonic: tonic).step }
                return (steps.min() ?? middle, steps.max() ?? middle)
            }
            var i = 0
            while i < events.count {
                guard !events[i].pitches.isEmpty else { i += 1; continue }
                // Notes shorter than a quarter share a beam within their beat.
                var last = i
                if events[i].length < 4 {
                    while last + 1 < events.count, events[last + 1].length < 4, !events[last + 1].pitches.isEmpty,
                          events[last + 1].slot / 4 == events[i].slot / 4 { last += 1 }
                }
                let reaches = events[i...last].map(reach)
                let up = reaches.map(\.0).min()! + reaches.map(\.1).max()! < 2 * middle
                for k in i...last { events[k].up = up }
                if last > i { events[i].beam = last - i + 1 }
                i = last + 1
            }
        }
        for bar in 0..<count { stems(&upper[bar], middle: 34); stems(&lower[bar], middle: 22); stems(&melody[bar], middle: 34) }

        var all: [Bar] = []
        var shown: Chord?
        for (i, measure) in meter.measures(analysis.chords).enumerated() {
            var bar = Bar(upper: upper[i], lower: lower[i], melody: melody[i])
            for (n, part) in measure.parts.enumerated() {
                // A chord that lasts one beat before the next is passing, and stays out of the sheet.
                guard let chord = part.chord, part.beats > 1 || n == measure.parts.count - 1 || measure.parts.count == 1 else { continue }
                bar.chords.append((part.beat * 4, chord, chord != shown))
                shown = chord
            }
            all.append(bar)
        }
        bars = all

        let opening = midi.notes.prefix(40).map(\.velocity)
        let level = opening.isEmpty ? 64 : opening.reduce(0, +) / opening.count
        loud = level < 36 ? "pp" : level < 52 ? "p" : level < 68 ? "mp" : level < 84 ? "mf" : level < 100 ? "f" : "ff"
    }

    /// The beats in which eighths are too coarse: two strikes would become one, or a strike sits well between two eighths.
    static func fineBeats(_ notes: [PianoNote], _ meter: Meter) -> Set<Int> {
        var found: Set<Int> = [], before: Double?, last = -Double.infinity
        for start in notes.map(\.start).sorted() {
            // Notes of a chord that is rolled a little count as one strike.
            defer { last = start }
            if start - last < 0.045 { continue }
            let at = meter.position(start), beat = Int(at.rounded(.down))
            if abs(at * 2 - (at * 2).rounded()) / 2 > 0.19 { found.insert(beat) }
            if let before, at - before > 0.15, (at * 2).rounded() == (before * 2).rounded(), (at * 4).rounded() != (before * 4).rounded() {
                found.insert(beat); found.insert(Int(before.rounded(.down)))
            }
            before = at
        }
        return found
    }

    /// The longest note value that may start at this sixteenth of the bar. In 4/4 the third beat stays visible.
    static func value(at p: Int, most: Int, slots: Int, rest: Bool = false) -> Int {
        let common = slots == 16
        if rest {
            // Rests stand on the beats and are never dotted.
            for value in [8, 4, 2] where value <= most && p % value == 0 && (value < 8 || common) { return value }
            return 1
        }
        for value in [16, 12, 8, 6, 4, 3, 2] where value <= most {
            switch value {
            case 16, 12: if p == 0 { return value }
            case 8, 6: if p % (common ? 8 : 4) == 0 { return value }
            case 4: if p % 4 == 0 || p % (common ? 8 : 4) == 2 { return value }
            case 3: if p % 4 < 2 { return value }
            default: if p % 4 != 3 { return value }
            }
        }
        return 1
    }

    /// Where a pitch sits (0 is C0, one step per white key) and its sharp or flat.
    static func place(_ pitch: Int, fifths: Int, minor: Bool, tonic: Int) -> (step: Int, accidental: Int) {
        let pc = pitch % 12
        var parts = Spelling.parts(pc, fifths: fifths)
        // The raised seventh of a minor key is a sharp, or a natural: C♯ in D minor, not D♭.
        if minor, pc == (tonic + 11) % 12, parts.accidental == -1 { parts = (parts.letter - 1, 1) }
        return (parts.letter + 7 * (pitch / 12 - 1), parts.accidental)
    }
}

// MARK: Drawing

extension LeadSheet {
    static let page = CGSize(width: 595, height: 842)

    private static var shapes: [String: (path: CGPath, box: CGRect)] = [:]
    private static let lock = NSLock()

    /// The outline of a music symbol from the system's symbol font.
    private static func shape(_ character: String) -> (path: CGPath, box: CGRect)? {
        lock.lock(); defer { lock.unlock() }
        if let known = shapes[character] { return known }
        let font = CTFontCreateWithName("Apple Symbols" as CFString, 100, nil)
        var units = Array(character.utf16), glyphs = [CGGlyph](repeating: 0, count: units.count)
        CTFontGetGlyphsForCharacters(font, &units, &glyphs, units.count)
        guard glyphs[0] != 0, let path = CTFontCreatePathForGlyph(font, glyphs[0], nil) else { return nil }
        shapes[character] = (path, path.boundingBoxOfPath)
        return shapes[character]
    }

    func pdf(_ o: Options) -> Data {
        let data = NSMutableData()
        var media = CGRect(origin: .zero, size: Self.page)
        guard let consumer = CGDataConsumer(data: data), let c = CGContext(consumer: consumer, mediaBox: &media, nil) else { return Data() }
        draw(o, in: c)
        c.closePDF()
        return data as Data
    }

    /// A few bars in a single line, for the window instead of paper. Lengths are in points.
    struct Strip {
        var bars: Range<Int>
        var size: CGSize
        var space: CGFloat
        /// Room above and below the staves, counted in spaces between two lines.
        var above: CGFloat, below: CGFloat
        var ink: CGColor, faint: CGColor
    }

    /// Where everything went on a strip.
    struct Layout {
        struct Head { var path: CGPath, strike: Strike, hollow: Bool }
        var heads: [Head] = []
        /// Sixteenths of the piece and their places, from left to right.
        var marks: [(slot: Int, x: CGFloat)] = []
        var top: CGFloat = 0, bottom: CGFloat = 0
    }

    /// The sixteenths of a bar at which something is written, each with its distance from the bar's first note.
    /// Short notes get more room than their length alone would give them, and so do sharps and flats.
    private func columns(_ bar: Bar, _ kind: Kind) -> [(slot: Int, at: CGFloat)] {
        let staves = kind == .piano ? [bar.upper, bar.lower] : kind == .melody ? [bar.melody] : [], fifths = key.fifths, slots = per * 4
        let altered = (fifths > 0 ? [3, 0, 4, 1, 5, 2, 6] : [6, 2, 5, 1, 4, 0, 3]).prefix(abs(fifths))
        var marked: Set<Int> = []
        for events in staves {
            // What was written earlier in the bar still holds, so going back to the key needs a sign as well.
            var holds: [Int: Int] = [:]
            for event in events.sorted(by: { $0.slot < $1.slot }) {
                for at in event.pitches.map({ Self.place($0, fifths: fifths, minor: key.minor, tonic: key.tonic) })
                where at.accidental != holds[at.step] ?? (altered.contains(at.step % 7) ? fifths.signum() : 0) {
                    holds[at.step] = at.accidental
                    marked.insert(event.slot)
                }
            }
        }
        let events = staves.flatMap { $0 }
        var result: [(slot: Int, at: CGFloat)] = [(0, 0)]
        for slot in Set(events.map(\.slot) + [slots]).subtracting([0]).sorted() {
            let (before, at) = result[result.count - 1]
            result.append((slot, at + pow(CGFloat(slot - before), 0.6) + (marked.contains(slot) ? 0.8 : 0)))
        }
        return result
    }
    private func need(_ bar: Bar, _ kind: Kind, _ sp: CGFloat) -> CGFloat { kind == .chords ? 1 : (3.1 + columns(bar, kind).last!.at * 1.85) * sp }
    private func head(_ first: Int, _ sp: CGFloat) -> CGFloat { (first == 0 ? 8.6 : 5.4) * sp + CGFloat(abs(key.fifths)) * 1.05 * sp }

    static let stripEdges: (left: CGFloat, right: CGFloat) = (30, 16)

    /// The bars that fit in a strip this wide, strip after strip. Each one starts with the last bar of
    /// the one before, so that the next bar is always in sight.
    func strips(width: CGFloat, space sp: CGFloat) -> [Range<Int>] {
        var pages: [Range<Int>] = [], first = 0
        while first < bars.count {
            let free = width - Self.stripEdges.left - Self.stripEdges.right - head(first, sp)
            var end = first + 1, used = need(bars[first], .piano, sp)
            while end < bars.count, used + need(bars[end], .piano, sp) <= free { used += need(bars[end], .piano, sp); end += 1 }
            pages.append(first..<end)
            if end == bars.count { break }
            first = end - first > 2 ? end - 1 : end
        }
        return pages
    }

    /// How far the notes of the whole piece reach above and below the staves, in spaces.
    var reach: (above: CGFloat, below: CGFloat) {
        var above: CGFloat = 2.2, below: CGFloat = 1
        func step(_ pitch: Int) -> Int { Self.place(pitch, fifths: key.fifths, minor: key.minor, tonic: key.tonic).step }
        for bar in bars {
            for event in bar.upper { if let high = event.pitches.map(step).max() { above = max(above, CGFloat(high - 38) / 2 + (event.up && event.length < 16 ? 3.6 : 0.7)) } }
            for event in bar.lower { if let low = event.pitches.map(step).min() { below = max(below, CGFloat(18 - low) / 2 + (!event.up && event.length < 16 ? 3.6 : 0.7)) } }
        }
        return (above, below)
    }

    @discardableResult func draw(_ o: Options, in c: CGContext, strip: Strip? = nil) -> Layout {
        var layout = Layout()
        let piano = o.kind == .piano, single = !piano
        let sp: CGFloat = strip?.space ?? (piano ? 6 : 7.5)
        let left = strip == nil ? 50 : Self.stripEdges.left, right = strip.map { $0.size.width - Self.stripEdges.right } ?? Self.page.width - 48, slots = per * 4
        let fifths = key.fifths
        let black = strip?.ink ?? CGColor(gray: 0, alpha: 1), gray = strip?.faint ?? CGColor(gray: 0.38, alpha: 1)
        func font(_ name: String, _ size: CGFloat) -> CTFont { CTFontCreateWithName(name as CFString, size, nil) }
        let bold = "HelveticaNeue-Bold", regular = "HelveticaNeue"

        // MARK: Tools

        @discardableResult func text(_ string: String, _ f: CTFont, x: CGFloat, y: CGFloat, align: CGFloat = 0, color: CGColor? = nil) -> CGFloat {
            let attributes = [NSAttributedString.Key(kCTFontAttributeName as String): f as Any,
                              NSAttributedString.Key(kCTForegroundColorAttributeName as String): (color ?? black) as Any]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
            let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            c.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            c.textPosition = CGPoint(x: x - width * align, y: y)
            CTLineDraw(line, c)
            // Drawing text leaves its colour behind, and the notes after it would take it on.
            c.setFillColor(black)
            return width
        }
        func line(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, width: CGFloat = 0.7) {
            c.setLineWidth(width)
            c.move(to: CGPoint(x: x1, y: y1)); c.addLine(to: CGPoint(x: x2, y: y2)); c.strokePath()
        }
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { c.fill(CGRect(x: x, y: y, width: w, height: h)) }
        /// A symbol `height` tall with its top at `top`, centred on `x` or starting there.
        @discardableResult func symbol(_ character: String, x: CGFloat, top: CGFloat, height: CGFloat, centred: Bool = true) -> CGFloat {
            guard let shape = Self.shape(character) else { return 0 }
            let scale = height / shape.box.height, width = shape.box.width * scale
            var t = CGAffineTransform(translationX: (centred ? x - width / 2 : x) - shape.box.minX * scale, y: top + shape.box.maxY * scale).scaledBy(x: scale, y: -scale)
            if let moved = shape.path.copy(using: &t) { c.addPath(moved); c.fillPath() }
            return width
        }
        func oval(_ x: CGFloat, _ y: CGFloat, _ a: CGFloat, _ b: CGFloat, _ degrees: CGFloat) -> CGPath {
            var t = CGAffineTransform(translationX: x, y: y).rotated(by: degrees * .pi / 180)
            return CGPath(ellipseIn: CGRect(x: -a, y: -b, width: 2 * a, height: 2 * b), transform: &t)
        }
        func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) { c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }
        func place(_ pitch: Int) -> (step: Int, accidental: Int) { Self.place(pitch, fifths: fifths, minor: key.minor, tonic: key.tonic) }
        func accidental(_ kind: Int, x: CGFloat, y: CGFloat, size: CGFloat) {
            switch kind {
            case 1: symbol("♯", x: x, top: y - 1.4 * size, height: 2.8 * size)
            case -1: symbol("♭", x: x, top: y - 1.8 * size, height: 2.5 * size)
            default: symbol("♮", x: x, top: y - 1.45 * size, height: 2.9 * size)
            }
        }
        /// "Cmaj7" with the 7 raised, "D/F♯" as it is.
        @discardableResult func chordName(_ chord: Chord, x: CGFloat, y: CGFloat, size: CGFloat, align: CGFloat = 0, most: CGFloat = .infinity) -> CGFloat {
            var base = Spelling.name(chord.root, fifths: fifths, german: o.german), raised = chord.quality.suffix
            if raised.hasPrefix("m"), !raised.hasPrefix("maj") { base += "m"; raised.removeFirst() }
            let bass = chord.bass == chord.root ? "" : "/" + chord.bassName(in: key, german: o.german)
            let big = font(bold, size), small = font(bold, size * 0.72)
            func width(_ s: String, _ f: CTFont) -> CGFloat {
                s.isEmpty ? 0 : CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): f as Any])), nil, nil, nil))
            }
            // A long name at the end of a line stays on the page.
            let whole = width(base, big) + width(raised, small) + width(bass, big) + (raised.isEmpty ? 0 : 1)
            var at = min(x - whole * align, most - whole)
            at += text(base, big, x: at, y: y)
            if !raised.isEmpty { at += text(raised, small, x: at + 0.5, y: y - size * 0.3) + 0.5 }
            if !bass.isEmpty { at += text(bass, big, x: at, y: y) }
            return at
        }

        /// Rests are drawn here: the symbol font has none. `y` is the middle line.
        func quarterRest(_ x: CGFloat, _ y: CGFloat) {
            func p(_ a: CGFloat, _ b: CGFloat) -> CGPoint { CGPoint(x: x + a * sp, y: y + b * sp) }
            let path = CGMutablePath()
            path.move(to: p(-0.22, -1.5)); path.addLine(to: p(0.45, -0.6))
            path.addCurve(to: p(0.5, 0.72), control1: p(0, -0.2), control2: p(0, 0.2))
            path.addLine(to: p(0.38, 0.82))
            path.addCurve(to: p(0.02, 1.5), control1: p(-0.1, 0.58), control2: p(-0.45, 0.92))
            path.addLine(to: p(-0.1, 1.55))
            path.addCurve(to: p(0, 0.42), control1: p(-0.85, 1.1), control2: p(-0.6, 0.32))
            path.addLine(to: p(-0.5, -0.28))
            path.addCurve(to: p(-0.35, -1.38), control1: p(-0.1, -0.56), control2: p(-0.05, -0.9))
            path.closeSubpath(); c.addPath(path); c.fillPath()
        }
        func shortRest(_ x: CGFloat, _ y: CGFloat, hooks: Int) {
            let foot = hooks == 2 ? 2.0 * sp : 1.0 * sp, lean = 0.5 / 1.82
            line(x + 0.48 * sp, y - 0.82 * sp, x + (0.48 * sp) - (foot + 0.82 * sp) * lean, y + foot, width: 0.17 * sp)
            for hook in 0..<hooks {
                let down = CGFloat(hook) * sp, x = x - down * lean, y = y + down
                dot(x - 0.32 * sp, y - 0.55 * sp, 0.27 * sp)
                c.setLineWidth(0.15 * sp)
                c.move(to: CGPoint(x: x - 0.4 * sp, y: y - 0.36 * sp))
                c.addQuadCurve(to: CGPoint(x: x + 0.46 * sp, y: y - 0.74 * sp), control: CGPoint(x: x + 0.1 * sp, y: y - 0.1 * sp))
                c.strokePath()
            }
        }

        // MARK: Pages

        var page = 0, y: CGFloat = 0
        func footer() {
            text("Transcribed with Piano Drop", font(regular, 8), x: Self.page.width / 2, y: Self.page.height - 26, align: 0.5, color: gray)
            text("\(page)", font(regular, 8), x: right, y: Self.page.height - 26, align: 1, color: gray)
        }
        func newPage() {
            if strip == nil {
                if page > 0 { footer(); c.endPDFPage() }
                page += 1
                c.beginPDFPage(nil)
            }
            c.translateBy(x: 0, y: strip?.size.height ?? Self.page.height); c.scaleBy(x: 1, y: -1)
            c.setFillColor(black); c.setStrokeColor(black)
            y = 54
        }
        newPage()

        // MARK: Title, tempo, chords of the piece

        if strip == nil {
            text(o.title, font(bold, 24), x: Self.page.width / 2, y: 72, align: 0.5)
            if !o.author.isEmpty { text(o.author, font(regular, 11), x: right, y: 94, align: 1) }
            c.addPath(oval(left + 3.4, 106, 3.4, 2.4, -25)); c.fillPath()
            line(left + 6.3, 105.4, left + 6.3, 92.5, width: 0.9)
            text("= \(tempo)", font(bold, 11), x: left + 11, y: 108.5)
            y = 122
            if o.grips, !chords.isEmpty {
                let each = 6, shown = Array(chords.prefix(each * 2)), wide: CGFloat = 72, tall: CGFloat = 23
                let whites = (48...71).filter { [0, 2, 4, 5, 7, 9, 11].contains($0 % 12) }, keyWidth = wide / CGFloat(whites.count)
                let label = font(regular, 8)
                let second = right - text("right hand", label, x: right, y: 108, align: 1, color: gray) - 5
                dot(second, 105.2, 2)
                let firstLabel = second - 12 - text("left hand", label, x: second - 12, y: 108, align: 1, color: gray) - 5
                c.setLineWidth(0.8); c.strokeEllipse(in: CGRect(x: firstLabel - 2, y: 103.2, width: 4, height: 4))
                for (i, chord) in shown.enumerated() {
                    let row = i / each, inRow = min(shown.count - row * each, each)
                    let cell = (right - left) / CGFloat(max(inRow, 4)), x = left + CGFloat(i % each) * cell + (cell - wide) / 2, top = y + CGFloat(row) * 50 + 14
                    chordName(chord, x: x + wide / 2, y: top - 5, size: 10.5, align: 0.5)
                    c.setLineWidth(0.6); c.stroke(CGRect(x: x, y: top, width: wide, height: tall))
                    for (k, pitch) in whites.enumerated() {
                        if k > 0 { line(x + CGFloat(k) * keyWidth, top, x + CGFloat(k) * keyWidth, top + tall, width: 0.5) }
                        if k + 1 < whites.count, whites[k + 1] - pitch == 2 { box(x + CGFloat(k + 1) * keyWidth - 1.7, top, 3.4, tall * 0.6) }
                    }
                    let grip = chord.grip
                    for (n, pitch) in ([grip.left] + grip.right).enumerated() {
                        if let k = whites.firstIndex(of: pitch) {
                            let spot = CGRect(x: x + (CGFloat(k) + 0.5) * keyWidth - 1.9, y: top + tall - 6.6, width: 3.8, height: 3.8)
                            if n == 0 { c.setFillColor(gray: 1, alpha: 1); c.fillEllipse(in: spot); c.setFillColor(black); c.setLineWidth(0.9); c.strokeEllipse(in: spot) }
                            else { c.fillEllipse(in: spot) }
                        } else if let k = whites.firstIndex(of: pitch - 1) {
                            // On a black key: a white dot, with a black centre for the left hand.
                            let cx = x + CGFloat(k + 1) * keyWidth, cy = top + tall * 0.6 - 4
                            c.setFillColor(gray: 1, alpha: 1); dot(cx, cy, 1.5); c.setFillColor(black)
                            if n == 0 { dot(cx, cy, 0.6) }
                        }
                    }
                }
                y += CGFloat((shown.count - 1) / each + 1) * 50 + 4
            }
        } else { y = 7 }

        // MARK: Systems

        let between = 8.5 * sp, staff = 4 * sp
        func columns(_ bar: Bar) -> [(slot: Int, at: CGFloat)] { self.columns(bar, o.kind) }
        func need(_ bar: Bar) -> CGFloat { self.need(bar, o.kind, sp) }
        func head(_ first: Int) -> CGFloat { self.head(first, sp) }
        // As many bars in a line as fit, at most four. The last bar may squeeze in, so it does not stand alone.
        var rows: [Range<Int>] = []
        if let strip { rows = [strip.bars] }
        while strip == nil, (rows.last?.upperBound ?? 0) < bars.count {
            let first = rows.last?.upperBound ?? 0, free = right - left - head(first)
            var end = first + 1, used = need(bars[first])
            while end < bars.count, end - first < 4, o.kind == .chords || used + need(bars[end]) <= free * (end == bars.count - 1 ? 1.12 : 1) { used += need(bars[end]); end += 1 }
            rows.append(first..<end)
        }
        /// Ties that still need their far end: pitch to where they began. A negative x came from the system above.
        var open: [[Int: (x: CGFloat, y: CGFloat, up: Bool)]] = [[:], [:]]
        func tie(_ x1: CGFloat, _ x2: CGFloat, _ at: CGFloat, below: Bool) {
            guard x2 - x1 > 2 else { return }
            let lift: CGFloat = below ? 1 : -1, y0 = at + lift * 0.85 * sp, bulge = min(1.1 * sp, 0.42 * sp + (x2 - x1) * 0.035)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: x1, y: y0))
            path.addQuadCurve(to: CGPoint(x: x2, y: y0), control: CGPoint(x: (x1 + x2) / 2, y: y0 + lift * bulge * 1.5))
            path.addQuadCurve(to: CGPoint(x: x1, y: y0), control: CGPoint(x: (x1 + x2) / 2, y: y0 + lift * (bulge * 1.5 - 0.42 * sp)))
            c.addPath(path); c.fillPath()
        }

        /// Joins the stems of a beat with one beam, and a second one where there are sixteenths.
        func beam(_ stems: [(x: CGFloat, from: CGFloat, to: CGFloat, length: Int)], up: Bool) {
            let d: CGFloat = up ? 1 : -1, a = stems[0], b = stems[stems.count - 1]
            // The beam leans at most a little, and no stem gets shorter than it was.
            let lean = min(max(b.to - a.to, -sp), sp) / (b.x - a.x)
            let start = stems.map { ($0.to - ($0.x - a.x) * lean) * d }.min()! * d
            func y(_ x: CGFloat) -> CGFloat { start + (x - a.x) * lean }
            func bar(_ x1: CGFloat, _ x2: CGFloat, _ level: CGFloat) {
                let down = d * level * 0.8 * sp, thick = d * 0.5 * sp, path = CGMutablePath()
                path.move(to: CGPoint(x: x1, y: y(x1) + down)); path.addLine(to: CGPoint(x: x2, y: y(x2) + down))
                path.addLine(to: CGPoint(x: x2, y: y(x2) + down + thick)); path.addLine(to: CGPoint(x: x1, y: y(x1) + down + thick))
                path.closeSubpath(); c.addPath(path); c.fillPath()
            }
            bar(a.x - 0.45, b.x + 0.45, 0)
            for (i, stem) in stems.enumerated() {
                line(stem.x, stem.from, stem.x, y(stem.x), width: 0.9)
                guard stem.length == 1 else { continue }
                if i + 1 < stems.count, stems[i + 1].length == 1 { bar(stem.x - 0.45, stems[i + 1].x + 0.45, 1) }
                else if i == 0 { bar(stem.x - 0.45, stem.x + 1.1 * sp, 1) }
                else if stems[i - 1].length != 1 { bar(stem.x - 1.1 * sp, stem.x + 0.45, 1) }
            }
        }

        for (r, range) in rows.enumerated() {
            let first = range.lowerBound, row = Array(bars[range])
            let tops = row.flatMap { piano ? $0.upper : o.kind == .melody ? $0.melody : [] }
            let bottoms = row.flatMap { piano ? $0.lower : o.kind == .melody ? $0.melody : [] }
            // How far the notes reach above the top line and below the bottom one.
            var above = 2.2 * sp, below = single ? 2 * sp : sp
            for event in tops where !event.pitches.isEmpty {
                let high = event.pitches.map { place($0).step }.max()!
                above = max(above, CGFloat(high - 38) * sp / 2 + (event.up && event.length < 16 ? 3.6 : 0.7) * sp)
            }
            let floor = piano ? 18 : 30
            for event in bottoms where !event.pitches.isEmpty {
                let low = event.pitches.map { place($0).step }.min()!
                below = max(below, CGFloat(floor - low) * sp / 2 + (!event.up && event.length < 16 ? 3.6 : 0.7) * sp)
            }
            if single, first == 0, o.kind == .melody { below += 14 }
            if let strip { (above, below) = (strip.above * sp, strip.below * sp) }
            let names: CGFloat = 19, height = above + names + staff + (piano ? between + staff : 0) + below
            if strip == nil, y + height > Self.page.height - 44 { newPage() }
            let top = y + names + above, low = piano ? top + staff + between : top, bottom = low + staff
            y += height + (piano ? 16 : 20)

            let head = head(first), free = right - left - head
            // Bars are as wide as their notes ask for. A short last line is not stretched.
            let needs = row.map(need), most = needs.reduce(0, +)
            let across = r == rows.count - 1 && r > 0 && row.count < rows[r - 1].count ? max(free * CGFloat(row.count) / CGFloat(rows[r - 1].count), min(most, free)) : strip == nil ? free : min(free, most * 1.7)
            let widths = needs.map { across * (0.5 / CGFloat(row.count) + 0.5 * $0 / most) }
            let end = left + head + across
            for staffTop in piano ? [top, low] : [top] { for i in 0..<5 { line(left, staffTop + CGFloat(i) * sp, end, staffTop + CGFloat(i) * sp, width: 0.6) } }
            line(left, top, left, bottom, width: 0.8)
            if piano {
                let m = (top + bottom) / 2, path = CGMutablePath(), x = left
                path.move(to: CGPoint(x: x - 3, y: top))
                path.addCurve(to: CGPoint(x: x - 13, y: m), control1: CGPoint(x: x - 16, y: top + 14), control2: CGPoint(x: x - 1, y: m - 16))
                path.addCurve(to: CGPoint(x: x - 3, y: bottom), control1: CGPoint(x: x - 1, y: m + 16), control2: CGPoint(x: x - 16, y: bottom - 14))
                path.addCurve(to: CGPoint(x: x - 10, y: m), control1: CGPoint(x: x - 11, y: bottom - 16), control2: CGPoint(x: x + 2, y: m + 14))
                path.addCurve(to: CGPoint(x: x - 3, y: top), control1: CGPoint(x: x + 2, y: m - 14), control2: CGPoint(x: x - 11, y: top + 16))
                c.addPath(path); c.fillPath()
            }
            // Clef, key and, on the first line, the time.
            for (n, staffTop) in (piano ? [top, low] : [top]).enumerated() {
                let bass = n == 1
                if bass { symbol("𝄢", x: left + 0.7 * sp, top: staffTop + 0.05 * sp, height: 3.25 * sp, centred: false) }
                else { symbol("𝄞", x: left + 0.5 * sp, top: staffTop - 1.55 * sp, height: 7.3 * sp, centred: false) }
                let steps = fifths > 0 ? [38, 35, 39, 36, 33, 37, 34] : [34, 37, 33, 36, 32, 35, 31]
                for i in 0..<abs(fifths) {
                    let step = steps[i] - (bass ? 2 : 0)
                    accidental(fifths > 0 ? 1 : -1, x: left + (4.6 + CGFloat(i) * 1.05) * sp, y: staffTop + staff - CGFloat(step - 30) * sp / 2, size: sp)
                }
                if first == 0 {
                    let digits = font("TimesNewRomanPS-BoldMT", 3.05 * sp), x = left + head - 2.2 * sp
                    text("\(per)", digits, x: x, y: staffTop + 2 * sp, align: 0.5)
                    text("4", digits, x: x, y: staffTop + 4 * sp, align: 0.5)
                }
            }
            if strip != nil { (layout.top, layout.bottom) = (top, bottom) }
            if strip == nil, o.numbers, first > 0 { text("\(first + 1)", font(regular, 8), x: left, y: top - above - 5, color: gray) }

            // Ties that come over from the line above start again here.
            for v in 0..<2 { for pitch in open[v].keys { open[v][pitch]!.x = -1 } }

            var nameEnd = -CGFloat.infinity
            for (i, bar) in row.enumerated() {
                let x0 = left + head + widths[..<i].reduce(0, +), barWidth = widths[i], last = first + i == bars.count - 1
                let columns = columns(bar)
                func xOf(_ slot: Int) -> CGFloat {
                    let k = max(columns.firstIndex { $0.slot >= slot } ?? 0, 1), a = columns[k - 1], b = columns[k]
                    let at = a.at + (b.at - a.at) * CGFloat(slot - a.slot) / CGFloat(b.slot - a.slot)
                    return x0 + 2.5 * sp + at / columns.last!.at * (barWidth - 3.1 * sp)
                }
                if strip != nil {
                    text("\(first + i + 1)", font(regular, 9), x: x0 + 2, y: bottom + below + 9, color: gray)
                    for column in columns.dropLast(i == row.count - 1 ? 0 : 1) { layout.marks.append(((first + i) * slots + column.slot, xOf(column.slot))) }
                }
                if last { line(end - 4, top, end - 4, bottom, width: 0.7); box(end - 2.4, top, 2.4, bottom - top) }
                else { line(x0 + barWidth, top, x0 + barWidth, bottom, width: 0.7) }

                for (n, part) in bar.chords.enumerated() where part.new || (i == 0 && n == 0) {
                    let x = max(xOf(part.slot) - 0.7 * sp, nameEnd + 5)
                    nameEnd = chordName(part.chord, x: x, y: top - above - 5, size: piano ? 12.5 : 14, most: end)
                }
                if o.kind == .chords {
                    for beat in 0..<per { line(xOf(beat * 4) - 0.75 * sp, top + 3 * sp, xOf(beat * 4) + 0.75 * sp, top + sp, width: 0.42 * sp) }
                    continue
                }
                if first + i == 0 {
                    text(loud, font("TimesNewRomanPS-BoldItalicMT", 2.4 * sp), x: xOf(0) - sp, y: piano ? top + staff + between / 2 + 0.8 * sp : bottom + below - 2)
                }

                func voice(_ events: [Event], _ v: Int, staffTop: CGFloat, bottomStep: Int) {
                    func yOf(_ step: Int) -> CGFloat { staffTop + staff - CGFloat(step - bottomStep) * sp / 2 }
                    // The sharps and flats that hold in this bar, from the key and from earlier notes.
                    var holds: [Int: Int] = [:]
                    let altered = fifths > 0 ? [3, 0, 4, 1, 5, 2, 6] : [6, 2, 5, 1, 4, 0, 3]
                    func held(_ step: Int) -> Int { holds[step] ?? (altered.prefix(abs(fifths)).contains(step % 7) ? (fifths > 0 ? 1 : -1) : 0) }
                    var stems: [(x: CGFloat, from: CGFloat, to: CGFloat, length: Int)] = [], joined = 0

                    for event in events {
                        let x = event.length == slots && event.pitches.isEmpty ? x0 + barWidth / 2 : xOf(event.slot)
                        guard !event.pitches.isEmpty else {
                            switch event.length {
                            case slots, 16: box(x - 0.7 * sp, staffTop + sp, 1.4 * sp, 0.55 * sp)
                            case 8: box(x - 0.7 * sp, staffTop + 1.45 * sp, 1.4 * sp, 0.55 * sp)
                            case 4: quarterRest(x, staffTop + 2 * sp)
                            default: shortRest(x, staffTop + 2 * sp, hooks: event.length == 1 ? 2 : 1)
                            }
                            open[v] = [:]
                            continue
                        }
                        let notes = event.pitches.map { (pitch: $0, at: place($0)) }.sorted { $0.at.step < $1.at.step }
                        let steps = notes.map(\.at.step), up = event.up, whole = event.length >= 16, hollow = event.length >= 8
                        // In a second, one of the two heads moves to the other side of the stem.
                        var moved = [Bool](repeating: false, count: notes.count)
                        for k in up ? Array(notes.indices.dropFirst()) : Array(notes.indices.dropLast().reversed()) {
                            let neighbour = up ? k - 1 : k + 1
                            if abs(steps[k] - steps[neighbour]) == 1, !moved[neighbour] { moved[k] = true }
                        }
                        let headWidth = (whole ? 0.82 : 0.66) * sp, shift = (up ? 1 : -1) * 1.18 * sp
                        // Sharps and flats, in columns where they would touch.
                        var columns: [Int] = []
                        for k in notes.indices.reversed() {
                            let step = steps[k], kind = notes[k].at.accidental
                            guard held(step) != kind else { continue }
                            holds[step] = kind
                            var column = 0
                            while columns.count > column, columns[column] - step < 6 { column += 1 }
                            if column < columns.count { columns[column] = step } else { columns.append(step) }
                            let back = (!up && moved.contains(true) ? 1.18 * sp : 0) + (1.55 + CGFloat(column) * 1.05) * sp
                            accidental(kind, x: x - back, y: yOf(step), size: sp * 0.92)
                        }
                        for (k, step) in steps.enumerated() {
                            let hx = x + (moved[k] ? shift : 0), hy = yOf(step)
                            if whole { c.addPath(oval(hx, hy, 0.82 * sp, 0.5 * sp, 0)); c.addPath(oval(hx, hy, 0.42 * sp, 0.33 * sp, 60)); c.fillPath(using: .evenOdd) }
                            else if hollow { c.addPath(oval(hx, hy, 0.66 * sp, 0.46 * sp, -25)); c.addPath(oval(hx, hy, 0.55 * sp, 0.24 * sp, -32)); c.fillPath(using: .evenOdd) }
                            else { c.addPath(oval(hx, hy, 0.66 * sp, 0.46 * sp, -25)); c.fillPath() }
                            if strip != nil {
                                let path = whole ? oval(hx, hy, 0.82 * sp, 0.5 * sp, 0) : oval(hx, hy, 0.66 * sp, 0.46 * sp, -25)
                                layout.heads.append(.init(path: path, strike: Strike(left: v == 1, slot: event.onset, pitch: notes[k].pitch), hollow: hollow))
                            }
                            if event.length % 3 == 0 {
                                dot(x + (moved.contains(true) && up ? shift : 0) + headWidth + 0.65 * sp, hy - ((step - bottomStep) % 2 == 0 ? sp / 2 : 0), 0.2 * sp)
                            }
                            if let from = open[v][notes[k].pitch] {
                                tie(from.x < 0 ? left + head - 0.4 * sp : from.x + headWidth + 0.25 * sp, hx - headWidth - 0.25 * sp, hy, below: up)
                            }
                        }
                        let reach = (moved.contains(true) ? 1.9 : 1.15) * sp
                        var ledger = bottomStep - 2
                        while ledger >= steps[0] { line(x - reach + (up ? 0 : shift * (moved.contains(true) ? 0.6 : 0)), yOf(ledger), x + reach + (up && moved.contains(true) ? 0.6 * shift : 0), yOf(ledger), width: 0.7); ledger -= 2 }
                        ledger = bottomStep + 10
                        while ledger <= steps[steps.count - 1] { line(x - reach, yOf(ledger), x + reach + (up && moved.contains(true) ? 0.6 * shift : 0), yOf(ledger), width: 0.7); ledger += 2 }

                        if !whole {
                            let sx = x + (up ? 1 : -1) * 0.6 * sp
                            let from = yOf(up ? steps[0] : steps[steps.count - 1])
                            var to = up ? yOf(steps[steps.count - 1]) - 3.4 * sp : yOf(steps[0]) + 3.4 * sp
                            // A stem always reaches the middle line.
                            to = up ? min(to, staffTop + 2 * sp) : max(to, staffTop + 2 * sp)
                            if event.beam > 0 { joined = event.beam; stems = [] }
                            if joined > 0 {
                                stems.append((sx, from, to, event.length))
                                if stems.count == joined { beam(stems, up: up); joined = 0 }
                            } else {
                                line(sx, from, sx, to, width: 0.9)
                                for hook in 0..<(event.length == 1 ? 2 : event.length < 4 ? 1 : 0) {
                                    let d: CGFloat = up ? 1 : -1, to = to + d * CGFloat(hook) * 0.85 * sp, path = CGMutablePath()
                                    path.move(to: CGPoint(x: sx, y: to))
                                    path.addCurve(to: CGPoint(x: sx + 1.15 * sp, y: to + d * 2.9 * sp), control1: CGPoint(x: sx + 0.2 * sp, y: to + d * 1.3 * sp), control2: CGPoint(x: sx + 1.9 * sp, y: to + d * 1.5 * sp))
                                    path.addCurve(to: CGPoint(x: sx, y: to + d * 0.95 * sp), control1: CGPoint(x: sx + 1.55 * sp, y: to + d * 1.9 * sp), control2: CGPoint(x: sx + 0.4 * sp, y: to + d * 1.6 * sp))
                                    path.closeSubpath(); c.addPath(path); c.fillPath()
                                }
                            }
                        }
                        open[v] = [:]
                        if event.tied { for (k, note) in notes.enumerated() { open[v][note.pitch] = (x + (moved[k] ? shift : 0), yOf(steps[k]), up) } }
                    }
                }
                if piano {
                    voice(bar.upper, 0, staffTop: top, bottomStep: 30)
                    voice(bar.lower, 1, staffTop: low, bottomStep: 18)
                } else { voice(bar.melody, 0, staffTop: top, bottomStep: 30) }
            }
            // Ties that go on in the next line run out to the end of this one.
            for v in 0..<2 { for (_, from) in open[v] where from.x > 0 { tie(from.x + 0.9 * sp, end - 1, from.y, below: from.up) } }
        }
        if strip == nil {
            footer()
            c.endPDFPage()
        }
        return layout
    }
}
