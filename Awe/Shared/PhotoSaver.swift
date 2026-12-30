// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import Photos
import UIKit
import ImageIO
import UniformTypeIdentifiers

import SwiftUI

@MainActor @Observable
final class DownloadJob: Identifiable {
    @MainActor @Observable final class Queue {
        static let shared = Queue()
        var jobs: [DownloadJob] = []
    }

    let id = UUID()
    private let key: String
    private(set) var title: String
    private(set) var fraction: Double?
    private(set) var detail = ""
    private(set) var finished = false
    private(set) var failed = false
    private var phase = 0

    init?(_ title: String, key: String) {
        guard !Queue.shared.jobs.contains(where: { !$0.finished && $0.key == key }) else { return nil }
        self.title = title
        self.key = key
        Queue.shared.jobs.insert(self, at: 0)
    }

    func stage(_ name: String) {
        phase += 1
        title = name
        fraction = nil
        detail = ""
    }

    func transfer(_ name: String) -> MediaTransfer.Report {
        stage(name)
        let token = phase
        return { [weak self] done, total in
            Task { @MainActor in
                guard let self, self.phase == token, !self.finished else { return }
                if total > 0 {
                    let value = min(1, Double(done) / Double(total))
                    guard value >= (self.fraction ?? 0) else { return }
                    self.fraction = value
                    self.detail = "\(Int(value * 100))%"
                } else {
                    self.detail = ByteCountFormatter.string(fromByteCount: done, countStyle: .file)
                }
            }
        }
    }

    func finish(_ text: String, failed: Bool = false) {
        stage(text)
        self.failed = failed
        finished = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(failed ? 4 : 1.8))
            Queue.shared.jobs.removeAll { $0.id == self.id }
        }
    }

    func fail(_ error: Error) { finish(error.localizedDescription, failed: true) }
}

struct DownloadBanner: View {
    var body: some View {
        let jobs = DownloadJob.Queue.shared.jobs
        VStack(spacing: 6) {
            ForEach(jobs.prefix(3)) { job in
                HStack(spacing: 10) {
                    if job.finished {
                        Image(systemName: job.failed ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(job.failed ? Color.orange : Color.mint)
                    } else if let value = job.fraction {
                        ProgressView(value: value).progressViewStyle(.circular)
                    } else { ProgressView().controlSize(.small) }
                    Text(job.title).contentFont(14, fallback: .subheadline).lineLimit(job.failed ? 3 : 1)
                    if !job.detail.isEmpty {
                        Text(job.detail).font(.caption.bold().monospacedDigit()).fixedSize()
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .glassEffect(.regular, in: .rect(cornerRadius: 22))
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            if jobs.count > 3 { Text("另有 \(jobs.count - 3) 项").font(.caption).padding(6).glassEffect() }
        }
        .animation(.smooth(duration: 0.22), value: jobs.map(\.id))
        .allowsHitTesting(false)
    }
}

enum PhotoSaver {
    @MainActor private static var busy = Set<String>()

    @MainActor static func saveGallery(_ post: Post, at index: Int? = nil, job: DownloadJob) async throws {
        guard busy.insert(post.id).inserted else { throw AweError.failed("正在保存此图文") }
        defer { busy.remove(post.id) }
        guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else {
            throw AweError.failed("请在设置中允许添加照片")
        }
        let indices = index.map { [$0] } ?? Array(post.images.indices)
        guard !indices.isEmpty else { throw AweError.failed("没有可保存的图片") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var failed: [String] = []
        var reason = ""
        for (offset, i) in indices.enumerated() {
            try Task.checkCancellation()
            do {
                let url = try await AweClient.shared.galleryMedia(post, image: i, folder: folder,
                    progress: job.transfer("下载图片 \(offset + 1)/\(indices.count)"))
                defer { try? FileManager.default.removeItem(at: url) }
                job.stage("保存图片 \(offset + 1)/\(indices.count)")
                try await saveImage(url)
            } catch {
                failed.append(String(i + 1))
                reason = error.localizedDescription
            }
        }
        if !failed.isEmpty {
            throw AweError.failed("已保存 \(indices.count - failed.count)/\(indices.count)，第 \(failed.joined(separator: "、")) 张失败：\(reason)")
        }
    }

    private static func saveImage(_ url: URL) async throws {
        let bytes = try Data(contentsOf: url)
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              CGImageSourceGetStatus(source) == .statusComplete else { throw AweError.failed("图片数据不完整") }
        if [UTType.jpeg.identifier, UTType.png.identifier, UTType.heic.identifier, UTType.gif.identifier].contains(type) {
            do { try await writeImage(bytes, type: type); return }
            catch {
                let e = error as NSError
                guard e.domain == PHPhotosErrorDomain && e.code == 3302 else { throw error }
            }
        }
        guard let converted = UIImage(data: bytes)?.pngData() else { throw AweError.failed("无法转换图片格式") }
        try await writeImage(converted, type: UTType.png.identifier)
    }

    private static func writeImage(_ data: Data, type: String) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let options = PHAssetResourceCreationOptions()
            options.uniformTypeIdentifier = type
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: options)
        }
    }

    @MainActor static func start(_ post: Post, quality: Quality = .auto) {
        let title = post.isGallery ? "保存图文" : "保存视频"
        guard let job = DownloadJob(title, key: "save-" + post.id + quality.title) else { return }
        Task {
            do {
                try await save(post, quality: quality, job: job)
                job.finish("已保存到相册")
            } catch { job.fail(error) }
        }
    }

    @MainActor private static func save(_ post: Post, quality: Quality, job: DownloadJob) async throws {
        if post.isGallery { try await saveGallery(post, job: job); return }
        guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else {
            throw AweError.failed("请在「设置」中允许添加照片")
        }
        let r = try await AweClient.shared.download(post, quality: quality,
            progress: job.transfer(quality == .auto ? "下载视频" : "下载视频 · \(quality.title)"))
        job.stage("正在写入相册")
        try await PHPhotoLibrary.shared().performChanges {
            for f in r.files {
                if r.isVideo { PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: f) }
                else { PHAssetCreationRequest.creationRequestForAssetFromImage(atFileURL: f) }
            }
        }
    }
}
