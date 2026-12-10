# SERVER-MODE-PLAN.md — 连接服务器（从服务器打开 / 上传到服务器）

> 2026-10-29 起草。**状态：S0 + S1 已落地（`server/`：核心 + HTTP 接口 + 命令行，见 §13）；Mac 客户端 S2 第一轮、安卓模式1 S3 第一轮已落地（§13.3 / §13.7）；Linux 版在用户 NAS 上跑着。**
>
> **一句话**：App 可以连接一台 UniReader 服务器（独立的服务器程序）。工作区可以「从服务器打开」，也可以把本地工作区
> 「上传到服务器」。每台设备在本机缓存一整份（大 PDF 用到才下载），平时读写都在本机缓存上，和服务器之间只传改动；
> 断网照常用。**没有关联服务器的工作区与现在完全一样。**

## 现状摘要（2026-12-01 对照代码核对，2026-12-10 再核对一次）

**是什么**：独立 Swift 服务器 `server/`（版本 0.9.0，`ServerInfo.version`；数据版本 = `LibraryStore.schemaVersion` = 29，与 App 依赖同一个 `UniStore` 模块）+ 各端客户端。工作区正本在服务器上，每台设备缓存一整份，只传改动（§0、§1）。

**数据与协议**
- 服务器目录：每个工作区一个标准 `.unrd`；`server.sqlite` 存配对码与设备令牌（只存哈希）；另有 `backups/`、`trash/`、`uploads/`、`snapshots/`、`vectors/`、`cache/render/`（§3.1，现状以 `server/AGENTS.md` 的「结构」为准）。
- 私有表只在服务器库里：`srv_rev`、`srv_note`、`meta.srv_head_rev`、`meta.srv_note_head`；客户端私有：`sync_base`、`meta.srv_url` / `srv_id` / `srv_pulled_rev`（`SyncClient` 的 `metaServerURL` 等，§3.2）。
- 同步线格式 `Packages/UniReaderKit/Sources/UniSync/SyncWire.swift` ↔ 安卓 `local/server/SyncWire.kt`，契约在 `PROTOCOL.md §9`，向量 `spike/sync-wire-vectors.txt`；改 `SyncWire` 必须两端一起改（§3.3）。
- 接口全在 `/v1` 下，完整路由表以 `server/Sources/UniServerHTTP/ServerApp.swift` 文件头为准（§3.3 的表是最初设计，已不全）。**变更通知用长轮询 `GET wait`，不是 WebSocket**（§4.3、§13.12）。
- 认证：除 `POST pair` 与网页静态文件外全部要设备令牌；配对码一分钟错 5 次拒绝（§3.4）。局域网发现 `_unireader-srv._tcp`（§3.7，`Discovery.swift`）。

**同步行为**
- 一轮 = 找本地改动 → 推（服务器按基线指纹判冲突，保留服务器那份时随响应带回）→ 拉（攒齐所有页再应用）→ 基线按行更新 → 补文件（§4.2）。冲突规则只有一份 `MirrorDiff.compute`（§4.2、`server/AGENTS.md` 规则 2）。
- 时机：开着时挂长轮询 `wait`，有动静就拉；本机改动停手 2 秒后推（至少隔 5 秒，每分钟兜底）；**2026-11-28 起打开工作区不再等同步**，先开窗、后台同步（`readyToOpen`，§13.14）。退出前同步是设置项 `serverSyncBeforeQuit`，默认关（§13.13）。
- 删除超阈值（> 50 行，或某表 20% 且 ≥ 10 行）整批暂停、用户确认才推：`Packages/UniReaderKit/Sources/UniSync/SyncDeleteGuard.swift`，安卓 `SyncDeleteGuard.kt`，只拦推送（§4.6、§13.13）。
- Markdown 笔记正文按文件同步，基线在 `UniReader/note-sync.json`；两边都改 → 服务器那份留原路径，本机那份另存 `(冲突 设备名 日期).md`，一字不改（红线⑨，§4.4、§13.11，线格式 `PROTOCOL.md §9.5`）。Mac 的 `ServerNoteSync.swift`（在 `UniSyncClient`，判定在 `UniSync/SyncNotes.swift`），安卓 `NoteSync.kt`。
- 块向量（语义搜索）经服务器同步见 `SEMANTIC-SYNC-PLAN.md`；网页文件 `Web/<sha256>` 见 `WEB-DOC-PLAN.md §4`。
- 红线：删除先归档再删（⑪）；服务器所有工作区 id 必须是 UUID；路径一律经 `resolveInside`；NAS（mergerfs）上不许 `FileManager.copyItem`（§13.11 踩坑）；改了 `UniStore` / `UniSync`（`Packages/UniReaderKit`，原 `Sources/Store/` / `Sources/Sync/`）要模块测试、服务器测试、App 编译三处都验，并重新交叉编译 Linux 版（§9）。
- 发布顺序：动 schema 的版本先升服务器、再发 App（§3.6）。App 连服务器一律不走系统代理（`ServerClient.session`，§13.6）。

**各端做到哪**
- 服务器：S0 / S1 完成；Linux 静态版（钉 Swift 6.2.3）在用户 NAS 上开机自启；GitHub Actions 打包发布（tag `server-v<版本>`，不标 Latest）（§10、§13.6，`server/AGENTS.md`「发布」）。服务器也能出页图（MuPDF 命令行，给网页用，`PageImages.swift`）。
- Mac（S2 / S4）：设置 ›「服务器」、启动页「工作区」（`Sources/Window/WorkspacesWindowController.swift`）、从服务器打开 / 上传 / 变回本地工作区 / **下载为本地工作区** / 右键下载 / 书库每本书的「保持离线」「移除本机文件」/ 重命名 / 从服务器删除、同步冲突菜单、开着的文档与画板 / 练习页接收改动（`DocTabModel.applyRemote`）。代码：App 的 `Sources/ServerSync/`（`ServerAccounts` / `ServerDiscovery` / `ServerOfflinePrefs` / `ServerSyncCoordinator`（+`Admin` / `ClosedRound` / `Launcher` / `LiveSession` / `PDFs`）/ `WorkspaceManager+ServerLive`）+ 包里的 `Packages/UniReaderKit/Sources/UniSyncClient/`（`ServerClient` / `ServerSyncIO` / `ServerNoteSync` / `ServerVectorSync` / `ServerExport` / `PushSchedule`）。界面类状态沿用各节「待用户实测」原样（§13.3、§13.8、§13.9、§13.11–13.13、§13.15）。
- 安卓模式1（S3 / S4）：`android/…/local/server/`（`ServerSync` / `ServerSyncIO` / `NoteSync` / `SyncClient` 等）；笔记文件同步已做；引用目录镜像（`NotesMirror/`，订阅为主、只读）与引用源列表 `note_sources` 同步 2026-12-01 补上（`MARKDOWN-NOTES-PLAN.md §26`）；同步冲突报告 2026-12-01 补上（`local/server/SyncConflicts.kt`，抽屉同步那一行 + 工作区「更多」，记录落盘 `UniReader/sync-conflicts.json`）（§13.7、§13.13）。
- 网页：`server/web/`，见 `WEB-READER-PLAN.md`。
- 未做：硬盘副本（S5，§11 已改为不做特殊处理）。「下载为本地工作区」「保持离线 / 移除本机文件」2026-12-01 已在 Mac 上做（§13.15，待用户实测；清单已登记在 `MANUAL-CHECKS.md` M-036）；安卓还没有。

