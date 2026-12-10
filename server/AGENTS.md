# AGENTS.md — UniReader 服务器（`server/`）

独立的 Swift 服务器程序（方案 `../docs/SERVER-MODE-PLAN.md`）：工作区「从服务器打开 / 上传到服务器」，各设备本机缓存、只传改动。
macOS 上开发与测试；**Linux 版在 Mac 上交叉编译**成静态二进制（下面「Linux 版」）。与 App 同一个 git 仓库（不像 `android/` 是独立仓库）。

## 构建与测试

```bash
cd server
swift build --disable-automatic-resolution
swift test  --disable-automatic-resolution   # 核心 + HTTP（条数以输出为准）
BIN=$(swift build --disable-automatic-resolution --show-bin-path)/unireader-server
$BIN serve --data <数据目录> --port 8790      # 默认只听 127.0.0.1；--help 看全部子命令
$BIN serve --host 0.0.0.0 --name 书房         # 让局域网里的设备连 + 发现它（Bonjour，方案 §3.7）
```

- ⚠️ 产物路径**问 `--show-bin-path` 要**，别写死 `.build/debug/`：Xcode 27 的 SwiftPM 放在 `.build/out/Products/Debug/`，
  而 `.build/debug` 这个符号链接会被最近一次交叉编译改指到 Linux 的目录。

- 改了接口或同步规则，再跑一次 App 侧客户端的端到端：仓库根目录 `bash spike/server-client-test.sh`
  （自己起临时服务器、端口 18790，跑完关掉；客户端是 `../Packages/UniReaderKit/Tools/ServerClientE2E`，编的是 App 也在用的真模块 `UniStore` / `UniSync` / `UniSyncClient`）。
- 推送到 GitHub 后 `../.github/workflows/ci.yml` 会在 Linux 上跑这里的单元测试（同时覆盖它依赖的 `UniStore` / `UniSync`）。
- 产物在 `server/.build/`（根 `.gitignore` 的 `.build/` 已覆盖）。
- 🔴 第三方包**由用户执行拉取**（`swift package resolve`），我不代跑。2026-10-29 用户已拉取：hummingbird 2.28.0、
  swift-http-types 1.8.0、swift-crypto 3.15.1、swift-toolchain-sqlite 1.0.13（及其依赖，版本钉在 `Package.resolved`；
  后两个只在 Linux 上接到目标）。
  构建 / 测试一律带 `--disable-automatic-resolution`：依赖要变时它直接报错，不会悄悄去下载。
  加新依赖 = 改 `Package.swift` 后先让用户拉取，拉之前别构建。
- 网页阅读器（`web/`，方案 `../docs/WEB-READER-PLAN.md`）：依赖由用户 `cd server/web && pnpm install`；
  `scripts/build-web.sh`（类型检查 + `npm test` + 构建）出 `web/dist`，之后 `swift build` 时构建插件 `EmbedWebAssets` 自动把它编进程序（文件有变自动重新生成）。
  没有 `web/dist` 照样能编、测试照样能跑，只是程序不带网页。开发：`serve --web-dir web/dist` 读磁盘，或 `cd web && npm run dev`（`/v1` 转发到本机 8790）。
  网页的 node 测试（`cd web && npm test`，`web/test/`）：笔宽 / 锥度 / 铅笔抖动 / 扫描页对齐对 **Mac 代码生成**的向量 `../spike/web-ink-vectors.txt`
  （`../spike/web-ink-vectors.swift` 生成，改了 `PenPreset.swift` / `ScanAlign.swift` 要重新生成）、点集编解码对 `../spike/ink-blob-vectors.txt`、标记解析与图层规则、
  改动的叠加显示 / 提交队列 / 撤销、笔记正文的 Markdown 与公式。网络函数可以从外面传入（`MarkStore` / `EditSession` 最后一个参数），测试里用假服务器。
