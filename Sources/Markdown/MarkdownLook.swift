import AppKit
import MarkdownEngineNative

// UniReader 这边对 Markdown 引擎包的几样公共配置（引擎 = 自家的 markdown-engine-native，Swift 模块 `MarkdownEngineNative`；
// 版本钉在 `scripts/build-mdcore.sh`，接入细则 docs/agents/BUILD-DETAILS.md「markdown-engine-native」）。
//
// 视图都是包里的：编辑用 `MarkdownEditorView`（整页笔记 `MarkdownDocView`、批注编辑框 `MarkdownEditorHost`），
// 只读用 `MarkdownStaticView`（Agent 回复 / 习题 / 日程说明经 `AgentMarkdownView`，批注气泡 `NoteBubbleNSView`）。
// 这里只放各处共用的：外观（颜色、标题尺度）、菜单文字、焦点判断。链接怎么开、图片去哪找跟工作区有关，
// 在 `WorkspaceWikiIndex.swift`（`noteImages` / `openNoteLink`）。

enum MarkdownLook {
    /// 批注编辑框、气泡、Agent 回复用的小尺度：引擎默认是给整页文档定的（一级标题 2 倍字号），放进几行字的笔记里太夸张。
    static let compactHeadingScales: [CGFloat] = [1.4, 1.25, 1.12, 1.05, 1.0, 1.0]
    static let compactHeadingGaps: [CGFloat] = [0.3, 0.25, 0.2, 0.15, 0.1, 0.1]
    static let compactListIndent: CGFloat = 16

    /// 视图里的菜单文字：先用 App 自己的翻译（`Localizable.strings`，键是英文原文），没有的再用包里自带的中英两套。
    /// 建视图前调一次（只生效一次）。
    static func installStrings() { _ = stringsInstalled }
    private static let stringsInstalled: Void = {
        let fallback = MDStrings.localize
        MDStrings.localize = { key in
            let v = NSLocalizedString(key, comment: "")
            return v != key ? v : fallback(key)
        }
    }()

    static func applyCompact(_ e: MDEngine) {
        e.setHeadingScales(compactHeadingScales)
        e.setHeadingGaps(compactHeadingGaps)
        e.setThemeValue(.listIndent, compactListIndent)
    }

    /// 跟系统外观走：引擎的深 / 浅调色板 + 正文 / 链接 / 强调色取系统颜色（红线 4：正文一律 labelColor）。
    /// `background` 给了就设成引擎的底色（编辑区每次都整块填底色）。深浅色变了要再调一次（视图的 `onAppearanceChange`）。
    static func applySystem(_ e: MDEngine, appearance: NSAppearance, fontSize: CGFloat, background: NSColor? = nil) {
        e.setTheme(dark: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua, baseSize: Float(fontSize))
        appearance.performAsCurrentDrawingAppearance {
            e.setThemeColor(.text, .labelColor)
            e.setThemeColor(.link, .linkColor)
            e.setThemeColor(.accent, .controlAccentColor)
            if let background { e.setThemeColor(.background, background) }
        }
    }

    /// 批注气泡：永远是纸白底（夜间也是），字色钉死，不跟系统外观走。
    static func applyPaper(_ e: MDEngine, fontSize: CGFloat) {
        e.setTheme(dark: false, baseSize: Float(fontSize))
        e.setThemeColor(.text, rgba: 0x1F1F_21FF)    // = NoteBubble.ink（0.12, 0.12, 0.13）
        e.setThemeColor(.muted, rgba: 0x6B6B_6BFF)   // 0.42 灰
        e.setThemeColor(.marker, rgba: 0x8C8C_8CFF)  // 0.55 灰
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
            e.setThemeColor(.link, .systemBlue)
        }
    }
}

/// 第一响应者是不是 Markdown 编辑区（它不是 `NSText`）：撤销 / 重做要让给它（`MenuActions.textEditingHasFocus`）。
@MainActor
func markdownEditorHasFocus() -> Bool {
    NSApp.keyWindow?.firstResponder is MarkdownEditorView
}

/// 编辑区或只读正文（选中了文字时它是第一响应者）：阅读区 / 草稿纸的单键快捷键别抢这一下
/// （原来它们是 `NSTextView`，按 `is NSText` 就放行了）。
@MainActor
func markdownTextHasFocus() -> Bool {
    markdownEditorHasFocus() || NSApp.keyWindow?.firstResponder is MarkdownStaticView
}
