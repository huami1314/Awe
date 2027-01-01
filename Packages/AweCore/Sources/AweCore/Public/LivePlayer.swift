// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import Observation

/// 一个直播间的播放
@MainActor
@Observable
public final class LivePlayer {
    public private(set) var isWaiting = true
    public private(set) var error: String?
    public private(set) var audioUnavailable = false
    /// 画面的真实尺寸，出第一帧之前是空的
    public private(set) var size: CGSize?
    /// 当前打开的房间，切房间、关闭时更新；供预览流移交给直播间判断
    public private(set) var roomID: String?
    @ObservationIgnored private var identity = LiveIdentity.account
    @ObservationIgnored private var suspended = false
    @ObservationIgnored private let engine = DYLiveFLV()
    /// 每次 open/close 递增；resolve 期间被 close 或新 open 取代时不再启动引擎
    @ObservationIgnored private var generation = 0
    public var layer: CALayer { engine.layer }

    public init() {
        engine.onSize = { [weak self] in self?.size = $0 }
        engine.onState = { [weak self] s in
            self?.isWaiting = s == .waiting
            if s == .failed { self?.error = "直播已结束或线路不可用" }
        }
    }

    public func open(_ room: LiveRoom, identity: LiveIdentity = .account, refresh: Bool = false) async {
        generation += 1
        let token = generation
        roomID = room.id
        self.identity = identity
        audioUnavailable = false
        error = nil
        isWaiting = true
        do {
            let r = try await AweClient.shared.resolve(room, identity: identity, refresh: refresh)
            try Task.checkCancellation()
            guard token == generation else { return }
            guard !r.streams.isEmpty else { throw AweError.failed("直播已结束") }
            if !suspended {
                let active = await AudioSession.reactivate()
                try Task.checkCancellation()
                guard token == generation else { return }
                if !active {
                    audioUnavailable = true
                    suspended = true
                }
            }
            // 解析线路时也可能拔掉耳机，交接预览时沿用同一暂停状态。
            engine.open(r.streams, suspended: suspended)
        } catch is CancellationError {
            if token == generation { close() }
        } catch {
            guard token == generation else { return }
            self.error = error.localizedDescription
            isWaiting = false
        }
    }

    /// 查看个人主页时保持直播时钟前进，返回时仍是最新一帧。
    public func setMuted(_ muted: Bool) { engine.setMuted(muted) }

    /// 暂时停住，恢复时直接跳到最新的画面
    public func setSuspended(_ on: Bool) {
        if !on { audioUnavailable = false }
        suspended = on
        engine.hold(on)
    }
    /// 退到后台继续听声音：暂停视频解码
    public func enterBackgroundAudio() { engine.enterBackgroundAudio() }
    /// 回到前台：恢复画面，不盲目重连；只有被挂起较久或画面接不上时才重新拉流
    public func resumeForeground() {
        audioUnavailable = false
        suspended = false
        engine.resumeForeground()
    }
    public func close() {
        generation += 1
        roomID = nil
        audioUnavailable = false
        suspended = false
        engine.close()
        size = nil
        isWaiting = true
        error = nil
    }

    public func isActive(for roomID: String, identity: LiveIdentity = .account) -> Bool {
        self.roomID == roomID && self.identity == identity && error == nil
    }
}