**已作废 / 已改**：§3.3 的 `WS /events` 改成长轮询；§5 第 4 步「硬盘副本自动同步」不做（§11）；§9「抽共享包」当时改成符号链接，2026-12-05 起又改回本地包 `Packages/UniReaderKit`（服务器依赖其中的 `UniStore` / `UniSync`）；§12 第 3 条「不碰安卓」早已过去。

### 核对发现（待用户确认）

- ~~「下载为本地工作区」「保持离线」按书勾选：§2 写了、`docs/TODO.md` 也记着未做，`Sources/` 里没有对应实现~~：2026-12-01 用户定「可以做」，Mac 已做（§13.15）；安卓仍没有。
- §3.3 接口表与真实路由差别很大（路径带 `/v1/workspaces/:ws/…`、`/ws/{id}/blob/{hash}` 实际拆成 `pdf` / `image` / `web`，`WS /events` 没有）；已在表前加注，没重写表。
- §11「服务器出页图」写的是不做，现在服务器确有出图（`PageImages.swift`、`GET …/pdf/:hash/page/:n`），已在该条后加更正。
- §13.13 记录里「服务器 `swift test` 57 项」是当时的数；测试一直在加，项数以 `cd server && swift test` 的输出为准，文档里不再写死。
- ~~§3.5「本机定时备份对服务器工作区默认关」与代码不符~~：2026-12-01 用户定按代码现状（默认开、不区分），§3.5 已改。
- 文首状态行没提 S4 与服务器版本，摘要已补；原句未改。

---

## 0. 已定（2026-10-29 用户拍板）

| 项 | 决定 |
|---|---|
| 服务器形态 | **独立的服务器程序**，不是 Mac App 的一个模式。macOS 上可跑；**Linux 已支持**（2026-10-29，在 Mac 上交叉编译成静态二进制，用户的 NAS 实测，§13.6） |
| 语言 | **Swift**，复用 `Sources/Store/` 的建表 / 迁移 / 指纹 / 三方判定。Linux 上编译与运行已验证（§9 / §13.6） |
| 入口 | **不做模式切换**。App 里「连接服务器」，之后可以「从服务器打开」工作区，也可以「上传到服务器」 |
| 本机缓存 | **默认缓存全部**（库、图片、Markdown 笔记、OCR 结果、小 PDF），**大 PDF 按需下载**——省服务器带宽 |
| 使用者 | 只有用户一个人，不做账号体系；每台设备一个令牌 |
| 本地工作区 | 规则**全部不变**：同一时间一端打开、离线镜像、副本写回要确认 |
| 服务器工作区 | 放开 `OFFLINE-MIRROR-PLAN.md` §1 / §9 / §11 的四条：多端可同时写；自动同步；写回免确认（有冲突或大批删除时才问）；版本与删除记录放在服务器私有表（不进共享 schema） |
| 上传后的原文件夹 | 保留为一份副本，插上且连得到服务器时与服务器同步；本机另有缓存（§5 第 4 步，含一处细化待确认） |
| Markdown 正文冲突 | 不合并正文，**另存冲突副本**，两份一字不改（红线⑨） |
| 网页端 | 只在线；先做阅读 + 手写 + 文字笔记；放在最后一期 |
| 访问 | 按「公网 HTTPS + 设备令牌」设计；放在 Tailscale 里同样可用 |
| 反方向 | 服务器工作区可以「下载为本地工作区」，随时能脱离服务器 |

---

## 1. 名词与结构

- **服务器**：一个独立进程，管理若干工作区。
- **服务器工作区**：正本在服务器上的工作区。身份仍是 `meta.workspace_id`（`OFFLINE-MIRROR-PLAN.md §5.1`）。
- **本机缓存**：某台设备上这个服务器工作区的一份完整副本。它就是一个标准 `.unrd`，多带几行 meta（服务器、上次拉到的修订号）
  和镜像那张 `sync_base` 指纹表。大 PDF 可以缺。
- **硬盘副本**：放在移动硬盘上的同一种副本，谁插上且连得到服务器，谁就替它同步。
- **本地工作区**：没有关联服务器的工作区（也就是现在所有的工作区）。

**以服务器为中心**：每份副本（各设备的缓存、硬盘副本）都**直接**和服务器同步，副本之间不直接同步
（沿用离线镜像「不许镜像的镜像」那条）。多份副本对同一个源，`Packages/UniReaderKit/Tests/UniStoreTests/MirrorMultiTests.swift` 已经验证过（镜像 §8.4），
服务器就是那个源。

与离线镜像的关系：服务器工作区**不用**「保留离线副本」开关——本机缓存本身就是离线副本。本地工作区的离线镜像照旧。

---

## 2. 用户能做的事

### macOS

- **服务器**（设置或侧栏）：添加服务器（地址 + 服务器给的配对码）→ 换到一个设备令牌存进 Keychain；
  列出已连接的服务器与连通状态；断开（只删令牌，不删本机缓存）。
- **从服务器打开**：打开工作区的面板里，除了本地最近工作区，还列出每台服务器上的工作区。
  点一个：本机还没有缓存 → 先建缓存（下载库与小文件，带进度）→ 打开缓存；之后再点直接开缓存，后台同步。
  缓存位置不让用户选：`~/Library/Application Support/UniReader/Servers/<服务器>/<工作区名>.unrd`
  （同离线镜像 §9 的理由：躲开 iCloud 上传与清理）。
