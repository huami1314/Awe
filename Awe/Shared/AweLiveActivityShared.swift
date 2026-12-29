// SPDX-License-Identifier: GPL-3.0-only
import ActivityKit
import AppIntents
import Foundation

/// Awe 直播后台播放的实时活动。主播、标题、头像这些不变的信息放在属性里，
/// 状态只更新暂停与波浪帧，减少更新体积，头像不会跟着波浪刷新闪动。
struct AweLiveActivityAttributes: ActivityAttributes, Equatable {
    struct ContentState: Codable, Hashable, Sendable {
        var isPaused: Bool
    }
    var roomID: String
    var hostName: String
    var roomTitle: String
    /// 压缩成小图的头像，实时活动状态总大小控制在 4KB 内
    var avatarData: Data?
}

extension Notification.Name {
    static let aweLiveActivityToggle = Notification.Name("awe.live.activity.toggle")
    static let aweLiveActivityClose = Notification.Name("awe.live.activity.close")
}

/// 灵动岛/锁屏上的暂停继续按钮
struct AweLiveToggleIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "暂停或继续直播"
    static var description = IntentDescription("暂停或继续 Awe 后台直播音频")

    func perform() async throws -> some IntentResult {
        await MainActor.run { NotificationCenter.default.post(name: .aweLiveActivityToggle, object: nil) }
        return .result()
    }
}

/// 灵动岛/锁屏上的关闭后台播放按钮
struct AweLiveCloseIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "关闭后台播放"
    static var description = IntentDescription("结束 Awe 直播间后台播放")

    func perform() async throws -> some IntentResult {
        await MainActor.run { NotificationCenter.default.post(name: .aweLiveActivityClose, object: nil) }
        return .result()
    }
}
