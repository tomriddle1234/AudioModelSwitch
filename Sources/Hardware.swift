import Foundation
import CoreAudio

// Keep a device's persistent identity as well as the HAL object ID. A USB
// reconnect can invalidate the ID, or reassign it to another device.
struct OutputDevice: Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String
}

protocol MonitorIO {
    func device(_ name: String) throws -> OutputDevice
    func current() throws -> OutputDevice
    func check(_ device: OutputDevice, running: Bool) throws -> String?
    func muted(_ device: OutputDevice) throws -> Bool
    func trim(_ device: OutputDevice) throws -> Double
    func mute(_ device: OutputDevice, _ value: Bool) throws
    func setTrim(_ device: OutputDevice, _ value: Double) throws
    func channelMuted(_ device: OutputDevice, _ port: Int) throws -> Bool
    func setChannelMute(_ device: OutputDevice, _ port: Int, _ value: Bool) throws
    func checkPhones(_ device: OutputDevice) throws
    func select(_ device: OutputDevice) throws
}

final class Hardware {
    static let physical = "UMC1820"
    static let virtual = "BlackHole 16ch"
    private let io: MonitorIO
    private let interface: OutputDevice
    private let bridge: OutputDevice
    private let previous: OutputDevice
    private let beforeMuted: Bool
    private let beforeTrim: Double
    private var targetTrim: Double?
    private var appliedTrim: Double?
    private var readyForEngage = false
    private var allowPreviousSub = false
    private var changedDefault = false
    private var engaged = false
    private var closed = false
    private var recording = false
    private var savedMutes = [Int: Bool]()
    private let mains = Wiring.speakers.filter { $0 != Wiring.sub }

    // The sub has its own calibrated interlock. Keep the other five outputs
    // muted until the replacement graph is live and verified.
    private func silenceMains() throws {
        var failure: Error?
        for port in mains {
            do {
                if savedMutes[port] == nil {
                    savedMutes[port] = try io.channelMuted(interface, port)
                }
                try io.setChannelMute(interface, port, true)
            } catch { failure = error }
        }
        if let failure { throw failure }
    }

    private func restoreMains() throws {
        for port in mains where savedMutes[port] == false {
            try io.setChannelMute(interface, port, false)
        }
        savedMutes.removeAll()
    }


    static func inspect() -> DeviceStatus {
        let io = HAL()
        var notes = [String]()
        func checkDevice(_ name: String) -> OutputDevice? {
            do {
                let d = try io.device(name)
                if let warning = try io.check(d, running: false) { notes.append(warning) }
                return d
            } catch { notes.append(error.localizedDescription); return nil }
        }
        let speaker = checkDevice(physical)
        let loop = checkDevice(virtual)
        let muted = speaker.flatMap { try? io.muted($0) }
        if speaker != nil && muted == nil { notes.append("无法读取第 8 路静音状态") }
        if let speaker, muted == false, (try? io.trim(speaker)) == 0 {
            notes.append("注意，第 8 路为 0 dB，未静音")
        }
        return DeviceStatus(interfaceOK: speaker != nil && muted != nil,
                            loopbackOK: loop != nil,
                            defaultName: (try? io.current().name) ?? "未知",
                            subMuted: muted ?? false,
                            detail: notes.isEmpty ? "48 kHz · L R C LFE Ls Rs" : notes.joined(separator: " · "))
    }

    static func checkMigration() throws {
        let io = HAL()
        try checkMigration(io:io)
    }

    static func checkMigration(io: MonitorIO) throws {
        let d = try io.device(physical)
        _ = try io.check(d, running:false)
        guard try io.muted(d) else {
            throw StudioError.message("请先在音频 MIDI 设置中静音第 8 路。")
        }
    }

    static func prepare(_ profile: Profile) throws -> Hardware {
        try prepare(profile, io: HAL())
    }

    static func prepare(_ profile: Profile, io: MonitorIO) throws -> Hardware {
        let session = try Hardware(profile, io: io)
        do {
            try session.stage(profile)
            return session
        } catch {
            try session.restore(afterFailure: true)
            throw error
        }
    }