- **上传到服务器…**：侧栏工作区菜单，只对本地工作区出现（§5）。
- **下载为本地工作区…**：把服务器工作区导出成普通 `.unrd`（含全部 PDF），**换一个新的 `workspace_id`**，
  去掉服务器相关的 meta 和私有表——否则同一个身份会出现两个正本。（Mac 已做，§13.15）
- **书库里每本书**：已下载 / 未下载的标记；「下载」「保持离线」「移除本机文件」。出门前要用的大 PDF 靠「保持离线」。（Mac 已做，§13.15）
- **同步状态**：侧栏顶部一行——已同步 / 正在同步 / 离线（N 处改动待上传）/ N 处冲突（点开看人话报告，沿用 `MirrorReport`）。

### 安卓模式1

入口与 Mac 相同：启动页加「服务器」，书库的工作区芯片下拉里列服务器上的工作区，「上传到服务器」。
缓存位置沿用离线镜像的拍板：共享存储 `/storage/emulated/0/Documents/UniReader/Servers/…`（卸载 App 不丢）。
建缓存 / 同步全部走 `StoreQueue` 的独占线程（慢卷上主线程做必 ANR，安卓 §9.5）。

### 网页

配对 → 工作区列表 → 文档列表 → 阅读。只在线，不缓存整个工作区（浏览器存不下）。

### 不受影响的部分

模式2 输入板与网页采集页仍是平板在局域网里直连 Mac，与本方案无关。Mac 开着一个服务器工作区的缓存时，
平板经模式2 写的笔迹照常进 Mac 的缓存，再随同步上服务器。MCP 与 Agent 面板操作的也是本机缓存，一行不用改。

---

## 3. 服务器

### 3.1 存什么

```
<数据目录>/
  server.sqlite                         # 设备令牌（只存哈希）、工作区目录（id / 名字 / schema 版本）、配置
  workspaces/<workspace_id>.unrd/       # 标准工作区，同一套 schema
    UniReader/library.sqlite            #   + 服务器私有表（§3.2）
    PDFs/  Images/  Notes/
  backups/<workspace_id>/…              # 分级定时备份
  trash/<workspace_id>/…                # 删除先归档
  uploads/                              # 未完成的上传
```

- 每个工作区就是一个标准 `.unrd`：备份、导出就是拷文件；服务器出事时拷到硬盘上，Mac 直接能打开。
- **私有表放在同一个库里**（同 `sync_base` 放在镜像库里）：WAL 模式下，跨 `ATTACH` 库的事务只对每个库各自原子、
  不是整体原子；行改动与修订记录必须在同一个库里一起提交。导出时去掉。
- 每个工作区的写入在服务器上串行（一个工作区一条队列），SQLite 单写者天然满足。

### 3.2 修订号与删除记录

```sql
CREATE TABLE srv_rev (
  tbl     TEXT NOT NULL,
  row_id  TEXT NOT NULL,
  rev     INTEGER NOT NULL,   -- 最后一次改动这行的修订号
  deleted INTEGER NOT NULL,   -- 1 = 已删除（删除记录）
  fp      TEXT NOT NULL,      -- 当前内容的指纹（MirrorFp 同一算法）；删除时为空串
  PRIMARY KEY (tbl, row_id)
) WITHOUT ROWID;
CREATE INDEX srv_rev_by_rev ON srv_rev(rev);
-- meta.srv_head_rev = 当前最大修订号
```

每接受一行改动：`head + 1`，写进 `srv_rev`。拉取就是 `WHERE rev > ?` 按修订号顺序取。
删除记录先永久保留（行数与笔迹数同一量级，可以接受）；以后要清，按「所有设备都已拉过」裁剪。

### 3.3 接口

> （2026-12-01 核对更正）下表是最初设计，真实路由见 `server/Sources/UniServerHTTP/ServerApp.swift` 文件头：全部在 `/v1/` 下、`ws/{id}` 写成 `workspaces/:ws`、`blob` 拆成 `pdf` / `image` / `web`，**没有 WebSocket**，通知用长轮询 `GET wait`（§13.12）。

HTTP + 一条 WebSocket。同步用的线格式落地时写进 `PROTOCOL.md` 新的一章（跨端契约，三端字节一致，跨端向量照旧）。

| 接口 | 用途 |
|---|---|
| `POST /pair` | 配对码换设备令牌 |
| `GET /workspaces` | 工作区列表 |
| `POST /workspaces` … | 上传：先传库快照，再按内容哈希传文件，全部到齐才登记（§5） |
| `GET /ws/{id}/snapshot` | 建缓存：服务器 `VACUUM INTO` 出一份一致快照（不含私有表）+ 当时的修订号 |
| `POST /ws/{id}/push` | 推送本地改动（§4.2） |
| `GET /ws/{id}/pull?since=` | 拉取某修订号之后的改动 |
| `GET` / `PUT /ws/{id}/blob/{hash}` | PDF / 图片，按内容哈希；支持 `Range` 断点续传；已有的不重传 |
| `GET` / `PUT /ws/{id}/note?path=` | Markdown 正文，带修订号（§4.4） |
| `WS /events` | 「某工作区有新修订」的通知（S4 才用） |

push / pull 的行数据用二进制：列编码沿用指纹那套（镜像 §3.3：REAL 走 IEEE754 原始字节等），加长度前缀。
其余接口 JSON。快照与大响应走 gzip。

### 3.4 认证

- 服务器首次启动生成配对码（打在控制台）；设备用它换一个随机令牌，服务器只存令牌的哈希，可以逐台吊销。
- **所有接口都要令牌**，没有例外——吸取 `REMOTE-ACCESS-PLAN.md §2` 的教训（`GET /` 不校验、直接给出配对码）。
  唯一的例外是网页阅读器的静态文件（HTML / JS / CSS，不含任何数据，`WEB-READER-PLAN.md §5`，2026-10-30）；数据接口照旧要令牌。
- TLS 由部署时前面的反向代理负责（Caddy / Nginx）；macOS 本机开发阶段走本机或局域网。

### 3.5 备份与删除

- 分级定时备份：`BACKUP-PLAN.md` 那套保留策略（`BackupRetention` 是纯函数）搬到服务器，`VACUUM INTO`。
- 客户端推来的删除：服务器**先把那几行归档进 `trash/` 再删**（红线⑪，顺序不许反）。从服务器删除整个工作区同理。
- 一次推送的删除超过阈值时，服务器先做一次备份再应用（并且客户端会先问用户，§4.6）。
- 客户端这边：本机回收站照旧；本机定时备份对服务器工作区**照常开着**（与本地工作区同一套设置，`BackupService.scheduleOpenBackup` 不区分工作区类型），服务器上另有分级备份，两份互不替代。（2026-12-01 用户定：原方案写「默认关、可手动开」，改为默认开、不做区分）

