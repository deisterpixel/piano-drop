import SwiftUI

/// What people can change in the settings window, kept in the app's preferences.
enum Prefs {
    static let trim = "removeSilence", pedal = "includePedal", markers = "writeMarkers"
    static let softest = "softestNote", german = "germanNoteNames", folderPath = "recordingsFolder", chords = "showChords"
    static let keyHeight = "keyboardHeight", handColors = "colorByHand", shownHands = "shownHands"
    static let libraryWidth = "libraryWidth", librarySort = "librarySort", favoritesOnly = "favoritesOnly", score = "showScore", scoreSize = "scoreSize"
    static let largeChord = "largeChord", chordOnTop = "chordWindowOnTop"

    static func register() {
        UserDefaults.standard.register(defaults: [handColors: true, trim: true, pedal: true, markers: true, softest: 0, german: false, chords: true, chordOnTop: true, libraryWidth: Sidebar.width, scoreSize: 1.0])
        // Nobody should wonder tomorrow where the other hand has gone.
        UserDefaults.standard.removeObject(forKey: shownHands)
    }

    static func on(_ key: String) -> Bool { UserDefaults.standard.bool(forKey: key) }

    static var standardFolder: URL {
        FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0].appending(path: "Piano Drop")
    }

    static var folder: URL {
        guard let path = UserDefaults.standard.string(forKey: folderPath), !path.isEmpty else { return standardFolder }
        return URL(filePath: path)
    }

    /// The arguments for convert.py.
    static var converterOptions: [String] {
        let softest = UserDefaults.standard.integer(forKey: softest)
        return (on(trim) ? ["--trim"] : []) + (on(pedal) ? [] : ["--no-pedal"]) + (softest > 0 ? ["--min-velocity", "\(softest)"] : [])
    }
}

/// "Music › Piano Drop" for a folder in the home directory.
func friendlyPath(_ url: URL) -> String {
    let home = FileManager.default.homeDirectoryForCurrentUser.path + "/"
    let path = url.path.hasPrefix(home) ? String(url.path.dropFirst(home.count)) : String(url.path.drop { $0 == "/" })
    return path.replacingOccurrences(of: "/", with: " › ")
}

struct SettingsView: View {
    @AppStorage(Prefs.trim) private var trim = true
    @AppStorage(Prefs.pedal) private var pedal = true
    @AppStorage(Prefs.markers) private var markers = true
    @AppStorage(Prefs.softest) private var softest = 0
    @AppStorage(Prefs.german) private var german = false
    @AppStorage(Prefs.folderPath) private var folderPath = ""
    @State private var choosing = false

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $trim) {
                    Text("Remove silence at the start and end")
                    Text("The MIDI file starts with the first note. Live recordings are cut to the same length, files you import stay as they are.")
                }
                Toggle(isOn: $pedal) {
                    Text("Include the sustain pedal")
                    Text("Turn it off if you want to add your own pedal.")
                }
                Toggle(isOn: $markers) {
                    Text("Write key and chords into the MIDI file")
                    Text("Music software can show them as markers.")
                }
                LabeledContent {
                    Slider(value: Binding(get: { Double(softest) }, set: { softest = Int($0) }), in: 0...50, step: 5) {
                        Text("Softest velocity to keep")
                    }
                    .labelsHidden().frame(width: 150)
                    Text(softest == 0 ? "Off" : "\(softest)").monospacedDigit().frame(width: 28, alignment: .trailing)
                } label: {
                    Text("Ignore very soft notes")
                    Text("Leaves out notes below this velocity, such as noise.")
                }
            } header: { Text("New conversions") }
            Section("Display") {
                Picker("Note names", selection: $german) {
                    Text("English (B, B♭)").tag(false)
                    Text("German (H, B)").tag(true)
                }
            }
            Section("Live recordings") {
                LabeledContent("Save in") {
                    Text(friendlyPath(folderPath.isEmpty ? Prefs.standardFolder : URL(filePath: folderPath)))
                        .lineLimit(1).truncationMode(.middle)
                    Button("Choose…") { choosing = true }
                }
                if !folderPath.isEmpty {
                    Button("Use Music › Piano Drop Again") { folderPath = "" }
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .preferredColorScheme(.dark)
        .tint(Palette.accent)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) {
            if case .success(let url) = $0 { folderPath = url.path; Library.shared.scan() }
        }
    }
}
