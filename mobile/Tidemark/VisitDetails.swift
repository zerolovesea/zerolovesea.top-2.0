import SwiftUI

private struct Visit: Identifiable, Decodable {
    let id: Int
    let time: String
    let slug: String
    let country: String?
    let city: String?
    let language: String?
    let device: String?
    let ipPrefix: String?
    let visitor: String?

    var location: String {
        let parts = [country.map(localizedCountry), city].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? "地区未知" : parts.joined(separator: " · ")
    }

    var details: [String] {
        let deviceNames = ["mobile": "手机", "tablet": "平板", "desktop": "电脑"]
        return [device.flatMap { deviceNames[$0] }, language, ipPrefix]
            .compactMap { $0 }.filter { !$0.isEmpty }
    }
}

private struct VisitPage: Decodable {
    let items: [Visit]
    let hasMore: Bool

    static func load(_ window: VisitWindow, page: Int) async throws -> Self {
        guard let key = Bundle.main.object(forInfoDictionaryKey: "TidemarkVisitsKey") as? String,
              !key.isEmpty else {
            throw URLError(.userAuthenticationRequired)
        }
        var url = URLComponents(string: "https://zerolovesea.top/api/mobile/visits")!
        url.queryItems = [
            URLQueryItem(name: "from", value: ReadingTime.iso(window.start)),
            URLQueryItem(name: "to", value: ReadingTime.iso(window.end)),
            URLQueryItem(name: "page", value: String(page))
        ]
        var request = URLRequest(url: url.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode
        guard status == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Self.self, from: data)
    }
}

struct VisitDetailsView: View {
    @Environment(\.dismiss) private var dismiss
    let window: VisitWindow
    @State private var items: [Visit] = []
    @State private var titles: [String: Article] = [:]
    @State private var selected: Article?
    @State private var page = 1
    @State private var hasMore = false
    @State private var issue = ""
    @State private var loading = false
    @State private var loaded = false
    @State private var requestedPage: Int? = 1

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(window.label).font(.title2.weight(.semibold))
                            Text(window.dates).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .id("top")
                        .padding(.bottom, 16)
                        if loaded {
                            if items.isEmpty {
                                ContentUnavailableView("这个时段没有访问", systemImage: "tray")
                            } else {
                                ForEach(items) { item in visitRow(item) }
                                pagination
                            }
                        }
                        if loading {
                            ProgressView("读取明细…").frame(maxWidth: .infinity).padding(12)
                        }
                        if !issue.isEmpty { Text(issue).font(.footnote).foregroundStyle(.secondary).padding(.vertical, 8) }
                        if !loading && !issue.isEmpty {
                            Button("重试") { requestedPage = page }
                                .frame(minHeight: 44)
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: 720)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: page) { scroll.scrollTo("top", anchor: .top) }
            }
            .navigationTitle("访问明细")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .task {
                if let articles = try? await FeedParser.load() { titles = articleIndex(articles) }
            }
            .task(id: requestedPage) {
                guard let next = requestedPage else { return }
                await load(next)
            }
            .sheet(item: $selected) { article in
                if let url = article.url { SafariReader(url: url).ignoresSafeArea() }
            }
        }
    }

    private func visitRow(_ item: Visit) -> some View {
        let article = titles[item.slug]
        return VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack(alignment: .firstTextBaseline) {
                if let date = ReadingTime.parse(item.time) {
                    Text(readingDate(date, time: true))
                }
                Spacer(minLength: 6)
                Text(item.visitor.map { "访客 · " + $0 } ?? "访客未知")
            }
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            if let article {
                Button { selected = article } label: {
                    HStack {
                        Text(article.title).font(.headline).foregroundStyle(.primary)
                        Spacer(minLength: 8)
                        Image(systemName: "arrow.up.right").font(.caption.weight(.medium))
                            .accessibilityHidden(true)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
            } else {
                Text(item.slug).font(.headline)
            }
            Text(item.location).font(.subheadline)
            if !item.details.isEmpty {
                Text(item.details.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
            }
        }.padding(.bottom, 14)
    }

    private var pagination: some View {
        HStack {
            Button("上一页") { requestedPage = page - 1 }
                .frame(minHeight: 44).disabled(page <= 1 || loading)
            Spacer()
            Text("第 \(page) 页").font(.footnote).foregroundStyle(.secondary)
            Spacer()
            Button("下一页") { requestedPage = page + 1 }
                .frame(minHeight: 44).disabled(!hasMore || loading)
        }
    }

    @MainActor private func load(_ next: Int) async {
        loading = true
        issue = ""
        defer {
            loading = false
            requestedPage = nil
        }
        do {
            let result = try await VisitPage.load(window, page: next)
            try Task.checkCancellation()
            page = next
            items = result.items
            hasMore = result.hasMore
            loaded = true
        } catch {
            guard !Task.isCancelled else { return }
            issue = "暂时无法读取明细，请稍后重试。"
        }
    }
}
