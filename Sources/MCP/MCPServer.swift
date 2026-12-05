import AppKit
import Combine
import Foundation
import Network
import UniCore

/// MCP 服务的日志通道（`[MCP]` 前缀），开关口径同 `wsLog`——**文件在不在就是开关**：
/// ```
/// touch ~/Library/Logs/UniReader-mcp.log    # 开启
/// rm    ~/Library/Logs/UniReader-mcp.log    # 关闭
/// ```
/// 每个请求一行：方法 / 工具名 / 耗时 / 结果。**不记工具返回的正文**（一页文本几千字，日志会被冲没）。
let mcpLogURL = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs/UniReader-mcp.log")

func mcpLog(_ msg: String) {
    NSLog("[MCP] %@", msg)
    guard let h = try? FileHandle(forWritingTo: mcpLogURL) else { return }
    defer { try? h.close() }
    let line = "\(Date.now.formatted(date: .omitted, time: .standard)) [\(ProcessInfo.processInfo.processIdentifier)] \(msg)\n"
    _ = try? h.seekToEnd()
    try? h.write(contentsOf: Data(line.utf8))
}

/// MCP 口令（方案 §4.6）。本体在 Keychain（同 API key 的做法，不落 UserDefaults 明文）。
enum MCPToken {
    private static let account = "mcpToken"

    static func current() -> String? {
        guard let t = Keychain.read(account), !t.isEmpty else { return nil }
        return t
    }

    /// 32 字节随机数，base64url（无 `+/=`，放进命令行/JSON 不用转义）。
    static func generate() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    @discardableResult
    static func regenerate() -> String {
        let t = generate()
        Keychain.write(account, t)
        return t
    }

    static func remove() { Keychain.delete(account) }
}

/// 面板上「最近调用」的一行。
struct MCPCallRecord: Identifiable {
    let id = UUID()
    let at: Date
    let client: String
    let what: String        // 方法名，tools/call 时是工具名
    let ms: Int
    let ok: Bool
    let summary: String     // 出错时的一句话；成功为空
}

/// 面板上「已连接客户端」的一行。
struct MCPClientRecord: Identifiable, Equatable {
    var id: String          // 会话 id
    var name: String
    var version: String
    var protocolVersion: String
    var since: Date
}

/// MCP 服务本体（方案 §3 / §4.2 / §5.2）：监听 → 最小 HTTP → 口令/Origin 校验 → 会话 → `MCPDispatcher`。
///
/// 与 `LANServer` 各自独立：**不共用端口，不共用队列**——平板取页图那条串行队列是热路径，
/// 一次 40 页文本抽取塞进去平板就卡半秒（方案 §5.3 第 2 条）。
final class MCPServer: ObservableObject {
    // MARK: 设置（`UserDefaults`；口令在 Keychain，见 `MCPToken`）

    static let autoStartKey = "mcpAutoStart"
    static let bindKey = "mcpBind"
    static let portKey = "mcpPort"
    /// 批 3 的写入开关；批 1 就把键定下来，`get_state` 报出去。
    static let allowWritesKey = "mcpAllowWrites"
    static let defaultPort = 8773

    /// 监听地址（决策 D5）：默认只绑本机回环；「所有网络接口」必须配口令。
    enum Bind: String, CaseIterable {
        case loopback, all
    }

    static var bind: Bind {
        Bind(rawValue: UserDefaults.standard.string(forKey: bindKey) ?? "") ?? .loopback
    }

    static var port: UInt16 {
        let v = UserDefaults.standard.integer(forKey: portKey)
        return (v >= 1024 && v <= 65535) ? UInt16(v) : UInt16(defaultPort)
    }

    static var allowWrites: Bool { UserDefaults.standard.bool(forKey: allowWritesKey) }

    // MARK: 面板状态（主线程）

    @Published private(set) var isRunning = false
    /// 实际生效的监听方式（所有接口模式没口令会回落到回环，见 `start()`）。
    @Published private(set) var effectiveBind: Bind = .loopback
    @Published private(set) var listeningPort: UInt16 = UInt16(defaultPort)
    @Published private(set) var lastError: String?
    @Published private(set) var recentCalls: [MCPCallRecord] = []
    @Published private(set) var clients: [MCPClientRecord] = []

    static let recentLimit = 50

    // MARK: 内部

