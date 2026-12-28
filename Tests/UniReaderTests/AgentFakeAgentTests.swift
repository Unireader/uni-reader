import ACPModel
import AppKit
import UniCore
import XCTest
@testable import UniReader

/// 对着一个假的 ACP Agent 进程走协议这一层（`ACP-AGENT-PLAN.md §4.0 / §4.0.1` 的三条「App 侧」，原写「待用户实测」）：
/// 假 Agent 是一段 Python（测试运行时写进临时目录、按 ACP 的一行一条 JSON-RPC 应答），跟 App 用同一套 `AgentConnection` / swift-acp。
/// - **权限卡片**：一轮回答里 Agent 发 `session/request_permission` → `AgentChat` 出卡（标题、选项）；点「允许」→ Agent 收到的
///   outcome 是 `selected` + 那个选项（它把收到的写回一句话里，测试据此核对）。
/// - **工具调用卡片**：`tool_call`（待执行）→ `tool_call_update`（完成 + 输出）→ 条目里那张卡的状态与输出跟着变。
/// - **会话回放**：`session/load` 时 Agent 先把整段历史用 `session/update` 推过来再回应答 → 重建出的条目序列对。
/// 对真的 Qwen Code / Claude Code 跑（各家字段会变）仍是人工那一条（分拣 D）。
@MainActor
final class AgentFakeAgentTests: XCTestCase {
    static let script = #"""
#!/usr/bin/python3
import json, sys

def send(o):
    sys.stdout.write(json.dumps(o, ensure_ascii=False) + "\n"); sys.stdout.flush()

def update(sid, u):
    send({"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": sid, "update": u}})

def text(t):
    return {"type": "text", "text": t}

def read():
    line = sys.stdin.readline()
    if not line:
        sys.exit(0)
    return json.loads(line)

pending = {}
while True:
    m = read()
    if "method" not in m:
        continue
    method, mid, p = m["method"], m.get("id"), m.get("params") or {}
    if mid is None:
        continue
    if method == "initialize":
        send({"jsonrpc": "2.0", "id": mid, "result": {"protocolVersion": 1, "agentCapabilities": {"loadSession": True}, "authMethods": []}})
    elif method == "session/new":
        send({"jsonrpc": "2.0", "id": mid, "result": {"sessionId": "fake-1"}})
    elif method == "session/list":
        send({"jsonrpc": "2.0", "id": mid, "result": {"sessions": [{"sessionId": "old-1", "cwd": ".", "title": "以前那段", "updatedAt": "2026-12-01T00:00:00Z"}]}})
    elif method == "session/prompt":
        sid = p["sessionId"]
        said = "".join(b.get("text", "") for b in p.get("prompt", []) if b.get("type") == "text")
        update(sid, {"sessionUpdate": "agent_message_chunk", "content": text("收到：" + said.split("\n")[0])})
        update(sid, {"sessionUpdate": "tool_call", "toolCallId": "t1", "title": "读取笔记", "kind": "read", "status": "pending", "rawInput": {"path": "a.md"}})
        send({"jsonrpc": "2.0", "id": 900, "method": "session/request_permission", "params": {
            "sessionId": sid, "toolCall": {"toolCallId": "t1", "title": "读取笔记", "rawInput": {"path": "a.md"}},
            "options": [{"optionId": "allow", "name": "允许一次", "kind": "allow_once"}, {"optionId": "reject", "name": "拒绝", "kind": "reject_once"}]}})
        while True:
            r = read()
            if r.get("id") == 900 and "method" not in r:
                break
        outcome = (r.get("result") or {}).get("outcome") or {}
        update(sid, {"sessionUpdate": "tool_call_update", "toolCallId": "t1", "status": "completed",
                     "content": [{"type": "content", "content": text("笔记内容 42")}]})
        update(sid, {"sessionUpdate": "agent_message_chunk", "content": text("权限结果：%s/%s" % (outcome.get("outcome"), outcome.get("optionId")))})
        send({"jsonrpc": "2.0", "id": mid, "result": {"stopReason": "end_turn"}})
    elif method == "session/load":
        sid = p["sessionId"]
        update(sid, {"sessionUpdate": "user_message_chunk", "content": text("以前的问题")})
        update(sid, {"sessionUpdate": "agent_message_chunk", "content": text("以前的回答")})
        update(sid, {"sessionUpdate": "tool_call", "toolCallId": "t9", "title": "以前的工具", "status": "completed"})
        send({"jsonrpc": "2.0", "id": mid, "result": {}})
    else:
        send({"jsonrpc": "2.0", "id": mid, "result": {}})
