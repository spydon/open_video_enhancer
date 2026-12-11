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
; The installation folder is added to PATH for the open-video-enhancer command.
ChangesEnvironment=yes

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

[Code]
{ The open-video-enhancer command, a console program in the installation
  folder, runs the application from any terminal once the folder is on PATH:
  the PATH of the user for an installation for the user, the PATH of the
  computer for one for everybody. }

function EnvironmentRoot: Integer;
begin
  if IsAdminInstallMode then
    Result := HKEY_LOCAL_MACHINE
  else
    Result := HKEY_CURRENT_USER;
end;

function EnvironmentKey: String;
begin
  if IsAdminInstallMode then
    Result := 'SYSTEM\CurrentControlSet\Control\Session Manager\Environment'
  else
    Result := 'Environment';
end;

{ The position of Folder among the folders of Path, 0 when it is not one. }
function FolderIndex(Path, Folder: String): Integer;
begin
  Result := Pos(';' + Uppercase(Folder) + ';', ';' + Uppercase(Path) + ';');
end;

procedure AddToPath(Folder: String);
var
  Path: String;
begin
  if not RegQueryStringValue(EnvironmentRoot, EnvironmentKey, 'Path', Path) then
    Path := '';
  if FolderIndex(Path, Folder) > 0 then
    exit;
  if (Path <> '') and (Copy(Path, Length(Path), 1) <> ';') then
    Path := Path + ';';
  RegWriteExpandStringValue(EnvironmentRoot, EnvironmentKey, 'Path', Path + Folder);
end;

procedure RemoveFromPath(Folder: String);
var
  Path: String;
  Index: Integer;
begin
  if not RegQueryStringValue(EnvironmentRoot, EnvironmentKey, 'Path', Path) then
    exit;
  Index := FolderIndex(Path, Folder);
  if Index = 0 then
    exit;
  Path := ';' + Path + ';';
  Delete(Path, Index, Length(Folder) + 1);
  Path := Copy(Path, 2, Length(Path) - 2);
  RegWriteExpandStringValue(EnvironmentRoot, EnvironmentKey, 'Path', Path);
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then
    AddToPath(ExpandConstant('{app}'));
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usPostUninstall then
    RemoveFromPath(ExpandConstant('{app}'));
end;