    let catalog = MCPCatalog()
    let sessions: MCPSessionStore
    private lazy var dispatcher = MCPDispatcher(
        catalog: catalog,
        info: MCPServerInfo(name: "UniReader", version: Self.appVersion, instructions: Self.instructions),
        sessions: sessions,
        writesEnabled: { MCPServer.allowWrites })

    private let queue = DispatchQueue(label: "tech.xvanturing.unireader.mcp.net")
    private var listener: NWListener?

    // 监听器自愈（主线程）。失败的 NWListener 不会自己恢复，原先 `.failed` 直接 `stop()`，之后一直停着、
    // 客户端连过来就是拒绝连接，直到有人去设置页点「启动」。现在用户没手动停（`wanted`）就退避重开；
    // 唤醒后和每 `healthInterval` 再自己连一下自己，连不上就重开（状态回调报不出来的那种死法）。
    private var wanted = false
    /// 每换一个监听器 +1，旧监听器迟到的回调据此丢掉。
    private var listenerGen = 0
    private var retryDelay: TimeInterval = 1
    private var retryWork: DispatchWorkItem?
    private var healthTimer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private static let healthInterval: TimeInterval = 300

    /// `sessions`：会话表默认把客户端名存进 UserDefaults；spike 传一个只在内存的，不写 plist。
    init(sessions: MCPSessionStore = MCPSessionStore()) {
        self.sessions = sessions
    }
    /// 口令从哪来（默认 Keychain）。spike 换成固定值，免得测试碰真 Keychain。
    var tokenProvider: () -> String? = { MCPToken.current() }
    /// 口令的服务队列副本（启动时读一次 Keychain；重置口令走 `restart()`）。只在 `queue` 上读。
    private var token: String?
    /// 所有接口模式下额外放行的 Origin 主机（本机全部 IPv4，`NetWatch` 一变就更新）。只在 `queue` 上读写。
    private var localHosts: [String] = []
    /// 所有接口模式下对 `NetWatch` 的订阅（主线程）；回环模式 / 停了 = nil。
    private var netSub: AnyCancellable?

