// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI

struct LiveAudiencePanel: View {
    let chat: LiveChat
    let count: String
    @Binding var position: ScrollPosition
    let open: (Author) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var people: [Author]?
    @State private var error: String?
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("在线观众").font(.headline)
                Text(count).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .overlay(alignment: .trailing) {
                Button("关闭", systemImage: "xmark") { dismiss() }
                    .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle).padding(.trailing, 14)
            }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.top, 14)
        .contentShape(.rect)
        .gesture(AudienceDismiss { dismiss() })
        .task(id: attempt) {
            error = nil
            do { people = try await chat.audience() }
            catch is CancellationError { }
            catch let issue as AweError { self.error = issue.localizedDescription }
            catch { self.error = "请检查网络后重试" }
        }
    }

    @ViewBuilder private var content: some View {
        if let error {
            ContentUnavailableView { Label("无法加载观众", systemImage: "wifi.exclamationmark") } description: {
                Text(error)
            } actions: { Button("重新加载") { attempt += 1 }.buttonStyle(.glass) }
        } else if let people {
            if let reason = chat.audiencePrivacy {
                ContentUnavailableView { Label(reason == .host ? "主播已开启观众隐私保护" : "本场观众信息已隐藏", systemImage: "lock") } description: {
                    Text("本场直播暂不展示观众列表")
                } actions: { Button("知道了") { dismiss() }.buttonStyle(.glass) }
            } else if people.isEmpty {
                ContentUnavailableView("暂无可见观众", systemImage: "person.2")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(people) { person in
                            Button { open(person) } label: {
                                HStack(spacing: 12) {
                                    Avatar(url: person.avatar, size: 36)
                                    Text(person.name).font(.subheadline).lineLimit(1)
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 20).padding(.vertical, 9).contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollPosition($position)
                .scrollEdgeEffectStyle(.soft, for: .all)
            }
        } else { ProgressView() }
    }
}

/// 从名单中间也可以右滑收起。竖向手势全部交给系统列表和面板。
private struct AudienceDismiss: UIGestureRecognizerRepresentable {
    let close: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer else { return false }
            let v = pan.velocity(in: pan.view)
            return v.x > abs(v.y) * 1.25
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        guard pan.state == .ended else { return }
        let dx = pan.translation(in: pan.view).x
        if dx > 70 || (dx > 32 && pan.velocity(in: pan.view).x > 550) { close() }
    }
}
