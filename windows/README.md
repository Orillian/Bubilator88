# Bubilator88 — Windows ネイティブ版

macOS 版と同じ Swift パッケージ **Bubilator88Core** を DLL 化し、C# + WinUI 3 から
駆動する Windows 版です。描画は D3D11、音声は XAudio2、AI アップスケールは
ONNX Runtime + DirectML を使用します。**コアを共有していても、アプリの機能は同一ではありません。**

## macOS 版との機能比較

以下は **このソースツリー**を比較したものです。公開済み ZIP の機能とは
一致しない場合があります。「対応」は Windows の通常 UI から利用可能、「一部対応」は
制限または操作方法の違いあり、「未対応」は通常 UI から利用できないことを示します。
C ABI の公開や試作コードの存在だけでは対応済みとしていません。

### 対応済み・一部対応

| 機能 | Windows | 対応内容・macOS 版との差 |
| --- | --- | --- |
| エミュレーションコア | 対応 | CPU・映像・音源・FDC 等は共通コア。CI・配布は macOS と同じ `Package.resolved` の revision を使用 |
| 起動モード・CPU クロック | 対応 | N88-BASIC V2 / V1H / V1S / N-BASIC、4 / 8 MHz、リセット、一時停止・再開 |
| ハードウェア設定 | 対応 | 24 / 15 kHz モニタ、メモリウェイト DIP、拡張 RAM、PCG-8800 の ON / OFF（既定 ON）。次回リセットで反映 |
| 代替 ROM・リズム音 | 対応 | 代替漢字 ROM・リズム音を共用。実機由来の ROM・WAV を優先。辞書 ROM も読込可能 |
| D88 / D77 ディスク | 一部対応 | Drive 1 / 2 / 1&2、複数イメージの選択・切替、ライトプロテクト、最近使ったファイル。Drive 1&2 と最近使ったファイルから開くと、リセットしてそのディスクから起動する（Disk メニューの Auto Boot、既定 ON）。Drive 1 / 2 単独の Mount はリセットしない。どのドライブの Mount and Reset（Ctrl+Alt+1 / 2 / 3）も、Auto Boot の設定にかかわらずリセットする。Drive 1&2 の Mount で 2 ファイルを選ぶか、2 ファイルをまとめてドロップすると、名前順に Drive 1 と Drive 2 に入り、最近使ったファイルには 1 件として残る。元ファイルへの自動書き戻しに対応。ZIP 読込・キャッシュ管理は下表参照 |
| 空ディスク作成 | 対応 | 2D / 2DD / 2HD、N88-BASIC 初期化の切替、作成後の自動マウント。既定は 2DD・初期化あり |
| 画面フィルター | 対応 | None / Linear / Bicubic / CRT / xBRZ / Enhanced、スキャンライン。Metal の代わりに D3D11 を使用 |
| AI アップスケール | 対応 | Fast / Balanced / Quality の 3 モデル。Fast・Balanced 同梱、Quality は確認後に任意ダウンロード。進捗・再試行・キャンセル・検証・削除に対応 |
| 翻訳オーバーレイ | 一部対応 | View メニュー・Ctrl+T・ステータスバーのアイコン（表示中はアクセント色）。画面の日本語を端末内で英語に訳す。初回に OCR と翻訳のモデル（約 177MB）をダウンロードし、設定から削除できる。訳は英語のみ（macOS は言語を選択可）。かなだけの文は Microsoft IME で漢字に直してから訳すため、Windows に日本語入力がない環境では訳の質が落ちる |
| 表示サイズ | 対応 | ×1 / ×2 / ×4、フルスクリーン、Fit / 整数 / 4:3 補正、ウィンドウ位置・倍率の保存 |
| 通常音声・音量・バッファ調整 | 対応 | XAudio2、適応レート制御、等速時の音声サブフレーム化。エミュレーションと表示は別スレッド |
| 疑似ステレオ・CD Mix | 対応 | CD Mix は出力音のローパス＋リバーブ。CD-ROM 対応とは別の機能 |
| FDD アクセス音 | 対応 | シーク・リード音、ドライブ別定位、音量・専用出力デバイス選択、アクセスランプ |
| 早送り | 一部対応 | ×1 / ×2 / ×4 / ×8 / ×16。Windows は ×8 以上でミュート、macOS は全段で倍速音声 |
| ロード中の自動早送り | 対応 | Control メニューの Fast Forward While Loading（既定 OFF）。無音で画面に動きのないロード中だけ ×8。判定の条件は macOS と同じ。働いている間はステータスバーの LED がオレンジになる。音声録音中は働かない（VGM / VGZ の記録中は働く） |
| マウス入力 | 対応 | PC-8872 バスマウス、マウスによるジョイスティック代用、左右ボタン、感度調整、捕捉中のカーソル非表示。Windows の解除キーは Shift+Esc |
| キーボード入力 | 一部対応 | US / JIS・自動判定、矢印 / 数字列 / WASD のテンキー代用。特殊キー再割当等は下表参照 |
| ゲームコントローラー | 一部対応 | ボタン・トリガー・スティック、PC-88 キーへの割当変更と初期化。ホストコマンドは既定割当で利用。機種別設定・振動は未対応 |
| チート | 対応 | 88PAR `.pat` の取込、macOS と共通のプリセット、グループ別 ON / OFF、ディスク別の設定保存 |
| セーブステート | 対応 | クイック＋10 スロット、サムネイル・メタ情報。macOS と同じ単一 `.b88s`（AMTA / THMB 内蔵）。旧 Windows サイドカーも読込可能 |
| スクリーンショット | 対応 | PNG / JPEG / HEIC、自動保存・保存先選択、画面画像のクリップボードコピー（Ctrl+Shift+C） |
| 録音（WAV / FLAC / AAC / MP3 / VGM） | 一部対応 | Control メニュー（Ctrl+Shift+R）から、ステレオのミックスを WAV（16bit・44.1kHz）・FLAC・AAC（.m4a、192kbps）・MP3（320kbps）で、または YM2608 のレジスタ書込みを VGM / VGZ（gzip 圧縮、ビープ音なし）で記録。FLAC / AAC / MP3 は録音停止時に Windows 標準のエンコーダー（Media Foundation）で WAV から変換し、エンコーダーが無い環境（Windows N など）や、変換前・変換中にウィンドウを閉じたときは WAV で保存する。自動保存・保存先選択、ステータスバーの録音中表示。どれもエミュレーション時間で記録するため、macOS の音声録音と違い早送り中も録音でき、一時停止中は記録されない。ただし音声は出力キューを保つ速度調整（最大 ±0.5%）後のものを記録するため、特に早送り中はわずかに速さ・音程がずれることがある。ALAC・8ch 分離は下表参照 |
| AI ツールからの操作（MCP） | 対応 | ローカル HTTP・トークン認証・設定・8 種類のクライアント登録形式。プロトコルとツール実行は共通コア。下記参照 |
| 更新確認 | 対応 | 起動時・手動の確認、後で通知・バージョンのスキップ。Windows 用 `win-v*` リリースを案内し、導入は手動 |
| 起動引数 | 一部対応 | macOS と同じ QUASI88 互換の書式（`[-option ...] image-file [image-No] [image-file [image-No]]`）。`-v2` / `-v1h` / `-v1s` / `-n`、`-4mhz` / `-8mhz`、`-romboot` / `-diskboot`、`-24k` / `-15k`、`-mem_wait` / `-mem_nowait`、`-extram <n>` / `-noextram`、`-pcg` / `-nopcg`、面番号、`.m3u` / `.m3u8`、`--help`。相対パスは作業フォルダー基準。ディスクをすべて検証してから差し替え、電源の入れ直し（Power Cycle 相当）で起動する。macOS と同じく、不明なオプションや D88 でないファイル（Explorer からまとめてドロップした別種のファイルなど）はエラーとなり、何も変更しない。起動時に一度だけ解釈し、実行中のインスタンスへは渡さない（2 回目の起動はウィンドウを前面に出すだけ）。`bubilator88://` URL スキームは未対応 |

