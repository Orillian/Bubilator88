import Bubilator88Core
import CoreGraphics
import Testing
@testable import Bubilator88

/// The messages are what programs show, as text VRAM or Vision gives them.
struct DiskPromptTests {

  private func reading(text: String = "", ocr: [String] = []) -> ScreenReading {
    ScreenReading(sequence: 1, pixels: [], text: text,
                  lines: ocr.map { ScreenTextLine(text: $0, rect: .zero) })
  }

  private func find(_ lines: [String], _ images: [String]) -> [Int: Int]? {
    DiskPrompt.find(in: reading(ocr: lines), images: images)
  }

  private static let letters = ["DISK_A", "DISK_B", "DISK_C", "DISK_D"]
  private static let numbers = ["Disk 1", "Disk 2", "Disk 3", "User Disk"]

  @Test(arguments: [
    (["ドライブ2に、Bディスクを入れて下さい"], [1: 1]),
    (["ドライプ2に、ディスクBを入れてください。"], [1: 1]),
    (["DISK-B を DRIVE-2 に入れてください。"], [1: 1]),
    (["Please Insert \"DISK B\" on Drive 2."], [1: 1]),
    (["< DRIVE 2 ニ 'B' ノ DISK ヲ イレテ クダサイ >"], [1: 1]),
    (["Drive 2 is disk error", "Set B disk on drive 2"], [1: 1]),
    (["INSERT", "DISK [ B ]", "INTO", "DRIVE [ 2 ]"], [1: 1]),
    (["ドライブ-2ニディスクーBヲイレテクダ・サイ"], [1: 1]),
    (["ドライブ<2>に", "ディスク<B>", "を入れて口(ゼロ)キーを押して下"], [1: 1]),
    (["Set Disk No.4 !! 2 DRIVE"], [1: 3]),
    (["Please insert Disk C", "on Drive No.2"], [1: 2]),
    (["DRIVE2 に", "C DISKを入れて、", "リターンキーを押して下さい。"], [1: 2]),
    (["Drive 1の Diskを", "No.3のDiskに換えて下さい。"], [0: 2]),
    (["DrivelにDisk 1を入れて下さい。"], [0: 0]),
    (["※ディスクC”をドライブ1に“ディスクD”をドライブ2に入れて下さい。"], [0: 2, 1: 3]),
  ])
  func readsLetters(lines: [String], wanted: [Int: Int]) {
    #expect(find(lines, Self.letters) == wanted)
  }

  @Test(arguments: [
    (["「ドライブ2のディスクをゲームディスク3と取り替えてください」"], [1: 2]),
    (["ドライブさに【ディスク2】をセット", "し、リターンキーを押してください"], [1: 1]),
    (["ドライブBに、ディスクIIをセットして下"], [1: 1]),
    (["ドライブ2にゲームディスク(二)をセットして下"], [1: 1]),
    (["ドライブ2に入っているディスクを", "ディスク 2と入れかえてRETURN キーを"], [1: 1]),
    (["ディスクが違います。ディスク2をドライブ2にセットして下さい。"], [1: 1]),
    (["ドライブ1に、ユーザディスクを、", "ドライブ2に、ディスク2を入れて、"], [1: 1]),
    (["ユーザーディスクの作成", "DRIVE2 にB DISKを入れて、", "リターンキーを押して下さい』"], [1: 1]),
    (["ドライブ1 ニ DISK 1, ドライブ2 ニ DISK 2 ヲ セットシテ クダサイ"], [0: 0, 1: 1]),
    (["ディスク2をドライブ1に", "ディスク3をドライブ2に入れて、リセットしてください。"], [0: 1, 1: 2]),
  ])
  func readsNumbers(lines: [String], wanted: [Int: Int]) {
    #expect(find(lines, Self.numbers) == wanted)
  }

  @Test func readsNamesOfTheirOwn() {
    let scenario = ["main", "scenario1", "scenario2", "user"]
    #expect(find(["ドライブ1に(MAIN・DISK)", "ドライブ2に(シナリオ2)を入れてスペースキーを押して下さい"], scenario) == [0: 0, 1: 2])
    #expect(find(["MYSTERY HOUSE ノ DISK ヲ DRIVE1 ニ イレテ"], ["System_Disk", "Mystery_House"]) == [0: 1])
    #expect(find(["ドライブ1 ニ LAGRANGE-L2 ノ DISK ヲ セットシテクダサイ"], ["SR Disk Basic", "LAGRANGE"]) == [0: 1])
    #expect(find(["OPENING2をドライブ2に入れて下さい"], ["DK_OPENING1", "DK_OPENING2", "DK_DATA1", "DK_DATA2"]) == [1: 1])
    #expect(find(["ドライブ2:データーディスク1をいれてください。"], ["BOOT DISK", "DATA DISK 1", "DATA DISK 2"]) == [1: 1])
    #expect(find(["ドライブ2にディスク2を入れて下さい"], ["Xak2_1", "Xak2_2", "Xak2_3"]) == [1: 1])
    #expect(find(["ドライブ1 ニ DISK-1 ヲ セットシテ クダサイ"], ["88Disk", "DISK-1", "DISK-2A", "DISK-2B"]) == [0: 1])
  }

