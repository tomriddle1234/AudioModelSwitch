import Foundation

/// Measures preference changes and panel reads, without drawing or opening any audio device.
@main struct ProfileBenchmark {
    static func main() throws {
        let model = Session(preview:true)
        let bass = try Assets.migratedBass()
        model.change { $0.bass = bass; $0.mode = .surround51 }
        model.setMatching(true)
        for sample in 0..<4 {
            var checksum = 0.0
            let start = ProcessInfo.processInfo.systemUptime
            for i in 0..<10_000 {
                model.setMaster(Double(i % 200 - 185)/10)
                for _ in 0..<32 { checksum += model.profile.levelDB }
            }
            let ms = 1000 * (ProcessInfo.processInfo.systemUptime-start)
            precondition(abs(checksum - (-8.55 + model.prefs.compensation!) * 320_000) < 0.01)
            print(sample == 0 ? "Warm-up" : "Sample \(sample)", String(format:"%.1f ms",ms))
        }
    }
}
