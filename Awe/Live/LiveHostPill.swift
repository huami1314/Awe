// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI
import UIKit

enum LiveFollowState: Equatable {
    case unknown, available, sending(Date), confirmed(start: Date, finish: Date), followed

    var busy: Bool {
        switch self {
        case .sending, .confirmed: true
        default: false
        }
    }

    var succeeded: Bool {
        if case .confirmed = self { return true }
        return false
    }
}

/// 头像和关注键占固定空间，剩下的由昵称实际宽度决定。
struct LiveHostPill: View {
    let owner: Author
    let limit: CGFloat
    let canFollow: Bool
    let state: LiveFollowState
    let active: Bool
    let open: () -> Void
    let follow: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let showsButton = canFollow && state != .followed && !(state == .unknown && owner.isFollowed)
        let avatar: CGFloat = limit < 125 ? 30 : 34
        let space = max(0, limit - 10 - avatar - (showsButton ? 43 : 12))
        HStack(spacing: 0) {
            Button(action: open) {
                HStack(spacing: 6) {
                    Avatar(url: owner.avatar, size: avatar)
                    LiveHostName(name: owner.name, limit: space, hasButton: showsButton, active: active)
                }
                .padding(.leading, 4).padding(.trailing, showsButton ? 0 : 12)
                .frame(height: 44).contentShape(.rect)
            }
            .accessibilityLabel("\(owner.name)的主页")
            if showsButton {
                Button(action: follow) {
                    LiveFollowMark(state: state)
                        .frame(width: 43, height: 44).contentShape(.rect)
                }
                .allowsHitTesting(!state.busy)
                .accessibilityLabel(state.succeeded ? "已关注" : state.busy ? "正在关注" : "关注主播")
                .transition(reduceMotion ? .opacity : .scale(scale: 0.24).combined(with: .opacity))
            }
        }
        .buttonStyle(.plain)
        .glassEffect(.regular, in: .capsule)
        .sensoryFeedback(.success, trigger: state.succeeded) { _, confirmed in confirmed }
    }
}

private struct LiveHostName: View {
    let name: String
    let limit: CGFloat
    let hasButton: Bool
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date.now
    private static let font = UIFont.systemFont(ofSize: 12.4, weight: .semibold)

    var body: some View {
        let size = Self.font.pointSize
        let natural = (name as NSString).size(withAttributes: [.font: Self.font]).width
        let width = min(ceil(natural), limit)
        let overflow = natural - width
        let minor = overflow <= size * 2
        let fitsSmaller = !hasButton && minor && size * width >= 10.5 * natural
        Group {
            if overflow <= 0 || fitsSmaller || reduceMotion {
                Text(verbatim: name).lineLimit(1).minimumScaleFactor(10.5 / size)
            } else {
                scrolling(width: width, overflow: overflow, returns: hasButton && minor)
            }
        }
        .font(Font(Self.font))
        .frame(width: width, height: 22, alignment: .leading)
        .clipped()
        .onChange(of: name) { start = .now }
        .onChange(of: active) { if active { start = .now } }
    }

    /// 短距离两端停一下。长昵称连续排两份，关注键收起时仍从同一个字接着读。
    private func scrolling(width: CGFloat, overflow: CGFloat, returns: Bool) -> some View {
        let gap: CGFloat = 20
        let pitch = width + overflow + gap
        return TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !active)) { tick in
            let elapsed = max(0, tick.date.timeIntervalSince(start))
            let distance = returns ? bounce(elapsed, overflow: overflow) : max(0, elapsed - 0.85) * 25
            let shift = returns ? distance : distance.truncatingRemainder(dividingBy: pitch)
            let fade = min(5, width * 0.085)
            HStack(spacing: gap) {
                Text(verbatim: name)
                if !returns { Text(verbatim: name) }
            }
            .lineLimit(1).fixedSize()
            .offset(x: -shift)
            .frame(width: width, alignment: .leading)
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.black.opacity(max(0, 1 - distance / 4)), .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: fade)
                    Color.black
                    LinearGradient(colors: [.black, .black.opacity(returns ? max(0, 1 - (overflow - shift) / 4) : 0)], startPoint: .leading, endPoint: .trailing)
                        .frame(width: fade)
                }
            }
        }
    }

    private func bounce(_ elapsed: TimeInterval, overflow: CGFloat) -> CGFloat {
        let hold = 0.98, travel = max(0.88, overflow * 0.066)
        let half = hold + travel
        let time = elapsed.truncatingRemainder(dividingBy: 2 * half)
        let progress = max(0, (time.truncatingRemainder(dividingBy: half) - hold) / travel)
        let eased = progress * progress * (3 - 2 * progress)
        return overflow * (time < half ? eased : 1 - eased)
    }
}

