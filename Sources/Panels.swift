import SwiftUI

struct PanelView: View {
    @EnvironmentObject var desk: Desk
    let panel: Panel
    @State private var name = ""
    @State private var url = ""
    @State private var kind = "自动"
    @State private var group = UUID()
    @State private var destination: UUID?
    @State private var error: String?
    @State private var remove = false
    @FocusState private var focus: Bool
    var item: Entry? { desk.chosen.flatMap(desk.space.entry) }
    var parsed: URL? { Link.parse(url) }
    func submit() {
        do {
            switch panel {
            case .workspace, .rename: try desk.workspace(name, new: panel == .workspace)
            case .group, .renameGroup: try desk.editGroup(desk.chosen, title: name)
            case .item: if let item { try desk.editItem(item.id, title: name, to: group) }
            case .url:
                guard let u = parsed else { throw Problem("请输入有效的 HTTP(S) 网址，不要包含账号密码。") }
                let source = Link.source(u, mode: kind)
                let fallback = Link.drive(u) != nil ? "Google Drive 文档" : (source.pdf && !u.lastPathComponent.isEmpty ? u.deletingPathExtension().lastPathComponent : u.host ?? "网页")
                try desk.add(source, title: name.clean.isEmpty ? fallback : name, to: group)
            case .note: try desk.add(.markdown, title: name, to: group)
            default: break
            }
            desk.sheet = nil
        } catch { self.error = error.localizedDescription }
    }
    func selectFolder() {
        let picker = NSOpenPanel()
        picker.canChooseFiles = false; picker.canChooseDirectories = true
        picker.canCreateDirectories = true; picker.prompt = "使用此文件夹"
        picker.message = "已关联的笔记将复制到新目录。同名文件会自动避让，旧文件保留。"
        guard picker.runModal() == .OK, let picked = picker.url else { return }
        do { try desk.setRoot(picked); error = nil } catch { self.error = error.localizedDescription }
    }
    var vault: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(desk.space.root.path).font(.callout).textSelection(.enabled).foregroundStyle(.secondary)
            HStack {
                Button("选择文件夹…") { selectFolder() }
                Button("在访达中打开") {
                    do { try Vault(root: desk.space.root).prepare(); NSWorkspace.shared.open(desk.space.root) }
                    catch { self.error = error.localizedDescription }
                }
            }
            Text("分组对应子文件夹。切换目录时复制现有笔记，保留旧文件。点击下方条目固定到阅读区右侧。").font(.callout).foregroundStyle(.secondary)
            Divider()
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(desk.notes) { entry in
                        Button {
                            desk.openNotes(entry.id); desk.sheet = nil
                        } label: {
                            HStack {
                                Image(systemName: "doc.plaintext")
                                Text((desk.space.group(entry.id).map { "\($0.name)/" } ?? "") + (entry.note ?? entry.name))
                                    .lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Image(systemName: "pin").foregroundStyle(.secondary)
                            }.padding(.vertical, 8).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }.frame(height: 195)
            Button("新建 Markdown 笔记…") { desk.present(.note, desk.group.id) }.buttonStyle(.link)
        }
    }
    var help: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("工作区与资料").font(.headline)
            Text("左上角切换工作区。分组旁的 ＋ 添加资料，… 或右键可重命名或删除分组。非空组须先选择接收资料的分组。资料旁的 … 可整理或移出资料。")
            Text("PDF 书签").font(.headline)
            Text("点「书签」查看 PDF 自带大纲，点箭头展开、标题跳转。Drive 完整查看器请点网页左侧列表图标，或选 View → Show → Outline；窄窗口可先点网页左下角展开导航栏。")
            Text("定位与笔记").font(.headline)
            Text("在笔记顶部选择「固定」，再连续引用多份资料。点击预览里的蓝色引用跳回原页。网站定位到资料原址，不读取站内页码。")
            Text("支持标题、表格、代码块、列表及 KaTeX 公式。选中文字后点「行内」或「块」可包裹公式；原始 HTML 与远程图片不执行或加载。")
            Text(verbatim: "行内：$x_i^2$  ·  独立：$$\\frac{a}{b}$$").font(.system(.callout, design: .monospaced)).textSelection(.enabled)
            Text("⌘O 打开 PDF　⌘L 输入 URL　⌘S 保存笔记").foregroundStyle(.secondary)
        }.lineSpacing(4)
    }
    @ViewBuilder var deleteGroup: some View {
        if let source = desk.space.groups.first(where: { $0.id == desk.chosen }) {
            let choices = desk.space.groups.filter { $0.id != source.id }
            if choices.isEmpty {
                Text("「\(source.name)」是最后一个分组。请先新建一个分组，再返回这里删除。")
                HStack {
                    Spacer()
                    Button("取消") { desk.sheet = nil }
                    Button("新建分组…") { desk.present(.group) }
                }
            } else {
                Text("删除「\(source.name)」前，请为其中全部 \(source.entries.count) 份资料选择新分组。")
                Picker("移入", selection: $destination) {
                    Text("选择分组…").tag(nil as UUID?)
                    ForEach(choices) { Text($0.name).tag(Optional($0.id)) }
                }
                Text("只删除分组，不删除磁盘文件。关联笔记会复制到目标目录，遇到同名文件自动编号。引用、阅读位置与计时保留。")
                    .foregroundStyle(.secondary).font(.callout)
                HStack {
                    Spacer()
                    Button("取消") { desk.sheet = nil }
                    Button("移入并删除原分组", role: .destructive) {
                        do {
                            try desk.removeGroup(source.id, movingTo: destination)
                            desk.sheet = nil
                        } catch { self.error = error.localizedDescription }
                    }.disabled(destination == nil)
                }
            }
        }
    }
    @ViewBuilder var fields: some View {
        if panel == .url {
            TextField("https://…", text: $url).focused($focus)
            Picker("打开方式", selection: $kind) {
                ForEach(["自动","PDF 直链","网页"], id: \.self) { Text($0) }
            }.pickerStyle(.segmented)
            if let u = parsed {
                Text(Link.drive(u) != nil ? "使用 Google Drive 完整查看器。若有书签，可从网页左侧列表图标打开大纲。" :
                        Link.source(u, mode: kind).pdf ? "使用内置 PDF 阅读器，记住页码。" : "使用内置浏览器打开原站。").foregroundStyle(.secondary)
            } else { Text("粘贴网页、力扣题页、Google Drive 文件页或 PDF 直链。网址保存到本机。").foregroundStyle(.secondary) }
            TextField("资料名称（选填）", text: $name)
        } else { TextField("输入名称", text: $name).focused($focus) }
        if [.item, .note, .url].contains(panel) {
            Picker("分组", selection: $group) { ForEach(desk.space.groups) { Text($0.name).tag($0.id) } }
        }
        if panel == .item || panel == .renameGroup {
            Text("移动分组或更改组名时，关联笔记会复制到对应目录，原文件保留。").font(.callout).foregroundStyle(.secondary)
        }
        if panel == .workspace {
            Text("新工作区包含「我的资料」分组，可在左下角另选笔记目录。").foregroundStyle(.secondary)
        }
        if panel == .item, let item {
            if item.source != .sample, let u = item.source.url {
                Text(u.isFileURL ? u.path : u.absoluteString).lineLimit(2).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        HStack {
            if panel == .item {
                Button("移出工作区", role: .destructive) { remove = true }
                    .confirmationDialog("移出资料和对应计时记录？磁盘文件保留，但原有引用将失效。", isPresented: $remove, titleVisibility: .visible) {
                        Button("移出", role: .destructive) { if let item { desk.remove(item.id) }; desk.sheet = nil }
                    }
            }
            Spacer()
            Button("取消") { desk.sheet = nil }
            Button(panel == .url ? "添加并打开" : "保存") { submit() }
                .keyboardShortcut(.defaultAction).disabled(panel == .url ? parsed == nil : name.clean.isEmpty)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(panel.rawValue).font(.title3.weight(.semibold))
                Spacer()
                Tool("xmark", "关闭") { desk.sheet = nil }.keyboardShortcut(.cancelAction)
            }
            switch panel {
            case .deleteGroup: deleteGroup
            case .vault: vault
            case .help: help
            case .link: if let url = desk.address { WebReader(url: url).frame(height: 475) }
            default: fields
            }
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
        }.padding(22).frame(width: panel == .link ? 820 : 460)
        .onAppear {
            if panel == .rename { name = desk.space.name }
            if panel == .renameGroup { name = desk.space.groups.first { $0.id == desk.chosen }?.name ?? "" }
            if panel == .item {
                name = item?.name ?? ""; group = desk.space.group(desk.chosen)?.id ?? desk.group.id
            } else { group = desk.chosen ?? desk.group.id }
            focus = true
        }
    }
}
