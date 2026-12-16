#Requires -Version 7.0
<#
.SYNOPSIS
    Bubilator88 の Inno Setup インストーラーを、サイレントで
    インストール → 起動 → 上書き更新 → アンインストール して検証する。

.DESCRIPTION
    build-windows-package.ps1 が作る *-Setup.exe を対象にする。確認すること:

    1. 指定フォルダへのサイレントインストール (関連付けタスク付き) が成功し、
       Bubilator88.exe・アンインストーラー・HKCU のアンインストール情報・
       ProgID / .d88 の関連付けができること
    2. インストールした EXE が起動して生存し続けること
    3. 上書き更新で、旧版にしか無いファイルが消え (RemovePreviousFiles)、
       アンインストーラーは残ること
    4. サイレントアンインストールで、アプリと HKCU の登録が消え、
       ユーザーデータフォルダ (%LOCALAPPDATA%\Bubilator88) は残ること

    アンインストール情報と関連付けは AppId 単位で HKCU に 1 つしか無いため、
    既にインストール済みの環境では -Force を付けない限り実行しない
    (テストの最後のアンインストールで、本来のインストールの登録まで消えるため)。

.PARAMETER InstallerPath
    検証するインストーラー (*-Setup.exe)。

.PARAMETER InstallDir
    インストール先。省略時は一時フォルダ。

.PARAMETER SkipLaunch
    インストールした EXE の起動確認を省く。

.PARAMETER Force
    既存のインストールがあっても実行する。

.EXAMPLE
    pwsh scripts/test-windows-installer.ps1 dist\Bubilator88-Windows-x64-1.2.3-Setup.exe
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$InstallerPath,
    [string]$InstallDir,
    [switch]$SkipLaunch,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

# windows/installer/Bubilator88.iss の AppId と揃えること。
$AppId = '{2A9087B8-904C-46AF-BFAF-54A8FAC949D0}'
$UninstallKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\${AppId}_is1"
$ProgIdKey = 'HKCU:\Software\Classes\Bubilator88.DiskImage'
$D88Key = 'HKCU:\Software\Classes\.d88'
$ExeName = 'Bubilator88.exe'
$UserDataDir = Join-Path $env:LOCALAPPDATA 'Bubilator88'

function Step {
    param([string]$Message)
    Write-Host "==> $Message" -ForegroundColor Cyan
}

function Assert {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "インストーラー検証失敗: $Message" }
}

$InstallerPath = (Resolve-Path $InstallerPath).Path
if (-not $InstallDir) {
    $InstallDir = Join-Path ([IO.Path]::GetTempPath()) "Bubilator88-installer-test-$([Guid]::NewGuid().ToString('N').Substring(0, 8))"
}
$logDir = Join-Path ([IO.Path]::GetTempPath()) 'Bubilator88-installer-logs'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null

if ((Test-Path $UninstallKey) -and -not $Force) {
    $existing = (Get-ItemProperty $UninstallKey).InstallLocation
    throw "Bubilator88 が既にインストールされています ($existing)。この検証は最後にアンインストールするため、続けるなら -Force を付けてください。"
}

$userDataExisted = Test-Path $UserDataDir

function Invoke-Installer {
    param([string]$LogName)
    $log = Join-Path $logDir $LogName
    $installerArgs = @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/TASKS=associate', "/DIR=`"$InstallDir`"", "/LOG=`"$log`"")
    $p = Start-Process -FilePath $InstallerPath -ArgumentList $installerArgs -Wait -PassThru
    if ($p.ExitCode -ne 0) {
        if (Test-Path $log) { Get-Content $log -Tail 40 | Write-Host }
        throw "インストーラーが exit $($p.ExitCode) で失敗しました (ログ: $log)。"
    }
}

# ---------------------------------------------------------------------------
# 1. インストール
# ---------------------------------------------------------------------------
Step "サイレントインストール: $InstallDir"
Invoke-Installer -LogName 'install.log'

