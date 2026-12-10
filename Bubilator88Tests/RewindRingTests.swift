import CoreGraphics
import Foundation
import Testing
@testable import Bubilator88

/// Pins the pacing the rewind ring had while its fields lived on the view
/// model, so moving them behind `EmulationQueue` changes nothing the user sees.
///
/// The mutating calls stay outside `#expect`: the macro cannot take them.
struct RewindRingTests {
  private func snapshot(_ tag: UInt8, thumbnail: CGImage? = nil) -> RewindSnapshot {
    RewindSnapshot(state: Data([tag]), thumbnail: thumbnail)
  }

  private func image() -> CGImage? {
    CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
              space: CGColorSpaceCreateDeviceRGB(),
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
  }

  /// Every 30th frame, 0.5 s at 60 fps.
  @Test func snapshotIsDueOnEveryThirtiethFrame() {
    var ring = RewindRing()
    let due = (1...90).filter { _ in ring.countFrame() }
    #expect(due == [30, 60, 90])
  }

  @Test func clearRestartsTheSnapshotCadence() {
    var ring = RewindRing()
    for _ in 0..<10 { _ = ring.countFrame() }
    ring.clear()
    let due = (1...60).filter { _ in ring.countFrame() }
    #expect(due == [30, 60])
  }

  /// 60 snapshots, a 30 s window. The oldest goes first.
  @Test func keepsTheNewestSixty() {
    var ring = RewindRing()
    for tag in 0...60 {
      ring.push(snapshot(UInt8(tag)))
    }
    #expect(ring.count == 60)
    #expect(ring.oldest?.state == Data([1]))
    let newest = ring.popLast()
    #expect(newest?.state == Data([60]))
  }

  @Test func popLastTakesTheNewest() {
    var ring = RewindRing()
    let fromEmpty = ring.popLast()
    #expect(fromEmpty == nil)
    ring.push(snapshot(0))
    ring.push(snapshot(1))
    let newest = ring.popLast()
    #expect(newest?.state == Data([1]))
    #expect(ring.count == 1)
    #expect(ring.oldest?.state == Data([0]))
  }

  @Test func clearEmptiesTheRing() {
    var ring = RewindRing()
    ring.push(snapshot(0))
    ring.push(snapshot(1))
    ring.clear()
    #expect(ring.count == 0)
    #expect(ring.oldest == nil)
  }

  @Test func thumbnailsSkipSnapshotsWithoutOne() throws {
    let thumbnail = try #require(image())
    var ring = RewindRing()
    ring.push(snapshot(0))
    ring.push(snapshot(1, thumbnail: thumbnail))
    #expect(ring.thumbnails.count == 1)
  }

  /// Holding the key pops a snapshot at once, then one every 4th loop tick.
  @Test func holdStepsOnTheFirstTickThenEveryFourth() {
    var ring = RewindRing()
    ring.beginHold()
    let ticks = (0..<9).map { _ in ring.countHoldTick() }
    #expect(ticks == [true, false, false, false, true, false, false, false, true])
  }

  @Test func beginHoldRestartsThePacing() {
    var ring = RewindRing()
    ring.beginHold()
    _ = ring.countHoldTick()
    _ = ring.countHoldTick()
    ring.beginHold()
    let next = ring.countHoldTick()
    #expect(next)
  }

  /// `clearRewindBuffer()` resets the pacing but leaves ending the hold to
  /// `stopRewindHold()`.
  @Test func clearRestartsTheHoldPacingButKeepsTheHold() {
    var ring = RewindRing()
    ring.beginHold()
    _ = ring.countHoldTick()
    _ = ring.countHoldTick()
    ring.clear()
    #expect(ring.isActive)
    let next = ring.countHoldTick()
    #expect(next)
  }

  @Test func holdFlagFollowsBeginAndEnd() {
    var ring = RewindRing()
    #expect(!ring.isActive)
    ring.beginHold()
    #expect(ring.isActive)
    ring.endHold()
    #expect(!ring.isActive)
  }
}
