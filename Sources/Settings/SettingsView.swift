import AppKit
import SwiftUI
import UniCore

/// 设置窗的标签页；顺序即标题栏里的顺序。图标/文案放这里，窗口壳（`SettingsTabController`）直接取用。
enum SettingsTab: CaseIterable {
    case general, tablet, reading, servers, shortcuts, agent, diagnostics

    var title: String {
        switch self {
        case .general: return L("General")
        case .tablet: return L("Tablet")
        case .reading: return L("Reading")
        case .servers: return L("Servers")
        case .shortcuts: return L("Shortcuts")
        case .agent: return L("Agent")
        case .diagnostics: return L("Diagnostics")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gear"
        case .tablet: return "ipad"
        case .reading: return "book"
        case .servers: return "server.rack"
        case .shortcuts: return "keyboard"
        case .agent: return "terminal"
        case .diagnostics: return "stopwatch"
        }
    }
}

/// 标准设置页（⌘,）的**一页**内容：持久化到 UserDefaults，全窗口共享。
/// 例外：API key 这类密钥存 Keychain（见 `PaddleOCR.apiKey()`），不落 UserDefaults 明文。
///
/// 标签条不在这里：分页由 AppKit 的 `NSTabViewController`（`.toolbar` 样式）管，标签住在标题栏里，
/// 与系统各 app 的设置窗同款（见 `SettingsTabController`）。之前用 SwiftUI `TabView`：装进普通
/// `NSWindow` 后它把标签条画在标题栏**下面**、自带一层更浅的底色和分隔线，两条灰叠着像错位。
/// 尺寸也由窗口管（初始大小 / 最小值 / 可缩放 / 记住用户拖过的大小），这里不定 frame。
struct SettingsView: View {
    let tab: SettingsTab

    @EnvironmentObject private var app: AppModel
    @ObservedObject private var updater = UpdaterService.shared
    @ObservedObject private var agentPanel = AgentPanelModel.shared

