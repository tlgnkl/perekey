// SPDX-License-Identifier: GPL-3.0-or-later

import PerekeyCore
import Testing
@testable import PerekeyInput

/// Secure Input reaches the machine from the main thread too, not only from a
/// key: a window that opens on a password field has no key yet. The engine
/// runs here with no tap, on the test thread.
@MainActor
struct SecureInputSyncTests {
    private func engine() -> InputEngine {
        InputEngine(machine: InputMachine()) { _ in }
    }

    @Test func theMainThreadsReadReachesTheEngine() {
        let engine = engine()
        #expect(!engine.secureInput)
        engine.tell(secureInput: true)
        #expect(engine.secureInput)
        engine.tell(secureInput: false)
        #expect(!engine.secureInput)
    }
}
