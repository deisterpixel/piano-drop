import SwiftUI

/// The open piece as notes on staves, cut into strips as wide as the window.
@MainActor final class Score {
    let sheet: LeadSheet
    let meter: Meter
    /// The distance between two lines of a staff, and the height of a strip.
    let space: CGFloat, height: CGFloat
    private let above: CGFloat, below: CGFloat
    private let notes: [PianoNote]
    private var pages: (width: CGFloat, bars: [Range<Int>]) = (0, [])
    private var drawn: (page: Int, width: CGFloat, scale: CGFloat, german: Bool, image: CGImage, layout: LeadSheet.Layout)?
    private static var last: Score?

    /// The names of the chords above the staves, and the numbers of the bars below.
    private static let names: CGFloat = 26, numbers: CGFloat = 16

    static func of(_ open: OpenPiece) -> Score {
        if let last, last.meter == open.meter, last.sheet.key == open.analysis.key, last.notes == open.midi.notes { return last }
        let score = Score(open)
        last = score
        return score
    }

    private init(_ open: OpenPiece) {
        // Sixteenths where they are played: this is for reading along, not for a tidy page.
        sheet = LeadSheet(midi: open.midi, analysis: open.analysis, meter: open.meter, sixteenths: true)
        meter = open.meter
        notes = open.midi.notes
        let reach = sheet.reach, lines = 16.5
        above = min(reach.above, 11); below = min(reach.below, 9)
        // Pieces that reach far up and down get slightly smaller notes rather than half of the window.
        space = min(max((190 - Self.names - Self.numbers) / (above + lines + below), 4.3), 5.6)
        height = (Self.names + Self.numbers + (above + lines + below) * space).rounded(.up)
    }

    func bars(width: CGFloat) -> [Range<Int>] {
        if pages.width != width { pages = (width, sheet.strips(width: width, space: space)) }
        return pages.bars
    }

    func page(at time: Double, width: CGFloat) -> Int {
        let bar = meter.bar(at: time)
        return bars(width: width).lastIndex { $0.lowerBound <= bar } ?? 0
    }

    /// One strip, black on white like paper. The width is the one before enlarging.
    func picture(_ page: Int, width: CGFloat, scale: CGFloat, german: Bool) -> (CGImage, LeadSheet.Layout)? {
        if let drawn, drawn.page == page, drawn.width == width, drawn.scale == scale, drawn.german == german { return (drawn.image, drawn.layout) }
        let bars = bars(width: width), pixels = 2 * scale
        guard bars.indices.contains(page), width > 100,
              let c = CGContext(data: nil, width: Int(width * pixels), height: Int(height * pixels), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.scaleBy(x: pixels, y: pixels)
        var options = LeadSheet.Options()
        options.german = german
        let strip = LeadSheet.Strip(bars: bars[page], size: CGSize(width: width, height: height), space: space, above: above, below: below,
                                    ink: CGColor(gray: 0, alpha: 1), faint: CGColor(gray: 0.38, alpha: 1))
        let layout = sheet.draw(options, in: c, strip: strip)
        guard let image = c.makeImage() else { return nil }
        drawn = (page, width, scale, german, image, layout)
        return (image, layout)
    }
}

extension LeadSheet.Layout {
    /// The place of a sixteenth of the piece, also between two notes.
    func x(_ slot: Double) -> CGFloat? {
        guard let first = marks.first, let last = marks.last, slot >= Double(first.slot), slot <= Double(last.slot) else { return nil }
        guard let next = marks.firstIndex(where: { Double($0.slot) > slot }) else { return last.x }
        let a = marks[next - 1], b = marks[next]
        return a.x + (b.x - a.x) * CGFloat((slot - Double(a.slot)) / Double(b.slot - a.slot))
    }

