import Testing
import CoreGraphics
import Foundation
import Bubilator88Core
@testable import Bubilator88

@MainActor
struct ClickZonePlayerTests {

  private func run(_ player: ClickZonePlayer, frames: Int) -> [(Int, ClickZonePlayer.KeyEvent)] {
    var out: [(Int, ClickZonePlayer.KeyEvent)] = []
    for f in 0..<frames {
      player.tick { out.append((f, $0)) }
    }
    return out
  }

  @Test("単キー: 押下→hold フレーム後に解放")
  func singleKey() {
    let player = ClickZonePlayer()
    #expect(player.start([ClickZoneStep(keys: ["return"], holdFrames: 3, gapFrames: 2)]))
    let events = run(player, frames: 10)
    #expect(events.map(\.0) == [0, 3])
    #expect(events.map(\.1) == [.init(key: PC88Key.kpReturn, down: true),
                                .init(key: PC88Key.kpReturn, down: false)])
    #expect(player.isIdle)
  }

  @Test("修飾キーは先に押し、後で離す")
  func modifierOrdering() {
    let player = ClickZonePlayer()
    #expect(player.start([ClickZoneStep(keys: ["1", "shift"], holdFrames: 2, gapFrames: 1)]))
    let events = run(player, frames: 10)
    #expect(events.map(\.0) == [0, 1, 3, 4])
    #expect(events.map(\.1) == [.init(key: PC88Key.shift, down: true),
                                .init(key: PC88Key.key1, down: true),
                                .init(key: PC88Key.key1, down: false),
                                .init(key: PC88Key.shift, down: false)])
  }

  @Test("複数ステップは gap を空けて続く")
  func multipleSteps() {
    let player = ClickZonePlayer()
    player.start([ClickZoneStep(keys: ["a"], holdFrames: 2, gapFrames: 3),
                  ClickZoneStep(keys: ["b"], holdFrames: 2, gapFrames: 3)])
    let events = run(player, frames: 20)
    // a: down 0, up 2; gap 3 → b: down 5, up 7
    #expect(events.map(\.0) == [0, 2, 5, 7])
    #expect(events[2].1 == .init(key: PC88Key.b, down: true))
  }

  @Test("再生中の start は拒否される")
  func busyRejects() {
    let player = ClickZonePlayer()
    #expect(player.start([ClickZoneStep(keys: ["a"])]))
    #expect(!player.start([ClickZoneStep(keys: ["b"])]))
    _ = run(player, frames: 100)
    #expect(player.start([ClickZoneStep(keys: ["b"])]))
  }

  @Test("cancel は押したままのキーを全部離す")
  func cancelReleasesHeld() {
    let player = ClickZonePlayer()
    player.start([ClickZoneStep(keys: ["shift", "a"], holdFrames: 5, gapFrames: 1)])
    _ = run(player, frames: 2)  // shift + a are down
    var released: [ClickZonePlayer.KeyEvent] = []
    player.cancel { released.append($0) }
    #expect(Set(released.map(\.key)) == [PC88Key.shift, PC88Key.a])
    #expect(released.allSatisfy { !$0.down })
    #expect(player.isIdle)
    #expect(run(player, frames: 10).isEmpty)
  }

  @Test("不明なキー名は無視される")
  func unknownKeysSkipped() {
    let player = ClickZonePlayer()
    #expect(!player.start([ClickZoneStep(keys: ["nosuchkey"])]))
    #expect(player.isIdle)
  }
}

@MainActor
struct ClickZoneKeyRecorderTests {

  @Test("同時押しを 1 ステップにまとめ、全キーを離した時点で確定")
  func chord() {
    var rec = ClickZoneKeyRecorder()
    #expect(rec.keyDown(PC88Key.shift) == nil)
    #expect(rec.keyDown(PC88Key.key1) == nil)
    #expect(rec.keyUp(PC88Key.key1) == nil)
    let step = rec.keyUp(PC88Key.shift)
    #expect(step?.keys == ["shift", "1"])
  }

