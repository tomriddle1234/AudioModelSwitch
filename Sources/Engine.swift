import Foundation
import Darwin

enum Assets {
    static let root = Bundle.main.resourceURL!
    static let spl: ListeningPositionSPL? = {
        let url = root.appendingPathComponent("measurements.json")
        guard let data = try? Data(contentsOf:url) else { return nil }
        return try? JSONDecoder().decode(ListeningPositionSPL.self,from:data)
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
    private var folder: URL?
    private var log: FileHandle?
    private let fm = FileManager.default

    private func startDSP(in dir: URL, input: FileHandle = .nullDevice) throws {
        let config = dir.appendingPathComponent("monitor.yml")
        let trace = dir.appendingPathComponent("launch.log")
        guard fm.createFile(atPath: trace.path, contents: nil) else {
            throw StudioError.message("无法创建 DSP 日志")
        }
        let child = Process()
        child.executableURL = Assets.executable
        child.arguments = ["-v",config.path]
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
                    // Keep the descriptor open but unlink the log on shutdown.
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
        let cfg = try DSP.config(p, filtersURL: Assets.filters)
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
            try startDSP(in:dir)
            try device!.engage()
            try verify()
        } catch {
            if folder != dir { try? fm.removeItem(at:dir) }
            throw error
        }
    }

    func verify() throws {
        guard let device, proc?.isRunning == true else { throw StudioError.message("DSP 进程意外退出") }
        try device.verify()
        if let log, try log.offset() > 2_000_000 {
            try log.truncate(atOffset: 0)
            try log.seek(toOffset: 0)
        }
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
        let graph = try DSP.config(profile,filtersURL:Assets.filters)
        var config = try JSONSerialization.jsonObject(with:graph) as! [String:Any]
        // Silence via a pipe held open by the test, with no system capture or playback.
        config["devices"] = [
            "samplerate":48000,"chunksize":256,"queuelimit":4,
            "capture":["type":"Stdin","channels":16,"format":"F32_LE"] as [String:Any],
            "playback":["type":"File","filename":"/dev/null","channels":20,"format":"F32_LE"] as [String:Any]
        ] as [String:Any]
        let engine = Engine()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        engine.folder = dir
        let pipe = Pipe()
        defer {
            try? pipe.fileHandleForWriting.close()
            engine.terminateDSP()
        }
        try JSONSerialization.data(withJSONObject:config).write(to:dir.appendingPathComponent("monitor.yml"))
        try engine.startDSP(in:dir, input:pipe.fileHandleForReading)
        precondition(engine.proc?.isRunning == true)
    }
}