  @Test(arguments: [
    // No drive, no disk, or a disk the file does not have.
    ["SET B-DISK"], ["Set disk to drive 2"], ["Please insert a disk in drive 2"], ["ドライブ2にEディスクを入れてください"],
    ["PLEASE SET DATA DISK IN DRIVE 2"], ["ドライブ1にゲーム・ディスクを入れて"], ["INSERT A DISK IN DRIVE 1"],
    // Not a request.
    ["Drive 2  Disk B"], ["DISK I/O ERROR", "DRIVE 2"], ["ドライブ2に入っているディスクはディスクCです。"],
    ["Drive 2 : Disk B", "PRESS ENTER KEY"], ["ドライブ1:ディスクA", "ドライブ2:ディスクB", "リターンキーでリセット"],
    ["DISK B IS NOT SET IN DRIVE 2"], ["RESET DISK B IN DRIVE 2"], ["WHEN YOU INSERT DISK B IN DRIVE 2, THE GAME STARTS"],
    ["ドライブ2にディスクBを入れると、つづきから遊べます"], ["ドライブ2に入れたディスクBが違います"],
    ["ドライブ2にディスクBをセットしました"], ["ドライブ2にディスクBを入れてあります"], ["ドライブ2にディスクBを入れますか?"],
    // Not to be put in, or to be taken out.
    ["DO NOT INSERT DISK B IN DRIVE 2"], ["DISK B CANNOT BE SET IN DRIVE 2"],
    ["ドライブ1にディスクBを入れてはいけません"], ["ドライブ2からディスクBを抜かないでください。"],
    ["ドライブ2にディスクBを入れる必要はありません"], ["ドライブ2にディスクBを入れなくても遊べます"],
    ["ドライブ2からディスクBを抜いて別のディスクに入れ替えてください"],
    ["REMOVE DISK B FROM DRIVE 2", "AND PRESS ENTER"], ["REMOVE DISK B FROM DRIVE 2", "INSERT ANOTHER DISK"],
    // It may be erased.
    ["ディスクBの内容は消去されます", "ドライブ2にディスクBを入れてください"], ["フオーマットします", "ドライブ2にディスクBを入れてください"],
    ["ALL DATA WILL BE ERASED", "INSERT DISK B IN DRIVE 2"], ["コピー先のディスクBをドライブ2に入れてください"],
    // Contradictions, and one disk for both drives.
    ["ドライブ2にディスクBを入れて下さい。", "ドライブ2にディスクCを入れて下さい。"],
    ["ドライブ1にディスクB、ドライブ2にディスクBを入れて下さい。"],
  ])
  func ignores(lines: [String]) {
    #expect(find(lines, Self.letters) == nil)
  }

  /// An item number, the line above, or a menu is no disk's number.
  @Test(arguments: [
    ["1. ディスクをドライブ2に入れてください"], ["YS 2", "ディスクをドライブ1に入れてください"],
    ["DISK", "1 PLAYER START", "INSERT DISK IN DRIVE 2"],
  ])
  func ignoresNumbersNearby(lines: [String]) {
    #expect(find(lines, Self.numbers) == nil)
  }

  /// What the program does next would erase it.
  @Test func neverOffersADiskForFormatting() {
    let images = ["A_System", "B_ｴｷｻｲﾄ", "D_USER"]
    #expect(find(["ドライブ2に、あたらしいユーザーディスクを入れて下さい"], images) == nil)
    #expect(find(["ユーザーディスクの作成", "ドライブ2にユーザーディスクを入れて下さい"], images) == nil)
    #expect(find(["ユーザーディスクを初期化します", "ドライブ2にユーザーディスクを入れて下さい"], images) == nil)
    #expect(find(["INITIALIZE USER DISK", "INSERT USER DISK IN DRIVE 2"], images) == nil)
    let text = "ドライブ:2\nユーザーディスクニシテモイイ\nディスクヲイレテクダサイ\n"
    // Vision misses the words that tell.
    let screen = reading(text: text, ocr: ["ドライブ:2", "ユーザーディスクニンテモイイ", "ディスクライレテクダサイ"])
    #expect(DiskPrompt.find(in: screen, images: images) == nil)
  }

