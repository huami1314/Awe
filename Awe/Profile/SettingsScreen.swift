// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI

struct SettingsScreen: View {
    @Environment(AweClient.self) private var client
    @Environment(Router.self) private var router
    @State private var wifi = QualityPreference[cellular: false]
    @State private var cellular = QualityPreference[cellular: true]
    @State private var source = FeedSource.current
    @State private var cache: Int?
    @State private var panel: SettingsPanel?
    @State private var guest = LiveGuest.shared
    @AppStorage(Appearance.key) private var appearance = 0
    @AppStorage(PlaybackSettings.immersiveKey) private var immersive = false
    @AppStorage("play.autonext") private var autoNext = false
    @AppStorage("live.background") private var liveBackground = false

    var body: some View {
        Form {
            Group {
                Section {
                    Picker("外观", selection: $appearance) { ForEach(Appearance.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) } }
                    row("频道", .channels)
                    row("弹幕", .danmaku, status: DanmakuSettings.shared.isOn ? "已开启" : "已关闭")
                    row("玻璃条", .glassBar)
                    row("作品数据", .statistics)
                    row("第三方下载解析", .download)
                    Toggle("自动连播", isOn: $autoNext).tint(.green)
                    Toggle("隐藏消息未读角标", isOn: Bindable(router).hidesBadge).tint(.green)
                }
                Section {
                    Toggle("完全沉浸", isOn: $immersive).tint(.green)
                } header: {
                    Text("播放")
                } footer: {
                    Text("完全沉浸：双指点按后隐藏全部界面、玻璃条与状态栏，只剩画面；双指点按或捏回退出。自动连播开着时，完全沉浸里也连播。")
                }
                Section {
                    Picker("推荐来源", selection: $source) {
                        Text("App").tag(FeedSource.app)
                        Text("Web").tag(FeedSource.web)
                    }
                    .onChange(of: source) { _, s in
                        FeedSource.current = s
                        Resume.clear()
                        // 正在看的这条照常放，后面的换掉
                        Task { await router.recommended.renew() }
                    }
                } footer: {
                    Text("App 以竖屏短视频为主，不按账号推荐。\nWeb 登录后按账号推荐，横屏长视频较多。")
                }
                Section("清晰度") {
                    picker("Wi-Fi", $wifi) { QualityPreference[cellular: false] = $0 }
                    picker("蜂窝网络", $cellular) { QualityPreference[cellular: true] = $0 }
                }
                Section {
                    row("游客身份", .guest, status: guest.isConfigured ? "已设置" : "未设置")
                    Toggle("以游客身份进入直播间", isOn: Binding(
                        get: { guest.entryEnabled },
                        set: { guest.setEntryEnabled($0) }
                    ))
                    .tint(.green)
                    .disabled(!guest.isConfigured)
                    Toggle("进入直播间后默认后台播放", isOn: $liveBackground)
                        .tint(.green)
                } header: {
                    Text("直播")
                } footer: {
                    Text((guest.isConfigured
                          ? "每次进入直播间默认使用游客身份；关闭后默认使用账号身份。\n进入直播间后可在顶部切换当前房间身份。"
                          : "先在「游客身份」中获取独立游客 ttwid，获取后会自动开启。")
                         + "\n开启「进入直播间后默认后台播放」后，进入直播间再回到主屏幕，直播音频会继续播放。")
                }
                Section("存储") {
                    LabeledContent("缓存", value: cache.map { Int64($0).formatted(.byteCount(style: .file)) } ?? "–")
                    Button("清除缓存") {
                        Task {
                            await Task.detached { AweClient.clearCache() }.value
                            await measure()
                        }
                    }
                    .disabled((cache ?? 0) == 0)
                }
                Section {
                    Link(destination: URL(string: "https://github.com/huami1314/Awe/issues")!) {
                        HStack { Text("反馈"); Spacer(); Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
                    }
                    .foregroundStyle(.primary).accessibilityHint("在 GitHub 上打开")
                    ShareFileButton(title: "导出诊断日志") { try await Diagnostics.export() }
                }
                Section {
                    VersionRow()
                    UpdateRow { panel = .update($0) }
                    row("开源许可", .licenses)
                }
                if client.session == .signedIn {
                    Section {
                        SignOutButton()
                    }
                }
            }
            .listRowBackground(Color.card)
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $panel) { SettingsDrawer(panel: $0) }
        .task { await measure() }
    }

