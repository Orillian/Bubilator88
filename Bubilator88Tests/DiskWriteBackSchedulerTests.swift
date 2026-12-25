import Testing
import Foundation
@testable import Bubilator88

/// Item 7 of the checks in docs/develop/DISK_WRITEBACK.md §4: verifies that a run of
/// consecutive sector writes coalesces into a single write-back.
///
/// `DiskWriteBackScheduler` uses `Timer.scheduledTimer`, so it needs the
/// MainActor and a running main run loop. In a Swift Testing `@MainActor` test,
/// `Task.sleep` lets the run loop advance too.
@MainActor
struct DiskWriteBackSchedulerTests {

  /// Debounce used by the timing tests.
  private static let debounce: TimeInterval = 0.2

  /// With a short debounce, checks that repeated schedules coalesce into one
  /// write-back, one full debounce after the last of them.
  @Test("schedule: バースト書込は 1 回にまとまる")
  func debounceCoalescesBurst() async throws {
    let scheduler = DiskWriteBackScheduler(debounceInterval: Self.debounce)
    var fired: [Int] = []
    var firedAt: ContinuousClock.Instant?
    scheduler.writeBack = { drive in
      fired.append(drive)
      firedAt = .now
    }

    // A burst of 10 schedules, 5ms apart. It holds the main thread throughout:
    // awaiting between them would let the timer fire mid-burst when the machine
    // is too busy to come back within the debounce.
    var last = ContinuousClock.now
    for _ in 0..<10 {
      usleep(5_000)
      last = .now
      scheduler.schedule(drive: 0)
    }

    try await waitUntil { !fired.isEmpty }
    #expect(fired == [0])
    // Counted from the first schedule, it would be 45ms early.
    let delay = last.duration(to: try #require(firedAt))
    #expect(delay > .seconds(Self.debounce) - .milliseconds(10))

    // Nothing further arrives once the window has closed.
    try await Task.sleep(for: .seconds(Self.debounce * 2))
    #expect(fired == [0])
  }

  @Test("schedule: ドライブ別に独立して fire する")
  func debouncePerDriveIndependent() async throws {
    let scheduler = DiskWriteBackScheduler(debounceInterval: Self.debounce)
    var fired: [Int] = []
    scheduler.writeBack = { drive in fired.append(drive) }

    scheduler.schedule(drive: 0)
    scheduler.schedule(drive: 1)

    try await waitUntil { fired.count == 2 }
    #expect(fired.sorted() == [0, 1])
  }

  @Test("flushNow: 予約中タイマを即発火する")
  func flushNowFiresImmediately() async throws {
    let scheduler = DiskWriteBackScheduler(debounceInterval: 10.0)  // long enough that it never fires on its own
    var fired: [Int] = []
    scheduler.writeBack = { drive in fired.append(drive) }

    scheduler.schedule(drive: 0)
    #expect(fired.isEmpty)

    scheduler.flushNow(drive: 0)
    #expect(fired == [0])
  }

  @Test("flushNow: 予約なしドライブは no-op")
  func flushNowNoOpWhenUnscheduled() {
    let scheduler = DiskWriteBackScheduler(debounceInterval: 1.0)
    var fired: [Int] = []
    scheduler.writeBack = { drive in fired.append(drive) }

    scheduler.flushNow(drive: 0)
    #expect(fired.isEmpty)
  }

  @Test("flushAll: 全ドライブを即発火する")
  func flushAllFiresAll() {
    let scheduler = DiskWriteBackScheduler(debounceInterval: 10.0)
    var fired: [Int] = []
    scheduler.writeBack = { drive in fired.append(drive) }

    scheduler.schedule(drive: 0)
    scheduler.schedule(drive: 1)
    scheduler.flushAll()

    #expect(fired.sorted() == [0, 1])
  }

  @Test("schedule: バースト中に flush が走った後の追加書込も別の fire になる")
  func scheduleAfterFlush() async throws {
    let scheduler = DiskWriteBackScheduler(debounceInterval: Self.debounce)
    var fired: [Int] = []
    scheduler.writeBack = { drive in fired.append(drive) }

    scheduler.schedule(drive: 0)
    try await waitUntil { fired.count == 1 }
    #expect(fired == [0])

    scheduler.schedule(drive: 0)
    try await waitUntil { fired.count == 2 }
    #expect(fired == [0, 0])
  }
}
