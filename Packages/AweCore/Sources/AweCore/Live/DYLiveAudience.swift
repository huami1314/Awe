// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// 在线人数和平台允许当前身份查看的名单是两份数据。
enum DYLiveAudience {
    case visible([Author])
    case restricted(LiveChat.AudiencePrivacy)

    static func parse(_ json: String) throws -> Self {
        typealias Object = [String: Any]
        guard let body = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? Object else {
            throw AweError.failed("观众列表格式异常")
        }
        let data = body["data"] as? Object ?? [:]
        let notice = [data["prompts"], data["message"], data["bottom_notice"], data["user_count_desc"], body["status_msg"]]
            .compactMap { $0 as? String }.joined(separator: " ")
        if notice.range(of: "主播.{0,10}(隐私|隐藏|关闭.{0,4}(榜单|观众)|不展示)", options: .regularExpression) != nil {
            return .restricted(.host)
        }
        if data["is_hidden"] as? Bool == true || data["is_private"] as? Bool == true || notice.contains("观众隐私保护") {
            return .restricted(.masked)
        }
        guard body["status_code"] as? Int == 0, let ranks = data["ranks"] as? [Object] else {
            if notice.contains("登录") { throw AweError.needsLogin }
            throw AweError.failed("观众列表加载失败，请稍后重试")
        }
        // 有的房间仍返回整页榜单，但每个昵称都已脱敏，用户标识也被清空。
        if !ranks.isEmpty, ranks.allSatisfy({ row in
            guard let user = row["user"] as? Object else { return false }
            let sec = user["sec_uid"] as? String ?? ""
            return (sec.isEmpty || sec == "0") && (user["nickname"] as? String)?.contains("*") == true
        }) { return .restricted(.masked) }
        var seen = Set<String>()
        let people = ranks.compactMap { row -> Author? in
            guard let user = row["user"] as? Object else { return nil }
            for item in [row, user] {
                if item["is_hidden"] as? Bool == true || item["profile_hidden"] as? Bool == true || item["is_anonymous"] as? Bool == true { return nil }
            }
            guard let sec = user["sec_uid"] as? String, !sec.isEmpty, sec != "0",
                  let name = user["nickname"] as? String, !name.isEmpty, seen.insert(sec).inserted else { return nil }
            let thumb = user["avatar_thumb"] as? Object
            let avatar = (thumb?["url_list"] as? [String])?.first
            return Author(.init(name: name, avatar: avatar, secUid: sec, uid: user["id_str"] as? String))
        }
        return .visible(people)
    }

    /// 让正在观看的直播页以原来的身份请求在线榜。房间和主播的长 ID 一直用字符串。
    static let request = #"""
    if (location.origin !== 'https://live.douyin.com' || location.pathname.split('/')[1] !== webRid) return null;
    const query = new URLSearchParams({ aid: '6383', app_name: 'douyin_web', live_id: '1',
        device_platform: 'web', language: 'zh-CN', room_id: roomID, rank_type: '30' });
    if (anchorID) query.set('anchor_id', anchorID);
    if (anchorSec) query.set('sec_anchor_id', anchorSec);
    const result = await fetch('/webcast/ranklist/audience/?' + query, {signal: AbortSignal.timeout(10000)});
    return await result.text();
    """#
}
