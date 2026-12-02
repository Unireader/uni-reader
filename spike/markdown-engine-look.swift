// 离线出样张：Markdown 引擎包（markdown-engine-native）在 UniReader 三种用法下的样子——
// Agent 回复（只读、系统颜色、小尺度）、批注气泡（只读、纸白钉死、小尺度）、整页笔记编辑区（页边 24、最宽 760）。
// 带标题 / 列表 / [[链接]] / callout / 表格 / 公式 / 代码 / ```grapher / ```anim。只看排版与配色，不当测试员（交互由用户实测）。
//
// 用法（Mac 上，先按 AGENTS.md 编过一次 Debug 包，build/dev 里才有引擎包和 grapher 的产物）：
//   D=build/dev/Build/Products/Debug; H=build/mdcore/src/apple/CMarkdownEngineNative.xcframework/macos-arm64_x86_64/Headers
//   O=/tmp/md-look && mkdir -p $O && cp spike/markdown-engine-look.swift $O/main.swift && \
//   swiftc -I $D -I $H -F $D -framework GrapherEmbed -framework GrapherKit -framework GrapherRender \
//     -Xlinker -rpath -Xlinker $D $D/MarkdownEngineNative.o $D/libmdcore.a \
//     -framework CoreText -framework CoreGraphics -framework AppKit \
//     Sources/Support/L.swift Sources/Markdown/FencedBlocks.swift Sources/Markdown/GrapherBlocks.swift \
//     Sources/Markdown/AnimBlocks.swift Sources/Anim/*.swift $O/main.swift -o $O/t && $O/t $O
// 出四张：$O/agent-light.png、$O/agent-dark.png、$O/bubble.png、$O/editor.png（编辑区里 grapher 是 Metal 视图，离屏截不到，那块是空的）
import AppKit
import MarkdownEngineNative

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/md-look"
_ = NSApplication.shared

let sample = #"""
# 极限与连续
正文段落，含 **加粗**、*斜体*、`行内代码`、==高亮== 和行内公式 $\lim_{n\to\infty} a_n = A$，中英文 mixed 排版。

## 二级标题
- 列表项一，链到 [[极限]]
- 列表项二，链到书页 [[高等数学#page=12]]
  1. 有序子项
  2. [x] 任务项
- 普通网址 https://example.com

> [!note] 提示
> callout 里的文字，含公式 $x^2$。

| 列 A | 列 B |
|:--|--:|
| 一 | $\frac{1}{2}$ |
| 二 | **粗** |

$$\int_0^1 f(x)\,dx = F(1) - F(0)$$

```swift
let x = 1 // 注释
print("hello")
```

```grapher
space
param s = 0.8 [-2, 2]
view: azimuth=30 elevation=30
surface S: (x^2 + y^2)/4; opacity=0.6
```

```anim
title Bubble sort
array A = [5, 1, 4, 2]
step Compare A[0] and A[1]
  mark A[0..1] active
  swap A[0] A[1]
```
"""#

func save(_ view: NSView, _ name: String, appearance: NSAppearance) {
    view.appearance = appearance
    view.layoutSubtreeIfNeeded()
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
    appearance.performAsCurrentDrawingAppearance {
        // 底：模拟面板 / 窗口底色
        view.cacheDisplay(in: view.bounds, to: rep)
    }
    let img = NSImage(size: view.bounds.size)
    img.addRepresentation(rep)
    let canvas = NSImage(size: view.bounds.size, flipped: false) { r in
        (appearance.name == .darkAqua ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.97, alpha: 1)).setFill()
        r.fill()
        img.draw(in: r)
        return true
    }
    guard let tiff = canvas.tiffRepresentation, let bmp = NSBitmapImageRep(data: tiff),
          let png = bmp.representation(using: .png, properties: [:]) else { return }
    try? png.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
    print("wrote \(out)/\(name).png  \(Int(view.bounds.width))x\(Int(view.bounds.height))")
}

func compact(_ e: MDEngine) {
    e.setHeadingScales([1.4, 1.25, 1.12, 1.05, 1.0, 1.0])
    e.setHeadingGaps([0.3, 0.25, 0.2, 0.15, 0.1, 0.1])
    e.setThemeValue(.listIndent, 16)
}

func system(_ e: MDEngine, _ a: NSAppearance, _ size: CGFloat) {
    e.setTheme(dark: a.name == .darkAqua, baseSize: Float(size))
    a.performAsCurrentDrawingAppearance {
        e.setThemeColor(.text, .labelColor)
        e.setThemeColor(.link, .linkColor)
        e.setThemeColor(.accent, .controlAccentColor)
    }
}

let wiki: (String) -> MDWikiInfo = { t in
    t.hasPrefix("高等数学#page=") ? MDWikiInfo(exists: true, display: "p.12", tooltip: "高等数学 · 第 12 页")
        : MDWikiInfo(exists: t == "极限")
}

@MainActor func run() {
    // ① Agent 回复（宽 420）
    for (name, a) in [("agent-light", NSAppearance(named: .aqua)!), ("agent-dark", NSAppearance(named: .darkAqua)!)] {
        let v = MarkdownStaticView(dark: a.name == .darkAqua, baseSize: 13)
        compact(v.engine)
        system(v.engine, a, 13)
        v.customBlocks = NoteCustomBlocks.make(engine: v.engine, live: false)
        v.markdown = sample
        let h = v.height(forWidth: 420)
        v.frame = NSRect(x: 0, y: 0, width: 420, height: h)
        save(v, name, appearance: a)
    }

    // ② 批注气泡（宽 240，纸白钉死；系统深色下也是浅色）
    do {
        let a = NSAppearance(named: .darkAqua)!
        let v = MarkdownStaticView(dark: false, baseSize: 12)
        compact(v.engine)
        v.engine.setTheme(dark: false, baseSize: 12)
        v.engine.setThemeColor(.text, rgba: 0x1F1F_21FF)
        v.engine.setThemeColor(.muted, rgba: 0x6B6B_6BFF)
        v.engine.setThemeColor(.marker, rgba: 0x8C8C_8CFF)
        v.customBlocks = NoteCustomBlocks.make(engine: v.engine, live: false)
        v.resolveWiki = wiki
        v.markdown = sample
        let h = v.height(forWidth: 240)
        let card = NSView(frame: NSRect(x: 0, y: 0, width: 264, height: h + 24))
        card.wantsLayer = true
        card.layer?.backgroundColor = NSColor(red: 1, green: 0.99, blue: 0.94, alpha: 1).cgColor
        v.frame = NSRect(x: 12, y: 12, width: 240, height: h)
        card.addSubview(v)
        save(card, "bubble", appearance: a)
    }

    // ③ 整页笔记编辑区（宽 900、高 1500；页边 24、最宽 760）
    do {
        let a = NSAppearance(named: .aqua)!
        let e = MDEngine(dark: false, baseSize: 15)
        e.setPage(top: 24, left: 24, bottom: 24, right: 24, maxWidth: 760)
        system(e, a, 15)
        a.performAsCurrentDrawingAppearance { e.setThemeColor(.background, .textBackgroundColor) }
        let editor = MarkdownEditorView(engine: e)
        editor.resolveWiki = wiki
        editor.customBlocks = NoteCustomBlocks.make(engine: e, live: true)
        let scroll = editor.makeScrollView()
        scroll.frame = NSRect(x: 0, y: 0, width: 900, height: 1500)
        editor.setText(sample)
        scroll.contentView.setFrameSize(NSSize(width: 900, height: 1500))
        editor.refresh()
        save(scroll, "editor", appearance: a)
    }
}

MainActor.assumeIsolated { run() }
