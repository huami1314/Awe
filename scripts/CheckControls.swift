// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CoreGraphics

@main
struct CheckControls {
    static func main() throws {
        for box in [CGRect(x: 0, y: 0, width: 390, height: 844), CGRect(x: 12, y: 8, width: 800, height: 390)] {
            for mode in TapLayout.allCases {
                for x in [-1,0,1] {
                    for y in [-1,0,1] {
                        let p = CGPoint(x: box.midX + CGFloat(x), y: box.midY + CGFloat(y))
                        for full in TapAction.allCases {
                            for a in TapAction.allCases {
                                for b in TapAction.allCases {
                                    let got = mode.action(full: full, point: p, bounds: box, left: a, right: b, top: b, bottom: a)
                                    let expected: TapAction = mode == .full ? full : mode == .sides ? (x < 0 ? a : b) : (y < 0 ? b : a)
                                    precondition(got == expected)
                                }
                            }
                        }
                    }
                }
            }
        }
        print("Tap layout checks passed")
        let size = CGSize(width: 390, height: 844)
        let origin = CGPoint(x: 56, y: 92)
        var hold = HoldRules()
        precondition(hold.tenths == 15 && hold.points == 34 && hold.region(origin, size: size) == nil)
        for step in 6...40 {
            hold.points = step * 2
            let d = CGFloat(hold.points)
            precondition(hold.direction(from: origin, to: origin) == nil)
            precondition(hold.direction(from: origin, to: CGPoint(x: origin.x + d - 1, y: origin.y)) == nil)
            let deltas: [CGPoint] = [.init(x: 0, y: -d), .init(x: d, y: 0), .init(x: 0, y: d), .init(x: -d, y: 0)]
            for (index, delta) in deltas.enumerated() {
                let to = CGPoint(x: origin.x + delta.x, y: origin.y + delta.y)
                precondition(hold.direction(from: origin, to: to) == index)
            }
        }
        hold.split = true
        let lowerLeft = CGPoint(x: 40, y: 480)
        precondition(hold.region(lowerLeft, size: size) == .speed)
        hold.vertical = true
        precondition(hold.region(lowerLeft, size: size) == .wheel)
        let sample = "https://v.douyin.com/1LVqZij-qBU/"
        precondition(ShortShare.extract("分享 \(sample)?foo=123 打开抖音") == sample)
        precondition(ShortShare.extract("https://www.douyin.com/video/1234") == nil)
        precondition(ShortShare.extract("https://v.douyin.com.other.com/a/") == nil)
        print("Hold and short link checks passed")
        for gallery in [true, false] {
            let choices = WheelAction.choices(gallery: gallery)
            let commentActions = WheelAction.commentActions(gallery: gallery)
            precondition(commentActions == choices.filter { ![.pip, .audio, .comments, .collect].contains($0) })
            precondition(commentActions.contains(.save) && commentActions.contains(.soundtrack))
            precondition(commentActions.contains(.movie) == gallery && commentActions.contains(.quality) != gallery)
            let defaults = WheelAction.defaults(gallery: gallery)
            precondition(defaults.count == 4 && defaults[3] == .recommend)
            precondition(choices.contains(.download) == !gallery)
            for i in 0..<4 {
                for action in choices {
                    var layout = defaults
                    layout[i] = action
                    let restored = layout.map { WheelAction(rawValue: $0.rawValue) }
                    precondition(restored[i] == action)
                }
            }
        }
        precondition(WheelAction.choices(gallery: false).contains(.pip))
        precondition(WheelAction.choices(gallery: false).contains(.audio))
        precondition(WheelAction.choices(gallery: true).contains(.forward))
        precondition(!WheelAction.choices(gallery: true).contains(.pip))
        let galleryActions = WheelAction.choices(gallery: true)
        precondition(galleryActions.prefix(4).elementsEqual([.picture, .save, .soundtrack, .movie]))
        precondition(galleryActions.filter { $0 == .save }.count == 1)
        precondition(!WheelAction.choices(gallery: false).contains(.movie))
        precondition(!WheelAction.choices(gallery: false).contains(.picture))
        var query = WorkAPI.TikQuery()
        precondition(query.begin(0))
        precondition(!query.begin(0))
        precondition(query.begin(1))
        precondition(!query.begin(1))
        print("Gallery wheel and automatic TikHub request checks passed")
        print("Wheel action checks passed")
        for mode in PlaybackMode.allCases {
            for clean in [false, true] {
                let enabled = mode == .window || (mode == .clean && clean)
                precondition(mode.usesPiP(clean: clean) == enabled)
            }
            for choice in [PlaybackMode.audio, .window] {
                precondition(mode.toggling(choice) == (mode == choice ? .pause : choice))
            }
        }
        print("Background mode checks passed")
        precondition(AuthorSwipe.begins(x: 358, width: 390, velocity: CGPoint(x: -200, y: 10)))
        precondition(!AuthorSwipe.begins(x: 357, width: 390, velocity: CGPoint(x: -200, y: 10)))
        precondition(!AuthorSwipe.begins(x: 10, width: 390, velocity: CGPoint(x: -240, y: 0)))
        precondition(!AuthorSwipe.begins(x: 380, width: 390, velocity: CGPoint(x: 200, y: 5)))
        precondition(!AuthorSwipe.begins(x: 380, width: 390, velocity: CGPoint(x: -50, y: 190)))
        precondition(AuthorSwipe.begins(x: 1000, width: 1024, velocity: CGPoint(x: -400, y: 5)))
        precondition(AuthorSwipe.finishes(CGPoint(x: -90, y: 10), width: 390))
        precondition(!AuthorSwipe.finishes(CGPoint(x: 90, y: 10), width: 390))
        precondition(!AuthorSwipe.finishes(CGPoint(x: -16, y: 0), width: 390))
        precondition(!AuthorSwipe.allowsPage(0, count: 3))
        precondition(!AuthorSwipe.allowsPage(1, count: 3))
        precondition(AuthorSwipe.allowsPage(2, count: 3))
        precondition(AuthorSwipe.allowsPage(0, count: 1))
        let extra = try WorkAPI.counts(["statistics": ["recommend_count": 509, "download_count": 38]])
        precondition(extra["recommend"] == 509 && extra["download"] == 38)
        print("Author swipe and extended statistics checks passed")
        for (json, expected) in [(#"{"play_count":"10900"}"#, Optional(10900)), (#"{"play_count":0}"#, 0), (#"{"play_count":-1}"#, nil), ("{}", nil)] {
            let stats = try JSONDecoder().decode(WorkStatistics.self, from: Data(json.utf8))
            precondition(stats.plays == expected)
        }
        print("Play count checks passed")
        let link = URL(string: "https://www.douyin.com/video/42?a=1&b=2")!
        let endpoint = try WorkAPI.endpoint("https://example.com/?url=", id: "42", link: link)
        precondition(URLComponents(url: endpoint, resolvingAgainstBaseURL: false)?.queryItems?.first?.value == link.absoluteString)
        let keyed = try WorkAPI.endpoint("https://example.com/{id}?url={url}", id: "42", link: link)
        precondition(keyed.path == "/42")
        precondition((try? WorkAPI.endpoint("http://example.com/?url=", id:"42", link: link)) == nil)
        func payload(_ json: String) throws -> WorkAPI.Object { try WorkAPI.payload(Data(json.utf8), id:"42") }
        let details = try WorkAPI.counts(payload(#"{"data":{"aweme_detail":{"statistics":{"play_count":"1234567","digg_count":0,"share_count":-1}}}}"#))
        precondition(details == ["play":1234567,"digg":0])
        let multi = try WorkAPI.counts(payload(#"{"code":200,"data":{"statistics_list":[{"aweme_id":"77","play_count":9},{"aweme_id":42,"play_count":123}]}}"#))
        precondition(multi["play"] == 123)
        let videos = try WorkAPI.videos(payload(#"{"code":0,"data":{"video_list":[{"level":"高清","url":"https://example.com/1.mp4"},{"level":"标清","url":"https://example.com/2.mp4"}]}}"#))
        precondition(videos.count == 2 && videos[0].level == "高清")
        let single = try WorkAPI.videos(payload(#"{"data":{"video_url":"https://example.com/a.mp4"}}"#))
        precondition(single.count == 1)
        precondition((try? payload(#"{"code":500,"data":{}}"#)) == nil)
        precondition((try? payload(#"{"data":{"aweme_id":"99"}}"#)) == nil)
        precondition((try? WorkAPI.videos(["url":"file:///tmp/a"])) == nil)
        print("Work API checks passed")
    }
}
