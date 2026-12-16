; Bubilator88 Windows per-user installer (Inno Setup 6.x / 7.x).
;
; Wraps the same NativeAOT publish folder that goes into the ZIP, so the ZIP and
; the installer always carry identical files. Built by
; scripts/build-windows-package.ps1, which passes the defines below.
;
; Per-user only (PrivilegesRequired=lowest): installs to
; %LOCALAPPDATA%\Programs\Bubilator88 and writes only to HKCU. User data
; (ROMs, settings, save states, modified disks, downloaded models) lives in
; %LOCALAPPDATA%\Bubilator88 and is shared with the ZIP build; uninstalling
; keeps it unless the user explicitly agrees to delete it.

#ifndef AppVersion
  #define AppVersion "0.0.0-dev"
#endif
#ifndef AppVersionNumeric
  #define AppVersionNumeric "0.0.0"
#endif
#ifndef SourceDir
  #error SourceDir (the publish folder) must be defined with /DSourceDir=...
#endif
#ifndef OutputDir
  #define OutputDir "."
#endif
#ifndef OutputBaseFilename
  #define OutputBaseFilename "Bubilator88-Windows-x64-" + AppVersion + "-Setup"
#endif

#define AppName "Bubilator88"
#define AppExeName "Bubilator88.exe"
#define AppURL "https://github.com/bubio/Bubilator88"
#define VCRedistURL "https://aka.ms/vc14/vc_redist.x64.exe"

