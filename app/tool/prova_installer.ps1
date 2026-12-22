# Prova dell'installer, dopo installer.ps1: installa, reinstalla e disinstalla davvero per l'utente corrente
# e alla fine cancella i dati dell'app. Per questo gira solo in CI.
$ErrorActionPreference = 'Stop'
if (-not $env:CI) { throw 'Questa prova cancella i dati di OpenSessionForge: si esegue solo in CI.' }
Set-Location (Split-Path $PSScriptRoot -Parent)

$setup = (Get-ChildItem dist\*-setup.exe | Select-Object -First 1).FullName
$pacchetto = (Get-ChildItem dist -Directory -Filter 'OpenSessionForge-*' | Select-Object -First 1).FullName
$radice = "$env:LOCALAPPDATA\Programs\OpenSessionForge"
$app = "$radice\app"
$dati = "$env:APPDATA\OpenSessionForge"
$menu = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\OpenSessionForge.lnk"
$desktop = Join-Path ([Environment]::GetFolderPath('Desktop')) 'OpenSessionForge.lnk'
$chiave = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{6B0E2C1F-5D0B-4B57-9C57-3A8E0F4D71C2}_is1'

function Verifica($vero, $testo) { if (-not $vero) { throw "NON RIUSCITA: $testo" }; Write-Output "ok  $testo" }
function Esegui($programma, $argomenti) {
    $p = Start-Process $programma $argomenti -PassThru
    if (-not $p.WaitForExit(120000)) { $p.Kill(); throw "$programma non finisce" }
    $p.ExitCode
}
function Installa($programma = $setup, $altro = '') {
    Esegui $programma "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /LOG=`"$env:TEMP\osf-setup.txt`" $altro"
}
function Disinstalla($altro = '') {
    $codice = Esegui "$radice\disinstalla\unins000.exe" "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART $altro"
    # Il disinstallatore continua da una sua copia: la cartella sparisce per ultima.
    for ($i = 0; $i -lt 60 -and (Test-Path $radice); $i++) { Start-Sleep -Milliseconds 500 }
    $codice
}
function Elenco($cartella) { (Get-ChildItem $cartella -Force | ForEach-Object Name | Sort-Object) -join '|' }

New-Item -ItemType Directory -Force $dati | Out-Null
Set-Content "$dati\segnaposto.txt" 'dati finti'

Verifica ((Installa) -eq 0) 'installazione'
Verifica ((Elenco $app) -eq (Elenco $pacchetto)) 'nella cartella dell''app ci sono solo i suoi file'
Verifica ((New-Object -ComObject WScript.Shell).CreateShortcut($menu).TargetPath -eq "$app\OpenSessionForge.exe") 'voce nel menu Start'
Verifica (-not (Test-Path $desktop)) 'nessuna icona sul Desktop se non richiesta'
Verifica (Test-Path "HKCU:\$chiave") 'registrata per l''utente'
Verifica (-not (Test-Path "HKLM:\$chiave")) 'non registrata per tutto il PC'

$aperta = Start-Process "$app\OpenSessionForge.exe" -PassThru
try {
    $trovato = $false
    for ($i = 0; $i -lt 60 -and -not $trovato; $i++) {
        $m = $null
        $trovato = [Threading.Mutex]::TryOpenExisting('OpenSessionForge-in-uso', [ref]$m)
        if ($m) { $m.Dispose() }
        Start-Sleep -Milliseconds 500
    }
    Verifica $trovato 'l''app installata si avvia e si segnala'
    Verifica ((Installa) -ne 0) 'con l''app aperta l''installer si ferma'
    Verifica (-not $aperta.HasExited) 'e non la chiude'
} finally {
    Stop-Process $aperta -Force -ErrorAction SilentlyContinue
    $aperta.WaitForExit()
}

# Come dopo un aggiornamento con un clic: file nuovi nell'app e versione precedente accanto.
Copy-Item $app "$app-precedente" -Recurse
Set-Content "$app\file-nuovo.dll" 'finto'

$iscc = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe"
& $iscc /Q "/DCartella=$pacchetto" /DVersione=0.0.1 /DVersioneFile=0.0.1.0 "/O$env:TEMP" /Fosf-vecchio installer\OpenSessionForge.iss
if ($LASTEXITCODE -ne 0) { throw 'compilazione dell''installer vecchio non riuscita' }
Verifica ((Installa "$env:TEMP\osf-vecchio.exe") -ne 0) 'un installer vecchio non sostituisce una versione nuova'
Verifica (Test-Path "$app\file-nuovo.dll") 'e non tocca l''app'

Verifica ((Installa $setup '/TASKS=desktop') -eq 0) 'reinstallazione sopra quella presente'
Verifica ((Elenco $app) -eq (Elenco $pacchetto)) 'i file dell''altra versione sono spariti'
Verifica (Test-Path $desktop) 'icona sul Desktop se richiesta'

Set-Content "$app\file-nuovo.dll" 'finto'
Verifica ((Disinstalla) -eq 0) 'disinstallazione'
Verifica (-not (Test-Path $radice)) 'cartella rimossa, compresa la versione precedente'
Verifica (-not ((Test-Path $menu) -or (Test-Path $desktop) -or (Test-Path "HKCU:\$chiave"))) 'collegamenti e registrazione rimossi'
Verifica (Test-Path "$dati\segnaposto.txt") 'sessioni e vault conservati'

New-Item -ItemType Directory -Force $app | Out-Null
Set-Content "$app\documento.txt" 'non e'' dell''app'
Verifica ((Installa) -ne 0) 'una cartella che non e'' dell''app ferma l''installer'
Verifica (Test-Path "$app\documento.txt") 'e resta com''era'
Remove-Item $radice -Recurse -Force

Verifica ((Installa) -eq 0) 'nuova installazione con i dati di prima'
Verifica ((Disinstalla '/DATI=elimina') -eq 0) 'disinstallazione con cancellazione dei dati'
Verifica (-not (Test-Path $dati)) 'dati cancellati solo su richiesta'
