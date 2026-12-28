import SwiftUI
import AppKit

@MainActor
final class Desk: ObservableObject {
    @Published private(set) var library: Library
    @Published var showSide = true
    @Published var showNotes = false
    @Published var mode = "实时"
    @Published var pin: UUID?
    @Published var text = ""
    @Published var dirty = false
    @Published var readError: String?
    @Published var message: String?
    @Published var runningSince: TimeInterval?
    @Published var navigation = UUID()
    @Published var address: URL?
    @Published var sheet: Panel?
    @Published var chosen: UUID?
    var trail = [UUID]()
    var position = -1
    private var baseline: String?
    private var pending: DispatchWorkItem?
    private var checkpoint: Timer?
    private let stateURL: URL
    private var locked = false
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    var live: TimeInterval { runningSince.map { max(0, now - $0) } ?? 0 }
    var space: Space { library.active }
    var current: Entry? { space.current }
    var group: SectionGroup { space.group(space.selected) ?? space.groups[0] }
    var owner: UUID { pin ?? space.selected ?? space.scratch.id }
    var note: Entry { space.entry(owner) ?? space.scratch }
    var notes: [Entry] { [space.scratch] + space.entries.filter { $0.note != nil || $0.source == .markdown } }
    var folder: Vault { space.vault(owner) }
    var defaultBase: URL
    var metadataOK = true

