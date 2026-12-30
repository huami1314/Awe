// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import AweCore

import Security

struct WheelSettings: View {
    @State private var gallery = false
    @AppStorage("api.source") private var source = MetricSource.local
    @AppStorage("api.stats") private var stats = ""
    @AppStorage("api.download") private var download = ""

    var body: some View {
        Form {
            Section {
                ChoiceRow(title: "作品类型", selection: $gallery, options: [false, true], display: { $0 ? "图文" : "视频" })
                ForEach(0..<4, id: \.self) { i in
                    DirectionSetting(index: i, gallery: gallery)
                        .id("\(gallery)-\(i)")
                }
            } header: { Text("轮盘方向") } footer: {
                Text(gallery ? "图文轮盘可保存当前单图、全部图片或配乐。合成视频每张 3 秒，无可用配乐时保存静音视频。" : "滑向对应方向，松手执行。小窗与后台音频互斥。推荐和多人转发通过私信发送。")
            }
            Section {
                ChoiceRow(title: "播放量来源", selection: $source, options: MetricSource.allCases, display: { $0.rawValue })
                switch source {
                case .local:
                    Label("依次检查作品详情、已有数据和单作品元数据，无需 Key。平台可能不返回播放量。", systemImage: "checkmark.seal")
                        .contentFont(13, fallback: .footnote).foregroundStyle(.secondary)
                case .tik:
                    TikKeyField()
                case .custom:
                    endpoint("播放量解析接口", value: $stats, hint: "https://example.com/stats?id={id}")
                }
            } header: {
                Text("作品数据")
            }
            Section {
                endpoint("解析下载", value: $download, hint: "https://example.com/parse?url=")
            } header: {
                Text("视频下载 · DYYY 解析接口")
            } footer: {
                Text("下载接口留空时使用 Awe 内置保存。仅在使用对应功能时请求。填写可信的 HTTPS GET 接口，{id} 代表作品 ID，{url} 代表作品链接。以 url= 结尾时自动追加链接。不会发送抖音登录信息。")
            }
            Section("返回格式") {
                Text("作品数据支持 data.statistics、data.aweme_detail.statistics 或 data 下的 play_count、digg_count、collect_count、comment_count、share_count。留空只显示已有数据。")
                Text("解析下载兼容 DYYY 的 data.video_list（level、url）、video_url、video 或 url，需返回 HTTPS 视频直链。")
            }.contentFont(13, fallback: .footnote).foregroundStyle(.secondary)
        }
        .headerProminence(.increased)
        .navigationTitle("长按轮盘")
        .scrollDismissesKeyboard(.interactively)
    }

    private func endpoint(_ name: String, value: Binding<String>, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(name)
            TextField(hint, text: value, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .font(.footnote.monospaced()).keyboardType(.URL)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
            if !value.wrappedValue.isEmpty,
               (try? WorkAPI.endpoint(value.wrappedValue, id: "1", link: URL(string: "https://www.douyin.com/video/1")!)) == nil {
                Text("请检查 HTTPS 地址和参数占位符").contentFont(12, fallback: .caption).foregroundStyle(.orange)
            }
        }
    }
}

private struct DirectionSetting: View {
    let index: Int
    let gallery: Bool
    @AppStorage private var selected: WheelAction

    init(index: Int, gallery: Bool) {
        self.index = index
        self.gallery = gallery
        let key = ["watch.up", "watch.right", "watch.down", "watch.left"][index]
        _selected = AppStorage(wrappedValue: WheelAction.defaults(gallery: gallery)[index], gallery ? key + ".gallery" : key)
    }

    var body: some View {
        ChoiceRow(title: ["上", "右", "下", "左"][index], selection: $selected,
                  options: WheelAction.choices(gallery: gallery), display: { $0.title(gallery: gallery) },
                  icon: ["arrow.up", "arrow.right", "arrow.down", "arrow.left"][index])
    }
}

enum MetricSource: String, CaseIterable {
    case local = "内置接口"
    case tik = "TikHub"
    case custom = "自定义接口"
}

enum TikKey {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Awe") + ".workStats",
         kSecAttrAccount as String: "TikHub"]
    }
    static func load() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func save(_ value: String) -> Bool {
        if value.isEmpty { return SecItemDelete(query as CFDictionary) == errSecSuccess }
        let data = [kSecValueData as String: Data(value.utf8)]
        let status = SecItemUpdate(query as CFDictionary, data as CFDictionary)
        if status != errSecItemNotFound { return status == errSecSuccess }
        var record = query
        record[kSecValueData as String] = Data(value.utf8)
        record[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(record as CFDictionary, nil) == errSecSuccess
    }
}

private struct TikKeyField: View {
    @State private var key = ""
    @State private var configured = TikKey.load() != nil
    @State private var error = false
    var body: some View {
        SecureField(configured ? "已配置，输入新 Key 可替换" : "TikHub Key", text: $key)
            .textFieldStyle(.roundedBorder)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
        if !key.isEmpty {
            Button("保存 Key") {
                let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
                error = value.isEmpty || !TikKey.save(value)
                if !error { key = ""; configured = true }
            }
        } else if configured {
            Button("移除 Key", role: .destructive) {
                error = !TikKey.save("")
                if !error { configured = false }
            }
        }
        if error { Text("无法更新本机钥匙串").foregroundStyle(.red) }
        Link("申请 TikHub Key", destination: URL(string: "https://user.tikhub.io")!)
        Text("Key 仅存入本机钥匙串，仅发送给 api.tikhub.io。打开作品数据时自动查询，60 秒内复用成功结果。主动刷新或缓存过期后再查可能计费。").contentFont(13, fallback: .footnote).foregroundStyle(.secondary)
    }
}
