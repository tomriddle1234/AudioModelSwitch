import Foundation

enum StudioError: LocalizedError {
    case message(String)
    var errorDescription: String? { switch self { case .message(let text): return text } }
}

struct DeviceStatus {
    let interfaceOK: Bool
    let loopbackOK: Bool
    let defaultName: String
    let subMuted: Bool
    let detail: String
}

enum Mode: String, CaseIterable, Codable, Identifiable {
    case stereo, five, surround51, phantom41, stereo21, rear
    var id: String { rawValue }
    var usesSub: Bool { self == .surround51 || self == .phantom41 || self == .stereo21 }
    var index: Int { Self.allCases.firstIndex(of: self)! }
    var tag: String { ["2.0","5.0","5.1","4.1","2.1","Ls Rs"][index] }
    var title: String { ["日常立体声","五声道","六声道监听","虚拟中置","立体声分频","仅环绕"][index] }
    var outputs: [Int] { [[1,2],[1,2,3,5,6],[1,2,3,4,5,6],[1,2,4,5,6],[1,2,4],[5,6]][index] }
}
struct Bass: Codable, Equatable {
    var crossover: Double = 80
    var polarityInverted = false
    var delayMs: Double = 0
    var lfeDB: Double = 0
    var bassDB: Double = 0
    var filters: [[Double]] = []
    var trimDB: Double? = nil
}
struct Profile: Codable, Equatable {
    var mode: Mode = .five
    var eq = true
    var bass = Bass()
    var surroundFeed = false
    var levelDB: Double = 0
    var manageBass = false
}
