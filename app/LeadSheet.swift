import AppKit

/// A piece written down: notes rounded to eighths, split between two hands, with the chords above.
/// A sheet to read and play from, not an exact record of the playing.
struct LeadSheet {
    enum Kind: String, CaseIterable { case piano, melody, chords }

    struct Options: Equatable {
        var kind = Kind.piano
        var title = ""
        var author = ""
        var grips = true
        var numbers = true
        var german = false
    }

    /// Notes struck together, or a rest. `slot` and `length` count eighths within the bar.
    struct Event {
        var slot: Int
        var length: Int
        var pitches: [Int]
        /// Tied to the next event.
        var tied = false
        var up = true
        /// 1 starts a pair of beamed eighths, 2 ends it.
        var beam = 0
    }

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

    init(midi: MidiFile, analysis: Analysis, meter: Meter) {
        key = analysis.key
        per = meter.per
        tempo = Int(meter.tempo.rounded())
        chords = analysis.counted.map(\.chord)
        let slots = meter.per * 2, total = meter.bars * slots, count = meter.bars
        let sounding = midi.sounding
        func slot(_ time: Double) -> Int { Int((meter.position(time) * 2).rounded()) }

        // One voice: every new note ends the ones before it.
        func voice(_ notes: [PianoNote], keep: (Set<Int>) -> [Int]) -> [[Event]] {
            var result = [[Event]](repeating: [], count: count)
            guard total > 0 else { return result }
            var onsets: [Int: (pitches: Set<Int>, end: Int)] = [:]
            for note in notes {
                let a = min(max(slot(note.start), 0), total - 1)
                var entry = onsets[a] ?? ([], a + 1)
                entry.pitches.insert(note.pitch)
                entry.end = max(entry.end, slot(note.end))
                onsets[a] = entry
            }
            func emit(_ from: Int, _ to: Int, _ pitches: [Int]) {
                var a = from
                while a < to {
                    let bar = a / slots, p = a % slots, room = min(to - a, slots - p)
                    if pitches.isEmpty, p == 0, room == slots { result[bar].append(Event(slot: 0, length: slots, pitches: [])) }
                    else {
                        var q = p
                        while q < p + room {
                            let value = Self.value(at: q, most: p + room - q, slots: slots)
                            result[bar].append(Event(slot: q, length: value, pitches: pitches, tied: !pitches.isEmpty && a + q - p + value < to))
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
                // No rest for a single eighth before the next note.
                if next - b == 1 { b = next }
                if a > cursor { emit(cursor, a, []) }
                emit(a, b, keep(onsets[a]!.pitches))
                cursor = b
            }
            if cursor < total { emit(cursor, total, []) }
            return result
        }

        // Middle C and above is the right hand. Simple, and wrong where the hands cross.
        let right = sounding.filter { $0.pitch >= 60 }, left = sounding.filter { $0.pitch < 60 }
        var upper = voice(right) { Array($0.sorted().suffix(5)) }
        var lower = voice(left) { Array($0.sorted().prefix(4)) }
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
                var (low, high) = reach(events[i])
                let pair = events[i].length == 1 && events[i].slot % 2 == 0 && i + 1 < events.count
                    && events[i + 1].length == 1 && events[i + 1].slot == events[i].slot + 1 && !events[i + 1].pitches.isEmpty
                if pair {
                    let other = reach(events[i + 1])
                    low = min(low, other.0); high = max(high, other.1)
                    events[i].beam = 1; events[i + 1].beam = 2
                }
                let up = low + high < 2 * middle
                events[i].up = up
                if pair { events[i + 1].up = up; i += 1 }
                i += 1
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
                bar.chords.append((part.beat * 2, chord, chord != shown))
                shown = chord
            }
            all.append(bar)
        }
        bars = all

        let opening = midi.notes.prefix(40).map(\.velocity)
        let level = opening.isEmpty ? 64 : opening.reduce(0, +) / opening.count
        loud = level < 36 ? "pp" : level < 52 ? "p" : level < 68 ? "mp" : level < 84 ? "mf" : level < 100 ? "f" : "ff"
    }

    /// The longest note value that may start at this eighth of the bar.
    static func value(at p: Int, most: Int, slots: Int) -> Int {
        let half = slots == 8 ? 4 : 2
        for value in [8, 6, 4, 3, 2] where value <= most {
            switch value {
            case 8: if slots == 8, p == 0 { return value }
            case 6: if p == 0 { return value }
            case 4, 3: if p % half == 0 { return value }
            default: if p % 2 == 0 || (slots == 8 ? p % 4 == 1 : p + 2 <= slots) { return value }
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

    private func draw(_ o: Options, in c: CGContext) {
        let piano = o.kind == .piano, single = !piano
        let sp: CGFloat = piano ? 6 : 7.5
        let left: CGFloat = 50, right = Self.page.width - 48, slots = per * 2
        let fifths = key.fifths
        let black = CGColor(gray: 0, alpha: 1), gray = CGColor(gray: 0.38, alpha: 1)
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
        func eighthRest(_ x: CGFloat, _ y: CGFloat) {
            dot(x - 0.32 * sp, y - 0.55 * sp, 0.27 * sp)
            line(x + 0.48 * sp, y - 0.82 * sp, x - 0.02 * sp, y + 1.0 * sp, width: 0.17 * sp)
            c.setLineWidth(0.15 * sp)
            c.move(to: CGPoint(x: x - 0.4 * sp, y: y - 0.36 * sp))
            c.addQuadCurve(to: CGPoint(x: x + 0.46 * sp, y: y - 0.74 * sp), control: CGPoint(x: x + 0.1 * sp, y: y - 0.1 * sp))
            c.strokePath()
        }

        // MARK: Pages

        var page = 0, y: CGFloat = 0
        func footer() {
            text("Transcribed with Piano Drop", font(regular, 8), x: Self.page.width / 2, y: Self.page.height - 26, align: 0.5, color: gray)
            text("\(page)", font(regular, 8), x: right, y: Self.page.height - 26, align: 1, color: gray)
        }
        func newPage() {
            if page > 0 { footer(); c.endPDFPage() }
            page += 1
            c.beginPDFPage(nil)
            c.translateBy(x: 0, y: Self.page.height); c.scaleBy(x: 1, y: -1)
            c.setFillColor(black); c.setStrokeColor(black)
            y = 54
        }
        newPage()

        // MARK: Title, tempo, chords of the piece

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

        // MARK: Systems

        let between = 8.5 * sp, staff = 4 * sp
        // Busy pieces get three bars in a line.
        let busy = bars.map { max($0.upper.filter { !$0.pitches.isEmpty }.count, $0.lower.filter { !$0.pitches.isEmpty }.count) }.sorted()
        let inRow = o.kind != .chords && !busy.isEmpty && busy[busy.count * 3 / 4] > 5 ? 3 : 4
        /// Ties that still need their far end: pitch to where they began. A negative x came from the system above.
        var open: [[Int: (x: CGFloat, y: CGFloat, up: Bool)]] = [[:], [:]]
        func tie(_ x1: CGFloat, _ x2: CGFloat, _ at: CGFloat, below: Bool) {
            guard x2 - x1 > 3 else { return }
            let lift: CGFloat = below ? 1 : -1, y0 = at + lift * 0.85 * sp, bulge = min(1.1 * sp, 0.42 * sp + (x2 - x1) * 0.035)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: x1, y: y0))
            path.addQuadCurve(to: CGPoint(x: x2, y: y0), control: CGPoint(x: (x1 + x2) / 2, y: y0 + lift * bulge * 1.5))
            path.addQuadCurve(to: CGPoint(x: x1, y: y0), control: CGPoint(x: (x1 + x2) / 2, y: y0 + lift * (bulge * 1.5 - 0.42 * sp)))
            c.addPath(path); c.fillPath()
        }

        for first in stride(from: 0, to: bars.count, by: inRow) {
            let row = Array(bars[first..<min(first + inRow, bars.count)])
            let tops = row.flatMap { piano ? $0.upper : o.kind == .melody ? $0.melody : [] }
            let bottoms = row.flatMap { piano ? $0.lower : o.kind == .melody ? $0.melody : [] }
            // How far the notes reach above the top line and below the bottom one.
            var above = 2.2 * sp, below = single ? 2 * sp : sp
            for event in tops where !event.pitches.isEmpty {
                let high = event.pitches.map { place($0).step }.max()!
                above = max(above, CGFloat(high - 38) * sp / 2 + (event.up && event.length < 8 ? 3.6 : 0.7) * sp)
            }
            let floor = piano ? 18 : 30
            for event in bottoms where !event.pitches.isEmpty {
                let low = event.pitches.map { place($0).step }.min()!
                below = max(below, CGFloat(floor - low) * sp / 2 + (!event.up && event.length < 8 ? 3.6 : 0.7) * sp)
            }
            if single, first == 0, o.kind == .melody { below += 14 }
            let names: CGFloat = 19, height = above + names + staff + (piano ? between + staff : 0) + below
            if y + height > Self.page.height - 44 { newPage() }
            let top = y + names + above, low = piano ? top + staff + between : top, bottom = low + staff
            y += height + (piano ? 16 : 20)

            let head = (first == 0 ? 8.6 : 5.4) * sp + CGFloat(abs(fifths)) * 1.05 * sp
            let barWidth = (right - left - head) / CGFloat(inRow), end = left + head + CGFloat(row.count) * barWidth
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
            if o.numbers, first > 0 { text("\(first + 1)", font(regular, 8), x: left, y: top - above - 5, color: gray) }

            // Ties that come over from the line above start again here.
            for v in 0..<2 { for pitch in open[v].keys { open[v][pitch]!.x = -1 } }

            var nameEnd = -CGFloat.infinity
            for (i, bar) in row.enumerated() {
                let x0 = left + head + CGFloat(i) * barWidth, last = first + i == bars.count - 1
                func xOf(_ slot: Int) -> CGFloat { x0 + 2.5 * sp + CGFloat(slot) / CGFloat(slots) * (barWidth - 3.1 * sp) }
                if last { line(end - 4, top, end - 4, bottom, width: 0.7); box(end - 2.4, top, 2.4, bottom - top) }
                else { line(x0 + barWidth, top, x0 + barWidth, bottom, width: 0.7) }

                for (n, part) in bar.chords.enumerated() where part.new || (i == 0 && n == 0) {
                    let x = max(xOf(part.slot) - 0.7 * sp, nameEnd + 5)
                    nameEnd = chordName(part.chord, x: x, y: top - above - 5, size: piano ? 12.5 : 14, most: end)
                }
                if o.kind == .chords {
                    for beat in 0..<per { line(xOf(beat * 2) - 0.75 * sp, top + 3 * sp, xOf(beat * 2) + 0.75 * sp, top + sp, width: 0.42 * sp) }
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
                    var beamFrom: (x: CGFloat, y: CGFloat)?

                    for event in events {
                        let x = event.length == slots && event.pitches.isEmpty ? x0 + barWidth / 2 : xOf(event.slot)
                        guard !event.pitches.isEmpty else {
                            switch event.length {
                            case slots, 8: box(x - 0.7 * sp, staffTop + sp, 1.4 * sp, 0.55 * sp)
                            case 6, 4: box(x - 0.7 * sp, staffTop + 1.45 * sp, 1.4 * sp, 0.55 * sp)
                            case 3, 2: quarterRest(x, staffTop + 2 * sp)
                            default: eighthRest(x, staffTop + 2 * sp)
                            }
                            if event.length == 6 || event.length == 3, event.length != slots { dot(x + 1.3 * sp, staffTop + 1.5 * sp, 0.2 * sp) }
                            open[v] = [:]
                            continue
                        }
                        let notes = event.pitches.map { (pitch: $0, at: place($0)) }.sorted { $0.at.step < $1.at.step }
                        let steps = notes.map(\.at.step), up = event.up, whole = event.length >= 8, hollow = event.length >= 4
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
                            if event.length == 6 || event.length == 3 {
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
                            if event.beam == 2, let start = beamFrom {
                                // Both stems end on one line that leans at most a little.
                                let a = up ? min(start.y, to + sp) : max(start.y, to - sp), b = up ? min(to, start.y + sp) : max(to, start.y - sp)
                                let thick = (up ? 1 : -1) * 0.5 * sp, path = CGMutablePath()
                                path.move(to: CGPoint(x: start.x - 0.45, y: a)); path.addLine(to: CGPoint(x: sx + 0.45, y: b))
                                path.addLine(to: CGPoint(x: sx + 0.45, y: b + thick)); path.addLine(to: CGPoint(x: start.x - 0.45, y: a + thick))
                                path.closeSubpath(); c.addPath(path); c.fillPath()
                                line(start.x, start.y, start.x, a, width: 0.9)
                                line(sx, from, sx, b, width: 0.9)
                                beamFrom = nil
                            } else {
                                line(sx, from, sx, to, width: 0.9)
                                if event.beam == 1 { beamFrom = (sx, to) }
                                else if event.length == 1 {
                                    let d: CGFloat = up ? 1 : -1, path = CGMutablePath()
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
        footer()
        c.endPDFPage()
    }
}
