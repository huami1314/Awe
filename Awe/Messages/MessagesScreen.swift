// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI

/// 消息：会话列表，互动消息和陌生人消息各占一行放在最上面
struct MessagesScreen: View {
    @Environment(AweClient.self) private var client
    @Environment(Router.self) private var router

    @State private var revealed: String?
    @State private var pinning: String?
    @State private var moving: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func pin(_ c: Conversation) {
        guard pinning == nil else { return }
        pinning = c.id
        withAnimation(.smooth(duration: 0.15)) { revealed = nil }
        Task { @MainActor in
            do {
                try await Inbox.shared.setPinned(c, !c.isPinned) {
                    guard !reduceMotion else { return }
                    // 先收掉原位置，再从排序后的唯一位置展开，同一帧不显示两份会话。
                    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                        withAnimation(.smooth(duration: 0.18), completionCriteria: .removed) {
                            moving = c.id
                        } completion: { done.resume() }
                    }
                }
            } catch { router.handle(error) }
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.22), completionCriteria: .removed) {
                moving = nil
            } completion: { pinning = nil }
        }
    }

    var body: some View {
        let inbox = Inbox.shared
        Group {
            if client.session == .guest {
                ContentUnavailableView { Label("未登录", systemImage: "bubble.left.and.bubble.right") } actions: {
                    Button("登录") { router.showsLogin = true }.buttonStyle(.glass)
                }
            } else {
                List {
                    entry("互动消息", "heart", router.unread) { router.open(.notices) }
                    if !inbox.strangers.isEmpty { entry("陌生人消息", "person.crop.circle.badge.questionmark", inbox.strangerUnread) { router.open(.strangers) } }
                    let rows = inbox.conversations.filter { $0.id != moving }
                    let lastPinned = rows.last(where: \.isPinned)?.id
                    ForEach(rows, id: \.id) { c in
                        ConversationRow(conversation: c,
                                        pinnedEdge: c.isPinned ? (c.id == rows.first?.id, c.id == lastPinned) : nil,
                                        revealed: $revealed, busy: pinning == c.id,
                                        onPin: pinning == nil ? pin : nil)
                    }
                    if inbox.conversations.isEmpty { state.frame(maxWidth: .infinity).padding(.vertical, 60).listRowSeparator(.hidden).listRowBackground(Color.clear) }
                }
                .listStyle(.plain)
                .onScrollPhaseChange { _, phase in
                    if phase == .interacting { revealed = nil }
                }
                .refreshable { await reload(0) }
            }
        }
        .navigationTitle("消息")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(client.generation)|\(client.session)") {
            await router.countNotices()
            // 停在这一页时隔一会儿看一次新消息，离开就停
            while !Task.isCancelled {
                await reload(8)
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    private func reload(_ interval: Double) async {
        async let a: Void = Inbox.shared.refresh(minInterval: interval)
        async let b: Void = Inbox.shared.refreshStrangers()
        _ = await (a, b)
    }

    @ViewBuilder private var state: some View {
        if let e = Inbox.shared.error {
            ContentUnavailableView { Label("无法加载", systemImage: "wifi.exclamationmark") } description: { Text(e) } actions: {
                Button("重试") { Task { await reload(0) } }.buttonStyle(.glass)
            }
        } else if Inbox.shared.hasLoaded { ContentUnavailableView("暂无私信", systemImage: "bubble") } else { ProgressView() }
    }

    private func entry(_ title: String, _ symbol: String, _ count: Int, _ open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 21, weight: .medium)).frame(width: 52, height: 52).background(.primary.opacity(0.08), in: .circle)
                Text(title).contentFont(17, fallback: .body)
                Spacer(minLength: 0)
                UnreadDot(count: count)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowSeparator(.hidden)
        .listRowInsets(.init(top: 11, leading: 20, bottom: 11, trailing: 20))
        .listRowBackground(Color.clear)
    }
}

/// 陌生人发来的，回复之后会进到普通会话里
struct StrangersScreen: View {
    var body: some View {
        List(Inbox.shared.strangers) { ConversationRow(conversation: $0) }
            .listStyle(.plain)
            .navigationTitle("陌生人消息")
            .navigationBarTitleDisplayMode(.inline)
            .overlay { if Inbox.shared.strangers.isEmpty { ContentUnavailableView("暂无消息", systemImage: "bubble") } }
            .refreshable { await Inbox.shared.refreshStrangers() }
    }
}

/// 名字后面的火花：图标和天数，没续上的是灰的
struct StreakBadge: View {
    let streak: Streak
    @State private var image: UIImage?
    var body: some View {
        HStack(spacing: 3) {
            Group {
                if let image = image ?? streak.icon.flatMap({ ImageStore.shared.cached($0, pixels: 121) }) { Image(uiImage: image).resizable().scaledToFit() }
                else { Color.clear }
            }
            .frame(width: 17, height: 19)
            Text(streak.text).contentFont(15, fallback: .subheadline).monospacedDigit().lineLimit(1)
                .foregroundStyle(streak.color.map { Color(uiColor: UIColor(red: CGFloat($0 >> 16 & 255) / 255, green: CGFloat($0 >> 8 & 255) / 255, blue: CGFloat($0 & 255) / 255, alpha: 1)) } ?? .secondary)
        }
        .fixedSize()
        .task(id: streak.icon) { if let u = streak.icon { image = await ImageStore.shared.image(u, pixels: 121) } }
        .accessibilityElement(children: .ignore).accessibilityLabel("火花 \(streak.text)")
    }
}

private struct UnreadDot: View {
    let count: Int
    var isQuiet = false
    var body: some View {
        if count > 0 {
            if isQuiet { Circle().fill(.secondary).frame(width: 8, height: 8) } else {
                Text(count > 99 ? "99+" : "\(count)")
                    .contentFont(11, fallback: .caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18)
                    .background(Color.brand, in: .capsule)
            }
        }
    }
}

