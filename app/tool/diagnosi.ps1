$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'Solo per la CI.' }
$ts = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'
Set-ItemProperty $ts fDenyTSConnections 0
Set-ItemProperty "$ts\WinStations\RDP-Tcp" UserAuthentication 1
Start-Service TermService
foreach ($i in 1..30) { if (Get-NetTCPConnection -LocalPort 3389 -State Listen -ErrorAction SilentlyContinue) { break }; Start-Sleep 1 }
New-Item -ItemType Directory -Force C:\osf-diag | Out-Null
icacls C:\osf-diag /grant '*S-1-5-32-545:(OI)(CI)M' | Out-Null
New-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' osf -Force -Value 'cmd /c echo pronto > C:\osf-diag\%USERNAME%.txt' | Out-Null
Set-Location rdp
$ErrorActionPreference = 'Continue'
foreach ($n in 1..4) {
    $casuali = New-Object byte[] 16
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($casuali)
    $password = 'Lab-' + [BitConverter]::ToString($casuali).Replace('-', '').ToLower()
    Write-Output "::add-mask::$password"
    $u = "lab-user$n"
    New-LocalUser -Name $u -Password (ConvertTo-SecureString $password -AsPlainText -Force) | Out-Null
    Add-LocalGroupMember -Group 'Users' -Member $u
    Add-LocalGroupMember -Group 'Remote Desktop Users' -Member $u
    $env:OSF_UTENTE = $u; $env:OSF_PASSWORD = $password
    Write-Output "== $u $(Get-Date -Format HH:mm:ss)"
    cmd /c "target\debug\examples\diagnosi.exe 2>&1"
    if (Test-Path "C:\osf-diag\$u.txt") { Write-Output "desktop pronto $((Get-Item C:\osf-diag\$u.txt).LastWriteTime.ToString('HH:mm:ss')), ora $(Get-Date -Format HH:mm:ss)" } else { Write-Output 'desktop mai pronto' }
    foreach ($r in (quser 2>$null | Select-String $u)) { if ("$r" -match '\s(\d+)\s+(Active|Disc)') { logoff $Matches[1] } }
}
exit 0
