# Prova dell'aggiornamento con l'app vera, dopo rilascio.ps1: una copia estratta dallo zip viene
# sostituita da osf-aggiorna con un'altra copia uguale, che deve avviarsi e confermare.
# Usa cartelle temporanee, ma l'app avviata legge l'archivio predefinito: pensata per la CI.
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot -Parent)
if (Get-Process OpenSessionForge -ErrorAction SilentlyContinue) { throw 'OpenSessionForge e'' in esecuzione: chiudilo e riprova.' }

$radice = Join-Path ([IO.Path]::GetTempPath()) "osf prova $PID"
$app = Join-Path $radice 'app'
$lavoro = "$app-aggiornamento"
$dati = Join-Path $radice 'dati'
New-Item -ItemType Directory -Force $dati, $lavoro | Out-Null
Set-Content (Join-Path $dati 'archivio.json') 'dati finti'
$zip = (Get-ChildItem dist\*.zip | Select-Object -First 1).FullName
Expand-Archive $zip $radice
Move-Item (Get-ChildItem $radice -Directory -Filter 'OpenSessionForge-*').FullName $app
Copy-Item $app (Join-Path $lavoro 'nuova') -Recurse
Set-Content (Join-Path $lavoro 'nuova\LEGGIMI.txt') 'copia nuova'
Copy-Item (Join-Path $app 'osf-aggiorna.exe') $lavoro

# Ingresso chiuso subito: per osf-aggiorna significa che l'app e' gia' uscita.
$info = New-Object Diagnostics.ProcessStartInfo
$info.FileName = Join-Path $lavoro 'osf-aggiorna.exe'
$info.Arguments = "`"$app`" OpenSessionForge.exe `"$dati`" 9.9.9"
$info.WorkingDirectory = $lavoro
$info.UseShellExecute = $false
$info.RedirectStandardInput = $true
$aggiorna = [Diagnostics.Process]::Start($info)
$aggiorna.StandardInput.Close()
try {
    if (-not $aggiorna.WaitForExit(180000)) { throw 'osf-aggiorna non ha finito' }
    $esito = Get-Content (Join-Path $lavoro 'esito.txt') -Raw -Encoding utf8
    if ($aggiorna.ExitCode -ne 0) { throw "aggiornamento annullato: $esito" }
    if ((Get-Content (Join-Path $app 'LEGGIMI.txt')) -ne 'copia nuova') { throw 'la versione nuova non e'' al suo posto' }
    if (-not (Test-Path "$app-precedente\OpenSessionForge.exe")) { throw 'manca la versione precedente' }
    if (-not (Test-Path "$dati\copie\prima-di-9.9.9\archivio.json")) { throw 'manca la copia dei dati' }
    $viva = Get-Process OpenSessionForge -ErrorAction SilentlyContinue
    if (-not $viva) { throw 'la versione nuova non e'' rimasta aperta' }
    Write-Output 'Aggiornamento riuscito: versione nuova avviata, precedente e dati conservati.'
} finally {
    Get-Process OpenSessionForge -ErrorAction SilentlyContinue | Stop-Process -Force
}
