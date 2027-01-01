// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public enum LiveViewerCount {
    public static func format(_ online: Int?, fallback: String) -> String {
        guard let count = online ?? parse(fallback) else { return fallback }
        guard count >= 1_000 else { return String(max(0, count)) }
        // 始终截到十分位，避免 1199 显示成 1.2k 或 9999 提前进万。
        let thousands = count < 10_000
        let tenths = count / (thousands ? 100 : 1_000)
        let fraction = tenths % 10 == 0 ? "" : ".\(tenths % 10)"
        return "\(tenths / 10)\(fraction)" + (thousands ? "k" : "w")
    }

    /// 实时人数到达前，房间卡片可能只有「1.2万」这样的显示值。
    private static func parse(_ fallback: String) -> Int? {
        let text = fallback.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "")
        if let count = Int(text) { return count }
        guard let match = text.wholeMatch(of: #/([0-9]+(?:\.[0-9]+)?)([万千kKwW]?)(?:人在线|人在看|人)?/#),
              let number = Decimal(string: String(match.1), locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        let multiplier: Decimal = switch match.2.lowercased() {
        case "万", "w": 10_000
        case "千", "k": 1_000
        default: 1
        }
        let count = number * multiplier
        guard count <= Decimal(Int.max) else { return nil }
        return NSDecimalNumber(decimal: count).intValue
    }
}
