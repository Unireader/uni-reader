import Foundation
import UniCore

/// 一次「打开文档」的分段计时：从点下去那一刻（`DocTabModel.select`）起，同步装载的每一步花了多久（`phase`），
/// 后台的活什么时候到（`mark`：目录 / 笔迹 / 草稿纸笔迹 / OCR 缓存）。
///
/// 用户 2026-09-10 报「有时候打开 tab 挺久才显示完整页面 + 笔迹」——「有时候」只能靠逐次记账才抓得住。
/// 每记一笔当场写一行 ws 日志（`touch ~/Library/Logs/UniReader-ws.log` 开），同一份留在 `OpenStats.records` 里给设置 › 诊断看。
///
/// 🔴 **没有「打开完成」的判定**（清理方案 P0-32、决策 13）：原来要等「可见页的页图与笔迹都画出来」才结账，
/// 报这些的视图钩子换成 AppKit 阅读区后没人调，每次都等 30 秒超时、记成「超时（未齐）」。
/// 现在开账即进台账，后来的里程碑往同一条上加；标签换走后这本账不再有人记。
///
/// 全部在主线程上记，不加锁。
@MainActor
final class OpenTrace: Identifiable {
    struct Phase { let name: String; let ms: Double; let detail: String }
    struct Mark { let name: String; let atMs: Double; let detail: String }

    let id = UUID()
    let title: String
    let startedAt = Date()
    private let t0 = CFAbsoluteTimeGetCurrent()
    private(set) var phases: [Phase] = []
    private(set) var marks: [Mark] = []

    /// 开账并登进台账。
    init(title: String) {
        self.title = title
        OpenStats.add(self)
    }

    private var elapsedMs: Double { (CFAbsoluteTimeGetCurrent() - t0) * 1000 }

    /// 同步装载那串里的一步。
    @discardableResult
    func phase<T>(_ name: String, detail: @autoclosure () -> String = "", _ body: () throws -> T) rethrows -> T {
        let s = CFAbsoluteTimeGetCurrent()
        defer {
            let p = Phase(name: name, ms: (CFAbsoluteTimeGetCurrent() - s) * 1000, detail: detail())
            phases.append(p)
            DiagLog.ws("打开「\(title)」\(p.name) \(Int(p.ms.rounded()))ms" + (p.detail.isEmpty ? "" : "（\(p.detail)）"))
        }
        return try body()
    }

    /// 里程碑（相对点下去那一刻的毫秒）。
    func mark(_ name: String, _ detail: String = "") {
        let m = Mark(name: name, atMs: elapsedMs, detail: detail)
        marks.append(m)
        DiagLog.ws("打开「\(title)」+\(Int(m.atMs.rounded()))ms \(m.name)" + (m.detail.isEmpty ? "" : "（\(m.detail)）"))
    }

    /// 同步装载各步合计。
    var loadMs: Double { phases.reduce(0) { $0 + $1.ms } }

    /// 一行摘要（设置页「复制」用）。
    var summary: String {
        let ph = phases.map { "\($0.name) \(Int($0.ms.rounded()))" + ($0.detail.isEmpty ? "" : "(\($0.detail))") }
            .joined(separator: " · ")
        let mk = marks.map { "\($0.name) +\(Int($0.atMs.rounded()))" + ($0.detail.isEmpty ? "" : "(\($0.detail))") }
            .joined(separator: " · ")
        return "打开「\(title)」 装载 \(Int(loadMs.rounded()))ms[\(ph)] | \(mk)"
    }
}

extension Optional where Wrapped == OpenTrace {
    /// 没开账（`nil`）时照常执行、不记；有账就分段计时。装载那一串每步都包一层，调用处不必判空。
    @MainActor @discardableResult
    func phase<T>(_ name: String, detail: @autoclosure () -> String = "", _ body: () throws -> T) rethrows -> T {
        guard let t = self else { return try body() }
        return try t.phase(name, detail: detail(), body)
    }
}

/// 打开耗时的台账：最近 20 次，最新在前（设置 › 诊断读它）。
@MainActor
enum OpenStats {
    static let keep = 20
    private(set) static var records: [OpenTrace] = []

    fileprivate static func add(_ trace: OpenTrace) {
        records.insert(trace, at: 0)
        if records.count > keep { records.removeLast(records.count - keep) }
    }
}
