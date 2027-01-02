// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import CoreImage
import SwiftUI

/// 一页：只有画面（或图集）和它后面那层颜色
final class FeedCell: UICollectionViewCell {
    let video = VideoView()
    let danmaku = DanmakuView()
    private let cover = UIImageView()
    /// 裁切和圆角在 card 上，画面放在 canvas 里只做缩放：播放层改尺寸时内容会直接跳到终点，缩放不会
    private let card = UIView()
    private let canvas = UIView()
    /// 双指放大的是这一层，画面和图集都在里面
    private let zoomer = UIView()
    private let ambient = AmbientView()
    let gallery = GalleryView()
    private let pauseMark = UIImageView(image: UIImage(systemName: "play.fill"))
    private(set) var post: Post?

    /// 底部被评论面板占掉的高度
    var obstruction: CGFloat = 0 { didSet { if obstruction != oldValue { setNeedsLayout() } } }
    /// 左边停着评论面板时，它的右沿在哪。没有就是 0
    var dock: CGFloat = 0 { didSet { if dock != oldValue { setNeedsLayout() } } }
    /// 面板开着时点一下就是关面板，不用等是不是双击
    var closesOnTap = false { didSet { double.isEnabled = !closesOnTap; poke.isEnabled = !closesOnTap } }
    /// 只用来让单击等一等，看是不是在戳
    private let double = UITapGestureRecognizer()
    private let poke = PokeRecognizer()
    /// 系统栏占掉的边。Duo 外屏上状态栏和标签栏都竖在右边
    var safe = UIEdgeInsets.zero { didSet { if safe != oldValue { setNeedsLayout() } } }
    /// safe.right 里属于系统栏的部分，其余是停在旁边的面板
    var systemRight: CGFloat = 0 { didSet { if systemRight != oldValue { setNeedsLayout() } } }

