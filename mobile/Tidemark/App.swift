import SwiftUI
import SafariServices

@main struct TidemarkApp: App {
    var body: some Scene { WindowGroup { RootView() } }
}
struct RootView: View {
    @State private var tab=0
    var body: some View {
        TabView(selection:$tab) {
            OverviewView().tabItem { Label("阅读概览",systemImage:"chart.xyaxis.line") }.tag(0)
            BlogView().tabItem { Label("博客",systemImage:"text.book.closed") }.tag(1)
            SettingsView().tabItem { Label("设置",systemImage:"gearshape") }.tag(2)
        }
        .tint(.primary)
        .onOpenURL { url in if url.scheme=="tidemark" { tab=0 } }
    }
}
struct SettingsView: View {
    var body: some View {
        NavigationStack {
            Form {
                Section("Tidemark") {
                LabeledContent("版本",value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–")
                    Link("打开博客",destination:URL(string:"https://zerolovesea.top")!)
                }
                Section {
                    Text("小组件显示最近一次成功更新的统计，刷新由 iOS 调度。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }.navigationTitle("设置")
        }
    }
}
struct Article: Identifiable {
    var title="",link="",description="",date=""
    var id: String { link }
    var url: URL? { URL(string: link) }
}
final class FeedParser: NSObject, XMLParserDelegate {
    var articles=[Article]()
    private var item: Article?
    private var field=""
    private var text=""
    func parser(_ parser: XMLParser,didStartElement name:String,namespaceURI:String?,qualifiedName:String?,attributes:[String:String]) {
        field=name;text=""
        if name=="item" { item=Article() }
    }
    func parser(_ parser: XMLParser,foundCharacters string:String) { text+=string }
    func parser(_ parser: XMLParser,didEndElement name:String,namespaceURI:String?,qualifiedName:String?) {
        guard item != nil else { return }
        switch name {
        case "title":item?.title=text
        case "link":item?.link=text
        case "description":item?.description=text
        case "pubDate":item?.date=text
        case "item":
            if let item,let url=URL(string:item.link),url.scheme=="https",url.host=="zerolovesea.top" { articles.append(item) }
            item=nil
        default:break
        }
    }
    static func load() async throws -> [Article] {
        let (data,response) = try await URLSession.shared.data(from: URL(string: "https://zerolovesea.top/rss.xml")!)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let delegate = FeedParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else { throw URLError(.cannotParseResponse) }
        return delegate.articles
    }

}
func articleIndex(_ articles: [Article]) -> [String: Article] {
    Dictionary(articles.compactMap { article in
        article.url.map { ($0.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")), article) }
    }, uniquingKeysWith: { first, _ in first })
}

func localizedCountry(_ code: String) -> String {
    Locale(identifier: "zh_CN").localizedString(forRegionCode: code) ?? code
}

struct BlogView: View {
    @State private var articles=[Article]()
    @State private var query=""
    @State private var error=""
    @State private var selected: Article?
    var body: some View {
        NavigationStack {
            List {
                if !error.isEmpty { Text(error).foregroundStyle(.secondary) }
                ForEach(articles.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.description.localizedCaseInsensitiveContains(query) }) { article in
                    Button { selected=article } label: {
                        VStack(alignment:.leading,spacing:8) {
                            Text(article.title).font(.headline).foregroundStyle(.primary)
                            Text(article.description).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                        }.padding(.vertical,6)
                    }
                }
            }
            .listStyle(.plain).navigationTitle("博客").searchable(text:$query,prompt:"搜索文章和随想")
            .task { await load() }.refreshable { await load() }
            .sheet(item:$selected) { article in if let url=URL(string:article.link) { SafariReader(url:url).ignoresSafeArea() } }
        }
    }
    @MainActor private func load() async {
        do {
            articles = try await FeedParser.load()
            error = ""
        } catch {
            if !Task.isCancelled { self.error = "博客暂时无法加载，下拉重试。" }
        }
    }
}
struct SafariReader: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context:Context) -> SFSafariViewController { SFSafariViewController(url:url) }
    func updateUIViewController(_ controller:SFSafariViewController,context:Context) {}
}
