// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import Security
import SwiftUI

private enum TikHubSettings {
    static let enabledKey = "workStats.tikHub.enabled"
    static let revisionKey = "workStats.tikHub.revision"
    static let disclosure = "默认关闭。开启后也仅在你主动点击作品数据页的「查询 TikHub」或刷新时，向 api.tikhub.io 发送当前作品 ID（aweme_ids）与 TikHub Key（Authorization 请求头）。不会发送抖音登录信息、分享链接、用户资料或作品内容。TikHub 将接收网络连接的 IP，查询可能计费。Key 仅存本机钥匙串。"
}

private enum TikHubKey {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Awe") + ".workStats",
         kSecAttrAccount as String: "TikHub"]
    }
    static func load() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func save(_ value: String) -> Bool {
        if value.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let data = [kSecValueData as String: Data(value.utf8)]
        let status = SecItemUpdate(query as CFDictionary, data as CFDictionary)
        if status != errSecItemNotFound { return status == errSecSuccess }
        var record = query
        record[kSecValueData as String] = Data(value.utf8)
        record[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(record as CFDictionary, nil) == errSecSuccess
    }
}

@MainActor
struct WorkStatisticsSettings: View {
    @AppStorage(TikHubSettings.enabledKey) private var enabled = false
    @AppStorage(TikHubSettings.revisionKey) private var revision = ""
    @State private var key = ""
    @State private var configured = TikHubKey.load() != nil
    @State private var error = false
    var body: some View {
        Form {
            Section {
                Toggle("允许 TikHub 查播放量", isOn: $enabled).tint(.green)
            } footer: { Text(TikHubSettings.disclosure) }
            Section("TikHub Key") {
                SecureField(configured ? "已配置，输入新 Key 可替换" : "输入 Key", text: $key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("保存 Key") {
                    let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
                    error = value.isEmpty || value.contains(where: { $0.isWhitespace }) || !TikHubKey.save(value)
                    if !error { key = ""; configured = true; changed() }
                }.disabled(key.isEmpty)
                if configured {
                    Button("移除 Key", role: .destructive) {
                        error = !TikHubKey.save("")
                        if !error { configured = false; enabled = false; changed() }
                    }
                }
                if error { Text("无法保存或移除 Key，请检查钥匙串及输入内容。").foregroundStyle(.red) }
                Link("申请 TikHub Key", destination: URL(string: "https://user.tikhub.io")!)
            }
        }
        .navigationTitle("作品数据")
        .onChange(of: enabled) { _, _ in changed() }
    }
    private func changed() {
        revision = UUID().uuidString
        TikHubWorkCache.clear()
    }
}

/// The statistics panel is local by default. No opening, scrolling or
/// playback event can implicitly contact the third-party service.
@MainActor
struct WorkStatsScreen: View {
    let post: Post
    @Environment(AweClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @AppStorage(TikHubSettings.enabledKey) private var enabled = false
    @AppStorage(TikHubSettings.revisionKey) private var revision = ""
    @State private var showsSettings = false
    @State private var plays: Int?
    @State private var message: String?
    @State private var loading = false
    @State private var operation: Task<Void, Never>?
    @State private var currentToken: UUID?
    private var cacheKey: TikHubWorkCache.Key {
        .init(generation: client.generation, id: post.id, credentialRevision: revision)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("当前作品已有数据") {
                    Text(post.author.name).font(.headline)
                    Text(post.caption).lineLimit(3).foregroundStyle(.secondary)
                    LabeledContent("作品 ID", value: post.id).textSelection(.enabled)
                    LabeledContent("播放量", value: post.playCount.map(String.init) ?? "未提供")
                    LabeledContent("点赞量", value: String(post.likes))
                    LabeledContent("评论量", value: String(post.comments))
                    LabeledContent("收藏量", value: String(post.collects))
                    LabeledContent("分享量", value: String(post.shares))
                }
                Section {
                    if enabled {
                        if let plays { LabeledContent("TikHub 播放量", value: String(plays)) }
                        if loading { ProgressView("正在查询") }
                        if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                        Button("查询 TikHub") { lookup(refresh: false) }.disabled(loading)
                        Button("刷新 TikHub（可能计费）") { lookup(refresh: true) }
                    }
                    Button("第三方查询设置") { showsSettings = true }
                } footer: { Text(TikHubSettings.disclosure) }
            }
            .navigationTitle("作品数据")
            .sheet(isPresented: $showsSettings) { SettingsDrawer(panel: .statistics) }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .onChange(of: enabled) { _, _ in invalidate() }
            .onChange(of: cacheKey) { _, _ in invalidate() }
            .onDisappear { invalidate() }
        }
    }

    private func invalidate() {
        operation?.cancel()
        operation = nil
        currentToken = nil
        plays = nil
        message = nil
        loading = false
    }

    private func lookup(refresh: Bool) {
        invalidate()
        let key = cacheKey
        guard post.hasExactWorkID else { message = "不能确认作品 ID，请刷新作品列表后重试。"; return }
        let request: URLRequest
        do { request = try TikHubStatistics.request(id: post.id, enabled: enabled, credential: TikHubKey.load()) }
        catch { message = error.localizedDescription; return }
        if !refresh, let found = TikHubWorkCache.value(key) {
            plays = found; message = "TikHub · 60 秒缓存"; return
        }
        let token = TikHubWorkCache.begin(key)
        currentToken = token
        loading = true
        operation = Task {
            guard !Task.isCancelled, enabled, cacheKey == key, currentToken == token else {
                _ = TikHubWorkCache.finish(key, token: token, value: nil)
                return
            }
            let outcome: Result<Int, Error>
            do { outcome = .success(try await TikHubStatistics.fetch(request, id: key.id)) }
            catch { outcome = .failure(error) }
            let current = !Task.isCancelled && enabled && cacheKey == key && currentToken == token
            let value: Int? = current ? (try? outcome.get()) : nil
            let accepted = TikHubWorkCache.finish(key, token: token, value: value)
            guard current else { return }
            loading = false
            operation = nil
            guard accepted else { message = "旧请求已被刷新取代。"; return }
            switch outcome {
            case .success(let n): plays = n; message = refresh ? "TikHub · 手动刷新" : "TikHub"
            case .failure(let error):
                message = (error as? TikHubStatistics.Failure)?.message ?? "TikHub 查询失败，请检查网络和设置。"
            }
        }
    }
}