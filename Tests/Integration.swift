import AppKit
import PDFKit
import WebKit

@main @MainActor
struct Integration {
    static func wait(_ seconds: Int, until condition: () async throws -> Bool) async -> Bool {
        for _ in 0..<(seconds * 4) {
            if (try? await condition()) == true { return true }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return false
    }

    static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.finishLaunching()
        let window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 920, height: 700),
                              styleMask: [.titled,.resizable,.closable], backing: .buffered, defer: false)
        window.makeKeyAndOrderFront(nil)
        let preview = Renderer()
        window.contentView = preview.view
        var jumped = false
        let item = Entry(name: "引用测试", source: .sample, page: 2)
        preview.jump = { id, page in jumped = id == item.id && page == 2 }
        preview.render("# 测试\n\n**知识** $\\alpha_i$\n\n$$\nZ=\\frac{a}{b}\n$$\n\n\(item.citation)\n\n<script>alert(0)</script>")
        let rendered = await wait(12) {
            try await preview.view.evaluateJavaScript("""
            document.querySelectorAll('.katex').length === 2 && !!document.querySelector('.katex-display') &&
            !!document.querySelector('#note strong') && !!document.querySelector('.cite') && !document.querySelector('#note script')
            """) as? Bool == true
        }
        guard rendered else { throw Problem("Markdown + KaTeX rendering failed") }
        _ = try await preview.view.evaluateJavaScript("document.querySelector('.cite').click()")
        let didJump = await wait(3) { jumped }
        guard didJump else { throw Problem("Preview link failed") }
        print("PASS Markdown, inline and block KaTeX, HTML escaping, citation navigation")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let desk = Desk(store: root.appendingPathComponent("test.json"), notesBase: root)
        let book = Book()
        window.contentView = book.view
        guard let pdf = Bundle.main.url(forResource: "Normal", withExtension: "pdf") else { throw Problem("Missing sample PDF") }
        try desk.add(.local(pdf), title: "Local", to: desk.group.id)
        await book.open(desk.current!, in: desk)
        book.jump(2)
        guard book.count >= 2 && desk.current?.page == 2 else { throw Problem("Local PDF page 2") }
        print("PASS local PDFKit, page 2 of \(book.count)")
        guard let lecture = book.outline?.child(at: 0), lecture.numberOfChildren == 3,
              let section = lecture.child(at: 2), book.target(section)?.page == 3 else { throw Problem("Embedded outline") }
        book.follow(section)
        guard desk.current?.page == 3, book.view.currentPage === book.view.document?.page(at: 2) else {
            throw Problem("Outline page navigation")
        }
        let restored = Desk(store: root.appendingPathComponent("test.json"), notesBase: root)
        await book.open(restored.current!, in: restored)
        guard book.view.currentPage === book.view.document?.page(at: 2),
              book.target(section) == nil, book.outline != nil else { throw Problem("Restart or stale destination") }
        let external = PDFOutline()
        external.action = PDFActionURL(url: URL(string: "https://example.org/")!)
        guard book.target(external) == nil else { throw Problem("External action accepted") }
        let plain = PDFDocument()
        plain.insert(PDFPage(), at: 0)
        let path = root.appendingPathComponent("plain.pdf")
        guard plain.write(to: path) else { throw Problem("Plain PDF fixture") }
        try desk.add(.local(path), title: "No bookmarks", to: desk.group.id)
        await book.open(desk.current!, in: desk)
        guard book.count == 1 && book.outline == nil else { throw Problem("Invented or leaked outline") }
        print("PASS PDF outline hierarchy, destination jump, restart, invalid action and no-outline state")
        if CommandLine.arguments.contains("--online") {
            try desk.add(.remote(URL(string: "https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf")!), title: "Web PDF", to: desk.group.id)
            await book.open(desk.current!, in: desk)
            guard book.count > 0 else { throw Problem(book.error ?? "Remote PDF not loaded") }
            print("PASS remote PDFKit: \(book.count) pages")
            for raw in CommandLine.arguments.dropFirst(2) {
                guard let u = Link.parse(raw) else { continue }
                let browser = Browser()
                window.contentView = browser.view
                browser.open(Link.drive(u) ?? u)
                var details = ""
                let ok = await wait(30) {
                    let result = try await browser.view.evaluateJavaScript("""
                    JSON.stringify({ title:document.title.slice(0,100), text:(document.body?.innerText ?? '').trim().slice(0,180),
                        images: Array.from(document.images).filter(im=>im.complete && im.naturalWidth>240).length,
                        canvas:document.querySelectorAll('canvas').length })
                    """) as? String ?? ""
                    details = result
                    if browser.error != nil { return true }
                    if Link.drive(u) != nil { return !result.contains("\"images\":0") || !result.contains("\"canvas\":0") }
                    return result.contains("题目描述") || result.contains("Example Domain") || result.contains("示例")
                }
                print("\(u.host ?? "") \(ok ? "loaded" : "inspect") \(details) \(browser.error ?? "")")
                browser.view.stopLoading()
            }
        }
        print("Integration run finished")
        window.orderOut(nil)
    }
}
