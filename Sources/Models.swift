import Foundation

enum StudioError: LocalizedError {
    case message(String)
    var errorDescription: String? { switch self { case .message(let text): return text } }
}

struct DeviceStatus: Equatable {
    let interfaceOK: Bool
    let loopbackOK: Bool
    let defaultName: String
    let subMuted: Bool
    let detail: String
}

enum Mode: String, CaseIterable, Codable, Identifiable {
    case stereo, recording, five, surround51, phantom41, stereo21, rear
    var id: String { rawValue }
    var usesSub: Bool { self == .surround51 || self == .phantom41 || self == .stereo21 }
    var index: Int { Self.allCases.firstIndex(of: self)! }
    var tag: String { ["2.0","REC","5.0","5.1","4.1","2.1","Ls Rs"][index] }
    var title: String { ["日常立体声","录音模式","五声道","六声道监听","虚拟中置","立体声分频","仅环绕"][index] }
    // One-based BlackHole buses in standard 5.1 order.
    var buses: [Int] { [[1,2],[1,2],[1,2,3,5,6],[1,2,3,4,5,6],[1,2,4,5,6],[1,2,4],[5,6]][index] }
}
/// Fixed REW readings for each loudspeaker. These are independent of monitor gain.
struct ListeningPositionSPL: Decodable {
    let date: String
    let eqOn: [String:Double]
    let eqOff: [String:Double]

    func reading(_ bus: Int, eq: Bool) -> Double? {
        let keys = ["L","R","C","Sub","BL","BR"]
        guard keys.indices.contains(bus) else { return nil }
        return (eq ? eqOn : eqOff)[keys[bus]]
    }
}

/// REW readings for simultaneous playback at a fixed master setting.
/// Only configurations actually measured are eligible for matching.
struct CombinedSPL: Decodable {
    let date: String
    let levelDB: Double
    let eqOn: [String:Double]
    let eqOff: [String:Double]
    let verifiedEQ: [String:Double]
    let verifiedDry: [String:Double]?
    struct Work: Decodable {
        let masterDB: Double
        let matched: [String:Double]
        let unity: [String:Double]
    }
    let work: Work?
    struct Centre: Decodable {
        let eqOn: [String:Double]
        let eqOff: [String:Double]
    }
    let centre: Centre
    func centreReading(_ p: Profile) -> Double? {
        (p.eq ? centre.eqOn : centre.eqOff)[key(p)]
    }
    func key(_ p: Profile) -> String {
        let alternate = (p.mode == .rear && p.surroundFeed) ||
            ((p.mode == .surround51 || p.mode == .phantom41) && p.manageBass)
        return p.mode.rawValue + (alternate ? "Alt" : "")
    }
    func verified(_ p: Profile) -> Double? {
        (p.eq ? verifiedEQ : verifiedDry)?[key(p)]
    }
    var target: Double? {
        guard let wet = eqOn.values.min(), let dry = eqOff.values.min() else { return nil }
        return min(wet,dry)
    }

    func reading(_ p: Profile, baseline: Bass) -> Double? {
        if p.mode == .recording { return nil }
        if p.mode.usesSub {
            var b = p.bass
            // Legacy 3/4 measurements can be carried to 7/8 only for the same preset.
            b.outputChannel = baseline.outputChannel
            if b != baseline { return nil }
        }
        return (p.eq ? eqOn : eqOff)[key(p)]
    }
    func offset(_ p: Profile, baseline: Bass) -> Double? {
        guard let reference = target, let value = reading(p,baseline:baseline),
              (-12...0).contains(reference-value) else { return nil }
        return reference-value
    }
}

enum Wiring {
    static let speakers = [1, 2, 7, 8, 5, 6]
    static let sub = speakers[3]
    static let phones = [3, 4]
}
struct Bass: Codable, Equatable {
    var crossover: Double = 80
    var polarityInverted = false
    var delayMs: Double = 0
    var lfeDB: Double = 0
    var bassDB: Double = 0
    var filters: [[Double]] = []
    var trimDB: Double? = nil
    var outputChannel: Int? = nil
    var ready: Bool { outputChannel == Wiring.sub && trimDB != nil }
}
enum MonitorScale {
    static let boost = 12.0
    static func position(_ db: Double, phones: Bool) -> Double {
        let value = max(-80, min(phones ? 0 : boost, db))
        if phones { return (value+80)/80 }
        // Allocate half of the travel to boost and compress the quiet tail.
        if value >= 0 { return 0.5 + value/(2*boost) }
        return value < -12 ? (value+80)/272 : 0.5 + value/48
    }
}

struct Profile: Codable, Equatable {
    var validGain: Bool { (-120...(mode == .recording ? 0 : MonitorScale.boost)).contains(levelDB) }
    var mode: Mode = .five
    var eq = true
    var bass = Bass()
    var surroundFeed = false
    var levelDB: Double = 0
    var manageBass = false
}
