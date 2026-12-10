import AppKit
import UniCore

/// 复制习题的文字（`EXERCISE-PLAN.md §34`）：练习页右键与 ⌘C、列表右键（可多选）都走这里；写什么在 `ExerciseCopyText`。
@MainActor
enum ExerciseCopy {
    static func copy(_ items: [Exercise], to pb: NSPasteboard = .general) {
        guard !items.isEmpty else { return }
        pb.clearContents()
        pb.setString(ExerciseCopyText.text(items), forType: .string)
    }

    /// 菜单项「复制题目」/「复制 N 道题目」。
    static func menuItem(_ items: [Exercise]) -> NSMenuItem {
        let title = items.count == 1 ? L("Copy Question") : String(format: L("Copy %d Questions"), items.count)
        return ClosureMenuItem(title) { copy(items) }
    }
}
