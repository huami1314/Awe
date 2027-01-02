// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CoreFoundation

/// Optional DYYY-compatible parser. No Awe/Douyin login state is used by these requests.
enum DownloadResolver {
    static let enabledKey = "downloadResolver.enabled"
    static let endpointKey = "downloadResolver.endpoint"

    struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    struct Configuration: Equatable, Sendable {
        let enabled: Bool
        let template: String

        static var current: Self {
            Self(enabled: UserDefaults.standard.bool(forKey: enabledKey),
                 template: UserDefaults.standard.string(forKey: endpointKey) ?? "")
        }

        var recipient: String? {
            (try? DownloadResolver.endpoint(template, id: "123")).map(DownloadResolver.recipient)
        }

        func request(id: String) throws -> URLRequest {
            guard enabled else { throw Failure("第三方解析未启用") }
            let url = try DownloadResolver.endpoint(template, id: id)
            return DownloadResolver.request(url)
        }
    }

    struct Video: Identifiable, Sendable {
        let level: String
        let url: URL
        var id: URL { url }
    }

    static func validID(_ id: String) -> Bool {
        (1...20).contains(id.utf8.count) && id.utf8.allSatisfy { (48...57).contains($0) }
    }

    static func https(_ text: String) -> URL? {
        guard !text.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) }),
              let url = URL(string: text), url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false, url.user == nil, url.password == nil, url.fragment == nil
        else { return nil }
        return url
    }

    static func recipient(_ url: URL) -> String {
        (url.host ?? "") + (url.port.map { ":\($0)" } ?? "")
    }

    static func endpoint(_ template: String, id: String) throws -> URL {
        guard validID(id) else { throw Failure("作品 ID 无效") }
        let input = template.trimmingCharacters(in: .whitespacesAndNewlines)
        // Keep the recipient literal, never let a placeholder decide the host or port.
        guard input.lowercased().hasPrefix("https://"),
              !input.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) }) else {
            throw Failure("请输入 HTTPS 接口")
        }
        let authority = input.dropFirst(8).prefix { !"/?#".contains($0) }
        guard !authority.isEmpty, !authority.contains("{"), !authority.contains("}"), !authority.contains("@") else {
            throw Failure("接口域名必须固定，不可包含凭据")
        }
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let link = "https://www.douyin.com/video/" + id
        guard let encoded = link.addingPercentEncoding(withAllowedCharacters: safe) else {
            throw Failure("作品链接无效")
        }
        var value = input
        if value.contains("{id}") || value.contains("{url}") {
            value = value.replacingOccurrences(of: "{id}", with: id)
                         .replacingOccurrences(of: "{url}", with: encoded)
        } else if value.hasSuffix("="), value.contains("?") {
            value += encoded
        } else {
            throw Failure("接口地址须包含 {id}、{url} 或以查询参数 = 结尾")
        }
        guard !value.contains("{"), !value.contains("}"), let url = https(value) else {
            throw Failure("接口地址无效")
        }
        return url
    }

    /// Validate only a single unambiguous work; do not inherit an envelope ID into work arrays/details.
    static func parse(_ bytes: Data, id: String) throws -> [Video] {
        typealias Object = [String: Any]
        guard validID(id), let root = try? JSONSerialization.jsonObject(with: bytes) as? Object else {
            throw Failure("接口未返回有效的作品对象")
        }

        func identity(_ obj: Object, required: Bool, keys: [String] = ["aweme_id", "item_id", "id"]) -> Bool {
            let values = keys.compactMap { obj[$0] }
            if values.isEmpty { return !required }
            return values.allSatisfy {
                if let s = $0 as? String { return s == id }
                guard let n = $0 as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                      ["q", "Q", "i", "I", "s", "S", "l", "L", "c", "C"].contains(String(cString: n.objCType))
                else { return false }
                return n.stringValue == id
            }
        }
        func checkStatus(_ obj: Object) throws {
            for key in ["code", "status_code"] {
                guard let code = obj[key] else { continue }
                if let number = code as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
                    throw Failure("接口返回失败")
                }
                guard ["0", "200"].contains(String(describing: code)) else {
                    throw Failure("接口返回失败")
                }
            }
        }
        try checkStatus(root)
        guard identity(root, required: false) else { throw Failure("响应作品 ID 不匹配") }
        let direct: Object
        if let data = root["data"] {
            guard let obj = data as? Object, root["aweme_detail"] == nil, root[id] == nil,
                  root["video_list"] == nil, root["videos"] == nil else {
                throw Failure("接口须返回单个作品对象")
            }
            direct = obj
        } else { direct = root }
        try checkStatus(direct)
        guard identity(direct, required: false),
              !["item_list", "aweme_list", "statistics_list"].contains(where: { direct[$0] != nil })
        else { throw Failure("接口返回的作品不唯一或 ID 不匹配") }
        let item: Object
        if let nested = direct["aweme_detail"] ?? direct[id] {
            guard !(direct["aweme_detail"] != nil && direct[id] != nil),
                  direct["video_list"] == nil, direct["videos"] == nil,
                  let obj = nested as? Object, identity(obj, required: true) else {
                throw Failure("嵌套作品 ID 不匹配")
            }
            item = obj
        } else {
            guard identity(direct, required: true) || (root["data"] != nil && identity(root, required: true)) else {
                throw Failure("接口未返回可确认的作品 ID")
            }
            item = direct
        }
        try checkStatus(item)

        var videos: [Video] = []
        func append(_ raw: Any?, level: String) {
            guard let text = raw as? String, let url = https(text),
                  !videos.contains(where: { $0.url == url }) else { return }
            let label = level.components(separatedBy: CharacterSet.controlCharacters).joined()
                .trimmingCharacters(in: .whitespacesAndNewlines)
            videos.append(Video(level: label.isEmpty ? "视频 \(videos.count + 1)" : String(label.prefix(80)), url: url))
        }
        for entry in (item["video_list"] as? [Any] ?? []) + (item["videos"] as? [Any] ?? []) {
            if let row = entry as? Object {
                guard identity(row, required: false, keys: ["aweme_id", "item_id"]) else {
                    throw Failure("视频列表中含有不匹配的作品 ID")
                }
                append(row["url"], level: row["level"] as? String ?? "")
            } else { append(entry, level: "") }
        }
        if videos.isEmpty {
            for key in ["video_url", "video", "url"] {
                append(item[key], level: "视频")
                if !videos.isEmpty { break }
            }
        }
        guard !videos.isEmpty else { throw Failure("接口未返回可用的 HTTPS 视频地址") }
        return videos
    }

    static func request(_ url: URL) -> URLRequest {
        URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
    }

    /// HTTPS recipients are disclosed before sending; never follow redirects or share credentials.
    private final class PrivateRequestDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            completionHandler(challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
                              ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
        }
    }

    static func sessionConfiguration() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.httpCookieStorage = nil
        c.urlCredentialStorage = nil
        c.urlCache = nil
        c.timeoutIntervalForResource = 300
        return c
    }

    private static func session() -> URLSession {
        URLSession(configuration: sessionConfiguration(), delegate: PrivateRequestDelegate(), delegateQueue: nil)
    }

    private static func validate(_ response: URLResponse, requested: URL) throws {
        guard let r = response as? HTTPURLResponse, r.url == requested,
              (200..<300).contains(r.statusCode) else {
            throw Failure("接口或下载请求失败（不跟随重定向）")
        }
    }

    static func resolve(id: String, configuration: Configuration) async throws -> [Video] {
        let request = try configuration.request(id: id)
        let s = session()
        defer { s.invalidateAndCancel() }
        let (stream, response) = try await s.bytes(for: request)
        try validate(response, requested: request.url!)
        var bytes = Data()
        for try await byte in stream {
            guard bytes.count < 1_048_576 else { throw Failure("接口响应过大") }
            bytes.append(byte)
        }
        return try parse(bytes, id: id)
    }

    static func fetchVideo(_ video: Video, configuration: Configuration) async throws -> URL {
        guard configuration.enabled, configuration.recipient != nil,
              https(video.url.absoluteString) == video.url else { throw Failure("第三方解析未启用或地址无效") }
        let s = session()
        defer { s.invalidateAndCancel() }
        let (tmp, response) = try await s.download(for: request(video.url))
        defer { try? FileManager.default.removeItem(at: tmp) }
        try validate(response, requested: video.url)
        let kind = response.mimeType?.lowercased() ?? ""
        guard kind.hasPrefix("video/") || kind == "application/octet-stream" || kind == "application/mp4" else {
            throw Failure("接口未返回视频文件")
        }
        let size = (try tmp.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0
        guard size > 0, size <= 512 * 1024 * 1024 else { throw Failure("视频文件为空或超过 512 MB") }
        let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        try FileManager.default.moveItem(at: tmp, to: target)
        return target
    }
}