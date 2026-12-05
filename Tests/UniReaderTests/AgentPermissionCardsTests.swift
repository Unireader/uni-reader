import AppKit
import XCTest
@testable import UniReader

/// Agent 面板的**权限请求卡片**（`AgentPermissionCardsView`）离屏装配测试。
///
/// 起因（2026-09-26 用户报「元素全挤在一行」）：旧写法 `box.contentView = stack`，box 的内容视图走 autoresizing，
/// `fittingSize` 只算出标题一行高（14pt），详情和按钮全叠在标题上。盯这几件事：
///  1. 卡片高度装得下全部内容：标题 / 详情 / 按钮行上下不重叠、都不被压成 0 高、都在卡片框里；
///  2. 按钮不超出卡片右边——放不下时要改竖排；从宽拖回窄，排法跟着改回来；
///  3. 宽度从窄到宽都对（Inspector 最窄 300pt → 面板里卡片宽 276pt）；
///  4. 不出约束冲突（卡片区是按 frame 摆的，又挂了一条宽度约束）；
///  5. 点选项：回调带的是那张卡片的请求 id 与那个选项的 id；同一批请求再交一次不重建卡片。
/// （由 `spike/agent-permission-card-test.swift` 迁来，2026-12-05，清理方案第 51 项；原来测的是一份复制的装配代码，现在测真视图。）
final class AgentPermissionCardsTests: XCTestCase {
    private let longDetail = "diff --git a/notes/极限.md b/notes/极限.md\n+ 一行相当长的新增内容，会在窄面板里折好几行 and some English too\n+ two\n+ three\n+ four\n+ five\n+ six"

    private func requests() -> [AgentPermissionCardsView.Request] {
        func options(_ names: [String]) -> [AgentPermissionAsk.Option] {
            names.enumerated().map { .init(id: "opt\($0.offset)", name: $0.element, kind: $0.offset == 0 ? "allow_once" : "other") }
        }
        return [
            .init(id: UUID(), title: "Edit /Users/someone/Documents/workspace/notes/very/long/path/极限与连续.md",
                  detail: longDetail, options: options(["Allow Once", "Always Allow", "Reject"])),
            .init(id: UUID(), title: "Run shell", detail: "", options: options(["Allow once", "Allow always for this session", "Reject"])),
        ]
    }

    /// 一张卡片的几部分：卡片框、竖排的几行（标题 / 详情 / 按钮行）、按钮行、按钮。
    private struct Card {
        let box: NSBox
        let rows: [NSView]
        let buttonRow: NSStackView
        let buttons: [NSButton]
    }

    private func cards(_ v: AgentPermissionCardsView) throws -> [Card] {
        try v.arrangedSubviews.map { view in
            let box = try XCTUnwrap(view as? NSBox)
            let stack = try XCTUnwrap(box.contentView?.subviews.first as? NSStackView)
            let row = try XCTUnwrap(stack.arrangedSubviews.last as? NSStackView)
            return Card(box: box, rows: stack.arrangedSubviews, buttonRow: row, buttons: row.arrangedSubviews.compactMap { $0 as? NSButton })
        }
    }

    /// 同面板 `layout()` 里那段：定宽 → 取 fittingSize → 摆 frame。
    @MainActor private func layout(_ v: AgentPermissionCardsView, in host: NSView, panelWidth: CGFloat) {
        host.frame.size.width = panelWidth
        v.fit(width: panelWidth - 24)
        let ph = v.fittingSize.height
        v.frame = NSRect(x: 12, y: 100, width: panelWidth - 24, height: ph)
        host.layoutSubtreeIfNeeded()
    }

