// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI
import AVFoundation
import Photos

/// 侧栏只放导航和刷新，作品操作在评论区的更多菜单。
struct WatchTools: View {
    let model: FeedModel
    /// 四条主要的流：没有返回键，回首页和「我」放在这里
    let isMain: Bool
    let press: ToolPress
    let namesOnRight: Bool
    let room: CGFloat
    let opensUp: Bool
    @Binding var isOpen: Bool
    let onShow: (Bool) -> Void
    @Environment(Router.self) private var router

    var body: some View { ToolStrip(items: items, press: press, namesOnRight: namesOnRight, room: room, opensUp: opensUp, isOpen: $isOpen, onShow: onShow) }

    private var items: [ToolItem] {
        let search = ToolItem(title: "搜索", symbol: "magnifyingglass", action: .run { router.open(.search) })
        let home = ToolItem(title: "首页", symbol: "square.grid.2x2", action: .run(router.back))
        let settings = ToolItem(title: "设置", symbol: "gearshape", action: .run { router.open(.settings) })
        let me = ToolItem(title: "我", symbol: "person", action: .run { router.open(.me) })
        // 数据流没有下拉刷新，换一批放这里
        let refresh = ToolItem(title: "刷新", symbol: "arrow.clockwise", action: .run { Task { await model.reload() } })
        let head = isMain ? [refresh, home, me, search] : [search]
        return head + [settings]
    }
}

/// 对一条作品能做的事，工具条和面板里的「更多」共用
@MainActor
struct PostTools {
    let post: Post
    let model: FeedModel
    let client: AweClient
    let router: Router

    /// 长按锁定的速度不一定在这几档里，也要列出来
    var rates: [Float] { Set([0.5, 0.75, 1, 1.25, 1.5, 2, 3, model.pool.rate]).sorted() }

    func save() {
        PhotoSaver.start(post)
    }

    func saveCover() {
        guard let job = DownloadJob("保存封面", key: "cover-" + post.id) else { return }
        Task {
            do {
                guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else {
                    throw AweError.failed("请在设置中允许添加照片")
                }
                let data = try await client.coverBytes(post, progress: job.transfer("下载封面"))
                job.stage("保存封面")
                guard let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.98) else {
                    throw AweError.failed("无法读取封面")
                }
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCreationRequest.forAsset().addResource(with: .photo, data: jpeg, options: nil)
                }
                job.finish("封面已保存到相册")
            } catch { job.fail(error) }
        }
    }

    func copyShortLink() {
        let stamp = UIPasteboard.general.changeCount
        Task {
            var short = ShortShare.extract(post.shortShare)
            if short == nil {
                router.say("正在查询作品短链")
                if let detail = try? await client.post(post.id), detail.id == post.id {
                    short = ShortShare.extract(detail.shortShare)
                }
            }
            if short == nil { short = ShortShare.extract(await client.supplementaryShare(post)) }
            guard stamp == UIPasteboard.general.changeCount else { return }
            guard let short else { router.say("未返回短链，可在抖音分享页复制链接"); return }
            UIPasteboard.general.string = short
            router.say("已复制短链")
        }
    }

    func copyIdentity() {
        let stamp = UIPasteboard.general.changeCount
        Task {
            var handle = post.accountHandle
            if handle == nil {
                router.say("正在查询抖音号")
                if let profile = try? await client.profile(post.author), profile.author.id == post.author.id {
                    handle = profile.accountHandle
                }
                if handle == nil, let detail = try? await client.post(post.id), detail.id == post.id {
                    handle = detail.accountHandle
                    if handle == nil, detail.author.id != post.author.id,
                       let profile = try? await client.profile(detail.author), profile.author.id == detail.author.id {
                        handle = profile.accountHandle
                    }
                }
            }
            guard stamp == UIPasteboard.general.changeCount else { return }
            UIPasteboard.general.string = post.author.name + (handle.map { "\n抖音号：" + $0 } ?? "")
            router.say(handle == nil ? "作者资料未返回抖音号，已复制昵称" : "已复制昵称与抖音号")
        }
    }

    func addLater() {
        guard client.session == .signedIn else { router.showsLogin = true; return }
        Task {
            do { try await client.watchLater(post); router.say("已加入稍后再看") }
            catch { router.handle(error) }
        }
    }

    func savePicture(at index: Int) {
        guard let job = DownloadJob("保存图片", key: "picture-" + post.id) else { return }
        Task {
            do {
                try await PhotoSaver.saveGallery(post, at: index, job: job)
                job.finish("已保存第 \(index + 1) 张图片")
            } catch { job.fail(error) }
        }
    }

    private func authorizePhotos() async throws {
        guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else {
            throw AweError.failed("请在设置中允许添加照片")
        }
    }

    func saveMovie() async {
        guard let job = DownloadJob("准备合成", key: "movie-" + post.id) else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try await authorizePhotos()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var images: [URL] = []
            for index in post.images.indices {
                images.append(try await client.galleryMedia(post, image: index, folder: folder,
                    progress: job.transfer("下载素材 \(index + 1)/\(post.images.count)")))
            }
            let music = try? await client.galleryMedia(post, image: nil, folder: folder, progress: job.transfer("下载配乐"))
            job.stage("正在合成图文视频")
            let result = try await GalleryMovie.make(images: images, music: music, folder: folder)
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: result.url, options: nil)
            }
            job.finish(result.hasSound ? "合成视频已保存到相册" : "无可用配乐，已保存静音视频")
        } catch { job.fail(error) }
    }

    func extractAudio() async throws -> AudioFile {
        guard let job = DownloadJob("提取音频", key: "audio-" + post.id) else { throw AweError.failed("音频下载中") }
        let file = AudioFile()
        do {
            try FileManager.default.createDirectory(at: file.folder, withIntermediateDirectories: true)
            let url: URL
            if post.isGallery {
                url = try await client.galleryMedia(post, image: nil, folder: file.folder, progress: job.transfer("下载配乐"))
            } else {
                let media = try await client.download(post, progress: job.transfer("下载音频素材"))
                guard media.isVideo, let first = media.files.first else { throw AweError.failed("该作品没有视频音轨") }
                url = first
            }
            job.stage("正在导出音频")
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            guard !tracks.isEmpty, let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
                throw AweError.failed("没有可导出的音轨")
            }
            try await exporter.export(to: file.url, as: .m4a)
            job.finish("音频已就绪")
            return file
        } catch {
            job.fail(error)
            file.remove()
            throw error
        }
    }

    func dislike() {
        guard client.session == .signedIn else { router.showsLogin = true; return }
        model.remove(post)
        Task { do { try await client.notInterested(post); router.say("将减少推荐此类内容") } catch { router.handle(error) } }
    }
}

struct AudioFile: Identifiable {
    let id = UUID()
    var folder: URL { FileManager.default.temporaryDirectory.appendingPathComponent(id.uuidString) }
    var url: URL { folder.appendingPathComponent("作品音频.m4a") }
    func remove() { try? FileManager.default.removeItem(at: folder) }
}

struct AudioExport: UIViewControllerRepresentable {
    let file: AudioFile
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: [file.url], asCopy: true)
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
}
