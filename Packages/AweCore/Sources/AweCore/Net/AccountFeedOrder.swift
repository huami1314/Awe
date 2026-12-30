// SPDX-License-Identifier: GPL-3.0-only

enum AccountFeedOrder {
    /// 保留各组内的个性化顺序，也保留非短视频内容。
    static func shortFirst<Item>(_ items: [Item], videoDuration: (Item) -> Double?) -> [Item] {
        var short: [Item] = []
        var rest: [Item] = []
        for item in items {
            if let seconds = videoDuration(item), seconds > 0, seconds <= 180 {
                short.append(item)
            } else {
                rest.append(item)
            }
        }
        return short + rest
    }
}