    @AppStorage(NightMode.autoKey) private var autoNightMode = false
    @AppStorage(TabsModel.ShareKind.pdf.settingKey) private var shareTabPDF = true
    @AppStorage(TabsModel.ShareKind.exercise.settingKey) private var shareTabExercise = true
    @AppStorage(TabsModel.ShareKind.markdown.settingKey) private var shareTabMarkdown = true
    /// 只有一个标签时也显示标签页栏（`ReaderWindowController.alwaysShowTabBarKey`，各阅读窗听 UserDefaults 变化当场开合）。
    @AppStorage(ReaderWindowController.alwaysShowTabBarKey) private var alwaysShowTabBar = false
    @AppStorage(ReaderPaneController.scrollInterpKey) private var scrollInterp = ReaderPaneController.scrollInterpDefault      // true=时间戳插值 / false=纯低通
    @AppStorage(LANServer.autoStartKey) private var autoStartServer = false
    @AppStorage(PaddleOCR.engineKey) private var ocrEngine = OCRBackend.off   // 取值见 `OCRBackend`；键与 `PaddleOCR.engineKey` 一致
    @State private var ocrPaddleKey = ""   // Paddle API key：存 Keychain（不进 UserDefaults），见 `PaddleOCR.apiKey()`
    /// 本机 OCR 服务地址：空 = 用 `LocalOCR.defaultAddress`。键与读取方 `LocalOCR.storedAddress` 必须同一把。
    @AppStorage(LocalOCR.addressKey) private var ocrLocalAddress = ""
    @State private var ocrLocalStatus: String?
    @State private var ocrLocalChecking = false
    /// 页图缓存上限（MB，= 真实占用；计费系数见 `PageRenderEngine.copiesPerImage`）。
    /// ⚠️ 默认值与启动时那句（`AppDelegate.applicationDidFinishLaunching`）**必须一致**：两处都用 `PageRenderEngine.cacheLimitDefaultMB`。
    @AppStorage(PageRenderEngine.cacheLimitKey) private var renderCacheMB = PageRenderEngine.cacheLimitDefaultMB
    // 扫描页增强参数（`ScanEnhanceParams`，键与默认值以那边为准）。阅读区听 UserDefaults 变化、防抖后按新参数出图。
    @AppStorage(ScanEnhanceParams.Key.denoise) private var enhDenoise = ScanEnhanceParams.defaults.denoise
    @AppStorage(ScanEnhanceParams.Key.whitePoint) private var enhWhitePoint = ScanEnhanceParams.defaults.whitePoint
    @AppStorage(ScanEnhanceParams.Key.inkDarken) private var enhInkDarken = ScanEnhanceParams.defaults.inkDarken
    @AppStorage(ScanEnhanceParams.Key.sharpen) private var enhSharpen = ScanEnhanceParams.defaults.sharpen
    @AppStorage(ScanEnhanceParams.Key.grayscale) private var enhGrayscale = ScanEnhanceParams.defaults.grayscale
    @AppStorage(ScanEnhanceParams.Key.supersample) private var enhSupersample = ScanEnhanceParams.defaults.supersample
    /// 笔记气泡跟不跟页缩放（默认关 = 固定尺寸；阅读区 `ReaderView+Overlay` 读同一个键）。
    @AppStorage(NoteBubble.followsZoomKey) private var bubbleFollowsZoom = false
    /// 气泡正文字号 / 编辑框字号（阅读区与 `MarkdownNoteEditor` 各读自己那个键）。
    @AppStorage(NoteBubble.fontSizeKey) private var bubbleFontSize = Int(NoteBubble.fixedFont)
    @AppStorage(NoteBubble.editorFontSizeKey) private var editorFontSize = Int(NoteBubble.defaultEditorFont)
    @AppStorage(NoteBubble.minWidthKey) private var bubbleMinWidth = Int(NoteBubble.fixedMinWidth)
    @AppStorage(NoteBubble.maxWidthKey) private var bubbleMaxWidth = Int(NoteBubble.fixedMaxWidth)
    /// 标签切到前台 / 换了内容时侧栏定位到它（`SidebarViewController.autoRevealKey`，默认开；侧栏每次用时现读）。
    @AppStorage(SidebarViewController.autoRevealKey) private var sidebarAutoReveal = true
    /// 中英文自动间距（`MarkdownLook.cjkSpacingKey`，默认开；各 Markdown 视图听 UserDefaults 变化当场换）。
    @AppStorage(MarkdownLook.cjkSpacingKey) private var cjkSpacing = true
    /// 编辑时链接地址收成图标（`LinkURLPopover.collapseKey`，默认开；开着的编辑区听 UserDefaults 变化当场换）。
    @AppStorage(LinkURLPopover.collapseKey) private var collapseLinkURLs = true
    /// 编辑时长公式照样显示成公式、点了弹框改（`MathPopover.collapseKey`，默认开）。
    @AppStorage(MathPopover.collapseKey) private var collapseLongMath = true
    /// 笔记阅读背景（`MarkdownLook.readingTintKey` / `readingPatternKey`，整页笔记和笔记小窗听 UserDefaults 变化当场换）。
    @AppStorage(MarkdownLook.readingTintKey) private var readingTint = false
    @AppStorage(MarkdownLook.readingPatternKey) private var readingPattern = MarkdownLook.ReadingPattern.none.rawValue
    /// 搜索切换命中时是否播放高亮闪烁动画（阅读区 `ReaderView+Follow` 读同一个键）。
    @AppStorage(ReaderView.matchPulseKey) private var matchPulseEnabled = ReaderView.matchPulseDefault
    /// 框选文字再框到已选中区域时：true=合并（保留原有，只新增没框过的部分）、false=反选（重叠部分
    /// 互相取消，同 Finder 图标视图 ⌘+拖惯例）。阅读区 `ReaderView+TextSelect` 读同一个键。
    @AppStorage(ReaderView.boxSelectMergeKey) private var boxSelectOverlapMerge = ReaderView.boxSelectMergeDefault
    /// 备份与回收站三项（`BACKUP-PLAN.md`）。**键名与 `BackupService.enabled` /
    /// `BackupService.intervalHours` / `WorkspaceManager.trashRetention` 的 getter 一一对应**，
    /// 默认值也必须一致——两边对不上就是「设置页显示一套、实际跑另一套」。
    @AppStorage(BackupService.enabledKey) private var backupEnabled = BackupService.enabledDefault
    @AppStorage(BackupService.intervalKey) private var backupIntervalHours = BackupService.intervalDefault
    @AppStorage(WorkspaceManager.trashRetentionKey) private var trashRetentionDays = WorkspaceManager.trashRetentionDefault.rawValue

    var body: some View {
        switch tab {
        case .general: generalTab
        case .tablet: tabletTab
        case .reading: readingTab
        case .servers: ServerSettingsView()
        case .shortcuts: ShortcutsSettings()
        case .agent: MCPSettingsView(mcp: app.mcp)
        case .diagnostics: diagnosticsTab
        }
    }

