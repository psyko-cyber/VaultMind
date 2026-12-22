r"""
Due cose che si provano solo con Windows vero: chi ha la porta di VaultMind, e
cosa resta negli appunti.

Tutt'e due girano in un processo a parte. Il launcher perché all'import apre il
suo log accanto al vault (qui la cartella utente è finta); gli appunti perché
stanno in una **window station** loro: quelli dell'utente non si toccano.

    tests\run.ps1
"""

from __future__ import annotations
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import textwrap
import unittest

_QUI = os.path.dirname(os.path.abspath(__file__))
_APP = os.path.join(os.path.dirname(_QUI), "VaultMind_Windows")


def esegui(codice: str, *argomenti: str) -> str:
    casa = tempfile.mkdtemp(prefix="vm-casa-")
    try:
        r = subprocess.run([sys.executable, "-c", textwrap.dedent(codice), _APP, *argomenti],
                           capture_output=True, timeout=60, text=True, encoding="utf-8",
                           env={**os.environ, "USERPROFILE": casa, "PYTHONIOENCODING": "utf-8"})
    finally:
        shutil.rmtree(casa, ignore_errors=True)
    if r.returncode:
        raise AssertionError(r.stderr[-2000:])
    return r.stdout.strip()


_LAUNCHER = """
    import sys; sys.path.insert(0, sys.argv[1])
    import vaultmind_launcher as l
    l.PORT = int(sys.argv[2])
"""


class Porta(unittest.TestCase):
    """Fino alla 7.4 bastava che alla porta rispondesse qualcuno: la finestra
    di VaultMind si apriva sulla SUA pagina (pentest del 22/12/2026)."""

    def test_porta_di_un_altro_niente_finestra(self):
        with socket.socket() as ladro:
            ladro.bind(("127.0.0.1", 0))
            ladro.listen()
            fuori = esegui(_LAUNCHER + """
    import types
    aperte = []
    sys.modules["webview"] = types.SimpleNamespace(
        create_window=lambda *a, **k: aperte.append(a), start=lambda *a, **k: None)
    l._porta_occupata = lambda: print("avvisato")
    vera = l._prendi_porta
    l._prendi_porta = lambda: vera(attesa=0.5)
    l.main()
    print("finestre", len(aperte))
""", str(ladro.getsockname()[1]))
        self.assertIn("avvisato", fuori)
        self.assertIn("finestre 0", fuori)

    def test_porta_libera_e_poi_nessuno_la_ruba(self):
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            porta = s.getsockname()[1]
        fuori = esegui(_LAUNCHER + """
    import socket
    mio = l._prendi_porta(attesa=0.5)
    print("mia", mio is not None)
    for opzione in (None, socket.SO_REUSEADDR):
        s = socket.socket()
        if opzione: s.setsockopt(socket.SOL_SOCKET, opzione, 1)
        try: s.bind(("127.0.0.1", l.PORT)); print("RUBATA")
        except OSError: print("no")
""", str(porta))
        self.assertEqual(fuori.splitlines(), ["mia True", "no", "no"])


_STAZIONE = """
    import ctypes, sys, time
    from ctypes import wintypes as w
    sys.path.insert(0, sys.argv[1])
    u = ctypes.WinDLL("user32", use_last_error=True)
    u.CreateWindowStationW.restype = w.HANDLE
    u.CreateWindowStationW.argtypes = [w.LPCWSTR, w.DWORD, w.DWORD, w.LPVOID]
    u.SetProcessWindowStation.argtypes = [w.HANDLE]
    u.CreateDesktopW.restype = w.HANDLE
    u.CreateDesktopW.argtypes = [w.LPCWSTR, w.LPVOID, w.LPVOID, w.DWORD, w.DWORD, w.LPVOID]
    u.SetThreadDesktop.argtypes = [w.HANDLE]
    st = u.CreateWindowStationW(None, 0, 0x37F, None)
    if not st or not u.SetProcessWindowStation(st):
        print("SALTA"); sys.exit()
    d = u.CreateDesktopW("prova", None, None, 0, 0x1FF, None)
    if not d or not u.SetThreadDesktop(d):
        print("SALTA"); sys.exit()
    from app import appunti
    k = ctypes.WinDLL("kernel32")
    k.GlobalLock.restype = w.LPVOID; k.GlobalLock.argtypes = [w.HGLOBAL]
    k.GlobalUnlock.argtypes = [w.HGLOBAL]
    u.GetClipboardData.restype = w.HANDLE
    def leggi(formato=13):
        assert u.OpenClipboard(None)
        try:
            h = u.GetClipboardData(formato)
            if not h: return None
            p = k.GlobalLock(h)
            try: return ctypes.wstring_at(p) if formato == 13 else ctypes.string_at(p, 4)
            finally: k.GlobalUnlock(h)
        finally: u.CloseClipboard()
"""


@unittest.skipUnless(sys.platform == "win32", "appunti di Windows")
class Appunti(unittest.TestCase):

    def prova(self, codice):
        fuori = esegui(_STAZIONE + codice)
        if fuori == "SALTA":
            self.skipTest("qui non si può creare una window station")
        return fuori.splitlines()

    def test_copia_dice_a_windows_di_non_tenerlo(self):
        self.assertEqual(self.prova("""
    print(appunti.copia("pàss 🔐", 60))
    print(leggi() == "pàss 🔐")
    for n in ("CanIncludeInClipboardHistory", "CanUploadToCloudClipboard"):
        print(leggi(u.RegisterClipboardFormatW(n)))
    print(leggi(u.RegisterClipboardFormatW("ExcludeClipboardContentFromMonitorProcessing")) is not None)
"""), ["True", "True", r"b'\x00\x00\x00\x00'", r"b'\x00\x00\x00\x00'", "True"])

    def test_si_svuota_da_solo(self):
        self.assertEqual(self.prova("""
    appunti.copia("segreto", 0.3)
    time.sleep(1.5)
    print(leggi())
"""), ["None"])

    def test_non_cancella_quello_che_hai_copiato_dopo(self):
        self.assertEqual(self.prova("""
    appunti.copia("segreto", 0.3)
    appunti._scrivi("la lista della spesa")
    time.sleep(1.5)
    print(leggi())
    print(appunti.svuota())
    print(leggi())
"""), ["la lista della spesa", "False", "la lista della spesa"])


if __name__ == "__main__":
    unittest.main()
