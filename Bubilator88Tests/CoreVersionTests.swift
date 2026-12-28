import Foundation
import Testing
@testable import Bubilator88

struct CoreVersionTests {
  private let manifest = Data(#"{"core_revision": "83b7ffe", "core_version": "1.20.4", "images": {}}"#.utf8)

  @Test func pinnedBuildReportsTheManifestVersion() {
    #expect(CoreVersion.resolve(localBuild: "", manifest: manifest) == "1.20.4")
    #expect(CoreVersion.resolve(localBuild: nil, manifest: manifest) == "1.20.4")
  }

  @Test func localCoreWinsOverThePin() {
    #expect(CoreVersion.resolve(localBuild: "f1100bb", manifest: manifest) == "f1100bb")
  }

  @Test func missingOrBrokenManifestReportsNothing() {
    #expect(CoreVersion.resolve(localBuild: nil, manifest: nil) == nil)
    #expect(CoreVersion.resolve(localBuild: "", manifest: Data("{}".utf8)) == nil)
  }

  /// The app bundle really carries a version, whichever way it was built.
  @Test func theAppKnowsItsCore() {
    #expect(CoreVersion.current?.isEmpty == false)
  }
}
