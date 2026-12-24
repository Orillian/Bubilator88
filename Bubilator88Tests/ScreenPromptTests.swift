import Bubilator88Core
import CoreGraphics
import Foundation
import Testing
@testable import Bubilator88

struct ScreenPromptTests {
  /// Text VRAM rows of real programs, and what Vision makes of some of them.
  @Test(arguments: [
    ("Please Set V2 Mode", ScreenPrompt.v2),
    ("V2 mode only", .v2),
    ("V 2   m o d e   o n l y", .v2),
    ("V2 mode required.", .v2),
    ("Please start in V2 mode.", .v2),
    ("CHANGE V2-MODE and PUSH RESET !", .v2),
    ("ONLY PC-8801xR/xH V2-MODE !", .v2),
    ("V2 ﾓｰﾄﾞ ﾆ ｼﾃ ﾀﾁｱｹﾞﾃ ｸﾀﾞｻｲ", .v2),
    ("72モードニシアリセットシテクダサイ", .v2),
    ("V2 モートニンテリセットシテクダサイロ", .v2),
    ("v2 moce only", .v2),
    ("SET V1 MODE", .v1),
    ("V-1モードに切り替えてリセットして下さい。", .v1),
    ("SET V1-S MODE", .v1),
    ("V2モードではありません。V2モードにしてください", .v2),
    ("V1 SET MODE", .v1),
    ("Please use V1 mode!!", .v1),
    ("et 8MHz mode pleage", .clock(mhz: 8)),
    ("Hi-speed ﾓｰﾄﾞ ﾆ ｼﾃ､ ﾘｾｯﾄ ｼﾃｸﾀﾞｻｲ", .highSpeed),
    ("Please Set 8M Mode", .clock(mhz: 8)),
    ("4MHz ﾆ ｼﾃ ｸﾀﾞｻｲ", .clock(mhz: 4)),
    ("スピードが異状です。モード設定を正しく行って下さい", .otherClock),
    ("S E L E C T   V 2 - M O D E ! !", .v2),
    ("PLEASE BOOT BY V2-MODE!", .v2),
    ("*** V2 MODE ｾﾝﾖｳﾃﾞｽ!! ***", .v2),
    ("V 2   ﾓ ｰ ﾄ ﾞ   ﾃ ﾞ   ｵ ﾂ ｶ ｲ ｸ ﾀ ﾞ ｻ ｲ", .v2),
    ("VEモードで起動してください。", .v2),
    ("「V2モードにせよ。さすれば、そなたの前にすばらしい世界が広がらん。」", .v2),
    ("sorry, this program 'ALPHA' is PC-8801mkIISR V2 mode only.", .v2),
    ("V1 mode ﾊﾀﾞﾒﾃﾞｽﾖ", .v2),
    ("ｺﾉ ﾌﾟﾛｸﾞﾗﾑ ﾊ V2 ﾓｰﾄﾞ ﾃﾞﾊ ﾄﾞｳｻ ｼﾏｾﾝ ｶﾗ ﾓｰﾄﾞ ｽｲｯﾁ ｦ ｷﾘｶｴﾃ ﾘｾｯﾄ ｼﾃ ｸﾀﾞｻｲ !!", .v1),
    ("Rimi's dangerous night requests V1-H Mode.", .v1h),
    ("V1-H OR V2 MODE ONLY", .v1hOrV2),
    ("ﾓｰﾄﾞｦﾅｵｼﾃﾈ!!", .v1hOrV2),
    ("ｵﾃｽｳﾃﾞｽｶﾞ､High speed ﾆ ｼﾃｸﾀﾞｻｲﾅ｡", .highSpeed),
    ("SET HIGH SPEED MODE !!", .highSpeed),
    ("注意：なるべく4MHzでやってね。", .clock(mhz: 4)),
    ("注意：8MHzでやると速すぎるわよ！", .clock(mhz: 4)),
    ("V2ﾓｰﾄﾞﾉ 4MHzﾃﾞ ﾘｾｯﾄｦ ｵｼﾃ ﾓﾗｴﾏﾍﾝｶ ･･･", ScreenPrompt(mode: .v2, clock: .mhz4)),
  ])
  func recognizes(line: String, prompt: ScreenPrompt) {
    #expect(ScreenPrompt.parse(line) == prompt)
  }