- 默认端口 8790（App 自己占了 8770~8773）。默认数据目录：macOS `~/Library/Application Support/UniReaderServer/`，
  Linux `/var/lib/unireader`。

## Linux 版（方案 §13.6）

```bash
bash scripts/setup-linux-build.sh        # 一次性，用户跑：swift.org 工具链 + Static Linux SDK（不改默认的 swift）
scripts/build-linux.sh aarch64           # 或 x86_64；最后一行打印产物路径（musl 静态链接，单个文件）
scp <产物> nas:/storage/app_bin/unireader-server/unireader-server
# Linux 上的验证（单元测试跑不了，见下）：在 NAS 上起临时服务器、从 Mac 跑客户端端到端，跑完删掉
REMOTE=nas REMOTE_ADDR=192.168.1.160 REMOTE_DIR=/storage/data/98_Misc/unireader-server-test bash ../spike/server-client-test.sh
```

- 🔴 **钉在 Swift 6.2.3**（SDK 0.0.1）：6.2.4 起的静态 SDK 把 musl 的分配器换成 mimalloc（合进 `libc.a`），它用了 ARMv8.1 的原子指令，
  在 ARMv8.0 的板子（用户 NAS 的 RK3399、树莓派 4）上一启动就 `Illegal instruction`。升级前先查：
  `xcrun nm -A <SDK>/…/aarch64/usr/lib/libc.a | grep mimalloc.o`，有就别升。
- Swift 6.2 读不了 Xcode 27 的 macOS SDK（各包的 `Package.swift` 按 Mac 编）：`build-linux.sh` 自动用 CommandLineTools 里的
  `MacOSX26*.sdk`（`SDKROOT`）；哪天命令行工具里没有 26 的 SDK 了，这一步会报错。
- 静态 SDK **不带 XCTest / Swift Testing**：`--tests` 编不了测试。Linux 上的验证 = 上面那条远端端到端（项数以脚本输出为准）；GitHub Actions 的 Linux 容器里倒是能真跑单元测试（`ci.yml`、发布时的 `server-release.yml`）。
- 局域网发现：Linux 上起 `avahi-publish-service` 子进程（要 `avahi-utils`）。服务器正常退出时一起停；被 `kill -9` 它会留下来，
  长期跑用 systemd（模板 `deploy/unireader-server.service`，装到 `/etc` 要用户点头）。组播不跨网段。
- 用户的 NAS：`ssh nas`（root），程序 `/storage/app_bin/unireader-server/`，**正式数据 `/storage/data/22_Exam/Unireader`**，
  测试用的临时目录 `/storage/data/98_Misc/unireader-server-test/`；`/storage` 是 mergerfs（`storage.mount`），SQLite（WAL）在上面实测正常。
  开机自启：`/etc/systemd/system/unireader-server.service`（`RequiresMountsFor` 等 `/storage` 挂好；`--host 0.0.0.0 --name NAS`，端口 8790）。
  换程序：`scp` 到 `.new` → 当前版本 `cp -p` 成 `.prev`（回退用）→ `mv` 覆盖 → `systemctl restart unireader-server`；
  ⚠️ `/storage` 是 mergerfs，**`chmod` 报「Operation not supported」**——文件本来就带执行权限，别写进脚本（`set -e` 会在那一步停下）；
  日志 `journalctl -u unireader-server`（`/v1` 每个请求一行耗时，`grep 请求`；`serve --no-access-log` 关掉，`AccessLog.swift`）；
  配对码 `unireader-server pairing-code --data /storage/data/22_Exam/Unireader`。
  服务器出图要 NAS 上装着 `mupdf-tools` + `libjpeg-turbo-progs`（2026-10-30 已装，1.17）；试画：`unireader-server render <PDF> [页] [宽]`。对外 HTTPS 由用户用 caddy 反向代理（NAS 上已装）。

## 发布（2026-10-31 起，GitHub Actions 打包）