private struct LiveFollowMark: View {
    let state: LiveFollowState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 和胶囊共用底色。灰光从半径 15 pt 开始，贴着圆周衰减。
    private var rim: some View {
        ZStack {
            Circle().fill(RadialGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: Color(white: 0.075).opacity(0.46), location: 0.38),
                .init(color: Color(white: 0.082).opacity(0.21), location: 0.66),
                .init(color: .clear, location: 1)
            ], center: .center, startRadius: 16, endRadius: 17.65))
            .offset(y: 0.52)
            Circle().fill(LinearGradient(stops: [
                .init(color: Color(white: 0.714).opacity(0.9), location: 0),
                .init(color: Color(white: 0.635).opacity(0.48), location: 0.22),
                .init(color: Color(white: 0.588).opacity(0.16), location: 0.49),
                .init(color: Color(white: 0.627).opacity(0.32), location: 0.74),
                .init(color: Color(white: 0.667).opacity(0.71), location: 1)
            ], startPoint: UnitPoint(x: 0.29, y: 0.047), endPoint: UnitPoint(x: 0.71, y: 0.953)))
            .frame(width: 33.72, height: 33.72)
            .mask {
                RadialGradient(stops: [
                    .init(color: .clear, location: 0.891),
                    .init(color: .white.opacity(0.18), location: 0.938),
                    .init(color: .white.opacity(0.74), location: 0.968),
                    .init(color: .white, location: 0.981),
                    .init(color: .clear, location: 1)
                ], center: .center, startRadius: 0, endRadius: 16.86)
            }
        }
        .frame(width: 35.3, height: 35.3)
    }

    var body: some View {
        TimelineView(.animation(paused: !state.busy || reduceMotion)) { tick in
            ZStack {
                rim
                switch state {
                case .sending(let since):
                    let elapsed = max(0, tick.date.timeIntervalSince(since))
                    let turn = reduceMotion ? 1 : min(1, max(0, (elapsed - 0.06) / 0.145))
                    plus.opacity(1 - turn).rotationEffect(.degrees(45 * turn)).scaleEffect(1 - 0.63 * turn)
                    Circle().trim(from: 0, to: 0.76 * turn)
                        .stroke(.white, style: StrokeStyle(lineWidth: 1.45, lineCap: .round))
                        .rotationEffect(rotation(after: elapsed))
                        .frame(width: 22, height: 22)
                case .confirmed(let start, let since):
                    let elapsed = max(0, tick.date.timeIntervalSince(since))
                    let draw = reduceMotion ? 1 : min(1, max(0, (elapsed - 0.045) / 0.22))
                    let green = Color(red: 0.34, green: 0.92, blue: 0.54)
                    Circle().trim(from: 0, to: reduceMotion ? 1 : 0.76 + 0.24 * min(1, elapsed / 0.18))
                        .stroke(green, style: StrokeStyle(lineWidth: 1.45, lineCap: .round))
                        .rotationEffect(rotation(after: since.timeIntervalSince(start))).frame(width: 22, height: 22)
                    Path { p in
                        p.move(to: CGPoint(x: 0.8, y: 5.1))
                        p.addLine(to: CGPoint(x: 4.58, y: 8.88))
                        p.addLine(to: CGPoint(x: 11.86, y: 0.92))
                    }
                    .trim(from: 0, to: draw)
                    .stroke(LinearGradient(colors: [Color(red: 0.63, green: 1, blue: 0.73), green], startPoint: .top, endPoint: .bottom),
                            style: StrokeStyle(lineWidth: 2.1, lineCap: .round, lineJoin: .round))
                    .frame(width: 12, height: 10)
                default: plus
                }
            }
            .scaleEffect(scale(at: tick.date))
        }
    }

    private var plus: some View {
        Image(systemName: "plus").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
    }

    private func rotation(after elapsed: TimeInterval) -> Angle {
        .degrees(reduceMotion ? -90 : -205 + 360 * elapsed)
    }

    private func scale(at now: Date) -> CGFloat {
        guard !reduceMotion else { return 1 }
        switch state {
        case .sending(let since):
            let t = min(1, max(0, now.timeIntervalSince(since) / 0.25))
            return 1 - 0.11 * sin(.pi * t)
        case .confirmed(_, let since):
            let t = min(1, max(0, (now.timeIntervalSince(since) - 0.073) / 0.285))
            return 1 + 0.082 * sin(.pi * t)
        default: return 1
        }
    }
}
