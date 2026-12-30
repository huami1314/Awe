// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI

/// 看视频。画面上只有底下一条玻璃，其余都在它里面
struct WatchScreen: View {
    let model: FeedModel
    var isFront = true
    /// 四条主要的流：左右划着换
    var isMain = false

    @Environment(AweClient.self) private var client
    @Environment(Router.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("watch.up") private var upAction = WheelAction.quality
    @AppStorage("watch.right") private var rightAction = WheelAction.listen
    @AppStorage("watch.down") private var downAction = WheelAction.save
    @AppStorage("watch.left") private var leftAction = WheelAction.recommend
    @AppStorage("watch.up.gallery") private var galleryUp = WheelAction.comments
    @AppStorage("watch.right.gallery") private var galleryRight = WheelAction.link
    @AppStorage("watch.down.gallery") private var galleryDown = WheelAction.save
    @AppStorage("watch.left.gallery") private var galleryLeft = WheelAction.recommend
    @AppStorage("watch.authorSwipe") private var authorSwipe = true
    @AppStorage("watch.background") private var playbackMode = PlaybackMode.clean
    @AppStorage("watch.dataStyle") private var dataStyle = DataPresentation.sheet
    @State private var popup: WheelRequest?
    @State private var request: WheelRequest?
    @State private var heldID: String?
    @AppStorage("tap.full") private var fullTap = TapAction.like
    @AppStorage("play.autonext") private var autoNext = false
    @AppStorage("copy.caption") private var copyCaption = true
    @AppStorage("copy.avatar") private var copyAvatar = true
    @AppStorage("copy.name") private var copyName = true
    @State private var copyFrames: [CopySpot: CGRect] = [:]
    @State private var audioFile: AudioFile?
    @State private var makingMovie = false
    @State private var exportingAudio = false
    @AppStorage("tap.layout") private var tapLayout = TapLayout.full
    @AppStorage("tap.left") private var tapLeft = TapAction.like
    @AppStorage("tap.right") private var tapRight = TapAction.comment
    @AppStorage("tap.top") private var tapTop = TapAction.like
    @AppStorage("tap.bottom") private var tapBottom = TapAction.comment
    @State private var hearts = Hearts()
    @State private var showsPanel = false
    @State private var sheetHeight: CGFloat = 0
    @State private var isClosing = false
    @State private var scrub: Double?
    /// 正在写弹幕
    @State private var writes = false
    /// 按住倍速时滑到了锁定的位置
    @State private var locksSpeed = false
    /// 长按滑动时的轮盘：圆心、当前选中的那颗
    @AppStorage("pad.autoFold") private var autoFold = false
    @AppStorage("pad.foldSeconds") private var foldSeconds = 3
    @State private var folded = false
    @GestureState private var barTouched = false
    @State private var barWake = 0
    @State private var wheelTouch = CGPoint.zero
    @State private var wheelCenter: CGPoint?
    @State private var wheelMain: Int?
    /// 松手落在清晰度上之后，档位条出现在这个高度（nil = 不显示）
    @State private var pendingCommentAction: WheelRequest?
    @State private var selectedSeries: FeedModel?
    @State private var qualityAt: CGFloat?
    /// 文案展开了，和它能点的范围
    @State private var readsAll = false
    @State private var captionHit = CGRect.zero
    /// 工具条点开了；它正放着，按住的时候也算
    @State private var showsTools = false
    @State private var isToolsUp = false
    @State private var channelMenuOpen = false
    @State private var press = ToolPress()
    /// 系统把工具栏放在侧边（Duo 外屏、内屏横着）。没有侧栏时按钮放右下角
    @State private var hasStrip = Self.windowHasStrip
    private static var windowHasStrip: Bool {
        let safe = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first?.safeAreaInsets }.first ?? .zero
        return isStrip(max(safe.left, safe.right))
    }
    /// 直板机横过来两边也空着一截，那是灵动岛，不是侧栏
    private static func isStrip(_ side: CGFloat) -> Bool { side > 40 && !Orientation.shared.isSlab }
    /// 清屏：双指一放大就进来，只剩画面。里面再放大就停住
    @State private var isClean = false
    @State private var isZoomed = false
    /// 正横着划，在换流
    @State private var isSwiping = false
    /// 这一页在 Orientation 里的名字
    @State private var page = UUID()
    /// 第一次进来给一次手势提示
    @AppStorage("guide.seen") private var guideSeen = false
    @Namespace private var glass

    /// 横屏视频（宽大于高）才给横过来看
    private var isWideVideo: Bool { model.current.map { $0.live == nil && !$0.isGallery && $0.aspect > 1.05 } == true }

    private static let sideWidth: CGFloat = 372
    private static let panelFraction: CGFloat = 0.62
    /// 底下那一条离屏幕底边多远，让开系统的横杠。键盘出来时跟着上去
    private static func barBottom(_ safe: EdgeInsets) -> CGFloat { safe.bottom > 60 ? safe.bottom + 8 : max(safe.bottom - 12, 12) }

