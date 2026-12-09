import Foundation
import Testing
@testable import UniStore
@testable import UniSync

/// 清理方案 63.5：
/// - 按修订号分页拉取只剩一份 `SyncClient.fetchPulled`（原来五处各写一遍）：翻页、`head`、逐页筛；
/// - HTTP 的 JSON 结构两端共用 `ServerAPI`：字段名是跨端契约（安卓的客户端也按这些名字解），这里钉住。
@Suite struct SyncPagingAndAPITests {
    private func row(_ table: String, _ rev: UInt64) -> SyncWire.PulledRow {
        SyncWire.PulledRow(table: table, rowId: "\(table)-\(rev)", rev: rev, deleted: true)
    }

    @Test func fetchPulledFollowsPagesAndFilters() async throws {
        let pages: [UInt64: SyncWire.PullResponse] = [
            5: SyncWire.PullResponse(head: 20, more: true, rows: [row("note", 6), row("web_doc", 7), row("note", 8)]),
            8: SyncWire.PullResponse(head: 20, more: true, rows: [row("web_kv", 9), row("note", 12)]),
            12: SyncWire.PullResponse(head: 20, more: false, rows: [row("note", 15)]),
        ]
        var asked: [UInt64] = []
        let pull: (UInt64) async throws -> SyncWire.PullResponse = { since in
            asked.append(since)
            return try #require(pages[since])
        }
        let all = try await SyncClient.fetchPulled(since: 5, pull: pull)
        #expect(asked == [5, 8, 12], "每页从上一页最后一行的修订号接着拉")
        #expect(all.rows.map(\.rev) == [6, 7, 8, 9, 12, 15])
        #expect(all.head == 20, "最后一页之后记服务器的 head（没有新行也要往前走）")

        asked = []
        let some = try await SyncClient.fetchPulled(since: 5, keep: { ["web_doc", "web_kv"].contains($0.table) }, pull: pull)
        #expect(asked == [5, 8, 12], "筛掉的行照样用来翻页")
        #expect(some.rows.map(\.table) == ["web_doc", "web_kv"])
    }

    @Test func emptyServerStillReportsHead() async throws {
        let r = try await SyncClient.fetchPulled(since: 3) { _ in SyncWire.PullResponse(head: 3, more: false, rows: []) }
        #expect(r.rows.isEmpty && r.head == 3)
    }

    private func keys<T: Encodable>(_ v: T) throws -> Set<String> {
        let obj = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(v)) as? [String: Any]
        return Set(obj?.keys.map { $0 } ?? [])
    }

    @Test func jsonFieldNamesAreTheContract() throws {
        #expect(try keys(ServerAPI.Paired(deviceId: "d", token: "t", schemaVersion: 29, serverId: "s", serverName: "n"))
                == ["deviceId", "token", "schemaVersion", "serverId", "serverName"])
        #expect(try keys(ServerAPI.Info(serverVersion: "1", schemaVersion: 29, deviceId: "d", deviceName: "m",
                                        serverId: "s", serverName: "n"))
                == ["serverVersion", "schemaVersion", "deviceId", "deviceName", "serverId", "serverName"])
        #expect(try keys(ServerAPI.Workspace(id: "w", name: "n", head: 1)) == ["id", "name", "head"])
        #expect(try keys(ServerAPI.WorkspaceList(workspaces: [])) == ["workspaces"])
        #expect(try keys(ServerAPI.Upload(upload: "u")) == ["upload"])
        #expect(try keys(ServerAPI.Change(rows: 1, notes: 2, changed: true)) == ["rows", "notes", "changed"])

        // 老服务器不发 serverId / serverName：客户端照样解得开
        let old = Data(#"{"deviceId":"d","token":"t","schemaVersion":7}"#.utf8)
        let p = try JSONDecoder().decode(ServerAPI.Paired.self, from: old)
        #expect(p.serverId == nil && p.serverName == nil && p.token == "t")
    }
}
