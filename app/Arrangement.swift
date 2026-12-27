import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Every bar of the piece with its chords, large enough to read at the piano. The keyboard stays below.
struct ArrangementStage: View {
    let open: OpenPiece
    @Binding var shown: Bool
    @ObservedObject var player = Player.shared
    @AppStorage(Prefs.german) private var german = false
    @State private var tuning = false
    @AppStorage(Prefs.keyHeight) private var keyHeight = KeySize.small
    @AppStorage(Prefs.handColors) private var byHand = false

    private static let columns = 4, rowHeight = 92.0, gap = 10.0, label = 44.0, edge = 14.0

    var body: some View {
        let measures = open.meter.measures(open.analysis.chords)
        GeometryReader { geo in
            // At least one row of bars stays in sight.
            let keys = min(keyHeight, max(geo.size.height - 57 - Self.rowHeight - 2 * Self.gap, KeySize.small))
            VStack(spacing: 0) {
                header(measures.count)
                Rectangle().fill(Palette.line).frame(height: 1)
                grid(measures)
                TimelineView(.animation(minimumInterval: 1 / 30, paused: !player.playing)) { _ in
                    let now = player.position
                    Canvas { context, size in
                        var lit: [Int: Color] = [:]
                        for (note, left) in zip(open.midi.notes, open.left) where note.start <= now && now < max(note.end, note.start + 0.12) {
                            lit[note.pitch] = byHand ? Palette.hand(left: left, velocity: note.velocity) : Palette.velocity(note.velocity)
                        }
                        let fifths = open.analysis.key.fifths
                        Keyboard.full.draw(in: context, CGRect(origin: .zero, size: size), lit: lit, labels: true,
                                           name: keys < KeySize.named ? nil : { Spelling.name($0 % 12, fifths: fifths, german: german) })
                    }
                }
                .frame(height: keys)
                .accessibilityHidden(true)
                .overlay(alignment: .top) { KeyGrip(shown: keys).offset(y: -13) }
            }
        }
    }

    private func header(_ bars: Int) -> some View {
        HStack(spacing: 10) {
            Text("ARRANGEMENT").font(.system(size: 11, weight: .bold)).tracking(1.1)
            Text("\(bars == 1 ? "1 bar" : "\(bars) bars") · \(open.meter.per)/4 · about \(Int(open.meter.tempo.rounded())) BPM")
                .font(.system(size: 12)).foregroundStyle(Palette.muted)
            Spacer(minLength: 0)
            Button { tuning.toggle() } label: { Label("Tempo & Bars", systemImage: "metronome") }.buttonStyle(PillButton(filled: false))
                .help("Correct the tempo, the time or where the bars start")
                .popover(isPresented: $tuning, arrowEdge: .bottom) {
                    MeterControls(open: open).padding(16).frame(width: 300)
                        .foregroundStyle(Palette.text).background(Palette.panel).preferredColorScheme(.dark)
                }
            Button { Library.shared.exporting = true } label: { Label("Export Lead Sheet", systemImage: "square.and.arrow.up") }.buttonStyle(PillButton(filled: false))
                .help("Save the notes and chords as a PDF")
            Button { shown = false } label: { Image(systemName: "xmark") }.buttonStyle(IconButton())
                .help("Back to the falling notes").accessibilityLabel("Close the arrangement")
        }
        .lineLimit(1)
        .padding(.horizontal, 16).frame(height: 56)
    }

    private func frame(_ index: Int, width: CGFloat) -> CGRect {
        let cell = (width - 2 * Self.edge - Self.label - Self.gap * CGFloat(Self.columns - 1)) / CGFloat(Self.columns)
        return CGRect(x: Self.edge + Self.label + CGFloat(index % Self.columns) * (cell + Self.gap),
                      y: Self.gap + CGFloat(index / Self.columns) * (Self.rowHeight + Self.gap), width: cell, height: Self.rowHeight)
    }