### 3.6 schema 版本

- 每个服务器工作区记 schema 版本；服务器程序自带 `LibraryStore` 的迁移，升级服务器程序时自动迁移。
- 客户端 schema 低于服务器：只读，提示升级 App（旧版不认识新列，写回整行会把新列冲掉）。
- 客户端 schema 高于服务器：拒绝推送，提示先升级服务器。上传的工作区版本高于服务器同理拒绝。
- 🔴 **发布顺序**：凡是动 schema 的版本，**先升服务器、再发 App**（落地时写进 `docs/agents/BUILD-DETAILS.md`）。

### 3.7 局域网发现（2026-10-29 用户要求加）

🔴 **跨端契约**（Mac 已做；安卓 S3 用 `NsdManager` 照此实现；同步线格式写进 `PROTOCOL.md` 时一起搬过去）。

- Bonjour（DNS-SD），服务类型 **`_unireader-srv._tcp`**（与 App 自己的平板服务 `_unireader._tcp` 分开，`PROTOCOL.md §8`），端口 = HTTP 端口。
- 服务名 = 服务器名字（`--name`，默认本机名；重名 Bonjour 自动加序号）。
- TXT：`v=1`（公告版本）、`id=<server_id>`（服务器的稳定身份，`server.sqlite` 首次启动生成）、`ver=<服务器版本>`、`schema=<数据版本>`。**不放配对码**。
- 服务器只在监听非本机地址时广播（只听 127.0.0.1 时广播出去别人也连不上）；`--no-discovery` 关掉。
  macOS 走系统 `dnssd`；Linux 上起一个 `avahi-publish-service` 子进程交给系统的 avahi-daemon（`avahi-utils` 包；静态二进制链不了 Avahi 的库）。
  Docker 里还要 host 网络。⚠️ 组播只在同一网段里：客户端与服务器不在一个网段（经路由 / VPN 过去）时发现不了，手填地址。
- `/v1/info` 与配对响应带 `serverId` / `serverName`。客户端账号记 `serverId`，服务器工作区的库记 `meta.srv_id`（客户端私有）：
  **先按身份、再按地址找账号**——服务器换了 IP，账号地址一改，所有缓存照样找得到它。
- 地址变了**要用户点「更新地址」才改**，不自动跟过去：自动改就等于谁广播同一个 id 都能把令牌骗走。

---

## 4. 同步

### 4.1 同步哪些

**完全沿用 `OFFLINE-MIRROR-PLAN.md §4`**：`MirrorFp.specs` 里的表；`ocr_page` 与 `page_align` 两条单独通道
（只补不删 / 按 `updated_at` 取新）；`location` 不同步（设备本地事实）；`meta` 那几行的规则。
以后加表照旧只改 `MirrorFp.specs` 一处——服务器用的是同一份代码。

文件按内容哈希补齐，只补不删：图片；PDF 只有小于阈值的才自动下载（默认 **50MB**，设置里可改），大的等用到或「保持离线」。
**各端下载文件后自己建 `location`**（同镜像 §7「补齐」那条规则）。

### 4.2 一轮同步

1. **找本地改动**：本机当前的行 vs `sync_base` → 改动集，每条带它的**基线指纹**。
2. **推送**：服务器逐行比对 `srv_rev.fp` 与基线指纹：
   - 相等（这期间没有别的设备改过）→ 接受，记新修订；
   - 不等（别的设备先改了）→ 按镜像 §6 的冲突规则：有 `updated_at` 的按它；`document` 按 `last_opened_at`；
     其余保留服务器那份；一删一改保留改。结果记新修订，并回报给客户端写进报告。
   - 一次推送在服务器上是一个事务。
3. **拉取**：`since = 上次拉到的修订号`，写进本机（S4 之前不往开着的文档里写，§4.3）。
4. **基线按行更新**：只有某一行本地值与服务器一致了，才更新这一行的基线。不再像镜像那样两侧都成功后整表重算——
   所以半途断网不会抹掉证据（镜像 §9「绝不半份应用」那条风险在这里不存在）。
5. 文件补齐（§4.1），Markdown 正文（§4.4）。

### 4.3 什么时候同步

- **S2（先做）**：打开工作区前拉取；关闭工作区、App 切到后台、手动点同步时推送 + 拉取；打开期间每隔一段时间只推送
  （推送不改本机内容，只改基线，安全）。**打开期间不拉取**——要等 §6 做完。代价：Mac 开着工作区时看不到平板刚写的，重开才看到。
- **S4**：在线时改完停 2 秒推送；服务器经 `WS /events` 通知其他在线设备来拉；打开着的文档实时更新。效果是几秒内看到。
  > ✅ **2026-11-03 Mac + 服务器已做**（§13.12）。通知用**长轮询** `GET wait`（`PROTOCOL.md §9.6`）而不是 WebSocket：后者要新增依赖（得用户拉取），
  > 长轮询是普通 HTTP，过 Caddy 反代、安卓 OkHttp、网页都零成本，延迟同样是即时的。安卓同日也做了。
- 重新联网、回到前台：一轮。

### 4.4 Markdown 正文

> ✅ **2026-11-03 已做（Mac + 服务器）**，细节与实测清单见 §13.11；线格式 `PROTOCOL.md §9.5`。~~安卓还没做~~（2026-12-01 核对更正：安卓笔记文件同步 2026-11-10 已做，引用目录镜像 2026-12-01 补上，见 `MARKDOWN-NOTES-PLAN.md §26`）

- 正文按文件整份同步，每个文件在服务器上有修订号；推送带基线修订号。
- 两边都改过：服务器保留先到的那份，后到的另存为同目录下的 `<原名> (冲突 <设备名> <日期>).md`；
  两份正文**一字不改**（红线⑨），报告里列出来，由用户自己处理。
- 引用的外部笔记目录是设备本地路径，不上传、不同步（与离线镜像现状一致）。

### 4.5 找本地改动的成本

- 全量比对 = 读全库每行算 SHA-256。只在打开前、重新联网时做；5 万笔规模要多久，S2 先实测。
- S4 在线时几秒推一次，不能每次全量：在 `LibraryStore` 的写入方法里记下「改过哪些行」（内存里一个集合），推送只算这些行；
  全量比对照旧定期做。这样某条写入漏记了也只是晚一些上传，不会丢——这正是镜像 §3.2 否掉「触发器记日志」的理由
  （漏记一次就永久错位），在这里不成立。

