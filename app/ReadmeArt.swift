import PDFKit
import SwiftUI

// Pictures for the README, drawn by the app itself:
//   "build/Piano Drop.app/Contents/MacOS/PianoDrop" --readme-art docs

/// The real window in front of large falling notes and a keyboard.
struct ReadmeHero: View {
    let open: OpenPiece
    private let size = CGSize(width: 1200, height: 800)

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(hex: 0x33244A), Color(hex: 0x110C18)], startPoint: .top, endPoint: .bottom)
            ForEach(Array(bars.enumerated()), id: \.offset) { _, bar in
                RoundedRectangle(cornerRadius: 22).fill(bar.color.opacity(0.85))
                    .frame(width: 74, height: bar.height)
                    .position(x: bar.x, y: 640 - bar.height / 2 - bar.gap)
            }
            keyboard.frame(height: 150).frame(maxHeight: .infinity, alignment: .bottom)
            ContentView()
                .frame(width: 960, height: 740)
                .overlay(alignment: .topLeading) { trafficLights }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.12)))
                .background(RoundedRectangle(cornerRadius: 12).fill(Palette.background).shadow(color: .black.opacity(0.6), radius: 50, y: 24))
                .padding(.top, 30)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    private var bars: [(x: CGFloat, height: CGFloat, gap: CGFloat, color: Color)] {
        [(70, 210, 120, Palette.teal), (170, 330, 0, Palette.teal), (270, 150, 260, Palette.peach),
         (930, 280, 0, Palette.accent), (1030, 170, 210, Palette.peach), (1130, 380, 40, Palette.accent)]
    }

    private var keyboard: some View {
        GeometryReader { geo in
            let key = geo.size.width / 21
            ZStack(alignment: .topLeading) {
                HStack(spacing: 2) {
                    ForEach(0..<21, id: \.self) { k in
                        Rectangle().fill(k == 1 ? Palette.teal : k == 9 ? Palette.accent : Palette.text)
                    }
                }
                ForEach((1..<21).filter { ![0, 3].contains($0 % 7) }, id: \.self) { k in
                    RoundedRectangle(cornerRadius: 6).fill(Palette.background)
                        .frame(width: key * 0.6, height: 88).offset(x: CGFloat(k) * key - key * 0.31)
                }
                Rectangle().fill(Palette.accent).frame(height: 6)
            }
        }
    }

    /// The window's own close, minimise and zoom buttons, where macOS draws them.
    private var trafficLights: some View {
        HStack(spacing: 7) {
            ForEach([0xFF5F57, 0xFEBC2E, 0x28C840], id: \.self) { Circle().fill(Color(hex: UInt32($0))).frame(width: 12, height: 12) }
        }
        .padding(.leading, 10).padding(.top, 10)
    }
}

/// Whether the pictures show the bars large. Only set while drawing them.
var artArrangement = false

/// The arrangement in the window, and the lead sheet made from the same piece.
struct ReadmeSheet: View {
    let page: NSImage

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(hex: 0x33244A), Color(hex: 0x110C18)], startPoint: .top, endPoint: .bottom)
            ContentView()
                .frame(width: 900, height: 740)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.12)))
                .background(RoundedRectangle(cornerRadius: 12).fill(Palette.background).shadow(color: .black.opacity(0.6), radius: 50, y: 24))
                .offset(x: 36, y: 30)
            Image(nsImage: page).resizable().frame(width: 410, height: 580)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .shadow(color: .black.opacity(0.65), radius: 40, y: 20)
                .rotationEffect(.degrees(3))
                .offset(x: 756, y: 190)
        }
        .frame(width: 1200, height: 800)
        .clipped()
    }
}

/// The large chord in the window, and in its own window next to it.
struct ReadmeChord: View {
    let open: OpenPiece

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(hex: 0x33244A), Color(hex: 0x110C18)], startPoint: .top, endPoint: .bottom)
            ContentView()
                .frame(width: 900, height: 800)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.12)))
                .background(RoundedRectangle(cornerRadius: 12).fill(Palette.background).shadow(color: .black.opacity(0.6), radius: 50, y: 24))
                .offset(x: 36, y: 30)
            ChordCard(moment: ChordMoment(open, at: Player.shared.position))
                .frame(width: 380, height: 319).foregroundStyle(Palette.text).background(Palette.background)
                .overlay(alignment: .topLeading) { Circle().fill(Color(hex: 0xFF5F57)).frame(width: 12, height: 12).padding(12) }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.2)))
                .background(RoundedRectangle(cornerRadius: 12).fill(Palette.background).shadow(color: .black.opacity(0.7), radius: 40, y: 20))
                .offset(x: 790, y: 632)
        }
        .frame(width: 1200, height: 980)
        .clipped()
    }
}