  @Test(arguments: [
    "", "NEC N-88 BASIC Version 2.3", "アナログ・モードで起動", "BGMモード", "BGM MODE SET",
    "V1/V2 MODE ONLY", "4MHz/8MHz SET", "SET 128M", "ADPCM MODE SET V10", "V2 MODE",
    "GAME V1.2 MODE SELECT", "HIGH SPEED START", "SPEED SELECT  HIGH SPEED",
    "[F5] SET V1 MODE", "1:V1 MODE START", "CPU CLOCK SELECT : 4MHz",
    "HOW TO USE  V2 MODE / V1 MODE", "MOUSE MODE V2.0", "V2 MODE SETTINGS", "4MHz SETTINGS", "V2 MODE SETUP",
    "DISPLAY MODE SELECT  4MHz", "V1モードで起動しないでください", "DO NOT SET V1 MODE", "4MHzにしないでください",
    "V1モードではサウンドボード2の音は出ません",
    "SAVEモードをSETしてください", "Mode      : V1 mode", "N88-BASIC V2ﾓｰﾄﾞ", "4M Hz ｼﾞｬﾅﾄ ｵﾄ ｶﾞ ｵｶｼｸﾅﾙﾖ",
    "このゲームはV2モードでもV1モードでも遊べますが、音楽を楽しむにはV2モードにしてください。どうぞよろしく。",
  ])
  func ignores(line: String) {
    #expect(ScreenPrompt.parse(line) == nil)
  }

  /// `row` counts the 25 text rows.
  private func reading(text: String = "", ocr: [(String, row: Int)]) -> ScreenReading {
    ScreenReading(
      sequence: 1, pixels: [UInt8](repeating: 0, count: 640 * 400 * 4), text: text,
      lines: ocr.map {
        ScreenTextLine(text: $0.0, rect: CGRect(x: 0, y: Double($0.row) / 25, width: 0.2, height: 0.04))
      })
  }

  @Test func textScreenCorrectsWhatVisionMisreads() {
    let screen = reading(text: "\nPlease Set 8M Mode\n", ocr: [("Please Set gi Moce", row: 1)])
    #expect(ScreenPrompt.find(in: screen) == .clock(mhz: 8))
  }

  @Test func textThatIsNotDisplayedCounts() {
    #expect(ScreenPrompt.find(in: reading(text: "V2 MODE ONLY !\n", ocr: [])) == .v2)
  }

  @Test func messageBrokenIntoLinesIsJoined() {
    let found = ScreenPrompt.find(in: reading(ocr: [("V2-MODE", row: 14), ("PLEASE", row: 2), ("SET", row: 8)]))
    #expect(found == .v2)
    #expect(ScreenPrompt.find(in: reading(ocr: [("2 MODE", row: 8), ("ONLY！", row: 11)])) == .v2)
    // Side by side, with the right one a little higher.
    let pieces = [("モード", 0.2, 0.482), ("エラー", 0.5, 0.480)].map {
      ScreenTextLine(text: $0.0, rect: CGRect(x: $0.1, y: $0.2, width: 0.2, height: 0.1))
    }
    #expect(ScreenPrompt.find(in: ScreenReading(sequence: 1, pixels: [], text: "", lines: pieces)) == .v1hOrV2)
  }

  @Test func labelOverAnUnrelatedPromptIsNotJoined() {
    #expect(ScreenPrompt.find(in: reading(ocr: [("Mode : V1 mode", row: 2), ("SELECT DRIVE", row: 8)])) == nil)
    #expect(ScreenPrompt.find(in: reading(ocr: [("MUSIC DISK", row: 2), ("V1 MODE", row: 4), ("PRESS START", row: 8)])) == nil)
  }

  @Test func menuWithANoteAboutTheClockIsNotJoined() {
    let menu = reading(ocr: [("DISPLAY SELECT", row: 8), ("[1] DIGITAL", row: 11), ("注意:8MHzで動作します", row: 23)])
    #expect(ScreenPrompt.find(in: menu) == nil)
  }

