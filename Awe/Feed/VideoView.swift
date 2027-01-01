// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import AweCore
import Combine
import UIKit

/// 只负责显示画面。换播放器时新画面叠在旧画面上面，等它真有帧了才撤掉旧的，所以不会黑一下。
final class VideoView: UIView, PlayerSurface {
    private var layers: [AVPlayerLayer] = []
    private var ready: NSKeyValueObservation?
    /// 现在显示的那一层，小窗要跟着它
    var current: AVPlayerLayer? { layers.last }
    var onSwap: (() -> Void)?
    var gravity: AVLayerVideoGravity = .resizeAspect {
        didSet { if gravity != oldValue { layers.forEach { $0.videoGravity = gravity } } }
    }

    func show(_ player: AVPlayer?) {
        guard let player else {
            ready = nil
            liveReady = nil
            layer.removeAnimation(forKey: "opacity")
            alpha = 1
            // 画面层只有一份，可能已经给了别的页
            if stream?.superlayer === layer { stream?.removeFromSuperlayer() }
            stream = nil
            layers.forEach { $0.player = nil; $0.removeFromSuperlayer() }
            layers = []
            return
        }
        if layers.last?.player === player { return }
        let l = AVPlayerLayer(player: player)
        l.videoGravity = gravity
        l.frame = bounds
        layer.addSublayer(l)
        layers.append(l)
        ready = l.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self, weak l] _, _ in
            DispatchQueue.main.async {
                guard let self, let l, l.isReadyForDisplay, self.layers.last === l else { return }
                self.layers.dropLast().forEach { $0.player = nil; $0.removeFromSuperlayer() }
                self.layers = [l]
                self.onSwap?()
            }
        }
    }

    private weak var stream: CALayer?
    private var liveReady: AnyCancellable?

    func show(live l: CALayer) {
        guard stream !== l || l.superlayer !== layer else { return }
        show(nil)
        stream = l
        let display = l as? AVSampleBufferDisplayLayer
        // 先在封面下调整播放层尺寸和裁切方式，避免从直播间的位置跳回预览。
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        alpha = display == nil ? 1 : 0
        l.frame = bounds
        display?.videoGravity = .resizeAspect
        layer.addSublayer(l)
        CATransaction.commit()
        guard let display else { return }
        liveReady = NotificationCenter.default.publisher(for: .AVSampleBufferDisplayLayerReadyForDisplayDidChange, object: display)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak display] _ in
                guard let self, let display, display.superlayer === self.layer, display.isReadyForDisplay else { return }
                self.revealLive()
            }
        if display.isReadyForDisplay { revealLive() }
    }

    private func revealLive() {
        liveReady = nil
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.34, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
            self.alpha = 1
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // 跟着评论面板缩放时不要隐式动画，否则画面会慢半拍
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layers.forEach { $0.frame = bounds }
        if stream?.superlayer === layer { stream?.frame = bounds }
        CATransaction.commit()
    }
}
