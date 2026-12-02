// 公式**回归对比**：把一批 Markdown 里的每条公式按 App 显示时同一条路排一遍，每条存一张 PNG + 一行索引；
// 换排版器 / 引擎前后各跑一次，再对比两次的输出（同一条公式图不一样 = 显示变了）。
// 2026-12-02 评估 SwiftMath 上游 main、随后换成 RaTeX 时写（用户定：先全量回归，有差异逐条看过再定）。运行（先按 AGENTS.md 编一次 Debug）：
//   P=build/dev/Build/Products/Debug; D=/tmp/latex-regress; mkdir -p $D && cp spike/latex-regress.swift $D/main.swift \
//     && { [ -d $D/RaTeX_RaTeX.bundle ] || cp -R $P/RaTeX_RaTeX.bundle $D/; } \
//     && swiftc -O -I $P -I $P/include $D/main.swift Sources/Markdown/LatexCheck.swift Sources/App/MarkdownLink.swift \
//        $P/MarkdownEngine.o $P/MarkdownEngineRaTeX.o $P/RaTeX.o $P/libratex_ffi.a -o $D/run \
//     && CFFIXED_USER_HOME=/tmp/latex-regress-home $D/run <输出目录> <目录或文件>…
// 🔴 `CFFIXED_USER_HOME` 必带：桥接层的磁盘缓存（`~/Library/Caches/MarkdownEngineLatex`）按换完的源码当键、与 App 共用，
// 不隔离的话第二次跑直接读到第一次的图（换了排版器也看不出差别），还会往 App 的缓存里塞图。
// 排版器换了版本，字体包（`RaTeX_RaTeX.bundle`）也要重新复制。2026-12-02 前（SwiftMath）的跑法见 git 历史。
// 输出：<输出目录>/<键>.png（排不出来的没有图）+ index.tsv（键、块/行内、ok/nil、宽、高、公式）。键 = 模式 + 公式的 SHA-256 前 16 位。
// 只读输入。块公式（`$$…$$`）照 `NoteLatexRenderer` 按 display 样式排；字号 16、默认主题。
import AppKit
import CryptoKit
import MarkdownEngine
import MarkdownEngineRaTeX

/// `LatexCheck` 依赖的渲染器的替身（同 `spike/latex-check-test.swift`），这里只用它认公式。
final class NoteLatexRenderer {
    static let shared = NoteLatexRenderer()
    func render(latex: String, fontSize: CGFloat, theme: MarkdownEditorTheme) -> LatexRenderResult? { nil }
}

_ = NSApplication.shared   // bridge 要读 NSApp.keyWindow 判深浅色，NSApp 不能是 nil

let args = CommandLine.arguments
guard args.count > 2 else { print("用法：run <输出目录> <目录或文件>…"); exit(2) }
let outDir = URL(fileURLWithPath: args[1])
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

var files: [URL] = []
for a in args.dropFirst(2) {
    let url = URL(fileURLWithPath: a)
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: a, isDirectory: &isDir) else { print("⚠️ 没有 \(a)"); continue }
    if isDir.boolValue {
        files += (FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? [])
            .filter { $0.pathExtension.lowercased() == "md" }
    } else {
        files.append(url)
    }
}
files.sort { $0.path < $1.path }

/// `$$…$$` 的内容（去首尾空白）：用来判断 `LatexCheck.formulas` 认出来的某条是不是块公式。
func blockBodies(_ text: String) -> Set<String> {
    var out = Set<String>()
    var rest = text[...]
    while let open = rest.range(of: "$$") {
        guard let close = rest.range(of: "$$", range: open.upperBound..<rest.endIndex) else { break }
        out.insert(String(rest[open.upperBound..<close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines))
        rest = rest[close.upperBound...]
    }
    return out
}

var seen = Set<String>()
var jobs: [(key: String, block: Bool, latex: String)] = []
MainActor.assumeIsolated {
    for f in files {
        guard let text = try? String(contentsOf: f, encoding: .utf8) else { print("⚠️ 读不了 \(f.path)"); continue }
        let blocks = blockBodies(text)
        for latex in LatexCheck.formulas(in: text) {
            let block = blocks.contains(latex)
            let key = SHA256.hash(data: Data(((block ? "B|" : "I|") + latex).utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
            if seen.insert(key).inserted { jobs.append((key, block, latex)) }
        }
    }
}
print("\(files.count) 个文件，\(jobs.count) 条不同的公式")

let bridge = RaTeXBridge()
let theme = MarkdownEditorTheme.default
var index = "key\tmode\tresult\tw\th\tlatex\n"
var failed = 0
for (n, job) in jobs.enumerated() {
    autoreleasepool {
        let r = bridge.render(latex: job.latex, mode: job.block ? .display : .inline, fontSize: 16, theme: theme)
        var w = 0, h = 0
        if let img = r?.image, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            w = rep.pixelsWide
            h = rep.pixelsHigh
            try? png.write(to: outDir.appendingPathComponent("\(job.key).png"))
        } else {
            failed += 1
        }
        let flat = job.latex.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: "⏎")
        index += "\(job.key)\t\(job.block ? "B" : "I")\t\(r == nil ? "nil" : "ok")\t\(w)\t\(h)\t\(flat)\n"
    }
    if n % 300 == 299 { bridge.clearCache() }   // 内存缓存不封顶，几千条会吃掉几百 MB；磁盘缓存在隔离目录里，清了无妨
}
try? index.write(to: outDir.appendingPathComponent("index.tsv"), atomically: true, encoding: .utf8)
print("排完：\(jobs.count) 条，\(failed) 条排不出来 → \(outDir.path)")
