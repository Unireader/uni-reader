import Foundation

extension ExerciseKind {
    /// 题型的叫法（练习页题头、复制题目、Agent `@` 提及；原来是 `ExercisePracticeView.kindName`，Agent 层得借视图的，
    /// 清理方案 §2.3 第 5 条挪到这里）。
    public var title: String {
        switch self {
        case .single: L("Single choice")
        case .multiple: L("Multiple choice")
        case .fill: L("Fill in the blank")
        case .subjective: L("Subjective")
        }
    }

    /// 同上；阅读理解 / 完形填空的题按文章叫。
    public func title(passage: ExercisePassage.Kind?) -> String {
        switch passage {
        case .reading?: L("Reading Comprehension")
        case .cloze?: L("Cloze")
        case nil: title
        }
    }
}
