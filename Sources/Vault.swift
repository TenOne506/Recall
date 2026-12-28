import Foundation
import Darwin

/// All operations below the selected root are descriptor-relative. Never follow
/// symlinks or truncate a path, including between checking and saving a file.
struct Vault {
    let root: URL
    var group: String?
    var folder: URL { group.map { root.appendingPathComponent($0) } ?? root }

    private func directory(create: Bool) throws -> Int32 {
        guard root.isFileURL, group == nil || group == group?.leaf else { throw Problem("笔记目录不合法。") }
        var fd = open("/", O_RDONLY | O_DIRECTORY)
        guard fd >= 0 else { throw ioError() }
        // Foundation shortens /private/{var,tmp} back to the macOS aliases,
        // which are symlinks. Walk their physical paths without following links.
        var parts = Array(folder.standardizedFileURL.pathComponents.dropFirst())
        if parts.first == "var" || parts.first == "tmp" { parts.insert("private", at: 0) }
        for part in parts {
            var next = openat(fd, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            if next < 0 && errno == ENOENT && create {
                if mkdirat(fd, part, 0o700) == 0 || errno == EEXIST {
                    next = openat(fd, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                }
            }
            let code = errno
            close(fd)
            guard next >= 0 else { throw ioError(code) }
            fd = next
        }
        return fd
    }
    private func ioError(_ code: Int32 = errno) -> Problem {
        Problem("无法访问「\(folder.lastPathComponent)」：\(String(cString: strerror(code)))。请检查权限、符号链接和可用空间。")
    }
    func prepare() throws { close(try directory(create: true)) }
    private func validate(_ file: String) throws {
        guard !file.contains("/"), !file.contains("\0"), file.hasSuffix(".md"), !file.hasPrefix(".") else {
            throw Problem("不支持这个笔记文件名。")
        }
    }
    private func read(_ dir: Int32, _ file: String) throws -> Data {
        let fd = openat(dir, file, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw ioError() }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_size <= 16 * 1024 * 1024 else {
            throw Problem("仅支持 16 MB 以内、非链接的普通 Markdown 文件。")
        }
        return try handle.readToEnd() ?? Data()
    }
    func load(_ file: String) throws -> String {
        try validate(file)
        let d = try directory(create: false)
        defer { close(d) }
        guard let text = String(data: try read(d, file), encoding: .utf8) else { throw Problem("笔记需要使用 UTF-8 编码。") }
        return text
    }
    struct Result { let file: String; var warning: String? }

    /// Stage a complete file, use exclusive rename for new files and conflicts.
    /// For updates keep the swapped-out inode until its contents are verified.
    func save(title: String, file: String?, expected: String?, text: String) throws -> Result {
        guard text.utf8.count <= 16 * 1024 * 1024 else { throw Problem("笔记超过 16 MB，请拆分保存。") }
        if let file { try validate(file) }
        let d = try directory(create: true)
        defer { close(d) }
        let tmp = ".recall-\(UUID()).tmp"
        let fd = openat(d, tmp, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw ioError() }
        var cleanTemp = true
        defer { if cleanTemp { unlinkat(d, tmp, 0) } }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: Data(text.utf8))
        try handle.synchronize()
        try handle.close()
        if let file, let expected, (try? read(d, file)) == Data(expected.utf8) {
            if renameatx_np(d, tmp, d, file, UInt32(RENAME_SWAP)) == 0 {
                if (try? read(d, tmp)) == Data(expected.utf8) { return Result(file: file) }
                // A non-coordinating editor saved between comparison and swap.
                cleanTemp = false
                let rescue = "外部版本-\(UUID()).md"
                let backup = renameatx_np(d, tmp, d, rescue, UInt32(RENAME_EXCL)) == 0 ? rescue : tmp
                return Result(file: file, warning: "保存时发生并发修改，已将外部版本保留在同目录的 \(backup)。")
            } else if errno != ENOENT { throw ioError() }
        }
        let stem = title.leaf + (file == nil ? "" : " · 冲突副本")
        for number in 1...10000 {
            let name = stem + (number == 1 ? "" : " \(number)") + ".md"
            if renameatx_np(d, tmp, d, name, UInt32(RENAME_EXCL)) == 0 {
                cleanTemp = false
                return Result(file: name, warning: file == nil ? nil : "原文件已在外部修改、移走或不可读，未覆盖原文件。当前笔记已另存为「\(name)」。")
            }
            if errno != EEXIST { throw ioError() }
        }
        throw Problem("同名文件过多，请使用其他名称。")
    }
}

extension Space {
    func vault(_ id: UUID) -> Vault { Vault(root: root, group: group(id)?.name.leaf) }

    /// Migrations are copy-only: old files and unrelated folder contents stay
    /// untouched, and the metadata is switched only after all copies succeed.
    mutating func migrate(from old: Space) throws {
        for entry in [scratch] + entries {
            let before = old.vault(entry.id), after = vault(entry.id)
            guard let file = entry.note, before.folder.path != after.folder.path else { continue }
            let text = try before.load(file)
            let result = try after.save(title: entry.name, file: nil, expected: nil, text: text)
            change(entry.id) { $0.note = result.file }
        }
    }
}