### macOS 版にあり、Windows の通常 UI では未対応の機能

| 機能 | macOS 版 | Windows の現状 |
| --- | --- | --- |
| ディスクキャッシュ・管理 | ディスクキャッシュ、キャッシュのエクスポート | 管理 UI なし。空ディスク作成と単独の D88 / D77 への書き戻しは対応済み |
| ZIP 内のディスク読込 | ZIP 内のディスクを選択・マウント | ファイル選択は D88 / D77 のみ。事前に展開が必要 |
| テープ | ファイルを開く、自動起動、巻戻し、取出し、履歴 | Tape メニューなし。共通コア・C ABI の対応と Windows UI の対応は別 |
| PC-8001 メモリイメージ | `.n80` 読込 | 読込 UI なし（C ABI は公開済み） |
| PC-8801MC CD-ROM | `.cue` / `.ccd` の読込・取出し・履歴 | CD メニューなし（C ABI は公開済み） |
| CPU オーバークロック | Develop メニューで ×1 / ×2 / ×4 を設定 | 設定 UI なし。`b88_set_cpu_overclock` の宣言はあるが通常実行は ×1。Emulation Speed の早送りとは別 |
| モード・クロックの自動切替 | Emulator › Automation の Switch Mode and Clock Automatically（既定 OFF）。「V2 mode only」などの案内を読み、切り替えてリセット | 設定・案内の判定処理なし。手動で切替 |
| ディスクの自動交換 | Emulator › Automation の Swap Disks Automatically（既定 OFF）。「ドライブ2にディスクBを入れてください」などの案内を読み、同じファイル内のイメージに交換（ユーザーディスクを除く） | 設定・案内の判定処理なし。手動で切替 |
| 巻戻し（Rewind） | 過去のスナップショットへ戻る | スナップショットの自動蓄積・巻戻し操作なし |
| 終了時の状態から再開 | Resume where you left off | 自動保存・次回起動時の自動復元なし。手動のクイック保存・読込を使用 |
| バックグラウンド動作設定 | 実行継続・音声の可否を個別設定 | 設定なし。最小化中は停止 |
| 一部の録音形式・録画 | Apple Lossless の音声録音、8ch 分離録音、音声付き動画記録、Instant Replay | ステレオの音声録音（WAV / FLAC / AAC / MP3）・VGM / VGZ の録音とスクリーンショットのみ対応 |
| 空間オーディオ | チャンネルの 3D 配置、ヘッドトラッキング | 通常音声・疑似ステレオ・CD Mix のみ |
| 操作領域（クリックによるキー入力） | 画面上の領域にキー操作を割当 | 領域の編集・クリック・コントローラーでの操作なし |
| ソフトウェアキーボード | PC-88 キー配列の別ウィンドウ | 表示 UI なし |
| 特殊キー再割当・ローマ字かな入力 | 特殊キーのカスタマイズ、ローマ字からかな入力 | 固定のキーマッピング・テンキー代用のみ |
| テキストのコピー＆ペースト | 画面文字をコピー、文字列を擬似キー入力 | 通常 UI に文字列のコピー・貼付操作なし。Ctrl+Shift+C は画像コピー |
| コントローラーの機種別設定・振動 | モデル別マッピング、ブランド別アイコン、SSG 効果音連動の触覚フィードバック | 全機種共通のマッピング。振動出力なし |
| テキストを除外したスキャンライン | テキスト画素の減光を除外 | D3D11 シェーダー未対応。スキャンライン自体は使用可能 |
| 操作スクリプトの実行・記録 UI | スクリプト実行・記録 | アプリの操作 UI なし。共通コアの MCP ツールとは区別する |
| 開発・デバッグ用ウィンドウ | Develop メニューの各種検査 UI | 対応するウィンドウなし。MCP のデバッグツールは利用可能 |
| OS との統合 | Finder の Quick Look・サムネイル（VGM / VGZ の試聴を含む）、ファイルを開く操作、`bubilator88://`、Dock メニュー、Siri・ショートカット | インストーラー版は `.d88` / `.d77` の「プログラムから開く」に登録し、既定のアプリにもできる（ZIP 版は登録なし）。Explorer 用プレビュー・サムネイル拡張、URL スキームの登録、ジャンプリストなし |
| Discord への表示 | プレイ中のゲームを Discord Rich Presence で表示 | 設定・連携処理なし |
| リセット・ステート読込時の演出 | リセット時のディゾルブ、ステート読込時の歪みウェーブ。それぞれ ON / OFF | 設定・描画処理なし |
| UI のローカライズ | String Catalog による多言語 UI | Windows UI は英語文字列で実装 |