    private func row(_ title: String, _ destination: SettingsPanel, status: String? = nil) -> some View {
        Button { panel = destination } label: {
            HStack {
                Text(title)
                Spacer()
                if let status { Text(status).foregroundStyle(.secondary) }
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func picker(_ title: String, _ value: Binding<Quality>, _ save: @escaping (Quality) -> Void) -> some View {
        Picker(title, selection: value) { ForEach(QualityPreference.choices, id: \.self) { Text($0.title).tag($0) } }
            .onChange(of: value.wrappedValue) { _, q in save(q) }
    }

    private func measure() async { cache = await Task.detached { AweClient.cacheBytes() }.value }
}

enum SettingsPanel: Hashable, Identifiable {
    case channels, danmaku, glassBar, statistics, download, guest, licenses
    case update(Updater.Release)

    var id: Self { self }

    var initialHeight: CGFloat {
        switch self {
        case .channels: 320
        case .danmaku: 410
        case .glassBar: 480
        case .statistics, .download: 520
        case .guest, .licenses, .update: 560
        }
    }
}

struct SettingsDrawer: View {
    let panel: SettingsPanel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            content
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭", systemImage: "xmark") { dismiss() }
                    }
                }
        }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(panel.initialHeight), .large])
        .presentationDragIndicator(.visible)
        .presentationContentInteraction(.scrolls)
    }

    @ViewBuilder private var content: some View {
        switch panel {
        case .channels: StreamSettings().page(.grouped)
        case .danmaku: DanmakuPreferences().page(.grouped)
        case .glassBar: GlassBarSettings().page(.grouped)
        case .statistics: WorkStatisticsSettings().page(.grouped)
        case .download: DownloadResolverSettings().page(.grouped)
        case .guest: GuestIdentityScreen()
        case .licenses: LicensesScreen().page()
        case .update(let release): UpdateScreen(release: release).page()
        }
    }
}

private struct DanmakuPreferences: View {
    var body: some View {
        @Bindable var settings = DanmakuSettings.shared
        Form {
            Section {
                Toggle("显示弹幕", isOn: $settings.isOn).tint(.green)
                DanmakuOptions()
            }
            .listRowBackground(Color.card)
        }
        .navigationTitle("弹幕")
    }
}

struct LicensesScreen: View {
    private let texts = ["NOTICE", "LICENSE"].map { Bundle.main.url(forResource: $0, withExtension: nil).flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "" }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) { ForEach(texts, id: \.self) { Text($0) } }
                .font(.footnote).frame(maxWidth: .infinity, alignment: .leading).padding()
        }
        .navigationTitle("开源许可")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct GlassBarSettings: View {
    @AppStorage(PlaybackSettings.glassBarWidthKey) private var width = PlaybackSettings.glassBarDefaultWidth
    @AppStorage(PlaybackSettings.glassBarHeightKey) private var height = PlaybackSettings.glassBarDefaultHeight

    var body: some View {
        Form {
            Section {
                preview
                dimension("最大宽度", $width, in: PlaybackSettings.glassBarWidthRange, step: 4)
                dimension("高度", $height, in: PlaybackSettings.glassBarHeightRange, step: 2)
            } footer: {
                Text("实际宽度会随画面调整。清屏时玻璃条会自动缩小。")
            }
            .listRowBackground(Color.card)

            Section {
                Button("恢复默认尺寸") {
                    width = PlaybackSettings.glassBarDefaultWidth
                    height = PlaybackSettings.glassBarDefaultHeight
                }
                .disabled(width == PlaybackSettings.glassBarDefaultWidth && height == PlaybackSettings.glassBarDefaultHeight)
            }
            .listRowBackground(Color.card)
        }
        .navigationTitle("玻璃条")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func dimension(_ title: String, _ value: Binding<Double>, in range: ClosedRange<Double>, step: Double) -> some View {
        VStack(spacing: 6) {
            LabeledContent(title, value: "\(Int(value.wrappedValue))").monospacedDigit()
            Slider(value: value, in: range, step: step)
                .accessibilityLabel(title)
                .accessibilityValue("\(Int(value.wrappedValue))")
        }
    }

    private var preview: some View {
        GeometryReader { geo in
            // 用同一比例缩放宽高，让窄屏也能预览整个调节范围。
            let scale = min(1, geo.size.width / CGFloat(PlaybackSettings.glassBarWidthRange.upperBound))
            HStack(spacing: 11) {
                Image(systemName: "person.crop.circle.fill").font(.system(size: 36))
                VStack(alignment: .leading, spacing: 5) {
                    Capsule().frame(width: 70, height: 7)
                    Capsule().frame(width: 46, height: 5).opacity(0.5)
                }
                Spacer()
                Text("0:23").font(.system(size: 13).monospacedDigit())
                Image(systemName: "heart").font(.system(size: 22, weight: .medium))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(width: CGFloat(width), height: CGFloat(height))
            .background(Color(uiColor: .init(white: 0.24, alpha: 1)), in: .capsule)
            .glassEffect(.regular, in: .capsule)
            .environment(\.colorScheme, .dark)
            .scaleEffect(scale)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .frame(height: CGFloat(PlaybackSettings.glassBarHeightRange.upperBound) + 12)
        .accessibilityHidden(true)
    }
}

/// 频道的顺序和开关
private struct StreamSettings: View {
    @Environment(Router.self) private var router
    var body: some View {
        @Bindable var order = StreamOrder.shared
        List {
            Section {
                ForEach($order.all, id: \.self, editActions: .move) { $s in
                    let isOn = order.shown.contains(s)
                    HStack(spacing: 14) {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                        Toggle(s == .nearby ? "同城" : s.title, isOn: Binding(get: { isOn }, set: { order.show(s, $0) })).tint(.green)
                    }
                        // 至少留一个
                        .disabled(isOn && order.shown.count == 1)
                }
            }
                .listRowBackground(Color.card)
        }
        .navigationTitle("频道")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: order.shown) { _, shown in if !shown.contains(router.stream) { router.stream = order.first } }
    }
}