"""#

    private func spin(until cond: () -> Bool, timeout: TimeInterval = 15) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while !cond(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return cond()
    }

    func testPermissionToolCallAndReplayAgainstAFakeAgent() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fake-acp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let exe = dir.appendingPathComponent("fake-agent.py")
        try Self.script.write(to: exe, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        let chat = AgentChat(cwd: dir, launch: AgentConfig.Launch(command: exe.path, arguments: []))
        defer { chat.teardown() }

        chat.start()
        XCTAssertTrue(spin { chat.sessionId == "fake-1" && chat.phase == .idle }, "握手、建会话（phase = \(chat.phase)）")

        // 权限卡片 + 工具调用卡片
        chat.send("请读一下笔记")
        XCTAssertTrue(spin { !chat.permissions.isEmpty }, "Agent 要批准：出卡")
        let ask = try XCTUnwrap(chat.permissions.first)
        XCTAssertTrue(ask.title.contains("读取笔记"), "卡片标题是那个工具（\(ask.title)）")
        XCTAssertEqual(ask.options.map(\.name), ["允许一次", "拒绝"], "卡片上是 Agent 给的选项")
        func tool() -> AgentToolCall? {
            chat.items.lazy.compactMap { if case .tool(let t) = $0.kind, t.callId == "t1" { return t } else { return nil } }.first
        }
        XCTAssertEqual(tool()?.status, .pending, "批准之前：工具卡片是待执行")
        chat.answer(ask, optionId: "allow")
        XCTAssertTrue(spin { chat.phase == .idle && tool()?.status == .completed }, "点「允许」后这一轮答完")
        XCTAssertTrue(chat.permissions.isEmpty, "卡片收起")
        XCTAssertTrue(tool()?.output.contains("笔记内容 42") == true, "工具卡片：完成、带上输出（\(tool()?.output ?? "-")）")
        let agentTexts = chat.items.compactMap { if case .agent(let s) = $0.kind { return s } else { return nil } }
        XCTAssertTrue(agentTexts.contains { $0.contains("收到：请读一下笔记") }, "Agent 的话进了条目（\(agentTexts)）")
        XCTAssertTrue(agentTexts.contains { $0.contains("权限结果：selected/allow") }, "Agent 收到的 outcome 是 selected + allow（\(agentTexts)）")

        // 会话回放
        let info = try JSONDecoder().decode(SessionInfo.self, from: Data(#"{"sessionId":"old-1","cwd":".","title":"以前那段"}"#.utf8))
        chat.load(info)
        XCTAssertTrue(spin { chat.sessionId == "old-1" && chat.phase == .idle }, "回放完成")
        let replay = chat.items.map { item -> String in
            switch item.kind {
            case .user(let s, _, _): return "用户:" + s
            case .agent(let s): return "Agent:" + s
            case .tool(let t): return "工具:" + t.title
            default: return "其它"
            }
        }
        XCTAssertEqual(replay, ["用户:以前的问题", "Agent:以前的回答", "工具:以前的工具"], "回放重建出的条目序列")
    }

    /// 后台标签里回答、切过去内容齐（`NATIVE-TABS-PLAN.md` §10.5.1 第 4 条，原写「待用户实测」；草稿那一半见 `AgentComposerDraftTests`）：
    /// 同一段对话两个标签各一份视图；Agent 推来回答时眼前那份当场出条目，后台那份不刷（只记一笔）；切过去（`catchUp`）后条目与眼前那份一样。
    func testBackgroundTabCatchesUpWhenShown() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fake-acp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let exe = dir.appendingPathComponent("fake-agent.py")
        try Self.script.write(to: exe, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        let chat = AgentChat(cwd: dir, launch: AgentConfig.Launch(command: exe.path, arguments: []))
        defer { chat.teardown() }
        func host(_ v: NSView, hidden: Bool) -> (NSWindow, NSView) {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            let box = NSView(frame: w.contentView!.bounds)
            box.isHidden = hidden   // 后台标签：看不见（同 Inspector 不在 Agent 页 / 标签不在前面）
            w.contentView?.addSubview(box)
            v.frame = box.bounds
            box.addSubview(v)
            return (w, box)
        }
        let front = AgentChatNSView(chat: chat, workspaceName: "测试"), back = AgentChatNSView(chat: chat, workspaceName: "测试")
        let (wf, _) = host(front, hidden: false), (wb, backBox) = host(back, hidden: true)
        defer { wf.close(); wb.close() }
        XCTAssertTrue(spin { chat.sessionId == "fake-1" && chat.phase == .idle }, "握手、建会话")
        for t in ["第一段回答。", "第二段回答。"] {
            chat.apply(.agentMessageChunk(.text(TextContent(text: t))))
            chat.apply(.toolCall(try JSONDecoder().decode(ToolCallUpdate.self, from: Data(#"{"toolCallId":"\#(t)","title":"查找","status":"completed"}"#.utf8))))
        }
        XCTAssertTrue(spin(until: { front.selfTestShownItemIDs.count == chat.items.count }, timeout: 3), "眼前那份：当场出条目（\(front.selfTestShownItemIDs.count)/\(chat.items.count)）")
        XCTAssertTrue(back.selfTestShownItemIDs.isEmpty && back.selfTestRefreshSkipped, "后台那份：不刷，只记一笔")
        backBox.isHidden = false
        back.catchUp()
        _ = spin(until: { back.selfTestShownItemIDs.count == chat.items.count }, timeout: 3)
        XCTAssertEqual(back.selfTestShownItemIDs, front.selfTestShownItemIDs, "切过去：条目与眼前那份一样")
        XCTAssertFalse(back.selfTestRefreshSkipped)
    }

    /// 模拟 `agy acp` 实测线格式（`ACP-AGENT-PLAN.md §4.0.2`）：
    /// - 预设 `.agy`（`agy` / `acp` / `"Antigravity"`）与 `accept-edits` 模式文案；
    /// - `session/new` 同时给 `modes` 与 `configOptions`（`model` / `thought_level` / `mode`）→ 配置菜单不重复列 `mode`；
    /// - `session/request_permission` 用字符串 JSON-RPC `id`；
    /// - `tool_call_update` 只把结果放在 `rawOutput`（无 `content`）→ 卡片能看到排好版的输出。
    static let agyLikeScript = #"""