    private func grid(_ measures: [Meter.Measure]) -> AnyView {
        let rows = (measures.count + Self.columns - 1) / Self.columns
        // A picture for the README cannot show what is inside a scroll view.
        if renderingArt {
            return AnyView(Canvas { context, size in draw(context, size, measures, now: player.position, current: open.meter.bar(at: player.position)) }
                .frame(maxHeight: .infinity))
        }
        return AnyView(ScrollViewReader { scroll in
            ScrollView {
                TimelineView(.animation(minimumInterval: 1 / 15, paused: !player.playing)) { _ in
                    let now = player.position, current = measures.isEmpty ? -1 : open.meter.bar(at: now)
                    GeometryReader { geo in
                        Canvas { context, size in draw(context, size, measures, now: now, current: current) }
                            .contentShape(Rectangle())
                            .gesture(SpatialTapGesture().onEnded { tap in
                                if let hit = measures.indices.first(where: { frame($0, width: geo.size.width).contains(tap.location) }) { player.seek(measures[hit].start) }
                            })
                    }
                    .frame(height: CGFloat(rows) * (Self.rowHeight + Self.gap) + Self.gap)
                    .background(alignment: .top) {
                        // Something to scroll to: one clear strip per row.
                        VStack(spacing: 0) { ForEach(0..<rows, id: \.self) { Color.clear.frame(height: Self.rowHeight + Self.gap).id($0) } }
                    }
                    .onChange(of: current / Self.columns) { _, row in withAnimation { scroll.scrollTo(row, anchor: .center) } }
                }
            }
        }
        .frame(maxHeight: .infinity)
        .accessibilityElement()
        .accessibilityLabel("Arrangement, \(measures.count) bars")
        .accessibilityHint("Click a bar to play from there"))
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, _ measures: [Meter.Measure], now: Double, current: Int) {
        let key = open.analysis.key
        for (i, measure) in measures.enumerated() {
            let area = frame(i, width: size.width), on = i == current, shape = Path(roundedRect: area, cornerRadius: 12)
            if i % Self.columns == 0 {
                context.draw(Text(clock(max(measure.start, 0))).font(.system(size: 12)).monospacedDigit().foregroundStyle(Palette.muted),
                             at: CGPoint(x: Self.edge, y: area.midY), anchor: .leading)
            }
            context.fill(shape, with: .color(on ? Color(hex: 0x3A2A47) : Color(hex: 0x1F1729)))
            if on {
                var inside = context
                inside.clip(to: shape)
                let part = min(max((now - measure.start) / max(measure.end - measure.start, 0.01), 0), 1)
                inside.fill(Path(CGRect(x: area.minX, y: area.maxY - 4, width: area.width * part, height: 4)), with: .color(Palette.accent))
            }
            context.stroke(shape, with: .color(on ? Palette.accent : Palette.line), lineWidth: on ? 2 : 1)
            context.draw(Text("\(i + 1)").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.muted), at: CGPoint(x: area.minX + 12, y: area.minY + 14), anchor: .leading)

            var x = area.minX
            for (n, part) in measure.parts.enumerated() {
                let width = area.width * CGFloat(part.beats) / CGFloat(open.meter.per)
                if n > 0 {
                    context.stroke(Path { $0.move(to: CGPoint(x: x, y: area.minY + 8)); $0.addLine(to: CGPoint(x: x, y: area.maxY - 8)) },
                                   with: .color(Palette.outline), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                if let chord = part.chord {
                    // The chord that is sounding right now, within a bar of several.
                    let sounding = on && now >= part.start && (n + 1 == measure.parts.count || now < measure.parts[n + 1].start)
                    // The largest size at which the name fits its part of the bar.
                    let title = chord.name(in: key, german: german), room = width - (n + 1 == measure.parts.count ? 22 : 16)
                    func sized(_ size: CGFloat) -> GraphicsContext.ResolvedText {
                        context.resolve(Text(title).font(.system(size: size, weight: .heavy)).foregroundStyle(sounding ? Palette.accent : Palette.text))
                    }
                    let sizes: [CGFloat] = measure.parts.count > 1 ? [21, 17, 14, 12, 10] : [28, 21, 17, 14]
                    let name = sizes.lazy.map(sized).first { $0.measure(in: size).width <= room } ?? sized(sizes.last!)
                    context.draw(name, at: CGPoint(x: x + 12, y: area.midY + 4), anchor: .leading)
                    let roman = context.resolve(Text(chord.roman(in: key)).font(.system(size: 12, weight: .bold)).foregroundStyle(Palette.muted))
                    if roman.measure(in: size).width < width - 16 { context.draw(roman, at: CGPoint(x: x + 13, y: area.midY + 27), anchor: .leading) }
                }
                x += width
            }
        }
    }
}

/// Tempo, time and the start of the bars, for when the estimate is off.
struct MeterControls: View {
    let open: OpenPiece

