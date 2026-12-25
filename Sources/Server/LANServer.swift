import Foundation
import Network
import UniCore

/// 一个已连接的平板客户端（供面板显示/踢除）。`id` 稳定于连接生命周期。
struct ClientInfo: Identifiable, Equatable {
    let id: UUID
    let address: String
}

/// 局域网手写服务：
/// - HTTP 监听（httpPort）按页号出页图 PNG 与几样只读数据（网页采集页 2026-10-30 已删，`GET /` 只回停用说明）。
/// - WebSocket 监听（wsPort，走系统 `NWProtocolWebSocket` 自动分帧）传实时消息。
/// - 平板连上后首条消息须为 `{"type":"auth","token":...}`，token 不符即断开。
/// 页面状态（当前页 PNG / 页码 / 版本）统一在 `queue` 上读写。
final class LANServer: ObservableObject {
    /// 「启动时开平板服务」（设置页绑同一个键）。
    static let autoStartKey = "autoStartServer"
    /// 三个端口都就绪了、平板连得上。
    @Published private(set) var isRunning = false
    /// 用户要它开着（点了「启动」/ 启动时自动开）。端口占不到时是 true 而 `isRunning` 是 false：正等着重试。
    @Published private(set) var isOn = false
    /// 开不起来的原因（哪个端口、为什么），面板上照写；开起来了 = nil。
    @Published private(set) var lastError: String?
    @Published private(set) var clientCount = 0
    /// 有平板连着。**所有 `broadcast*` / `push*` 的守卫用它而不是 `isRunning`**（2026-09-10 定）：
    /// 「开机自启服务」开着时服务常年在跑，没有一个客户端也照样为每次切标签/翻页把整篇笔迹
    /// 装箱成 `[NSNumber]`、把整本目录/书库拼成字典再扔进空的连接列表——切标签那 150ms 里的
    /// 「平板同步」就是它。新客户端接入时 `AppModel` 的 `clientCount` sink 会补发全量，跳过不丢状态。
    var hasClients: Bool { recorder != nil || (isRunning && clientCount > 0) }
    /// 自测用：录下发给平板的每一帧（在调 `broadcast` 的线程上当场调；录的时候当作有平板连着）。nil = 不录。
    /// 平板镜像对不对没法只看 Mac 这边，自测 `padMirror` 拿它拼出「平板手上那份」逐步核对（清理方案 66.8）。
    var recorder: (([String: Any]) -> Void)?
    /// 已连接的平板列表（地址 + 稳定 id），供面板显示与「踢除」。
    @Published private(set) var clientList: [ClientInfo] = []
    @Published private(set) var lastInbound = ""
    @Published private(set) var latencyMS: Int?
    /// 入站消息速率（条/秒，不含 ping/latency 心跳），用于延迟 stats。
    @Published private(set) var inboundRate = 0
    /// 平板请求翻页时置为目标页码，供 AppModel 观察并同步页码。
    @Published var requestedPageIndex: Int?
    /// 平板请求切换文档时置为目标会话 id（空串 = 跟随 Mac 激活窗口）。
    @Published var requestedDocID: String?
    /// 平板请求打开工作区里某个文档时置为**库文档 id**（≠ requestedDocID 的窗口会话 id，见 PROTOCOL.md §4.1）。
    @Published var requestedOpenDocID: String?
    /// 平板请求跳转到（页, 页内比例）——目录跳转带 frac，与只跳页的 `requestedPageIndex` 分开走，
    /// 因为后者只有页号、落点一律页顶。`@Published` 不做值去重，连点同一条目录项照样每次触发。
    @Published var requestedGoto: GotoTarget?

    struct GotoTarget { let page: Int; let frac: Double }

    /// 配对 token 的**主线程镜像**：只给面板用（二维码 / 地址栏 / 复制）。
    /// 鉴权那份是 [authToken]——两份同值，分开是因为读它们的线程不同（见 [resetToken]）。
    @Published private(set) var token: String

    /// 鉴权用的那份，**只在服务 queue 上读写**（WS `auth` 比对）。
    private var authToken: String

    /// 默认端口（平板按这几个连）。测试另给一组（`spike/udp-client-test.js` 用 18770~18772），免得连到用户正开着的 App。
    static let defaultPorts: (http: UInt16, ws: UInt16, udp: UInt16) = {
#if DEBUG
        // 自测给 iOS 输入板当服务端（`ios/pad-e2e.sh`）：另用一组端口，不和用户开着的那个撞
        if let p = selfTestPort { return (p, p + 1, p + 2) }
#endif
        return (PadPairing.defaultPort, PadPairing.defaultPort + 1, PadPairing.defaultPort + 2)
    }()
#if DEBUG
    static let selfTestPort = ProcessInfo.processInfo.environment["UNIREADER_SELFTEST_PADPORT"].flatMap(UInt16.init)
#endif
    let httpPort: UInt16
    let wsPort: UInt16
    /// UDP 监听端口（仅原生客户端 RT 上行；浏览器永远 WS）。随 authOK 下发。
    let udpPort: UInt16

    /// 收到平板已鉴权消息（如手写笔画）的回调，在主线程调用。
    var onMessage: (([String: Any]) -> Void)?
    /// 按页号渲染页图（方案 B：平板按需取任意页图）。在服务 queue 上调用，须自带缓存/线程安全。
    var pageProvider: (@Sendable (PageImageRequest) -> Data?)?
    /// 参考窗要的文档元信息 JSON（库文档 id → 页尺寸表/页数/进度）。同样在服务 queue 上调用。
    var docMetaProvider: (@Sendable (String) -> Data?)?
    /// 画板笔记上的图（`/image?h=<sha>`，`PROTOCOL.md §4.8`）：sha → 图片文件。同样在服务 queue 上调用，
    /// 只认 App 这边登记过的 sha（不拿请求里的字符串拼路径）。
    var imageProvider: (@Sendable (String) -> URL?)?
    /// 习题的原题图（`/exercise.png?id=<题 id>&w=<像素宽>`，`PROTOCOL.md §4.9`）：JPEG 字节。服务 queue 上调用，
    /// 只认 App 这边登记过的题（平板开着那组里的）。
    var exerciseImageProvider: (@Sendable (String, Int) -> Data?)?

