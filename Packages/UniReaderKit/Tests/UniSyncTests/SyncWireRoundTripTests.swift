import Foundation
import Testing
import UniStore
@testable import UniSync

/// 同步线格式（`SyncWire`，跨端契约 `docs/PROTOCOL.md §9`）：编码再解码得到同样的内容。
/// 与安卓逐字节一致的向量测试在 `spike/sync-wire-vectors.txt`（迁移中）。
@Suite struct SyncWireRoundTripTests {

    @Test func pushRequestRoundTrips() throws {
        let row: [String: MirrorFp.Value] = [
            "id": .text("N1"), "page": .int(3), "x": .real(0.25), "payload": .blob(Data([1, 2, 3])), "deleted_at": .null,
        ]
        let request = SyncWire.PushRequest(schemaVersion: LibraryStore.schemaVersion, changes: [
            SyncWire.RowChange(table: "note", rowId: "N1", op: .upsert, baseFp: nil, row: row),
            SyncWire.RowChange(table: "note", rowId: "N2", op: .delete, baseFp: "fp-2", row: nil),
        ])
        let decoded = try SyncWire.decodePushRequest(SyncWire.encode(request))
        #expect(decoded == request)
    }
}
