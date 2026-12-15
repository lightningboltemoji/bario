import Foundation

// A test that drives a kernel watch, a process, a socket or a Mach port can't move a clock by
// hand, and must never wait a fixed time and then look: a hosted CI runner is several times
// slower than a laptop, and shares itself with every other test in the run. So it waits for what
// it expects, giving up only at a ceiling set for the slowest machine that runs us, which costs a
// passing run nothing.

func eventually(within seconds: Double = 30, isolation: isolated (any Actor)? = #isolation,
                _ condition: () async throws -> Bool) async rethrows -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while true {
        if try await condition() { return true }
        guard Date() < deadline else { return false }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
}
