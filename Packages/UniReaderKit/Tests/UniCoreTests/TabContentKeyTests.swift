import Foundation
import Testing
@testable import UniCore
import UniStore

/// 标签内容的两种键（`TabContent.rowID` / `storageKey`，清理方案 65.1 / `app-session.md` F3）：
/// 原来侧栏选中键（`SidebarNode.rowID`）、标签选中键（`DocTabModel.rowID`）、存档键（`TabsModel.StoredTab`）各写一份。
@Suite struct TabContentKeyTests {
    let note = NoteRef(sourceID: "builtin", relPath: "数据结构/树.md")
    let pic = NoteRef(sourceID: "vault-1", relPath: "图/a b.png")
    let board = UUID()

    var all: [TabContent] {
        [.pdf(documentID: "D1"), .markdown(note), .board(board), .exercises(.chapter("D1", ["第一章", "1.2"])),
         .schedule, .web("W1"), .image(pic)]
    }

    @Test func everyKindRoundTripsThroughBothKeys() {
        for c in all {
            #expect(TabContent(rowID: c.rowID) == c, "选中键往返：\(c.rowID)")
            #expect(TabContent(storageKey: c.storageKey) == c, "存档键往返：\(c.storageKey)")
        }
        #expect(Set(all.map(\.rowID)).count == all.count, "七类的键互不相同")
    }

    /// 两种键只差在 PDF：选中键是裸 id（侧栏 PDF 行就是库文档 id），存档键带 `pdf:`。
    @Test func rowIDAndStorageKeyDifferOnlyForPDF() {
        for c in all {
            if case .pdf(let id) = c {
                #expect(c.rowID == id && c.storageKey == "pdf:" + id)
            } else {
                #expect(c.rowID == c.storageKey)
            }
        }
        #expect(TabContent(storageKey: "D1") == nil, "存档里不认裸 id（每一项都要认得出是哪一类）")
        #expect(TabContent(rowID: "D1") == .pdf(documentID: "D1"))
    }

    @Test func malformedKeysAreNil() {
        for bad in ["board:不是UUID", "md:没有冒号", "img:", "web:", "pdf:", "ex:乱写", ""] {
            #expect(TabContent(rowID: bad) == nil, "选中键：\(bad)")
            #expect(TabContent(storageKey: bad) == nil, "存档键：\(bad)")
        }
    }

    /// 存下来的格式（`UserDefaults` 里的标签组记录）：前缀不许变。
    @Test func storedFormatIsStable() {
        #expect(TabContent.markdown(note).storageKey == "md:builtin:数据结构/树.md")
        #expect(TabContent.board(board).storageKey == "board:" + board.uuidString)
        #expect(TabContent.schedule.storageKey == "schedule")
        #expect(TabContent.web("W1").storageKey == "web:W1")
        #expect(TabContent.image(pic).storageKey == "img:vault-1:图/a b.png")
        #expect(TabContent.exercises(.wrong).storageKey.hasPrefix("ex:"))
    }
}
