import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

struct Preferences: Codable {
    var mode = Mode.stereo
    var bypass = Set<Mode>()
    var bass = Bass()
    var surroundFeed = false
    var manageBass = false
    var levelDB: Double = -12
    var matchModes: Bool? = nil
    var matchedDB: Double? = nil
    var phonesDB: Double? = nil
    var upstreamLFE: Bool? = nil
    var selectedBass: Bass { bass.ready ? bass : Assets.measured }
    var matching: Bool { matchModes == true && compensation != nil }
    var master: Double {
        if mode == .recording { return phonesDB ?? -12 }
        return matching ? matchedDB ?? levelDB : levelDB
    }
    mutating func resetAfterMigration() {
        levelDB = min(-12,levelDB)
        matchedDB = min(-12,matchedDB ?? levelDB)
    }
    var referenceProfile: Profile {
        if mode == .recording {
            return Profile(mode: mode, eq: false, levelDB: phonesDB ?? -12)
        }
        var b = selectedBass
        if mode.usesSub && upstreamLFE == true { b.lfeDB = max(-60, b.lfeDB - 10) }
        return Profile(mode: mode, eq: !bypass.contains(mode), bass: b,
                surroundFeed: surroundFeed, levelDB: levelDB,
                manageBass: manageBass)
    }
    // Measurements use the original LFE level. With the upstream option
    // the decoder supplies 10 dB and the DSP removes the same 10 dB.
    var measurementProfile: Profile {
        var p = referenceProfile
        p.bass = selectedBass
        return p
    }
    var compensation: Double? {
        Assets.combined?.offset(measurementProfile, baseline: Assets.measured)
    }
    var profile: Profile {
        var p = referenceProfile
        if matchModes == true, let correction = compensation { p.levelDB = (matchedDB ?? levelDB) + correction }
        return p
    }
}

final class Session: ObservableObject {
    @Published private(set) var prefs = Preferences() {
        didSet { profile = prefs.profile }
    }
    @Published private(set) var status = DeviceStatus(interfaceOK: false, loopbackOK: false,
        defaultName:"—",subMuted:true, detail:"正在读取设备")
    @Published private(set) var activeMode: Mode?
    private(set) var active: Profile? {
        didSet {
            if activeMode != active?.mode { activeMode = active?.mode }
        }
    }
    @Published private(set) var busy = false
    @Published var message: String?
    private let queue = DispatchQueue(label:"local.ams.engine")
    private let engine = Engine()
    private var checking = false
    private var levelPending = false
    private var persist: DispatchWorkItem?
    private var generation = 0
    private var pendingStop = false
    private var timer: Timer?
    static let key = "studio.profile.v1"
    private let preview: Bool
    // Panel reads this many times during a single SwiftUI update.
    private(set) lazy var profile: Profile = prefs.profile
    var locked: Bool { profile.mode.usesSub && !profile.bass.ready }
    var ready: Bool { !locked && status.interfaceOK && status.loopbackOK }
    var running: Bool { active != nil }
    var hint: String {
        if locked { return "T10 参数来自原 4 路。换线后请点「核对 7/8 接线」，当前仅预览。" }
        if !status.interfaceOK || !status.loopbackOK || !status.subMuted && !running { return status.detail }
        if status.detail.contains("MIDI") { return status.detail }
        return running ? "已接入系统默认输出。DAW 请选 BlackHole 16ch。" : "请先暂停播放，再接入监听。"
    }

