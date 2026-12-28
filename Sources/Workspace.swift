import SwiftUI
import UniformTypeIdentifiers
import PDFKit

extension Desk {
    func pickFile(to group: UUID, markdown: Bool = false) {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = false
        picker.allowedContentTypes = markdown ? [UTType(filenameExtension: "md") ?? .plainText] : [.pdf]
        picker.prompt = markdown ? "导入副本" : "添加 PDF"
        guard picker.runModal() == .OK, let url = picker.url else { return }
        let title = url.deletingPathExtension().lastPathComponent
        do {
            if markdown {
                let text = try Vault(root: url.deletingLastPathComponent().resolvingSymlinksInPath()).load(url.lastPathComponent)
                try add(.markdown, title: title, to: group, initial: text)
            } else {
                guard PDFDocument(url: url) != nil else { throw Problem("无法解析 PDF。") }
                try add(.local(url), title: title, to: group)
            }
        } catch { message = error.localizedDescription }
    }
}

struct EntryRow: View {
    @EnvironmentObject var desk: Desk
    let item: Entry
    @State private var hover = false
    var active: Bool { item.id == desk.space.selected }
    var body: some View {
        HStack(spacing: 2) {
            Button { desk.select(item.id) } label: {
                HStack(spacing: 8) {
                    Image(systemName: item.source.icon).frame(width: 17).foregroundStyle(active ? Color.accentColor : Color.secondary)
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 1)
                    if item.source.pdf && item.pages > 0 { Text("\(item.page)/\(item.pages)").font(.system(size: 10)).monospacedDigit() }
                }.frame(height: 34).padding(.leading, 9).contentShape(Rectangle())
            }.help(item.name)
            Tool("ellipsis", "整理资料") { desk.present(.item, item.id) }.opacity(hover || active ? 0.85 : 0.45)
        }.buttonStyle(.plain).foregroundStyle(active ? Color.accentColor : Color.primary)
        .background(active ? Color.accentColor.opacity(0.13) : hover ? Color.secondary.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 7))
        .onHover { hover = $0 }
        .contextMenu {
            Button("整理资料…") { desk.present(.item, item.id) }
            Button("固定这篇笔记") { desk.openNotes(item.id) }
            if case .local(let url) = item.source { Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
        }
    }
}

