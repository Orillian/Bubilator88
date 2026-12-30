# Windows 版の構成

C# + WinUI 3 のアプリが、macOS 版と同じコア（[Bubilator88Core](https://github.com/bubio/Bubilator88Core)）を DLL として呼びます。
エミュレーションの処理はコアだけに置き、C# 側は描画・音声・入力・ファイルの読み書きを受け持ちます。
開発の規則は [windows/AGENTS.md](../../../windows/AGENTS.md) にあります。

## コードの場所

`windows/Bubilator88.Windows/` の中の場所です。

| 場所 | 役割 |
| --- | --- |
| `NativeApi*.cs` | コアの C ABI（`b88_*`、コアの `Sources/CApi/`）の P/Invoke 宣言 |
| `EmulatorHost*.cs`、`EmulationLoop.cs`、`FramePublisher.cs` | コアの排他、専用の実行スレッド、フレームの受け渡し |
| `LoadFastForward.cs` | ロード中かどうかの判定（macOS 版と同じ条件） |
| `MainWindow.xaml`、`MainWindow.*.cs` | メニュー、設定、各機能の操作 |
| `D3DScreen.cs`、`AiUpscaler.cs`、`AIModelStore.cs` | Direct3D 11 の描画、ONNX Runtime + DirectML の推論、モデルのダウンロード |
| `Ocr/`、`MainWindow.Translation.cs` | 翻訳オーバーレイ。OCR（PP-OCRv6 small）、かな漢字変換、英訳（ElanMT） |
| `XAudioSink.cs`、`FddSound.cs` | XAudio2 の音声出力と FDD の音 |
| `WavRecorder.cs`、`VgmRecorder.cs`、`AudioEncoder.cs` | 録音と、Media Foundation での FLAC / AAC / MP3 への変換 |
| `KeyMapping.cs`、`Mouse*.cs`、`GameController/` | 入力 |
| `DiskWriteBack*.cs`、`BlankDiskCreation.cs` | ディスクの書き戻しと空ディスクの作成 |
| `WinSaveState.cs`、`StateSections.cs`、`AtomicStateFile.cs` | ステートセーブ |
| `Automation*.cs`、`AppAutomationHost.cs` | MCP（[MCP.md](MCP.md)） |
| `native/` | ビルドしたコア DLL の置き場所（git 管理外） |

テストは `windows/Bubilator88.Windows.Tests/`、インストーラーは `windows/installer/` にあります。

## ディスクの書き戻し

- 最後の書き込みから 100ms 待って、元のファイルに保存します。複数イメージのファイルは、対象のイメージだけを差し替えます。
- 取り出し、交換、イメージの切替、ステートの読込、終了のときは、待たずに保存します。タイマーは画面表示から独立しているので、一時停止中や最小化中も動きます。
- 置き換えは一時ファイル経由です。失敗したら変更済みの印を戻し、対象のイメージを `ModifiedDisks\` に単独の D88 として保存します。
- 複数イメージの元ファイルが消えていたら、作り直さずに `ModifiedDisks\` に保存します。単独のイメージで作り直すと、イメージ番号がずれるためです。
- `ModifiedDisks\` にも保存できなければ、取り出し・交換・終了を中止して、メモリ上の変更を残します。

## 空ディスクの作成

- 中身は、コアで作った圧縮テンプレート（`Shared/BlankDisks/`）です。C# 側にフォーマットの規則は持ちません。
- 作ったディスクは空いているドライブに入れます。両方使用中なら Drive 1 と入れ替えます。
- マウント中のファイルには上書きできません。

## ステートセーブ

macOS 版と同じ単一の `.b88s` です（メタ情報 `AMTA` とサムネイル `THMB` を内蔵）。一時ファイルに書いてから置き換えます。
旧版の `.meta.json` と `.thumb.png` は、内蔵の情報がないときだけ読み、新しく書くことはありません。

## 録音

- どの形式もエミュレーション時間で記録するので、早送り中も録音でき、一時停止中は記録されません。
- 音声は、出力の速度調整（最大 ±0.5%）のあとの音を記録します。早送り中は、速さと音程がわずかにずれることがあります。
- FLAC / AAC / MP3 は、停止時に WAV から変換します。エンコーダーがない環境（Windows N など）や、変換中にウィンドウを閉じたときは、WAV のまま残します。

## UI フレームワーク

WinUI 3 を XAML とコードビハインドで使います。宣言型の [Microsoft.UI.Reactor](https://github.com/microsoft/microsoft-ui-reactor) は、まだ導入しません（2026 年 12 月、`0.1.0-preview.19` の時点で判断）。

- **API が固まっていない:** 実験段階のプロジェクトで、preview.17〜19 のすべてに破壊的変更があります（[変更履歴](https://github.com/microsoft/microsoft-ui-reactor/blob/main/CHANGELOG.md)）。
- **難しい部分は楽にならない:** `SwapChainPanel` への描画、PC-8801 向けのキー入力、マウスの捕捉、実行スレッドとの同期は、Reactor を入れても自前のままです。
- **利用者に見える変化がない:** 表示されるのは同じ WinUI のコントロールですが、メニュー、設定、ドラッグ＆ドロップ、全画面などの確認はやり直しになります。

方向性は合っています。設定画面とダイアログはすでに C# で組み立てていて、宣言型にすると短くなりそうです。SwiftUI の macOS 版とも対応を追いやすくなります。
NativeAOT は、本体と標準コントロールが対応済みです（[対応表](https://github.com/microsoft/microsoft-ui-reactor/blob/main/docs/aot-support.md)）。このアプリではまだ試していません。

次のどれかに当てはまれば見直します。

- 1.0 か、API の安定を約束する版が出る
- 破壊的変更のないリリースが何回か続く
- 設定画面を大きく作り直す予定ができる

試すときは全体を書き直さず、XAML のアプリに埋め込む形で設定画面だけを置き換えます。コード量、配布サイズ、AOT 版の動作を比べて、広げるかを決めます。

保守しやすくするには、`MainWindow.xaml.cs` の設定値と状態の管理を、UI に依存しないクラスへ切り出す方が先です。テストしやすくなり、Reactor を入れる場合にもそのまま使えます。
