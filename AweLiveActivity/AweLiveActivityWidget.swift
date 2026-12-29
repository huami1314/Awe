// SPDX-License-Identifier: GPL-3.0-only
import ActivityKit
import SwiftUI
import UIKit
import WidgetKit

private let aweBlue = Color(red: 74 / 255, green: 168 / 255, blue: 255 / 255)

/// iOS 没有公开“壁纸亮度”参数；锁屏实时活动只能读系统给的 colorScheme。
/// 深色背景用白字，浅色背景用黑字与浅色玻璃。
private struct AwePalette {
    let ink: Color
    let secondary: Color
    let tertiary: Color
    let glassTop: Color
    let glassBottom: Color
    let strokeTop: Color
    let strokeBottom: Color
    let buttonTop: Color
    let buttonBottom: Color
    let closeTop: Color
    let closeBottom: Color
    let buttonStrokeTop: Color
    let buttonStrokeBottom: Color
    let ringTop: Color
    let ringBottom: Color
    let blue: Color
    let pausedInk: Color

    static let dark = AwePalette(
        ink: .white,
        secondary: Color.white.opacity(0.68),
        tertiary: Color.white.opacity(0.36),
        glassTop: Color.white.opacity(0.16),
        glassBottom: Color.white.opacity(0.055),
        strokeTop: Color.white.opacity(0.24),
        strokeBottom: Color.white.opacity(0.07),
        buttonTop: Color.white.opacity(0.22),
        buttonBottom: Color.white.opacity(0.085),
        closeTop: Color.white.opacity(0.13),
        closeBottom: Color.white.opacity(0.045),
        buttonStrokeTop: Color.white.opacity(0.3),
        buttonStrokeBottom: Color.white.opacity(0.06),
        ringTop: Color.white.opacity(0.5),
        ringBottom: Color.white.opacity(0.14),
        blue: aweBlue,
        pausedInk: Color.white.opacity(0.34)
    )

    static let light = AwePalette(
        ink: Color.black.opacity(0.86),
        secondary: Color.black.opacity(0.56),
        tertiary: Color.black.opacity(0.36),
        glassTop: Color.white.opacity(0.62),
        glassBottom: Color.white.opacity(0.34),
        strokeTop: Color.white.opacity(0.8),
        strokeBottom: Color.black.opacity(0.08),
        buttonTop: Color.white.opacity(0.64),
        buttonBottom: Color.white.opacity(0.38),
        closeTop: Color.white.opacity(0.46),
        closeBottom: Color.white.opacity(0.24),
        buttonStrokeTop: Color.white.opacity(0.78),
        buttonStrokeBottom: Color.black.opacity(0.08),
        ringTop: Color.white.opacity(0.86),
        ringBottom: Color.black.opacity(0.16),
        blue: Color(red: 0 / 255, green: 106 / 255, blue: 255 / 255),
        pausedInk: Color.black.opacity(0.35)
    )

    static func of(_ scheme: ColorScheme) -> AwePalette { scheme == .light ? .light : .dark }
}

/// Awe 直播后台播放的实时活动：灵动岛与锁屏卡片
struct AweLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AweLiveActivityAttributes.self) { context in
            AweLockScreenView(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(.clear)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 7) {
                        AweSignalMark(paused: context.state.isPaused)
                        Text(context.state.isPaused ? "直播已暂停" : "直播后台播放中")
                            .font(.system(size: 11, weight: .semibold))
                            .tracking(0.4)
                            .foregroundStyle(.white.opacity(0.64))
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("AWE")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(1.5)
                        .foregroundStyle(.white.opacity(0.34))
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    AweIslandPanel(attributes: context.attributes, state: context.state)
                        .padding(.top, 3)
                }
            } compactLeading: {
                AweSignalMark(paused: context.state.isPaused)
                    .contentTransition(.identity)
            } compactTrailing: {
                AweCompactAvatar(attributes: context.attributes, paused: context.state.isPaused)
            } minimal: {
                AweSignalMark(paused: context.state.isPaused)
            }
            .keylineTint(.white.opacity(0.2))
        }
    }
}

/// 双向信号雷达标：静态显示，颜色为雷达蓝，暂停退成灰白
private struct AweSignalMark: View {
    let paused: Bool
    var blue: Color = aweBlue
    var pausedInk: Color = Color.white.opacity(0.34)

    var body: some View {
        Canvas { context, size in
            let color = paused ? pausedInk : blue
            let scale = min(size.width, size.height) / 24
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let dot = CGRect(x: center.x - 2.25 * scale, y: center.y - 2.25 * scale, width: 4.5 * scale, height: 4.5 * scale)
            context.fill(Path(ellipseIn: dot), with: .color(color))

            func drawArc(radius: CGFloat, half: CGFloat, width: CGFloat, opacity: Double) {
                let r = radius * scale
                for side in [-1.0, 1.0] {
                    var path = Path()
                    let steps = 16
                    for i in 0...steps {
                        let t = -half + 2 * half * CGFloat(i) / CGFloat(steps)
                        let p = CGPoint(x: center.x + CGFloat(side) * cos(t) * r, y: center.y + sin(t) * r)
                        if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                    }
                    context.stroke(path, with: .color(color.opacity(opacity)), style: StrokeStyle(lineWidth: width * scale, lineCap: .round, lineJoin: .round))
                }
            }
            drawArc(radius: 5.4, half: 0.782, width: 2.0, opacity: 1)
            drawArc(radius: 9.8, half: 0.785, width: 1.8, opacity: 0.45)
        }
        .frame(width: 16, height: 16)
        .fixedSize()
        .contentTransition(.identity)
        .accessibilityHidden(true)
    }
}

