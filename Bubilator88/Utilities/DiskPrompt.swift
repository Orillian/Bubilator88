import Foundation

/// The disks a program asks for in a message, by drive (0 or 1), as positions
/// in the image list of a mounted file.
///
/// Only a whole request counts: a drive, a disk and the verb side by side, as in
/// `ドライブ2にディスクBを入れて`. Any other wording is left to the user.
nonisolated enum DiskPrompt {

  /// Reads the whole screen, because the drive and the disk are often on
  /// different lines.
  static func find(in reading: ScreenReading, images names: [String]) -> [Int: Int]? {
    let picture = markDrives(in: reading.lines.map(\.text).joined(separator: "\n"))
    let text = markDrives(in: reading.text)
    guard names.count > 1, !mayErase(picture), !mayErase(text) else { return nil }
    let images = names.map(Image.init)
    // Text VRAM is exact, but it can hold an old message with its display off.
    let seen = parse(picture, images)
    let exact = parse(text, images)?.filter { picture.contains($0.key == 0 ? "①" : "②") }
    if let seen, let exact, !seen.allSatisfy({ exact[$0.key] == $0.value }) { return nil }
    // The user's own disks are left to the user, whatever comes next.
    let wanted = (exact ?? seen)?.filter { !images[$0.value].isUsers }
    return wanted?.isEmpty == false ? wanted : nil
  }

  /// What the program does next could erase the disk. A menu that offers to make
  /// a user disk is harmless: that disk is never put in.
  private static func mayErase(_ message: String) -> Bool {
    message.replacing(#/USER\s+DISK\s*ノ\s*作成/#, with: "")
      .contains(#/新シイ|アタラシ|ブランク|BLANK|フ[ォオ]ーマット|FORMAT|初期化|イニシ[ャヤア]|INITIALI|作[成リル]|CREATE|コピー|複写|\bCOPY\b|消|ERASE|シテモイイ/#)
  }

  /// One image, by what its name can be called in a message.
  private struct Image {
    let words: Set<String>
    let label: String?
    /// It holds the user's own data.
    let isUsers: Bool

    init(name: String) {
      let name = DiskPrompt.normalize(name)
      isUsers = name.contains(#/USER|SAVE|PLAYER/#)
      words = Set(name.matches(of: #/[^\P{L}ー]{3,}[ー\p{L}]*/#).map { String($0.0) }
        // Not `THE` or `YOUR`.
        .filter { word in word.count > 4 || DiskPrompt.words.contains { $0.1 == word } })
      // `DISK_A S`, `A_Disk`, or the end of `Xak2_3`. A number elsewhere is the title's.
      let match = name.firstMatch(of: #/DISK[\W_]*([0-9]+[A-Z]?|[A-Z])(?![A-Z0-9])/#)?.1
        ?? name.firstMatch(of: #/^([0-9]+|[A-Z])[\W_]*DISK/#)?.1
        ?? name.firstMatch(of: #/(?:[0-9]+[A-Z]?|\b[A-Z]|_[A-Z]|[一二三四])(?=\W*$)/#)?.0
      label = match.map(DiskPrompt.label)
    }
  }

  /// Programs write kana where the image names have English, or the reverse.
  /// A spelling that contains another one goes first. ドライプ is Vision's.
  private static let words = [
    ("ディスケット", "DISK"), ("ディスク", "DISK"), ("DISKETTE", "DISK"), ("DISKET", "DISK"), ("DISC", "DISK"),
    ("ドライブ", "DRIVE"), ("ドライプ", "DRIVE"), ("ドライフ", "DRIVE"), ("トライブ", "DRIVE"),
    ("ユーザー", "USER"), ("ユーザ-", "USER"), ("ユーザ", "USER"), ("データー", "DATA"), ("データ", "DATA"),
    ("プログラム", "PROGRAM"), ("シナリオ", "SCENARIO"), ("システム", "SYSTEM"), ("ゲーム", "GAME"),
    ("マスター", "MASTER"), ("メイン", "MAIN"), ("ビジュアル", "VISUAL"), ("オープニング", "OPENING"),
    ("プレイヤー", "PLAYER"), ("セーブ", "SAVE"),
  ]

  /// What sets a disk apart from the numbered ones.
  private static let kinds = Set(words.map(\.1)).subtracting(["DISK", "DRIVE", "GAME"])

  private static func normalize(_ text: String) -> String {
    // The article in `insert a disk` is no label.
    let compatible = text.replacing(#/\ba (?=[Dd]isk)/#, with: "").precomposedStringWithCompatibilityMapping
    let folded = (compatible.applyingTransform(.hiraganaToKatakana, reverse: false) ?? compatible).uppercased()
    // Spaces, so that the B of `Bディスク` stays a word of its own.
    return words.reduce(folded) { $0.replacing($1.0, with: " \($1.1) ") }
  }

  /// `B`, `II` and `二` are number 2: a program can call `Disk C` number 3.
  private static func label(_ text: Substring) -> String {
    let text = text.filter { $0 != "_" }
    if let number = ["一": 1, "二": 2, "三": 3, "四": 4, "II": 2, "III": 3][text] ?? Int(text) { return String(number) }
    return text.count == 1 ? String(text.utf8.first! - 64) : text
  }

  /// The drives become ① and ②. Vision reads some fonts' 2 as さ, and 1 as l.
  /// The A of `INSERT A DISK` is more likely the article than a name.
  private static func markDrives(in text: String) -> String {
    normalize(text)
      .replacing(#/\b(INSERT|SET|PUT|ENTER)\s+A(?=\s+DISK)/#) { $0.1 }
      .replacing(#/DRIVE[\s\-ー:<\[(]*(?:NO\.?\s*)?([12ABL]|サ(?=\W*ニ))(?![A-Z0-9])|(?:第|!\s*)([12])\s+DRIVE/#) {
        ["1", "A", "L"].contains($0.1 ?? $0.2) ? "①" : "②"
      }
  }

  private static func parse(_ text: String, _ images: [Image]) -> [Int: Int]? {
    // The disks become one character each, by position, and the rest is packed.
    let message = markDisks(in: text, images).replacing(#/[^\p{L}\p{N}\p{Co}、。]/#, with: "")
    let japanese = #/((?:[①②](?:ノDISKヲ|ニ入ッテイルDISKヲ|ニハ|[ニヘ])?、?\p{Co}[ヲラヨトニ]?、?|\p{Co}ヲ?、?[①②][ニヘ]、?)+)(?:(?:入レ|イレ)(?:、|タチアゲ|(?:[換替カ]エ)?テ)|セットシ(?:、|テ)|(?:交換シ|取リ[換替]エ|[換替]エ|戻シ)テ)(?![ハモイアマシ])/#
    let english = #/(NOT|DONT|NEVER|YOU|RE)?(?:INSERT|SET|PUT|ENTER)(\p{Co}(?:IN|ON|INTO|TO)?(?:THE)?[①②])/#
    let requests = message.matches(of: japanese).map(\.1) + message.matches(of: english).filter { $0.1 == nil }.map(\.2)
    var wanted: [Int: Int] = [:]
    for request in requests {
      let request = request.unicodeScalars
      for (drive, disk) in zip(request.filter { "①②".unicodeScalars.contains($0) }, request.filter { $0.value >= firstDisk }) {
        let drive = drive == "①" ? 0 : 1, image = Int(disk.value - firstDisk)
        guard images.indices.contains(image), wanted[drive] ?? image == image else { return nil }
        wanted[drive] = image
      }
    }
    // One disk cannot be in both drives.
    return wanted.isEmpty || Set(wanted.values).count < wanted.count ? nil : wanted
  }

  /// A private-use character, for the first image.
  private static let firstDisk: UInt32 = 0xE000

  /// Replaces every named disk. One that is not in the list, or fits several
  /// images, becomes the character after the last. A bare `DISK` stays.
  private static func markDisks(in message: String, _ images: [Image]) -> String {
    let gap = #"[\s\p{P}\p{S}ー]*"#
    // Before the disk, it is on the same line, and `1. ディスク` is an item.
    let before = #"(?![0-9]+\s*[.):])"#, near = #"(?:(?!\n)[\s\p{P}\p{S}ー])*"#
    let label = #"([0-9]+[A-Z]?|[A-Z]|II|III|[一二三四])(?![A-Z0-9/枚])"#
    let words = Set(images.flatMap(\.words)).union(self.words.map(\.1)).subtracting(["DISK", "DRIVE"])
      .sorted { $0.count > $1.count }.map(NSRegularExpression.escapedPattern).joined(separator: "|")
    let pattern = "(?:(\(words))(?:-[A-Z]+[0-9]+)?\(gap)|\\b(?:NO\\.\\s*)?\(before)\(label)\(near))?(?:ノ\(gap))?DISK(?:\(gap)(?:NO\(gap))?\(label))?|(\(words))\(gap)\(label)"
    guard let regex = try? Regex(pattern, as: (Substring, Substring?, Substring?, Substring?, Substring?, Substring?).self) else { return "" }
    return message.replacing(regex) { match in
      let (all, word, before, after, word2, label2) = match.output
      let name = (word ?? word2).map(String.init), id = (after ?? before ?? label2).map(self.label)
      guard name != nil || id != nil else { return String(all) }
      let image = index(word: name, label: id, images) ?? images.count
      return String(Unicode.Scalar(firstDisk + UInt32(image))!)
    }
  }

  private static func index(word: String?, label: String?, _ images: [Image]) -> Int? {
    var found = Array(images.indices)
    if let word {
      let named = found.filter { images[$0].words.contains(word) }
      // Every disk of a game is a game disk; its image may say just `DISK 2`.
      if !named.isEmpty { found = named } else if word != "GAME" { return nil }
    }
    if let label { found = found.filter { images[$0].label == label } }
    guard found.count == 1 else { return nil }
    // `Data 2` is not what a program calls disk 2.
    return word == nil && !images[found[0]].words.isDisjoint(with: kinds) ? nil : found[0]
  }
}
