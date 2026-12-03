#define AppVer "1.0.3"
#define AppName "Victory-CN"
#define SrcRoot ".."

[Setup]
AppId={{8E1B7A44-3C0D-4F5A-9A66-2F5D6E7C1B90}
AppName={#AppName}
AppVersion={#AppVer}
AppVerName={#AppName} {#AppVer}
AppPublisher={#AppName}
DefaultDirName=D:\GTA6\Darner\Darner
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
DisableWelcomePage=no
OutputDir={#SrcRoot}\out
OutputBaseFilename=Victory-CN-Setup-{#AppVer}
SetupIconFile={#SrcRoot}\assets\Victory-CN.ico
UninstallDisplayIcon={app}\Victory-CN.ico
UninstallDisplayName={#AppName} {#AppVer}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
AllowNoIcons=yes
ShowLanguageDialog=no

[Languages]
Name: "chs"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"

[Tasks]
Name: "desktopicon"; Description: "创建桌面快捷方式"; GroupDescription: "附加任务："; Flags: checkedonce

[Files]
Source: "{#SrcRoot}\payload\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#SrcRoot}\assets\Victory-CN.ico"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SrcRoot}\src\Victory-CN.ps1"; DestDir: "{app}\launcher"; Flags: ignoreversion
Source: "{#SrcRoot}\src\Victory-CN 设置.cmd"; DestDir: "{app}\launcher"; Flags: ignoreversion
Source: "{#SrcRoot}\src\jogar.ps1"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SrcRoot}\src\jogar.cmd"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SrcRoot}\src\说明.txt"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{group}\Victory-CN"; Filename: "{app}\jogar.cmd"; WorkingDir: "{app}"; IconFilename: "{app}\Victory-CN.ico"
Name: "{group}\Victory-CN 设置"; Filename: "{app}\launcher\Victory-CN 设置.cmd"; WorkingDir: "{app}"; IconFilename: "{app}\Victory-CN.ico"
Name: "{group}\卸载 Victory-CN"; Filename: "{uninstallexe}"
Name: "{autodesktop}\Victory-CN"; Filename: "{app}\jogar.cmd"; WorkingDir: "{app}"; IconFilename: "{app}\Victory-CN.ico"; Tasks: desktopicon
Name: "{autodesktop}\Victory-CN 设置"; Filename: "{app}\launcher\Victory-CN 设置.cmd"; WorkingDir: "{app}"; IconFilename: "{app}\Victory-CN.ico"; Tasks: desktopicon

[Run]
Filename: "{app}\launcher\Victory-CN 设置.cmd"; Description: "启动 Victory-CN（预热着色器 / 开始游戏）"; Flags: postinstall nowait skipifsilent

[UninstallDelete]
Type: files; Name: "{app}\launcher\*.log"
