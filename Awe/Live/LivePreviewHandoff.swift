// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import Foundation

/// 从视频流里的直播卡片进入直播间时，把预览正在使用的播放器交给直播间。
/// 这样点进去画面不重拉、不黑屏，直播间里的弹幕和操作再异步加载。
@MainActor
final class LivePreviewHandoff {
    static let shared = LivePreviewHandoff()

    private(set) var player: LivePlayer?
    private weak var pool: PlayerPool?
    private(set) var roomID: String?

    private init() {}

    /// 进入直播间前调用；预览流正在播同一间时返回 true
    @discardableResult
    func prepare(room: LiveRoom, pool: PlayerPool) -> Bool {
        finish()
        guard let player = pool.handOffLivePreview(for: room) else { return false }
        self.player = player
        self.pool = pool
        roomID = room.id
        return true
    }

    func player(for roomID: String) -> LivePlayer? {
        self.roomID == roomID ? player : nil
    }

    func hasHandoff(for roomID: String) -> Bool {
        self.roomID == roomID && player != nil
    }

    func finish() {
        pool?.finishLivePreviewHandoff()
        pool = nil
        player = nil
        roomID = nil
    }
}