```bash
# 1. 先写发布日志 server/release-notes/v<版本>.md（中文 + 英文，日常说法，只写上次发布以来的改动；开头一行说明这是服务器不是 App）
server/scripts/release.sh <版本> --dry-run   # 演练：检查 + 改版本号 + 本机编译 + 核对 --version，跑完改回去
server/scripts/release.sh <版本>             # 正式：提交 release(server): v<版本> → tag server-v<版本> → 推送 main 和 tag
gh run watch $(gh run list --workflow server-release.yml --limit 1 --json databaseId --jq '.[0].databaseId')
```

- 版本号只有一处：`ServerInfo.version`（`WorkspaceHost.swift`），`--version` 打印它；与 App 的版本号各管各的（App 的 tag 是 `v<版本>`）。
- CI（`../.github/workflows/server-release.yml`）收到 tag：核对 tag = 代码里的版本号、发布日志在 → 网页 `check` / `test` / `build` →
  `swift:6.2.3-noble` 容器里跑**单元测试（Linux 上真跑，Mac 交叉编译做不到）** → 静态 SDK 编 aarch64 / x86_64（x86_64 当场跑 `--version`）→
  `macos-26` 上编 arm64（没签名、没公证）→ 发 Release：三个 `unireader-server-<版本>-<平台>.tar.gz`（Linux 包里带 systemd 模板）+ `SHA256SUMS.txt`。
- 🔴 服务器的 Release **一律 `--latest=false`**：README 的下载链接 `releases/latest`、版本徽章、App 的自动更新都只认 App 的发布。
- 演练 CI（不发布）：Actions 页面手动运行 `server-release`（`gh workflow run server-release.yml`），产物留在那次运行里。
- 发布后换 NAS：从 Release 下 aarch64 包、对一下 `SHA256SUMS.txt`，按上面「换程序」那几步换，换完 `unireader-server --version` 和
  `journalctl -u unireader-server` 的启动那几行核对版本。

## 结构

```
server/
  Package.swift
  Sources/UniServerCore/       （工作区库 / 同步 / 备份保留策略来自 `../Packages/UniReaderKit` 的 `UniStore` / `UniSync`）
    ServerBasics.swift        数据目录布局 ServerPaths、错误 ServerError、哈希 / 随机串 ServerCrypto
    ServerStore.swift         server.sqlite：配对码、设备令牌（只存哈希）
    WorkspaceHost.swift       全部工作区：列表、按 id 打开、登记上传、删除（整个挪进回收站）/ 找回 / 到期清理
    HostedWorkspace.swift     一个工作区：登记、推送、拉取、快照、改名、修订号
    HostedWorkspace+Files.swift   PDF / 图片本体 / 备份
    HostedWorkspace+Notes.swift   笔记文件（`Notes/` 与引用目录镜像 `NotesMirror/<源>/`）：`srv_note` 表（每个文件一个修订号）、按磁盘对账、整份收 / 删（409 = 基线对不上）、旧版本与被删文件先进回收站
    HostedWorkspace+Watch.swift   变更通知（长轮询 `GET wait`）：`ChangeSignal` 缓存两个修订号，改动处调 `publishChange` 叫醒在等的设备；不丢通知（先读代数再读状态）
    HostedWorkspace+Web.swift     网页阅读器用的查询（书目、页上的标记、图层 / 笔记类型 / 对齐参数）+ 网页写入（当成一次推送）
    PageImages.swift          服务器出图：MuPDF 命令行（mutool + cjpeg）画页成 JPEG、读页面尺寸 / 扫描图宽度 / 目录，缓存在 cache/render/；
                              扫描页不超过扫描图宽度（超过 4000 的最多一半）；RenderGate：正在看的先画、后要的先轮到，提前画的空闲时才画
    ServerTrash.swift         删除先归档（按天一个小库）
    WorkspaceVectors.swift    块向量（`../docs/SEMANTIC-SYNC-PLAN.md`）：`vectors/<id>.sqlite`，派生数据不进工作区包 / 备份；按正文哈希去重、rev 增量拉、prune 换 epoch
  Sources/UniServerHTTP/ServerApp.swift   HTTP 接口（Hummingbird）：路由表在文件头；令牌中间件、错误→状态码、续传、配对限流
  Sources/UniServerHTTP/WebFiles.swift    网页阅读器的静态文件（不要令牌）：编进程序的那份 / --web-dir
  Sources/UniServerHTTP/AccessLog.swift   请求耗时日志（默认开）
  Sources/UniServerHTTP/Discovery.swift   局域网发现（Bonjour `_unireader-srv._tcp`：macOS 系统 dnssd；Linux 起 avahi-publish-service 子进程）
  Sources/unireader-server/               命令行入口：serve / pairing-code / reset-pairing-code / devices / revoke / deleted / restore / render（试画一页）；
                                          每小时备份有改动的工作区、清 90 天前删掉的工作区
  Sources/web-embed/                      构建插件用的生成器：web/dist → EmbeddedWeb.swift（每个文件一个 base64 字符串）
  Plugins/EmbedWebAssets/                 构建插件（编 UniServerHTTP 时跑上面那个生成器）
  web/                                    网页阅读器前端（Svelte 5 + Vite + TypeScript + pdf.js；node_modules / dist 不入 git）
  Tests/UniServerCoreTests/               核心（直接调 `HostedWorkspace` / `SyncClient`）
  Tests/UniServerHTTPTests/               HTTP（HummingbirdTesting 的 `.router`，进程内调路由、不开端口）
  scripts/setup-linux-build.sh            一次性装 Linux 交叉编译的工具链与 SDK（用户跑）
  scripts/build-linux.sh                  交叉编译 Linux 静态二进制（装了网页依赖就先跑 build-web.sh）
  scripts/build-web.sh                    网页：类型检查 + 构建 → web/dist
  deploy/unireader-server.service         systemd 模板
```

