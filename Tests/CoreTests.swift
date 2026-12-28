import Foundation

@main @MainActor
struct CoreTests {
    static func expect(_ condition: @autoclosure () throws -> Bool, _ reason: String) throws {
        if try !condition() { throw Problem(reason) }
    }
    static func main() async throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: temp) }
        let folder = Vault(root: temp, group: "测试")
        let first = try folder.save(title: "讲义", file: nil, expected: nil, text: "existing")
        let second = try folder.save(title: "讲义", file: nil, expected: nil, text: "mine")
        try expect(first.file != second.file, "duplicate filename")
        try expect(try folder.load(first.file) == "existing", "clobbered existing file")
        let updated = try folder.save(title: "讲义", file: second.file, expected: "mine", text: "new")
        try expect(updated.file == second.file && updated.warning == nil, "in-place save")
        try "outside".write(to: folder.folder.appendingPathComponent(second.file), atomically: true, encoding: .utf8)
        let conflict = try folder.save(title: "讲义", file: second.file, expected: "new", text: "local")
        try expect(conflict.warning != nil && conflict.file != second.file, "conflict missing")
        try expect(try folder.load(second.file) == "outside", "overwrote external changes")
        try expect(try folder.load(conflict.file) == "local", "lost local draft")
        try fm.createSymbolicLink(at: temp.appendingPathComponent("alias"), withDestinationURL: folder.folder)
        let alias = Vault(root: temp, group: "alias")
        try expect((try? alias.load(first.file)) == nil, "followed folder symlink")
        try fm.createSymbolicLink(at: folder.folder.appendingPathComponent("link.md"), withDestinationURL: folder.folder.appendingPathComponent(first.file))
        try expect((try? folder.load("link.md")) == nil && (try? folder.load("../讲义.md")) == nil, "unsafe filename")
        print("PASS exclusive create, edit, external conflict, symlink and traversal protection")

        try expect(Link.parse("file:///invalid.pdf") == nil && Link.parse("https://u:p@example.com") == nil, "URL restrictions")
        let drive = Link.parse("https://drive.google.com/file/d/DEMO_id-31/edit?usp=share&resourcekey=x")!
        try expect(Link.drive(drive)?.absoluteString == "https://drive.google.com/file/d/DEMO_id-31/preview?resourcekey=x", "Drive route")
        try expect(Link.source(Link.parse("https://example.org/A.PDF?x=1")!, mode: "自动").pdf, "URL PDF")
        let json = temp.appendingPathComponent("state.json")
        let desk = Desk(store: json, notesBase: temp.appendingPathComponent("初始"))
        let original = desk.current!.id
        desk.progress(original, page: 2, count: 3)
        desk.openNotes()
        let citation = desk.current!.citation
        desk.update(citation, for: original)
        try expect(desk.flush(), desk.message ?? "save")
        desk.openNotes(original)
        desk.toggleClock()
        try await Task.sleep(nanoseconds: 100_000_000)
        try desk.add(.web(Link.parse("https://example.com")!), title: "网址", to: desk.group.id)
        try expect(desk.owner == original && desk.text == citation, "pin did not follow")
        try expect(desk.runningSince == nil && desk.space.total >= 0.09 && desk.current!.session == 0, "pause on switch")
        desk.select(original, page: 2, citing: true)
        let elapsed = desk.space.total
        desk.pause(finish: true)
        try expect(desk.space.total == elapsed && desk.current!.session == 0, "end session")
        let secondGroup = desk.space.groups[1].id
        try desk.editItem(original, title: "新标题", to: secondGroup)
        try desk.editGroup(secondGroup, title: "新分组")
        try desk.setRoot(temp.appendingPathComponent("我的笔记"))
        try expect(try desk.folder.load(desk.note.note!) == citation && desk.folder.group == "新分组", "migration")
        desk.toggleClock(); desk.switchTo(1)
        try expect(desk.runningSince == nil && desk.space.total == 0, "workspace timer")
        try desk.workspace("另一个工作区", new: true)
        try desk.add(.markdown, title: "笔记", to: desk.group.id)
        desk.update("# 内容", for: desk.owner)
        desk.switchTo(0)
        let restored = Desk(store: json, notesBase: temp)
        try expect(restored.library == desk.library && restored.current?.page == 2, "restart")
        restored.openNotes()
        try expect(restored.text == citation && restored.folder.group == "新分组", "citation or note not persisted")
        restored.switchTo(2)
        try expect(restored.text == "# 内容", "standalone markdown")
        let noteID = restored.owner
        restored.openNotes(restored.space.scratch.id)
        restored.closeNotes()
        try restored.add(.web(Link.parse("https://example.org")!), title: "网页", to: restored.group.id)
        let webID = restored.current!.id
        restored.select(noteID)
        restored.openNotes(restored.space.scratch.id)
        restored.closeNotes()
        restored.select(webID, citing: true)
        try expect(restored.owner == noteID && restored.text == "# 内容", "hidden note not restored by citation")
        print("PASS Drive, URL PDF, page restoration, notes, pin, timer, move, rename, copy, workspace restart")
    }
}
