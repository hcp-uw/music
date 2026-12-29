import MusicEngine
import SwiftUI

/// Picking a stretch of the reference: the whole song on top with two handles, and the chosen part close up below it.
struct TrimmerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    let reference: Recording
    let initial: Passage?
    var spots: [Passage] = []                  // parts that went worse than the rest
    var onDone: (Passage) -> Void
    @State private var notes: [PictureNote] = []
    @State private var wave: Waveform?
    @State private var cuts: [Double] = []     // where a part may start or end: at the start of a note
    @State private var from = 0                // indexes into cuts
    @State private var to = 0
    @State private var player = Player()

    private var selection: Passage { Passage(start: cuts[from], end: cuts[to]) }

    var body: some View {
        NavigationStack {
            Form {
                if to > from {
                    Section {
                        SongStrip(notes: notes, wave: wave, style: settings.songPicture, cuts: cuts, spots: spots, from: $from, to: $to, allowed: allowed,
                                  playhead: { player.isPlaying ? player.position : nil },
                                  onTap: { player.play(from: $0) })
                            .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 8, trailing: 12))
                    } header: {
                        Text("Whole song")
                    } footer: {
                        Text("Drag the ends to choose a part, or drag the middle to move it."
                             + " Tap anywhere to listen from there."
                             + (spots.isEmpty ? "" : " The orange boxes are your rough spots."))
                    }
                    Section {
                        PartPlayer(notes: notes, wave: wave, passage: selection, player: player)
                        stepper("Start", preciseClock(selection.start)) { setFrom(from + $0) }
                        stepper("End", preciseClock(selection.end)) { setTo(to + $0) }
                    } header: {
                        Text("Your part, \(String(format: "%.0f", selection.length)) seconds")
                    } footer: {
                        Text((settings.partPicture == .notes ? "Each bar is a note: longer bars are longer notes, and higher notes are further up. " : "")
                             + "Plus and minus move to the next note.")
                    }
                }
            }
            .navigationTitle("Choose a part")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                        onDone(selection)
                    }
                    .disabled(to <= from)
                }
            }
        }
        .onAppear(perform: load)
        .task {
            let sound = await reference.sound
            player.load(sound)
            wave = await Sounds.shared.waveform(of: sound)
        }
        .onDisappear { player.pause() }
        .onChange(of: [from, to]) { player.pause() }
    }

    private func stepper(_ label: String, _ time: String, _ step: @escaping (Int) -> Void) -> some View {
        Stepper { LabeledContent(label, value: time).monospacedDigit() } onIncrement: { step(1) } onDecrement: { step(-1) }
    }

    private func load() {
        guard cuts.isEmpty else { return }
        notes = reference.pictureNotes
        cuts = cutPoints(notes.map(\.note), minLoudness: 0)
        guard cuts.count > 1 else { return }
        let wanted = initial ?? Passage(start: cuts[0], end: cuts[0] + 10)
        from = min(nearest(wanted.start, in: cuts), cuts.count - 2)
        to = max(nearest(wanted.end, in: cuts), from + 1)
        while !allowed(from, to), to < cuts.count - 1 { to += 1 }
        while !allowed(from, to), from > 0 { from -= 1 }
    }

    /// Long enough to compare: at least 2 seconds and 4 notes, where the song has that many.
    private func allowed(_ a: Int, _ b: Int) -> Bool {
        guard a >= 0, b < cuts.count, a < b else { return false }
        return (b - a >= 4 && cuts[b] - cuts[a] >= 2) || (a == 0 && b == cuts.count - 1)
    }

    private func setFrom(_ i: Int) { if allowed(i, to) { from = i } }
    private func setTo(_ i: Int) { if allowed(from, i) { to = i } }
}

private func nearest(_ time: Double, in cuts: [Double]) -> Int {
    cuts.indices.min { abs(cuts[$0] - time) < abs(cuts[$1] - time) } ?? 0
}

/// The whole song, with the chosen part between two handles.
private struct SongStrip: View {
    let notes: [PictureNote]
    let wave: Waveform?
    let style: PictureStyle
    let cuts: [Double]
    let spots: [Passage]
    @Binding var from: Int
    @Binding var to: Int
    let allowed: (Int, Int) -> Bool
    let playhead: () -> Double?
    let onTap: ((Double) -> Void)?
    @State private var grabbed: (from: Int, to: Int)?   // the selection when the drag began
    private let handle = 22.0

    var body: some View {
        let range = Passage(start: cuts[0], end: cuts[cuts.count - 1])
        VStack(spacing: 2) {
            SongPicture(notes: notes, wave: wave, style: style, range: range, selected: Passage(start: cuts[from], end: cuts[to]), spots: spots,
                        inset: handle, playhead: playhead, onTap: onTap)
                .overlay { GeometryReader { handles(TimeScale(range: range, width: $0.size.width, inset: handle)) } }
                .frame(height: 84)
            TimeAxis(range: range, inset: handle)
        }
    }

    private func handles(_ scale: TimeScale) -> some View {
        let left = scale.x(cuts[from]), right = scale.x(cuts[to]), first = scale.range.start
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4).fill(Color.accentColor.opacity(0.12))
                .frame(width: max(1, right - left)).contentShape(Rectangle()).offset(x: left)
                .onTapGesture { onTap?(scale.time(at: $0.x)) }
                .gesture(drag(scale.perSecond) { start, seconds in
                    let length = cuts[start.to] - cuts[start.from]
                    let begin = min(max(first, cuts[start.from] + seconds), max(first, scale.range.end - length))
                    return (nearest(begin, in: cuts), nearest(begin + length, in: cuts))
                })
            RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 2)
                .frame(width: right - left + 2 * handle).offset(x: left - handle).allowsHitTesting(false)
            grip("chevron.compact.left", "Start", at: cuts[from], x: left - handle, outward: .trailing, step: { ($0 + from, to) })
                .gesture(drag(scale.perSecond) { start, seconds in (nearest(cuts[start.from] + seconds, in: cuts), start.to) })
            grip("chevron.compact.right", "End", at: cuts[to], x: right, outward: .leading, step: { (from, $0 + to) })
                .gesture(drag(scale.perSecond) { start, seconds in (start.from, nearest(cuts[start.to] + seconds, in: cuts)) })
        }
    }

    private func grip(_ icon: String, _ label: String, at time: Double, x: Double, outward: UnitPoint, step: @escaping (Int) -> (Int, Int)) -> some View {
        RoundedRectangle(cornerRadius: 8).fill(Color.accentColor)
            .overlay { Image(systemName: icon).foregroundStyle(.white).fontWeight(.bold) }
            .frame(width: handle)
            .contentShape(Rectangle().scale(x: 2, anchor: outward))   // 44 points to aim at, none of them over the part
            .offset(x: x)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue(preciseClock(time))
            .accessibilityAdjustableAction { direction in
                let (a, b) = step(direction == .increment ? 1 : -1)
                if allowed(a, b) { (from, to) = (a, b) }
            }
    }

    private func drag(_ scale: Double, _ move: @escaping ((from: Int, to: Int), Double) -> (Int, Int)) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { g in
                let start = grabbed ?? (from, to)
                if grabbed == nil { grabbed = start }
                let (a, b) = move(start, g.translation.width / scale)
                if allowed(a, b) { (from, to) = (a, b) }
            }
            .onEnded { _ in grabbed = nil }
    }
}
