# Installer Windows dalla cartella preparata da rilascio.ps1, in app\dist con impronta SHA256.
# Uso, dalla cartella app\:  powershell -ExecutionPolicy Bypass -File tool\installer.ps1
# Serve Inno Setup 6 (https://jrsoftware.org/isinfo.php), gia' presente sui runner Windows di GitHub.
# Separato da rilascio.ps1: con un certificato, i file della cartella si firmano prima di questo passo.
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot -Parent)

$versione = (Select-String -Path pubspec.yaml -Pattern '^version:\s*([0-9.]+)').Matches[0].Groups[1].Value
$nome = "OpenSessionForge-$versione-windows-x64"
$dist = Join-Path (Get-Location) 'dist'
$cartella = Join-Path $dist $nome
if (-not (Test-Path "$cartella\contenuto.txt")) { throw "manca $cartella`: esegui prima tool\rilascio.ps1" }

$iscc = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe" |
    Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) { throw 'Inno Setup 6 non trovato.' }
& $iscc /Qp "/DCartella=$cartella" "/DVersione=$versione" "/O$dist" "/F$nome-setup" installer\OpenSessionForge.iss
if ($LASTEXITCODE -ne 0) { throw 'compilazione dell''installer non riuscita' }

$setup = Join-Path $dist "$nome-setup.exe"
$hash = (Get-FileHash $setup -Algorithm SHA256).Hash.ToLower()
"$hash  $nome-setup.exe" | Set-Content -Encoding ascii "$setup.sha256"
Write-Output "Installer: $setup"
Write-Output "SHA256:    $hash"
