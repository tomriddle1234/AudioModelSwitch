import Foundation

/// This path only uses in-memory session state and the pinned engine's file backends.
enum Offline {
    static func test() throws {
        guard let spl = Assets.spl else { throw StudioError.message("缺少工作听音位实测声压记录") }
        let wet: [Double?] = [81.657,81.597,81.557,86.75,81.518,81.618]
        let dry: [Double?] = [82.508,82.397,82.556,89.59,82.432,82.37]
        for i in 0..<6 {
            precondition(spl.reading(i,eq:true) == wet[i] && spl.reading(i,eq:false) == dry[i])
        }
        let session = Session(preview:true)
        for m in Mode.allCases {
            session.select(m)
            precondition(session.locked == m.usesSub && session.profile.eq == (m != .recording))
            session.toggleEQ()
            precondition(!session.profile.eq)
            session.select(Mode.allCases[(m.index+1)%Mode.allCases.count])
            precondition(session.profile.eq == (session.profile.mode != .recording))
            session.select(m)
            precondition(!session.profile.eq)
            session.toggleEQ()
        }
        precondition(!Assets.measured.ready && Assets.measured.outputChannel == 4)
        let transferred = try Assets.migratedBass()
        precondition(transferred.ready && transferred.crossover == 75 && transferred.delayMs == 0.8)
        precondition(transferred.trimDB == -38 && transferred.filters == [[49,4.5,-6.5]])
        precondition(transferred.lfeDB == 9.6 && transferred.bassDB == 3.5)
        session.select(.recording)
        precondition(!session.profile.eq && session.profile.levelDB == -12)
        session.change { $0.phonesDB = -20 }
        session.change { $0.mode = .stereo21; $0.bass = transferred; $0.upstreamLFE = true }
        precondition(abs(session.profile.bass.lfeDB + 0.4) < 1e-8 && session.profile.bass.bassDB == 3.5)
        precondition(session.profile.levelDB == -12)
        session.change { $0.upstreamLFE = false; $0.levelDB = -9 }
        precondition(session.profile.bass.lfeDB == 9.6 && session.profile.levelDB == -9)
        session.select(.five)
        precondition(session.profile.levelDB == -9)
        session.select(.recording)
        precondition(session.profile.levelDB == -20 && !session.profile.eq)
        session.toggleEQ()
        let stored = try JSONDecoder().decode(Preferences.self,from:JSONEncoder().encode(session.prefs))
        precondition(!stored.profile.eq && stored.profile.levelDB == -20 && !stored.bypass.contains(.recording))
        session.select(.five)
        precondition(session.profile.eq)
        let legacy = Data(#"{"mode":"five","bypass":["stereo"],"headphones":{"left":[[90,2,-5]],"right":[]},"bass":{"crossover":80,"polarityInverted":false,"delayMs":0,"lfeDB":0,"bassDB":0,"filters":[],"trimDB":-28},"surroundFeed":false,"manageBass":false,"levelDB":-6}"#.utf8)
        var old = try JSONDecoder().decode(Preferences.self,from:legacy)
        precondition(!old.selectedBass.ready && old.selectedBass.outputChannel == 4)
        old.mode = .recording
        precondition(!old.profile.eq)
        old.mode = .stereo
        precondition(!old.profile.eq)
        let template = try Data(contentsOf:Assets.root.appendingPathComponent("bass.example.json"))
        precondition((try? Assets.calibration(from:template)) == nil)
        let b = Bass(crossover:75, polarityInverted:true, delayMs:1.2,
                     lfeDB:4,bassDB:-4,filters:[[57,3,-2]],trimDB:-34,outputChannel:8)
        let parsed = try Assets.calibration(from: JSONEncoder().encode(b))
        precondition(b == parsed)
        session.change { $0.bass = parsed; $0.levelDB = -9; $0.mode = .stereo21 }
        let decoded = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(session.prefs))
        precondition(!session.locked && session.profile == decoded.profile)
        let original = session.profile
        precondition(session.prefs.compensation == nil && old.matchModes != true)
        session.setMatching(true)
        precondition(session.profile == original)
        session.change { $0.bass = transferred; $0.levelDB = -12 }
        guard let records = Assets.combined, let target = records.target else { throw StudioError.message("缺少合播记录") }
        precondition(records.levelDB == -12 && records.eqOn.count == 9)
        guard let work = records.work else { throw StudioError.message("缺少工作电平复测记录") }
        precondition(work.matched.count == 6 && work.masterDB == -1.5)
        for (key,spl) in work.matched {
            precondition(abs(spl - 82) < 1)
            if let unity = work.unity[key] {
                precondition(abs(unity - records.eqOn[key]! + records.levelDB) < 1)
            }
        }
        for key in records.eqOn.keys {
            precondition(abs(records.centre.eqOn[key]! - 83.5) < 0.8)
            precondition(abs(records.centre.eqOff[key]! - 83.5) < 0.8)
            precondition(abs(records.verifiedEQ[key]! - target) < 0.6)
            precondition(abs(records.verifiedDry![key]! - target) < 0.6)
        }
        for mode in Mode.allCases where mode != .recording {
            session.select(mode)
            for _ in 0...1 {
                let p = session.profile
                let measured = records.reading(p,baseline:Assets.measured)!
                precondition(abs(measured + p.levelDB - target) < 1e-7 && p.levelDB <= 0)
                precondition(records.verified(p) != nil)
                session.toggleEQ()
            }
        }
        session.change { $0.surroundFeed = true }
        precondition(session.prefs.compensation != nil && session.profile.levelDB <= 0)
        session.change { $0.mode = .surround51; $0.manageBass = true }
        precondition(session.prefs.compensation != nil)
        session.change { $0.manageBass = false; $0.upstreamLFE = true }
        precondition(session.prefs.compensation != nil)
        session.select(.recording)
        session.setMaster(-30)
        precondition(session.profile.levelDB == -30 && session.prefs.compensation == nil)
        session.select(.five)
        precondition(session.prefs.master == 0 && session.profile.levelDB < 0)
        session.setMaster(3)
        precondition(abs(session.profile.levelDB - 3 - session.prefs.compensation!) < 1e-7)
        session.select(.recording)
        session.setMaster(7)
        precondition(session.profile.levelDB == 0)
        session.select(.five)
        precondition(session.prefs.master == 3)
        session.setMatching(false)
        precondition(session.profile.levelDB == -12)
        session.setMaster(3)
        precondition(session.profile.levelDB == 3)
        session.setMatching(true)
        precondition(session.prefs.master == 0)
        session.setMatching(false)
        precondition(session.prefs.master == 3)
        session.setMaster(20)
        precondition(session.profile.levelDB == 12)
        precondition(MonitorScale.position(-80,phones:false) == 0)
        precondition(MonitorScale.position(0,phones:false) == 0.5)
        precondition(MonitorScale.position(12,phones:false) == 1)
        for i in -800..<120 {
            let x = Double(i)/10
            precondition(MonitorScale.position(x,phones:false) < MonitorScale.position(x+0.1,phones:false))
        }
        session.setMaster(-90)
        precondition(session.profile.levelDB == -80)
        session.setMaster(-11.23)
        precondition(session.profile.levelDB == -11.2)
        session.toggleEQ()
        try Engine.offlineCheck(session.profile)
        session.setMaster(12)
        precondition(session.profile == session.prefs.profile)
        try Engine.offlineCheck(session.profile)
        print("Passed EQ memory, sub interlock, profile import, matched SPL and 5-channel live fader amplitude, ramp and process tests.")
    }
}
