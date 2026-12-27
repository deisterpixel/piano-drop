import SwiftUI

/// How tall the keyboard is, and which hands are shown and coloured.
enum KeySize {
    static let small = 62.0, medium = 140.0, large = 230.0
    static let range = 62.0...260.0
    /// From this height on, a key that sounds carries its name.
    static let named = 100.0
}

enum ShownHands: String { case both, left, right
    func shows(left: Bool) -> Bool { self == .both || (self == .left) == left }
}

extension Palette {
    static let leftHand = Color(hex: 0xA78BF0), rightHand = Color(hex: 0xFFC58A)

    /// Colour of a note by the hand that plays it. The louder, the brighter.
    static func hand(left: Bool, velocity: Int) -> Color {
        let t = min(max(Double(velocity - 35) / 40, 0), 1)
        let (soft, loud): ((Double, Double, Double), (Double, Double, Double)) = left
            ? ((0x7A, 0x60, 0xC8), (0xA7, 0x8B, 0xF0)) : ((0xDB, 0x93, 0x5C), (0xFF, 0xC5, 0x8A))
        return Color(red: (soft.0 + (loud.0 - soft.0) * t) / 255, green: (soft.1 + (loud.1 - soft.1) * t) / 255, blue: (soft.2 + (loud.2 - soft.2) * t) / 255)
    }
}

/// Small, medium and large, each drawn as a keyboard of that height.
struct KeySizeChoice: View {
    let choose: (Double) -> Void
    @AppStorage(Prefs.keyHeight) private var height = KeySize.small

    var body: some View {
        HStack(spacing: 0) {
            option(KeySize.small, "Small keyboard", 7)
            option(KeySize.medium, "Medium keyboard", 11)
            option(KeySize.large, "Large keyboard", 16)
        }
        .padding(3)
        .background(Capsule().fill(Palette.panel))
        .overlay(Capsule().strokeBorder(Palette.line))
        .fixedSize()
        .accessibilityElement(children: .contain).accessibilityLabel("Keyboard size")
    }

    private func option(_ size: Double, _ title: String, _ tall: Double) -> some View {
        let on = abs(height - size) < 1, color = on ? Palette.background : Palette.text
        return Button { height = size; choose(size) } label: {
            Canvas { context, area in
                let box = CGRect(x: 1, y: area.height - tall - 1, width: area.width - 2, height: tall)
                context.stroke(Path(roundedRect: box, cornerRadius: 1.5), with: .color(color), lineWidth: 1.4)
                for part in [0.33, 0.67] {
                    context.fill(Path(CGRect(x: box.minX + box.width * part - 1.4, y: box.minY, width: 2.8, height: tall * 0.6)), with: .color(color))
                }
            }
            .frame(width: 18, height: 19).padding(.horizontal, 10).frame(height: 26)
            .background(Capsule().fill(on ? Palette.accent : .clear)).contentShape(Capsule())
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The handle on the edge of the keyboard. Dragging it makes the keys taller or shorter.
struct KeyGrip: View {
    /// The height the keys have now, which may be less than wanted in a small window.
    let shown: Double
    /// Set where the keys hang from the top and grow downwards.
    var hanging = false
    @AppStorage(Prefs.keyHeight) private var height = KeySize.small
    @State private var start: Double?
    @State private var hovering = false

    var body: some View {
        Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .black)).foregroundStyle(Palette.background)
            .frame(width: 52, height: 14).background(Capsule().fill(hovering || start != nil ? Palette.text : Palette.accent))
            .frame(width: 84, height: 26).contentShape(Rectangle())
            .onHover { inside in
                hovering = inside
                if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
            }
            .onDisappear { if hovering { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { drag in
                    let from = start ?? shown
                    start = from
                    if drag.translation.height != 0 { set(from + (hanging ? 1 : -1) * drag.translation.height) }
                }
                .onEnded { _ in start = nil })
            .help("Drag to resize the keyboard")
            .accessibilityElement().accessibilityLabel("Keyboard height").accessibilityValue("\(Int(shown)) points")
            .accessibilityAdjustableAction { set(shown + ($0 == .increment ? 20 : -20)) }
    }

    private func set(_ new: Double) { height = min(max(new, KeySize.range.lowerBound), KeySize.range.upperBound) }
}

/// The line above the falling notes: what the colours mean, which hands to show, and the size of the keys.
struct StageControls: View {
    let resize: (Double) -> Void
    @AppStorage(Prefs.handColors) private var byHand = false
    @AppStorage(Prefs.shownHands) private var hands = ShownHands.both
    static let height = 42.0

    var body: some View {
        ViewThatFits(in: .horizontal) { row(words: true, name: true); row(words: false, name: true); row(words: false, name: false) }
            .lineLimit(1).frame(height: Self.height)
    }

    private func row(words: Bool, name: Bool) -> some View {
        HStack(spacing: 14) {
            if byHand { Text("Brighter means louder").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.muted).fixedSize() }
            else { LoudnessScale() }
            LargeChordButton(words: name)
            Spacer(minLength: 0)
            group(words ? "Colors" : nil) {
                Choice(label: "Colors", options: [(false, "Loudness"), (true, "Hands")], selection: byHand, height: 26,
                       icons: [false: "speaker.wave.2.fill", true: "hand.raised.fill"]) { byHand = $0 }
            }
            group(words ? "Show" : nil) {
                Choice(label: "Hands shown", options: [(.both, "Both"), (.left, "Left"), (.right, "Right")], selection: hands, height: 26,
                       tints: byHand ? [.left: Palette.leftHand, .right: Palette.rightHand] : [:]) { hands = $0 }
            }
            group(words ? "Keyboard" : nil) { KeySizeChoice(choose: resize) }
        }
        .padding(.horizontal, 14)
    }

    private func group(_ title: String?, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 7) {
            if let title { Text(title).font(.system(size: 12)).foregroundStyle(Palette.muted).fixedSize() }
            content()
        }
    }
}

