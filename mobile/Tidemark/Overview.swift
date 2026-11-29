import SwiftUI
import Charts
import WidgetKit

func readingDate(_ date: Date, time: Bool = false) -> String {
    date.formatted(Date.FormatStyle(
        date: .abbreviated, time: time ? .shortened : .omitted,
        locale: Locale(identifier: "zh_CN"), timeZone: TimeZone(secondsFromGMT: 28800)!
    ))
}

struct VisitWindow: Identifiable {
    let start: Date
    let end: Date
    let label: String
    var id: DateInterval { DateInterval(start: start, end: end) }
    var dates: String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 28800)!
        if calendar.isDate(start, inSameDayAs: end) {
            return "\(readingDate(start))  ·  \(ReadingTime.axis(start, hourly: true))–\(ReadingTime.axis(end, hourly: true))"
        }
        return "\(readingDate(start, time: true)) 至 \(readingDate(end, time: true))"
    }
}

struct OverviewView: View {
    @Environment(\.scenePhase) private var phase
    @State private var period = Period.week
    @State private var data: Overview?
    @State private var refresh = UUID()
    @State private var issue = false
    @State private var loading = false
    @State private var visits: VisitWindow?
    @State private var activeRequest: UUID?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Picker("时间段", selection: $period) {
                        ForEach(Period.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.menu)
                    if let data, data.period == period.rawValue {
                        TrendPanel(period: period, data: data, visits: $visits)
                        RankingsPanel(data: data)
                        if let date = data.date {
                            Text(issue ? "更新失败，显示上次数据" : "更新于 " + readingDate(date, time: true))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } else if issue {
                        ContentUnavailableView {
                            Label("暂时无法读取统计", systemImage: "wifi.exclamationmark")
                        } actions: {
                            Button("重试") { refresh = UUID() }.buttonStyle(.bordered)
                        }
                    } else {
                        ProgressView("读取统计…")
                            .frame(maxWidth: .infinity, minHeight: 225)
                    }
                }
                .padding(20)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("阅读概览")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { refresh = UUID() } label: {
                        Image(systemName: "arrow.clockwise").frame(minWidth: 44, minHeight: 44)
                    }.accessibilityLabel("刷新统计").disabled(loading)
                }
            }
            .refreshable { await load() }
            .task(id: [period.rawValue, refresh.uuidString]) { await load() }
            .onChange(of: phase) { _, value in
                if value == .active, let date = data?.date, Date.now.timeIntervalSince(date) > 300 {
                    refresh = UUID()
                }
            }
            .sheet(item: $visits) { VisitDetailsView(window: $0) }
        }
    }

    @MainActor private func load() async {
        let selected = period
        let request = UUID()
        activeRequest = request
        data = data?.period == selected.rawValue ? data : Reader.cached(selected)
        loading = true
        issue = false
        defer { if activeRequest == request { loading = false } }
        do {
            let result = try await Reader.fetch(selected)
            guard activeRequest == request, period == selected, !Task.isCancelled else { return }
            data = result
            WidgetCenter.shared.reloadTimelines(ofKind: "top.zerolovesea.tidemark.reader." + selected.rawValue)
        } catch {
            if activeRequest == request, period == selected, !Task.isCancelled { issue = true }
        }
    }

}

struct TrendPanel: View {
    private enum Metric: String {
        case pv = "PV", uv = "UV"
        var label: String { self == .pv ? "阅读量" : "独立访客" }
        func value(_ point: ReadingPoint) -> Int { self == .pv ? point.views : point.visitors }
    }

    let period: Period
    let data: Overview
    @Binding var visits: VisitWindow?
    @State private var metric = Metric.pv
    @State private var selectedTime: String?
    private var selection: Binding<Int?> {
        Binding(get: { index }, set: { offset in
            selectedTime = offset.flatMap { points.indices.contains($0) ? points[$0].time : nil }
        })
    }

    private var points: [ReadingPoint] { data.series }
    private var index: Int? { points.firstIndex { $0.time == selectedTime } }
    private var all: VisitWindow? {
        guard let start = data.windowStart.flatMap(ReadingTime.parse), let end = data.date, start < end else { return nil }
        return VisitWindow(start: start, end: end, label: period.label)
    }