#!/usr/bin/python3
import json, sys

def send(o):
    sys.stdout.write(json.dumps(o, ensure_ascii=False) + "\n"); sys.stdout.flush()

def update(sid, u):
    send({"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": sid, "update": u}})

def read():
    line = sys.stdin.readline()
    if not line:
        sys.exit(0)
    return json.loads(line)

modes = [
    {"id": "default", "name": "Default", "description": "Ask first."},
    {"id": "accept-edits", "name": "Accept edits", "description": "Approve edits."},
    {"id": "auto", "name": "Auto", "description": "Approve safe actions."},
    {"id": "plan", "name": "Plan", "description": "Plan only."},
]
def configs(model="gemini-4-neon", level="high", mode="default"):
    return [
        {"id": "model", "name": "Model", "category": "model", "type": "select", "currentValue": model,
         "options": [{"value": "gemini-4-neon", "name": "Gemini Neon"}, {"value": "gemini-helium", "name": "Gemini Helium"}]},
        {"id": "thought_level", "name": "Thinking Level", "category": "thought_level", "type": "select", "currentValue": level,
         "options": [{"value": "low", "name": "Low"}, {"value": "high", "name": "High"}]},
        {"id": "mode", "name": "Mode", "category": "mode", "type": "select", "currentValue": mode,
         "options": [{"value": m["id"], "name": m["name"]} for m in modes]},
    ]

