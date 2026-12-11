import ACPModel
import AppKit
import Combine
import UniCore
import UniformTypeIdentifiers

// MARK: - 对话记录的各类条目

@MainActor
enum AgentItemViews {
    static func make(_ item: AgentItem) -> NSView {
        switch item.kind {
        case .user(let s, let images, let ctx): return AgentUserMessageView(text: s, images: images, context: ctx)
        case .agent(let s): return agent(s)
        case .thought(let s): return thought(s)
        case .tool(let call): return tool(call)
        case .plan(let entries): return plan(entries)
        case .notice(let s, let isError): return notice(s, isError)
        }
    }

    /// 同一条条目又来了新内容（流式）：能就地更新就别重建视图。
    /// - Returns: 吃下了这次更新（调用方据此跳过重建）。
    static func update(_ view: NSView, from old: AgentItem.Kind, to kind: AgentItem.Kind) -> Bool {
        switch kind {
        case .tool(let call):
            // 🔴 工具输出是一片片推过来的（2026-11-10 采样：Kimi 生成 `import_exercises` 的参数时每出一段就推一次带全文的更新）。
            // 原来每推一次就把整条拆了重建，光新建那个最长 4000 字的换行标签（建的时候要整段量一遍）加上随后的
            // 释放 / 重排 / 重画，主线程一直占着 80% 以上。只有输出变了（状态、标题都没动，本来就是带折叠正文的那种）
            // 就只换正文文字；折着时正文不在视图树里，换文字不触发排版。别的变化照旧整条重建。
            guard case .tool(var was) = old, !was.output.isEmpty, !call.output.isEmpty,
                  let v = view as? AgentDisclosureView else { return false }
            was.output = call.output
            guard was == call else { return false }
            return v.update(plain: toolOutput(call))

        case .agent(let s):
            guard let v = view as? StaticMarkdownView else { return false }
            v.update(text: s)
            return true
        case .thought(let s):
            guard let v = view as? AgentDisclosureView, v.markdown != nil else { return false }
            v.update(text: s)
            return true
        case .user(let s, let images, let ctx):
            // 回放时同一句话可能分几片推回来：图片、上下文都没变、正文还在，就地换文字（上下文变了整条重建：回放期间不建视图，代价小）
            guard let v = view as? AgentUserMessageView, v.images == images, v.context == ctx else { return false }
            return v.update(text: s)
        case .plan(let entries):
            // 计划每次推的都是完整清单：就地换内容，别整条重建
            guard let v = view as? AgentPlanView else { return false }
            v.update(entries)
            return true
        default:
            return false
        }
    }

    /// Agent 的回复：Markdown 引擎只读渲染（标题 / 列表 / 代码块 / 表格 / 公式，`StaticMarkdownView`）。
    private static func agent(_ s: String) -> NSView {
        StaticMarkdownView(text: s, fontSize: StaticMarkdown.bodyFontSize)
    }

    /// 思考过程：折叠起来，正文同样走 Markdown 渲染（小一号）。
    private static func thought(_ s: String) -> NSView {
        let md = StaticMarkdownView(text: s, fontSize: StaticMarkdown.thoughtFontSize)
        return AgentDisclosureView(header: AgentDisclosureView.headerRow(title: L("Thinking"), symbol: "brain"),
                                   body: md, markdown: md)
    }

    /// 工具输出展示出来的那一段（最多 4000 字）。
    private static func toolOutput(_ call: AgentToolCall) -> String {
        call.output.count > 4000 ? String(call.output.prefix(4000)) + "…" : call.output
    }

    private static func tool(_ call: AgentToolCall) -> NSView {
        let status: NSView
        switch call.status {
        case _ where !call.argsReady:
            // 模型还在写参数，工具没开跑（跑完了 `argsReady` 一定是真）：不转圈，标题后面写明（材质底上用 labelColor，红线 ④）
            let i = NSImageView(image: NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: L("Preparing arguments")) ?? NSImage())
            i.contentTintColor = .labelColor
            status = i
        case .inProgress, .pending, .none:
            let s = NSProgressIndicator()
            s.style = .spinning
            s.controlSize = .mini
            s.startAnimation(nil)
            status = s
        case .completed:
            let i = NSImageView(image: NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: nil) ?? NSImage())
            i.contentTintColor = .systemGreen
            status = i
        case .failed:
            let i = NSImageView(image: NSImage(systemSymbolName: "xmark.circle", accessibilityDescription: nil) ?? NSImage())
            i.contentTintColor = .systemRed
            status = i
        }
        let t = NSTextField(labelWithString: call.argsReady ? call.title : call.title + " · " + L("Preparing arguments"))
        t.font = .monospacedSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .regular)
        t.lineBreakMode = .byTruncatingMiddle
        t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // 不用 NSStackView：对话记录条目里套 stack 是 Agent 记笔记时整窗卡住的根因之一（见 `AgentRowView`）
        let label = AgentRowView([status, t], spacing: 6)
        guard !call.output.isEmpty else { return label }
        // 工具输出是 JSON / diff 这类原样的东西，不当 Markdown 渲染：浅底块里等宽照原样显示，长的先显示开头（`AgentToolOutputView`）
        return AgentDisclosureView(header: label, body: AgentToolOutputView(text: toolOutput(call)))
    }

    /// 计划（Kimi 的待办）：`AgentPlanView`，就地更新。
    private static func plan(_ entries: [AgentPlanEntry]) -> NSView { AgentPlanView(entries: entries) }

    private static func notice(_ s: String, _ isError: Bool) -> NSView {
        let i = NSImageView(image: NSImage(systemSymbolName: isError ? "exclamationmark.triangle" : "info.circle",
                                           accessibilityDescription: nil) ?? NSImage())
        let t = NSTextField(wrappingLabelWithString: s)
        t.font = .preferredFont(forTextStyle: .callout)
        let color: NSColor = isError ? .systemRed : .labelColor
        i.contentTintColor = color
        t.textColor = color
        let row = NSStackView(views: [i, t])
        row.alignment = .top
        row.spacing = 6
        return row
    }
}
