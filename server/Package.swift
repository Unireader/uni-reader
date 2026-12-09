// swift-tools-version:6.0
import PackageDescription

// UniReader 服务器（`../docs/SERVER-MODE-PLAN.md`，规则见 `AGENTS.md`）。
//
// 工作区库（建表 / 迁移 / 指纹 / 三方判定 / 行写入）与同步（线格式 / 行工具 / 客户端算法）在 App 与服务器共用的
// 本地包 `../Packages/UniReaderKit`（模块 `UniStore` / `UniSync`，2026-12-05 起；原来用符号链接把 App 的源文件
// 编进 `UniServerCore`，见 `../docs/CLEANUP-PLAN.md` 第 1 阶段）。
//
// 网页阅读器（`web/`，方案 `../docs/WEB-READER-PLAN.md`）：构建插件 `EmbedWebAssets` 把 `web/dist` 编进 `UniServerHTTP`，
// 生成器是 `web-embed`。没有 `web/dist` 也能编（程序里不带网页）。
//
// 🔴 第三方包由用户执行 `swift package resolve` 拉取（项目规矩：不代用户安装依赖）。
let package = Package(
    name: "UniReaderServer",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "unireader-server", targets: ["unireader-server"]),
    ],
    dependencies: [
        .package(url: "https://github.com/hummingbird-project/hummingbird.git", from: "2.0.0"),
        .package(url: "https://github.com/apple/swift-http-types.git", from: "1.0.0"),
        // 只在 Linux 上接到目标（`ServerBasics` 的 SHA-256）：macOS 用系统的 CryptoKit。
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.0.0"),
        .package(path: "../Packages/UniReaderKit"),
    ],
    targets: [
        .target(name: "UniServerCore", dependencies: [
            .product(name: "UniStore", package: "UniReaderKit"),
            .product(name: "UniSync", package: "UniReaderKit"),
            .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])),
        ], path: "Sources/UniServerCore"),
        .target(name: "UniServerHTTP", dependencies: [
            "UniServerCore",
            .product(name: "UniSync", package: "UniReaderKit"),
            .product(name: "Hummingbird", package: "hummingbird"),
            .product(name: "HTTPTypes", package: "swift-http-types"),
        ], path: "Sources/UniServerHTTP", plugins: ["EmbedWebAssets"]),
        .executableTarget(name: "web-embed", path: "Sources/web-embed"),
        .plugin(name: "EmbedWebAssets", capability: .buildTool(), dependencies: ["web-embed"],
                path: "Plugins/EmbedWebAssets"),
        .executableTarget(name: "unireader-server", dependencies: [
            "UniServerCore", "UniServerHTTP",
            .product(name: "Hummingbird", package: "hummingbird"),
        ], path: "Sources/unireader-server"),
        .testTarget(name: "UniServerCoreTests", dependencies: [
            "UniServerCore",
            .product(name: "UniStore", package: "UniReaderKit"),
            .product(name: "UniSync", package: "UniReaderKit"),
        ], path: "Tests/UniServerCoreTests"),
        .testTarget(name: "UniServerHTTPTests", dependencies: [
            "UniServerCore", "UniServerHTTP",
            .product(name: "UniStore", package: "UniReaderKit"),
            .product(name: "UniSync", package: "UniReaderKit"),
            .product(name: "HummingbirdTesting", package: "hummingbird"),
            .product(name: "HTTPTypes", package: "swift-http-types"),
        ], path: "Tests/UniServerHTTPTests"),
    ],
    swiftLanguageModes: [.v5]
)