  @Test("キーリピートや重複押下は無視")
  func repeats() {
    var rec = ClickZoneKeyRecorder()
    _ = rec.keyDown(PC88Key.a)
    _ = rec.keyDown(PC88Key.a)
    #expect(rec.keyUp(PC88Key.a)?.keys == ["a"])
    #expect(rec.keyUp(PC88Key.a) == nil)
  }
}

@MainActor
struct ClickZoneStoreTests {

  private let gameA = GameFile(name: "a.d88")
  private let gameB = GameFile(name: "b.d88")
  private let preset = ClickZoneLayout(
    id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "Zone Test Preset",
    zones: [ClickZone(rect: ClickZoneRect(x: 0, y: 0, width: 640, height: 400),
                      steps: [ClickZoneStep(keys: ["return"])])])

  private func tempURL() -> URL {
    FileManager.default.temporaryDirectory
      .appendingPathComponent("ClickZoneStoreTests-\(UUID().uuidString)")
      .appendingPathComponent("ClickZones.json")
  }

  private func makeStore(_ url: URL? = nil) -> ClickZoneStore {
    ClickZoneStore(fileURL: url ?? tempURL(), presets: [preset])
  }

  @Test("レイアウトと割り当てが保存・読み込みで往復する")
  func roundTrip() {
    let url = tempURL()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let store = makeStore(url)
    var layout = store.create(name: "Mine")
    layout.zones.append(ClickZone(label: "攻撃", rect: ClickZoneRect(x: 10, y: 20, width: 30, height: 40),
                                  steps: [ClickZoneStep(keys: ["shift", "1"], holdFrames: 4, gapFrames: 5)]))
    store.update(layout)
    store.assign(gameA, to: layout.id)
    store.assign(gameB, to: preset.id)

    let reloaded = makeStore(url)
    #expect(reloaded.userLayouts == [layout])
    #expect(reloaded.layout(for: gameA)?.id == layout.id)
    #expect(reloaded.layout(for: gameB)?.id == preset.id)
  }

  @Test("書庫名の割り当てを優先し、なければ書庫内のファイル名の割り当てを使う")
  func resolution() {
    let store = makeStore()
    let mine = store.create(name: "Mine")
    store.assign(GameFile(name: "DiskA.d88"), to: mine.id)
    let game = GameFile(name: "Game.zip", copyName: "DiskA.d88")
    #expect(store.layout(for: game)?.id == mine.id)
    #expect(store.layout(for: GameFile(name: "Game.zip")) == nil)
    store.assign(GameFile(name: "Game.zip"), to: preset.id)
    #expect(store.layout(for: game)?.id == preset.id)
    store.unassign(game)
    #expect(store.assignments.isEmpty)
  }

