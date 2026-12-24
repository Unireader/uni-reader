import Foundation
import Network
import UniCore

/// 和 Mac 的连接（`PROTOCOL.md §1 / §4.1 / §6`）：WebSocket 管可靠消息，落笔、擦除、滚动走 UDP（丢了按 Mac 的 `nack` 重发）。
/// 断了自己重连（1.5 秒起翻倍，封顶 10 秒）；5 秒收不到 `pong` 就当断了——锁屏、换网、Mac 睡眠后系统不一定报断线。
/// 编解码用 Mac 那份 `WireCodec`，上层收发的都是它的字典。
@MainActor
final class PadLink {
    enum State: Equatable { case connecting, connected, lost, rejected }

    let target: PadPairing.Target
    private(set) var state: State = .connecting { didSet { if state != oldValue { onState(state) } } }
    var onState: (State) -> Void = { _ in }
    var onMessage: ([String: Any]) -> Void = { _ in }
    /// 一来一回多少毫秒。
    private(set) var rtt: Double = 0

    private var ws: NWConnection?
    private var udp: NWConnection?
    private var session: UInt32 = 0
    /// 已发出的最后一个可靠序号；和下发的 `ackRel` 比，就知道那份快照含不含我刚写的（`PROTOCOL.md §4.2`）。
    private(set) var sentRel: UInt32 = 0
    private var sentUnrel: UInt32 = 0
    /// 发过的可靠数据报，留最近 512 个等 Mac 要重发。
    private var ring: [UInt32: Data] = [:]
    private static let ringCap: UInt32 = 512
    private var retry: DispatchWorkItem?
    private var retryDelay = 1.5
    private var beat: Timer?
    private var lastPong = Date()
    private var closed = false
    /// 解码不占主线程（整篇笔迹一帧能有几百 KB）；收到的按次序回主线程。
    private let queue = DispatchQueue(label: "tech.xvanturing.unireader.padlink")

    init(target: PadPairing.Target) { self.target = target }

    // MARK: 连接