struct Sidebar: View {
    @EnvironmentObject var desk: Desk
    var switcher: some View {
        Menu {
            ForEach(Array(desk.library.spaces.enumerated()), id: \.element.id) { i, s in
                Button { desk.switchTo(i) } label: {
                    if s.id == desk.space.id { Label(s.name, systemImage: "checkmark") }
                    else { Text(s.name) }
                }
            }
            Divider()
            Button("新建工作区…") { desk.present(.workspace) }
            Button("重命名当前工作区…") { desk.present(.rename) }
        } label: {
            HStack {
                Image(systemName: "square.3.layers.3d").foregroundStyle(Color.accentColor)
                Text(desk.space.name).lineLimit(1).font(.system(size: 14, weight: .semibold))
                Spacer()
            }.padding(.leading, 7)
        }.menuStyle(.borderlessButton).padding(.horizontal, 5).frame(height: 35)
            .background(.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
    }
    @ViewBuilder func groupActions(_ group: SectionGroup) -> some View {
        Button("重命名分组…") { desk.present(.renameGroup, group.id) }
        Divider()
        let direct = group.entries.isEmpty && desk.space.groups.count > 1
        Button(direct ? "删除空分组" : "删除分组…", role: .destructive) {
            if direct {
                do { try desk.removeGroup(group.id) }
                catch { desk.message = error.localizedDescription }
            } else { desk.present(.deleteGroup, group.id) }
        }
    }
    func section(_ group: SectionGroup) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 1) {
                Button { desk.fold(group.id) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: group.folded ? "chevron.right" : "chevron.down").font(.caption2)
                        Text(group.name).fontWeight(.semibold).lineLimit(1)
                        Text("\(group.entries.count)").font(.caption)
                        Spacer(minLength: 0)
                    }.padding(.leading, 5).frame(height: 28).contentShape(Rectangle())
                }.buttonStyle(.plain)
                Menu { groupActions(group) } label: { Image(systemName: "ellipsis").frame(width: 22, height: 24) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("整理分组")
                    .accessibilityLabel("整理分组 · \(group.name)")
                Menu {
                    Button("本地 PDF…") { desk.pickFile(to: group.id) }
                    Button("输入 URL…") { desk.present(.url, group.id) }
                    Divider()
                    Button("新建 Markdown 笔记…") { desk.present(.note, group.id) }
                    Button("导入 .md 副本…") { desk.pickFile(to: group.id, markdown: true) }
                } label: { Image(systemName: "plus").frame(width: 20, height: 24) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("添加到「\(group.name)」")
            }.font(.callout).foregroundStyle(.secondary)
            .contextMenu { groupActions(group) }
            if !group.folded { ForEach(group.entries) { EntryRow(item: $0) } }
        }.padding(.top, 10)
    }
    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("工作区").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Spacer()
                    Text("知 返").font(.system(size: 13, weight: .semibold))
                }.padding(.horizontal, 4)
                switcher
                HStack {
                    Button { desk.pickFile(to: desk.group.id) } label: { Label("本地 PDF", systemImage: "folder") }
                    Spacer()
                    Button { desk.present(.url, desk.group.id) } label: { Label("输入 URL", systemImage: "link") }
                }.buttonStyle(.plain).font(.callout).padding(.horizontal, 7).padding(.vertical, 5)
            }.padding(14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(desk.space.groups) { section($0) }
                    Button { desk.present(.group) } label: { Label("新建分组", systemImage: "plus") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).font(.callout).padding(10)
                }.padding(.horizontal, 10).padding(.bottom, 12)
            }
            Divider()
            VStack(alignment: .leading, spacing: 16) {
                Button { desk.present(.vault) } label: {
                    HStack {
                        Label("笔记文件夹", systemImage: "folder")
                        Spacer()
                        Text("\(desk.notes.filter { $0.note != nil }.count) 篇  〉").font(.caption).foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.help(desk.space.root.path)
                Button { desk.openNotes(desk.space.scratch.id) } label: {
                    Label("工作区随手记", systemImage: "square.and.pencil")
                }
            }.buttonStyle(.plain).padding(18)
        }.frame(width: 222).background(.thinMaterial)
    }
}

struct Clock: View {
    @EnvironmentObject var desk: Desk
    @State private var expanded = false
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let active = desk.runningSince != nil
            let elapsed = (desk.current?.session ?? 0) + desk.live
            let title = active ? "暂停计时" : elapsed > 0 ? "继续计时" : "开始计时"
            HStack(spacing: 0) {
                Button { desk.toggleClock() } label: {
                    Label(active || elapsed > 0 ? duration(elapsed) : "计时", systemImage: active ? "pause.fill" : "play.fill")
                        .monospacedDigit().padding(.leading, 9)
                }.buttonStyle(.plain).help(title).accessibilityLabel(title)
                Tool("chevron.down", "计时详情") { expanded.toggle() }
            }.font(.callout).foregroundStyle(active ? Color.accentColor : Color.primary).frame(height: 29)
            .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
            .popover(isPresented: $expanded, arrowEdge: .bottom) {
                VStack(spacing: 15) {
                    Text(desk.current?.name ?? "").font(.headline).lineLimit(1)
                    Text(duration(elapsed)).font(.system(size: 27, weight: .medium, design: .rounded)).monospacedDigit()
                    HStack {
                        Button(title) { desk.toggleClock() }.buttonStyle(.borderedProminent)
                        Button("结束本次") { desk.pause(finish: true) }.disabled(!active && elapsed == 0)
                    }
                    Divider()
                    LabeledContent("当前资料累计", value: duration(elapsed + (desk.current?.past ?? 0)))
                    LabeledContent("工作区累计", value: duration(desk.space.total + desk.live))
                    Text("切换资料或工作区自动暂停。结束本次保留累计用时。").font(.caption).foregroundStyle(.secondary)
                }.padding(22).frame(width: 290)
            }
        }
    }
}