比較元は macOS の `Bubilator88/App/Commands/`・`Bubilator88/Views/Settings/` と、
Windows の `MainWindow.xaml`・`MainWindow.*.cs`・`EmulatorHost*.cs`・`App.xaml.cs` です。
内部の移植方針・調査記録は `docs/develop/WINDOWS_PORT.md`（非公開サブモジュール）にあります。
この README だけで対応状況とビルド・配布手順を確認できます。

## 構成

| 場所 | 役割 |
| --- | --- |
| `Bubilator88.Windows/NativeApi*.cs` | 共通コアの C ABI に対応する P/Invoke 宣言 |
| `EmulatorHost*.cs` / `EmulationLoop.cs` / `FramePublisher.cs` | コアの排他・メディア操作、専用実行スレッド、3 スロットのフレーム受渡し |
| `LoadFastForward.cs` | ロード中かどうかの判定（macOS の `LoadFastForward` と同じ条件） |
| `MainWindow.xaml` / `MainWindow.*.cs` | メニュー、設定、入力、メディア、保存、MCP、更新確認 |
| `D3DScreen.cs` / `AiUpscaler.cs` / `AIModelStore.cs` | D3D11 描画、AI 推論、モデルのダウンロード・検証・保存 |
| `Ocr/` / `MainWindow.Translation.cs` | 翻訳オーバーレイ。文字の行の検出、OCR（PP-OCRv6 small）、かな漢字変換、英訳（ElanMT）、表示 |
| `XAudioSink.cs` / `FddSound.cs` | 通常音声・FDD 音の再生 |
| `KeyMapping.cs` / `GameController/` | キーボード・ゲームコントローラー入力 |
| `DiskWriteBack.cs` / `DiskWriteBackIO.cs` / `MainWindow.DiskWriteBack.cs` | 書込み通知の監視、100ms の待機、D88 の対象イメージ置換、回復保存 |
| `WinSaveState.cs` / `StateSections.cs` / `AtomicStateFile.cs` | ステートの保存・メタ情報・サムネイル・原子的置換 |
| `Automation*.cs` / `AppAutomationHost.cs` | MCP の通信・セッション・アプリ操作の橋渡し（[詳細](MCP.md)） |
| `Bubilator88.Windows/native/` | ビルドした `Bubilator88C.dll` の配置先（git 管理外） |
| `Bubilator88.Windows.Tests/` | UI 非依存のロジック・HTTP・ネイティブ連携の xUnit テスト |

