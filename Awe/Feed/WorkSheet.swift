// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import Photos
import AweCore

struct WheelRequest: Identifiable {
    let id = UUID()
    let action: WheelAction
    let post: Post
}

private struct WorkResult {
    var counts: [String: Int] = [:]
    var videos: [WorkAPI.Video] = []
    var message: String?
    var builtIn = false
    var origin = "当前作品自带数据"
}

@MainActor
private enum WorkCache {
    struct Key: Hashable {
        let generation: Int
        let id: String
        let kind: String
        let configuration: Int
    }
    private static var entries: [Key: (Date, WorkResult)] = [:]
    private static var running: [Key: Task<WorkResult, Never>] = [:]

    private struct MediaKey: Hashable {
        let account: Int
        let url: URL
    }
    private static var files: [MediaKey: (Date, URL)] = [:]
    private static var downloads: [MediaKey: Task<URL, Error>] = [:]

    static func video(_ url: URL, download: @escaping @MainActor () async throws -> URL) async throws -> URL {
        let key = MediaKey(account: AweClient.shared.generation, url: url)
        if let hit = files[key], hit.0 > Date(), FileManager.default.fileExists(atPath: hit.1.path) { return hit.1 }
        if let existing = downloads[key] { return try await existing.value }
        let task = Task { try await download() }
        downloads[key] = task
        defer { downloads[key] = nil }
        let file = try await task.value
        files[key] = (Date().addingTimeInterval(60), file)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(60))
            if files[key]?.1 == file { files[key] = nil }
            try? FileManager.default.removeItem(at: file)
        }
        return file
    }

    static func get(_ key: Key, refresh: Bool, make: @escaping @MainActor () async -> WorkResult) async -> WorkResult {
        entries = entries.filter { $0.value.0 > Date() }
        if let existing = running[key] { return await existing.value }
        if !refresh, var hit = entries[key]?.1 {
            hit.origin += " · 缓存"
            return hit
        }
        let task = Task { await make() }
        running[key] = task
        let result = await task.value
        running[key] = nil
        if !result.counts.isEmpty || !result.videos.isEmpty {
            if entries.count >= 48, let first = entries.min(by: { $0.value.0 < $1.value.0 })?.key {
                entries[first] = nil
            }
            entries[key] = (Date().addingTimeInterval(60), result)
        }
        return result
    }
}

struct WorkSheet: View {
    let request: WheelRequest
    var popup = false
    @Environment(\.dismiss) private var dismiss
    @Environment(Router.self) private var router
    @AppStorage("api.source") private var source = MetricSource.local
    @State private var origin = "当前作品自带数据"
    @State private var tikQuery = WorkAPI.TikQuery()
    @State private var builtIn = false
    @AppStorage("api.stats") private var stats = ""
    @AppStorage("api.download") private var download = ""
    @State private var place: String?
    @State private var counts: [String: Int] = [:]
    @State private var videos: [WorkAPI.Video] = []
    @State private var message: String?
    @State private var loading = true
    @State private var showSettings = false
    @State private var retry = 0
    private var post: Post { request.post }
    private var isInfo: Bool { request.action == .info }

    private var metrics: [(String, String)] {
        let r = Reactions.of(post)
        let plays = counts["play"] ?? post.playCount
        let recommended = counts["recommend"] ?? post.recommendCount
        let downloaded = counts["download"] ?? post.downloadCount
        return [("播放量", plays.map { String($0) } ?? "未提供"),
                ("点赞量", String(counts["digg"] ?? r.likes)),
                ("推荐量", recommended.map { String($0) } ?? "未提供"),
                ("分享量", String(counts["share"] ?? post.shares)),
                ("评论量", String(counts["comment"] ?? r.comments)),
                ("收藏量", String(counts["collect"] ?? r.collects)),
                ("下载量", downloaded.map { String($0) } ?? "未提供")]
    }