  @Test("1.8.0 のイメージごとの割り当ては、ファイルごとに最初の 1 つになる")
  func perImageAssignmentsMerge() throws {
    let url = tempURL()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let mine = makeStore(url).create(name: "Mine")
    var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    func old(_ file: String, _ image: String, _ id: UUID) -> [String: Any] {
      ["disk": ["fileName": file, "imageName": image], "layoutID": id.uuidString]
    }
    json["assignments"] = [old("Game.d88", "A", mine.id), old("Game.d88", "B", preset.id),
                           old("game.D88", "C", mine.id), old("x.d88", "", preset.id)]
    try JSONSerialization.data(withJSONObject: json).write(to: url)

    let store = makeStore(url)
    #expect(store.assignments == [ClickZoneAssignment(file: "Game.d88", layoutID: mine.id),
                                  ClickZoneAssignment(file: "x.d88", layoutID: preset.id)])
    // 1.8.0 must still be able to decode what is saved, or it drops the layouts.
    store.assign(gameA, to: mine.id)
    let saved = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    let disks = try #require(saved["assignments"] as? [[String: Any]]).map { $0["disk"] as? [String: String] }
    #expect(disks.last == ["fileName": "a.d88", "imageName": ""])
  }

  @Test("割り当ては付け替え・解除できる")
  func reassign() {
    let store = makeStore()
    let mine = store.create(name: "Mine")
    store.assign(gameA, to: preset.id)
    store.assign(gameA, to: mine.id)
    #expect(store.assignments.count == 1)
    #expect(store.assignments(to: mine.id).map(\.file) == [gameA.name])
    store.unassign(gameA)
    #expect(store.assignments.isEmpty)
  }

  @Test("削除するとそのレイアウトの割り当ても消える。プリセットは削除できない")
  func deleteCascades() {
    let store = makeStore()
    let mine = store.create(name: "Mine")
    store.assign(gameA, to: mine.id)
    store.assign(gameB, to: preset.id)
    store.delete(mine.id)
    store.delete(preset.id)
    #expect(store.userLayouts.isEmpty)
    #expect(store.layout(for: gameA)?.id == nil)
    #expect(store.layout(for: gameB)?.id == preset.id)
    #expect(store.layout(id: preset.id) != nil)
  }

  @Test("プリセットは update で変更できない")
  func presetIsReadOnly() {
    let store = makeStore()
    var edited = preset
    edited.zones.removeAll()
    store.update(edited)
    #expect(store.layout(id: preset.id)?.zones.count == 1)
    #expect(store.isPreset(preset.id))
  }

  @Test("複製は新しい ID のユーザーレイアウトになり、名前が重複しない")
  func duplicate() throws {
    let store = makeStore()
    let copy = try #require(store.duplicate(preset.id, name: "Zone Test Preset"))
    #expect(copy.id != preset.id)
    #expect(copy.name == "Zone Test Preset 2")
    #expect(copy.zones == preset.zones)
    #expect(!store.isPreset(copy.id))
  }

  @Test("書き出し → 読み込みで往復し、同名なら番号が付く")
  func exportImport() throws {
    let store = makeStore()
    var mine = store.create(name: "Mine")
    mine.zones = preset.zones
    store.update(mine)
    let data = try store.exportData(for: mine.id)
    let imported = try store.importLayout(from: data)
    #expect(imported.name == "Mine 2")
    #expect(imported.id != mine.id)
    #expect(imported.zones.map(\.rect) == mine.zones.map(\.rect))
    #expect(imported.zones.map(\.steps) == mine.zones.map(\.steps))
  }

  @Test("マウスボタン割り当ては保存・複製・書き出しで保たれ、空にすると外れる")
  func mouseBindingsRoundTrip() throws {
    let url = tempURL()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let store = makeStore(url)
    var mine = store.create(name: "Mine")
    mine.mouseBindings = [:]
    mine.setSteps([ClickZoneStep(keys: ["shift"])], for: .right)
    mine.setSteps([ClickZoneStep(keys: ["8"])], for: .wheelUp)
    mine.setSteps([ClickZoneStep(keys: ["esc"])], for: .button5)
    mine.setSteps([], for: .button5)
    store.update(mine)
    #expect(mine.steps(for: .button5).isEmpty)
    #expect(mine.mouseBindings.keys.sorted() == ["right", "wheelUp"])

    #expect(makeStore(url).userLayouts == [mine])
    let copy = try #require(store.duplicate(mine.id, name: "Copy"))
    #expect(copy.mouseBindings == mine.mouseBindings)
    let imported = try store.importLayout(from: try store.exportData(for: mine.id))
    #expect(imported.steps(for: .wheelUp).map(\.keys) == [["8"]])
  }

  @Test("新規レイアウトは既定の割り当てで始まり、キー名はすべて解決できる")
  func defaultMouseBindings() throws {
    let layout = makeStore().create(name: "New")
    #expect(layout.steps(for: .right).map(\.keys) == [["space"]])
    #expect(layout.steps(for: .button4).map(\.keys) == [["esc"]])
    #expect(layout.steps(for: .button5).map(\.keys) == [["return"]])
    #expect(layout.steps(for: .wheelUp).map(\.keys) == [["kp8"]])
    #expect(layout.steps(for: .wheelDown).map(\.keys) == [["kp2"]])
    for button in ClickZoneMouseButton.allCases {
      for step in layout.steps(for: button) { #expect(step.resolvedKeys.count == step.keys.count) }
    }
  }

  @Test("mouseBindings を空にして保存したレイアウトは空のまま読める")
  func clearedBindingsStayCleared() throws {
    let json = #"{"id":"00000000-0000-0000-0000-00000000000A","name":"Bare","zones":[],"mouseBindings":{}}"#
    #expect(try JSONDecoder().decode(ClickZoneLayout.self, from: Data(json.utf8)).mouseBindings.isEmpty)
  }

  @Test("mouseBindings の無い旧レイアウトは既定の割り当てになる")
  func layoutWithoutMouseBindings() throws {
    let json = #"{"id":"00000000-0000-0000-0000-000000000009","name":"Old","zones":[]}"#
    let layout = try JSONDecoder().decode(ClickZoneLayout.self, from: Data(json.utf8))
    #expect(layout.mouseBindings == ClickZoneLayout.defaultMouseBindings)
  }

  @Test("NSEvent のボタン番号を割り当て対象に対応づける。左は対象外")
  func mouseButtonNumbers() {
    #expect(ClickZoneMouseButton(buttonNumber: 0) == nil)
    #expect(ClickZoneMouseButton(buttonNumber: 1) == .right)
    #expect(ClickZoneMouseButton(buttonNumber: 2) == nil)
    #expect(ClickZoneMouseButton(buttonNumber: 3) == .button4)
    #expect(ClickZoneMouseButton(buttonNumber: 4) == .button5)
    #expect(ClickZoneMouseButton(buttonNumber: 5) == nil)
  }

  @Test("新規割り当ては未割り当てのゲームだけ。他のレイアウトを使うゲームは奪わない")
  func assignAvailableKeepsOthers() {
    let store = makeStore()
    let mine = store.create(name: "Mine")
    let fresh = store.create(name: "Fresh")
    let gameC = GameFile(name: "other.d88")
    store.assign(gameA, to: mine.id)
    store.assign(gameC, to: preset.id)
    for game in [gameA, gameB, gameC] { store.assignAvailable(game, to: fresh.id) }
    #expect(store.layout(for: gameA)?.id == mine.id)
    #expect(store.layout(for: gameB)?.id == fresh.id)
    #expect(store.layout(for: gameC)?.id == preset.id)
  }

  @Test("replacing に指定したレイアウトのゲームは付け替わる（プリセットのコピー編集）")
  func assignAvailableReplacing() {
    let store = makeStore()
    let mine = store.create(name: "Mine")
    let copy = store.create(name: "Copy")
    store.assign(gameA, to: preset.id)
    store.assign(gameB, to: mine.id)
    for game in [gameA, gameB] { store.assignAvailable(game, to: copy.id, replacing: preset.id) }
    #expect(store.layout(for: gameA)?.id == copy.id)
    #expect(store.layout(for: gameB)?.id == mine.id)
  }

  @Test("不正なファイルの読み込みは失敗し、何も追加しない")
  func importRejectsGarbage() {
    let store = makeStore()
    #expect(throws: (any Error).self) {
      try store.importLayout(from: Data("{\"hello\": 1}".utf8))
    }
    #expect(store.userLayouts.isEmpty)
  }

  @Test("存在しないレイアウトへの割り当ては読み込み時に捨てる")
  func danglingAssignmentsDropped() throws {
    let url = tempURL()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
    let json = """
    {"layouts": [], "assignments": [
      {"disk": {"fileName": "game.d88", "imageName": "A"},
       "layoutID": "00000000-0000-0000-0000-0000000000FF"},
      {"disk": {"fileName": "game.d88", "imageName": "B"},
       "layoutID": "00000000-0000-0000-0000-000000000001"}]}
    """
    try Data(json.utf8).write(to: url)
    let store = makeStore(url)
    #expect(store.assignments.map(\.layoutID) == [preset.id])
  }

  @Test("同梱プリセットはすべて読め、キー名が解決でき、画面内に収まり、ID が一意")
  func bundledPresets() {
    let presets = ClickZoneStore.bundledPresets()
    #expect(presets.count >= 6)
    #expect(Set(presets.map(\.id)).count == presets.count)
    for layout in presets {
      #expect(!layout.zones.isEmpty, "\(layout.name)")
      for zone in layout.zones {
        #expect(zone.rect.clamped() == zone.rect, "\(layout.name): \(zone.label)")
        #expect(!zone.steps.isEmpty, "\(layout.name): \(zone.label)")
        for step in zone.steps {
          #expect(step.resolvedKeys.count == step.keys.count, "\(layout.name): \(step.keys)")
        }
      }
    }
  }
}