    private static func checkedTrim(_ profile: Profile) throws -> Double? {
        guard profile.validGain else {
            throw StudioError.message("监听电平越界，音箱最高 +12 dB，耳机最高 0 dB")
        }
        if profile.mode.usesSub {
            guard profile.bass.outputChannel == Wiring.sub, let db = profile.bass.trimDB, db.isFinite, (-60 ... -3).contains(db) else {
                throw StudioError.message("低音炮尚未校准，不能启用第 8 路")
            }
            return db
        }
        return nil
    }

    private init(_ profile: Profile, io: MonitorIO) throws {
        _ = try Self.checkedTrim(profile)
        self.io = io
        previous = try io.current()
        interface = try io.device(Self.physical)
        bridge = try io.device(Self.virtual)
        _ = try io.check(interface, running: false)
        _ = try io.check(bridge, running: false)
        beforeTrim = try io.trim(interface)
        beforeMuted = try io.muted(interface)
        if !beforeMuted, profile.bass.outputChannel == Wiring.sub, let db = profile.bass.trimDB, (-60 ... -3).contains(db) {
            allowPreviousSub = abs(beforeTrim - db) <= 0.05
        }
    }

    // Stage changes with the sub muted. In a mode transition BlackHole
    // remains the default even while the previous DSP process is stopped.
    private func stage(_ profile: Profile) throws {
        recording = profile.mode == .recording
        targetTrim = try Self.checkedTrim(profile)
        try io.mute(interface, true)
        if recording { try silenceMains() }
        let selected = changedDefault ? bridge : previous
        try validate(selected: selected, muted: true, running: false, checkTrim: false)
        if let db = targetTrim {
            try io.setTrim(interface, db)
            appliedTrim = db
        }
        try validate(selected: selected, muted: true, running: false)
        readyForEngage = true
    }

    func beginRecording() throws {
        guard !closed else { throw StudioError.message("监听会话已关闭") }
        recording = true
        try silenceSub()
        try silenceMains()
    }

    func silenceSub() throws {
        guard !closed else { return }
        if (try? io.muted(interface)) != (!engaged || targetTrim == nil) {
            allowPreviousSub = false
        }
        try io.mute(interface, true)
        engaged = false
        readyForEngage = false
    }

    func reconfigure(_ profile: Profile) throws {
        guard !closed, try io.current() == bridge else {
            throw StudioError.message("默认输出不再是 BlackHole，无法切换监听模式")
        }
        try silenceSub()
        try stage(profile)
    }

    @discardableResult
    private func validate(selected: OutputDevice, muted: Bool, running: Bool, checkTrim: Bool = true) throws -> String? {
        guard try io.current() == selected else { throw StudioError.message("系统默认输出已改变") }
        _ = try io.check(interface, running: running)
        let layoutWarning = try io.check(bridge, running: running)
        guard try io.muted(interface) == muted else { throw StudioError.message("第 8 路静音状态已改变") }
        if recording {
            for port in mains {
                guard try io.channelMuted(interface, port) else {
                    throw StudioError.message("录音保护失效，第 \(port) 路未静音")
                }
            }
            try io.checkPhones(interface)
        }
        if checkTrim, let db = targetTrim, try abs(io.trim(interface) - db) > 0.05 {
            throw StudioError.message("第 8 路衰减与校准不符")
        }
        return layoutWarning
    }

    func engage() throws {
        guard !closed, !engaged, readyForEngage else { throw StudioError.message("请重新准备监听会话") }
        readyForEngage = false
        do {
            try validate(selected: changedDefault ? bridge : previous, muted: true, running: true)
            if previous != bridge && !changedDefault {
                changedDefault = true
                try io.select(bridge)
            }
            try validate(selected: bridge, muted: true, running: true)
            if !recording { try restoreMains() }
            if targetTrim != nil { try io.mute(interface, false) }
            engaged = true
            try verify()
        } catch {
            // The owner must stop CamillaDSP before restoring the default.
            allowPreviousSub = false
            try? silenceSub()
            throw error
        }
    }

