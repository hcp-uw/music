import MusicEngine
import SwiftUI

/// Plays the player's recording or the reference, whichever is asked for, and keeps both on
/// the clock of the reference so that one picture serves for the two.
@Observable
final class Listener {
    enum Voice: String { case you = "You", reference = "Reference" }

    let player = Player()
    private(set) var voice = Voice.you
    private(set) var scope: Passage?           // the rough spot being played; nil for all of it
    private var sounds: [Voice: Sound] = [:]
    private var times: TimeMap?
    private var loaded: Voice?

    /// Gives back the sound of the player's own recording, to be drawn.
    func set(you: Recording?, reference: Recording?, times: TimeMap) async -> Sound? {
        self.times = times
        sounds[.you] = await you?.sound
        sounds[.reference] = await reference?.sound
        return sounds[.you]
    }

    func isReady(_ v: Voice) -> Bool { sounds[v] != nil }
    func isPlaying(_ v: Voice, _ s: Passage?) -> Bool { player.isPlaying && voice == v && scope == s }

    /// Where the music is, in the reference's time. Nil until something has been played.
    var time: Double? {
        guard loaded != nil, player.isPlaying || player.position > 0 else { return nil }
        return voice == .you ? times?.reference(at: player.position) : player.position
    }

    /// Play a rough spot, or all of it from where the line is. A second press pauses.
    func press(_ v: Voice, scope s: Passage?, all: Passage) {
        if isPlaying(v, s) { return player.pause() }
        let here = time
        play(v, from: s?.start ?? here.flatMap { $0 < all.end - 0.5 ? $0 : nil } ?? all.start, scope: s, all: all)
    }

    func play(_ v: Voice? = nil, from start: Double, scope s: Passage? = nil, all: Passage) {
        let v = v ?? voice
        guard let sound = sounds[v] else { return }
        if loaded != v { player.load(sound) }
        (loaded, voice, scope) = (v, v, s)
        let range = s ?? all
        func own(_ t: Double) -> Double { v == .you ? times?.played(at: t) ?? t : t }
        // Your own recording plays to its end unless only a rough spot was asked for.
        player.play(from: own(start), in: Passage(start: own(range.start), end: v == .you && s == nil ? .infinity : own(range.end)))
    }
}

/// The song with every mistake marked on it, and a close look at each rough spot.
struct ResultPictureView: View {
    let attempt: Attempt
    let picture: ResultPicture
    @Environment(AppSettings.self) private var settings
    @State private var listener = Listener()
    @State private var wave: Waveform?         // the player's own recording, on the reference's clock

    private var notes: [PictureNote] { picture.notes.map { PictureNote(note: $0.note, mark: $0.mark) } }
    /// The whole song, or the part that was played.
    private var all: Passage {
        attempt.part?.passage ?? Passage(start: 0, end: picture.notes.map(\.note.end).max() ?? 1)
    }

    /// A take of a part has no rough spots below it, so its mistakes have to be on this picture.
    private var style: PictureStyle { attempt.part == nil ? settings.songPicture : .notes }

    var body: some View {
        let notes = notes
        Group {
            Section {
                VStack(spacing: 2) {
                    SongPicture(notes: notes, wave: wave, style: style, range: all, spots: picture.spots.map(\.passage), numbered: !picture.spots.isEmpty,
                                playhead: { listener.time }, onTap: { listener.play(from: $0, all: all) })
                        .frame(height: 140)
                    TimeAxis(range: all)
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 8, trailing: 12))
                .listRowSeparator(.hidden)
                listen(nil)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if style == .notes {
                        legend(close: SongPicture.isClose(all))
                        Text("Tap the picture to play from there. " + doubt)
                    } else {
                        Text("This is your recording. Taller means louder." + (picture.spots.isEmpty ? "" : " The orange boxes are your rough spots.") + " Tap to play from there.")
                    }
                }
            }
            ForEach(Array(picture.spots.enumerated()), id: \.element.passage) { i, spot in rough(i + 1, spot, notes) }
        }
        .task {
            guard let own = await listener.set(you: attempt.recording, reference: attempt.reference, times: picture.times) else { return }
            wave = await Sounds.shared.waveform(of: own).onReferenceClock(picture.times, length: all.end)
        }
        .onDisappear { listener.player.pause() }
    }

    private let doubt = "A few marks may be the app mishearing a note, so trust the rough spots more than any single mark."

    private func legend(close: Bool) -> some View {
        HStack(spacing: 6) {
            bar(.secondary); Text("Right").padding(.trailing, 12)
            if close {
                Image(systemName: "xmark").font(.caption2.bold()).foregroundStyle(.red)
                Text("Wrong").padding(.trailing, 12)
                RoundedRectangle(cornerRadius: 2).strokeBorder(.orange, lineWidth: 1.5).frame(width: 12, height: 6)
            } else {
                bar(.red); Text("Wrong").padding(.trailing, 12)
                bar(.orange)
            }
            Text("Missed")
        }
        .accessibilityHidden(true)
    }

    private func bar(_ color: Color) -> some View { RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 12, height: 6) }

    private func rough(_ number: Int, _ spot: RoughSpot, _ notes: [PictureNote]) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(spot.passage.times).font(.headline).monospacedDigit()
                    Spacer()
                    Text(percent(spot.score)).font(.headline).monospacedDigit()
                }
                Text(describe(spot)).font(.subheadline).foregroundStyle(.secondary)
                VStack(spacing: 2) {
                    SongPicture(notes: notes, range: spot.passage, playhead: { listener.scope == spot.passage ? listener.time : nil },
                                onTap: { listener.play(from: $0, scope: spot.passage, all: all) })
                        .frame(height: 110)
                    TimeAxis(range: spot.passage)
                }
            }
            .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 8, trailing: 12))
            .listRowSeparator(.hidden)
            listen(spot.passage)
            if let project = attempt.project {
                NavigationLink(value: PartLink(project: project, passage: spot.passage)) {
                    Label("Practise this part", systemImage: "repeat")
                }
            }
        } header: {
            Text("Rough spot \(number)")
        } footer: {
            if number == 1, style == .waveform {    // the first piano roll on the screen
                VStack(alignment: .leading, spacing: 6) {
                    legend(close: true)
                    Text("Each bar is a note, and higher notes are further up. " + doubt)
                }
            }
        }
    }

    private func describe(_ s: RoughSpot) -> String {
        let found = [(s.wrong, "wrong"), (s.missed, "missed"), (s.offBeat, "off the beat")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
        return found.isEmpty ? "Your speed differed from the reference here" : found.joined(separator: " · ")
    }

    /// Hear yourself, then the reference, at the same place in the song.
    private func listen(_ scope: Passage?) -> some View {
        HStack(spacing: 12) {
                ForEach([Listener.Voice.you, .reference], id: \.self) { voice in
                    let on = listener.isPlaying(voice, scope)
                    Button { listener.press(voice, scope: scope, all: all) } label: {
                        Label(voice.rawValue, systemImage: on ? "pause.fill" : "play.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).controlSize(.large)
                    .disabled(!listener.isReady(voice))
                    .accessibilityLabel(on ? "Pause" : voice == .you ? "Play your recording" : "Play the reference")
                }
        }
        .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 12, trailing: 12))
    }
}