    init(preview: Bool = false) {
        self.preview = preview
        if preview {
            status = DeviceStatus(interfaceOK:true,loopbackOK:false,defaultName:"UMC1820",subMuted:true,
                                  detail:"未找到 BlackHole 16ch")
            prefs.mode = .five
            prefs.levelDB = -12
            return
        }
        if let data = UserDefaults.standard.data(forKey:Self.key),
           let saved = try? JSONDecoder().decode(Preferences.self,from:data) {
            prefs = saved
            // Never resume positive playback gain after relaunch.
            prefs.levelDB = min(0,prefs.levelDB)
            prefs.matchedDB = prefs.matchedDB.map { min(0,$0) }
            if prefs.bass.outputChannel != Wiring.sub { prefs.bass = Bass() }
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
            let now: DeviceStatus
            let reason: String?
            do {
                now = watching ? try self.engine.verify() : Hardware.inspect()
                reason = nil
            } catch {
                reason = self.cleanup(error)
                now = Hardware.inspect()
            }
            DispatchQueue.main.async {
                self.checking = false
                if self.status != now { self.status = now }
                if let reason { self.active = nil; self.message = reason }
            }
        }
    }
    private func cleanup(_ original: Error) -> String {
        do { try engine.stop(afterFailure: true); return original.localizedDescription + " · 请核对各路静音状态。" }
        catch { return original.localizedDescription + " · 恢复失败，暂停播放并核对设备。" + error.localizedDescription }
    }
    func change(_ block: (inout Preferences)->Void) {
        guard !busy else {return}
        var next = prefs
        block(&next)
        if running && (!status.interfaceOK || !status.loopbackOK) { return }
        if running && next.mode.usesSub && !next.bass.ready {
            message = "请断开监听后核对 7/8 接线，当前模式保持不变。"
            return
        }
        message = nil
        prefs = next
        save()
        if running && active != profile { start() }
    }
    func setMaster(_ value: Double) {
        guard !busy, value.isFinite else { return }
        let db = max(-80, min(prefs.mode == .recording ? 0 : MonitorScale.boost,(value*10).rounded()/10))
        guard prefs.master != db else { return }
        if prefs.mode == .recording { prefs.phonesDB = db }
        else if prefs.matching { prefs.matchedDB = db }
        else { prefs.levelDB = db }
        persist?.cancel()
        let update = DispatchWorkItem { [weak self] in self?.save() }
        persist = update
        DispatchQueue.main.asyncAfter(deadline:.now()+0.3, execute:update)
        submitLevel()
    }
    func setMatching(_ enabled: Bool) {
        guard !busy, prefs.mode != .recording else { return }
        guard enabled != (prefs.matchModes == true) else { return }
        var next = prefs
        next.matchModes = enabled
        if enabled { next.matchedDB = 0 }
        let increase = next.profile.levelDB - (active?.levelDB ?? profile.levelDB)
        if running && increase > 6 {
            let alert = NSAlert()
            alert.messageText = String(format:"切换后监听增益将提高 %.1f dB",increase)
            alert.informativeText = "请先暂停播放，确认后再切换。"
            alert.addButton(withTitle:"取消")
            alert.addButton(withTitle:"切换")
            guard alert.runModal() == .alertSecondButtonReturn, !busy, running else { return }
        }
        prefs = next
        save()
        submitLevel()
    }

    // At most one pending write. During rapid drags only the newest value
    // survives. A mode change starts its own DSP with the current target.
    private func submitLevel() {
        guard !busy, running, active != profile, !levelPending else { return }
        levelPending = true
        DispatchQueue.main.asyncAfter(deadline:.now()+0.025) { [weak self] in
            guard let self else { return }
            guard !self.busy, let current = self.active else { self.levelPending = false; return }
            let desired = self.profile, ticket = self.generation
            var next = current
            next.levelDB = desired.levelDB
            guard next == desired, next != current else { self.levelPending = false; return }
            self.queue.async {
                let error: String?
                do { try self.engine.setLevel(desired.levelDB); error = nil }
                catch let failure { error = self.cleanup(failure) }
                DispatchQueue.main.async {
                    self.levelPending = false
                    if self.generation == ticket && self.running {
                        if let error { self.active = nil; self.message = error }
                        else { self.active = desired }
                    }
                    self.submitLevel()
                }
            }
        }
    }
    func select(_ mode: Mode) { change { $0.mode = mode } }
    func toggleEQ() {
        guard profile.mode != .recording else { return }
        change { p in
            if p.bypass.contains(p.mode) { p.bypass.remove(p.mode) }
            else { p.bypass.insert(p.mode) }
        }
    }
    func start() {
        guard !preview, !busy, ready else {return}
        generation += 1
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
        generation += 1
        busy = true
        queue.async {
            do { try self.engine.stop(); self.finish(nil,nil) }
            catch { self.finish(nil, "恢复设备失败，请暂停播放。" + error.localizedDescription) }
        }
    }
    func shutdown() throws { save(); try queue.sync { try engine.stop() } }

    func useMeasuredBass() {
        guard !preview, !running, !busy else { return }
        let alert = NSAlert()
        alert.messageText = "已把中置接到 7、T10 接到 8 吗？"
        alert.informativeText = "请先停播、关小耳机，确认 3/4 已与音箱断开，8 路已静音。沿用原 4 路实测值，接入时将 8 路设为 −38 dB。新端口尚未声学复测。"
        alert.addButton(withTitle:"取消")
        alert.addButton(withTitle:"已换线，沿用实测值")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        do {
            try Hardware.checkMigration()
            let b = try Assets.migratedBass()
            change { $0.bass = b; $0.resetAfterMigration() }
            message = "已绑定到 8 路。请低电平核对新接线，尚未复测。"
        } catch { message = error.localizedDescription }
    }
    func loadCalibration() {
        guard !busy, !running else { return }
        let open = NSOpenPanel()
        open.title = "导入 T10 实测参数"
        open.allowedContentTypes = [.json]
        if open.runModal() == .OK, let url = open.url {
            do {
                let b = try Assets.calibration(from: Data(contentsOf:url))
                change { $0.bass = b; $0.upstreamLFE = false; $0.resetAfterMigration() }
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
