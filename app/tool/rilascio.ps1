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

# Il programma con cui i client MCP parlano all'app (crate mcp\).
cargo build --release --locked --manifest-path ..\mcp\Cargo.toml --bin osf-mcp
if ($LASTEXITCODE -ne 0) { throw 'build di osf-mcp non riuscita' }
Copy-Item ..\mcp\target\release\osf-mcp.exe $cartella

# Runtime Visual C++ (ridistribuibili Microsoft): l'app parte anche senza il pacchetto VC++ installato.
# Solo dalla cartella dei file ridistribuibili di Visual Studio, come chiede la licenza Microsoft.
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$crt = & $vswhere -latest -products * -find 'VC\Redist\MSVC\*\x64\Microsoft.VC*.CRT\msvcp140.dll' |
    Sort-Object { [version]($_ -replace '^.*\\MSVC\\([0-9.]+)\\.*$', '$1') } | Select-Object -Last 1
if (-not $crt) { throw 'File ridistribuibili di Visual C++ non trovati: aggiungi il componente dal Visual Studio Installer.' }
foreach ($dll in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') {
    Copy-Item (Join-Path (Split-Path $crt) $dll) $cartella
}
Copy-Item ..\LICENSE $cartella
Copy-Item assets\licenze\rust.txt (Join-Path $cartella 'LICENZE-RUST.txt')
Copy-Item assets\fonts\OFL-*.txt $cartella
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
