// UDP 端到端集成测试的 Mac 侧 harness：起真 LANServer（WS+UDP+NACK 全链路），
// 把应用到的 RT 帧逐行打到 stdout（`EV ...`），供 spike/udp-client-test.js 断言帧序。
// 不要直接跑——由 udp-client-test.js 编译并拉起。
import Foundation

/// stdout 被管道时是块缓冲，必须裸写保证 node 端实时读到。
func emit(_ s: String) {
    FileHandle.standardOutput.write(Data((s + "\n").utf8))
}

@main
struct UDPHarness {
    static func main() {
        // 用测试端口：8770~8772 是正式 App 的，用户开着 UniReader 时会连到它（2026-12-06 实际发生过，清理方案第 52 项修）
        let server = LANServer(httpPort: 18770, wsPort: 18771, udpPort: 18772)
        server.onScroll = { page, frac, _ in
            emit("EV scroll page=\(page) frac=\(String(format: "%.3f", frac))")
        }
        server.onMessage = { obj in
            let type = obj["type"] as? String ?? "?"
            var line = "EV \(type)"
            if let ph = obj["phase"] as? String { line += " \(ph)" }
            if let page = obj["page"] as? NSNumber { line += " page=\(page.intValue)" }
            if let pts = obj["pts"] as? [Any] { line += " pts=\(pts.count)" }
            emit(line)
        }
        server.start()
        // 三个端口都就绪才算起来（异步报到主线程）
        let end = Date().addingTimeInterval(3)
        while !server.isRunning, server.lastError == nil, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        guard server.isRunning else {   // 端口被占等：别让 node 端接着发包（发出去就可能落到别的程序上）
            emit("FAILED LANServer 没起来（端口 18770~18772 被占？）\(server.lastError ?? "")")
            exit(1)
        }
        emit("READY ws=\(server.wsPort) udp=\(server.udpPort) token=\(server.token)")
        RunLoop.main.run()
    }
}
