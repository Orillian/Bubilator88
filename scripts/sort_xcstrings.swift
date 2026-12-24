#!/usr/bin/env swift
// sort_xcstrings.swift — put String Catalog keys in the order Xcode writes them.
//
// Usage:
//     swift scripts/sort_xcstrings.swift [CATALOG.xcstrings ...]
//
// With no arguments, sorts every catalog in Bubilator88/Resources.
//
// Xcode rewrites a catalog in `localizedStandardCompare` order when it syncs it,
// so keys added anywhere else by hand or by a tool come back later as a huge
// reordering diff. `xcstringstool sync` sorts differently and does not help.
// Entries are moved as text, so nothing inside them is reformatted.

import Foundation

func sortCatalog(_ url: URL) throws {
  let text = try String(contentsOf: url, encoding: .utf8)
  let lines = text.components(separatedBy: "\n")
  guard let open = lines.firstIndex(of: "  \"strings\" : {"),
        let close = lines[open...].firstIndex(where: { $0 == "  }," || $0 == "  }" })
  else { throw CocoaError(.fileReadCorruptFile) }

  var entries: [(key: String, body: [String])] = []
  for line in lines[(open + 1)..<close] {
    if line.hasPrefix("    \""), line.hasSuffix(" : {") {
      let literal = Data(line.dropLast(" : {".count).utf8)
      let key = try JSONDecoder().decode(String.self, from: literal)
      entries.append((key, [line]))
    } else if entries.isEmpty {
      throw CocoaError(.fileReadCorruptFile)
    } else {
      entries[entries.count - 1].body.append(line == "    }," ? "    }" : line)
    }
  }

  entries.sort {
    let order = $0.key.localizedStandardCompare($1.key)
    return order == .orderedSame ? $0.key < $1.key : order == .orderedAscending
  }
  for index in entries.indices.dropLast() {
    entries[index].body[entries[index].body.count - 1] += ","
  }

  let sorted = (lines[...open] + entries.flatMap(\.body) + lines[close...]).joined(separator: "\n")
  if sorted != text {
    try sorted.write(to: url, atomically: true, encoding: .utf8)
    print("sorted \(url.lastPathComponent)")
  }
}

var catalogs = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
if catalogs.isEmpty {
  let resources = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Bubilator88/Resources")
  catalogs = try FileManager.default
    .contentsOfDirectory(at: resources, includingPropertiesForKeys: nil)
    .filter { $0.pathExtension == "xcstrings" }
}
for catalog in catalogs {
  try sortCatalog(catalog)
}
