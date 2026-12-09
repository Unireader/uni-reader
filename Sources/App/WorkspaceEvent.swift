import Combine
import Foundation
import UniCore

/// 工作区里的领域变化（清理方案 66.1 / T3 ④）。原来是 13 个 `NotificationCenter` 名字，发的时候 `object: self`、
/// 收的一方按 `object: workspace` 过滤全局通知、从 `userInfo` 里按字符串键取东西。现在：
/// - 拿得到工作区的订阅方订 `workspace.events`（只有这个工作区的）；
/// - App 级的订阅方（平板同步，要知道任何一个工作区的变化）订 `WorkspaceEvents.all`，带着是哪个工作区。
/// `NotificationCenter` 只留给系统级事件（卷挂载 / 卸载、外观、零点）。
enum WorkspaceEvent: Equatable {
    /// 习题**内容**变了（导入 / 改 / 删 / 收藏 / 进出错题本 / 顺序；`exerciseRevision` 加一时发）。
    case exercisesChanged
    /// 每组做过几道变了（`exerciseDone`，答了一道新题）。
    case exerciseDoneChanged
    /// 记了一次作答。
    case exerciseAttemptRecorded
    /// 日程变了（打勾 / 加 / Agent 排计划 / 同步拉来）。
    case scheduleChanged
    /// 一篇文档的自建目录变了。
    case customTOCChanged(documentId: String)
    /// 回顾点变了（空 = 不知道是哪几篇，都重读）。
    case reviewMarksChanged(documentIds: [String])
    /// 笔记文件被外部编辑器改了（源内相对路径）。
    case notesChangedOnDisk(paths: Set<String>)
    /// App 里存了一篇笔记（同一篇开在别处的编辑器换成这一版）。
    case noteSavedInApp(key: String, text: String)
    case agentMemoriesChanged
    case agentContextsChanged
    /// 网页存的数据被同步改了（开着的网页收到 `unireader:change`）。
    case webKVChangedRemotely
    /// 书行的标记变了、书单没变（保持离线、移除本机文件、变成 / 不再是服务器工作区、插拔盘）：侧栏重画书那几行
    /// 与笔记段头（引用的目录在不在这台电脑上）。
    /// 本机有没有文件的缓存（`localFileFlags`）另有发布者，不走这里。
    case documentMarksChanged
    /// 服务器工作区里一本书下载完了（开着它、显示「还没有下载」的标签重新载入）。
    case pdfDownloaded(documentId: String)
}

@MainActor
enum WorkspaceEvents {
    /// 所有工作区的事件，带着是哪个工作区（App 级订阅方用）。
    static let all = PassthroughSubject<(WorkspaceManager, WorkspaceEvent), Never>()
}

extension WorkspaceManager {
    /// 发一条本工作区的事件（同时进 `WorkspaceEvents.all`）。
    func emit(_ event: WorkspaceEvent) {
        events.send(event)
        WorkspaceEvents.all.send((self, event))
    }
}
