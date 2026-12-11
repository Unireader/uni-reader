import ACPModel
import AppKit
import XCTest
import UniCore
@testable import UniReader

/// Agent 一边生成工具参数、一边把参数推过来时（`TODO.md`「真 Bug」第二、第四条）。推送的样子照 Kimi（`kimi acp`）的实现：
/// 从它的程序里抽出来的 `toolCallLazyCreateToSessionUpdate` / `toolCallDeltaToSessionUpdate` / `toolCallStartedUpgradeToSessionUpdate`
/// / `toolResultToSessionUpdate`（2026-12-11 看的版本）：
/// 1. 参数的第一段到了：`tool_call`，`status: "pending"`，标题是工具名，`content` 是这一段参数文字，**没有 `rawInput`**；
/// 2. 之后每来一段（模型每吐一小段，**不合并**）：`tool_call_update`，`status: "in_progress"`，`content` 是**到目前为止的全部参数**；
/// 3. 参数齐了、工具真的开跑：`tool_call_update`，`status: "in_progress"`，**带上 `rawInput`**（解析好的参数），标题换成说明（没有就还是工具名）；
/// 4. 工具跑完：`tool_call_update`，`completed` / `failed`。
///
/// - 第四条（显示）：第 2 步那段时间模型还在写参数、工具根本没开跑（2026-09-21 查过一次：转圈 68 秒，工具本身只跑了 0.46 秒），
///   卡片却和第 3 步「正在执行」一模一样。
/// - 第二条（卡住）：`import_exercises` 这种参数很长的调用（Kimi 会话日志里一次约 30KB），第 2 步要推几千条、后面每条几十 KB，
///   用户报「Agent 面板卡住、拖窗口 / Inspector 不跟随」= 主线程被占住。这里用假 Agent 按这个节奏推，量主线程最长卡了多久。
@MainActor
final class AgentToolArgsStreamTests: XCTestCase {
    private func spin(until cond: () -> Bool, timeout: TimeInterval = 15) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while !cond(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return cond()
    }

    private func makeAgent(_ script: String) throws -> (URL, AgentChat) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fake-acp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let exe = dir.appendingPathComponent("fake-agent.py")
        try script.write(to: exe, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        return (dir, AgentChat(cwd: dir, launch: AgentConfig.Launch(command: exe.path, arguments: [])))
    }

