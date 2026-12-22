r"""
A chi si crede, e cosa esce dal PC senza che nessuno l'abbia chiesto.

Dal pentest del 22/12/2026: l'estensione che consegnava il token a chiunque
rispondesse, la master provata senza limiti da «cambia password», il testo
dell'import mandato all'assistente senza chiedere, il modello vocale scaricato
di nascosto.

    tests\run.ps1
"""

from __future__ import annotations
import hashlib
import hmac
import os
import shutil
import sys
import tempfile
import types
import unittest
from unittest import mock

_QUI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, _QUI)
sys.path.insert(0, os.path.join(os.path.dirname(_QUI), "VaultMind_Windows"))

import test_server_accesso as accesso  # noqa: E402  (il server e `chiama`)
from app import transcribe  # noqa: E402
from app.crypto_store import VaultStore  # noqa: E402

server = None
_NOSTRO = False
ORIGINE = "chrome-extension://" + "a" * 32


def setUpModule():
    global server, _NOSTRO
    if accesso.server is None:
        accesso.setUpModule()
        _NOSTRO = True
    server = accesso.server


def tearDownModule():
    if _NOSTRO:
        accesso.tearDownModule()


class ProvaDellApp(unittest.TestCase):

    def setUp(self):
        self.hash = hashlib.sha256(b"token-di-prova").hexdigest()
        p = mock.patch.object(server, "_ext_registry", return_value=[
            {"origin": ORIGINE, "token_hash": self.hash}])
        p.start()
        self.addCleanup(p.stop)

    def _prova(self, sfida, origine=ORIGINE):
        richiesta = types.SimpleNamespace(headers={"origin": origine})
        return server.pair_prova(server.PairProvaIn(sfida=sfida), richiesta)

    def test_risponde_solo_chi_sa_l_hash_del_token(self):
        sfida = "ab" * 32
        attesa = hmac.new(self.hash.encode(), b"vaultmind-app:" + sfida.encode(),
                          hashlib.sha256).hexdigest()
        self.assertEqual(self._prova(sfida), {"prova": attesa})
        self.assertNotEqual(self._prova("cd" * 32)["prova"], attesa)

    def test_chi_non_e_abbinato_non_riceve_niente(self):
        for origine in ("", "chrome-extension://" + "b" * 32, "https://esempio.it"):
            with self.assertRaises(server.HTTPException) as e:
                self._prova("ab" * 32, origine)
            self.assertEqual(e.exception.status_code, 404)

    def test_sfide_fuori_misura(self):
        for sfida in ("", "corta", "x" * 129):
            with self.assertRaises(server.HTTPException):
                self._prova(sfida)

    def test_non_serve_il_token_ma_la_rete_non_ci_arriva(self):
        # 422: è arrivata all'endpoint (il corpo è vuoto), senza token.
        stato, h, _ = accesso.chiama("POST", "/api/pair/prova", {"origin": ORIGINE})
        self.assertEqual(stato, 422)
        self.assertEqual(h.get("access-control-allow-origin"), ORIGINE)
        stato, h, _ = accesso.chiama("POST", "/api/pair/prova", {"origin": "https://esempio.it"})
        self.assertNotIn("access-control-allow-origin", h)
        stato, _, _ = accesso.chiama("POST", "/api/pair/prova", {"origin": ORIGINE},
                                     host="ladro.example")
        self.assertEqual(stato, 403)


class ConVaultAperto(unittest.TestCase):

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="vm-fiducia-")
        self.addCleanup(shutil.rmtree, self.dir, True)
        store = VaultStore(os.path.join(self.dir, "vault.json"))
        store.create("master-di-prova-1")
        for campo, valore in (("store", store), ("index", mock.Mock())):
            p = mock.patch.object(server.S, campo, valore)
            p.start()
            self.addCleanup(p.stop)
        self.addCleanup(server._freno_azzera)
        server._freno_azzera()

    def test_cambia_master_ha_lo_stesso_freno_dello_sblocco(self):
        corpo = server.ChangeMasterIn(old_master="sbagliata", new_master="cavallo-pila-graffetta")
        codici = []
        for _ in range(7):
            with self.assertRaises(server.HTTPException) as e:
                server.change_master(corpo)
            codici.append(e.exception.status_code)
        self.assertEqual(codici[:5], [403] * 5)
        self.assertEqual(codici[-1], 429)
        # E anche con quella giusta si aspetta: altrimenti si saprebbe che lo è.
        with self.assertRaises(server.HTTPException) as e:
            server.change_master(server.ChangeMasterIn(
                old_master="master-di-prova-1", new_master="cavallo-pila-graffetta"))
        self.assertEqual(e.exception.status_code, 429)

    def test_le_password_vanno_all_assistente_solo_se_lo_chiedi(self):
        testo = "Google\nmario@gmail.com\npassword: Abc12345"
        with mock.patch.object(server.llm, "extract_entries", return_value=[]) as llm, \
                mock.patch.object(server, "_load_settings", return_value={"use_ollama": True}):
            server.import_parse(server.ImportParseIn(text=testo))
            llm.assert_not_called()
            server.import_parse(server.ImportParseIn(text=testo, assistente=True))
            llm.assert_called_once()

    def test_appunti(self):
        with mock.patch.object(server.appunti, "copia", return_value=True) as copia:
            r = server.copia_appunti(server.AppuntiIn(testo="x"))
            self.assertTrue(r["ok"])
            copia.assert_called_once_with("x")
            with mock.patch.object(server.S, "store", None):
                with self.assertRaises(server.HTTPException):
                    server.copia_appunti(server.AppuntiIn(testo="x"))
            copia.assert_called_once()


