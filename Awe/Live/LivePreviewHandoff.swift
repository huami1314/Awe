// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import Foundation

/// 从视频流里的直播卡片进入直播间时，把预览正在使用的播放器交给直播间。
/// 这样点进去画面不重拉、不黑屏，直播间里的弹幕和操作再异步加载。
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
