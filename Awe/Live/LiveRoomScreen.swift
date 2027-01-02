// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import AweCore
import SwiftUI
import UIKit

/// 上下滑能翻到的那些直播间，从哪面墙进来就是哪面墙的顺序
@MainActor
enum LiveLineup { static var rooms: [LiveRoom] = [] }

private struct ProfileVisit {
    let roomID: String
    let depth: Int
    let fromAudience: Bool
}

/// SwiftUI 的 onDisappear 可能早于返回转场结束。这里等转场真正完成后再归还预览，
/// 返回手势经过信息流时先完整显示直播间封面。
private struct LiveExitCoordinator: UIViewControllerRepresentable {
    let begin: () -> Void
    let cancel: () -> Void
    let completion: () -> Void

    func makeUIViewController(context: Context) -> Probe { Probe() }
    func updateUIViewController(_ controller: Probe, context: Context) {
        controller.begin = begin
        controller.cancel = cancel
        controller.completion = completion
    }

    final class Probe: UIViewController {
        var begin: (() -> Void)?
        var cancel: (() -> Void)?
        var completion: (() -> Void)?
        private var pending = false

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            begin?()
            if let transition = transitionCoordinator {
                pending = true
                transition.animate(alongsideTransition: nil) { [weak self] context in
                    guard !context.isCancelled else {
                        self?.pending = false
                        self?.cancel?()
                        return
                    }
                    self?.complete()
                }
            } else if animated {
                pending = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in self?.complete() }
            } else {
                pending = true
                complete()
            }
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            complete()
        }

        private func complete() {
            guard pending else { return }
            pending = false
            completion?()
        }
    }
}

/// 直播间，上下滑换下一间
struct LiveRoomScreen: View {
    @Environment(AweClient.self) private var client
    @Environment(Router.self) private var router
    @State private var rooms: [LiveRoom]
    @State private var current: String
    @State private var position: ScrollPosition
    /// 手指翻的才算换房间。折叠、转屏时位置也会变，那不算
    @State private var isTurning = false
    @State private var writes = false
    @State private var lockedRoom: String?
    @State private var isLoading = false
    private let initialRoomID: String
    private let preview: LivePreviewHandoff?
    @State private var profileVisit: ProfileVisit?
    /// 返回转场已经开始。此时页面仍可能短暂收到场景变化，不再允许进入直播后台播放。
    @State private var exiting = false

    init(room: LiveRoom, preview: LivePreviewHandoff?) {
        let all = LiveLineup.rooms
        _rooms = State(initialValue: all.contains { $0.id == room.id } ? all : [room])
        _current = State(initialValue: room.id)
        _position = State(initialValue: ScrollPosition(id: room.id))
        initialRoomID = room.id
        self.preview = preview
    }

    var body: some View {
        GeometryReader { geo in
            let safe = keyboard(geo.safeAreaInsets)
            let box = CGSize(width: geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing, height: geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rooms) { r in
                        LivePage(room: r, isCurrent: r.id == current, box: box, safe: safe, fold: geo.fold, writes: $writes, lockedRoom: $lockedRoom,
                                 defaultIdentity: LiveGuest.shared.defaultIdentity(session: client.session),
                                 sharedPlayer: r.id == initialRoomID ? preview?.player : nil, profileVisit: $profileVisit, exiting: exiting)
                            .frame(width: box.width, height: box.height)
                            .clipped()
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition($position)
            .onScrollPhaseChange { _, phase in
                isTurning = phase != .idle
                if phase == .idle { Task { await more() } }
                if phase == .idle, position.viewID(type: String.self) != current { position.scrollTo(id: current) }
            }
            .onChange(of: position.viewID(type: String.self)) { _, id in if isTurning, let id { current = id } }
            .onChange(of: box) { position.scrollTo(id: current) }
            .scrollIndicators(.hidden)
            .scrollDisabled(writes || lockedRoom == current)
            .ignoresSafeArea()
        }
        .background(Color(AmbientView.base))
        .background {
            LiveExitCoordinator(
                begin: {
                    guard profileVisit == nil else { return }
                    if let last = router.path.last, case .author = last { return }
                    exiting = true
                },
                cancel: { exiting = false },
                completion: {
                    guard profileVisit == nil, let preview else { return }
                    if let last = router.path.last, case .author = last { return }
                    preview.finish()
                }
            )
        }
        .background { LiveBackGesture().allowsHitTesting(false) }
        .immersive()
        // 抖音直播间不显示时间和电量，顶上整行留给主播和观众
        .toolbarVisibility(.hidden, for: .navigationBar)
        .statusBarHidden()
        .task(id: current) {
            if preview == nil { client.warmUpLiveEntry() }
            await more()
        }
        // 极少数导航容器不会把子控制器的转场结束回调继续转发，这里做最终兜底。
        // 正常路径下 LiveExitCoordinator 已经归还播放器，重复调用不会执行第二次。
        .onDisappear {
            guard profileVisit == nil else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                preview?.finish()
            }
        }
    }

