# Windows 版の配布パッケージ

NativeAOT でビルドした 1 つのフォルダを、ZIP とインストーラーの両方にします。
.NET、Windows App SDK、必要な Swift DLL は同梱するので、利用者が別に入れるのは Visual C++ 再頒布可能パッケージだけです。
CI も同じスクリプトを使うので、AOT で壊れる変更は `main` への PR の時点で見つかります。

```powershell
pwsh scripts\build-windows-package.ps1 -Version 1.2.3
```

| オプション | 動作 |
| --- | --- |
| `-SkipCoreBuild` | `native\` にあるコア DLL を使い回す |
| `-RunCoreTests` | コアのテストも実行する |
| `-SkipSmokeTest` | 起動確認を省く（GUI を起動できない環境向け） |
| `-SkipInstaller` / `-RequireInstaller` | インストーラーを作らない / Inno Setup がなければエラーにする |
| `-SwiftRuntimeBin` | Swift ランタイムの場所を指定する |

配布物には、Fast / Balanced の AI モデル、代替漢字 ROM、代替リズム音が入ります。実機の ROM と Quality モデルは入りません。

## NativeAOT

- リンクに MSVC（Visual Studio の「C++ によるデスクトップ開発」）が必要です。スクリプトは `vswhere.exe` のフォルダを PATH に足します。`dotnet publish` を直接実行するときは、自分で足します。
- AOT になるのは `-p:PublishAot=true` を付けた発行だけです。`dotnet build` とデバッグ実行は JIT のままです。
- リフレクション型の `System.Text.Json` と `[ComImport]` は使えません。JSON は `JsonContexts.cs` のソース生成コンテキスト、COM は vtable の直接呼び出しか WinRT の API を使います。WinRT を実装するクラスは `partial` にします。
- 発行時の IL2026 / IL3050 警告は、実行時に壊れる箇所を示します。無視しないでください。

## 同梱するファイルの選別

- **Swift DLL:** `Bubilator88C.dll` のインポートを `llvm-objdump` でたどり、依存する DLL だけを入れます。
- **不要なファイル:** シンボルと、使っていない Windows App SDK の機能を消します。.NET や Windows App SDK を上げたら、`$pruneFiles` と `$guardedPruneGroups` を見直してください。
- **使用箇所の確認:** Windows App SDK の機能は、使った瞬間に初めて DLL が読まれます。消しすぎても起動確認では見つからないので、スクリプトがソースを検索し、使った形跡のある機能（WebView2、通知など）は消さずに警告します。
- **`WinUIEdit.dll`** は消しません。`TextBox` を表示した瞬間に必要になります。

## インストーラー

`windows/installer/Bubilator88.iss` を、Inno Setup 7 か 6 でビルドします。CI とリリースは `scripts/test-windows-installer.ps1` で、インストール、起動、上書き更新、アンインストールを確かめます。
**手元で実行すると、最後のアンインストールで普段使っている Bubilator88 の登録も消えます。** インストール済みの環境では、`-Force` を付けない限り止まります。

- **権限:** 管理者権限は使いません。書き込むのは `%LOCALAPPDATA%\Programs\Bubilator88\`（固定）と HKCU だけです。
- **ユーザーデータ:** ZIP 版と同じ `%LOCALAPPDATA%\Bubilator88\` を使います。アンインストール時は確認し、既定では残します。サイレント時は常に残します。
- **上書き更新:** 先に旧版のファイルを消します。同梱する DLL は版ごとに変わるためです。起動中のアプリは Restart Manager で閉じます。
- **関連付け:** `.d88` / `.d77` の「プログラムから開く」に登録します。既定のアプリにするかは選択式で、初期状態はオフです。
- **AppId**（`{2A9087B8-904C-46AF-BFAF-54A8FAC949D0}`）は変えません。更新とアンインストールの情報がこれに結び付いています。`test-windows-installer.ps1` も同じ値を持ちます。

## 採用しなかった配布方法

| 案 | 却下理由 |
| --- | --- |
| 単一 EXE | 初回に一時フォルダへ展開する方式で、容量は減らない。Windows App SDK 1.6 では起動もしなかった（`0x80040111`。2.5.1 では起動する） |
| 共有ランタイム版 | ZIP は 53.9 MiB と小さい（単一 EXE 版は 138.8 MiB）が、利用者がランタイムを別に入れる必要がある |

`Bubilator88.exe` の名前を変えると、起動直後に `0xC000027B` で終了します（[WindowsAppSDK#6248](https://github.com/microsoft/WindowsAppSDK/issues/6248)）。