/// Where each hand lies on the keys: a bar over everything it plays around this moment. It glides from place to place.
final class HandBars {
    private var places: [Bool: (low: Double, high: Double)] = [:]
    static let height = 26.0

    func draw(in context: GraphicsContext, _ rect: CGRect, open: OpenPiece, keyboard: Keyboard, now: Double, gliding: Bool, shown: ShownHands) {
        context.fill(Path(rect), with: .color(Color(hex: 0x1F1729)))
        var reach: [Bool: (low: Int, high: Int)] = [:]
        for (note, left) in zip(open.midi.notes, open.left) where note.start < now + 0.7 && note.end > now - 0.5 {
            let old = reach[left] ?? (note.pitch, note.pitch)
            reach[left] = (min(old.low, note.pitch), max(old.high, note.pitch))
        }
        for (left, span) in reach {
            let a = keyboard.note(span.low, width: rect.width), b = keyboard.note(span.high, width: rect.width)
            let spare = max(52 - (b.x + b.width - a.x), 0) / 2
            let goal = (low: a.x - spare, high: b.x + b.width + spare)
            if gliding, let old = places[left] { places[left] = (old.low + (goal.low - old.low) * 0.16, old.high + (goal.high - old.high) * 0.16) }
            else { places[left] = goal }
        }
        // Side by side, even where the hands are close together.
        var spans = places
        if shown == .both, reach.count == 2, let l = spans[true], let r = spans[false], l.high > r.low - 3 {
            let middle = min(max((l.high + r.low) / 2, l.low + 20), r.high - 20)
            spans[true]!.high = middle - 1.5
            spans[false]!.low = middle + 1.5
        }
        for left in [true, false] where shown.shows(left: left) {
            guard let span = spans[left] else { continue }
            let bar = CGRect(x: max(span.low, 0), y: rect.minY + 5, width: max(min(span.high, rect.width) - max(span.low, 0), 4), height: rect.height - 9)
            var layer = context
            // A hand that rests stays where it was, only fainter.
            layer.opacity = reach[left] == nil ? 0.35 : 1
            layer.fill(Path(roundedRect: bar, cornerRadius: 5), with: .color(left ? Palette.leftHand : Palette.rightHand))
            let name = layer.resolve(Text(left ? "Left" : "Right").font(.system(size: 11, weight: .heavy)).foregroundStyle(Palette.background))
            if name.measure(in: rect.size).width + 8 < bar.width { layer.draw(name, at: CGPoint(x: bar.midX, y: bar.midY)) }
        }
    }
}