    /// 一次页图请求（`/page.png` 的 query 解析结果）。
    struct PageImageRequest {
        /// 取哪份文档的页图。**空串 = 平板当前跟随的那篇**（旧行为，客户端不带 `d=` 时的字节完全不变）；
        /// 非空 = 库文档 id，参考窗在看别的书（`REF-WINDOW-PLAN.md` §4）。
        let docId: String
        let index: Int
        /// 目标像素宽度，**已归到 [pageWidthSteps] 的档位**（客户端也归一次，两边同一张阶梯）
        let width: Int
        let format: PageRenderer.Format
    }

    /// 页图宽度档位。
    ///
    /// ⚠️ **安卓端 `shared/PageWidths.kt` 有一份同样的阶梯**，改这里必须同步改那边——不一致的
    /// 表现是「客户端按 2160 存、服务端按 2880 渲」，两边缓存永远不命中。这不是线格式，
    /// 不涉及 `PROTOCOL.md` 的字节向量。服务端要再归一次：旧客户端/手敲 URL 不归档的话，
    /// 每个像素宽度都会在 `PadRenderService.pageCache` 里占一份，缓存直接被打散。
    static let pageWidthSteps = PageWidthPolicy.ladder   // 参考窗、草稿纸页底图同一张阶梯（`PageWidthPolicy`）

    static func snapPageWidth(_ w: Int) -> Int {
        pageWidthSteps.first { $0 >= max(1, w) } ?? pageWidthSteps[pageWidthSteps.count - 1]
    }

    /// `/page.png` 的查询串 → 出图请求。`i=` 页号、`w=` 目标像素宽**必带**（安卓 `PageFetcher.kt` 一直带），缺了 → nil（回 400）。
    /// - `w=` 归到 [pageWidthSteps] 的档位；
    /// - `d=` 库文档 id：参考窗要的是**别的**文档的页图（不带 = 当前跟随的那篇）；
    /// - `f=png` 要无损原样，`q=NN` 调 JPEG 质量（1~100，只为对比 / 调参留的）；**默认 JPEG**——不是为省流量（省不了），
    ///   是因为高分辨率下 PNG 编码要 130~260ms 且占的是本条串行队列，见 `PageRenderer.Format`。
    static func pageRequest(_ query: [String: String]) -> PageImageRequest? {
        guard let index = query["i"].flatMap(Int.init), let w = query["w"].flatMap(Int.init) else { return nil }
        let quality = query["q"].flatMap(Double.init).map { min(max($0, 1), 100) / 100 }
        let format: PageRenderer.Format =
            query["f"] == "png" ? .png : .jpeg(quality: quality ?? PageRenderer.defaultJPEGQuality)
        return PageImageRequest(docId: query["d"] ?? "", index: index, width: snapPageWidth(w), format: format)
    }
    /// 平板上报滚动锚点（页 + 页内归一化比例 + 发送端单调时钟 ms），在主线程调用。
    var onScroll: ((Int, Double, Double) -> Void)?

    private let queue = DispatchQueue(label: "tech.xvanturing.unireader.lan")
    /// 上一次 `/page.png` 处理完的时刻（只在 [queue] 上碰）。用于日志里那个「距上次页图请求结束」。
    private var lastPagePNGEnd: CFAbsoluteTime = 0
    private var httpListener: NWListener?
    private var wsListener: NWListener?
    // 开端口与重试（主线程，做法同 `MCPServer`）：`NWListener` 的失败是异步报的，构造时不抛错；失败了也不会自己恢复
    /// 每开 / 关一轮 +1，旧监听器迟到的回调据此丢掉。
    private var listenGen = 0
    private var readyPorts: Set<UInt16> = []
    private var retryDelay: TimeInterval = 1
    private var retryWork: DispatchWorkItem?
    private var clients: [NWConnection] = []
    private var infoByConn: [ObjectIdentifier: ClientInfo] = [:]   // conn → 客户端信息（列表/踢除用）
    private var inboundCount = 0            // 主线程累加
    private var statsTimer: Timer?

    // UDP（queue 上读写；契约见 PROTOCOL.md §6）
    private var udp: UDPTransport?
    private var sessionByConn: [ObjectIdentifier: UInt32] = [:]  // WS conn → UDP 会话号
    private var connBySession: [UInt32: NWConnection] = [:]      // UDP 会话号 → WS conn（NACK 回路）
    private var pendingNacks: [UInt32: Set<UInt32>] = [:]        // session → 待 NACK 的 REL seq（节流汇总）
    private var maintenanceTimer: DispatchSourceTimer?           // ~30ms：flushStale + NACK 冲刷

    // 页面状态（queue 上读写）
    private var currentPageIndex = 0
    private var pageCount = 0
    private var pageW: Double = 0
    private var pageH: Double = 0
    private var version = 0

    /// 平板打开的地址。[host] = 用本机哪个 IP（面板上选的，见 `NetWatch`）；不给就用系统优先的那张网卡上的。
    /// 服务在所有网卡上监听，换哪个地址都连得上，这里只决定二维码里写哪一个。
    func pageURL(host: String? = nil) -> String {
        "http://\(host ?? NetWatch.shared.host()):\(httpPort)/?token=\(token)"
    }

