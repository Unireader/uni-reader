import AppKit

/// 从上往下排的空视图（滚动视图的 documentView、卡片正文底板…）。全 App 一份（原来三份：气泡、⌘P、习题练习页各写一个）。
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