    var onTap: ((CGPoint) -> Void)?
    var onDoubleTap: ((CGPoint) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = AmbientView.base
        contentView.clipsToBounds = true
        video.gravity = .resizeAspectFill
        cover.clipsToBounds = true
        card.clipsToBounds = true
        card.isUserInteractionEnabled = false
        [video, cover].forEach(canvas.addSubview)
        card.addSubview(canvas)
        [card, gallery].forEach(zoomer.addSubview)
        [ambient, zoomer, danmaku, pauseMark].forEach(contentView.addSubview)
        video.isUserInteractionEnabled = false
        pauseMark.tintColor = .white.withAlphaComponent(0.85)
        pauseMark.preferredSymbolConfiguration = .init(pointSize: 54, weight: .semibold)
        pauseMark.alpha = 0

        double.numberOfTapsRequired = 2
        poke.onPoke = { [weak self] at in self.map { $0.onDoubleTap?($0.convert(at, from: nil)) } }
        let single = UITapGestureRecognizer(target: self, action: #selector(tapped))
        single.require(toFail: double)
        [double, single, poke].forEach(contentView.addGestureRecognizer)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func tapped(_ g: UITapGestureRecognizer) { if closesOnTap || !poke.isBusy { onTap?(g.location(in: self)) } }

    func configure(_ p: Post) {
        guard post?.id != p.id else { return }
        post = p
        unzoom(animated: false)
        video.onLiveRect = nil
        video.onLiveCover = nil
        video.show(nil)
        let live = p.live != nil
        contentView.backgroundColor = AmbientView.base
        ambient.isHidden = false
        ambient.show(p.poster)
        cover.layer.removeAllAnimations()
        cover.alpha = 1
        cover.isHidden = p.isGallery
        cover.frame = canvas.bounds
        cover.contentMode = .scaleAspectFill
        cover.load(p.isGallery ? nil : p.live?.cover ?? p.cover, pixels: 1280)
        if live {
            // 直播的封面只做上层遮罩：首帧未到时盖住，出帧后淡出，失帧或返回时再恢复。
            canvas.bringSubviewToFront(cover)
            video.onLiveRect = { [weak self] rect in
                guard let self, self.post?.id == p.id else { return }
                self.cover.frame = rect
            }
            video.onLiveCover = { [weak self] visible, animated in
                guard let self, self.post?.id == p.id else { return }
                self.showLiveCover(visible, animated: animated)
            }
        } else {
            // 普通视频仍把封面垫在下面，由 AVPlayerLayer 的第一帧自然盖住。
            canvas.insertSubview(cover, belowSubview: video)
        }
        gallery.isHidden = !p.isGallery
        gallery.show(p.isGallery ? p : nil)
        video.isHidden = p.isGallery
        danmaku.isHidden = p.isGallery || p.live != nil
        setPaused(false, animated: false)
        setNeedsLayout()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        post = nil
        obstruction = 0
        dock = 0
        video.onLiveRect = nil
        video.onLiveCover = nil
        video.show(nil)
        cover.layer.removeAllAnimations()
        cover.alpha = 1
        gallery.show(nil)
    }

    private func showLiveCover(_ visible: Bool, animated: Bool) {
        let target: CGFloat = visible ? 1 : 0
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            cover.layer.removeAllAnimations()
            cover.alpha = target
            return
        }
        UIView.animate(withDuration: visible ? 0.12 : 0.14, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
            self.cover.alpha = target
        }
    }

    func setPaused(_ on: Bool, animated: Bool = true) {
        let change = {
            self.pauseMark.alpha = on ? 1 : 0
            self.pauseMark.transform = on ? .identity : CGAffineTransform(scaleX: 1.3, y: 1.3)
        }
        animated ? UIView.animate(springDuration: 0.25, bounce: 0.2, animations: change) : change()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        ambient.frame = bounds
        zoomer.bounds = bounds
        zoomer.center = CGPoint(x: bounds.midX, y: bounds.midY)
        let stage = stageRect
        if post?.live != nil {
            // 竖屏刷到横屏直播时，把画面中轴放在 44% 屏高处，和信息流里的横屏视频保持同一视觉重心。
            // 只移动信息流预览；进入直播间后仍使用直播间自己的布局。
            let liftsPreview = obstruction == 0 && stage.height > stage.width && post?.live?.isPortrait == false
            let targetMidY = stage.minY + stage.height * 0.44
            let liveStage = liftsPreview
                ? stage.offsetBy(dx: 0, dy: targetMidY - stage.midY)
                : stage
            card.frame = liveStage
            canvas.transform = .identity
            canvas.frame = card.bounds
            cover.frame = liveCoverRect(in: canvas.bounds)
            video.frame = canvas.bounds
            zoom.mediaFrame = liveStage
            pauseMark.sizeToFit()
            pauseMark.center = CGPoint(x: liveStage.midX, y: liveStage.midY)
            return
        }
        if post?.isGallery == true {
            gallery.frame = CGRect(x: 0, y: stage.minY, width: stage.width + systemRight, height: stage.height)
            gallery.place = { [weak self] aspect in
                self.map { $0.mediaRect(aspect, in: CGRect(origin: .zero, size: stage.size)) } ?? .zero
            }
        }
        let r = mediaRect(CGFloat(post?.aspect ?? 0.5625), in: stage)
        card.frame = r
        zoom.mediaFrame = post?.isGallery == true ? gallery.frame : r
        let a = CGFloat(post?.aspect ?? 0.5625)
        func fill(_ s: CGSize) -> CGSize { a > s.width / max(s.height, 1) ? CGSize(width: s.height * a, height: s.height) : CGSize(width: s.width, height: s.width / a) }
        // 画布一直是没有面板时的大小。正在转屏、折叠的动画里先不改它，只缩放，画面才会跟着一起变
        let full = fill(post.map { Self.mediaSize($0, in: bounds.size, strip: systemRight) } ?? bounds.size)
        let isSameShape = canvas.bounds.height > 0 && abs(canvas.bounds.width / canvas.bounds.height - a) < 0.01
        if canvas.bounds.size != full, !isSameShape || UIView.inheritedAnimationDuration == 0 {
            canvas.bounds.size = full
            cover.frame = canvas.bounds
            video.frame = canvas.bounds
        }
        canvas.center = CGPoint(x: r.width / 2, y: r.height / 2)
        let k = fill(r.size).width / max(canvas.bounds.width, 1)
        canvas.transform = CGAffineTransform(scaleX: k, y: k)
        // 横屏视频竖着看，画面上面空着一块：弹幕一半飞在空处，一半飞在画面上
        let top = safe.top + 4, spans = r.minY - top > 40 && r.width > r.height
        // 时间和按钮那一栏只到 320 左右，弹幕不从它后面过；整个在它下面就不用让
        let clear = (spans ? r.minY - 100 : r.minY) > 320 ? r.width : min(r.width, bounds.width - systemRight - r.minX)
        danmaku.frame = CGRect(x: r.minX, y: spans ? 0 : r.minY, width: clear, height: spans ? r.maxY : r.height)
        danmaku.edge = spans ? r.minY : nil
        danmaku.topInset = (spans ? top : max(top - r.minY, 10)) + topGap
        danmaku.fades = clear < r.width - 1
        // 面板打开后画面很窄，弹幕只会挡住它
        danmaku.alpha = r.width < 240 || isClean ? 0 : 1
        pauseMark.sizeToFit()
        pauseMark.center = CGPoint(x: dock > 0 && post?.isGallery == false ? r.midX : stage.midX, y: stage.midY)
    }

    /// 流尺寸到达前先按直播方向对齐封面，避免封面从整屏尺寸突然跳到实际画面区域。
    private func liveCoverRect(in bounds: CGRect) -> CGRect {
        guard bounds.width > 0, bounds.height > 0 else { return bounds }
        let aspect: CGFloat = post?.live?.isPortrait == false ? 16.0 / 9.0 : 9.0 / 16.0
        let size = aspect > bounds.width / bounds.height
            ? CGSize(width: bounds.width, height: bounds.width / aspect)
            : CGSize(width: bounds.height * aspect, height: bounds.height)
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height)
    }

