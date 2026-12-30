// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI

/// 只有当前值承担菜单交互，避免系统将整行渲染成玻璃。
struct ChoiceRow<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [Value]
    let display: (Value) -> String
    var icon: String? = nil

    var body: some View {
        HStack(spacing: 10) {
            if let icon { Image(systemName: icon).frame(width: 20) }
            Text(title).layoutPriority(1)
            Spacer(minLength: 2)
            Menu {
                Picker(title, selection: $selection) {
                    ForEach(options, id: \.self) { option in
                        if let action = option as? WheelAction {
                            Label(display(option), systemImage: action.icon).tag(option)
                        } else { Text(display(option)).tag(option) }
                    }
                }.pickerStyle(.inline)
            } label: {
                Text(display(selection))
                    .contentFont(14, fallback: .subheadline.weight(.medium))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .glassEffect(.regular, in: .capsule)
            }
            .buttonStyle(.borderless)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(title)
            .accessibilityValue(display(selection))
            Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.secondary)
        }.frame(minHeight: 44)
    }
}

struct SettingsScreen: View {
    @Environment(AweClient.self) private var client
    @Environment(Router.self) private var router
    @AppStorage("pad.autoFold") private var autoFold = false
    @AppStorage("pad.foldSeconds") private var foldSeconds = 3
    @AppStorage("display.enhance") private var enhance = false
    @AppStorage("display.strength") private var strength = "自动"
    @AppStorage("comments.published") private var commentTime = CommentTimeStyle.smart
    @AppStorage("search.published") private var searchTime = PublishedStyle.relative
    @State private var wifi = QualityPreference[cellular: false]
    @State private var cellular = QualityPreference[cellular: true]
    @State private var source = FeedSource.current
    @State private var cache: Int?
    @AppStorage(Appearance.key) private var appearance = 0
    @AppStorage("play.autonext") private var autoNext = false

    @AppStorage("tap.full") private var fullTap = TapAction.like
    @AppStorage("tap.layout") private var layout = TapLayout.full
    @AppStorage("storage.onLaunch") private var purge = false

