// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// 临时开关。相关功能修好后把这里打开即可。
enum Features {
    /// 普通私信输入框和重试暂未启用。分享和手动续火花各自从确认操作发送。
    static let sendingEnabled = false
    static let sendingNote = "完善中，暂时不能发送"
}
