// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import Observation

/// 一个直播间的播放
@MainActor
@Observable
public final class LivePlayer {
    public private(set) var isWaiting = true
    public private(set) var error: String?
    /// 画面的真实尺寸，出第一帧之前是空的
    public private(set) var size: CGSize?
    /// 当前打开的房间，切房间、关闭时更新；供预览流移交给直播间判断
    public private(set) var roomID: String?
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

    public func open(_ room: LiveRoom, identity: LiveIdentity = .account) async {
        generation += 1
        let token = generation
        roomID = room.id
        error = nil
        isWaiting = true
        do {
            let r = try await AweClient.shared.resolve(room, identity: identity)
            try Task.checkCancellation()
            guard token == generation else { return }
            guard !r.streams.isEmpty else { throw AweError.failed("直播已结束") }
            AudioSession.activate()
            engine.open(r.streams)
        } catch is CancellationError {
        } catch {
            guard token == generation else { return }
            self.error = error.localizedDescription
            isWaiting = false
        }
    }

    /// 暂时停住，恢复时直接跳到最新的画面
    public func setSuspended(_ on: Bool) { engine.hold(on) }
    /// 回到前台或音频打断结束后恢复：重新打开音频会话，必要时刷新画面缓冲
    public func resumeFromBackground() {
        AudioSession.reactivate()
        engine.resumeAfterBackground()
    }
    /// 退到后台继续听声音：暂停视频解码
    public func enterBackgroundAudio() {
        engine.setBackgroundAudioOnly(true)
    }
    /// 回到前台：恢复画面，不盲目重连；只有被挂起较久或画面接不上时才重新拉流
    public func resumeForeground() {
        AudioSession.reactivate()
        engine.resumeForeground()
    }
    public func close() {
        generation += 1
        roomID = nil
        engine.close()
        size = nil
        isWaiting = true
        error = nil
    }

    public func isActive(for roomID: String) -> Bool {
        self.roomID == roomID && error == nil
    }
}
