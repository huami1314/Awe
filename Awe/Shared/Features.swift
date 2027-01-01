// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// 播放相关开关，设置里可关
enum PlaybackSettings {
    static let immersiveKey = "playback.immersive"
    /// 完全沉浸：清屏再进一步，全部界面、玻璃条与状态栏都隐藏
    static var immersive: Bool { UserDefaults.standard.object(forKey: immersiveKey) as? Bool ?? false }
}

/// 临时开关。相关功能修好后把这里打开即可。
enum Features {
    /// 私信发送、分享视频给好友——还在完善，暂时只弹提示不真发
    static let sendingEnabled = false
    static let sendingNote = "完善中，暂时不能发送"
}
