// App 侧的服务器客户端（`ServerClient` + `ServerSyncIO`）对着**真服务器**的端到端测试。方案 SERVER-MODE-PLAN.md §13.3。
// 运行（会自己起一个临时服务器，端口 18790，跑完关掉、删临时目录）：
//   bash spike/server-client-test.sh
//
// ① 配对 ② 上传本地工作区（工作区外的 PDF 被收进去、图片、Notes/）③ 另一台设备建缓存、按需下载 PDF
// ④ 两边各改一处后各跑一轮完整同步（含 20MB 的 PDF 分块上传）⑤ 上传中断后续传 ⑥ 变回本地工作区
// ⑦ 服务器上改名、别的设备拉到 ⑧ 启动页「下载到本机」：建缓存的进度、按大小挑 PDF、只写文件 ⑨ 从服务器删除。
// ⑪ 块向量（SEMANTIC-SYNC-PLAN.md）：只传缺的、分页拉、清理孤儿换 epoch。
// ⑫ 下载为本地工作区（ServerExport）+ 启动页下载按本设备的「保持离线」/「移除本机文件」挑 PDF。
import Foundation
import UniStore
import UniSync
import UniSyncClient


var pass = 0, fail = 0
func check(_ c: Bool, _ m: String) { if c { pass += 1; print("  ✅ \(m)") } else { fail += 1; print("  ❌ \(m)") } }

let env = ProcessInfo.processInfo.environment
guard let baseStr = env["SERVER_URL"], let base = URL(string: baseStr), let code = env["PAIRING_CODE"] else {
    print("要用 spike/server-client-test.sh 跑（它给 SERVER_URL / PAIRING_CODE）"); exit(2)
}
let fm = FileManager.default
let root = URL(fileURLWithPath: env["WORK_DIR"] ?? NSTemporaryDirectory()).appendingPathComponent("client-\(UUID().uuidString)")
try fm.createDirectory(at: root, withIntermediateDirectories: true)

func t(_ m: Int) -> String { String(format: "2026-10-29T11:%02d:00.000Z", m) }
func sha(_ d: Data) -> String { ContentHash.sha256Hex(d) }
func randomData(_ n: Int) -> Data { Data((0..<n).map { _ in UInt8.random(in: 0...255) }) }
func noteCount(_ folder: URL, id: String) throws -> Int {
    let s = try LibraryStore(workspaceFolder: folder); defer { s.close() }
    return try s.withMirrorDB { try $0.query("SELECT id FROM note WHERE id=?", [.text(id)]).count }
}
func specState(_ folder: URL) throws -> [String: [String: String]] {
    let s = try LibraryStore(workspaceFolder: folder); defer { s.close() }
    return try s.withMirrorDB { try SyncRows.specState($0) }
}

// ============================================================
print("① 配对")
let paired = try await ServerClient.pair(baseURL: base, code: code, deviceName: "spike")
let client = ServerClient(baseURL: base, token: paired.token)
check(paired.schemaVersion == LibraryStore.schemaVersion, "数据版本一致（\(paired.schemaVersion)）")
do {
    _ = try await ServerClient.pair(baseURL: base, code: "WRONGWRONG", deviceName: "x")
    check(false, "错的配对码应该被拒")
} catch let e as ServerClient.Failure {
    check(e.status == 401 && !(e.errorDescription ?? "").isEmpty, "错的配对码 → 401，带服务器给的说明：\(e.errorDescription ?? "")")
}
check(try await client.info().deviceName == "spike", "令牌能用（info）")

// ============================================================
print("② 上传本地工作区")
let a = root.appendingPathComponent("A.unrd")
try fm.createDirectory(at: a, withIntermediateDirectories: true)
var storeA = try LibraryStore(workspaceFolder: a)
try storeA.setWorkspaceName("客户端测试")
let wid = try storeA.ensureWorkspaceId()
let extDir = root.appendingPathComponent("外部")
try fm.createDirectory(at: extDir, withIntermediateDirectories: true)
let pdfA = Data("这是一份工作区外的 PDF".utf8)
let hashA = sha(pdfA)
try pdfA.write(to: extDir.appendingPathComponent("book.pdf"))
let img = Data("png bytes".utf8)
let imgSha = sha(img)
try fm.createDirectory(at: ImageAssets.folder(in: a), withIntermediateDirectories: true)
try img.write(to: ImageAssets.url(in: a, sha256: imgSha, ext: "png"))
try fm.createDirectory(at: a.appendingPathComponent("Notes/子目录"), withIntermediateDirectories: true)
try Data("# 笔记".utf8).write(to: a.appendingPathComponent("Notes/子目录/a.md"))
try storeA.withMirrorDB { db in
    try db.run("INSERT INTO document(id,title,page_count,added_at,last_opened_at) VALUES('D1','书',1,?,?)", [.text(t(0)), .text(t(0))])
    try db.run("INSERT INTO variant(id,document_id,content_hash,page_count,added_at) VALUES('V1','D1',?,1,?)", [.text(hashA), .text(t(0))])
    try db.run("INSERT INTO location(id,variant_id,path,in_workspace) VALUES('L1','V1',?,0)",
               [.text(extDir.appendingPathComponent("book.pdf").path)])
    try db.run("""
    INSERT INTO note(id,document_id,kind,page,anchor_x,anchor_y,anchor_w,anchor_h,payload,created_at,updated_at)
    VALUES('N1','D1',0,0,0,0,0,0,X'7B7D',?,?)
    """, [.text(t(1)), .text(t(1))])
    try db.run("INSERT INTO image(sha256,ext,width,height,bytes,created_at) VALUES(?,'png',1,1,9,?)", [.text(imgSha), .text(t(0))])
}
let plan = try ServerSyncIO.prepareUpload(store: storeA, folder: a, staging: root.appendingPathComponent("staging"))
let rels = plan.files.map(\.rel)
check(rels.contains { $0.hasPrefix("PDFs/") }, "工作区外的 PDF 收进上传清单（\(rels.first { $0.hasPrefix("PDFs/") } ?? "")）")
check(rels.contains("Images/\(imgSha).png"), "图片在清单里")
check(rels.contains("Notes/子目录/a.md"), "Notes/ 下的笔记在清单里")
check(plan.missingPDFs == 0, "没有找不到文件的书")
let ws = try await ServerSyncIO.upload(plan, client: client) { _, _, _ in }
check(ws.id == wid && ws.name == "客户端测试", "登记成功：\(ws.name)")
try storeA.setMeta(SyncClient.metaServerURL, base.absoluteString)
try storeA.withMirrorDB { try SyncClient.writeBase($0, plan.base, pulledRev: ws.head) }
check(try await client.workspaces().map(\.id) == [wid], "工作区列表里有它")
check(try await client.pdfSize(wid, hash: hashA) == Int64(pdfA.count), "PDF 传上去了")
check(try storeA.withMirrorDB { try SyncClient.localChanges($0, folder: a) }.isEmpty, "上传完本机与服务器一致（没有待推的改动）")
storeA.close()

// ============================================================
print("③ 另一台设备：建缓存、按需下载 PDF")
let bDir = root.appendingPathComponent("B")
let b = try await ServerSyncIO.createCache(in: bDir, name: ws.name, serverURL: base.absoluteString,
                                           client: client, wid: wid) { _ in }