    init(httpPort: UInt16 = LANServer.defaultPorts.http, wsPort: UInt16 = LANServer.defaultPorts.ws,
         udpPort: UInt16 = LANServer.defaultPorts.udp) {
        self.httpPort = httpPort
        self.wsPort = wsPort
        self.udpPort = udpPort
        let t = Pairing.persistentToken()
        token = t
        authToken = t
    }

    // MARK: - 生命周期

    func start() {
        guard !isOn else { return }
        isOn = true
        retryDelay = 1
        open()
    }

    func stop() {
        isOn = false
        lastError = nil
        close()
    }

    /// 开三个端口。HTTP 挂着局域网广播（`advertise`），等另外两个都就绪了才开：平板看得到的就是连得上的。
    private func open() {
        listenGen += 1
        do {
            try startWS()
            try startUDP()
        } catch let e as PortError {
            portFailed(e.port, e.error)
        } catch {
            portFailed(wsPort, error)
        }
    }

    private struct PortError: Error { let port: UInt16, error: Error }

    private func makeListener(_ params: NWParameters, port: UInt16) throws -> NWListener {
        do { return try NWListener(using: params, on: NWEndpoint.Port(rawValue: port)!) } catch { throw PortError(port: port, error: error) }
    }

    /// 监听器的状态（在 `queue` 上报）→ 主线程记账。
    private func watch(_ port: UInt16) -> (NWListener.State) -> Void {
        let gen = listenGen
        return { [weak self] state in
            DispatchQueue.main.async {
                guard let self, gen == self.listenGen else { return }
                switch state {
                case .ready: self.portReady(port)
                case .failed(let e): self.portFailed(port, e)
                default: break
                }
            }
        }
    }

    private func portReady(_ port: UInt16) {
        readyPorts.insert(port)
        if readyPorts == [wsPort, udpPort] {
            do { try startHTTP() } catch { portFailed(httpPort, (error as? PortError)?.error ?? error) }
        } else if readyPorts.count == 3 {
            retryDelay = 1
            lastError = nil
            isRunning = true
            startStats()
        }
    }

