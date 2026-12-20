import Testing
import Bubilator88Core
import Foundation
@testable import Bubilator88

/// `@MainActor`: the launch parsers live in the app target, whose default
/// actor isolation is the main actor.
@MainActor
struct LaunchRequestTests {

  typealias BootMode = EmulatorViewModel.BootMode
  typealias DiskSpec = LaunchRequest.DiskSpec
  typealias Mount = LaunchRequest.Mount

  private func parse(_ argv: [String]) throws -> LaunchRequest {
    try LaunchRequest.parse(argv: argv, baseDirectory: "/cwd")
  }

  private func url(_ string: String) -> URL {
    URL(string: string)!
  }

  // MARK: - Syntax examples from QUASI88's manual (doc/manual.txt:44-71)
  //
  // a.d88 and b.d88 are single-image files; x.d88 and y.d88 hold several.
  // `parse` cannot know the image count, so these tests only check that an
  // omitted index comes through as nil. The final drive assignment is verified
  // against resolveMounts.

  @Test("quasi88 a.d88 → drive 1 のみ")
  func manualSingleFile() throws {
    let req = try parse(["/d/a.d88"])
    #expect(req.disks == [DiskSpec(path: "/d/a.d88", imageIndex: nil)])
  }

  @Test("quasi88 a.d88 b.d88 → drive 1 = a, drive 2 = b")
  func manualTwoFiles() throws {
    let req = try parse(["/d/a.d88", "/d/b.d88"])
    #expect(req.disks == [DiskSpec(path: "/d/a.d88", imageIndex: nil),
                          DiskSpec(path: "/d/b.d88", imageIndex: nil)])
  }

  @Test("quasi88 x.d88 → 複数面なら drive 1 = 1面目, drive 2 = 2面目")
  func manualSingleMultiImageFile() throws {
    let req = try parse(["/d/x.d88"])
    let mounts = LaunchRequest.resolveMounts(req.disks) { _ in 4 }
    #expect(mounts == [Mount(drive: 0, path: "/d/x.d88", imageIndex: 0),
                       Mount(drive: 1, path: "/d/x.d88", imageIndex: 1)])
  }

  @Test("quasi88 a.d88 → 単一面なら drive 2 は空のまま")
  func manualSingleImageFileLeavesDrive1Empty() throws {
    let req = try parse(["/d/a.d88"])
    let mounts = LaunchRequest.resolveMounts(req.disks) { _ in 1 }
    #expect(mounts == [Mount(drive: 0, path: "/d/a.d88", imageIndex: 0)])
  }

  @Test("quasi88 x.d88 3 → drive 1 = 3面目, drive 2 = 空")
  func manualSingleFileWithNumber() throws {
    let req = try parse(["/d/x.d88", "3"])
    #expect(req.disks == [DiskSpec(path: "/d/x.d88", imageIndex: 2)])
    let mounts = LaunchRequest.resolveMounts(req.disks) { _ in 4 }
    #expect(mounts == [Mount(drive: 0, path: "/d/x.d88", imageIndex: 2)])
  }

  @Test("quasi88 x.d88 2 4 → 同じファイルの 2面目/4面目")
  func manualSingleFileWithTwoNumbers() throws {
    let req = try parse(["/d/x.d88", "2", "4"])
    #expect(req.disks == [DiskSpec(path: "/d/x.d88", imageIndex: 1),
                          DiskSpec(path: "/d/x.d88", imageIndex: 3)])
    let mounts = LaunchRequest.resolveMounts(req.disks) { _ in 4 }
    #expect(mounts == [Mount(drive: 0, path: "/d/x.d88", imageIndex: 1),
                       Mount(drive: 1, path: "/d/x.d88", imageIndex: 3)])
  }

  @Test("quasi88 x.d88 y.d88 → それぞれの 1面目")
  func manualTwoMultiImageFiles() throws {
    let req = try parse(["/d/x.d88", "/d/y.d88"])
    let mounts = LaunchRequest.resolveMounts(req.disks) { _ in 4 }
    #expect(mounts == [Mount(drive: 0, path: "/d/x.d88", imageIndex: 0),
                       Mount(drive: 1, path: "/d/y.d88", imageIndex: 0)])
  }

  @Test("quasi88 x.d88 3 y.d88 → x の 3面目, y の 1面目")
  func manualNumberOnFirstFileOnly() throws {
    let req = try parse(["/d/x.d88", "3", "/d/y.d88"])
    #expect(req.disks == [DiskSpec(path: "/d/x.d88", imageIndex: 2),
                          DiskSpec(path: "/d/y.d88", imageIndex: nil)])
  }

  @Test("quasi88 x.d88 y.d88 3 → x の 1面目, y の 3面目")
  func manualNumberOnSecondFileOnly() throws {
    let req = try parse(["/d/x.d88", "/d/y.d88", "3"])
    #expect(req.disks == [DiskSpec(path: "/d/x.d88", imageIndex: nil),
                          DiskSpec(path: "/d/y.d88", imageIndex: 2)])
  }

  @Test("quasi88 x.d88 4 y.d88 2 → x の 4面目, y の 2面目")
  func manualNumbersOnBothFiles() throws {
    let req = try parse(["/d/x.d88", "4", "/d/y.d88", "2"])
    #expect(req.disks == [DiskSpec(path: "/d/x.d88", imageIndex: 3),
                          DiskSpec(path: "/d/y.d88", imageIndex: 1)])
  }

  @Test("3個目以降のイメージ指定は無視される (manual.txt:30)")
  func manualExtraFilesIgnored() throws {
    let req = try parse(["/d/a.d88", "/d/b.d88", "/d/c.d88"])
    #expect(req.disks == [DiskSpec(path: "/d/a.d88", imageIndex: nil),
                          DiskSpec(path: "/d/b.d88", imageIndex: nil)])
  }

  @Test("同一ファイルを2回・番号省略なら drive 2 は 2面目")
  func sameFileTwiceAuto() throws {
    let req = try parse(["/d/x.d88", "/d/x.d88"])
    let mounts = LaunchRequest.resolveMounts(req.disks) { _ in 4 }
    #expect(mounts == [Mount(drive: 0, path: "/d/x.d88", imageIndex: 0),
                       Mount(drive: 1, path: "/d/x.d88", imageIndex: 1)])
  }

  // MARK: - m3u / m3u8 playlists
  //
  // A playlist entry is treated exactly like a d88 image, so the parsed shape is
  // identical to the d88 case. resolveMounts makes the final assignment from the
  // entry count; the path that actually reads files lives in EmulatorViewModel.

  @Test("プレイリスト単独指定", arguments: ["/d/games.m3u", "/d/games.m3u8", "/d/GAMES.M3U"])
  func playlistAlone(path: String) throws {
    let req = try parse([path])
    #expect(req.disks == [DiskSpec(path: path, imageIndex: nil)])
    #expect(req.isPlaylistLaunch)
  }

  @Test("プレイリスト + エントリ番号は d88 の面指定と同じ形")
  func playlistWithEntryNumbers() throws {
    #expect(try parse(["/d/g.m3u", "3"]).disks == [DiskSpec(path: "/d/g.m3u", imageIndex: 2)])
    #expect(try parse(["/d/g.m3u", "2", "4"]).disks
      == [DiskSpec(path: "/d/g.m3u", imageIndex: 1),
          DiskSpec(path: "/d/g.m3u", imageIndex: 3)])
  }

  @Test("番号省略のプレイリストは エントリ1→drive0 / エントリ2→drive1")
  func playlistAutoAssignsTwoDrives() throws {
    let req = try parse(["/d/g.m3u"])
    #expect(LaunchRequest.resolveMounts(req.disks) { _ in 3 }
      == [Mount(drive: 0, path: "/d/g.m3u", imageIndex: 0),
          Mount(drive: 1, path: "/d/g.m3u", imageIndex: 1)])
    // With only one entry, drive 1 stays empty
    #expect(LaunchRequest.resolveMounts(req.disks) { _ in 1 }
      == [Mount(drive: 0, path: "/d/g.m3u", imageIndex: 0)])
  }

  @Test("d88 との混在は不可", arguments: [
    ["/d/g.m3u", "/d/a.d88"], ["/d/a.d88", "/d/g.m3u"],
    ["/d/g.m3u", "2", "/d/a.d88"], ["/d/a.d88", "2", "/d/g.m3u8"],
    ["/d/a.d88", "/d/b.d88", "/d/g.m3u"],
  ])
  func playlistMixedWithD88Rejected(argv: [String]) {
    #expect(throws: LaunchParseError.playlistMustBeAlone) {
      try LaunchRequest.parse(argv: argv, baseDirectory: "/cwd")
    }
  }

  @Test("プレイリストの複数指定は不可")
  func multiplePlaylistsRejected() {
    #expect(throws: LaunchParseError.playlistMustBeAlone) {
      try LaunchRequest.parse(argv: ["/d/g.m3u", "/d/h.m3u8"], baseDirectory: "/cwd")
    }
  }

  @Test("d88 のみなら isPlaylistLaunch は false")
  func d88IsNotPlaylist() throws {
    #expect(try parse(["/d/a.d88"]).isPlaylistLaunch == false)
    #expect(try parse([]).isPlaylistLaunch == false)
  }

  // MARK: - Options

  @Test("起動モードオプション", arguments: [
    ("-v2", BootMode.n88v2), ("-v1h", BootMode.n88v1h),
    ("-v1s", BootMode.n88v1s), ("-n", BootMode.n),
    ("-V2", BootMode.n88v2), ("-V1H", BootMode.n88v1h),
  ])
  func systemOptions(raw: String, expected: BootMode) throws {
    #expect(try parse([raw, "/d/a.d88"]).system == expected)
  }

  @Test("クロックオプション", arguments: [("-4mhz", false), ("-8mhz", true), ("-8MHz", true)])
  func clockOptions(raw: String, expected: Bool) throws {
    #expect(try parse([raw, "/d/a.d88"]).clock8MHz == expected)
  }

  @Test("起動ストラップオプション")
  func bootStrapOptions() throws {
    #expect(try parse(["-romboot"]).bootStrap == .rom)
    #expect(try parse(["-diskboot", "/d/a.d88"]).bootStrap == .disk)
    #expect(try parse(["/d/a.d88"]).bootStrap == nil)
  }

  @Test("モニタ周波数オプション", arguments: [
    ("-24k", MonitorType.khz24), ("-15k", MonitorType.khz15), ("-15K", MonitorType.khz15),
  ])
  func monitorTypeOptions(raw: String, expected: MonitorType) throws {
    #expect(try parse([raw, "/d/a.d88"]).monitorType == expected)
  }

  @Test("メモリウェイトオプション", arguments: [
    ("-mem_wait", true), ("-mem_nowait", false), ("-MEM_WAIT", true),
  ])
  func memoryWaitDipOptions(raw: String, expected: Bool) throws {
    #expect(try parse([raw, "/d/a.d88"]).memoryWaitDip == expected)
  }

  @Test("PCG-8800 オプション", arguments: [
    (["-pcg"], true), (["-nopcg"], false), (["-NOPCG"], false), (["-pcg", "-nopcg"], false),
  ])
  func pcgOptions(raw: [String], expected: Bool) throws {
    #expect(try parse(raw + ["/d/a.d88"]).pcgEnabled == expected)
  }

  @Test("拡張RAMオプション", arguments: [
    (["-extram", "8"], 8), (["-extram", "1"], 1), (["-extram", "0"], 0),
    (["-EXTRAM", "8"], 8), (["-noextram"], 0), (["-extram", "8", "-noextram"], 0),
  ])
  func extramOptions(raw: [String], expected: Int) throws {
    let req = try parse(raw + ["/d/a.d88"])
    #expect(req.extramCards == expected)
    #expect(req.disks == [DiskSpec(path: "/d/a.d88", imageIndex: nil)])
  }

  @Test("-extram の値は 0/1/8 のみ", arguments: ["2", "16", "-1", "x"])
  func extramRejectsOtherSizes(value: String) {
    #expect(throws: LaunchParseError.badExtRAM(value)) {
      try parse(["-extram", value, "/d/a.d88"])
    }
  }

  @Test("-extram の値がなければエラー")
  func extramNeedsAValue() {
    #expect(throws: LaunchParseError.badExtRAM(nil)) {
      try parse(["/d/a.d88", "-extram"])
    }
  }

  @Test("排他オプションは最後の指定が勝つ (manual.txt:74-76)")
  func lastOptionWins() throws {
    let req = try parse(["-v1s", "-v2", "-4mhz", "-8mhz", "-24k", "-15k",
                         "-mem_nowait", "-mem_wait", "/d/a.d88"])
    #expect(req.system == .n88v2)
    #expect(req.clock8MHz == true)
    #expect(req.monitorType == .khz15)
    #expect(req.memoryWaitDip == true)
  }

  @Test("オプションはファイル名の後にも書ける")
  func optionAfterFile() throws {
    let req = try parse(["/d/x.d88", "2", "-v1h"])
    #expect(req.disks == [DiskSpec(path: "/d/x.d88", imageIndex: 1)])
    #expect(req.system == .n88v1h)
  }

  @Test("オプション未指定なら現在の設定を維持 (nil)")
  func noOptionsMeansKeepSettings() throws {
    let req = try parse(["/d/a.d88"])
    #expect(req.system == nil)
    #expect(req.clock8MHz == nil)
    #expect(req.bootStrap == nil)
    #expect(req.monitorType == nil)
    #expect(req.pcgEnabled == nil)
    #expect(req.memoryWaitDip == nil)
    #expect(req.extramCards == nil)
  }

  @Test("引数なしはディスク無し + 全オプション nil")
  func emptyArgv() throws {
    let req = try parse([])
    #expect(req.disks.isEmpty)
    #expect(req.system == nil)
  }

  // MARK: - Parsing image indices

  @Test("イメージ番号は 16進/8進も受け付ける (strtol base 0 相当)")
  func imageNumberRadix() throws {
    #expect(try parse(["/d/x.d88", "0x4"]).disks == [DiskSpec(path: "/d/x.d88", imageIndex: 3)])
    #expect(try parse(["/d/x.d88", "010"]).disks == [DiskSpec(path: "/d/x.d88", imageIndex: 7)])
  }

  @Test("範囲外のイメージ番号はエラー", arguments: [0, -1, 33])
  func badImageNumber(n: Int) {
    #expect(throws: LaunchParseError.badImageNumber(n)) {
      try LaunchRequest.parse(argv: ["/d/x.d88", "\(n)"], baseDirectory: "/cwd")
    }
  }

  @Test("数字でない引数はファイル名として扱われる")
  func nonNumericArgIsFilename() throws {
    let req = try parse(["/d/x.d88", "2abc"])
    #expect(req.disks == [DiskSpec(path: "/d/x.d88", imageIndex: nil),
                          DiskSpec(path: "/cwd/2abc", imageIndex: nil)])
  }

  // MARK: - Path resolution

  @Test("CLI の相対パスは作業ディレクトリ基準で解決される")
  func relativePathResolvedAgainstCwd() throws {
    #expect(try parse(["games/ys.d88"]).disks
      == [DiskSpec(path: "/cwd/games/ys.d88", imageIndex: nil)])
  }

  @Test("チルダは展開される")
  func tildeExpanded() throws {
    let req = try parse(["~/ys.d88"])
    #expect(req.disks[0].path == NSHomeDirectory() + "/ys.d88")
  }

  @Test("URL の相対パスはエラー")
  func urlRelativePathRejected() {
    #expect(throws: LaunchParseError.relativePathNotAllowed("ys.d88")) {
      try LaunchRequest.parse(url("bubilator88://boot?arg=ys.d88"))
    }
  }

  // MARK: - URL

  @Test("URL の arg 項目は argv として順序どおり解析される")
  func urlArgOrder() throws {
    let req = try LaunchRequest.parse(
      url("bubilator88://boot?arg=-v2&arg=-8mhz&arg=/d/x.d88&arg=2&arg=4"))
    #expect(req.system == .n88v2)
    #expect(req.clock8MHz == true)
    #expect(req.disks == [DiskSpec(path: "/d/x.d88", imageIndex: 1),
                          DiskSpec(path: "/d/x.d88", imageIndex: 3)])
  }

  @Test("日本語 + スペースを含むパスが percent-encoding を往復する")
  func japaneseSpacePathRoundTrip() throws {
    let path = "/Volumes/CrucialX6/roms/PC88/TEST/イース II.d88"
    var components = URLComponents()
    components.scheme = "bubilator88"
    components.host = "boot"
    components.queryItems = [URLQueryItem(name: "arg", value: "-v1h"),
                             URLQueryItem(name: "arg", value: path)]
    let built = try #require(components.url)

    let req = try LaunchRequest.parse(built)
    #expect(req.system == .n88v1h)
    #expect(req.disks == [DiskSpec(path: path, imageIndex: nil)])
  }

  // MARK: - Errors

  @Test("スキーム違いは notBubilatorScheme")
  func wrongScheme() {
    #expect(throws: LaunchParseError.notBubilatorScheme) {
      try LaunchRequest.parse(url("otherscheme://boot?arg=/x.d88"))
    }
  }

  @Test("host 違いは badHost")
  func wrongHost() {
    #expect(throws: LaunchParseError.badHost) {
      try LaunchRequest.parse(url("bubilator88://notboot?arg=/x.d88"))
    }
  }

  @Test("host なしは badHost")
  func missingHost() {
    #expect(throws: LaunchParseError.badHost) {
      try LaunchRequest.parse(url("bubilator88:///boot?arg=/x.d88"))
    }
  }

  @Test("arg が 1 個も無ければ missingArguments")
  func missingArguments() {
    #expect(throws: LaunchParseError.missingArguments) {
      try LaunchRequest.parse(url("bubilator88://boot?disk0=/x.d88"))
    }
  }

  @Test("不明なオプションはエラー")
  func unknownOption() {
    #expect(throws: LaunchParseError.unknownOption("-sd2")) {
      try LaunchRequest.parse(argv: ["-sd2", "/d/a.d88"], baseDirectory: "/cwd")
    }
  }

  // MARK: - CLI

  @Test("macOS/Xcode が注入する引数は捨てられる")
  func stripSystemArguments() {
    let stripped = LaunchRequest.stripSystemArguments(
      ["-psn_0_123456", "-NSDocumentRevisionsDebugMode", "YES",
       "-AppleLanguages", "(ja)", "-v2", "/d/a.d88"])
    #expect(stripped == ["-v2", "/d/a.d88"])
  }

  @Test("システム注入分しか無ければ nil (Finder からの通常起動)")
  func commandLineWithOnlySystemArguments() throws {
    let req = try LaunchRequest.fromCommandLine(["/App/Bubilator88", "-psn_0_123456"],
                                                currentDirectory: "/cwd")
    #expect(req == nil)
  }

  @Test("コマンドライン引数は argv0 を除いて解析される")
  func commandLineParsesArgv() throws {
    let req = try LaunchRequest.fromCommandLine(["/App/Bubilator88", "-v2", "games/ys.d88", "2"],
                                                currentDirectory: "/cwd")
    #expect(req?.system == .n88v2)
    #expect(req?.disks == [DiskSpec(path: "/cwd/games/ys.d88", imageIndex: 1)])
  }

  // MARK: - Help

  @Test("-h / -help / --help はどれも wantsHelp を成立させる", arguments: ["-h", "-help", "--help", "-Help", "--HELP"])
  func wantsHelpRecognizesFlag(_ flag: String) {
    #expect(LaunchRequest.wantsHelp(["/App/Bubilator88", flag]))
  }

  @Test("ヘルプ指定が無ければ wantsHelp は false")
  func wantsHelpFalseWithoutFlag() {
    #expect(!LaunchRequest.wantsHelp(["/App/Bubilator88", "-v2", "/d/a.d88"]))
    #expect(!LaunchRequest.wantsHelp(["/App/Bubilator88"]))
  }

  @Test("他のオプションと組み合わせても検出される")
  func wantsHelpAmongOtherArguments() {
    #expect(LaunchRequest.wantsHelp(["/App/Bubilator88", "-v2", "--help", "/d/a.d88"]))
  }
}

