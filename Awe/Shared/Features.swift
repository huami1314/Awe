// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// 播放相关开关，设置里可关
enum PlaybackSettings {
    static let immersiveKey = "playback.immersive"
    /// 完全沉浸：清屏再进一步，全部界面、玻璃条与状态栏都隐藏
    static var immersive: Bool { UserDefaults.standard.object(forKey: immersiveKey) as? Bool ?? false }
    /// 玻璃条尺寸：设置里可调，默认等于现在的尺寸，升级后外观不变
    static let glassBarWidthKey = "playback.glassBarWidth"
    static let glassBarHeightKey = "playback.glassBarHeight"
    static let glassBarDefaultWidth: Double = 460
    static let glassBarDefaultHeight: Double = 54
    static let glassBarWidthRange: ClosedRange<Double> = 300...460
    static let glassBarHeightRange: ClosedRange<Double> = 42...66
}

/// 临时开关。相关功能修好后把这里打开即可。
enum Features {
    /// 私信发送、分享视频给好友——还在完善，暂时只弹提示不真发
    static let sendingEnabled = false
    static let sendingNote = "完善中，暂时不能发送"
}
