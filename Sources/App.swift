import AppKit
import SwiftUI
import Combine

private let name = "Audio Model Switch Pro"

final class Delegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let session = Session()
    private var panel: NSWindow!
    private var item: NSStatusItem!
    private var observers = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ note: Notification) {
        let appMenu = NSMenu()
        let main = NSMenu()
        let entry = main.addItem(withTitle:name,action:nil,keyEquivalent:"")
        entry.submenu = appMenu
        appMenu.addItem(withTitle:"显示面板",action:#selector(showPanel),keyEquivalent:"0").target = self
        appMenu.addItem(withTitle:"关闭窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle:"退出并恢复默认输出",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        NSApp.mainMenu = main
        item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName:"waveform",accessibilityDescription:name)
        item.button?.imagePosition = .imageLeading
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        session.$active.sink { [weak self] profile in
            self?.item.button?.title = profile.map { " " + $0.mode.tag } ?? ""
            self?.item.button?.toolTip = profile.map{ "监听中 · " + $0.mode.title } ?? "监听未接入"
        }.store(in:&observers)

        panel = NSWindow(contentRect:NSRect(x:0,y:0,width:Panel.width,height:Panel.height),
                         styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
        panel.title = name
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named:.darkAqua)
        panel.contentView = NSHostingView(rootView:Panel(session:session))
        panel.center()
        panel.setFrameAutosaveName("AMS.Main")
        showPanel()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        @discardableResult
        func add(_ title: String, _ action: Selector, _ enabled: Bool = true) -> NSMenuItem {
            let item = menu.addItem(withTitle:title,action:action,keyEquivalent:"")
            item.target = self
            item.isEnabled = enabled
            return item
        }
        add("显示面板",#selector(showPanel))
        menu.addItem(.separator())
        for mode in Mode.allCases {
            let lock = mode.usesSub && !session.prefs.selectedBass.ready
            let item = add("\(mode.tag)   \(mode.title)" + (lock ? "  ·  待确认":""),#selector(selectMode(_:)),!session.busy && !(lock && session.running))
            item.tag = mode.index
            item.state = mode == session.profile.mode ? .on:.off
        }
        menu.addItem(.separator())
        add(session.profile.mode == .recording ? "耳机 EQ 已关闭" : "校正 EQ",#selector(toggleEQ),!session.busy && session.profile.mode != .recording).state = session.profile.eq ? .on:.off
        if session.profile.mode != .recording {
            add("模式等响",#selector(toggleMatching),!session.busy).state = session.prefs.matchModes == true ? .on:.off
        }
        if session.running {
            add("断开并恢复默认输出",#selector(stop))
        } else {
            add("接入监听",#selector(connect),session.ready && !session.busy)
        }
        menu.addItem(.separator())
        add("退出",#selector(quit))
    }
    @objc func showPanel() {
        panel?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
    }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func connect() { session.start() }
    @objc func stop() { session.stop() }
    @objc func toggleMatching() { session.setMatching(session.prefs.matchModes != true) }
    @objc func toggleEQ() { session.toggleEQ() }
    @objc func selectMode(_ item:NSMenuItem) { session.select(Mode.allCases[item.tag]) }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {
        showPanel()
        return true
    }
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        do {try session.shutdown(); return .terminateNow }
        catch {
            let alert = NSAlert()
            alert.messageText = "未能恢复输出。请暂停播放并核对声卡。"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle:"留在面板")
            alert.addButton(withTitle:"退出")
            return alert.runModal() == .alertSecondButtonReturn ? .terminateNow:.terminateCancel
        }
    }
}

@main
struct Launcher {
    static func main() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.first == "--inspect" {
            print(Hardware.inspect())
            return
        }
        if args.first == "--self-test" {
            try Offline.test()
            return
        }
        if args.first == "--validate" {
            for mode in Mode.allCases {
                for eq in [false,true] {
                    _ = try DSP.config(Profile(mode:mode,eq:eq,bass:Assets.migratedBass()),filtersURL:Assets.filters)
                }
            }
            print("6 speaker modes with switchable EQ and REC with fixed EQ bypass. Packaged room filters valid.")
            return
        }
        if args.first == "--preview", args.count == 2 {
            let _ = NSApplication.shared
            let model = Session(preview:true)
            try FileManager.default.createDirectory(atPath:args[1],withIntermediateDirectories:true)
            for (index,mode) in (Mode.allCases + [.stereo21]).enumerated() {
                model.select(mode)
                let dryPreview = index == Mode.allCases.count
                if dryPreview { model.toggleEQ() }
                if mode == .surround51 { model.setMatching(true) }
                let content = NSHostingView(rootView:Panel(session:model))
                content.frame = NSRect(x:0,y:0,width:Panel.width,height:Panel.height)
                content.appearance = NSAppearance(named:.darkAqua)
                content.layoutSubtreeIfNeeded()
                guard let bitmap = content.bitmapImageRepForCachingDisplay(in:content.bounds) else {exit(2)}
                content.cacheDisplay(in:content.bounds,to:bitmap)
                if mode == .surround51 { model.setMatching(false) }
                guard let png = bitmap.representation(using:.png,properties:[:]) else {exit(3)}
                try png.write(to:URL(fileURLWithPath:args[1]).appendingPathComponent(mode.rawValue + (dryPreview ? "-dry.png" : ".png")))
            }
            return
        }
        try FileManager.default.createDirectory(at:Assets.workspace,withIntermediateDirectories:true)
        let fd = open(Assets.workspace.appendingPathComponent("session.lock").path,O_CREAT | O_RDWR | O_CLOEXEC,0o600)
        guard fd >= 0, flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            print("面板正在运行或无法锁定会话。请在面板中导入校准。")
            exit(1)
        }
        defer {close(fd)}
        if args.first == "--import-bass" {
            guard args.count == 2 else {exit(2)}
            do {
                let b = try Assets.calibration(from: Data(contentsOf:URL(fileURLWithPath:args[1])))
                let store = UserDefaults.standard
                var saved = Preferences()
                if let data = store.data(forKey:Session.key) {
                    saved = try JSONDecoder().decode(Preferences.self, from:data)
                }
                saved.bass = b
                saved.upstreamLFE = false
                saved.levelDB = min(-12, saved.levelDB)
                store.set(try JSONEncoder().encode(saved),forKey:Session.key)
                guard store.synchronize() else {exit(3)}
                print("已保存校准档，未启动播放。")
            } catch {print(error.localizedDescription); exit(1)}
            return
        }
        let app = NSApplication.shared
        let delegate = Delegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) {app.run()}
    }
}