private struct ConversationRow: View {
    let conversation: Conversation
    /// 在置顶那一块里的位置：是不是第一行、最后一行。nil 是普通会话
    var pinnedEdge: (first: Bool, last: Bool)?
    @Binding var revealed: String?
    var busy: Bool
    var onPin: ((Conversation) -> Void)?
    @State private var dragOffset: CGFloat?
    private let actionWidth: CGFloat = 86

    init(conversation: Conversation, pinnedEdge: (first: Bool, last: Bool)? = nil,
         revealed: Binding<String?> = .constant(nil), busy: Bool = false, onPin: ((Conversation) -> Void)? = nil) {
        self.conversation = conversation
        self.pinnedEdge = pinnedEdge
        self._revealed = revealed
        self.busy = busy
        self.onPin = onPin
    }

    @Environment(Router.self) private var router
    @State private var asksDelete = false

    var body: some View {
        let c = conversation
        let offset = dragOffset ?? (revealed == c.id ? actionWidth : 0)
        ZStack(alignment: .leading) {
            if !c.isStranger, let onPin {
                Button {
                    onPin(c)
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: c.isPinned ? "pin.slash.fill" : "pin.fill")
                        Text(c.isPinned ? "取消置顶" : "置顶").contentFont(13, fallback: .caption)
                    }
                    .foregroundStyle(.white)
                    .frame(width: actionWidth - 8, height: 52)
                    .background(Color.gray, in: .rect(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .frame(width: max(0, offset - 4), alignment: .leading)
                .clipped()
                .allowsHitTesting(revealed == c.id && dragOffset == nil)
                .accessibilityHidden(revealed != c.id)
            }
            Button {
                if revealed != nil { withAnimation(.smooth(duration: 0.18)) { revealed = nil } }
                else if dragOffset == nil { router.open(.chat(c)) }
            } label: {
                HStack(spacing: 12) {
                    Avatar(url: c.avatar, size: 52)
                        .overlay { if busy { ProgressView().padding(6).background(.regularMaterial, in: .circle) } }
                        .padding(5).contentShape(.rect)
                        .gesture(AvatarPin(enabled: onPin != nil && !c.isStranger && revealed != c.id) { distance, ended in
                            if ended {
                                withAnimation(.smooth(duration: 0.18)) {
                                    revealed = distance >= 38 ? c.id : nil
                                    dragOffset = nil
                                }
                            } else {
                                if revealed != nil { revealed = nil }
                                dragOffset = min(actionWidth, max(0, distance))
                            }
                        })
                        .padding(-5)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(c.name).contentFont(17, fallback: .body).lineLimit(1)
                            if let s = c.streak { StreakBadge(streak: s).layoutPriority(1) }
                            if c.isMuted { Image(systemName: "bell.slash.fill").font(.caption2).foregroundStyle(.tertiary) }
                            Spacer(minLength: 0)
                            if let d = c.date { Text(d.relative).contentFont(12, fallback: .caption).foregroundStyle(.secondary) }
                        }
                        HStack(spacing: 6) {
                            RichText(c.preview, size: 17).contentFont(15, fallback: .subheadline).foregroundStyle(.secondary).lineLimit(1)
                            Spacer(minLength: 0)
                            UnreadDot(count: c.unread, isQuiet: c.isMuted)
                        }
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .offset(x: offset)
        }
        .clipped()
        .onDisappear {
            dragOffset = nil
            if revealed == c.id { revealed = nil }
        }
        .listRowSeparator(.hidden)
        .listRowInsets(.init(top: 11, leading: 20, bottom: 11, trailing: 20))
        .listRowBackground(pinnedBackground)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("删除", systemImage: "trash") { asksDelete = true }.tint(.red)
            if !c.isStranger {
                Button(c.isMuted ? "取消免打扰" : "免打扰", systemImage: c.isMuted ? "bell" : "bell.slash") { act { try await Inbox.shared.setMuted(c, !c.isMuted) } }.tint(.gray)
            }
        }
        .confirmationDialog("删除会话？", isPresented: $asksDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) { act { try await Inbox.shared.delete(c) } }
        }
    }

    @ViewBuilder private var pinnedBackground: some View {
        if let edge = pinnedEdge {
            let r: CGFloat = 20
            UnevenRoundedRectangle(topLeadingRadius: edge.first ? r : 0, bottomLeadingRadius: edge.last ? r : 0,
                                   bottomTrailingRadius: edge.last ? r : 0, topTrailingRadius: edge.first ? r : 0)
                .fill(.primary.opacity(0.06)).padding(.horizontal, 8)
        } else { Color.clear }
    }

    private func act(_ body: @escaping () async throws -> Void) {
        Task { do { try await body() } catch { router.handle(error) } }
    }
}

private struct AvatarPin: UIGestureRecognizerRepresentable {
    let enabled: Bool
    let action: (CGFloat, Bool) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer else { return false }
            let v = pan.velocity(in: pan.view)
            return v.x > abs(v.y) * 1.6
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && !(other is UIScreenEdgePanGestureRecognizer)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer()
        g.maximumNumberOfTouches = 1
        g.delegate = context.coordinator
        g.isEnabled = enabled
        return g
    }
    func updateUIGestureRecognizer(_ g: UIPanGestureRecognizer, context: Context) {
        g.isEnabled = enabled
    }
    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        let p = g.translation(in: g.view?.window)
        switch g.state {
        case .began, .changed: action(p.x, false)
        case .ended: action(p.x > abs(p.y) * 1.5 ? p.x : 0, true)
        case .failed, .cancelled: action(0, true)
        default: break
        }
    }
}
