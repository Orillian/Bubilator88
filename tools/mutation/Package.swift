// swift-tools-version: 6.2

import PackageDescription

// Pins the mutation testing tool that scripts/mutation_test.sh runs. It is a
// package of its own so that neither the app nor the public core depends on it.
//
// The fork adds the bitwise operators to ericodx/swift-mutation-testing v1.8.0;
// most of the Z80 core's expressions are made of them. Go back to upstream once
// it has them.
let package = Package(
  name: "MutationTools",
  platforms: [.macOS(.v15)],
  dependencies: [
    .package(
      url: "https://github.com/bubio/swift-mutation-testing.git",
      revision: "a0f52164325504296fe9e9795b8afb7607ca7a21")
  ],
  targets: [
    .target(
      name: "MutationTools",
      dependencies: [
        .product(name: "swift-mutation-testing", package: "swift-mutation-testing")
      ])
  ]
)
