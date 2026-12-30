// SPDX-License-Identifier: GPL-3.0-only
@main
struct CheckFeedOrder {
    static func main() {
        let durations: [Double?] = [181, 180, nil, 8, 0, 500, 99, 180.1, 8]
        let indices = Array(durations.indices)
        precondition(AccountFeedOrder.shortFirst(indices) { durations[$0] } == [1, 3, 6, 8, 0, 2, 4, 5, 7])
        precondition(AccountFeedOrder.shortFirst(indices) { _ in nil } == indices)
        precondition(AccountFeedOrder.shortFirst(indices) { _ in 1 } == indices)
        precondition(AccountFeedOrder.shortFirst([Int]()) { _ in nil }.isEmpty)
        print("Account feed ordering checks passed")
    }
}
