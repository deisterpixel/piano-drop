import SwiftUI

/// What people can change in the settings window, kept in the app's preferences.
enum Prefs {
    static let trim = "removeSilence", pedal = "includePedal", markers = "writeMarkers"
    static let softest = "softestNote", german = "germanNoteNames", chords = "showChords", library = "showLibrary"
    static let keyHeight = "keyboardHeight", handColors = "colorByHand", shownHands = "shownHands"
    static let libraryWidth = "libraryWidth", librarySort = "librarySort", favoritesOnly = "favoritesOnly", score = "showScore", scoreSize = "scoreSize"
    static let largeChord = "largeChord", chordOnTop = "chordWindowOnTop"

    static func register() {
        UserDefaults.standard.register(defaults: [handColors: true, trim: true, pedal: true, markers: true, softest: 0, german: false, chords: true, chordOnTop: true, libraryWidth: Sidebar.width, scoreSize: 1.0])
        // Nobody should wonder tomorrow where the other hand has gone.
        UserDefaults.standard.removeObject(forKey: shownHands)
    }

    static func on(_ key: String) -> Bool { UserDefaults.standard.bool(forKey: key) }

    /// Where the app keeps all recordings and MIDI files. In the sandbox this is inside its container.
    static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "Piano Drop/Pieces")

    /// The arguments for convert.py.
    static var converterOptions: [String] {
        let softest = UserDefaults.standard.integer(forKey: softest)
        return (on(trim) ? ["--trim"] : []) + (on(pedal) ? [] : ["--no-pedal"]) + (softest > 0 ? ["--min-velocity", "\(softest)"] : [])
    }
}

struct SettingsView: View {
    @AppStorage(Prefs.trim) private var trim = true
    @AppStorage(Prefs.pedal) private var pedal = true
    @AppStorage(Prefs.markers) private var markers = true
    @AppStorage(Prefs.softest) private var softest = 0
    @AppStorage(Prefs.german) private var german = false
    @ObservedObject private var store = Store.shared

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $trim) {
                    Text("Remove silence at the start and end")
                    Text("The MIDI file starts with the first note. Live recordings are cut to the same length, imported ones stay as they are.")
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
            Section("Library") {
                LabeledContent {
                    Button("Show in Finder") {
                        try? FileManager.default.createDirectory(at: Prefs.folder, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(Prefs.folder)
                    }
                } label: {
                    Text("Recordings and MIDI files")
                    Text("The app keeps its own copies. Your original files are never changed.")
                }
            }
            Section("Piano Drop Unlimited") {
                LabeledContent(store.unlocked ? "Unlocked. Thank you!" : store.allowance) {
                    if !store.unlocked { Button("Unlock…") { store.offering = true; NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.makeKeyAndOrderFront(nil) } }
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .preferredColorScheme(.dark)
        .tint(Palette.accent)
    }
}