check(ServerSyncIO.serverURL(of: b) == base.absoluteString, "缓存记着服务器地址")
check(try noteCount(b, id: "N1") == 1, "笔记在缓存里")
check(ImageAssets.exists(in: b, sha256: imgSha, ext: "png"), "图片补下来了")
check(ServerSyncIO.findCache(workspaceId: wid, root: root)?.resolvingSymlinksInPath().path == b.resolvingSymlinksInPath().path,
      "按 workspace_id 找得到缓存（根目录 / 主机 / 工作区.unrd）")
let got = b.appendingPathComponent("PDFs/\(hashA).pdf")
try await client.downloadPDF(wid, hash: hashA, to: got)
check((try? Data(contentsOf: got)) == pdfA, "PDF 下载下来逐字节一致")

// ============================================================
print("④ 两边各改一处，各跑一轮完整同步")
storeA = try LibraryStore(workspaceFolder: a)
let big = randomData(20 * 1024 * 1024)
let bigHash = sha(big)
try fm.createDirectory(at: a.appendingPathComponent("PDFs"), withIntermediateDirectories: true)
try big.write(to: a.appendingPathComponent("PDFs/big.pdf"))
try storeA.withMirrorDB { db in
    try db.run("INSERT INTO document(id,title,page_count,added_at,last_opened_at) VALUES('D2','大书',1,?,?)", [.text(t(2)), .text(t(2))])
    try db.run("INSERT INTO variant(id,document_id,content_hash,page_count,added_at) VALUES('V2','D2',?,1,?)", [.text(bigHash), .text(t(2))])
    try db.run("INSERT INTO location(id,variant_id,path,in_workspace) VALUES('L2','V2','PDFs/big.pdf',1)")
    try db.run("""
    INSERT INTO note(id,document_id,kind,page,anchor_x,anchor_y,anchor_w,anchor_h,payload,created_at,updated_at)
    VALUES('N2','D2',0,0,0,0,0,0,X'7B7D',?,?)
    """, [.text(t(3)), .text(t(3))])
}
storeA.close()   // 完整一轮只在没有活连接时跑
try await ServerSyncIO.closedRound(folder: a, client: client, wid: wid)
check(try await client.pdfSize(wid, hash: bigHash) == Int64(big.count), "20MB 的 PDF 分块传上去了")
// 侧栏那一行的下载进度靠这个回调（`ServerClient.DownloadWatcher`）
final class Seen: @unchecked Sendable { let lock = NSLock(); var values: [Int64] = [] }
let seen = Seen()
let bigBack = root.appendingPathComponent("big-back.pdf")
try await client.downloadPDF(wid, hash: bigHash, to: bigBack) { n in seen.lock.withLock { seen.values.append(n) } }
let reported = seen.lock.withLock { seen.values }
check((try? Data(contentsOf: bigBack)) == big, "20MB 带进度下载，逐字节一致")
check(reported.last == Int64(big.count) && reported == reported.sorted(),
      "进度回调单调递增、最后一次 = 文件大小（共 \(reported.count) 次）")
let storeB = try LibraryStore(workspaceFolder: b)
try storeB.withMirrorDB { db in
    try db.run("""
    INSERT INTO note(id,document_id,kind,page,anchor_x,anchor_y,anchor_w,anchor_h,payload,created_at,updated_at)
    VALUES('N3','D1',0,0,0,0,0,0,X'7B7D',?,?)
    """, [.text(t(4)), .text(t(4))])
}
storeB.close()
try await ServerSyncIO.closedRound(folder: b, client: client, wid: wid)
try await ServerSyncIO.closedRound(folder: a, client: client, wid: wid)
check(try noteCount(b, id: "N2") == 1, "B 拉到了 A 新加的笔记")
check(try noteCount(a, id: "N3") == 1, "A 拉到了 B 新加的笔记")
check(try specState(a) == specState(b), "两台设备的行一致")

// 网页（`WEB-DOC-PLAN.md §4`）：A 导入一份课件（行 + `Web/` 文件 + 页面存的数据）→ B 同步后文件齐了；B 改数据 → A 拿到
let course = root.appendingPathComponent("course")
try FileManager.default.createDirectory(at: course.appendingPathComponent("img"), withIntermediateDirectories: true)
try Data("<html><body>课件</body></html>".utf8).write(to: course.appendingPathComponent("index.html"))
try randomData(300_000).write(to: course.appendingPathComponent("img/pic.png"))
let webEntries = try WebAssets.importFolder(course, into: a)
let webStoreA = try LibraryStore(workspaceFolder: a)
let webId = UUID().uuidString
try webStoreA.upsertWebDoc(LibWebDoc(id: webId, title: "课件", entry: "index.html", manifest: WebAssets.encode(webEntries),
                                     bytes: webEntries.reduce(0) { $0 + $1.n }, createdAt: .now, updatedAt: .now, lastOpenedAt: nil))