    var body: some View {
        GeometryReader { geo in
            let safe = geo.safeAreaInsets, full = geo.size.height + safe.top + safe.bottom
            let fold = geo.fold, width = geo.size.width + safe.leading + safe.trailing
            // 直板机横过来就是全屏看：只有画面和弹幕，手势和竖着时一样。直接由屏幕形状算出来，转屏中途不会先闪一下别的布局
            let theater = width > full && Orientation.shared.isSlab
            // 展开的 Duo 和 iPad 够宽，面板停在视频旁边；窄屏从底下长上来
            let isWide = !theater && (geo.size.width >= 744 || (geo.size.width >= 640 && geo.size.width > geo.size.height))
            // 全屏看的时候底下那一条只在暂停、倍速、拖进度时出来，接着放就收走
            let isPaused = model.pool.clock.isPaused, isLive = model.current?.live != nil
            let hidesBar = theater && !isClean && !isLive && !isPaused && scrub == nil && model.pool.boost == nil
            // 已经横着就一直放开，翻到竖屏视频也不会突然转回去
            let turns = isFront && !router.showsLogin && (theater || isWideVideo && !showsPanel && !writes)
            // 只有右边多出来的才是 Duo 的竖排系统栏，画面要让开；直板机横过来两边一样宽，画面照整块屏居中
            let rail = safe.trailing > safe.leading + 1 ? safe.trailing : 0
            // 半折时面板一直在：立着用在下半屏，当书拿在右半边
            let side = fold.map { $0.isTabletop ? 0 : width - $0.first.maxX } ?? 0
            // 宽屏：胶囊原地长成面板，停在左边
            let docks = fold == nil && isWide && showsPanel
            // 视频页顶部的频道栏：竖屏、没系统侧栏（Duo 外屏不显示，展开/直板机才有）、没折、主流、非沉浸状态
            let showsChannels = isMain && fold == nil && rail == 0 && geo.size.height > geo.size.width && !isClean && !showsPanel && !writes
            let below = fold.map { $0.isTabletop ? full - $0.first.maxY : 0 } ?? (isWide ? 0 : sheetHeight)
            ZStack {
              ZStack {
                // 还没有作品时点空白处也能收起工具条，有了就由画面自己处理
                Color(AmbientView.base).onTapGesture { showsTools = false }
                pages(isLocked: theater) { m, isCurrent in
                    FeedPager(model: m, isFront: isCurrent && isFront, scene: scenePhase, playbackMode: playbackMode, isClean: isClean && isCurrent, canZoom: fold == nil && !showsPanel && !writes,
                              // 键盘也算在 safe.bottom 里，画面不跟着它动
                              safe: UIEdgeInsets(top: safe.top, left: safe.leading, bottom: min(safe.bottom, 40), right: fold == nil || side == 0 ? rail : side),
                              // 面板直接盖在画面上，画面不动。只有半折时才分成两半，各占一边
                              systemRight: fold == nil || side == 0 ? rail : 0, obstruction: fold == nil ? 0 : below,
                              dock: docks ? safe.leading + 12 + Self.sideWidth + 12 : 0, closesOnTap: showsTools || fold == nil && showsPanel,
                              isScrollEnabled: isWide || fold != nil || !showsPanel,
                              authorEnabled: authorSwipe && wheelCenter == nil && model.pool.boost == nil && !showsPanel && !writes && !showsTools && !isClean,
                              openAuthor: { router.open(.author($0.author)) },
                              onDoubleTap: doubleTapped, onTap: tapped,
                              onSpread: { withAnimation(Self.shrink) { isClean = true; showsTools = false; readsAll = false } },
                              onZoom: { on in withAnimation(Self.shrink) { isZoomed = on } },
                              onExitClean: { withAnimation(Self.shrink) { isClean = false; isZoomed = false } },
                              topGap: showsChannels ? 50 : 0)
                }
                if !model.posts.isEmpty {
                    HeartLayer(hearts: hearts)
                }
                if isMain, router.stream == .nearby, Locator.shared.city == nil { CityMissing() } else { FeedPlaceholder(model: model) }
                if fold == nil, let post = model.current {
                    let box = CGSize(width: width, height: full)
                    let media = FeedCell.mediaSize(post, in: box, strip: rail).width
                    // 画面铺到系统栏底下时，玻璃条也跟着放宽；那一栏只占上半截
                    let strip = media > box.width - rail + 1 ? 0 : rail
                    VStack(spacing: 12) {
                        // 面板开着、正在拖进度时让画面干净
                        let hidesText = isClean || theater || docks || scrub != nil || writes || post.live != nil
                        if post.live != nil && !isClean && !docks && !writes {
                            HStack(spacing: 6) {
                                Image(systemName: "waveform").foregroundStyle(Color.brand)
                                Text("直播中").contentFont(13, fallback: .caption.bold())
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12).frame(height: 32)
                            .glassEffect(.regular.tint(.black.opacity(0.14)), in: .capsule)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 6)
                            .allowsHitTesting(false)
                        }
                        if !hidesText, !post.isGallery {
                            DanmakuSwitch(write: write).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6).padding(.bottom, -14).transition(.opacity)
                        }
                        if !hidesText, !post.words.isEmpty {
                            CaptionText(post: post, isOpen: readsAll, hit: $captionHit).id(post.id).padding(.horizontal, 6)
                                .padding(.trailing, !hasStrip && (width - 460) / 2 <= CornerButtons.size.width + 24 ? CornerButtons.size.width + 4 : 0).transition(.opacity)
                        }
                        if post.isGallery, !docks, !isClean { PageBar(clock: model.pool.clock).padding(.horizontal, 16).allowsHitTesting(false) }
                        if writes {
                            DanmakuBar { try await model.pool.sendDanmaku($0) } close: { withAnimation(.smooth(duration: 0.3)) { writes = false } }
                                .transition(.blurReplace)
                        } else if isWide {
                            adaptiveDock(post, isOpen: docks, height: full - safe.top - 8 - Self.barBottom(safe),
                                         landscape: geo.size.width > geo.size.height)
                                .matchedTransitionSource(id: "panel", in: glass)
                                .transition(.blurReplace)
                        } else {
                            GlassBar(post: post, model: model, isCompact: theater && !isLive, clean: clean, locksSpeed: locksSpeed, scrub: $scrub, burst: { hearts.pop(at: $0, size: 40) }) {
                                // 横着没有地方放评论
                                guard !theater || isLive else { return }
                                opened(post)
                                // 面板还没长出来，玻璃条就先淡掉
                                if post.live == nil { sheetHeight = full * Self.panelFraction }
                            }
                            .frame(width: clean?.width(post)).frame(maxWidth: .infinity)
                            .matchedTransitionSource(id: "panel", in: glass)
                            .transition(.blurReplace)
                        }
                    }
                    .animation(.smooth(duration: 0.25), value: post.id)
                    .animation(.smooth(duration: 0.2), value: scrub == nil)
                        // 竖屏视频两边空着的时候，玻璃条收在画面里面
                        .frame(maxWidth: isWide ? docks ? Self.sideWidth : 340 : barWidth(media, in: box.width - strip), alignment: .leading)
                        .padding(.horizontal, 12)
                        // 系统栏在左边时，面板要让开它；胶囊矮，碰不到
                        .padding(.leading, docks ? safe.leading : 0)
                        .padding(.trailing, isWide ? 0 : strip)
                        .padding(.bottom, Self.barBottom(safe))
                        // 宽屏放左下角，中间留给视频自带的字幕
                        // 下限写 0，尺寸就只跟屏幕走。不然展开的面板比安全区高，整层会被它撑住，画面铺不到屏幕底
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: isWide ? .bottomLeading : .bottom)
                        .opacity(sheetHeight > 40 || isSwiping ? 0 : 1)
                        .animation(.smooth(duration: 0.2), value: sheetHeight > 40 || isSwiping)
                        .opacity(hidesBar ? 0 : 1)
                        .animation(.smooth(duration: 0.35), value: hidesBar)
                }
                // 玻璃条被面板盖住，或者在半折的另一半时，图集的进度留在图下面
                if fold != nil || below > 40 || docks, model.current?.isGallery == true {
                    PageBar(clock: model.pool.clock).frame(maxWidth: 240).padding(.horizontal, 24)
                        .padding(.leading, docks ? Self.sideWidth + 12 + safe.leading : 0)
                        .padding(.trailing, fold == nil ? safe.trailing : side)
                        // 当书拿时底下还有进度条，让到它上面
                        .padding(.bottom, below > 40 ? below + 12 : docks ? Self.barBottom(safe) : Self.barBottom(safe) + 56)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
                // 玻璃条被面板盖住的时候，倍速提示浮在画面上
                if let b = model.pool.boost, below > 40 || docks {
                    SpeedLabel(speed: b, locks: locksSpeed).padding(.horizontal, 18).frame(height: 44).glassEffect(.regular, in: .capsule)
                        .padding(.top, safe.top + 12).padding(.trailing, safe.trailing)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .transition(.opacity)
                }
              }
              .animation(.smooth(duration: 0.2), value: model.pool.boost == nil)
              .sensoryFeedback(trigger: model.pool.boost != nil) { was, now in now && !was ? .impact(weight: .medium, intensity: 0.9) : nil }
              .gesture(SpeedHold(pool: model.pool, locks: $locksSpeed, size: CGSize(width: width, height: full), wheelOnly: model.current?.isGallery == true,
                                 wheel: WheelHold(began: { wheelBegan($0, fixed: $1, width: width, full: full) },
                                                  moved: { wheelMain = $0 }, ended: wheelEnded, cancelled: { wheelMain = nil }), copyAt: copyAt) {
                  model.current.map { $0.live == nil } == true && !writes
              })
              .overlay {
                  if let c = wheelCenter, let post = model.current {
                      RadialWheel(center: c, anchor: UnitPoint(x: wheelTouch.x / max(width, 1), y: wheelTouch.y / max(full, 1)), petals: wheelPetals(post), selected: wheelMain)
                  }
              }
              .overlay {
                  if let y = qualityAt, let post = model.current {
                      QualityPicker(width: width, y: y, levels: [.auto] + post.qualities,
                                    current: model.pool.clock.pendingQuality ?? model.pool.clock.quality,
                                    pick: { model.pool.setQuality($0); withAnimation(.smooth(duration: 0.2)) { qualityAt = nil } },
                                    dismiss: { withAnimation(.smooth(duration: 0.2)) { qualityAt = nil } })
                          .transition(.opacity)
                  }
              }
              .animation(.smooth(duration: 0.2), value: qualityAt)
              .sensoryFeedback(.selection, trigger: wheelMain)
              if let fold, let post = model.current {
                  deck(post, in: fold.second, trailing: fold.isTabletop ? 0 : safe.trailing, holdsControls: fold.isTabletop,
                       bottom: max(min(safe.bottom, 40) - 12, 12))
                      // 工具条开着时，点评论这边也是先收起它
                      .overlay { if showsTools { Color.clear.contentShape(.rect).onTapGesture { showsTools = false } } }
                  if !fold.isTabletop {
                      // 当书拿：进度和前后翻放左页底下，和右页的输入框在一条线上。作者和文案右页里有，这里不重复
                      controls(post).padding(.horizontal, 16)
                          .padding(.bottom, Self.barBottom(safe))
                          .frame(width: fold.first.width, height: fold.first.height, alignment: .bottom)
                          .position(x: fold.first.midX, y: fold.first.midY)
                          .transition(.opacity)
                  }
              }
              // 顶部：当前频道的胶囊（居左，划动在胶囊里反馈切换）+ 搜索
              if showsChannels {
                  HStack(alignment: .top, spacing: 10) {
                      ChannelBar(expanded: $channelMenuOpen, isSwiping: isSwiping)
                          .background { if channelMenuOpen { channelMenuObserver } }
                          .onDisappear { channelMenuOpen = false }
                      Spacer(minLength: 8)
                      if isWideVideo, Orientation.shared.isSlab { theaterEntry }
                      Button { router.open(.search) } label: {
                          Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                              .frame(width: 40, height: 40).contentShape(.circle)
                              .glassEffect(.regular.tint(.black.opacity(0.07)), in: .circle)
                      }
                      .buttonStyle(.plain)
                      .accessibilityLabel("搜索")
                  }
                  .padding(.horizontal, 14)
                  .padding(.top, safe.top + 2)
                  .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
              } else if isMain, !theater {
                  StreamFlash(stream: router.stream, isSwiping: isSwiping)
                      .position(x: (width - safe.trailing + safe.leading) / 2, y: press.barY)
              }
              if !hasStrip, !isClean, !theater {
                  // 胶囊旁边放得下就和它齐平，放不下就在它上面；桌面那样立着时在上半屏的画面角上
                  let isBeside = (width - 460) / 2 > CornerButtons.size.width + 24
                  let bottom = fold.map { $0.first.maxY - 20 } ?? full - Self.barBottom(safe) - (isBeside ? 0 : 54 + 12)
                  CornerButtons(press: press, isOpen: isToolsUp, title: isMain ? "消息" : "返回", symbol: isMain ? "bubble" : "chevron.backward",
                                badge: isMain ? router.allUnread : 0, isShown: sheetHeight <= 40 && !writes && scrub == nil) { isMain ? router.open(.messages) : router.back() }
                      .position(x: width - (isBeside ? 20 : 12) - CornerButtons.size.width / 2, y: bottom - CornerButtons.size.height / 2)
              }
              WatchTools(model: model, isMain: isMain, press: press, namesOnRight: press.center.x < width / 2,
                         room: hasStrip ? full - press.center.y - (isWide ? 0 : Self.barBottom(safe) + 54 - 10) : press.center.y, opensUp: !hasStrip, isOpen: $showsTools) { up in
                  isToolsUp = up
                  // 从底下长上来的面板会盖住工具条；停在旁边的不碍事
                  if up, !isWide { showsPanel = false }
              }
              .position(press.center)
              // 单独进来看的横屏视频：右上角放全屏入口（主流那条在频道栏旁边）
              if !isMain, isWideVideo, Orientation.shared.isSlab, !theater, !isClean, !showsPanel, !writes, sheetHeight <= 40 {
                  theaterEntry
                      .padding(.trailing, 14).padding(.top, safe.top + 2)
                      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                      .transition(.opacity)
              }
              // 全屏看时的退出，和底下那一条一起进出
              if theater {
                  Button { Orientation.shared.turn(landscape: false) } label: {
                      Image(systemName: "chevron.down")
                          .font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                          .frame(width: 44, height: 44).contentShape(.circle)
                          .glassEffect(.regular.tint(.black.opacity(0.12)), in: .circle)
                  }
                  .buttonStyle(.plain).accessibilityLabel("退出全屏")
                  .opacity(!isClean && (isPaused || isLive) ? 1 : 0)
                  .animation(.smooth(duration: 0.35), value: !isClean && (isPaused || isLive))
                  .position(x: safe.leading + 12 + 22, y: safe.top + 12 + 22)
              }
            }
            // 转屏、折叠以后按钮换了地方
            .onChange(of: geo.frame(in: .global)) { showsTools = false; channelMenuOpen = false }
            .onChange(of: turns) { _, on in Orientation.shared.allowLandscape(on, for: page) }
            .onChange(of: fold != nil) { _, on in if on { isClean = false } }
            .coordinateSpace(.named("watch"))
            .onPreferenceChange(CopyFrames.self) { copyFrames = $0 }
            .ignoresSafeArea()
            // 图文笔记：宽屏上一打开正文和评论就在旁边
            .onAppear { if model.opensDetail, isWide, fold == nil { showsPanel = true }; Orientation.shared.allowLandscape(turns, for: page) }
            .onDisappear { Orientation.shared.allowLandscape(false, for: page) }
            .sheet(isPresented: Binding(get: { showsPanel && !isWide && fold == nil }, set: { if !$0 { showsPanel = false } }), onDismiss: {
                if let item = pendingCommentAction {
                    pendingCommentAction = nil
                    runCommentAction(item)
                }
            }) {
                if let post = model.current {
                    PostPanel(post: post, model: model, perform: { item in
                        // 先收起评论弹层，再展示分享、画质、作品数据等弹层。
                        if item.action == .picture { runCommentAction(item); return }
                        pendingCommentAction = item
                        showsPanel = false
                    }) { showsPanel = false }
                        .id(post.id)
                        // 面板上沿的位置：图集的进度条贴着它
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY - $0.safeAreaInsets.top } action: { top in
                            if showsPanel, !isClosing { sheetHeight = max(full - top, 0) }
                        }
                        // 不用 .large：到了那一档系统会在底下垫实色，就不透了
                        .presentationDetents([.fraction(Self.panelFraction), .fraction(0.98)])
                        .presentationDragIndicator(.visible)
                        .preferredColorScheme(.dark)
                        .quietSheet(dim: 0.28)
                        // 拉到全屏也不让系统在后面加黑，和半屏时一样透
                        .presentationBackgroundInteraction(.enabled)
                        .presentationContentInteraction(.scrolls)
                        .navigationTransition(.zoom(sourceID: "panel", in: glass))
                        .background { SheetClosing { closePanel() } }
                }
            }
        }
        .background(Color(AmbientView.base))
        .overlay {
            if isMain, isFront, !guideSeen, !model.posts.isEmpty, !isClean {
                GuideOverlay { guideSeen = true }.transition(.opacity)
            }
        }
        .fullScreenCover(item: $popup) { item in
            WorkSheet(request: item, popup: true)
                .presentationBackground(.clear)
        }
        .sheet(item: Binding(get: { model.selectingSeries }, set: { model.selectingSeries = $0 }), onDismiss: {
            guard let next = selectedSeries else { return }
            selectedSeries = nil
            if case .series(let current) = router.path.last, current === model {
                var path = router.path
                path[path.count - 1] = .series(next)
                router.path = path
            } else {
                router.open(.series(next))
            }
        }) { post in
            EpisodePanel(post: post) { next in
                selectedSeries = next
                model.selectingSeries = nil
            }
            .presentationDetents([.fraction(Self.panelFraction), .fraction(0.98)])
            .presentationDragIndicator(.visible)
            .preferredColorScheme(.dark)
            .quietSheet(dim: 0.28)
            .presentationContentInteraction(.scrolls)
        }
        .sheet(item: $audioFile) { file in
            AudioExport(file: file).onDisappear { file.remove() }
        }
        .sheet(item: $request) { item in
            if item.action == .recommend || item.action == .forward {
                ShareSheet(post: item.post, recommending: item.action == .recommend, forwarding: item.action == .forward)
            } else {
                WorkSheet(request: item)
            }
        }
        .immersive()
        .navigationBarBackButtonHidden()
        .navigationBarTitleDisplayMode(.inline)
        .onGeometryChange(for: Bool.self) { Self.isStrip(max($0.safeAreaInsets.leading, $0.safeAreaInsets.trailing)) } action: { hasStrip = $0; showsTools = false }
        .toolbar {
            // 侧边最多两颗：私信有未读，一直看得见；别的都在工具里
            if hasStrip, !isClean {
                if isMain {
                    ToolbarItem(placement: .topBarTrailing) { Button("消息", systemImage: "bubble") { router.open(.messages) }.badge(router.allUnread) }
                } else {
                    ToolbarItem(placement: .topBarLeading) { Button("返回", systemImage: "chevron.backward", action: router.back) }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: press.tap) {
                        Label {
                            Text(isToolsUp ? "收起工具" : "工具")
                        } icon: {
                            if !isToolsUp, Updater.shared.hasNews { Image(uiImage: ToolIcon.withNews) } else { Image(systemName: isToolsUp ? "xmark" : "slider.horizontal.3") }
                        }
                    }
                }
            }
        }
        .task(id: "\(isFront)|\(ObjectIdentifier(model))|\(Locator.shared.city?.code ?? "")") {
            guard isFront else { return }
            if isMain, router.stream == .nearby { await Locator.shared.locateIfNeeded() }
            await model.loadIfNeeded()
        }
        .background { BarPress(press: press).ignoresSafeArea() }
        .onChange(of: ObjectIdentifier(model)) {
            // 换了一条流
            cancelWheel()
            showsPanel = false; showsTools = false; writes = false; readsAll = false; scrub = nil; isClean = false
        }
        .onChange(of: isFront) { _, front in
            guard !front else { return }
            cancelWheel()
            showsPanel = false; showsTools = false; writes = false; channelMenuOpen = false
        }
        .onChange(of: model.current?.id) {
            cancelWheel()
            writes = false; readsAll = false; showsTools = false; isZoomed = false; channelMenuOpen = false
        }
        .onChange(of: scenePhase) { _, phase in if phase != .active { cancelWheel(); channelMenuOpen = false } }
        .onChange(of: showsPanel) { _, on in if on { showsTools = false } else { closePanel() } }
    }

    /// 菜单展开时才观察播放和互动变化。键盘、辅助功能也能触发这些操作。
    private var channelMenuObserver: some View {
        let r = model.current.map { Reactions.of($0) }
        let dismiss = { channelMenuOpen = false }
        return ChannelMenuTouchObserver(onDismiss: dismiss)
            .onChange(of: [showsTools, isSwiping, isZoomed, readsAll, router.showsLogin, model.pool.clock.isPaused], dismiss)
            .onChange(of: [r?.isLiked, r?.isCollected, r?.isFollowed], dismiss)
            .onChange(of: r?.pokes, dismiss)
            .onChange(of: [model.pool.rate, model.pool.boost], dismiss)
            .onChange(of: scrub, dismiss)
            .onChange(of: [model.index, router.path.count], dismiss)
            .onChange(of: router.stream, dismiss)
            .onChange(of: Locator.shared.city?.code, dismiss)
            .transition(.identity)
    }

    /// 主要的四条流横着排，一次划一条；别的地方点进来的就这一条
    @ViewBuilder private func pages(isLocked: Bool, @ViewBuilder _ page: @escaping (FeedModel, Bool) -> some View) -> some View {
        if isMain {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(StreamOrder.shared.shown, id: \.self) { s in
                        let m = router.model(s)
                        ZStack {
                            Color(AmbientView.base).onTapGesture { showsTools = false }
                            if !m.posts.isEmpty { page(m, s == router.stream) } else if s != router.stream { ProgressView().controlSize(.large) }
                        }
                        .containerRelativeFrame([.horizontal, .vertical])
                        // 露出来就先拉好。还不知道在哪个城市的不在这里问
                        .task { if s != .nearby || Locator.shared.city != nil { await m.loadIfNeeded() } }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: Binding(get: { router.stream }, set: { if let s = $0, isFront { router.stream = s } }))
            .scrollIndicators(.hidden)
            .scrollDisabled(showsPanel || writes || showsTools || isClean || isLocked)
            .onScrollPhaseChange { old, phase, at in
                isSwiping = phase == .interacting || phase == .decelerating
                // 已经在最前面了还往右拉：回首页
                if old == .interacting, phase != .interacting, at.geometry.contentOffset.x < -44 { router.back() }
            }
        } else if !model.posts.isEmpty {
            page(model, true)
        }
    }

    private static let shrink = Animation.spring(duration: 0.36, bounce: 0.14)
    private var clean: GlassBar.Clean? {
        guard isClean else { return nil }
        return .init(isZoomed: isZoomed) { withAnimation(Self.shrink) { isClean = false } } restore: { model.onUnzoom?() }
    }

    /// 宽屏上的胶囊和评论面板是同一块玻璃：点一下从原地往上长，收起来又缩回胶囊。
    /// 里面的东西贴着上沿走，头像和名字从胶囊里一路升到面板顶上
    @ViewBuilder private func adaptiveDock(_ post: Post, isOpen: Bool, height: CGFloat, landscape: Bool) -> some View {
        if autoFold && UIDevice.current.userInterfaceIdiom == .pad && landscape && !isOpen && !isClean && post.live == nil {
            let idle = !barTouched && scrub == nil && !model.pool.clock.isPaused && !showsTools && wheelCenter == nil && !writes && model.pool.boost == nil
            let compact = folded && idle
            // 同一个 340 pt 内容层始终左对齐。只改变玻璃和裁剪窗口的右端。
            GlassBar(post: post, model: model, hasGlass: false, folded: compact, locksSpeed: locksSpeed,
                     scrub: $scrub, burst: { hearts.pop(at: $0, size: 40) }) { opened(post) }
                .frame(width: 340, height: 54, alignment: .leading)
                .simultaneousGesture(DragGesture(minimumDistance: 0).updating($barTouched) { _, state, _ in state = true })
                .allowsHitTesting(!compact)
                .accessibilityHidden(compact)
                .frame(width: compact ? 54 : 340, height: 54, alignment: .leading)
                .clipShape(.capsule)
                .glassEffect(.regular, in: .capsule)
                .overlay(alignment: .leading) {
                    if compact {
                        Button {
                            folded = false
                            barWake += 1
                        } label: {
                            Color.clear.frame(width: 54, height: 54).contentShape(.circle)
                        }
                        .buttonStyle(.plain).accessibilityLabel("展开作者信息和进度")
                    }
                }
                .frame(width: 340, height: 54, alignment: .leading)
                .animation(.smooth(duration: 0.38), value: compact)
                .task(id: "\(post.id)-\(idle)-\(barWake)-\(foldSeconds)") {
                    folded = false
                    guard idle else { return }
                    do { try await Task.sleep(for: .seconds(max(1, foldSeconds))) } catch { return }
                    if !Task.isCancelled { folded = true }
                }
                .onDisappear { folded = false }
        } else {
            dock(post, isOpen: isOpen, height: height)
        }
    }

    private func dock(_ post: Post, isOpen: Bool, height: CGFloat) -> some View {
        let width: CGFloat = isOpen ? Self.sideWidth : clean?.width(post) ?? 340, shape = RoundedRectangle(cornerRadius: isOpen ? 32 : 27, style: .continuous)
        return ZStack(alignment: .topLeading) {
            if isOpen {
                // 一开始就按最终大小排好，长的过程里不重排
                PostPanel(post: post, model: model, isDocked: true, perform: { item in showsPanel = false; runCommentAction(item) }) { withAnimation(.smooth(duration: 0.4)) { showsPanel = false } }
                    .id(post.id)
                    .frame(width: Self.sideWidth, height: height)
                    .transition(.opacity)
            } else {
                GlassBar(post: post, model: model, clean: clean, hasGlass: false, locksSpeed: locksSpeed, scrub: $scrub, burst: { hearts.pop(at: $0, size: 40) }) { opened(post) }
                    .frame(width: width)
                    .transition(.opacity)
            }
        }
        .frame(width: width, height: isOpen ? height : isClean ? 44 : 54, alignment: .topLeading)
        .clipShape(shape)
        .glassEffect(.regular.tint(.black.opacity(isOpen ? 0.28 : 0)), in: shape)
    }

    /// 半折时的另一半：上面一条进度和前后翻，下面是作品详情和评论。直接写在底色上，不再套卡片
    private func deck(_ post: Post, in area: CGRect, trailing: CGFloat, holdsControls: Bool, bottom: CGFloat) -> some View {
        VStack(spacing: 0) {
            if holdsControls { controls(post).padding(.horizontal, 16).padding(.top, 14) }
            PostPanel(post: post, model: model, isDocked: true, bottomGap: bottom, perform: runCommentAction) {}
                .id(post.id)
        }
        .padding(.trailing, trailing)
        .frame(width: area.width, height: area.height)
        .position(x: area.midX, y: area.midY)
        .transition(.opacity)
    }

    /// 半折时的进度和前后翻
    private func controls(_ post: Post) -> some View {
        HStack(spacing: 10) {
            if writes {
                DanmakuBar { try await model.pool.sendDanmaku($0) } close: { withAnimation(.smooth(duration: 0.3)) { writes = false } }
            } else {
                if !post.isGallery, post.live == nil { DanmakuSwitch(write: write).padding(.trailing, -20) }
                GlassBar(post: post, model: model, isCompact: true, locksSpeed: locksSpeed, scrub: $scrub) {}
                step("上一条", "chevron.up", -1).disabled(model.index == 0)
                step("下一条", "chevron.down", 1)
            }
        }
    }

    private func step(_ name: String, _ symbol: String, _ by: Int) -> some View {
        Button(name, systemImage: symbol) { model.onStep?(by) }
            .labelStyle(.iconOnly).font(.system(size: 16, weight: .semibold)).buttonStyle(.plain)
            .frame(width: 44, height: 44).contentShape(.circle)
            .glassEffect(.regular, in: .circle)
    }

    /// 画面差不多和屏幕一样宽时，左右边跟画面对齐；画面窄就收在它里面
    private func barWidth(_ media: CGFloat, in stage: CGFloat) -> CGFloat {
        media > stage - 60 ? 460 : min(max(media - 24, 300), 460)
    }

    // MARK: 轮盘

    private func runCommentAction(_ item: WheelRequest) {
        guard isFront, item.post.id == model.current?.id, item.post.live == nil else { return }
        wheelPetals(item.post, only: item.action).first?.run()
    }

    private func wheelPetals(_ post: Post, y: CGFloat? = nil, only: WheelAction? = nil) -> [WheelPetal] {
        let tools = PostTools(post: post, model: model, client: client, router: router)
        let actions = post.isGallery ? [galleryUp, galleryRight, galleryDown, galleryLeft] : [upAction, rightAction, downAction, leftAction]
        return (only.map { [$0] } ?? actions).map { action in
            switch action {
            case .cover:
                return WheelPetal(icon: action.icon, title: action.label, run: tools.saveCover)
            case .shortLink:
                return WheelPetal(icon: action.icon, title: action.label, run: tools.copyShortLink)
            case .later:
                return WheelPetal(icon: action.icon, title: action.label, run: tools.addLater)
            case .clean:
                return WheelPetal(icon: action.icon, title: action.label) {
                    withAnimation(Self.shrink) { isClean = true; showsTools = false; readsAll = false }
                }
            case .autoNext:
                let enabled = model.isSeries || autoNext
                return WheelPetal(icon: enabled ? "repeat.circle.fill" : "repeat", title: action.label, value: enabled ? "已开启" : "已关闭", active: enabled) {
                    guard !model.isSeries else { router.say("合集按顺序播放"); return }
                    autoNext.toggle()
                    router.say(autoNext ? "已开启自动连播" : "已关闭自动连播")
                }
            case .picture:
                return WheelPetal(icon: action.icon, title: action.label) {
                    tools.savePicture(at: model.pool.clock.page)
                }
            case .movie:
                return WheelPetal(icon: action.icon, title: action.label) {
                    guard !makingMovie else { router.say("正在合成视频"); return }
                    makingMovie = true
                    Task {
                        defer { makingMovie = false }
                        await tools.saveMovie()
                    }
                }
            case .soundtrack:
                return WheelPetal(icon: action.icon, title: action.title(gallery: post.isGallery)) {
                    guard !exportingAudio else { router.say("正在提取音频"); return }
                    exportingAudio = true
                    Task {
                        defer { exportingAudio = false }
                        do { audioFile = try await tools.extractAudio() }
                        catch { /* 下载通知已显示错误 */ }
                    }
                }
            case .quality:
                let q = model.pool.clock.pendingQuality ?? model.pool.clock.quality
                return WheelPetal(icon: action.icon, title: "清晰度", value: q.title) {
                    guard !post.qualities.isEmpty else { router.say("当前视频没有其他清晰度"); return }
                    withAnimation(.smooth(duration: 0.2)) { qualityAt = y }
                }
            case .listen:
                return WheelPetal(icon: action.icon, title: "听抖音") { isMain ? router.listen(router.stream) : router.listen(model) }
            case .comments:
                return WheelPetal(icon: action.icon, title: "评论") { opened(post) }
            case .link:
                return WheelPetal(icon: action.icon, title: "复制链接") {
                    UIPasteboard.general.url = post.webURL
                    router.say("已复制链接")
                }
            case .collect:
                let r = Reactions.of(post)
                return WheelPetal(icon: r.isCollected ? "star.fill" : action.icon, title: r.isCollected ? "取消收藏" : "收藏") {
                    r.toggleCollect(post, client: client, router: router)
                }
            case .save:
                return WheelPetal(icon: post.isGallery ? "photo.stack" : action.icon, title: post.isGallery ? "保存全部" : "直接保存", run: tools.save)
            case .dislike:
                return WheelPetal(icon: action.icon, title: "不感兴趣", run: tools.dislike)
            case .pip, .audio:
                let mode: PlaybackMode = action == .pip ? .window : .audio
                let selected = mode == playbackMode
                let icon = mode == .window ? (selected ? "pip.exit" : "pip.enter") : (selected ? "speaker.wave.2.fill" : "speaker.slash")
                return WheelPetal(icon: icon, title: action.rawValue, value: selected ? "已开启" : "已关闭", active: selected) {
                    playbackMode = playbackMode.toggling(mode)
                    router.say(selected ? "后台播放已关闭" : "已开启" + mode.rawValue)
                }
            case .forward, .recommend, .info, .download:
                return WheelPetal(icon: action.icon, title: action == .recommend ? "推荐" : action.label) {
                    let item = WheelRequest(action: action, post: post)
                    if action == .download || (action == .info && dataStyle == .popup) { popup = item }
                    else { request = item }
                }
            }
        }
    }

    private func wheelBegan(_ p: CGPoint, fixed: Bool, width: CGFloat, full: CGFloat) {
        guard !isClean, !showsPanel, let post = model.current, post.live == nil else { return }
        heldID = post.id
        // 圆心收一收，让四颗都落在屏幕里
        let edge = VideoWheel.radius + 70
        wheelTouch = p
        let x = min(edge, width / 2), y = min(edge, full / 2)
        withAnimation(.spring(duration: 0.23, bounce: 0.18)) {
            wheelCenter = fixed ? CGPoint(x: width / 2, y: full / 2) :
                CGPoint(x: min(max(p.x, x), width - x), y: min(max(p.y, y), full - y))
        }
        wheelMain = nil
    }

    private func copyAt(_ p: CGPoint) -> Bool {
        guard !isClean, !showsPanel, let post = model.current else { return false }
        let text: String
        let note: String
        if copyCaption, copyFrames[.caption]?.contains(p) == true {
            text = post.caption
            note = "已复制发布文案"
        } else if copyAvatar, copyFrames[.avatar]?.contains(p) == true {
            guard let url = post.authorPage else { router.say("暂无作者主页链接"); return true }
            text = url.absoluteString
            note = "已复制作者主页链接"
        } else if !folded, copyName, copyFrames[.name]?.contains(p) == true {
            PostTools(post: post, model: model, client: client, router: router).copyIdentity()
            return true
        } else { return false }
        guard !text.isEmpty else { router.say("暂无可复制内容"); return true }
        UIPasteboard.general.string = text
        router.say(note)
        return true
    }

    private func cancelWheel() {
        wheelCenter = nil
        wheelMain = nil
        heldID = nil
        qualityAt = nil
    }

    private func wheelEnded() {
        let center = wheelCenter, m = wheelMain
        withAnimation(.easeIn(duration: 0.14)) { wheelCenter = nil }
        wheelMain = nil
        defer { heldID = nil }
        guard isFront, scenePhase == .active, let post = model.current, heldID == post.id, let center, let m else { return }
        let petals = wheelPetals(post, y: center.y)
        if petals.indices.contains(m) { petals[m].run() }
    }

    private func closePanel() {
        isClosing = true
        sheetHeight = 0
    }

    private func opened(_ post: Post) {
        isClosing = false
        if let room = post.live { router.open(.live(room, "panel", glass)) } else { withAnimation(.smooth(duration: 0.4)) { showsPanel = true } }
    }

    /// 面板收起来，玻璃条变成输入框
    private func write() {
        guard client.session == .signedIn else { router.showsLogin = true; return }
        DanmakuSettings.shared.isOn = true
        client.composeBegan()
        showsPanel = false
        withAnimation(.smooth(duration: 0.3)) { writes = true }
    }

    private func tapped(_ post: Post, at point: CGPoint) -> Bool {
        if showsTools { showsTools = false; return true }
        if isClean { return false }
        if writes { withAnimation(.smooth(duration: 0.3)) { writes = false }; return true }
        if showsPanel { withAnimation(.smooth(duration: 0.4)) { showsPanel = false }; return true }
        if let room = post.live { router.open(.live(room, "panel", glass)); return true }
        if captionHit.contains(point) { withAnimation(.smooth(duration: 0.3)) { readsAll.toggle() }; return true }
        return false
    }

    private func doubleTapped(_ post: Post, at point: CGPoint, bounds: CGRect) {
        guard post.id == model.current?.id else { return }
        let action = tapLayout.action(full: fullTap, point: point, bounds: bounds,
                                      left: tapLeft, right: tapRight, top: tapTop, bottom: tapBottom)
        guard post.live == nil else { return }
        switch action {
        case .collect:
            Reactions.of(post).toggleCollect(post, client: client, router: router)
            return
        case .download:
            guard !post.isGallery else { router.say("接口下载仅支持视频"); return }
            popup = WheelRequest(action: .download, post: post)
            return
        case .save:
            PostTools(post: post, model: model, client: client, router: router).save()
            return
        case .like: break
        case .comment:
            if isZoomed { model.onUnzoom?() }
            isZoomed = false
            isClean = false
            writes = false
            opened(post)
            return
        }
        guard client.session == .signedIn else { router.showsLogin = true; return }
        let reaction = Reactions.of(post)
        let next = !reaction.isLiked
        if next { hearts.pop(at: point) }
        Hearts.buzz()
        reaction.setLike(next, post, client: client, router: router)
    }

    /// 「全屏观看」：频道栏旁边和单独看时共用
    private var theaterEntry: some View {
        Button { showsTools = false; Orientation.shared.turn(landscape: true) } label: {
            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 40, height: 40).contentShape(.circle)
                .glassEffect(.regular.tint(.black.opacity(0.07)), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("全屏观看")
    }
}