cur_model, cur_level, cur_mode = "gemini-4-neon", "high", "default"
while True:
    m = read()
    if "method" not in m or m.get("id") is None:
        continue
    method, mid, p = m["method"], m["id"], m.get("params") or {}
    if method == "initialize":
        send({"jsonrpc": "2.0", "id": mid, "result": {
            "protocolVersion": 1,
            "agentCapabilities": {"loadSession": True, "promptCapabilities": {"image": True}, "mcpCapabilities": {"http": True}, "sessionCapabilities": {"list": {}}},
            "agentInfo": {"name": "Antigravity ACP Server", "version": "1.6.4"}, "authMethods": []}})
    elif method == "session/new":
        send({"jsonrpc": "2.0", "id": mid, "result": {
            "sessionId": "agy-1", "modes": {"currentModeId": cur_mode, "availableModes": modes},
            "configOptions": configs(cur_model, cur_level, cur_mode)}})
    elif method == "session/set_mode":
        cur_mode = p.get("modeId", cur_mode)
        send({"jsonrpc": "2.0", "id": mid, "result": {}})
    elif method == "session/set_config_option":
        cid, val = p.get("configId"), p.get("value")
        if cid == "model": cur_model = val
        elif cid == "thought_level": cur_level = val
        elif cid == "mode": cur_mode = val
        send({"jsonrpc": "2.0", "id": mid, "result": {"configOptions": configs(cur_model, cur_level, cur_mode)}})
    elif method == "session/prompt":
        sid = p["sessionId"]
        update(sid, {"sessionUpdate": "tool_call", "toolCallId": "c1", "title": "MCP Tool probe_ping", "kind": "execute",
                     "status": "in_progress", "rawInput": {"ToolName": "probe_ping"}})
        send({"jsonrpc": "2.0", "id": "1", "method": "session/request_permission", "params": {
            "sessionId": sid,
            "toolCall": {"toolCallId": "c1", "title": "MCP Tool probe_ping", "kind": "execute", "status": "pending", "rawInput": {"ToolName": "probe_ping"}},
            "options": [{"optionId": "allow", "name": "Allow", "kind": "allow_once"}, {"optionId": "deny", "name": "Deny", "kind": "reject_once"}]}})
        while True:
            r = read()
            if r.get("id") == "1" and "method" not in r:
                break
        update(sid, {"sessionUpdate": "tool_call_update", "toolCallId": "c1", "status": "completed", "kind": "execute",
                     "title": "MCP Tool probe_ping", "rawOutput": "{\"reply\":\"pong\",\"num\":42}"})
        update(sid, {"sessionUpdate": "usage_update", "used": 1024, "size": 1048576})
        update(sid, {"sessionUpdate": "session_info_update", "title": "Ping test"})
        update(sid, {"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": "Done: 42"}})
        send({"jsonrpc": "2.0", "id": mid, "result": {"stopReason": "end_turn"}})
    else:
        send({"jsonrpc": "2.0", "id": mid, "result": {}})