    func slot(_ x: CGFloat) -> Double {
        guard let next = marks.firstIndex(where: { $0.x > x }) else { return Double(marks.last?.slot ?? 0) }
        guard next > 0 else { return Double(marks[0].slot) }
        let a = marks[next - 1], b = marks[next]
        return Double(a.slot) + Double(b.slot - a.slot) * Double((x - a.x) / (b.x - a.x))
    }
}

extension Meter {
    /// The time at a number of beats after the start of bar 1.
    func time(_ position: Double) -> Double {
        let at = min(max(position, 0), Double(beats.count - 1)), low = min(Int(at), beats.count - 2)
        return beats[low] + (beats[low + 1] - beats[low]) * (at - Double(low))
    }
}

/// The notes on staves above the stage. What sounds lights up, and a line shows the place.
struct ScoreStrip: View {
    let open: OpenPiece
    /// The height that the window needs for everything else.
    let rest: Double
    @ObservedObject var player = Player.shared
    @AppStorage(Prefs.german) private var german = false
    @AppStorage(Prefs.handColors) private var byHand = false
    /// The bar at which a part to repeat was begun with the mouse.
    @State private var anchor: Int?
    @AppStorage(Prefs.scoreSize) private var wanted = 1.0
    @State private var start: Double?

    static let sizes = 0.8...2.5

    /// The largest size that leaves room for the rest on this screen.
    static func most(_ open: OpenPiece, rest: Double) -> Double {
        let screen = (NSScreen.main?.visibleFrame.height ?? 900) - 10
        return min(max((screen - rest) / Score.of(open).height, 1), sizes.upperBound)
    }
    static func height(_ open: OpenPiece, rest: Double) -> Double {
        let wanted = UserDefaults.standard.double(forKey: Prefs.scoreSize)
        return (Score.of(open).height * min(max(wanted, sizes.lowerBound), most(open, rest: rest))).rounded()
    }

    // Colours that are easy to see on white paper.
    private static let playing = Color(hex: 0xD6336C), left = Color(hex: 0x6741D9), right = Color(hex: 0xD9730D), part = Color(hex: 0x12897B)