try webStoreA.setWebKV(webId: webId, key: "progress", value: "{\"ch\":1}")
webStoreA.close()
try await ServerSyncIO.closedRound(folder: a, client: client, wid: wid)
try await ServerSyncIO.closedRound(folder: b, client: client, wid: wid)
check(webEntries.allSatisfy { WebAssets.exists(in: b, sha256: $0.h) }, "网页：B 同步后课件的文件都下来了")
check(webEntries.allSatisfy { (try? ContentHash.sha256Hex(fileAt: WebAssets.url(in: b, sha256: $0.h))) == $0.h }, "网页：下来的文件哈希对得上")
do {
    let sb = try LibraryStore(workspaceFolder: b)
    check((try sb.webKVValue(webId: webId, key: "progress")) == "{\"ch\":1}", "网页：页面存的数据跟过来了")
    try sb.setWebKV(webId: webId, key: "progress", value: "{\"ch\":2}", at: Date().addingTimeInterval(5))
    sb.close()
}
try await ServerSyncIO.closedRound(folder: b, client: client, wid: wid)
try await ServerSyncIO.closedRound(folder: a, client: client, wid: wid)
do {
    let sa = try LibraryStore(workspaceFolder: a)
    check((try sa.webKVValue(webId: webId, key: "progress")) == "{\"ch\":2}", "网页：B 改的数据回到了 A")
    sa.close()
}
check(try specState(a) == specState(b), "网页同步后两台设备的行一致")
// 旧版客户端拉取时跳过了网页两张表、修订号却记到了后面（2026-11-19 平板上踩到）：升级后的第一轮要补拉回来
do {
    let sb = try LibraryStore(workspaceFolder: b)
    try sb.withMirrorDB { db in
        try db.run("DELETE FROM web_kv"); try db.run("DELETE FROM web_doc")
        try db.run("DELETE FROM sync_base WHERE tbl IN ('web_doc','web_kv')")
        try db.run("DELETE FROM meta WHERE key=?", [.text(SyncClient.metaCatchUp)])
    }
    sb.close()
}
try await ServerSyncIO.closedRound(folder: b, client: client, wid: wid)
do {
    let sb = try LibraryStore(workspaceFolder: b)
    check((try sb.webDoc(id: webId)) != nil, "补拉：旧版跳过的网页这一轮拉回来了")
    check((try sb.webKVValue(webId: webId, key: "progress")) == "{\"ch\":2}", "补拉：页面存的数据也回来了")
    check(sb.withMirrorDB { SyncClient.pendingCatchUp($0) }.isEmpty, "补拉：记下已补过，下一轮不再从头拉")
    sb.close()
}
check(try specState(a) == specState(b), "补拉后两台设备的行一致")
// 旧版服务器不认识网页表：A 推上去被忽略、A 却记成「已推」（2026-11-19 Mac 上 10:34 导入、服务器 11:12 才升级）——补一次时要重新推上去
let lateId = UUID().uuidString
do {
    let late = root.appendingPathComponent("late")
    try FileManager.default.createDirectory(at: late, withIntermediateDirectories: true)
    try Data("<html><body>旧服务器时导入的</body></html>".utf8).write(to: late.appendingPathComponent("index.html"))
    let es = try WebAssets.importFolder(late, into: a)
    let sa = try LibraryStore(workspaceFolder: a)
    try sa.upsertWebDoc(LibWebDoc(id: lateId, title: "旧服务器时导入", entry: "index.html", manifest: WebAssets.encode(es),
                                  bytes: es.reduce(0) { $0 + $1.n }, createdAt: .now, updatedAt: .now, lastOpenedAt: nil))
    try sa.withMirrorDB { db in
        try MirrorStore.rebuildSyncBase(db)   // 像推过了一样记进基线（服务器其实没有）
        try db.run("DELETE FROM meta WHERE key=?", [.text(SyncClient.metaCatchUp)])
    }
    sa.close()
}
try await ServerSyncIO.closedRound(folder: a, client: client, wid: wid)
try await ServerSyncIO.closedRound(folder: b, client: client, wid: wid)
do {
    let sb = try LibraryStore(workspaceFolder: b)
    let w = try sb.webDoc(id: lateId)
    check(w != nil, "补推：旧服务器忽略过的网页重新推上去了，B 拿到了")
    check(w.map { $0.entries.allSatisfy { WebAssets.exists(in: b, sha256: $0.h) } } ?? false, "补推：文件也传上去、B 也下来了")
    sb.close()
}
check(try specState(a) == specState(b), "补推后两台设备的行一致")
// 开着时补拉（`ServerSyncCoordinator.catchUpWhileOpen` 的两步 `ServerSyncIO.fetchCatchUp` / `applyCatchUp`）：大工作区打开前那一轮
// 补拉总是超时被取消（2026-11-20 mac-mini 上 301 工作区升级后网页一直是空的），改成开着时再补一次
do {
    // B：像旧版那样跳过了网页两张表
    let sb = try LibraryStore(workspaceFolder: b)
    try sb.withMirrorDB { db in
        try db.run("DELETE FROM web_kv"); try db.run("DELETE FROM web_doc")
        try db.run("DELETE FROM sync_base WHERE tbl IN ('web_doc','web_kv')")
        try db.run("DELETE FROM meta WHERE key=?", [.text(SyncClient.metaCatchUp)])
    }
    let want = Set(sb.withMirrorDB { SyncClient.pendingCatchUp($0) })
    check(want == ["web_doc", "web_kv"], "开着时补拉：B 还没补过网页两张表")
    let rows = try await ServerSyncIO.fetchCatchUp(client: client, wid: wid, want: want)
    check(!rows.isEmpty && rows.allSatisfy { want.contains($0.table) }, "开着时补拉：只拉回网页两张表的行（\(rows.count) 行）")
    _ = try sb.withMirrorDB { db in try ServerSyncIO.applyCatchUp(db, folder: b, want: want, rows: rows) }
    let backA = try sb.webDoc(id: webId), backB = try sb.webDoc(id: lateId)
    check(backA != nil && backB != nil, "开着时补拉：两份网页都回来了")
    check((try sb.webKVValue(webId: webId, key: "progress")) == "{\"ch\":2}", "开着时补拉：页面存的数据也回来了")
    check(sb.withMirrorDB { SyncClient.pendingCatchUp($0) }.isEmpty, "开着时补拉：记下已补过")
    sb.close()
}
check(try specState(a) == specState(b), "开着时补拉后两台设备的行一致")
// A：旧服务器忽略过、却记成已推的网页——开着时补拉清了基线，下一次推送把它推上去
let openLateId = UUID().uuidString
do {
    let late = root.appendingPathComponent("late-open")
    try FileManager.default.createDirectory(at: late, withIntermediateDirectories: true)
    try Data("<html><body>开着时补推的</body></html>".utf8).write(to: late.appendingPathComponent("index.html"))
    let es = try WebAssets.importFolder(late, into: a)
    let sa = try LibraryStore(workspaceFolder: a)
    try sa.upsertWebDoc(LibWebDoc(id: openLateId, title: "开着时补推", entry: "index.html", manifest: WebAssets.encode(es),
                                  bytes: es.reduce(0) { $0 + $1.n }, createdAt: .now, updatedAt: .now, lastOpenedAt: nil))
    try sa.withMirrorDB { db in
        try MirrorStore.rebuildSyncBase(db)
        try db.run("DELETE FROM meta WHERE key=?", [.text(SyncClient.metaCatchUp)])
    }
    let want = Set(sa.withMirrorDB { SyncClient.pendingCatchUp($0) })
    let rows = try await ServerSyncIO.fetchCatchUp(client: client, wid: wid, want: want)
    _ = try sa.withMirrorDB { db in try ServerSyncIO.applyCatchUp(db, folder: a, want: want, rows: rows) }
    check((try sa.webDoc(id: openLateId)) != nil, "开着时补推：A 本机那份没被补拉冲掉")
    sa.close()
}
try await ServerSyncIO.closedRound(folder: a, client: client, wid: wid)   // 代替开着时的下一次推送
try await ServerSyncIO.closedRound(folder: b, client: client, wid: wid)
do {
    let sb = try LibraryStore(workspaceFolder: b)
    let w = try sb.webDoc(id: openLateId)
    check(w != nil, "开着时补推：旧服务器忽略过的网页推上去了，B 拿到了")
    check(w.map { $0.entries.allSatisfy { WebAssets.exists(in: b, sha256: $0.h) } } ?? false, "开着时补推：文件也下来了")
    sb.close()
}
check(try specState(a) == specState(b), "开着时补推后两台设备的行一致")

// ============================================================
print("⑤ 上传中断后续传")
let part = randomData(12 * 1024 * 1024)
let partHash = sha(part)
let partFile = root.appendingPathComponent("part.pdf")
try part.write(to: partFile)
var req = URLRequest(url: base.appendingPathComponent("v1/workspaces/\(wid)/pdf/\(partHash)"))
req.httpMethod = "PUT"
req.setValue("Bearer \(paired.token)", forHTTPHeaderField: "Authorization")
req.setValue("0", forHTTPHeaderField: "Upload-Offset")
req.setValue(String(part.count), forHTTPHeaderField: "Upload-Length")
let direct = URLSessionConfiguration.default
direct.connectionProxyDictionary = [:]      // 同 ServerClient：连服务器不走系统代理
let (_, r1) = try await URLSession(configuration: direct).upload(for: req, from: part.prefix(3 * 1024 * 1024))
check((r1 as? HTTPURLResponse)?.statusCode == 202, "先传 3MB 就断：202")
check(try await client.pdfSize(wid, hash: partHash) == nil, "服务器上还没有完整的")
try await client.uploadPDF(wid, hash: partHash, file: partFile)
check(try await client.pdfSize(wid, hash: partHash) == Int64(part.count), "续传补齐")
let back = root.appendingPathComponent("back.pdf")
try await client.downloadPDF(wid, hash: partHash, to: back)
check((try? Data(contentsOf: back)) == part, "下载回来逐字节一致")

