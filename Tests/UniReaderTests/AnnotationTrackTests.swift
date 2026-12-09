import Combine
import XCTest
@testable import UniReader
import UniCore
import UniStore

/// 标注的内存 ↔ 库搬运（`AnnotationTrack`，清理方案 64.1）。盯的事：
/// 1. 装载 / 清空 / 收远端时，列表一赋值、订阅（对账）收到新列表的那一刻，快照已经是这个样子了——
///    原来这条纪律靠每个 `load…` 的注释维持，顺序写反就会拿上一篇的快照对账、把上一篇的行当成「没了」删库；
/// 2. 对账：写进库、删出库；
/// 3. 收远端：库被别处改了、本机干净才换；本机有没落库的改动不换。
final class AnnotationTrackTests: XCTestCase {
    private var temp: TestWorkspaces!

    override func setUp() {
        super.setUp()
        temp = MainActor.assumeIsolated { TestWorkspaces() }
    }

    override func tearDown() {
        MainActor.assumeIsolated { temp.cleanUp() }
        super.tearDown()
    }

    @MainActor private func note(_ text: String, page: Int = 0) -> TextNote {
        TextNote(page: page, anchor: CGRect(x: 0.1, y: 0.1, width: 0.1, height: 0.02), quote: "", text: text, rects: [])
    }

    @MainActor func testSnapshotIsInPlaceWhenTheListChanges() throws {
        let ws = try temp.make()
        let store = try XCTUnwrap(ws.store)
        let a = try store.findOrCreate(hash: "ha", title: "甲", pageCount: 3, path: "a.pdf").document
        let b = try store.findOrCreate(hash: "hb", title: "乙", pageCount: 3, path: "b.pdf").document
        try ws.saveTextNote(documentId: a.id, note("甲的批注"))
        try ws.saveTextNote(documentId: b.id, note("乙的批注 1"))
        try ws.saveTextNote(documentId: b.id, note("乙的批注 2"))

        let session = DocSession()
        let track = AnnotationTracks.textNotes
        var cleanWhenPublished: [Bool] = []
        // @Published 在赋值前发出新值：这时去比快照，就是对账订阅看到的样子
        let sub = session.$textNotes.dropFirst().sink { [unowned session] value in
            cleanWhenPublished.append(session.persistedTextNotes.isClean(value))
        }
        defer { sub.cancel() }

        track.load(session, from: ws, documentId: a.id)
        XCTAssertEqual(session.textNotes.map(\.text), ["甲的批注"])
        track.clear(session)
        track.load(session, from: ws, documentId: b.id)       // 换一篇
        XCTAssertEqual(Set(session.textNotes.map(\.text)), ["乙的批注 1", "乙的批注 2"])
        XCTAssertEqual(cleanWhenPublished, [true, true, true], "装载 / 清空 / 换篇：列表发出去时快照都已就位")

        // 换篇后对账：一条都不该删（原来顺序写反时会把上一篇的行当成「没了」）
        track.persist(session, to: ws, documentId: b.id)
        XCTAssertEqual(ws.textNotes(documentId: a.id).map(\.text), ["甲的批注"], "上一篇的批注还在库里")
        XCTAssertEqual(ws.textNotes(documentId: b.id).count, 2)
    }

    @MainActor func testPersistAndReloadIfClean() throws {
        let ws = try temp.make()
        let store = try XCTUnwrap(ws.store)
        let doc = try store.findOrCreate(hash: "hc", title: "丙", pageCount: 3, path: "c.pdf").document
        let session = DocSession()
        let track = AnnotationTracks.textNotes
        track.load(session, from: ws, documentId: doc.id)

        // 对账：新加的写进库，删掉的删出库
        session.textNotes = [note("一"), note("二")]
        track.persist(session, to: ws, documentId: doc.id)
        XCTAssertEqual(Set(ws.textNotes(documentId: doc.id).map(\.text)), ["一", "二"])
        session.textNotes.removeAll { $0.text == "二" }
        track.persist(session, to: ws, documentId: doc.id)
        XCTAssertEqual(ws.textNotes(documentId: doc.id).map(\.text), ["一"])

        // 别处（同步）往库里加了一条：本机干净 → 换上
        try ws.saveTextNote(documentId: doc.id, note("别的设备写的"))
        XCTAssertTrue(track.reloadIfClean(session, from: ws, documentId: doc.id))
        XCTAssertEqual(Set(session.textNotes.map(\.text)), ["一", "别的设备写的"])

        // 本机正在改、还没对账：库里又变了也不换
        session.textNotes.append(note("本机刚写的"))
        try ws.saveTextNote(documentId: doc.id, note("又一条远端的"))
        XCTAssertFalse(track.reloadIfClean(session, from: ws, documentId: doc.id), "本机有没落库的改动：这一轮不换")
        XCTAssertTrue(session.textNotes.contains { $0.text == "本机刚写的" }, "用户刚写的没被冲掉")
    }
}
