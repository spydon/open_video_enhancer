#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef NumericVersion
  #define NumericVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\build\windows\installer"
#endif
#ifndef OutputBaseFilename
  #define OutputBaseFilename "Open-Video-Enhancer-setup"
#endif

[Setup]
AppId={{56D643DD-6D97-496C-8A52-65CCD87AAD90}
AppName=Open Video Enhancer
AppVersion={#AppVersion}
VersionInfoVersion={#NumericVersion}
VersionInfoProductName=Open Video Enhancer
AppPublisher=The Open Video Enhancer contributors
AppPublisherURL=https://github.com/spydon/open_video_enhancer
DefaultDirName={autopf}\Open Video Enhancer
DefaultGroupName=Open Video Enhancer
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
LicenseFile=..\LICENSE
SetupIconFile=runner\resources\app_icon.ico
UninstallDisplayIcon={app}\open_video_enhancer.exe
UninstallDisplayName=Open Video Enhancer
OutputDir={#OutputDir}
OutputBaseFilename={#OutputBaseFilename}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Open Video Enhancer"; Filename: "{app}\open_video_enhancer.exe"
Name: "{autodesktop}\Open Video Enhancer"; Filename: "{app}\open_video_enhancer.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\open_video_enhancer.exe"; Description: "{cm:LaunchProgram,Open Video Enhancer}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
Type: filesandordirs; Name: "{app}\helpers"
Type: filesandordirs; Name: "{app}\resources"
