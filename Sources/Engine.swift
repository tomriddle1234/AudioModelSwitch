import Foundation
import Darwin

enum Assets {
    static let root = Bundle.main.resourceURL!
    static let spl: ListeningPositionSPL? = {
        let url = root.appendingPathComponent("measurements.json")
        guard let data = try? Data(contentsOf:url) else { return nil }
        return try? JSONDecoder().decode(ListeningPositionSPL.self,from:data)
    }()
    static let combined: CombinedSPL? = {
        let url = root.appendingPathComponent("combined.json")
        guard let data = try? Data(contentsOf:url) else { return nil }
        return try? JSONDecoder().decode(CombinedSPL.self,from:data)
    }()
    static let filters = root.appendingPathComponent("filters.json")
    // Keep the measured physical port until an explicit wiring confirmation.
    static let measured: Bass = {
        let url = root.appendingPathComponent("T10-measured.json")
        guard let data = try? Data(contentsOf:url),
              let b = try? JSONDecoder().decode(Bass.self,from:data), b.outputChannel == 4
        else { return Bass() }
        return b
    }()
    static let migratedPreview = try? migratedBass()
    static func migratedBass() throws -> Bass {
        guard measured.outputChannel == 4 else { throw StudioError.message("缺少 T10 原始实测档。") }
        var b = measured
        b.outputChannel = Wiring.sub
        return try calibration(from:JSONEncoder().encode(b))
    }
    static let executable = root.appendingPathComponent("camilladsp")
    static let workspace = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("AudioModelSwitchPro", isDirectory: true)
    static func export(_ profile: Profile, to url: URL) throws {
        try DSP.config(profile, filtersURL: filters).write(to: url, options: .atomic)
    }
    static func calibration(from data: Data) throws -> Bass {
        let b = try JSONDecoder().decode(Bass.self, from: data)
        guard b.outputChannel == Wiring.sub, let db = b.trimDB, (-60 ... -3).contains(db), (40...160).contains(b.crossover),
              (0...100).contains(b.delayMs), (-60...10).contains(b.lfeDB),
              (-60...10).contains(b.bassDB) else {
            throw StudioError.message("请导入已实测的 T10 校准档（outputChannel 为 8），8 路衰减须在 −60 到 −3 dB 之间。")
        }
        _ = try DSP.config(Profile(mode: .stereo21, bass: b), filtersURL: filters)
        return b
    }
}

/// Owned by a single serial queue. Externally launched DSP processes are never touched.
final class Engine {
    private var device: Hardware?
    private var proc: Process?
    private var fader: Fader?

    func setLevel(_ db: Double) throws {
        guard proc?.isRunning == true, let fader else { throw StudioError.message("监听引擎未运行") }
        try fader.set(db)
    }
    private var folder: URL?
    private var log: FileHandle?
    private let fm = FileManager.default