  @Test func modeForEachMonitorIsNoContradiction() {
    let found = ScreenPrompt.find(in: reading(ocr: [
      ("デジタルRGBモニターの人はV1-Hモードにして", row: 8), ("アナログRGBモニターの人はV2モードにしてから", row: 11),
      ("リセットして下さい。", row: 14),
    ]))
    #expect(found == .v1hOrV2)
  }

  @Test func contradictingRequestsAreIgnored() {
    #expect(ScreenPrompt.find(in: reading(ocr: [("SET V1 MODE", row: 2), ("SET V2 MODE", row: 4)])) == nil)
    let twice = reading(ocr: [("SET V2 MODE", row: 2), ("V2 MODE ONLY", row: 4)])
    #expect(ScreenPrompt.find(in: twice) == .v2)
  }

  @Test func readingFollowsTheScreen() {
    let old = reading(ocr: [("SET V2 MODE", row: 2)])
    let same = OCRFrame(sequence: 2, pixels: old.pixels)
    #expect(ScreenPrompt.find(in: old.updated(to: same)) == .v2)
    let moved = OCRFrame(sequence: 2, pixels: old.pixels.map { ~$0 })
    #expect(ScreenPrompt.find(in: old.updated(to: moved)) == nil)
  }

  @MainActor @Test func setupThatAnswers() {
    let v1s = MachineSetup(mode: .n88v1s, clock8MHz: false), v1h = MachineSetup(mode: .n88v1h, clock8MHz: false)
    let v2 = MachineSetup(mode: .n88v2, clock8MHz: false), v2fast = MachineSetup(mode: .n88v2, clock8MHz: true)
    #expect(v2.answering(.v1) == v1h)
    #expect(v1s.answering(.v1) == v1s)
    #expect(v1s.answering(.v1h) == v1h)
    #expect(v1s.answering(.v1hOrV2) == v2)
    #expect(v1h.answering(.v1hOrV2) == v1h)
    // Hi-speed is the mode first, then the clock.
    #expect(v1s.answering(.highSpeed) == v2)
    #expect(v2.answering(.highSpeed) == v2fast)
    #expect(v2.answering(.clock(mhz: 8)) == v2fast)
    #expect(v2fast.answering(.clock(mhz: 8)) == v2fast)
    #expect(v2fast.answering(.otherClock) == v2)
    #expect(MachineSetup(mode: .n88v1s, clock8MHz: true).answering(ScreenPrompt(mode: .v2, clock: .mhz4)) == v2)
  }

  /// A reading for the timer, with or without a request.
  private func reading(_ sequence: UInt64, _ line: String?) -> ScreenReading {
    ScreenReading(sequence: sequence, pixels: [], text: "",
                  lines: line.map { [ScreenTextLine(text: $0, rect: .zero)] } ?? [])
  }

  @Test func onlyAMessageThatStaysIsDue() {
    var timer = PromptTimer<ScreenPrompt>()
    let t = ContinuousClock.now
    #expect(timer.due(at: t) == nil)
    timer.update(reading(1, "SET V2 MODE"), at: t, find: ScreenPrompt.find)
    #expect(timer.due(at: t + .seconds(3)) == nil)
    // The screen stays, so there is no new reading.
    timer.update(reading(1, "SET V2 MODE"), at: t + .seconds(4), find: ScreenPrompt.find)
    #expect(timer.due(at: t + .seconds(4)) == .v2)
    timer.update(reading(2, "SET V1 MODE"), at: t + .seconds(4), find: ScreenPrompt.find)
    #expect(timer.due(at: t + .seconds(5)) == nil)
    #expect(timer.due(at: t + .seconds(8)) == .v1)
    timer.markAnswered()
    timer.update(reading(2, "SET V1 MODE"), at: t + .seconds(9), find: ScreenPrompt.find)
    #expect(timer.due(at: t + .seconds(20)) == nil)
  }