/// The notes on staves above the falling notes.
struct ReadmeScore: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x33244A), Color(hex: 0x110C18)], startPoint: .top, endPoint: .bottom)
            ContentView()
                .frame(width: 1120, height: 880)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.12)))
                .background(RoundedRectangle(cornerRadius: 12).fill(Palette.background).shadow(color: .black.opacity(0.6), radius: 50, y: 24))
        }
        .frame(width: 1200, height: 950)
        .clipped()
    }
}

struct ReadmeLogo: View {
    let dark: Bool

    var body: some View {
        HStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 120, height: 120)
            (Text("Piano ").foregroundColor(dark ? Palette.text : Palette.background)
                + Text("Drop").foregroundColor(dark ? Palette.accent : Color(hex: 0xA23B62)))
                .font(.system(size: 62, weight: .heavy)).fontWidth(.expanded)
        }
        .fixedSize()
    }
}

@MainActor
func renderReadmeArt(to folder: URL) throws {
    renderingArt = true
    // The same picture whatever is set on this Mac. Nothing of this is saved.
    func set(largeChord: Bool, score: Bool = false) {
        UserDefaults.standard.setVolatileDomain([Prefs.chords: !score, Prefs.score: score, Prefs.scoreSize: 1.6, Prefs.german: false, Prefs.handColors: true, Prefs.shownHands: ShownHands.both.rawValue,
                                                 Prefs.keyHeight: KeySize.small, Prefs.largeChord: largeChord], forName: UserDefaults.argumentDomain)
    }
    set(largeChord: false)
    let open = samplePiece()
    Library.shared.show(open)
    Player.shared.seek(5.4)

    func save(_ view: some View, _ name: String, jpeg: Bool = false) throws {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark))
        renderer.scale = 2
        renderer.isOpaque = jpeg
        guard let image = renderer.cgImage else { throw CocoaError(.fileWriteUnknown) }
        let rep = NSBitmapImageRep(cgImage: image)
        let data = jpeg ? rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
                        : rep.representation(using: .png, properties: [:])
        try data!.write(to: folder.appending(path: name))
    }
    try save(ReadmeHero(open: open), "hero.jpg", jpeg: true)
    var options = LeadSheet.Options()
    options.title = "Evening Song"
    let sheet = LeadSheet(midi: open.midi, analysis: open.analysis, meter: open.meter).pdf(options)
    if let page = PDFDocument(data: sheet)?.page(at: 0) {
        artArrangement = true
        try save(ReadmeSheet(page: page.thumbnail(of: NSSize(width: 1230, height: 1740), for: .mediaBox)), "arrangement.jpg", jpeg: true)
        artArrangement = false
    }
    set(largeChord: true)
    try save(ReadmeChord(open: open), "chord.jpg", jpeg: true)
    set(largeChord: false, score: true)
    try save(ReadmeScore(), "score.jpg", jpeg: true)
    try save(ReadmeLogo(dark: false), "logo-light.png")
    try save(ReadmeLogo(dark: true), "logo-dark.png")
}

/// Eight bars of a made-up song for the picture, so that it shows nobody's recording.
private func samplePiece() -> OpenPiece {
    let bars: [(Int, [Int])] = [(43, [59, 62, 66, 74]), (42, [57, 62, 66, 69]), (40, [55, 59, 62, 71]), (48, [55, 59, 64, 67]),
                                (45, [55, 60, 64, 72]), (38, [54, 57, 60, 66]), (43, [59, 62, 66, 71]), (43, [59, 62, 67, 79])]
    var notes: [PianoNote] = []
    for (i, (bass, chord)) in bars.enumerated() {
        let start = Double(i) * 2
        notes.append(PianoNote(pitch: bass, start: start, end: start + 1.9, velocity: 46))
        for (j, pitch) in chord.enumerated() {
            notes.append(PianoNote(pitch: pitch, start: start + Double(j) * 0.02, end: start + 1.7, velocity: 26 + j * 9))
        }
        notes.append(PianoNote(pitch: chord[3] + 12, start: start + 1, end: start + 1.45, velocity: 72 + i % 3 * 7))
        notes.append(PianoNote(pitch: chord[2] + 12, start: start + 1.5, end: start + 1.95, velocity: 60 + i % 2 * 14))
    }
    let midi = MidiFile(notes: notes.sorted { $0.start < $1.start }), analysis = Analysis(midi)
    let piece = Piece(audio: "/Evening Song.wav", midi: "/Evening Song.mid", date: .now, live: false, duration: 16.5,
                      notes: notes.count, tonic: analysis.key.tonic, minor: analysis.key.minor, tempo: 120)
    var open = OpenPiece(piece: piece, midi: midi, analysis: analysis)
    open.wave = (0..<1650).map { i in
        let t = Double(i) / 100, beat = t.truncatingRemainder(dividingBy: 1)
        let level = Float(exp(-beat * 1.6) * (0.55 + 0.4 * abs(sin(t * 47))))
        return (-level * 0.9, level)
    }
    return open
}
