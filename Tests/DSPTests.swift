import Foundation

/// No live playback. Only --check ever sees the CoreAudio configuration.
/// The impulse tests run CamillaDSP with both devices replaced by ordinary files.
@main struct DSPTests {
    static let count = 8192
    static let strideIn = 16
    static let strideOut = 20
    static let filters = URL(fileURLWithPath: "Resources/filters.json")
    static let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    static let fileIn = dir.appendingPathComponent("input.raw")
    static let fileOut = dir.appendingPathComponent("output.raw")
    static let yaml = dir.appendingPathComponent("graph.yml")
    static let amplitude: Float = 0.0625

    static func run(_ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
        p.arguments = ["-l","error"] + args + [yaml.path]
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { fatalError("CamillaDSP rejected \(args)") }
    }

    static func render(_ profile: Profile, _ channel: Int, _ amp: Float = amplitude) throws -> [Float] {
        typealias Object = [String: Any]
        let graph = try DSP.config(profile, filtersURL: filters)
        if channel == 0 {
            try graph.write(to: yaml)
            try run(["--check"])
        }
        var config = try JSONSerialization.jsonObject(with: graph) as! Object
        config["devices"] = [
            "samplerate": 48000, "chunksize": 256, "queuelimit": 4,
            "capture": ["type":"RawFile", "filename":fileIn.path, "format":"F32_LE", "channels":strideIn] as Object,
            "playback": ["type":"File", "filename":fileOut.path, "format":"F32_LE", "channels":strideOut] as Object
        ] as Object
        var samples = [Float](repeating: 0, count: count * strideIn)
        if channel == -1 {
            for i in 0..<6 { samples[i] = amp }
        } else if channel >= 6 {
            for i in 6..<16 { samples[i] = amp }
        } else {
            samples[channel] = amp
        }
        try samples.withUnsafeBytes { try Data($0).write(to: fileIn) }
        try JSONSerialization.data(withJSONObject:config).write(to:yaml)
        try run([])
        let result = try Data(contentsOf:fileOut).withUnsafeBytes { Array($0.bindMemory(to:Float.self)) }
        precondition(result.count == count * strideOut && result.allSatisfy { $0.isFinite })
        return result
    }

    static func impulse(_ samples: [Float], _ channel: Int) -> [Double] {
        stride(from: channel, to: samples.count, by: strideOut).map { Double(samples[$0] / amplitude) }
    }

    static func magnitude(_ h: [Double], _ frequency: Double) -> Double {
        let w = 2 * Double.pi * frequency / 48000
        var re = 0.0, im = 0.0
        for (n,v) in h.enumerated() {
            re += v * cos(w * Double(n))
            im -= v * sin(w * Double(n))
        }
        return hypot(re, im)
    }

    static func close(_ a: Double, _ b: Double, _ context: String, tolerance: Double = 0.0003) {
        precondition(abs(a-b) < tolerance, "\(context) got \(a), expected \(b)")
    }

    // Analytical transfer function of cascaded peaking biquads. Compare to the
    // returned waveform, not the list of filter names in the generated JSON.
    static func response(_ bands: [[Double]], at hz: Double) -> Double {
        let w = 2 * Double.pi * hz / 48000
        return bands.reduce(1.0) { result, band in
            let w0 = 2 * Double.pi * band[0] / 48000
            let a = pow(10.0, band[2] / 40)
            let y = sin(w0) * sin(w) / (2 * band[1])
            let x = cos(w) - cos(w0)
            return result * hypot(x, y*a) / hypot(x, y/a)
        }
    }

    static func main() throws {
        guard CommandLine.arguments.count == 2 else { fatalError("Usage: DSPTests /path/to/camilladsp") }
        try FileManager.default.createDirectory(at:dir, withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        // Expected output numbers (one-based) for each individual input L R C LFE Ls Rs.
        let layouts: [(Mode, Bool, [[Int]])] = [
            (.stereo,     false, [[1],[2],[1,2],[],[1],[2]]),
            (.recording,  false, [[3],[4],[3,4],[],[3],[4]]),
            (.five,       false, [[1],[2],[7],[],[5],[6]]),
            (.surround51, false, [[1],[2],[7],[8],[5],[6]]),
            (.phantom41,  false, [[1],[2],[1,2],[8],[5],[6]]),
            (.stereo21,   false, [[1,8],[2,8],[1,2,8],[8],[1,8],[2,8]]),
            (.rear,       false, [[],[],[],[],[5],[6]]),
            (.rear,       true,  [[5],[6],[5,6],[],[5],[6]])
        ]
        for (mode, feed, routes) in layouts {
            for eq in [false,true] {
                let p = Profile(mode:mode, eq:eq, surroundFeed:feed)
                for i in 0...6 {
                    let samples = try render(p,i)
                    var seen = Set<Int>()
                    for (index,v) in samples.enumerated() where v != 0 { seen.insert(index % 20 + 1) }
                    let expected = i == 6 ? [] : routes[i]
                    precondition(seen.sorted() == expected, "\(mode) in \(i) got \(seen), expected \(expected)")
                    if !eq && mode != .stereo21 && i != 3 {
                        for d in expected {
                            let isFold = (i == 2 && d != 7) || (i > 3 && (d <= 2 || mode == .recording || feed))
                            close(Double(samples[d-1] / amplitude), isFold ? 1 / sqrt(2) : 1, "fold")
                        }
                    }
                }
            }
        }
        for mode in [Mode.surround51,.phantom41,.stereo21] {
            var p = Profile(mode:mode, eq:false, manageBass:true)
            p.bass.crossover = 90
            let samples = try render(p,0)
            let hi = impulse(samples,0), lo = impulse(samples,7)
            close(magnitude(hi,90),0.5,"LR4 high")
            close(magnitude(lo,90),0.5,"LR4 low")
            for hz in [35.0,90,145,600] {
                close(magnitude(zip(hi,lo).map(+),hz),1,"LR4 sum")
            }
            let lfe = impulse(try render(p,3),7)
            close(magnitude(lfe,120),1/sqrt(2),"LFE independent 120 Hz")
            p.bass.lfeDB = 10
            p.bass.bassDB = -6
            p.bass.delayMs = 5
            p.bass.polarityInverted = true
            let delayed = impulse(try render(p,3),7)
            for j in 0..<1500 {
                close(delayed[j], j < 240 ? 0.0 : -sqrt(10)*lfe[j-240], "sub polarity + delay")
            }
            close(magnitude(impulse(try render(p,0),7),90),0.5 * pow(10,-6.0/20),"redirect gain")
        }

        var p = Profile(mode:.five, eq:true)
        let room = try JSONDecoder().decode([String:[[Double]]].self, from:Data(contentsOf:filters))
        for (index,key) in ["L","R","C","","BL","BR"].enumerated() where !key.isEmpty {
            let bands = room[key]!
            let samples = impulse(try render(p,index),index == 2 ? 6 : index)
            for band in bands {
                close(magnitude(samples,band[0]),response(bands, at:band[0]),"EQ \(key)")
            }
        }
        var rec = Profile(mode:.recording,eq:true)
        let flat = try render(rec,0)
        close(magnitude(impulse(flat,2),91),1,"REC ignores room EQ")
        let right = try render(rec,1)
        close(magnitude(impulse(right,3),77),1,"REC right ignores room EQ")
        rec.eq = false
        let dryPhones = try render(rec,0)
        let dryRight = try render(rec,1)
        precondition(dryPhones == flat && dryRight == right)
        var source = try JSONDecoder().decode(Bass.self,from:Data(contentsOf:URL(fileURLWithPath:"Resources/T10-measured.json")))
        precondition(!source.ready)
        source.outputChannel = 8
        var actual = Profile(mode:.stereo21,eq:true,bass:source,levelDB:-12)
        let calibrated = try render(actual,0)
        actual.eq = false
        let dry = try render(actual,0)
        close(magnitude(impulse(calibrated,7),49)/magnitude(impulse(dry,7),49),pow(10,-6.5/20),"measured 49 Hz EQ")
        close(magnitude(impulse(dry,7),75),0.5*pow(10,(-12.0+3.5)/20),"75 Hz LR4 + redirect trim")
        let lfeIn = try render(actual,3)
        close(magnitude(impulse(lfeIn,7),120),pow(10,(-12.0+9.6)/20)/sqrt(2),"LFE trim after transfer",tolerance:0.001)
        var redirected = Profile(mode:.stereo21, eq:true)
        redirected.bass.filters = [[65, 1.5, -4]]
        let subEQ = impulse(try render(redirected,0),7)
        redirected.eq = false
        let subDry = impulse(try render(redirected,0),7)
        close(magnitude(subEQ,65)/magnitude(subDry,65),pow(10,-4.0/20),"sub EQ only")
        let rear = Profile(mode:.rear, eq:true, surroundFeed:true)
        let rearCenter = impulse(try render(rear,2),4)
        close(magnitude(rearCenter,67),response(room["BL"]!,at:67)/sqrt(2),"rear EQ after fold")
        p.eq = false
        p.levelDB = -6
        close(Double(try render(p,2)[6]/amplitude),pow(10,-6.0/20),"master")
        p = Profile(mode:.stereo,eq:false)
        close(Double(try render(p,-1,1)[0]),pow(10,-0.1/20),"peak ceiling")
        p.levelDB = 12
        close(Double(try render(p,0)[0]/amplitude),pow(10,12.0/20),"positive master")
        close(Double(try render(p,0,1)[0]),pow(10,-0.1/20),"boost ceiling")
        p.levelDB = 12.1
        precondition((try? DSP.live(p,filtersURL:filters)) == nil)
        precondition((try? DSP.config(p,filtersURL:filters)) == nil)
        p = Profile(mode:.recording,eq:false,levelDB:0.1)
        precondition((try? DSP.config(p,filtersURL:filters)) == nil)
        p = Profile(mode:.stereo21)
        p.bass.filters = [[80,1,4]]
        precondition((try? DSP.config(p,filtersURL:filters)) == nil)
        print("CamillaDSP offline tests passed. 16 layouts/EQ states, all 16 inputs and 20 outputs, LR4, LFE, polarity, delay, EQ, level and peak ceiling.")
    }
}
