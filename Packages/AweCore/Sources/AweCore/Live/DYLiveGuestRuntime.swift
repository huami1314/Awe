// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import WebKit

/// 直播间游客身份的数据仓。只装游客 Cookie，和账号的默认 WKWebsiteDataStore 完全隔离；
/// 游客直播网页和游客流解析共用这一份独立数据仓。
@MainActor
final class DYLiveGuestRuntime {
    static let shared = DYLiveGuestRuntime()

    private static let forbidden: Set<String> = [
        "sessionid", "sessionid_ss", "sid_tt", "sid_guard", "uid_tt", "uid_tt_ss",
        "sid_ucp_v1", "ssid_ucp_v1", "passport_csrf_token", "tt_token",
    ]

    let store: WKWebsiteDataStore
    private var preparing: Task<Void, Never>?
    private var preparingGen = -1
    private var wiping: Task<Void, Never>?
    private var bridge: DouyinBridge?
    private var generation = 0
    private var preparedGen = -1
    private var resolvedRooms: [String: (room: LiveRoom, at: Date)] = [:]
    private let roomTTL: TimeInterval = 120
    private var resolving: [String: Task<LiveRoom?, Never>] = [:]

    private init() {
        store = WKWebsiteDataStore.nonPersistent()
    }

    func identityChanged(resetStore: Bool = false) {
        generation += 1
        preparedGen = -1
        resolvedRooms.removeAll()
        for task in resolving.values { task.cancel() }
        resolving.removeAll()
        bridge?.disposePage()
        bridge = nil
        if resetStore {
            let gen = generation
            wiping = Task { [weak self] in
                guard let self else { return }
                await self.wipeStore(gen: gen)
            }
        }
    }

    /// 确保独立游客仓里已经有可用的游客身份（设置里保存的，或未登录时自动登记的身份）
    func prepare() async {
        while true {
            if preparedGen == generation, wiping == nil { return }
            if let task = wiping {
                let gen = generation
                await task.value
                if gen == generation { wiping = nil; continue }
                continue
            }
            let gen = generation
            if let task = preparing {
                let taskGen = preparingGen
                await task.value
                if preparingGen == taskGen { preparing = nil }
                if taskGen == gen, gen == generation {
                    preparedGen = gen
                    return
                }
                continue
            }
            let task = Task { [weak self] in
                guard let self else { return }
                await self.seed(gen: gen)
            }
            preparing = task
            preparingGen = gen
            await task.value
            if gen == generation, preparingGen == gen {
                preparing = nil
                preparedGen = gen
                return
            }
            if preparingGen == gen { preparing = nil }
        }
    }

    /// 游客身份解析直播间：使用游客数据仓里的隐藏 live.douyin.com 网页签名
    func resolve(webRid: String, refresh: Bool = false) async -> LiveRoom? {
        if !refresh, let hit = resolvedRooms[webRid], Date.now.timeIntervalSince(hit.at) < roomTTL { return hit.room }
        guard !webRid.isEmpty else { return nil }
        if let task = resolving[webRid] { return await task.value }
        let gen = generation
        let task = Task { await self.fetchRoom(webRid) }
        resolving[webRid] = task
        defer { if generation == gen { resolving[webRid] = nil } }
        return await task.value
    }

    private func fetchRoom(_ webRid: String) async -> LiveRoom? {
        await warmUp()
        guard !Task.isCancelled, let bridge else { return nil }
        let r = await bridge.fetchRoomDetail(webRid: webRid)
        guard !Task.isCancelled else { return nil }
        guard let first = r.items.first else {
            DYLiveModel.log("DDGUESTLIVE resolve outcome=\(r.kind.rawValue)")
            return nil
        }
        let room = LiveRoom(first)
        resolvedRooms[webRid] = (room, .now)
        DYLiveModel.log("DDGUESTLIVE resolve outcome=rooms")
        return room
    }

    /// 进入直播页面前先让游客签名页在后台开始加载，点进房间时不用再等网页起来
    func warmUp() async {
        await prepare()
        if let bridge {
            _ = bridge.web
            return
        }
        let created = DouyinBridge(startURL: URL(string: "https://live.douyin.com/")!,
                                   dataStore: store, loginHelpers: false, guestOnly: true)
        bridge = created
        _ = created.web
    }

