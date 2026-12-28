import SwiftUI
import PDFKit
import WebKit

struct Host<V: NSView>: NSViewRepresentable {
    let view: V
    func makeNSView(context: Context) -> V { view }
    func updateNSView(_ nsView: V, context: Context) {}
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: V, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 400))
    }
}

struct Tool: View {
    var icon: String
    var title: String
    var action: () -> Void
    @State private var hover = false
    init(_ icon: String, _ title: String, _ action: @escaping () -> Void) {
        self.icon = icon; self.title = title; self.action = action
    }
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .medium))
                .frame(width: 26, height: 26)
                .background(hover ? Color.secondary.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(title).accessibilityLabel(title).onHover { hover = $0 }
    }
}

struct Failure: View {
    var text: String
    var retry: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.circle").font(.title)
            Text(text).multilineTextAlignment(.center).textSelection(.enabled)
            Button("重试", action: retry)
        }.foregroundStyle(.secondary).frame(maxWidth: 380).padding()
    }
}

final class Pages: PDFView {
    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            if event.keyCode == 123 { goToPreviousPage(nil); return }
            if event.keyCode == 124 { goToNextPage(nil); return }
        }
        super.keyDown(with: event)
    }
}

@MainActor
final class Book: ObservableObject {
    let view = Pages(frame: NSRect(x: 0, y: 0, width: 660, height: 700))
    @Published var count = 0
    @Published var error: String?
    @Published var zoom = 100
    @Published var locked = false
    private var key: UUID?
    private weak var desk: Desk?
    init() {
        view.displayMode = .singlePage
        view.autoScales = true
        view.backgroundColor = NSColor.windowBackgroundColor
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: .PDFViewPageChanged, object: view)
    }
    @objc private func moved() {
        guard count != 0, let key, let doc = view.document, let p = view.currentPage else { return }
        let index = doc.index(for: p)
        guard index >= 0, index < doc.pageCount else { return }
        desk?.progress(key, page: index + 1, count: doc.pageCount)
    }
    var outline: PDFOutline? {
        guard count > 0, let root = view.document?.outlineRoot, root.numberOfChildren > 0 else { return nil }
        return root
    }
    func target(_ node: PDFOutline) -> (destination: PDFDestination, page: Int)? {
        // PDFKit resolves direct destinations and local GoTo actions. Never execute
        // arbitrary actions (e.g. launch a file or visit a URL) from a bookmark.
        guard let doc = view.document, let destination = node.destination,
              let page = destination.page, page.document === doc else { return nil }
        let index = doc.index(for: page)
        guard index >= 0, index < count else { return nil }
        return (destination, index + 1)
    }
    func follow(_ node: PDFOutline) {
        guard let target = target(node) else { return }
        view.go(to: target.destination)
        moved()
    }
    func jump(_ number: Int) {
        guard count > 0, let p = view.document?.page(at: min(count, max(1, number)) - 1) else { return }
        view.go(to: p); moved()
    }
    func scale(_ percent: Int) {
        zoom = min(500, max(35, percent))
        if zoom == 100 { view.autoScales = true }
        else {
            view.autoScales = false
            view.scaleFactor = view.scaleFactorForSizeToFit * CGFloat(zoom) / 100
        }
    }
    func open(_ item: Entry, in desk: Desk) async {
        key = item.id; self.desk = desk
        count = 0; locked = false; error = nil; view.document = nil
        do {
            guard let url = item.source.url else { throw Problem("未找到 PDF 文件。") }
            let doc: PDFDocument?
            if url.isFileURL {
                guard FileManager.default.isReadableFile(atPath: url.path) else { throw Problem("无法读取原 PDF，请检查文件位置和权限。") }
                doc = PDFDocument(url: url)
            } else {
                let (tmp, response) = try await URLSession.shared.download(from: url)
                defer { try? FileManager.default.removeItem(at: tmp) }
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                      let final = http.url, Link.parse(final.absoluteString) != nil else {
                    throw Problem("下载失败，请确认这是可公开访问的 PDF 直链。")
                }
                let bytes = try tmp.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard bytes <= 300 * 1024 * 1024 else { throw Problem("文件大于 300 MB，请下载后作为本地 PDF 添加。") }
                let data = try Data(contentsOf: tmp, options: .mappedIfSafe)
                guard data.prefix(1024).range(of: Data("%PDF-".utf8)) != nil else {
                    throw Problem("地址返回的内容不是 PDF。若需登录，请用「网页」方式添加。")
                }
                doc = PDFDocument(data: data)
            }
            guard !Task.isCancelled, let doc else { throw Problem("无法解析此 PDF。") }
            view.document = doc
            if doc.isLocked { locked = true; return }
            try ready()
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
    func ready() throws {
        guard let doc = view.document, doc.pageCount > 0 else { throw Problem("这份 PDF 没有可读页面。") }
        let target = desk?.current?.page ?? 1
        locked = false; count = doc.pageCount; scale(100); jump(target)
        if target > count { desk?.message = "文档页数已变化，已定位到最后一页。" }
    }
}

private struct OutlineRows: View {
    let parent: PDFOutline
    let book: Book
    @Binding var expanded: Set<PDFOutline>
    @Binding var presented: Bool

    var body: some View {
        ForEach(0..<parent.numberOfChildren, id: \.self) { i in
            if let node = parent.child(at: i) {
                let branch = node.numberOfChildren > 0
                let open = expanded.contains(node)
                let target = book.target(node)
                let title = node.label?.clean ?? ""
                HStack(spacing: 2) {
                    if branch {
                        Tool(open ? "chevron.down" : "chevron.right", open ? "收起" : "展开") { toggle(node) }
                    } else { Color.clear.frame(width: 26, height: 26) }
                    Button {
                        if target != nil { book.follow(node); presented = false }
                        else if branch { toggle(node) }
                    } label: {
                        HStack {
                            Text(title.isEmpty ? "未命名书签" : title).multilineTextAlignment(.leading)
                            Spacer()
                            if let target { Text("\(target.page)").monospacedDigit().foregroundStyle(.secondary) }
                        }.padding(.vertical, 5).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(target == nil && !branch)
                    .help(target.map { "前往第 \($0.page) 页" } ?? (branch ? "展开或收起" : "无有效文档内目标"))
                }
                if branch && open {
                    OutlineRows(parent: node, book: book, expanded: $expanded, presented: $presented)
                        .padding(.leading, 15)
                }
            }
        }
    }
    private func toggle(_ node: PDFOutline) {
        if !expanded.insert(node).inserted { expanded.remove(node) }
    }
}

struct PDFReader: View {
    @EnvironmentObject var desk: Desk
    let item: Entry
    @StateObject private var book = Book()
    @State private var input = ""
    @State private var password = ""
    @State private var attempt = 0
    @State private var contents = false
    @State private var expanded = Set<PDFOutline>()
    var bookmarks: some View {
        Button { contents.toggle() } label: {
            Label("书签", systemImage: "list.bullet.indent").fixedSize()
        }.buttonStyle(.link).help("查看 PDF 自带书签（章节大纲）")
        .popover(isPresented: $contents, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text("PDF 书签").font(.headline)
                Divider()
                if let root = book.outline {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            OutlineRows(parent: root, book: book, expanded: $expanded, presented: $contents)
                        }
                    }.frame(height: 350)
                } else {
                    Text("未发现内嵌书签。正文中的目录页不属于 PDF 书签，可输入页码跳转。")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(16).frame(width: 350)
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                Tool("chevron.up", "上一页") { book.jump(item.page-1) }.disabled(item.page <= 1)
                TextField("页", text: $input).multilineTextAlignment(.center).frame(width: 46)
                    .onSubmit { book.jump(Int(input) ?? item.page); input = "\(book.view.currentPage?.pageRef?.pageNumber ?? item.page)" }
                    .onChange(of: item.page, initial: true) { _, v in input = "\(v)" }
                Text("/ \(book.count)").monospacedDigit()
                Tool("chevron.down", "下一页") { book.jump(item.page+1) }.disabled(item.page >= book.count)
                Spacer(minLength: 1)
                bookmarks
                Spacer(minLength: 1)
                Tool("minus", "缩小") { book.scale(book.zoom-15) }
                Button("\(book.zoom)%") { book.scale(100) }.buttonStyle(.plain).help("适合窗口")
                Tool("plus", "放大") { book.scale(book.zoom+15) }
            }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 12).frame(height: 42).disabled(book.count == 0)
            Divider()
            ZStack {
                Host(view: book.view)
                if let error = book.error { Failure(text: error) { attempt += 1 } }
                else if book.locked {
                    VStack {
                        SecureField("PDF 打开密码", text: $password).frame(width: 180)
                        Button("打开") {
                            defer { password = "" }
                            guard book.view.document?.unlock(withPassword: password) == true else { desk.message = "密码错误。"; return }
                            do { try book.ready() } catch { book.error = error.localizedDescription }
                        }
                    }.padding().background(.regularMaterial)
                } else if book.count == 0 { ProgressView("正在打开 PDF…") }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                if book.count > 0 {
                    Label("记住阅读位置 · 第 \(item.page) 页", systemImage: "clock")
                    ProgressView(value: min(1, Double(item.page) / Double(book.count))).frame(width: 56)
                }
                Spacer()
                Text(item.source == .sample ? "内置讲义" : item.source.url?.isFileURL == true ? "本地 PDF" : "在线 PDF")
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14).frame(height: 30)
        }
        .task(id: attempt) { await book.open(item, in: desk) }
        .onChange(of: desk.navigation) { _, _ in book.jump(desk.current?.page ?? 1) }
    }
}

@MainActor
final class Browser: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    let view = WKWebView()
    @Published var location: URL?
    @Published var loading = false
    @Published var error: String?
    private var watch: NSKeyValueObservation?
    override init() {
        super.init()
        view.navigationDelegate = self; view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        watch = view.observe(\.url, options: [.new]) { [weak self] web, _ in
            let url = web.url
            DispatchQueue.main.async { self?.location = url }
        }
    }
    func open(_ url: URL) {
        guard Link.parse(url.absoluteString) != nil else { return }
        error = nil; loading = true; view.load(URLRequest(url: url))
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        let ok = Link.parse(url.absoluteString) != nil || url.absoluteString == "about:blank" || url.scheme == "blob" || (action.targetFrame?.isMainFrame == false && url.scheme == "data")
        decisionHandler(ok ? .allow : .cancel)
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.targetFrame == nil, let url = action.request.url, Link.parse(url.absoluteString) != nil { webView.load(action.request) }
        return nil
    }
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { loading = true; error = nil }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loading = false }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError failure: Error) {
        guard (failure as NSError).code != NSURLErrorCancelled else { return }
        loading = false; error = failure.localizedDescription
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError failure: Error) {
        self.webView(webView, didFailProvisionalNavigation: navigation, withError: failure)
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { loading = false; error = "网页进程已停止，请重试。" }
}