class Impostazioni(unittest.TestCase):
    """«Non riesco a leggerle» non è «mancano»: chi le legge spesso poi le
    riscrive, e l'identità del PC se ne andava coi telefoni collegati."""

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="vm-imp-")
        self.addCleanup(shutil.rmtree, self.dir, True)
        self.path = os.path.join(self.dir, "settings.json")
        p = mock.patch.object(server, "SETTINGS_PATH", self.path)
        p.start()
        self.addCleanup(p.stop)

    def test_un_file_occupato_non_diventa_quello_di_serie(self):
        server._save_settings({"aggiornamenti": False, "sync": {"id": "io"}})
        server._load_settings()
        with mock.patch("builtins.open", side_effect=PermissionError(13, "occupato")), \
                mock.patch.object(server.time, "sleep"):
            s = server._load_settings()
        self.assertEqual((s["aggiornamenti"], s["sync"]), (False, {"id": "io"}))

    def test_un_file_rovinato_si_mette_da_parte(self):
        with open(self.path, "w") as f:
            f.write('{"aggiornamenti": fal')
        self.assertTrue(server._load_settings()["aggiornamenti"])
        self.assertTrue(os.path.exists(self.path + ".rovinato"))

    def test_letture_e_scritture_insieme(self):
        import threading
        server._save_settings({"sync": {"id": "io"}, "n": -1})
        strane, basta = [], threading.Event()

        def leggi():
            while not basta.is_set():
                if server._load_settings().get("sync") != {"id": "io"}:
                    strane.append(1)

        filo = threading.Thread(target=leggi)
        filo.start()
        try:
            for n in range(150):
                server._save_settings({"sync": {"id": "io"}, "n": n})
        finally:
            basta.set()
            filo.join(10)
        self.assertEqual(strane, [])


class TipiDeiFile(unittest.TestCase):
    def test_un_mime_types_ostile_non_cambia_gli_script(self):
        """`mimetypes.init([])` sembrava bastare e non bastava: qui si guarda
        l'effetto, in un processo pulito."""
        import subprocess
        with tempfile.TemporaryDirectory() as d:
            ostile = os.path.join(d, "mime.types")
            with open(ostile, "w") as f:
                f.write("text/plain js css png woff2\n")
            codice = ("import mimetypes, sys; mimetypes.knownfiles=[sys.argv[1]]; "
                      "from app import server; "
                      "print([mimetypes.guess_type('x'+e)[0] for e in ('.js','.png','.woff2')])")
            r = subprocess.run([sys.executable, "-c", codice, ostile], text=True,
                               capture_output=True, timeout=60,
                               cwd=os.path.dirname(os.path.dirname(server.__file__)),
                               env={**os.environ, "VAULTMIND_FILE": os.path.join(d, "v.json")})
        self.assertIn("['text/javascript', 'image/png', 'font/woff2']", r.stdout, r.stderr[-800:])


class ModelloVocale(unittest.TestCase):

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="vm-voce-")
        self.addCleanup(shutil.rmtree, self.dir, True)
        with open(os.path.join(self.dir, "model.bin"), "wb") as f:
            f.write(b"finto")

    def test_impronte(self):
        giuste = {"model.bin": hashlib.sha256(b"finto").hexdigest()}
        self.assertTrue(transcribe.impronte_giuste(self.dir, giuste))
        self.assertFalse(transcribe.impronte_giuste(self.dir))           # quelle vere
        self.assertFalse(transcribe.impronte_giuste(self.dir, {"altro": "0"}))

    def test_un_modello_diverso_non_si_carica(self):
        with mock.patch.object(transcribe, "_MODEL", None), \
                mock.patch.object(transcribe, "_cartella_modello", return_value=self.dir):
            with self.assertRaises(RuntimeError):
                transcribe._get_model()

    def test_senza_modello_non_si_scarica_da_soli(self):
        with mock.patch.object(transcribe, "_MODEL", None), \
                mock.patch.object(transcribe, "_cartella_modello", return_value=None), \
                mock.patch.object(transcribe, "scarica_modello") as scarica:
            with self.assertRaises(transcribe.ModelloMancante):
                transcribe._get_model()
            scarica.assert_not_called()

    @unittest.skipUnless(transcribe.available(), "faster-whisper non installato")
    def test_cercare_il_modello_non_tocca_la_rete(self):
        import socket
        with mock.patch.object(socket.socket, "connect", side_effect=AssertionError("rete!")), \
                mock.patch.object(socket, "getaddrinfo", side_effect=AssertionError("rete!")):
            transcribe._cartella_modello()


if __name__ == "__main__":
    unittest.main()