    // Reuse the fully validated device identities and mute state for the UI.
    // A healthy session needs no second pass over the global CoreAudio list.
    @discardableResult
    func verify() throws -> DeviceStatus {
        guard !closed, engaged else { throw StudioError.message("监听尚未接通") }
        do {
            let warning = try validate(selected: bridge, muted: targetTrim == nil, running: true)
            return DeviceStatus(interfaceOK:true, loopbackOK:true, defaultName:bridge.name,
                                subMuted:targetTrim == nil, detail:warning ?? "48 kHz · L R C LFE Ls Rs")
        } catch {
            allowPreviousSub = false
            try? io.mute(interface, true)
            if recording { try? silenceMains() }
            throw error
        }
    }

    // Only roll back changes we still own. Never bring a 0 dB sub back live,
    // or re-enable it after an unplug, manual mute or external volume change.
    func restore(afterFailure: Bool = false) throws {
        guard !closed else { return }
        let keepSilent = afterFailure && (recording || !savedMutes.isEmpty)
        var failures = [String]()
        if keepSilent {
            allowPreviousSub = false
            do { try silenceMains() }
            catch { failures.append(error.localizedDescription) }
        }
        let mutedAsExpected = (try? io.muted(interface)) == (!engaged || targetTrim == nil)
        do { try io.mute(interface, true) }
        catch { failures.append(error.localizedDescription) }
        do {
            if changedDefault, try io.current() == bridge {
                if previous == interface && !failures.isEmpty {
                    throw StudioError.message("无法确认音箱静音，未切回直出")
                }
                if previous == interface { _ = try io.check(interface, running: false) }
                try io.select(previous)
            }
            changedDefault = false
        } catch { failures.append(error.localizedDescription) }
        if failures.isEmpty {
            do {
                let now = try io.trim(interface)
                let unchanged = abs(now - (appliedTrim ?? beforeTrim)) <= 0.05
                if unchanged, appliedTrim != nil, abs(now - beforeTrim) > 0.05 {
                    try io.setTrim(interface, beforeTrim)
                }
                if allowPreviousSub, mutedAsExpected, unchanged,
                   try io.current() == previous, try abs(io.trim(interface) - beforeTrim) <= 0.05 {
                    _ = try io.check(interface, running: false)
                    try io.mute(interface, false)
                }
            } catch { failures.append(error.localizedDescription) }
        }
        guard failures.isEmpty else {
            allowPreviousSub = false
            throw StudioError.message("恢复设备时出错。" + failures.joined(separator: " · "))
        }
        if !keepSilent { try restoreMains() }
        closed = true
    }
}

private struct HAL: MonitorIO {
    private let system = AudioObjectID(kAudioObjectSystemObject)
    private let output = kAudioObjectPropertyScopeOutput

    private func address(_ key: UInt32, _ scope: UInt32 = kAudioObjectPropertyScopeGlobal,
                         _ channel: UInt32 = 0) -> AudioObjectPropertyAddress {
        .init(mSelector: key, mScope: scope, mElement: channel)
    }

    private func read<T>(_ id: AudioObjectID, _ property: AudioObjectPropertyAddress,
                         _ initial: T) throws -> T {
        var a = property, value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutableBytes(of: &value) {
            AudioObjectGetPropertyData(id, &a, 0, nil, &size, $0.baseAddress!)
        }
        guard status == noErr && size == MemoryLayout<T>.size else {
            throw StudioError.message("无法读取音频设备参数 \(property.mSelector)（\(status)）")
        }
        return value
    }

