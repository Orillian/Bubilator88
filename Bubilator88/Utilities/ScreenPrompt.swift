import CoreGraphics
import Foundation

/// What a program asks for in a message: another boot mode, CPU clock, or both.
nonisolated struct ScreenPrompt: Hashable, Sendable {
  enum Mode: Hashable, Sendable {
    case v1, v1h, v2
    case v1hOrV2
    /// `Hi-speed` is what V1H and V2 have in common. A program that is
    /// already running in one of them means the clock.
    case highSpeed
  }

  enum Clock: Hashable, Sendable {
    case mhz4, mhz8
    /// The program finds the speed wrong without naming the right one.
    case other
  }

  var mode: Mode?
  var clock: Clock?

  static let v1 = Self(mode: .v1)
  static let v1h = Self(mode: .v1h)
  static let v2 = Self(mode: .v2)
  static let v1hOrV2 = Self(mode: .v1hOrV2)
  static let highSpeed = Self(mode: .highSpeed)
  static let otherClock = Self(clock: .other)
  static func clock(mhz: Int) -> Self { Self(clock: mhz == 8 ? .mhz8 : .mhz4) }

  /// The request on the screen, or nil when there is none or its parts
  /// contradict each other.
  ///
  /// Text VRAM is exact and goes first: Vision reads the 8×8 font's `8M` as
  /// `gi`. Whether the row is displayed does not matter: some programs write
  /// the message with the text display off or with a hiding attribute.
  static func find(in reading: ScreenReading) -> ScreenPrompt? {
    let exact = reading.text.split(separator: "\n").compactMap { parse(String($0)) }
    let found = exact.isEmpty ? reading.lines.compactMap { parse($0.text) } : exact
    return found.isEmpty ? titleSized(reading.lines) : merge(found)
  }

  /// A message in large letters is broken into lines. They are joined only
  /// when nothing else is on the screen: the label `V1 MODE` over a prompt to
  /// `SELECT DRIVE` is no request.
  private static func titleSized(_ lines: [ScreenTextLine]) -> ScreenPrompt? {
    guard (2...4).contains(lines.count) else { return nil }
    let words = #/(?:PLEASE|SET|ONLY|SELECT|BOOT|AND|BY|IN|TO|N88|V-?[12](?:-?[HS])?|2|-?MO[DC]E|モ[ー一\-]?ド|エラ[ー一\-]|ニ|シテ|リセット|クダサイ|センヨウ|専用|RE|[!.:&])+/#
    // The pieces are above each other or side by side.
    return [lines.sorted { $0.rect.minY < $1.rect.minY }, lines.sorted { $0.rect.minX < $1.rect.minX }].lazy
      .map { $0.map(\.text).joined() }
      .compactMap { normalize($0).wholeMatch(of: words) == nil ? nil : parse($0) }.first
  }

  private static func merge(_ prompts: [ScreenPrompt]) -> ScreenPrompt? {
    var modes = Set(prompts.compactMap(\.mode))
    let clocks = Set(prompts.compactMap(\.clock))
    // One line per monitor type: digital RGB needs V1H, analog V2.
    if modes == [.v1h, .v2] { modes = [.v1hOrV2] }
    guard modes.count <= 1, clocks.count <= 1 else { return nil }
    return ScreenPrompt(mode: modes.first, clock: clocks.first)
  }

  private static func normalize(_ line: String) -> String {
    // Spaces go first, as scalars: in spread-out text a kana and its ﾞ have
    // one between them, which makes `" ﾞ"` a single character.
    let packed = String(String.UnicodeScalarView(line.unicodeScalars.filter { !$0.properties.isWhitespace }))
      .precomposedStringWithCompatibilityMapping
    return (packed.applyingTransform(.hiraganaToKatakana, reverse: false) ?? packed).uppercased()
  }

  /// Reads one line. Both the subject (a mode or a clock) and an instruction
  /// have to be there, so a menu entry or a sentence about modes is no match.
  static func parse(_ line: String) -> ScreenPrompt? {
    let text = normalize(line)
    // The longest message found has 51 characters; prose runs longer.
    guard text.count <= 55 else { return nil }
    // `[F5] ...`, `1: ...`: something to choose. `ﾅｲﾃﾞ`: something not to do.
    if text.contains(#/^[\[(<]?(?:F-?)?[0-9][\])>:.]|ナイデ|DON.?T|DONOT/#) { return nil }
    if text.contains(#/スピ[ード一\-]{1,2}.?.?異[状常]/#) { return .otherClock }
    if text.contains(#/8MHZ.*速スギ/#) { return .clock(mhz: 4) }
    // Shown only in a mode that is too slow, without naming the right one.
    if text.contains(#/^MODECHECK!|モ[ー一\-]?ド(?:エラ[ー一\-]|ヲナオシ)/#) { return .v1hOrV2 }
    let namesMode = text.contains(#/MO[DC]E|モ[ー一\-]?[ドト]/#)
    if namesMode {
      if text.contains(#/V-?1-?HOR(?:N88)?V-?2/#) { return .v1hOrV2 }
      if let refused = text.firstMatch(of: #/V-?([12])(?:-?[HS])?-?(?:MO[DC]E|モ[ー一\-]?[ドト])(?:デ?ハ|ジャ)(?:ダメ|(?:動|ドウサ|ウゴ|起動|キドウ).{0,6}(?:マセン|ナイ))/#) {
        return refused.1 == "1" ? .v2 : .v1
      }
    }
    // Vision can lose the S of `Set 8MHz`.
    guard text.contains(#/SET(?!TING|UP)|ET(?=V-?[12]|[48]M)|ONLY|REQU(?:IR|EST)|STARTIN|CHANGE|(?:^SELECT|USE)(?=(?:N88-?)?V)|BOOT|リセット|タチア|シテ|ニン?テ|セヨ|センヨウ|専用|クダサイ|下サイ|ヤッテネ/#) else {
      return nil
    }

    let clocks = Set(text.matches(of: #/(?:^|[^0-9.])([48])M(?:HZ|(?=MO[DC]E|モ|ニ|デ|$))/#).map { $0.1 })
    guard clocks.count <= 1 else { return nil }
    var prompt = ScreenPrompt(clock: clocks.first.map { $0 == "8" ? .mhz8 : .mhz4 })
    if namesMode {
      // Vision takes the 8×8 font's V for a 7, and a kanji-sized 2 for an E.
      let modes = Set(text.matches(of: #/V-?([12])(?!\.?[0-9])|(?:^|[^0-9])7([12])(?=モ)|(?:^|[^A-Z])V(E)(?=モ)|^(2)(?=-?MO[DC]EONLY)/#)
        .compactMap { $0.1 ?? $0.2 ?? $0.3 ?? $0.4 }.map { $0 == "1" })
      guard modes.count <= 1 else { return nil }
      if let isV1 = modes.first {
        prompt.mode = !isV1 ? .v2 : text.contains(#/V-?1-?H/#) ? .v1h : .v1
      }
    }
    // Without the word "mode" it has to be `High speed ﾆ ｼﾃ`: games offer a
    // `HIGH SPEED START`.
    if prompt.mode == nil, let speed = text.firstMatch(of: #/(?:HI|HIGH|H)-?SPEED(ニ)?/#), namesMode || speed.1 != nil {
      prompt.mode = .highSpeed
    }
    return prompt == ScreenPrompt() ? nil : prompt
  }
}

/// A boot mode and clock to reset the machine with.
struct MachineSetup: Hashable, Codable {
  var mode: EmulatorViewModel.BootMode
  var clock8MHz: Bool

  /// This setup with what `prompt` asks for. The same one when it already fits.
  func answering(_ prompt: ScreenPrompt) -> Self {
    var new = self
    switch prompt.mode {
    // V1H runs what asks for V1, and faster than V1S.
    case .v1: if mode == .n88v2 { new.mode = .n88v1h }
    case .v1h: new.mode = .n88v1h
    case .v2: new.mode = .n88v2
    case .v1hOrV2: if mode == .n88v1s { new.mode = .n88v2 }
    case .highSpeed: if mode == .n88v1s { new.mode = .n88v2 } else { new.clock8MHz = true }
    case nil: break
    }
    switch prompt.clock {
    case .mhz4: new.clock8MHz = false
    case .mhz8: new.clock8MHz = true
    case .other: new.clock8MHz.toggle()
    case nil: break
    }
    return new
  }
}

/// The setup a program got by asking for it on screen. It stands in for the
/// user's boot mode and clock without changing the settings.
struct PromptedSetup: Codable {
  /// The file in drive 1 (`EmulatorViewModel.promptDisk`).
  let disk: String
  var machine: MachineSetup
  /// What the program has already run with. Going back to one of them would
  /// repeat the reset forever.
  let tried: Set<MachineSetup>
}

/// Lets a message through once it has been on screen for a while. A short gap
/// is forgiven: the message may blink, or OCR may miss it once.
nonisolated struct PromptTimer<Prompt: Equatable> {
  static var hold: Duration { .seconds(4) }
  /// One reading (2 seconds) and its delay. It is measured in time because a
  /// screen that stays the same is not read again.
  static var gap: Duration { .seconds(3) }

  private var sequence: UInt64?
  private var shown: (prompt: Prompt, since: ContinuousClock.Instant, isAnswered: Bool)?
  private var missingSince: ContinuousClock.Instant?

  /// Takes the reader's latest reading, new or not, and what `find` sees in
  /// it. nil means that the screen was forgotten, as at a reset, and starts
  /// over.
  mutating func update(_ reading: ScreenReading?, at now: ContinuousClock.Instant,
                       find: (ScreenReading) -> Prompt?) {
    guard reading?.sequence != sequence else { return }
    sequence = reading?.sequence
    if let missingSince, now > missingSince + Self.gap { shown = nil }
    if let prompt = reading.flatMap(find) {
      if prompt != shown?.prompt { shown = (prompt, now, false) }
      missingSince = nil
    } else {
      if reading == nil { shown = nil }
      missingSince = missingSince ?? now
    }
  }

  func due(at now: ContinuousClock.Instant) -> Prompt? {
    guard missingSince == nil, let shown, !shown.isAnswered, now >= shown.since + Self.hold else { return nil }
    return shown.prompt
  }

  /// The message has been dealt with. It is not due again while it stays, so
  /// what the user does about it afterwards is left alone.
  mutating func markAnswered() { shown?.isAnswered = true }
}