    // MARK: 放大

    /// 清屏了。没清屏时放大，松手会弹回来；清屏里放大就停在那儿，可以拖着看
    var isClean = false {
        didSet {
            guard isClean != oldValue else { return }
            UIView.animate(withDuration: 0.2) { self.danmaku.alpha = self.isClean || self.card.frame.width < 240 ? 0 : 1 }
            zoom.isClean = isClean
            if !isClean { unzoom() }
        }
    }
    private lazy var zoom = MediaZoom(in: contentView, target: zoomer)
    var canZoom = true { didSet { zoom.canZoom = canZoom } }
    /// 手指刚撑开
    var onSpread: (() -> Void)? { didSet { zoom.onSpread = onSpread } }
    /// 停在放大的样子了，或者回到原样了
    var onZoom: ((Bool) -> Void)? { didSet { zoom.onZoom = onZoom } }
    /// 清屏里往里捏，退出清屏
    var onExitClean: (() -> Void)? { didSet { zoom.onExitClean = onExitClean } }
    /// 顶部频道栏占的高度，弹幕往下让开
    var topGap: CGFloat = 0 { didSet { if topGap != oldValue { setNeedsLayout() } } }
    func unzoom(animated: Bool = true) { zoom.unzoom(animated: animated) }

    /// 能放画面的范围：让开右侧的系统竖排栏或旁边的面板，底下的面板拉起来时让到它上面
    private var stageRect: CGRect {
        let width = bounds.width - safe.right
        guard obstruction > 0 else { return CGRect(x: 0, y: 0, width: width, height: bounds.height) }
        let top = min(safe.top, obstruction)
        return CGRect(x: 0, y: top, width: width, height: max(bounds.height - obstruction - top, 120))
    }

    /// 比例不变，最多裁掉一成来铺满。
    /// strip 是右边系统竖排栏的宽度：先试着连它底下一起铺满，不行再铺满它左边；都不行就顶到边，不裁或者裁一成能差不多铺满才裁。
    static func mediaSize(_ post: Post, in box: CGSize, strip: CGFloat = 0, cropping: Bool = true) -> CGSize {
        if post.live != nil { return CGSize(width: box.width - strip, height: box.height) }
        // 每张图比例不一样，玻璃条不跟着变，一直按铺满算
        return post.isGallery ? box : mediaSize(aspect: CGFloat(post.aspect), in: box, strip: strip, cropping: cropping)
    }

    static func mediaSize(aspect a: CGFloat, in box: CGSize, strip: CGFloat = 0, cropping: Bool = true) -> CGSize {
        let clear = CGSize(width: box.width - strip, height: box.height)
        guard clear.width > 0, box.height > 0, a > 0 else { return box }
        func fit(_ b: CGSize) -> CGSize { a > b.width / b.height ? CGSize(width: b.width, height: b.width / a) : CGSize(width: b.height * a, height: b.height) }
        guard cropping else { return fit(clear) }
        let limit: CGFloat = 1 / 0.9
        for b in [box, clear] {
            let s = fit(b)
            if max(b.width / s.width, b.height / s.height) <= limit { return b }
        }
        let whole = fit(box)
        let cut = CGSize(width: min(whole.width * limit, box.width), height: min(whole.height * limit, box.height))
        return cut.width * cut.height >= box.width * box.height * 0.85 ? cut : whole
    }

    /// 评论停在左边时，画面往右挪，能让开多少让多少，大小不变。
    /// 右边放得下就在剩下的地方居中，放不下就挪到贴住屏幕右边；横屏视频本来就占满，不动
    private func aside(_ x: CGFloat, _ width: CGFloat, in stage: CGRect) -> CGFloat {
        guard dock > 0, x < dock else { return x }
        let clear = stage.width - dock
        return max(x, width <= clear ? dock + (clear - width) / 2 : min(dock, stage.width + systemRight - width))
    }

    private func mediaRect(_ aspect: CGFloat, in stage: CGRect) -> CGRect {
        let size = Self.mediaSize(aspect: aspect, in: CGSize(width: stage.width + systemRight, height: stage.height), strip: systemRight, cropping: obstruction == 0)
        // 画面上下有留边时往上挪一点，不放正中间：上面留四成、下面留六成（给文案和玻璃条），和抖音一样
        let roomy = stage.height - size.height
        let mid = obstruction == 0 && roomy > 40 ? stage.minY + size.height / 2 + roomy * 0.4 : stage.midY
        // 比系统栏左边还宽的，按整块屏居中
        let midX = size.width > stage.width + 1 ? stage.midX + systemRight / 2 : stage.midX
        return CGRect(x: aside(midX - size.width / 2, size.width, in: stage), y: mid - size.height / 2, width: size.width, height: size.height)
    }
}
