import SwiftUI

/// The whole recording with a handle at each end. What is outside of them goes when it is saved.
struct TrimStage: View {
    let open: OpenPiece
    @Binding var range: ClosedRange<Double>
    @ObservedObject var player = Player.shared
    @ObservedObject var library = Library.shared

    /// How much closer than the whole recording the view is, and the second at its left.
    @State private var zoom = 1.0
    @State private var left = 0.0
    @State private var pinched: Double?
    /// The end that was moved last. The zoom buttons go there.
    @State private var atEnd = false
    /// What Find Silence found.
    @State private var found: String?

    static let waveHeight = 84.0, zoomHeight = 30.0, height = waveHeight + zoomHeight + 48
    /// The space at both sides for the handles.
    private static let edge = 16.0
    static let shortest = 1.0

    private var whole: Double { max(open.piece.duration, 0.1) }
    /// The notes that would be lost.
    private var lost: Int { open.midi.notes.count { $0.start < range.lowerBound - 0.0005 || $0.start >= range.upperBound } }
    /// The seconds in view, two at least.
    private var span: Double { whole / zoom }
    private var closest: Double { max(whole / 2, 1) }
    private var changed: Bool { range.lowerBound > 0.001 || range.upperBound < whole - 0.001 }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let scale = (geo.size.width - 2 * Self.edge) / span
                ZStack(alignment: .topLeading) {
                    TimelineView(.animation(minimumInterval: 1 / 30, paused: !player.playing)) { _ in
                        let now = player.position
                        Canvas { draw($0, $1, scale, now) }
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { player.seek(left + ($0.location.x - Self.edge) / scale) })
                    if inView(range.lowerBound) { handle("Start", range.lowerBound, scale) { move(start: $0) } }
                    if inView(range.upperBound) { handle("End", range.upperBound, scale) { move(end: $0) } }
                }
                .clipped()
                .simultaneousGesture(MagnifyGesture().onChanged { pinch in
                    let from = pinched ?? zoom
                    pinched = from
                    zoom(to: from * pinch.magnification, around: left + (pinch.startLocation.x - Self.edge) / scale)
                }.onEnded { _ in pinched = nil })
                .onScroll { show(left - $0 * span / (geo.size.width - 2 * Self.edge)) }
                .coordinateSpace(.named("trim"))
            }
            .frame(height: Self.waveHeight)
            zoomBar.padding(.horizontal, Self.edge).frame(height: Self.zoomHeight)
            controls.padding(.horizontal, 12).frame(height: 48)
        }
        .background(Color(hex: 0x1F1729))
        .task(id: player.playing) {
            // Turns the page while it plays.
            while player.playing, !Task.isCancelled {
                if !inView(player.position) { show(player.position) }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private func inView(_ time: Double) -> Bool { time > left - 0.001 && time < left + span + 0.001 }

    private func show(_ from: Double) { left = min(max(from, 0), whole - span) }

    /// Keeps the given moment where it is in the view.
    private func zoom(to new: Double, around time: Double) {
        let place = (time - left) / span
        zoom = min(max(new, 1), closest)
        show(time - min(max(place, 0), 1) * span)
    }

    /// Brings the end that was moved last into the middle, and closer.
    private func zoom(by factor: Double) {
        zoom = min(max(zoom * factor, 1), closest)
        show((atEnd ? range.upperBound : range.lowerBound) - span / 2)
    }

    /// Which part of the recording is in view, to drag along, and how close it is.
    private var zoomBar: some View {
        HStack(spacing: 8) {
            GeometryReader { geo in
                let width = max(geo.size.width / zoom, 24), way = geo.size.width - width
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.divider.opacity(0.5))
                    Capsule().fill(zoom > 1 ? Palette.muted : Palette.divider).frame(width: width)
                        .offset(x: whole > span ? left / (whole - span) * way : 0)
                }
                .frame(height: 6).frame(maxHeight: .infinity).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { if way > 0 { show(($0.location.x - width / 2) / way * (whole - span)) } })
            }
            .accessibilityElement().accessibilityLabel("Part in view").accessibilityValue("\(exact(left)) to \(exact(left + span))")
            .accessibilityAdjustableAction { show(left + ($0 == .increment ? span : -span) / 2) }
            StepButton(image: "minus.magnifyingglass", help: "Zoom out", size: 24) { zoom(by: 0.5) }.disabled(zoom <= 1).opacity(zoom > 1 ? 1 : 0.4)
            StepButton(image: "plus.magnifyingglass", help: "Zoom in on the handle you moved last. You can also pinch on the trackpad.", size: 24) { zoom(by: 2) }
                .disabled(zoom >= closest).opacity(zoom < closest ? 1 : 0.4)
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            time("Start", range.lowerBound) { move(start: range.lowerBound + $0) }
            time("End", range.upperBound) { move(end: range.upperBound + $0) }
            Group {
                if let found { Text(lost > 0 ? "\(found). \(noteCount(lost)) will be cut" : found).foregroundStyle(Palette.teal) }
                else if lost > 0 { Text("\(noteCount(lost)) will be cut").foregroundStyle(Palette.peach) }
                else { Text("Keeps \(exact(range.upperBound - range.lowerBound))").foregroundStyle(Palette.muted) }
            }
            .font(.system(size: 12, weight: .semibold)).padding(.leading, 4)
            Spacer(minLength: 0)
            Button(action: findSilence) { Label("Find Silence", systemImage: "wand.and.stars") }.buttonStyle(PillButton(filled: false)).fixedSize()
                .help("Puts the handles just before the first note and after the last sound")
            Button("Cancel") { library.trimming = nil }.buttonStyle(PillButton(filled: false)).fixedSize().keyboardShortcut(.cancelAction)
            Button(library.saving ? "Saving…" : "Save") { library.trim(to: range) }.buttonStyle(PillButton()).fixedSize()
                .disabled(!changed || library.saving).opacity(changed && !library.saving ? 1 : 0.45)
                .help(open.piece.live ? "Cuts the recording and the MIDI file. The old files go to the Trash." : "Cuts the piece. Your audio file stays as it is.")
        }
        .lineLimit(1)
    }

    private func findSilence() {
        let music = Self.music(open), start = music.lowerBound, end = whole - music.upperBound
        range = music
        atEnd = start < 0.1 && end >= 0.1
        func seconds(_ time: Double) -> String { String(format: "%.1f s", time) }
        found = switch (start >= 0.1, end >= 0.1) {
        case (true, true): "Silence: \(seconds(start)) at the start, \(seconds(end)) at the end"
        case (true, false): "Silence: \(seconds(start)) at the start"
        case (false, true): "Silence: \(seconds(end)) at the end"
        case (false, false): "No silence found"
        }
        if !inView(atEnd ? range.upperBound : range.lowerBound) { show((atEnd ? range.upperBound : range.lowerBound) - span / 2) }
        player.seek(range.lowerBound)
    }

    /// From just before the first note until the last sound has faded.
    static func music(_ open: OpenPiece) -> ClosedRange<Double> {
        let whole = max(open.piece.duration, 0.1), notes = open.midi.notes, rate = OpenPiece.waveRate
        // A hundredth of the loudest sample, which is 40 dB below it.
        func heard(_ i: Int) -> Bool { max(-open.wave[i].0, open.wave[i].1) > 0.01 }
        // The converter may have taken noise for a note, where nothing can be heard.
        let first = notes.first { note in
            let from = max(Int(note.start * rate), 0), to = min(from + 30, open.wave.count)
            return from >= to || (from..<to).contains(where: heard)
        } ?? notes.first
        let start = max((first?.start ?? 0) - 0.1, 0)
        var end = open.midi.end + 2.5
        if let last = open.wave.indices.last(where: heard) { end = min(end, max(Double(last) / rate + 0.3, (notes.map(\.start).max() ?? 0) + 0.3)) }
        // Never shorter than what can be saved.
        end = min(max(end, start + shortest), whole)
        return max(min(start, end - shortest), 0)...end
    }

    private func move(start: Double) {
        let start = min(max(start, 0), range.upperBound - Self.shortest)
        guard start >= 0 else { return }
        range = start...range.upperBound
        (atEnd, found) = (false, nil)
        reveal(start)
        player.seek(start)
    }

    private func move(end: Double) {
        let end = max(min(end, whole), range.lowerBound + Self.shortest)
        guard end <= whole else { return }
        range = range.lowerBound...end
        (atEnd, found) = (true, nil)
        reveal(end)
    }

    /// Moves the view along with a handle that leaves it.
    private func reveal(_ time: Double) {
        if time < left { show(time) } else if time > left + span { show(time - span) }
    }

    private func exact(_ seconds: Double) -> String {
        let tenths = Int((seconds * 10).rounded())
        return String(format: "%d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
    }

    private func time(_ title: String, _ seconds: Double, move: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 12)).foregroundStyle(Palette.muted)
            StepButton(image: "chevron.left", help: "\(title) a tenth of a second earlier", size: 24) { move(-0.1) }
            Text(exact(seconds)).font(.system(size: 13, weight: .bold)).monospacedDigit().frame(width: 54)
            StepButton(image: "chevron.right", help: "\(title) a tenth of a second later", size: 24) { move(0.1) }
        }
        .fixedSize()
    }

    private func handle(_ title: String, _ time: Double, _ scale: Double, move: @escaping (Double) -> Void) -> some View {
        let start = title == "Start"
        return Image(systemName: start ? "chevron.compact.left" : "chevron.compact.right").font(.system(size: 15, weight: .black)).foregroundStyle(Palette.background)
            .frame(width: 13, height: Self.waveHeight - 8)
            .background(UnevenRoundedRectangle(topLeadingRadius: start ? 6 : 0, bottomLeadingRadius: start ? 6 : 0, bottomTrailingRadius: start ? 0 : 6, topTrailingRadius: start ? 0 : 6).fill(Palette.accent))
            .frame(width: 25).contentShape(Rectangle())
            .pointer(.resizeLeftRight)
            // The handle is outside of what stays.
            .position(x: Self.edge + (time - left) * scale + (start ? -6.5 : 6.5), y: Self.waveHeight / 2)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("trim"))
                .onChanged { move(left + ($0.location.x - Self.edge) / scale) })
            .accessibilityElement().accessibilityLabel(title).accessibilityValue(exact(time))
            .accessibilityAdjustableAction { move(time + ($0 == .increment ? 0.1 : -0.1)) }
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, _ scale: Double, _ now: Double) {
        // Far outside of the view would be drawn as well.
        func x(_ time: Double) -> Double { min(max(Self.edge + (time - left) * scale, -4), size.width + 4) }
        let from = x(range.lowerBound), to = x(range.upperBound)
        let kept = CGRect(x: from, y: 4, width: to - from, height: size.height - 8)
        context.fill(Path(kept), with: .color(Color(hex: 0x3A2C54)))
        if !open.wave.isEmpty {
            // One peak per point, however long the recording is, or all there are if it is closer.
            let rate = OpenPiece.waveRate, points = size.width - 2 * Self.edge
            let count = Int(min(points, span * rate)), each = span * rate / Double(max(count, 1)), skipped = left * rate
            let peaks = (0..<max(count, 0)).map { i -> (Float, Float) in
                let a = Int(skipped + Double(i) * each), b = min(max(Int(skipped + Double(i + 1) * each), a + 1), open.wave.count)
                return a < b ? open.wave[a..<b].reduce((0, 0)) { (min($0.0, $1.0), max($0.1, $1.1)) } : (0, 0)
            }
            context.drawWave(peaks, middle: size.height / 2, height: size.height / 2 - 10) { Self.edge + Double($0) * points / Double(max(count, 1)) }
        }
        for area in [CGRect(x: 0, y: 0, width: from, height: size.height), CGRect(x: to, y: 0, width: max(size.width - to, 0), height: size.height)] {
            context.fill(Path(area), with: .color(Color(hex: 0x1F1729).opacity(0.72)))
        }
        for y in [4, size.height - 6] { context.fill(Path(CGRect(x: from, y: y, width: to - from, height: 2)), with: .color(Palette.accent)) }
        context.fill(Path(CGRect(x: x(now) - 1, y: 0, width: 2, height: size.height)), with: .color(Palette.text))
    }
}