/// How an archive's images are numbered at launch. `LaunchDiskSource` is pure
/// data, so this needs neither files nor a view model.
@MainActor
struct LaunchDiskSourceTests {

  private func entry(_ name: String, count: Int) -> LaunchDiskSource.Entry {
    .init(url: URL(filePath: "/cache/\(name)"), archiveEntryName: name,
          images: (0..<count).map { _ in D88Disk() })
  }

  @Test("images are numbered across entries, in entry order")
  func numbersAcrossEntries() {
    let source = LaunchDiskSource(entries: [entry("a.d88", count: 3), entry("b.d88", count: 1)],
                                  originArchiveURL: URL(filePath: "/x.zip"))
    #expect(source.imageCount == 4)
    let expected = [("a.d88", 0), ("a.d88", 1), ("a.d88", 2), ("b.d88", 0)]
    for (n, want) in expected.enumerated() {
      let located = source.locate(n)
      #expect(located?.archiveEntryName == want.0)
      // The position is inside the entry's own file, which is what write-back needs.
      #expect(located?.localIndex == want.1)
    }
  }

  @Test("a number past the last image, or a negative one, is not found")
  func outOfRange() {
    let source = LaunchDiskSource(entries: [entry("a.d88", count: 2)], originArchiveURL: nil)
    #expect(source.locate(2) == nil)
    #expect(source.locate(-1) == nil)
  }

  @Test("a plain d88 is one entry, so the number is the position in the file")
  func plainFile() {
    let source = LaunchDiskSource(
      entries: [.init(url: URL(filePath: "/d/x.d88"), archiveEntryName: nil,
                      images: [D88Disk(), D88Disk()])],
      originArchiveURL: nil)
    #expect(source.locate(1)?.localIndex == 1)
    #expect(source.locate(1)?.archiveEntryName == nil)
  }
}