"""#

    func testAgyPresetModesRawOutputAndConfigMenu() throws {
        // 预设与模式文案
        XCTAssertEqual(AgentConfig.Preset.agy.command, "agy")
        XCTAssertEqual(AgentConfig.Preset.agy.arguments, "acp")
        XCTAssertEqual(AgentConfig.Preset.agy.title, "Antigravity")
        XCTAssertEqual(AgentConfig.preset(command: "agy", arguments: "acp"), .agy)
        XCTAssertEqual(AgentConfig.Launch(command: "agy", arguments: ["acp"]).displayName, "Agy")
        let accept = AgentMenus.modeInfo(ModeInfo(id: "accept-edits", name: "Accept edits", description: nil))
        XCTAssertEqual(accept.name, L("Approve Edits"))
        XCTAssertEqual(accept.icon, "pencil.line")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fake-agy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let exe = dir.appendingPathComponent("fake-agy.py")
        try Self.agyLikeScript.write(to: exe, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        let chat = AgentChat(cwd: dir, launch: AgentConfig.Launch(command: exe.path, arguments: []))
        defer { chat.teardown() }

        let composer = AgentComposerView(chat: chat)
        chat.start()
        XCTAssertTrue(spin { chat.sessionId == "agy-1" && chat.phase == .idle }, "agy 握手、建会话（phase = \(chat.phase)）")
        composer.refresh()
        let configTitles = composer.selfTestConfigMenu?.items.map(\.title) ?? []
        XCTAssertTrue(configTitles.contains("Model") && configTitles.contains("Thinking Level"), "配置菜单含模型与思考强度（\(configTitles)）")
        XCTAssertFalse(configTitles.contains("Mode"), "左侧已有模式菜单时配置菜单不重复列 Mode（\(configTitles)）")
        let modeTitles = composer.selfTestModeMenu?.items.map(\.title) ?? []
        XCTAssertTrue(modeTitles.contains(L("Approve Edits")), "accept-edits 映射到「Approve Edits」（\(modeTitles)）")

        // 字符串权限请求 id + rawOutput 兜底输出
        chat.send("ping")
        XCTAssertTrue(spin { !chat.permissions.isEmpty }, "字符串 id 的权限请求也能出卡")
        chat.answer(try XCTUnwrap(chat.permissions.first), optionId: "allow")
        XCTAssertTrue(spin { chat.phase == .idle && chat.title == "Ping test" }, "答完并收到标题与用量")
        let tool = chat.items.compactMap { if case .tool(let t) = $0.kind, t.callId == "c1" { return t } else { return nil } }.first
        XCTAssertEqual(tool?.status, .completed)
        XCTAssertTrue(tool?.output.contains("\"reply\" : \"pong\"") == true && tool?.output.contains("\"num\" : 42") == true,
                      "只有 rawOutput 没有 content 时，工具卡片也能展示排版后的结果（\(tool?.output ?? "-")）")
        XCTAssertEqual(chat.usage?.used, 1024)

        // config_option_update 改 mode 时同步 currentMode
        chat.setConfig("mode", value: "accept-edits")
        XCTAssertTrue(spin { chat.currentMode == "accept-edits" }, "配置项里的 mode 变更同步到 currentMode")
    }

    /// 代理设置按 Agent 分别保存（`AgentConfig.proxiesKey`），并自动迁移旧全局键 `agentProxy`。
    func testProxySavedPerAgentAndMigratesLegacyKey() throws {
        let suite = "AgentProxyPerAgentTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        // 模拟旧全局 agentProxy，在当前选中的是 agy 时只迁到 agy 名下，不污染 kimi / custom
        defaults.set("agy", forKey: AgentConfig.commandKey)
        defaults.set("acp", forKey: AgentConfig.argumentsKey)
        defaults.set("127.0.0.1:1087", forKey: "agentProxy")
        XCTAssertEqual(AgentConfig.proxy(forCommand: "agy", arguments: ["acp"], defaults: defaults), "http://127.0.0.1:1087")
        XCTAssertEqual(AgentConfig.proxy(forCommand: "kimi", arguments: ["acp"], defaults: defaults), "")
        XCTAssertNil(defaults.string(forKey: "agentProxy"), "迁移后移除旧全局键")

        // 各 Agent 各自读写互不影响
        AgentConfig.setProxy("http://127.0.0.1:7890", forSlot: "claude", defaults: defaults)
        AgentConfig.setProxy("socks5://127.0.0.1:1080", forSlot: "custom", defaults: defaults)
        XCTAssertEqual(AgentConfig.proxy(forCommand: "agy", arguments: ["acp"], defaults: defaults), "http://127.0.0.1:1087")
        XCTAssertEqual(AgentConfig.proxy(forCommand: "claude-agent-acp", arguments: [], defaults: defaults), "http://127.0.0.1:7890")
        XCTAssertEqual(AgentConfig.proxy(forCommand: "/usr/local/bin/my-agent", arguments: ["--acp"], defaults: defaults), "socks5://127.0.0.1:1080")
        XCTAssertEqual(AgentConfig.proxy(forCommand: "kimi", arguments: ["acp"], defaults: defaults), "")
        AgentConfig.setProxy("", forSlot: "claude", defaults: defaults)
        XCTAssertEqual(AgentConfig.proxy(forCommand: "claude-agent-acp", arguments: [], defaults: defaults), "")
        XCTAssertEqual(AgentConfig.proxy(forCommand: "agy", arguments: ["acp"], defaults: defaults), "http://127.0.0.1:1087")
    }

    /// 代理设置（`AgentConfig.proxiesKey`）：规范化、合并 `NO_PROXY`、以及真正传进 ACP 子进程环境。
    func testProxyEnvironmentPassedToSubprocess() throws {
        XCTAssertEqual(AgentConfig.normalizedProxy("  "), "")
        XCTAssertEqual(AgentConfig.normalizedProxy("127.0.0.1:1087"), "http://127.0.0.1:1087")
        XCTAssertEqual(AgentConfig.normalizedProxy("\"http://127.0.0.1:1087\""), "http://127.0.0.1:1087")
        XCTAssertEqual(AgentConfig.normalizedProxy("socks5://127.0.0.1:1080"), "socks5://127.0.0.1:1080")
        XCTAssertNil(AgentConfig.proxyEnvironment(""))
        let env = try XCTUnwrap(AgentConfig.proxyEnvironment("127.0.0.1:1087", shellEnv: ["NO_PROXY": "corp.local,localhost"]))
        XCTAssertEqual(env["HTTP_PROXY"], "http://127.0.0.1:1087")
        XCTAssertEqual(env["HTTPS_PROXY"], "http://127.0.0.1:1087")
        XCTAssertEqual(env["ALL_PROXY"], "http://127.0.0.1:1087")
        XCTAssertEqual(env["https_proxy"], "http://127.0.0.1:1087")
        XCTAssertEqual(env["NO_PROXY"], "corp.local,localhost,127.0.0.1,::1")

        let script = #"""
