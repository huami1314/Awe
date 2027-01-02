// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI

/// 搜索：没输入时是历史记录、猜你想搜和热榜，输入时出联想词，提交后看作品和用户
struct SearchScreen: View {
    enum Scope: Hashable { case all, posts, users }
    @Environment(AweClient.self) private var client
    @Environment(Router.self) private var router
    @State private var text = ""
    @State private var submitted: String?
    @State private var scope: Scope = .all
    @State private var hints: [String] = []
    @State private var generalPosts: Paged<Post>?
    @State private var videoPosts: Paged<Post>?
    @State private var users: Paged<Author>?
    @State private var overview = SearchOverview()
    @State private var hotTopic: HotTopic?
    @State private var configuredGeneration = 0
    private var activePosts: Paged<Post>? { scope == .all ? generalPosts : videoPosts }
    @FocusState private var isTyping: Bool
    /// 返回键在右边那一竖条里（Duo 外屏、内屏横着），搜索框自己占顶上一行；否则和返回键同一行
    @State private var hasSideStrip = false

    var body: some View {
        Group {
            if submitted != nil { results } else if text.isEmpty { SearchHome(guesses: Bindable(router).guesses, search: submit, open: submit) } else { hintList }
        }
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
        .onChange(of: text) { _, t in if t != submitted { submitted = nil; hints = [] } }
        .task(id: text) {
            let query = text
            guard !query.isEmpty, submitted == nil else { hints = []; return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let r = await client.suggestions(query)
            if !Task.isCancelled, query == text, submitted == nil { hints = r }
        }
    }

    private var field: some View {
        SearchField(text: $text, hint: router.guesses.first?.word ?? "搜索作品和用户", isFocused: $isTyping) {
            submit(text.isEmpty ? router.guesses.first?.word ?? "" : text)
        }
    }

    private var hintList: some View {
        List(hints, id: \.self) { h in
            Button { submit(h) } label: { Label(h, systemImage: "magnifyingglass").contentShape(.rect) }.buttonStyle(.plain).listRowBackground(Color.clear)
        }
        .listStyle(.plain)
    }

    @ViewBuilder private var results: some View {
        VStack(spacing: 0) {
            HStack(spacing: 20) {
                TextTab(title: "综合", isOn: scope == .all, font: .headline) { scope = .all }
                TextTab(title: "作品", isOn: scope == .posts, font: .headline) { scope = .posts }
                TextTab(title: "用户", isOn: scope == .users, font: .headline) { scope = .users }
                Spacer()
                if configuredGeneration == client.generation, scope != .users, let posts = activePosts, posts.items.contains(where: Listener.fits) {
                    Button { router.listen(posts.feed(from: 0, name: submitted ?? "")) } label: {
                        Label("听", systemImage: "headphones").font(.subheadline.weight(.medium)).labelIconToTitleSpacing(5).frame(height: 40).contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityLabel("听这些结果").transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            if configuredGeneration != client.generation {
                ProgressView()
            } else if client.session != .signedIn, !(scope == .posts && hotTopic != nil) {
                loginForSearch
            } else if scope != .users, let posts = activePosts {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if scope == .all { overviewHeader }
                        PostGrid(list: posts, style: .cards, emptyText: posts.hasMore ? "本页没有相关作品" : "没有找到相关作品", name: submitted ?? "")
                        if posts.hasLoaded, posts.hasMore, !posts.isLoading, posts.error == nil {
                            Button("继续查找作品") { Task { await posts.loadMore() } }
                                .buttonStyle(.glass).frame(maxWidth: .infinity).padding(.bottom, 16)
                        } else if !posts.items.isEmpty, posts.hasMore, !posts.isLoading, posts.error != nil {
                            Button("重试") { Task { await posts.retry() } }
                                .buttonStyle(.glass).frame(maxWidth: .infinity).padding(.bottom, 16)
                        }
                    }
                }
                .id(ObjectIdentifier(posts))
                .task(id: ObjectIdentifier(posts)) { if !posts.hasLoaded { await posts.loadMore() } }
            } else if let users {
                List {
                    ForEach(users.items) { a in
                        NavigationLink(value: Route.author(a)) {
                            HStack(spacing: 12) { Avatar(url: a.avatar, size: 44); Text(a.name) }
                        }
                        .listRowBackground(Color.clear)
                        .onAppear { if a.id == users.items.last?.id { Task { await users.loadMore() } } }
                    }
                    if !users.items.isEmpty, users.hasMore, !users.isLoading {
                        Button(users.error == nil ? "继续查找用户" : "重试") { Task { await users.retry() } }
                            .listRowBackground(Color.clear)
                    }
                }
                .listStyle(.plain)
                .overlay {
                    if users.items.isEmpty {
                        if users.isLoading { ProgressView() }
                        else if case .needsLogin? = users.error { loginForSearch }
                        else if let e = users.error {
                            ContentUnavailableView {
                                Label("无法搜索", systemImage: "magnifyingglass")
                            } description: {
                                Text(e.localizedDescription)
                            } actions: {
                                Button("重试") { Task { await users.retry() } }
                            }
                        } else if users.hasLoaded, !users.hasMore {
                            ContentUnavailableView("没有找到相关用户", systemImage: "person")
                        } else {
                            Button("继续查找用户") { Task { await users.loadMore() } }
                        }
                    }
                }
                .id(ObjectIdentifier(users))
                .task(id: ObjectIdentifier(users)) { if !users.hasLoaded { await users.loadMore() } }
            }
        }
        .onChange(of: client.generation) {
            // 丢弃上一个账号的结果、游标；老请求只会更新老对象。
            guard let q = submitted else { return }
            configure(q, topic: hotTopic)
        }
    }

    private var loginForSearch: some View {
        ContentUnavailableView {
            Label("登录后搜索", systemImage: "person")
        } description: {
            Text("未登录时仍可在热榜查看视频。")
        } actions: {
            Button("登录") { router.showsLogin = true }
        }
    }

    @ViewBuilder private var overviewHeader: some View {
        if !overview.users.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("相关用户").font(.headline)
                    Spacer()
                    Button("更多用户") { scope = .users }.font(.subheadline)
                }
                ForEach(overview.users.prefix(3)) { a in
                    NavigationLink(value: Route.author(a)) {
                        HStack(spacing: 12) {
                            Avatar(url: a.avatar, size: 44)
                            Text(a.name)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }
                    }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
        }
        if !overview.guide.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("相关搜索").font(.subheadline.weight(.medium)).padding(.horizontal, 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(overview.guide.prefix(8), id: \.self) { word in
                            Button { submit(word) } label: {
                                Label(word, systemImage: "magnifyingglass").font(.subheadline)
                                    .lineLimit(1).padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(.primary.opacity(0.05), in: .capsule)
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 16)
                }
            }
            .padding(.vertical, 8)
        }
    }