### 4.6 什么时候停下来问用户

- 一次推送或拉取的**删除**超过阈值（建议 50 行或该表 20%）→ 出报告，用户确认后才执行。
- 冲突不阻塞：按规则自动处理，同步状态行显示「N 处冲突」，点开看报告。
- 设备时钟与服务器相差超过几分钟 → 提示（「较新的为准」看的是设备时钟，偏差大会判错）。

---

## 5. 上传本地工作区

1. **前置检查**：schema 版本（§3.6）；这个工作区若有离线镜像，要求先同步完（否则副本里的改动会被落下）；
   外部引用的 PDF 要能找到，找不到的列出来，问是否跳过。
2. **做上传快照**：本机临时目录里 `VACUUM INTO` + 把外部 PDF 拷进来（同 `MirrorBuilder` 的做法、同镜像 §7 的规则）。
3. **传**：先传库，再按内容哈希传文件（服务器已有的跳过、断点续传）。**全部到齐服务器才登记这个工作区**——
   传一半不会出现残缺的服务器工作区。`workspace_id` 不变。
4. **原文件夹**（用户定：保留为副本，按所在位置细化）：
   - 在**移动硬盘**上：原文件夹保留，标成硬盘副本（写服务器与修订号，以上传快照建基线）；本机另建缓存，**直接从原文件夹复制，
     不走网络**。若它原本就有一份本机离线镜像（第 1 步已同步），那份镜像**直接改成本机缓存**，连复制都省了。
   - 在**本机内置盘**上：原文件夹**就地成为本机缓存**（同一块盘上再复制一份只是占空间）。⚠️ 这条细化待用户确认（§12）。
5. 其他设备第一次打开：下载快照 + 小文件，大 PDF 按需。按需下载时**先看插着的硬盘副本里有没有同一个内容哈希的文件**，
   有就本地拷，不走网络。

---

## 6. 打开着的文档接收改动（S4，最大的一块）

现在只有 MCP 认真处理了「文档开着时库被改」——开着就改 `DocSession` 的数组（`MCPFacade.writeTarget`）。
离线镜像同步写进一个开着的工作区后只调 `WorkspaceManager.refresh()`（书库 / 笔记树 / 画板 / 习题列表），
开着的文档内容不重新加载——镜像场景下两边基本不会同时在用，所以没出过事；服务器工作区里这是常态。
同步写进来的改动**必须走同一个 `LibraryStore`**（§8.1 红线），并同时更新内存状态：

| 打开状态 | 现在怎么落库 | 拉到改动时要做的 |
|---|---|---|
| 笔迹（`DocSession.strokes`，按页装载） | 内存快照 ↔ 库增量对账 | 属于已装载页：改内存数组，**同时改已落库快照**（否则对账会把它写回去或删掉）；未装载页只写库 |
| 文字笔记 / 高亮 / 书签 / 图片笔记 / 图层 | 同上 | 同上 |
| 画板 / 草稿纸 | `ScratchInkTiles` 分块位图 | 改内存 + 只重画被改动压到的块 |
| 习题 | `ExerciseDeck`，`exerciseRevision` 通知 | 接上现成的修订通知 |
| Markdown 正文（正在编辑） | 编辑区自动保存 | **不覆盖编辑区**；走 §4.4 冲突副本 |
| 书库 / 笔记树 / 画板列表 | `refresh()` | 现成 |
| 阅读进度 | — | 只写库，**不把正在读的人拽走** |

样板就是 `MCPFacade.writeTarget` 的「开着 / 没开着两条路」，推广到每一类数据。安卓模式1 同样一张表
（`LibraryStore` / `ReaderActivity` / `ScratchController` / `ExerciseController`），另做一遍。
改动进了 `DocSession`，模式2 平板就会经现有的广播看到。

---

## 7. 各端工作量

| 端 | 要做的 |
|---|---|
| 服务器（新） | §3 全部 |
| Mac | 服务器连接与令牌；从服务器打开 / 上传 / 下载为本地；同步引擎（后台，走 `WorkspaceRegistry` 拿同一个 store）；PDF 按需下载与「保持离线」；同步状态与报告；§6 |
| 安卓模式1 | 同 Mac（Kotlin，HTTP 用已有的 OkHttp；指纹 / 判定已有 `local/mirror/`）；§6 |
| 网页（新阅读器） | 现在的采集页只是 Mac 的输入板（页图、书库、状态全靠 Mac），这是一个新的阅读器：pdf.js 渲染——页面尺寸口径（CropBox / MediaBox）与扫描页对齐的变换必须和另外两端一致（安卓 §9.1 那个坑）；笔迹算法复用 `web/` 里现成的 JS 版 |

---

## 8. 风险

| 风险 | 对策 |
|---|---|
| 设备时钟偏差 → 「较新的」判错 | 服务器记收到时间；偏差大时提示（§4.6） |
| 旧版客户端冲掉新列 | schema 版本把关（§3.6） |
| 一边局部擦除（删旧行、生两条新行）、另一边挪了同一笔 → 两份都留下（重影） | 接受，进报告 |
| `meta.note_types` 整份一个 JSON，两边各改一个类型互相覆盖 | 接受（单人使用很少撞上），进报告 |
| 服务器数据丢失 | 分级备份；每台设备都有完整副本，最坏情况用任一副本重新上传 |
| 首次上传量大（几十 GB） | 断点续传 + 内容哈希去重 |
| 全量指纹比对太慢 | S2 实测；在线时靠写入记账，全量只在打开前 / 重新联网时做（§4.5） |

---

## 9. Swift 复用与 Linux

- 现状（2026-12-05 起，清理方案第 1 阶段）：共享代码又改回本地 Swift 包 `Packages/UniReaderKit`，服务器 `server/Package.swift` 依赖其中的 `UniStore` / `UniSync` 两个模块，符号链接都已去掉；Linux 上的 SQLite / swift-crypto 由那个包只在 Linux 上接入。规矩见 `Packages/UniReaderKit/Package.swift` 开头与根目录 `AGENTS.md`「纯逻辑模块」。下面是 2026-10-29 当时的做法。
- ~~共享代码抽成本地 Swift 包 `Packages/UniStore/`~~（**2026-10-29 动手时改了做法**）：**不挪文件**，服务器的 target 里放
  **符号链接**指回 App 的源文件——`server/Sources/UniServerCore/Store -> ../../../Sources/Store`、`Sync -> ../../../Sources/Sync`、
  `BackupRetention.swift -> ../../../Sources/App/BackupRetention.swift`，与服务器代码编成同一个模块。理由：
  ① 另一个 agent 正在做安卓追赶，它与 `android/AGENTS.md` 都按 `Sources/Store/...` 引用 Mac 代码，挪走会打乱它们；
  ② 同一个模块里 internal 就够用，App 那边不用加一行 `public`，App 的构建也完全不变；
  ③ 实测 SwiftPM 认指向包外的符号链接目录（包括 `@testable import`）。
  `Sources/Store/` 整个链进去就能编（它本来就自成一体：spike 都是 `swiftc Sources/Store/*.swift` 单独编的），不用拆 `LibraryStore`。
