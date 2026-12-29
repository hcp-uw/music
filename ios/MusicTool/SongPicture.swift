import MusicEngine
import SwiftUI

// The picture of a song used everywhere in the app, with time from left to right. It is
// either a waveform (how loud the music is) or a piano roll (every note, high ones near the top).

struct PictureNote: Hashable {
    var note: Note
    var mark: MarkedNote.Mark?     // nil when the picture is only of the reference
}

extension Recording {
    /// The notes worth drawing: the ones that normally count toward a score.
    var pictureNotes: [PictureNote] {
        notes.filter { isMIDI || $0.loudness >= ScoreSettings().referenceMinLoudness }.map { PictureNote(note: $0) }
    }
}

struct SongPicture: View {
    let notes: [PictureNote]
    var wave: Waveform?                // nil while it is being measured
    var style = PictureStyle.notes
    let range: Passage                 // the stretch of time shown
    var selected: Passage?             // notes in here stand out
    var spots: [Passage] = []          // boxed, because they went worse than the rest
    var numbered = false               // number the boxes from 1
    var inset = 0.0                    // room at both ends, for handles
    var playhead: () -> Double? = { nil }
    var onTap: ((Double) -> Void)?

    /// A few seconds: large enough for crosses on wrong notes.
    private var isClose: Bool { Self.isClose(range) }
    static func isClose(_ range: Passage) -> Bool { range.length <= 30 }

    var body: some View {
        GeometryReader { area in
            let scale = TimeScale(range: range, width: area.size.width, inset: inset)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 8).fill(Color(.tertiarySystemFill))
                Canvas { canvas, size in
                    drawSpots(canvas, size, scale)
                    if style == .notes || wave?.levels.isEmpty == true {   // no sound to draw
                        drawNotes(canvas, size, scale)
                    } else if let wave {
                        drawWave(wave, canvas, size, scale)
                    }
                }
                Playhead(time: playhead, scale: scale)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .onTapGesture { onTap?(scale.time(at: $0.x)) }
        }
        .accessibilityHidden(true)     // everything it shows is also in the text and buttons around it
    }

    private func drawSpots(_ canvas: GraphicsContext, _ size: CGSize, _ scale: TimeScale) {
        for (i, spot) in spots.enumerated() {
            let left = scale.x(spot.start), width = max(16, scale.x(spot.end) - left)
            let box = Path(roundedRect: CGRect(x: left, y: 1, width: width, height: size.height - 2), cornerRadius: 4)
            canvas.fill(box, with: .color(.orange.opacity(0.18)))
            canvas.stroke(box, with: .color(.orange), lineWidth: 1.5)
            if numbered {
                canvas.draw(Text("\(i + 1)").font(.caption2.bold()).foregroundStyle(Color.primary), at: CGPoint(x: left + width / 2, y: 9))
            }
        }
    }

    private func drawWave(_ wave: Waveform, _ canvas: GraphicsContext, _ size: CGSize, _ scale: TimeScale) {
        let top = numbered ? 18.0 : 6.0, room = size.height - top - 6, step = 3.0
        for x in stride(from: scale.x(range.start), to: scale.x(range.end) - 1, by: step) {
            let time = scale.time(at: x), height = max(2, room * wave.level(from: time, to: time + step / scale.perSecond))
            let bar = Path(roundedRect: CGRect(x: x, y: top + (room - height) / 2, width: 2, height: height), cornerRadius: 1)
            canvas.fill(bar, with: .color(selected?.contains(time) == true ? .accentColor : .secondary.opacity(selected == nil ? 0.9 : 0.6)))
        }
    }

    private func drawNotes(_ canvas: GraphicsContext, _ size: CGSize, _ scale: TimeScale) {
        let shown = notes.filter { $0.note.end > range.start && $0.note.start < range.end }
        guard let low = shown.map(\.note.pitch).min(), let high = shown.map(\.note.pitch).max() else { return }
        let top = numbered ? 18.0 : 8.0, step = (size.height - top - 8) / Double(max(12, high - low))
        let height = isClose ? min(8, max(4, step)) : 3.0
        for wantMistakes in [false, true] {       // mistakes on top
            for n in shown where (n.mark == .wrong || n.mark == .missed) == wantMistakes {
                let x = scale.x(n.note.start), y = size.height - 8 - Double(n.note.pitch - low) * step - height / 2
                let box = CGRect(x: x, y: y, width: max(isClose ? 4 : 1.5, scale.x(n.note.end) - x - 0.5), height: height)
                let bar = Path(roundedRect: box, cornerRadius: height / 3)
                switch n.mark {
                case .wrong where isClose:
                    canvas.fill(bar, with: .color(.red.opacity(0.35)))
                    var cross = Path()
                    let c = CGPoint(x: x + 4, y: box.midY)
                    cross.move(to: CGPoint(x: c.x - 4, y: c.y - 4)); cross.addLine(to: CGPoint(x: c.x + 4, y: c.y + 4))
                    cross.move(to: CGPoint(x: c.x - 4, y: c.y + 4)); cross.addLine(to: CGPoint(x: c.x + 4, y: c.y - 4))
                    canvas.stroke(cross, with: .color(.red), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                case .missed where isClose:
                    canvas.stroke(Path(roundedRect: box.insetBy(dx: 0.75, dy: 0.75), cornerRadius: height / 3), with: .color(.orange), lineWidth: 1.5)
                case .wrong: canvas.fill(bar, with: .color(.red))
                case .missed: canvas.fill(bar, with: .color(.orange))
                default:
                    let standsOut = selected?.contains(n.note.start) ?? false
                    canvas.fill(bar, with: .color(standsOut ? .accentColor : .secondary.opacity(selected == nil ? 0.75 : 0.5)))
                }
            }
        }
    }
}

