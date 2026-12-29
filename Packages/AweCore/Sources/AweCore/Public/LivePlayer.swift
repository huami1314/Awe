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
    public func close() {
        generation += 1
        engine.close()
        size = nil
        isWaiting = true
        error = nil
    }
}
