import Charts
import LeftCore
import SwiftUI

/// A few pixels tall line of one window's current cycle: used % against the even pace, a dot where it stands now.
struct Sparkline: View {
    let graph: CycleGraph
    let tint: Color

    var body: some View {
        Canvas { context, size in
            func point(_ p: GraphPoint) -> CGPoint {
                CGPoint(x: graph.fraction(of: p.t) * size.width, y: 3 + (size.height - 6) * (1 - p.used / 100))
            }
            context.stroke(Path { $0.move(to: CGPoint(x: 0, y: size.height - 3)); $0.addLine(to: CGPoint(x: size.width, y: 3)) },
                           with: .color(.secondary.opacity(0.7)), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
            for segment in graph.segments {
                if segment.count == 1, let only = segment.first {
                    let center = point(only)
                    context.fill(Path(ellipseIn: CGRect(x: center.x - 1.5, y: center.y - 1.5, width: 3, height: 3)), with: .color(tint))
                } else {
                    context.stroke(Path { path in
                        path.move(to: point(segment[0]))
                        segment.dropFirst().forEach { path.addLine(to: point($0)) }
                    }, with: .color(tint), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                }
            }
            if let latest = graph.latest {
                let center = point(latest)
                context.fill(Path(ellipseIn: CGRect(x: center.x - 2.5, y: center.y - 2.5, width: 5, height: 5)), with: .color(tint))
            }
        }
        .frame(height: 28).padding(.top, 2)
        .overlay(alignment: .bottom) { Rectangle().fill(.secondary.opacity(0.25)).frame(height: 0.5) }
        .accessibilityLabel("\(graph.label) used so far against an even pace")
    }
}

/// The graph window: every week window overlaid in one chart, every month window in a second, current cycle only.
struct GraphView: View {
    let model: AppModel

    private var entries: [OverlayEntry] {
        model.views.flatMap { view in
            let graphs = model.graphs(for: view.account)
            return graphs.map { graph in
                let siblings = graphs.filter { $0.span == graph.span }.count
                return OverlayEntry(account: view.account, graph: graph, named: siblings > 1)
            }
        }
    }

    var body: some View {
        let entries = entries
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if entries.isEmpty {
                    Text("Nothing to graph yet. Week and month windows appear here once left has read them.")
                        .foregroundStyle(.secondary).padding(30)
                }
                ForEach([WindowSpan.week, .month], id: \.self) { span in
                    let group = entries.filter { $0.graph.span == span }
                    if !group.isEmpty { OverlayChart(span: span, entries: group) }
                }
            }
            .padding(18)
        }
        .frame(minWidth: 560, minHeight: 360)
    }
}

private struct OverlayEntry: Identifiable {
    let account: ResolvedAccount
    let graph: CycleGraph
    /// The account has several windows of this span, so the label says which.
    let named: Bool
    var id: String { "\(account.id)|\(graph.windowID)" }
    var tint: Color { Color(hex: account.colorHex) }
    var name: String { named ? "\(account.name) \(graph.label)" : account.name }
}

/// X is how far through the cycle (day 0...7 for a week, percent of the month), Y is percent used.
private struct OverlayChart: View {
    let span: WindowSpan
    let entries: [OverlayEntry]

    private var isWeek: Bool { span == .week }
    private var xMax: Double { isWeek ? 7 : 100 }
    private func x(_ graph: CycleGraph, _ date: Date) -> Double { graph.fraction(of: date) * xMax }
    private var xTicks: [Double] { isWeek ? Array(0...7).map(Double.init) : [0, 25, 50, 75, 100] }

    private func xLabel(_ value: Double) -> String {
        if value == 0 { return "start" }
        if value == xMax { return "reset" }
        return isWeek ? "day \(Int(value))" : "\(Int(value))%"
    }

    // The chart is built from these three pieces because Xcode 16's compiler cannot type-check it as one expression.
    @ChartContentBuilder private var paceLine: some ChartContent {
        LineMark(x: .value("Progress", 0), y: .value("Used", 0), series: .value("Line", "pace"))
            .foregroundStyle(Color.gray).lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
        LineMark(x: .value("Progress", xMax), y: .value("Used", 100), series: .value("Line", "pace"))
            .foregroundStyle(Color.gray).lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
    }

    @ChartContentBuilder private func lines(of entry: OverlayEntry) -> some ChartContent {
        ForEach(Array(entry.graph.segments.enumerated()), id: \.offset) { index, segment in
            ForEach(segment, id: \.t) { point in
                LineMark(x: .value("Progress", x(entry.graph, point.t)), y: .value("Used", point.used),
                         series: .value("Line", "\(entry.id)#\(index)"))
                    .foregroundStyle(entry.tint).lineStyle(StrokeStyle(lineWidth: 2.4, lineJoin: .round))
                if segment.count == 1 {
                    PointMark(x: .value("Progress", x(entry.graph, point.t)), y: .value("Used", point.used))
                        .foregroundStyle(entry.tint).symbolSize(16)
                }
            }
        }
    }

    @ChartContentBuilder private func latestPoint(of entry: OverlayEntry) -> some ChartContent {
        if let latest = entry.graph.latest {
            let progress = x(entry.graph, latest.t)
            PointMark(x: .value("Progress", progress), y: .value("Used", latest.used))
                .foregroundStyle(entry.tint).symbolSize(60)
                .annotation(position: progress > xMax * 0.8 ? .leading : .trailing, spacing: 4) {
                    Text("\(entry.name) \(Int(latest.used.rounded()))%")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(entry.tint)
                }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(isWeek ? "Week windows" : "Month windows").font(.system(size: 13, weight: .semibold))
            Chart {
                paceLine
                ForEach(entries) { entry in
                    lines(of: entry)
                    latestPoint(of: entry)
                }
            }
            .chartXScale(domain: 0...xMax)
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 25, 50, 75, 100]) { value in
                    AxisGridLine()
                    AxisValueLabel { if let v = value.as(Int.self) { Text("\(v)%") } }
                }
            }
            .chartXAxis {
                AxisMarks(values: xTicks) { value in
                    AxisGridLine().foregroundStyle(.secondary.opacity(0.2))
                    AxisValueLabel { if let v = value.as(Double.self) { Text(xLabel(v)) } }
                }
            }
            .frame(height: 260).padding(.top, 6).padding(.trailing, 12)
            HStack(spacing: 5) {
                Path { $0.move(to: CGPoint(x: 0, y: 1)); $0.addLine(to: CGPoint(x: 18, y: 1)) }
                    .stroke(Color.gray, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])).frame(width: 18, height: 2)
                Text("Even pace: above the line is ahead of it")
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.1)))
    }
}
