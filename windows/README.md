# Bubilator88 for Windows

NEC PC-8801 エミュレーター Bubilator88 の Windows 版です。macOS 版と同じエミュレーションコアを使っています。
使える機能は macOS 版と同じではありません。違いは[機能一覧](../FEATURES.md)にあります。

## 動作環境

- Windows 10（1809）以降、x64
- [Visual C++ 再頒布可能パッケージ（x64）](https://aka.ms/vc14/vc_redist.x64.exe)。多くの PC には、すでに入っています

## インストール

[Releases](https://github.com/bubio/Bubilator88/releases?q=win-v&expanded=true) の `win-v` で始まる版から、どちらかをダウンロードします。

| ファイル | 使い方 |
| --- | --- |
| `…-Setup.exe` | インストーラー。管理者権限は要りません。`.d88` / `.d77` の「プログラムから開く」にも登録します |
| `….zip` | 展開して `Bubilator88.exe` を実行します。`Bubilator88.exe` の名前は変えないでください。起動しなくなります |

署名がないため、SmartScreen の警告が出ることがあります。

## ROM

PC-8801 の起動には実機の ROM が必要です。`%LOCALAPPDATA%\Bubilator88\` に置いてください。
ファイル名は [macOS 版と同じ](../README.md#rom-files)で、必須なのは `N88.ROM` だけです。

## 使い方の補足

- **マウス:** Settings → Mouse で有効にし、画面をクリックすると捕捉します。解除は **Shift+Esc** です。
- **ディスク:** ゲーム内のセーブは、元の D88 / D77 ファイルに自動で書き戻します。書き戻せないときは、`ModifiedDisks` に回復用のディスクを保存して知らせます。
- **AI ツールからの操作（MCP）:** Settings → General の **Allow control from AI tools** を有効にし、表示された登録内容を AI ツールに追加します。登録内容には認証用のトークンが含まれます。

## 保存先

| 保存するもの | 場所 |
| --- | --- |
| ROM、リズム音の WAV | `%LOCALAPPDATA%\Bubilator88\` |
| 設定（MCP のトークンを含む） | 同 `settings.json` |
| ステートセーブ | 同 `SaveStates\` |
| 回復用ディスク | 同 `ModifiedDisks\` |
| スクリーンショット、録音 | 「ピクチャ」と「ミュージック」。Settings → General で変更できます |

アンインストールしても、確認で削除を選ばない限り残ります。

## 開発

| 文書 | 内容 |
| --- | --- |
| [BUILDING.md](../docs/development/windows/BUILDING.md) | ビルド、実行、テスト |
| [ARCHITECTURE.md](../docs/development/windows/ARCHITECTURE.md) | コードの構成、ディスクとステートの保存 |
| [PACKAGING.md](../docs/development/windows/PACKAGING.md) | 配布パッケージとインストーラー |
| [MCP.md](../docs/development/windows/MCP.md) | MCP の実装（英語） |
| [ARCHIVES.md](../docs/development/windows/ARCHIVES.md) | 圧縮ファイルの読み込み（構想、未実装） |