  @Test func blinkingMessageIsDueWhileItShows() {
    var timer = PromptTimer<ScreenPrompt>()
    let t = ContinuousClock.now
    timer.update(reading(1, "SET V2 MODE"), at: t, find: ScreenPrompt.find)
    timer.update(reading(2, nil), at: t + .seconds(2), find: ScreenPrompt.find)
    #expect(timer.due(at: t + .seconds(5)) == nil)
    timer.update(reading(3, "SET V2 MODE"), at: t + .seconds(5), find: ScreenPrompt.find)
    #expect(timer.due(at: t + .seconds(5)) == .v2)
    timer.update(reading(4, nil), at: t + .seconds(6), find: ScreenPrompt.find)
    // The screen in between stays, so it is read only once.
    timer.update(reading(5, "SET V2 MODE"), at: t + .seconds(60), find: ScreenPrompt.find)
    #expect(timer.due(at: t + .seconds(60)) == nil)
    #expect(timer.due(at: t + .seconds(64)) == .v2)
  }

  @Test func answeredMessageIsNotDueAgainWhileItStays() {
    var timer = PromptTimer<ScreenPrompt>()
    let t = ContinuousClock.now
    timer.update(reading(1, "SET V2 MODE"), at: t, find: ScreenPrompt.find)
    timer.markAnswered()
    // Something else on the screen changes.
    timer.update(reading(2, "SET V2 MODE"), at: t + .seconds(6), find: ScreenPrompt.find)
    #expect(timer.due(at: t + .seconds(20)) == nil)
    timer.update(reading(3, nil), at: t + .seconds(20), find: ScreenPrompt.find)
    timer.update(reading(4, "SET V2 MODE"), at: t + .seconds(30), find: ScreenPrompt.find)
    #expect(timer.due(at: t + .seconds(34)) == .v2)
  }

  /// A reset or a loaded state makes the reader forget its screen.
  @Test func forgottenScreenStartsOver() {
    var timer = PromptTimer<ScreenPrompt>()
    let t = ContinuousClock.now
    timer.update(reading(1, "SET V2 MODE"), at: t, find: ScreenPrompt.find)
    timer.update(nil, at: t + .seconds(3), find: ScreenPrompt.find)
    timer.update(reading(2, "SET V2 MODE"), at: t + .seconds(4), find: ScreenPrompt.find)
    #expect(timer.due(at: t + .seconds(5)) == nil)
    #expect(timer.due(at: t + .seconds(8)) == .v2)
  }

  /// Boots in the mode the settings already hold, so that nothing is written.
  /// nil when that mode is not switched automatically.
  @MainActor private func viewModel() -> EmulatorViewModel? {
    let vm = EmulatorViewModel()
    vm._bootModeStorage = EmulatorViewModel.BootMode(rawValue: vm.effectiveBootModePreset.rawValue) ?? .custom
    vm.drive0Name = "Game"
    return [.n88v1s, .n88v1h, .n88v2].contains(vm.bootMode) ? vm : nil
  }

  @MainActor @Test func answerLeavesTheUsersSettingsAlone() {
    guard let vm = viewModel() else { return }
    let clock = Settings.shared.clock8MHz
    vm.answer(.otherClock)
    #expect(vm.clock8MHz == !clock)
    #expect(vm.activeClock8MHz == !clock)
    let machine = vm.emu.sync { $0.pc88.clock8MHz }
    #expect(machine == !clock)
    #expect(Settings.shared.clock8MHz == clock)

    // The user's own reset keeps it, another disk does not.
    vm.performReset(resetTranslation: true)
    #expect(vm.activeClock8MHz == !clock)
    vm.drive0Name = "Another"
    vm.performReset(resetTranslation: true)
    #expect(vm.activeClock8MHz == clock)
  }

  @MainActor @Test func noSetupIsTriedTwice() {
    guard let vm = viewModel() else { return }
    let clock = vm.activeClock8MHz
    vm.answer(.otherClock)
    // The program is still not content. Going back would repeat forever.
    vm.answer(.otherClock)
    #expect(vm.activeClock8MHz == !clock)
    // Another disk, swapped in without a reset, keeps the running mode.
    vm.answer(vm.bootMode == .n88v2 ? .v1 : .v2)
    let mode = vm.bootMode
    vm.drive0Name = "Another"
    vm.answer(.otherClock)
    #expect(vm.bootMode == mode)
    #expect(vm.activeClock8MHz == clock)
  }

