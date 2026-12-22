# Pacchetto di rilascio Windows: build release, zip in app\dist con impronta SHA256.
# Uso, dalla cartella app\:  powershell -ExecutionPolicy Bypass -File tool\rilascio.ps1
# Chiudere prima OpenSessionForge: con l'eseguibile aperto il linker non lo sovrascrive.
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot -Parent)

$versione = (Select-String -Path pubspec.yaml -Pattern '^version:\s*([0-9.]+)').Matches[0].Groups[1].Value
$nome = "OpenSessionForge-$versione-windows-x64"

if (Get-Process osf_app -ErrorAction SilentlyContinue) { throw 'osf_app.exe e'' in esecuzione: chiudilo e riprova.' }
flutter build windows --release
if ($LASTEXITCODE -ne 0) { throw 'build non riuscita' }

$dist = Join-Path (Get-Location) 'dist'
$cartella = Join-Path $dist $nome
if (Test-Path $cartella) { Remove-Item $cartella -Recurse -Force }
New-Item -ItemType Directory -Force $cartella | Out-Null
Copy-Item build\windows\x64\runner\Release\* $cartella -Recurse
Rename-Item (Join-Path $cartella 'osf_app.exe') 'OpenSessionForge.exe'

# Il programma che sostituisce l'app durante un aggiornamento (crate aggiornamento\).
cargo build --release --locked --manifest-path ..\aggiornamento\Cargo.toml --bin osf-aggiorna
if ($LASTEXITCODE -ne 0) { throw 'build di osf-aggiorna non riuscita' }
Copy-Item ..\aggiornamento\target\release\osf-aggiorna.exe $cartella

# Runtime Visual C++ (ridistribuibili Microsoft): l'app parte anche senza il pacchetto VC++ installato.
foreach ($dll in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') {
    $sorgente = Join-Path $env:SystemRoot "System32\$dll"
    if (Test-Path $sorgente) { Copy-Item $sorgente $cartella }
}
Copy-Item ..\LICENSE $cartella
Copy-Item tool\LEGGIMI-rilascio.txt (Join-Path $cartella 'LEGGIMI.txt')

# Elenco di cio' che appartiene all'app: l'aggiornamento si rifiuta se nella cartella c'e' altro.
@(Get-ChildItem $cartella -Force | ForEach-Object Name) + 'contenuto.txt' |
    Set-Content -Encoding utf8 (Join-Path $cartella 'contenuto.txt')

$zip = Join-Path $dist "$nome.zip"
if (Test-Path $zip) { Remove-Item $zip -Force }
Compress-Archive -Path $cartella -DestinationPath $zip
$hash = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
"$hash  $nome.zip" | Set-Content -Encoding ascii "$zip.sha256"
Write-Output "Pacchetto: $zip"
Write-Output "SHA256:    $hash"
