import Foundation
import UniStore

/// 一次作答的内容、谁判的、手写演算的点集、payload 脱离 PDF 的那一支（原 `Exercise.swift`，清理方案 T13 拆）。

// MARK: - 一次作答的内容（`EXERCISE-PLAN.md §11.2`）

/// 一次作答写了什么。库里：`exercise_attempt.answer` 存文字那部分（`answerString`），手写另存 `ink` 列。
public struct ExerciseResponse: Equatable {
    /// 选择题：选中的键。
    public var keys: Set<String> = []
    /// 填空题：每空一格（没填的是空串），按空的先后。
    public var blanks: [String] = []
    /// 主观题：写的文字（Markdown + `$…$`）。
    public var text: String = ""
    /// 手写（填空 / 主观题都能用）。
    public var ink: ExerciseInk? = nil

    /// `answer` 列里的串：选择题 = 键按字母序拼起来（同以前）；填空 = JSON 字符串数组；主观题 = 原文。
    public func answerString(_ kind: ExerciseKind) -> String {
        switch kind {
        case .single, .multiple: return Exercise.answerString(keys)
        case .fill:
            let e = JSONEncoder()
            e.outputFormatting = [.withoutEscapingSlashes]
            return (try? e.encode(blanks)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        case .subjective: return text
        }
    }

    /// 从库里还原。认不出的填空串（不是 JSON 数组）当成只填了一空。
    public static func decode(_ kind: ExerciseKind, answer: String, ink: Data? = nil) -> ExerciseResponse {
        var r = ExerciseResponse(ink: ExerciseInk.decode(ink))
        switch kind {
        case .single, .multiple: r.keys = Set(ExerciseImport.parseAnswer(answer) ?? [])
        case .fill:
            if let list = try? JSONDecoder().decode([String].self, from: Data(answer.utf8)) { r.blanks = list }
            else if !answer.isEmpty { r.blanks = [answer] }
        case .subjective: r.text = answer
        }
        return r
    }

    /// 什么都没写（这样的不收）。
    public func isEmpty(_ kind: ExerciseKind) -> Bool {
        let noInk = ink?.isEmpty ?? true
        switch kind {
        case .single, .multiple: return keys.isEmpty
        case .fill: return noInk && blanks.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        case .subjective: return noInk && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// 一行摘要（列表「我的答案」、MCP 的文字说明）：选择题 `AC`；填空 `2 / 1/2`；主观题并成一行的正文。
    /// 只有手写、没写字时是空串，调用方另标「手写」。
    public func summary(_ kind: ExerciseKind) -> String {
        switch kind {
        case .single, .multiple: return Exercise.answerString(keys)
        case .fill:
            return blanks.contains(where: { !$0.isEmpty })
                ? blanks.map { $0.isEmpty ? "—" : Exercise.collapse($0) }.joined(separator: " / ") : ""
        case .subjective: return Exercise.collapse(text)
        }
    }

    public init(keys: Set<String> = [], blanks: [String] = [], text: String = "", ink: ExerciseInk? = nil) {
        self.keys = keys
        self.blanks = blanks
        self.text = text
        self.ink = ink
    }
}

/// 谁判的对错（`exercise_attempt.judged_by`）：空串 = 程序判（或还没判）；`self` 自己判；`agent` Agent 判。
/// 同一次作答只留一个结论，后判的为准（用户 2026-10-13 定）。
public enum ExerciseJudge {
    static let byProgram = ""
    public static let bySelf = "self"
    public static let byAgent = "agent"
}

/// 手写作答（内置小画板，`exercise_attempt.ink`）。JSON、点是显式数组（红线 6：跨平台 payload 用显式 JSON 数组）。
/// 坐标 = 画板的逻辑坐标（点，左上原点）：宽恒为 `canvasWidth`，界面按实际宽度等比缩放；高随「加高」变。
public struct ExerciseInk: Codable, Equatable {
    public var width: Double
    public var height: Double
    public var strokes: [Stroke]

    public struct Stroke: Codable, Equatable {
        /// 笔宽（逻辑点）。
        public var width: Double
        /// 每点 `[x, y, 压感 0~1]`。
        public var points: [[Float]]
    }

    public static let canvasWidth: Double = 600   // public：public init 的默认参数
    public static let defaultHeight: Double = 280   // public：public init 的默认参数
    public static let maxHeight: Double = 1800

    public init(width: Double = ExerciseInk.canvasWidth, height: Double = ExerciseInk.defaultHeight, strokes: [Stroke] = []) {
        self.width = width; self.height = height; self.strokes = strokes
    }

    public var isEmpty: Bool { strokes.isEmpty }

    public func data() -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return (try? e.encode(self)) ?? Data()
    }

    /// 空 / 坏数据 / 没有笔画 → nil。
    public static func decode(_ d: Data?) -> ExerciseInk? {
        guard let d, !d.isEmpty, let ink = try? JSONDecoder().decode(ExerciseInk.self, from: d),
              ink.width > 0, ink.height > 0, !ink.strokes.isEmpty else { return nil }
        return ink
    }
}

extension ExercisePayload {
    /// 一道题不关联 PDF 时的 payload（`EXERCISE-PLAN.md §33`）：原题框、跨页的框、跳过的页都去掉，
    /// 「默认显示原题图」也关掉——没有 PDF 就没有原题图。别的内容不动。
    public func detached() -> ExercisePayload {
        var p = self
        p.region = nil
        p.nextRegions = nil
        p.skipPages = nil
        p.figure = false
        return p
    }
}
