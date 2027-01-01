// SPDX-License-Identifier: GPL-3.0-only
import Testing
@testable import AweCore

@MainActor
struct LivePreviewTests {
    @Test func onlyTheSameEndedSessionCanAdvanceTheFeed() {
        #expect(DYLiveStatus.confirmsEnd(["id_str": "123", "status": 4], roomID: "123"))
        #expect(DYLiveStatus.confirmsEnd(["id": 123, "status": "4"], roomID: "123"))
        #expect(!DYLiveStatus.confirmsEnd(["id_str": "124", "status": 4], roomID: "123"))
        #expect(!DYLiveStatus.confirmsEnd(["id_str": "123", "status": 2], roomID: "123"))
        #expect(!DYLiveStatus.confirmsEnd(["status": 4], roomID: "123"))
        #expect(!DYLiveStatus.confirmsEnd(["room_id": "123"], roomID: "123"))
        #expect(!DYLiveStatus.confirmsEnd(["id_str": "", "status": 4], roomID: ""))
    }
}