struct DeskView: View {
    @EnvironmentObject var desk: Desk
    var bar: some View {
        HStack(spacing: 6) {
            Tool("sidebar.left", "显示或隐藏侧边栏") { desk.showSide.toggle() }
            Divider().frame(height: 17)
            Tool("chevron.left", "上一份资料") { desk.history(-1) }.disabled(desk.position < 1)
            Tool("chevron.right", "下一份资料") { desk.history(1) }.disabled(desk.position + 1 >= desk.trail.count)
            Spacer(minLength: 8)
            if let item = desk.current {
                Label(item.name + (item.source.pdf ? ".pdf" : ""), systemImage: item.source.icon)
                    .font(.headline).lineLimit(1).truncationMode(.middle)
            } else { Text(desk.space.name).font(.headline) }
            Spacer(minLength: 8)
            Clock().disabled(desk.current == nil)
            Button { if desk.showNotes { desk.closeNotes() } else { desk.openNotes() } } label: {
                Label(desk.showNotes ? "收起笔记" : "写笔记", systemImage: "square.and.pencil")
                    .padding(.horizontal, 10).frame(height: 29)
            }.buttonStyle(.plain).foregroundStyle(Color.accentColor)
                .background(Color.accentColor.opacity(0.11), in: RoundedRectangle(cornerRadius: 7))
            Tool("info.circle", "使用知返") { desk.present(.help) }
        }.padding(.horizontal, 13).frame(height: 51)
    }
    @ViewBuilder var reader: some View {
        if let item = desk.current {
            Group {
                switch item.source {
                case .web(let url): WebReader(url: url)
                case .markdown:
                    VStack(spacing: 0) {
                        HStack {
                            Label("Markdown", systemImage: "doc.plaintext").foregroundStyle(.secondary)
                            Spacer()
                            Button("编辑笔记") { desk.openNotes(); desk.mode = "编辑" }
                        }.padding(.horizontal, 14).frame(height: 42)
                        Divider()
                        Preview(content: desk.owner == item.id && desk.showNotes ? (desk.readError ?? desk.text) : fileText(item))
                    }
                default: PDFReader(item: item)
                }
            }.id(item.id)
        } else {
            ContentUnavailableView {
                Label("从一份资料开始", systemImage: "books.vertical")
            } description: {
                Text("打开讲义或网页，把思路写在旁边。")
            } actions: {
                Button("本地 PDF") { desk.pickFile(to: desk.group.id) }
                Button("输入 URL") { desk.present(.url, desk.group.id) }
                Button("新建笔记") { desk.present(.note, desk.group.id) }
            }
        }
    }
    func fileText(_ item: Entry) -> String {
        guard let file = item.note else { return "" }
        do { return try desk.space.vault(item.id).load(file) } catch { return error.localizedDescription }
    }
    var body: some View {
        HStack(spacing: 0) {
            if desk.showSide { Sidebar(); Divider() }
            VStack(spacing: 0) {
                bar
                Divider()
                HSplitView {
                    reader.frame(minWidth: 350, maxWidth: .infinity, maxHeight: .infinity)
                    if desk.showNotes { Notebook().frame(minWidth: 325, idealWidth: 375, maxWidth: 750) }
                }
            }
        }.frame(minWidth: 935, minHeight: 580)
        .sheet(item: $desk.sheet) { PanelView(panel: $0).environmentObject(desk) }
        .alert("知返", isPresented: Binding(get: { desk.message != nil && desk.sheet == nil },
                                          set: { if !$0 { desk.message = nil } })) { Button("知道了") { desk.message = nil } }
            message: { Text(desk.message ?? "") }
    }
}
