import SwiftUI

@MainActor
final class Lifecycle: NSObject, NSApplicationDelegate {
    weak var desk: Desk?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sleeping), name: NSWorkspace.willSleepNotification, object: nil)
    }
    @objc func sleeping() { desk?.pause(); desk?.flush() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let desk else { return .terminateNow }
        desk.pause()
        let ok = desk.flush()
        desk.persist()
        if ok && desk.metadataOK { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "还有未保存的内容"
        alert.informativeText = desk.message ?? "保存失败。请返回并复制未保存的笔记。"
        alert.addButton(withTitle: "返回")
        alert.addButton(withTitle: "放弃未保存的更改并退出")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }
}

@main
struct RecallApp: App {
    @NSApplicationDelegateAdaptor(Lifecycle.self) private var delegate
    @StateObject private var desk = Desk()
    var body: some Scene {
        Window("知返 · Recall", id: "recall") {
            DeskView().environmentObject(desk)
                .onAppear { delegate.desk = desk }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    if desk.showNotes && !desk.dirty && desk.note.note != nil { desk.load() }
                }
        }.defaultSize(width: 1240, height: 800).windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("打开本地 PDF…") { desk.pickFile(to: desk.group.id) }.keyboardShortcut("o")
                Button("输入 URL…") { desk.present(.url, desk.group.id) }.keyboardShortcut("l")
                Button("新建笔记…") { desk.present(.note, desk.group.id) }.keyboardShortcut("n")
                Button("新建工作区…") { desk.present(.workspace) }.keyboardShortcut("n", modifiers: [.command,.shift])
            }
            CommandGroup(replacing: .saveItem) { Button("保存笔记") { desk.save() }.keyboardShortcut("s").disabled(!desk.showNotes) }
            CommandGroup(replacing: .help) { Button("使用知返") { desk.present(.help) } }
            CommandMenu("学习") {
                Button("显示或隐藏笔记") { if desk.showNotes { desk.closeNotes() } else { desk.openNotes() } }
                    .keyboardShortcut("j")
                Button("显示或隐藏侧边栏") { desk.showSide.toggle() }.keyboardShortcut("s", modifiers: [.command,.control])
                Button("开始或暂停计时") { desk.toggleClock() }.keyboardShortcut("t", modifiers: [.command,.shift])
                    .disabled(desk.current == nil)
            }
        }
    }
}