@MainActor
struct ScreenFitTests {

  @Test("ウィンドウ時: 2 倍でオフセットなし")
  func windowed() {
    let fit = ScreenFit(container: CGSize(width: 1280, height: 800), integerScaling: false)
    #expect(fit.scale == 2)
    #expect(fit.origin == .zero)
    #expect(fit.toScreen(CGPoint(x: 100, y: 50)) == CGPoint(x: 50, y: 25))
  }

  @Test("全画面 aspect-fit: 左右にレターボックス")
  func aspectFit() {
    let fit = ScreenFit(container: CGSize(width: 1920, height: 1000), integerScaling: false)
    #expect(fit.scale == 2.5)
    #expect(fit.origin == CGPoint(x: 160, y: 0))
    #expect(fit.toView(CGRect(x: 0, y: 0, width: 640, height: 400))
      == CGRect(x: 160, y: 0, width: 1600, height: 1000))
    #expect(fit.toScreen(CGPoint(x: 160 + 25, y: 50)) == CGPoint(x: 10, y: 20))
  }

  @Test("全画面の整数スケーリング: 中央寄せ")
  func integerScaling() {
    let fit = ScreenFit(container: CGSize(width: 1920, height: 1000), integerScaling: true)
    #expect(fit.scale == 2)
    #expect(fit.origin == CGPoint(x: 320, y: 100))
  }

  @Test("全画面 4:3: 縦だけ 1.2 倍、座標変換が往復できる")
  func aspect43() {
    // 1920x1080: 480 * scale <= 1080 and 640 * scale <= 1920 -> scale 2.25
    let fit = ScreenFit(container: CGSize(width: 1920, height: 1080), mode: .aspect43)
    #expect(fit.scale == 2.25)
    #expect(abs(fit.yScale - 2.7) < 1e-9)
    #expect(abs(fit.imageSize.height - 1080) < 1e-9)
    #expect(fit.imageSize.width == 1440)
    #expect(abs(fit.origin.x - 240) < 1e-9 && abs(fit.origin.y) < 1e-9)
    let p = fit.toScreen(CGPoint(x: 240 + 225, y: 270))
    #expect(abs(p.x - 100) < 1e-9 && abs(p.y - 100) < 1e-9)
  }
}

