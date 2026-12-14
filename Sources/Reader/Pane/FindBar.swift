import AppKit
import UniCore

/// ⌘F 查找栏（2026-12-13 用户定：换成系统查找栏那个样子，工具栏右上角的搜索框去掉）。
///
/// 放在内容滚动视图的「查找栏位」（`NSScrollView.findBarView`，`NSTextFinderBarContainer`）：位置、显隐由系统摆——
/// 工具栏正下方、横贯整个内容区，和备忘录 / 文本编辑的查找栏同一个地方（实测：全尺寸内容视图下也不会被工具栏压住）。
/// 栏里全是系统控件：搜索框、计数、上一个 / 下一个（分段按钮）、完成；PDF 另有一枚开关搜索结果浮窗。
/// 只给 PDF：查找不走 `NSTextFinder`——要连 OCR 文字一起搜、跨行的词也要找到、先跳离当前位置最近的那处（`TextSearch` / `DocSession`）。
/// 笔记用引擎编辑区自己的系统查找栏（v0.43.0 `usesFindBar`，带替换，`MarkdownDocView.performFind`）。
/// 材质底上的字一律 `labelColor`（红线 4）。
final class FindBar: NSVisualEffectView, NSSearchFieldDelegate {
    let field = NSSearchField()
    let count = NSTextField(labelWithString: "")
    let arrows = NSSegmentedControl()
    let done = NSButton()
    let list = NSButton()

    /// 搜索词变了（边打边搜）。
    var onQuery: (String) -> Void = { _ in }
    var onNext: () -> Void = {}
    var onPrevious: () -> Void = {}
    /// 完成 / Esc：收起查找栏、清掉搜索。
    var onDone: () -> Void = {}
    var onToggleList: () -> Void = {}

    static let height: CGFloat = 36

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: Self.height))
        material = .headerView
        blendingMode = .withinWindow
        state = .followsWindowActiveState

        field.placeholderString = L("Find in Document")
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.target = self
        field.action = #selector(queryChanged)
        field.delegate = self

        count.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        count.textColor = .labelColor
        count.setContentHuggingPriority(.required, for: .horizontal)

        arrows.segmentCount = 2
        arrows.trackingMode = .momentary
        arrows.setImage(NSImage(systemSymbolName: "chevron.left", accessibilityDescription: L("Previous Match")), forSegment: 0)
        arrows.setImage(NSImage(systemSymbolName: "chevron.right", accessibilityDescription: L("Next Match")), forSegment: 1)
        arrows.setToolTip(L("Previous Match"), forSegment: 0)
        arrows.setToolTip(L("Next Match"), forSegment: 1)
        arrows.target = self
        arrows.action = #selector(arrowClicked)

        done.title = L("Done")
        done.bezelStyle = .push
        done.target = self
        done.action = #selector(doneClicked)

        list.image = NSImage(systemSymbolName: "list.bullet", accessibilityDescription: L("Search Results"))
        list.bezelStyle = .push
        list.imagePosition = .imageOnly
        list.target = self
        list.action = #selector(listClicked)

        let row = NSStackView(views: [field, count, arrows, list, done])
        row.orientation = .horizontal
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        row.translatesAutoresizingMaskIntoConstraints = false
        field.setContentHuggingPriority(.init(1), for: .horizontal)
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: Self.height),
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    /// 计数：搜索中 / 没有 / 第几处共几处；上 / 下一个有命中才能点。
    func update(query: String, searching: Bool, currentIndex: Int?, matchCount: Int) {
        if field.currentEditor() == nil, field.stringValue != query { field.stringValue = query }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let text: String
        if q.isEmpty { text = "" }
        else if searching { text = L("Searching…") }
        else if matchCount == 0 { text = L("No matches") }
        else { text = String(format: L("%d of %d"), (currentIndex ?? 0) + 1, matchCount) }
        if count.stringValue != text { count.stringValue = text }
        arrows.isEnabled = matchCount > 0
    }

    /// 结果浮窗开关：只有 PDF 有；开着时图标用强调色。
    func setListToggle(available: Bool, on: Bool) {
        list.isHidden = !available
        list.contentTintColor = on ? .controlAccentColor : .labelColor
        list.toolTip = on ? L("Hide Search Results") : L("Show Search Results")
    }

    /// 焦点给搜索框、全选（再按一次 ⌘F 就是改词）。
    func focus() {
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    @objc private func queryChanged() { onQuery(field.stringValue) }
    @objc private func arrowClicked() { arrows.selectedSegment == 0 ? onPrevious() : onNext() }
    @objc private func doneClicked() { onDone() }
    @objc private func listClicked() { onToggleList() }

    /// 回车 = 下一个，⇧回车 = 上一个，Esc = 完成（同系统查找栏）。
    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.insertNewline(_:)):
            NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? onPrevious() : onNext()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            onDone()
            return true
        default:
            return false
        }
    }
}
