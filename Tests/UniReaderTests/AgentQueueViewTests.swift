import Foundation
import AppKit
import XCTest
import UniCore
@testable import UniReader

/// 离屏验证 Agent 面板输入框上方的「排队中」（`Sources/Window/AI/AgentQueueView.swift`）。
///
/// 盯四件事：
/// 1. 高度 = 上下边距 + 标题行 + 每条一行；每行的字、编辑、移除都在框里，字不压到按钮上，长的省略、多行只显示第一行；
/// 2. 带图片的那条后面写「N 张图片」，悬停提示是整句原文；
/// 3. 「编辑」「移除」点了回调带的是那一条的 id；内容没变 `update` 不重建行，变了旧行摘干净；
/// 4. 样张（浅 / 深）：`queue-light.png`、`queue-dark.png`（最窄 276pt，见 `Samples`）。
/// （由 `spike/agent-queue-view-test.swift` 迁来，2026-12-05，清理方案 §2.4。）
final class AgentQueueViewTests: XCTestCase {
    @MainActor func testAgentQueueView() throws {


        let out = Samples.dir("agent-queue-view")
        var pass = 0, fail = 0
        func check(_ cond: Bool, _ msg: @autoclosure () -> String, file: StaticString = #filePath, line: UInt = #line) {
            if cond { pass += 1 } else { fail += 1 }
            XCTAssertTrue(cond, msg(), file: file, line: line)
        }

        @MainActor func run() {
            let a = AgentQueueView.Item(id: UUID(), text: "把第 3 章的习题也导进来", images: 0)
            let b = AgentQueueView.Item(id: UUID(), text: "顺便看看这两张截图里的题号对不对，有问题的话先列出来，我再决定要不要改，这一句故意写长看省略\n第二行不显示", images: 2)
            let c = AgentQueueView.Item(id: UUID(), text: "/compact", images: 0)

            print("1–2. 摆位")
            let v = AgentQueueView()
            v.update([a, b, c])
            let h = v.preferredHeight
            check(h == 2 * 6 + 20 + 3 * 24, "高度 = 边距 + 标题 + 3 行（\(h)）")
            v.frame = NSRect(x: 0, y: 0, width: 276, height: h)
            v.layoutSubtreeIfNeeded()
            let texts = v.subviews.compactMap { $0 as? NSTextField }.filter { $0.toolTip != nil }
            let buttons = v.subviews.compactMap { $0 as? NSButton }
            check(texts.count == 3 && buttons.count == 6, "3 行字、6 个按钮")
            check(v.subviews.allSatisfy { v.bounds.contains($0.frame.insetBy(dx: 0.5, dy: 0.5)) }, "全部在框里")
            for t in texts {
                let row = buttons.filter { abs($0.frame.midY - t.frame.midY) < 2 }
                check(row.count == 2 && row.allSatisfy { $0.frame.minX >= t.frame.maxX + 5 }, "「\(t.stringValue.prefix(8))…」不压按钮，同一行两个按钮")
            }
            guard let long = texts.first(where: { $0.toolTip == b.text }) else { XCTFail("找不到第二条那一行"); return }
            check(!long.stringValue.contains("第二行"), "多行只显示第一行")
            check(long.stringValue.hasPrefix("2 images · "), "带图写张数，放在前面（\(long.stringValue.prefix(12))）")
            check(long.intrinsicContentSize.width > long.frame.width, "太长：放不下、按尾部省略")
            check(long.toolTip == b.text, "悬停提示是整句原文")

            print("3. 回调与更新")
            var edited: UUID?, removed: UUID?
            v.onEdit = { edited = $0 }
            v.onRemove = { removed = $0 }
            let rowB = buttons.filter { abs($0.frame.midY - long.frame.midY) < 2 }.sorted { $0.frame.minX < $1.frame.minX }
            rowB[0].performClick(nil)
            rowB[1].performClick(nil)
            check(edited == b.id, "编辑：回调带第二条的 id")
            check(removed == b.id, "移除：回调带第二条的 id")
            let before = v.subviews.map(ObjectIdentifier.init)
            v.update([a, b, c])
            check(v.subviews.map(ObjectIdentifier.init) == before, "内容没变：不重建")
            v.update([a, c])
            check(v.subviews.compactMap { $0 as? NSButton }.count == 4 && v.preferredHeight == 2 * 6 + 20 + 2 * 24, "少了一条：旧行摘干净、高度跟着变")
            v.update([])
            check(v.preferredHeight == 0, "空了高度为 0")

            print("3b. 「带上的上下文」那一种（`editable: false`，`ACP-AGENT-PLAN.md §12`）")
            let ctx = AgentQueueView.Item(id: UUID(), text: "高数第二章复习 · Kimi", images: 0)
            let hv = AgentQueueView(header: "随下一句话带上的上下文", editable: false)
            hv.update([ctx])
            hv.frame = NSRect(x: 0, y: 0, width: 276, height: hv.preferredHeight)
            hv.layoutSubtreeIfNeeded()
            let hb = hv.subviews.compactMap { $0 as? NSButton }
            let shown = hb.filter { !$0.isHidden }
            let ht = hv.subviews.compactMap { $0 as? NSTextField }.first { $0.toolTip != nil }!
            check(hv.subviews.compactMap { $0 as? NSTextField }.contains { $0.stringValue == "随下一句话带上的上下文" }, "标题换成传进来的那句")
            check(shown.count == 1 && shown[0].toolTip == L("Remove"), "只露出「移除」，没有「编辑」")
            check(ht.frame.maxX <= shown[0].frame.minX - 5 && ht.frame.maxX > shown[0].frame.minX - 10, "字一直排到「移除」左边（不给「编辑」留空）")
            var hRemoved: UUID?
            hv.onRemove = { hRemoved = $0 }
            shown[0].performClick(nil)
            check(hRemoved == ctx.id, "移除：回调带那一条的 id")

            print("4. 样张")
            for (name, ap) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let host = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: h + 24))
                let win = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                win.appearance = NSAppearance(named: ap)
                win.contentView = host
                host.wantsLayer = true
                NSAppearance(named: ap)!.performAsCurrentDrawingAppearance { host.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor }
                let q = AgentQueueView()
                q.update([a, b, c])
                q.frame = NSRect(x: 12, y: 12, width: 276, height: q.preferredHeight)
                host.addSubview(q)
                host.layoutSubtreeIfNeeded()
                host.display()
                let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                NSAppearance(named: ap)!.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: rep) }
                try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/queue-\(name).png"))
            }
            print("  样张：\(out)/queue-light.png、\(out)/queue-dark.png")
        }
        MainActor.assumeIsolated { run() }

        print("\n通过 \(pass)，失败 \(fail)")
    }
}
