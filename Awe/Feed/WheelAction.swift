// SPDX-License-Identifier: GPL-3.0-only
enum WheelAction: String, CaseIterable {
    case picture = "保存单图"
    case movie = "合成视频"
    case cover = "保存封面"
    case soundtrack = "下载音频"
    case autoNext = "自动连播"
    case later = "稍后再看"
    case clean = "清屏播放"
    case shortLink = "复制短链"
    case pip = "后台小窗"
    case audio = "后台音频"
    case forward = "多人转发"
    case recommend = "推荐"
    case info = "复制作品数据"
    case download = "接口保存视频"
    case save = "保存视频或全部图片"
    case quality = "清晰度"
    case listen = "听抖音"
    case comments = "评论"
    case link = "复制链接"
    case collect = "收藏或取消收藏"
    case dislike = "不感兴趣"

    var label: String {
        switch self {
        case .info: "作品数据"
        case .recommend: "推荐（私信多选）"
        case .save: "直接保存"
        default: rawValue
        }
    }
    var icon: String {
        switch self {
        case .picture: "photo"
        case .movie: "film.stack"
        case .cover: "photo"
        case .soundtrack: "music.note"
        case .autoNext: "repeat"
        case .later: "clock"
        case .clean: "rectangle.inset.filled"
        case .shortLink: "link.badge.plus"
        case .pip: "pip.enter"
        case .audio: "speaker.wave.2"
        case .forward: "person.2"
        case .recommend: "paperplane"
        case .info: "chart.bar"
        case .download: "arrow.down.circle"
        case .save: "square.and.arrow.down"
        case .quality: "sparkles.tv"
        case .listen: "headphones"
        case .comments: "bubble.left"
        case .link: "link"
        case .collect: "star"
        case .dislike: "hand.thumbsdown"
        }
    }

    static func choices(gallery: Bool) -> [WheelAction] {
        if gallery {
            return [.picture, .save, .soundtrack, .movie] + allCases.filter {
                ![.picture, .save, .soundtrack, .movie, .download, .quality, .listen, .pip, .audio].contains($0)
            }
        }
        return allCases.filter { $0 != .picture && $0 != .movie }
    }

    static func commentActions(gallery: Bool) -> [WheelAction] {
        choices(gallery: gallery).filter { ![.pip, .audio, .comments, .collect].contains($0) }
    }

    func title(gallery: Bool) -> String {
        if gallery && self == .save { return "保存全部图片" }
        if gallery && self == .soundtrack { return "保存音频" }
        return label
    }

    static func defaults(gallery: Bool) -> [WheelAction] {
        gallery ? [.comments, .link, .save, .recommend] : [.quality, .listen, .save, .recommend]
    }
}
