import AppKit
import XCTest
@testable import UniReader

/// 平板服务的端口被别的程序占着（2026-12-25 用户遇到：8771 被另一个本地服务占了，面板照样显示「运行中」、手机一直连不上）：
/// 不算运行中、说清是哪个端口；空出来后自己开起来；等着的时候点「停止」就不再试。
@MainActor
final class LANServerPortTests: XCTestCase {
    private var server: LANServer!
    private var blocker: Int32 = -1

    override func setUp() async throws { server = LANServer(httpPort: 18780, wsPort: 18781, udpPort: 18782) }

    override func tearDown() async throws {
        server.stop()
        release()
    }

    /// 像那个本地服务一样，只占回环地址上的这一个端口。
    private func occupy(_ port: UInt16) {
        blocker = socket(AF_INET, SOCK_STREAM, 0)
        var one: Int32 = 1
        setsockopt(blocker, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = port.bigEndian
        a.sin_addr.s_addr = inet_addr("127.0.0.1")
        let ok = withUnsafePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(blocker, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        } == 0 && listen(blocker, 1) == 0
        XCTAssertTrue(ok, "占住 127.0.0.1:\(port)")
    }

    private func release() {
        if blocker >= 0 { close(blocker) }
        blocker = -1
    }

    private func wait(_ seconds: Double, _ cond: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if cond() { return true }; try? await Task.sleep(nanoseconds: 30_000_000) }
        return cond()
    }

    private func healthy() async -> Bool {
        var r = URLRequest(url: URL(string: "http://127.0.0.1:18780/health")!)
        r.timeoutInterval = 1
        return ((try? await URLSession.shared.data(for: r))?.1 as? HTTPURLResponse)?.statusCode == 200
    }

    func testFreePortsStartAndStop() async {
        server.start()
        let up = await wait(3) { server.isRunning }
        XCTAssertTrue(up, "三个端口都空着：开起来")
        XCTAssertNil(server.lastError)
        let ok = await healthy()
        XCTAssertTrue(ok, "HTTP 有应答")
        server.stop()
        XCTAssertFalse(server.isRunning)
        server.start()   // 停了马上再开（「重置配对码」就是这样）
        let again = await wait(6) { server.isRunning }
        XCTAssertTrue(again, "停了马上再开也开得起来")
    }

    func testBusyPortIsReportedThenRecovers() async {
        occupy(18781)
        server.start()
        let told = await wait(3) { server.lastError != nil }
        XCTAssertTrue(told && server.lastError?.contains("18781") == true, "说清是哪个端口：\(server.lastError ?? "无")")
        XCTAssertFalse(server.isRunning, "占不到端口不算运行中")
        XCTAssertTrue(server.isOn, "还等着重试")
        let halfUp = await healthy()
        XCTAssertFalse(halfUp, "别的端口也放掉：平板看不到一台连不上的 Mac")

        let panel = ServerPanelController(server: server)
        panel.view.layoutSubtreeIfNeeded()
        let label = panel.view.firstLabel { $0.stringValue == server.lastError }
        XCTAssertNotNil(label, "面板上写着原因")
        if let label {
            let need = label.sizeThatFits(NSSize(width: label.frame.width, height: 1000)).height
            XCTAssertGreaterThan(need, 20, "这句话一行放不下，要折行")
            XCTAssertGreaterThanOrEqual(label.frame.height + 0.5, need, "折行后整句都看得到")
        }

        release()
        let back = await wait(12) { server.isRunning }
        XCTAssertTrue(back, "端口空出来后自己开起来")
        XCTAssertNil(server.lastError)
    }

    func testStopCancelsRetry() async {
        occupy(18781)
        server.start()
        _ = await wait(3) { server.lastError != nil }
        server.stop()
        XCTAssertNil(server.lastError)
        release()
        let revived = await wait(2.5) { server.isRunning || server.isOn }
        XCTAssertFalse(revived, "点了停止就不再试")
    }
}

private extension NSView {
    func firstLabel(_ match: (NSTextField) -> Bool) -> NSTextField? {
        if let t = self as? NSTextField, match(t) { return t }
        for v in subviews { if let hit = v.firstLabel(match) { return hit } }
        return nil
    }
}