HTTP 层只用 `UniServerCore` 的 public 接口（字节进、字节出：`push(body:)` / `pull(since:)` / `snapshotFile()` / `storePDF` …），
同步的编解码与判定都留在核心里。阻塞活（SQLite、哈希、拷文件）经 `Blocking.run` 挪到单独的队列上。

工作区库与同步在 App 与服务器共用的本地包 `../Packages/UniReaderKit`（模块 `UniStore` / `UniSync`，2026-12-05 起，
`../docs/CLEANUP-PLAN.md` 第 1 阶段）：服务器只用它们的 `public` 接口。原来用符号链接把 App 的 `Sources/Store` / `Sources/Sync`
编进 `UniServerCore`（同一模块、不加 `public`），用户 2026-12-05 定改成独立模块。`android/AGENTS.md` 里按 `Sources/Store/...`
引用 Mac 代码的地方还没跟着改（安卓子仓库，留到安卓那一轮）。

## 规则

1. 🔴 **`UniStore` / `UniSync`（`../Packages/UniReaderKit`）App 也在用**。改它们 = 改 App：改完三处都要验——
   `swift test --package-path ../Packages/UniReaderKit`、这里 `swift test`、App 那边 `xcodegen generate` + Debug 编译（`AGENTS.md`「构建与验证」）。
   服务器只用它们的 `public` 接口；模块里只给外面真要用的加 `public`（`../scripts/check-public.py` 按名字查，lint 里跑），测试用 `@testable import`。
   模块的分工与这些规矩写在 `../Packages/UniReaderKit/Package.swift` 开头和根目录 `AGENTS.md`「纯逻辑模块」那条，这里不重复。
2. 🔴 **冲突规则只有一份**：服务器推送、客户端拉取都交给 `MirrorDiff.compute`（`source` 一律指服务器），写入走 `MirrorApply.write`。
   别在服务器里另写一套判定。
