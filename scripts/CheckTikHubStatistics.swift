// SPDX-License-Identifier: GPL-3.0-only
// swiftc Awe/Feed/TikHubStatistics.swift scripts/CheckTikHubStatistics.swift -o /tmp/check-tikhub && /tmp/check-tikhub
import Foundation

@main
struct CheckTikHubStatistics {
    @MainActor
    static func main() throws {
        let id = "7725462847387471147", wrong = "7725462847387471148"
        func test(_ json: String) throws -> Int { try TikHubStatistics.plays(Data(json.utf8), id: id) }
        func reject(_ json: String) { precondition((try? test(json)) == nil, "unexpected acceptance: " + json) }
        let valid = try test("""
            {"code":200,"data":{"statistics_list":[{"aweme_id":"\(id)","play_count":123}]}}
            """)
        precondition(valid == 123)
        let numberID = try test("""
            {"data":{"aweme_id":\(id),"statistics":{"play_count":"456"}}}
            """)
        precondition(numberID == 456)
        let zero = try test("""
            {"data":[{"aweme_id":"\(wrong)","play_count":100},{"item_id":"\(id)","play_count":0}]}
            """)
        precondition(zero == 0)
        reject(#"{"data":{"play_count":123}}"#)
        reject("""
            {"data":{"aweme_id":"\(wrong)","play_count":123}}
            """)
        reject("""
            {"data":{"aweme_id":"\(id)","item_id":"\(wrong)","play_count":123}}
            """)
        reject("""
            {"aweme_id":"\(wrong)","data":{"aweme_id":"\(id)","play_count":123}}
            """)
        reject("""
            {"data":{"aweme_id":"\(id)","statistics":{"aweme_id":"\(wrong)","play_count":123}}}
            """)
        reject("""
            {"data":[{"aweme_id":"\(id)","play_count":1},{"aweme_id":"\(id)","play_count":2}]}
            """)
        reject("""
            {"data":{"aweme_id":"\(id)","play_count":11,"statistics":{"play_count":12}}}
            """)
        reject("""
            {"data":{"aweme_id":"\(id)","play_count":true}}
            """)
        reject("""
            {"data":{"aweme_id":"\(id)","play_count":-3}}
            """)
        reject("""
            {"data":{"aweme_id":"\(id)","play_count":1.5}}
            """)
        precondition((try? TikHubStatistics.request(id: id, enabled: false, credential: "example")) == nil)
        precondition((try? TikHubStatistics.request(id: id, enabled: true, credential: nil)) == nil)
        precondition((try? TikHubStatistics.request(id: "123&other=456", enabled: true, credential: "example")) == nil)
        let request = try TikHubStatistics.request(id: id, enabled: true, credential: "example")
        precondition(request.url?.absoluteString == "https://api.tikhub.io/api/v1/douyin/app/v3/fetch_video_statistics?aweme_ids=" + id)
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer example")
        precondition(!request.httpShouldHandleCookies && request.value(forHTTPHeaderField: "Cookie") == nil)

        let a = TikHubWorkCache.Key(generation: 1, id: id, credentialRevision: "1")
        let b = TikHubWorkCache.Key(generation: 2, id: id, credentialRevision: "1")
        let c = TikHubWorkCache.Key(generation: 1, id: wrong, credentialRevision: "1")
        let d = TikHubWorkCache.Key(generation: 1, id: id, credentialRevision: "2")
        let old = TikHubWorkCache.begin(a), fresh = TikHubWorkCache.begin(a)
        precondition(!TikHubWorkCache.finish(a, token: old, value: 99))
        precondition(TikHubWorkCache.finish(a, token: fresh, value: 22))
        precondition(TikHubWorkCache.value(a) == 22)
        precondition(TikHubWorkCache.value(b) == nil && TikHubWorkCache.value(c) == nil && TikHubWorkCache.value(d) == nil)
        let pending = TikHubWorkCache.begin(a)
        TikHubWorkCache.clear()
        precondition(!TikHubWorkCache.finish(a, token: pending, value: 99))
        precondition(TikHubWorkCache.value(a) == nil)
        print("TikHub work statistics checks passed")
    }
}