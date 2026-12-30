// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI

/// 搜索：没输入时是历史记录、猜你想搜和热榜，输入时出联想词，提交后看作品和用户
struct SearchScreen: View {
    enum Scope: Hashable { case all, posts, users }
    var initialTopic: String? = nil
    @State private var openedTopic = false
    @Environment(AweClient.self) private var client
    @Environment(Router.self) private var router
    @State private var text = ""
    @State private var submitted: String?
    @State private var scope: Scope = .all
    @State private var hints: [String] = []
    @State private var posts: Paged<Post>?
    @State private var users: Paged<Author>?
    @State private var keyboard = SearchKeyboard()
    /// 返回键在右边那一竖条里（Duo 外屏、内屏横着），搜索框自己占顶上一行；否则和返回键同一行
    @State private var hasSideStrip = false

    var body: some View {
        VStack(spacing: 0) {
            if submitted != nil { results } else if text.isEmpty { SearchHome(guesses: Bindable(router).guesses, search: submit, open: submit, keyboard: keyboard) } else { hintList }
        }
        // 固定容器只在退出页面时收键盘，首页与联想词互换时不中断输入。
        .onDisappear { keyboard.dismiss() }
        .navigationTitle("搜索")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(removing: hasSideStrip ? .title : nil)
        .toolbar {
            if !hasSideStrip {
                ToolbarItem(placement: .principal) { field.frame(minWidth: 200, idealWidth: 640, maxWidth: .infinity) }
            }
        }
        .safeAreaBar(edge: .top) { if hasSideStrip { field.padding(.horizontal, 16).padding(.bottom, 6) } }
        .onGeometryChange(for: Bool.self) { $0.safeAreaInsets.trailing > 40 } action: { hasSideStrip = $0 }
        .task(id: client.session) {
            guard !openedTopic, let topic = initialTopic, client.session != .unknown else { return }
            if client.session == .guest { text = topic; router.showsLogin = true; return }
            openedTopic = true
            submit(topic)
        }
        .onChange(of: text) { _, t in if t != submitted { submitted = nil } }
        .task(id: text) {
            guard !text.isEmpty, submitted == nil else { hints = []; return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let r = await client.suggestions(text)
            if !Task.isCancelled { hints = r }
        }
    }

    private var field: some View {
        SearchField(text: $text, hint: router.guesses.first?.word ?? "搜索作品和用户", keyboard: keyboard) {
            submit(text.isEmpty ? router.guesses.first?.word ?? "" : text)
        }
    }

    private var hintList: some View {
        List(hints, id: \.self) { h in
            Button { submit(h) } label: {
                Label(h, systemImage: "magnifyingglass")
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .padding(.horizontal, 16)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .modifier(SearchPull(keyboard: keyboard))
    }

    @ViewBuilder private var results: some View {
        VStack(spacing: 0) {
            HStack(spacing: 20) {
                TextTab(title: "综合", isOn: scope == .all, font: .headline) { scope = .all }
                TextTab(title: "作品", isOn: scope == .posts, font: .headline) { scope = .posts }
                TextTab(title: "用户", isOn: scope == .users, font: .headline) { scope = .users }
                Spacer()
                if scope != .users, let posts, posts.items.contains(where: Listener.fits) {
                    Button { router.listen(posts.feed(from: 0, name: submitted ?? "")) } label: {
                        Label("听", systemImage: "headphones").font(.subheadline.weight(.medium)).labelIconToTitleSpacing(5).frame(height: 40).contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityLabel("听这些结果").transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            if scope != .users, let posts {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if scope == .all { overview }
                        PostGrid(list: posts, style: .cards, emptyText: "没有找到相关作品", name: submitted ?? "")
                    }
                }
                .modifier(SearchPull(keyboard: keyboard))
                .id(submitted)
                .task(id: ObjectIdentifier(posts)) {
                    if !posts.hasLoaded { await posts.loadMore() }
                }
            } else if let users {
                List(users.items) { a in
                    NavigationLink(value: Route.author(a)) {
                        HStack(spacing: 12) { Avatar(url: a.avatar, size: 44); Text(a.name) }
                    }
                    .listRowBackground(Color.clear)
                    .onAppear { if a.id == users.items.last?.id { Task { await users.loadMore() } } }
                }
                .listStyle(.plain)
                .modifier(SearchPull(keyboard: keyboard))
                .overlay {
                    if users.items.isEmpty {
                        if let e = users.error { ContentUnavailableView("无法搜索", systemImage: "magnifyingglass", description: Text(e.localizedDescription)) }
                        else if users.hasLoaded, !users.isLoading { ContentUnavailableView("没有找到相关用户", systemImage: "person") }
                        else { ProgressView() }
                    }
                }

            }
        }
        .task(id: users.map { ObjectIdentifier($0) }) {
            guard let users, client.session == .signedIn, !users.hasLoaded else { return }
            await users.loadMore()
        }
    }

    @ViewBuilder private var overview: some View {
        let q = (submitted ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "#＃ "))
        if !q.isEmpty, let hot = router.searchHotTopics.first(where: { $0.title.localizedCaseInsensitiveContains(q) }) {
            Button { submit(hot) } label: {
                HStack(spacing: 8) {
                    Label("热榜", systemImage: "flame.fill").foregroundStyle(.orange)
                    Text(hot.title).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }
                .contentFont(14, fallback: .subheadline).padding(12)
                .background(.primary.opacity(0.05), in: .rect(cornerRadius: 14))
            }.buttonStyle(.plain).padding(.horizontal, 12).padding(.vertical, 6)
        }
        if let users, !users.items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("相关用户").contentFont(16, fallback: .headline)
                    Spacer()
                    Button("更多用户") { scope = .users }.font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(users.items.prefix(3)) { author in
                    NavigationLink(value: Route.author(author)) {
                        HStack(spacing: 12) {
                            Avatar(url: author.avatar, size: 44)
                            Text(author.name).lineLimit(1).contentFont(16, fallback: .body)
                            Spacer()
                            Text("主页").font(.caption.weight(.medium)).padding(.horizontal, 12)
                                .frame(height: 30).background(.primary.opacity(0.07), in: .capsule)
                        }.contentShape(.rect)
                    }.buttonStyle(.plain)
                }
            }
            .padding(14).background(.primary.opacity(0.045), in: .rect(cornerRadius: 18))
            .padding(.horizontal, 10).padding(.vertical, 8)
        }
    }

    private func submit(_ t: String) {
        let q = t.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        // 抖音的搜索接口不给游客用
        guard client.session == .signedIn else { router.say("请先登录"); router.showsLogin = true; return }
        show(q, Paged { try await AweClient.shared.searchPosts(q, $0) })
    }

    /// 点热榜就是搜这个词。没登录搜不了，先放这条热点自己的视频
    private func submit(_ topic: HotTopic) {
        guard client.session != .signedIn else { submit(topic.title); return }
        show(topic.title, Paged { try await AweClient.shared.posts(on: topic, $0) })
    }

    private func show(_ q: String, _ found: Paged<Post>) {
        posts = found
        users = Paged { try await AweClient.shared.searchUsers(q, $0) }
        scope = client.session == .signedIn ? .all : .posts
        SearchHistory.shared.add(q)
        text = q
        submitted = q
        keyboard.dismiss()
    }
}

/// 只响应用户从列表顶部向下拉，忽略回弹和内容更新造成的偏移。
struct SearchPull: ViewModifier {
    let keyboard: SearchKeyboard
    @State private var distance: CGFloat = 0
    @State private var dragging = false
    @State private var startOffset: CGFloat?
    @State private var startedEditing = false
    @State private var handled = false
    private let threshold: CGFloat = 72
    private var ready: Bool { distance >= threshold }