    static var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0"
    }

    /// 给模型看的说明（英文），随 `initialize` 下发。
    static let instructions = """
    UniReader is a PDF and Markdown note reader with per-workspace libraries. Pages are 1-based. \
    Call get_state first to learn which workspace and tab the user is looking at. \
    get_current_view returns the active PDF position or the active Markdown note's live text and revision. \
    There are two different kinds of notes; keep them apart. A text note (批注 / 文字笔记 in the UI) is pinned to a spot \
    on a PDF page — what the user makes with right-click › Add Note Here, or by selecting text and adding a note; \
    use add_note / list_annotations / delete_annotations. A Markdown note (Markdown 笔记) is a separate .md file \
    opened in its own tab; use the *_markdown tools. When the user just says "note" (笔记) without saying which, \
    go by the active tab: a PDF tab means a text note on that document, a Markdown note tab means a Markdown note. \
    For Markdown notes: list_markdown_notes gives note_ref values; read_markdown reads any note by line range \
    (with line numbers), by search, or as a heading outline; edit_markdown changes part of a note by exact \
    old_text replacement or line insertion — prefer it over update_markdown, which replaces the whole text; \
    create_markdown makes a new note (in the built-in Notes folder or a referenced folder such as an Obsidian vault) — \
    use it instead of writing .md files yourself; rename_markdown renames a note or moves it to another folder or \
    note source, move_markdown_folder renames or moves a whole folder, delete_markdown moves a note to the system \
    Trash. Renaming or moving rewrites the [[wiki links]] in other notes that pointed at the old name or path \
    automatically and lists them (relinked) — do not edit those links again; links that still broke (and links \
    to a deleted note) are only reported: change those only if the user asks. \
    markdown_links shows a note's links and backlinks (or every broken link); open_markdown shows a note to the user; \
    add_markdown_image puts a PDF page or a region of it into a note as an image. \
    Never edit files inside a .unrd package directly. \
    To find something anywhere in the workspace — PDF pages, Markdown notes, annotations, exercises, agent contexts — \
    use search first (one call, ranked, ignores line breaks and spaces); then follow up with read_pages, search_text \
    (highlight rectangles inside one PDF), read_markdown or list_annotations. \
    update_annotations changes existing text notes, highlights, bookmarks and image-note captions in place; \
    update_document renames a document in the library or changes its group. \
    A PDF without a usable outline can get custom contents stored in the workspace (the PDF file is not changed): \
    get_document returns them as toc (toc_source tells which), set_toc writes the whole list. \
    Review points (回顾点) mark spots in PDFs for periodic review, each with a tag, a remark and a period number \
    (no dates): list_reviews / add_reviews / update_reviews (advance = reviewed, move later) / delete_reviews. \
    Boards (画板笔记) are handwritten whiteboards: list_boards lists them, render_board shows one as an image so you \
    can read the handwriting, open_board shows it to the user. \
    One workspace is one subject; its notes, PDF pages and annotations are linked by what is written in notes and \
    annotations: [[note name]], [[book title]], [[book title#page=12]] (a page of a PDF in the library) and \
    unireader:// links. links shows what a note, page, book or annotation links to and what links to it (or every \
    link with all); to connect things, write such a link into a note with edit_markdown when the user asks. \
    Agent contexts (Agent 上下文) are handoff summaries of earlier conversations saved in the workspace so any agent \
    can continue that work: when the user asks to continue earlier work or mentions a saved context, find it with \
    list_agent_contexts and read it with read_agent_context; save one with save_agent_context only when the user asks. \
    Memories (Agent 记忆) are short long-term facts agents saved in the workspace for later conversations: read them \
    with list_memories at the start of a task. \(AgentMemoryText.instructions) \
    The schedule (日程, calendar + to-dos) holds the user's plans and daily items, per workspace: list_schedule reads it \
    (today and the next two weeks, overdue items, items with no day, and the user's notes on how finished items went); \
    when the user asks you to plan their study, check their progress first, then write the plan with add_schedule_items \
    as one plan (one concrete task per item, on a day, with [[book title#page=N]] links in detail); reschedule, tick off \
    or rewrite items with update_schedule_items; delete_schedule removes items or whole plans (to the Trash); \
    open_schedule shows a day or an item to the user. \
    Web pages (网页) are static HTML lessons (HTML, images, CSS, JS) stored in the workspace: list_web_pages, \
    read_web_page (file list, or one text file), update_web_page (exact-text edits / whole files / delete), \
    create_web_page (write a new lesson, or import a local folder), open_web_page shows one to the user, \
    delete_web_page moves them to Recently Deleted; \
    pages can store progress with window.unireader, read or change it with read_web_page_data / write_web_page_data. \
    To count things — documents, pages read, annotations, notes, exercises (done, right, wrong, mistakes, starred, \
    tags), practice per day, schedule progress, memories, conversations — call workspace_stats instead of reading \
    whole lists. \
    \(MCPTools.mathWriting) \
    \(MCPTools.graphWriting) \
    \(MCPTools.animWriting) \
    Most PDF tools default to the document in the key window when no target is given. \
    document_id is a stable UUID inside a workspace; file paths may change. \
    read_pages returns the OCR text UniReader has cached for a page, or the PDF's own text where there is none \
    (empty with a hint when neither exists); copy quotes for add_highlight / add_note from it. \
    Exercises (习题) are questions saved for the user to practice — single / multiple choice, fill in the blank \
    (type fill, with blanks) and subjective ones (type subjective: calculation, proof, short answer; the answer is a \
    reference answer). When the user says 习题册, 练习册 or 练习库 they mean these Exercises in UniReader (the 习题 \
    part of the sidebar), not a file or a PDF. When asked to recognize or import the exercises on some pages, look at them with render_page \
    and read_pages, transcribe each question exactly, and save them with import_exercises (the first time you import \
    into a book — list_exercises shows none yet — ask the user how to group its questions into chapters: by the PDF's \
    table of contents (chapters "toc"), their own way — printed headings, question groups, any number of levels; give \
    each question its chapter path and pass chapters "none" — or not at all (chapters "none"); later imports follow \
    the same grouping); English reading comprehension and cloze are a passage (import_exercises passages, cloze \
    blanks written {{21}}) plus single-choice questions that point to it with passage; answers the user already \
    wrote on the page (a highlighted option from list_annotations, or handwriting seen with render_page include_marks) \
    go in user_answer / user_blanks; fill in answers later from an answer key with list_exercises + update_exercises. \
    To grade the user's fill-in or subjective answers, read them with list_exercise_attempts (render_exercise_answer \
    for handwriting), compare with the reference answer, and save right / wrong plus feedback with \
    grade_exercise_attempts. When the user asks to clear (清除 / 重置) their practice records — one question, a book, a \
    chapter, the mistakes, a tag — use clear_exercise_records (dry_run first for a large batch; answers imported from \
    the page stay, and the cleared records go to Recently Deleted). Each exercise can also carry the user's own note (note in list_exercises; it is not a \
    text note on the PDF): change it with update_exercises note only when the user asks. To star (收藏) or unstar \
    questions when the user asks, find them with list_exercises and pass update_exercises starred true / false. \
    To see a question as printed (figures, parts on the next page) use render_exercise; to take the user to a question \
    or a group of them (a book, a chapter, the mistakes or starred ones, a tag, a redo round) use open_exercises; \
    get_current_view on the practice tab gives the current question and the answer showing for it. \
    Questions that do not come from a PDF (ones you wrote, found elsewhere, or the user gave you) are saved with \
    import_exercises group "<name>" instead of a document: they live in named groups next to the books (groups in \
    list_exercises; list / open one with group), with no page and no original image; update_exercises group moves a \
    question between groups, or — only when the user asks — unlinks a PDF question from its PDF. Deleting a PDF keeps \
    its questions: they move to a group named after the book. \
    Questions can carry free-form tags (tags in list_exercises, e.g. 真题 or 模拟): import_exercises tags adds tags \
    (only when the user asks or the page itself says so), update_exercises tags replaces the whole set, \
    list_exercises tag lists one tag's questions.
    """

    /// 能访问到的端点（面板展示）：回环模式只有 127.0.0.1；所有接口模式 = 本机每个 IP 各一个（`NetWatch`，
    /// Wi-Fi / 有线 / VPN 都算，系统优先的那张网卡排第一）。
    var endpointURLs: [String] {
        let hosts: [String]
        switch effectiveBind {
        case .loopback: hosts = ["127.0.0.1"]
        case .all: hosts = NetWatch.shared.addresses.map(\.ip)
        }
        return (hosts.isEmpty ? ["127.0.0.1"] : hosts).map { "http://\($0):\(listeningPort)/mcp" }
    }

    // MARK: - 生命周期（主线程调用）

    func start() {
        guard !isRunning else { return }
        wanted = true
        retryWork?.cancel(); retryWork = nil
        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                // 等网络栈缓一下再查
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self?.checkHealth(reason: "唤醒") }
            }
        }
        var bind = Self.bind
        let port = Self.port
        let tok = tokenProvider()
        if bind == .all, tok == nil {
            // 🔴 没口令绝不以 0.0.0.0 启动（用户 2026-09-13 定）：回落回环并留一句说明
            lastError = L("Listening on all interfaces requires a token; started on 127.0.0.1 only.")
            bind = .loopback
        } else {
            lastError = nil
        }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let listener: NWListener
        do {
            switch bind {
            case .loopback:
                params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
                listener = try NWListener(using: params)
            case .all:
                listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: port)!)
            }
        } catch {
            lastError = String(format: L("Cannot listen on port %d: %@"), Int(port), error.localizedDescription)
            mcpLog("启动失败：\(error)")
            return
        }
        let hosts = bind == .all ? NetWatch.shared.addresses.map(\.ip) : []
        queue.async {
            self.token = tok
            self.localHosts = hosts
        }
        // 所有接口模式：网络一变（换网 / 插拔网线 / 开关 VPN）放行的本机地址跟着换，面板上的地址列表也刷新
        netSub = bind == .all ? NetWatch.shared.$addresses.dropFirst().sink { [weak self] list in
            guard let self else { return }
            let ips = list.map(\.ip)
            self.queue.async { self.localHosts = ips }
            self.objectWillChange.send()
        } : nil
        listenerGen += 1
        let gen = listenerGen
        listener.newConnectionHandler = { [weak self] conn in self?.serve(conn) }
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .failed(let e):
                mcpLog("监听失败：\(e)")
                DispatchQueue.main.async {
                    guard gen == self.listenerGen else { return }
                    self.lastError = String(format: L("Cannot listen on port %d: %@"), Int(port), e.localizedDescription)
                    self.listenerDied()
                }
            case .ready:
                mcpLog("监听就绪 \(bind.rawValue):\(port) 口令=\(tok == nil ? "无" : "有")")
                DispatchQueue.main.async {
                    guard gen == self.listenerGen else { return }
                    self.retryDelay = 1
                    self.startHealthTimer()
                }
            default: break
            }
        }
        listener.start(queue: queue)
        self.listener = listener
        effectiveBind = bind
        listeningPort = port
        isRunning = true
    }

    func stop() {
        wanted = false
        retryWork?.cancel(); retryWork = nil
        if let o = wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(o); wakeObserver = nil }
        closeListener()
        Task { await sessions.removeAll() }
        clients = []
        mcpLog("已停止")
    }

    /// 改了监听地址/端口/口令后重启。`stop()` 是同步的，直接接 `start()` 即可
    /// （不像 `LANServer.resetToken` 那样要等主线程下一拍——这里 `isRunning` 在 `stop()` 里同步翻回去）。
    /// 正在等重开的也算「开着」。
    func restart() {
        let was = isRunning || wanted
        stop()
        if was { start() }
    }

    private func closeListener() {
        listenerGen += 1
        listener?.cancel(); listener = nil
        netSub = nil
        healthTimer?.invalidate(); healthTimer = nil
        isRunning = false
    }

    /// 监听器没了（`.failed`，或健康检查连不上）：关掉它，用户没手动停就按 1、2、4…30 秒退避重开。
    /// 会话表不动——客户端照常带着原来的会话 id 回来。
    private func listenerDied() {
        closeListener()
        guard wanted else { return }
        retryWork?.cancel()
        let delay = retryDelay
        retryDelay = min(retryDelay * 2, 30)
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.wanted, !self.isRunning else { return }
            self.start()
        }
        retryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        mcpLog("\(Int(delay)) 秒后重开监听")
    }

    private func startHealthTimer() {
        healthTimer?.invalidate()
        healthTimer = Timer.scheduledTimer(withTimeInterval: Self.healthInterval, repeats: true) { [weak self] _ in
            self?.checkHealth(reason: "定时")
        }
    }

    /// 自己连一下自己的端口（所有接口模式也绑着 127.0.0.1）；几秒内连不上，不管状态怎么说，监听都已经没了。
    private func checkHealth(reason: String) {
        guard wanted, isRunning, let port = NWEndpoint.Port(rawValue: listeningPort) else { return }
        let gen = listenerGen
        let conn = NWConnection(host: "127.0.0.1", port: port, using: .tcp)
        var settled = false   // 只在 queue 上读写
        let finish: (Bool) -> Void = { [weak self] ok in
            guard !settled else { return }
            settled = true
            conn.cancel()
            guard !ok else { return }
            DispatchQueue.main.async {
                guard let self, self.wanted, gen == self.listenerGen else { return }
                mcpLog("健康检查（\(reason)）：127.0.0.1:\(self.listeningPort) 没有响应，重开监听")
                self.listenerDied()
            }
        }
        conn.stateUpdateHandler = { state in
            switch state {
            case .ready: finish(true)
            // 连接被拒时停在 .waiting(ECONNREFUSED)，不会进 .failed
            case .waiting, .failed: finish(false)
            default: break
            }
        }
        conn.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 3) { finish(false) }
    }

    // MARK: - 连接

    private func serve(_ conn: NWConnection) {
        conn.start(queue: queue)
        receive(conn, buffer: Data())
    }

    /// 攒字节直到解出一个完整请求（头体可能分多次到）。一问一答后关连接（`Connection: close`）。
    private func receive(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { conn.cancel(); return }
            var buf = buffer
            if let data { buf.append(data) }
            if error != nil { conn.cancel(); return }
            switch MCPHTTP.parse(buf) {
            case .incomplete:
                if isComplete { conn.cancel() } else { self.receive(conn, buffer: buf) }
            case let .invalid(status, message):
                self.send(.text(status, message), on: conn)
            case let .complete(req, _):
                self.handle(req, on: conn)
            }
        }
    }

    private func send(_ r: MCPHTTP.Response, on conn: NWConnection) {
        conn.send(content: MCPHTTP.serialize(r), completion: .contentProcessed { _ in conn.cancel() })
    }

    /// 在 `queue` 上：路由 + 安全校验，然后交给调度器（async）。
    private func handle(_ req: MCPHTTP.Request, on conn: NWConnection) {
        switch req.path {
        case "/health":
            send(.text(200, "ok"), on: conn)
            return
        case "/mcp":
            break
        default:
            send(.text(404, "not found"), on: conn)
            return
        }
        guard MCPHTTP.originAllowed(req.header("origin"), localHosts: localHosts) else {
            send(.text(403, "origin not allowed"), on: conn)
            return
        }
        guard MCPHTTP.tokenMatches(MCPHTTP.bearer(req.headers), expected: token) else {
            send(.json(401, ["error": "missing or wrong bearer token; copy it from UniReader › Settings › Agent"]), on: conn)
            return
        }
        if let v = req.header("mcp-protocol-version"), !MCPVersions.supported.contains(v) {
            send(.json(400, ["error": "unsupported MCP-Protocol-Version \(v); supported: \(MCPVersions.supported.joined(separator: ", "))"]), on: conn)
            return
        }
        let sessionID = req.header("mcp-session-id")
        switch req.method {
        case "POST":
            break
        case "DELETE":
            if let sessionID { Task { await self.sessions.remove(sessionID); self.refreshClients() } }
            send(.empty(200), on: conn)
            return
        case "GET":
            // 不提供服务端推送流（方案 §4.2）
            send(.text(405, "GET is not supported; this server does not open server-to-client streams"), on: conn)
            return
        default:
            send(.text(405, "method not allowed"), on: conn)
            return
        }
        let t0 = CFAbsoluteTimeGetCurrent()
        Task { [dispatcher, sessions] in
            await sessions.sweep()
            var session: MCPSession?
            if let sessionID {
                // 不认识的 id 也照常服务、不回 404：Claude Code 收到 404 不会重新握手，只会一直显示断开
                // （见 `MCPSessionStore`）。被清出活跃表后又回来的客户端在面板上重新出现。
                session = await sessions.touch(sessionID)
                self.refreshClients()
            }
            let outcome = await dispatcher.dispatch(body: req.body, session: session,
                                                    inAppAgent: req.header(AgentFollow.header) != nil)
            let ms = Int((CFAbsoluteTimeGetCurrent() - t0) * 1000)
            switch outcome {
            case .accepted:
                self.send(.empty(202), on: conn)
            case let .response(obj):
                self.record(req.body, obj, client: session?.clientName ?? "-", ms: ms)
                self.send(.json(200, obj), on: conn)
            case let .initialized(s, response):
                self.record(req.body, response, client: s.clientName, ms: ms)
                self.refreshClients()
                self.send(.json(200, response, extra: [("Mcp-Session-Id", s.id)]), on: conn)
            }
        }
    }

    // MARK: - 面板数据

    private func record(_ body: Data, _ response: MCPObject, client: String, ms: Int) {
        let req = (MCPJSON.parse(body) as? MCPObject) ?? [:]
        var what = (req["method"] as? String) ?? "?"
        if what == "tools/call", let name = (req["params"] as? MCPObject)?["name"] as? String { what = name }
        var ok = true
        var summary = ""
        if let err = response["error"] as? MCPObject {
            ok = false
            summary = (err["message"] as? String) ?? ""
        } else if let res = response["result"] as? MCPObject, res["isError"] as? Bool == true {
            ok = false
            summary = ((res["content"] as? [MCPObject])?.first?["text"] as? String) ?? ""
        }
        mcpLog("\(client) \(what) \(ms)ms \(ok ? "ok" : "失败：\(summary)")")
        let rec = MCPCallRecord(at: .now, client: client, what: what, ms: ms, ok: ok, summary: summary)
        DispatchQueue.main.async {
            self.recentCalls.insert(rec, at: 0)
            if self.recentCalls.count > Self.recentLimit { self.recentCalls.removeLast(self.recentCalls.count - Self.recentLimit) }
        }
    }

    private func refreshClients() {
        Task {
            let all = await sessions.all
            let list = all.map { MCPClientRecord(id: $0.id, name: $0.clientName, version: $0.clientVersion,
                                                 protocolVersion: $0.protocolVersion, since: $0.createdAt) }
            await MainActor.run { self.clients = list }
        }
    }
}