/// 紧凑态头像：固定 27×27，避免收进右侧副岛时布局被重新撑开
private struct AweCompactAvatar: View {
    let attributes: AweLiveActivityAttributes
    let paused: Bool

    var body: some View {
        AweAvatar(attributes: attributes, paused: paused, size: 24)
            .padding(1.5)
            .background(
                LinearGradient(
                    colors: [.white.opacity(0.32), .white.opacity(0.08)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: Circle()
            )
            .frame(width: 27, height: 27)
            .fixedSize()
            .contentTransition(.identity)
    }
}

/// 圆形头像：直接渲染随状态带来的主播头像小图
private struct AweAvatar: View {
    let attributes: AweLiveActivityAttributes
    let paused: Bool
    let size: CGFloat

    var body: some View {
        ZStack {
            if let data = attributes.avatarData, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
            } else {
                LinearGradient(
                    colors: [
                        Color(red: 96 / 255, green: 86 / 255, blue: 118 / 255),
                        Color(red: 48 / 255, green: 43 / 255, blue: 64 / 255),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .frame(width: size, height: size)
        .fixedSize()
        .clipShape(Circle())
        .contentTransition(.identity)
        .saturation(paused ? 0.55 : 1)
        .brightness(paused ? -0.08 : 0)
    }
}

private struct AweAvatarRing: View {
    let attributes: AweLiveActivityAttributes
    let state: AweLiveActivityAttributes.ContentState
    let size: CGFloat
    var ringTop: Color = Color.white.opacity(0.5)
    var ringBottom: Color = Color.white.opacity(0.14)

    var body: some View {
        AweAvatar(attributes: attributes, paused: state.isPaused, size: size)
            .padding(2)
            .overlay {
                Circle().strokeBorder(
                    LinearGradient(
                        colors: [ringTop, ringBottom],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.4
                )
            }
    }
}

private struct AweMeta: View {
    let attributes: AweLiveActivityAttributes
    let state: AweLiveActivityAttributes.ContentState
    var palette: AwePalette = .dark

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(attributes.hostName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(palette.ink)
                .lineLimit(1)
            Text(attributes.roomTitle.isEmpty ? "直播间" : attributes.roomTitle)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(state.isPaused ? palette.tertiary : palette.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AweControl: View {
    enum Kind { case toggle(Bool), close }
    let kind: Kind
    var palette: AwePalette = .dark

    private var label: String {
        switch kind {
        case .toggle(let paused): paused ? "播放" : "暂停"
        case .close: "关闭后台播放"
        }
    }

    private var symbol: String {
        switch kind {
        case .toggle(let paused): paused ? "play.fill" : "pause.fill"
        case .close: "xmark"
        }
    }

    var body: some View {
        Group {
            switch kind {
            case .toggle:
                Button(intent: AweLiveToggleIntent()) { face }
            case .close:
                Button(intent: AweLiveCloseIntent()) { face }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var face: some View {
        Image(systemName: symbol)
            .font(.system(size: kind.isClose ? 11 : 13, weight: .bold))
            .foregroundStyle(kind.isClose ? palette.secondary : palette.ink)
            .frame(width: 42, height: 42)
            .background {
                Circle().fill(
                    LinearGradient(
                        colors: kind.isClose ? [palette.closeTop, palette.closeBottom] : [palette.buttonTop, palette.buttonBottom],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            }
            .overlay {
                Circle().strokeBorder(
                    LinearGradient(
                        colors: [kind.isClose ? palette.strokeTop.opacity(0.55) : palette.buttonStrokeTop, kind.isClose ? palette.strokeBottom : palette.buttonStrokeBottom],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
            }
            .contentShape(.circle)
    }
}

private extension AweControl.Kind {
    var isClose: Bool {
        if case .close = self { return true }
        return false
    }
}

/// 展开态底部的一层玻璃操作区
private struct AweIslandPanel: View {
    let attributes: AweLiveActivityAttributes
    let state: AweLiveActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 11) {
            AweAvatarRing(attributes: attributes, state: state, size: 42)
            AweMeta(attributes: attributes, state: state)
            HStack(spacing: 8) {
                AweControl(kind: .toggle(state.isPaused))
                AweControl(kind: .close)
            }
        }
        .padding(.leading, 13)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.16), Color.white.opacity(0.055)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.24), Color.white.opacity(0.07)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        }
    }
}

/// 锁屏实时活动：一整块液态玻璃
private struct AweLockScreenView: View {
    let attributes: AweLiveActivityAttributes
    let state: AweLiveActivityAttributes.ContentState
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = AwePalette.of(colorScheme)
        VStack(spacing: 9) {
            HStack {
                HStack(spacing: 7) {
                    AweSignalMark(paused: state.isPaused, blue: palette.blue, pausedInk: palette.pausedInk)
                    Text(state.isPaused ? "直播已暂停" : "直播后台播放中")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(0.4)
                        .foregroundStyle(palette.secondary)
                }
                Spacer()
                Text("AWE")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.6)
                    .foregroundStyle(palette.tertiary)
            }
            .padding(.horizontal, 4)

            HStack(spacing: 11) {
                AweAvatarRing(attributes: attributes, state: state, size: 42, ringTop: palette.ringTop, ringBottom: palette.ringBottom)
                AweMeta(attributes: attributes, state: state, palette: palette)
                HStack(spacing: 8) {
                    AweControl(kind: .toggle(state.isPaused), palette: palette)
                    AweControl(kind: .close, palette: palette)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [palette.glassTop, palette.glassBottom],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
        .overlay {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [palette.strokeTop, palette.strokeBottom],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        }
    }
}