[Setup]
; Never change AppId: it ties upgrades and the uninstall entry together.
AppId={{2A9087B8-904C-46AF-BFAF-54A8FAC949D0}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher=bubio
AppPublisherURL={#AppURL}
AppSupportURL={#AppURL}/issues
AppUpdatesURL={#AppURL}/releases
VersionInfoVersion={#AppVersionNumeric}
VersionInfoProductVersion={#AppVersionNumeric}
VersionInfoProductTextVersion={#AppVersion}

PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763

; With PrivilegesRequired=lowest, {autopf} is %LOCALAPPDATA%\Programs.
DefaultDirName={autopf}\{#AppName}
; The folder is fixed: the pre-install cleanup below empties it on upgrades.
DisableDirPage=yes
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes

SetupIconFile=..\Bubilator88.Windows\Assets\AppIcon.ico
UninstallDisplayIcon={app}\{#AppExeName}
UninstallDisplayName={#AppName}
WizardStyle=modern
ShowLanguageDialog=auto

OutputDir={#OutputDir}
OutputBaseFilename={#OutputBaseFilename}
Compression=lzma2/ultra64
SolidCompression=yes
LZMAUseSeparateProcess=yes

; Running copies are closed through the Restart Manager before files are replaced.
CloseApplications=yes
RestartApplications=no
ChangesAssociations=yes

[Languages]
Name: "japanese"; MessagesFile: "compiler:Languages\Japanese.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[CustomMessages]
japanese.AssociateTask=ディスクイメージ (.d88 / .d77) を Bubilator88 に関連付ける
english.AssociateTask=Associate disk images (.d88 / .d77) with Bubilator88
japanese.FileAssocGroup=ファイルの関連付け:
english.FileAssocGroup=File associations:
japanese.DiskImageType=PC-8801 ディスクイメージ
english.DiskImageType=PC-8801 Disk Image
japanese.VCRedistMissing=Visual C++ 再頒布可能パッケージ (x64) が見つかりません。Bubilator88 の起動に必要です。%n%nインストールには管理者権限が必要です。Microsoft のダウンロードページを今開きますか?%n%nBubilator88 のインストールはこのまま続行します。
english.VCRedistMissing=The Visual C++ Redistributable (x64) was not found. Bubilator88 needs it to start.%n%nInstalling it requires administrator rights. Open Microsoft's download page now?%n%nSetup will continue installing Bubilator88 either way.
japanese.DataDirConflict=インストール先がユーザーデータのフォルダ (%LOCALAPPDATA%\Bubilator88) と同じです。別のフォルダを指定してください。
english.DataDirConflict=The installation folder is the user data folder (%LOCALAPPDATA%\Bubilator88). Choose another folder.
japanese.DeleteUserData=ユーザーデータ (ROM・設定・セーブ・変更済みディスク・ダウンロードした AI モデル) も削除しますか?%n%n%1%n%nZIP 版を使い続ける場合は「いいえ」を選んでください。
english.DeleteUserData=Also delete your user data (ROMs, settings, save states, modified disks, downloaded AI models)?%n%n%1%n%nChoose No if you keep using the ZIP build.

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked
Name: "associate"; Description: "{cm:AssociateTask}"; GroupDescription: "{cm:FileAssocGroup}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExeName}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExeName}"; Tasks: desktopicon

[Registry]
; The ProgID and "Open with" entries are always registered; they take nothing
; over. Making Bubilator88 the default handler is the optional task.
Root: HKA; Subkey: "Software\Classes\Bubilator88.DiskImage"; ValueType: string; ValueName: ""; ValueData: "{cm:DiskImageType}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Bubilator88.DiskImage\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: """{app}\{#AppExeName}"",0"
Root: HKA; Subkey: "Software\Classes\Bubilator88.DiskImage\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#AppExeName}"" ""%1"""
Root: HKA; Subkey: "Software\Classes\Applications\{#AppExeName}"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "{#AppName}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Applications\{#AppExeName}\SupportedTypes"; ValueType: string; ValueName: ".d88"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\Applications\{#AppExeName}\SupportedTypes"; ValueType: string; ValueName: ".d77"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\Applications\{#AppExeName}\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#AppExeName}"" ""%1"""
; Uninstall walks these entries in reverse, so the extension keys come first:
; they are removed last, and only if nothing else (another app's ProgID, a
; default handler) is left in them.
Root: HKA; Subkey: "Software\Classes\.d88"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.d77"; Flags: uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.d88\OpenWithProgids"; ValueType: string; ValueName: "Bubilator88.DiskImage"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.d77\OpenWithProgids"; ValueType: string; ValueName: "Bubilator88.DiskImage"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\.d88"; ValueType: string; ValueName: ""; ValueData: "Bubilator88.DiskImage"; Flags: uninsdeletevalue; Tasks: associate
Root: HKA; Subkey: "Software\Classes\.d77"; ValueType: string; ValueName: ""; ValueData: "Bubilator88.DiskImage"; Flags: uninsdeletevalue; Tasks: associate

[Run]
Filename: "{app}\{#AppExeName}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent

[Code]
const
  VCRuntimeKey = 'SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64';

function UserDataDir: String;
begin
  Result := ExpandConstant('{localappdata}\{#AppName}');
end;

function IsVCRedistInstalled: Boolean;
var
  Installed: Cardinal;
begin
  Result :=
    (RegQueryDWordValue(HKLM64, VCRuntimeKey, 'Installed', Installed) and (Installed = 1)) or
    (RegQueryDWordValue(HKLM32, VCRuntimeKey, 'Installed', Installed) and (Installed = 1)) or
    FileExists(ExpandConstant('{sys}\vcruntime140_1.dll'));
end;

function InitializeSetup: Boolean;
var
  ErrorCode: Integer;
begin
  Result := True;
  if not IsVCRedistInstalled then
  begin
    if SuppressibleMsgBox(CustomMessage('VCRedistMissing'), mbConfirmation, MB_YESNO, IDNO) = IDYES then
      ShellExec('open', '{#VCRedistURL}', '', '', SW_SHOWNORMAL, ewNoWait, ErrorCode);
  end;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  if CompareText(RemoveBackslashUnlessRoot(ExpandConstant('{app}')), UserDataDir) = 0 then
    Result := CustomMessage('DataDirConflict');
end;

{ Empties the previous installation before the new files go in, so DLLs that a
  newer build no longer ships (the prune list and the Swift dependency closure
  change between releases) do not linger. Only runs when the folder already
  holds Bubilator88.exe, and keeps the uninstaller's own unins* files. }
procedure RemovePreviousFiles;
var
  AppDir, Path: String;
  Rec: TFindRec;
begin
  AppDir := ExpandConstant('{app}');
  if not FileExists(AddBackslash(AppDir) + '{#AppExeName}') then
    Exit;
  if FindFirst(AddBackslash(AppDir) + '*', Rec) then
  try
    repeat
      if (Rec.Name = '.') or (Rec.Name = '..') then
        Continue;
      if CompareText(Copy(Rec.Name, 1, 5), 'unins') = 0 then
        Continue;
      Path := AddBackslash(AppDir) + Rec.Name;
      if (Rec.Attributes and FILE_ATTRIBUTE_DIRECTORY) <> 0 then
        DelTree(Path, True, True, True)
      else
        DeleteFile(Path);
    until not FindNext(Rec);
  finally
    FindClose(Rec);
  end;
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssInstall then
    RemovePreviousFiles;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if (CurUninstallStep = usPostUninstall) and not UninstallSilent and DirExists(UserDataDir) then
  begin
    if MsgBox(FmtMessage(CustomMessage('DeleteUserData'), [UserDataDir]), mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then
      DelTree(UserDataDir, True, True, True);
  end;
end;