    private func submit(_ t: String) {
        let q = t.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        // 抖音的搜索接口不给游客用
        guard client.session == .signedIn else { router.say("请先登录"); router.showsLogin = true; return }
        show(q)
    }

    /// 热榜访客可以看热点视频，但综合、用户搜索仍需登录。
    private func submit(_ topic: HotTopic) {
        show(topic.title, topic: topic)
    }

    private func configure(_ q: String, topic: HotTopic?) {
        let data = SearchOverview()
        let generation = client.generation
        configuredGeneration = generation
        overview = data
        hotTopic = topic
        if client.session == .signedIn {
            generalPosts = Paged(allowsEmptyPages: true) { cursor in
                guard AweClient.shared.generation == generation else { throw CancellationError() }
                let result = try await AweClient.shared.searchGeneral(q, cursor)
                // 只用同一综合搜索的第一页相关用户和搜索词。
                if cursor == nil { data.install(result) }
                return result.posts
            }
            videoPosts = Paged { cursor in
                guard AweClient.shared.generation == generation else { throw CancellationError() }
                return try await AweClient.shared.searchPosts(q, cursor)
            }
            users = Paged(allowsEmptyPages: true) { cursor in
                guard AweClient.shared.generation == generation else { throw CancellationError() }
                return try await AweClient.shared.searchUsers(q, cursor)
            }
            scope = .all
        } else {
            generalPosts = nil
            users = nil
            videoPosts = topic.map { t in Paged { try await AweClient.shared.posts(on: t, $0) } }
            scope = topic == nil ? .all : .posts
        }
    }

    private func show(_ q: String, topic: HotTopic? = nil) {
        configure(q, topic: topic)
        SearchHistory.shared.add(q)
        text = q
        submitted = q
        isTyping = false
    }
}

/// 每次搜索拥有自己的概览，旧请求不污染新搜索。
@MainActor
@Observable
private final class SearchOverview {
    private(set) var users: [Author] = []
    private(set) var guide: [String] = []

    func install(_ response: GeneralSearchPage) {
        var seenUsers = Set<String>()
        users = response.users.filter { seenUsers.insert($0.id).inserted }
        var seenWords = Set<String>()
        guide = response.guide.filter { !$0.isEmpty && seenWords.insert($0).inserted }
    }
}
