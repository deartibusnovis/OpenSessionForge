#!/usr/bin/env python3
"""Genera il laboratorio sintetico Xshell 8 (fase 0).

Formato verificato il 2026-12-21 su un'installazione reale, leggendo solo
nomi di sezioni e chiavi: INI in UTF-16 LE con BOM (FF FE), fine riga CRLF.
I valori qui sotto sono inventati: il loro formato esatto non e' verificato.

Uso: python tools/genera_lab_xshell.py [--troppo-grande]
"""
from __future__ import annotations

import argparse
from pathlib import Path

RADICE = Path(__file__).resolve().parent.parent / "lab" / "xshell8-sintetico"
SESSIONI = RADICE / "Sessions"
CASI = RADICE / "casi-limite"
LOGIN = RADICE / "LoginPrompts"

# Soglia proposta per SECURITY.md: file oltre questa dimensione vengono rifiutati.
LIMITE_BYTE = 1024 * 1024


def sessione(host: str, porta: int, profilo: str | None, descrizione: str,
             timeout: int = 60, gateway: str = "") -> dict[str, dict[str, str]]:
    """Sezioni minime di una sessione SSH, con le chiavi viste in Xshell 8.

    Mappatura R02: timeout -> CONNECTION:KEEPALIVE/SendKeepAliveInterval.
    Il gateway di R02 e' l'RD Gateway: Xshell 8 non ha una chiave per
    salvarlo, quindi non compare nei file e nasce in OpenSessionForge.
    """
    return {
        "SessionInfo": {"Version": "8.0", "Description": descrizione},
        "CONNECTION": {
            "Host": host,
            "Port": str(porta),
            "Protocol": "SSH",
            "AutoReconnect": "0",
            "AutoReconnectInterval": "30",
            "AutoReconnectLimit": "0",
            "IPV": "0",
        },
        "CONNECTION:SSH": {"Compression": "0", "AgentForwarding": "0", "ForwardX11": "1"},
        "CONNECTION:AUTHENTICATION": {
            "UserName": "lab-user",
            "Method": "0",
            # Mai valori: queste chiavi esistono nei file reali e restano vuote.
            "Password": "",
            "Passphrase": "",
            "Pkcs11Pin": "",
            "UserKey": "",
            "UseAuthProfile": "1" if profilo else "0",
            "AuthProfile": profilo or "",
            # R10: una coppia attesa/invio nascosta; l'invio resta vuoto (sarebbe un segreto).
            "UseExpectSend": "1",
            "ExpectSend_Count": "1",
            "ExpectSend_Expect_0": "Password:",
            "ExpectSend_Send_0": "",
            "ExpectSend_Hide_0": "1",
        },
        "CONNECTION:PROXY": {"Proxy": gateway, "StartUp": "0"},
        "CONNECTION:KEEPALIVE": {"SendKeepAlive": "1", "SendKeepAliveInterval": str(timeout), "TCPKeepAlive": "0"},
        "TERMINAL": {"Type": "xterm", "Cols": "80", "Rows": "24", "CodePage": "65001"},
        "TERMINAL:WINDOW": {"FontFace": "Consolas", "FontSize": "10", "ColorScheme": "Lab"},
        "HIGHLIGHT": {"HighlightSet": ""},
        "USERINTERFACE": {"QuickCommandSet": ""},
        "LOGGING": {"AutoStart": "0", "FilePath": ""},
    }


def con_login_prompts(host: str, *righe: tuple[str, str, bool]) -> dict[str, dict[str, str]]:
    """Sessione SSH con i Login Prompts dati come (attesa, invio, nascosta)."""
    s = sessione(host, 22, None, "R10 Login Prompts")
    a = s["CONNECTION:AUTHENTICATION"]
    for k in [k for k in a if k.startswith("ExpectSend_")]:
        del a[k]
    a["UseExpectSend"] = "1" if righe else "0"
    a["ExpectSend_Count"] = str(len(righe))
    for i, (attesa, invio, nascosta) in enumerate(righe):
        a[f"ExpectSend_Expect_{i}"] = attesa
        a[f"ExpectSend_Send_{i}"] = invio
        a[f"ExpectSend_Hide_{i}"] = "1" if nascosta else "0"
    return s


