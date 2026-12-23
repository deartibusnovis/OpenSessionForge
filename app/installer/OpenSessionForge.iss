; Installer per il solo utente, senza diritti di amministratore (Inno Setup 6). Lo compila tool\installer.ps1.
;
; {app}\app                 l'app: solo i suoi file, altrimenti l'aggiornamento con un clic si rifiuta
; {app}\app-precedente      la versione di prima, lasciata da osf-aggiorna
; {app}\app-aggiornamento   cartella di lavoro di osf-aggiorna
; {app}\disinstalla         il disinstallatore, fuori dalla cartella che osf-aggiorna scambia
;
; I dati (%APPDATA%\OpenSessionForge) non si toccano, salvo richiesta alla disinstallazione.

#ifndef Cartella
  #error Manca /DCartella: usa tool\installer.ps1
#endif
; Numero completo dell'eseguibile, per esempio 0.1.34.35. La CI lo abbassa per provare un installer vecchio.
#ifndef VersioneFile
  #define VersioneFile GetVersionNumbersString(Cartella + "\OpenSessionForge.exe")
#endif

[Setup]
; Non cambiare mai AppId: identifica l'installazione da aggiornare.
AppId={{6B0E2C1F-5D0B-4B57-9C57-3A8E0F4D71C2}
AppName=OpenSessionForge
; Senza AppVersion Windows non mostra un numero, che dopo un aggiornamento con un clic sarebbe vecchio.
AppVerName=OpenSessionForge {#Versione}
UninstallDisplayName=OpenSessionForge
UninstallDisplayIcon={app}\app\OpenSessionForge.exe
AppPublisher=OpenSessionForge
AppPublisherURL=https://github.com/deartibusnovis/OpenSessionForge
AppSupportURL=https://github.com/deartibusnovis/OpenSessionForge/issues
AppUpdatesURL=https://github.com/deartibusnovis/OpenSessionForge-releases/releases
VersionInfoVersion={#VersioneFile}
VersionInfoProductName=OpenSessionForge
VersionInfoDescription=Installazione di OpenSessionForge
VersionInfoCopyright=Copyright (C) 2026 OpenSessionForge. Apache License 2.0.
PrivilegesRequired=lowest
DefaultDirName={localappdata}\Programs\OpenSessionForge
DisableDirPage=yes
DisableProgramGroupPage=yes
UninstallFilesDir={app}\disinstalla
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
; Lo crea l'app (windows\runner\main.cpp). Con l'app aperta si chiede di chiuderla, senza farlo al posto
; dell'utente: potrebbe avere sessioni collegate.
AppMutex=OpenSessionForge-in-uso
CloseApplications=no
WizardStyle=modern
SetupIconFile=..\windows\runner\resources\app_icon.ico
Compression=lzma2/max
SolidCompression=yes

[Languages]
Name: "it"; MessagesFile: "compiler:Languages\Italian.isl"

[Tasks]
Name: "desktop"; Description: "Crea un'icona sul &Desktop"; Flags: unchecked

[InstallDelete]
; File di una versione diversa lasciati qui bloccherebbero l'aggiornamento con un clic.
Type: filesandordirs; Name: "{app}\app"
Type: filesandordirs; Name: "{app}\app-aggiornamento"

[Files]
Source: "{#Cartella}\*"; DestDir: "{app}\app"; Flags: recursesubdirs createallsubdirs ignoreversion

[Icons]
Name: "{autoprograms}\OpenSessionForge"; Filename: "{app}\app\OpenSessionForge.exe"
Name: "{autodesktop}\OpenSessionForge"; Filename: "{app}\app\OpenSessionForge.exe"; Tasks: desktop

[Run]
Filename: "{app}\app\OpenSessionForge.exe"; Description: "Avvia OpenSessionForge"; Flags: postinstall nowait skipifsilent

[UninstallDelete]
; Dopo un aggiornamento con un clic i file non sono piu' quelli installati qui.
Type: filesandordirs; Name: "{app}\app"
Type: filesandordirs; Name: "{app}\app-precedente"
Type: filesandordirs; Name: "{app}\app-aggiornamento"
; Programmi esterni scaricati dall'app, come dcli.
Type: filesandordirs; Name: "{localappdata}\OpenSessionForge\strumenti"
; Token degli agenti AI abbinati.
Type: filesandordirs; Name: "{localappdata}\OpenSessionForge\mcp"
Type: dirifempty; Name: "{localappdata}\OpenSessionForge"

[Code]
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  App: String;
  Installata, Nuova: Int64;
begin
  Result := '';
  App := ExpandConstant('{app}\app');
  if DirExists(App) and not FileExists(App + '\contenuto.txt') then
    Result := 'La cartella ' + App + ' non è dell''app, oppure viene da un''installazione interrotta: ' +
      'controlla che cosa contiene, spostala e riprova.'
  else if GetPackedVersion(App + '\OpenSessionForge.exe', Installata) and
    StrToVersion('{#VersioneFile}', Nuova) and (ComparePackedVersion(Installata, Nuova) > 0) then
    // Una versione vecchia puo' non saper leggere l'archivio scritto da una piu' recente.
    Result := 'È già installata una versione più recente di questa ({#Versione}).';
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Dati: String;
  Elimina: Boolean;
begin
  if CurUninstallStep <> usUninstall then
    Exit;
  Dati := ExpandConstant('{userappdata}\OpenSessionForge');
  if not DirExists(Dati) then
    Exit;
  if UninstallSilent then
    Elimina := ExpandConstant('{param:DATI|tieni}') = 'elimina'
  else
    Elimina := MsgBox('Vuoi tenere sessioni, impostazioni e vault delle password?' + #13#10#13#10 +
      'Sì: restano in ' + Dati + ' e li ritrovi se reinstalli l''app.' + #13#10 +
      'No: si cancellano per sempre, comprese le copie. Le password salvate nel vault non si recuperano.',
      mbConfirmation, MB_YESNO) = IDNO;
  if Elimina then
    DelTree(Dati, True, True, True);
end;