    private func keyboard(_ e: EdgeInsets) -> EdgeInsets {
        #if DEBUG
        // 模拟器接着硬键盘时不弹软键盘，用它核对排版
        if writes, let h = ProcessInfo.processInfo.environment["AWE_KEYBOARD"].flatMap(Double.init) { var e = e; e.bottom = h; return e }
        #endif
        return e
    }

    /// 快翻到底了接着拉
    private func more() async {
        guard !isLoading, let i = rooms.firstIndex(where: { $0.id == current }), i >= rooms.count - 3 else { return }
        isLoading = true
        defer { isLoading = false }
        guard let next = try? await client.liveRooms(reset: false) else { return }
        let have = Set(rooms.map(\.id))
        rooms += next.filter { !have.contains($0.id) }
    }
}

/// 一间：左上主播，右上观众，左下聊天，底部输入。横滑画面清屏或还原
private struct LivePage: View {
    let room: LiveRoom
    let isCurrent: Bool
    let box: CGSize
    let safe: EdgeInsets
    let fold: Fold?
    @Binding var writes: Bool
    @Binding var lockedRoom: String?
    private let isSharedPlayer: Bool
    private let exiting: Bool

    @Environment(AweClient.self) private var client
    @Environment(Router.self) private var router
    @Environment(\.scenePhase) private var phase
    @AppStorage("live.flying") private var flies = false
    @AppStorage("live.background") private var backgroundPlayback = false
    @State private var player: LivePlayer
    @State private var chat = LiveChat()
    @Namespace private var glass
    @State private var showsAudience = false
    @State private var audiencePosition = ScrollPosition(idType: String.self)
    @State private var selectedViewer: Author?
    @Binding var profileVisit: ProfileVisit?
    @State private var left = false
    @State private var entryTask: Task<Void, Never>?
    private enum Mode { case normal, clear, pip }
    @State private var mode = Mode.normal
    @State private var pip = LivePiP()
    @State private var chatFrame = CGRect.zero
    @GestureState private var touchingChat = false
    @State private var scrollingChat = false
    @State private var clearProgress: CGFloat = 0
    @State private var settling = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var isClear: Bool { mode != .normal }
    private var showsControls: Bool { mode == .normal || (mode == .clear && (clearProgress < 1 || settling)) }
    @State private var followState = LiveFollowState.unknown
    @State private var hearts = Hearts()
    @State private var heartButton = CGRect.zero
    @State private var identity: LiveIdentity
    @State private var switching = false
    @State private var connectToken = 0
    @State private var activityOwner = UUID()
    private enum Pause { case interruption, manual, pip }
    @State private var pause: Pause?
    @State private var audioRecovery: Task<Void, Never>?
    @State private var pausedAt: ContinuousClock.Instant?
    private enum Background { case audioOnly, disconnected }
    @State private var background: Background?
    @State private var uiShown = false

    init(room: LiveRoom, isCurrent: Bool, box: CGSize, safe: EdgeInsets, fold: Fold?, writes: Binding<Bool>, lockedRoom: Binding<String?>, defaultIdentity: LiveIdentity, sharedPlayer: LivePlayer?, profileVisit: Binding<ProfileVisit?>, exiting: Bool) {
        self.room = room
        self.isCurrent = isCurrent
        self.box = box
        self.safe = safe
        self.fold = fold
        self.isSharedPlayer = sharedPlayer != nil
        self.exiting = exiting
        self._writes = writes
        self._lockedRoom = lockedRoom
        self._profileVisit = profileVisit
        self._identity = State(initialValue: defaultIdentity)
        self._player = State(initialValue: sharedPlayer ?? LivePlayer())
    }

    /// 画面和各块内容放哪儿
    private struct Plan {
        var media: CGRect
        /// 顶上那行
        var top: CGRect
        /// 聊天和输入
        var talk: CGRect
        /// 操作按钮单独放右下角，不跟输入框挤一行
        var splitsActions = false
        /// 右边能用到哪儿
        var edge: CGFloat = 0
    }

