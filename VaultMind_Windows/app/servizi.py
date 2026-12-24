"""Di che servizio è una voce: «Gmail di Anna» → gmail.

Serve solo a disegnare l'icona giusta al posto dell'iniziale. Le icone stanno
già dentro l'app (`web/servizi.json`, fatto da `design/genera_servizi.py`):
niente viene chiesto a Internet, che altrimenti saprebbe cosa c'è nel vault.

Prima l'indirizzo, poi il titolo. L'indirizzo vince perché non è ambiguo:
«Posta» con dentro mail.google.com è Gmail. Nel titolo vince il nome più lungo
(«Amazon Prime Video» è Prime Video, non Amazon). Meglio nessuna icona che
quella sbagliata: chi vede il logo di un altro servizio non si fida più.

È lo stesso codice di `mobile/lib/servizi.dart`, e i casi di
`tests/vettore/servizi.json` li provano tutti e due.
"""

from __future__ import annotations

import functools
import json
import re
import unicodedata
from pathlib import Path
from typing import Iterable, Optional

_ELENCO = Path(__file__).parent / "web" / "servizi.json"
_PAROLE = re.compile(r"[a-z0-9]+")
_ETICHETTA = re.compile(r"\b(url|uri|sito|link|web|website|indirizzo web|pagina)\b", re.I)
_OSPITE = re.compile(r"^\s*(?:[a-z][a-z0-9+.-]*://)?(?:[^/?#@\s]*@)?([a-z0-9-]+(?:\.[a-z0-9-]+)+)(?=[:/?#\s]|$)", re.I)


@functools.lru_cache(maxsize=1)
def _tabelle() -> tuple:
    nomi, esatti, domini, lungo = {}, {}, {}, 1
    try:
        servizi = json.loads(_ELENCO.read_text(encoding="utf-8"))
    except Exception:
        servizi = {}   # senza l'elenco restano le iniziali: non è un errore
    for chiave, s in servizi.items():
        for n in s["nomi"]:
            (esatti if n.startswith("=") else nomi)[n.lstrip("=")] = chiave
            lungo = max(lungo, n.count(" ") + 1)
        for d in s["domini"]:
            domini[d] = chiave
    return nomi, esatti, domini, lungo


# «Password dell'ufficio» non è una voce della Dell.
_DELL = re.compile(r"\bdell['’`´]")


def parole(testo: str) -> list:
    s = unicodedata.normalize("NFD", _DELL.sub(" ", testo.lower()))
    return _PAROLE.findall("".join(c for c in s if not unicodedata.combining(c)))


def ospite(valore: str) -> Optional[str]:
    """`https://www.Esempio.it/login` → `www.esempio.it`."""
    m = _OSPITE.match(valore or "")
    # Un indirizzo vero non supera 253 caratteri: uno finto da 100 KB pieno di
    # punti terrebbe fermo l'elenco per secondi.
    return m.group(1).lower() if m and len(m.group(1)) <= 253 else None


def _da_ospite(h: str) -> Optional[str]:
    domini = _tabelle()[2]
    pezzi = h.split(".")
    for i in range(len(pezzi) - 1):          # dal più preciso: mail.google.com
        s = domini.get(".".join(pezzi[i:]))
        if s:
            return s
    return None


@functools.lru_cache(maxsize=4096)
def _da_titolo(titolo: str) -> Optional[str]:
    nomi, esatti, _, lungo = _tabelle()
    p = parole(titolo)
    tutto = " ".join(p)
    if tutto in esatti:
        return esatti[tutto]
    for quante in range(min(lungo, len(p)), 0, -1):
        for i in range(len(p) - quante + 1):
            s = nomi.get(" ".join(p[i:i + quante]))
            if s:
                return s
    return None


def servizio_di(titolo: str, campi: Iterable) -> Optional[str]:
    """`campi`: coppie (etichetta, valore). Torna la chiave del servizio."""
    for etichetta, valore in campi:
        # Solo dove c'è scritto un indirizzo: «mario@gmail.com» come utente di
        # Netflix non vuol dire che la voce è Gmail.
        if "://" in valore[:12] or _ETICHETTA.search(etichetta):
            h = ospite(valore)
            s = _da_ospite(h) if h else None
            if s:
                return s
    return _da_titolo(titolo)