    /// 诊断：最近几次打开文档各花了多久、卡在哪一段（`OpenStats`，同一份也进 ws 日志）。
    private var diagnosticsTab: some View {
        Form {
            Section {
                // 每秒重算（同「渲染」区块的理由：设置窗不销毁，静态取值会一直是旧快照）。
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let recs = OpenStats.records
                    // 复制按钮放在同一个每秒重算的闭包里，「没记录就置灰」才会跟着刷新。
                    LabeledContent {
                        Button(L("Copy")) { copyToPasteboard(timingsText(recs)) }
                            .disabled(recs.isEmpty)
                    } label: {
                        Text(L("All records as text (one line per open)"))
                    }
                    if recs.isEmpty {
                        Text(L("No document opened yet in this session."))
                    } else {
                        ForEach(recs) { r in openRecordRow(r) }
                    }
                }
            } header: {
                Text(L("Open timings (recent)"))
            } footer: {
                Text(L("Phases are the synchronous load steps; marks are background work arriving, timed from the click. Also written to ~/Library/Logs/UniReader-ws.log when that file exists."))
            }
        }
        .formStyle(.grouped)
    }

    /// 复制用的文本：每次打开一行（开始时刻 + `OpenTrace.summary`），最新在前。
    private func timingsText(_ recs: [OpenTrace]) -> String {
        recs.map { "\($0.startedAt.formatted(date: .numeric, time: .standard)) \($0.summary)" }
            .joined(separator: "\n")
    }

    private func copyToPasteboard(_ s: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(s, forType: .string)
    }

    @ViewBuilder private func openRecordRow(_ r: OpenTrace) -> some View {
        DisclosureGroup {
            ForEach(Array(r.phases.enumerated()), id: \.offset) { _, p in
                LabeledContent {
                    Text("\(Int(p.ms.rounded())) ms" + (p.detail.isEmpty ? "" : " · \(p.detail)"))
                } label: {
                    Text(p.name)
                }
            }
            ForEach(Array(r.marks.enumerated()), id: \.offset) { _, m in
                LabeledContent {
                    Text("+\(Int(m.atMs.rounded())) ms" + (m.detail.isEmpty ? "" : " · \(m.detail)"))
                } label: {
                    Text(m.name)
                }
            }
        } label: {
            LabeledContent {
                Text("\(Int(r.loadMs.rounded())) ms")
            } label: {
                Text("\(r.startedAt.formatted(date: .omitted, time: .standard)) · \(r.title)")
                    .lineLimit(1)
            }
        }
    }

    /// 通用：外观（夜间模式自动化）+ 工具栏按钮显隐。
    private var generalTab: some View {
        Form {
            Section {
                Toggle(L("Auto Night Mode (follow system Dark Mode)"), isOn: $autoNightMode)
            } header: {
                Text(L("Appearance"))
            } footer: {
                Text(L("When on, Night Mode follows the system appearance automatically."))
            }

            Section {
                Toggle(L("Always Show Tab Bar"), isOn: $alwaysShowTabBar)
            } header: {
                Text(L("Tabs"))
            } footer: {
                Text(L("Show the tab bar even when a window has only one tab."))
            }

            Section {
                Toggle(L("PDF"), isOn: $shareTabPDF)
                Toggle(L("Exercises"), isOn: $shareTabExercise)
                Toggle(L("Markdown Notes"), isOn: $shareTabMarkdown)
            } header: {
                Text(L("Share One Tab Within a Folder"))
            } footer: {
                Text(L("When on, items opened by a plain click in the same sidebar group or folder replace each other in one tab. ⌘-click or right-click › Open in New Tab opens an independent tab."))
            }

            Section {
                Toggle(L("Reveal the current tab in the sidebar"), isOn: $sidebarAutoReveal)
            } header: {
                Text(L("Sidebar"))
            } footer: {
                Text(L("When a tab comes to the front or shows something else, the sidebar expands its group or folder, selects it and scrolls it into view. Off: it is only selected when already visible. You can always do it by hand with View › Reveal Current Tab in Sidebar (⇧⌘J by default)."))
            }

            updatesSection

            // Agent 总开关（用户 2026-09-19）。关掉：工具栏开关不显示、菜单项灰掉、框选截图不再问要不要发给它；进程当场关掉。
            Section {
                Toggle(L("Agent Panel"), isOn: Binding(get: { agentPanel.enabled },
                                                       set: { agentPanel.setEnabled($0) }))
            } header: {
                Text(L("AI"))
            } footer: {
                Text(L("Turning it off hides the Agent toolbar button and menu item, and ⌥-drag screenshots are no longer offered to it. A running agent is closed."))
            }

            // 工具栏的显隐/排序改走**系统那套**（`NSToolbar` 自带的自定义，见 `ReaderWindowController+Toolbar`），
            // 这里只留一句指路——设置页再放一份开关就是两套状态打架。
            Section {
                Text(L("Right-click the toolbar in a reading window and choose “Customize Toolbar…” to add, remove or rearrange buttons."))
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text(L("Toolbar"))
            }

            // 图片笔记的图片本体（`IMAGE-NOTE-PLAN.md §8`）：设置窗是 App 级的、图片是工作区级的，
            // 所以按**此刻开着的工作区**逐个列一行。每秒重算（同诊断页的理由：设置窗不销毁，静态取值会一直是旧数）。
            Section {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let managers = WorkspaceRegistry.shared.openManagers
                    if managers.isEmpty {
                        Text(L("No workspace is open.")).foregroundStyle(.secondary)
                    } else {
                        ForEach(managers, id: \.folder) { ws in imageStatsRow(ws) }
                    }
                }
            } header: {
                Text(L("Image Notes"))
            } footer: {
                Text(L("Images live inside the workspace package. An image whose notes are all deleted becomes pending; it is removed for good 30 days later (undo the deletion before then to keep it)."))
            }

            backupSection
        }
        .formStyle(.grouped)
    }

    // MARK: - 兜底（回收站 + 定时备份，`BACKUP-PLAN.md`）


    /// 🔴 这三项**必须走 `@AppStorage`，不能拿 `Binding(get:set:)` 包一个静态属性**
    /// （2026-09-21 用户报「选不了其他选项」）：那种写法下 body 里没有任何 SwiftUI 状态被读到，
    /// 选完之后视图不重算，Picker 立刻按旧值画回去 —— 看起来就是「点了没反应」。
    /// 这里绑的是 `BackupService` / `WorkspaceManager` 读的**同一批 UserDefaults 键**，
    /// 键名写错就是各写各的，改这几行务必对着那两处的 getter 核一遍。
    private var backupSection: some View {
        Section {
            Toggle(L("Back up the library automatically"), isOn: $backupEnabled)
                .onChange(of: backupEnabled) { _, _ in BackupService.shared.restartTimer() }
            Picker(L("Backup frequency"), selection: $backupIntervalHours) {
                // 预设 tag（Sparkle 那一节同款写法），避免 Picker 撞上非预设值显示空白；几档与文字在 `BackupService`
                ForEach(BackupService.intervalChoices, id: \.self) { h in Text(BackupService.intervalTitle(h)).tag(h) }
            }
            .disabled(!backupEnabled)
            .onChange(of: backupIntervalHours) { _, _ in BackupService.shared.restartTimer() }
            Picker(L("Keep deleted items"), selection: $trashRetentionDays) {
                ForEach(Trash.Retention.allCases, id: \.self) { r in Text(r.title).tag(r.rawValue) }
            }
            TimelineView(.periodic(from: .now, by: 2)) { _ in
                let managers = WorkspaceRegistry.shared.openManagers
                if managers.isEmpty {
                    Text(L("No workspace is open.")).foregroundStyle(.secondary)
                } else {
                    ForEach(managers, id: \.folder) { ws in backupStatsRow(ws) }
                }
            }
        } header: {
            Text(L("Backups"))
        } footer: {
            Text(L("A snapshot of the library (every stroke, note and highlight) is kept inside the workspace: the 5 most recent, one a day for a week, one a week for a month. Deleted documents and ink layers are kept in Recently Deleted — open it from File ▸ Recently Deleted."))
        }
    }

    /// 一个工作区的备份账：「N 份 · 占用 · 上次」。按钮开那张面板（列表 / 立即备份 / 还原都在那里）。
    @ViewBuilder private func backupStatsRow(_ ws: WorkspaceManager) -> some View {
        let items = ws.folder.map { BackupService.items(in: $0) } ?? []
        let bytes = items.reduce(Int64(0)) { $0 + $1.bytes }
        LabeledContent {
            // 面板要弹在**那个工作区的阅读窗**上（设置窗此刻才是 key 窗口）：眼下在用的那个标签，先切到前面
            Button(L("Manage…")) { AppDelegate.shared?.showWorkspaceBackups(for: ws) }
        } label: {
            Text(ws.name)
            Text(items.isEmpty
                 ? L("No backups yet.")
                 : String(format: L("%d backups · %@ · last %@"), items.count,
                          ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file),
                          items[0].date.formatted(date: .abbreviated, time: .shortened)))
        }
    }

    // MARK: - 更新（Sparkle）

    /// 频率选项（秒）。Sparkle 下限 1 小时，所以最小给到每小时。
    private static let updateIntervalOptions: [(label: String, seconds: TimeInterval)] = [
        (L("Hourly"), 3600),
        (L("Daily"), 86400),
        (L("Weekly"), 604800),
    ]

    /// 把 Sparkle 当前的 `updateCheckInterval` 吸附到最近的预设选项，保证 Picker 永远有一个
    /// 匹配的 tag（否则非预设值会让 Picker 显示空白）。
    private var snappedUpdateInterval: TimeInterval {
        let current = updater.checkInterval
        return Self.updateIntervalOptions
            .min { abs($0.seconds - current) < abs($1.seconds - current) }?
            .seconds ?? 86400
    }

    private var lastCheckedLabel: String {
        guard let date = updater.lastChecked else { return L("Never") }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private var updatesSection: some View {
        Section {
            Toggle(L("Automatically check for updates"), isOn: Binding(
                get: { updater.autoCheck },
                set: { updater.autoCheck = $0 }
            ))
            Picker(L("Check frequency"), selection: Binding(
                get: { snappedUpdateInterval },
                set: { updater.setUpdateInterval($0) }
            )) {
                ForEach(Self.updateIntervalOptions, id: \.seconds) { option in
                    Text(option.label).tag(option.seconds)
                }
            }
            .disabled(!updater.autoCheck)
            LabeledContent(L("Current version"), value: "\(updater.currentVersion) (\(updater.currentBuild))")
            LabeledContent(L("Last checked"), value: lastCheckedLabel)
            HStack {
                Spacer()
                Button(L("Check Now")) { updater.checkForUpdates() }
                    .disabled(!updater.canCheck)
            }
        } header: {
            Text(L("Updates"))
        } footer: {
            Text(L("Updates are signed with EdDSA, downloaded over HTTPS, and installed by Sparkle's helper."))
        }
    }

    /// 一个工作区的图片账：「图片 N 张 · 待删除 M 张 · 占用」+「立即清理」。
    @ViewBuilder private func imageStatsRow(_ ws: WorkspaceManager) -> some View {
        let s = ws.imageStats()
        LabeledContent {
            Button(L("Clean Up Now")) { _ = ws.purgeImagesNow() }
                .disabled(s.orphaned == 0)
        } label: {
            Text(ws.name)
            Text(String(format: L("%d images · %d pending deletion · %@"), s.total, s.orphaned,
                        ByteCountFormatter.string(fromByteCount: s.bytes, countStyle: .file)))
        }
    }

    /// 平板：滚动跟随算法 + 服务开机自启。
    private var tabletTab: some View {
        Form {
            Section {
                Picker(L("Delay handling"), selection: $scrollInterp) {
                    Text(L("Interpolation")).tag(true)
                    Text(L("Low-pass")).tag(false)
                }
            } header: {
                Text(L("Tablet Scroll Follow"))
            } footer: {
                Text(L("Interpolation tracks fast flings tighter; Low-pass is simpler and smoother on LAN."))
            }

            Section {
                Toggle(L("Start tablet service on launch"), isOn: $autoStartServer)
                    .onChange(of: autoStartServer) { _, on in
                        if on, !app.server.isRunning { app.server.start() }   // 打开即启，立即生效
                    }
            } header: {
                Text(L("Tablet Service"))
            }
        }
        .formStyle(.grouped)
    }

    /// 阅读：页图渲染缓存 + 文字识别（OCR）。
    private var readingTab: some View {
        Form {
            // 笔记气泡的尺寸口径（`NoteBubble`）：默认固定尺寸；打开 = 2026-08-27 那套「跟页缩放」（三端契约的比例）。
            // 字号两档分开设（用户 2026-09-13）：气泡是看的、编辑框是写的，想要的大小不一样。
            Section {
                Picker(L("Note bubble text size"), selection: $bubbleFontSize) {
                    ForEach(NoteBubble.fontSizeChoices, id: \.self) { Text("\($0) pt").tag($0) }
                }
                Picker(L("Note editor text size"), selection: $editorFontSize) {
                    ForEach(NoteBubble.fontSizeChoices, id: \.self) { Text("\($0) pt").tag($0) }
                }
                // 宽度：短文按内容收窄，落在最小…最大之间（用户 2026-09-13）。两个数互相钳住，最小永远不超过最大。
                Stepper(value: $bubbleMinWidth, in: NoteBubble.widthRange, step: NoteBubble.widthStep) {
                    LabeledContent(L("Note bubble min width"), value: "\(bubbleMinWidth) pt")
                }
                .onChange(of: bubbleMinWidth) { _, v in if bubbleMaxWidth < v { bubbleMaxWidth = v } }
                Stepper(value: $bubbleMaxWidth, in: NoteBubble.widthRange, step: NoteBubble.widthStep) {
                    LabeledContent(L("Note bubble max width"), value: "\(bubbleMaxWidth) pt")
                }
                .onChange(of: bubbleMaxWidth) { _, v in if bubbleMinWidth > v { bubbleMinWidth = v } }
                Toggle(L("Note bubbles follow page zoom"), isOn: $bubbleFollowsZoom)
            } header: {
                Text(L("Notes"))
            } footer: {
                Text(L("Text size and widths apply to expanded text and image notes on the page; a short note shrinks to its content between the min and max width. Editor size applies to the note editor. Follow page zoom off: bubbles keep a fixed size on screen; on: they scale with the page, like on the tablet."))
            }

            Section {
                Toggle(L("Space between Chinese and Latin text"), isOn: $cjkSpacing)
                Toggle(L("Show link addresses as an icon while editing"), isOn: $collapseLinkURLs)
                    .help(L("While editing a link, its address shows as one link icon; click the icon to change the address."))
                Toggle(L("Edit long formulas in a popover"), isOn: $collapseLongMath)
                    .help(L("While editing, a long formula stays typeset; click it, or select it and press Return, to change it in a popover with a live preview."))
            } header: {
                Text("Markdown")
            } footer: {
                Text(L("Where Chinese characters touch Latin letters or digits, leave a quarter-width gap on screen, like Word's “adjust space between Asian and Latin text”. Only the display changes: the note text and what you copy stay as written. Applies to notes, the note editor, note bubbles and Agent replies."))
            }

            Section {
                Toggle(L("Paper Color"), isOn: $readingTint)
                Picker(L("Pattern"), selection: $readingPattern) {
                    ForEach(MarkdownLook.ReadingPattern.allCases, id: \.rawValue) { p in
                        Text(p.title).tag(p.rawValue)
                    }
                }
            } header: {
                Text(L("Note Background"))
            } footer: {
                Text(L("Applies to note tabs and note windows. The pattern sits under the text and scrolls with it."))
            }

            Section {
                Toggle(L("Flash active search match"), isOn: $matchPulseEnabled)
            } header: {
                Text(L("Search"))
            } footer: {
                Text(L("When switching between search matches, briefly flash the current match to help you spot it. Off: the match is highlighted directly with no animation."))
            }

            Section {
                Picker(L("Overlapping box selection"), selection: $boxSelectOverlapMerge) {
                    Text(L("Merge")).tag(true)
                    Text(L("Invert")).tag(false)
                }
            } header: {
                Text(L("Text Selection"))
            } footer: {
                Text(L("When ⌘-dragging a new box over text you already selected: Merge keeps the existing selection and only adds the new part. Invert deselects the overlapping part instead, like ⌘-dragging a fresh rubber band in Finder's icon view."))
            }

            Section {
                Picker(L("Page render cache limit"), selection: $renderCacheMB) {
                    Text("128 MB").tag(128)
                    Text("256 MB").tag(256)
                    Text("512 MB").tag(512)
                    Text("1 GB").tag(1024)
                }
                .onChange(of: renderCacheMB) { _, mb in PageRenderEngine.shared.setCacheLimitMB(mb) }
                // 每秒重算：设置窗不销毁，静态取值会一直显示第一次打开时的快照（诊断时被这个骗过一次）。
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    memoryDiagRows(MemoryDiag.snapshot())
                }
                // 复制的是 `MemoryDiag.report()` 那份纯文本（同一份快照的多行版，排查时直接贴出来）。
                LabeledContent {
                    Button(L("Copy")) {
                        copyToPasteboard("\(Date.now.formatted(date: .numeric, time: .standard))\n" + MemoryDiag.report())
                    }
                } label: {
                    Text(L("Memory figures as text"))
                }
            } header: {
                Text(L("Rendering"))
            } footer: {
                Text(L("The limit covers all page bitmaps in memory: those shown in windows plus the cache; the cache yields room to what windows hold. Every bitmap also has a CoreAnimation copy of the same size, already counted here."))
            }

            Section {
                LabeledContent(L("Noise reduction")) { Slider(value: $enhDenoise, in: 0...1) }
                LabeledContent(L("Background whitening")) {
                    // 滑块往右 = 推白更狠 = 白点更低，所以反着映射
                    Slider(value: Binding(get: { 1.78 - enhWhitePoint }, set: { enhWhitePoint = 1.78 - $0 }),
                           in: 0.80...0.98)
                }
                LabeledContent(L("Darken text")) { Slider(value: $enhInkDarken, in: 0...1) }
                LabeledContent(L("Sharpen")) { Slider(value: $enhSharpen, in: 0...1) }
                Toggle(L("Black and white"), isOn: $enhGrayscale)
                Toggle(L("Fine processing (slower)"), isOn: $enhSupersample)
                LabeledContent {
                    Button(L("Restore Defaults")) {
                        let z = ScanEnhanceParams.defaults
                        enhDenoise = z.denoise; enhWhitePoint = z.whitePoint; enhInkDarken = z.inkDarken
                        enhSharpen = z.sharpen; enhGrayscale = z.grayscale; enhSupersample = z.supersample
                    }
                } label: { EmptyView() }
            } header: {
                Text(L("Scanned Page Enhancement"))
            } footer: {
                Text(L("Turn it on per document with View › Enhance Scanned Pages. It only changes how pages are drawn on this Mac; the PDF file is not modified. Black and white removes color noise but also turns color figures gray. Fine processing works at twice the resolution for smoother text edges and takes longer per page."))
            }

            Section {
                Picker(L("OCR Engine"), selection: $ocrEngine) {
                    Text(L("Off")).tag(OCRBackend.off)
                    Text(L("Paddle OCR (API)")).tag(OCRBackend.paddle)
                    Text(L("Local OCR Service (PP-OCRv6)")).tag(OCRBackend.local)
                }
                if ocrEngine == .paddle {
                    SecureField(L("Paddle API Key"), text: $ocrPaddleKey)
                        .textFieldStyle(.roundedBorder)
                        .onAppear { ocrPaddleKey = PaddleOCR.apiKey() }
                        .onChange(of: ocrPaddleKey) { _, v in PaddleOCR.setApiKey(v) }
                }
                if ocrEngine == .local {
                    // 地址留空 = 用默认（`LocalOCR.defaultAddress`），键与读取方 `LocalOCR.storedAddress` 同一把。
                    TextField(L("Service Address"), text: $ocrLocalAddress, prompt: Text(LocalOCR.defaultAddress))
                        .textFieldStyle(.roundedBorder)
                    LabeledContent {
                        // 值整组靠右（与上面的地址框、下面的 GitHub 链接同一条右边界）；状态词短到不会
                        // 被右边的按钮挤成省略号（`.fixedSize` 兜底），慢的原因与启动方法都写在 footer。
                        HStack(spacing: 8) {
                            Spacer(minLength: 8)
                            if ocrLocalChecking { ProgressView().controlSize(.small) }
                            Text(ocrLocalChecking ? L("Checking…")
                                : (ocrLocalStatus ?? L("Not checked yet")))
                                .lineLimit(1)
                                .fixedSize()
                            Button(L("Check Now")) { checkLocalOCR() }.disabled(ocrLocalChecking)
                        }
                    } label: {
                        Text(L("Service Status"))
                    }
                    // 备注服务仓库：装它、启它、接口说明都在那儿，点着跳过去。
                    LabeledContent {
                        Link(LocalOCR.repoLabel, destination: LocalOCR.repoURL)
                    } label: {
                        Text(L("Project Page (GitHub)"))
                    }
                }
            } header: {
                Text(L("Text Recognition (OCR)"))
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if ocrEngine == .local {
                        Text(L("Recognizes pages on this Mac with PP-OCRv6 on Apple Silicon. Runs as a separate local service — start it first, then press Check Now."))
                        Text(L("It needs no API key. Recognition is serial, and the first page after an idle period reloads the model and takes longer."))
                        Text(L("Results from this engine are cached separately from the cloud engine's."))
                    } else {
                        Text(L("For scanned or bad-text PDFs, use API OCR for accurate selectable/searchable text. The key is stored in this Mac's Keychain."))
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    /// 本机 OCR 服务的健康检查（`GET /healthz`）：只看服务起没起，**不会**触发模型加载。
    /// 结果只在设置窗活着的时候留着，不落盘。
    private func checkLocalOCR() {
        ocrLocalChecking = true
        ocrLocalStatus = nil
        Task {
            let text = localHealthText(await LocalOCR.checkHealth())
            await MainActor.run {
                ocrLocalStatus = text
                ocrLocalChecking = false
            }
        }
    }

    private func localHealthText(_ h: LocalOCR.Health) -> String {
        // 状态词要短：这一行右边还挂着按钮，长了就被压成省略号（为什么慢、怎么启服务都在 footer 说）。
        switch h {
        case .badAddress:    return L("Bad address")
        case .offline:       return L("Service not running")
        case .online(true):  return L("Running · model loaded")
        case .online(false): return L("Running · model unloaded")
        }
    }

    /// 真实内存台账（`MemoryDiag`）：进程总量 → 页位图（存活 / 缓存 / 各窗口持有）→ 堆。
    /// 每一行都是进程里量出来的数，不是估算（计费系数见 `PageRenderEngine.copiesPerImage`）。
    @ViewBuilder private func memoryDiagRows(_ s: MemoryDiag.Snapshot) -> some View {
        let mb = MemoryDiag.mb
        LabeledContent(L("App memory (Activity Monitor)"), value: mb(s.footprint))
        LabeledContent(L("Page bitmaps alive"),
                       value: "\(s.liveCount) · \(mb(s.bitmapFootprint))")
        LabeledContent(L("In cache"),
                       value: "\(s.cacheBaseCount)+\(s.cacheTileCount) · \(mb(s.cacheBaseBytes + s.cacheTileBytes))"
                       + " · \(L("room")) \(mb(s.cacheEffectiveBytes / PageRenderEngine.copiesPerImage))")
        LabeledContent(L("Held by windows"), value: "\(s.heldCount) · \(mb(s.heldBytes))")
        ForEach(Array(s.holdings.enumerated()), id: \.offset) { _, h in
            LabeledContent {
                Text(holdingValue(h))
            } label: {
                Text((h.active ? "● " : "○ ") + holdingLabel(h))
            }
        }
        LabeledContent(L("Heap (malloc)"),
                       value: "\(mb(s.mallocUsed)) · \(L("freed, not yet returned")) \(mb(s.mallocRetained))")
    }

    private func holdingLabel(_ h: PageHolding) -> String {
        switch h.kind {
        case .reader: return h.label
        case .ref: return L("Reference window") + " · " + h.label
        case .scratch: return L("Scratchpads") + " · " + h.label
        case .thumbs: return L("Thumbnails") + " · " + h.label
        }
    }

    private func holdingValue(_ h: PageHolding) -> String {
        let mb = MemoryDiag.mb
        var parts: [String] = []
        if let r = h.realized { parts.append("p\(r.lowerBound + 1)–\(r.upperBound + 1)") }
        parts.append("\(h.imageCount) \(L("img")) \(mb(h.imageBytes))")
        if h.tileCount > 0 { parts.append("\(h.tileCount) \(L("tile")) \(mb(h.tileBytes))") }
        if h.snapCount > 0 { parts.append("\(h.snapCount) \(L("snap")) \(mb(h.snapBytes))") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - 快捷键页

/// 设置 › 快捷键：每个可改动作一行，点按钮进入录制，按下一组键就记下（`Shortcuts`）。
/// 基础命令（新建/打开/关闭/撤销/剪贴板/查找/退出…）与数字键选笔固定，不在这一页。
struct ShortcutsSettings: View {
    @ObservedObject private var store = Shortcuts.shared

    var body: some View {
        Form {
            ForEach(Array(ShortcutAction.Section.allCases.enumerated()), id: \.offset) { i, section in
                Section {
                    ForEach(section.actions) { ShortcutRow(action: $0, store: store) }
                } header: {
                    Text(section.title)
                } footer: {
                    if section == .readerKeys {
                        Text(L("Reader keys work while reading; they are ignored while typing in a text field or the AI panel. Keys 1–9 pick a pen and are fixed."))
                    }
                }
            }
            Section {
                LabeledContent {
                    Button(L("Reset All Shortcuts")) { store.resetAll() }
                        .disabled(store.overrides.isEmpty)
                } label: {
                    Text(L("Defaults"))
                }
            } footer: {
                Text(L("Click a shortcut to change it, then press the new keys. Esc cancels; Delete removes the shortcut. Basic commands (New, Open, Close, Undo, Copy, Paste, Find, Quit…) are fixed."))
            }
        }
        .formStyle(.grouped)
    }
}

/// 一行：动作名 + 当前键（点它录制）+ 改过才出现的「恢复默认」。
/// 录制用 NSEvent 本地监视器**吃掉**按下的键（返回 nil）——否则按 ⌘Q 这类组合键时菜单会先响应。
struct ShortcutRow: View {
    let action: ShortcutAction
    @ObservedObject var store: Shortcuts
    @State private var recording = false
    @State private var monitor: Any?
    @State private var problem: String?

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                if !store.isDefault(action) {
                    Button { store.reset(action) } label: { Image(systemName: "arrow.counterclockwise") }
                        .help(L("Reset to default"))
                }
                Button(recording ? L("Press keys…") : (store.combo(for: action)?.display ?? L("None"))) {
                    recording ? stop() : start()
                }
                .frame(minWidth: 96)
                .monospacedDigit()
            }
        } label: {
            Text(action.title)
            if let problem { Text(problem) }
        }
        .onDisappear { stop() }
    }

    private func start() {
        problem = nil
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            handle(e)
            return nil
        }
    }

    private func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        recording = false
    }

    private func handle(_ e: NSEvent) {
        let mods = e.modifierFlags.intersection(KeyCombo.relevantMods)
        if e.keyCode == 53, mods.isEmpty { stop(); return }                        // Esc：取消
        if e.keyCode == 51, mods.isEmpty { store.set(nil, for: action); stop(); return }   // ⌫：清掉
        guard let c = KeyCombo(event: e) else { return }                          // 认不出的键：继续等
        if action.scope == .menu, !c.isMenuSafe {
            problem = L("Menu shortcuts need ⌘, ⌥ or ⌃ (or a function key).")
        } else if let who = store.conflict(c, for: action) {
            problem = String(format: L("Already used by “%@”."), who)
        } else {
            store.set(c, for: action)
        }
        stop()
    }
}