    private func wipeStore(gen: Int) async {
        let cookies = store.httpCookieStore
        for c in await cookies.allCookies() {
            guard gen == generation else { return }
            await cookies.deleteCookie(c)
        }
        guard gen == generation else { return }
        let types: Set<String> = [WKWebsiteDataTypeLocalStorage, WKWebsiteDataTypeSessionStorage, WKWebsiteDataTypeIndexedDBDatabases]
        let records = await store.dataRecords(ofTypes: types).filter { Self.isDouyin($0.displayName) }
        guard gen == generation else { return }
        await store.removeData(ofTypes: types, for: records)
        if gen == generation { DYLiveModel.log("DDGUESTLIVE store=wiped") }
    }

    private func seed(gen: Int) async {
        let cookies = store.httpCookieStore
        var all = await cookies.allCookies()
        guard gen == generation else { return }

        // 双重保险：游客仓里绝不能留账号登录 Cookie
        for c in all where Self.forbidden.contains(c.name.lowercased()) && Self.isDouyin(c.domain) {
            await cookies.deleteCookie(c)
        }
        all = all.filter { !(Self.forbidden.contains($0.name.lowercased()) && Self.isDouyin($0.domain)) }

        let configured = LiveGuest.shared.ttwid
        let current = all.first { $0.name == "ttwid" && Self.isDouyin($0.domain) && LiveGuest.normalize($0.value) != nil }

        func put(_ name: String, _ value: String, replacing old: [HTTPCookie]) async {
            for c in old where c.name == name && Self.isDouyin(c.domain) { await cookies.deleteCookie(c) }
            guard let c = HTTPCookie(properties: [
                .name: name, .value: value, .domain: ".douyin.com", .path: "/", .secure: "TRUE",
                .expires: Date(timeIntervalSinceNow: 86400 * 300)]) else { return }
            await cookies.setCookie(c)
        }

        if let configured {
            if current?.value != configured {
                // 换了一份游客身份：先清掉旧游客 Cookie 和站点数据，再写入新的 ttwid
                for c in all where Self.isDouyin(c.domain) { await cookies.deleteCookie(c) }
                let types: Set<String> = [WKWebsiteDataTypeLocalStorage, WKWebsiteDataTypeSessionStorage, WKWebsiteDataTypeIndexedDBDatabases]
                let records = await store.dataRecords(ofTypes: types).filter { Self.isDouyin($0.displayName) }
                await store.removeData(ofTypes: types, for: records)
                guard gen == generation else { return }
                await put("ttwid", configured, replacing: all)
                guard gen == generation else { return }
                await put("s_v_web_id", DYNativeLogin.verifyFp(), replacing: all)
                DYLiveModel.log("DDGUESTLIVE store=ready source=saved")
            } else {
                if !all.contains(where: { $0.name == "s_v_web_id" && Self.isDouyin($0.domain) }) {
                    await put("s_v_web_id", DYNativeLogin.verifyFp(), replacing: all)
                }
                DYLiveModel.log("DDGUESTLIVE store=ready source=saved-cache")
            }
            return
        }

        // 未配置游客身份时（只会在未登录状态使用游客直播间）：沿用或自动登记一份独立游客身份
        if current == nil {
            let creds = await DYGuest.fetchCredentials()
            guard gen == generation else { return }
            guard let tt = creds.ttwid.flatMap({ LiveGuest.normalize($0) }) else {
                DYLiveModel.log("DDGUESTLIVE store=auto-failed")
                return
            }
            await put("ttwid", tt, replacing: all)
            guard gen == generation else { return }
            if let web = creds.webid, !web.isEmpty {
                await put("webid", web, replacing: all)
            }
            guard gen == generation else { return }
            await put("s_v_web_id", DYNativeLogin.verifyFp(), replacing: all)
            DYLiveModel.log("DDGUESTLIVE store=ready source=auto")
        } else {
            if !all.contains(where: { $0.name == "s_v_web_id" && Self.isDouyin($0.domain) }) {
                await put("s_v_web_id", DYNativeLogin.verifyFp(), replacing: all)
            }
            DYLiveModel.log("DDGUESTLIVE store=ready source=auto-cache")
        }
    }

    private static func isDouyin(_ domain: String) -> Bool {
        let d = domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return ["douyin.com", "iesdouyin.com", "amemv.com", "snssdk.com"].contains { d == $0 || d.hasSuffix("." + $0) }
    }
}
