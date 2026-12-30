// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI

/// 带抖音表情的文字：[捂脸] 换成图，跟文字一起换行。没有表情时就是普通 Text
struct RichText: View {
    let text: String
    /// 表情边长，跟字号配套
    var size: CGFloat = 19
    /// 接在前面的字，比如昵称
    var lead: Text?
    let topics: Bool
    @Environment(\.colorScheme) private var colorScheme
    @State private var images: [String: UIImage] = [:]

    init(_ text: String, size: CGFloat = 19, lead: Text? = nil, topics: Bool = false) { self.text = text; self.size = size; self.lead = lead; self.topics = topics }

    var body: some View {
        let codes = Self.codes(in: text)
        if codes.isEmpty {
            if let lead { Text("\(lead)\(segment(text[...]))") } else { segment(text[...]) }
        } else {
            let table = Emoticons.shared.urls
            composed
                .task(id: "\(text.hashValue)|\(table.count)") {
                    if table.isEmpty { Emoticons.shared.loadIfNeeded(); return }
                    for c in codes where images[c] == nil {
                        guard let u = table[c], let img = await ImageStore.shared.image(u, pixels: 96), let cg = img.cgImage else { continue }
                        images[c] = UIImage(cgImage: cg, scale: CGFloat(cg.height) / size, orientation: .up)
                    }
                }
        }
    }

    private func segment(_ text: Substring) -> Text {
        guard topics, text.contains("#") || text.contains("＃") else { return Text(text) }
        var out = AttributedString()
        var rest = text
        for match in text.matches(of: /[#＃][\p{L}\p{N}\p{M}_]+/) {
            out.append(AttributedString(String(rest[..<match.range.lowerBound])))
            var tag = AttributedString(String(match.output))
            tag.link = URL(string: "awe-topic://search")?.appendingPathComponent(String(match.output.dropFirst()))
            tag.foregroundColor = colorScheme == .dark ?
                Color(red: 0.88, green: 0.95, blue: 1) : Color(red: 0, green: 0.22, blue: 0.42)
            out.append(tag)
            rest = text[match.range.upperBound...]
        }
        out.append(AttributedString(String(rest)))
        return Text(out)
    }

    private var composed: Text {
        var out = lead ?? Text(""), rest = text[...]
        while let m = rest.firstMatch(of: Self.pattern) {
            let code = String(m.output)
            out = Text("\(out)\(segment(rest[..<m.range.lowerBound]))")
            if let i = images[code] { out = Text("\(out)\(Text(Image(uiImage: i)).baselineOffset(-size * 0.2))") } else { out = Text("\(out)\(Text(code))") }
            rest = rest[m.range.upperBound...]
        }
        return Text("\(out)\(segment(rest))")
    }

    nonisolated(unsafe) private static let pattern = /\[[^\[\]\s]{1,8}\]/
    private static func codes(in s: String) -> Set<String> {
        guard s.contains("[") else { return [] }
        return Set(s.matches(of: pattern).map { String($0.output) })
    }
}
