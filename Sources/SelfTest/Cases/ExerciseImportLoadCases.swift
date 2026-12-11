#if DEBUG
import AppKit
import UniCore

/// Agent 经 MCP `import_exercises` 一批批导题时，App 自己这一侧占主线程多久（`TODO.md`「真 Bug」第二条：
/// 用户报导题时 Agent 面板卡住、拖窗口 / Inspector 不跟随，根因未确认）。
/// Agent 那一侧（一边生成参数一边推过来）在界面测试 `AgentToolArgsStreamTests` 里量；这里量 App 执行导入这一侧的几个怀疑点：
/// 写库、侧栏习题段刷新、开着的练习页整份重载。练习页开着、侧栏显示着，连续导 5 批，每批约 2.4 万字
/// （Kimi 会话日志里 489 次 `import_exercises`：中位数约 1900 字，最长 24169 字；一次最多 50 道），每批之后等 0.5 秒让推迟的刷新跑完。
/// 量：每批（调用 + 之后的刷新）主线程用掉的 CPU、整段时间里主线程最长一次没空（10ms 心跳的最大间隔）。
@MainActor
enum ExerciseImportLoadCases {
    static func importLoad(_ x: SelfTestContext) async throws {
        let ws = x.ws, tag = String(UUID().uuidString.prefix(4))
        let ctx = MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: true)
        guard let delegate = NSApp.delegate as? AppDelegate else { throw SelfTestFailure("拿不到 AppDelegate") }
        var made: [String] = []
        defer { try? ws.trashExercises(ids: made) }
        let initial = Set(delegate.readerWindowControllers.map(ObjectIdentifier.init))
        defer {
            for c in delegate.readerWindowControllers where !initial.contains(ObjectIdentifier(c)) { x.dismiss(c) }
            x.c.tabs.focusWindow()
        }

        var batchChars: [Int] = []
        func batch(_ b: Int) -> [MCPObject] {
            var items: [MCPObject] = [], chars = 0
            var k = 0
            while chars < 24_000, items.count < 50 {
                k += 1
                let stem = "第\(b)-\(k)题（\(tag)）：下列关于进程调度的说法中，正确的是哪一项？请结合先来先服务、时间片轮转、优先级与多级反馈队列四种算法各自的特点说明理由。"
                let item: MCPObject = [
                    "page": 40 + k % 20, "number": "载\(tag)-\(b)-\(k)", "type": "single", "stem": stem,
                    "options": [["key": "A", "text": "先来先服务对短作业不利"], ["key": "B", "text": "时间片越短越好"],
                                ["key": "C", "text": "优先级调度不会饥饿"], ["key": "D", "text": "多级反馈队列只能用于批处理"]],
                    "answer": "A", "answer_source": "book",
                    "explanation": "先来先服务按到达顺序执行，长作业排在前面时短作业要等很久，平均周转时间变长；时间片轮转的时间片过短时上下文切换开销大，过长又退化成先来先服务；"
                        + "静态优先级调度下低优先级进程可能一直得不到处理机而饥饿，常用老化（随等待时间提高优先级）缓解；多级反馈队列兼顾交互型与批处理型作业，分时系统里最常用。",
                ]
                chars += (try? JSONSerialization.data(withJSONObject: item)).map { String(decoding: $0, as: UTF8.self).count } ?? 0
                items.append(item)
            }
            batchChars.append(chars)
            return items
        }

        // 练习页开着（怀疑点：导一批就整份 `deck.reload()` / `practice.show()`）
        let first = try await x.app.mcp.catalog.call(name: "import_exercises", arguments: [
            "workspace": ws.folder?.path ?? "", "document_id": x.docId, "chapters": "none",
            "exercises": [["page": 40, "number": "载\(tag)-0", "type": "single", "stem": "先导一道，好打开练习页",
                           "options": [["key": "A", "text": "甲"], ["key": "B", "text": "乙"]], "answer": "A", "answer_source": "book"] as MCPObject],
        ], context: ctx)
        if let id = (((first["structuredContent"] as? MCPObject)?["results"] as? [MCPObject])?.first?["id"] as? String) { made.append(id) }
        _ = try delegate.showExercises(.document(x.docId), at: made.first, mode: nil, in: ws, activate: false)
        await x.sleep(0.8)
        x.check(!made.isEmpty && ws.readers.all.contains { $0.tabs.tab.content == .exercises(.document(x.docId)) },
                "练习页开着（\(made.isEmpty ? "先导的那道没导进去：\(first)" : "")）")

        // 主线程心跳
        var last = CACurrentMediaTime(), worst = 0.0
        let beat = Timer(timeInterval: 0.01, repeats: true) { _ in
            MainActor.assumeIsolated {
                let now = CACurrentMediaTime()
                worst = max(worst, now - last)
                last = now
            }
        }
        RunLoop.main.add(beat, forMode: .common)
        defer { beat.invalidate() }

        var perBatch: [Double] = [], callWall: [Double] = [], count = 0, imported = 0
        last = CACurrentMediaTime()
        for b in 1...5 {
            let items = batch(b)
            count += items.count
            let cpu0 = mainThreadCPU(), t0 = CACurrentMediaTime()
            let r = try await x.app.mcp.catalog.call(name: "import_exercises", arguments: [
                "workspace": ws.folder?.path ?? "", "document_id": x.docId, "chapters": "none", "exercises": items,
            ], context: ctx)
            callWall.append(CACurrentMediaTime() - t0)
            let ids = ((r["structuredContent"] as? MCPObject)?["results"] as? [MCPObject])?.compactMap { $0["id"] as? String } ?? []
            made += ids
            imported += ids.count
            await x.sleep(0.5)
            perBatch.append(mainThreadCPU() - cpu0)
        }
        let fmt = { (a: [Double]) in a.map { String(format: "%.0f", $0 * 1000) }.joined(separator: " / ") }
        x.metric("导题 5 批共 \(count) 道（每批 \(batchChars.map(String.init).joined(separator: " / ")) 字）：每批主线程 \(fmt(perBatch)) ms（含之后 0.5 秒的刷新）；调用本身 \(fmt(callWall)) ms；主线程最长没空 \(Int(worst * 1000)) ms")
        x.check(imported == count, "5 批题都导进去了（\(imported) / \(count)）")
        x.check(worst < 0.25, "导题期间主线程最长没空 \(Int(worst * 1000)) ms（超过 250ms 拖窗口就明显跟不上）")
        x.check((perBatch.max() ?? 0) < 0.25, "每批主线程最多用 \(Int((perBatch.max() ?? 0) * 1000)) ms（应在 250ms 以内）")
    }

    /// 主线程用掉的 CPU 秒数（只在主线程上调）。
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
}
#endif
