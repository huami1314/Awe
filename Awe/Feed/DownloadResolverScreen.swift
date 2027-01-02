// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import AVFoundation
import Photos
import SwiftUI

struct DownloadResolverSettings: View {
    @AppStorage(DownloadResolver.enabledKey) private var enabled = false
    @AppStorage(DownloadResolver.endpointKey) private var template = ""
    @State private var draft = ""

    private var candidate: DownloadResolver.Configuration {
        .init(enabled: false, template: draft)
    }

    var body: some View {
        Form {
            Section {
                TextField("https://example.com/?url=", text: $draft, axis: .vertical)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if let host = candidate.recipient { LabeledContent("接收方", value: host) }
                Button("保存地址") {
                    enabled = false
                    template = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    draft = template
                }
                .disabled(candidate.recipient == nil || draft == template)
                if !template.isEmpty {
                    Button("清除地址", role: .destructive) {
                        enabled = false
                        template = ""
                        draft = ""
                    }
                }
                Toggle("启用第三方下载解析", isOn: $enabled)
                    .disabled(draft != template || candidate.recipient == nil)
            } header: {
                Text("自定义 HTTPS 接口")
            } footer: {
                Text("接口支持 {id}（作品 ID）、{url}（公开作品链接）或以查询参数 = 结尾。仅在你主动查询时向上方接收方发送这些作品信息，不附带抖音登录信息、Cookie 或授权头。返回的视频地址仅在你选择保存时请求对应域名。请勿在地址中填写登录凭据。功能默认关闭，修改地址后须重新启用，原内置保存不受影响。仅保存你有权保存的作品。")
            }
        }
        .navigationTitle("第三方下载解析")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { draft = template }
    }
}

/// A separate explicit download route; opening it does not send a request.
struct DownloadResolverSheet: View {
    let post: Post
    let configuration: DownloadResolver.Configuration
    @Environment(\.dismiss) private var dismiss
    @State private var videos: [DownloadResolver.Video] = []
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    @State private var busy = false
    @State private var saved = false

    private var stillEnabled: Bool {
        configuration.enabled && configuration.recipient != nil && configuration == .current
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("作品 ID", value: post.id)
                    LabeledContent("解析接口接收方", value: configuration.recipient ?? "未配置")
                    Button("查询可用画质") { lookup() }
                        .disabled(busy || !stillEnabled || saved)
                    if busy { ProgressView() }
                    if let error { Text(error).foregroundStyle(.secondary) }
                    if saved { Text("已保存到相册") }
                } footer: {
                    Text("确认后将把本作品 ID 或公开链接发送给接收方。仅在选择以下视频后，请求对应视频域名；不发送抖音登录信息。")
                }
                if !videos.isEmpty {
                    Section("选择视频") {
                        ForEach(videos) { video in
                            Button { save(video) } label: {
                                VStack(alignment: .leading) {
                                    Text(video.level)
                                    Text(DownloadResolver.recipient(video.url)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .disabled(busy || !stillEnabled || saved)
                        }
                    }
                }
            }
            .navigationTitle("第三方下载解析")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("关闭") { dismiss() } } }
        }
        .onDisappear { task?.cancel() }
    }

    @MainActor private func lookup() {
        guard stillEnabled, !busy else { return }
        busy = true
        videos = []
        error = nil
        task = Task {
            defer { busy = false; task = nil }
            do {
                let found = try await DownloadResolver.resolve(id: post.id, configuration: configuration)
                try Task.checkCancellation()
                guard stillEnabled else { throw DownloadResolver.Failure("配置已变更，请重新打开") }
                videos = found
            } catch is CancellationError {
                // Closing the sheet cancels the request.
            } catch { self.error = error.localizedDescription }
        }
    }

    @MainActor private func save(_ video: DownloadResolver.Video) {
        guard stillEnabled, !busy else { return }
        busy = true
        error = nil
        task = Task {
            defer { busy = false; task = nil }
            do {
                guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else {
                    throw DownloadResolver.Failure("请在设置中允许添加照片")
                }
                try Task.checkCancellation()
                guard stillEnabled else { throw DownloadResolver.Failure("配置已变更，请重新打开") }
                let file = try await DownloadResolver.fetchVideo(video, configuration: configuration)
                defer { try? FileManager.default.removeItem(at: file) }
                guard try await AVURLAsset(url: file).load(.isPlayable) else {
                    throw DownloadResolver.Failure("文件不是可播放的视频")
                }
                try Task.checkCancellation()
                guard stillEnabled else { throw DownloadResolver.Failure("配置已变更，请重新打开") }
                try await PHPhotoLibrary.shared().performChanges {
                    _ = PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: file)
                }
                saved = true
            } catch is CancellationError {
            } catch { self.error = error.localizedDescription }
        }
    }
}