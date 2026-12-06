import Foundation
import Testing
@testable import UniCore
@testable import UniStore

/// 离线副本建 / 合并时给人看的话在 App 一侧拼（清理方案 P0-46）：Store 层只交出走到哪一步、为什么建不成。
/// 包测试里 `L()` 返回英文原文；中文在 App 的 `zh-Hans.lproj`（与原来 Store 层写死的中文一字不差）。
@Suite struct MirrorTextTests {
    @Test func everyStepHasItsOwnLine() {
        let build: [MirrorBuilder.Step] = [.preparing, .copyingLibrary, .copyingFiles, .copyingImages, .writingBaseline, .done]
        let apply: [MirrorApply.Step] = [.backingUp, .writingSource, .writingMirror, .fillingFiles, .fillingOCR, .fillingImages,
                                         .resettingBaseline, .done]
        #expect(Set(build.map(\.text)).count == build.count, "建副本每一步一句、互不相同")
        #expect(Set(apply.map(\.text)).count == apply.count, "合并每一步一句、互不相同")
        #expect(MirrorApply.Step.backingUp.text == "Backing up the library on the drive…")
        #expect(MirrorBuilder.Step.done.text == "Done")
    }

    @Test func failuresSayWhatWentWrong() {
        #expect(MirrorBuilder.Failure.destinationExists("物理.unrd").localizedDescription
                == "There’s already “物理.unrd” at this location. Choose another name.")
        #expect(MirrorBuilder.Failure.sourceIsMirror.localizedDescription == "This is already an offline copy; you can’t make a copy of it.")
        let space = MirrorBuilder.Failure.notEnoughSpace(need: 3_000_000_000, free: 1_000_000_000).localizedDescription
        #expect(space.hasPrefix("Not enough space: ") && space.contains("GB"), "说清要多少、有多少：\(space)")
    }
}
