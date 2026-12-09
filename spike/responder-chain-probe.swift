// 编辑菜单动作落在哪（清理方案 T4 / §7 第 1 条）：`swift spike/responder-chain-probe.swift`
//
// 一扇窗口，窗口控制器实现七个编辑动作当兜底；窗口里放「自绘视图（代表阅读区）/ 文本框 / 文本视图 / 网页」，
// 依次让它们当第一响应者，看菜单项（target = nil）的每个动作沿响应者链落到谁、可不可用。
// 结论记在 CLEANUP-PLAN 第 67 项。
import AppKit
import WebKit

let edits: [(String, Selector)] = [
    ("undo", Selector(("undo:"))), ("redo", Selector(("redo:"))),
    ("cut", #selector(NSText.cut(_:))), ("copy", #selector(NSText.copy(_:))), ("paste", #selector(NSText.paste(_:))),
    ("delete", #selector(NSText.delete(_:))), ("selectAll", #selector(NSText.selectAll(_:))),
]

/// 代表阅读区：自己实现七个动作。
final class Surface: NSView, NSMenuItemValidation {
    override var acceptsFirstResponder: Bool { true }
    @objc func undo(_ s: Any?) {}
    @objc func redo(_ s: Any?) {}
    @objc func cut(_ s: Any?) {}
    @objc func copy(_ s: Any?) {}
    @objc func paste(_ s: Any?) {}
    @objc func delete(_ s: Any?) {}
    @objc override func selectAll(_ s: Any?) {}
    func validateMenuItem(_ m: NSMenuItem) -> Bool { true }
}

/// 窗口控制器当兜底（焦点在窗口本身时转给阅读区）。
final class Controller: NSWindowController, NSMenuItemValidation {
    @objc func undo(_ s: Any?) {}
    @objc func redo(_ s: Any?) {}
    @objc func cut(_ s: Any?) {}
    @objc func copy(_ s: Any?) {}
    @objc func paste(_ s: Any?) {}
    @objc func delete(_ s: Any?) {}
    @objc override func selectAll(_ s: Any?) {}
    func validateMenuItem(_ m: NSMenuItem) -> Bool { true }
}

func name(_ o: AnyObject?) -> String {
    guard let o else { return "（没人）" }
    let n = String(describing: type(of: o))
    return n.replacingOccurrences(of: "responder_chain_probe.", with: "")
}

/// 照 `sendAction(_:to:nil)` 的找法手走一遍：第一响应者 → nextResponder … → 窗口 → 窗口的代理 → NSApp → App 代理。
func walk(_ w: NSWindow, _ sel: Selector) -> AnyObject? {
    var r: NSResponder? = w.firstResponder
    while let x = r {
        if x.responds(to: sel) { return x }
        r = x.nextResponder
    }
    if let d = w.delegate as AnyObject?, d.responds(to: sel) { return d }
    if NSApp.responds(to: sel) { return NSApp }
    if let d = NSApp.delegate as AnyObject?, d.responds(to: sel) { return d }
    return nil
}

func enabled(_ target: AnyObject?, _ sel: Selector) -> String {
    guard let t = target else { return "灰" }
    let item = NSMenuItem(title: "", action: sel, keyEquivalent: "")
    if let v = t as? NSMenuItemValidation { return v.validateMenuItem(item) ? "可用" : "灰" }
    if let v = t as? NSUserInterfaceValidations { return v.validateUserInterfaceItem(item) ? "可用" : "灰" }
    return "可用"
}

final class Delegate: NSObject, NSApplicationDelegate {
    var wc: Controller!
    func applicationDidFinishLaunching(_ n: Notification) {
        let w = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 900, height: 400),
                         styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        wc = Controller(window: w)
        let root = NSView(frame: w.contentRect(forFrameRect: w.frame))
        w.contentView = root
        let surface = Surface(frame: NSRect(x: 10, y: 10, width: 200, height: 300))
        let field = NSTextField(frame: NSRect(x: 220, y: 300, width: 200, height: 24))
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 220, y: 10, width: 200, height: 250)
        let text = scroll.documentView as! NSTextView
        text.allowsUndo = true
        let web = WKWebView(frame: NSRect(x: 440, y: 10, width: 400, height: 300))
        web.loadHTMLString("<textarea autofocus>hello</textarea>", baseURL: nil)
        [surface, field, scroll, web].forEach(root.addSubview)
        wc.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            print("NSWindow 自己接 undo: \(NSWindow.instancesRespond(to: Selector(("undo:"))))，redo: \(NSWindow.instancesRespond(to: Selector(("redo:"))))")
            print("窗口的 nextResponder = \(name(w.nextResponder))；窗口代理 = \(name(w.delegate as AnyObject?))；key 窗口？\(w.isKeyWindow)")
            let cases: [(String, NSResponder?)] = [("窗口本身", nil), ("自绘视图", surface), ("文本框", field),
                                                    ("文本视图", text), ("网页", web)]
            for (label, r) in cases {
                w.makeFirstResponder(r)
                print("\n【第一响应者 = \(label)（实际 \(name(w.firstResponder))）】")
                for (n, sel) in edits {
                    let byWalk = walk(w, sel)
                    let bySystem = NSApp.target(forAction: sel, to: nil, from: nil) as AnyObject?
                    let sys = w.isKeyWindow ? "；系统找到 \(name(bySystem))" : ""
                    print("  \(n)：手走落到 \(name(byWalk))（\(enabled(byWalk, sel))）\(sys)")
                }
            }
            NSApp.terminate(nil)
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let d = Delegate()
app.delegate = d
app.run()
