r"""
Il backup dentro una foto: il pacchetto cifrato (`app/foto.py`), i colori
(`app/web/foto.js`, eseguito con Node) e le rotte che li uniscono.

Il vettore `vettore/foto/` e' il contratto col telefono: `foto_test.dart` apre
la stessa immagine. Qui le foto sono piccole e senza JPG -- in Python non c'e'
niente per farli; la ricompressione vera e' stata misurata a mano, vedi
LEGGIMI.md -- e il disturbo si finge spostando i colori.

    tests\run.ps1
    py -3 tests\test_foto.py --scrivi     (rifa' il vettore)
"""

from __future__ import annotations
import asyncio
import base64
import json
import os
import random
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
import zlib
from pathlib import Path
from unittest import mock

_QUI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, _QUI)
sys.path.insert(0, os.path.join(os.path.dirname(_QUI), "VaultMind_Windows"))

import test_server_accesso as accesso  # noqa: E402
from app import foto, servizi  # noqa: E402
from app.crypto_store import VaultCorrupted, VaultStore, WrongPassword  # noqa: E402

_NODE = shutil.which("node")
_VETTORE = Path(_QUI) / "vettore" / "foto"
# Una taglia piccola solo per i test: con quelle vere sarebbero 12 megapixel.
TAGLIE = [[384, 8]]
MASTER = "vettore-di-prova-2026"

server = None
_NOSTRO = False


def setUpModule():
    global server, _NOSTRO
    if accesso.server is None:
        accesso.setUpModule()
        _NOSTRO = True
    server = accesso.server


def tearDownModule():
    if _NOSTRO:
        accesso.tearDownModule()


def node(**d):
    return json.loads(subprocess.run([_NODE, os.path.join(_QUI, "foto", "foto.js")],
                                     input=json.dumps(d).encode(), capture_output=True,
                                     timeout=120, check=True).stdout)


