// SPDX-License-Identifier: GPL-3.0-only
import UIKit

/// 视频、图集和直播共用同一套缩放、跟手及落地反馈。
@MainActor
final class MediaZoom: NSObject, UIGestureRecognizerDelegate {
    private let contentView: UIView
    private let zoomer: UIView
    var mediaFrame = CGRect.zero
    var isClean = false
    var canZoom: Bool {
        get { pinch.isEnabled }
        set { pinch.isEnabled = newValue }
    }
    var isZoomed: Bool { drag.isEnabled }
    var onSpread: (() -> Void)?
    var onZoom: ((Bool) -> Void)?
    var onExitClean: (() -> Void)?
    /// 完全沉浸中：往里捏先退沉浸，不直接退清屏
    var isImmersive = false
    var onExitImmersive: (() -> Void)?

    init(in view: UIView, target: UIView) {
        contentView = view
        zoomer = target
        super.init()
        pinch.addTarget(self, action: #selector(pinched))
        drag.addTarget(self, action: #selector(dragged))
        drag.isEnabled = false
        for g in [pinch, drag] {
            g.delegate = self
            view.addGestureRecognizer(g)
        }
    }

    private let pinch = UIPinchGestureRecognizer(), drag = UIPanGestureRecognizer()
    private var scale: CGFloat = 1, shift = CGPoint.zero
    private var from: (scale: CGFloat, shift: CGPoint, at: CGPoint) = (1, .zero, .zero)
    private var stays = false
    /// 撑开震一下；弹回来，画面落回原处的那一刻再轻轻震一下
    private static let hit = UIImpactFeedbackGenerator(style: .medium), land = UIImpactFeedbackGenerator(style: .soft)
    private var landing: DispatchWorkItem?

    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        let mid = CGPoint(x: contentView.bounds.midX, y: contentView.bounds.midY)
        switch g.state {
        case .began:
            from = (scale, shift, g.location(in: contentView))
            stays = isClean
            landing?.cancel()
            if !isClean { Self.hit.impactOccurred() }
            Self.land.prepare()
            onSpread?()
        case .changed:
            // 抬起一根手指时中点会跳
            guard g.numberOfTouches > 1 else { return }
            let now = g.location(in: contentView)
            scale = min(max(from.scale * g.scale, 0.8), 6)
            // 两指中间那一点一直跟着手
            let k = scale / from.scale
            shift = CGPoint(x: now.x - mid.x - (from.at.x - mid.x - from.shift.x) * k, y: now.y - mid.y - (from.at.y - mid.y - from.shift.y) * k)
            zoomer.transform = CGAffineTransform(translationX: shift.x, y: shift.y).scaledBy(x: scale, y: scale)
        case .ended, .cancelled, .failed:
            // 完全沉浸里往里捏 → 退回清屏（或普通状态）；清屏里没放大时往里捏 → 退出清屏
            if isClean, isImmersive, scale < 0.9 {
                unzoom(); onExitImmersive?()
            } else if stays, from.scale <= 1.01, g.state == .ended, g.scale < 0.82 {
                scale = 1; shift = .zero
                UIView.animate(springDuration: 0.4, bounce: 0.1, options: [.allowUserInteraction, .beginFromCurrentState]) { self.zoomer.transform = .identity }
                drag.isEnabled = false
                Self.land.impactOccurred()
                onExitClean?()
            } else if stays, scale > 1.1 {
                rest(); drag.isEnabled = true; Self.land.impactOccurred(); onZoom?(true)
            } else {
                unzoom()
            }
        default: break
        }
    }

    @objc private func dragged(_ g: UIPanGestureRecognizer) {
        let by = g.translation(in: contentView)
        switch g.state {
        case .began: from = (scale, shift, .zero)
        case .changed:
            shift = CGPoint(x: from.shift.x + by.x, y: from.shift.y + by.y)
            zoomer.transform = CGAffineTransform(translationX: shift.x, y: shift.y).scaledBy(x: scale, y: scale)
        case .ended, .cancelled:
            let v = g.velocity(in: contentView)
            shift.x += v.x * 0.12
            shift.y += v.y * 0.12
            rest()
        default: break
        }
    }

    /// 停下来：最多放大四倍，画面的边不能离开屏幕的边
    private func rest() {
        if scale > 4 { let k = 4 / scale; scale = 4; shift = CGPoint(x: shift.x * k, y: shift.y * k) }
        let r = mediaFrame
        func settle(_ s: CGFloat, _ low: CGFloat, _ high: CGFloat, _ size: CGFloat) -> CGFloat {
            // 画面两边放大以后在哪；比屏幕小就居中
            let a = (low - size / 2) * scale, b = (high - size / 2) * scale
            return b - a <= size ? -(a + b) / 2 : min(max(s, size / 2 - b), -size / 2 - a)
        }
        shift = CGPoint(x: settle(shift.x, r.minX, r.maxX, contentView.bounds.width), y: settle(shift.y, r.minY, r.maxY, contentView.bounds.height))
        UIView.animate(springDuration: 0.35, bounce: 0.05, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.zoomer.transform = CGAffineTransform(translationX: self.shift.x, y: self.shift.y).scaledBy(x: self.scale, y: self.scale)
        }
    }

    func unzoom(animated: Bool = true) {
        landing?.cancel()
        let moves = scale != 1
        scale = 1
        shift = .zero
        drag.isEnabled = false
        guard animated else { zoomer.transform = .identity; return }
        // 弹回来稍微过一点再停。第一次回到原大小在 0.22 秒，震动落在那一下
        UIView.animate(springDuration: 0.42, bounce: 0.3, options: [.allowUserInteraction, .beginFromCurrentState]) { self.zoomer.transform = .identity }
        if moves {
            let w = DispatchWorkItem { Self.land.impactOccurred() }
            landing = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: w)
        }
        onZoom?(false)
    }

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        // 往外放大、已放大后继续调、或清屏里往里捏（退出清屏）才接；普通状态往里捏是系统的「缩回首页」，不抢
        (g as? UIPinchGestureRecognizer).map { $0.scale > 1 || drag.isEnabled || (isClean && (isImmersive || $0.scale < 1)) } ?? true
    }
}