    private func bytes<R>(_ id: AudioObjectID, _ property: AudioObjectPropertyAddress,
                          _ body: (UnsafeMutableRawPointer, Int) throws -> R) throws -> R {
        var a = property, size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, (4...1_048_576).contains(size) else {
            throw StudioError.message("无法读取设备列表或声道布局")
        }
        let capacity = Int(size)
        let raw = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 16)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, raw) == noErr, size <= capacity else {
            throw StudioError.message("音频设备列表或布局已改变")
        }
        return try body(raw, Int(size))
    }

    private func string(_ id: AudioDeviceID, _ key: UInt32) throws -> String {
        guard let value = try read(id, address(key), Optional<Unmanaged<CFString>>.none) else {
            throw StudioError.message("音频设备缺少名称或标识")
        }
        return value.takeRetainedValue() as String
    }

    private func identity(_ id: AudioDeviceID) throws -> OutputDevice {
        try OutputDevice(id: id, uid: string(id, kAudioDevicePropertyDeviceUID),
                         name: string(id, kAudioObjectPropertyName))
    }

    func device(_ name: String) throws -> OutputDevice {
        let ids = try bytes(system, address(kAudioHardwarePropertyDevices)) { raw, length in
            Array(UnsafeBufferPointer(start: raw.assumingMemoryBound(to: AudioDeviceID.self),
                                      count: length / MemoryLayout<AudioDeviceID>.stride))
        }
        let matches = ids.filter { (try? string($0, kAudioObjectPropertyName)) == name }
        guard matches.count == 1, let id = matches.first else {
            throw StudioError.message(matches.isEmpty ? "未找到 \(name)" : "检测到多个同名设备 \(name)")
        }
        return try identity(id)
    }

    func current() throws -> OutputDevice {
        try identity(read(system, address(kAudioHardwarePropertyDefaultOutputDevice), AudioDeviceID(0)))
    }

    private func live(_ device: OutputDevice) throws {
        guard try identity(device.id) == device,
              try read(device.id, address(kAudioDevicePropertyDeviceIsAlive), UInt32(0)) == 1 else {
            throw StudioError.message("\(device.name) 已断开或重新连接")
        }
    }

    private func count(_ id: AudioDeviceID, _ scope: UInt32) throws -> Int {
        try bytes(id, address(kAudioDevicePropertyStreamConfiguration, scope)) { p, n in
            let count = Int(p.load(as: UInt32.self))
            let header = MemoryLayout<AudioBufferList>.size - MemoryLayout<AudioBuffer>.stride
            guard header + count * MemoryLayout<AudioBuffer>.stride <= n else {
                throw StudioError.message("声道数量无效")
            }
            let list = UnsafeMutableAudioBufferListPointer(p.assumingMemoryBound(to: AudioBufferList.self))
            return list.reduce(0) { $0 + Int($1.mNumberChannels) }
        }
    }

    private func layout(_ d: OutputDevice) throws -> Bool {
        try bytes(d.id, address(kAudioDevicePropertyPreferredChannelLayout, output)) { p,n in
            let header = MemoryLayout<AudioChannelLayout>.size - MemoryLayout<AudioChannelDescription>.stride
            guard n >= header else { return false }
            let tag = p.load(as: AudioChannelLayoutTag.self)
            let physical = d.name == Hardware.physical
            if tag == kAudioChannelLayoutTag_MPEG_5_1_A { return !physical }
            let ports = physical ? Wiring.speakers : Array(1...6)
            let required = ports.max()!
            guard tag == kAudioChannelLayoutTag_UseChannelDescriptions,
                  n >= header + required * MemoryLayout<AudioChannelDescription>.stride,
                  p.load(fromByteOffset: 8, as: UInt32.self) >= UInt32(required) else { return false }
            let labels = p.advanced(by: header).assumingMemoryBound(to: AudioChannelDescription.self)
            if physical {
                for port in Wiring.phones where (1...6).contains(labels[port - 1].mChannelLabel) {
                    return false
                }
            }
            return (0..<6).allSatisfy { labels[ports[$0] - 1].mChannelLabel == UInt32($0 + 1) }
        }
    }

    func check(_ device: OutputDevice, running: Bool) throws -> String? {
        try live(device)
        let id = device.id
        guard try read(id, address(kAudioDevicePropertyNominalSampleRate), Float64(0)) == 48_000 else {
            throw StudioError.message("请将 \(device.name) 设为 48 kHz")
        }
        if running, try read(id, address(kAudioDevicePropertyDeviceIsRunningSomewhere), UInt32(0)) == 0 {
            throw StudioError.message("\(device.name) 没有活动音频流")
        }
        let mapped = (try? layout(device)) == true
        let hint = "请在音频 MIDI 设置中将 \(device.name) 前六路设为 L R C LFE Ls Rs"
        if device.name == Hardware.virtual {
            guard try count(id, output) == 16, try count(id, kAudioObjectPropertyScopeInput) == 16 else {
                throw StudioError.message("BlackHole 需要 16 路输入和输出")
            }
            return mapped ? nil : hint
        }
        guard device.name == Hardware.physical, try count(id, output) == 20 else {
            throw StudioError.message("需要 UMC1820 的 20 路输出")
        }
        guard mapped else { throw StudioError.message("音频 MIDI 设置中请将 UMC1820 的 L R C LFE Ls Rs 分别设为 1 2 7 8 5 6") }
        guard try gain(id, 0) <= -2.999 else { throw StudioError.message("UMC1820 主音量超过 −3 dB") }
        for (i, db) in [(1,-6.25),(2,-7.65),(7,-28.30),(5,-15.10),(6,-14.90)] {
            guard try abs(gain(id, UInt32(i)) - db) <= 0.05 else {
                throw StudioError.message("UMC1820 第 \(i) 路应为 \(db) dB，请先核对系统衰减")
            }
        }
        return nil
    }

    private func gain(_ id: AudioDeviceID, _ channel: UInt32) throws -> Double {
        let value = try read(id, address(kAudioDevicePropertyVolumeDecibels, output, channel), Float32(0))
        guard value.isFinite else { throw StudioError.message("UMC1820 音量读数无效") }
        return Double(value)
    }

    func channelMuted(_ d: OutputDevice, _ port: Int) throws -> Bool {
        try live(d)
        return try read(d.id, address(kAudioDevicePropertyMute, output, UInt32(port)), UInt32(0)) != 0
    }

    func setChannelMute(_ d: OutputDevice, _ port: Int, _ value: Bool) throws {
        try live(d)
        try write(d.id, address(kAudioDevicePropertyMute, output, UInt32(port)), UInt32(value ? 1 : 0)) {
            try channelMuted(d, port) == value
        }
    }

    func checkPhones(_ d: OutputDevice) throws {
        let left = try gain(d.id, 3), right = try gain(d.id, 4)
        guard try !channelMuted(d, 3), try !channelMuted(d, 4),
              abs(left - right) <= 0.05, left > -96, right > -96 else {
            throw StudioError.message("请先确认中置和炮已移到 7/8，再解除 3/4 静音并设为相同电平")
        }
    }

    func muted(_ d: OutputDevice) throws -> Bool {
        try read(d.id, address(kAudioDevicePropertyMute, output, UInt32(Wiring.sub)), UInt32(0)) != 0
    }

    func trim(_ d: OutputDevice) throws -> Double { try gain(d.id, UInt32(Wiring.sub)) }

    // HAL properties can update asynchronously. Confirm the actual readback.
    private func write<T>(_ id: AudioObjectID, _ property: AudioObjectPropertyAddress,
                          _ value: T, confirmed: () throws -> Bool) throws {
        if try confirmed() { return }
        var a = property
        let status = withUnsafeBytes(of: value) {
            AudioObjectSetPropertyData(id, &a, 0, nil, UInt32($0.count), $0.baseAddress!)
        }
        guard status == noErr else { throw StudioError.message("无法更新音频设备（\(status)）") }
        for _ in 0..<40 {
            if try confirmed() { return }
            Thread.sleep(forTimeInterval: 0.01)
        }
        throw StudioError.message("设备参数写入后校验失败")
    }

    func mute(_ d: OutputDevice, _ value: Bool) throws {
        try live(d)
        try write(d.id, address(kAudioDevicePropertyMute, output, UInt32(Wiring.sub)), UInt32(value ? 1 : 0)) {
            try muted(d) == value
        }
    }

    func setTrim(_ d: OutputDevice, _ value: Double) throws {
        try live(d)
        guard try muted(d), value.isFinite, value <= 0 else {
            throw StudioError.message("第 8 路未静音或衰减无效，已跳过写入")
        }
        try write(d.id, address(kAudioDevicePropertyVolumeDecibels, output, UInt32(Wiring.sub)), Float32(value)) {
            try abs(trim(d) - value) <= 0.05 && muted(d)
        }
    }

    func select(_ d: OutputDevice) throws {
        try live(d)
        try write(system, address(kAudioHardwarePropertyDefaultOutputDevice), d.id) {
            try current() == d
        }
    }
}
