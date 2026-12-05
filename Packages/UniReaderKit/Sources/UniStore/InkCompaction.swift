import Foundation

/// 打开工作区时的笔迹整理（`BINARY-INK-PLAN.md §5`，用户 2026-09-26 定：**默认就清掉 JSON 点，不要兼容模式、不要备份**）：
/// 找出「二进制缺失 / 过期，或 payload 里还带 JSON 点」的笔迹行，一行一次写好——
///  · 二进制有效（`points_at == updated_at`）→ 以二进制为准，只摘 JSON 点；
///  · 否则以 JSON 点为准（旧版 App 写的 / 改过的 / v17 的老行）→ 编成二进制，同时摘 JSON 点。
/// `updated_at` 不动（`points_at` 仍等于它）；payload 变了，离线镜像两边各自整理完字节相同。
///
/// 🔴 跑在**自己的连接**上（`LibraryStore.openBackgroundConnection()`，`SQLiteDB` 的规矩）：每批一个短事务，
/// 界面那条连接只在两批之间等一下写锁。按 id 翻页（解不出点的行不会让它原地打转）；写时再核一次 `updated_at`
/// （批与批之间界面改过这一行就跳过，下次打开再整理）。可中断、可重入。
public enum InkCompaction {
    /// 装笔迹的两张表与各自的笔迹 kind
    private static let inkTables: [(table: String, kinds: String)] = [("note", "2,4"), ("board_item", "1")]

    /// 整理 [db] 里的笔迹行，返回整理了几行。`isCancelled` 在每批之前问一次（关工作区时让它停下）。
    /// `jsonPoints` = 从 payload 读 JSON 点（App 层传带 `JSONDecoder` 兜底的那版，默认只用字节快读——存储层不依赖 App 层）。
    @discardableResult
    public static func run(_ db: SQLiteDB, batch: Int = 400,
                           jsonPoints: (Data) -> [SIMD3<Float>]? = { InkPayloadFast.splitPoints($0)?.points },
                           isCancelled: () -> Bool = { false }) -> Int {
        var total = 0
        for (table, kinds) in inkTables {
            var after = ""
            while !isCancelled() {
                // LIKE 在 BLOB 上按文本比；`[` 不是 LIKE 的通配符。两端写 JSON 都是紧凑形态（`"points":[[`）
                let rows = (try? db.query("""
                SELECT id, payload, updated_at, points, points_at IS updated_at FROM \(table)
                WHERE kind IN (\(kinds)) AND id > ?
                  AND (points IS NULL OR points_at IS NOT updated_at OR payload LIKE '%"points":[[%')
                ORDER BY id LIMIT ?
                """, [.text(after), .int(Int64(batch))]) { r -> (String, Data, String, Data, Bool) in
                    (r.text(0), r.blob(1), r.text(2), r.blob(3), r.int64(4) != 0)
                }) ?? []
                guard let last = rows.last else { break }
                after = last.0
                let fills = rows.compactMap { row -> (id: String, blob: Data, payload: Data, up: String)? in
                    let (id, payload, up, blob, valid) = row
                    if valid, !blob.isEmpty, InkPointsBlob.decode(blob) != nil {
                        guard let s = InkPayloadFast.stripPoints(payload), s.hadPoints else { return nil }
                        return (id, blob, s.rest, up)
                    }
                    guard let pts = jsonPoints(payload), !pts.isEmpty else { return nil }
                    return (id, InkPointsBlob.encode(pts), InkPayloadFast.stripPoints(payload)?.rest ?? payload, up)
                }
                guard !fills.isEmpty else { continue }
                do {
                    try db.transaction {
                        for f in fills {
                            try db.run("""
                            UPDATE \(table) SET points=?, points_at=updated_at, payload=? WHERE id=? AND updated_at=?
                            """, [.blob(f.blob), .blob(f.payload), .text(f.id), .text(f.up)])
                        }
                    }
                    total += fills.count
                } catch {
                    NSLog("[InkBlob] 整理 \(table) 一批失败：\(error)")
                    break
                }
            }
        }
        return total
    }
}
