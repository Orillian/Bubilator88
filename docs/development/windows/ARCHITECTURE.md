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
