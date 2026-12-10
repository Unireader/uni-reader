import AppKit

// 挂闭包的控件（清理方案 T14 / RD B16：原来散在阅读区气泡、右键菜单、Inspector 三个文件里）。

/// 带闭包的菜单项（阅读区右键菜单、卡片菜单共用）。
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, action handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    @objc private func fire() { handler() }
}

/// 带闭包的按钮。
final class ClosureButton: NSButton {
    private let handler: () -> Void
    init(action: @escaping () -> Void) {
        handler = action
        super.init(frame: .zero)
        target = self
        self.action = #selector(fire)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }
    @objc private func fire() { handler() }
}

/// 给一组按钮挂闭包（弹出气泡里的按钮用；随气泡一起释放）。
final class ButtonActions: NSObject {
    static var key: UInt8 = 0
    private var handlers: [ObjectIdentifier: () -> Void] = [:]

    func bind(_ b: NSButton, _ h: @escaping () -> Void) {
        handlers[ObjectIdentifier(b)] = h
        b.target = self
        b.action = #selector(fire(_:))
    }

    @objc private func fire(_ sender: NSButton) { handlers[ObjectIdentifier(sender)]?() }
}
