import Foundation
@testable import BarioKit

// `SocketClient` and the surface hand-off block on purpose, as a CLI should. A test's body runs
// on Swift's cooperative pool, which has one thread per core (three on a hosted CI runner), and
// `SocketServer` answers requests from tasks on that same pool. A blocking wait inside an `async`
// test pins a thread for as long as its timeout; pin enough and the reply a blocked client waits
// for can never be scheduled, so every socket test times out at once, and tests that merely time
// themselves fail alongside them. So blocking waits run on queues of our own, and the test awaits
// them.

func offPool<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { continuation in
        DispatchQueue.global().async { continuation.resume(returning: body()) }
    }
}

/// One queue per client, so a call that blocks holds up only its own client, and clients a test
/// drives in parallel really are parallel.
final class TestClient: @unchecked Sendable {
    private let client: SocketClient
    private let queue = DispatchQueue(label: "zip.tanner.bario.test.client")

    init(path: String) {
        client = SocketClient(path: path)
    }

    func connect() async throws {
        try await offQueue { try self.client.connect() }
    }

    /// Only after the last `await` has come back: nothing may be in flight on the queue.
    func close() {
        client.disconnect()
    }

    @discardableResult
    func send(_ op: String, _ fields: [String: JSONValue] = [:]) async throws -> JSONValue? {
        try await offQueue { try self.client.send(op, fields) }
    }

    func watch(_ topics: [String], timeout: Double,
               onEvent: @escaping @Sendable (JSONValue) -> Bool) async throws {
        try await offQueue { try self.client.watch(topics, timeout: timeout, onEvent: onEvent) }
    }

    private func offQueue<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try body() }) }
        }
    }
}
