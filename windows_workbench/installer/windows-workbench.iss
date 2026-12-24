#define MyAppName "Windows 商品作業台"
#define MyAppVersion "0.3.10"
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
OutputBaseFilename=Windows-Workbench-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=lowest
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
UninstallDisplayIcon={app}\{#MyAppExeName}

[Tasks]
Name: "desktopicon"; Description: "建立桌面捷徑"; GroupDescription: "其他選項："; Flags: unchecked

; 不再內嵌 Visual C++ 執行階段安裝程式（vc_redist），也不在安裝最後自動啟動程式：
; VC 執行階段 DLL 直接放在程式資料夾一起安裝，安裝程式不另外跑其他安裝檔，
; 才不會被防毒當成倒檔案的程式而把剛裝好的檔案刪掉。
[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

