// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI
import WebKit

/// 设置里的「游客身份」：用干净、不含账号登录态的网页获取独立游客 ttwid。
struct GuestIdentityScreen: View {
    @State private var guest = LiveGuest.shared
    @State private var web = GuestIdentityWeb()
    @State private var obtaining = false
    @State private var started = false
    @State private var note: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            if obtaining { browser } else { options }
        }
        .navigationTitle("游客身份")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !obtaining, guest.isConfigured {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .onDisappear { web.stop() }
    }

    private var options: some View {
        List {
            Section {
                HStack {
                    Text("游客身份")
                    Spacer()
                    Text(guest.isConfigured ? "已设置" : "未设置").foregroundStyle(.secondary)
                }
                .listRowBackground(Color.card)
                Button {
                    start()
                } label: {
                    Label(guest.isConfigured ? "重新获取 ttwid" : "获取游客 ttwid", systemImage: "safari")
                }
                .listRowBackground(Color.card)
                if guest.isConfigured {
                    Button(role: .destructive) {
                        guest.clear()
                        note = "已清除游客身份"
                    } label: {
                        Label("清除游客身份", systemImage: "trash")
                    }
                    .listRowBackground(Color.card)
                }
            } footer: {
                Text(note ?? "使用独立且不含账号登录态的网页获取游客 ttwid，不会使用或影响当前账号。获取成功后自动开启「以游客身份进入直播间」。")
            }
        }
        .page(.grouped)
        .task {
            // 还没有游客身份时，进入这一页直接开始获取
            if !guest.isConfigured, !obtaining, !started { start() }
        }
    }

    private var browser: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在获取游客 ttwid，请保持未登录状态")
                    .font(.footnote).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("取消") { stop() }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.regularMaterial)
            WebHost(view: web.view)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private func start() {
        started = true
        obtaining = true
        note = nil
        web.start { value in
            if guest.save(ttwid: value) {
                web.stop()
                obtaining = false
                note = "已获取并保存游客身份，进入直播间将默认使用游客身份。"
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } else {
                stop()
                note = "获取到的 ttwid 无效，请重试"
            }
        } onError: { message in
            stop()
            note = message
        }
    }

    private func stop() {
        web.stop()
        obtaining = false
    }
}

/// 获取页专用的隐藏逻辑：独立 ephemeral 数据仓、不共享账号 Cookie，只读页面签发的 ttwid。
@MainActor
final class GuestIdentityWeb: NSObject, WKNavigationDelegate {
    let view: WKWebView
    private var polling: Task<Void, Never>?
    private var token = UUID()
    private var done = false

    override init() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = WKWebsiteDataStore.nonPersistent()
        cfg.mediaTypesRequiringUserActionForPlayback = .all
        cfg.allowsInlineMediaPlayback = false
        view = WKWebView(frame: .zero, configuration: cfg)
        super.init()
        view.customUserAgent = LiveGuest.webUserAgent
        view.navigationDelegate = self
    }

    func start(onFound: @escaping (String) -> Void, onError: @escaping (String) -> Void) {
        stop()
        done = false
        let id = token
        let cookieStore = view.configuration.websiteDataStore.httpCookieStore
        polling = Task { [weak self] in
            // 每次获取都用干净的网页数据，先清掉上一次的 Cookie
            for c in await cookieStore.allCookies() { await cookieStore.deleteCookie(c) }
            guard let self, !Task.isCancelled, self.token == id, !self.done else { return }
            self.view.load(URLRequest(url: URL(string: "https://www.douyin.com/")!))
            var waited = 0.0
            var triedFallback = false
            while !Task.isCancelled, !self.done, self.token == id {
                let cookies = await cookieStore.allCookies()
                if let raw = cookies.first(where: { $0.name == "ttwid" })?.value,
                   let value = LiveGuest.normalize(raw) {
                    self.done = true
                    onFound(value)
                    return
                }
                if !triedFallback, waited >= 4 {
                    triedFallback = true
                    if let value = await LiveGuest.fetchIndependentTTWID() {
                        guard !Task.isCancelled, !self.done, self.token == id else { return }
                        self.done = true
                        onFound(value)
                        return
                    }
                }
                if waited >= 18 {
                    self.done = true
                    onError("获取游客 ttwid 超时，请检查网络后重试")
                    return
                }
                try? await Task.sleep(for: .milliseconds(400))
                waited += 0.4
            }
        }
    }

    func stop() {
        token = UUID()
        done = true
        polling?.cancel()
        polling = nil
        view.stopLoading()
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        let ok = ["http", "https", "about", "blob", "data"].contains(action.request.url?.scheme?.lowercased() ?? "")
        decisionHandler(ok ? WKNavigationActionPolicy(rawValue: WKNavigationActionPolicy.allow.rawValue + 2) ?? .allow : .cancel)
    }
}