// ============================================================
print("⑥ 变回本地工作区（A 是就地变成缓存的原件）")
let rowsBefore = try specState(a)
do {
    let s = try LibraryStore(workspaceFolder: a); defer { s.close() }
    try s.withMirrorDB { try ServerSyncIO.detach($0, folder: a) }
}
check(ServerSyncIO.serverLink(of: a) == nil, "库里不再记服务器（App 当它是本地工作区）")
check(ServerSyncIO.findCache(workspaceId: wid, root: root)?.resolvingSymlinksInPath().path == b.resolvingSymlinksInPath().path,
      "「从服务器打开」不再把 A 当缓存，只认 B")
check(try specState(a) == rowsBefore, "资料一行不少")
check(try await client.workspaces().contains { $0.id == wid }, "服务器上那份还在")

// ============================================================
print("⑦ 服务器上改名，别的设备同步时拿到")
let renamed = try await client.renameWorkspace(wid, name: "  改过名的工作区 ")
check(renamed.name == "改过名的工作区", "改名回来的是新名字（去掉首尾空白）")
check(try await client.workspaces().first { $0.id == wid }?.name == "改过名的工作区", "列表里是新名字")
try await ServerSyncIO.closedRound(folder: b, client: client, wid: wid)
check(LibraryStore.peekIdentity(folder: b)?.name == "改过名的工作区", "B 同步一轮拿到新名字")
do {
    _ = try await client.renameWorkspace(wid, name: "   ")
    check(false, "空名字应该被拒")
} catch let e as ServerClient.Failure {
    check(e.status == 400 && !e.isUnsupportedRoute, "空名字 → 400，不当成「服务器太旧」")
}

