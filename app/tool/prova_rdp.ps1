# Prova del desktop RDP su Windows contro xrdp di laboratorio in Docker (solo 127.0.0.1).
# Immagine costruita da tool/xrdp-lab; password e certificato TLS generati a ogni esecuzione;
# il container viene rimosso alla fine (l'immagine resta in cache per le prove successive).
# Uso, dalla cartella app/:  pwsh tool/prova_rdp.ps1
$ErrorActionPreference = 'Stop'
$nome = 'osf-xrdp-lab'
$immagine = 'osf-xrdp-lab:locale'
$porta = 3390
$password = -join ((1..16) | ForEach-Object { '{0:x2}' -f (Get-Random -Maximum 256) })
docker build -q -t $immagine (Join-Path $PSScriptRoot 'xrdp-lab') | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'build immagine xrdp fallita' }
docker rm -f $nome 2>$null | Out-Null
$codice = 1
try {
    docker run -d --name $nome -e "OSF_RDP_PASSWORD=$password" -p "127.0.0.1:${porta}:3389" $immagine | Out-Null
    $impronta = $null
    foreach ($i in 1..60) {
        Start-Sleep -Seconds 1
        $riga = docker logs $nome 2>&1 | Select-String '^IMPRONTA ' | Select-Object -First 1
        $pronto = docker exec $nome sh -c 'pgrep -x xrdp >/dev/null && echo si' 2>$null
        if ($riga -and $pronto) { $impronta = ($riga.Line -split ' ')[1]; break }
    }
    if (-not $impronta) { throw 'xrdp di laboratorio non pronto' }
    Start-Sleep -Seconds 1
    flutter test integration_test/rdp_test.dart -d windows `
        "--dart-define=OSF_RDP_PORTA=$porta" "--dart-define=OSF_RDP_IMPRONTA=$impronta" "--dart-define=OSF_RDP_PASSWORD=$password"
    $codice = $LASTEXITCODE
} finally {
    docker rm -f $nome 2>$null | Out-Null
}
exit $codice
