// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Observation
import WebKit

/// 进直播间时用的身份
public enum LiveIdentity: String, Equatable, Sendable {
    case account, guest

    public var title: String { self == .guest ? "游客" : "账号" }
}

/// 设置里的独立游客身份。直播间的游客身份只使用这里保存的 ttwid，
/// 网页数据放在独立的数据仓里，不读取也不改写账号的默认数据仓。
@MainActor
@Observable
public final class LiveGuest {
    public static let shared = LiveGuest()

    public static let ttwidKey = "live.guest.ttwid"
    public static let entryKey = "live.guest.entry"

    public private(set) var ttwid: String?
    public private(set) var entryEnabled: Bool
    public var isConfigured: Bool { ttwid != nil }

    private init() {
        let d = UserDefaults.standard
        let stored = d.string(forKey: Self.ttwidKey)
        let value = stored.flatMap(Self.normalize)
        ttwid = value
        if value != nil {
            entryEnabled = (d.object(forKey: Self.entryKey) as? Bool) ?? true
        } else {
            entryEnabled = false
            if stored != nil { d.removeObject(forKey: Self.ttwidKey) }
            d.removeObject(forKey: Self.entryKey)
        }
    }

    /// 保存获取到的游客 ttwid。获取成功后默认开启游客进入直播间。
    @discardableResult
    public func save(ttwid input: String) -> Bool {
        guard let value = Self.normalize(input) else { return false }
        ttwid = value
        entryEnabled = true
        let d = UserDefaults.standard
        d.set(value, forKey: Self.ttwidKey)
        d.set(true, forKey: Self.entryKey)
        DYLiveGuestRuntime.shared.identityChanged()
        DYLiveModel.log("DDGUESTLIVE identity=saved")
        return true
    }

    public func setEntryEnabled(_ on: Bool) {
        guard isConfigured else { return }
        entryEnabled = on
        UserDefaults.standard.set(on, forKey: Self.entryKey)
        DYLiveModel.log("DDGUESTLIVE default=\(on ? "guest" : "account")")
    }

    /// 只清独立游客身份，不碰账号登录态和默认网页数据仓
    public func clear() {
        ttwid = nil
        entryEnabled = false
        let d = UserDefaults.standard
        d.removeObject(forKey: Self.ttwidKey)
        d.removeObject(forKey: Self.entryKey)
        DYLiveGuestRuntime.shared.identityChanged(resetStore: true)
        DYLiveModel.log("DDGUESTLIVE identity=cleared")
    }

    /// 每次进入直播间时按会话与设置决定默认身份
    public func defaultIdentity(session: AweClient.Session) -> LiveIdentity {
        guard session == .signedIn else { return .guest }
        return isConfigured && entryEnabled ? .guest : .account
    }

    /// 只接受纯 ttwid（可带 ttwid= 前缀），拒绝整段 Cookie
    public nonisolated static func normalize(_ input: String) -> String? {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.lowercased().hasPrefix("ttwid=") { value = String(value.dropFirst(6)) }
        if value.hasSuffix(";") { value = String(value.dropLast()) }
        guard value.count >= 16, value.count <= 4096 else { return nil }
        if value.contains("ttwid=") || value.contains("sessionid=") || value.contains("sessionid_ss=") { return nil }
        for scalar in value.unicodeScalars {
            let v = scalar.value
            guard v >= 0x21, v <= 0x7e else { return nil }
            if v == 0x22 || v == 0x2c || v == 0x3b || v == 0x5c { return nil }
        }
        return value
    }

    /// 获取页与直播游客网页使用同一个 UA
    public nonisolated static var webUserAgent: String { DouyinWeb.userAgent }

    /// 备用签发：网页没有及时落到 ttwid Cookie 时，向抖音登记一次独立游客身份
    public static func fetchIndependentTTWID() async -> String? {
        let creds = await DYGuest.fetchCredentials()
        return creds.ttwid.flatMap { Self.normalize($0) }
    }
}
