// 把工作区里的 Agent 对话记录（`agent_turn` 表的 user_text / reply_text）逐条交给 Markdown 引擎包排一遍，
// 找出会让引擎 panic 的那条（2026-12-02：打开一段 Agent 会话历史时引擎在 `md_set_text_no_layout` 里 panic，整个 App 中止）。
// Rust 的 panic 跨不过 C 接口，进程直接 abort——所以每条之前先打印编号，崩了就看最后一行；panic 原因打在 stderr。
//
// 用法（Mac 上，先按 AGENTS.md 编过一次 Debug 包）：
//   1. 导出对话记录（复制库文件连同 -wal，只读）：
//      O=build/spike-out/turns; mkdir -p $O; sqlite3 -json <某工作区>/library.sqlite \
//        "select id, conversation_id, user_text, reply_text from agent_turn" > $O/db1/turns.json
//   2. D=build/dev/Build/Products/Debug; H=build/mdcore/src/apple/CMarkdownEngineNative.xcframework/macos-arm64_x86_64/Headers
//      R=build/spike-out/replay; mkdir -p $R && cp spike/agent-history-replay.swift $R/main.swift && \
//      swiftc -O -I $D -I $H $D/MarkdownEngineNative.o $D/libmdcore.a -framework CoreText -framework AppKit $R/main.swift -o $R/t && \
//      $R/t build/spike-out/turns
//   两轮：① 每条全文用新引擎排（打开历史时就是这样）；② 同一个引擎按前缀一段段喂（流式回复）。
import AppKit
import MarkdownEngineNative

setvbuf(stdout, nil, _IOLBF, 0)
let root = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "build/spike-out/turns"
/// 从第几段开始（崩了之后从下一段接着跑：`t <目录> <序号> [stream]`）；第三个参数 stream = 只跑流式前缀那一轮。
let start = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2]) ?? 0 : 0
let streamOnly = CommandLine.arguments.count > 3 && CommandLine.arguments[3] == "stream"
let fm = FileManager.default

struct Turn: Decodable {
    let id: String
    let conversation_id: String?
    let user_text: String?
    let reply_text: String?
}

var texts: [(String, String)] = []
for dir in (try? fm.contentsOfDirectory(atPath: root))?.sorted() ?? [] {
    let p = "\(root)/\(dir)/turns.json"
    guard let data = fm.contents(atPath: p), !data.isEmpty,
          let turns = try? JSONDecoder().decode([Turn].self, from: data) else { continue }
    for t in turns {
        if let u = t.user_text, !u.isEmpty { texts.append(("\(dir)/\(t.id)/user", u)) }
        if let r = t.reply_text, !r.isEmpty { texts.append(("\(dir)/\(t.id)/reply", r)) }
    }
}
print("共 \(texts.count) 段")

@MainActor func make() -> MDEngine {
    let e = MDEngine(dark: false, baseSize: 13)
    e.setEditable(false, revealMarkers: false)
    e.setPage(top: 0, left: 0, bottom: 0, right: 0, maxWidth: 0)
    e.setHeadingScales([1.4, 1.25, 1.12, 1.05, 1.0, 1.0])
    e.setHeadingGaps([0.3, 0.25, 0.2, 0.15, 0.1, 0.1])
    e.setThemeValue(.listIndent, 16)
    e.registerCustom("grapher")
    e.registerCustom("anim")
    return e
}

/// 交给引擎、排版、画一遍（同 `MarkdownStaticView.height(forWidth:)` + `draw`）。
@MainActor func run(_ e: MDEngine, _ text: String) {
    e.setTextWithoutLayout(text)
    e.wikiReset()
    e.layout(width: 420)
    while let r = e.nextCustomRequest() { e.setCustomHeight(r.id, 120) }
    e.layout(width: 420)
    _ = e.paint(y0: 0, y1: e.docHeight)
}

MainActor.assumeIsolated {
    print("① 全文")
    for (k, (name, text)) in texts.enumerated() where !streamOnly && k >= start {
        print("[\(k)] \(name) \(text.utf16.count)")
        run(make(), text)
    }
    print("② 流式前缀")
    for (k, (name, text)) in texts.enumerated() where !streamOnly || k >= start {
        print("[\(k)] \(name) \(text.utf16.count)")
        let e = make()
        let chars = Array(text)
        var n = 0
        while n < chars.count {
            n = min(chars.count, n + 40)
            run(e, String(chars[..<n]))
        }
    }
    print("全部排完，没有 panic")
}