  /// A clock given for one reset (AI tools) is what the program runs with.
  @MainActor @Test func answerStartsFromTheRunningClock() {
    guard let vm = viewModel() else { return }
    let clock = Settings.shared.clock8MHz
    vm.performReset(resetTranslation: true, clock8MHz: !clock)
    vm.answer(vm.bootMode == .n88v2 ? .v1 : .v2)
    #expect(vm.activeClock8MHz == !clock)
    vm.performReset(resetTranslation: true, clock8MHz: clock)
    vm.drive0Name = "Another"
    vm.answer(.clock(mhz: clock ? 4 : 8))
    #expect(vm.activeClock8MHz == !clock)
  }

  @MainActor @Test func saveStateDoesNotTurnAnAnswerIntoASetting() throws {
    guard let vm = viewModel() else { return }
    // What the load mirrors anyway has to match the settings, or the test
    // would change them.
    vm.emu.sync { $0.pc88.monitorType = Settings.shared.monitorType }
    vm.emu.sync { $0.pc88.memoryWaitDip = Settings.shared.memoryWaitDip }
    let clock = Settings.shared.clock8MHz, sw2 = Settings.shared.dipSw2Base, cards = Settings.shared.extramCards
    defer { Settings.shared.extramCards = cards }
    let mode = vm.bootMode
    vm.answer(ScreenPrompt(mode: mode == .n88v2 ? .v1 : .v2, clock: .other))
    let prompted = vm.bootMode
    #expect(prompted != mode)
    let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).b88s")
    defer { try? FileManager.default.removeItem(at: file) }
    try vm.writeSaveState(to: file)

    // As at launch, before anything has set the mode.
    let other = EmulatorViewModel()
    try other.applySaveState(Data(contentsOf: file), from: file)
    #expect(other.bootMode == prompted)
    #expect(other.clock8MHz == !clock)
    #expect(other._bootModeStorage == mode)
    #expect(Settings.shared.clock8MHz == clock)
    #expect(Settings.shared.dipSw2Base == sw2)
    let machine = other.emu.sync { $0.pc88.dipSw2 }
    #expect(machine == prompted.dipSw2)
  }

  /// A script starts from the user's setup. Its own clock is the user's here,
  /// so that nothing is written.
  @MainActor @Test(arguments: [false, true]) func scriptEndsThePromptedSetup(namesClock: Bool) {
    guard let vm = viewModel() else { return }
    let mode = vm.bootMode, clock = vm.clock8MHz, sw2 = Settings.shared.dipSw2Base
    vm.answer(ScreenPrompt(mode: mode == .n88v2 ? .v1 : .v2, clock: .other))
    #expect(vm.bootMode != mode)
    vm.dropPromptedSetup()
    vm.adoptScriptSetup(namesClock ? [.clock(mhz: clock ? 8 : 4)] : [])
    #expect(vm.bootMode == mode)
    #expect(vm.clock8MHz == clock)
    #expect(vm.activeClock8MHz == clock)
    #expect(Settings.shared.dipSw2Base == sw2)
    #expect(Settings.shared.clock8MHz == clock)
    vm.performReset(resetTranslation: true)
    #expect(vm.activeClock8MHz == clock)
  }

  /// One image picked from a ZIP is saved by its extracted file, not the ZIP.
  @MainActor @Test func diskKeepsItsIdentityThroughASaveState() {
    let vm = EmulatorViewModel()
    vm.drive0Name = "Game"
    let file = URL(filePath: "/cache/game.d88"), zip = URL(filePath: "/games/game.zip")
    vm.drive0Info = MountedDiskInfo(
      sourceURL: file, archiveEntryName: "game.d88", originArchiveURL: zip, imageNames: ["Game"],
      currentImageIndex: 0, fileName: "game", imageGroups: [])
    #expect(vm.promptDisk == file.path)
    vm.drive0Info = vm.makeDirectDiskInfo(allImages: [D88Disk()], fileName: "game", imageIndex: 0, sourceURL: file)
    #expect(vm.promptDisk == file.path)
  }

  @MainActor @Test func nothingIsAnsweredWithoutADisk() {
    let vm = EmulatorViewModel()
    let clock = vm.activeClock8MHz
    vm.answer(.otherClock)
    #expect(vm.activeClock8MHz == clock)
  }
}
