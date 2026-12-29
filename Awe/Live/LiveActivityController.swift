// SPDX-License-Identifier: GPL-3.0-only
import ActivityKit
import AweCore
import Foundation
import UIKit

/// 直播后台播放的实时活动：灵动岛与锁屏卡片共用一份状态。
/// 所有启动/结束操作串行执行，保证系统里始终只有一个 Awe 直播实时活动。
@MainActor
final class LiveActivityController {
    static let shared = LiveActivityController()

    private var activity: Activity<AweLiveActivityAttributes>?
    private var state: AweLiveActivityAttributes.ContentState?
    private var owner: UUID?
    private var toggleHandler: (() -> Void)?
    private var closeHandler: (() -> Void)?
    private var generation = 0
    private var tokens: [NSObjectProtocol] = []
    /// 串行执行：结束旧活动一定完成后才创建新活动，避免出现多个灵动岛
    private var chain: Task<Void, Never>?
    private var avatarCache: [String: Data] = [:]
    private var updateTask: Task<Void, Never>?
    private var updateToken = 0
    private var pendingContent: AweLiveActivityAttributes.ContentState?

    private init() {
        let center = NotificationCenter.default
        tokens = [
            center.addObserver(forName: .aweLiveActivityToggle, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.toggleHandler?() }
            },
            center.addObserver(forName: .aweLiveActivityClose, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let closeHandler = self.closeHandler { closeHandler() } else { self.end() }
                }
            },
        ]
    }

    /// 进入直播间或回到前台/后台时调用；同一直播间重复调用只更新状态
    func present(owner: UUID, room: LiveRoom, isPaused: Bool, onToggle: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.owner = owner
        toggleHandler = onToggle
        closeHandler = onClose
        generation += 1
        let token = generation
        var next = state ?? AweLiveActivityAttributes.ContentState(isPaused: isPaused)
        next.isPaused = isPaused
        state = next
        let avatarURL = room.owner.avatar
        let avatarKey = avatarURL?.absoluteString
        enqueue { [weak self] in
            guard let self else { return }
            var avatar: Data?
            if let avatarURL, let avatarKey {
                avatar = await self.loadAvatar(url: avatarURL, key: avatarKey)
            }
            guard token == self.generation else { return }
            let attributes = AweLiveActivityAttributes(
                roomID: room.id,
                hostName: String(room.owner.name.prefix(30)),
                roomTitle: String(room.title.prefix(60)),
                avatarData: avatar
            )
            await self.apply(attributes: attributes, token: token)
        }
    }

    func update(isPaused: Bool) {
        guard var current = state, current.isPaused != isPaused else { return }
        current.isPaused = isPaused
        state = current
        pushCurrent()
    }

    /// 传 owner 时只结束自己发起的活动，避免切房间时旧页面误关新活动
    func end(ifOwner owner: UUID? = nil) {
        if let owner, self.owner != owner { return }
        self.owner = nil
        toggleHandler = nil
        closeHandler = nil
        generation += 1
        state = nil
        resetUpdater()
        enqueue { [weak self] in
            guard let self else { return }
            let running = Activity<AweLiveActivityAttributes>.activities
            self.activity = nil
            for item in running {
                await item.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    // MARK: 生命周期

    private func enqueue(_ operation: @escaping @MainActor () async -> Void) {
        let previous = chain
        chain = Task { @MainActor in
            await previous?.value
            await operation()
        }
    }

    private func apply(attributes: AweLiveActivityAttributes, token: Int) async {
        guard token == generation else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let active = Activity<AweLiveActivityAttributes>.activities.filter { $0.activityState == .active }
        if let keep = active.first(where: { $0.attributes == attributes }) {
            // 清掉历史遗留的多个活动，只保留配置一致的那一个
            for extra in active where extra.id != keep.id {
                await extra.end(nil, dismissalPolicy: .immediate)
            }
            guard token == generation else { return }
            activity = keep
            pushCurrent()
            return
        }
        resetUpdater()
        activity = nil
        for item in active {
            await item.end(nil, dismissalPolicy: .immediate)
        }
        guard token == generation else { return }
        do {
            let content = state ?? AweLiveActivityAttributes.ContentState(isPaused: false)
            let created = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: content, staleDate: nil),
                pushType: nil
            )
            guard token == generation else {
                await created.end(nil, dismissalPolicy: .immediate)
                return
            }
            activity = created
            pushCurrent()
        } catch {
            // 用户关闭了实时活动权限时，直播音频本身不受影响
        }
    }

    // MARK: 头像

    private func loadAvatar(url: URL, key: String) async -> Data? {
        if let hit = avatarCache[key] { return hit }
        let data: Data? = await withTaskGroup(of: Data?.self) { group in
            group.addTask {
                guard let image = await ImageStore.shared.image(url, pixels: 102) else { return nil }
                return Self.avatarJPEG(image)
            }
            group.addTask {
                try? await Task.sleep(for: .milliseconds(800))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        if let data { avatarCache[key] = data }
        return data
    }

    nonisolated private static func avatarJPEG(_ image: UIImage) -> Data? {
        let width = image.size.width, height = image.size.height
        guard width > 0, height > 0 else { return nil }
        // 实时活动状态总大小需保持在 4KB 内；96px 不够小就退到 72px
        for side in [CGFloat(96), CGFloat(72)] {
            let scale = max(side / width, side / height)
            let drawSize = CGSize(width: width * scale, height: height * scale)
            let rect = CGRect(x: (side - drawSize.width) / 2, y: (side - drawSize.height) / 2, width: drawSize.width, height: drawSize.height)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let square = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
                UIColor.black.setFill()
                context.fill(CGRect(x: 0, y: 0, width: side, height: side))
                image.draw(in: rect)
            }
            for quality in [0.6, 0.5, 0.4, 0.3, 0.22, 0.15, 0.1, 0.05] as [CGFloat] {
                if let data = square.jpegData(compressionQuality: quality), data.count <= 2200 { return data }
            }
        }
        return nil
    }

    // MARK: 状态更新

    private func pushCurrent() {
        guard activity != nil, let state else { return }
        pendingContent = state
        guard updateTask == nil else { return }
        startUpdateTask()
    }

    private func startUpdateTask() {
        updateToken += 1
        let token = updateToken
        updateTask = Task { [weak self] in
            guard let self else { return }
            while let content = self.pendingContent, let activity = self.activity {
                self.pendingContent = nil
                await activity.update(ActivityContent(state: content, staleDate: nil))
                if token != self.updateToken { return }
            }
            if token == self.updateToken { self.updateTask = nil }
        }
    }

    private func resetUpdater() {
        updateTask?.cancel()
        updateTask = nil
        updateToken += 1
        pendingContent = nil
    }
}