/// Where a moment of the song is across the picture.
struct TimeScale {
    var range: Passage
    var width: Double
    var inset: Double

    var perSecond: Double { max(1, width - 2 * inset) / max(0.1, range.length) }
    func x(_ time: Double) -> Double { inset + (time - range.start) * perSecond }
    func time(at x: Double) -> Double { min(range.end, max(range.start, range.start + (x - inset) / perSecond)) }
}

/// The moving line. It is a view of its own so that only it is redrawn while music plays.
private struct Playhead: View {
    let time: () -> Double?
    let scale: TimeScale

    var body: some View {
        if let t = time(), t >= scale.range.start, t <= scale.range.end {
            Capsule().fill(Color.primary).frame(width: 2).offset(x: scale.x(t) - 1)
        }
    }
}

/// The times under a picture: 0:00, 1:00, 2:00.
struct TimeAxis: View {
    let range: Passage
    var inset = 0.0

    private var ticks: [Double] {
        let step = [1.0, 2, 5, 10, 15, 30, 60, 120, 300, 600].first { range.length / $0 <= 5 } ?? 1800
        let first = ((range.start - 0.01 * range.length) / step).rounded(.up) * step   // a first note at 0.3 seconds still gets its 0:00
        return Array(stride(from: first, through: range.end, by: step))
    }

    var body: some View {
        GeometryReader { area in
            let scale = TimeScale(range: range, width: area.size.width, inset: inset)
            ForEach(ticks, id: \.self) { t in
                Rectangle().fill(.tertiary).frame(width: 1, height: 4).position(x: max(scale.x(t), inset), y: 2)
                Text(clock(t)).font(.caption2).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                    .position(x: min(max(scale.x(t), 12), area.size.width - 12), y: 12)
            }
        }
        .frame(height: 20)
        .accessibilityHidden(true)
    }
}

/// One part of the reference, close up, with its controls. Tap the picture to play from there.
struct PartPlayer: View {
    @Environment(AppSettings.self) private var settings
    let notes: [PictureNote]
    let wave: Waveform?
    let passage: Passage
    @Bindable var player: Player        // loaded with the whole reference
    var forPractice = false             // adds Loop and Speed

    var body: some View {
        VStack(spacing: 2) {
            SongPicture(notes: notes, wave: wave, style: settings.partPicture, range: passage, selected: passage, playhead: { player.position },
                        onTap: { player.play(from: $0, in: passage) })
                .frame(height: 130)
            TimeAxis(range: passage)
        }
        .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 8, trailing: 12))
        .listRowSeparator(.hidden)
        Toggle("Show the notes", isOn: .init(get: { settings.partPicture == .notes }, set: { settings.partPicture = $0 ? .notes : .waveform }))
        if player.failed {
            Text("This recording cannot be played.").font(.footnote).foregroundStyle(.secondary)
        } else {
            Button { player.toggle(in: passage) } label: {
                Label(player.isPlaying ? "Pause" : "Play this part", systemImage: player.isPlaying ? "pause.fill" : "play.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered).controlSize(.large)
            if forPractice {
                Toggle("Loop", isOn: $player.loops)
                Picker("Speed", selection: $player.speed) {
                    ForEach([0.5, 0.75, 1], id: \.self) { Text(percent($0)).tag($0) }
                }
            }
        }
    }
}
