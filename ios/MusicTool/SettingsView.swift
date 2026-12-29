import MusicEngine
import SwiftUI

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                Section {
                    ForEach(Strictness.allCases) { choice in
                        row(choice.rawValue, choice.explanation, isOn: settings.score == choice.score) { settings.score = choice.score }
                    }
                    if !Strictness.allCases.contains(where: { $0.score == settings.score }) {
                        row("Custom", "Your own choices under Advanced.", isOn: true) {}
                    }
                    NavigationLink("Advanced") { AdvancedSettingsView() }
                } header: {
                    Text("How strict the scoring is")
                } footer: {
                    Text("A change here also changes the scores of your saved attempts.")
                }
                Section {
                    Toggle("Count down before recording", isOn: $settings.countsDown)
                } header: {
                    Text("Recording")
                } footer: {
                    Text("Counts 3, 2, 1 so you can get your hands on the keys. Tap the number to start sooner.")
                }
                Section {
                    picture("Whole song", $settings.songPicture)
                    picture("Selected part", $settings.partPicture)
                } header: {
                    Text("Pictures")
                } footer: {
                    Text("A waveform shows how loud the music is. A piano roll shows every note as a bar: longer bars are longer notes, and higher notes are further up. Mistakes are always shown on a piano roll.")
                }
                Section {
                    LabeledContent("Recordings", value: Library.bytesUsed().formatted(.byteCount(style: .file)))
                    NavigationLink("Acknowledgements") { AcknowledgementsView() }
                } header: {
                    Text("On this device")
                } footer: {
                    Text("Your recordings and scores stay on this device. Deleting the app deletes them.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func picture(_ label: String, _ style: Binding<PictureStyle>) -> some View {
        Picker(label, selection: style) {
            ForEach(PictureStyle.allCases) { Text($0.rawValue).tag($0) }
        }
    }

    private func row(_ name: String, _ explanation: String, isOn: Bool, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).foregroundStyle(Color.primary)
                    Text(explanation).font(.footnote).foregroundStyle(Color.secondary)
                }
                Spacer()
                Image(systemName: "checkmark").fontWeight(.semibold).opacity(isOn ? 1 : 0).accessibilityHidden(true)
            }
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct AdvancedSettingsView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Toggle("Notes", isOn: $settings.score.includeNotes)
                Toggle("Rhythm", isOn: $settings.score.includeRhythm)
                Toggle("Tempo", isOn: $settings.score.includeTempo)
            } header: {
                Text("What counts")
            } footer: {
                Text("The final score is the average of these. Rhythm is how evenly each note sits among its neighbours. Tempo is your speed against the reference, with full marks within 5%. Switch tempo off while you are still learning the notes.")
            }
            Section {
                Stepper("Within \(settings.score.rhythmToleranceMs) ms", value: $settings.score.rhythmToleranceMs, in: 50...2000, step: 10)
            } header: {
                Text("A note is on time")
            } footer: {
                Text("Normally 150 ms. Below about 100 ms this measures the app's own hearing more than your playing.")
            }
            Section {
                Toggle("Accept the right note in another octave", isOn: $settings.score.octaveOK)
                cutoff("Skip reference notes fainter than", $settings.score.referenceMinLoudness)
                cutoff("Ignore your notes fainter than", $settings.score.minLoudness)
            } header: {
                Text("Notes")
            } footer: {
                Text("Faintness is how clearly a note was heard, from 0 to 1. Faint notes are unreliable: they can turn up in one recording of a piece and not in another. Normally 0.40 and 0.30. MIDI files are exact, so all their notes count.")
            }
        }
        .navigationTitle("Advanced")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func cutoff(_ label: String, _ value: Binding<Double>) -> some View {
        VStack(alignment: .leading) {
            LabeledContent(label, value: String(format: "%.2f", value.wrappedValue))
            Slider(value: value, in: 0...1, step: 0.05) { Text(label) }
        }
    }
}

struct AcknowledgementsView: View {
    private let license = Bundle.main.url(forResource: "BasicPitchLicense", withExtension: "txt")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("This app finds the notes in a recording with Basic Pitch by Spotify. It uses the Basic Pitch model unchanged, with code derived from Basic Pitch and rewritten in Swift.")
                Text(license).font(.caption.monospaced())
            }
            .padding()
        }
        .navigationTitle("Acknowledgements")
        .navigationBarTitleDisplayMode(.inline)
    }
}
