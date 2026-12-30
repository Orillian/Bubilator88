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
