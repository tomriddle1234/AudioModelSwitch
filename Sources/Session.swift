import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

struct Preferences: Codable {
    var mode = Mode.stereo
    var bypass = Set<Mode>()
    var bass = Bass()
    var surroundFeed = false
    var manageBass = false
    var levelDB: Double = 0
    var profile: Profile {
        Profile(mode: mode, eq: !bypass.contains(mode), bass: bass,
                surroundFeed: surroundFeed, levelDB: levelDB, manageBass: manageBass)
    }
}

final class Session: ObservableObject {
    @Published private(set) var prefs = Preferences()
    @Published private(set) var status = DeviceStatus(interfaceOK: false, loopbackOK: false,
        defaultName:"—",subMuted:true, detail:"正在读取设备")
    @Published private(set) var active: Profile?
    @Published private(set) var busy = false
    @Published var message: String?
    private let queue = DispatchQueue(label:"local.ams.engine")
    private let engine = Engine()
    private var checking = false
    private var pendingStop = false
    private var timer: Timer?
    static let key = "studio.profile.v1"
    private let preview: Bool
    var profile: Profile { prefs.profile }
    var locked: Bool { profile.mode.usesSub && profile.bass.trimDB == nil }
    var ready: Bool { !locked && status.interfaceOK && status.loopbackOK }
    var running: Bool { active != nil }
    var hint: String {
        if locked { return "T10 尚未校准，4 路保持关闭。请先导入实测参数。" }
        if !status.interfaceOK || !status.loopbackOK { return status.detail }
        if status.detail.contains("MIDI") { return status.detail }
        return running ? "已接入系统默认输出。DAW 请选 BlackHole 16ch。" : "请先暂停播放，再接入监听。"
    }

    init(preview: Bool = false) {
        self.preview = preview
        if preview {
            status = DeviceStatus(interfaceOK:true,loopbackOK:false,defaultName:"UMC1820",subMuted:true,
                                  detail:"未找到 BlackHole 16ch")
            prefs.mode = .five
            return
        }
        if let data = UserDefaults.standard.data(forKey:Self.key),
           let saved = try? JSONDecoder().decode(Preferences.self,from:data) {
            prefs = saved
        }
        refresh()
        timer = .scheduledTimer(withTimeInterval:1, repeats:true) { [weak self] _ in self?.refresh() }
    }
    private func save() {
        guard !preview, let data = try? JSONEncoder().encode(prefs) else { return }
        UserDefaults.standard.set(data,forKey:Self.key)
    }
    func refresh() {
        guard !preview, !busy, !checking else {return}
        checking = true
        let watching = running
        queue.async {
            var issue: String?
            if watching {
                do { try self.engine.verify() }
                catch { issue = self.cleanup(error) }
            }
            let now = Hardware.inspect()
            let reason = issue
            DispatchQueue.main.async {
                self.checking = false
                self.status = now
                if let reason { self.active = nil; self.message = reason }
            }
        }
    }
    private func cleanup(_ original: Error) -> String {
        do { try engine.stop(); return original.localizedDescription }
        catch { return original.localizedDescription + " · 恢复失败，暂停播放并核对设备。" + error.localizedDescription }
    }
    func change(_ block: (inout Preferences)->Void) {
        guard !busy else {return}
        var next = prefs
        block(&next)
        if running && (!status.interfaceOK || !status.loopbackOK) { return }
        if running && next.mode.usesSub && next.bass.trimDB == nil {
            message = "低音炮尚未校准，继续使用当前模式。断开后可以预览路由。"
            return
        }
        message = nil
        prefs = next
        save()
        if running && active != profile { start() }
    }
    func select(_ mode: Mode) { change { $0.mode = mode } }
    func toggleEQ() {
        change { p in
            if p.bypass.contains(p.mode) { p.bypass.remove(p.mode) }
            else { p.bypass.insert(p.mode) }
        }
    }
    func start() {
        guard !preview, !busy, ready else {return}
        busy = true
        message = nil
        let p = profile
        if running { apply(p); return }
        AVCaptureDevice.requestAccess(for: .audio) { allowed in
            DispatchQueue.main.async {
                guard allowed, !self.pendingStop else {
                    self.busy = false
                    self.pendingStop = false
                    if !allowed { self.message = "请在系统设置的麦克风权限中允许本程序读取 BlackHole 音频。" }
                    return
                }
                self.apply(p)
            }
        }
    }
    private func apply(_ p: Profile) {
        queue.async {
            do {
                try self.engine.apply(p)
                self.finish(p,nil)
            } catch { self.finish(nil,self.cleanup(error)) }
        }
    }
    private func finish(_ p: Profile?, _ error: String?) {
        let now = Hardware.inspect()
        DispatchQueue.main.async {
            self.status = now
            self.active = p
            self.message = error
            self.busy = false
            if self.pendingStop {
                self.pendingStop = false
                if self.running { self.stop() }
            }
        }
    }
    func stop() {
        guard !preview else {return}
        if busy { pendingStop = true; return }
        busy = true
        queue.async {
            do { try self.engine.stop(); self.finish(nil,nil) }
            catch { self.finish(nil, "恢复设备失败，请暂停播放。" + error.localizedDescription) }
        }
    }
    func shutdown() throws { try queue.sync { try engine.stop() } }

    func loadCalibration() {
        guard !busy, !running else { return }
        let open = NSOpenPanel()
        open.title = "导入 T10 实测参数"
        open.allowedContentTypes = [.json]
        if open.runModal() == .OK, let url = open.url {
            do {
                let b = try Assets.calibration(from: Data(contentsOf:url))
                change { $0.bass = b }
                message = "校准档已导入，重新接入监听后生效。"
            } catch { message = "导入失败。" + error.localizedDescription }
        }
    }
    func exportConfig() {
        let save = NSSavePanel()
        save.nameFieldStringValue = "\(profile.mode.rawValue)-\(profile.eq ? "eq":"dry").yml"
        save.title = "导出 CamillaDSP 路由（不包含系统设备保护）"
        if save.runModal() == .OK, let url = save.url {
            do {
                guard !locked else {throw StudioError.message("请先导入低音炮校准档。")}
                try Assets.export(profile,to:url)
                message = "已导出路由。单独加载该文件不会处理系统衰减及静音。"
            } catch { message = error.localizedDescription }
        }
    }
}