    private var selectedWindow: VisitWindow? {
        guard let index, let all, let slot = ReadingTime.parse(points[index].time) else { return nil }
        let start = max(slot, all.start)
        let end = min(slot.addingTimeInterval(period.bucketSeconds), all.end)
        guard start < end else { return nil }
        return VisitWindow(start: start, end: end, label: "所选时段")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 0) {
                total("阅读量 PV", data.views)
                Divider()
                total("独立访客 UV", data.visitors)
            }
            .frame(minHeight: 82)
            Picker("阅读趋势", selection: $metric) {
                Text("阅读量 PV").tag(Metric.pv)
                Text("访客 UV").tag(Metric.uv)
            }
            .pickerStyle(.segmented)
            chart
            HStack {
                axisDate(points.first)
                Spacer()
                axisDate(points.last)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            selectionControls
            if let all {
                HStack {
                    Button {
                        visits = selectedWindow ?? all
                    } label: {
                        Label(selectedWindow == nil ? "查看访问明细" : "查看所选时段的访问", systemImage: "list.bullet.rectangle")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    if index != nil {
                        Button { selectedTime = nil } label: {
                            Image(systemName: "xmark").frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }.accessibilityLabel("清除时段选择")
                    }
                }
            }
        }
        .onChange(of: period) { selectedTime = nil }
    }

    private func total(_ label: String, _ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(count.formatted())
                .font(.system(size: 36, weight: .medium))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func axisDate(_ point: ReadingPoint?) -> Text {
        guard let date = point.flatMap({ ReadingTime.parse($0.time) }) else { return Text("") }
        return Text(ReadingTime.axis(date, hourly: period.bucketSeconds == 3600))
    }

    private var chart: some View {
        let marks = Array(points.enumerated())
        let highlighted = index
        let upper = max(1, points.map(metric.value).max() ?? 0)
        return Chart {
            ForEach(marks, id: \.offset) { i, point in
                LineMark(x: .value("时段", i), y: .value(metric.rawValue, metric.value(point)))
                    .foregroundStyle(.primary)
                PointMark(x: .value("时段", i), y: .value(metric.rawValue, metric.value(point)))
                    .foregroundStyle(.primary)
                    .symbolSize(highlighted == i ? 52 : points.count > 60 ? 0 : 12)
            }
            if let index {
                RuleMark(x: .value("所选时段", index))
                    .foregroundStyle(Color.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .zIndex(-1)
            }
        }
        .chartXScale(domain: 0...max(1, points.count - 1))
        .chartYScale(domain: 0...(Double(upper) * 1.12))
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { axis in
                AxisGridLine().foregroundStyle(.secondary.opacity(0.22))
                AxisValueLabel {
                    if let value = axis.as(Double.self), value.rounded() == value {
                        Text(value.formatted(.number.precision(.fractionLength(0))))
                    }
                }
            }
        }
        .chartXSelection(value: selection)
        .chartGesture { chart in
            SpatialTapGesture().onEnded { chart.selectXValue(at: $0.location.x) }
        }
        .frame(height: 170)
        .accessibilityLabel("\(metric.label)趋势")
    }

    private var selectionControls: some View {
        HStack(spacing: 8) {
            stepButton(-1)
            VStack(alignment: .leading, spacing: 4) {
                if let index {
                    Text(selectedWindow?.dates ?? points[index].time)
                        .font(.footnote).foregroundStyle(.secondary)
                    Text("\(points[index].views.formatted()) PV  ·  \(points[index].visitors.formatted()) UV")
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                } else {
                    Text("点按图表查看时段数据").font(.subheadline).foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            stepButton(1)
        }
    }

    private func stepButton(_ direction: Int) -> some View {
        Button {
            selection.wrappedValue = index.map { $0 + direction } ?? points.indices.last
        } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(direction < 0 ? "上一时段" : "下一时段")
        .disabled(points.isEmpty || index == (direction < 0 ? 0 : points.count - 1))
    }
}

struct RankingsPanel: View {
    let data: Overview
    @State private var titles: [String: Article] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            ranking("国家 / 地区", data.countries, name: localizedCountry)
            ranking("城市", data.cities)
            ranking("语言", data.languages)
            ranking("热门文章", data.posts) { titles[$0]?.title ?? $0 }
        }
        .task {
            if let articles = try? await FeedParser.load() { titles = articleIndex(articles) }
        }
    }

    private func ranking(_ title: String, _ rows: [Rank], name: @escaping (String) -> String = { $0 }) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            if rows.isEmpty { Text("暂无数据").foregroundStyle(.secondary) }
            ForEach(rows) { row in
                HStack {
                    Text(name(row.name)).lineLimit(2)
                    Spacer()
                    Text(row.count.formatted()).monospacedDigit().foregroundStyle(.secondary)
                }.font(.subheadline)
            }
        }
    }
}