    var body: some View {
        let score = Score.of(open), size = min(max(wanted, Self.sizes.lowerBound), Self.most(open, rest: rest))
        GeometryReader { geo in
            let width = (geo.size.width / size).rounded(.down)
            TimelineView(.animation(minimumInterval: 1 / 60, paused: !player.playing)) { _ in
                let now = player.position
                Canvas { context, _ in draw(context, width, size, score, now) }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    let page = score.page(at: player.position, width: width)
                    guard let layout = score.picture(page, width: width, scale: size, german: german)?.1 else { return }
                    let slots = open.meter.per * 4, last = max(open.meter.bars - 1, 0)
                    func bar(_ x: CGFloat) -> Int { min(Int(layout.slot(x)) / slots, last) }
                    if player.practising, abs(drag.translation.width) > 8 {
                        let from = anchor ?? bar(drag.startLocation.x / size), to = bar(drag.location.x / size)
                        anchor = from
                        // Turning the page under the mouse would be confusing, so the place stays until the end.
                        pending = min(from, to)...max(from, to)
                    } else if anchor == nil, drag.translation == .zero {
                        player.seek(open.meter.time(layout.slot(drag.location.x / size) / 4))
                    }
                }
                .onEnded { _ in
                    if let pending { player.repeatBars(pending, of: open.meter) }
                    anchor = nil; pending = nil
                })
        }
        .frame(height: (score.height * size).rounded())
        .background(.white)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Palette.line))
        .help(player.practising ? "Click to play from there. Drag across bars to repeat them." : "Click to play from there")
        .accessibilityElement()
        .accessibilityLabel("Notes of this piece, \(open.meter.bars) bars")
        .overlay(alignment: .bottom) { edge(size) }
        .zIndex(1)
    }

    /// The handle below the notes, to make them larger or smaller.
    private func edge(_ size: Double) -> some View {
        Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .black)).foregroundStyle(Palette.background)
            .frame(width: 52, height: 12).background(Capsule().fill(start == nil ? Palette.accent : Palette.text))
            .frame(maxWidth: .infinity).frame(height: 12).contentShape(Rectangle())
            .pointer(.resizeUpDown).offset(y: 12)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    let from = start ?? size
                    start = from
                    resize(from + drag.translation.height / Score.of(open).height)
                }
                .onEnded { _ in start = nil })
            .simultaneousGesture(TapGesture(count: 2).onEnded { resize(1) })
            .help("Drag to make the notes larger or smaller. Double-click for the usual size.")
            .accessibilityElement().accessibilityLabel("Size of the notes").accessibilityValue("\(Int((size * 100).rounded())) percent")
            .accessibilityAdjustableAction { resize(size + ($0 == .increment ? 0.1 : -0.1)) }
    }

    private func resize(_ to: Double) {
        guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) else { return }
        // The notes take their room from the stage first. Then the window grows, as far as the screen goes.
        let size = (min(max(to, Self.sizes.lowerBound), Self.most(open, rest: rest)) * 100).rounded() / 100
        guard size != wanted else { return }
        wanted = size
        let lacking = rest + Score.of(open).height * size - window.frame.height
        if lacking > 0 { resizeWindow(height: lacking, animate: false) }
    }

    @State private var pending: ClosedRange<Int>?

    private func draw(_ canvas: GraphicsContext, _ width: CGFloat, _ size: CGFloat, _ score: Score, _ now: Double) {
        var context = canvas
        context.scaleBy(x: size, y: size)
        let page = score.page(at: now, width: width)
        guard let (image, layout) = score.picture(page, width: width, scale: size, german: german) else { return }
        let slots = Double(open.meter.per * 4), top = layout.top - 10, tall = layout.bottom - layout.top + 20

        // The part that repeats.
        let part = pending.map { Double($0.lowerBound) * slots...Double($0.upperBound + 1) * slots }
            ?? player.loop.map { open.meter.position($0.lowerBound) * 4...open.meter.position($0.upperBound) * 4 }
        if let part, let first = layout.marks.first, let last = layout.marks.last, part.upperBound > Double(first.slot), part.lowerBound < Double(last.slot) {
            let a = layout.x(max(part.lowerBound, Double(first.slot)))! - 9, b = layout.x(min(part.upperBound, Double(last.slot)))! - (part.upperBound < Double(last.slot) ? 9 : 0)
            context.fill(Path(roundedRect: CGRect(x: a, y: top, width: max(b - a, 4), height: tall), cornerRadius: 6), with: .color(Self.part.opacity(0.16)))
            if part.lowerBound >= Double(first.slot) { context.fill(Path(CGRect(x: a, y: top, width: 2, height: tall)), with: .color(Self.part)) }
            if part.upperBound <= Double(last.slot) { context.fill(Path(CGRect(x: b - 2, y: top, width: 2, height: tall)), with: .color(Self.part)) }
        }
        if let x = layout.x(open.meter.position(now) * 4) {
            context.fill(Path(roundedRect: CGRect(x: x - 7, y: top, width: 14, height: tall), cornerRadius: 7), with: .color(Self.playing.opacity(0.16)))
        }
        context.draw(Image(decorative: image, scale: 2), in: CGRect(x: 0, y: 0, width: width, height: score.height))
        for head in layout.heads {
            guard let played = score.sheet.played[head.strike], played.start <= now, now < played.end else { continue }
            let color = byHand ? (head.strike.left ? Self.left : Self.right) : Self.playing, path = Path(head.path)
            context.fill(Path(ellipseIn: path.boundingRect.insetBy(dx: -3.5, dy: -3.5)), with: .color(color.opacity(0.25)))
            if head.hollow { context.stroke(path, with: .color(color), lineWidth: 2) } else { context.fill(path, with: .color(color)); context.stroke(path, with: .color(color), lineWidth: 1) }
        }
    }
}