@MainActor
struct ClickZoneRectTests {

  private let r = ClickZoneRect(x: 100, y: 100, width: 50, height: 40)

  @Test("移動は画面内にクランプ")
  func moveClamps() {
    #expect(r.moved(dx: -500, dy: 0) == ClickZoneRect(x: 0, y: 100, width: 50, height: 40))
    #expect(r.moved(dx: 1000, dy: 1000) == ClickZoneRect(x: 590, y: 360, width: 50, height: 40))
  }

  @Test("右下ハンドルで変形、反転しても正規化")
  func resize() {
    #expect(r.resized(.bottomRight, to: CGPoint(x: 200, y: 180))
      == ClickZoneRect(x: 100, y: 100, width: 100, height: 80))
    // Dragging the bottom-right handle past the top-left corner flips it.
    #expect(r.resized(.bottomRight, to: CGPoint(x: 80, y: 90))
      == ClickZoneRect(x: 80, y: 90, width: 20, height: 10))
  }

  @Test("数値入力は最小サイズと画面内に補正")
  func clamped() {
    #expect(ClickZoneRect(x: -10, y: 390, width: 2, height: 50).clamped()
      == ClickZoneRect(x: 0, y: 350, width: 4, height: 50))
    #expect(ClickZoneRect(x: 600, y: 0, width: 1000, height: 400).clamped()
      == ClickZoneRect(x: 0, y: 0, width: 640, height: 400))
    #expect(r.clamped() == r)
  }

  @Test("2 点から整数ピクセルの矩形を作る")
  func fromPoints() {
    #expect(ClickZoneRect(from: CGPoint(x: 10.6, y: 20.2), to: CGPoint(x: 5.1, y: 40.9))
      == ClickZoneRect(x: 5, y: 20, width: 5, height: 20))
    #expect(ClickZoneRect(from: CGPoint(x: -5, y: -5), to: CGPoint(x: 700, y: 500))
      == ClickZoneRect(x: 0, y: 0, width: 640, height: 400))
  }
}

