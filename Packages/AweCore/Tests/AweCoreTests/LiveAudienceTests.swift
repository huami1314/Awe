// SPDX-License-Identifier: GPL-3.0-only
import Testing
@testable import AweCore

struct LiveAudienceTests {
    @Test func viewerCountTruncatesAtUnitBoundaries() {
        for (count, expected) in [(999, "999"), (1000, "1k"), (1090, "1k"), (1199, "1.1k"),
                                  (9999, "9.9k"), (10000, "1w"), (19999, "1.9w")] {
            #expect(LiveViewerCount.format(count, fallback: "2万") == expected)
        }
        #expect(LiveViewerCount.format(nil, fallback: "1.19千人在线") == "1.1k")
        #expect(LiveViewerCount.format(nil, fallback: "1.99万") == "1.9w")
        #expect(LiveViewerCount.format(nil, fallback: "热播中") == "热播中")
    }

    @Test func onlyPublicProfilesInPlatformOrder() throws {
        let json = #"""
        {"status_code":0,"data":{"ranks":[
          {"user":{"nickname":"甲","sec_uid":"one","avatar_thumb":{"url_list":["https://example.com/a"]}}},
          {"user":{"nickname":"乙","sec_uid":"two","is_anonymous":true}},
          {"user":{"nickname":"甲","sec_uid":"one"}},
          {"user":{"nickname":"某*","sec_uid":""}},
          {"is_hidden":true,"user":{"nickname":"丙","sec_uid":"three"}},
          {"user":{"nickname":"丁","sec_uid":"four"}}
        ]}}
        """#
        guard case let .visible(people) = try DYLiveAudience.parse(json) else {
            Issue.record("公开名单未显示")
            return
        }
        #expect(people.map(\.id) == ["one", "four"])
        #expect(people.first?.avatar?.absoluteString == "https://example.com/a")
    }

    @Test func privacyAndEmptyResultsAreDistinct() throws {
        let privateRoom = #"{"status_code":1,"data":{"prompts":"主播已开启观众隐私保护"}}"#
        let masked = #"{"status_code":0,"data":{"ranks":[{"user":{"nickname":"小**","sec_uid":""}}]}}"#
        guard case .restricted(.host) = try DYLiveAudience.parse(privateRoom),
              case .restricted(.masked) = try DYLiveAudience.parse(masked),
              case .visible([]) = try DYLiveAudience.parse(#"{"status_code":0,"data":{"ranks":[]}}"#) else {
            Issue.record("主播限制、整榜匿名和空名单应分别处理")
            return
        }
        #expect(throws: AweError.self) { try DYLiveAudience.parse(#"{"status_code":1,"data":{}}"#) }
    }
}