    @MainActor func testCardsFitAtEveryPanelWidth() throws {
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 900))
        let v = AgentPermissionCardsView()
        host.addSubview(v)
        v.update(requests())
        let all = try cards(v)
        XCTAssertEqual(all.count, 2)
        for panel in [300, 360, 460, 560] as [CGFloat] {
            layout(v, in: host, panelWidth: panel)
            let W = panel - 24
            XCTAssertEqual(v.frame.width, W, accuracy: 0.5, "W=\(panel) 卡片区宽度")
            var prevBottom: CGFloat = .infinity   // host 不翻转：y 向上，第一张卡在最上面
            for (i, card) in all.enumerated() {
                let boxR = card.box.convert(card.box.bounds, to: host)
                XCTAssertLessThanOrEqual(boxR.maxY, prevBottom + 0.5, "W=\(panel) 卡片 \(i) 与上一张重叠")
                prevBottom = boxR.minY
                XCTAssertEqual(boxR.width, W, accuracy: 0.5, "W=\(panel) 卡片 \(i) 宽")
                let rs = card.rows.map { $0.convert($0.bounds, to: host) }
                for (j, r) in rs.enumerated() {
                    XCTAssertGreaterThanOrEqual(r.height, 5, "W=\(panel) 卡片 \(i) 第 \(j) 行被压扁")
                    XCTAssertTrue(r.minY >= boxR.minY - 0.5 && r.maxY <= boxR.maxY + 0.5, "W=\(panel) 卡片 \(i) 第 \(j) 行超出卡片上下")
                    if j > 0 { XCTAssertLessThanOrEqual(r.maxY, rs[j - 1].minY + 0.5, "W=\(panel) 卡片 \(i) 第 \(j) 行与上一行重叠") }
                }
                for b in card.buttons {
                    let r = b.convert(b.bounds, to: host)
                    XCTAssertTrue(r.minX >= boxR.minX - 0.5 && r.maxX <= boxR.maxX + 0.5, "W=\(panel) 卡片 \(i) 按钮「\(b.title)」超出卡片左右")
                    XCTAssertGreaterThanOrEqual(r.height, 15, "W=\(panel) 卡片 \(i) 按钮「\(b.title)」被压扁")
                }
                let bs = card.buttons.map { $0.convert($0.bounds, to: host) }
                for x in 0..<bs.count {
                    for y in (x + 1)..<bs.count {
                        XCTAssertFalse(bs[x].insetBy(dx: 0.5, dy: 0.5).intersects(bs[y].insetBy(dx: 0.5, dy: 0.5)), "W=\(panel) 卡片 \(i) 按钮互相重叠")
                    }
                }
            }
            XCTAssertFalse(v.hasAmbiguousLayout, "W=\(panel) 布局有歧义")
        }
        // 从宽拖回窄，排法要跟着改回来
        layout(v, in: host, panelWidth: 300)
        XCTAssertEqual(all[1].buttonRow.orientation, .vertical, "从宽拖回 300 后长选项那张改回竖排")
    }

    @MainActor func testAnswerReportsRequestAndOption() throws {
        let v = AgentPermissionCardsView()
        let reqs = requests()
        v.update(reqs)
        var answered: (UUID, String)?
        v.onAnswer = { answered = ($0, $1) }
        let card = try cards(v)[1]
        let reject = try XCTUnwrap(card.buttons.first { $0.title == "Reject" })
        reject.performClick(nil)
        XCTAssertEqual(answered?.0, reqs[1].id, "回调带第二张卡片的请求 id")
        XCTAssertEqual(answered?.1, "opt2", "回调带「Reject」那个选项的 id")
        XCTAssertEqual(try cards(v)[0].buttons.first { $0.title == "Allow Once" }?.bezelColor, .controlAccentColor, "「允许一次」是强调样式")

        let before = v.arrangedSubviews.map(ObjectIdentifier.init)
        v.update(reqs)
        XCTAssertEqual(v.arrangedSubviews.map(ObjectIdentifier.init), before, "同一批请求再交一次：不重建卡片")
        v.update([])
        XCTAssertTrue(v.isEmpty, "请求都答完：卡片清空")
    }
}