    private func startDSP(in dir: URL, level: Double, input: FileHandle = .nullDevice) throws {
        let config = dir.appendingPathComponent("monitor.yml")
        let trace = dir.appendingPathComponent("launch.log")
        guard fm.createFile(atPath: trace.path, contents: nil) else {
            throw StudioError.message("无法创建 DSP 日志")
        }
        let child = Process()
        child.executableURL = Assets.executable
        let port = Int.random(in:49152...65535)
        child.arguments = ["-v","-a","127.0.0.1","-p",String(port),"--gain="+String(level),config.path]
        let handle = try FileHandle(forWritingTo: trace)
        child.standardOutput = handle
        child.standardError = handle
        child.standardInput = input
        log = handle
        try child.run()
        proc = child
        // Readiness marker from the pinned CamillaDSP 4.1.3 build. Keep the USB
        // sub muted and the system default untouched until both streams are ready.
        for _ in 0..<100 {
            let lines = (try? String(contentsOf: trace, encoding: .utf8)) ?? ""
            if !child.isRunning { break }
            if lines.contains("Both capture and playback ready, release barrier") {
                Thread.sleep(forTimeInterval: 0.12)
                if child.isRunning {
                    fader = try Fader(port:port,config:config,initial:level)
                    return
                }
                break
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        let text = (try? String(contentsOf: trace, encoding: .utf8)) ?? ""
        let why = text.split(separator:"\n").last(where: { $0.contains("ERROR") }).map(String.init) ?? "请检查音频权限、采样率和设备占用"
        throw StudioError.message("CamillaDSP 未就绪。\(why.suffix(180))")
    }

    private func terminateDSP() {
        fader?.close()
        fader = nil
        if let p = proc, p.isRunning {
            p.terminate()
            for _ in 0..<45 where p.isRunning { Thread.sleep(forTimeInterval: 0.02) }
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
            p.waitUntilExit()
        }
        proc = nil
        try? log?.close()
        log = nil
        if let folder { try? fm.removeItem(at: folder) }
        folder = nil
    }

    func apply(_ p: Profile) throws {
        if p.mode.usesSub && !p.bass.ready { throw StudioError.message("请先导入 T10 校准档") }
        guard device == nil || proc != nil else {
            throw StudioError.message("上次设备恢复未完成，请先断开并核对声卡。")
        }
        // Protect speakers before even waiting for the external config check.
        if p.mode == .recording {
            if let device { try device.beginRecording() }
            else { device = try Hardware.prepare(p) }
        }
        let cfg = try DSP.live(p, filtersURL: Assets.filters)
        let dir = fm.temporaryDirectory.appendingPathComponent("AMS-"+UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        do {
            let file = dir.appendingPathComponent("monitor.yml")
            try cfg.write(to:file, options:.atomic)
            let check = Process()
            check.executableURL = Assets.executable
            check.arguments = ["-c",file.path]
            check.standardOutput = FileHandle.nullDevice
            check.standardError = FileHandle.nullDevice
            try check.run()
            check.waitUntilExit()
            guard check.terminationStatus == 0 else { throw StudioError.message("CamillaDSP 拒绝该配置") }
            if let device, proc != nil {
                try device.silenceSub()
                terminateDSP()
                try device.reconfigure(p)
            } else if device == nil {
                device = try Hardware.prepare(p)
            }
            folder = dir
            try startDSP(in:dir,level:p.levelDB)
            try device!.engage()
            try verify()
        } catch {
            if folder != dir { try? fm.removeItem(at:dir) }
            throw error
        }
    }

    @discardableResult
    func verify() throws -> DeviceStatus {
        guard let device, proc?.isRunning == true else { throw StudioError.message("DSP 进程意外退出") }
        let status = try device.verify()
        try fader?.verify()
        if let log, try log.offset() > 2_000_000 {
            try log.truncate(atOffset: 0)
            try log.seek(toOffset: 0)
        }
        return status
    }

    func stop(afterFailure: Bool = false) throws {
        let state = device
        try? state?.silenceSub()
        terminateDSP()
        try state?.restore(afterFailure: afterFailure)
        device = nil
    }
}


extension Engine {
    static func offlineCheck(_ profile: Profile) throws {
        let graph = try DSP.live(profile,filtersURL:Assets.filters)
        var config = try JSONSerialization.jsonObject(with:graph) as! [String:Any]
        // Drive a constant through five independent channels. File I/O only.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let output = dir.appendingPathComponent("test.f32")
        config["devices"] = [
            "samplerate":48000,"chunksize":256,"queuelimit":4,"volume_ramp_time":40,"volume_limit":MonitorScale.boost,
            "capture":["type":"Stdin","channels":16,"format":"F32_LE"] as [String:Any],
            "playback":["type":"File","filename":output.path,"channels":20,"format":"F32_LE"] as [String:Any]
        ] as [String:Any]
        let engine = Engine()
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        engine.folder = dir
        let pipe = Pipe()
        defer {
            try? pipe.fileHandleForWriting.close()
            engine.terminateDSP()
        }
        try JSONSerialization.data(withJSONObject:config).write(to:dir.appendingPathComponent("monitor.yml"))
        try engine.startDSP(in:dir,level:profile.levelDB,input:pipe.fileHandleForReading)
        let id = engine.proc?.processIdentifier
        let frames = 256 * 48
        var samples = [Float](repeating:0,count:frames*16)
        for i in 0..<frames {
            for bus in profile.mode.buses { samples[i*16 + bus-1] = Float(bus)/100 }
        }
        let source = samples.withUnsafeBytes { Data($0) }
        var last: Float?
        for (index,db) in [profile.levelDB,-24.5,-80,0,6,12,0,-15.5].enumerated() {
            if index > 0 { try engine.setLevel(db) }
            try pipe.fileHandleForWriting.write(contentsOf:source)
            let size = (index+1)*frames*20*4
            for _ in 0..<100 {
                if (try? output.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0 >= size { break }
                Thread.sleep(forTimeInterval:0.005)
            }
            let data = try Data(contentsOf:output)
            guard data.count >= size else { throw StudioError.message("文件回读不完整 \(data.count) / \(size)") }
            let end = size/4
            let result = data.withUnsafeBytes { Array($0.bindMemory(to:Float.self)[(end-frames*20)..<end]) }
            let gain = Float(pow(10,db/20))
            for bus in profile.mode.buses {
                let channel = Wiring.speakers[bus-1] - 1
                let measured = result[(frames-1)*20 + channel]
                let expected = Float(bus)/100 * gain
                guard abs(measured - expected) < max(1e-9,expected*0.0002) else {
                    throw StudioError.message("电平回读异常 \(bus) \(db) \(measured) / \(expected)")
                }
            }
            let curve = stride(from:0,to:frames,by:1).map { result[$0*20] }
            if let last {
                let steps = zip([last]+curve,curve).map { abs($0-$1) }
                guard steps.max()! < 0.0001 else { throw StudioError.message("音量跳变 \(steps.max()!)") }
            }
            last = curve.last
            precondition(engine.proc?.isRunning == true && engine.proc?.processIdentifier == id)
        }
    }
}
