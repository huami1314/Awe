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
    public var onVideoFrame: (@MainActor (Bool) -> Void)?
    /// 当前打开的房间，切房间、关闭时更新；供预览流移交给直播间判断
    public private(set) var roomID: String?
    @ObservationIgnored private var suspended = false
    @ObservationIgnored private var muted = false
    @ObservationIgnored private let engine = DYLiveFLV()
    /// 每次 open/close 递增；resolve 期间被 close 或新 open 取代时不再启动引擎
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var pictureObserver: NSObjectProtocol?
    @ObservationIgnored private var videoReadyArmed = false
    @ObservationIgnored private var pictureLoss: Task<Void, Never>?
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
        engine.onCleared = { [weak self] token in
            guard let self, token == self.generation else { return }
            self.videoReadyArmed = true
            self.pictureLoss?.cancel()
            self.setVideoFrame(false)
        }
        // readyForDisplay 文档明确标注不支持 KVO，只能听系统发出的变化通知。
        let layer = engine.layer
        pictureObserver = NotificationCenter.default.addObserver(
            forName: .AVSampleBufferDisplayLayerReadyForDisplayDidChange,
            object: layer,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            // 通知已经切到主队列；先记下本次变化的状态，防止快速切换时异步读取到后一个状态。
            let ready = MainActor.assumeIsolated { self.engine.layer.isReadyForDisplay }
            Task { @MainActor [weak self] in
                self?.layerReadinessChanged(ready)
            }
        }
    }

    deinit {
        pictureLoss?.cancel()
        if let pictureObserver { NotificationCenter.default.removeObserver(pictureObserver) }
        engine.close()
    }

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
        pictureLoss?.cancel()
        roomID = room.id
        endedRoomID = nil
        audioUnavailable = false
        error = nil
        isWaiting = true
        videoReadyArmed = !engine.layer.isReadyForDisplay
        setVideoFrame(false)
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
        pictureLoss?.cancel()
        roomID = nil
        audioUnavailable = false
        suspended = false
        engine.close()
        size = nil
        videoReadyArmed = false
        setVideoFrame(false)
        onSize?(nil)
        isWaiting = true
        error = nil
    }

    public func isActive(for roomID: String) -> Bool {
        self.roomID == roomID && error == nil
    }

    private func setVideoFrame(_ ready: Bool) {
        guard hasVideoFrame != ready else { return }
        hasVideoFrame = ready
        onVideoFrame?(ready)
    }

    private func layerReadinessChanged(_ ready: Bool) {
        if ready {
            pictureLoss?.cancel()
            // 复用播放层时，上一间直播可能留下 true。必须先见到本场清帧后的 false。
            guard videoReadyArmed else { return }
            setVideoFrame(true)
        } else {
            videoReadyArmed = true
            // 解码器短暂重排时避免封面闪一下；持续失去可显示画面再把封面放回来。
            pictureLoss?.cancel()
            let token = generation
            pictureLoss = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                guard let self, token == self.generation, !self.engine.layer.isReadyForDisplay else { return }
                self.setVideoFrame(false)
            }
        }
    }
}