    private var plan: Plan {
        let aspect = player.size.map { $0.width / max($0.height, 1) } ?? (room.isPortrait ? 9.0 / 16 : 16.0 / 9)
        let stage = fold?.first ?? CGRect(origin: .zero, size: box)
        let size = FeedCell.mediaSize(aspect: aspect, in: stage.size)
        var media = CGRect(x: stage.midX - size.width / 2, y: stage.midY - size.height / 2, width: size.width, height: size.height)
        // 状态栏收起来以后，内屏四边都能用；外屏右上角有摄像头孔，只有顶上那行要让。横着拿的普通 iPhone 两边照让
        let isRoomy = min(box.width, box.height) > 600, isUpright = box.height > box.width
        let left = isRoomy ? 12 : max(safe.leading, 12), top = isRoomy ? 14 : max(safe.top, 14)
        let right = isRoomy || isUpright ? 12 : max(safe.trailing, 12)
        let foot = safe.bottom > 60 ? safe.bottom + 8 : max(safe.bottom - 12, 12)
        let bar = CGRect(x: left, y: top, width: box.width - left - (isRoomy ? 12 : max(safe.trailing, 12)), height: 44)
        // 键盘出来后从底往上至少留这么高，不够就往画面上叠
        func talk(x: CGFloat, y: CGFloat, width: CGFloat) -> CGRect {
            let y = max(min(y, box.height - foot - 190), top + 52)
            return CGRect(x: x, y: y, width: width, height: max(box.height - y - foot, 54))
        }
        if let fold {
            // 立着：上半屏画面，下半屏聊天。当书拿：左边画面，右边全是文字
            let pane = fold.second
            if fold.isTabletop {
                return Plan(media: media, top: bar, talk: talk(x: left, y: pane.minY + 12, width: box.width - left - right))
            }
            let x = pane.minX + 12, w = pane.width - 12 - right
            return Plan(media: media, top: CGRect(x: x, y: top, width: w, height: 44), talk: talk(x: x, y: top + 56, width: w))
        }
        let gutter = media.minX
        if gutter > 240 {
            // 横过来看竖屏直播：聊天放画面左边的空地，不挡人
            let y = max(box.height * 0.36, bar.maxY + 12)
            return Plan(media: media, top: bar, talk: talk(x: left, y: y, width: gutter - left - 12), splitsActions: true, edge: box.width - right)
        }
        if size.height < box.height * 0.6 {
            // 竖着看横屏直播：画面在上，底下整块是聊天
            media.origin.y = bar.maxY + 12
            let y = media.maxY + 8
            return Plan(media: media, top: bar, talk: talk(x: left, y: y, width: box.width - left - right))
        }
        let isWide = box.width > box.height
        let y = max(box.height * (isWide ? 0.5 : 0.58), bar.maxY + 12)
        return Plan(media: media, top: bar, talk: talk(x: left, y: y, width: isWide ? 320 : box.width - left - right), splitsActions: isWide, edge: box.width - right)
    }

