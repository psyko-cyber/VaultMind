"""Il backup dentro una foto: qui si prepara e si riapre il pacchetto cifrato.

Chi lo scrive nei colori della foto è `web/foto.js` (nella finestra dell'app) e
`foto.dart` (sul telefono); il contratto è in `tests/vettore/LEGGIMI.md`.

Perché non si mette nella foto il file del vault così com'è: in una foto da 12
milioni di pixel ci stanno 35 KB, e 800 voci cifrate ne pesano 110. Il cifrato
non si comprime, quindi si comprime PRIMA e si cifra di nuovo, con la stessa
chiave (quella della master, che resta l'unica cosa da ricordare) e un nonce
nuovo. L'AAD è l'intestazione intera: data e sale non si possono ritoccare.

    "VMF1" · lunghezza del resto (4 byte) · quando, in ms (8) ·
    lunghezza del sale (1) · sale · nonce (12) · cifrato col tag in coda

I parametri di Argon2id non ci sono scritti: sono quelli del vault. Se un
giorno cambiano, cambia anche la magia.
"""

from __future__ import annotations

import json
import os
import struct
import time
import zlib

from cryptography.hazmat.primitives.ciphers.aead import AESGCM

from .crypto_store import VaultCorrupted, WrongPassword, derive_key

MAGIA = b"VMF1"
_AAD = b"vaultmind-foto"
# Un vault di mille voci sta in 300 KB: oltre è un file fatto per esplodere
# (lo può fabbricare solo chi ha la master, ma un tetto non costa niente).
MASSIMO_CHIARO = 64 * 1024 * 1024


def imballa(contenuto: bytes, chiave: bytes, sale: bytes, quando: int | None = None) -> bytes:
    """`contenuto`: il JSON in chiaro del vault, quello che sta nel file."""
    nonce = os.urandom(12)
    stretto = zlib.compress(contenuto, 9)
    testa = struct.pack(">4sIQB", MAGIA, 8 + 1 + len(sale) + 12 + len(stretto) + 16,
                        quando if quando is not None else int(time.time() * 1000),
                        len(sale)) + sale + nonce
    return testa + AESGCM(chiave).encrypt(nonce, stretto, _AAD + testa)


def spacchetta(dati: bytes, master: str) -> dict:
    """`{contenuto, chiave, sale, quando}`. Solleva `VaultCorrupted` se non è un
    pacchetto dei nostri, `WrongPassword` se la master non lo apre."""
    try:
        magia, resto, quando, ls = struct.unpack_from(">4sIQB", dati)
        fine = 17 + ls + 12
        if magia != MAGIA or len(dati) != 8 + resto or ls < 8 or len(dati) < fine + 16:
            raise ValueError
    except (struct.error, ValueError) as exc:
        raise VaultCorrupted("In questa foto non c'è un backup di VaultMind.") from exc
    testa, sale, nonce = dati[:fine], dati[17:17 + ls], dati[17 + ls:fine]
    chiave = derive_key(master, sale)
    try:
        stretto = AESGCM(chiave).decrypt(nonce, dati[fine:], _AAD + testa)
    except Exception as exc:
        raise WrongPassword("Master password errata.") from exc
    try:
        d = zlib.decompressobj()
        contenuto = d.decompress(stretto, MASSIMO_CHIARO)
        if not d.eof or not isinstance(json.loads(contenuto.decode("utf-8")), dict):
            raise ValueError
    except Exception as exc:
        raise VaultCorrupted("Il backup in questa foto non è leggibile.") from exc
    return {"contenuto": contenuto, "chiave": chiave, "sale": sale, "quando": quando}