- `CryptoKit` → `swift-crypto`（同一套 API，`import Crypto`）、`SQLite3` → `swift-toolchain-sqlite`（SQLite 源码随包编进去）：
  都按 `#if canImport(...)` 写，两个包只在 Linux 上接到目标，App 与 macOS 上的服务器照旧用系统的。
- 网络：服务器**不能用 `Network.framework`**（只有苹果平台），改用 SwiftNIO 系的 HTTP 服务（Hummingbird）。
- 第三方包 `swift-crypto` / `swift-nio` / `hummingbird`：按项目规矩**由用户执行拉取**，我给脚本。
- **现阶段在 macOS 上跑**：`server/` 子工程（自己的 `Package.swift` + `AGENTS.md` + `CLAUDE.md` 软链，照
  `docs/agents/BUILD-DETAILS.md` 的子工程约定；与 `android/` 不同，它经符号链接编 App 的源文件，所以放在主仓库）。
  `swift run` 起服务；数据目录默认 `~/Library/Application Support/UniReaderServer/`（Linux 上 `/var/lib/unireader`）。
- 🔴 服务器和链进来的共享代码只许用 Linux 上也有的 API：Foundation、SQLite、Crypto、NIO；苹果独有的一律包在
  `#if canImport(...)` / `#if os(macOS)` 里（现有的：`ImageAssets` 的解图 / 转码、`MirrorBuilder` 的剩余空间、CoreGraphics 的 import）。
  macOS 上编译通过不代表 Linux 能过——**改了 `Sources/Store/` / `Sources/Sync/` 要再交叉编译一次**（`server/scripts/build-linux.sh`）。
- **Linux 验证**（2026-10-29 做了，§13.6）：静态 SDK 不带 XCTest，单元测试在 Linux 上跑不了；改为在 Linux 上起服务器、
  从 Mac 跑 App 客户端的端到端（`spike/server-client-test.sh` 的远端模式），走遍配对 / 上传 / 快照 / 推拉 / 续传 / 下载。

---

## 10. 分期

| 期 | 内容 | 验收 |
|---|---|---|
| ✅ **S0** | ~~抽共享包~~ 改为符号链接（§9），App 不动 | 2026-10-29：App Debug 编译通过；Store 层 spike 基线与改动前一致 |
| ✅ **S1** | 服务器骨架（macOS）：配对与令牌、工作区目录、上传（库 + 文件、续传、去重）、快照下载、push / pull、分级备份、删除先归档 | 2026-10-29：核心 + HTTP + 命令行落地，`swift test` 23 项全绿，本机起服务用 curl 走通（§13.1 / §13.2）；**Markdown 正文同步留到 S2 一起做** |
| 🟡 **S2** | Mac 客户端：连接服务器、从服务器打开、上传、下载为本地、打开前拉 / 关闭后推、PDF 按需下载与保持离线、同步状态与报告 | 2026-10-29 第一轮落地（§13.3）：`spike/server-client-test.sh` 24 项对着真服务器全绿；**界面待用户实测**；下载为本地 / 保持离线 / 冲突报告 / Markdown 正文还没做 |
| 🟡 **S3** | 安卓模式1 客户端（同 S2） | 2026-10-29 第一轮落地（§13.7）：同步线格式跨端向量（JVM）+ 真服务器端到端与 Mac ↔ 安卓互通（插桩，`spike/android-server-e2e.sh`）；**界面待用户真机实测** |
| 🟡 **S4** | 打开状态接收改动（§6）、在线几秒推送、`WS /events` 通知，Mac 与安卓 | 2026-11-03 Mac + 安卓 + 服务器已做（§13.12，长轮询代替 WebSocket）；`server-client-test.sh` ⑩c 对着真服务器验了通知 → 拉取 → 写进开着的库；**Mac 开着的文档重新装载（`DocTabModel.applyRemote`）与安卓的界面都待用户实测**；画板 / 草稿纸内容没做 |
| **S5** | 硬盘副本：插上且在线时后台同步；按需下载先找硬盘副本 | — |
| **S6** | 网页阅读器（只在线：阅读 + 手写 + 文字笔记）+ HTTPS 部署。**方案单独成文 `WEB-READER-PLAN.md`**（2026-10-30；同日开工，W1 已上 NAS，W2 / W3 已写、待用户实测）；App 里的旧网页采集页同日删除 | 三端页面尺寸逐页一致（安卓 §9.1 口径） |
| ✅ **L** | Linux 验证与部署 | 2026-10-29：静态交叉编译、用户的 NAS（arm64 Debian 11）上端到端 44 项全绿、局域网广播、systemd 开机自启（§13.6） |

---

## 11. 明确不做

- ❌ 一笔一笔的实时协作（模式2 那种）：单人跨设备用不上，几秒内看到就够。
- ❌ 多用户、账号、权限。
- ❌ 副本之间直接同步（只经服务器）。
- ❌ 字段级 / 一条笔迹内部的合并；Markdown 正文合并。
- ❌ 服务器出页图（网页端自己用 pdf.js 渲染，服务器不带 PDF 渲染库）。（2026-12-01 核对更正：后来服务器加了出页图，用 MuPDF 命令行 `mutool` + `cjpeg`，`PageImages.swift`、接口 `GET /v1/workspaces/:ws/pdf/:hash/page/:n`，NAS 上要装 `mupdf-tools`；见 `WEB-READER-PLAN.md`。）
- ❌ 网页端离线。
- ❌ 改本地工作区的任何规则。
- ❌ 移动硬盘上同一个工作区的特殊处理（2026-10-31 用户定：「好像也不需要特殊处理」）：插上硬盘不自动同步、不提示，
  本机缓存与硬盘上那份同时打开也不拦；硬盘那份打开时照常各自和服务器同步（若它是服务器副本），否则就当独立的一份。
  用户用移动硬盘主要是为了少下载。§5 第 4 步里「硬盘副本」的自动同步因此不再做。

