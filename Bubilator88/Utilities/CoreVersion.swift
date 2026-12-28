import Foundation

/// The version of Bubilator88Core this app was built with.
nonisolated enum CoreVersion {
  /// `nil` when neither source below names a version.
  static let current: String? = resolve(
    localBuild: Bundle.main.infoDictionary?["B88CoreVersion"] as? String,
    manifest: Bundle.main.url(forResource: "manifest", withExtension: "json")
      .flatMap { try? Data(contentsOf: $0) })

  /// - Parameters:
  ///   - localBuild: What `scripts/build_macos.sh` passes when it builds the
  ///     sibling core clone. Empty in every other build.
  ///   - manifest: `Shared/BlankDisks/manifest.json`, which records the pinned
  ///     core; CI fails when it differs from `Package.resolved`.
  static func resolve(localBuild: String?, manifest: Data?) -> String? {
    if let localBuild, !localBuild.isEmpty { return localBuild }
    struct Manifest: Decodable { let core_version: String }
    return manifest.flatMap { try? JSONDecoder().decode(Manifest.self, from: $0) }?.core_version
  }
}