#!/usr/bin/python3
import json, os, sys
def send(o): sys.stdout.write(json.dumps(o) + "\n"); sys.stdout.flush()
while True:
    line = sys.stdin.readline()
    if not line: sys.exit(0)
    m = json.loads(line)
    if "method" not in m or m.get("id") is None: continue
    method, mid, p = m["method"], m["id"], m.get("params") or {}
    if method == "initialize":
        send({"jsonrpc": "2.0", "id": mid, "result": {"protocolVersion": 1, "agentCapabilities": {}, "authMethods": []}})
    elif method == "session/new":
        send({"jsonrpc": "2.0", "id": mid, "result": {"sessionId": "env-1"}})
    elif method == "session/prompt":
        summary = "HTTP=%s|HTTPS=%s|ALL=%s|NO=%s" % (
            os.environ.get("HTTP_PROXY", ""), os.environ.get("HTTPS_PROXY", ""),
            os.environ.get("ALL_PROXY", ""), os.environ.get("NO_PROXY", ""))
        send({"jsonrpc": "2.0", "method": "session/update", "params": {
            "sessionId": p["sessionId"], "update": {"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": summary}}}})
        send({"jsonrpc": "2.0", "id": mid, "result": {"stopReason": "end_turn"}})
    else:
        send({"jsonrpc": "2.0", "id": mid, "result": {}})
"""#
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fake-proxy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let exe = dir.appendingPathComponent("fake-env.py")
        try script.write(to: exe, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        let chat = AgentChat(cwd: dir, launch: AgentConfig.Launch(command: exe.path, arguments: [], proxy: "127.0.0.1:1087"))
        defer { chat.teardown() }
        chat.start()
        XCTAssertTrue(spin { chat.sessionId == "env-1" && chat.phase == .idle }, "带代理的子进程握手建会话")
        chat.send("check env")
        XCTAssertTrue(spin { chat.phase == .idle && chat.items.contains { if case .agent = $0.kind { return true } else { return false } } }, "拿到子进程环境回显")
        let reply = chat.items.compactMap { if case .agent(let s) = $0.kind { return s } else { return nil } }.joined()
        XCTAssertTrue(reply.contains("HTTP=http://127.0.0.1:1087|HTTPS=http://127.0.0.1:1087|ALL=http://127.0.0.1:1087|"), "子进程收到代理环境变量（\(reply)）")
        XCTAssertTrue(reply.contains("127.0.0.1") && reply.contains("localhost"), "子进程收到 NO_PROXY 回环豁免（\(reply)）")
    }
}
