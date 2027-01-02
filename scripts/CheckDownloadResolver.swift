// SPDX-License-Identifier: GPL-3.0-only
import Foundation

@main
struct CheckDownloadResolver {
    static func main() throws {
        let id = "7725462220900977956", other = "7725462220900977957"
        let url = "https://cdn.example.com/a.mp4"
        let row = "{\"url\":\"\(url)\",\"level\":\"1080p\"}"
        let list = "\"video_list\":[\(row)]"
        func parse(_ json: String) throws -> [DownloadResolver.Video] {
            try DownloadResolver.parse(Data(json.utf8), id: id)
        }
        func accepted(_ json: String, count: Int = 1) throws {
            let result = try parse(json)
            precondition(result.count == count && result[0].url.absoluteString == url)
        }
        func rejected(_ json: String) {
            do { _ = try parse(json); fatalError("accepted unsafe or ambiguous response: " + json) }
            catch { }
        }

        // DYYY returns a root ID and a video list in the single data object.
        try accepted("{\"code\":200,\"id\":\"\(id)\",\"data\":{\(list)}}")
        try accepted("{\"code\":0,\"id\":\(id),\"data\":{\(list)}}")
        try accepted("{\"data\":{\"aweme_id\":\"\(id)\",\(list)}}")
        try accepted("{\"item_id\":\"\(id)\",\(list)}")
        try accepted("{\"data\":{\"aweme_detail\":{\"id\":\"\(id)\",\(list)}}}")
        try accepted("{\"id\":\"\(id)\",\"video_url\":\"\(url)\"}")
        try accepted("{\"id\":\"\(id)\",\"video_list\":[\(row),\(row),{\"url\":\"http://cdn.example.com/a.mp4\"}]}")

        rejected("{\"code\":500,\"id\":\"\(id)\",\"data\":{\(list)}}")
        rejected("{\"id\":\"\(other)\",\"data\":{\"id\":\"\(id)\",\(list)}}")
        rejected("{\"id\":\"\(id)\",\"data\":{\"item_id\":\"\(other)\",\(list)}}")
        rejected("{\"id\":\"\(id)\",\"aweme_id\":\"\(other)\",\(list)}")
        rejected("{\"id\":true,\(list)}")
        rejected("{\"id\":7.725462220900978e18,\(list)}")
        rejected("{\"id\":\"\(id)\",\"data\":[{\(list)}]}")
        rejected("{\"id\":\"\(id)\",\"data\":{\"aweme_detail\":{\(list)}}}")
        rejected("{\"data\":{\(list)}}")
        rejected("{\"id\":\"\(id)\",\"item_list\":[],\(list)}")
        rejected("{\"id\":\"\(id)\",\"video_list\":[{\"item_id\":\"\(other)\",\"url\":\"\(url)\"}]}")
        for unsafe in ["http://cdn.example.com/a.mp4", "file:///tmp/a.mp4", "https://user:pass@cdn.example.com/a.mp4"] {
            rejected("{\"id\":\"\(id)\",\"url\":\"\(unsafe)\"}")
        }

        let template = "https://resolver.example.com/?url={url}&id={id}"
        let c = DownloadResolver.Configuration(enabled: true, template: template)
        let request = try c.request(id: id)
        precondition(c.recipient == "resolver.example.com")
        let values = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
        precondition(values.first(where: { $0.name == "id" })?.value == id)
        precondition(values.first(where: { $0.name == "url" })?.value == "https://www.douyin.com/video/" + id)
        precondition(request.value(forHTTPHeaderField: "Cookie") == nil)
        precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
        let suffixed = try DownloadResolver.endpoint("https://resolver.example.com/?url=", id: id)
        precondition(URLComponents(url: suffixed, resolvingAgainstBaseURL: false)?.queryItems?.first?.value ==
                     "https://www.douyin.com/video/" + id)

        for template in ["http://resolver.example.com/?url={url}", "https://{id}.example.com/?a={url}",
                         "https://user:pass@resolver.example.com/?id={id}", "https://resolver.example.com/no-placeholder",
                         "https://resolver.example.com/?id={id}#fragment"] {
            do { _ = try DownloadResolver.endpoint(template, id: id); fatalError("accepted unsafe template: " + template) }
            catch { }
        }
        do {
            _ = try DownloadResolver.Configuration(enabled: false, template: template).request(id: id)
            fatalError("request permitted when disabled")
        } catch { }
        do {
            _ = try c.request(id: "1&cookie=secret")
            fatalError("invalid work ID")
        } catch { }
        let session = DownloadResolver.sessionConfiguration()
        precondition(!session.httpShouldSetCookies && session.httpCookieStorage == nil &&
                     session.urlCredentialStorage == nil && session.urlCache == nil)
        print("DownloadResolver checks passed (synthetic JSON only; no network)")
    }
}