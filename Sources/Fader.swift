import Foundation

/// The engine's serial worker owns one connection for the lifetime of its DSP.
/// Never block SwiftUI or a CoreAudio callback on a control message.
final class Fader {
    private let socket: URLSessionWebSocketTask
    private let session: URLSession
    private var target: Double

    init(port: Int, config: URL, initial: Double) throws {
        let options = URLSessionConfiguration.ephemeral
        options.connectionProxyDictionary = [:]
        session = URLSession(configuration: options)
        socket = session.webSocketTask(with: URL(string:"ws://127.0.0.1:\(port)/")!)
        target = initial
        socket.resume()
        do {
            guard let path = try command("GetConfigFilePath") as? String,
                  path == config.path else { throw StudioError.message("DSP 控制端口与本次监听不匹配") }
            try verify()
        } catch { close(); throw error }
    }
    func close() {
        socket.cancel(with:.goingAway,reason:nil)
        session.invalidateAndCancel()
    }
    func verify() throws {
        guard let actual = try command("GetVolume") as? Double, abs(actual - target) < 0.005 else {
            throw StudioError.message("DSP 监听电平与面板不符")
        }
    }
    func set(_ value: Double) throws {
        guard (-120...MonitorScale.boost).contains(value) else { throw StudioError.message("监听电平越界") }
        if value == target { return }
        _ = try command("SetVolume",value)
        target = value
        try verify()
    }
    private final class Reply {
        let done = DispatchSemaphore(value:0)
        var data: Data?
    }
    private func command(_ name: String, _ value: Double? = nil) throws -> Any? {
        let request = value.map { "{\"\(name)\":\($0)}" } ?? "\"\(name)\""
        let reply = Reply()
        socket.send(.string(request)) { [socket] error in
            guard error == nil else { reply.done.signal(); return }
            socket.receive { result in
                switch result {
                case .success(.string(let text)): reply.data = Data(text.utf8)
                case .success(.data(let data)): reply.data = data
                default: break
                }
                reply.done.signal()
            }
        }
        guard reply.done.wait(timeout:.now()+1) == .success, let data = reply.data,
              let root = try JSONSerialization.jsonObject(with:data) as? [String:Any],
              let response = root[name] as? [String:Any], response["result"] as? String == "Ok"
        else { throw StudioError.message("DSP 未确认监听电平指令 \(name)") }
        return response["value"]
    }
}
