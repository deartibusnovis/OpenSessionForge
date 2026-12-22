# Prova di fattibilita' per lo sblocco del vault con Windows Hello (R15).
#
# Crea una chiave di prova di Windows Hello, firma due volte lo stesso valore casuale, confronta le
# firme e toglie la chiave. Non tocca l'app, il vault o altri file. Compaiono fino a tre richieste di
# Hello. Va eseguito con Windows PowerShell 5.1 (powershell.exe): la 7 non espone queste API.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File prova-hello.ps1

$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSVersion.Major -ne 5) { throw 'Serve Windows PowerShell 5.1: usa powershell, non pwsh.' }

Add-Type -AssemblyName System.Runtime.WindowsRuntime
$Gestore = [Windows.Security.Credentials.KeyCredentialManager, Windows.Security.Credentials, ContentType = WindowsRuntime]
$Buffer = [Windows.Security.Cryptography.CryptographicBuffer, Windows.Security.Cryptography, ContentType = WindowsRuntime]
$Ritrovata = [Windows.Security.Credentials.KeyCredentialRetrievalResult, Windows.Security.Credentials, ContentType = WindowsRuntime]
$Firmata = [Windows.Security.Credentials.KeyCredentialOperationResult, Windows.Security.Credentials, ContentType = WindowsRuntime]
$Attestata = [Windows.Security.Credentials.KeyCredentialAttestationResult, Windows.Security.Credentials, ContentType = WindowsRuntime]

$metodi = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 }
$conEsito = $metodi | Where-Object { $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } | Select-Object -First 1
$senzaEsito = $metodi | Where-Object { $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncAction' } | Select-Object -First 1

function Attendi($operazione, [Type]$tipo) { $conEsito.MakeGenericMethod($tipo).Invoke($null, @($operazione)).GetAwaiter().GetResult() }

$nome = 'OpenSessionForge-prova'
$v = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
Write-Output "Windows: build $($v.CurrentBuild).$($v.UBR)"

$disponibile = Attendi ($Gestore::IsSupportedAsync()) ([bool])
Write-Output "Hello disponibile: $disponibile"
if (-not $disponibile) { Write-Output 'Fine: Hello non e'' configurato, oppure e'' disattivato dalle regole del PC.'; exit 0 }

$creata = Attendi ($Gestore::RequestCreateAsync($nome, 'ReplaceExisting')) $Ritrovata
Write-Output "Creazione chiave: $($creata.Status)"
if ("$($creata.Status)" -ne 'Success') { exit 0 }
try {
    $chiave = $creata.Credential
    $valore = $Buffer::GenerateRandom(32)
    $firme = foreach ($n in 1, 2) {
        $f = Attendi ($chiave.RequestSignAsync($valore)) $Firmata
        Write-Output "Firma ${n}: $($f.Status)" | Out-Host
        if ("$($f.Status)" -eq 'Success') { $Buffer::EncodeToHexString($f.Result) }
    }
    $firme = @($firme)
    if ($firme.Count -eq 2) {
        Write-Output "Lunghezza firma: $($firme[0].Length / 2) byte"
        Write-Output "Firme identiche: $($firme[0] -ceq $firme[1])"
    }
    $a = Attendi ($chiave.GetAttestationAsync()) $Attestata
    Write-Output "Attestazione TPM: $($a.Status)"
}
finally {
    $senzaEsito.Invoke($null, @($Gestore::DeleteAsync($nome))).GetAwaiter().GetResult() | Out-Null
    Write-Output 'Chiave di prova eliminata.'
}