    var body: some View {
        Group {
            if popup {
                GeometryReader { geo in
                    ZStack {
                        Color.black.opacity(0.32).ignoresSafeArea().onTapGesture { dismiss() }
                        Group { if isInfo { card } else { downloadCard } }
                            .frame(width: max(1, min(geo.size.width - 24, 420)), height: max(1, min(geo.size.height - 28, isInfo ? 620 : CGFloat(min(520, 205 + 56 * max(1, builtIn ? post.qualities.count + 1 : videos.count))))))
                            .clipShape(.rect(cornerRadius: 30))
                            .glassEffect(.regular, in: .rect(cornerRadius: 30))
                            .shadow(color: .black.opacity(0.16), radius: 22, y: 8)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                panel.presentationDetents([.medium, .large])
            }
        }
        .sheet(isPresented: $showSettings, onDismiss: { retry += 1 }) {
            NavigationStack { WheelSettings().toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { showSettings = false } }
            } }
        }
        .task(id: retry) { await load() }
        .task(id: post.id) { if isInfo { place = await Places.find(post) } }
    }

    private var linkText: String { post.webURL.absoluteString }
    private var authorHandle: String { post.accountHandle ?? "未提供" }
    private var authorUID: String { post.accountUID ?? "未提供" }
    private static let fullDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    private var facts: [(String, String)] {
        let stamp = post.published.map { Self.fullDate.string(from: $0) }
        let day = stamp.map { String($0.prefix(10)) }
        let time = stamp.map { String($0.suffix(8)) }
        return [("发布日期", day ?? "未提供"), ("发布时间", time ?? "未提供"),
                ("发布属地", place ?? Places.known(post) ?? "未提供"),
                ("作品时长", post.isGallery ? "图文" : post.duration > 0 ? post.duration.clock : "未提供")]
    }

    private func copyAll() {
        let header = [post.author.name, "抖音号 " + authorHandle, "UID " + authorUID,
                      post.caption, "作品 ID " + post.id, linkText]
        let numbers = (metrics + facts).map { "\($0.0) \($0.1)" }
        UIPasteboard.general.string = (header + numbers).joined(separator: "\n")
        dismiss()
        router.say("已复制作品数据")
    }