    init(store: URL? = nil, notesBase: URL? = nil) {
        let fm = FileManager.default
        defaultBase = notesBase ?? fm.urls(for: .documentDirectory, in: .userDomainMask)[0].resolvingSymlinksInPath().appendingPathComponent("知返")
        stateURL = store ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Recall/library.json")
        library = Library.initial(base: defaultBase)
        if fm.fileExists(atPath: stateURL.path) {
            do {
                let saved = try JSONDecoder().decode(Library.self, from: Data(contentsOf: stateURL))
                guard saved.spaces.indices.contains(saved.index), saved.spaces.allSatisfy({ !$0.groups.isEmpty }) else {
                    throw Problem("工作区数据不完整")
                }
                library = saved
            } catch {
                locked = true
                message = "无法读取资料库，已停止保存以保护原文件。请退出并检查 \(stateURL.path)。\(error.localizedDescription)"
            }
        } else { persist() }
        resetTrail()
        if current?.source == .markdown { showNotes = true; mode = "编辑"; load() }
    }
    private func write(_ value: Library) throws {
        guard !locked else { throw Problem("资料库未能载入，无法写入。") }
        do {
            try FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: stateURL, options: .atomic)
            metadataOK = true
        } catch { throw Problem("资料库保存失败：\(error.localizedDescription)") }
    }
    func persist() {
        do { try write(library) }
        catch { metadataOK = false; message = error.localizedDescription }
    }
    private func commit(_ space: Space) throws {
        var next = library
        next.active = space
        try write(next)
        library = next
    }
    func present(_ panel: Panel, _ target: UUID? = nil) { chosen = target; sheet = panel }
    func resetTrail() {
        trail = space.selected.map { [$0] } ?? []; position = trail.count - 1
        address = nil; navigation = UUID()
    }
    func select(_ id: UUID, page: Int? = nil, history: Int? = nil, citing: Bool = false) {
        guard let item = space.entry(id), id != space.scratch.id, page == nil || (item.source.pdf && page! > 0 && (item.pages == 0 || page! <= item.pages)) else {
            message = "无法定位：来源不存在或页码超出范围。"; return
        }
        guard flush() else { return }
        let changed = space.selected != id
        let previousNote = showNotes ? owner : nil
        if changed { pause(); address = nil }
        if citing { pin = owner == id ? nil : owner; showNotes = true }
        else if item.source == .markdown { pin = nil; mode = "编辑"; showNotes = true }
        if let history { position = history }
        else if changed {
            trail = Array(trail.prefix(position + 1)) + [id]; position = trail.count - 1
        }
        var s = space
        s.selected = id
        if let page { s.change(id) { $0.page = page } }
        if let i = s.groups.firstIndex(where: { $0.entries.contains { $0.id == id } }) { s.groups[i].folded = false }
        library.active = s
        if changed || citing || page != nil { navigation = UUID() }
        if showNotes && previousNote != owner { load() }
        persist()
    }
    func history(_ delta: Int) {
        let i = position + delta
        if trail.indices.contains(i) { select(trail[i], history: i) }
    }
    func progress(_ id: UUID, page: Int, count: Int) {
        guard let item = current, item.id == id, item.source.pdf, page > 0, page <= count,
              item.page != page || item.pages != count else { return }
        library.active.change(id) { $0.page = page; $0.pages = count }
        persist()
    }
    func tick() {
        guard let since = runningSince, let id = space.selected else { return }
        let stamp = now
        library.active.change(id) { $0.session += max(0, stamp - since) }
        runningSince = stamp
        persist()
    }
    func pause(finish: Bool = false) {
        tick(); runningSince = nil; checkpoint?.invalidate(); checkpoint = nil
        if finish, let id = space.selected {
            library.active.change(id) { $0.past += $0.session; $0.session = 0 }; persist()
        }
    }
    func toggleClock() {
        if runningSince != nil { pause() }
        else if current != nil {
            runningSince = now
            checkpoint = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
        }
    }
    func switchTo(_ index: Int) {
        guard index != library.index, flush() else { return }
        pause(); library.index = index; pin = nil; resetTrail()
        showNotes = current?.source == .markdown; mode = showNotes ? "编辑" : "实时"
        if showNotes { load() }
        persist()
    }
    func workspace(_ title: String, new: Bool) throws {
        guard !title.clean.isEmpty, !library.spaces.contains(where: { $0.name.key == title.key && (new || $0.id != space.id) }) else {
            throw Problem("工作区名称已存在或为空。")
        }
        if new {
            guard flush() else { throw Problem("请先保存当前笔记。") }
            var url = defaultBase.appendingPathComponent(title.leaf)
            if library.spaces.contains(where: { $0.root.path.key == url.path.key }) { url.appendPathExtension(UUID().uuidString.prefix(5).description) }
            library.spaces.append(Space(name: title.clean, root: url))
            switchTo(library.spaces.count - 1)
        } else { library.active.name = title.clean; persist() }
    }
    func organize(_ change: (inout Space) throws -> Void) throws {
        guard !locked, flush() else { throw Problem("请先确认资料库可写并保存当前笔记。") }
        var result = space
        try change(&result)
        try result.migrate(from: space)
        try commit(result)
        if showNotes { load() }
    }
    func setRoot(_ url: URL) throws {
        let dest = url.standardizedFileURL.resolvingSymlinksInPath()
        guard !library.spaces.contains(where: { $0.id != space.id && $0.root.path.key == dest.path.key }) else {
            throw Problem("这个目录已分配给另一个工作区。")
        }
        try organize { $0.root = dest }
    }
    func editGroup(_ id: UUID?, title: String) throws {
        try organize { s in
            guard !title.clean.isEmpty, title.clean == title.leaf,
                  !s.groups.contains(where: { $0.id != id && $0.name.key == title.key }) else {
                throw Problem("请使用不重复的文件夹名，避免斜杠、冒号或首尾句点。")
            }
            if let i = s.groups.firstIndex(where: { $0.id == id }) { s.groups[i].name = title.clean }
            else { s.groups.append(SectionGroup(name: title.clean)) }
        }
    }
    func removeGroup(_ id: UUID, movingTo destination: UUID? = nil) throws {
        guard space.groups.count > 1 else { throw Problem("工作区至少保留一个分组。请先新建分组。") }
        guard let index = space.groups.firstIndex(where: { $0.id == id }) else { throw Problem("分组不存在。") }
        let target = space.groups.firstIndex { $0.id == destination && $0.id != id }
        guard space.groups[index].entries.isEmpty || target != nil else {
            throw Problem("请选择另一个分组接收全部资料。")
        }
        tick() // Checkpoint the active entry without pausing or changing its ID.
        try organize { s in
            // Read the entries after tick() and organize's draft flush.
            let entries = s.groups[index].entries
            if let target, !entries.isEmpty {
                s.groups[target].entries.append(contentsOf: entries)
                s.groups[target].folded = false
            }
            s.groups.remove(at: index)
        }
    }
    func fold(_ group: UUID) {
        if let i = space.groups.firstIndex(where: { $0.id == group }) {
            library.active.groups[i].folded.toggle(); persist()
        }
    }
    func editItem(_ id: UUID, title: String, to group: UUID) throws {
        try organize { s in
            guard let i = s.groups.firstIndex(where: { $0.id == group }), let item = s.entry(id), !title.clean.isEmpty else { return }
            if s.groups[i].entries.contains(where: { $0.id == id }) { s.change(id) { $0.name = title.clean } }
            else {
                for k in s.groups.indices { s.groups[k].entries.removeAll { $0.id == id } }
                var updated = item; updated.name = title.clean
                s.groups[i].entries.append(updated); s.groups[i].folded = false
            }
        }
    }
    func remove(_ id: UUID) {
        guard flush() else { return }
        if current?.id == id { pause() }
        var s = space
        for i in s.groups.indices { s.groups[i].entries.removeAll { $0.id == id } }
        if s.selected == id { s.selected = s.entries.first?.id }
        if pin == id { pin = nil }
        library.active = s; resetTrail(); persist()
        if current?.source == .markdown { showNotes = true }
        if showNotes { load() }
    }
    func add(_ source: Source, title: String, to group: UUID, initial: String? = nil) throws {
        guard let i = space.groups.firstIndex(where: { $0.id == group }), flush() else { throw Problem("无法添加，请先保存笔记。") }
        var entry = Entry(name: title.clean, source: source)
        if source == .markdown {
            let vault = Vault(root: space.root, group: space.groups[i].name)
            entry.note = try vault.save(title: title, file: nil, expected: nil, text: initial ?? "# \(title)\n\n").file
        }
        library.active.groups[i].entries.append(entry)
        select(entry.id)
    }
    func openNotes(_ fixed: UUID? = nil) {
        guard flush() else { return }
        pin = fixed; showNotes = true; mode = "实时"; load()
    }
    func closeNotes() {
        guard flush() else { return }
        showNotes = false; pin = nil
    }
    func load() {
        guard !dirty else { return }
        baseline = nil; readError = nil; text = ""
        if let file = note.note {
            do { text = try folder.load(file); baseline = text }
            catch { readError = "\(error.localizedDescription)\n请恢复原文件后重试，或新建独立笔记。" }
        } else if note.source == .sample {
            text = "## 正态分布\n\n\(note.citation)\n\n- 均值 $\\mu$，标准差 $\\sigma>0$\n- **标准化**不改变分布形状。\n\n$$\nZ=\\frac{X-\\mu}{\\sigma}\n$$\n"
        } else { text = "## \(note.name)\n\n" }
    }
    func update(_ value: String, for id: UUID) {
        guard id == owner, readError == nil, showNotes else { return }
        text = value; dirty = true; pending?.cancel()
        let task = DispatchWorkItem { [weak self] in _ = self?.flush() }
        pending = task; DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: task)
    }
    func save() {
        if showNotes && note.note == nil && readError == nil { dirty = true }
        if flush() { persist() }
    }
    @discardableResult func flush() -> Bool {
        pending?.cancel()
        guard dirty else { return true }
        do {
            guard !locked else { throw Problem("资料库未能载入，无法写入。") }
            let id = owner
            let result = try folder.save(title: note.name, file: note.note, expected: baseline, text: text)
            library.active.change(id) { $0.note = result.file }
            baseline = text; dirty = false; persist()
            if let warning = result.warning { message = warning }
            return true
        } catch { message = "笔记未保存：\(error.localizedDescription) 请复制正文备份，修复后重试。"; return false }
    }
}

enum Panel: String, Identifiable {
    case link = "笔记链接"
    case deleteGroup = "删除分组"
    case workspace = "新建工作区", rename = "重命名工作区", group = "新建分组", renameGroup = "重命名分组"
    case item = "整理资料", url = "输入 URL", note = "新建 Markdown 笔记", vault = "笔记文件夹", help = "使用知返"
    var id: String { rawValue }
}
