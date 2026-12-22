# Prova del terminale SSH su Windows contro un sshd di laboratorio in Docker (solo 127.0.0.1).
# Password e chiave host sono generate a ogni esecuzione; il container viene rimosso alla fine.
# Uso, dalla cartella app/:  pwsh tool/prova_terminale.ps1
$ErrorActionPreference = 'Stop'
$nome = 'osf-ssh-lab'
$porta = 2222
$password = -join ((1..16) | ForEach-Object { '{0:x2}' -f (Get-Random -Maximum 256) })
docker rm -f $nome 2>$null | Out-Null
try {
    $avvio = "apk add --no-cache openssh-server >/dev/null && ssh-keygen -A >/dev/null && " +
        "adduser -D -s /bin/sh lab-user && echo lab-user:`$OSF_PW | chpasswd >/dev/null && " +
        "exec /usr/sbin/sshd -D -e -o PasswordAuthentication=yes -o AuthenticationMethods=password -o AllowUsers=lab-user"
    docker run -d --name $nome -e "OSF_PW=$password" -p "127.0.0.1:${porta}:22" alpine:3 sh -c $avvio | Out-Null
    $impronta = $null
    foreach ($i in 1..60) {
        Start-Sleep -Seconds 1
        $impronta = docker exec $nome sh -c 'test -f /etc/ssh/ssh_host_ed25519_key.pub && pgrep sshd >/dev/null && ssh-keygen -l -E sha256 -f /etc/ssh/ssh_host_ed25519_key.pub' 2>$null
        if ($impronta) { break }
    }
    if (-not $impronta) { throw 'sshd di laboratorio non pronto' }
    $impronta = ($impronta -split ' ')[1]
    flutter test integration_test/terminale_test.dart integration_test/albero_ssh_test.dart integration_test/blocco_ssh_test.dart -d windows `
        "--dart-define=OSF_SSH_PORTA=$porta" "--dart-define=OSF_SSH_IMPRONTA=$impronta" "--dart-define=OSF_SSH_PASSWORD=$password"
    $codice = $LASTEXITCODE
} finally {
    docker rm -f $nome 2>$null | Out-Null
}
exit $codice
