import Combine
import Foundation
import UniStore

/// 练一组题要用到的那几样工作区功能：`ExerciseDeck` 只认这个协议（清理方案 §2.3 第 5 条）。
/// App 的 `WorkspaceManager` 实现它；模块测试 `ExerciseDeckTests` 给一份假的。
@MainActor
public protocol ExerciseWorkspace: AnyObject {
    /// 这个工作区的身份（库里的 workspace id，没有才退回路径）：一组题按「工作区 + 范围」存一份，路径会因为改名 / 挪位置变。
    var exerciseDeckKey: String { get }
    /// 每道题的作答统计（按题 id）。
    func exerciseAttemptStats() -> [String: ExerciseAttemptStats]
    /// 只取这几道题的作答统计（交卷 / 判题后重读那一道）；读不出来 = 空。
    func exerciseAttemptStats(ids: [String]) -> [String: ExerciseAttemptStats]
    /// 这个范围里的题（按范围自己的顺序）。
    func exercises(in scope: ExerciseScope) -> [Exercise]
    /// 按 id 取一道（不管范围；被删了 = nil）。
    func exercise(id: String) -> Exercise?
    /// 一条作答（取评语）。
    func exerciseAttempt(id: String) -> LibExerciseAttempt?
    /// 几条作答（刷新这一轮的对错）。
    func exerciseAttempts(ids: [String]) -> [LibExerciseAttempt]
    /// 记一次作答，返回这一条的 id；没记进库就抛错。
    func recordExerciseAttempt(id: String, kind: ExerciseKind, response: ExerciseResponse, correct: Bool?,
                               elapsedMs: Int) throws -> String
    /// 判一次作答；`feedback` nil = 评语不动。返回 false = 没有这条作答。
    func judgeExerciseAttempt(id: String, correct: Bool, by: String, feedback: String?) throws -> Bool
    /// 库里的习题或作答变了（导入、改题、收藏、进出错题本、删、清记录）：每变一次发一次，发的时候库已经写完。
    var exerciseChanges: AnyPublisher<Void, Never> { get }
}
