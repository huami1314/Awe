// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// DYYY 的分享链接 GET 请求与视频列表格式；兼容作品详情和扁平统计字段。
enum WorkAPI {
    struct TikQuery {
        private var last: Int?
        mutating func begin(_ retry: Int) -> Bool {
            guard last != retry else { return false }
            last = retry
            return true
        }
    }

    struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
    struct Video: Identifiable {
        let level: String
        let url: URL
        var id: URL { url }
    }
    typealias Object = [String: Any]

    static func endpoint(_ template: String, id: String, link: URL) throws -> URL {
        var value = template.trimmingCharacters(in: .whitespacesAndNewlines)
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let encoded = link.absoluteString.addingPercentEncoding(withAllowedCharacters: safe) ?? ""
        if value.contains("{url}") || value.contains("{id}") {
            value = value.replacingOccurrences(of: "{url}", with: encoded)
                .replacingOccurrences(of: "{id}", with: id.addingPercentEncoding(withAllowedCharacters: safe) ?? "")
        } else if value.hasSuffix("=") {
            value += encoded
        } else {
            throw Failure("请在接口地址中填写 {url} 或 {id}，也可以用 url= 结尾。")
        }
        guard let url = https(value), url.fragment == nil else { throw Failure("请填写有效的 HTTPS 接口地址") }
        return url
    }

    static func https(_ value: String) -> URL? {
        guard let url = URL(string: value), url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false, url.user == nil, url.password == nil else { return nil }
        return url
    }

    static func payload(_ bytes: Data, id: String) throws -> Object {
        guard let root = try? JSONSerialization.jsonObject(with: bytes) as? Object else {
            throw Failure("接口未返回有效的 JSON 对象")
        }
        if let code = root["code"] ?? root["status_code"], !["0","200"].contains(String(describing: code)) {
            throw Failure("接口返回失败，请检查地址和参数")
        }
        let data = root["data"] ?? root
        let dict = data as? Object
        let nested = dict?["statistics_list"] ?? dict?["aweme_statistics"] ?? dict?["statistics"] ?? dict?["item_list"]
        let rows = (nested as? [Object]) ?? (data as? [Object])
        let objects = rows ?? dict.map { [$0] } ?? []
        for obj in objects {
            let detail = obj["aweme_detail"] as? Object ?? obj
            let item = detail[id] as? Object ?? detail
            if let key = item["aweme_id"] ?? item["item_id"] ?? (objects.count > 1 ? item["id"] : nil) {
                guard String(describing: key) == id else { continue }
            } else if objects.count > 1 { continue }
            return item
        }
        throw Failure("接口未返回当前作品的数据")
    }

    static func counts(_ obj: Object) throws -> [String: Int] {
        let stats = obj["statistics"] as? Object ?? obj["stats"] as? Object ?? obj
        var result: [String: Int] = [:]
        for key in ["play", "digg", "comment", "collect", "share", "recommend", "download"] {
            let aliases = [key + "_count", key + "Count", key] + (key == "play" ? ["views"] : [])
            for name in aliases {
                guard let raw = stats[name], let number = Int(String(describing: raw)), number >= 0 else { continue }
                result[key] = number
                break
            }
        }
        guard !result.isEmpty else { throw Failure("未识别播放量等统计字段") }
        return result
    }

    static func videos(_ obj: Object) throws -> [Video] {
        var result: [Video] = []
        func append(_ raw: Any?, level: String) {
            guard let text = raw as? String, let url = https(text), !result.contains(where: { $0.url == url }) else { return }
            result.append(Video(level: level, url: url))
        }
        for entry in (obj["video_list"] as? [Any] ?? []) + (obj["videos"] as? [Any] ?? []) {
            let row = entry as? Object
            let label = row?["level"] as? String ?? ""
            append(row?["url"] ?? entry, level: label.isEmpty ? "视频 \(result.count + 1)" : label)
        }
        if result.isEmpty {
            for key in ["url", "video", "video_url"] {
                append(obj[key], level: "保存视频")
                if !result.isEmpty { break }
            }
        }
        guard !result.isEmpty else { throw Failure("未找到可用的 HTTPS 视频直链") }
        return result
    }
}
