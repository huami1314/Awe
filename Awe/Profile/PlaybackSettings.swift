// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import CoreText
import UniformTypeIdentifiers

struct PlaybackSettings: View {
    @AppStorage("watch.background") private var mode = PlaybackMode.clean
    @AppStorage("watch.published") private var time = PublishedStyle.relative
    @AppStorage("watch.dataStyle") private var presentation = DataPresentation.sheet
    @AppStorage("watch.authorSwipe") private var authorSwipe = true
    @AppStorage("watch.hideMute") private var hideMute = false
    @AppStorage("watch.counts") private var counts = true
    var body: some View {
        Form {
            Section("底栏") {
                ChoiceRow(title: "发布时间", selection: $time, options: PublishedStyle.allCases, display: { $0.rawValue })
                Toggle("显示赞、收藏和分享量", isOn: $counts).tint(.green)
                LabeledContent("预览") { PublishedLabelDemo(style: time) }.font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                ChoiceRow(title: "后台播放", selection: $mode, options: PlaybackMode.allCases, display: { $0.rawValue })
            } header: { Text("离开应用时") } footer: {
                Text("视频播放中返回桌面生效。小窗需要系统支持并开启「自动开启画中画」。后台音频只保留声音。图文和直播不启用。")
            }
            Section {
                Toggle("显示静音按钮", isOn: Binding(get: { !hideMute }, set: { hideMute = !$0 })).tint(.green)
                Toggle("从右边缘左滑进入作者主页", isOn: $authorSwipe).tint(.green)
            } header: { Text("播放控件与手势") } footer: {
                Text("图文的静音按钮在底栏右端，视频暂停时显示在画面中央。\n从画面右侧 32 点内向左滑动进入作者主页，其他位置可切换频道。左侧边缘保留返回手势，图文仅最后一张生效。关闭后恢复原有频道滑动。")
            }
            Section("作品数据") {
                ChoiceRow(title: "显示方式", selection: $presentation, options: DataPresentation.allCases, display: { $0.rawValue })
            }
        }.headerProminence(.increased).navigationTitle("播放页设置")
    }
}

private struct PublishedLabelDemo: View {
    let style: PublishedStyle
    var body: some View {
        HStack(spacing: 6) {
            Text("作者昵称").contentFont(16, fallback: .callout.weight(.semibold))
            if style != .hidden {
                PublishedLabel(date: Date.now.addingTimeInterval(-7200), style: style)
                    .foregroundStyle(.secondary)
            }
        }.accessibilityLabel("发布时间预览")
    }
}

struct PublishedLabel: View {
    let date: Date
    let style: PublishedStyle
    private static let absolute: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()
    private static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.unitsStyle = .short
        return f
    }()
    static func formatted(_ date: Date, style: PublishedStyle, now: Date = .now) -> String {
        switch style {
        case .relative: abs(now.timeIntervalSince(date)) < 60 ? "刚刚" : relative.localizedString(for: date, relativeTo: now)
        case .exact: absolute.string(from: date)
        case .hidden: ""
        }
    }

    var body: some View {
        Group {
            if style == .relative {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Text(Self.formatted(date, style: style, now: context.date))
                }
            } else if style == .exact {
                Text(Self.absolute.string(from: date))
            }
        }
        .font(.caption2).monospacedDigit().lineLimit(1).minimumScaleFactor(0.76)
        .accessibilityLabel("发布于" + Self.absolute.string(from: date))
    }
}

@MainActor
enum LocalTypeface {
    private static let file = URL.applicationSupportDirectory.appendingPathComponent("AweContentFont")
    private static var active: CGFont?

    private static func decode(_ bytes: Data) throws -> (CGFont, String) {
        guard let provider = CGDataProvider(data: bytes as CFData), let font = CGFont(provider),
              let name = font.postScriptName as String?, !name.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return (font, name)
    }

    static func restore() {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            let (font, name) = try decode(Data(contentsOf: file))
            guard CTFontManagerRegisterGraphicsFont(font, nil) || UIFont(name: name, size: 16) != nil else {
                throw CocoaError(.fileReadCorruptFile)
            }
            active = font
            UserDefaults.standard.set(name, forKey: "content.typeface")
        } catch { UserDefaults.standard.removeObject(forKey: "content.typeface") }
    }

    static func install(_ data: Data) throws -> String {
        guard !data.isEmpty else { throw CocoaError(.fileReadUnknown) }
        guard data.count <= 64 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        let (font, name) = try decode(data)
        if let active, active.postScriptName as String? == name { return name }
        var error: Unmanaged<CFError>?
        guard CTFontManagerRegisterGraphicsFont(font, &error) else {
            if let error { throw error.takeRetainedValue() as Error }
            throw CocoaError(.fileReadCorruptFile)
        }
        guard UIFont(name: name, size: 16) != nil else {
            CTFontManagerUnregisterGraphicsFont(font, nil)
            throw CocoaError(.fileReadCorruptFile)
        }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        } catch {
            CTFontManagerUnregisterGraphicsFont(font, nil)
            throw error
        }
        if let previous = active { CTFontManagerUnregisterGraphicsFont(previous, nil) }
        active = font
        return name
    }
}

private struct ContentFont: ViewModifier {
    let size: CGFloat
    let fallback: Font
    @AppStorage("content.typeface") private var name = ""
    @AppStorage("content.useTypeface") private var enabled = false
    func body(content: Content) -> some View {
        content.font(enabled && !name.isEmpty ? .custom(name, size: size, relativeTo: .body) : fallback)
    }
}

extension View {
    func contentFont(_ size: CGFloat, fallback: Font) -> some View {
        modifier(ContentFont(size: size, fallback: fallback))
    }
}

struct FontSettings: View {
    @AppStorage("content.typeface") private var name = ""
    @AppStorage("content.useTypeface") private var enabled = false
    @State private var importing = false
    @State private var failure = false
    @State private var reason = ""
    var body: some View {
        Form {
            Section {
                Button("导入字体", systemImage: "square.and.arrow.down") { importing = true }
                if !name.isEmpty {
                    LabeledContent("已导入", value: name)
                    Toggle("使用导入字体", isOn: $enabled).tint(.green)
                }
            } header: { Text("内容字体") } footer: {
                Text("从「文件」选择 64 MB 以内的 TTF 或 OTF 字体。用于应用正文、播放页、资料、消息及设置。系统控件、图标和字体缺失的字符可能使用系统字体。重新导入会替换当前字体。")
            }
            Section("预览") {
                Text("日落时分，沿着海岸慢慢走。").contentFont(18, fallback: .body)
                Text("Awe · 0123456789").contentFont(16, fallback: .callout)
            }
        }
        .headerProminence(.increased)
        .navigationTitle("字体")
        .background {
            FilePicker(isShown: $importing, types: [.data]) { data in
                do {
                    name = try LocalTypeface.install(data)
                    enabled = true
                } catch {
                    if data.isEmpty { reason = "读取失败，请先将字体下载到本机。" }
                    else if data.count > 64 * 1024 * 1024 { reason = "字体文件不能超过 64 MB。" }
                    else { reason = "请选择解压后的 TTF 或 OTF 字体。\\n" + error.localizedDescription }
                    failure = true
                }
            }
        }
        .alert("无法导入字体", isPresented: $failure) {
            Button("知道了", role: .cancel) {}
        } message: { Text(reason) }
    }
}
