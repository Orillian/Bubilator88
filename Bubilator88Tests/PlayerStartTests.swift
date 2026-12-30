import AVFoundation
import Testing
@testable import Bubilator88

@Suite("Starting an audio player node")
struct PlayerStartTests {
  /// Without an engine `play` raises an exception, as it does when the output
  /// device fails to start. That one cannot be brought about on purpose.
  @Test("a player that cannot start throws instead of raising an exception")
  func failureIsAnError() {
    let player = AVAudioPlayerNode()
    #expect(throws: (any Error).self) { try player.startPlaying() }
    #expect(!player.isPlaying)
  }
}