def genera_login_prompts() -> None:
    """R10: risposte marcate, che l'import non deve mai riportare."""
    sudo = [("$", "sudo -i", False), ("password for lab-user:", "SEGRETO-SINTETICO-NASCOSTO", True)]
    linux = LOGIN / "Azienda" / "Linux"
    for h in ("lin-a", "lin-b", "lin-c"):
        scrivi(linux / f"{h}.xsh", serializza(con_login_prompts(f"{h}.example.invalid", *sudo)))
    scrivi(linux / "lin-senza.xsh", serializza(con_login_prompts("lin-senza.example.invalid")))
    # Stesse attese di lin-a, ma la password in Xshell non e' mai stata scritta.
    scrivi(linux / "lin-vuota.xsh", serializza(con_login_prompts(
        "lin-vuota.example.invalid", sudo[0], ("password for lab-user:", "", True))))
    # Risposta visibile a una richiesta di password: va trattata come segreto.
    scrivi(linux / "lin-visibile.xsh", serializza(con_login_prompts(
        "lin-visibile.example.invalid", ("Password:", "SEGRETO-SINTETICO-VISIBILE", False))))
    # Segreto dopo un salto su un altro host.
    scrivi(linux / "lin-salto.xsh", serializza(con_login_prompts(
        "lin-salto.example.invalid", ("$", "ssh host-b.example.invalid", False),
        ("password:", "SEGRETO-SINTETICO-SALTO", True))))
    # Risposta nascosta senza testo atteso: non importabile.
    scrivi(linux / "lin-cieca.xsh", serializza(con_login_prompts(
        "lin-cieca.example.invalid", ("", "SEGRETO-SINTETICO-CIECO", True))))
    enable = [(">", "enable", False), ("Password:", "SEGRETO-SINTETICO-ENABLE", True)]
    for h in ("sw-a", "sw-b"):
        scrivi(LOGIN / "Azienda" / "Rete" / f"{h}.xsh", serializza(con_login_prompts(f"{h}.example.invalid", *enable)))
    scrivi(LOGIN / "Azienda" / "Rete" / "srv-rdp.xsh",
           serializza(sessione_rdp("srv-rdp.example.invalid", "R10 RDP, senza passi")))


def sessione_rdp(host: str, descrizione: str) -> dict[str, dict[str, str]]:
    """Sessione RDP con le chiavi viste in Xshell 8 (nessuna chiave per l'RD Gateway)."""
    return {
        "SessionInfo": {"Version": "8.0", "Description": descrizione},
        "CONNECTION": {"Host": host, "Port": "3389", "Protocol": "RDP"},
        "CONNECTION:AUTHENTICATION": {"UserName": "lab-user", "Password": "", "UseAuthProfile": "0", "AuthProfile": ""},
        "CONNECTION:RDP": {
            "UseWindowsAuth": "0",
            "WinSizeMode": "0",
            "WindowSizeX": "1280",
            "WindowSizeY": "800",
            "ColorQuality": "32",
            "ShareDrive": "0",
            "AudioPlayback": "0",
        },
    }


def serializza(sezioni: dict[str, dict[str, str]]) -> str:
    righe: list[str] = []
    for nome, chiavi in sezioni.items():
        righe.append(f"[{nome}]")
        righe.extend(f"{k}={v}" for k, v in chiavi.items())
    return "\r\n".join(righe) + "\r\n"


def scrivi(percorso: Path, testo: str) -> None:
    percorso.parent.mkdir(parents=True, exist_ok=True)
    # "utf-16" in Python scrive il BOM nell'ordine della macchina: forziamo LE.
    percorso.write_bytes(b"\xff\xfe" + testo.encode("utf-16-le"))


def genera(troppo_grande: bool) -> None:
    prod = SESSIONI / "Azienda" / "Linux" / "Produzione"
    scrivi(prod / "host-a.xsh", serializza(sessione("host-a.example.invalid", 22, "P", "R02 host A", 60)))
    scrivi(prod / "host-b.xsh", serializza(sessione("host-b.example.invalid", 2222, "P", "R02 host B, porta locale", 60)))
    # R02 gateway: cartella Windows con un host RDP e un host SSH di controllo.
    win = SESSIONI / "Azienda" / "Windows"
    scrivi(win / "srv-rdp.xsh", serializza(sessione_rdp("srv-rdp.example.invalid", "R02 RDP, eredita l'RD Gateway")))
    scrivi(win / "srv-ssh.xsh", serializza(sessione("srv-ssh.example.invalid", 22, "P", "R02 SSH, ignora l'RD Gateway", 60)))
    # Stesso nome file in un'altra cartella: l'import non deve fonderli.
    scrivi(SESSIONI / "Azienda" / "Rete" / "host-a.xsh",
           serializza(sessione("sw-a.example.invalid", 22, None, "Omonimo in altra cartella")))

    genera_login_prompts()

    # Campi e sezioni sconosciuti: vanno conservati e segnalati, non persi.
    ignoti = sessione("host-c.example.invalid", 22, None, "Campi sconosciuti")
    ignoti["CONNECTION"]["ChiaveFutura"] = "x"
    ignoti["SEZIONE:FUTURA"] = {"Valore": "1"}
    scrivi(CASI / "campi-sconosciuti.xsh", serializza(ignoti))

    # Malformato: sezione non chiusa, riga senza "=", BOM corretto.
    scrivi(CASI / "malformato.xsh", "[CONNECTION\r\nHost=host-d.example.invalid\r\nrigasenzauguale\r\n[TERMINAL]\r\n")

    if troppo_grande:
        base = serializza(sessione("host-e.example.invalid", 22, None, "Troppo grande"))
        riempi = "[RIEMPIMENTO]\r\n" + "Dato=" + "x" * 200 + "\r\n"
        n = LIMITE_BYTE // (len(riempi) * 2) + 1
        scrivi(CASI / "troppo-grande.xsh", base + riempi * n)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--troppo-grande", action="store_true",
                   help="genera anche il file oltre la soglia (non versionato)")
    genera(p.parse_args().troppo_grande)
