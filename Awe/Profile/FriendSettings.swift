// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct FriendSettings: View {
    @AppStorage("chat.keepReadText") private var keepText = false
    @AppStorage("chat.keepOpened") private var keepImages = false
    @AppStorage("chat.flame") private var flame = true
    @AppStorage("chat.greeting") private var greeting = "🔥"
    var body: some View {
        Form {
            Section {
                Toggle("防撤回 · 已收到的文字", isOn: $keepText).tint(.green)
                Toggle("本次聊天保留已查看图片", isOn: $keepImages).tint(.green)
            } header: { Text("消息与图片") } footer: {
                Text("仅在当前聊天中保留被同一条撤回通知替换的文字和最近 5 张已打开的图片。点右上角图片按钮回看，离开聊天即清空。无法取回未加载的消息或平台已销毁的闪图。")
            }
            Section {
                Toggle("显示续火花按钮", isOn: $flame).tint(.green)
                if flame {
                    TextField("续火花消息", text: $greeting).textFieldStyle(.roundedBorder)
                        .onChange(of: greeting) { _, value in
                            if value.count > 100 { greeting = String(value.prefix(100)) }
                        }
                }
            } header: { Text("续火花") } footer: {
                Text("在好友单聊中点火焰，确认后发送上面的文字。实际火花状态由抖音根据双方互动决定。")
            }
        }.headerProminence(.increased).navigationTitle("好友功能")
    }
}
