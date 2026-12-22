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
$Crittografia = [Windows.Security.Cryptography.CryptographicBuffer, Windows.Security.Cryptography, ContentType = WindowsRuntime]
$Ritrovata = [Windows.Security.Credentials.KeyCredentialRetrievalResult, Windows.Security.Credentials, ContentType = WindowsRuntime]
$Firmata = [Windows.Security.Credentials.KeyCredentialOperationResult, Windows.Security.Credentials, ContentType = WindowsRuntime]
$TipoChiave = [Windows.Security.Credentials.KeyCredential, Windows.Security.Credentials, ContentType = WindowsRuntime]
$Protezione = [Windows.Security.Cryptography.DataProtection.DataProtectionProvider, Windows.Security.Cryptography.DataProtection, ContentType = WindowsRuntime]
$TipoBuffer = [Windows.Storage.Streams.IBuffer, Windows.Storage.Streams, ContentType = WindowsRuntime]
$Attestata = [Windows.Security.Credentials.KeyCredentialAttestationResult, Windows.Security.Credentials, ContentType = WindowsRuntime]

$metodi = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 }
$conEsito = $metodi | Where-Object { $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } | Select-Object -First 1
$senzaEsito = $metodi | Where-Object { $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncAction' } | Select-Object -First 1

function Attendi($operazione, [Type]$tipo) { $conEsito.MakeGenericMethod($tipo).Invoke($null, [object[]]@($operazione.PSObject.BaseObject)).GetAwaiter().GetResult() }

# PowerShell non converte da solo un IBuffer (System.__ComObject) nel tipo chiesto dal metodo: la
# chiamata per riflessione si'. Senza oggetto chiama un metodo statico.
function Chiama([Type]$tipo, [string]$metodo, $oggetto, $argomento) {
    $m = $tipo.GetMethod($metodo)
    if (-not $m) { throw "Metodo $metodo non trovato" }
    $o = if ($null -ne $oggetto) { $oggetto.PSObject.BaseObject }
    , $m.Invoke($o, [object[]]@($argomento.PSObject.BaseObject))
}
function Esadecimale($dati) { [string](Chiama $Crittografia 'EncodeToHexString' $null $dati) }

$nome = 'OpenSessionForge-prova'
$v = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
Write-Output "Windows: build $($v.CurrentBuild).$($v.UBR)"

# Stessi passaggi della firma (IBuffer in ingresso, attesa, IBuffer in uscita), ma senza Hello:
# cifra e decifra un valore casuale con le API di Windows.
$valore = $Crittografia::GenerateRandom(32)
$cifrato = Attendi (Chiama $Protezione 'ProtectAsync' ($Protezione::new('LOCAL=user')) $valore) $TipoBuffer
$chiaro = Attendi (Chiama $Protezione 'UnprotectAsync' ($Protezione::new()) $cifrato) $TipoBuffer
$uno = Esadecimale $valore
$due = Esadecimale $chiaro
if ($uno.Length -ne 64 -or $uno -cne $due -or -not $TipoChiave.GetMethod('RequestSignAsync')) { throw 'Controllo dei buffer non riuscito' }
Write-Output 'Controllo dei buffer: ok'

$disponibile = Attendi ($Gestore::IsSupportedAsync()) ([bool])
Write-Output "Hello disponibile: $disponibile"
if (-not $disponibile) { Write-Output 'Fine: Hello non e'' configurato, oppure e'' disattivato dalle regole del PC.'; exit 0 }

$creata = Attendi ($Gestore::RequestCreateAsync($nome, 'ReplaceExisting')) $Ritrovata
Write-Output "Creazione chiave: $($creata.Status)"
if ("$($creata.Status)" -ne 'Success') { exit 0 }
try {
    $credenziale = $creata.Credential
    $firme = foreach ($n in 1, 2) {
        $f = Attendi (Chiama $TipoChiave 'RequestSignAsync' $credenziale $valore) $Firmata
        Write-Output "Firma ${n}: $($f.Status)" | Out-Host
        if ("$($f.Status)" -eq 'Success') { Esadecimale $f.Result }
    }
    $firme = @($firme)
    if ($firme.Count -eq 2) {
        Write-Output "Lunghezza firma: $($firme[0].Length / 2) byte"
        Write-Output "Firme identiche: $($firme[0] -ceq $firme[1])"
    }
    $a = Attendi ($credenziale.GetAttestationAsync()) $Attestata
    Write-Output "Attestazione TPM: $($a.Status)"
}
finally {
    $senzaEsito.Invoke($null, @($Gestore::DeleteAsync($nome))).GetAwaiter().GetResult() | Out-Null
    Write-Output 'Chiave di prova eliminata.'
}
