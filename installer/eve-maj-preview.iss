#define MyAppName "EVE-Maj Preview"
#define MyAppPublisher "mrmjstc"
#define MyAppURL "https://github.com/mrmjstc/eve-maj-preview"
#define MyAppExeName "eve-maj-preview.exe"
#define BinDir "..\zig-out\bin"
#define AppMutexName "Global\EVE-Maj-Preview-SingleInstance"
; The separate config.exe older versions shipped, which may still be open during an upgrade.
#define LegacyConfigMutexName "Global\EVE-Maj-Preview-ConfigDialog-SingleInstance"
; How long Setup waits for the app to exit after the app's updater starts it (100 ms steps).
#define ExitWaitSteps 300

#ifndef MyAppVersion
  #define MyAppVersion "0.0.0"
#endif
; Windows' numeric version takes no pre-release tag, so a dev build's "1.2.0-dev.3" becomes 1.2.0.0.
#define MyAppNumericVersion Copy(MyAppVersion, 1, Pos("-", MyAppVersion + "-") - 1) + ".0"

[Setup]
AppId={{250B696E-4677-48C1-B75B-F8B810155B6D}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
VersionInfoVersion={#MyAppNumericVersion}
VersionInfoProductName={#MyAppName}
VersionInfoProductTextVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}/releases
DefaultDirName={localappdata}\Programs\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
; Always installs per-user under AppData, never the UAC-protected Program
; Files, since the app reads/writes profiles, settings, and its log next to
; the exe.
PrivilegesRequired=lowest
; Detect the running app (and an old version's config dialog) via their
; single-instance mutexes and prompt to close them, and also let Setup
; auto-close anything still holding a lock on the files it's about to
; overwrite (Restart Manager).
AppMutex={#AppMutexName},{#LegacyConfigMutexName}
CloseApplications=yes
RestartApplications=no
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\dist
OutputBaseFilename=eve-maj-preview-v{#MyAppVersion}-windows-x64-setup
SetupIconFile=..\src\assets\icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
LicenseFile=..\LICENSE
; Shown after the license, so what the app sends online is read before installing.
InfoBeforeFile=..\PRIVACY.md

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"
; Offered only on a fresh install, so an update never overrides what was chosen in the app.
Name: "checkforupdates"; Description: "Check for updates at startup"; GroupDescription: "Updates (you can change these later in General settings):"; Flags: unchecked checkablealone; Check: IsFreshInstall
Name: "checkforupdates\autoupdate"; Description: "Install updates automatically"; Flags: unchecked dontinheritcheck; Check: IsFreshInstall

[Files]
Source: "{#BinDir}\{#MyAppExeName}"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\licenses\*"; DestDir: "{app}\licenses"; Flags: ignoreversion
Source: "..\sounds\*"; DestDir: "{app}\sounds"; Flags: ignoreversion
Source: "..\README.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\PRIVACY.md"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"
Name: "{group}\{#MyAppName} Configuration"; Filename: "{app}\{#MyAppExeName}"; Parameters: "--config"; WorkingDir: "{app}"
Name: "{group}\Uninstall {#MyAppName}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"; Description: "Launch {#MyAppName}"; Flags: nowait postinstall skipifsilent
Filename: "{app}\{#MyAppExeName}"; Parameters: "--config"; WorkingDir: "{app}"; Description: "Open the configuration window"; Flags: nowait postinstall skipifsilent unchecked
; The app's updater runs Setup silently with /relaunch=1, then exits, and expects to be started again; --after-update stops it reinstalling at once.
Filename: "{app}\{#MyAppExeName}"; Parameters: "--after-update"; WorkingDir: "{app}"; Flags: nowait; Check: ShouldRelaunch

[InstallDelete]
; Older versions shipped the configuration window as a separate exe.
Type: files; Name: "{app}\config.exe"
; Older versions installed licenses next to the exe.
Type: files; Name: "{app}\LICENSE"
Type: files; Name: "{app}\WebView2Loader-LICENSE.txt"
Type: files; Name: "{app}\CascadiaCode-LICENSE.txt"
Type: files; Name: "{app}\webui-LICENSE.txt"
; Older versions used webui, which needed WebView2Loader.dll.
Type: files; Name: "{app}\WebView2Loader.dll"
Type: files; Name: "{app}\licenses\WebView2Loader-LICENSE.txt"
Type: files; Name: "{app}\licenses\webui-LICENSE.txt"
; Older versions drew the configuration window with webview and WebView2.
Type: files; Name: "{app}\licenses\webview-LICENSE.txt"
Type: files; Name: "{app}\licenses\WebView2-LICENSE.txt"

[UninstallDelete]
; What the app's updater leaves until the app next starts.
Type: filesandordirs; Name: "{app}\update"
Type: files; Name: "{app}\{#MyAppExeName}.old"

[Code]
var
  ShouldDeleteUserFiles: Boolean;
// The app's updater starts Setup and then exits; a silent Setup that found the app
// still running would answer its own "close it" prompt with Cancel and quit, so wait.
// Runs before Setup's AppMutex check.
function InitializeSetup(): Boolean;
var
  Steps: Integer;
begin
  Steps := 0;
  while WizardSilent and CheckForMutexes('{#AppMutexName}') and (Steps < {#ExitWaitSteps}) do
  begin
    Sleep(100);
    Steps := Steps + 1;
  end;
  if Steps > 0 then
    Log(Format('Waited %d ms for EVE-Maj Preview to exit', [Steps * 100]));
  Result := True;
end;

function ShouldRelaunch(): Boolean;
begin
  Result := ExpandConstant('{param:relaunch|0}') = '1';
end;

// The app keeps its settings beside the exe, so none there means nothing was chosen yet.
function IsFreshInstall(): Boolean;
begin
  Result := not FileExists(ExpandConstant('{app}\profiles\global.settings.json'));
end;

function JsonBool(Value: Boolean): String;
begin
  if Value then Result := 'true' else Result := 'false';
end;

// The app reads this only until it saves its own settings, as files.INSTALLER_SETTINGS_FILE.
procedure SaveInstallerSettings();
var
  Path: String;
begin
  Path := ExpandConstant('{app}\data\installer_settings.json');
  ForceDirectories(ExtractFileDir(Path));
  if not SaveStringToFile(Path, '{"disableUpdateChecks": ' + JsonBool(not WizardIsTaskSelected('checkforupdates')) +
      ', "autoUpdate": ' + JsonBool(WizardIsTaskSelected('checkforupdates\autoupdate')) + '}', False) then
    Log(Format('Failed to save ''%s''', [Path]));
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if (CurStep = ssPostInstall) and IsFreshInstall() then
    SaveInstallerSettings();
end;

procedure DeleteUserFolder(const Name: String);
var
  Path: String;
begin
  Path := ExpandConstant('{app}\') + Name;
  if DirExists(Path) and not DelTree(Path, True, True, True) then
    Log(Format('Failed to delete ''%s''', [Path]));
end;

// Each only while it points at this install, so another copy's entry keeps working.
procedure RemoveRegistryEntries();
var
  Command: String;
  Exe: String;
begin
  Exe := Lowercase(ExpandConstant('{app}\{#MyAppExeName}'));
  if RegQueryStringValue(HKCU, 'Software\Classes\evemajpreview\shell\open\command', '', Command) and
      (Pos(Exe, Lowercase(Command)) > 0) and not RegDeleteKeyIncludingSubkeys(HKCU, 'Software\Classes\evemajpreview') then
    Log('Failed to remove the protocol handler');
  if RegQueryStringValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', '{#MyAppName}', Command) and
      (Pos(Exe, Lowercase(Command)) > 0) and not RegDeleteValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', '{#MyAppName}') then
    Log('Failed to remove the startup entry');
end;

// The app creates these folders beside the exe, so uninstalling leaves them unless the user asks;
// a silent uninstall (winget) keeps them.
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  // Even a silent uninstall, since both would point at an exe that's gone.
  if CurUninstallStep = usUninstall then
    RemoveRegistryEntries();
  if (CurUninstallStep = usUninstall) and not UninstallSilent then
    ShouldDeleteUserFiles := MsgBox('Also delete your profiles, settings and logs?' + #13#10#13#10 +
      'Choose No to keep them, so they come back if you install {#MyAppName} again.',
      mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES;
  if (CurUninstallStep = usPostUninstall) and ShouldDeleteUserFiles then
  begin
    DeleteUserFolder('profiles');
    DeleteUserFolder('data');
    DeleteUserFolder('logs');
    // Only empty, so files the user added to the folder are never deleted.
    RemoveDir(ExpandConstant('{app}'));
  end;
end;
