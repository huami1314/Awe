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
    public private(set) var endedRoomID: String?
    /// 画面的真实尺寸，出第一帧之前是空的
    public private(set) var size: CGSize?
    public private(set) var hasVideoFrame = false
    public var onSize: (@MainActor (CGSize?) -> Void)?
    /// 当前打开的房间，切房间、关闭时更新；供预览流移交给直播间判断
    public private(set) var roomID: String?
    @ObservationIgnored private var identity = LiveIdentity.account
    @ObservationIgnored private var suspended = false
    @ObservationIgnored private var muted = false
    @ObservationIgnored private let engine = DYLiveFLV()
    /// 每次 open/close 递增；resolve 期间被 close 或新 open 取代时不再启动引擎
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var videoReady: NSKeyValueObservation?
    public var layer: CALayer { engine.layer }

    public init() {
        engine.onSize = { [weak self] token, size in
            guard let self, token == self.generation else { return }
            self.size = size
            self.onSize?(size)
        }
        engine.onState = { [weak self] token, state in
            guard let self, token == self.generation else { return }
            self.isWaiting = state == .waiting
            self.error = state == .failed ? "直播线路暂时不可用" : nil
        }
    }

    deinit { engine.close() }

    /// 只接受当前这场的明确关播事件。交还给信息流时保留结束状态。
    public func markEnded(_ id: String) {
        guard roomID == id else { return }
        close()
        endedRoomID = id
        isWaiting = false
    }

    public func open(_ room: LiveRoom, identity: LiveIdentity = .account, refresh: Bool = false) async {
        generation += 1
        let token = generation
        videoReady?.invalidate()
        videoReady = nil
        roomID = room.id
        endedRoomID = nil
        self.identity = identity
        audioUnavailable = false
        error = nil
        isWaiting = true
        hasVideoFrame = false
        let activation = suspended || muted ? nil : Task { await AudioSession.reactivate() }
        defer { activation?.cancel() }
        do {
            let r = try await AweClient.shared.resolve(room, identity: identity, refresh: refresh)
            try Task.checkCancellation()
            guard token == generation else { return }
            guard !r.streams.isEmpty else { throw AweError.failed("直播线路暂时不可用") }
            // 视频先起流，音频会话在后台恢复；扬声器被通话占用时不再把首帧一起堵住。
            engine.setMuted(true)
            // 解析线路时也可能拔掉耳机，交接预览时沿用同一暂停状态。
            observeVideoReadiness(for: token)
            engine.open(r.streams, suspended: suspended, generation: token)
            guard let activation else { return }
            let active = await activation.value
            try Task.checkCancellation()
            guard token == generation else { return }
            if active, !suspended {
                engine.setMuted(muted)
            } else if !active {
                audioUnavailable = true
                suspended = true
                engine.setMuted(true)
                engine.hold(true)
            }
        } catch is CancellationError {
            if token == generation { close() }
        } catch {
            guard token == generation else { return }
            self.error = error.localizedDescription
            isWaiting = false
        }
    }

    /// 查看个人主页时保持直播时钟前进，返回时仍是最新一帧。
    public func setMuted(_ muted: Bool) {
        self.muted = muted
        engine.setMuted(muted)
    }

    /// 暂时停住，恢复时直接跳到最新的画面
    public func setSuspended(_ on: Bool) {
        if !on {
            audioUnavailable = false
            engine.setMuted(muted)
        }
        suspended = on
        engine.hold(on)
    }
    /// 退到后台继续听声音：暂停视频解码
    public func enterBackgroundAudio() { engine.enterBackgroundAudio() }
    /// 回到前台：恢复画面，不盲目重连；只有被挂起较久或画面接不上时才重新拉流
    public func resumeForeground() {
        audioUnavailable = false
        suspended = false
        engine.setMuted(muted)
        engine.resumeForeground()
    }
    public func close() {
        generation += 1
        videoReady?.invalidate()
        videoReady = nil
        roomID = nil
        audioUnavailable = false
        suspended = false
        engine.close()
        size = nil
        hasVideoFrame = false
        onSize?(nil)
        isWaiting = true
        error = nil
    }

    public func isActive(for roomID: String, identity: LiveIdentity = .account) -> Bool {
        self.roomID == roomID && self.identity == identity && error == nil
    }

    /// KVO 可能在后台线程回调；把代次和就绪状态一起带回主线程，旧房间的晚到回调不能污染新房间。
    private func observeVideoReadiness(for token: Int) {
        videoReady = engine.layer.observe(\.isReadyForDisplay, options: [.new]) { [weak self] layer, _ in
            let ready = layer.isReadyForDisplay
            Task { @MainActor [weak self] in
                guard let self, token == self.generation else { return }
                self.hasVideoFrame = ready
            }
        }
    }
}