3. 块向量库（`vectors/`）是派生数据：不进备份、快照、回收站，删工作区时直接删。
   服务器私有的东西（`srv_rev` 表、`meta.srv_head_rev`、`srv_note` 表、`meta.srv_note_head`）**只在服务器库里**，不进跨端 schema；`exportSnapshot` 交出去前去掉。
   客户端私有的是 `sync_base` 与 `meta.srv_pulled_rev`。
4. 修订号**每行一个、互不相同**（拉取按修订号分页，同号的行会在页边上漏掉）。
5. 删除**先归档再删**（红线⑪）：`ServerTrash.archive` 在删除事务之前调，连同外键会带走的子行；父行被删后
   `reconcileCascades` 把服务器上连带删掉的子行补记成「已删除」。
6. 一个工作区全进程只开一个 `HostedWorkspace`（`WorkspaceHost` 管），所有读写在它那把锁里。
7. 安全：工作区 id 必须是 UUID（会拼进路径）；文件路径一律经 `HostedWorkspace.resolveInside`（`..`、符号链接越界不认）；
   PDF / 图片收下前校验 SHA-256。所有 HTTP 接口都要令牌（`../docs/REMOTE-ACCESS-PLAN.md §2` 的教训）；
   唯一的例外是网页本身（`WebFiles` 的几条静态路由，不含任何数据）——**别往那几条路由里放数据**，网页要的数据走 `/v1`。
9. 🔴 **不要用 `FileManager.copyItem`**（NAS 的 `/storage` 是 mergerfs）：它连带复制权限 / 扩展属性，在上面只会建出空目录、文件复制不出来
   （2026-11-03 实测：覆盖已有笔记前的归档失败，每次编辑都 500）。复制用 `HostedWorkspace.copyBytes`（只搬字节）；挪文件用 `moveItem`（rename，实测可用）。
   🔴 **改了服务器代码，部署前必须在 NAS 上跑一遍远端端到端**（`REMOTE=nas … bash ../spike/server-client-test.sh`，上面「Linux 版」）：macOS 上的测试发现不了文件系统差异。
8. 只用 Linux 上也有的 API：Foundation、SQLite、Crypto、NIO。**不 import** AppKit / Network / PDFKit。
   `UniStore` / `UniSync` 里苹果独有的都包在 `#if canImport(...)` / `#if os(macOS)` 里：`SQLite3`（Linux 用 `SwiftToolchainCSQLite`）、
   `CryptoKit`（Linux 用 `Crypto`）、`CoreGraphics`（Linux 上 `CGRect` 由 Foundation 给）、`ImageAssets` 的解图 / 转码（Linux 上不编）、
   `MirrorBuilder.availableCapacity`。🔴 **改了 `UniStore` / `UniSync` 要再跑一次 `scripts/build-linux.sh`**——
   macOS 上编译通过不代表 Linux 能过（Linux 的 Foundation 缺的键 / 方法只有交叉编译才报）。
   刚在模块里**新加了文件**时，SwiftPM 缓存的构建计划可能发现不了它、报「找不到新文件里的类型」（2026-12-05 碰到两次）：
   `build-linux.sh` 因此每次都带 `--disable-build-manifest-caching`；自己手敲 `swift build` 交叉编译时也带上。

## 同步要点（细节在方案 §4 与 §13）

- 推送：每行带客户端基线指纹；服务器比对「基线 / 客户端 / 服务器」三方，结果是 applied / keptServer / skippedOrphan /
  skippedClash / unchanged / missingFile。keptServer 的行随响应带回服务器那份（`PushResponse.serverRows`）。
- 拉取：`since` 之后的行按修订号升序分页；客户端**攒齐全部页再应用**（父行可能在子行之后的页）。
- 通道表（`ocr_page` / `image` / `page_align`）：只补不删 / 按 `updated_at` 取新；图片行要求文件先传上来。
- 客户端基线按行更新：没写成的行（孤儿）基线不动，否则下一轮会把「本机没有」误判成「本机删了」。
