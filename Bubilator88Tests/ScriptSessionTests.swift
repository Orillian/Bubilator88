import Bubilator88Core
import Foundation
import Testing
@testable import Bubilator88

/// Pins the change detection `syncScriptMountsIfChanged` had while the mount
/// snapshot lived on the view model: the UI hears about a drive only when its
/// script mount changes.
///
/// The mutating calls stay outside `#expect`: the macro cannot take them.
struct ScriptSessionTests {
  private let disk = ScriptMountKey(path: "game.d88", imageIndex: 0)

  @Test func firstMountIsAChange() {
    var session = ScriptSession()
    let changed = session.noteMount(disk, drive: 0)
    #expect(changed)
    #expect(session.mounts == [disk, nil])
  }

  @Test func sameMountAgainIsNoChange() {
    var session = ScriptSession()
    _ = session.noteMount(disk, drive: 0)
    let changed = session.noteMount(disk, drive: 0)
    #expect(!changed)
  }

  /// `disk select` keeps the path and moves the image index.
  @Test func anotherImageOfTheSameFileIsAChange() {
    var session = ScriptSession()
    _ = session.noteMount(disk, drive: 0)
    let changed = session.noteMount(ScriptMountKey(path: "game.d88", imageIndex: 1), drive: 0)
    #expect(changed)
  }

  /// `disk eject`.
  @Test func emptyingADriveIsAChange() {
    var session = ScriptSession()
    _ = session.noteMount(disk, drive: 1)
    let ejected = session.noteMount(nil, drive: 1)
    let stillEmpty = session.noteMount(nil, drive: 1)
    #expect(ejected)
    #expect(!stillEmpty)
    #expect(session.mounts == [nil, nil])
  }

  @Test func drivesAreTrackedSeparately() {
    var session = ScriptSession()
    _ = session.noteMount(disk, drive: 0)
    let other = session.noteMount(disk, drive: 1)
    #expect(other)
    #expect(session.mounts == [disk, disk])
  }

  /// The user's own key, pressed and released two frames apart: a `tap`.
  @Test func recordsTheUsersOwnKeys() {
    var session = ScriptSession()
    let recorder = ScriptRecorder(setup: [])
    session.recorder = recorder
    let key = PC88Key(1, 7)
    session.record(.pressKey(key, record: true))
    recorder.frameIndex += 2
    session.record(.releaseKey(key, record: true))
    #expect(recorder.finish() == [.key(key, .tap(hold: 2))])
  }

  /// Keys from the paste queue and the script player stay out of a recording.
  @Test func skipsInjectedKeys() {
    var session = ScriptSession()
    let recorder = ScriptRecorder(setup: [])
    session.recorder = recorder
    let key = PC88Key(1, 7)
    session.record(.pressKey(key, record: false))
    recorder.frameIndex += 2
    session.record(.releaseKey(key, record: false))
    session.record(.releaseAllKeys)
    #expect(recorder.finish().isEmpty)
  }

  @Test func startsWithNothingInstalled() {
    let session = ScriptSession()
    #expect(session.player == nil)
    #expect(session.recorder == nil)
    #expect(session.dir == nil)
    #expect(session.mounts == [nil, nil])
  }
}
