# La x della finestra con l'app vera, dopo rilascio.ps1: si nasconde vicino all'orologio, torna rilanciando
# l'app, esce dal menu dell'icona, e con l'altra scelta si riduce a icona.
# Scrive ui.json nella cartella predefinita dei dati: pensata per la CI.
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot -Parent)
if (Get-Process OpenSessionForge -ErrorAction SilentlyContinue) { throw 'OpenSessionForge e'' in esecuzione: chiudilo e riprova.' }
$ui = Join-Path $env:APPDATA 'OpenSessionForge\ui.json'
if (Test-Path $ui) { throw "$ui esiste gia': la prova lo sovrascriverebbe." }
New-Item -ItemType Directory -Force (Split-Path $ui) | Out-Null

Add-Type -Namespace Prova -Name Win -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowW(string classe, string titolo);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr finestra);
[DllImport("user32.dll")] public static extern bool IsIconic(IntPtr finestra);
[DllImport("user32.dll")] public static extern bool PostMessageW(IntPtr finestra, uint messaggio, IntPtr w, IntPtr l);
'@
$chiudi = 0x0010   # WM_CLOSE, la x
$comando = 0x0111  # WM_COMMAND, una voce del menu dell'icona
$esci = 40002      # kTrayQuit in windows\runner\flutter_window.cpp

function Attendi([scriptblock]$vero, [string]$cosa) {
    $limite = (Get-Date).AddSeconds(60)
    while (-not (& $vero)) {
        if ((Get-Date) -gt $limite) { throw "non e' successo in 60 secondi: $cosa" }
        Start-Sleep -Milliseconds 200
    }
}
function Avvia([string]$allaX) {
    # Senza BOM: l'app legge UTF-8 semplice.
    [IO.File]::WriteAllText($ui, "{`"allaX`":`"$allaX`",`"aperte`":[]}")
    $script:app = Start-Process $exe -PassThru
    # NullString: PowerShell passerebbe $null come titolo vuoto, e nessuna finestra ce l'ha.
    Attendi { $script:finestra = [Prova.Win]::FindWindowW('FLUTTER_RUNNER_WIN32_WINDOW', [NullString]::Value); [Prova.Win]::IsWindowVisible($script:finestra) } 'finestra aperta'
    # La finestra si vede dal primo disegno, le opzioni si leggono subito dopo.
    Start-Sleep -Seconds 3
}

$radice = Join-Path ([IO.Path]::GetTempPath()) "osf area $PID"
Expand-Archive (Get-ChildItem dist\*.zip | Select-Object -First 1).FullName $radice
$exe = (Get-ChildItem $radice -Recurse -Filter OpenSessionForge.exe | Select-Object -First 1).FullName
try {
    Avvia 'orologio'
    [Prova.Win]::PostMessageW($finestra, $chiudi, 0, 0) | Out-Null
    Attendi { -not [Prova.Win]::IsWindowVisible($finestra) } 'finestra nascosta'
    Attendi { (Get-Content $ui -Raw -ErrorAction SilentlyContinue) -match '"avvisatoNascosta":true' } 'avviso ricordato'
    if ($app.HasExited) { throw 'la x ha chiuso l''app' }

    $seconda = Start-Process $exe -PassThru
    if (-not $seconda.WaitForExit(60000)) { throw 'e'' partita una seconda copia' }
    Attendi { [Prova.Win]::IsWindowVisible($finestra) } 'finestra riaperta rilanciando l''app'

    [Prova.Win]::PostMessageW($finestra, $chiudi, 0, 0) | Out-Null
    Attendi { -not [Prova.Win]::IsWindowVisible($finestra) } 'finestra nascosta di nuovo'
    [Prova.Win]::PostMessageW($finestra, $comando, $esci, 0) | Out-Null
    if (-not $app.WaitForExit(60000)) { throw 'Esci dal menu dell''icona non ha chiuso l''app' }

    Avvia 'riduci'
    [Prova.Win]::PostMessageW($finestra, $chiudi, 0, 0) | Out-Null
    Attendi { [Prova.Win]::IsIconic($finestra) } 'finestra ridotta a icona'
    if ($app.HasExited) { throw 'la x ha chiuso l''app' }
    $app | Stop-Process -Force
    $app.WaitForExit()

    Avvia 'chiudi'
    [Prova.Win]::PostMessageW($finestra, $chiudi, 0, 0) | Out-Null
    if (-not $app.WaitForExit(60000)) { throw 'la x non ha chiuso l''app' }
    Write-Output 'La x nasconde, riduce a icona o chiude, come scelto.'
} finally {
    Get-Process OpenSessionForge -ErrorAction SilentlyContinue | Stop-Process -Force
    Remove-Item $ui -ErrorAction SilentlyContinue
}