    var body: some View {
        let piece = open.piece, meter = open.meter, tempo = Int(meter.tempo.rounded()), shift = piece.shift ?? 0
        VStack(alignment: .leading, spacing: 12) {
            row("Tempo") {
                step("minus", "Slower") { set(tempo: Double(tempo - 1)) }
                Text("\(tempo)").font(.system(size: 15, weight: .bold)).monospacedDigit().frame(width: 38)
                step("plus", "Faster") { set(tempo: Double(tempo + 1)) }
                word("½×", "Half the tempo") { set(tempo: meter.tempo / 2) }.disabled(tempo < 60)
                word("2×", "Twice the tempo") { set(tempo: meter.tempo * 2) }.disabled(tempo > 120)
            }
            row("Time") {
                Choice(label: "Time", options: [(3, "3/4"), (4, "4/4")], selection: meter.per, height: 26) { per in
                    Library.shared.setMeter(tempo: piece.tempo, per: per, shift: 0)
                }
            }
            row("Bar 1") {
                step("chevron.left", "Start the bars one beat earlier") { Library.shared.setMeter(tempo: piece.tempo, per: piece.per, shift: shift - 1) }
                Text(shift == 0 ? "As found" : "\(abs(shift)) \(abs(shift) == 1 ? "beat" : "beats") \(shift > 0 ? "later" : "earlier")")
                    .font(.system(size: 13)).frame(width: 112)
                step("chevron.right", "Start the bars one beat later") { Library.shared.setMeter(tempo: piece.tempo, per: piece.per, shift: shift + 1) }
            }
            if piece.tempo != nil || piece.per != nil || shift != 0 {
                Button("Back to the Estimate") { Library.shared.setMeter(tempo: nil, per: nil, shift: 0) }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .bold)).foregroundStyle(Palette.accent)
            }
            Text("Tempo and bars are estimated from the playing. They fit best when it keeps a steady beat.")
                .font(.system(size: 12)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func set(tempo: Double) { Library.shared.setMeter(tempo: tempo, per: open.piece.per, shift: open.piece.shift ?? 0) }

    private func row(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 13)).foregroundStyle(Palette.muted).frame(width: 52, alignment: .leading)
            content()
        }
    }

    private func step(_ image: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: image).font(.system(size: 12, weight: .bold)).frame(width: 30, height: 30)
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.outline)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }

    private func word(_ title: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .bold)).frame(width: 34, height: 30)
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.outline)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
}

