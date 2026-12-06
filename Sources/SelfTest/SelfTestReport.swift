#if DEBUG
import Foundation

/// 自测报告：边跑边写 `progress.log`，结束时写 `report.txt` 与 `done`（PASS / FAIL；看门狗中止时由它自己写 ABORT）。
@MainActor
final class SelfTestReport {
    private let outDir: URL
    private var lines: [String] = []
    private var progress: FileHandle?
    private(set) var passed = 0, failed = 0

    init(outDir: URL) {
        self.outDir = outDir
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let log = outDir.appendingPathComponent("progress.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        progress = try? FileHandle(forWritingTo: log)
    }

    func say(_ line: String) {
        lines.append(line)
        progress?.write(Data((line + "\n").utf8))
    }

    /// 一条判定：过了记一条 ✅，没过记 ❌（结论按有没有 ❌ 定）。
    func check(_ ok: Bool, _ msg: String) {
        if ok { passed += 1 } else { failed += 1 }
        say("  \(ok ? "✅" : "❌") \(msg)")
    }

    /// 一个只报不判的数（毫秒、次数），给人看前后对比。
    func metric(_ msg: String) { say("  · \(msg)") }

    func write(verdict: String) {
        try? (lines.joined(separator: "\n") + "\n").write(to: outDir.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        try? (verdict + "\n").write(to: outDir.appendingPathComponent("done"), atomically: true, encoding: .utf8)
    }
}
#endif
