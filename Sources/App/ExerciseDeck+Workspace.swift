import Combine
import Foundation
import UniCore

/// 工作区给 `ExerciseDeck`（在 `UniCore`）用的那几样（清理方案 §2.3 第 5 条）。其余方法 `WorkspaceManager` 本来就有、签名一致。
extension WorkspaceManager: ExerciseWorkspace {
    var exerciseDeckKey: String { store?.workspaceId ?? folder?.path ?? "" }
    /// `exerciseRevision` 每加一次发一次（`@Published` 在改值前发，那时库已经写完）。
    var exerciseChanges: AnyPublisher<Void, Never> { $exerciseRevision.dropFirst().map { _ in () }.eraseToAnyPublisher() }
}

/// 练习页 / 列表改题目本身（标签、收藏、错题本、笔记、高亮、原题区域）：直接写工作区，库变了 `exerciseRevision` 会让开着的标签刷新。
/// 留在 App：`TagMode` 等是 App 的类型，题组本身用不着它们。
extension ExerciseDeck {
    private var workspace: WorkspaceManager? { owner as? WorkspaceManager }

    func setTags(ids: [String], _ tags: [String], mode: WorkspaceManager.TagMode) throws {
        try workspace?.setExerciseTags(ids: ids, tags, mode: mode)
    }
    func setStarred(_ e: Exercise, _ on: Bool) { workspace?.setExerciseStarred(id: e.id, on) }
    func setWrong(_ e: Exercise, _ on: Bool) { workspace?.setExerciseWrong(id: e.id, on) }
    /// 题目笔记（练习页「笔记」那一块）：空 = 删掉。
    func setNote(id: String, _ text: String) throws { try workspace?.setExerciseNote(id: id, text) }
    /// 题目上的高亮（`EXERCISE-PLAN.md §32`）：整组替换。
    func setMarks(id: String, _ marks: [ExerciseMark]) throws { try workspace?.setExerciseMarks(id: id, marks) }
    /// 原题区域（`ExerciseRegionPicker`）：nil = 整页；`next` = 跨页的题后面几页的框；`skip` = 不显示的页（偏移）。
    func setRegion(id: String, _ region: [Double]?, next: [[Double]]?, skip: [Int]?) throws {
        try workspace?.setExerciseRegion(id: id, region, next: next, skip: skip)
    }
}