  @Test func ambiguousNamesAreIgnored() {
    #expect(find(["ドライブ1にAディスクを入れて"], ["A DISK(MASTER)", "A DISK(DUPLICATE)"]) == nil)
    #expect(find(["ドライブ1にAディスクを入れて"], ["DISK A"]) == nil)
    // A title's number, a common word, and another kind of disk.
    #expect(find(["ドライブ2にディスク2を入れて下さい"], ["ZAVAS2", "ZAVAS2 B"]) == nil)
    #expect(find(["ドライブ1にディスク2を入れて下さい"], ["Ys2 Program", "Data 1", "Data B"]) == nil)
    #expect(find(["ドライブ1にディスク1を入れて下さい"], ["SYSTEM A", "DISK 2", "DISK 3"]) == nil)
    #expect(find(["INSERT THE DISK IN DRIVE 1"], ["THE CASTLE", "SCENARIO"]) == nil)
  }

  /// Whatever the message says, the program may be about to write over it.
  @Test(arguments: [
    ["【ユーザーディスク】をドライブ1にセットして", "リターンキーを押してください"],
    ["CREATE USER DISK", "INSERT USER DISK IN DRIVE 2"], ["ドライブ2にセーブディスクを入れて下さい"],
  ])
  func leavesTheUsersDisksToTheUser(lines: [String]) {
    #expect(find(lines, ["Game", "Save", "My_USER"]) == nil)
  }

  /// `2D` is a kind of disk. It is not the one image without a number.
  @Test(arguments: ["ドライブ2に2Dディスクを入れてください", "Insert disk 2B in drive 2"])
  func aLabelWithoutANumberMatchesOnlyItself(message: String) {
    #expect(find([message], Self.numbers) == nil)
  }

  @Test func numbersHaveMoreThanOneDigit() {
    let images = (1...12).map { "Disk \($0)" }
    #expect(find(["ドライブ1にディスク1を入れてください"], images) == [0: 0])
    #expect(find(["ドライブ2にディスク12を入れてください"], images) == [1: 11])
    #expect(find(["ドライブ1にディスク1を入れてください"], ["Disk 10", "Disk 11"]) == nil)
  }

  @Test func enterCanMeanInsert() {
    #expect(find(["Enter Disk 2 on Drive 2 and push reset."], Self.numbers) == [1: 1])
  }

  /// Text VRAM can hold an older message with its display off. The picture has
  /// to show that drive too.
  @Test func textNeedsThePicture() {
    let text = "ドライブ2にディスクBを入れて下さい\n"
    func find(_ line: String) -> [Int: Int]? {
      DiskPrompt.find(in: reading(text: text, ocr: [line]), images: Self.letters)
    }
    #expect(find("ドライブ2にディスクCを入れて下さい") == nil)
    #expect(find("ドライブ2にディスクBを入れて下さい") == [1: 1])
    #expect(find("ドライブ2に、ナイスクBを入れて") == [1: 1])
    #expect(find("GAME START") == nil)
  }

  /// The app's own numbers for unnamed images start at 0.
  @MainActor @Test func unnamedImagesCountFromOne() {
    func names(_ names: [String]) -> [String] {
      let disks = names.map { name in
        var disk = D88Disk()
        disk.name = name
        return disk
      }
      return EmulatorViewModel().makeDirectDiskInfo(allImages: disks, fileName: "Game", imageIndex: 0, sourceURL: nil).promptNames
    }
    #expect(names(["", "", "User"]) == ["Disk 1", "Disk 2", "User"])
    #expect(names(["Disk #1", "Disk #2"]) == ["Disk #1", "Disk #2"])
    // Mount 0&1 from an archive: the names have no number.
    let archive = MountedDiskInfo(
      sourceURL: nil, archiveEntryName: nil, originArchiveURL: nil,
      imageNames: ["Boot", "Game", "Game", "Named"], currentImageIndex: 0, fileName: "Archive",
      imageGroups: [DiskImageGroup(d88FileName: "Boot", startIndex: 0, count: 1),
                    DiskImageGroup(d88FileName: "Game", startIndex: 1, count: 3)])
    #expect(archive.promptNames == ["Boot", "Disk 1", "Disk 2", "Named"])
  }
}
