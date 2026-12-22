r"""
Il vault toccato da più fili insieme, e il cambio della master.

Nasce dal pentest del 22/12/2026. Ogni richiesta della pagina gira in un filo
suo, il sync in un altro: fino alla 7.4 niente impediva a due scritture di
pestarsi, e si perdeva una voce o, col cambio della master nel mezzo, tutto il
vault. Qui l'incontro non si lascia al caso: si ferma una scrittura a metà e
si guarda cosa fa l'altra.

    tests\run.ps1
"""

from __future__ import annotations
import os
import shutil
import sys
import tempfile
import threading
import unittest
from unittest import mock

_QUI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(_QUI), "VaultMind_Windows"))

from app import crypto_store as cs  # noqa: E402
from app.crypto_store import VaultStore, WrongPassword  # noqa: E402

VECCHIA, NUOVA = "master-di-prova-1", "master-di-prova-2"


def campi(v):
    return [{"label": "Password", "value": v}]


class ConVault(unittest.TestCase):

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="vm-corse-")
        self.path = os.path.join(self.dir, "vault.json")
        self.store = VaultStore(self.path)
        self.store.create(VECCHIA)
        self.store.add("Prima", campi("1"), [])

    def tearDown(self):
        shutil.rmtree(self.dir, ignore_errors=True)

    def riapre(self, master, path=None):
        s = VaultStore(path or self.path)
        s.unlock(master)
        return [c.title for c in s.entries]


class DueInsieme(ConVault):

    def _durante_una_scrittura(self, prima, seconda):
        """Fa partire `seconda` mentre `prima` sta scrivendo sul disco."""
        vera, dentro, errori = cs.scrivi_atomico, threading.Event(), []

        def lenta(path, dati):
            if not dentro.is_set():
                dentro.set()
                altro.join(0.3)      # se il lucchetto non c'è, passa adesso
            vera(path, dati)

        def lancia():
            dentro.wait(10)
            try:
                seconda()
            except Exception as exc:
                errori.append(exc)

        altro = threading.Thread(target=lancia)
        altro.start()
        with mock.patch.object(cs, "scrivi_atomico", side_effect=lenta):
            prima()
            altro.join(30)
        self.assertFalse(altro.is_alive())
        return errori

    def test_cambio_della_master_mentre_si_salva(self):
        errori = self._durante_una_scrittura(
            lambda: self.store.add("Durante", campi("2"), []),
            lambda: self.store.change_master(VECCHIA, NUOVA))
        self.assertEqual(errori, [])
        self.assertEqual(sorted(self.riapre(NUOVA)), ["Durante", "Prima"])

    def test_si_salva_mentre_cambia_la_master(self):
        errori = self._durante_una_scrittura(
            lambda: self.store.change_master(VECCHIA, NUOVA),
            lambda: self.store.add("Durante", campi("2"), []))
        self.assertEqual(errori, [])
        self.assertEqual(sorted(self.riapre(NUOVA)), ["Durante", "Prima"])

    def test_la_fusione_non_cancella_quello_appena_salvato(self):
        letto = self.store.scritture
        voci = self.store.entries
        self.store.add("Appena salvata", campi("2"), [])
        self.assertIsNone(self.store.applica_fusione(voci, [], [], se_scritture=letto))
        self.assertIn("Appena salvata", self.riapre(VECCHIA))
        self.assertEqual(
            self.store.applica_fusione(voci, [], [], se_scritture=self.store.scritture),
            self.store.scritture)

    def test_tanti_fili_non_perdono_niente(self):
        fili = [threading.Thread(target=self.store.add, args=(f"V{i}", campi("x"), []))
                for i in range(20)]
        [f.start() for f in fili]
        [f.join(30) for f in fili]
        self.assertEqual(len(self.riapre(VECCHIA)), 21)
        self.assertEqual(len({c.id for c in self.store.entries}), 21)


class DiscoCheRifiuta(ConVault):

    def test_se_non_si_scrive_la_memoria_torna_com_era(self):
        voce = self.store.entries[0]
        with mock.patch.object(cs, "scrivi_atomico", side_effect=OSError("disco pieno")):
            for prova in (lambda: self.store.add("Mai scritta", campi("2"), []),
                          lambda: self.store.update(voce.id, "Altro", campi("9"), []),
                          lambda: self.store.delete(voce.id),
                          lambda: self.store.clear(),
                          lambda: self.store.change_master(VECCHIA, NUOVA)):
                with self.assertRaises(OSError):
                    prova()
                self.assertEqual([(c.title, c.fields[0].value) for c in self.store.entries],
                                 [("Prima", "1")])
        # Lo stesso oggetto lo tiene anche l'indice della ricerca: se restasse
        # cambiato, la chat mostrerebbe una password mai salvata.
        self.assertEqual((voce.title, voce.fields[0].value), ("Prima", "1"))
        self.store.add("Dopo", campi("3"), [])
        self.assertEqual(sorted(self.riapre(VECCHIA)), ["Dopo", "Prima"])

    def test_un_antivirus_che_tiene_il_file_non_fa_fallire(self):
        vero, giri = os.replace, []

        def occupato(a, b):
            giri.append(1)
            if len(giri) < 3:
                raise PermissionError(5, "Accesso negato")
            vero(a, b)

        with mock.patch.object(cs.os, "replace", side_effect=occupato):
            self.store.add("Dopo", campi("3"), [])
        self.assertEqual(len(self.riapre(VECCHIA)), 2)
        self.assertEqual([n for n in os.listdir(self.dir) if n.endswith(".tmp")], [])


class CopieEMaster(ConVault):

    def _copia(self, motivo):
        return os.path.join(cs.cartella_copie(self.path),
                            os.path.basename(cs.copia_di_sicurezza(self.path, motivo)))

    def test_la_vecchia_master_non_apre_piu_le_copie(self):
        copia = self._copia("apertura")
        os.utime(copia, (1_700_000_000, 1_700_000_000))
        self.store.add("Dopo la copia", campi("2"), [])
        self.assertEqual(self.store.change_master(VECCHIA, NUOVA), 0)
        with self.assertRaises(WrongPassword):
            self.riapre(VECCHIA, copia)
        self.assertEqual(self.riapre(NUOVA, copia), ["Prima"])   # il contenuto di allora
        self.assertEqual(int(os.path.getmtime(copia)), 1_700_000_000)

    def test_una_copia_di_un_altra_master_resta_dov_e(self):
        self._copia("apertura")
        altra = self._copia("ripristino")
        with open(altra, "wb") as f:
            f.write(b"non si legge")
        self.assertEqual(self.store.change_master(VECCHIA, NUOVA), 1)
        with open(altra, "rb") as f:
            self.assertEqual(f.read(), b"non si legge")

    def test_master_sbagliata_non_tocca_niente(self):
        copia = self._copia("apertura")
        with open(copia, "rb") as f:
            prima = f.read()
        with self.assertRaises(WrongPassword):
            self.store.change_master("non è questa", NUOVA)
        with open(copia, "rb") as f:
            self.assertEqual(f.read(), prima)
        self.assertEqual(self.riapre(VECCHIA), ["Prima"])


if __name__ == "__main__":
    unittest.main()
