import Foundation

// All transitions run against an in-memory device graph. --inspect accesses
// only the read-only device enumeration path, never HAL setters or playback.
private final class MockIO: MonitorIO {
    let umc = OutputDevice(id: 2, uid: "P", name: Hardware.physical)
    let hole = OutputDevice(id: 3, uid: "V", name: Hardware.virtual)
    let other = OutputDevice(id: 4, uid: "O", name: "Other")
    var selected: OutputDevice?
    var stream = true
    var muted = true
    var db = 0.0
    var canWrite = true
    var silent = Set<Int>()
    func channelMuted(_ device: OutputDevice, _ port: Int) throws -> Bool { silent.contains(port) }
    func setChannelMute(_ device: OutputDevice, _ port: Int, _ value: Bool) throws {
        precondition([1,2,5,6,7].contains(port))
        if value { silent.insert(port) } else { silent.remove(port) }
    }
    func checkPhones(_ device: OutputDevice) throws { precondition(device == umc) }
    var changes = [String]()
    var checks = 0
    var layoutWarning: String?
    func device(_ name: String) throws -> OutputDevice { name == Hardware.physical ? umc : hole }
    func current() throws -> OutputDevice { selected ?? umc }
    func check(_ device: OutputDevice, running: Bool) throws -> String? {
        checks += 1
        if running && !stream { throw StudioError.message("engine stopped") }
        return device == hole ? layoutWarning : nil
    }
    func muted(_ device: OutputDevice) throws -> Bool { muted }
    func trim(_ device: OutputDevice) throws -> Double { db }
    func mute(_ device: OutputDevice, _ value: Bool) throws {
        precondition(device == umc)
        precondition(value || db <= -3)
        muted = value
        changes.append(value ? "mute" : "unmute")
    }
    func setTrim(_ device: OutputDevice, _ value: Double) throws {
        precondition(muted && device == umc)
        if !canWrite { throw StudioError.message("locked") }
        db = value
        changes.append("trim")
    }
    func select(_ device: OutputDevice) throws {
        precondition(muted)
        selected = device
        changes.append(device.uid)
    }
}

@main
struct HardwareTests {
    static func reject(_ body: () throws -> Void) {
        do { try body(); fatalError("expected rejection") }
        catch {}
    }