$exePath = Join-Path $InstallDir $ExeName
Assert (Test-Path $exePath) "$ExeName がありません。"
Assert (Test-Path (Join-Path $InstallDir 'unins000.exe')) 'アンインストーラーがありません。'
Assert (Test-Path (Join-Path $InstallDir 'Bubilator88C.dll')) 'コア DLL がありません。'
Assert (Test-Path $UninstallKey) 'HKCU にアンインストール情報がありません (per-user インストールになっていない可能性)。'
$uninstallInfo = Get-ItemProperty $UninstallKey
Write-Host "    DisplayName=$($uninstallInfo.DisplayName) DisplayVersion=$($uninstallInfo.DisplayVersion)"
Assert (Test-Path $ProgIdKey) 'ProgID Bubilator88.DiskImage がありません。'
$command = (Get-Item "$ProgIdKey\shell\open\command").GetValue('')
Assert ($command -like "*$exePath*") "open コマンドがインストール先を指していません: $command"
Assert ((Get-Item $D88Key).GetValue('') -eq 'Bubilator88.DiskImage') '.d88 の関連付けタスクが反映されていません。'

# ---------------------------------------------------------------------------
# 2. 起動確認
# ---------------------------------------------------------------------------
if (-not $SkipLaunch) {
    Step 'インストールした EXE の起動確認'
    $app = Start-Process -FilePath $exePath -PassThru
    Start-Sleep -Seconds 10
    $alive = -not $app.HasExited
    $exitCode = if ($alive) { $null } else { $app.ExitCode }
    Stop-Process -Id $app.Id -Force -ErrorAction SilentlyContinue
    Assert $alive "起動直後に終了しました (exit $exitCode)。"
    Write-Host '    10 秒間生存を確認'
}

# ---------------------------------------------------------------------------
# 3. 上書き更新 (旧版の残骸が消えること)
# ---------------------------------------------------------------------------
Step '上書き更新'
$stale = Join-Path $InstallDir 'stale-from-old-version.dll'
$staleDir = Join-Path $InstallDir 'stale-dir'
Set-Content -Path $stale -Value 'stale'
New-Item -ItemType Directory -Force -Path $staleDir | Out-Null
Set-Content -Path (Join-Path $staleDir 'old.txt') -Value 'stale'
Invoke-Installer -LogName 'upgrade.log'
Assert (-not (Test-Path $stale)) '旧版のファイルが上書き更新後も残っています。'
Assert (-not (Test-Path $staleDir)) '旧版のフォルダが上書き更新後も残っています。'
Assert (Test-Path $exePath) "上書き更新後に $ExeName がありません。"
Assert (Test-Path (Join-Path $InstallDir 'unins000.exe')) '上書き更新でアンインストーラーが消えました。'

# ---------------------------------------------------------------------------
# 4. アンインストール
# ---------------------------------------------------------------------------
Step 'サイレントアンインストール'
$uninstaller = Join-Path $InstallDir 'unins000.exe'
$uninstallLog = Join-Path $logDir 'uninstall.log'
# Start-Process は配列を空白で連結するだけなので、パスは自分で引用符で囲む。
# アンインストーラーは自身を一時フォルダへ複製して起動し直すため、-Wait では
# 完了を待てない。登録と EXE が消えるまでポーリングする。
Start-Process -FilePath $uninstaller -ArgumentList @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=`"$uninstallLog`"") -Wait
$deadline = (Get-Date).AddSeconds(60)
while ((Get-Date) -lt $deadline -and ((Test-Path $UninstallKey) -or (Test-Path $exePath))) {
    Start-Sleep -Milliseconds 500
}
Assert (-not (Test-Path $UninstallKey)) 'アンインストール後もアンインストール情報が残っています。'
Assert (-not (Test-Path $exePath)) "アンインストール後も $ExeName が残っています。"
Assert (-not (Test-Path $ProgIdKey)) 'アンインストール後も ProgID が残っています。'
$d88Default = if (Test-Path $D88Key) { (Get-Item $D88Key).GetValue('') } else { $null }
Assert ($d88Default -ne 'Bubilator88.DiskImage') 'アンインストール後も .d88 が Bubilator88 に関連付いています。'
$openWith = "$D88Key\OpenWithProgids"
if (Test-Path $openWith) {
    Assert ($null -eq (Get-Item $openWith).GetValue('Bubilator88.DiskImage')) 'アンインストール後も .d88 の「プログラムから開く」に残っています。'
    Assert ((Get-Item $openWith).ValueCount -gt 0 -or (Get-Item $openWith).SubKeyCount -gt 0) 'アンインストール後に空の .d88\OpenWithProgids キーが残っています。'
}
if ($userDataExisted) {
    Assert (Test-Path $UserDataDir) "サイレントアンインストールでユーザーデータ ($UserDataDir) が消えました。"
}

if (Test-Path $InstallDir) { Remove-Item -Recurse -Force $InstallDir -ErrorAction SilentlyContinue }

Step '完了: インストーラー検証に成功'
