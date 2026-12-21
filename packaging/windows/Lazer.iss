; Lazer Windows installer (Inno Setup 6).
;
; The Windows CI job builds it with ci/package-windows-installer.ps1:
;
;   ISCC.exe /DVersion=2.1.300 /DSourceDir=<...>\runner\Release /Odist Lazer.iss
;
; The payload is the same release directory that ci/package-windows.ps1 zips,
; so the installer and the portable archive always carry identical files.
;
; The install is per-user. The app updates itself by replacing its own files
; (lib/updates/update_install.dart); installing into Program Files would make
; every in-app update need elevation, so that layout is deliberately not offered.
; The running instance is detected through the same named mutex the app uses for
; its single-instance guard (windows/runner/main.cpp).

#ifndef Version
  #define Version "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "build\windows\x64\runner\Release"
#endif

#define AppName "Lazer"
#define AppExe "lazer_nextgen.exe"
#define AppPublisher "dev.naominet"
#define AppUrl "https://github.com/Sunrise-codes/Lazer"

[Setup]
; AppId identifies this application for upgrades and uninstall. Never change it.
AppId={{6C1F4A2E-8B53-4D9A-9E7C-2F5B7A1D3C48}
AppName={#AppName}
AppVersion={#Version}
AppVerName={#AppName} {#Version}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppUrl}
AppSupportURL={#AppUrl}/issues
AppUpdatesURL={#AppUrl}/releases
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
OutputDir=dist
OutputBaseFilename=Lazer-Windows-x86_64-Setup
; Maximum LZMA2 level: 64 MiB dictionary plus the widest fast-byte window.
; Setup is built once per release, so the extra compression time is free.
Compression=lzma2/ultra64
SolidCompression=yes
LZMANumFastBytes=273
; Keep the 32-bit ISCC compile process from holding the dictionary itself.
LZMAUseSeparateProcess=yes
WizardStyle=modern
MinVersion=10.0
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppName} {#Version}
; The app keeps this mutex open for its whole lifetime, so Setup can tell that a
; copy is running instead of replacing files underneath it.
AppMutex=Local\LazerSingleInstance
CloseApplications=yes
RestartApplications=no
VersionInfoVersion={#Version}
VersionInfoProductName={#AppName}
VersionInfoProductVersion={#Version}
VersionInfoCompany={#AppPublisher}
VersionInfoDescription={#AppName} {#Version} installer

#ifdef IconFile
SetupIconFile={#IconFile}
#endif

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent
