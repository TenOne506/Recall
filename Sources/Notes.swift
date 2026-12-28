import SwiftUI
import WebKit

@MainActor
final class Renderer: NSObject, ObservableObject, WKNavigationDelegate {
    let view: WKWebView
    private var loaded = false
    private var pending: DispatchWorkItem?
    private(set) var document = ""
    var jump: ((UUID, Int?) -> Void)?
    var link: ((URL) -> Void)?
    @Published var failed = false
    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        view = WKWebView(frame: .zero, configuration: config)
        super.init()
        view.navigationDelegate = self
        if let file = Bundle.main.url(forResource: "preview", withExtension: "html") {
            view.loadFileURL(file, allowingReadAccessTo: file.deletingLastPathComponent())
        } else { failed = true }
    }
    func render(_ text: String) {
        document = text
        pending?.cancel()
        guard loaded else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.view.callAsyncJavaScript("window.showNote(text)", arguments: ["text": self.document],
                in: nil, in: .page) { [weak self] result in
                    if case .failure = result { self?.failed = true }
                }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded = true; render(document) }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let u = action.request.url else { decisionHandler(.cancel); return }
        if action.navigationType == .other && u.isFileURL && !loaded { decisionHandler(.allow); return }
        decisionHandler(.cancel)
        guard action.navigationType == .linkActivated else { return }
        if u.scheme == "recall", u.host == "source", let id = UUID(uuidString: u.lastPathComponent) {
            let p = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first?.value.flatMap(Int.init) ?? 0
            jump?(id, p > 0 ? p : nil)
        } else if Link.parse(u.absoluteString) != nil { link?(u) }
    }
}

struct Preview: View {
    @EnvironmentObject var desk: Desk
    @StateObject private var renderer = Renderer()
    var content: String
    var body: some View {
        Group {
            if renderer.failed { ScrollView { Text(content).textSelection(.enabled).padding() } }
            else { Host(view: renderer.view) }
        }
        .onAppear { [desk] in
            renderer.jump = { [weak desk] id, page in desk?.select(id, page: page, citing: true) }
            renderer.link = { [weak desk] url in desk?.address = url; desk?.present(.link) }
        }
        .onChange(of: content, initial: true) { _, next in renderer.render(next) }
    }
}

@MainActor
final class Typist: NSObject, ObservableObject, NSTextViewDelegate {
    weak var editor: NSTextView?
    weak var desk: Desk?
    var owner: UUID?
    func textDidChange(_ notification: Notification) {
        if let editor, let owner { desk?.update(editor.string, for: owner) }
    }
    func insert(_ block: Bool, citation: String? = nil) {
        guard let editor, let desk, desk.owner == owner else { return }
        let range = editor.selectedRange()
        let selected = (editor.string as NSString).substring(with: range)
        if let citation {
            let dest = NSRange(location: NSMaxRange(range), length: 0)
            editor.insertText("\n" + citation + "\n", replacementRange: dest)
        } else {
            let value = selected.isEmpty ? (block ? "\\frac{a}{b}" : "x_i") : selected
            let before = block ? "\n\n$$\n" : "$", after = block ? "\n$$\n" : "$"
            editor.insertText(before + value + after, replacementRange: range)
            editor.setSelectedRange(NSRange(location: range.location + before.utf16.count, length: value.utf16.count))
        }
        editor.window?.makeFirstResponder(editor)
        editor.scrollRangeToVisible(editor.selectedRange())
    }
}

struct Editor: NSViewRepresentable {
    @EnvironmentObject var desk: Desk
    let typist: Typist
    let owner: UUID
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let text = scroll.documentView as! NSTextView
        text.isRichText = false; text.allowsUndo = true; text.importsGraphics = false
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isContinuousSpellCheckingEnabled = false
        text.textContainerInset = NSSize(width: 12, height: 15)
        text.font = .monospacedSystemFont(ofSize: 13.5, weight: .regular)
        let style = NSMutableParagraphStyle(); style.lineSpacing = 5
        text.defaultParagraphStyle = style
        text.typingAttributes[.paragraphStyle] = style
        text.string = desk.text
        text.setSelectedRange(NSRange(location: text.string.utf16.count, length: 0))
        typist.owner = owner; typist.desk = desk; typist.editor = text
        text.delegate = typist
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? NSTextView, owner == desk.owner, !editor.hasMarkedText(),
              editor.string != desk.text else { return }
        editor.string = desk.text; editor.undoManager?.removeAllActions(withTarget: editor)
    }
}

struct Notebook: View {
    @EnvironmentObject var desk: Desk
    @StateObject private var typist = Typist()
    private var filename: String { desk.note.note ?? (desk.note.name.leaf + ".md") }
    private var path: String { (desk.folder.group.map { "\($0)/" } ?? "") + filename }
    func cite(_ item: Entry) {
        if desk.mode == "预览" {
            desk.update(desk.text + "\n" + item.citation + "\n", for: desk.owner)
        } else { typist.insert(false, citation: item.citation) }
        desk.mode = "实时"
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: desk.pin == nil ? "square.and.pencil" : "pin.fill").foregroundStyle(.secondary)
                Menu {
                    Button("跟随当前资料") { desk.openNotes() }
                    if let current = desk.current { Button("固定当前 · \(current.name)") { desk.openNotes(current.id) } }
                    Divider()
                    ForEach(desk.notes) { note in
                        Button("固定 · \(note.note ?? note.name)") { desk.openNotes(note.id) }
                    }
                } label: { Text((desk.pin == nil ? "跟随 · " : "固定 · ") + desk.note.name).lineLimit(1) }
                .menuStyle(.borderlessButton).frame(maxWidth: .infinity)
                Tool("info.circle", "笔记语法") { desk.present(.help) }
                Tool("xmark", "收起笔记") { desk.closeNotes() }
            }.padding(.horizontal, 12).frame(height: 42)
            Divider()
            HStack {
                Button { desk.present(.vault) } label: {
                    Label(path, systemImage: "folder").lineLimit(1).truncationMode(.middle)
                }.buttonStyle(.plain).foregroundStyle(.secondary).help(desk.folder.folder.appendingPathComponent(filename).path)
                Spacer()
                if let item = desk.current, item.id != desk.owner || item.source != .markdown {
                    Button { cite(item) } label: {
                        Label(item.source.pdf ? "引用第 \(item.page) 页" : "引用来源", systemImage: "mappin.and.ellipse")
                    }.buttonStyle(.link).fixedSize().disabled(desk.readError != nil || (item.source.pdf && item.pages == 0))
                }
            }.font(.callout).padding(.horizontal, 14).frame(height: 32)
            Divider()
            HStack {
                Picker("", selection: $desk.mode) {
                    ForEach(["编辑","实时","预览"], id: \.self) { Text($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 158)
                Spacer()
                if desk.mode != "预览" && desk.readError == nil {
                    Button("$ 行内") { typist.insert(false) }.buttonStyle(.plain)
                    Button("$$ 块") { typist.insert(true) }.buttonStyle(.plain)
                }
            }.font(.callout).padding(.horizontal, 12).frame(height: 42)
            Divider()
            if let error = desk.readError {
                Spacer(); Failure(text: error) { desk.load() }; Spacer()
            } else {
                if desk.mode != "预览" { Editor(typist: typist, owner: desk.owner).id(desk.owner).frame(maxHeight: .infinity) }
                if desk.mode == "实时" { Divider() }
                if desk.mode != "编辑" { Preview(content: desk.text).id(desk.owner).frame(maxHeight: .infinity) }
            }
            Divider()
            HStack {
                Text(desk.readError != nil ? "只读" : desk.dirty ? "待保存…" : desk.note.note == nil ? "编辑后自动创建 · ⌘S 保存" : "已保存到本地")
                Spacer()
                Text("\(desk.text.count) 字")
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14).frame(height: 30)
        }.background(Color(nsColor: .textBackgroundColor))
    }
}
