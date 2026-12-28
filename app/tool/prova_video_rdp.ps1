# Registra in video e scambia gli appunti con il desktop remoto di questa stessa macchina (127.0.0.1, NLA) con un utente
# creato per la prova. Cambia la configurazione di Windows: gira solo sui runner usa e getta della CI.
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'Solo per la CI: crea un utente e attiva il desktop remoto.' }
Set-Location (Join-Path $PSScriptRoot '..')

$casuali = New-Object byte[] 16
[Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($casuali)
$password = 'Lab-' + [BitConverter]::ToString($casuali).Replace('-', '').ToLower()
Write-Output "::add-mask::$password"
New-LocalUser -Name 'lab-user' -Password (ConvertTo-SecureString $password -AsPlainText -Force) | Out-Null
Add-LocalGroupMember -Group 'Users' -Member 'lab-user'
Add-LocalGroupMember -Group 'Remote Desktop Users' -Member 'lab-user'
$ts = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'
Set-ItemProperty $ts fDenyTSConnections 0
Set-ItemProperty "$ts\WinStations\RDP-Tcp" UserAuthentication 1
Start-Service TermService
foreach ($i in 1..30) {
    if (Get-NetTCPConnection -LocalPort 3389 -State Listen -ErrorAction SilentlyContinue) { break }
    Start-Sleep 1
}

# All'accesso l'utente di prova avvia questo ciclo: a un testo noto arrivato dal PC risponde
# copiandone un altro. Il diario dice alla prova quando il desktop remoto e' pronto (al primo accesso
# Windows prepara il profilo, anche piu' di un minuto) e cosa e' successo se fallisce.
$cartella = 'C:\osf-appunti'
$diario = "$cartella\diario.txt"
New-Item -ItemType Directory -Force $cartella | Out-Null
icacls $cartella /grant '*S-1-5-32-545:(OI)(CI)M' | Out-Null
@'
function Scrivi($t) { Add-Content C:\osf-appunti\diario.txt "$(Get-Date -Format HH:mm:ss) $t" }
Scrivi 'avviato'
$ultimo = ''
while ($true) {
    Start-Sleep 1
    Scrivi 'giro'
    try {
        $testo = [string](Get-Clipboard -Raw)
        if ($testo -ne $ultimo) { Scrivi "letto: $testo"; $ultimo = $testo }
        if ($testo -eq 'appunti dal pc') { Set-Clipboard 'appunti dal server'; Scrivi 'risposto' }
    } catch { Scrivi "errore: $_" }
}
'@ | Set-Content -Encoding ASCII "$cartella\ciclo.ps1"
New-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' osf-appunti -Force -Value `
    "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File $cartella\ciclo.ps1" | Out-Null

$env:OSF_DIAG = "$cartella\rust.txt"
$dir = Join-Path $env:RUNNER_TEMP 'video-rdp'
New-Item -ItemType Directory -Force $dir | Out-Null
flutter test integration_test/video_rdp_test.dart -d windows `
    --dart-define=OSF_RDP_PASSWORD=$password --dart-define=OSF_RDP_NLA=true `
    --dart-define=OSF_PRIMA=$env:OSF_PRIMA `
    --dart-define=OSF_VIDEO_DIR=$($dir.Replace('\', '/')) `
    --dart-define=OSF_APPUNTI_DIARIO=$($diario.Replace('\', '/'))
$esito = $LASTEXITCODE
Write-Output "Diario del desktop remoto, ora $(Get-Date -Format HH:mm:ss):"
if (Test-Path $diario) { Get-Content $diario } else { Write-Output 'mai avviato' }
Write-Output 'DIAG-RUST'; Get-Content $env:OSF_DIAG
Write-Output 'DIAG-PROCESSI'; Get-Process rdpclip,powershell -ErrorAction SilentlyContinue | Format-Table Name,Id,SessionId,StartTime | Out-String
Write-Output "DIAG-BOOT $((Get-CimInstance Win32_OperatingSystem).LastBootUpTime)"
exit $esito

# Rilegge i file con il decodificatore di Windows.
Set-Location ..\video
foreach ($f in Get-ChildItem $dir -Filter *.mp4) {
    Write-Output "$($f.Name): $([math]::Round($f.Length / 1KB)) KB"
    $env:OSF_VIDEO_FILE = $f.FullName
    cargo test --release --test windows file_indicato -- --nocapture
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
}
