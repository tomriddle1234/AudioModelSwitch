import Foundation

/// This path only uses in-memory session state and the pinned engine's file backends.
enum Offline {
    static func test() throws {
        let session = Session(preview:true)
        for m in Mode.allCases {
            session.select(m)
            precondition(session.locked == m.usesSub && session.profile.eq)
            session.toggleEQ()
            precondition(!session.profile.eq)
            session.select(Mode.allCases[(m.index+1)%6])
            precondition(session.profile.eq)
            session.select(m)
            precondition(!session.profile.eq)
            session.toggleEQ()
        }
        let template = try Data(contentsOf:Assets.root.appendingPathComponent("bass.example.json"))
        precondition((try? Assets.calibration(from:template)) == nil)
        let b = Bass(crossover:75, polarityInverted:true, delayMs:1.2,
                     lfeDB:4,bassDB:-4,filters:[[57,3,-2]],trimDB:-34)
        let parsed = try Assets.calibration(from: JSONEncoder().encode(b))
        precondition(b == parsed)
        session.change { $0.bass = parsed; $0.levelDB = -9; $0.mode = .stereo21 }
        let decoded = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(session.prefs))
        precondition(!session.locked && session.profile == decoded.profile)
        try Engine.offlineCheck(session.profile)
        print("Packaged app passed EQ memory, sub interlock, profile import and engine lifecycle tests.")
    }
}