    /// 有一个端口开不起来（多半被别的程序占着）：三个都放掉，写明原因，过一会儿再试，端口空出来就自己好了。
    private func portFailed(_ port: UInt16, _ error: Error) {
        NSLog("LANServer 端口 \(port) 开不起来: \(error)")
        close()
        guard isOn else { return }
        if case .posix(.EADDRINUSE)? = error as? NWError {
            lastError = String(format: L("Port %d is in use by another program. The service starts once it is free."), Int(port))
        } else {
            lastError = String(format: L("Cannot listen on port %d: %@"), Int(port), error.localizedDescription)
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isOn else { return }
            self.open()
        }
        retryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + retryDelay, execute: work)
        retryDelay = min(retryDelay * 2, 10)
    }

    private func close() {
        listenGen += 1
        readyPorts = []
        retryWork?.cancel(); retryWork = nil
        stopStats()
        maintenanceTimer?.cancel(); maintenanceTimer = nil
        udp?.stop(); udp = nil
        sessionByConn = [:]
        connBySession = [:]
        pendingNacks = [:]
        httpListener?.cancel(); httpListener = nil
        wsListener?.cancel(); wsListener = nil
        queue.async {
            let toClose = self.clients
            self.clients = []
            self.infoByConn = [:]
            for c in toClose { c.cancel() }
        }
        clientCount = 0
        clientList = []
        isRunning = false
    }

    /// 换一张配对码（面板上的「重置配对码」）。**在主线程调用。**
    ///
    /// 旧码立即作废：连着的平板会被踢下线，安卓「历史设备」里那条也要重扫码才能再连
    /// ——这正是这颗按钮存在的意义（token 现在是持久的，不重置就永远是同一个）。
    ///
    /// 🔴 鉴权用的 [authToken] 只在服务 queue 上碰，所以写它要 `queue.async`（排在 `stop()`
    ///   那个关连接的块后面，FIFO 保证新连接一定看到新码）；面板那份 [token] 在主线程写。
    func resetToken() {
        let fresh = Pairing.resetToken()
        let wasOn = isOn
        if wasOn { stop() }
        queue.async { self.authToken = fresh }
        token = fresh
        if wasOn { start() }
    }

    // MARK: - 页面推送（由 `AppModel.push` 在主线程调用）

    /// 设置当前页元信息并广播给所有平板（**只有标量，页图由平板按 `/page.png?i=N` 自取**——
    /// 调用方不得在主线程为此渲染页图，理由见 `AppModel.push`）。
    func setPage(index: Int, count: Int, width: Double, height: Double) {
        queue.async {
            self.currentPageIndex = index
            self.pageCount = count
            self.pageW = width
            self.pageH = height
            self.version += 1
            let info = self.pageInfoDict()
            for c in self.clients { self.rawSend(info, to: c) }
        }
    }

    private func pageInfoDict() -> [String: Any] {
        ["type": "page", "v": version, "index": currentPageIndex,
         "count": pageCount, "w": pageW, "h": pageH]
    }

    // MARK: - HTTP

    private func startHTTP() throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let listener = try makeListener(params, port: httpPort)
        listener.newConnectionHandler = { [weak self] conn in self?.serveHTTP(conn) }
        listener.stateUpdateHandler = watch(httpPort)
        advertise(on: listener)
        listener.start(queue: queue)
        httpListener = listener
    }

    // MARK: - 局域网发现（Bonjour，契约见 PROTOCOL.md §8）

    /// 服务类型。安卓 `MacDiscovery.SERVICE_TYPE` 是同一个字符串；Info.plist 的 `NSBonjourServices` 也要列它。
    static let bonjourType = "_unireader._tcp"

    /// 让平板不扫码也能看到这台 Mac：服务开着就广播，`stop()` 取消监听器即撤下。
    ///
    /// 挂在 **HTTP 监听器**上，服务端口 = `httpPort`（平板拿到地址后照旧按 8770/8771/8772 连）。
    /// 名字传 nil = 用系统的「电脑名称」，局域网里重名由 Bonjour 自动加序号。
    /// TXT 只放配对码的**指纹**（`PadPairing.fingerprint`），不放配对码本身：没配过的平板看得到、连不上，
    /// 仍要扫码（2026-10-10 用户定）。读 [token] 是在主线程——`start()` 的调用方都在主线程，
    /// 「重置配对码」也是先换 [token] 再排队重启，所以重启后广播的一定是新码的指纹。
    private func advertise(on listener: NWListener) {
        var txt = NWTXTRecord()
        txt["v"] = "1"
        txt["tk"] = PadPairing.fingerprint(token)
        listener.service = NWListener.Service(name: nil, type: Self.bonjourType, domain: nil, txtRecord: txt)
        listener.serviceRegistrationUpdateHandler = { change in
            switch change {
            case .add(let ep): NSLog("Bonjour 广播上线：\(ep)")
            case .remove(let ep): NSLog("Bonjour 广播撤下：\(ep)")
            @unknown default: break
            }
        }
    }

    private func serveHTTP(_ conn: NWConnection) {
        conn.start(queue: queue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
            guard let self = self, let data = data, !data.isEmpty,
                  let request = String(data: data, encoding: .utf8) else {
                conn.cancel(); return
            }
            let target = LANServer.requestTarget(request)
            let t0 = CFAbsoluteTimeGetCurrent()
            let (status, contentType, body) = self.route(target)
            // 页图请求的耗时账（`DiagLog.pad`，默认关；开关见 UniReaderApp.swift）。
            // 「距上次结束」是关键的第二个数：本 queue 是**串行**的，页图渲染、WS 收发、广播全排在
            // 同一条上。这个数逼近 0 就说明请求是背靠背排队的——平板等的其实是队列，不是单页渲染。
            if target.hasPrefix("/page.png") {
                let t1 = CFAbsoluteTimeGetCurrent()
                DiagLog.pad("HTTP \(target) → \(status)，\(body.count / 1024)KB，"
                    + "占用服务队列 \(DiagLog.ms(t1 - t0))（距上次页图请求结束 \(DiagLog.ms(t0 - self.lastPagePNGEnd))）")
                self.lastPagePNGEnd = t1
            }
            var head = "HTTP/1.1 \(status)\r\n"
            head += "Content-Type: \(contentType)\r\n"
            head += "Content-Length: \(body.count)\r\n"
            head += "Cache-Control: no-store\r\n"
            head += "Connection: close\r\n\r\n"
            var out = Data(head.utf8); out.append(body)
            conn.send(content: out, completion: .contentProcessed { _ in conn.cancel() })
        }
    }

    /// 在 queue 上调用（调 pageProvider）。`target` 含 query。
    private func route(_ target: String) -> (String, String, Data) {
        let (path, query) = LANServer.splitQuery(target)
        switch path {
        case "/", "/index.html":
            // 网页采集页 2026-10-30 起不再随 App 发布（用户定：网页由独立服务器自己提供）。
            // 二维码里仍是这个地址——安卓 App 扫它取 IP 与配对码，不会真去打开它；只有拿相机 / 浏览器扫的人会走到这里。
            return ("410 Gone", "text/plain; charset=utf-8",
                    Data("UniReader：网页采集页已停用，请用平板上的 UniReader App 扫码连接。\n".utf8))
        case "/page.png":
            // 按页号取图，走 `pageProvider`（服务 queue 上跑、自带 NSCache）。参数见 `pageRequest`；
            // 缺参数回 400（原先给浏览器采集页留的「不带 i= 取当前页、不带 w= 出 1600 宽」兜底随采集页删掉）。
            guard let req = LANServer.pageRequest(query) else {
                return ("400 Bad Request", "text/plain; charset=utf-8", Data("need i= and w=".utf8))
            }
            if let data = pageProvider?(req), !data.isEmpty {
                return ("200 OK", req.format.contentType, data)
            }
            return ("404 Not Found", "text/plain; charset=utf-8", Data("no page".utf8))
        case "/docmeta":
            // 参考窗：某篇库文档的页尺寸表 + 页数 + 阅读进度。**刻意不走线格式**——加一条带大数组的
            // 消息就要三端同步 + 重出字节向量（`PROTOCOL.md` 开头那条红线），而这只是客户端换书时
            // 按需拉一次的只读数据（同 `/info` 的取舍）。
            guard let id = query["d"], !id.isEmpty, let data = docMetaProvider?(id), !data.isEmpty else {
                return ("404 Not Found", "text/plain; charset=utf-8", Data("no doc".utf8))
            }
            return ("200 OK", "application/json; charset=utf-8", data)
        case "/image":
            // 画板笔记上的图（v16）：按内容 sha 取原文件。只给 App 登记过的 sha（当前跟随的画板上的图），
            // 与 `/page.png` 同级不校验 token。
            guard let sha = query["h"], !sha.isEmpty, let url = imageProvider?(sha),
                  let data = try? Data(contentsOf: url), !data.isEmpty else {
                return ("404 Not Found", "text/plain; charset=utf-8", Data("no image".utf8))
            }
            let type: String
            switch url.pathExtension.lowercased() {
            case "jpg", "jpeg": type = "image/jpeg"
            case "gif": type = "image/gif"
            case "webp": type = "image/webp"
            default: type = "image/png"
            }
            return ("200 OK", type, data)
        case "/exercise.png":
            // 习题的原题图（2026-10-11）：题目在页上那一块，Mac 现渲。与 `/page.png` 同级不校验 token。
            // 名字带 .png 是为了与页图同一族好认，内容是 JPEG（Content-Type 照实写）。
            let width = min(1600, max(320, query["w"].flatMap(Int.init) ?? 1080))
            guard let id = query["id"], !id.isEmpty, let data = exerciseImageProvider?(id, width), !data.isEmpty else {
                return ("404 Not Found", "text/plain; charset=utf-8", Data("no exercise".utf8))
            }
            return ("200 OK", "image/jpeg", data)
        case "/health":
            return ("200 OK", "text/plain; charset=utf-8", Data("ok".utf8))
        case "/info":
            // 这台 Mac 的名字，给安卓输入板的「历史设备」列表当标题用（那边手里只有一个 IP，
            // DHCP 换个地址就分不清刚才连的是谁）。**刻意不走线格式**：加一个字段就要三端同步 +
            // 重出字节向量（PROTOCOL.md 开头那条红线），而这只是一句展示用的文本。
            // 不校验 token——与 `/page.png`、`/health` 同级，机器名在同一局域网里本来就是公开的
            // （Bonjour/SMB 都在广播它）。
            return ("200 OK", "application/json; charset=utf-8", LANServer.infoJSON())
        default:
            return ("404 Not Found", "text/plain; charset=utf-8", Data("not found".utf8))
        }
    }

    /// `/info` 的机器名。两个都给，客户端优先用 `name`：
    /// - `name` = 「电脑名称」（系统设置里那个，如「xVan 的 MacBook Pro」）——人一眼能认；
    /// - `hostName` = 真主机名（如 `xvans-macbook-pro.local`）——某些环境下前者为空时的兜底。
    /// 用 `JSONSerialization` 而不是手拼字符串：机器名里带中文/引号是常态，手拼一定会漏转义。
    private static func infoJSON() -> Data {
        let dict: [String: Any] = [
            "name": Host.current().localizedName ?? "",
            "hostName": ProcessInfo.processInfo.hostName,
        ]
        return (try? JSONSerialization.data(withJSONObject: dict)) ?? Data("{}".utf8)
    }

    /// 取请求行的目标（含 query），例如 `/page.png?i=3&v=abc`。
    private static func requestTarget(_ request: String) -> String {
        guard let line = request.split(separator: "\r\n").first else { return "/" }
        let parts = line.split(separator: " ")
        guard parts.count >= 2 else { return "/" }
        return String(parts[1])
    }

    /// 拆分 path 与 query 键值。
    /// 请求目标 → (路径, 查询参数)。参数按 `URLComponents` 解析、**做百分号解码**（原来原样切开：客户端编码过的 id / 文件名对不上，
    /// 清理方案 P0-39，界面测试 `LANQueryTests`）。同名参数后一个为准；没有 `=` 的不算。路径照旧原样（路由按它比）。
    static func splitQuery(_ target: String) -> (String, [String: String]) {
        guard let q = target.firstIndex(of: "?") else { return (target, [:]) }
        let path = String(target[..<q])
        var comps = URLComponents()
        comps.percentEncodedQuery = String(target[target.index(after: q)...])
        var dict: [String: String] = [:]
        for item in comps.queryItems ?? [] { if let v = item.value { dict[item.name] = v } }
        return (path, dict)
    }

    // MARK: - WebSocket

    private func startWS() throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        // 关 Nagle：低频控制消息不被攒 ~40ms（RT 流走 UDP 后 WS 只剩可靠通道，零成本正确设置）。
        (params.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options)?.noDelay = true
        let ws = NWProtocolWebSocket.Options()
        ws.autoReplyPing = true
        params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
        let listener = try makeListener(params, port: wsPort)
        listener.newConnectionHandler = { [weak self] conn in self?.acceptWS(conn) }
        listener.stateUpdateHandler = watch(wsPort)
        listener.start(queue: queue)
        wsListener = listener
    }

    // MARK: - UDP（仅原生客户端 RT 上行）

    private func startUDP() throws {
        let udp = UDPTransport(queue: queue)
        // 已排序就绪的 UDP 帧本体：WireCodec.decode 后走与 WS 完全相同的路由（handleInk/onScroll 零改动）。
        udp.onFrame = { [weak self] session, relSeq, body in
            guard let self else { return }
            guard let conn = self.connBySession[session], let obj = WireCodec.decode(body) else {
                // 连接没了 / 帧解不出来：这一帧不会有任何效果，但 ackRel **必须照样推进**——
                // 卡住的话客户端会永远等一个不会到来的序号（乐观笔迹撤不掉、擦除后的快照全被丢弃）。
                if relSeq > 0 { DispatchQueue.main.async { self.noteApplied(session: session, seq: relSeq) } }
                return
            }
            let type = obj["type"] as? String ?? ""
            let text = "[udp] " + type
            _ = self.handle(obj, text: text, conn: conn, authed: true, relSeq: relSeq, session: session)
            // REL 流按契约只跑 ink/erase/probe（`PROTOCOL.md §3`），它们必定走到 handle 末尾那个
            // 主线程块、在那里记账。万一将来别的类型走了 REL 且被 handle 提前 return，这里补一次。
            if relSeq > 0, type != "ink", type != "erase", type != "probe" {
                DispatchQueue.main.async { self.noteApplied(session: session, seq: relSeq) }
            }
        }
        // REL 缺口：汇总进 pendingNacks，由 maintenanceTimer 节流后经 WS 发 nack（NACK 绝不能丢，不走 UDP）。
        udp.onGap = { [weak self] session, seqs in
            self?.pendingNacks[session, default: []].formUnion(seqs)
        }
        udp.onState = watch(udpPort)
        do { try udp.start(port: udpPort) } catch { throw PortError(port: udpPort, error: error) }
        self.udp = udp

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(30), repeating: .milliseconds(30), leeway: .milliseconds(10))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.udp?.flushStale()                       // REL 缺口超时兜底（stallMs 后跳过）
            let pending = self.pendingNacks
            self.pendingNacks = [:]
            for (session, seqs) in pending {
                guard let conn = self.connBySession[session] else { continue }
                self.rawSend(["type": "nack", "seqs": seqs.sorted()], to: conn)
            }
        }
        timer.resume()
        maintenanceTimer = timer
    }

    private func acceptWS(_ conn: NWConnection) {
        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.dropClient(conn)
            default: break
            }
        }
        conn.start(queue: queue)
        receiveWS(conn, authed: false)
    }

    private func receiveWS(_ conn: NWConnection, authed: Bool) {
        conn.receiveMessage { [weak self] data, context, _, error in
            guard let self = self else { return }
            if error != nil { self.dropClient(conn); return }
            if let meta = context?.protocolMetadata(definition: NWProtocolWebSocket.definition)
                as? NWProtocolWebSocket.Metadata, meta.opcode == .close {
                self.dropClient(conn); return
            }
            var nowAuthed = authed
            if let data = data, !data.isEmpty, let obj = WireCodec.decode(data) {
                let text = "[bin] " + (obj["type"] as? String ?? "?")
                nowAuthed = self.handle(obj, text: text, conn: conn, authed: authed)
            }
            self.receiveWS(conn, authed: nowAuthed)
        }
    }

    /// 在 queue 上调用。
    ///
    /// `relSeq`/`session`：这一帧若来自 UDP 可靠流，就是它自己的 REL 序号 —— 末尾那个主线程块会在
    /// **应用它之前**把 `appliedRel` 推到这个数（见 [noteApplied]）。0 = WS 或 UNREL，不记账。
    private func handle(
        _ obj: [String: Any], text: String, conn: NWConnection, authed: Bool,
        relSeq: UInt32 = 0, session: UInt32 = 0,
    ) -> Bool {
        let type = obj["type"] as? String ?? ""
        if !authed {
            if type == "auth", (obj["token"] as? String) == authToken {
                addClient(conn)
                // 生成 UDP 会话号并登记（session↔WS 连接映射；UDP 数据报凭它鉴权/路由）。
                var session = UInt32.random(in: 1...UInt32.max)
                while connBySession[session] != nil { session = UInt32.random(in: 1...UInt32.max) }
                sessionByConn[ObjectIdentifier(conn)] = session
                connBySession[session] = conn
                udp?.addSession(session)
                send(["type": "authOK", "session": session, "udpPort": udpPort], to: conn)
                rawSend(pageInfoDict(), to: conn)   // 立即告知当前页
                return true
            } else {
                rawWrite(["type": "authFail"], to: conn) { conn.cancel() }   // 发出去了再断：马上断的话对面常常收不到，只当网络不好一直重连
                return false
            }
        }

        if type != "ping" && type != "latency" {
            DispatchQueue.main.async { self.inboundCount += 1 }   // stats：不计心跳
        }

        switch type {
        case "ping":
            rawSend(["type": "pong", "t": obj["t"] ?? 0], to: conn)
            return true
        case "latency":
            if let ms = obj["ms"] as? Double {
                DispatchQueue.main.async { self.latencyMS = Int(ms.rounded()) }
            }
            return true
        case "selectDoc":
            let id = obj["id"] as? String ?? ""
            DispatchQueue.main.async { self.requestedDocID = id }
            return true
        case "pageTurn":
            let dir = obj["dir"] as? String ?? ""
            let n = (dir == "prev") ? currentPageIndex - 1 : currentPageIndex + 1
            let clamped = max(0, min(n, max(0, pageCount - 1)))
            DispatchQueue.main.async { self.requestedPageIndex = clamped }
        case "gotoPage":
            let target = (obj["page"] as? NSNumber)?.intValue ?? currentPageIndex
            let clamped = max(0, min(target, max(0, pageCount - 1)))
            let frac = min(max(0, (obj["frac"] as? NSNumber)?.doubleValue ?? 0), 1)
            DispatchQueue.main.async { self.requestedGoto = GotoTarget(page: clamped, frac: frac) }
            return true
        case "openDoc":
            let id = obj["id"] as? String ?? ""
            guard !id.isEmpty else { return true }
            DispatchQueue.main.async { self.requestedOpenDocID = id }
            return true
        case "scroll":
            // 方案 B：平板本地滚动 → 上报锚点（页 + 页内归一化比例）。
            let page = (obj["page"] as? NSNumber)?.intValue ?? currentPageIndex
            let frac = (obj["frac"] as? NSNumber)?.doubleValue ?? 0
            let t = (obj["t"] as? NSNumber)?.doubleValue ?? 0
            DispatchQueue.main.async { self.onScroll?(page, frac, t) }
            return true
        default:
            break
        }

        DispatchQueue.main.async {
            self.lastInbound = String(text.prefix(200))
            // 顺序要紧：先推 appliedRel 再应用。两句之间主线程不会跑别的，而 onMessage 里同步触发的
            // `broadcastStrokes` 读到的就是「含这一帧」的值——正是这份快照的真实内容。
            if relSeq > 0 { self.noteApplied(session: session, seq: relSeq) }
            self.onMessage?(obj)
        }
        return true
    }

    // MARK: - ackRel 记账（`PROTOCOL.md §4.2`）

    /// session → **已在主线程上应用到**的最大 REL 序号。`strokes`/`scratchStrokes` 广播带的
    /// `ackRel` 就是它，且必须在**建快照的那一刻**（主线程）取值：
    ///
    /// 输入帧的接收在 `queue` 上、应用在主线程上，两者之间隔着一次 `DispatchQueue.main.async`；
    /// 广播的发送又是 `queue.async` 出去的。若像旧版那样在 `rawSend` 里现取
    /// `UDPTransport.ackRel`（接收进度），拿到的是「收到了多少」而不是「这份快照含了多少」——
    /// 回推越大、发送队列越堵，两者差得越多。客户端据此把还没回来的乐观笔迹当成「真源已有」撤掉，
    /// 屏幕上刚写完的字就闪一下（2026-08-28 用户报「上一个字的笔画依次闪烁」）。
    private var appliedRel: [UInt32: UInt32] = [:]
    private let ackLock = NSLock()

    /// 主线程上调用：把该 session 的已应用序号推到 seq（只增不减）。
    private func noteApplied(session: UInt32, seq: UInt32) {
        ackLock.lock(); defer { ackLock.unlock() }
        if seq > (appliedRel[session] ?? 0) { appliedRel[session] = seq }
    }

    private func appliedRelSnapshot() -> [UInt32: UInt32] {
        ackLock.lock(); defer { ackLock.unlock() }
        return appliedRel
    }

    private func forgetApplied(session: UInt32) {
        ackLock.lock(); defer { ackLock.unlock() }
        appliedRel[session] = nil
    }

    // MARK: - 发送

    func broadcast(_ dict: [String: Any]) {
        recorder?(dict)
        // ackRel 必须**在这里**（调用方线程 = 主线程，快照刚刚建好）取，不能等 queue.async 之后：
        // 那时又收进来的输入会被算进 ackRel，可这份快照里并没有它们。详见 [appliedRel]。
        let acks = appliedRelSnapshot()
        queue.async { for c in self.clients { self.rawSend(dict, to: c, acks: acks) } }
    }

    private func send(_ dict: [String: Any], to conn: NWConnection) {
        rawSend(dict, to: conn)
    }

    private func rawSend(_ dict: [String: Any], to conn: NWConnection, acks: [UInt32: UInt32] = [:]) {
        var dict = dict
        // `strokes` 的 ackRel 要按**收件人**填：每个客户端的 REL 流进度各不相同，所以只能在这里补，
        // 不能由 AppModel 在 broadcastStrokes 里填一个值发给所有人（见 PROTOCOL.md §4.2）。
        // 值本身来自 broadcast 在建快照那一刻取的 [appliedRel] 快照；直发（非广播）没有这个快照，
        // 填 0 = 「不适用」，客户端照单全收——新接入时它本来也没有待认领的乐观笔迹。
        let type = dict["type"] as? String ?? ""
        if let family = Self.mirrorFamily(type) {
            let oid = ObjectIdentifier(conn)
            let key = MirrorKey(conn: oid, family: family)
            let isFull = type != "strokesAppend" && type != "scratchStrokesAppend"
            if isFull {
                mirrorSynced.insert(key)
            } else if !mirrorSynced.contains(key) {
                // 还没给这个客户端发过全量：它的镜像是空的，追加没有落脚点。丢掉即可——
                // 新客户端接入本来就会补一份全量（`AppModel` 的 clientCount sink），那一份含这一条。
                return
            }
            dict["ackRel"] = NSNumber(value: sessionByConn[oid].flatMap { acks[$0] } ?? 0)
            if mirrorInFlight.contains(key) {
                // 全量顶掉排在它前面的全部（它已经含了那些追加）；追加则排到队尾，顺序不能乱
                if isFull { mirrorPending[key] = [dict] } else { mirrorPending[key, default: []].append(dict) }
                if mirrorPending[key]!.count > Self.mirrorQueueCap { desync(key) }
                return
            }
            mirrorInFlight.insert(key)
            rawWrite(dict, to: conn) { [weak self] in self?.mirrorSent(key, to: conn) }
            return
        }
        rawWrite(dict, to: conn, done: nil)
    }

    /// 一份镜像发完了：队列里还有就接着发，空了就把在飞标记撤掉。在 queue 上调用。
    private func mirrorSent(_ key: MirrorKey, to conn: NWConnection) {
        guard var q = mirrorPending[key], !q.isEmpty else {
            mirrorInFlight.remove(key)
            mirrorPending[key] = nil
            return
        }
        let next = q.removeFirst()
        mirrorPending[key] = q.isEmpty ? nil : q
        rawWrite(next, to: conn) { [weak self] in self?.mirrorSent(key, to: conn) }
    }

    /// 这一路堵得太久、攒的追加太多了：把队列丢掉、标记未同步，并请求真源重发一份全量。
    /// 追加不能丢一条留一条（丢了就是镜像缺笔），所以只能整队作废回到「等一份全量」。
    private func desync(_ key: MirrorKey) {
        NSLog("镜像队列积压超 %d 帧，丢弃追加队列并请求重发全量", Self.mirrorQueueCap)
        mirrorPending[key] = nil
        mirrorSynced.remove(key)
        onMirrorDesync?()
    }

    private func rawWrite(_ dict: [String: Any], to conn: NWConnection, done: (() -> Void)?) {
        guard let data = WireCodec.encode(dict) else { done?(); return }
        let meta = NWProtocolWebSocket.Metadata(opcode: .binary)
        let ctx = NWConnection.ContentContext(identifier: "send", metadata: [meta])
        conn.send(content: data, contentContext: ctx, isComplete: true, completion: .contentProcessed { [weak self] _ in
            guard let done else { return }
            self?.queue.async(execute: done)
        })
    }

    // MARK: - 整份镜像的合帧（`strokes` / `scratchStrokes`）

    private struct MirrorKey: Hashable {
        let conn: ObjectIdentifier
        let family: String
    }

    /// 镜像种类 → **家族**。`strokesAppend` 与 `strokes` 同族：一份新的全量会顶掉排在它前面的
    /// 全部追加（全量是照当前状态现建的，本来就含那些追加）。非镜像消息返回 nil，走普通发送。
    private static func mirrorFamily(_ type: String) -> String? {
        switch type {
        case "strokes", "strokesAppend": return "strokes"
        case "scratchStrokes", "scratchStrokesAppend": return "scratchStrokes"
        default: return nil
        }
    }

    /// 一路上最多攒多少帧追加，超了就整队作废、请真源重发全量（见 [desync]）。
    /// 一条笔迹的追加帧 ≈ 2.4KB，64 帧 ≈ 150KB——到这个量级重发一份全量本来也不亏。
    private static let mirrorQueueCap = 64

    /// 这一路（连接 × 镜像家族）有一份镜像正在往外写。
    private var mirrorInFlight: Set<MirrorKey> = []

    /// 这一路**已经收到过至少一份全量**，追加才有落脚点（见 rawSend 里的丢弃分支）。
    private var mirrorSynced: Set<MirrorKey> = []

    /// 攒着的待发镜像队列（每路一条：**一份全量 + 其后若干追加**）。
    ///
    /// `strokes`/`scratchStrokes` 是**全量镜像**：后一份完全覆盖前一份，中间那些发出去纯属浪费。
    /// 而 Mac 擦除时的**每一批**擦除点都广播一次，一篇写久了的文档整份能到几百 KB ~ 几 MB；
    /// WS 是单条有序通道，这些大帧一旦堆在队列里，后面那些**几十字节的控制帧**（`radial`
    /// 环形选笔盘、`pressRing`、`inkCancel`）就全被压在后面 —— 表现就是用户报的
    /// 「Mac 上盘出来了、安卓上没出来」（等它到的时候人已经抬笔，`endPen` 无条件收盘）。
    ///
    /// 合帧只丢**已经被更新版本取代**的全量，最后一份必定发出，客户端看到的最终状态不变。
    /// 镜像之间不需要与别的消息保序——`PROTOCOL.md` 已写明 `strokes`/`notes` 是两条到达顺序无保证的
    /// 独立广播。**但同一家族内部必须保序**：追加是相对前一份状态说的，顺序乱了就是镜像错乱。
    private var mirrorPending: [MirrorKey: [[String: Any]]] = [:]

    /// 某一路积压到 [mirrorQueueCap] 被迫作废追加队列时的回调：请真源重发一份全量镜像。
    /// 在 queue 上调用；接线方（`AppModel`）自己跳回主线程。
    var onMirrorDesync: (@Sendable () -> Void)?

    // MARK: - 客户端集合（统一在 queue 上改动）

    private func addClient(_ conn: NWConnection) {
        if !clients.contains(where: { $0 === conn }) {
            clients.append(conn)
            infoByConn[ObjectIdentifier(conn)] = ClientInfo(id: UUID(), address: endpointString(conn))
            publishClients()
        }
    }

    private func dropClient(_ conn: NWConnection) {
        let before = clients.count
        clients.removeAll { $0 === conn }
        infoByConn[ObjectIdentifier(conn)] = nil
        // WS 断开 → 注销 UDP session（其后带该 session 的 UDP 一律丢弃）
        if let session = sessionByConn[ObjectIdentifier(conn)] {
            sessionByConn[ObjectIdentifier(conn)] = nil
            connBySession[session] = nil
            pendingNacks[session] = nil
            forgetApplied(session: session)   // 重连会分到新 session，旧记账留着只是泄漏
            udp?.removeSession(session)
        }
        // 攒着的镜像与在飞/已同步标记随连接一起清（send 的 completion 在连接取消后不保证还会回来）
        let oid = ObjectIdentifier(conn)
        mirrorInFlight = mirrorInFlight.filter { $0.conn != oid }
        mirrorSynced = mirrorSynced.filter { $0.conn != oid }
        mirrorPending = mirrorPending.filter { $0.key.conn != oid }
        conn.cancel()
        if clients.count != before { publishClients() }
    }

    /// 踢除指定客户端（面板「断开」按钮）：取消其连接 → 状态回调走 dropClient。
    func kick(_ id: UUID) {
        queue.async {
            guard let conn = self.clients.first(where: { self.infoByConn[ObjectIdentifier($0)]?.id == id })
            else { return }
            self.dropClient(conn)
        }
    }

    private func publishClients() {
        let n = clients.count
        let list = clients.compactMap { infoByConn[ObjectIdentifier($0)] }
        DispatchQueue.main.async { self.clientCount = n; self.clientList = list }
    }

    /// 连接远端地址串（IP），供列表显示。
    private func endpointString(_ conn: NWConnection) -> String {
        if case let .hostPort(host, _) = conn.endpoint { return "\(host)" }
        return "\(conn.endpoint)"
    }

    // MARK: - 入站速率 stats（主线程 1s 采样）

    private func startStats() {
        DispatchQueue.main.async { [weak self] in
            self?.statsTimer?.invalidate()
            self?.statsTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                guard let self else { return }
                self.inboundRate = self.inboundCount
                self.inboundCount = 0
            }
        }
    }

    private func stopStats() {
        DispatchQueue.main.async { [weak self] in
            self?.statsTimer?.invalidate(); self?.statsTimer = nil
            self?.inboundRate = 0; self?.inboundCount = 0
        }
    }
}