/// The lead sheet as it will be saved, with what to put on it.
struct LeadSheetExport: View {
    @ObservedObject var library = Library.shared
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Prefs.german) private var german = false
    @State private var options = LeadSheet.Options()
    @State private var named = false
    @AppStorage("sheetSixteenths") private var sixteenths = false

    var body: some View {
        Group {
            if let open = library.open { content(open) } else { Color.clear }
        }
        .frame(width: 1000, height: 770)
        .foregroundStyle(Palette.text)
        .background(Palette.background)
        .preferredColorScheme(.dark)
    }

    private func content(_ open: OpenPiece) -> some View {
        var o = options
        o.german = german
        o.sixteenths = sixteenths
        if !named { o.title = open.piece.name }
        let data = LeadSheet(midi: open.midi, analysis: open.analysis, meter: open.meter, sixteenths: o.sixteenths).pdf(o)
        return HStack(spacing: 0) {
            PDFPreview(data: data)
            Rectangle().fill(Palette.divider).frame(width: 1)
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Export Lead Sheet").font(.system(size: 20, weight: .heavy))
                    Text("A PDF to print or pass on").font(.system(size: 13)).foregroundStyle(Palette.muted)
                }
                VStack(alignment: .leading, spacing: 6) {
                    heading("WHAT TO SHOW")
                    kind(.piano, "Piano", "Both hands, chords above")
                    kind(.melody, "Melody", "One staff, chords above")
                    kind(.chords, "Chords only", "Bars and chords to play along")
                }
                VStack(alignment: .leading, spacing: 2) {
                    heading("ALSO ON THE PAGE")
                    check("How to play each chord", $options.grips)
                    check("Bar numbers", $options.numbers)
                    check("Sixteenth notes in fast runs", $sixteenths)
                        .disabled(options.kind == .chords).opacity(options.kind == .chords ? 0.45 : 1)
                        .help("More exact for playing with a steady beat. Free playing is easier to read without it.")
                }
                field("Title", Binding(get: { named ? options.title : open.piece.name }, set: { options.title = $0; named = true }))
                field("Name under the title (optional)", $options.author)
                VStack(alignment: .leading, spacing: 8) {
                    heading("\(open.analysis.key.name(german: german).uppercased()) · TEMPO AND BARS")
                    MeterControls(open: open)
                }
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    Spacer()
                    Button("Cancel") { dismiss() }.buttonStyle(PillButton(filled: false)).keyboardShortcut(.cancelAction)
                    Button("Save PDF…") { save(data, o.title, near: open.piece.midiURL) }.buttonStyle(PillButton()).keyboardShortcut(.defaultAction)
                }
            }
            .padding(22).frame(width: 340)
            .background(Color(hex: 0x1F1729))
        }
    }

    private func save(_ data: Data, _ title: String, near midi: URL) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = (title.isEmpty ? "Lead Sheet" : title.replacingOccurrences(of: "/", with: "-")) + ".pdf"
        panel.directoryURL = midi.deletingLastPathComponent()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try data.write(to: url, options: .atomic); dismiss() }
        catch { library.problem = "The lead sheet could not be saved: \(error.localizedDescription)"; dismiss() }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .bold)).tracking(1.1).foregroundStyle(Palette.muted)
    }

    private func kind(_ value: LeadSheet.Kind, _ name: String, _ note: String) -> some View {
        let on = options.kind == value
        return Button { options.kind = value } label: {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.system(size: 14, weight: .bold))
                    Text(note).font(.system(size: 12)).foregroundStyle(Palette.muted)
                }
                Spacer(minLength: 0)
                if on { Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(Palette.accent) }
            }
            .padding(.horizontal, 12).frame(height: 46)
            .background(RoundedRectangle(cornerRadius: 12).fill(on ? Color(hex: 0x3A2A47) : Palette.panel))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(on ? Palette.accent : Palette.line, lineWidth: on ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func check(_ name: String, _ value: Binding<Bool>) -> some View {
        Button { value.wrappedValue.toggle() } label: {
            HStack(spacing: 9) {
                RoundedRectangle(cornerRadius: 5).fill(value.wrappedValue ? Palette.accent : .clear).frame(width: 18, height: 18)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(value.wrappedValue ? Palette.accent : Palette.outline, lineWidth: 2))
                    .overlay { if value.wrappedValue { Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(Palette.background) } }
                Text(name).font(.system(size: 13))
                Spacer(minLength: 0)
            }
            .frame(height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(value.wrappedValue ? "On" : "Off")
    }

    private func field(_ name: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(name).font(.system(size: 13)).foregroundStyle(Palette.muted)
            TextField(name, text: text).textFieldStyle(.plain).font(.system(size: 14))
                .padding(.horizontal, 10).frame(height: 34)
                .background(RoundedRectangle(cornerRadius: 9).fill(Palette.background))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Palette.outline))
                .labelsHidden()
        }
    }
}

/// Shows the pages as they will be saved.
struct PDFPreview: NSViewRepresentable {
    let data: Data

    final class Coordinator { var shown = Data() }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.backgroundColor = NSColor(red: 0x12 / 255, green: 0x0D / 255, blue: 0x1A / 255, alpha: 1)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        guard context.coordinator.shown != data else { return }
        context.coordinator.shown = data
        // Stay on the page that was in view.
        let index = view.currentPage.flatMap { view.document?.index(for: $0) } ?? 0
        view.document = PDFDocument(data: data)
        if index > 0, let page = view.document?.page(at: min(index, (view.document?.pageCount ?? 1) - 1)) { view.go(to: page) }
    }
}