// ============================================================
print("⑩ 笔记文件：两台设备双向同步（B 是 ③ 的缓存，再建一台 D）")
func readNote(_ folder: URL, _ rel: String) -> String? { try? String(contentsOf: folder.appendingPathComponent(rel), encoding: .utf8) }
func writeNote(_ folder: URL, _ rel: String, _ text: String) throws {
    let u = folder.appendingPathComponent(rel)
    try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: u)
}
func notesList() async throws -> [String: SyncNotes.Entry] {
    Dictionary(try await client.listNotes(wid).files.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
}
func conflictCopies(_ folder: URL, of name: String) -> [String] {
    let dir = folder.appendingPathComponent("Notes/子目录")
    return ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasPrefix("\(name) (冲突 ") }.sorted()
}
func serverNoteText(_ path: String) async throws -> String {
    let tmp = root.appendingPathComponent("dl-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: tmp) }
    _ = try await client.downloadNote(wid, path: path, to: tmp)
    return try String(contentsOf: tmp, encoding: .utf8)
}
var clientD = client
clientD.deviceName = "设备D"
let dDir = root.appendingPathComponent("D")
let d = try await ServerSyncIO.createCache(in: dDir, name: "D", serverURL: base.absoluteString, client: clientD, wid: wid) { _ in }
check(readNote(b, "Notes/子目录/a.md") == "# 笔记", "B 建缓存时拿到了首次上传带上去的笔记")
check(readNote(d, "Notes/子目录/a.md") == "# 笔记", "D 建缓存时也拿到了")

// 用户报的 bug：一台设备新建的笔记，别的设备要能拿到
try writeNote(b, "Notes/操作系统.md", "- 多线程模型\n\t- XXX")
try writeNote(b, "Notes/.obsidian/app.json", "{}")
try writeNote(b, "Notes/.DS_Store", "x")
try writeNote(b, "Notes/半截.md.part", "x")
var rep = try await ServerNoteSync.sync(folder: b, client: client, wid: wid, sources: [], mode: .pushOnly)
check(rep.pushed == 1, "开着时只推：B 新建的笔记传上去了（\(rep.summary)）")
var list = try await notesList()
check(list["Notes/操作系统.md"]?.deleted == false, "服务器清单里有它")
check(!list.keys.contains { $0.contains(".obsidian") || $0.contains(".DS_Store") || $0.hasSuffix(".part") }, "隐藏文件 / 临时文件不上传")
rep = try await ServerNoteSync.sync(folder: b, client: client, wid: wid, sources: [], mode: .pushOnly)
check(!rep.touched, "再推一次什么也不做（基线对上了）")
try await ServerSyncIO.closedRound(folder: d, client: clientD, wid: wid)
check(readNote(d, "Notes/操作系统.md") == "- 多线程模型\n\t- XXX", "D 完整一轮之后拿到了这篇笔记，逐字一致")

// 另一边改 → 这边拿到
try writeNote(d, "Notes/操作系统.md", "- 多线程模型\n\t- 用户级线程")
try await ServerSyncIO.closedRound(folder: d, client: clientD, wid: wid)
try await ServerSyncIO.closedRound(folder: b, client: client, wid: wid)
check(readNote(b, "Notes/操作系统.md") == "- 多线程模型\n\t- 用户级线程", "D 改的正文，B 同步后拿到")

// 两边都改 → 服务器先到的留在原路径，后到的另存冲突副本；两份字节都在，两台设备最后一致
try writeNote(b, "Notes/子目录/a.md", "B 的版本")
try writeNote(d, "Notes/子目录/a.md", "D 的版本")
try await ServerSyncIO.closedRound(folder: b, client: client, wid: wid)
let dRep = try await ServerSyncIO.closedRound(folder: d, client: clientD, wid: wid)
check(readNote(d, "Notes/子目录/a.md") == "B 的版本", "冲突：原路径是先到的 B 的版本")
let dCopies = conflictCopies(d, of: "a")
check(dCopies.count == 1 && readNote(d, "Notes/子目录/" + dCopies[0]) == "D 的版本", "冲突：D 的版本一字不改另存成 \(dCopies.first ?? "?")")
check(dCopies.first?.contains("设备D") == true, "副本名里带设备名")
check(dRep.conflicts.count == 1, "报告里列出了冲突副本")
try await ServerSyncIO.closedRound(folder: b, client: client, wid: wid)
check(conflictCopies(b, of: "a").count == 1 && readNote(b, "Notes/子目录/" + (conflictCopies(b, of: "a").first ?? "")) == "D 的版本",
      "B 也拿到了冲突副本，两台设备都有两份")
check(readNote(b, "Notes/子目录/a.md") == "B 的版本", "B 的原路径没动")

// 开着时（只推）遇到服务器上又变过的：不覆盖，留给下一次完整一轮
try writeNote(b, "Notes/操作系统.md", "B 又改")
try await ServerSyncIO.closedRound(folder: b, client: client, wid: wid)               // 先推上去
try writeNote(d, "Notes/操作系统.md", "D 也改")                                        // D 不知道
rep = try await ServerNoteSync.sync(folder: d, client: clientD, wid: wid, sources: [], mode: .pushOnly)
check(rep.skipped == 1 && rep.pushed == 0, "只推遇到服务器已变：不收、记下来（\(rep.summary)）")
check(readNote(d, "Notes/操作系统.md") == "D 也改", "本机文件没被动")
check(try await serverNoteText("Notes/操作系统.md") == "B 又改", "服务器上还是 B 的")
try await ServerSyncIO.closedRound(folder: d, client: clientD, wid: wid)               // 完整一轮收拾成冲突副本
check(readNote(d, "Notes/操作系统.md") == "B 又改", "完整一轮之后原路径是服务器的")
check(((try? fm.contentsOfDirectory(atPath: d.appendingPathComponent("Notes").path)) ?? []).contains {
    $0.hasPrefix("操作系统 (冲突 ") && readNote(d, "Notes/" + $0) == "D 也改"
}, "D 的内容留在冲突副本里")

// 删除：先归档再删；别的设备本机挪进 .trash，不是抹掉
try fm.removeItem(at: b.appendingPathComponent("Notes/操作系统.md"))
rep = try await ServerNoteSync.sync(folder: b, client: client, wid: wid, sources: [], mode: .pushOnly)
check(rep.removedRemote == 1, "B 删了，服务器上也删（\(rep.summary)）")
list = try await notesList()
check(list["Notes/操作系统.md"]?.deleted == true, "服务器留墓碑")
try await ServerSyncIO.closedRound(folder: d, client: clientD, wid: wid)
check(readNote(d, "Notes/操作系统.md") == nil, "D 同步后这篇没了")
let dTrash = (fm.enumerator(atPath: d.appendingPathComponent("Notes/.trash").path)?.allObjects as? [String]) ?? []
check(dTrash.contains { $0.hasSuffix("操作系统.md") }, "D 把它挪进了 Notes/.trash（\(dTrash.count) 项），没有抹掉")

// 改动优先于删除：一边删、另一边改过 → 留下改过的
try writeNote(d, "Notes/子目录/b.md", "原文")
try await ServerSyncIO.closedRound(folder: d, client: clientD, wid: wid)
try await ServerSyncIO.closedRound(folder: b, client: client, wid: wid)
try fm.removeItem(at: b.appendingPathComponent("Notes/子目录/b.md"))
try await ServerSyncIO.closedRound(folder: b, client: client, wid: wid)                 // 服务器记墓碑
try writeNote(d, "Notes/子目录/b.md", "D 改过")
try await ServerSyncIO.closedRound(folder: d, client: clientD, wid: wid)
check(readNote(d, "Notes/子目录/b.md") == "D 改过", "D 改过的没有被别处的删除带走")
try await ServerSyncIO.closedRound(folder: b, client: client, wid: wid)
check(readNote(b, "Notes/子目录/b.md") == "D 改过", "B 也拿回了改过的版本")

// 服务器上压根没记录（不是墓碑）绝不当成「被删了」
// （人为模拟：D 有基线，把服务器清单里这篇的墓碑换成没有——这里用一个新建、从没上传的路径代替：本机多出的永远只会被上传）
try writeNote(d, "Notes/只在D.md", "d only")
try await ServerSyncIO.closedRound(folder: d, client: clientD, wid: wid)
check(readNote(d, "Notes/只在D.md") == "d only", "只在本机的笔记不会被清掉")
check(try await notesList()["Notes/只在D.md"]?.deleted == false, "而是传上了服务器")

// ============================================================
print("⑩b 引用目录的服务器镜像：本机有 → 传上去；本机没有 → 拉一份只读副本")
let vault = root.appendingPathComponent("外部笔记/vault")
try writeNote(vault.deletingLastPathComponent(), "vault/x.md", "# x")
try writeNote(vault.deletingLastPathComponent(), "vault/sub/y.md", "# y [[x]]")
try writeNote(vault.deletingLastPathComponent(), "vault/img.png", "png")
try writeNote(vault.deletingLastPathComponent(), "vault/.obsidian/cfg.json", "{}")
let srcJSON = "[{\"id\":\"SRC1\",\"kind\":\"reference\",\"name\":\"vault\",\"path\":\"\(vault.path)\",\"paths\":[\"\(vault.path)\"]}]"
for f in [b, d] {
    let st = try LibraryStore(workspaceFolder: f); defer { st.close() }
    try st.setMeta("note_sources", srcJSON)
}
try await ServerSyncIO.closedRound(folder: b, client: client, wid: wid)
list = try await notesList()
check(["x.md", "sub/y.md", "img.png"].allSatisfy { list["NotesMirror/SRC1/\($0)"]?.deleted == false }, "本机有这个目录：整个传上服务器的 NotesMirror/SRC1/（含附件）")
check(!list.keys.contains { $0.contains("NotesMirror/SRC1/.obsidian") }, "隐藏目录不传")
check(readNote(b, "NotesMirror/SRC1/x.md") == nil, "有本机目录的设备不会再往工作区里拉一份")

// D 这台「没有」这个目录：把外部目录挪开再让 D 同步（同一台机器上模拟另一台电脑）
let moved = root.appendingPathComponent("外部笔记/vault-moved")
try fm.moveItem(at: vault, to: moved)
try await ServerSyncIO.closedRound(folder: d, client: clientD, wid: wid)
check(readNote(d, "NotesMirror/SRC1/x.md") == "# x" && readNote(d, "NotesMirror/SRC1/sub/y.md") == "# y [[x]]"
      && readNote(d, "NotesMirror/SRC1/img.png") == "png", "本机没有这个目录：服务器镜像拉到了 NotesMirror/SRC1/，逐字一致")
check(ServerNoteSync.referenceSources(db: try SQLiteDB(path: d.appendingPathComponent("UniReader/library.sqlite").path)).first?.id == "SRC1",
      "从 note_sources 读得到引用目录")

// 目录回来了（本机有）：本机为准，不读镜像；改动、删除都传上去，镜像跟着变
try fm.moveItem(at: moved, to: vault)
try writeNote(vault.deletingLastPathComponent(), "vault/x.md", "# x 改")
try fm.removeItem(at: vault.appendingPathComponent("sub/y.md"))
try await ServerSyncIO.closedRound(folder: b, client: client, wid: wid)
list = try await notesList()
check(list["NotesMirror/SRC1/sub/y.md"]?.deleted == true, "本机删掉的文件，服务器镜像里也删")
// 镜像订阅者：把外部目录再挪走，让 D 当订阅者
try fm.moveItem(at: vault, to: moved)
try await ServerSyncIO.closedRound(folder: d, client: clientD, wid: wid)
check(readNote(d, "NotesMirror/SRC1/x.md") == "# x 改", "订阅的一方跟着更新")
check(readNote(d, "NotesMirror/SRC1/sub/y.md") == nil, "服务器上删掉的，订阅方的副本也清掉")

// 本机目录是空的（外置盘没挂上之类）：什么都不动，别把镜像删光
let emptyDir = root.appendingPathComponent("外部笔记/vault")
try fm.createDirectory(at: emptyDir, withIntermediateDirectories: true)
try await ServerSyncIO.closedRound(folder: b, client: client, wid: wid)
list = try await notesList()
check(list["NotesMirror/SRC1/x.md"]?.deleted == false && list["NotesMirror/SRC1/img.png"]?.deleted == false,
      "本机目录是空的 → 不把服务器上的镜像删光")
try? fm.removeItem(at: emptyDir)
try? fm.moveItem(at: moved, to: vault)

// ============================================================
print("⑩c 开着工作区（S4）：服务器通知 → 拉取，开着的笔记绕开")
let liveB = try LibraryStore(workspaceFolder: b)        // B 现在「开着」：窗口持有这条连接
let liveDB = liveB.withMirrorDB { $0 }
func decodePull(_ rev: UInt64) async throws -> SyncWire.PullResponse { try SyncWire.decodePullResponse(try await client.pull(wid, since: rev)) }

// 没有动静 → 超时回 changed:false
let idle0 = SyncClient.pulledRev(liveDB)
let idleNotes = try await client.listNotes(wid).head
let idleStart = Date()
let idle = try await client.waitForChange(wid, rows: try await decodePull(idle0).head, notes: idleNotes, timeout: 1)
check(!idle.changed && Date().timeIntervalSince(idleStart) >= 0.9, "没动静：wait 挂满超时、changed=false")

// 修订号已经不一样 → 立刻回
let t1 = Date()
let already = try await client.waitForChange(wid, rows: 0, notes: 0, timeout: 20)
check(already.changed && Date().timeIntervalSince(t1) < 2, "已经不一样：wait 立刻回")

// B 挂着等；D 加一条笔记并同步 → B 被叫醒
let headNow = try await decodePull(0).head
let waitStart = Date()
async let woke = client.waitForChange(wid, rows: headNow, notes: idleNotes, timeout: 20)
try await Task.sleep(nanoseconds: 400_000_000)
do {
    let sd = try LibraryStore(workspaceFolder: d); defer { sd.close() }
    try sd.withMirrorDB { db in
        try db.run("""
        INSERT INTO note(id,document_id,kind,page,anchor_x,anchor_y,anchor_w,anchor_h,payload,created_at,updated_at)
        VALUES('N-LIVE','D1',0,0,0,0,0,0,X'7B7D',?,?)
        """, [.text(t(20)), .text(t(20))])
    }
}
try await ServerSyncIO.closedRound(folder: d, client: clientD, wid: wid)
let ch = try await woke
check(ch.changed && ch.rows > headNow && Date().timeIntervalSince(waitStart) < 5, "挂着的 wait 被别的设备的推送叫醒（\(Int(Date().timeIntervalSince(waitStart) * 1000))ms 内）")

// 开着时拉：攒齐页 → 应用到窗口那条连接 → 记修订号；开着的库里出现新行，基线对上（再拉一次没有新东西）
let since0 = SyncClient.pulledRev(liveDB)
let fetched = try await SyncClient.fetchPulled(since: since0, pull: decodePull)
check(fetched.rows.contains { $0.table == "note" && $0.rowId == "N-LIVE" }, "拉到了 D 新加的那条笔记")
_ = try SyncClient.applyPulled(liveDB, folder: b, rows: fetched.rows)
try SyncClient.setPulledRev(liveDB, fetched.head)
check(try liveDB.query("SELECT id FROM note WHERE id='N-LIVE'").count == 1, "开着的库里有了它（没关窗口、没重开）")
check(SyncClient.pulledRev(liveDB) == fetched.head, "拉到的修订号记下了")
check(try SyncClient.localChanges(liveDB, folder: b).isEmpty, "写进来的行基线对上了：不会被当成本机改动推回去")
let again = try await SyncClient.fetchPulled(since: SyncClient.pulledRev(liveDB), pull: decodePull)
check(again.rows.isEmpty && again.head == fetched.head, "再拉一次没有新东西")

// 开着时的笔记文件：编辑器里开着的那篇绕开，其余的照拉
try writeNote(d, "Notes/live.md", "D 写的")
try writeNote(d, "Notes/开着的.md", "D 的新版本")
try await ServerSyncIO.closedRound(folder: d, client: clientD, wid: wid)
try writeNote(b, "Notes/开着的.md", "B 编辑区里还没存的旧字")      // 模拟：B 的编辑器开着这篇
let liveRep = try await ServerNoteSync.sync(folder: b, client: client, wid: wid, sources: [], mode: .full, skip: ["Notes/开着的.md"])
check(readNote(b, "Notes/live.md") == "D 写的", "开着时拉：没开着的笔记拉下来了（\(liveRep.summary)）")
check(readNote(b, "Notes/开着的.md") == "B 编辑区里还没存的旧字", "编辑器里开着的那篇这轮没碰")
check(liveRep.conflicts.isEmpty, "也没有为它造冲突副本")
liveB.close()
try await ServerSyncIO.closedRound(folder: b, client: client, wid: wid)        // 关掉后的完整一轮才处理它
check(((try? fm.contentsOfDirectory(atPath: b.appendingPathComponent("Notes").path)) ?? []).contains { $0.hasPrefix("开着的 (冲突 ") },
      "关掉之后那一轮：两边都改过 → 冲突副本，字一个没丢")

// ============================================================
print("⑧ 启动页「下载到本机」：建缓存（带进度）→ 按大小挑 PDF → 只写文件")
final class Fractions: @unchecked Sendable { let lock = NSLock(); var values: [Double?] = [] }
let fr = Fractions()
let cDir = root.appendingPathComponent("C")
let c = try await ServerSyncIO.createCache(in: cDir, name: "C", serverURL: base.absoluteString, client: client, wid: wid,
                                           progress: { _ in }, fraction: { f in fr.lock.withLock { fr.values.append(f) } })
let fractions = fr.lock.withLock { fr.values }.compactMap { $0 }
check(fractions.contains(1), "资料库下载有字节进度、最后到 100%（\(fractions.count) 次）")
let small = try await ServerSyncIO.pendingPDFs(folder: c, client: client, wid: wid, maxBytes: 1_048_576)
check(small.map(\.documentId) == ["D1"] && small.first?.size == Int64(pdfA.count),
      "上限 1MB：只挑小书 D1，20MB 的大书留着用到再下")
check(small.first.map { !$0.rel.isEmpty && ServerSyncIO.isSafeRelative($0.rel) } == true, "落点是库里记的工作区内路径")
let libBefore = try Data(contentsOf: c.appendingPathComponent("UniReader/library.sqlite"))
final class Ticks: @unchecked Sendable { let lock = NSLock(); var values: [(Int64, Int64)] = [] }
let ticks = Ticks()
try await ServerSyncIO.downloadPDFs(small, folder: c, client: client, wid: wid) { _, _, got, total in
    ticks.lock.withLock { ticks.values.append((got, total)) }
}
check((try? Data(contentsOf: c.appendingPathComponent(small[0].rel))) == pdfA, "小书下到了它的路径，逐字节一致")
let seenTicks = ticks.lock.withLock { ticks.values }
check(seenTicks.last.map { $0.0 == $0.1 } == true && seenTicks.map(\.0) == seenTicks.map(\.0).sorted(),
      "PDF 进度单调、最后 = 总字节数")
check(try Data(contentsOf: c.appendingPathComponent("UniReader/library.sqlite")) == libBefore, "只写文件、库一个字节没动")
check(try await ServerSyncIO.pendingPDFs(folder: c, client: client, wid: wid, maxBytes: 1_048_576).isEmpty,
      "再看一遍：小书已在本机，不再要")
check(try await ServerSyncIO.pendingPDFs(folder: c, client: client, wid: wid, maxBytes: 100 * 1_048_576).map(\.documentId) == ["D2"],
      "上限放到 100MB：只剩大书 D2")
check(!ServerSyncIO.isSafeRelative("../x.pdf") && !ServerSyncIO.isSafeRelative("/etc/x") && !ServerSyncIO.isSafeRelative("PDFs/../../x"),
      "服务器给的路径不许跳出工作区")

// ============================================================
print("⑪ 块向量：只传服务器缺的、增量拉、epoch、清理孤儿（SEMANTIC-SYNC-PLAN.md）")
do {
    let model = "local|Qwen3-Embedding-0.6B@97b0c614"
    /// 按安卓的拉法拉一页（`GET v1/workspaces/<id>/vectors`）。Mac 自己算向量、不拉，所以 App 的 `ServerClient` 里没有这一条
    /// （清理方案第 60 项：只给测试用的函数不放在产品代码里），这里直接发请求验服务器那头。
    func vectorPage(_ ws: String, model: String, since: UInt64, epoch: String?) async throws -> SyncWire.VecPage {
        var c = URLComponents(url: base.appendingPathComponent("v1/workspaces/\(ws)/vectors"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "model", value: model), URLQueryItem(name: "since", value: String(since))]
            + (epoch.map { [URLQueryItem(name: "epoch", value: $0)] } ?? [])
        var req = URLRequest(url: c.url!)
        req.setValue("Bearer \(paired.token)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 120
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:]   // 连本机临时服务器，不走代理（同 ServerClient）
        let (data, resp) = try await URLSession(configuration: cfg).data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard code == 200 else { throw NSError(domain: "vectors", code: code) }
        return try SyncWire.decodeVecPage(data)
    }
    func vh(_ n: Int) -> Data { var d = Data(count: 32); d[0] = UInt8(n & 0xff); d[1] = UInt8(n >> 8); d[31] = 0xab; return d }
    func entries(_ r: Range<Int>) -> [SyncWire.VecEntry] { r.map { .init(hash: vh($0), v: Data(repeating: UInt8(truncatingIfNeeded: $0), count: 1024)) } }
    // 2500 条：跨过 2000 一批的上传上限
    var r = try await ServerVectorSync.upload(client, workspace: wid, export: .init(model: model, dim: 1024, entries: entries(0..<2500), complete: true))
    check(r.uploaded == 2500 && r.serverTotal == 2500 && !r.pruned, "首次全传：\(r)")
    r = try await ServerVectorSync.upload(client, workspace: wid, export: .init(model: model, dim: 1024, entries: entries(0..<2600), complete: false))
    check(r.uploaded == 100 && r.serverTotal == 2600, "再传只传缺的 100 条：\(r)")
    var page = try await vectorPage(wid, model: model, since: 0, epoch: nil)
    var got = page.entries.count, since = page.next
    let epoch = page.epoch
    while page.more { page = try await vectorPage(wid, model: model, since: since, epoch: epoch); got += page.entries.count; since = page.next }
    check(got == 2600 && page.dim == 1024, "分页拉全：\(got) 条")
    page = try await vectorPage(wid, model: model, since: since, epoch: epoch)
    check(page.entries.isEmpty, "没有新的：空页")
    // 本机正文改了一大半：只剩 1000 条在用、而且算齐了 → 服务器 2600 > 1000×1.3 → 清理
    r = try await ServerVectorSync.upload(client, workspace: wid, export: .init(model: model, dim: 1024, entries: entries(0..<1000), complete: true))
    check(r.uploaded == 0 && r.pruned, "算齐后清理孤儿：\(r)")
    page = try await vectorPage(wid, model: model, since: since, epoch: epoch)
    check(page.epoch != epoch, "清理换了 epoch")
    got = page.entries.count
    while page.more { page = try await vectorPage(wid, model: model, since: page.next, epoch: page.epoch); got += page.entries.count }
    check(got == 1000, "拿旧 epoch 来拉：从头给，只剩 1000 条（\(got)）")
}

// ============================================================
print("⑫ 下载为本地工作区（ServerExport）+ 启动页下载按本设备偏好挑 PDF（SERVER-MODE-PLAN.md §13.15）")
do {
    let eDir = root.appendingPathComponent("E")
    let e = try await ServerSyncIO.createCache(in: eDir, name: "导出源", serverURL: base.absoluteString,
                                               client: client, wid: wid) { _ in }
    // 启动页「下载到本机」的挑选：V1（几十字节）在大小上限 1 字节之外；保持离线的照样要，移除过本机文件的不要
    let tiny = try await ServerSyncIO.pendingPDFs(folder: e, client: client, wid: wid, maxBytes: 1)
    check(!tiny.contains { $0.documentId == "D1" }, "挑 PDF：超过上限的默认不下")
    let kept = try await ServerSyncIO.pendingPDFs(folder: e, client: client, wid: wid, maxBytes: 1, always: ["D1"])
    check(kept.contains { $0.documentId == "D1" }, "挑 PDF：保持离线的不管多大都下")
    let never = try await ServerSyncIO.pendingPDFs(folder: e, client: client, wid: wid, maxBytes: 1 << 40, never: ["D1"])
    check(!never.contains { $0.documentId == "D1" }, "挑 PDF：移除过本机文件的不自动下")

    // 本机：V1 有文件；V2（20MB）只在服务器上；D3 一个版本都没有；D1 另有一个哪儿都没有的旧版本 V4
    var store = try LibraryStore(workspaceFolder: e)
    let v1Rel = try store.withMirrorDB { try $0.query("SELECT path FROM location WHERE variant_id='V1' AND in_workspace=1") }
        .first?["path"] as? String ?? "PDFs/v1.pdf"
    try await client.downloadPDF(wid, hash: hashA, to: e.appendingPathComponent(v1Rel))
    let fake = { String(repeating: "f", count: 63) + $0 }
    try store.withMirrorDB { db in
        try db.run("INSERT INTO document(id,title,page_count,added_at,last_opened_at) VALUES('D3','缺书',1,?,?)", [.text(t(9)), .text(t(9))])
        try db.run("INSERT INTO variant(id,document_id,content_hash,page_count,added_at) VALUES('V3','D3',?,1,?)", [.text(fake("3")), .text(t(9))])
        try db.run("INSERT INTO variant(id,document_id,content_hash,page_count,added_at) VALUES('V4','D1',?,1,?)", [.text(fake("4")), .text(t(9))])
    }
    try fm.createDirectory(at: e.appendingPathComponent("UniReader/Backups"), withIntermediateDirectories: true)
    try Data("x".utf8).write(to: e.appendingPathComponent("UniReader/Backups/library-20261201-000000.sqlite"))
    try fm.createDirectory(at: e.appendingPathComponent("UniReader/Trash/t1"), withIntermediateDirectories: true)
    try Data("{}".utf8).write(to: e.appendingPathComponent("UniReader/Trash/t1/manifest.json"))
    let eRows = try store.withMirrorDB { try SyncRows.specState($0) }

    let outDir = root.appendingPathComponent("导出")
    let dest = outDir.appendingPathComponent("导出测试.unrd")
    final class Steps: @unchecked Sendable { let lock = NSLock(); var list: [ServerExport.Step] = [] }
    let steps = Steps()
    let p = try await ServerExport.prepare(store: store, folder: e, name: "导出测试", near: dest, client: client, wid: wid) { st, _ in
        steps.lock.withLock { if steps.list.last != st { steps.list.append(st) } }
    }
    check(!fm.fileExists(atPath: dest.path) && fm.fileExists(atPath: p.staging.path), "准备完先放在临时目录，目标位置还没有东西")
    check(steps.lock.withLock { steps.list.first == .library && steps.list.contains(.pdfs(2, 2)) }, "进度依次报出各步（\(steps.lock.withLock { steps.list.count }) 步）")
    check(p.copiedPDFs == 1 && p.downloadedPDFs == 1, "PDF：本机拷 1 份、服务器下 1 份（\(p.copiedPDFs) / \(p.downloadedPDFs)）")
    check(p.missingBooks == ["缺书"] && p.missingVersions == ["书"] && !p.serverUnreachable,
          "如实报出缺的：没有 PDF 的书 \(p.missingBooks)，缺旧版本的书 \(p.missingVersions)")
    try ServerExport.commit(p, to: dest)
    check(fm.fileExists(atPath: dest.path) && !fm.fileExists(atPath: p.tempRoot.path), "挪到目标位置，临时目录删掉了")
    let id = LibraryStore.peekIdentity(folder: dest)
    check(id?.id != nil && id?.id != wid && id?.id == p.workspaceId, "换了新的 workspace_id")
    check(id?.name == "导出测试", "名字是保存时起的名字")
    check(ServerSyncIO.serverLink(of: dest) == nil, "不再记服务器（是本地工作区）")
    do {
        let d = try LibraryStore(workspaceFolder: dest); defer { d.close() }
        try d.withMirrorDB { db in
            check(try db.query("SELECT key FROM meta WHERE key LIKE 'srv%'").isEmpty, "srv_* 那几行 meta 都去掉了")
            check(try !SyncRows.hasTable(db, "sync_base"), "基线表 sync_base 去掉了")
            var rows = try SyncRows.specState(db), want = eRows
            rows["meta"] = nil; want["meta"] = nil
            check(rows == want, "资料一行不少（同步的各表与源缓存一致）")
            let v2 = try db.query("SELECT path FROM location WHERE variant_id='V2' AND in_workspace=1").first?["path"] as? String
            check(v2.map { (try? Data(contentsOf: dest.appendingPathComponent($0))) == big } ?? false, "服务器上下的 20MB 那本在新工作区里、补了 location，逐字节一致")
        }
    }
    check((try? Data(contentsOf: dest.appendingPathComponent(v1Rel))) == pdfA, "本机那本拷过去了（原路径）")
    check(ImageAssets.exists(in: dest, sha256: imgSha, ext: "png"), "图片带上了")
    check(fm.fileExists(atPath: dest.appendingPathComponent("Notes/子目录/a.md").path), "Notes/ 带上了")
    check(fm.fileExists(atPath: dest.appendingPathComponent("UniReader/Trash/t1/manifest.json").path), "回收站带上了")
    check(!fm.fileExists(atPath: dest.appendingPathComponent("UniReader/Backups").path)
          && !fm.fileExists(atPath: dest.appendingPathComponent("UniReader/note-sync.json").path),
          "缓存自己的备份与笔记同步基线没带")
    check(ServerSyncIO.serverLink(of: e)?.url == base.absoluteString && LibraryStore.peekIdentity(folder: e)?.id == wid,
          "原来的缓存不动（还是这台服务器上的那个工作区）")
    check(ServerSyncIO.findCache(workspaceId: wid, root: root).map { $0.standardizedFileURL != dest.standardizedFileURL } ?? false,
          "「从服务器打开」不会把导出的那份当成缓存")

    // 目标已经是工作区：拒绝，不留临时目录
    let again = try await ServerExport.prepare(store: store, folder: e, name: "x", near: dest, client: client, wid: wid) { _, _ in }
    do {
        try ServerExport.commit(again, to: dest)
        check(false, "目标已经是工作区应该被拒")
    } catch let f as ServerExport.Failure {
        check(f == .destinationIsWorkspace && !fm.fileExists(atPath: again.tempRoot.path), "目标已经是工作区 → 拒绝，临时目录删掉")
    }
    // 连不上服务器：本机没有的都算没拿到，如实报出
    let dead = ServerClient(baseURL: URL(string: "http://127.0.0.1:1")!, token: "x")
    let off = try await ServerExport.prepare(store: store, folder: e, name: "离线", near: outDir.appendingPathComponent("离线.unrd"),
                                             client: dead, wid: wid) { _, _ in }
    check(off.serverUnreachable && off.missingBooks.contains("大书") && off.copiedPDFs == 1, "连不上服务器：报出来，没下的书算缺（\(off.missingBooks)）")
    ServerExport.discard(off)
    check(!fm.fileExists(atPath: off.tempRoot.path), "放弃 = 临时目录删掉")
    // 取消：抛 CancellationError，目标位置什么都没有
    let cancelDest = outDir.appendingPathComponent("取消.unrd")
    let storeRef = store
    let task = Task { try await ServerExport.prepare(store: storeRef, folder: e, name: "取消", near: cancelDest, client: client, wid: wid) { _, _ in } }
    task.cancel()
    do {
        let r = try await task.value
        ServerExport.discard(r)
        check(false, "取消了应该抛错")
    } catch is CancellationError {
        check(!fm.fileExists(atPath: cancelDest.path), "取消 → CancellationError，不留半成品")
    }
    store.close()
    store = try LibraryStore(workspaceFolder: dest)   // 导出的那份能正常打开
    check(store.workspaceName == "导出测试", "导出的那份能用 LibraryStore 打开")
    store.close()
}

// ============================================================
print("⑨ 从服务器删除")
try await client.deleteWorkspace(wid)
check(try await !client.workspaces().contains { $0.id == wid }, "列表里没有它了")
do {
    try await client.deleteWorkspace(wid)
    check(false, "删过的再删应该 404")
} catch let e as ServerClient.Failure {
    check(e.status == 404 && !e.isUnsupportedRoute, "再删一次：404 且带说明（不当成「服务器太旧」）")
}
do {
    try await ServerSyncIO.closedRound(folder: b, client: client, wid: wid)
    check(false, "删掉之后别的设备同步应该失败")
} catch let e as ServerClient.Failure {
    check(e.status == 404, "别的设备同步：404「\(e.errorDescription ?? "")」")
}
// 服务器没有的路由：不带说明的 404 / 405（App 据此提示「服务器程序太旧」）
var bogus = URLRequest(url: base.appendingPathComponent("v1/workspaces/\(wid)/no-such-route"))
bogus.httpMethod = "PATCH"
bogus.setValue("Bearer \(paired.token)", forHTTPHeaderField: "Authorization")
let (bogusBody, bogusResp) = try await URLSession(configuration: direct).data(for: bogus)
let bogusMsg = ((try? JSONSerialization.jsonObject(with: bogusBody)) as? [String: Any])
    .flatMap { $0["error"] as? [String: Any] }?["message"] as? String ?? ""
let bogusFailure = ServerClient.Failure.http((bogusResp as? HTTPURLResponse)?.statusCode ?? 0, bogusMsg)
check(bogusFailure.isUnsupportedRoute, "不存在的接口 → \((bogusResp as? HTTPURLResponse)?.statusCode ?? 0)、没有说明 → 认作「服务器太旧」")

try? fm.removeItem(at: root)
print("\n结果：\(pass) 过，\(fail) 不过")
exit(fail == 0 ? 0 : 1)
