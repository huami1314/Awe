// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CoreGraphics

enum TapAction: String, CaseIterable {
    case like = "点赞"
    case comment = "评论"
    case collect = "收藏"
    case download = "接口下载"
    case save = "直接保存（无水印优先）"
}

enum TapLayout: String, CaseIterable {
    case full = "全屏"
    case sides = "左右分区"
    case halves = "上下分区"

    func action(full: TapAction, point: CGPoint, bounds: CGRect, left: TapAction, right: TapAction,
                top: TapAction, bottom: TapAction) -> TapAction {
        switch self {
        case .full: return full
        case .sides: return point.x < bounds.midX ? left : right
        case .halves: return point.y < bounds.midY ? top : bottom
        }
    }
}

enum HoldAction: String, CaseIterable {
    case speed = "倍速"
    case wheel = "轮盘"
}

struct HoldRules {
    var split = false
    var vertical = false
    var first = HoldAction.speed
    var second = HoldAction.wheel
    var tenths = 15
    var points = 34

    func region(_ p: CGPoint, size: CGSize) -> HoldAction? {
        guard split else { return nil }
        let leading = vertical ? p.y < size.height / 2 : p.x < size.width / 2
        return leading ? first : second
    }

    func direction(from origin: CGPoint, to p: CGPoint) -> Int? {
        let x = p.x - origin.x, y = p.y - origin.y
        guard hypot(x, y) >= CGFloat(points) else { return nil }
        return abs(x) > abs(y) ? (x > 0 ? 1 : 3) : (y > 0 ? 2 : 0)
    }
}

enum ShortShare {
    static func extract(_ text: String?) -> String? {
        guard let text, let match = text.range(of: #"https://v\.douyin\.com/[a-zA-Z0-9_-]+/?"#, options: .regularExpression) else { return nil }
        return String(text[match])
    }
}
