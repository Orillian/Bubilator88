import Testing
import Foundation
@testable import Bubilator88

/// The widget's `bubilator88://resume` and `bubilator88://load?slot=N`.
struct StateLoadRequestTests {

  private func parse(_ string: String) throws -> StateLoadRequest? {
    try StateLoadRequest.parse(URL(string: string)!, slotCount: 30)
  }

  @Test func resume() throws {
    #expect(try parse("bubilator88://resume") == .resume)
    #expect(try parse("BUBILATOR88://Resume") == .resume)
  }

  @Test func slot() throws {
    #expect(try parse("bubilator88://load?slot=1") == .slot(1))
    #expect(try parse("bubilator88://load?slot=30") == .slot(30))
  }

  @Test(arguments: ["bubilator88://load", "bubilator88://load?slot=0",
                    "bubilator88://load?slot=31", "bubilator88://load?slot=x"])
  func badSlot(_ string: String) {
    #expect(throws: StateLoadURLError.badSlot) { try parse(string) }
  }

  /// Other hosts, `boot` included, are left to `LaunchRequest.parse`.
  @Test func otherURLs() throws {
    #expect(try parse("bubilator88://boot?arg=/a.d88") == nil)
    #expect(try parse("bubilator88://nothing") == nil)
    #expect(try parse("file:///resume") == nil)
  }
}
