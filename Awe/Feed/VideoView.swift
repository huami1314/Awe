// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import AweCore
import UIKit

/// 只负责显示画面。换播放器时新画面叠在旧画面上面，等它真有帧了才撤掉旧的，所以不会黑一下。
final class VideoView: UIView, PlayerSurface {
    private var layers: [AVPlayerLayer] = []
    private var ready: NSKeyValueObservation?
    /// 现在显示的那一层，小窗要跟着它
    var current: AVPlayerLayer? { layers.last }
    var onSwap: (() -> Void)?
    /// 直播层实际绘制范围。上层封面与它对齐，播放层始终即时显示。
    var onLiveRect: ((CGRect) -> Void)?
    /// 只控制封面遮罩；直播层自身不参与透明显隐。
    var onLiveCover: ((Bool, Bool) -> Void)?
    var gravity: AVLayerVideoGravity = .resizeAspect {
        didSet { if gravity != oldValue { layers.forEach { $0.videoGravity = gravity } } }
    }

    func show(_ player: AVPlayer?) {
        guard let player else {
            ready = nil
            // 画面层只有一份，可能已经给了别的页
            if stream?.superlayer === layer { stream?.removeFromSuperlayer() }
            stream = nil
            liveSize = nil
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
    private var liveSize: CGSize?

    func showLiveCover(_ visible: Bool, animated: Bool) {
        onLiveCover?(visible, animated)
    }

    func show(live l: CALayer, size: CGSize?) {
        if stream === l, l.superlayer === layer {
            liveSize = size
            setNeedsLayout()
            return
        }
        show(nil)
        stream = l
        liveSize = size
        let display = l as? AVSampleBufferDisplayLayer
        // 播放层从挂载起就保持可见；封面在它上面单独做淡入淡出，不会拖慢首帧。
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        alpha = 1
        l.frame = liveFrame
        l.backgroundColor = nil
        l.isOpaque = false
        display?.videoGravity = .resizeAspect
        layer.addSublayer(l)
        CATransaction.commit()
        reportLiveFrame()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // 跟着评论面板缩放时不要隐式动画，否则画面会慢半拍
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layers.forEach { $0.frame = bounds }
        if stream?.superlayer === layer { stream?.frame = liveFrame }
        CATransaction.commit()
        if stream != nil { reportLiveFrame() }
    }

    private func reportLiveFrame() {
        guard let size = liveSize, size.width > 0, size.height > 0,
              bounds.width > 0, bounds.height > 0 else { return }
        onLiveRect?(liveFrame)
    }

    private var liveFrame: CGRect {
        guard let size = liveSize, size.width > 0, size.height > 0,
              bounds.width > 0, bounds.height > 0 else { return bounds }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: bounds.midX - fitted.width / 2, y: bounds.midY - fitted.height / 2,
                      width: fitted.width, height: fitted.height)
    }
}