    func connect() {
        guard !closed, ws == nil, let url = URL(string: "ws://\(target.host):\(target.port + 1)/") else { return }
        retry?.cancel()
        retry = nil
        state = .connecting
        let o = NWProtocolWebSocket.Options()
        o.autoReplyPing = true
        o.maximumMessageSize = 64 << 20
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 6
        let p = NWParameters(tls: nil, tcp: tcp)
        p.defaultProtocolStack.applicationProtocols.insert(o, at: 0)
        let c = NWConnection(to: .url(url), using: p)
        ws = c
        c.stateUpdateHandler = { [weak self, weak c] s in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, let c, self.ws === c else { return }
                    switch s {
                    case .ready: self.send(["type": "auth", "token": self.target.token])
                    // 等网络 / 本地网络授权：不算失败，但也别无限等，超时后重连
                    case .failed, .cancelled: self.dropped()
                    case .waiting: self.dropped()
                    default: break
                    }
                }
            }
        }
        receive(c)
        c.start(queue: queue)
    }

    private nonisolated func receive(_ c: NWConnection) {
        c.receiveMessage { [weak self] data, context, _, error in
            guard let self else { return }
            let meta = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
            if error != nil || meta?.opcode == .close {
                DispatchQueue.main.async { MainActor.assumeIsolated { if self.ws === c { self.dropped() } } }
                return
            }
            if let data, !data.isEmpty, let m = WireCodec.decode(data) {
                nonisolated(unsafe) let m = m
                DispatchQueue.main.async { MainActor.assumeIsolated { if self.ws === c { self.route(m) } } }
            }
            self.receive(c)
        }
    }

    private func route(_ m: [String: Any]) {
        switch m["type"] as? String {
        case "authOK":
            retryDelay = 1.5
            startUDP(session: (m["session"] as? NSNumber)?.uint32Value ?? 0, port: (m["udpPort"] as? NSNumber)?.uint16Value ?? 0)
            startBeat()
            state = .connected
        case "authFail":
            state = .rejected
            stop()
        case "pong":
            lastPong = Date()
            rtt = max(0, lastPong.timeIntervalSince1970 * 1000 - ((m["t"] as? NSNumber)?.doubleValue ?? 0))
            send(["type": "latency", "ms": rtt])   // Mac 的面板上显示
        case "nack":
            for n in m["seqs"] as? [NSNumber] ?? [] { if let d = ring[n.uint32Value] { udp?.send(content: d, completion: .idempotent) } }
        default:
            onMessage(m)
        }
    }

    private func dropped() {
        guard !closed, state != .rejected else { return }
        stop()
        state = .lost
        let w = DispatchWorkItem { [weak self] in self?.connect() }
        retry = w
        DispatchQueue.main.asyncAfter(deadline: .now() + retryDelay, execute: w)
        retryDelay = min(retryDelay * 2, 10)
    }

    /// 回到前台 / 用户点了重试：不等，马上连。
    func connectNow() {
        guard state != .connected || Date().timeIntervalSince(lastPong) > 5 else { return }
        if state == .rejected { state = .connecting }
        stop()
        retryDelay = 1.5
        connect()
    }

    /// 退到后台：放掉连接（系统迟早会掐断），回来时 `connectNow`。
    func suspend() {
        stop()
        if state != .rejected { state = .lost }
    }

    private func stop() {
        retry?.cancel()
        retry = nil
        beat?.invalidate()
        beat = nil
        if let udp {
            udp.send(content: header(4), completion: .idempotent)   // BYE
            udp.cancel()
        }
        udp = nil
        ring = [:]
        let c = ws
        ws = nil
        c?.cancel()
    }

    func close() {
        closed = true
        stop()
    }

    private func startBeat() {
        lastPong = Date()
        beat?.invalidate()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if Date().timeIntervalSince(self.lastPong) > 5 { self.dropped(); return }
                self.send(["type": "ping", "t": Date().timeIntervalSince1970 * 1000])
            }
        }
        RunLoop.main.add(t, forMode: .common)
        beat = t
    }

    // MARK: 发

    /// 控制消息：换工具、撤销、翻到哪一页……
    func send(_ m: [String: Any]) {
        guard let ws, let d = WireCodec.encode(m) else { return }
        ws.send(content: d, contentContext: .init(identifier: "m", metadata: [NWProtocolWebSocket.Metadata(opcode: .binary)]), completion: .idempotent)
    }

    /// 落笔 / 擦除：有序、不丢。返回这一帧的序号（0 = 走了 WebSocket，没有序号）。
    @discardableResult
    func reliable(_ m: [String: Any]) -> UInt32 {
        guard let udp, let body = WireCodec.encode(m) else { send(m); return 0 }
        sentRel += 1
        let d = header(2, seq: sentRel) + body
        ring[sentRel] = d
        if sentRel > Self.ringCap { ring[sentRel - Self.ringCap] = nil }
        udp.send(content: d, completion: .idempotent)
        return sentRel
    }

    /// 滚动位置：只有最新的有用，丢了不补。
    func realtime(_ m: [String: Any]) {
        guard let udp, let body = WireCodec.encode(m) else { send(m); return }
        sentUnrel += 1
        udp.send(content: header(1, seq: sentUnrel) + body, completion: .idempotent)
    }

    private func startUDP(session s: UInt32, port: UInt16) {
        session = s
        sentRel = 0
        sentUnrel = 0
        ring = [:]
        guard s != 0, let port = NWEndpoint.Port(rawValue: port), port.rawValue != 0 else { return }
        let c = NWConnection(host: NWEndpoint.Host(target.host), port: port, using: .udp)
        c.start(queue: queue)
        udp = c
        c.send(content: header(3), completion: .idempotent)   // HELLO
    }

    /// 传输头（`PROTOCOL.md §6`）：版本、类型、会话号，数据包再带序号，全小端。
    private func header(_ type: UInt8, seq: UInt32? = nil) -> Data {
        var d = Data([1, type])
        for v in [session] + (seq.map { [$0] } ?? []) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        return d
    }
}
