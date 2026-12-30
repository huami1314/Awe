// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CoreGraphics

enum PlaybackMode: String, CaseIterable {
    case clean = "仅清屏时小窗"
    case window = "后台小窗"
    case audio = "后台音频"
    case pause = "暂停播放"

    func usesPiP(clean: Bool) -> Bool { self == .window || (self == .clean && clean) }
    func toggling(_ mode: PlaybackMode) -> PlaybackMode { self == mode ? .pause : mode }
}

enum PublishedStyle: String, CaseIterable {
    case relative = "相对时间"
    case exact = "绝对时间"
    case hidden = "不显示"
}

enum DataPresentation: String, CaseIterable {
    case sheet = "底部面板"
    case popup = "居中弹窗"
}

enum AuthorSwipe {
    static func atEdge(x: CGFloat, width: CGFloat) -> Bool {
        width > 64 && x >= width - 32 && x <= width
    }
    static func begins(x: CGFloat, width: CGFloat, velocity: CGPoint) -> Bool {
        atEdge(x: x, width: width) && -velocity.x > abs(velocity.y) * 1.4
    }
    static func finishes(_ delta: CGPoint, width: CGFloat) -> Bool {
        -delta.x >= min(88, max(52, width * 0.16)) && -delta.x > abs(delta.y) * 1.3
    }

    static func allowsPage(_ page: Int, count: Int) -> Bool {
        count > 0 && page == count - 1
    }
}
