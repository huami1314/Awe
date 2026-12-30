// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct DoubleTapSettings: View {
    @AppStorage("tap.full") private var full = TapAction.like
    @AppStorage("tap.layout") private var layout = TapLayout.full
    @AppStorage("tap.left") private var left = TapAction.like
    @AppStorage("tap.right") private var right = TapAction.comment
    @AppStorage("tap.top") private var top = TapAction.like
    @AppStorage("tap.bottom") private var bottom = TapAction.comment

    var body: some View {
        Form {
            Section {
                ChoiceRow(title: "屏幕分区", selection: $layout, options: TapLayout.allCases, display: { $0.rawValue })
                switch layout {
                case .full: row("全屏", $full)
                case .sides:
                    row("左半屏", $left)
                    row("右半屏", $right)
                case .halves:
                    row("上半屏", $top)
                    row("下半屏", $bottom)
                }
            } header: { Text("双击区域与操作") } footer: {
                Text("已点赞或收藏时再次双击可取消。直接保存使用原视频源，图文保存全部图片。接口下载仅支持视频。")
            }
        }.headerProminence(.increased).navigationTitle("双击设置")
    }

    private func row(_ label: String, _ value: Binding<TapAction>) -> some View {
        ChoiceRow(title: label, selection: value, options: TapAction.allCases, display: { $0.rawValue })
    }
}

struct HoldSettings: View {
    @AppStorage("hold.split") private var split = false
    @AppStorage("hold.vertical") private var vertical = false
    @AppStorage("hold.left") private var left = HoldAction.speed
    @AppStorage("hold.right") private var right = HoldAction.wheel
    @AppStorage("hold.top") private var top = HoldAction.wheel
    @AppStorage("hold.bottom") private var bottom = HoldAction.speed
    @AppStorage("hold.tenths") private var tenths = 15
    @AppStorage("hold.points") private var points = 34
    var body: some View {
        Form {
            Section {
                Toggle("启用长按分区", isOn: $split).tint(.green)
                if split {
                    ChoiceRow(title: "屏幕分区", selection: $vertical, options: [false, true],
                              display: { $0 ? "上下分区" : "左右分区" })
                    if vertical {
                        row("上半屏", $top)
                        row("下半屏", $bottom)
                    } else {
                        row("左半屏", $left)
                        row("右半屏", $right)
                    }
                }
            } header: { Text("长按触发方式") } footer: {
                Text(split ? "倍速区只响应倍速，轮盘区按住即可显示轮盘。图文始终使用轮盘。" : "按住约 0.3 秒后滑动选轮盘，松手执行，滑回原点取消。静止到设定时间进入 2 倍速，左右换挡，上滑锁定。图文仅使用轮盘。")
            }
            Section("倍速等待时间与滑动阈值") {
                RulerRow(title: "长按时间", value: $tenths, range: 5...30, initial: 15, unit: " 秒", divisor: 10)
                RulerRow(title: "滑动距离", value: $points, range: 12...80, initial: 34, unit: " pt", step: 2)
            }
            NavigationLink("轮盘方向与操作") { WheelSettings().page(.grouped) }
        }.headerProminence(.increased).navigationTitle("长按设置")
    }
    private func row(_ name: String, _ value: Binding<HoldAction>) -> some View {
        ChoiceRow(title: name, selection: value, options: HoldAction.allCases, display: { $0.rawValue })
    }
}

struct HoldCopySettings: View {
    @AppStorage("copy.caption") private var caption = true
    @AppStorage("copy.avatar") private var avatar = true
    @AppStorage("copy.name") private var name = true
    var body: some View {
        Form {
            Section {
                Toggle("长按文案复制发布文案", isOn: $caption).tint(.green)
                Toggle("长按头像复制主页链接", isOn: $avatar).tint(.green)
                Toggle("长按昵称复制昵称与抖音号", isOn: $name).tint(.green)
            } header: { Text("播放页复制区域") } footer: {
                Text("仅作用于播放页。开启后对应位置优先复制，普通轻触操作保留。")
            }
        }.headerProminence(.increased).navigationTitle("长按复制")
    }
}
