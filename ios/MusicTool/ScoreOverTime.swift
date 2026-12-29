import Charts
import MusicEngine
import SwiftUI

/// The latest and best score, and a line of all of them once there are two.
struct ScoreOverTime: View {
    let attempts: [Attempt]                  // newest first
    let results: [UUID: ScoreResult]
    @State private var touched: Double?

    private struct Point: Identifiable {
        var id: Int { attempt.number }
        var attempt: Attempt
        var score: Int                       // whole percents, as shown everywhere else
    }

    private var points: [Point] {
        attempts.reversed().compactMap { a in
            a.recording.flatMap { results[$0.id] }.map { Point(attempt: a, score: Int((100 * $0.score).rounded(.toNearestOrEven))) }
        }
    }

    var body: some View {
        let points = points
        if let latest = points.last, points.count == attempts.count, let best = points.max(by: { $0.score < $1.score }) {
            Section {
                HStack(alignment: .top) {
                    figure("Latest", latest.score, latest.score == best.score && points.count > 1 ? "your best so far" : latest.attempt.title)
                    if latest.score != best.score { figure("Best", best.score, best.attempt.title) }
                }
                .listRowSeparator(.hidden)
                if points.count > 1 { chart(points) }
            }
        }
    }

    private func figure(_ label: String, _ score: Int, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text("\(score)%").font(.title.weight(.bold))
            Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func chart(_ points: [Point]) -> some View {
        let numbers = points.map { Double($0.attempt.number) }
        let labels = numbers.count <= 6 ? numbers : [numbers[0], numbers[numbers.count / 2], numbers[numbers.count - 1]]
        let shown = touched.flatMap { t in points.min { abs(Double($0.attempt.number) - t) < abs(Double($1.attempt.number) - t) } }
        return Chart {
            ForEach(points) { p in
                LineMark(x: .value("Attempt", Double(p.attempt.number)), y: .value("Score", p.score))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .accessibilityHidden(points.count <= 20)
                    .accessibilityLabel(p.attempt.title).accessibilityValue("\(p.score)%")
                if points.count <= 20 {
                    PointMark(x: .value("Attempt", Double(p.attempt.number)), y: .value("Score", p.score)).symbolSize(60)
                        .accessibilityLabel(p.attempt.title).accessibilityValue("\(p.score)%")
                }
            }
            if let shown {
                RuleMark(x: .value("Attempt", Double(shown.attempt.number))).foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        Text("\(shown.attempt.title): \(shown.score)%").font(.caption).padding(6)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                    }
            }
        }
        .foregroundStyle(Color.accentColor)
        .chartXSelection(value: $touched)
        .chartXScale(domain: numbers[0]...numbers[numbers.count - 1], range: .plotDimension(padding: 14))
        .chartYScale(domain: 0...100, range: .plotDimension(padding: 6))
        .chartXAxis { AxisMarks(values: labels) { value in AxisValueLabel(anchor: .top, collisionResolution: .disabled) { if let n = value.as(Double.self) { Text("#\(Int(n))") } } } }
        .chartYAxis {
            AxisMarks(values: [0, 50, 100]) { value in
                AxisGridLine()
                AxisValueLabel { if let n = value.as(Int.self) { Text("\(n)%") } }
            }
        }
        .frame(height: 120)
        .padding(.vertical, 4)
    }
}
