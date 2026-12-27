#!/usr/bin/env python3
"""Raccoglie i testi di licenza delle librerie Rust distribuite nei pacchetti Windows e Linux.

Uso, dalla radice del repo:
  python tools/genera_licenze.py              riscrive app/assets/licenze/rust.txt
  python tools/genera_licenze.py --controlla  esce con errore se il file non e' aggiornato

Va rilanciato quando cambia un Cargo.lock tra quelli in CRATE. Il file finisce nella pagina
«Licenze dei componenti» dell'app e, come LICENZE-RUST.txt, nei pacchetti di rilascio.
"""

import json
import subprocess
import sys
from collections import defaultdict
from itertools import product
from pathlib import Path

RADICE = Path(__file__).resolve().parent.parent
USCITA = RADICE / "app/assets/licenze/rust.txt"
# Crate che finiscono nei pacchetti, ognuno con le proprie dipendenze.
CRATE = ["app/rust", "aggiornamento", "mcp"]
BERSAGLI = ["x86_64-pc-windows-msvc", "x86_64-unknown-linux-gnu"]
# Inizio di ogni blocco: lo legge anche app/lib/licenze.dart.
SEGNO = "%%% "
NOMI = ("LICENSE", "LICENCE", "COPYING", "COPYRIGHT", "NOTICE", "UNLICENSE")

# Crate MIT che non riportano ne' testo ne' autori: copyright dal LICENSE del loro repo.
COPYRIGHT = {
    "flutter_rust_bridge": "2021 fzyzcjy",
    "flutter_rust_bridge_macros": "2021 fzyzcjy",
}

MIT = """Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE."""


def pacchetti(crate: str, bersaglio: str) -> list[dict]:
    """Dipendenze normali del crate per una piattaforma, escluse quelle di build e di prova."""
    comando = ["cargo", "metadata", "--format-version", "1", "--locked", "--filter-platform", bersaglio]
    dati = json.loads(subprocess.run(comando, cwd=RADICE / crate, check=True, stdout=subprocess.PIPE).stdout)
    nodi = {n["id"]: n for n in dati["resolve"]["nodes"]}
    da_vedere, visti = [dati["resolve"]["root"]], set()
    while da_vedere:
        id_ = da_vedere.pop()
        if id_ in visti:
            continue
        visti.add(id_)
        for d in nodi[id_]["deps"]:
            if any(k["kind"] is None for k in d["dep_kinds"]):
                da_vedere.append(d["pkg"])
    # I crate del progetto (osf-*, osf_bridge) sono coperti dal LICENSE nella radice.
    return [p for p in dati["packages"] if p["id"] in visti and not p["name"].startswith("osf")]


def testi(p: dict) -> list[str]:
    cartella = Path(p["manifest_path"]).parent
    file = {f for f in cartella.iterdir() if f.is_file() and f.name.upper().startswith(NOMI)}
    if p["license_file"]:
        file.add(cartella / p["license_file"])
    # Codice C incluso in un sottoalbero (aws-lc-sys).
    file.update(cartella.glob("aws-lc/LICENSE"))
    if file:
        return [f.read_text("utf-8", "replace") for f in sorted(file)]
    # Il pacchetto dichiara la licenza ma non ne include il testo.
    licenza = p["license"] or ""
    if "Apache-2.0" in licenza:
        return [(RADICE / "LICENSE").read_text("utf-8")]
    if licenza == "MIT" and p["name"] in COPYRIGHT:
        return [f"MIT License\n\nCopyright (c) {COPYRIGHT[p['name']]}\n\n{MIT}"]
    raise SystemExit(f"{p['name']} {p['version']}: testo di licenza mancante ({licenza})")


def genera() -> str:
    per_testo: dict[str, set[str]] = defaultdict(set)
    for crate, bersaglio in product(CRATE, BERSAGLI):
        for p in pacchetti(crate, bersaglio):
            for testo in testi(p):
                pulito = "\n".join(r.rstrip() for r in testo.splitlines()).strip("\n")
                per_testo[pulito].add(f"{p['name']} {p['version']}")
    blocchi = sorted((sorted(nomi), testo) for testo, nomi in per_testo.items())
    return "\n".join(f"{SEGNO}{', '.join(nomi)}\n{testo}\n" for nomi, testo in blocchi)


def main() -> None:
    nuovo = genera()
    if "--controlla" in sys.argv[1:]:
        if not USCITA.exists() or USCITA.read_text("utf-8") != nuovo:
            raise SystemExit(f"{USCITA.relative_to(RADICE)} non e' aggiornato: lancia python tools/genera_licenze.py")
        return
    USCITA.parent.mkdir(parents=True, exist_ok=True)
    USCITA.write_text(nuovo, "utf-8", newline="\n")


if __name__ == "__main__":
    main()
