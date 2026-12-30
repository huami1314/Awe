// SPDX-License-Identifier: GPL-3.0-only
import Foundation

struct WorkStatistics: Decodable {
    let plays: Int?
    enum CodingKeys: String, CodingKey { case play_count }
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let n = (try? fields.decode(Int.self, forKey: .play_count))
            ?? (try? fields.decode(String.self, forKey: .play_count)).flatMap { Int($0) }
        plays = n.flatMap { $0 >= 0 ? $0 : nil }
    }
}
