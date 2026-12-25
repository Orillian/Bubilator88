import Foundation

/// Polls the main run loop until `condition` holds, or the deadline passes.
///
/// Better than sleeping for a fixed period: it returns as soon as the work is
/// done, and it tolerates a slow machine instead of failing on it. The caller
/// checks the result, so a missed deadline shows up as its failed expectation.
@MainActor
func waitUntil(timeout: Duration = .seconds(10), _ condition: () -> Bool) async throws {
  let deadline = ContinuousClock.now + timeout
  while !condition(), ContinuousClock.now < deadline {
    try await Task.sleep(for: .milliseconds(5))
  }
}
