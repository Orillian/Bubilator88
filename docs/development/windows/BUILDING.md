# Windows 版のビルド

コアを Swift で DLL にし、それを使うアプリを .NET でビルドします。
配布物を作るだけなら、[PACKAGING.md](PACKAGING.md) のスクリプトが両方をまとめて実行します。

## 必要なもの

- Swift toolchain for Windows（CI は 6.3.2）と、Visual Studio の「C++ によるデスクトップ開発」
- .NET 10 SDK
- Git LFS。同梱する AI モデル（Fast / Balanced）の取得に使います
- ROM。置き場所は [windows/README.md](../../../windows/README.md#rom) にあります

## チェックアウト

```powershell
git lfs install
git clone https://github.com/bubio/Bubilator88.git
git clone https://github.com/bubio/Bubilator88Core.git   # 同じ階層に置く
cd Bubilator88
git lfs pull
```

- コアを別の場所に置くときは、`BUBILATOR88_CORE_DIR` に設定します（配布スクリプトが見ます）。
- CI とリリースは、`Package.resolved` が固定している revision のコアを使います。
- `git lfs pull` の前は、モデルが約 133 バイトのポインタです。そのままビルドすると壊れたモデルが同梱され、AI フィルターは Bicubic で動きます。

## コア DLL

```powershell
cd ..\Bubilator88Core
swift build -c release --product Bubilator88C -Xswiftc -enforce-exclusivity=unchecked
New-Item -ItemType Directory -Force ..\Bubilator88\windows\Bubilator88.Windows\native | Out-Null
Copy-Item .build\release\Bubilator88C.dll ..\Bubilator88\windows\Bubilator88.Windows\native\
cd ..\Bubilator88
```

| 症状 | 対処 |
| --- | --- |
| `could not find CLI tool 'link'` | Developer PowerShell for VS で実行するか、先に `vcvars64.bat` を通す |
| `unable to load standard library for target 'x86_64-unknown-windows-msvc'` | 環境変数 `SDKROOT` が空。`%LOCALAPPDATA%\Programs\Swift\Platforms\<version>\Windows.platform\Developer\SDKs\Windows.sdk\` を設定し、シェルを開き直す |
| `.build\release` を作れないという警告（Swift 6.4） | DLL を `.build\out\Products\Release-windows-x86_64\` からコピーする |
| mise で入れた .NET 10 が `dotnet --list-sdks` に出ない | `mise use -g dotnet@10` |
| 起動時に DLL の関数が見つからない | コアの `Sources/CApi/` の `@_cdecl` 関数に `public` が付いているか確かめる。付け忘れてもビルドは通る |

## アプリの実行

```powershell
dotnet run --project windows\Bubilator88.Windows -c Release -r win-x64
```

- `Bubilator88C.dll` は Swift ランタイムの DLL に依存します。Swift の `Runtimes\<version>\usr\bin` が PATH にないと起動しません。
- アプリは単一起動です。起動中にもう一度実行すると、既存のウィンドウを前に出すだけです。確認には `scripts/test-windows-single-instance.ps1 -ExePath <exe>` を使います。

## テスト

```powershell
swift test --package-path ..\Bubilator88Core -Xswiftc -enforce-exclusivity=unchecked   # コア
dotnet test windows\Bubilator88.Windows.Tests                                          # アプリ
```

- WinUI の exe を参照するとテストホストが失敗するので、テストは UI に依存しないソースファイルを直接リンクしています。対象を増やすときは、テストの `.csproj` に `<Compile Include=…>` を足します。
- 本物のコア DLL を使うテストは、`B88_MCP_TEST_DLL` を設定しないとスキップされます。手順は [MCP.md](MCP.md#validation) にあります。

## 素材の作り直し

- **AI モデル:** 通常は `git lfs pull` で足ります。作り直すときは `pip install torch onnx onnxruntime` のあと、`scripts\convert_srvggnet_onnx.py`（Fast / Balanced）か `scripts\convert_realesrgan_onnx.py`（Quality）を実行し、`scripts\verify_onnx_coreml.py` で macOS 版と比べます。来歴は [models/PROVENANCE.md](../../../models/PROVENANCE.md) にあります。
- **アプリアイコン:** `docs\AppIcon.png` を変えたら `.ico` も作り直します。

  ```powershell
  pwsh scripts\convert-png-to-ico.ps1 -SourcePng docs\AppIcon.png -OutputIco windows\Bubilator88.Windows\Assets\AppIcon.ico
  ```

- **空ディスクのテンプレート:** [Shared/BlankDisks/README.md](../../../Shared/BlankDisks/README.md) を見てください。

## .NET のバージョン

.NET 10（LTS）を使います。.NET 11 には上げず、次の LTS になる .NET 12（2027 年 11 月の見込み）へ直接移る方針です（2026 年 12 月に判断）。

- **サポート期限が延びない:** .NET 11 は STS で、終了日は .NET 10 と同じ 2028 年 11 月 14 日です（[サポートポリシー](https://dotnet.microsoft.com/platform/support/policy/dotnet-core)）。
- **速くなる見込みが薄い:** 重い処理はコア DLL、ONNX Runtime + DirectML、Direct3D 11 が受け持ち、C# 側は毎フレームの呼び出しが中心です。実測はしていません。
- **古い CPU で動かなくなる:** .NET 11 は x64 の最低要件が [x86-64-v2 に上がります](https://learn.microsoft.com/en-us/dotnet/core/compatibility/jit/11/minimum-hardware-requirements)。
- **配布版の確認をやり直す必要がある:** NativeAOT + WinUI 3 + 自己完結型 Windows App SDK の組み合わせが .NET 11 で正式に動くかは、確認できていません。

次のどれかに当てはまれば、.NET 12 を待たずに見直します。

- .NET 10 で直らない不具合が、.NET 11 で直っている
- Windows App SDK や Vortice などの依存パッケージが .NET 11 を要求する
- 試しに発行して、サイズか起動時間がはっきり改善する

上げるときに変える場所:

- アプリとテストの `.csproj` の `TargetFramework`
- `ci-windows.yml` と `release-windows.yml` の `dotnet-version`
- この文書の .NET SDK のバージョン
- 配布スクリプトの削除対象（[PACKAGING.md](PACKAGING.md#同梱するファイルの選別)）

変えたら、x64 と arm64 の両方で配布物を作り、起動を確かめます。
