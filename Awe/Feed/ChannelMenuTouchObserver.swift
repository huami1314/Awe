// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit

/// 只在频道菜单展开时挂到窗口。落指时判断位置，点击和滑动仍交给原来的控件。
struct ChannelMenuTouchObserver: UIViewRepresentable {
    let onDismiss: () -> Void

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Probe, context: Context) { view.onDismiss = onDismiss }

    static func dismantleUIView(_ view: Probe, coordinator: ()) { view.detach() }

    final class Probe: UIView, UIGestureRecognizerDelegate {
        var onDismiss: (() -> Void)?
        private let observer = UITapGestureRecognizer()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            observer.delegate = self
            window?.addGestureRecognizer(observer)
        }

        func detach() { observer.view?.removeGestureRecognizer(observer) }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if !bounds.insetBy(dx: -2, dy: -2).contains(touch.location(in: self)) { onDismiss?() }
            return false
        }
    }
}