def disegna(w, h):
    """Una foto finta: sfumature, un cielo bruciato e un'ombra nera piena."""
    px = bytearray()
    for y in range(h):
        for x in range(w):
            if y < h // 5:
                px += bytes((255, 255, 255, 255))
            elif x < w // 6:
                px += bytes((0, 0, 0, 255))
            else:
                px += bytes((x * 255 // w, y * 255 // h, (x * y) % 97 + 60, 255))
    return bytes(px)


def png(px, w, h) -> bytes:
    def pezzo(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    righe = b"".join(b"\0" + bytes(b for i in range(w) for b in px[(y * w + i) * 4:(y * w + i) * 4 + 3])
                     for y in range(h))
    return (b"\x89PNG\r\n\x1a\n" + pezzo(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
            + pezzo(b"IDAT", zlib.compress(righe, 9)) + pezzo(b"IEND", b""))


def da_png(b: bytes):
    """Solo i PNG che scrive `png()` qui sopra: RGB, nessun filtro."""
    w, h = struct.unpack(">II", b[16:24])
    i, idat = 8, b""
    while i < len(b):
        n, t = struct.unpack(">I4s", b[i:i + 8])
        if t == b"IDAT":
            idat += b[i + 8:i + 8 + n]
        i += 12 + n
    r, px = zlib.decompress(idat), bytearray()
    for y in range(h):
        riga = r[y * (w * 3 + 1) + 1:(y + 1) * (w * 3 + 1)]
        for x in range(w):
            px += riga[x * 3:x * 3 + 3] + b"\xff"
    return bytes(px), w, h


class Pacchetto(unittest.TestCase):

    def setUp(self):
        self.chiave, self.sale = foto.derive_key(MASTER, b"s" * 16), b"s" * 16
        self.dati = foto.imballa(b'{"credentials": []}', self.chiave, self.sale, 1700000000123)

    def test_va_e_torna(self):
        p = foto.spacchetta(self.dati, MASTER)
        self.assertEqual((b'{"credentials": []}', self.chiave, self.sale, 1700000000123),
                         (p["contenuto"], p["chiave"], p["sale"], p["quando"]))

    def test_nonce_nuovo_ogni_volta(self):
        altro = foto.imballa(b'{"credentials": []}', self.chiave, self.sale, 1700000000123)
        self.assertNotEqual(self.dati, altro)

    def test_master_sbagliata_e_byte_ritoccati(self):
        with self.assertRaises(WrongPassword):
            foto.spacchetta(self.dati, MASTER + "x")
        for i in (10, len(self.dati) - 1):   # la data e il cifrato
            b = bytearray(self.dati)
            b[i] ^= 1
            with self.assertRaises(WrongPassword):
                foto.spacchetta(bytes(b), MASTER)

    def test_quello_che_non_e_nostro(self):
        for b in (b"", b"VMF1", b"x" * 200, self.dati[:-1], self.dati + b"x", b"VMF2" + self.dati[4:]):
            with self.assertRaises(VaultCorrupted):
                foto.spacchetta(b, MASTER)

    def test_una_bomba_non_si_gonfia(self):
        with mock.patch.object(foto, "MASSIMO_CHIARO", 1000):
            with self.assertRaises(VaultCorrupted):
                foto.spacchetta(foto.imballa(b'{"a":"' + b"x" * 5000 + b'"}', self.chiave, self.sale), MASTER)


@unittest.skipUnless(_NODE, "serve Node per eseguire foto.js")
class Colori(unittest.TestCase):

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="vm-foto-")
        self.addCleanup(shutil.rmtree, self.dir, ignore_errors=True)
        self.file = os.path.join(self.dir, "px")

    def leggi(self, px, w, h):
        Path(self.file).write_bytes(px)
        return node(op="leggi", px=self.file, w=w, h=h, taglie=TAGLIE)

    def scrivi(self, w, h, corpo):
        Path(self.file).write_bytes(disegna(w, h))
        node(op="scrivi", px=self.file, w=w, h=h, c=8, corpo=base64.b64encode(corpo).decode())
        return Path(self.file).read_bytes()

    def test_reed_solomon_fino_a_64(self):
        self.assertEqual([True] * 5, node(op="rs", guasti=[0, 1, 17, 63, 64]))
        # Oltre il limite deve dire «non lo so», mai restituire byte sbagliati.
        self.assertNotIn(False, node(op="rs", guasti=[65, 70, 90, 128, 255]))

    def test_dritta_girata_e_specchiata(self):
        corpo = b"VMF1" + struct.pack(">I", 200) + random.Random(3).randbytes(200)
        for w, h in ((384, 288), (288, 384)):
            px = self.scrivi(w, h, corpo)
            righe = [[px[(y * w + x) * 4:(y * w + x) * 4 + 4] for x in range(w)] for y in range(h)]
            girata = [list(r) for r in zip(*righe[::-1])]
            for nome, m in (("dritta", righe), ("girata", girata), ("capovolta", [r[::-1] for r in righe[::-1]]),
                            ("specchiata", [r[::-1] for r in righe])):
                with self.subTest(w=w, verso=nome):
                    r = self.leggi(b"".join(b"".join(x) for x in m), len(m[0]), len(m))
                    self.assertEqual(corpo, base64.b64decode(r.get("corpo", "")))

    def test_disturbo_e_foto_senza_niente(self):
        corpo = b"VMF1" + struct.pack(">I", 200) + bytes(200)
        px = bytearray(self.scrivi(384, 288, corpo))
        caso = random.Random(5)
        for i in range(0, len(px), 4):
            for k in range(3):
                px[i + k] = max(0, min(255, px[i + k] + caso.randint(-9, 9)))
        self.assertEqual(corpo, base64.b64decode(self.leggi(bytes(px), 384, 288).get("corpo", "")))
        self.assertEqual({"errore": "nessuna"}, self.leggi(disegna(384, 288), 384, 288))
        # Meta' foto coperta: c'era qualcosa, ma non torna. Mai byte sbagliati.
        for i in range(len(px) // 2, len(px), 4):
            px[i:i + 3] = b"\x80\x80\x80"
        self.assertIn("errore", self.leggi(bytes(px), 384, 288))

    def test_la_misura_basta_sempre(self):
        for byte, c, lato in ((3000, 16, 4032), (12000, 12, 4032), (30000, 8, 4032), (55000, 8, 5184), (75000, 8, 6048)):
            m = node(op="misure", w=4000, h=3000, byte=byte)
            self.assertEqual((c, lato), (m["c"], max(m["w"], m["h"])))
            self.assertEqual(0, min(m["w"], m["h"]) % 96)
        self.assertIsNone(node(op="misure", w=4000, h=3000, byte=200000))
        self.assertLess(node(op="misure", w=900, h=1600, byte=3000)["w"], 4032)

    def test_vettore(self):
        atteso = json.loads((_VETTORE / "atteso.json").read_text(encoding="utf-8"))
        px, w, h = da_png((_VETTORE / "vettore.png").read_bytes())
        r = self.leggi(px, w, h)
        p = foto.spacchetta(base64.b64decode(r["corpo"]), atteso["master"])
        self.assertEqual(atteso["quando"], p["quando"])
        self.assertEqual(atteso["contenuto"], json.loads(p["contenuto"]))


class Rotte(unittest.TestCase):
    """Dal vault alla foto e ritorno, passando per il server."""

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="vm-foto-")
        self.addCleanup(shutil.rmtree, self.dir, ignore_errors=True)
        self.path = os.path.join(self.dir, "vault.json")
        self.store = VaultStore(self.path)
        self.store.create(MASTER)
        self.store.add("Banca", [{"label": "password", "value": "però€"}], [])
        self.store.imposta_radice("chiave_del_futuro", {"a": 1})
        # L'indice basta che ci sia: quello vero caricherebbe il modello.
        for chi, nome, v in ((server, "DEFAULT_VAULT", self.path),
                             (server.S, "store", self.store), (server.S, "index", object())):
            p = mock.patch.object(chi, nome, v)
            p.start()
            self.addCleanup(p.stop)
        server._freno_azzera()
        self.addCleanup(server._freno_azzera)

    def apri(self, dati, master=MASTER, conferma=False):
        return server.foto_apri(server.FotoIn(dati=dati, master=master, conferma=conferma))

    def test_giro_completo(self):
        r = server.foto_prepara()
        self.assertEqual(1, r["voci"])
        with self.assertRaises(server.HTTPException):      # a vault aperto no
            self.apri(r["dati"])
        self.store.add("Nata dopo la foto", [], [])
        self.store.lock()
        prima = Path(self.path).read_bytes()
        with self.assertRaises(server.HTTPException) as e:
            self.apri(r["dati"], "un'altra-master", True)
        self.assertEqual(403, e.exception.status_code)
        self.assertEqual(1, server._freno["sbagliate"])
        self.assertEqual(1, self.apri(r["dati"])["voci"])
        self.assertEqual(prima, Path(self.path).read_bytes())   # solo guardato
        self.assertTrue(self.apri(r["dati"], conferma=True)["copia"])
        s = VaultStore(self.path)
        s.unlock(MASTER)
        self.assertEqual(["Banca"], [c.title for c in s.entries])
        self.assertEqual("però€", s.entries[0].fields[0].value)
        self.assertEqual({"a": 1}, s.radice("chiave_del_futuro"))

    def test_dati_che_non_c_entrano(self):
        self.store.lock()
        for d in ("", "non base64!", base64.b64encode(b"x" * 90).decode()):
            with self.assertRaises(server.HTTPException) as e:
                self.apri(d)
            self.assertEqual(400, e.exception.status_code)
        self.assertEqual(0, server._freno["sbagliate"])

    def test_un_vault_storto_non_prende_il_posto_di_uno_buono(self):
        self.store.lock()
        prima = Path(self.path).read_bytes()
        chiave = foto.derive_key(MASTER, b"s" * 16)
        for c in (b"{}", b'{"credentials": 3}', b'{"credentials": [1]}'):
            with self.assertRaises(server.HTTPException) as e:
                self.apri(base64.b64encode(foto.imballa(c, chiave, b"s" * 16)).decode(), conferma=True)
            self.assertEqual(400, e.exception.status_code)
        self.assertEqual(prima, Path(self.path).read_bytes())

    def test_salva_solo_immagini(self):
        class R:
            def __init__(self, b):
                self.b = b

            async def body(self):
                return self.b
        os.makedirs(os.path.join(self.dir, "Downloads"))
        with mock.patch.object(server.Path, "home", return_value=Path(self.dir)):
            r = asyncio.run(server.foto_salva(R(b"\xff\xd8\xff" + b"x" * 50)))
            self.assertTrue(r["path"].endswith(".jpg") and os.path.isfile(r["path"]))
            with self.assertRaises(server.HTTPException):
                asyncio.run(server.foto_salva(R(b"MZ" + b"x" * 50)))


class Tinte(unittest.TestCase):

    def test_la_pagina_ha_i_colori_del_telefono(self):
        pagina = (Path(_QUI).parent / "VaultMind_Windows/app/web/index.html").read_text(encoding="utf-8").upper()
        for tema, coppie in json.loads((Path(_QUI) / "vettore" / "tinte.json").read_text(encoding="utf-8")).items():
            for i, coppia in enumerate(coppie):
                for c in coppia:
                    with self.subTest(tema=tema, tinta=i):
                        self.assertIn("#" + c, pagina)


class Servizi(unittest.TestCase):

    def test_vettore(self):
        for c in json.loads((Path(_QUI) / "vettore" / "servizi.json").read_text(encoding="utf-8")):
            with self.subTest(**c):
                self.assertEqual(c["servizio"], servizi.servizio_di(c["titolo"], c["campi"]))

    def test_elenco_allineato_alla_sorgente(self):
        r = subprocess.run([sys.executable, str(Path(_QUI).parent / "design" / "genera_servizi.py"), "--verifica"],
                           capture_output=True, text=True)
        self.assertEqual(0, r.returncode, r.stdout + r.stderr)


def scrivi_vettore():
    contenuto = {"credentials": [{"id": 1, "title": "Caffè", "tags": [], "critical": False,
                                  "fields": [{"label": "password", "value": "però€🔑"}]}],
                 "chiave_del_futuro": [1, 2]}
    sale = bytes(range(16))
    corpo = foto.imballa(json.dumps(contenuto).encode(), foto.derive_key(MASTER, sale), sale, 1782316800000)
    with tempfile.TemporaryDirectory() as d:
        f = os.path.join(d, "px")
        Path(f).write_bytes(disegna(384, 288))
        node(op="scrivi", px=f, w=384, h=288, c=8, corpo=base64.b64encode(corpo).decode())
        _VETTORE.mkdir(parents=True, exist_ok=True)
        (_VETTORE / "vettore.png").write_bytes(png(Path(f).read_bytes(), 384, 288))
    (_VETTORE / "atteso.json").write_text(json.dumps(
        {"master": MASTER, "quando": 1782316800000, "taglie": TAGLIE, "contenuto": contenuto},
        ensure_ascii=False, indent=1) + "\n", encoding="utf-8", newline="\n")


if __name__ == "__main__":
    if "--scrivi" in sys.argv:
        scrivi_vettore()
    else:
        unittest.main()
