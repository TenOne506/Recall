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
        if CommandLine.arguments.contains("--online") {
            try desk.add(.remote(URL(string: "https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf")!), title: "Web PDF", to: desk.group.id)
            await book.open(desk.current!, in: desk)
            print("Remote PDFKit: \(book.count) pages, \(book.error ?? "OK")")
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
