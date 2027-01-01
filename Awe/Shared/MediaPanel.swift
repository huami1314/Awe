// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

let mediaPanelFraction: CGFloat = 0.62

extension View {
    /// 视频评论与直播观众共用两档玻璃面板。避免 .large 给展开的面板垫上实色背景。
    func mediaPanel(source: String, in glass: Namespace.ID) -> some View {
        presentationDetents([.fraction(mediaPanelFraction), .fraction(0.98)])
            .presentationDragIndicator(.visible)
            .preferredColorScheme(.dark)
            .quietSheet(dim: 0.28)
            .presentationBackgroundInteraction(.enabled)
            .presentationContentInteraction(.scrolls)
            .navigationTransition(.zoom(sourceID: source, in: glass))
    }
}
