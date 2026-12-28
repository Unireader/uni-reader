import AppKit
import SwiftUI
import UniCore

/// 设置 › Agent：MCP 服务的开关 / 监听地址 / 端口 / 口令 / 客户端配置片段 / 最近调用（方案 §10）。
/// 系统标准控件，不自绘；material 底上的文字显式 `.primary`（红线）。
struct MCPSettingsView: View {
    @ObservedObject var mcp: MCPServer
    /// 本机全部 IP（网络一变自动刷新）：所有接口模式下的地址列表 / 配置片段用哪个地址
    @ObservedObject private var net = NetWatch.shared
    /// 配置片段里写哪个本机 IP（所有接口模式、本机不止一个地址时可选；不在了就退回首选的那个）
    @AppStorage(MCPServer.configHostKey) private var configHost = ""

    @AppStorage(MCPServer.autoStartKey) private var autoStart = false
    @AppStorage(MCPServer.bindKey) private var bindRaw = MCPServer.Bind.loopback.rawValue
    @AppStorage(MCPServer.portKey) private var port = MCPServer.defaultPort
    /// 写入开关（方案 §9.1）：关着时写入工具照常列出，调用时拦下并提示来这里开。
    @AppStorage(MCPServer.allowWritesKey) private var allowWrites = false
    /// 口令的界面镜像（本体在 Keychain，`MCPToken`）。
    @State private var token: String? = MCPToken.current()

    /// 「启动时在后台加载」开关的本体在模型里（打开要让各阅读窗口当场预加载，`@AppStorage` 做不到）
    @ObservedObject private var agentPanel = AgentPanelModel.shared
    @AppStorage(AgentConfig.commandKey) private var agentCommand = ""
    @AppStorage(AgentConfig.argumentsKey) private var agentArguments = AgentConfig.defaultArguments
    /// 当前选中 Agent 对应的代理（按 Agent 分别存于 `AgentConfig.proxiesKey`）。
    @State private var agentProxy = ""
    /// 命令解析出来的绝对路径（按登录 shell 的 PATH 找；nil = 没找到）。
    @State private var agentResolved: String?

    private var bind: MCPServer.Bind { MCPServer.Bind(rawValue: bindRaw) ?? .loopback }
    private var portValid: Bool { port >= 1024 && port <= 65535 }

    /// 按**当前设置**算出来的端点（服务没开也能给配置片段）。
    private var configuredURL: String {
        let host = bind == .all ? net.host(preferring: configHost) : "127.0.0.1"
        return "http://\(host):\(portValid ? port : MCPServer.defaultPort)/mcp"
    }

    private var cliSnippet: String {
        var s = "claude mcp add --transport http unireader \(configuredURL)"
        if let token { s += " --header \"Authorization: Bearer \(token)\"" }
        return s
    }

    private var jsonSnippet: String {
        var server: MCPObject = ["type": "http", "url": configuredURL]
        if let token { server["headers"] = ["Authorization": "Bearer \(token)"] }
        return MCPJSON.string(["mcpServers": ["unireader": server]], pretty: true)
    }

    var body: some View {
        Form {
            serviceSection
            agentSection
            writesSection
            searchSection
            formulaSection
            listenSection
            tokenSection
            configSection
            clientsSection
            callsSection
        }
        .formStyle(.grouped)
    }

    // MARK: - 内置 Agent（ACP）

    /// 选预设 = 同时写命令与参数；选「自定义」不动现有值（接着在下面两个框里改）。
    private var agentPresetBinding: Binding<AgentConfig.Preset?> {
        Binding(
            get: { AgentConfig.preset(command: agentCommand, arguments: agentArguments) },
            set: { p in
                guard let p else { return }
                agentCommand = p.command
                agentArguments = p.arguments
            })
    }

    /// 代理设置按当前 Agent（预设或自定义）分别保存。
    private var agentProxySlot: String {
        AgentConfig.proxySlot(command: agentCommand, arguments: agentArguments)
    }

    private var agentProxyBinding: Binding<String> {
        Binding(
            get: { agentProxy },
            set: { value in
                agentProxy = value
                AgentConfig.setProxy(value, forSlot: agentProxySlot)
            })
    }

