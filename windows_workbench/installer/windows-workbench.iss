#define MyAppName "Windows 商品作業台"
#define MyAppVersion "0.2.0"
#define MyAppExeName "windows_product_workbench.exe"

[Setup]
AppId={{4D83D801-74DF-4AB3-A00D-7D510D2A7D84}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher=商品作業台
DefaultDirName={localappdata}\Programs\Windows 商品作業台
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
OutputDir=..\dist
OutputBaseFilename=Windows商品作業台-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=lowest
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
UninstallDisplayIcon={app}\{#MyAppExeName}

[Languages]
Name: "chinesetraditional"; MessagesFile: "compiler:Languages\ChineseTraditional.isl"

[Tasks]
Name: "desktopicon"; Description: "建立桌面捷徑"; GroupDescription: "其他選項："; Flags: unchecked

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "vc_redist.x64.exe"; DestDir: "{tmp}"; Flags: deleteafterinstall

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{tmp}\vc_redist.x64.exe"; Parameters: "/install /quiet /norestart"; StatusMsg: "正在安裝 Microsoft Visual C++ 執行階段…"; Flags: waituntilterminated
Filename: "{app}\{#MyAppExeName}"; Description: "啟動 Windows 商品作業台"; Flags: nowait postinstall skipifsilent
