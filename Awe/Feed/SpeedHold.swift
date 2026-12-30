// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI

enum CopySpot: String { case caption, avatar, name }

struct CopyFrames: PreferenceKey {
    static var defaultValue: [CopySpot: CGRect] { [:] }
    static func reduce(value: inout [CopySpot: CGRect], nextValue: () -> [CopySpot: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    func copySpot(_ spot: CopySpot) -> some View {
        background {
            GeometryReader { g in
                Color.clear.preference(key: CopyFrames.self, value: [spot: g.frame(in: .named("watch"))])
            }.allowsHitTesting(false)
        }
    }
}

struct SpeedHold: UIGestureRecognizerRepresentable {
    let pool: PlayerPool
    @Binding var locks: Bool
    let size: CGSize
    let wheelOnly: Bool
    let wheel: WheelHold
    let copyAt: (CGPoint) -> Bool
    let allows: () -> Bool

    final class Coordinator {
        enum Mode { case none, pending, speed, wheel }
        var mode = Mode.none
        var origin = CGPoint.zero
        var rules = HoldRules()
        var region: HoldAction?
        var timer: Task<Void, Never>?
        let hit = UIImpactFeedbackGenerator(style: .medium), tick = UISelectionFeedbackGenerator()
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let g = UILongPressGestureRecognizer()
        g.minimumPressDuration = 0.30
        return g
    }

    private func rules() -> HoldRules {
        let d = UserDefaults.standard
        let vertical = d.bool(forKey: "hold.vertical")
        func read(_ key: String, _ fallback: HoldAction) -> HoldAction {
            d.string(forKey: "hold." + key).flatMap(HoldAction.init(rawValue:)) ?? fallback
        }
        return HoldRules(split: d.bool(forKey: "hold.split"), vertical: vertical,
                         first: vertical ? read("top", .wheel) : read("left", .speed),
                         second: vertical ? read("bottom", .speed) : read("right", .wheel),
                         tenths: d.object(forKey: "hold.tenths") as? Int ?? 15,
                         points: d.object(forKey: "hold.points") as? Int ?? 34)
    }

    func handleUIGestureRecognizerAction(_ g: UILongPressGestureRecognizer, context: Context) {
        let c = context.coordinator, at = context.converter.localLocation
        switch g.state {
        case .began:
            c.timer?.cancel()
            c.mode = .none
            guard allows(), !copyAt(at) else { return }
            c.origin = at
            c.rules = rules()
            c.region = wheelOnly ? .wheel : c.rules.region(at, size: size)
            if c.region == .wheel {
                c.mode = .wheel
                wheel.began(at, c.rules.split)
                return
            }
            c.mode = .pending
            if c.region == nil { wheel.began(at, false) }
            let delay = Double(c.rules.tenths) / 10 - g.minimumPressDuration
            c.timer = Task { @MainActor [weak c, weak g] in
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard let c, let g, g.state == .began || g.state == .changed,
                      c.mode == .pending, allows() else { return }
                if c.region == nil { wheel.cancelled(); wheel.ended() }
                c.mode = .speed
                locks = false
                pool.boost = 2
                if pool.clock.isPaused { pool.resume() }
                c.hit.prepare()
                c.tick.prepare()
            }
        case .changed:
            if c.mode == .pending, c.region == nil, c.rules.direction(from: c.origin, to: at) != nil {
                c.timer?.cancel()
                c.mode = .wheel
            }
            switch c.mode {
            case .wheel: wheel.moved(c.rules.direction(from: c.origin, to: at))
            case .speed:
                if c.origin.y - at.y >= CGFloat(c.rules.points), !locks {
                    locks = true
                    c.hit.impactOccurred(intensity: 0.7)
                }
                guard !locks else { return }
                let steps = Float(((at.x - c.origin.x) / 34).rounded(.towardZero))
                let speed = min(max(2 + steps * 0.25, 0.25), 3)
                if speed != pool.boost { pool.boost = speed; c.tick.selectionChanged() }
            default: break
            }
        case .ended, .cancelled, .failed:
            c.timer?.cancel()
            c.timer = nil
            switch c.mode {
            case .pending:
                if c.region == nil { wheel.cancelled(); wheel.ended() }
            case .wheel:
                if g.state != .ended { wheel.cancelled() }
                wheel.ended()
            case .speed:
                if g.state == .ended, locks, let b = pool.boost { pool.rate = b }
                pool.boost = nil
                locks = false
                c.hit.impactOccurred()
            default: break
            }
            c.mode = .none
        default: break
        }
    }
}

/// 轮盘手势的回调：按下在哪、手指移到哪、松手
struct WheelHold {
    var began: (CGPoint, Bool) -> Void = { _, _ in }
    var moved: (Int?) -> Void = { _ in }
    var ended: () -> Void = {}
    var cancelled: () -> Void = {}
}

extension Float {
    /// 2× / 1.25×
    var speed: String { "\(Double(self).formatted(.number.precision(.fractionLength(0...2))))×" }
}

/// 按住时的提示，平时就在玻璃条里；面板开着、玻璃条收起来的时候单独浮在画面上
struct SpeedLabel: View {
    let speed: Float
    let locks: Bool
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: locks ? "lock.fill" : "forward.fill").font(.footnote).contentTransition(.symbolEffect(.replace))
                .frame(width: 20)
            Text(speed.speed).font(.title3.weight(.semibold)).monospacedDigit().contentTransition(.numericText(value: Double(speed)))
            Text(locks ? "松手后保持" : "左右换挡，上滑锁定").font(.footnote).foregroundStyle(.white.opacity(0.65)).contentTransition(.opacity)
        }
        .foregroundStyle(.white)
        .animation(.snappy(duration: 0.18), value: speed)
        .animation(.snappy(duration: 0.18), value: locks)
        .accessibilityElement(children: .combine)
    }
}
