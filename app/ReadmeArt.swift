import SwiftUI

// Pictures for the README, drawn by the app itself:
//   "build/Piano Drop.app/Contents/MacOS/PianoDrop" --readme-art docs

/// The real window in front of large falling notes and a keyboard.
struct ReadmeHero: View {
    private let size = CGSize(width: 1200, height: 720)

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(hex: 0x23293D), Color(hex: 0x0C0E14)], startPoint: .top, endPoint: .bottom)
            ForEach(Array(bars.enumerated()), id: \.offset) { _, bar in
                RoundedRectangle(cornerRadius: 22).fill(bar.color.opacity(0.85))
                    .frame(width: 74, height: bar.height)
                    .position(x: bar.x, y: 560 - bar.height / 2 - bar.gap)
            }
            keyboard.frame(height: 150).frame(maxHeight: .infinity, alignment: .bottom)
            ContentView()
                .frame(width: 640, height: 560)
                .overlay(alignment: .topLeading) { trafficLights }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.12)))
                .background(RoundedRectangle(cornerRadius: 12).fill(Palette.background).shadow(color: .black.opacity(0.6), radius: 50, y: 24))
                .padding(.top, 70)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    private var bars: [(x: CGFloat, height: CGFloat, gap: CGFloat, color: Color)] {
        [(70, 210, 120, Palette.blue), (170, 330, 0, Palette.blue), (270, 150, 260, Palette.amber),
         (930, 280, 0, Palette.orange), (1030, 170, 210, Palette.amber), (1130, 380, 40, Palette.orange)]
    }

    private var keyboard: some View {
        GeometryReader { geo in
            let key = geo.size.width / 21
            ZStack(alignment: .topLeading) {
                HStack(spacing: 2) {
                    ForEach(0..<21, id: \.self) { k in
                        Rectangle().fill(k == 1 ? Palette.blue : k == 9 ? Palette.orange : Palette.text)
                    }
                }
                ForEach((1..<21).filter { ![0, 3].contains($0 % 7) }, id: \.self) { k in
                    RoundedRectangle(cornerRadius: 6).fill(Palette.background)
                        .frame(width: key * 0.6, height: 88).offset(x: CGFloat(k) * key - key * 0.31)
                }
                Rectangle().fill(Palette.orange).frame(height: 6)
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

struct ReadmeLogo: View {
    let dark: Bool

    var body: some View {
        HStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 120, height: 120)
            (Text("Piano ").foregroundColor(dark ? Palette.text : Palette.background)
                + Text("Drop").foregroundColor(dark ? Palette.orange : Color(hex: 0xC2410C)))
                .font(.system(size: 62, weight: .heavy)).fontWidth(.expanded)
        }
        .fixedSize()
    }
}

@MainActor
func renderReadmeArt(to folder: URL) throws {
    let converter = Converter.shared
    let earlier = Job(audio: URL(filePath: "/Single notes.wav"), state: .done(URL(filePath: "/Single notes.mid"), 27))
    var current = Job(audio: URL(filePath: "/Piece in G.wav"))
    current.state = .running(0.62)
    converter.jobs = [earlier, current]
    converter.featured = current.id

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
    try save(ReadmeHero(), "hero.jpg", jpeg: true)
    try save(ReadmeLogo(dark: false), "logo-light.png")
    try save(ReadmeLogo(dark: true), "logo-dark.png")
}
