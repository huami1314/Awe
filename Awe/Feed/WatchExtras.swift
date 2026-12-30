// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI

struct EngagementLine: View {
    let likes: Int
    let saves: Int
    let shares: Int
    let collected: Bool

    var body: some View {
        HStack(spacing: 6) {
            metric("heart.fill", likes)
            metric("star.fill", saves)
            metric("arrowshape.turn.up.right.fill", shares)
        }
        .contentFont(11, fallback: .caption2.weight(.medium))
        .monospacedDigit()
        .foregroundStyle(.white.opacity(0.82))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("点赞 \(likes)，收藏 \(saves)，分享 \(shares)")
    }

    private func metric(_ icon: String, _ value: Int) -> some View {
        HStack(spacing: 2) {
            Image(systemName: icon).imageScale(.small)
                .foregroundStyle(icon == "star.fill" && collected ? Color.yellow : Color.white.opacity(0.82))
            Text(value.short).minimumScaleFactor(0.7).contentTransition(.numericText())
        }
    }
}
