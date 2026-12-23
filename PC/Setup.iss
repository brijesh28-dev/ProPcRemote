; ═══════════════════════════════════════════════════════════════════════════
; Pro PC Remote — Professional Installer
; Built with Inno Setup 6
; ═══════════════════════════════════════════════════════════════════════════

#define AppName      "Pro PC Remote"
#define AppVersion   "1.0.1"
#define AppPublisher "ProPcRemote"
#define AppExeName   "ProPcRemote.exe"
#define AppGUID      "{{8F3A2B7C-E4D1-4F9A-B2C6-1A3D5E7F9B2E}"

[Setup]
AppId={#AppGUID}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppPublisher}
AppSupportURL=https://github.com/brijesh28-dev/ProPcRemote
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
AllowNoIcons=yes
LicenseFile=License.txt
OutputDir=.\Output
OutputBaseFilename=ProPcRemote-v{#AppVersion}-windows-setup
SetupIconFile=Assets\ProPcRemote.ico
UninstallDisplayIcon={app}\{#AppExeName}

; Compression
Compression=lzma2/ultra64
SolidCompression=yes
LZMAUseSeparateProcess=yes

; 64-bit install mode (matches win-x64 publish) & clean upgrades
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=force
RestartApplications=no

; Installer appearance
WizardStyle=modern
WizardResizable=yes
DisableDirPage=no
DisableProgramGroupPage=yes

; Require admin — needed for firewall rules
PrivilegesRequired=admin

; Version info shown in Windows Add/Remove Programs
VersionInfoVersion={#AppVersion}
VersionInfoCompany={#AppPublisher}
VersionInfoDescription=Pro PC Remote — Windows Companion App

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a &desktop shortcut"; GroupDescription: "Additional shortcuts:"; Flags: unchecked
Name: "startupentry"; Description: "Start Pro PC Remote &automatically with Windows"; GroupDescription: "Startup:"

[Files]
; Main app — grab published exe (exclude debug symbols)
Source: "Dist\*"; DestDir: "{app}"; Excludes: "*.pdb"; Flags: ignoreversion

[Icons]
Name: "{group}\{#AppName}";        Filename: "{app}\{#AppExeName}"
Name: "{group}\Uninstall {#AppName}"; Filename: "{uninstallexe}"
Name: "{commondesktop}\{#AppName}"; Filename: "{app}\{#AppExeName}"; Tasks: desktopicon

[Registry]
; Clean up any legacy custom-installer registry entries
Root: HKLM; Subkey: "SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\ProPcRemote"; Flags: deletekey
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueName: "Pro PC Remote"; Flags: deletevalue
; Auto-start with Windows (only if task was selected)
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; \
  ValueType: string; ValueName: "ProPcRemote"; \
  ValueData: """{app}\{#AppExeName}"" --minimized"; \
  Flags: uninsdeletevalue; Tasks: startupentry

[Run]
; Add Windows Firewall rules silently (replace existing rules across all profiles)
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""ProPcRemote-UDP"""; \
  Flags: runhidden waituntilterminated
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""ProPcRemote-TCP"""; \
  Flags: runhidden waituntilterminated
Filename: "netsh"; Parameters: "advfirewall firewall add rule name=""ProPcRemote-UDP"" dir=in action=allow protocol=UDP localport=45555"; \
  Flags: runhidden waituntilterminated; StatusMsg: "Configuring firewall…"
Filename: "netsh"; Parameters: "advfirewall firewall add rule name=""ProPcRemote-TCP"" dir=in action=allow protocol=TCP localport=45556"; \
  Flags: runhidden waituntilterminated

; Launch app after install
Filename: "{app}\{#AppExeName}"; Description: "Launch {#AppName} now"; \
  Flags: nowait postinstall skipifsilent shellexec

[UninstallDelete]
; Remove leftover application files and install directory (e.g. any runtime artifacts)
Type: filesandordirs; Name: "{app}"

[UninstallRun]
; Clean up firewall rules on uninstall (wait until completed; RunOnceId prevents Inno warnings)
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""ProPcRemote-UDP"""; \
  Flags: runhidden waituntilterminated; RunOnceId: "DelFirewallUDP"
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""ProPcRemote-TCP"""; \
  Flags: runhidden waituntilterminated; RunOnceId: "DelFirewallTCP"

[Code]
procedure StopRunningApp();
var
  ResultCode: Integer;
begin
  // Terminate any running ProPcRemote instances (including hidden tray instances that ignore WM_CLOSE)
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /T /IM {#AppExeName}', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Sleep(500);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  StopRunningApp();
  Result := '';
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  DataDir: String;
begin
  if CurUninstallStep = usUninstall then begin
    // Stop running app after user confirms uninstall, BEFORE files are deleted
    StopRunningApp();
  end
  else if CurUninstallStep = usPostUninstall then begin
    DataDir := ExpandConstant('{localappdata}\ProPcRemote');
    if (not UninstallSilent) and DirExists(DataDir) then begin
      if MsgBox('Do you also want to delete saved settings, paired devices, and logs?' + #13#10 + DataDir,
                mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then begin
        DelTree(DataDir, True, True, True);
      end;
    end;
  end;
end;

// Custom wizard page: show the PC's IP address so user knows how to connect
procedure CurPageChanged(CurPageID: Integer);
begin
  if CurPageID = wpFinished then begin
    WizardForm.FinishedLabel.Caption :=
      'Pro PC Remote has been installed successfully.' + #13#10 + #13#10 +
      'The app will run silently in your system tray.' + #13#10 +
      'To connect: open the Pro PC Remote mobile app on your Android device' + #13#10 +
      'while on the same Wi-Fi or hotspot — it will find this PC automatically.';
  end;
end;