/// Opens the handles for trimming.
struct TrimButton: View {
    let piece: Piece

    var body: some View {
        Button { Library.shared.trimming = 0...max(piece.duration, 0.1) } label: {
            Label("Trim", systemImage: "scissors").font(.system(size: 11, weight: .bold))
                .padding(.horizontal, 9).frame(height: 22)
                .background(Capsule().fill(Palette.panel)).overlay(Capsule().strokeBorder(Palette.outline)).contentShape(Capsule())
        }
        .buttonStyle(.plain).help("Cut off the beginning or the end")
    }
}

/// Shows another pointer over a view, and gives it back when the view goes.
private struct PointerShape: ViewModifier {
    let cursor: NSCursor
    @State private var inside = false

    func body(content: Content) -> some View {
        content
            .onHover { over in
                guard over != inside else { return }
                inside = over
                if over { cursor.push() } else { NSCursor.pop() }
            }
            .onDisappear { if inside { NSCursor.pop() } }
    }
}

/// Passes on sideways scrolling over a view.
private struct ScrollReader: ViewModifier {
    let move: (Double) -> Void
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onHover { if $0 { watch() } else { stop() } }
            .onDisappear(perform: stop)
    }

    private func watch() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            // A wheel only turns up and down.
            let by = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
            move(event.hasPreciseScrollingDeltas ? by : by * 12)
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

extension View {
    func onScroll(_ move: @escaping (Double) -> Void) -> some View { modifier(ScrollReader(move: move)) }
    func pointer(_ cursor: NSCursor) -> some View { modifier(PointerShape(cursor: cursor)) }
}