    private var card: some View {
        VStack(spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .center, spacing: 12) {
                        Avatar(url: post.author.avatar, size: 56)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(post.author.name).contentFont(18, fallback: .headline).lineLimit(1)
                            Text("抖音号  \(authorHandle)").lineLimit(1)
                            Text("UID  \(authorUID)").lineLimit(1)
                        }.contentFont(12, fallback: .caption)
                        Spacer(minLength: 0)
                        if loading { ProgressView() }
                        else {
                            Button { retry += 1 } label: { Image(systemName: "arrow.clockwise").frame(width: 28, height: 32) }
                                .buttonStyle(.glass).accessibilityLabel("刷新数据")
                        }
                    }
                    if !post.caption.isEmpty {
                        Text(post.caption).contentFont(14, fallback: .subheadline).lineLimit(3)
                    }
                    Text("作品链接  \(linkText)").contentFont(11, fallback: .caption2).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.68).textSelection(.enabled)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(metrics.indices, id: \.self) { i in
                            let pair = metrics[i]
                            VStack(spacing: 6) {
                                Text(pair.0).contentFont(12, fallback: .caption).foregroundStyle(.secondary)
                                Text(pair.1).contentFont(16, fallback: .callout.weight(.semibold)).monospacedDigit()
                                    .lineLimit(1).minimumScaleFactor(0.62).contentTransition(.numericText())
                            }
                            .frame(maxWidth: .infinity, minHeight: 64)
                            .background(.primary.opacity(0.09), in: .rect(cornerRadius: 13))
                            .accessibilityElement(children: .combine)
                        }
                    }
                    VStack(spacing: 5) {
                        ForEach(facts.indices, id: \.self) { i in
                            LabeledContent(facts[i].0, value: facts[i].1)
                        }
                    }.contentFont(13, fallback: .footnote).monospacedDigit().padding(.horizontal, 4)
                    Text(message ?? origin).contentFont(12, fallback: .caption).foregroundStyle(.secondary)
                }
            }.scrollIndicators(.hidden)
            HStack(spacing: 10) {
                Button { dismiss() } label: { Text("关闭").frame(maxWidth: .infinity) }.buttonStyle(.glass)
                Button(action: copyAll) { Text("复制全部").frame(maxWidth: .infinity) }
                    .buttonStyle(.glassProminent).tint(Color.brand).disabled(loading)
            }.controlSize(.large)
        }.padding(18)
    }

    private var downloadCard: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                Avatar(url: post.author.avatar, size: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text("选择下载画质").contentFont(18, fallback: .headline)
                    Text(post.author.name).contentFont(13, fallback: .caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button { showSettings = true } label: { Image(systemName: "gearshape") }
                    .buttonStyle(.glass).accessibilityLabel("接口设置")
            }
            ScrollView {
                VStack(spacing: 8) {
                    if loading { ProgressView("正在获取画质").padding() }
                    else if builtIn {
                        ForEach([Quality.auto] + post.qualities, id: \.self) { quality in
                            downloadRow(quality == .auto ? "默认播放源" : quality.title) {
                                dismiss()
                                PhotoSaver.start(post, quality: quality)
                            }
                        }
                    } else {
                        ForEach(videos) { item in
                            downloadRow(item.level) {
                                dismiss()
                                Task { await save(item) }
                            }
                        }
                        if let message {
                            Text(message).contentFont(14, fallback: .subheadline)
                            Button("重新请求") { retry += 1 }.buttonStyle(.glass)
                        }
                    }
                }
            }
            Text(builtIn ? "Awe 内置 · 选择后保存到相册" : "接口下载 · 选择后保存到相册")
                .contentFont(12, fallback: .caption).foregroundStyle(.secondary)
            Button { dismiss() } label: { Text("关闭").frame(maxWidth: .infinity) }
                .buttonStyle(.glass).controlSize(.large)
        }.padding(18)
    }

    private func downloadRow(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).contentFont(16, fallback: .headline).lineLimit(1)
                Spacer()
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.brand)
            }
            .padding(.horizontal, 16).frame(height: 48)
            .background(.primary.opacity(0.09), in: .rect(cornerRadius: 14))
        }.buttonStyle(.plain)
    }

    private var panel: some View {
        NavigationStack {
            List {
                Section {
                    Text(post.author.name).contentFont(17, fallback: .headline)
                    Text(post.caption).lineLimit(2).foregroundStyle(.secondary)
                    LabeledContent("作品 ID", value: post.id).contentFont(13, fallback: .footnote).textSelection(.enabled)
                }
                if isInfo {
                    Section {
                        ForEach(metrics.indices, id: \.self) { i in
                            LabeledContent(metrics[i].0, value: metrics[i].1).monospacedDigit()
                        }
                        Button("复制作品数据", systemImage: "doc.on.doc", action: copyAll).disabled(loading)
                    } footer: {
                        Text(origin)
                    }
                }
                if loading { HStack { ProgressView(); Text("正在请求接口") } }
                if let message {
                    Text(message).contentFont(13, fallback: .footnote).foregroundStyle(.secondary)
                    if !loading {
                        Button("重新请求") { retry += 1 }
                    }
                }
                NavigationLink("轮盘与接口设置") { WheelSettings() }
            }
            .scrollContentBackground(popup ? .hidden : .visible)
            .toolbarBackground(popup ? .hidden : .automatic, for: .navigationBar)
            .navigationTitle(isInfo ? "作品数据" : "接口下载")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }

    private func load() async {
        let selected = source
        if isInfo && selected == .tik {
            guard tikQuery.begin(retry) else { return }
        }
        loading = true
        defer { loading = false }
        let template = (isInfo ? stats : download).trimmingCharacters(in: .whitespacesAndNewlines)
        let key = WorkCache.Key(generation: AweClient.shared.generation, id: post.id,
                                kind: isInfo ? selected.rawValue : "download",
                                configuration: isInfo && selected == .tik ? TikKey.load()?.hashValue ?? 0 : template.hashValue)
        let result = await WorkCache.get(key, refresh: retry > 0) {
            await fetch(selected, template: template)
        }
        guard key.generation == AweClient.shared.generation else { return }
        counts = result.counts
        videos = result.videos
        message = result.message
        origin = result.origin
        builtIn = result.builtIn
    }

    private func fetch(_ selected: MetricSource, template: String) async -> WorkResult {
        var result = WorkResult()
        if !isInfo && template.isEmpty {
            result.builtIn = true
            result.message = "内置保存使用本机缓存或作品播放源，无需解析服务。"
            return result
        }
        if isInfo && selected == .local {
            do {
                let detail = try await AweClient.shared.post(post.id)
                guard detail.id == post.id else { throw WorkAPI.Failure("作品不匹配") }
                result.counts = ["digg": detail.likes, "collect": detail.collects, "comment": detail.comments, "share": detail.shares]
                result.counts["play"] = detail.playCount
                result.counts["recommend"] = detail.recommendCount
                result.counts["download"] = detail.downloadCount
                result.origin = "Awe 作品详情 · 缺项用当前作品数据补齐"
            } catch { result.message = "详情暂时不可用，已保留当前作品数据。" }
            if !Task.isCancelled, (result.counts["play"] ?? 0) == 0 {
                if let n = post.playCount, n > 0 {
                    result.counts["play"] = n
                    result.origin = "播放量来自当前作品"
                } else if let n = await AweClient.shared.supplementaryPlays(post) {
                    result.counts["play"] = n
                    result.origin = "播放量来自单作品元数据"
                } else if (result.counts["play"] ?? post.playCount) == nil {
                    result.message = "内置来源未返回播放量，可在轮盘设置中选择其他来源。"
                }
            }
            return result
        }
        do {
            var request: URLRequest
            if isInfo && selected == .tik {
                guard let key = TikKey.load(), !key.isEmpty else { throw WorkAPI.Failure("请先在轮盘设置中配置 TikHub Key。") }
                result.origin = "正在获取 TikHub 数据"
                let url = try WorkAPI.endpoint("https://api.tikhub.io/api/v1/douyin/app/v3/fetch_video_statistics?aweme_ids={id}", id: post.id, link: post.webURL)
                request = URLRequest(url: url)
                request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
            } else {
                guard !template.isEmpty else { throw WorkAPI.Failure("请在下方填写播放量解析接口。") }
                request = URLRequest(url: try WorkAPI.endpoint(template, id: post.id, link: post.webURL))
            }
            let session = Self.session()
            defer { session.invalidateAndCancel() }
            let (data, response) = try await session.data(for: request)
            try Self.validate(response)
            let obj = try WorkAPI.payload(data, id: post.id)
            if isInfo {
                result.counts = try WorkAPI.counts(obj)
                result.origin = selected.rawValue + " · 缺项用当前作品数据补齐"
                if result.counts["play"] == nil { result.message = "接口未提供播放量，已尝试使用作品自带数据。" }
            }
            else { result.videos = try WorkAPI.videos(obj) }
        } catch {
            result.message = (error as? WorkAPI.Failure)?.message ?? "请求失败，请检查网络和接口设置。"
        }
        return result
    }

    private static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 25
        return URLSession(configuration: config, delegate: SecureRedirect(), delegateQueue: nil)
    }

    private static func validate(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw WorkAPI.Failure("服务器未返回有效结果，请检查接口地址。")
        }
    }

    private func save(_ item: WorkAPI.Video) async {
        guard let job = DownloadJob("准备下载", key: "api-" + item.url.absoluteString) else { return }
        guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else {
            job.finish("请在系统设置中允许添加照片", failed: true)
            return
        }
        do {
            let target = try await WorkCache.video(item.url) {
                let session = Self.session()
                defer { session.invalidateAndCancel() }
                let (file, response) = try await session.download(from: item.url, delegate: MediaTransfer(httpsOnly: true, report: job.transfer("下载 · " + item.level)))
                defer { try? FileManager.default.removeItem(at: file) }
                try Self.validate(response)
                let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
                try FileManager.default.moveItem(at: file, to: target)
                return target
            }
            job.stage("正在写入相册")
            try await PHPhotoLibrary.shared().performChanges {
                let asset = PHAssetCreationRequest.forAsset()
                asset.addResource(with: .video, fileURL: target, options: nil)
            }
            job.finish("视频已保存到相册")
        } catch { job.fail(error) }
    }
}

private final class SecureRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        if task.originalRequest?.value(forHTTPHeaderField: "Authorization") != nil {
            completionHandler(nil)
            return
        }
        completionHandler(request.url?.scheme?.lowercased() == "https" ? request : nil)
    }
}