struct WebReader: View {
    let url: URL
    @EnvironmentObject var desk: Desk
    @StateObject private var browser = Browser()
    // Resolve old saved /preview entries at open time without rewriting the library.
    private var home: URL { Link.drive(url) ?? url }
    private var location: URL { browser.location ?? home }
    private var compact: Bool { location.lastPathComponent == "preview" && Link.drive(location) != nil }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Tool("chevron.left", "网页后退") { browser.view.goBack() }.disabled(!browser.view.canGoBack)
                Tool("chevron.right", "网页前进") { browser.view.goForward() }.disabled(!browser.view.canGoForward)
                Tool("arrow.clockwise", "重新载入") { browser.open(location) }
                Tool("house", "返回资料原址") { browser.open(home) }
                Text(location.absoluteString).foregroundStyle(.secondary).lineLimit(1)
                    .truncationMode(.tail).textSelection(.enabled).font(.callout)
                Spacer()
                if browser.loading { ProgressView().controlSize(.small) }
                if let alternate = Link.drive(url, compact: !compact) {
                    Button(compact ? "完整查看器" : "精简预览") { browser.open(alternate) }
                        .controlSize(.small).fixedSize().help("切换会重新加载。仅完整查看器提供大纲入口。")
                }
                Tool("safari", "在默认浏览器打开") { NSWorkspace.shared.open(location) }
            }.padding(.horizontal, 10).frame(height: 42)
            Divider()
            ZStack {
                Host(view: browser.view)
                if let error = browser.error { Failure(text: error) { browser.open(home) }.background(.regularMaterial) }
            }
            Divider()
            HStack {
                if Link.drive(url) != nil {
                    Label(compact ? "精简预览无大纲，请切回完整查看器" : "书签：View → Show → Outline", systemImage: "list.bullet")
                        .help("也可点 Drive 页面左侧的列表图标。窗口较窄时，先点网页左下角展开导航栏。")
                    Spacer()
                    Text("在线 · 不跟踪页码")
                } else {
                    Label("内置浏览 · 原站网页", systemImage: "globe")
                    Spacer()
                    Text(url.host ?? "").lineLimit(1)
                }
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14).frame(height: 30)
        }.onAppear { browser.open(home) }
        .onChange(of: desk.navigation) { _, _ in browser.open(home) }
        .onDisappear { browser.view.stopLoading() }
    }
}
