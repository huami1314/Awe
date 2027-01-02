// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import Foundation

/// 从视频流里的直播卡片进入直播间时，把预览正在使用的播放器交给直播间。
/// 同一房间直接延续现有直播流，进房身份只用于弹幕和互动数据，不触发重新解析或起播。
@MainActor
final class LivePreviewHandoff: Hashable {
    nonisolated static func == (lhs: LivePreviewHandoff, rhs: LivePreviewHandoff) -> Bool { lhs === rhs }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    let player: LivePlayer
    private weak var pool: PlayerPool?

    init?(room: LiveRoom, pool: PlayerPool) {
        guard let player = pool.handOffLivePreview(for: room) else { return nil }
        self.player = player
        self.pool = pool
    }

    /// 转场中上一级只露出 FeedCell 已加载的封面，确认退出后才归还播放层。
    func finish() {
        pool?.finishLivePreviewHandoff()
        pool = nil
    }
}
