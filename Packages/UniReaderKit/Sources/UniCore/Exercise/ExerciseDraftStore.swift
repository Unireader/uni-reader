import Foundation

/// 填空 / 主观题还没交的作答（草稿）存在本机（`EXERCISE-PLAN.md §35`，用户 2026-12-09 定「只存本机」）：
/// 原来只放在 `ExerciseDeck` 的内存里，切标签回来还在、退出 App 就没了；现在写进本机的一个小文件，重开 App 接着写。
///
/// - 一个工作区一份（按 `ExerciseWorkspace.exerciseDeckKey`），按题 id 记：同一道题在「全部」「错题本」「收藏」几组里是同一份草稿。
/// - 不进工作区库、不同步、不改表；换一台设备看不到（拍板就是这样）。
/// - 写入：每改一次排一次，停手 0.8 秒写盘；`flush()` 立刻写（关工作区最后一扇窗、退出 App 时调）。
/// - `directory` 为 nil（模块测试、界面测试宿主）= 只在内存里，不碰磁盘。
/// - 交卷、「再做一次」、清除做题记录时 `ExerciseDeck` 把那道题的草稿清掉（同原来的内存版）。
@MainActor
public final class ExerciseDraftStore {
    /// 草稿文件放在哪个目录（App 启动时设成应用支持目录下的 `UniReader/ExerciseDrafts`）。nil = 只在内存里。
    public static var directory: URL?
    /// 停手多久写一次盘。
    static var saveDelay: TimeInterval = 0.8

    private static var stores: [String: ExerciseDraftStore] = [:]

    /// 这个工作区的那一份（没有就建，建的时候读一次盘）。`key` 为空（没有库也没有路径）= 只在内存里。
    static func shared(key: String) -> ExerciseDraftStore {
        if let s = stores[key] { return s }
        let url = key.isEmpty ? nil : directory.map { $0.appendingPathComponent(fileName(for: key)) }
        let s = ExerciseDraftStore(fileURL: url)
        stores[key] = s
        return s
    }

    /// 全部写盘（退出 App 时调）。
    public static func flushAll() {
        for s in stores.values { s.flush() }
    }

    /// 文件名：工作区身份（一般是 UUID）里文件名不能用的字符换成 `_`。
    static func fileName(for key: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        let safe = String(key.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return String(safe.suffix(120)) + ".json"
    }

    /// 文件里的一条：只记打字的部分（手写在这道题的草稿纸上，另存在库里，`EXERCISE-PLAN.md §29`）。
    private struct Entry: Codable, Equatable {
        var blanks: [String]?
        var text: String?
        /// 最后改的时间（秒，1970 起）：备查，不参与逻辑。
        var at: Double
    }

    let fileURL: URL?
    private var entries: [String: Entry] = [:]
    private var pendingSave: DispatchWorkItem?

    init(fileURL: URL?) {
        self.fileURL = fileURL
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return }
        // 读不出来（文件坏了）就当没有草稿：草稿丢了不影响库里任何东西
        entries = (try? JSONDecoder().decode([String: Entry].self, from: data)) ?? [:]
    }

    /// 一道题的草稿；设成 nil / 空的 = 删掉。
    public subscript(id: String) -> ExerciseResponse? {
        get {
            guard let e = entries[id] else { return nil }
            return ExerciseResponse(blanks: e.blanks ?? [], text: e.text ?? "")
        }
        set {
            let entry: Entry? = newValue.flatMap { r in
                let hasBlanks = r.blanks.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                let hasText = !r.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                guard hasBlanks || hasText else { return nil }
                return Entry(blanks: hasBlanks ? r.blanks : nil, text: hasText ? r.text : nil,
                             at: Date().timeIntervalSince1970)
            }
            let old = entries[id]
            guard entry?.blanks != old?.blanks || entry?.text != old?.text || (entry == nil) != (old == nil) else { return }
            entries[id] = entry
            scheduleSave()
        }
    }

    /// 有草稿的题（测试 / 排查用）。
    var ids: [String] { entries.keys.sorted() }

    private func scheduleSave() {
        guard fileURL != nil else { return }
        pendingSave?.cancel()
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.flush() } }
        pendingSave = w
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.saveDelay, execute: w)
    }

    /// 排着的立刻写盘。没有草稿了就删掉文件。
    func flush() {
        guard let w = pendingSave else { return }
        w.cancel()
        pendingSave = nil
        guard let fileURL else { return }
        let fm = FileManager.default
        do {
            if entries.isEmpty {
                if fm.fileExists(atPath: fileURL.path) { try fm.removeItem(at: fileURL) }
                return
            }
            try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            try enc.encode(entries).write(to: fileURL, options: .atomic)
        } catch {
            // 草稿是本机的辅助数据：写不进去不打断做题（内存里那份还在，下一次改动再试）
            DiagLog.ws("[习题草稿] 写盘失败 \(fileURL.path)：\(error)")
        }
    }

    /// 测试用：扔掉内存里的全部实例（模拟重开 App）。
    static func resetForTesting() {
        stores = [:]
    }
}
