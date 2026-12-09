import Foundation

/// 服务器 HTTP 接口的 JSON 结构：App 的 `ServerClient` 解、服务器的 `UniServerHTTP` 编，**两边用同一份**
/// （清理方案 63.5 / `data-sync-server.md` B.17：原来各写一份，字段名一改就静默对不上）。接口的路由表在服务器 `ServerApp.swift` 文件头。
/// 笔记文件清单另在 `SyncNotes.ListResponse`；行的推拉是二进制（`SyncWire`），不在这里。
public enum ServerAPI {
    /// `POST /v1/pair` 的回答。
    public struct Paired: Codable, Sendable {
        public let deviceId: String
        public let token: String
        public let schemaVersion: Int
        /// 老服务器不发（客户端按 nil 处理）。
        public let serverId: String?
        public let serverName: String?

        public init(deviceId: String, token: String, schemaVersion: Int, serverId: String?, serverName: String?) {
            self.deviceId = deviceId
            self.token = token
            self.schemaVersion = schemaVersion
            self.serverId = serverId
            self.serverName = serverName
        }
    }

    /// `GET /v1/info` 的回答。
    public struct Info: Codable, Sendable {
        public let serverVersion: String
        public let schemaVersion: Int
        public let deviceId: String
        public let deviceName: String
        /// 老服务器不发（客户端按 nil 处理）。
        public let serverId: String?
        public let serverName: String?

        public init(serverVersion: String, schemaVersion: Int, deviceId: String, deviceName: String,
                    serverId: String?, serverName: String?) {
            self.serverVersion = serverVersion
            self.schemaVersion = schemaVersion
            self.deviceId = deviceId
            self.deviceName = deviceName
            self.serverId = serverId
            self.serverName = serverName
        }
    }

    /// 一个服务器工作区（列表里的一项、改名 / 上传完成的回答）。
    public struct Workspace: Codable, Hashable, Sendable {
        public let id: String
        public let name: String
        /// 服务器现在的行修订号。
        public let head: UInt64

        public init(id: String, name: String, head: UInt64) {
            self.id = id
            self.name = name
            self.head = head
        }
    }

    /// `GET /v1/workspaces` 的回答。
    public struct WorkspaceList: Codable, Sendable {
        public let workspaces: [Workspace]
        public init(workspaces: [Workspace]) { self.workspaces = workspaces }
    }

    /// `POST /v1/uploads` 的回答：这次上传的 id。
    public struct Upload: Codable, Sendable {
        public let upload: String
        public init(upload: String) { self.upload = upload }
    }

    /// `GET /v1/workspaces/:ws/wait` 的回答（长轮询）。
    public struct Change: Codable, Equatable, Sendable {
        public let rows: UInt64
        public let notes: UInt64
        /// 修订号和传去的不一样（有改动，或服务器数据被还原过）；false = 等到超时什么也没发生。
        public let changed: Bool

        public init(rows: UInt64, notes: UInt64, changed: Bool) {
            self.rows = rows
            self.notes = notes
            self.changed = changed
        }
    }
}
