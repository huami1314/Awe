// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CoreFoundation

/// Only this fixed HTTPS endpoint is used, and only after an explicit opt-in.
enum TikHubStatistics {
    struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    static func validID(_ id: String) -> Bool {
        (1...20).contains(id.utf8.count) && id.utf8.allSatisfy { (48...57).contains($0) }
    }

    static func request(id: String, enabled: Bool, credential: String?) throws -> URLRequest {
        guard enabled else { throw Failure("第三方查询未开启。") }
        guard validID(id) else { throw Failure("作品 ID 无效。") }
        guard let credential, !credential.isEmpty,
              !credential.contains(where: { $0.isWhitespace || $0.isNewline }) else {
            throw Failure("请先在设置中配置有效的 TikHub Key。")
        }
        let url = URL(string: "https://api.tikhub.io/api/v1/douyin/app/v3/fetch_video_statistics?aweme_ids=" + id)!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue("Bearer " + credential, forHTTPHeaderField: "Authorization")
        return request
    }

    private typealias Object = [String: Any]

    private static func exactInteger(_ raw: Any) -> String? {
        if let s = raw as? String { return s }
        guard let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              ["q", "Q", "i", "I", "s", "S", "l", "L", "c", "C"].contains(String(cString: n.objCType))
        else { return nil }
        return n.stringValue
    }

    private static func matches(_ object: Object, id: String, required: Bool = false) -> Bool {
        let keys = ["aweme_id", "item_id", "id"].compactMap { object[$0] }
        return keys.isEmpty ? !required : keys.allSatisfy { exactInteger($0) == id }
    }

    /// Fail closed: statistics must belong to exactly one explicitly identified work.
    static func plays(_ bytes: Data, id: String) throws -> Int {
        guard validID(id), let root = try? JSONSerialization.jsonObject(with: bytes) as? Object else {
            throw Failure("接口未返回有效的 JSON 对象。")
        }
        if let code = root["code"] ?? root["status_code"], !["0", "200"].contains(exactInteger(code) ?? "") {
            throw Failure("TikHub 接口返回失败。")
        }
        let data = root["data"] ?? root
        let dict = data as? Object
        if let status = dict?["status_code"], exactInteger(status) != "0" {
            throw Failure("TikHub 未成功返回作品数据。")
        }
        if root["data"] != nil {
            let envelope = root.filter { $0.key == "aweme_id" || $0.key == "item_id" }
            guard matches(envelope, id: id) else { throw Failure("响应外层作品 ID 不匹配。") }
        }
        let candidates = ["statistics_list", "aweme_statistics", "statistics", "item_list"].filter { dict?[$0] is [Any] }
        guard candidates.count <= 1 else { throw Failure("接口返回多个统计列表。") }
        let objects: [Object]
        if let key = candidates.first {
            guard let dict, let rows = dict[key] as? [Object], matches(dict, id: id) else {
                throw Failure("统计列表无效或作品 ID 不匹配。")
            }
            objects = rows
        } else if let rows = data as? [Object] {
            objects = rows
        } else {
            objects = dict.map { [$0] } ?? []
        }
        var selected: Object?
        for object in objects {
            let detail = object["aweme_detail"] as? Object ?? object
            let item = detail[id] as? Object ?? detail
            guard matches(object, id: id), matches(detail, id: id), matches(item, id: id, required: true) else { continue }
            guard selected == nil else { throw Failure("接口返回重复的作品 ID。") }
            selected = item
        }
        guard let item = selected else { throw Failure("接口未返回当前作品的数据。") }
        let nested = ["statistics", "stats"].filter { item[$0] != nil && !(item[$0] is NSNull) }
        guard nested.count <= 1 else { throw Failure("接口返回多个统计对象。") }
        let fields: Object
        if let key = nested.first {
            guard let stats = item[key] as? Object, matches(stats, id: id) else {
                throw Failure("嵌套统计作品 ID 不匹配。")
            }
            fields = stats
        } else { fields = item }
        guard let raw = fields["play_count"], let exact = exactInteger(raw), validID(exact),
              let n = Int(exact) else { throw Failure("TikHub 未提供有效播放量。") }
        if !nested.isEmpty, let outer = item["play_count"] {
            guard exactInteger(outer).flatMap(Int.init) == n else { throw Failure("外层与嵌套播放量不一致。") }
        }
        return n
    }

    static func fetch(_ request: URLRequest, id: String) async throws -> Int {
        guard validID(id), request.url?.absoluteString == "https://api.tikhub.io/api/v1/douyin/app/v3/fetch_video_statistics?aweme_ids=" + id,
              request.value(forHTTPHeaderField: "Authorization") != nil else { throw Failure("TikHub 请求地址或凭据无效。") }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 25
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == request.url, (200..<300).contains(http.statusCode) else {
            throw Failure("TikHub 请求失败，请检查服务状态与 Key。")
        }
        return try plays(data, id: id)
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            // Never forward the token or work ID to another address.
            nil
        }
    }
}

/// Small in-memory cache. An explicit refresh supersedes the previous flight;
/// only its current token can publish a result. No credential or response is persisted.
@MainActor
enum TikHubWorkCache {
    struct Key: Hashable { let generation: Int; let id: String; let credentialRevision: String }
    private static var entries: [Key: (Date, Int)] = [:]
    private static var latest: [Key: UUID] = [:]

    static func value(_ key: Key) -> Int? {
        entries = entries.filter { $0.value.0 > Date() }
        return entries[key]?.1
    }
    static func begin(_ key: Key) -> UUID {
        entries[key] = nil
        let token = UUID()
        latest[key] = token
        return token
    }
    static func finish(_ key: Key, token: UUID, value: Int?) -> Bool {
        guard latest[key] == token else { return false }
        latest[key] = nil
        if let value {
            if entries.count >= 48, let oldest = entries.min(by: { $0.value.0 < $1.value.0 })?.key {
                entries[oldest] = nil
            }
            entries[key] = (Date().addingTimeInterval(60), value)
        }
        return true
    }
    static func clear() {
        entries.removeAll()
        latest.removeAll()
    }
}