    /// Agent 面板启动哪条命令（`ACP-AGENT-PLAN.md`）。首批只接 Kimi（`kimi acp`）。
    private var agentSection: some View {
        Section {
            Picker(L("Agent"), selection: agentPresetBinding) {
                ForEach(AgentConfig.Preset.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                Text(L("Custom")).tag(AgentConfig.Preset?.none)
            }
            TextField(L("Command"), text: $agentCommand, prompt: Text(AgentConfig.defaultCommand))
            TextField(L("Arguments"), text: $agentArguments, prompt: Text(AgentConfig.defaultArguments))
            TextField(L("Proxy"), text: agentProxyBinding, prompt: Text("http://127.0.0.1:7890"))
            LabeledContent(L("Resolved")) {
                Text(agentResolved ?? L("Not found")).textSelection(.enabled)
            }
            Toggle(L("Load in the background at launch"),
                   isOn: Binding(get: { agentPanel.preloadAtLaunch }, set: { agentPanel.setPreloadAtLaunch($0) }))
        } header: {
            Text(L("Agent Panel"))
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("The Agent panel talks to a local agent over the Agent Client Protocol (ACP) and hands it this MCP service automatically. Install and sign in to the agent in Terminal yourself (Kimi: “kimi login”; Qwen Code: “qwen” then sign in; Antigravity: “agy login”). Proxy is saved per agent and sets HTTP_PROXY / HTTPS_PROXY / ALL_PROXY (loopback MCP traffic always bypasses it). Changes apply to new chats."))
                Text(L("With background loading on, each reading window starts the agent as soon as it has a workspace, so the Agent page is ready when you open it. The agent keeps running even if you never open the page."))
            }
        }
        .onAppear { agentProxy = AgentConfig.rawProxy(forSlot: agentProxySlot) }
        .onChange(of: agentProxySlot) { _, slot in agentProxy = AgentConfig.rawProxy(forSlot: slot) }
        .task(id: agentCommand) {
            agentResolved = try? await AgentConfig.resolveExecutable(AgentConfig.command)
        }
    }

    // MARK: - 写入

    private var writesSection: some View {
        Section {
            Toggle(L("Allow agents to write"), isOn: $allowWrites)
        } header: {
            Text(L("Writing"))
        } footer: {
            Text(L("Lets agents add and change bookmarks, text notes and highlights, delete highlights, text notes, bookmarks and image notes, rename documents and change their groups, create, rename, move and delete Markdown notes (deleted notes go to the system Trash), put PDF page images into notes, import PDFs, create workspaces and start OCR. Notes written by an agent are marked with a terminal icon. Annotations an agent deletes go to Recently Deleted and can be put back from File ▸ Recently Deleted."))
        }
    }

    // MARK: - 语义搜索（`SEARCH-PLAN.md §5`）

    @AppStorage(SemanticSearchSettings.enabledKey) private var semanticOn = false
    @AppStorage(SemanticSearchSettings.providerKey) private var semanticProvider = SemanticSearchSettings.Provider.default.rawValue
    @AppStorage(LocalEmbeddingModel.endpointKey) private var modelEndpoint = LocalEmbeddingModel.endpoints[0]
    @ObservedObject private var modelDownload = LocalModelDownloader.shared
    @AppStorage(SemanticSearchSettings.urlKey) private var semanticURL = ""
    @AppStorage(SemanticSearchSettings.modelKey) private var semanticModel = ""
    @AppStorage(SemanticSearchSettings.keepModelLoadedKey) private var keepModelLoaded = false
    @AppStorage(SemanticSearchSettings.modelIdleMinutesKey) private var modelIdleMinutes = SemanticSearchSettings.defaultIdleMinutes
    /// 本机模型此刻是否在内存里（随索引状态每 2 秒刷新）
    @State private var modelLoaded = false
    /// 密钥的界面镜像（本体在 Keychain）。
    @State private var semanticKey = ""
    @State private var indexStatus: String?

    private var searchSection: some View {
        Section {
            Toggle(L("Also search by meaning"), isOn: $semanticOn)
                .onChange(of: semanticOn) { _, on in
                    if !on { Task { await LocalEmbedding.shared.unload() } }
                    kickSearchIndex()
                }
            if semanticOn {
                Picker(L("Model"), selection: $semanticProvider) {
                    Text(L("On this Mac (downloaded model)")).tag(SemanticSearchSettings.Provider.local.rawValue)
                    Text(L("OpenAI-compatible API")).tag(SemanticSearchSettings.Provider.openai.rawValue)
                }
                .onChange(of: semanticProvider) { _, p in
                    if p == SemanticSearchSettings.Provider.openai.rawValue { Task { await LocalEmbedding.shared.unload() } }
                    kickSearchIndex()
                }
                if semanticProvider != SemanticSearchSettings.Provider.openai.rawValue {
                    localModelRows
                } else {
                    TextField(L("Address"), text: $semanticURL, prompt: Text(SemanticSearchSettings.defaultURL))
                        .textFieldStyle(.roundedBorder)
                    TextField(L("Model Name"), text: $semanticModel, prompt: Text(SemanticSearchSettings.defaultModel))
                        .textFieldStyle(.roundedBorder)
                    SecureField(L("API Key"), text: $semanticKey)
                        .textFieldStyle(.roundedBorder)
                        .onAppear { semanticKey = SemanticSearchSettings.apiKey }
                        .onChange(of: semanticKey) { _, v in SemanticSearchSettings.apiKey = v }
                }
            }
            LabeledContent {
                HStack(spacing: 8) {
                    Spacer(minLength: 8)
                    Text(indexStatus ?? L("Checking…")).lineLimit(2).multilineTextAlignment(.trailing)
                    Button(L("Show Indexed Content…")) { SearchIndexWindowController.show() }
                    Button(L("Rebuild Index")) {
                        Task {
                            await SearchService.rebuildOpenWorkspaces()
                            await refreshIndexStatus()
                        }
                    }
                }
            } label: {
                Text(L("Search Index"))
            }
            .task {
                // 页面开着就每 2 秒刷一次：建索引 / 算向量在后台跑，只在出现时算一次的话数字一直不动
                while !Task.isCancelled {
                    await refreshIndexStatus()
                    try? await Task.sleep(for: .seconds(2))
                }
            }
        } header: {
            Text(L("Search"))
        } footer: {
            Text(L("Agents search all PDFs, notes, annotations and exercises of a workspace with the search tool; the index is kept up to date by itself and stored outside the workspace. With search by meaning on, passages that say the same thing in other words are found too. The model on this Mac (Qwen3-Embedding-0.6B, downloaded once, about 1.2 GB) works offline and nothing leaves your Mac. With an OpenAI-compatible API (for example BAAI/bge-m3 on SiliconFlow) the text of your PDFs and notes is sent to that service."))
        }
    }

    // MARK: - 手写公式识别（`HANDWRITING-MATH-PLAN.md §9`）

    @AppStorage(FormulaRecognitionSettings.urlKey) private var formulaURL = ""
    @AppStorage(FormulaRecognitionSettings.modelKey) private var formulaModel = ""
    /// 密钥的界面镜像（本体在 Keychain）。
    @State private var formulaKey = ""

    private var formulaSection: some View {
        Section {
            TextField(L("Address"), text: $formulaURL, prompt: Text("https://…/v1"))
                .textFieldStyle(.roundedBorder)
            TextField(L("Model Name"), text: $formulaModel)
                .textFieldStyle(.roundedBorder)
            SecureField(L("API Key"), text: $formulaKey)
                .textFieldStyle(.roundedBorder)
                .onAppear { formulaKey = FormulaRecognitionSettings.apiKey }
                .onChange(of: formulaKey) { _, v in FormulaRecognitionSettings.apiKey = v }
        } header: {
            Text(L("Handwritten Formulas"))
        } footer: {
            Text(L("An OpenAI-compatible chat model that accepts images. Select handwriting with the lasso, then right-click › Recognize as Formula."))
        }
    }

    /// 本机模型：下载 / 进度 / 删除（`LocalEmbedding.swift`）。
    @ViewBuilder private var localModelRows: some View {
        Picker(L("Download From"), selection: $modelEndpoint) {
            Text("Hugging Face").tag(LocalEmbeddingModel.endpoints[0])
            Text(L("hf-mirror.com (mirror in China)")).tag(LocalEmbeddingModel.endpoints[1])
        }
        .disabled(isDownloading)
        LabeledContent {
            HStack(spacing: 8) {
                Spacer(minLength: 8)
                switch modelDownload.state {
                case .downloading(let done, let total):
                    ProgressView(value: Double(done), total: Double(max(total, 1))).frame(width: 120)
                    // 固定宽度、靠右：数字位数一变整行重排会抖
                    Text(byteText(done) + " / " + byteText(total)).monospacedDigit()
                        .frame(width: 150, alignment: .trailing)
                    Button(L("Cancel")) { modelDownload.cancel() }
                case .verifying:
                    ProgressView().controlSize(.small)
                    Text(L("Checking the download…"))
                case .failed(let msg):
                    Text(String(format: L("Download failed: %@"), msg)).lineLimit(3).multilineTextAlignment(.trailing)
                    Button(L("Retry Download")) { modelDownload.start() }
                case .idle:
                    if modelDownload.installed {
                        Text(L("Downloaded"))
                        Button(L("Delete")) { modelDownload.delete(); kickSearchIndex() }
                    } else {
                        Text(String(format: L("Not downloaded (%@)"), byteText(LocalEmbeddingModel.totalBytes)))
                        Button(L("Download")) { modelDownload.start() }
                    }
                }
            }
        } label: {
            Text(LocalEmbeddingModel.name)
        }
        .onAppear { modelDownload.refreshInstalled() }
        Toggle(L("Keep the model in memory"), isOn: $keepModelLoaded)
            .onChange(of: keepModelLoaded) { _, _ in Task { await LocalEmbedding.shared.settingsChanged() } }
        Picker(L("Unload When Idle For"), selection: $modelIdleMinutes) {
            ForEach(SemanticSearchSettings.idleMinuteChoices, id: \.self) { m in
                Text(String(format: L("%d min"), m)).tag(m)
            }
        }
        .disabled(keepModelLoaded)
        .onChange(of: modelIdleMinutes) { _, _ in Task { await LocalEmbedding.shared.settingsChanged() } }
        LabeledContent {
            HStack(spacing: 8) {
                Spacer(minLength: 8)
                Text(modelLoaded ? L("Loaded (about 1.2 GB)") : L("Not loaded"))
                Button(L("Unload Now")) {
                    Task {
                        await LocalEmbedding.shared.unload()
                        modelLoaded = false
                    }
                }
                .disabled(!modelLoaded)
            }
        } label: {
            Text(L("Model Memory"))
        }
        // 自己下好的文件放进这个文件夹、点「检查文件」就能用，不用再下载
        LabeledContent {
            HStack(spacing: 8) {
                Spacer(minLength: 8)
                Text(LocalEmbeddingModel.directory.path)
                    .lineLimit(2).truncationMode(.middle).multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
                Button(L("Show in Finder")) {
                    let dir = LocalEmbeddingModel.directory
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    NSWorkspace.shared.activateFileViewerSelecting([dir])
                }
                Button(L("Check Files")) { modelDownload.checkFolder() }
                    .disabled(isDownloading)
            }
        } label: {
            Text(L("Model Folder"))
        }
    }

    private var isDownloading: Bool {
        switch modelDownload.state { case .downloading, .verifying: return true; default: return false }
    }

    private func byteText(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

    private func kickSearchIndex() {
        Task {
            await SearchService.warmUpOpenWorkspaces()
            await refreshIndexStatus()
        }
    }

    private func refreshIndexStatus() async {
        indexStatus = await SearchService.status()
        modelLoaded = await LocalEmbedding.shared.isLoaded
    }

    // MARK: - 服务

    private var serviceSection: some View {
        Section {
            Toggle(L("Start MCP service on launch"), isOn: $autoStart)
                .onChange(of: autoStart) { _, on in
                    if on, !mcp.isRunning { mcp.start() }   // 打开即启，同平板服务
                }
            LabeledContent(L("Status")) {
                if mcp.isRunning {
                    // 所有接口模式：本机每个 IP 一行（Wi-Fi / 有线 / VPN 都能连）
                    Text(String(format: L("Running at %@"), mcp.endpointURLs.joined(separator: "\n")))
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                } else {
                    Text(L("Stopped"))
                }
            }
            HStack {
                Button(mcp.isRunning ? L("Stop") : L("Start")) {
                    if mcp.isRunning { mcp.stop() } else { mcp.start() }
                }
                if mcp.isRunning {
                    Button(L("Restart")) { mcp.restart() }
                }
            }
            if let err = mcp.lastError {
                Text(err).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text(L("Agent (MCP) Service"))
        } footer: {
            Text(L("Lets AI agents on this Mac (Claude Code, Codex, …) see what you are reading, open documents and read page text through the Model Context Protocol."))
        }
    }

    // MARK: - 监听

    private var listenSection: some View {
        Section {
            Picker(L("Listen on"), selection: $bindRaw) {
                Text(L("This Mac only (127.0.0.1)")).tag(MCPServer.Bind.loopback.rawValue)
                Text(L("All network interfaces")).tag(MCPServer.Bind.all.rawValue)
            }
            .onChange(of: bindRaw) { _, raw in
                // 🔴 所有接口模式必须有口令：切过去的那一刻没有就生成一个（方案 §4.6）
                if raw == MCPServer.Bind.all.rawValue, token == nil { token = MCPToken.regenerate() }
                restartIfRunning()
            }
            TextField(L("Port"), value: $port, format: .number.grouping(.never))
                .onSubmit { if portValid { restartIfRunning() } }
            if !portValid {
                Text(L("Port must be between 1024 and 65535.")).foregroundStyle(.red)
            } else {
                Text(L("Press Return to apply a port change.")).font(.callout)
            }
        } header: {
            Text(L("Network"))
        } footer: {
            if bind == .all {
                Text(L("Reachable from other machines on the local network over plain HTTP; the token travels in the clear, same as the tablet pairing code. A token is required in this mode. macOS may ask once whether to allow incoming connections."))
            } else {
                Text(L("Only programs running on this Mac can connect. A token is optional here."))
            }
        }
    }

    // MARK: - 口令

    private var tokenSection: some View {
        Section {
            if let token {
                LabeledContent(L("Token")) {
                    Text(token).font(.body.monospaced()).textSelection(.enabled)
                }
                HStack {
                    Button(L("Copy")) { copy(token) }
                    Button(L("Reset Token")) {
                        self.token = MCPToken.regenerate()
                        restartIfRunning()
                    }
                    Button(L("Remove Token")) {
                        MCPToken.remove()
                        self.token = nil
                        restartIfRunning()
                    }
                    .disabled(bind == .all)   // 所有接口模式下口令必有
                }
            } else {
                Text(L("No token set. Any program on this Mac can connect."))
                Button(L("Set Token")) {
                    token = MCPToken.regenerate()
                    restartIfRunning()
                }
            }
        } header: {
            Text(L("Token"))
        } footer: {
            Text(L("Clients must send it as “Authorization: Bearer <token>”. Changing or removing it restarts the service and disconnects current clients."))
        }
    }

    // MARK: - 客户端配置

    private var configSection: some View {
        Section {
            if bind == .all, net.addresses.count > 1 {
                Picker(L("Address in configuration"), selection: Binding(
                    get: { net.host(preferring: configHost) },
                    set: { configHost = $0 }
                )) {
                    ForEach(net.addresses, id: \.ip) { a in
                        Text("\(a.ip) — \(a.label)").tag(a.ip)
                    }
                }
            }
            snippetRow(L("Claude Code"), cliSnippet)
            snippetRow(L("Generic JSON (mcpServers)"), jsonSnippet)
        } header: {
            Text(L("Client Configuration"))
        } footer: {
            Text(L("Other clients need the same URL (and the token header, if set); see their documentation for the exact syntax."))
        }
    }

    @ViewBuilder private func snippetRow(_ title: String, _ snippet: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Button(L("Copy")) { copy(snippet) }
            }
            Text(snippet)
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 客户端 / 最近调用

    private var clientsSection: some View {
        Section {
            if mcp.clients.isEmpty {
                Text(L("No client connected.")).foregroundStyle(.primary)
            } else {
                ForEach(mcp.clients) { c in
                    LabeledContent(c.name.isEmpty ? "?" : c.name) {
                        Text("\(c.version) · MCP \(c.protocolVersion) · \(c.since.formatted(date: .omitted, time: .shortened))")
                    }
                }
            }
        } header: {
            Text(L("Connected Clients"))
        }
    }

    private var callsSection: some View {
        Section {
            if mcp.recentCalls.isEmpty {
                Text(L("No calls yet.")).foregroundStyle(.primary)
            } else {
                ForEach(mcp.recentCalls) { r in
                    LabeledContent {
                        Text(r.ok ? "\(r.ms) ms" : r.summary)
                            .foregroundStyle(r.ok ? Color.primary : Color.red)
                            .lineLimit(2)
                    } label: {
                        Text("\(r.at.formatted(date: .omitted, time: .standard)) · \(r.client) · \(r.what)")
                    }
                }
            }
        } header: {
            Text(L("Recent Calls"))
        }
    }

    // MARK: - 动作

    private func restartIfRunning() {
        if mcp.isRunning { mcp.restart() }
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}
