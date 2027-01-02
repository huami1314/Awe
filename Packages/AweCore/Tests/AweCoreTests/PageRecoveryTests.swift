// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import AweCore

struct PageRecoveryTests {
    @Test func retryDelayBacksOffAndCaps() {
        #expect(DYPageRecovery.retryDelay(attempt: 1) == 0.5)
        #expect(DYPageRecovery.retryDelay(attempt: 2) == 1)
        #expect(DYPageRecovery.retryDelay(attempt: 3) == 2)
        #expect(DYPageRecovery.retryDelay(attempt: 4) == 2)
        #expect(DYPageRecovery.retryDelay(attempt: 99) == 2)
        // 小于 1 按第 1 次算
        #expect(DYPageRecovery.retryDelay(attempt: 0) == 0.5)
    }

    @Test func cancelledNavigationIsNotAFailure() {
        let cancelled = NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)
        let offline = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        #expect(DYPageRecovery.isCancelled(cancelled))
        #expect(!DYPageRecovery.isCancelled(offline))
    }
}