struct ClickZoneNavigationTests {

  private func zone(_ x: Int, _ y: Int, _ w: Int = 100, _ h: Int = 20) -> ClickZone {
    ClickZone(rect: ClickZoneRect(x: x, y: y, width: w, height: h))
  }

  // A 2×2 grid plus one zone far below.
  private let a = ClickZone(rect: ClickZoneRect(x: 0, y: 0, width: 100, height: 20))
  private let b = ClickZone(rect: ClickZoneRect(x: 200, y: 4, width: 100, height: 20))
  private let c = ClickZone(rect: ClickZoneRect(x: 0, y: 100, width: 100, height: 20))
  private let d = ClickZone(rect: ClickZoneRect(x: 200, y: 100, width: 100, height: 20))
  private var zones: [ClickZone] { [d, c, b, a] }

  @Test("十字キーはその方向で最も近いゾーンへ動く")
  func directions() {
    #expect(ClickZoneNavigation.move(from: a.id, .right, in: zones) == b.id)
    #expect(ClickZoneNavigation.move(from: a.id, .down, in: zones) == c.id)
    #expect(ClickZoneNavigation.move(from: d.id, .left, in: zones) == c.id)
    #expect(ClickZoneNavigation.move(from: d.id, .up, in: zones) == b.id)
  }

  @Test("その方向にゾーンが無ければ動かない")
  func stays() {
    #expect(ClickZoneNavigation.move(from: a.id, .up, in: zones) == a.id)
    #expect(ClickZoneNavigation.move(from: a.id, .left, in: zones) == a.id)
  }

  @Test("メニューは横ずれが多少あっても次の行へ進む")
  func menuColumn() {
    let m = [zone(100, 100, 200), zone(100, 130, 80), zone(300, 300, 40)]
    #expect(ClickZoneNavigation.move(from: m[0].id, .down, in: m) == m[1].id)
  }

  @Test("幅の違う項目が混ざるメニューでも上下で全項目を順に辿れる")
  func menuWithNarrowItem() {
    // 実際のメニュー: 「取調室に行く」だけ幅が狭く、中心が右の項目より左にずれる。
    let m = [zone(454, 165, 182, 20), zone(452, 187, 118, 23), zone(454, 207, 182, 24),
             zone(454, 231, 182, 25)]
    #expect(ClickZoneNavigation.move(from: m[0].id, .down, in: m) == m[1].id)
    #expect(ClickZoneNavigation.move(from: m[1].id, .down, in: m) == m[2].id)
    #expect(ClickZoneNavigation.move(from: m[2].id, .up, in: m) == m[1].id)
    #expect(ClickZoneNavigation.move(from: m[1].id, .up, in: m) == m[0].id)
  }

  @Test("フォーカスが無ければ読み順の先頭。ゾーンが無ければ nil")
  func noFocus() {
    #expect(ClickZoneNavigation.move(from: nil, .down, in: zones) == a.id)
    #expect(ClickZoneNavigation.move(from: UUID(), .down, in: zones) == a.id)
    #expect(ClickZoneNavigation.move(from: nil, .down, in: []) == nil)
  }

  @Test("読み順は上から下、同じ行は左から右。多少の段差は同じ行とみなす")
  func readingOrder() {
    #expect(ClickZoneNavigation.readingOrder(zones).map(\.id) == [a.id, b.id, c.id, d.id])
  }
}