/// 系统面板开始关的那一刻就通知，SwiftUI 的 isPresented 要等关完才变
private struct SheetClosing: UIViewControllerRepresentable {
    let action: () -> Void
    func makeUIViewController(context: Context) -> Probe { Probe() }
    func updateUIViewController(_ vc: Probe, context: Context) { vc.action = action }

    final class Probe: UIViewController {
        var action: (() -> Void)?
        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            guard let c = transitionCoordinator, c.isInteractive else { fire(); return }
            // 手指还按着时先不算，松手并且确定要关才通知
            c.notifyWhenInteractionChanges { [weak self] ctx in if !ctx.isCancelled { self?.fire() } }
        }
        /// 这个回调里系统关着动画，下一轮再动
        private func fire() { DispatchQueue.main.async { [action] in action?() } }
    }
}

private struct EpisodePanel: View {
    let post: Post
    let play: (FeedModel) -> Void
    @State private var episodes: Paged<Post>
    @Environment(\.dismiss) private var dismiss

    init(post: Post, play: @escaping (FeedModel) -> Void) {
        self.post = post
        self.play = play
        _episodes = State(initialValue: Paged<Post> { cursor in
            try await AweClient.shared.episodes(of: post, cursor: cursor)
        })
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(post.seriesTitle).font(.headline).lineLimit(2)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 36, height: 36) }
                    .buttonStyle(.plain).accessibilityLabel("关闭")
            }
            if !episodes.items.isEmpty {
                Button { select(0) } label: {
                    Label("从头顺序播放", systemImage: "play.fill")
                        .font(.subheadline.bold()).frame(maxWidth: .infinity).padding(.vertical, 6)
                }.buttonStyle(.glass)
            }
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(Array(episodes.items.enumerated()), id: \.element.id) { i, item in
                        row(item, i)
                    }
                    if let error = episodes.error {
                        Text(error.localizedDescription).font(.footnote)
                        Button("重新加载") { Task { await episodes.retry() } }.buttonStyle(.glass)
                    } else if episodes.hasMore {
                        ProgressView().padding().id(episodes.items.count)
                            .task { await episodes.loadMore() }
                    } else if episodes.items.isEmpty {
                        Text("暂无可播放的分集").foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.horizontal, 18).padding(.top, 22)
    }

    private func row(_ item: Post, _ i: Int) -> some View {
        let current = item.id == post.id
        return Button { select(i) } label: {
            HStack(spacing: 12) {
                Text("\(i + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Text(item.words.isEmpty ? "第 \(i + 1) 集" : item.words)
                    .font(.subheadline).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if current { Label("当前", systemImage: "waveform").font(.caption.bold()) }
            }
            .padding(.horizontal, 12).frame(minHeight: 56)
            .background(.white.opacity(current ? 0.18 : 0.055), in: .rect(cornerRadius: 14))
            .contentShape(.rect)
        }.buttonStyle(.plain)
    }

    private func select(_ index: Int) {
        guard episodes.items.indices.contains(index) else { return }
        let source = post
        let next = FeedModel(posts: episodes.items, start: index, cursor: episodes.cursor, hasMore: episodes.hasMore) { cursor in
            let page = try await AweClient.shared.episodes(of: source, cursor: cursor)
            return (page.items, page.next)
        }
        next.isSeries = true
        next.name = post.seriesTitle
        play(next)
    }
}