    static func main() throws {
        if CommandLine.arguments.contains("--inspect") {
            print(Hardware.inspect())
            return
        }
        let main = Profile()
        let gainIO = MockIO()
        for bad in [12.1, -121, .infinity, .nan] {
            reject { _ = try Hardware.prepare(Profile(mode:.stereo,levelDB:bad), io:gainIO) }
        }
        reject { _ = try Hardware.prepare(Profile(mode:.recording,eq:false,levelDB:0.1),io:gainIO) }
        precondition(gainIO.changes.isEmpty)
        let boosted = try Hardware.prepare(Profile(mode:.five,levelDB:12),io:gainIO)
        try boosted.engage()
        gainIO.layoutWarning = "MIDI layout"
        gainIO.checks = 0
        let status = try boosted.verify()
        precondition(gainIO.checks == 2 && status.defaultName == Hardware.virtual)
        precondition(status.subMuted && status.interfaceOK && status.loopbackOK && status.detail == "MIDI layout")
        try boosted.silenceSub()
        try boosted.reconfigure(Profile(mode:.stereo,levelDB:6))
        try boosted.engage()
        try boosted.restore()
        precondition(gainIO.selected == gainIO.umc)
        var sub = Profile(mode: .surround51)
        sub.bass.outputChannel = 8
        let io = MockIO()
        for bad in [nil, -60.1, -2.9, 0, .infinity, .nan] as [Double?] {
            sub.bass.trimDB = bad
            reject { _ = try Hardware.prepare(sub, io: io) }
        }
        precondition(io.changes.isEmpty)
        sub.bass.trimDB = -26
        let migration = MockIO()
        migration.muted = false
        reject { try Hardware.checkMigration(io:migration) }
        migration.muted = true
        try Hardware.checkMigration(io:migration)
        var old = sub
        old.bass.outputChannel = 4
        reject { _ = try Hardware.prepare(old,io:migration) }
        precondition(migration.changes.isEmpty)
        let session = try Hardware.prepare(main, io: io)
        precondition(io.selected == nil && io.muted)
        try session.engage()
        precondition(io.selected == io.hole && io.muted)
        try session.silenceSub()
        io.stream = false
        try session.reconfigure(sub)
        precondition(io.selected == io.hole && io.muted && io.db == -26)
        io.stream = true
        try session.engage()
        try session.verify()
        precondition(!io.muted)
        try session.silenceSub()
        try session.reconfigure(main)
        try session.engage()
        precondition(io.selected == io.hole && io.muted && !io.changes.contains("P"))
        try session.restore()
        precondition(io.selected == io.umc && io.muted && io.db == 0)
        let writes = io.changes.count
        try session.restore()
        try session.silenceSub()
        reject { try session.engage() }
        reject { try session.reconfigure(sub) }
        precondition(writes == io.changes.count)

        let phones = MockIO()
        phones.silent = [5]
        let rec = Profile(mode: .recording)
        let monitor = try Hardware.prepare(rec, io: phones)
        try monitor.engage()
        precondition(phones.silent == [1,2,5,6,7] && phones.muted)
        try monitor.reconfigure(main)
        try monitor.engage()
        precondition(phones.silent == [5])
        try monitor.reconfigure(rec)
        try monitor.engage()
        phones.silent.remove(7)
        reject { try monitor.verify() }
        try monitor.restore(afterFailure: true)
        precondition(phones.silent == [1,2,5,6,7] && phones.muted)

        let swap = MockIO()
        swap.db = -31.5
        var measured = sub
        measured.bass.trimDB = -38
        let linked = try Hardware.prepare(measured,io:swap)
        try linked.engage()
        precondition(!swap.muted && swap.db == -38)
        try linked.beginRecording()
        precondition(swap.muted && swap.silent == [1,2,5,6,7])
        try linked.reconfigure(rec)
        try linked.engage()
        try linked.reconfigure(measured)
        precondition(swap.muted && swap.silent == [1,2,5,6,7])
        try linked.engage()
        precondition(!swap.muted && swap.silent.isEmpty)
        try linked.restore()
        precondition(swap.muted && swap.db == -31.5)
        let stopped = MockIO()
        let notReady = try Hardware.prepare(sub, io: stopped)
        stopped.stream = false
        reject { try notReady.engage() }
        try notReady.restore()
        precondition(stopped.muted && stopped.db == 0 && stopped.selected == nil)

        let locked = MockIO()
        locked.canWrite = false
        reject { _ = try Hardware.prepare(sub, io: locked) }
        precondition(locked.muted && locked.selected == nil)

        let changed = MockIO()
        let active = try Hardware.prepare(sub, io: changed)
        try active.engage()
        changed.db = -32
        reject { try active.verify() }
        precondition(changed.muted)
        changed.selected = changed.other
        try active.restore()
        precondition(changed.selected == changed.other && changed.db == -32)

        let unsafe = MockIO()
        unsafe.muted = false
        let guarded = try Hardware.prepare(sub, io: unsafe)
        try guarded.engage()
        try guarded.restore()
        precondition(unsafe.muted && unsafe.db == 0)

        let external = MockIO()
        external.muted = false
        external.db = -26
        let saved = try Hardware.prepare(sub, io: external)
        try saved.engage()
        try saved.silenceSub()
        try saved.restore()
        precondition(!external.muted && external.db == -26)

        let manual = try Hardware.prepare(sub, io: external)
        try manual.engage()
        external.muted = true
        reject { try manual.verify() }
        try manual.silenceSub()
        try manual.restore()
        precondition(external.muted)
        print("Hardware session and rollback tests passed")
    }
}
