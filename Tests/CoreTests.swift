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
        let base = "https://drive.google.com/file/d/DEMO_id-31/"
        let query = "?usp=share&resourcekey=x%2By&foo=1&foo=2#page=5"
        let viewer = Link.parse(base + "view" + query)!
        let preview = Link.parse(base + "preview" + query)!
        for route in ["edit", "view", "preview"] {
            let url = Link.parse(base + route + query)!
            try expect(Link.source(url, mode: "自动") == .web(viewer), "Drive full viewer")
            try expect(Link.drive(url, compact: true) == preview, "Drive compact preview")
        }
        try expect(Link.drive(Link.parse("https://drive.google.com/open?id=DEMO_id-31&resourcekey=x")!)?.path == viewer.path, "Drive open")
        try expect(Link.drive(Link.parse("https://example.org/file/d/demo/edit")!) == nil, "non-Drive link rewritten")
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
        try testGroups(in: temp, preview: preview, viewer: viewer)
    }

    static func testGroups(in temp: URL, preview: URL, viewer: URL) throws {
        let fm = FileManager.default
        let state = temp.appendingPathComponent("groups.json")
        let desk = Desk(store: state, notesBase: temp.appendingPathComponent("groups"))
        let source = desk.group.id, target = desk.space.groups[1].id
        let sample = desk.current!.id
        desk.progress(sample, page: 3, count: 3)
        let citation = desk.current!.citation
        let before = desk.folder
        let after = Vault(root: desk.space.root, group: desk.space.groups[1].name)
        let existing = try after.save(title: desk.current!.name, file: nil, expected: nil, text: "keep")
        try desk.add(.web(preview), title: "旧网址", to: source)
        let driveID = desk.current!.id
        desk.progress(driveID, page: 5, count: 100)
        try expect(desk.current!.pages == 0 && !desk.current!.citation.contains("#page"), "web progress")
        desk.fold(source); desk.fold(target)
        let snapshot = desk.library
        for invalid in [nil, source, UUID()] {
            try expect((try? desk.removeGroup(source, movingTo: invalid)) == nil && desk.library == snapshot, "invalid group target")
        }
        desk.openNotes(sample)
        desk.update(citation, for: sample)
        desk.toggleClock()
        let trail = desk.trail
        try desk.removeGroup(source, movingTo: target)
        try expect(desk.group.id == target && !desk.group.folded && desk.space.groups.count == 1, "group move")
        try expect(desk.current!.id == driveID && desk.trail == trail && desk.runningSince != nil, "lost active entry or timer")
        desk.pause()
        try expect(desk.pin == sample && desk.text == citation && !desk.dirty && desk.note.page == 3, "lost pinned edit")
        try expect(try after.load(existing.file) == "keep" && before.load(existing.file) == citation, "overwrote existing or source file")
        try expect(try after.load(desk.note.note!) == citation && desk.note.note != existing.file, "collision copy")
        let restored = Desk(store: state, notesBase: temp)
        try expect(restored.library == desk.library && restored.current!.session > 0, "group restart")
        try expect(restored.current!.source == .web(preview) && Link.drive(restored.current!.source.url!) == viewer, "legacy Drive source")
        restored.select(sample, page: 3, citing: true)
        try expect(restored.current!.citation == citation, "broken citation")
        try expect((try? restored.removeGroup(target)) == nil, "deleted final group")
        try restored.editGroup(nil, title: "空组")
        let empty = restored.space.groups.last!.id
        try restored.removeGroup(empty)
        try expect(Desk(store: state, notesBase: temp).space.groups.map(\.id) == [target], "empty group restart")

        try restored.editGroup(nil, title: "不可写")
        let blocked = restored.space.groups.last!.id
        try fm.createSymbolicLink(at: restored.space.root.appendingPathComponent("不可写"), withDestinationURL: after.folder)
        let original = restored.library
        try expect((try? restored.removeGroup(target, movingTo: blocked)) == nil, "unsafe migration")
        try expect(restored.library == original && Desk(store: state, notesBase: temp).library == original, "migration rollback")
        // A directory in place of the index forces the atomic metadata write to fail.
        try fm.moveItem(at: state, to: temp.appendingPathComponent("saved.json"))
        try fm.createDirectory(at: state, withIntermediateDirectories: false)
        try expect((try? restored.removeGroup(blocked)) == nil && restored.library == original, "metadata rollback")
        print("PASS group removal, legacy Drive, pin, timer, citations, collision, restart and failure rollback")
    }
}
