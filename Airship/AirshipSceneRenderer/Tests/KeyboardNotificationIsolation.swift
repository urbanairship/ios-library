/* Copyright Airship and Contributors */

import Testing

/// Runs each test case alone among every suite carrying this trait.
///
/// Keyboard tests post `keyboardWillChangeFrameNotification` to the shared notification centre, which every live
/// banner hears. `.serialized` orders tests only within one suite, so without this two suites can interleave at
/// their sleeps and move each other's banners.
struct KeyboardNotificationIsolation: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    func provideScope(
        for test: Test,
        testCase: Test.Case?,
        performing function: @Sendable () async throws -> Void
    ) async throws {
        // Held per test case; holding it for the whole suite as well would deadlock its own cases.
        guard testCase != nil else {
            try await function()
            return
        }
        try await KeyboardNotificationLock.shared.withLock(function)
    }
}

extension Trait where Self == KeyboardNotificationIsolation {
    /// Runs each test case alone among every suite that posts keyboard notifications.
    static var keyboardNotificationIsolation: Self { Self() }
}

/// An async lock that admits one test case at a time, in arrival order.
private actor KeyboardNotificationLock {
    static let shared = KeyboardNotificationLock()

    private var isHeld = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// Runs `body` once every earlier caller has finished.
    ///
    /// - Parameter body: The work to run while holding the lock.
    func withLock(_ body: @Sendable () async throws -> Void) async throws {
        await acquire()
        defer { release() }
        try await body()
    }

    private func acquire() async {
        guard isHeld else {
            isHeld = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty {
            isHeld = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}