    var body: some View {
        Form {
            Group {
                Section("外观与内容") {
                    ChoiceRow(title: "外观", selection: $appearance, options: Appearance.allCases.map(\.rawValue),
                              display: { Appearance(rawValue: $0)?.title ?? "自动" })
                    NavigationLink("字体") { FontSettings().page(.grouped) }
                    NavigationLink("频道") { StreamSettings().page(.grouped) }
                }
                Section {
                    ChoiceRow(title: "获取端口", selection: $source, options: [.app, .web],
                              display: { $0 == .app ? "App" : "Web" })
                    .onChange(of: source) { _, s in
                        guard s != FeedSource.current else { return }
                        FeedSource.current = s
                        Resume.clear()
                        // 不把上一来源的缓存和在途结果混入新列表。
                        router.recommended.reset()
                        if s == .app, client.session == .guest { router.showsLogin = true }
                        Task { await router.recommended.renew() }
                    }
                } header: { Text("推荐流") } footer: {
                    Text("App 需登录，使用账号的 Web 推荐，每批优先展示 3 分钟内的视频，其余作品保留原顺序。登录失效时停止加载。\nWeb 保留网页原有推荐顺序。")
                }
                Section("播放与手势") {
                    NavigationLink("播放页设置") { PlaybackSettings().page(.grouped) }
                    Toggle("自动连播", isOn: $autoNext).tint(.green)
                    NavigationLink {
                        DoubleTapSettings().page(.grouped)
                    } label: {
                        LabeledContent("双击设置", value: layout == .full ? fullTap.rawValue : layout.rawValue)
                    }
                    NavigationLink("长按设置") { HoldSettings().page(.grouped) }
                    NavigationLink("长按复制") { HoldCopySettings().page(.grouped) }
                    NavigationLink("长按轮盘") { WheelSettings().page(.grouped) }
                }
                Section("搜索") {
                    ChoiceRow(title: "搜索结果发布时间", selection: $searchTime,
                              options: PublishedStyle.allCases, display: { $0.rawValue })
                }
                Section("评论区") {
                    ChoiceRow(title: "作品、评论与回复时间", selection: $commentTime,
                              options: CommentTimeStyle.allCases, display: { $0.rawValue })
                }
                Section("好友与消息") {
                    NavigationLink("好友功能") { FriendSettings().page(.grouped) }
                    Toggle("隐藏消息未读角标", isOn: Bindable(router).hidesBadge).tint(.green)
                }
                if UIDevice.current.userInterfaceIdiom == .pad {
                    Section("iPad 横屏") {
                        Toggle("自动收起作者信息栏", isOn: $autoFold).tint(.green)
                        if autoFold { RulerRow(title: "收起等待时间", value: $foldSeconds, range: 1...30, initial: 3, unit: " 秒") }
                    }
                }
                Section("清晰度") {
                    picker("Wi-Fi", $wifi) { QualityPreference[cellular: false] = $0 }
                    picker("蜂窝网络", $cellular) { QualityPreference[cellular: true] = $0 }
                }
                Section {
                    Toggle("本地实时增清", isOn: $enhance).tint(.green)
                    if enhance {
                        ChoiceRow(title: "增清强度", selection: $strength, options: ["自动", "轻度", "增强"], display: { $0 })
                    }
                } footer: {
                    Text("仅处理 1080p 及以下的 SDR 视频。高温、低电量模式或持续掉帧时回退原画，不影响下载。")
                }
                danmaku
                Section("存储") {
                    Toggle("启动时清除视频缓存", isOn: $purge).tint(.green)
                    LabeledContent("缓存", value: cache.map { Int64($0).formatted(.byteCount(style: .file)) } ?? "–")
                    Button("清除缓存") {
                        Task {
                            await Task.detached { AweClient.clearCache() }.value
                            await measure()
                        }
                    }
                    .disabled((cache ?? 0) == 0)
                }
                Section("帮助与反馈") {
                    Link(destination: URL(string: "https://github.com/huami1314/Awe/issues")!) {
                        HStack { Text("反馈"); Spacer(); Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
                    }
                    .foregroundStyle(.primary).accessibilityHint("在 GitHub 上打开")
                    ShareFileButton(title: "导出诊断日志") { try await Diagnostics.export() }
                }
                Section("关于 Awe") {
                    VersionRow()
                    UpdateRow()
                    NavigationLink("开源许可") { LicensesScreen().page() }
                }
                if client.session == .signedIn {
                    Section("账号") {
                        SignOutButton()
                    }
                }
            }
            .listRowBackground(Color.card)
        }
        .headerProminence(.increased)
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .task { await measure() }
    }

    @ViewBuilder private var danmaku: some View {
        @Bindable var s = DanmakuSettings.shared
        Section("弹幕") {
            Toggle("显示弹幕", isOn: $s.isOn.animation(.smooth)).tint(.green)
            if s.isOn {
                RulerRow(title: "行数", value: $s.lanes, range: DanmakuSettings.laneRange, initial: 4, unit: " 行")
                RulerRow(title: "字号", value: Binding(get: { Int(s.fontSize.rounded()) }, set: { s.fontSize = Double($0) }),
                         range: 14...20, initial: 17, unit: " pt")
                RulerRow(title: "不透明度", value: Binding(get: { Int((s.opacity * 100).rounded()) }, set: { s.opacity = Double($0) / 100 }),
                         range: 30...100, initial: 95, unit: "%")
                RulerRow(title: "位置", value: Binding(get: { Int(((s.vertical + 1) * 50).rounded()) }, set: { s.vertical = Double($0) / 50 - 1 }),
                         range: 0...100, initial: 50, unit: "%")
                LabeledContent("颜色") { DanmakuColors(settings: s) }
            }
        }
    }

    private func picker(_ title: String, _ value: Binding<Quality>, _ save: @escaping (Quality) -> Void) -> some View {
        ChoiceRow(title: title, selection: value, options: QualityPreference.choices, display: { $0.title })
            .onChange(of: value.wrappedValue) { _, q in save(q) }
    }

    private func measure() async { cache = await Task.detached { AweClient.cacheBytes() }.value }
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

/// 频道的顺序和开关
private struct StreamSettings: View {
    @Environment(Router.self) private var router
    var body: some View {
        @Bindable var order = StreamOrder.shared
        List {
            Section("拖动排列频道，使用开关控制显示") {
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


/// 尺上用整数步进，长按时间按十分之一秒存储。仅点「应用」写回。
struct RulerRow: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let initial: Int
    let unit: String
    var divisor = 1
    var step = 1
    @State private var showing = false

    func number(_ n: Int) -> String {
        divisor == 1 ? String(n) : String(format: "%.1f", Double(n) / Double(divisor))
    }

    func snap(_ value: Double) -> Int {
        let start = range.lowerBound
        let limited = min(Double(range.upperBound), max(Double(start), value))
        return start + Int(((limited - Double(start)) / Double(step)).rounded()) * step
    }

    var body: some View {
        Button { showing = true } label: {
            HStack {
                Text(title)
                Spacer()
                Text(number(value) + unit).monospacedDigit().font(.subheadline.weight(.medium))
                    .padding(.horizontal, 12).padding(.vertical, 6).glassEffect(.regular, in: .capsule)
            }.contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showing) {
            RulerEditor(row: self, current: value)
                .presentationDetents([.height(310), .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(34)
        }
    }
}

private struct RulerEditor: View {
    let row: RulerRow
    @State var current: Int
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var editing = false
    @State private var input = ""

    private var low: Int { row.range.lowerBound }
    private var high: Int { row.range.upperBound }
    private var fraction: CGFloat { CGFloat(current - low) / CGFloat(high - low) }
    private var parsed: Int? {
        guard let n = Double(input.replacingOccurrences(of: ",", with: ".")), n.isFinite else { return nil }
        let raw = n * Double(row.divisor)
        guard raw >= Double(low), raw <= Double(high) else { return nil }
        return row.snap(raw)
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            controls
            ScrollView { controls }
        }
        .padding(.horizontal, 20)
        .alert("精确输入", isPresented: $editing) {
            TextField(row.title, text: $input).keyboardType(row.divisor == 1 ? .numberPad : .decimalPad)
            Button("取消", role: .cancel) {}
            Button("确定") { if let parsed { current = parsed } }.disabled(parsed == nil)
        } message: {
            Text("范围 \(row.number(low))～\(row.number(high))\(row.unit)，按 \(row.number(row.step))\(row.unit) 取最近刻度")
        }
        .sensoryFeedback(.selection, trigger: current)
    }

    private var controls: some View {
        VStack(spacing: 12) {
            ZStack(alignment: .trailing) {
                Text(row.title).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                    .padding(.horizontal, 62).frame(maxWidth: .infinity)
                Button("重置") { current = row.initial }
                    .font(.subheadline.bold()).foregroundStyle(.secondary)
                    .padding(.horizontal, 13).frame(height: 34).background(.primary.opacity(0.06), in: .capsule)
            }
            HStack {
                adjust(-1)
                Spacer()
                Button { input = row.number(current); editing = true } label: {
                    Text(row.number(current) + row.unit)
                        .font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.6)
                        .frame(maxWidth: 148, minHeight: 50).background(.primary.opacity(0.06), in: .capsule)
                }
                .accessibilityHint("轻点精确输入")
                Spacer()
                adjust(1)
            }
            Text("拖动标尺或轻点数字精确输入").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            scale
            Button { row.value = current; dismiss() } label: {
                Text("应用").font(.headline).foregroundStyle(scheme == .dark ? Color.black : Color.white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(scheme == .dark ? Color.white : Color.black, in: .capsule)
            }
        }
        .buttonStyle(.plain)
        .padding(.top, 22).padding(.bottom, 8)
    }

    private func adjust(_ direction: Int) -> some View {
        let next = current + direction * row.step
        return Button { current = next } label: {
            Image(systemName: direction < 0 ? "minus" : "plus").font(.headline.bold())
                .frame(width: 44, height: 44).background(.primary.opacity(0.06), in: .circle)
        }
        .disabled(!row.range.contains(next))
        .accessibilityLabel(direction < 0 ? "减少" : "增加")
    }

    private var scale: some View {
        VStack(spacing: 2) {
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let ticks = min(24, (high - low) / row.step)
                ZStack(alignment: .topLeading) {
                    ForEach(0...ticks, id: \.self) { i in
                        let ratio = CGFloat(i) / CGFloat(ticks)
                        let major = i == ticks || i % (ticks < 12 ? 3 : 6) == 0
                        Capsule()
                            .fill(.primary.opacity(ratio > fraction ? 0.10 : major ? 0.92 : 0.48))
                            .frame(width: 1.5, height: major ? 15 : 8)
                            .position(x: width * ratio, y: major ? 8 : 11.5)
                    }
                    Capsule().fill(.primary.opacity(0.08)).frame(height: 4).offset(y: 31)
                    Capsule().fill(.primary).frame(width: width * fraction, height: 4).offset(y: 31)
                    Circle().fill(scheme == .dark ? Color.black : Color.white)
                        .overlay(Circle().strokeBorder(.primary, lineWidth: 2))
                        .frame(width: 28, height: 28).shadow(color: .black.opacity(0.16), radius: 5, y: 3)
                        .position(x: width * fraction, y: 33)
                }
                .frame(width: width, height: 50).contentShape(Rectangle().inset(by: -12))
                .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                    current = row.snap(Double(low) + Double(event.location.x / width) * Double(high - low))
                })
            }.frame(height: 50)
            HStack {
                Text(row.number(low) + row.unit)
                Spacer()
                Text(row.number(high) + row.unit)
            }.font(.caption.bold()).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.title)
        .accessibilityValue(row.number(current) + row.unit)
        .accessibilityAdjustableAction { direction in
            current = row.snap(Double(current + (direction == .increment ? row.step : -row.step)))
        }
    }
}