    private func updatePull(_ offset: CGFloat) {
        guard dragging, !handled else { return }
        if startedEditing {
            // 只在手指持续向上滚动时收起。回弹、横滑和轻触都不触发。
            if let startOffset, offset - startOffset >= 24 {
                handled = true
                keyboard.dismissAfterSwipe()
            }
        } else {
            distance = min(max(0, -offset), threshold)
        }
    }

    func body(content: Content) -> some View {
        content
            .scrollBounceBehavior(.always, axes: .vertical)
            .onScrollGeometryChange(for: CGFloat.self) { geo in
                geo.contentOffset.y + geo.contentInsets.top
            } action: { _, offset in
                updatePull(offset)
            }
            .scrollDismissesKeyboard(.never)
            .onScrollPhaseChange { old, phase, context in
                let geo = context.geometry
                let offset = geo.contentOffset.y + geo.contentInsets.top
                if phase == .tracking {
                    dragging = false
                    distance = 0
                    startOffset = offset
                } else if phase == .interacting {
                    if startOffset == nil { startOffset = offset }
                    startedEditing = keyboard.isEditing
                    handled = false
                    dragging = true
                    updatePull(offset)
                } else {
                    // 以松手前最后一次拖动为准，回弹不参与判定。
                    let open = old == .interacting && dragging && !startedEditing && ready
                    dragging = false
                    startOffset = nil
                    distance = 0
                    if open { keyboard.focus() }
                }
            }
            .overlay(alignment: .top) {
                if distance > 3 {
                    VStack(spacing: 4) {
                        ZStack {
                            Circle().stroke(.secondary.opacity(0.2), lineWidth: 2.5)
                            Circle().trim(from: 0, to: distance / threshold)
                                .stroke(style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Image(systemName: ready ? "checkmark" : "keyboard").font(.caption.bold())
                        }.frame(width: 29, height: 29)
                        Text(ready ? "松开唤起键盘" : "下拉搜索").font(.caption2.weight(.medium))
                    }
                    .opacity(min(1, distance / 48)).offset(y: max(0, (distance - 48) / 2))
                    .allowsHitTesting(false)
                }
            }
            .sensoryFeedback(.selection, trigger: ready) { _, on in on }
    }
}