---

## 12. 已确认（2026-10-29）

1. §5 第 4 步的细化：原文件夹在**本机内置盘**上时，就地成为本机缓存，不再复制一份（在移动硬盘上的照用户选的方案：保留为硬盘副本、本机另建缓存）。✅ 用户同意。
2. S0 会动 App 的构建结构。✅ 用户同意；实际做法改成符号链接（§9），App 的构建没有变。
3. 先做服务器部分；**不碰安卓**（另一个 agent 在做安卓的功能追赶）。

---

## 13. 实现记录

> 本节全文已挪到 [records/SERVER-MODE-PLAN.md §13](records/SERVER-MODE-PLAN.md)；现状见文首「现状摘要」。

### 13.1 2026-10-29：S0 + S1 核心（`server/`，规则见 `server/AGENTS.md`）

> 本节全文已挪到 [records/SERVER-MODE-PLAN.md §13.1](records/SERVER-MODE-PLAN.md)；现状见文首「现状摘要」。

### 13.2 2026-10-29：HTTP 接口 + 命令行（用户拉取了第三方包之后）

> 本节全文已挪到 [records/SERVER-MODE-PLAN.md §13.2](records/SERVER-MODE-PLAN.md)；现状见文首「现状摘要」。

### 13.3 2026-10-29：S2 Mac 客户端第一轮（安卓 agent 提交 `1297482` 之后）

> 本节全文已挪到 [records/SERVER-MODE-PLAN.md §13.3](records/SERVER-MODE-PLAN.md)；现状见文首「现状摘要」。

### 13.4 2026-10-29：局域网发现（用户要求）

> 本节全文已挪到 [records/SERVER-MODE-PLAN.md §13.4](records/SERVER-MODE-PLAN.md)；现状见文首「现状摘要」。

### 13.5 2026-10-29：启动页「工作区」（用户要求：「否则没地方看到服务器上的工作区」）

> 本节全文已挪到 [records/SERVER-MODE-PLAN.md §13.5](records/SERVER-MODE-PLAN.md)；现状见文首「现状摘要」。

### 13.6 2026-10-29：Linux 版（用户提供 NAS：`ssh nas`，程序放 `/storage/app_bin`，测试数据放 `/storage/data/98_Misc/`）

> 本节全文已挪到 [records/SERVER-MODE-PLAN.md §13.6](records/SERVER-MODE-PLAN.md)；现状见文首「现状摘要」。

### 13.7 2026-10-29：S3 安卓模式1 客户端第一轮（用户：「做一下安卓连接服务器的支持吧」）

> 本节全文已挪到 [records/SERVER-MODE-PLAN.md §13.7](records/SERVER-MODE-PLAN.md)；现状见文首「现状摘要」。

### 13.8 2026-10-29：书库右键下载 + 进度显示在那一行；启动页随时能叫出来（用户要求）

> 本节全文已挪到 [records/SERVER-MODE-PLAN.md §13.8](records/SERVER-MODE-PLAN.md)；现状见文首「现状摘要」。

### 13.9 2026-10-30：启动页右键下载到本机（进度在那一行）/ 从服务器删除（确认两次）/ 重命名工作区（用户要求）

> 本节全文已挪到 [records/SERVER-MODE-PLAN.md §13.9](records/SERVER-MODE-PLAN.md)；现状见文首「现状摘要」。

### 13.10 2026-11-02：PDF 原地改了内容（加目录）→ 别的设备与网页拿到新版本（用户报）

> 本节全文已挪到 [records/SERVER-MODE-PLAN.md §13.10](records/SERVER-MODE-PLAN.md)；现状见文首「现状摘要」。

### 13.11 2026-11-03：笔记文件同步（§4.4）+ 引用笔记目录的服务器镜像（用户报 bug + 用户要求）

> 本节全文已挪到 [records/SERVER-MODE-PLAN.md §13.11](records/SERVER-MODE-PLAN.md)；现状见文首「现状摘要」。

### 13.12 2026-11-03：S4 开着工作区时收服务器的改动（用户要求：「开着工作区时拉服务器上的改动，或者服务器主动通知更新。多端都需要」）

> 本节全文已挪到 [records/SERVER-MODE-PLAN.md §13.12](records/SERVER-MODE-PLAN.md)；现状见文首「现状摘要」。

### 13.13 2026-11-10：收尾一轮（用户：「连接服务器的收尾做」）

> 本节全文已挪到 [records/SERVER-MODE-PLAN.md §13.13](records/SERVER-MODE-PLAN.md)；现状见文首「现状摘要」。

### 13.14 2026-11-28：先开窗、后台同步（用户：「启动到出现窗口有点慢…可以先打开再异步同步」）

> 本节全文已挪到 [records/SERVER-MODE-PLAN.md §13.14](records/SERVER-MODE-PLAN.md)；现状见文首「现状摘要」。

### 13.15 2026-12-01：下载为本地工作区 + 书库每本书的「保持离线」/「移除本机文件」（用户定「可以做」，只做 Mac）

**下载为本地工作区…**（服务器工作区的工作区菜单，与「变回本地工作区…」同一处；所有服务器工作区都有，缓存目录里的也有）

- 先弹保存面板选位置（默认名「<名字>（本地）」），再出一张面板显示进度（`DownloadAsLocalController`，`Sources/Window/Sheets/ServerSheets.swift`），
  活在 `Sources/ServerSync/ServerExport.swift`（纯 IO，spike 直接编）：
  1. 资料库：用窗口那条连接 `checkpointTruncate` + `VACUUM INTO`（同上传 / 离线副本 / 备份）；新库里 `SyncClient.detach`（删 `SyncClient.clientPrivateMetaKeys`
     列的全部客户端私有键 + 删 `sync_base`；2026-12-05 清理方案 P0-19 起只此一份清单，原来 `detach` 漏了 `srv_catchup`、这里另扫 `srv_*` 兜底）、借出记录 `offline_checkouts`；
     **换新的 `workspace_id`**，`workspace_name` = 保存时起的名字（免得最近列表里出现两个同名的）。
  2. 文件：图片 / 网页文件按库里的行拷（`MirrorBuilder.imagesToCopy` / `webFilesToCopy`），本机缓存里缺的再从服务器补（`downloadMissingImages` / `downloadMissingWebFiles`）；
     `Notes/`、`NotesMirror/`、回收站 `UniReader/Trash/` 整个拷。**不拷** `UniReader/note-sync.json`（笔记同步基线）和 `UniReader/Backups/`（缓存自己的备份，里面带着服务器身份，放回去就又成了服务器工作区）。
  3. PDF：**每个版本都要**——本机有就拷，没有就从服务器下（先逐个问大小、算总量、看目标卷空间够不够，再动手；进度按总字节）。
     放的位置沿用这个版本已有的工作区内路径（新库那行 location 原样有效），没有就 `PDFs/<uuid>.pdf` 并补一行 location（同离线副本的内化）。
     连不上服务器（或服务器出错）一次就不再一个个等超时，剩下的都算没拿到。
  4. 全部在**目标所在卷的临时目录**（`itemReplacementDirectory`，建不了就退回系统临时目录）里做；中途出错 / 取消整个删掉，不留半成品。