上表でディレクトリを省略した `.cs` は `Bubilator88.Windows/` 内です。
コアは別リポジトリ [bubio/Bubilator88Core](https://github.com/bubio/Bubilator88Core) の
`Sources/CApi/` にあり、`b88_*` 関数は複数の Swift ファイルに分かれています。
開発規約は [AGENTS.md](AGENTS.md) と[ルートの AGENTS.md](../AGENTS.md) を参照。

## 前提ツール

1. **Swift toolchain for Windows**(swift.org の Windows 版 + Visual Studio Build Tools の
   C++ ワークロード)。`swift --version` が通ること。
2. **Visual Studio 2022** + **Windows App SDK / .NET デスクトップ** ワークロード、**.NET 10 SDK**。
3. **Git LFS**(`git lfs version` が通ること)。AI モデルが LFS 管理のため。
4. ROM 一式を `%LOCALAPPDATA%\Bubilator88\` に配置(`N88.ROM` 必須、`DISK.ROM` 等は任意)。

   `JISYO.ROM`（辞書ROM、512KB）も同じフォルダから読み込み、かな漢字変換に使用する。
   `KANJI1.ROM` / `KANJI2.ROM` がない場合は、macOS版と同じ東雲フォント由来の
   代替ROMを使用する。YM2608のリズム音もmacOS版と同じ6音を同梱し、
   `2608_BD.WAV` / `2608_SD.WAV` / `2608_TOP.WAV` / `2608_HH.WAV` /
   `2608_TOM.WAV` / `2608_RIM.WAV` を配置した音だけユーザーのサンプルを優先する。
   WAVの解析と音源への投入は既存のコアC ABIが担当する。
   macOS の `~/Library/Application Support/Bubilator88/` と同じ顔ぶれ（内部資料: `docs/develop/PERSISTENCE.md`）。

## チェックアウト

```powershell
git lfs install            # マシンごとに一度 (LFS フックを有効化)
git clone git@github.com:bubio/Bubilator88.git
git clone git@github.com:bubio/Bubilator88Core.git   # コア。Bubilator88 と同じ階層に置く
cd Bubilator88
git lfs pull               # 同梱する Fast / Balanced モデルの実体を取得
```

以降、コア DLL の手動ビルド以外のコマンドはリポジトリ直下から実行する。

コアの置き場所を変えたときは `BUBILATOR88_CORE_DIR` に設定する
(`scripts/build-windows-package.ps1` が見る)。
リリースと CI は、macOS アプリの `Package.resolved` が固定している revision のコアを使う。

> **LFS 注意**: 同梱する Fast / Balanced モデルは Git LFS 管理。`git lfs pull` 前は
> ~133 バイトの**ポインタ**なので、そのままビルドするとモデルが壊れたまま同梱される。
> `git lfs pull` で実体に展開すること。特に **Fast/Balanced(SRVGGNet)は自前学習で
> 公開重みが無い**ため、pull しないと再生成もできない(Quality は公開重みから再生成可)。
> モデルが無くても(または AI を使わなくても)ビルド・起動は可能で、その AI フィルタは
> Bicubic にフォールバックする(`AiUpscaler` の state=unavailable)。

## ビルド & 実行

### 1. コア DLL をビルド

```powershell
cd ..\Bubilator88Core     # このリポジトリの隣に clone したコア
swift build -c release --product Bubilator88C -Xswiftc -enforce-exclusivity=unchecked
# 配置先を作成し、成果物をコピー
New-Item -ItemType Directory -Force ..\Bubilator88\windows\Bubilator88.Windows\native | Out-Null
Copy-Item .build\release\Bubilator88C.dll ..\Bubilator88\windows\Bubilator88.Windows\native\
```

> **環境の注意**:
>
> - `swift build` が `could not find CLI tool 'link'` で失敗する場合は、MSVC の環境が
>   シェルに入っていない。「Developer PowerShell for VS」で実行するか、事前に
>   `vcvars64.bat`（`...\VC\Auxiliary\Build\`）を通す。
> - `unable to load standard library for target 'x86_64-unknown-windows-msvc'` で失敗する場合は、
>   環境変数 `SDKROOT` が空。Swift インストーラーが設定する値
>   （`%LOCALAPPDATA%\Programs\Swift\Platforms\<version>\Windows.platform\Developer\SDKs\Windows.sdk\`）
>   を設定してから、シェルを開き直す。
> - Swift 6.4 では `.build\release` のシンボリックリンクを作れず警告が出ることがある。
>   その場合 DLL は `.build\out\Products\Release-windows-x86_64\Bubilator88C.dll` にある
>   ので、上の `Copy-Item` の元をそのパスに読み替える。
> - mise を使っている場合: .NET 10 を入れただけでは `dotnet` のシムが有効なバージョンを
>   決められず、`dotnet --list-sdks` に .NET 10 SDK が出ないことがある
>   （`mise ls` に `does not have a version set` と出る）。`mise use -g dotnet@10` で
>   既定のバージョンを指定する。

まずコア健全性を確認(macOS と同じ結果になるはず):

```powershell
swift test -Xswiftc -enforce-exclusivity=unchecked  # コアのユニットテスト
swift run BootTester "C:\path\game.d88"     # テキストVRAMダンプ等
```

> **エクスポートに関する注意**: Swift は DLL の `public` な記号を自分で書き出す。
> `Sources/CApi/` の `@_cdecl` 関数は必ず `public` にすること
> (付け忘れてもビルドは通り、P/Invoke が実行時に失敗する)。コアの CI が DLL の
> 書き出し表と `@_cdecl` の一覧を突き合わせている。

コアの確認後は `cd ..\Bubilator88` でリポジトリ直下に戻る。

### 2. AI モデル (ONNX) を用意 — 任意

`git lfs pull` で `models/onnx/*.onnx` を取得済みならスキップ可。自分で生成する場合:

```powershell
pip install torch onnx onnxruntime
python scripts\convert_srvggnet_onnx.py       # models\*.pth → SRVGGNet_x2*.onnx (Fast/Balanced)
python scripts\convert_realesrgan_onnx.py     # RealESRGAN_x2plus.pth を自動DL → RealESRGAN_x2.onnx (Quality)
```

- 出力はすべて `models\onnx\` 直下。3 モデルとも macOS の CoreML 版と**同一重み**で、
  ONNX↔CoreML の出力一致は `scripts\verify_onnx_coreml.py` で検証済(fp16 精度、
  max|diff| < 0.003)。入出力は float[0,1] RGB CHW、正規化(/255)と RGBA8 化はホスト
  (`AiUpscaler.cs`)が行う。
- Fast/Balanced(SRVGGNet)は公開重みが無いため `.pth`・`.onnx` とも LFS 必須。詳細と
  再生成手順は [models/PROVENANCE.md](../models/PROVENANCE.md) を参照（Balanced はコンパイル済 `.mlmodelc` から復元）。
- csproj は Fast / Balanced の 2 モデルだけを出力直下へコピーする。Quality は
  `models-v1` の ONNX asset から任意ダウンロードする。いずれも未準備なら Bicubic フォールバック。

### 3. シェルをビルド & 実行

```powershell
# リポジトリ直下で実行
dotnet run --project windows\Bubilator88.Windows -c Release -r win-x64
```

Windows版は単一起動です。起動済みの場合は既存ウィンドウを手前に出し、最小化中なら
復元します。2回目の起動では新しいエミュレーターを作らず、起動引数（ディスク・オプション）も
反映しません。

実行ファイルでの起動確認（アプリを閉じてから実行）:

```powershell
./scripts/test-windows-single-instance.ps1 -ExePath windows/Bubilator88.Windows/bin/Release/net10.0-windows10.0.22621.0/win-x64/Bubilator88.exe
```

> **ランタイム依存**: `Bubilator88C.dll` は Swift ランタイム DLL(`swiftCore.dll` 等)に依存する。
> 開発機では `...\Swift\Runtimes\6.3.2\usr\bin` が PATH 上なので `dotnet run` で解決するが、
> 単体配布する場合は同 bin の DLL 群を exe の隣に同梱する必要がある(手動 `dotnet run` では
> 未同梱のまま。配布パッケージは後述の `build-windows-package.ps1` が自動でバンドルする)。
>
> **DLL 配置**: `None Include="native\..."` を `<Link>Bubilator88C.dll</Link>` で**出力直下**に
> 置かないと P/Invoke が `ERROR_MOD_NOT_FOUND (0x8007007E)` で落ちる(native\ サブフォルダは
> 探索対象外)。Fast / Balanced の ONNX モデルも出力直下へ Link コピーされる。

> **アプリアイコン**: `Assets\AppIcon.ico` は `..\..\docs\AppIcon.png` から生成したマルチ
> 解像度 ico (16〜256px)。`<ApplicationIcon>` で exe の Win32 リソースに焼き込まれる
> (エクスプローラ/タスクバー/ショートカットの表示に使われる)が、unpackaged WinUI3 では
> それだけではタイトルバーアイコンにならないため、`MainWindow` コンストラクタで
> `AppWindow.SetIcon(...)` を明示的に呼んで同じ ico を渡している。元画像を差し替えたら
> 再生成すること:
> ```powershell
> pwsh scripts\convert-png-to-ico.ps1 -SourcePng docs\AppIcon.png -OutputIco windows\Bubilator88.Windows\Assets\AppIcon.ico
> ```

### 4. シェルの単体テスト

```powershell
dotnet test windows\Bubilator88.Windows.Tests\Bubilator88.Windows.Tests.csproj
```

> self-contained な WinUI exe を ProjectReference するとテストホストに WinUI ランタイムが
> 載って失敗するため、テストプロジェクトは UI 非依存の純ロジックファイル
> （`KeyMapping.cs` / `PixelMath.cs` / `AutomationHTTPServer.cs` 等）を**ソースリンク**してヘッドレスに検証する。
> 対象を増やすときは `.csproj` の `<Compile Include=…>` に純ロジックファイルを足す。

## 配布パッケージ

```powershell
pwsh scripts\build-windows-package.ps1 -Version 1.2.3
```

コア DLL をビルドし、Fast / Balanced モデル (Git LFS) を確認してから、シェルを
**NativeAOT** (`-p:PublishAot=true`) で発行して ZIP と Inno Setup のインストーラーにする。
両者の中身は同じ発行フォルダ。.NET 10 と Windows App SDK
**2.5.1** のランタイムは含まれる (self-contained) ので、利用者側での別途インストールは不要。
必要な Swift DLL も同梱し、実機由来のROMと任意ダウンロードの Quality モデルは含まない。
代替漢字ROM（ライセンス文書を含む）と代替リズム音は同梱する。

| 配布物 | 内容 |
| --- | --- |
| `Bubilator88-Windows-x64-<Version>-Setup.exe` | ユーザー単位のインストーラー (管理者権限不要)。`%LOCALAPPDATA%\Programs\Bubilator88\` に入れ、スタートメニューとアンインストール情報を登録する |
| `Bubilator88-Windows-x64-<Version>.zip` | `Bubilator88.exe` と依存ファイルを収めたフォルダ配布。展開して `Bubilator88.exe` を実行する |

[Visual C++ 再頒布可能パッケージ (x64)](https://aka.ms/vc14/vc_redist.x64.exe)
が必要。通常すでに入っているPCでは追加作業は不要。インストーラーは見つからないときに
ダウンロードページを案内する (インストールには管理者権限が要るため、自動では入れない)。
ZIP 版では `Bubilator88.exe` のファイル名は変えずに使う (EXE 自体を別名へ変えると、unpackaged WinUI の
起動に失敗する)。ZIP の名前変更とは区別する。`Bubilator88C.dll` や `swiftCore.dll` は
EXE と同じフォルダに置いたままにする。ROM (`N88.ROM` 等) はどちらの配布物でも
`%LOCALAPPDATA%\Bubilator88\` に配置する。

### インストーラー

`windows/installer/Bubilator88.iss`。ISCC (Inno Setup 7 / 6) があれば配布スクリプトが
ZIP の後に作る。無ければ警告して省略する (`-SkipInstaller` で明示的に省略、
`-RequireInstaller` で無いときにエラー)。CI とリリースは Chocolatey で Inno Setup を入れ、
`scripts/test-windows-installer.ps1` でインストール → 起動 → 上書き更新 → アンインストール
をサイレントに検証する。手元で試すときは、既にインストールしてある環境だとテストの
アンインストールで本来の登録まで消えるため、スクリプトは `-Force` 無しでは止まる。

- **権限**: `PrivilegesRequired=lowest`。書き込むのは `%LOCALAPPDATA%\Programs\Bubilator88\`
  と HKCU だけ。インストール先は固定 (ディレクトリ選択ページなし)。
- **ユーザーデータ**: ROM・設定・セーブ・変更済みディスク・ダウンロードしたモデルは
  ZIP 版と同じ `%LOCALAPPDATA%\Bubilator88\` を共有する。アンインストール時は確認して
  既定では残す (サイレント時は常に残す)。
- **上書き更新**: 新しいファイルを置く前に旧版のファイルを消す (アンインストーラー
  `unins*` は除く)。prune リストや Swift の依存 DLL が版ごとに変わるので、旧版の DLL を
  残さないため。起動中のアプリは Restart Manager で閉じる。
- **関連付け**: `.d88` / `.d77` の「プログラムから開く」は常に登録し、既定アプリにする
  のは任意タスク (既定オフ)。
- **AppId** (`{2A9087B8-904C-46AF-BFAF-54A8FAC949D0}`) は変えない。更新とアンインストール
  情報がこれで結び付いている。`test-windows-installer.ps1` も同じ値を持つ。
- インストーラーは未署名なので、SmartScreen の警告が出る。

### ビルドの前提

- NativeAOT のリンクに **MSVC (Visual Studio の「C++ によるデスクトップ開発」)** が必要。
  ILC は `vswhere.exe` でこれを探すので、スクリプトは Visual Studio Installer のフォルダを
  PATH に足す。単体の `dotnet publish` を直接実行するときは自分で PATH に足すこと。
- `Bubilator88.Windows.csproj` の既定は通常ビルド (JIT)。AOT になるのは
  `-p:PublishAot=true` を付けた発行だけ (配布スクリプトが付ける)。開発中の `dotnet build` /
  デバッグ実行は従来どおり。
- NativeAOT ではリフレクション型の `System.Text.Json`、`[ComImport]` による古典 COM
  マーシャリング、COM ラッパーに頼るライブラリは使えない。JSON は
  `JsonContexts.cs` などのソース生成コンテキストを使い、COM は vtable を直接呼ぶか
  WinRT の API を使う。`WinRT` を実装するクラスは `partial` にする。発行時の
  IL2026 / IL3050 警告は実行時に壊れる箇所の目印として扱う。

開発用に作り直す場合:

```powershell
pwsh scripts\build-windows-package.ps1 -Version 0.0.0-local -SkipCoreBuild
```

`-SkipCoreBuild` は `windows\Bubilator88.Windows\native\Bubilator88C.dll` が
既にある場合に使う。コアもビルドし直す場合は外す。

スクリプトは依存 Swift DLL の選別、未使用ファイルの削除、起動スモークテスト、ZIP と
SHA-256 の算出も行う。主なオプション: `-SkipCoreBuild` (既存 DLL を使い回す)、
`-RunCoreTests`、`-SwiftRuntimeBin`、`-SkipSmokeTest` (GUI を起動できない環境向け)。
CI (`ci-windows.yml`) もこのスクリプトで同じ NativeAOT ビルドとスモークテストを実行するので、
AOT で壊れる変更は PR の時点で検出される。リリースワークフローは ZIP を 1 つ添付する。

## AIツールからの操作（MCP）

Settings → General → **AI Control (MCP)** の **Allow control from AI tools** を有効にする。
既定の接続先は `http://127.0.0.1:18801/mcp`。ポートは変更可能。
クライアントを選び、表示された登録コマンドまたは設定をコピーする。
macOS版と同じ8種類の登録形式を用意し、コマンドはPowerShell用に1行で表示する。
トークンは初回に生成し、ほかの設定と同じ `%LOCALAPPDATA%\Bubilator88\settings.json`
に保存する。登録内容にはトークンが含まれる。

MCPプロトコルとツールはCoreの共通実装を使う。Windows側はHTTP通信とアプリ操作を担当し、
`b88_mcp_app_session_create` の型付きアプリ用ホストからCコールバックで呼ばれる。
要求・応答のJSON-RPCをC#で解析・補正することはない。責務分担、スレッド境界、検証方法は
[MCP.md](MCP.md) を参照。

保存・復元・マウントは通常UIとMCPで同じアプリ操作を使う。セーブ状態はmacOS版と同じ
`AMTA`／`THMB` 内蔵の単一 `.b88s` に統一し、原子的に置換する。旧Windows版の
サイドカーファイルは読み込み互換を残す。

**依存関係:** 型付きMCPセッションAPIを含むCore 1.11.0以降が必要。
WindowsのCIと配布ビルドは、macOS版と同じ `Package.resolved` のCoreリビジョンを使用する。
既存の `b88_mcp_handle` / `b88_mcp_reply`
のシグネチャとヘッドレス動作は維持する。

MCP では共通コアが提供する画面・テキスト・メモリの確認、入力、デバッグ、記録等の
ツールも使えるため、通常メニューの未対応一覧と MCP のツール一覧は一致しません。
MCP が使えることは、Windows に対応する設定画面や録画・スクリプト UI があることを意味しません。

## マウス入力

**Emulator → Settings → Mouse** で **Enable Mouse Input** をオンにします（初期状態はオフ）。
PC-8872 に対応するソフトでは **Bus Mouse (PC-8872)** を選びます。
マウスの動きをジョイスティックの方向入力として使う場合は **Joystick (mouse-as-joystick)** を選びます。
**Sensitivity** で感度を調整できます。起動時にマウスの有無を判定するソフトは、有効にしてから起動し直してください。

エミュレーション画面を左クリックするとマウスを捕捉します。捕捉中は Windows のカーソルが消え、
ステータスバーの音量の左にマウスアイコンが表示されます。**Shift+Esc** を押すか、
別のウィンドウに切り替えると解除します。再び捕捉するには画面を左クリックします。

## 空ディスクの作成

Disk → **Create Blank Disk…**（Ctrl+Shift+N）から、容量と初期化方法を選び、
保存先を指定する。既定は macOS 版と同じ **2DD (640 KB)**、
**Initialize as N88-BASIC disk** 有効。2D (320 KB) / 2DD (640 KB) / 2HD (1.2 MB) を選択できる。
初期化を無効にした場合は、アプリケーション側でフォーマットして使う。

作成した D88 は最初の空きドライブへマウントする。両方が使用中なら Drive 1 へ入れ替える。
既存ディスクの変更は通常の交換処理で保存し、自動リセットは行わない。
マウント中のファイル自身を保存先に指定した場合は上書きを拒否するため、別名で保存するか、
先にそのディスクを取り出す。

保存後のマウントだけが失敗した場合は、作成済みファイルの保存先とマウント失敗を分けて通知する。
保存した D88 は残るので、問題を解消してから Disk メニューで開くことができる。

ディスク構造は共通コアから生成した圧縮テンプレートを使用する。
開発者向けの生成・検証手順は [Shared/BlankDisks/README.md](../Shared/BlankDisks/README.md) を参照。

## ディスクの自動書き戻し

ゲーム内のセーブや BASIC の `SAVE` などでディスクへ書き込むと、マウント元の
D88 / D77 ファイルへ自動で反映する。macOS 版と同様に、最後の書込みから **100ms**
待ってから保存し、連続した書込みの途中では保存しない。
複数イメージを含むファイルは対象イメージだけを差し替え、他のイメージを保持する。
Drive 1&2 が同じファイルの異なるイメージを使う場合も、両方の変更を保存する。

取出し・別ディスクのマウント・イメージ切替・セーブステート読込・通常のアプリ終了時は、
待機中の変更を即時保存する。メニューと MCP は同じ処理を使用する。
タイマーは画面表示から独立しており、一時停止や最小化で保存待ちを取りこぼさない。
ライトプロテクトされたディスクへの書込みは、通常どおりコアが拒否する。

ファイルの置換は一時ファイル経由で行う。元ファイルへの保存に失敗した場合は、
再試行できるよう変更済み状態を戻し、対象イメージを回復用の単独 D88 として
`%LOCALAPPDATA%\Bubilator88\ModifiedDisks\` に保存して通知する。
保存先の情報がない場合も回復用 D88 を使用する。
元の複数イメージファイルが削除されている場合は、イメージ番号がずれないよう
元ファイルを単独イメージで作り直さず、回復用 D88 に保存する。
回復用ファイルにも保存できない場合は、取出し・置換・終了を中止してメモリ上の変更を保持する。

## 保存先と注意点

| 保存するもの | 場所 |
| --- | --- |
| 実機 ROM・任意のリズム WAV | `%LOCALAPPDATA%\Bubilator88\` |
| 設定・MCP トークン | `%LOCALAPPDATA%\Bubilator88\settings.json` |
| 回復用ディスク | `%LOCALAPPDATA%\Bubilator88\ModifiedDisks\` |
| セーブステート | `%LOCALAPPDATA%\Bubilator88\SaveStates\` |
| ダウンロードした Quality モデル | `%LOCALAPPDATA%\Bubilator88\DownloadedModels\` |
| スクリーンショット | 既定は Windows の「ピクチャ」。Settings → General で変更可能 |
| 録音（音声 / VGM） | 既定は Windows の「ミュージック」。Settings → General で変更可能 |

ディスクの内容は自動で書き戻す。CPU・メモリ等も含めて同じ場面から再開するには、
別途クイック保存またはスロット保存を行う。
配布サイズの測定や旧 SDK の起動問題の調査記録は [PACKAGING_NOTES.md](PACKAGING_NOTES.md) にまとめています。