    var body: some View {
        let p = plan
        ZStack(alignment: .topLeading) {
            ZStack {
                Ambient(url: room.cover)
                LiveCanvas(layer: player.layer, media: p.media, chat: isClear || flies ? .zero : chatFrame,
                           enabled: isCurrent && !writes && !showsAudience, ready: mode == .pip,
                           spread: preparePiP, restore: restore, slide: slide, startPiP: startPiP)
                    .frame(width: box.width, height: box.height)
                // 封面是独立的上层遮罩，出帧后轻淡、失帧时恢复，不参与直播层的显隐。
                RemoteImage(url: room.cover, pixels: 1280)
                    .frame(width: p.media.width, height: p.media.height).clipped().position(x: p.media.midX, y: p.media.midY)
                    .opacity(player.hasVideoFrame ? 0 : 0.5)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: player.hasVideoFrame)
                    .allowsHitTesting(false)
                picture.frame(width: p.media.width, height: p.media.height).clipped().position(x: p.media.midX, y: p.media.midY)
            }
            .contentShape(.rect)
            // 只装在画面这一层：装在外面会把上面按钮的点击也抢走
            .onTapGesture { if writes { writes = false } }
            .gesture(PokeGesture(space: .named("live")) { like(at: $0) })
            HeartLayer(hearts: hearts)
            if pause != nil, !chat.hasEnded, player.error == nil {
                Button("继续播放", systemImage: "play.fill", action: resumePlayback)
                    .buttonStyle(.glass).controlSize(.large).holdsTaps()
                    .position(x: p.media.midX, y: p.media.midY)
            }
            if showsControls {
                ZStack(alignment: .topLeading) {
                    header(in: p.top).frame(width: p.top.width, height: p.top.height).offset(x: p.top.minX, y: p.top.minY)
                    talk(p).frame(width: p.talk.width, height: p.talk.height, alignment: .bottomLeading).offset(x: p.talk.minX, y: p.talk.minY)
                    if p.splitsActions {
                        actions.frame(width: p.edge, height: p.talk.maxY, alignment: .bottomTrailing).allowsHitTesting(!writes).opacity(writes ? 0 : 1)
                    }
                }
                .frame(width: box.width, height: box.height, alignment: .topLeading)
                .opacity(uiShown ? 1 : 0)
                .modifier(ClearSlide(progress: clearProgress, reduceMotion: reduceMotion))
                .allowsHitTesting(!isClear)
                .accessibilityHidden(isClear)
                .transition(.offset(y: 24).combined(with: .opacity))
            } else if mode == .pip { pipBar }
        }
        .frame(width: box.width, height: box.height, alignment: .topLeading)
        .overlay {
            if showsAudience { Color.clear.contentShape(.rect).onTapGesture { showsAudience = false } }
        }
        .sheet(isPresented: $showsAudience, onDismiss: {
            guard let person = selectedViewer, isCurrent else { return }
            selectedViewer = nil
            openProfile(person, fromAudience: true)
        }) {
            LiveAudiencePanel(chat: chat, count: onlineCount, position: $audiencePosition) { person in
                selectedViewer = person
                showsAudience = false
            }
            .mediaPanel(source: "audience", in: glass)
        }
        .coordinateSpace(.named("live"))
        .animation(.smooth(duration: 0.3), value: player.size)
        .onAppear {
            guard !uiShown else { return }
            withAnimation(.easeOut(duration: 0.26)) { uiShown = true }
        }
        // 连着翻过去的不连，停下来再开
        .task(id: isCurrent) {
            guard isCurrent else {
                if visitingProfile { profileVisit = nil; player.setMuted(false) }
                pause = nil
                pausedAt = nil
                background = nil
                leave(keepPreview: false)
                followState = .unknown
                return
            }
            left = false
            guard entryTask == nil else { return }
            if !isSharedPlayer { try? await Task.sleep(for: .milliseconds(200)) }
            guard !Task.isCancelled, isCurrent else { return }
            // 没开后台播放时，退到后台就不在后台偷偷连流
            if exiting || (phase == .background && !backgroundPlayback) { return }
            // 主页盖住直播间会取消视图任务，正在解析的线路仍属于本次进房。
            entryTask = Task { await enter() }
        }
        .onDisappear { if !visitingProfile { leave() } }
        .onChange(of: router.path.count, initial: true) { _, depth in
            guard isCurrent, let visit = profileVisit, visit.roomID == room.id, visit.depth == depth else { return }
            profileVisit = nil
            player.setMuted(false)
            if pause == .interruption, phase == .active { resumePlayback() }
            if visit.fromAudience, !chat.hasEnded { showsAudience = true }
            presentBackgroundActivity()
            Task { await refreshFollow() }
        }
        .onChange(of: isCurrent && (mode == .pip || showsAudience || touchingChat || scrollingChat)) { _, lock in
            if lock { lockedRoom = room.id } else if lockedRoom == room.id { lockedRoom = nil }
        }
        .onChange(of: pause != nil) { _, paused in pip.setPaused(paused) }
        .onChange(of: pip.stopped) {
            if let error = pip.failure { router.say("无法开启画中画：\(error)") }
            restore()
            if phase == .background { backgroundWithoutPiP() }
        }
        .task(id: phase == .background && mode == .pip && !pip.active) {
            guard phase == .background, mode == .pip, !pip.active, !exiting, !left else { return }
            // 系统关闭了自动画中画时，恢复用户原来的后台播放偏好。
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, !pip.active else { return }
            restore()
            backgroundWithoutPiP()
        }
        .onChange(of: client.generation) {
            guard isCurrent else { return }
            showsAudience = false
            audiencePosition = ScrollPosition(idType: String.self)
            followState = .unknown
            if identity == .account, client.session != .signedIn {
                player.close(); chat.close()
                Task { await enter() }
            } else {
                chat.reload()
                Task { await refreshFollow() }
            }
        }
        // 允许后台播放时，控制中心等短暂失活无需清空视频队列。
        .onChange(of: phase) { old, new in phaseChanged(from: old, to: new) }
        .onChange(of: exiting) { _, leaving in
            guard isCurrent, !visitingProfile else { return }
            if leaving {
                if phase == .background || UIApplication.shared.applicationState == .background {
                    leave(keepPreview: false)
                }
            } else if left, phase == .active, entryTask == nil {
                // 返回手势被取消，恢复当前直播间。
                resumeAfterCancelledExit()
            }
        }
        .onChange(of: chat.hasEnded) { _, ended in
            if ended {
                player.markEnded(room.id)
                cancelAudioRecovery()
                showsAudience = false
                restore()
                LiveActivityController.shared.end(ifOwner: activityOwner)
            }
        }
        .onChange(of: player.audioUnavailable, initial: true) { _, unavailable in
            if isCurrent, !exiting, !left, unavailable, pause == nil { pausePlayback(.interruption) }
        }
        .onReceive(AudioSession.events, perform: handleAudio)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            guard isCurrent, !visitingProfile, !exiting, !left, backgroundPlayback else { return }
            resumeFromBackgroundIfNeeded()
        }
    }

    private func phaseChanged(from old: ScenePhase, to new: ScenePhase) {
        guard isCurrent, !visitingProfile else { return }
        if exiting {
            if new == .background { leave(keepPreview: false) }
            return
        }
        if left {
            if new == .background { leave(keepPreview: false) }
            else if new == .active { resumeAfterCancelledExit() }
            return
        }
        // 来电或其他 App 占用音频时，系统可能只发 began。回到直播间再尝试取得会话。
        if new == .active, pause == .interruption { resumePlayback() }
        if new != .active, !backgroundPlayback, !pip.active { cancelAudioRecovery() }
        if mode == .pip {
            if new == .active, pip.active { restore() }
            return
        }
        switch new {
        case .active where background == .disconnected:
            if pause == nil { reconnect() }
        case .active where backgroundPlayback:
            resumeFromBackgroundIfNeeded()
            presentBackgroundActivity()
        case .active:
            if pause == nil { player.setSuspended(false) }
        case .background: backgroundWithoutPiP()
        case .inactive where backgroundPlayback:
            if old == .background { resumeFromBackgroundIfNeeded() }
        default: player.setSuspended(true)
        }
    }

    private func resumeAfterCancelledExit() {
        guard isCurrent, left, entryTask == nil, phase == .active else { return }
        left = false
        entryTask = Task { await enter() }
    }

    // MARK: 清屏与画中画

    /// 先让弹幕随手指平移，再逐渐淡出。松手和反向拖动共用同一个进度。
    private struct ClearSlide: AnimatableModifier {
        var progress: CGFloat
        let reduceMotion: Bool
        var animatableData: CGFloat {
            get { progress }
            set { progress = newValue }
        }

        func body(content: Content) -> some View {
            let t = min(1, max(0, progress))
            let fade = max(0, (t - 0.22) / 0.78)
            content.offset(x: reduceMotion ? 0 : 112 * t)
                .opacity(1 - fade * fade * (3 - 2 * fade))
        }
    }

    private func slide(_ distance: CGFloat, velocity: CGFloat?) {
        if mode == .pip {
            if velocity != nil, distance < -48 { restore() }
            return
        }
        let travel = max(1, min(260, box.width * 0.55))
        let origin: CGFloat = isClear ? 1 : 0
        guard let velocity else {
            clearProgress = min(1, max(0, origin + distance / travel))
            return
        }
        let projected = distance + min(600, max(-600, velocity)) * 0.09
        let commit = abs(distance) > 14 && (isClear ? projected < -48 : projected > 52)
        setClear(commit ? !isClear : isClear)
    }

    private func clear() { setClear(true) }

    private func setClear(_ hidden: Bool) {
        settling = true
        withAnimation(.smooth(duration: reduceMotion ? 0.18 : 0.38), completionCriteria: .removed) {
            mode = hidden ? .clear : .normal
            clearProgress = hidden ? 1 : 0
        } completion: { settling = false }
    }

    private func restore() {
        pip.reset()
        if pause == .pip { pause = .manual }
        setClear(false)
    }

    private func preparePiP() {
        guard mode != .pip, !chat.hasEnded, player.error == nil else { return }
        guard pip.prepare(player) else {
            clear()
            router.say("当前设备不支持画中画")
            return
        }
        pip.setPaused(pause != nil)
        pip.onPlay = { playing in
            if playing { resumePlayback() }
            else if pause == nil { pausePlayback(.pip) }
        }
        withAnimation(.spring(duration: 0.36, bounce: 0.14)) { mode = .pip }
    }

    private func startPiP() {
        guard mode == .pip, !pip.active else { return }
        if !pip.start() { router.say("画中画暂不可用，请在直播画面开始播放后重试") }
    }

    private var pipBar: some View {
        HStack(spacing: 0) {
            Button("退出画中画模式", systemImage: "xmark", action: restore)
                .labelStyle(.iconOnly).frame(width: 44, height: 44).contentShape(.rect)
            Divider().frame(height: 16)
            Button(action: pip.active ? restore : startPiP) {
                Label(pip.active ? "还原直播" : "上滑开启画中画", systemImage: pip.active ? "pip.exit" : "pip.enter")
                    .padding(.horizontal, 14).frame(height: 44).contentShape(.rect)
            }
        }
        .font(.footnote.weight(.medium)).buttonStyle(.plain)
        .glassEffect(.regular, in: .capsule)
        .padding(.bottom, max(12, safe.bottom))
        .frame(width: box.width, height: box.height, alignment: .bottom)
        .transition(.scale(scale: 0.9, anchor: .bottom).combined(with: .opacity))
    }

    private func backgroundWithoutPiP() {
        guard isCurrent, !exiting, !left, background == nil else { return }
        if backgroundPlayback {
            background = .audioOnly
            player.enterBackgroundAudio()
        } else {
            cancelAudioRecovery()
            background = .disconnected
            connectToken += 1
            player.close(); chat.close()
        }
    }

    /// 返回信息流时把预览交还给原来的播放器，锁屏上点关闭则一起停掉。
    private func leave(keepPreview: Bool = true) {
        left = true
        cancelAudioRecovery()
        entryTask?.cancel()
        entryTask = nil
        pip.reset()
        mode = .normal
        clearProgress = 0
        settling = false
        background = nil
        if lockedRoom == room.id { lockedRoom = nil }
        LiveActivityController.shared.end(ifOwner: activityOwner)
        connectToken += 1
        let keep = keepPreview && phase != .background && UIApplication.shared.applicationState != .background
        if !isSharedPlayer || !keep || pause != nil { player.close() }
        chat.close()
    }

    private func resumeFromBackgroundIfNeeded() {
        guard background == .audioOnly, pause == nil else { return }
        background = nil
        player.resumeForeground()
    }

    private func cancelAudioRecovery() {
        audioRecovery?.cancel()
        audioRecovery = nil
    }

    private func pausePlayback(_ reason: Pause) {
        cancelAudioRecovery()
        if pause == nil { pausedAt = .now }
        pause = reason
        player.setSuspended(true)
        if backgroundPlayback, !visitingProfile { LiveActivityController.shared.update(isPaused: true) }
    }

    private func resumePlayback() {
        guard isCurrent, !visitingProfile, !exiting, !left, pause != nil, !chat.hasEnded, audioRecovery == nil,
              phase == .active || backgroundPlayback || pip.active else { return }
        audioRecovery = Task {
            let active = await AudioSession.reactivate()
            guard !Task.isCancelled else { return }
            audioRecovery = nil
            guard active, pause != nil, !chat.hasEnded else { return }
            finishResuming()
        }
    }

    private func finishResuming() {
        let stale = pausedAt.map { $0.duration(to: .now) >= .seconds(10) } ?? false
        pausedAt = nil
        pause = nil
        if background == .disconnected {
            if UIApplication.shared.applicationState == .active { reconnect(refresh: stale) }
            return
        }
        if (stale || player.error != nil), !switching {
            reconnect(refresh: true)
            return
        }
        if background == .audioOnly, UIApplication.shared.applicationState != .background {
            background = nil
            player.resumeForeground()
        } else {
            player.setSuspended(false)
        }
        if backgroundPlayback, !visitingProfile { LiveActivityController.shared.update(isPaused: false) }
    }

    /// 长暂停后重新取线路和当前房间状态，继续使用用户选定的身份。
    private func reconnect(refresh: Bool = false) {
        guard isCurrent, !switching else { return }
        if UIApplication.shared.applicationState != .background { background = nil }
        entryTask?.cancel()
        connectToken += 1
        if refresh {
            player.close()
            chat.close()
        }
        entryTask = Task {
            guard !Task.isCancelled else { return }
            await connect(identity, refresh: refresh)
        }
    }

    private var visitingProfile: Bool { profileVisit?.roomID == room.id }

    private func openProfile(_ person: Author, fromAudience: Bool = false) {
        guard isCurrent, profileVisit == nil else { return }
        cancelAudioRecovery()
        profileVisit = ProfileVisit(roomID: room.id, depth: router.path.count, fromAudience: fromAudience)
        player.setMuted(true)
        LiveActivityController.shared.end(ifOwner: activityOwner)
        router.open(.author(person))
    }

    private func openStream(_ identity: LiveIdentity, refresh: Bool = false) async {
        if pause != nil { player.setSuspended(true) }
        await player.open(room, identity: identity, refresh: refresh)
    }

    private func enter() async {
        guard !Task.isCancelled else { return }
        // 这里只确定聊天和互动所用的数据身份；同一房间的现有直播流继续播放。
        let next = LiveGuest.shared.defaultIdentity(session: client.session)
        identity = next
        await connect(next)
    }

    private func connect(_ next: LiveIdentity, refresh: Bool = false) async {
        connectToken += 1
        let token = connectToken
        followState = .unknown
        // 弹幕和聊天不挡画面；从预览交接过来的直播流直接继续用
        let chatTask = Task {
            guard token == connectToken, !Task.isCancelled else { return }
            await chat.open(room, identity: next)
        }
        // 同一房间的直播流直接复用，不看身份。身份只影响聊天和互动数据。
        if !player.isActive(for: room.id) {
            await openStream(next, refresh: refresh)
        }
        guard token == connectToken, isCurrent, !Task.isCancelled else {
            chatTask.cancel()
            return
        }
        if backgroundPlayback, !exiting, !left {
            if background == .audioOnly { player.enterBackgroundAudio() }
            if player.error != nil { LiveActivityController.shared.end(ifOwner: activityOwner) }
            else { presentBackgroundActivity() }
        }
        await refreshFollow()
    }

    private func refreshFollow() async {
        guard identity == .account, client.session == .signedIn else { followState = .unknown; return }
        guard !followState.busy else { return }
        let token = connectToken, generation = client.generation
        let previous = followState
        let value = await client.isFollowing(room.owner)
        guard token == connectToken, generation == client.generation, followState == previous else { return }
        followState = value ? .followed : .available
    }

    private func switchIdentity(to target: LiveIdentity) async {
        guard !switching, target != identity else { return }
        switching = true
        defer { switching = false }
        connectToken += 1
        let token = connectToken
        chat.close()
        followState = .unknown
        if writes { writes = false }
        audiencePosition = ScrollPosition(idType: String.self)
        identity = target
        await chat.open(room, identity: target)
        guard token == connectToken, isCurrent else { return }
        if backgroundPlayback, !exiting, !left { presentBackgroundActivity() }
        await refreshFollow()
    }

    private func toggleIdentity() {
        guard !switching else { return }
        guard client.session == .signedIn else { router.showsLogin = true; return }
        let target: LiveIdentity = identity == .guest ? .account : .guest
        if target == .guest, !LiveGuest.shared.isConfigured {
            router.say("请先在设置 → 游客身份中获取游客 ttwid")
            return
        }
        Task { await switchIdentity(to: target) }
    }

    /// 退到后台继续播放时亮起灵动岛和锁屏卡片
    private func presentBackgroundActivity() {
        guard backgroundPlayback, isCurrent, !visitingProfile, !exiting, !left, player.error == nil, !chat.hasEnded else { return }
        LiveActivityController.shared.present(owner: activityOwner, room: room, isPaused: pause != nil, onToggle: {
            if pause == nil { pausePlayback(.manual) } else { resumePlayback() }
        }, onClose: {
            leave(keepPreview: false)
            router.back()
        })
    }

    private func handleAudio(_ event: AudioSession.Event) {
        guard isCurrent, !exiting, !left, !chat.hasEnded else { return }
        switch event {
        case .outputLost:
            pausePlayback(.manual)
        case .interrupted:
            if pause == nil { pausePlayback(.interruption) } else { cancelAudioRecovery() }
        case .ended(let shouldResume):
            guard pause == .interruption, shouldResume || phase == .active else { return }
            resumePlayback()
        }
    }

    // MARK: 画面

    private var picture: some View {
        ZStack {
            if chat.hasEnded {
                ContentUnavailableView("直播已结束", systemImage: "play.slash")
            } else if let e = player.error {
                ContentUnavailableView { Label("无法播放", systemImage: "play.slash") } description: { Text(e) } actions: {
                    Button("重试") { reconnect(refresh: true) }.buttonStyle(.glass)
                }
            } else if player.isWaiting, pause == nil { ProgressView().controlSize(.large) }
            if flies, showsControls {
                FlyingChat(chat: chat, topInset: 64, right: 0)
                    .modifier(ClearSlide(progress: clearProgress, reduceMotion: reduceMotion))
            }
        }
    }

    // MARK: 顶上：主播和观众

    private func header(in bar: CGRect) -> some View {
        // 以屏幕中线为锚，书本模式则用聊天所在半屏的中线。两侧内容独立排版。
        let center = fold?.isTabletop == false ? bar.width / 2 : box.width / 2 - bar.minX
        let tight = min(center, bar.width - center) < 164
        let identityWidth: CGFloat = tight ? 44 : 70
        // 18 Pro 上 12 + 141 = 153 pt，正好落在灵动岛左沿。
        let hostLimit = min(141, center - (tight ? 28 : 47.5))
        let gap: CGFloat = tight ? 4 : 7
        let viewerWidth = min(72, max(52, bar.width - center - identityWidth / 2 - 44 - 2 * gap))
        return ZStack(alignment: .leading) {
            HStack(spacing: 0) {
                LiveHostPill(owner: room.owner, limit: hostLimit,
                             canFollow: identity == .account && !client.isMe(room.owner), state: followState,
                             active: isCurrent && phase == .active && !showsAudience && !isClear,
                             open: { openProfile(room.owner) }, follow: follow)
                Spacer(minLength: 0)
                audience(width: viewerWidth)
                Button("关闭", systemImage: "xmark") { router.back() }
                    .labelStyle(.iconOnly).font(.system(size: 15, weight: .semibold)).buttonStyle(.plain)
                    .frame(width: 44, height: 44).contentShape(.circle)
                    .glassEffect(.regular, in: .circle)
                    .padding(.leading, gap)
            }
            identityPill(tight: tight, width: identityWidth)
                .offset(x: center - identityWidth / 2)
        }
        .foregroundStyle(.white)
        .holdsTaps()
    }

    private func identityPill(tight: Bool, width: CGFloat) -> some View {
        Button(action: toggleIdentity) {
            HStack(spacing: 3) {
                if switching {
                    ProgressView().controlSize(.mini).tint(.white)
                } else {
                    if !tight {
                        Image(systemName: identity == .guest ? "eye.slash" : "person.crop.circle")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    Text(identity.title).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            .frame(width: width, height: 44)
            .contentShape(.capsule)
            .glassEffect(.regular, in: .capsule)
        }
        .buttonStyle(.plain)
        .disabled(switching)
        .accessibilityLabel(identity == .guest ? "当前游客身份，点击切换为账号" : "当前账号身份，点击切换为游客")
        .animation(.smooth(duration: 0.2), value: identity)
    }

    private var onlineCount: String { LiveViewerCount.format(chat.online, fallback: room.viewers) }

    private func audience(width: CGFloat) -> some View {
        Button {
            writes = false
            showsAudience = true
        } label: {
            VStack(spacing: 1) {
                if chat.audiencePrivacy != nil {
                    Image(systemName: "lock.fill").font(.caption)
                } else if !chat.viewers.isEmpty {
                    HStack(spacing: -6) {
                        ForEach(Array(chat.viewers.prefix(3).enumerated()), id: \.offset) { i, url in
                            Avatar(url: url, size: 20).overlay { Circle().strokeBorder(.white.opacity(0.55), lineWidth: 1) }
                                .zIndex(Double(-i))
                        }
                    }
                } else {
                    Image(systemName: "person.2.fill").font(.caption)
                }
                Text(onlineCount.isEmpty ? "观众" : onlineCount)
                    .font(.system(size: 12, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: width - 12, height: 14)
                    .contentTransition(.numericText()).animation(.smooth(duration: 0.3), value: onlineCount)
            }
            .frame(width: width, height: 44).contentShape(.capsule)
            .glassEffect(.regular, in: .capsule)
        }
        .buttonStyle(.plain)
        .disabled(switching)
        .accessibilityLabel(onlineCount.isEmpty ? "在线观众" : "\(onlineCount)人在线，查看观众")
        .background { Color.clear.matchedTransitionSource(id: "audience", in: glass) }
    }

    // MARK: 底下：聊天、输入、操作

    private func talk(_ p: Plan) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !flies {
                LiveChatList(chat: chat, isTouching: $scrollingChat)
                    // 落指到减速回弹结束，只有弹幕可以滚动。
                    .environment(\.isScrollEnabled, true)
                    .simultaneousGesture(DragGesture(minimumDistance: 0).updating($touchingChat) { _, active, _ in active = true })
                    .onTapGesture { if writes { writes = false } }
                    .frame(minWidth: 0, maxWidth: 420, minHeight: writes ? 130 : 0, maxHeight: .infinity, alignment: .bottomLeading)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("live")) } action: { chatFrame = $0 }
                    // 竖屏时右边留一条，不把人全盖住
                    .padding(.trailing, p.talk.width > 330 && fold == nil && p.media.maxY > p.talk.minY ? p.talk.width * 0.18 : 0)
            }
            Group { if writes, isCurrent {
                DanmakuBar(placeholder: "说点什么") { try await chat.send($0) } close: { withAnimation(.smooth(duration: 0.3)) { writes = false } }
                    .transition(.blurReplace)
            } else {
                HStack(spacing: 8) {
                    Button(action: write) {
                        HStack {
                            Text("说点什么").foregroundStyle(.white.opacity(0.7))
                            Spacer(minLength: 0)
                            Image(systemName: "face.smiling").font(.system(size: 19)).foregroundStyle(.white.opacity(0.7))
                        }
                        .font(.subheadline)
                        .padding(.leading, 16).padding(.trailing, 13)
                        .frame(maxWidth: .infinity).frame(height: 44).contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular, in: .capsule)
                    if !p.splitsActions { actions }
                }
                .transition(.blurReplace)
            } }
            .avoidsCamera()
            .holdsTaps()
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if identity == .account {
                Button("点赞", systemImage: "heart.fill") { like(at: CGPoint(x: heartButton.midX, y: heartButton.minY - 50)) }
                    .foregroundStyle(.brand)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("live")) } action: { heartButton = $0 }
                    .modifier(Round())
            }
            ShareLink(item: room.webURL, subject: Text(room.owner.name), message: Text(room.title)) { Label("分享", systemImage: "arrowshape.turn.up.right.fill") }
                .modifier(Round())
            Menu("更多", systemImage: "ellipsis") {
                if let likes = chat.likes { Text("本场获赞 \(likes.short)") }
                Button("清屏", systemImage: "rectangle", action: clear)
                Toggle("飞行弹幕", systemImage: "text.line.first.and.arrowtriangle.forward", isOn: $flies)
                Button("重新连接", systemImage: "arrow.clockwise") { reconnect(refresh: true) }
            }
            .modifier(Round())
        }
        .holdsTaps()
    }

    private struct Round: ViewModifier {
        func body(content: Content) -> some View {
            content.labelStyle(.iconOnly).font(.system(size: 18, weight: .medium)).buttonStyle(.plain).menuStyle(.button)
                .frame(width: 44, height: 44).contentShape(.circle)
                .glassEffect(.regular, in: .circle)
        }
    }

    // MARK: 动作

    private func write() {
        if identity == .guest {
            if client.session == .signedIn {
                router.say("当前为游客身份，点击顶部「游客」切换为账号后可发言")
            } else { router.showsLogin = true }
            return
        }
        guard client.session == .signedIn else { router.showsLogin = true; return }
        if case .unavailable(let why) = chat.speaking { router.say(why); return }
        withAnimation(.smooth(duration: 0.3)) { writes = true }
    }

    private func follow() {
        guard identity == .account, !switching, !followState.busy, followState != .followed else { return }
        guard client.session == .signedIn else { router.showsLogin = true; return }
        let token = connectToken, generation = client.generation
        let start = Date.now
        followState = .sending(start)
        Task {
            do {
                try await client.setFollowed(room.owner, true)
                // 快速回包也让加号先收成圆弧。慢请求等平台确认后才画勾。
                let remaining = 0.32 - Date.now.timeIntervalSince(start)
                if remaining > 0 { try await Task.sleep(for: .seconds(remaining)) }
                guard token == connectToken, generation == client.generation, followState == .sending(start) else { return }
                followState = .confirmed(start: start, finish: .now)
                try await Task.sleep(for: .milliseconds(720))
                guard token == connectToken, generation == client.generation, followState.succeeded else { return }
                withAnimation(.smooth(duration: 0.355)) { followState = .followed }
            } catch {
                guard token == connectToken, generation == client.generation else { return }
                withAnimation(.smooth(duration: 0.18)) { followState = .available }
                router.handle(error)
            }
        }
    }

    private func like(at point: CGPoint) {
        guard identity == .account else { return }
        do {
            try chat.like()
            hearts.pop(at: point)
            Hearts.buzz()
        } catch { router.handle(error) }
    }
}

private extension View {
    /// 按钮点偏一点，或者连点时按钮正忙，这一下会漏到画面上变成清屏，按钮就全没了。垫一层接住
    func holdsTaps() -> some View {
        background { Color.clear.contentShape(.rect).onTapGesture {}.padding(EdgeInsets(top: -8, leading: -12, bottom: -24, trailing: -12)) }
    }
}
