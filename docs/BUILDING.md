# 自分でビルドして開発する

日本語 | [English](BUILDING.en.md)

ソースからビルドするだけなら、このリポジトリを clone してスクリプトを 1 つ実行します。Apple Developer への登録は要りません。
エミュレーションの中身も変えるなら、コア（[Bubilator88Core](https://github.com/bubio/Bubilator88Core)）を隣に clone します。
自分のアプリとして配布するときは、[配布する前に変えるところ](#配布する前に変えるところ)と[ライセンス](#ライセンス)を確かめてください。

macOS 版の手順です。Windows 版は [Windows 版のビルド](development/windows/BUILDING.md)を見てください。

## 必要なもの

- Apple Silicon Mac、macOS 26.0 以降
- Xcode 27（27.2 で確認）
- Metal Toolchain。Xcode に含まれないので、一度だけ入れます

  ```sh
  xcodebuild -downloadComponent MetalToolchain
  ```

- 起動には PC-8801 の ROM が必要です。置き場所は [README](../README.md#rom-files) にあります

## ビルドする

```sh
git clone https://github.com/bubio/Bubilator88.git
cd Bubilator88
bash scripts/build_macos.sh --core pinned --configuration Release --exclusivity unchecked
```

終わると、できた `.app` の場所と起動コマンドが表示されます。コアは、動作を確認した版が自動で取得されます。

- `--recurse-submodules` は付けないでください。`docs/develop` は非公開のリポジトリなので、clone が失敗します。空のままで問題ありません。
- Git LFS は要りません。LFS にあるのは、AI モデルの学習結果と Windows 版のモデルだけです。

## Xcode で開発する

| 変えたいもの | 開くもの | 使われるコア |
|---|---|---|
| アプリ（画面、音声出力、入力、設定） | `Bubilator88.xcodeproj` | 固定された版を自動で取得 |
| コア（CPU、音源、FDC、描画）も | `Bubilator88Dev.xcworkspace` | 隣の `Bubilator88Core` |

コアも変えるときは、2 つのリポジトリを同じ階層に置きます。

```sh
git clone https://github.com/bubio/Bubilator88.git
git clone https://github.com/bubio/Bubilator88Core.git
open Bubilator88/Bubilator88Dev.xcworkspace
```

- **コアのフォルダ名は `Bubilator88Core` のままにします。** Xcode は、フォルダ名で手元のコアと取得したコアを対応させています。fork したコアも、この名前で clone すればそのまま使えます。
- **`Bubilator88.xcodeproj` の Debug ビルドは、コアが約 10 倍遅くなります。** 実速度で動かすなら、ワークスペースを使うか、Release でビルドします。
- **署名の設定を変えます。** プロジェクトには作者の Team が入っています。各ターゲットの Signing & Capabilities で「Sign to Run Locally」を選んでください。自分の Team で署名するなら、Bundle Identifier も自分のものに変えます。

ワークスペースと同じ構成を、コマンドラインでもビルドできます。

```sh
bash scripts/build_macos.sh                            # 手元のコア、Debug
bash scripts/build_macos.sh --configuration Release    # 手元のコア、Release
```

## コードの場所

| 場所 | 内容 |
|---|---|
| `Bubilator88/App`、`Views` | メニュー、設定、画面 |
| `Bubilator88/ViewModel` | コアの実行と、アプリの機能の本体 |
| `Bubilator88/Rendering` | Metal の描画、画面フィルター、AI アップスケール、録画 |
| `Bubilator88/Audio`、`Input` | 音声出力と録音、キーボードとコントローラー |
| `Bubilator88QuickLook*`、`Bubilator88VGMPreview`、`Bubilator88Widget` | Finder のサムネイルとプレビュー、ウィジェット |
| `../Bubilator88Core/Sources` | エミュレーションコア |

コアは単独の Swift パッケージなので、別のアプリに組み込むこともできます。使い方は[コアの README](https://github.com/bubio/Bubilator88Core#readme) にあります。

## テスト

```sh
swift test --package-path ../Bubilator88Core   # コア
scripts/app_tests.sh --unit                    # アプリ。手元のコアが必要
```

アプリのテストは、先に上の署名の設定を変えてから実行します。`xcodebuild test` は直接使わないでください。本物のアプリとして起動し、自分のステートセーブと設定を書き換えます。`app_tests.sh` は、終わったあとに元へ戻します。

## 配布する前に変えるところ

そのままでは、公式版とデータや識別子を共有します。両方を入れた Mac で互いに影響し、更新通知は公式版を案内します。

| 変えるもの | 場所 |
|---|---|
| Bundle Identifier | `project.pbxproj` の `com.bubio.Bubilator88` で始まるものすべて。設定を読むために同じ値を書いている `Shared/DiskThumbnailSetting.swift` と `Bubilator88QuickLook.entitlements` も合わせます |
| 更新の確認先 | `Bubilator88/Utilities/UpdateChecker.swift` の `ReleaseFeed.url` |
| データの保存先（`Application Support/Bubilator88`） | アプリ、`Shared/`、各拡張の `.entitlements`。`"Bubilator88"` と `Application Support/Bubilator88` で検索します |
| URL スキーム（`bubilator88://`） | `Bubilator88/Info.plist` と、`"bubilator88` で検索して出るスキームの判定、ウィジェットのリンク |
| ファイルの種類の識別子（`com.bubio.bubilator88.*`） | アプリと各拡張の `Info.plist`、同じ文字列を使う Swift のコード |
| Discord の Application ID | `Bubilator88/Utilities/DiscordPresence.swift` |
| AI モデル（Quality）のダウンロード元 | `Bubilator88/Rendering/AIModelStore.swift` |
| 名前とアイコン | 「Bubilator88」の表示と `Bubilator88/Resources/AppIcon.icon` |

Team ID のない署名では、Siri とショートカットの操作が動きません。公証を受けていないアプリは、ほかの Mac で最初に開くときに Gatekeeper にブロックされます。

## ライセンス

- Bubilator88 とコアは [GPL v2](../LICENSE) です。変更したものを配布するときは、そのソースコードも同じ条件で提供します。
- FM 音源の fmgen には、追加の条件があります。作者と著作権を明記し、フリーソフトとして配布し、改変内容を示し、付属の文書をそのまま添えます。シェアウェアを含む商用ソフトに組み込むには、事前に作者の合意が必要です。原文はコアの `Sources/FMSynthesis/fmgen-readme.txt` にあります。
- PC-8801 の ROM は同梱しないでください。
