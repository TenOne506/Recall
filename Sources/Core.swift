import Foundation

struct Problem: LocalizedError {
    let message: String
    init(_ text: String) { message = text }
    var errorDescription: String? { message }
}

extension String {
    var clean: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var key: String { clean.precomposedStringWithCanonicalMapping.lowercased() }
    var leaf: String {
        let bad = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/:\\"))
        let result = components(separatedBy: bad).joined(separator: "－")
            .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".")))
        var short = ""
        for c in result {
            if short.utf8.count + String(c).utf8.count > 160 { break }
            short.append(c)
        }
        return short.isEmpty ? "未命名" : short
    }
}

enum Link {
    static func parse(_ text: String) -> URL? {
        guard let u = URL(string: text.clean), ["http","https"].contains(u.scheme?.lowercased()),
              let host = u.host, !host.isEmpty, u.user == nil, u.password == nil else { return nil }
        return u
    }
    static func drive(_ u: URL, compact: Bool = false) -> URL? {
        guard u.host?.lowercased() == "drive.google.com",
              let components = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return nil }
        let parts = u.path.split(separator: "/")
        let query = components.queryItems ?? []
        let id: String?
        if parts.count >= 3 && parts[0] == "file" && parts[1] == "d" {
            id = String(parts[2])
        } else if u.path == "/open" {
            id = query.first(where: { $0.name == "id" })?.value
        } else { return nil }
        guard let id, id.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil,
              var output = URLComponents(string: "https://drive.google.com/file/d/\(id)") else { return nil }
        output.path += compact ? "/preview" : "/view"
        output.percentEncodedQuery = components.percentEncodedQuery
        output.percentEncodedFragment = components.percentEncodedFragment
        return output.url
    }
    static func source(_ u: URL, mode: String) -> Source {
        if let viewer = drive(u) { return .web(viewer) }
        return mode == "PDF 直链" || (mode == "自动" && u.pathExtension.lowercased() == "pdf")
            ? .remote(u) : .web(u)
    }
}

enum Source: Codable, Equatable {
    case sample, local(URL), remote(URL), web(URL), markdown
    var pdf: Bool {
        switch self { case .local, .remote, .sample: return true; default: return false }
    }
    var url: URL? {
        switch self {
        case .local(let u), .remote(let u), .web(let u): return u
        case .sample: return Bundle.main.url(forResource: "Normal", withExtension: "pdf")
        case .markdown: return nil
        }
    }
    var icon: String {
        switch self {
        case .sample, .local: return "doc.text"
        case .remote: return "doc.badge.arrow.up"
        case .web(let url):
            if Link.drive(url) != nil { return "cloud" }
            return (url.host ?? "").contains("leetcode.") ? "chevron.left.forwardslash.chevron.right" : "globe"
        case .markdown: return "square.and.pencil"
        }
    }
}

struct Entry: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var source: Source
    var page = 1
    var pages = 0
    var session: TimeInterval = 0
    var past: TimeInterval = 0
    var note: String?
    var citation: String {
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "[]|\r\n")).joined(separator: " ")
        let suffix = source.pdf ? "#page=\(page)" : ""
        let loc = source.pdf ? " · 第 \(page) 页" : ""
        return "[[\(id.uuidString)\(suffix)|\(safe)\(loc)]]"
    }
}

struct SectionGroup: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var entries: [Entry] = []
    var folded = false
}

struct Space: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var root: URL
    var groups = [SectionGroup(name: "我的资料")]
    var scratch = Entry(name: "工作区随手记", source: .markdown)
    var selected: UUID?
    var entries: [Entry] { groups.flatMap(\.entries) }
    var current: Entry? { entries.first { $0.id == selected } }
    var total: TimeInterval { entries.reduce(0) { $0 + $1.session + $1.past } }
    func entry(_ id: UUID) -> Entry? { id == scratch.id ? scratch : entries.first { $0.id == id } }
    func group(_ id: UUID?) -> SectionGroup? { groups.first { g in g.entries.contains { $0.id == id } } }
    mutating func change(_ id: UUID, _ f: (inout Entry) -> Void) {
        if id == scratch.id { f(&scratch); return }
        for i in groups.indices {
            if let j = groups[i].entries.firstIndex(where: { $0.id == id }) {
                f(&groups[i].entries[j]); return
            }
        }
    }
}

struct Library: Codable, Equatable {
    var spaces: [Space]
    var index = 0
    var active: Space {
        get { spaces[index] }
        set { spaces[index] = newValue }
    }
    static func initial(base: URL) -> Library {
        let sample = Entry(name: "正态分布与标准化", source: .sample)
        var first = Space(name: "概率与统计", root: base.appendingPathComponent("概率与统计"))
        first.groups = [SectionGroup(name: "概率论", entries: [sample]), SectionGroup(name: "数理统计")]
        first.selected = sample.id
        var second = Space(name: "LeetCode 复习", root: base.appendingPathComponent("LeetCode 复习"))
        second.groups = [("滑动窗口", "209. 长度最小的子数组", "minimum-size-subarray-sum"),
                         ("二分查找", "35. 搜索插入位置", "search-insert-position"),
                         ("哈希表", "1. 两数之和", "two-sum")].map { category, title, slug in
            SectionGroup(name: category, entries: [Entry(name: title, source: .web(URL(string: "https://leetcode.cn/problems/\(slug)/")!))])
        }
        second.selected = second.entries.first?.id
        return Library(spaces: [first, second])
    }
}

func duration(_ seconds: TimeInterval) -> String {
    let s = Int(seconds)
    return (s >= 3600 ? String(format: "%02d:", s / 3600) : "") + String(format: "%02d:%02d", s / 60 % 60, s % 60)
}
