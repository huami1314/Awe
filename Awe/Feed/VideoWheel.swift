// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI

/// 轮盘上的一颗
struct WheelPetal {
    let icon: String
    let title: String
    /// 清晰度那颗底下显当前档位，其余为 nil
    var value: String? = nil
    var active = false
    let run: () -> Void
}

/// 按住画面滑动后冒出来的轮盘。四颗绕着手指，往一个方向滑高亮那颗，松手执行。只有一层，不展开子级。
enum VideoWheel {
    /// 四颗离圆心多远
    static let radius: CGFloat = 92
    /// 上、右、下、左
    static let offsets: [CGSize] = [
        CGSize(width: 0, height: -radius),
        CGSize(width: radius, height: 0),
        CGSize(width: 0, height: radius),
        CGSize(width: -radius, height: 0),
    ]

}

/// 轮盘的样子
struct RadialWheel: View {
    let center: CGPoint
    let anchor: UnitPoint
    let petals: [WheelPetal]
    let selected: Int?

    var body: some View {
        ZStack {
            Circle().fill(.white.opacity(0.2)).frame(width: 22, height: 22)
                .glassEffect(.regular, in: .circle).shadow(color: .white.opacity(0.55), radius: 14).position(center)
            ForEach(petals.indices, id: \.self) { i in
                bubble(petals[i], picked: selected == i)
                    .position(x: center.x + VideoWheel.offsets[i].width, y: center.y + VideoWheel.offsets[i].height)
            }
        }
        .allowsHitTesting(false)
        .transition(.scale(scale: 0.06, anchor: anchor).combined(with: .opacity))
    }

    private func bubble(_ p: WheelPetal, picked: Bool) -> some View {
        VStack(spacing: 5) {
            if let v = p.value {
                Text(v).contentFont(11, fallback: .caption2.weight(.semibold)).monospacedDigit().foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 2)
            }
            Image(systemName: p.icon).font(.system(size: 22, weight: .medium))
                .frame(width: 58, height: 58)
                .foregroundStyle(picked ? Color.black : p.active ? Color.mint : .white)
                .background(picked ? AnyShapeStyle(.white) : AnyShapeStyle(.clear), in: .circle)
                .glassEffect(.regular, in: .circle)
            Text(p.title).contentFont(11, fallback: .caption2.weight(.medium)).foregroundStyle(.white)
                .shadow(color: .black.opacity(0.5), radius: 2)
        }
        .scaleEffect(picked ? 1.14 : 1)
        .animation(.snappy(duration: 0.16), value: picked)
    }
}

/// 松手落在清晰度上之后弹出的档位：一排玻璃胶囊，点一个选中，点别处收起
struct QualityPicker: View {
    let width: CGFloat
    let y: CGFloat
    let levels: [Quality]
    let current: Quality
    let pick: (Quality) -> Void
    let dismiss: () -> Void

    var body: some View {
        ZStack {
            Color.clear.contentShape(.rect).onTapGesture(perform: dismiss)
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(levels, id: \.self) { q in
                        let on = q == current
                        Button { pick(q) } label: {
                            Text(q.title).contentFont(13, fallback: .footnote.weight(.semibold)).monospacedDigit()
                                .foregroundStyle(on ? Color.black : .white)
                                .padding(.horizontal, 15).frame(height: 42)
                                .background(on ? AnyShapeStyle(.white) : AnyShapeStyle(.clear), in: .capsule)
                                .glassEffect(.regular, in: .capsule)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .position(x: width / 2, y: y)
        }
        .transition(.opacity)
    }
}
