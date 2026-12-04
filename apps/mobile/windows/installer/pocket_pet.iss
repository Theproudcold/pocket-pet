; Pocket Pet (釉丸) Windows 安装包构建脚本（Inno Setup 6.3+）
; 示例：ISCC.exe /DAppVersion=0.5.0 /DTagName=v0.5.0 /DSourceDir=... /DOutputDir=... apps\mobile\windows\installer\pocket_pet.iss

#ifndef AppVersion
  #define AppVersion "0.5.0"
#endif
#ifndef TagName
  #define TagName "v" + AppVersion
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\..\..\release-artifacts"
#endif

[Setup]
; 固定 AppId：确保覆盖升级与卸载入口稳定，禁止随意改动
AppId={{9C6D3A21-4E8B-4A72-B5C3-8F1E2A70D419}
AppName=Pocket Pet
AppVersion={#AppVersion}
AppVerName=Pocket Pet {#AppVersion}
AppPublisher=Pocket Pet
AppPublisherURL=https://github.com/Theproudcold/pocket-pet
AppSupportURL=https://github.com/Theproudcold/pocket-pet/issues
DefaultDirName={autopf}\PocketPet
DefaultGroupName=Pocket Pet
DisableProgramGroupPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
LicenseFile=..\..\..\..\LICENSE
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\PocketPet.exe
OutputDir={#OutputDir}
OutputBaseFilename=pocket-pet-windows-x64-setup-{#TagName}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
; 打包 Flutter Windows Release 产物、内嵌桌面连接器（mac-bridge）及内置精简 Node 22 运行时
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Pocket Pet"; Filename: "{app}\PocketPet.exe"
Name: "{autodesktop}\Pocket Pet"; Filename: "{app}\PocketPet.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\PocketPet.exe"; Description: "{cm:LaunchProgram,Pocket Pet}"; Flags: nowait postinstall skipifsilent
