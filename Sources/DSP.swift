import Foundation

/// Zero-based indices throughout, with BlackHole 1–6 carrying L, R, C, LFE, Ls, Rs.
/// The physical trims stay on the interface and are never duplicated in the DSP.
enum DSP {
    private typealias Object = [String: Any]
    private static let fold = -10 * log10(2.0)

    // Live gain is applied once by CamillaDSP's main fader, before the matrix.
    // Standalone exports have no controller, so they keep the static matrix gain.
    static func live(_ profile: Profile, filtersURL: URL) throws -> Data {
        guard profile.validGain else { throw StudioError.message("监听电平越界") }
        var unity = profile
        unity.levelDB = 0
        return try config(unity,filtersURL:filtersURL)
    }

    static func config(_ profile: Profile, filtersURL: URL) throws -> Data {
        let mode = profile.mode
        let bass = profile.bass
        let management = mode == .stereo21 || (mode.usesSub && profile.manageBass)
        guard profile.validGain,
              (40...160).contains(bass.crossover), (0...100).contains(bass.delayMs),
              (-60...10).contains(bass.lfeDB), (-60...10).contains(bass.bassDB) else {
            throw StudioError.message("请检查监听电平、分频、延时和低频增益范围。")
        }

        let devices: Object = [
            "samplerate": 48000, "chunksize": 256, "queuelimit": 4,
            "volume_ramp_time": 40, "volume_limit": mode == .recording ? 0 : MonitorScale.boost,
            // BlackHole 0.5+ exposes an adjustable clock. No fixed-rate conversion.
            "enable_rate_adjust": true, "target_level": 512, "adjust_period": 3,
            "capture": ["type": "CoreAudio", "device": "BlackHole 16ch", "channels": 16] as Object,
            "playback": ["type": "CoreAudio", "device": "UMC1820", "channels": 20, "exclusive": false] as Object
        ]

        var mixers = Object()
        var filters = Object()
        var pipeline = [Object]()
        func source(_ i: Int, _ gain: Double = 0, invert: Bool = false) -> Object {
            ["channel": i, "gain": gain, "inverted": invert]
        }
        func mix(_ name: String, _ inputs: Int, _ outputs: Int, _ matrix: [Int: [Object]]) {
            let rows: [Object] = matrix.keys.sorted().map { ["dest": $0, "sources": matrix[$0]!] }
            mixers[name] = ["channels": ["in": inputs, "out": outputs], "mapping": rows] as Object
            pipeline.append(["type": "Mixer", "name": name])
        }
        func apply(_ channels: [Int], _ name: String, _ type: String, _ params: Object) {
            filters[name] = ["type": type, "parameters": params] as Object
            pipeline.append(["type": "Filter", "channels": channels, "names": [name]])
        }

        // Fold first, before applying the EQ of each physical loudspeaker.
        let active = mode.buses.map { $0 - 1 }
        let mains = active.filter { $0 != 3 }
        var layout = [Int: [Object]]()
        for i in mains { layout[i] = [source(i, profile.levelDB)] }
        let foldedDB = profile.levelDB + fold
        switch mode {
        case .stereo, .recording, .stereo21,
             .rear where profile.surroundFeed:
            let first = mode == .rear ? 4 : 0
            for side in 0...1 {
                layout[first + side] = [
                    source(side, profile.levelDB), source(2, foldedDB), source(side + 4, foldedDB)
                ]
            }
        case .phantom41:
            layout[0]?.append(source(2, foldedDB))
            layout[1]?.append(source(2, foldedDB))
        default: break
        }
        if mode.usesSub { layout[3] = [source(3, profile.levelDB)] }
        mix("Monitor", 16, 6, layout)

        if mode.usesSub {
            apply([3], "LFE120", "BiquadCombo", [
                "type": "ButterworthLowpass", "order": 4, "freq": 120
            ])
        }

        if management {
            // Bus 6 is the pre-EQ sum of the main feeds. Leave bus 3 (LFE) intact.
            var split = [Int: [Object]]()
            for i in layout.keys { split[i] = [source(i)] }
            split[6] = mains.map { source($0) }
            mix("BassSend", 6, 7, split)
            apply(mains, "MainHP", "BiquadCombo", [
                "type": "LinkwitzRileyHighpass", "freq": bass.crossover, "order": 4
            ])
            apply([6], "BassLP", "BiquadCombo", [
                "type": "LinkwitzRileyLowpass", "freq": bass.crossover, "order": 4
            ])
        }

        var output = [Int: [Object]]()
        let ports = mode == .recording ? Wiring.phones : Wiring.speakers
        func port(_ bus: Int) -> Int { ports[bus] - 1 }
        for i in mains { output[port(i)] = [source(i)] }
        if mode.usesSub {
            var sub = [source(3, bass.lfeDB, invert: bass.polarityInverted)]
            if management { sub.append(source(6, bass.bassDB, invert: bass.polarityInverted)) }
            output[port(3)] = sub
        }
        mix("UMC1820", management ? 7 : 6, 20, output)

        if mode.usesSub && bass.delayMs > 0 {
            apply([port(3)], "SubDelay", "Delay", ["delay": bass.delayMs, "unit": "ms", "subsample": true])
        }
        if profile.eq && mode != .recording {
            let room = try JSONDecoder().decode([String: [[Double]]].self, from: Data(contentsOf: filtersURL))
            for i in active {
                let key = ["L","R","C","Sub","BL","BR"][i]
                guard let entries = i == 3 ? bass.filters : room[key], entries.count <= 32 else {
                    throw StudioError.message("缺少或无法识别 \(key) 的校准数据。")
                }
                for (index, band) in entries.enumerated() {
                    guard band.count == 3, (10...22000).contains(band[0]),
                          (0.1...30).contains(band[1]), (-24...0).contains(band[2]) else {
                        throw StudioError.message("\(key) 的第 \(index + 1) 个校准滤波器无效。请检查频率、Q 值和增益，只允许削峰。")
                    }
                    apply([port(i)], "\(key)_\(index + 1)", "Biquad", [
                        "type": "Peaking", "freq": band[0], "q": band[1], "gain": band[2]
                    ])
                }
            }
        }
        // This last-resort digital ceiling does not replace gain staging or SPL calibration.
        apply(active.map(port), "Safety", "Limiter", ["soft_clip": false, "clip_limit": -0.1])
        return try JSONSerialization.data(withJSONObject: [
            "devices": devices, "mixers": mixers, "filters": filters, "pipeline": pipeline
        ], options: [.prettyPrinted, .sortedKeys])
    }
}