- 缺了什么如实说：一个版本都没拿到的书（`missingBooks`）→ 先停下列出来，问「仍然保存」还是取消（可以先在书库里把缺的下下来再来）；
  只缺旧版本的（`missingVersions`，通常是早就没有文件的旧版本）和连不上服务器，在完成提示里列出。
- 落地（`ServerExport.commit`）：目标已经是工作区 → 拒绝（保存面板问过「替换」也不行）；是别的东西（用户确认了替换）→ 先移到废纸篓再挪过去（红线⑪）。
  完成后问「现在打开它吗？」，打开 = `WorkspacePanels.route`（新窗口）。
- 原来的服务器缓存一个字节都不改，照常同步（导出时只用它的库连接做一次快照）。

**书库每本书**（侧栏右键，只在服务器工作区出现；多选时作用于选中的几本）

| 菜单 | 做什么 |
|---|---|
| 从服务器下载 | 原有（§13.8）。只算其中没下载、不在下的，都不满足就灰掉 |
| 保持离线（勾选项，多选时可能是「部分」） | 勾上 = 不管多大都保证本机有：本机没有的马上下（失败照样弹提示），之后开着时补文件（`prefetchSmallPDFs`，排在前面、不受 50MB 限制）和启动页「下载到本机」（`pendingPDFs(always:)`）都把它算进去 |
| 移除本机文件… | 删掉这本书在工作区里的 PDF；库里的行（含那条工作区内 location）不动，之后再下还落回原处，笔记笔迹不受影响 |

- 标记：没下载的仍是下载图标 + 灰一档（§13.8）；已下载的提示「已下载到这台 Mac」；勾了「保持离线」的行尾多一个 `arrow.down.circle`（`labelColor`），提示里也写着。
- 偏好存在本设备（`Sources/ServerSync/ServerOfflinePrefs.swift`，UserDefaults，按 `workspace_id` 分），**不进库、不随同步走**。有两种：
  「保持离线」和「只在服务器上」（移除本机文件之后记上，后台补文件不再把它下回来——否则小于 50MB 的书下次打开又自动下回来了）；两者互斥。
  用户点「从服务器下载」或勾「保持离线」就不再是「只在服务器上」。
- 「移除本机文件」的顺序（`ServerSyncCoordinator.removeLocalFile`，红线⑪ 的精神：先确认另有一份再删）：
  ① 正在下载的不许；正开着的（任何一扇阅读窗口的标签、参考窗显示着它）不许——确认框之前就拦下、列出书名让用户先关，问完服务器再查一次；
  ② 确认框（说清服务器那份还在、可以再下载、之后不自动下；勾着「保持离线」的会一并取消）；
  ③ **逐个按内容哈希问服务器**这份 PDF 在不在、大小对不对，有一份不在就整本不删（「本机这份是唯一的一份」）；
  ④ 记成「只在服务器上」（同时取消保持离线）→ 才删文件。只删工作区内的文件，工作区外的（用户自己的文件）一律不碰；没有工作区内文件的报「不在工作区里」。
  直接删除、不进废纸篓：这一步就是为了腾空间，服务器上的那份就是留着的副本（已按哈希核对）。
- 本地工作区不出现这几项（原有的「从服务器下载」本来也只在服务器工作区出现）。

**验证**：App Debug 编译通过（新文件 `ServerExport.swift` / `ServerOfflinePrefs.swift`，xcodegen 已重新生成）；`spike/server-client-test.sh` 新增 ⑫ 27 项，本机共 151 项全绿：
挑 PDF 时保持离线的不受上限、移除过的不下；导出先在临时目录、进度各步、本机拷 1 份 + 服务器下 1 份、如实报出缺书与缺旧版本、挪过去后临时目录删掉、
新 `workspace_id` 与名字、没有 `srv_*` 与 `sync_base`、同步的各表一行不少、下的 20MB 那本逐字节一致且补了 location、图片 / `Notes/` / 回收站带上、备份与笔记基线没带、
原缓存不动、「从服务器打开」不把导出的当缓存、目标已是工作区拒绝、连不上服务器如实报、放弃 / 取消不留东西、导出的那份能打开。
`ServerOfflinePrefs`（UserDefaults）与界面没有无头测试。没改 `Sources/Store/` / `Sources/Sync/`，服务器与 Linux 版不受影响。

**待用户实测**

（清单已登记在 `MANUAL-CHECKS.md` M-036。）

1. 服务器工作区 → 工具栏工作区菜单「下载为本地工作区…」→ 选位置 → 看进度走完；有本机没下载的大书时看它被下载进新工作区；完成后点「打开」，新窗口里书、笔记、图片、Markdown 笔记都在，工作区菜单里是本地工作区的那几项（「上传到服务器…」等）。
2. 原来那个服务器工作区照常同步（改一处，别的设备拿得到）；新那份改了不会上服务器。
3. 断开服务器（停掉服务器）时导出：本机没有的书在面板里列出来，问「仍然保存」。
4. 导出中途点「取消」：选的位置什么都没有。
5. 书库右键一本已下载的书「保持离线」→ 行尾出现标记；右键一本没下载的大书「保持离线」→ 马上开始下；关掉工作区再打开，保持离线的大书没下完的会接着自动下。
6. 右键一本已下载的书「移除本机文件…」→ 确认 → 变回下载图标；关掉再打开工作区，它不会被自动下回来；再「从服务器下载」能下回来。
7. 正开着的书「移除本机文件…」→ 提示先关掉。停掉服务器后「移除本机文件…」→ 报连不上、文件没删（服务器确认不了就不删）。
8. 本地工作区右键书：没有这三项。