    private func host(_ v: NSView) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        v.frame = w.contentView!.bounds
        w.contentView?.addSubview(v)
        return w
    }

    private func toolItem(_ chat: AgentChat, _ id: String) -> AgentItem? {
        chat.items.first { if case .tool(let t) = $0.kind { return t.callId == id } else { return false } }
    }

    /// 卡片上用户看得到的状态：左边的状态标记（转圈 / 哪个图标）+ 标题行上的字；折叠里的工具输出不算。
    private func cardLook(_ view: NSView) -> String {
        var parts: [String] = []
        func walk(_ v: NSView) {
            if v is AgentToolOutputView { return }
            switch v {
            case let p as NSProgressIndicator: parts.append(p.isHidden ? "" : "转圈")
            case let i as NSImageView: parts.append("图标:\(i.image?.accessibilityDescription ?? "-")·\(i.contentTintColor?.description ?? "")")
            case let t as NSTextField: parts.append("字:\(t.stringValue)")
            default: break
            }
            v.subviews.forEach(walk)
        }
        walk(view)
        return parts.filter { !$0.isEmpty }.joined(separator: " | ")
    }

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    private static func jsonString(_ s: String) -> String {
        String(data: try! JSONSerialization.data(withJSONObject: [s], options: [.fragmentsAllowed]), encoding: .utf8)!
            .dropFirst().dropLast().description
    }

    // MARK: - 第四条：还在写参数时显示成「正在执行」

    func testArgsStillStreamingDoesNotLookLikeRunning() throws {
        let (dir, chat) = try makeAgent(AgentFakeAgentTests.script)
        defer { chat.teardown(); try? FileManager.default.removeItem(at: dir) }
        let view = AgentChatNSView(chat: chat, workspaceName: "测试")
        let win = host(view)
        defer { win.close() }
        XCTAssertTrue(spin { chat.sessionId == "fake-1" && chat.phase == .idle }, "握手、建会话")

        let id = "turn-1:call-1", name = "import_exercises"
        let args = #"{"exercises":[{"stem":"第一题","answer":"A"},{"stem":"第二题","answer":"B"}]}"#
        let cut = args.index(args.startIndex, offsetBy: 20)
        // 1. 参数第一段（pending，没有 rawInput）
        chat.apply(.toolCall(try decode(ToolCallUpdate.self,
            #"{"toolCallId":"\#(id)","title":"\#(name)","kind":"other","status":"pending","content":[{"type":"content","content":{"type":"text","text":\#(Self.jsonString(String(args[..<cut])))}}]}"#)))
        // 2. 后面每段带到目前为止的全部参数（in_progress，没有 rawInput）
        chat.apply(.toolCallUpdate(try decode(ToolCallUpdateDetails.self,
            #"{"toolCallId":"\#(id)","status":"in_progress","content":[{"type":"content","content":{"type":"text","text":\#(Self.jsonString(args))}}]}"#)))
        let item = try XCTUnwrap(toolItem(chat, id))
        if case .tool(let t) = item.kind { XCTAssertFalse(t.argsReady, "还没有 rawInput：参数还在写") }
        XCTAssertTrue(spin(until: { view.selfTestItemView(item.id) != nil }, timeout: 3), "卡片建好了")
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let writing = cardLook(try XCTUnwrap(view.selfTestItemView(item.id)))

        // 3. 参数齐了、工具开跑（in_progress，带 rawInput）
        chat.apply(.toolCallUpdate(try decode(ToolCallUpdateDetails.self,
            #"{"toolCallId":"\#(id)","title":"\#(name)","kind":"other","status":"in_progress","rawInput":\#(args),"content":[{"type":"content","content":{"type":"text","text":\#(Self.jsonString(args))}}]}"#)))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let running = cardLook(try XCTUnwrap(view.selfTestItemView(item.id)))
        if case .tool(let t)? = toolItem(chat, id)?.kind { XCTAssertTrue(t.argsReady, "带上 rawInput：参数齐了") }
        XCTAssertTrue(running.hasPrefix("转圈"), "工具真的在跑：转圈（\(running)）")
        XCTAssertTrue(writing.contains(L("Preparing arguments")), "写参数时：写明正在准备参数（\(writing)）")

        print("[AgentToolArgsStream] 写参数时：\(writing)\n[AgentToolArgsStream] 执行时：\(running)")
        XCTAssertNotEqual(writing, running,
                          "模型还在写参数（没有 rawInput）和工具真的在跑，卡片上应当看得出区别（写参数时：\(writing)；执行时：\(running)）")
    }

    // MARK: - 第二条：长参数一路推过来时主线程被占住

    /// 假 Kimi：收到一句话就调一次 `import_exercises`，参数约 `ARGS_CHARS` 个字（Kimi 会话日志里 489 次 `import_exercises`：中位数约 1900 字，最长 24169 字），每 `PART` 个字推一次（带到目前为止的全部参数），
    /// 每秒 `RATE` 次（Kimi 输出约 300 token/s，2026-09-21 那次 20378 token 用了 68 秒）。推完回一句「发完用时 X 秒」再结束这一轮。
    static let kimiLikeScript = #"""
#!/usr/bin/python3
import json, sys, time

ARGS_CHARS, PART, RATE = 24000, 4, 300

def send(o):
    sys.stdout.write(json.dumps(o, ensure_ascii=False) + "\n"); sys.stdout.flush()

def update(sid, u):
    send({"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": sid, "update": u}})

def text(t):
    return {"type": "content", "content": {"type": "text", "text": t}}

def read():
    line = sys.stdin.readline()
    if not line:
        sys.exit(0)
    return json.loads(line)

exercises, n = [], 0
while len(json.dumps({"exercises": exercises}, ensure_ascii=False)) < ARGS_CHARS:
    n += 1
    exercises.append({"kind": "choice", "stem": "第%d题：下列关于进程调度的说法中，正确的是哪一项？请说明理由。" % n,
                      "options": ["先来先服务对短作业不利", "时间片越短越好", "优先级调度不会饥饿", "多级反馈队列只能用于批处理"],
                      "answer": "A", "explanation": "先来先服务按到达顺序执行，长作业在前时短作业要等很久。"})
args_obj = {"exercises": exercises}
args = json.dumps(args_obj, ensure_ascii=False)

while True:
    m = read()
    if "method" not in m or m.get("id") is None:
        continue
    method, mid, p = m["method"], m["id"], m.get("params") or {}
    if method == "initialize":
        send({"jsonrpc": "2.0", "id": mid, "result": {"protocolVersion": 1, "agentCapabilities": {}, "authMethods": []}})
    elif method == "session/new":
        send({"jsonrpc": "2.0", "id": mid, "result": {"sessionId": "kimi-like"}})
    elif method == "session/prompt":
        sid, tid = p["sessionId"], "turn-1:call-1"
        start = time.time()
        parts = [args[i:i + PART] for i in range(0, len(args), PART)]
        update(sid, {"sessionUpdate": "tool_call", "toolCallId": tid, "title": "import_exercises", "kind": "other",
                     "status": "pending", "content": [text(parts[0])]})
        acc = parts[0]
        for k, part in enumerate(parts[1:], 1):
            acc += part
            update(sid, {"sessionUpdate": "tool_call_update", "toolCallId": tid, "status": "in_progress", "content": [text(acc)]})
            target = start + k / RATE
            delay = target - time.time()
            if delay > 0:
                time.sleep(delay)
        update(sid, {"sessionUpdate": "tool_call_update", "toolCallId": tid, "title": "import_exercises", "kind": "other",
                     "status": "in_progress", "rawInput": args_obj, "content": [text(args)]})
        update(sid, {"sessionUpdate": "tool_call_update", "toolCallId": tid, "status": "completed",
                     "content": [text('{"imported": %d}' % len(exercises))], "rawOutput": {"imported": len(exercises)}})
        update(sid, {"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": "发完用时 %.2f 秒，%d 段" % (time.time() - start, len(parts))}})
        send({"jsonrpc": "2.0", "id": mid, "result": {"stopReason": "end_turn"}})
    else:
        send({"jsonrpc": "2.0", "id": mid, "result": {}})
"""#

    /// 主线程用掉的 CPU 秒数（只能在主线程上调：`mach_thread_self()` 取的是当前线程）。
    private static func mainThreadCPU() -> Double {
        var info = thread_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
        let port = mach_thread_self()
        defer { mach_port_deallocate(mach_task_self_, port) }
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { thread_info(port, thread_flavor_t(THREAD_BASIC_INFO), $0, &count) }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        return Double(info.user_time.seconds + info.system_time.seconds)
            + Double(info.user_time.microseconds + info.system_time.microseconds) / 1e6
    }

    /// 整个进程用掉的 CPU 秒数。
    private static func processCPU() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }

    func testLongArgsStreamKeepsMainThreadResponsive() throws {
        let (dir, chat) = try makeAgent(Self.kimiLikeScript)
        defer { chat.teardown(); try? FileManager.default.removeItem(at: dir) }
        let view = AgentChatNSView(chat: chat, workspaceName: "测试")
        let win = host(view)
        defer { win.close() }
        XCTAssertTrue(spin { chat.sessionId == "kimi-like" && chat.phase == .idle }, "握手、建会话")

        // 主线程心跳：每 10ms 一次，记两次之间最长隔了多久（= 这段时间里拖窗口、点按钮都没反应）
        var last = CACurrentMediaTime(), worst = 0.0, stalls = 0
        let beat = Timer(timeInterval: 0.01, repeats: true) { _ in
            let now = CACurrentMediaTime()
            let gap = now - last
            worst = max(worst, gap)
            if gap > 0.1 { stalls += 1 }
            last = now
        }
        RunLoop.main.add(beat, forMode: .common)
        defer { beat.invalidate() }

        let t0 = CACurrentMediaTime()
        let main0 = Self.mainThreadCPU(), proc0 = Self.processCPU()
        last = t0
        chat.send("导入这一批题")
        XCTAssertTrue(spin(until: { chat.phase == .idle && self.toolItem(chat, "turn-1:call-1") != nil }, timeout: 120), "这一轮答完")
        let total = CACurrentMediaTime() - t0
        let mainCPU = Self.mainThreadCPU() - main0, otherCPU = Self.processCPU() - proc0 - mainCPU
        let sent = chat.items.compactMap { if case .agent(let s) = $0.kind { return s } else { return nil } }.joined()
        let agentSecs = sent.range(of: #"\d+\.\d+"#, options: .regularExpression).flatMap { Double(sent[$0]) } ?? 0

        print(String(format: "[AgentToolArgsStream] Agent 发完 %.2f 秒（%@）；App 处理完 %.2f 秒，落后 %.2f 秒；主线程最长卡 %.0f ms，超过 100ms 的 %d 次；主线程占用 %.1f 秒（%.0f%%），其余线程 %.1f 秒",
                     agentSecs, sent, total, total - agentSecs, worst * 1000, stalls, mainCPU, mainCPU / total * 100, otherCPU))
        XCTAssertLessThan(worst, 0.25, "主线程最长卡了 \(Int(worst * 1000)) ms（超过 250ms 拖窗口就明显跟不上）")
        XCTAssertLessThan(total - agentSecs, 2, "Agent 推完之后 App 还要 \(String(format: "%.1f", total - agentSecs)) 秒才处理完（跟不上推送的速度）")
    }
}
