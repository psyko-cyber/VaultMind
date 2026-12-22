"""
appunti.py — Copiare un segreto senza lasciarlo in giro.

Fino alla 7.4 copiava la pagina (`navigator.clipboard`), che sa scrivere solo
testo e basta. Conseguenze, dal pentest del 10/11/2026 (B5): la password
finiva nella **cronologia degli appunti** di Windows (Win+V) e, per chi l'ha
accesa, negli appunti sincronizzati nel cloud di Microsoft. «Svuotarla» dopo 12
secondi scrivendo uno spazio non toglieva niente da nessuna delle due.

Windows ha un modo per dire «questo non tenerlo»: tre formati da mettere
accanto al testo. Li può scrivere solo un programma, non una pagina, quindi
copia il server. Sono gli stessi che usano gli altri gestori di password.

Allo scadere si svuota **solo se negli appunti c'è ancora quello che ci
abbiamo messo noi**: Windows tiene un numero che cambia a ogni copia, e chi nel
frattempo ha copiato altro non se lo vede sparire.
"""

from __future__ import annotations
import ctypes
import struct
import sys
import threading
import time
from typing import Optional

SVUOTA_DOPO_S = 12

_CF_UNICODETEXT = 13
_GMEM_MOVEABLE = 0x0002
#: Presente = «i programmi che ascoltano gli appunti lo ignorino».
#: I due DWORD a zero = «niente cronologia», «niente cloud».
_ESCLUSI = {
    "ExcludeClipboardContentFromMonitorProcessing": struct.pack("<I", 1),
    "CanIncludeInClipboardHistory": struct.pack("<I", 0),
    "CanUploadToCloudClipboard": struct.pack("<I", 0),
}

_lucchetto = threading.Lock()
_timer: Optional[threading.Timer] = None
_numero = 0          # il numero di Windows subito dopo la nostra copia; 0 = niente


def disponibile() -> bool:
    return sys.platform == "win32"


def _api():
    from ctypes import wintypes as w
    u, k = ctypes.WinDLL("user32", use_last_error=True), ctypes.WinDLL("kernel32", use_last_error=True)
    # Senza i tipi dichiarati ctypes taglia gli handle a 32 bit.
    k.GlobalAlloc.restype, k.GlobalAlloc.argtypes = w.HGLOBAL, [w.UINT, ctypes.c_size_t]
    k.GlobalLock.restype, k.GlobalLock.argtypes = w.LPVOID, [w.HGLOBAL]
    k.GlobalUnlock.argtypes = [w.HGLOBAL]
    k.GlobalFree.argtypes = [w.HGLOBAL]
    u.OpenClipboard.argtypes = [w.HWND]
    u.SetClipboardData.restype, u.SetClipboardData.argtypes = w.HANDLE, [w.UINT, w.HANDLE]
    u.RegisterClipboardFormatW.argtypes = [w.LPCWSTR]
    u.CreateWindowExW.restype = w.HWND
    u.CreateWindowExW.argtypes = [w.DWORD, w.LPCWSTR, w.LPCWSTR, w.DWORD, ctypes.c_int,
                                  ctypes.c_int, ctypes.c_int, ctypes.c_int, w.HWND,
                                  w.HMENU, w.HINSTANCE, w.LPVOID]
    u.DestroyWindow.argtypes = [w.HWND]
    return u, k


def _scrivi(testo: Optional[str], solo_se: Optional[int] = None) -> int:
    """Mette `testo` negli appunti (None = li svuota) e torna il numero di
    Windows dopo la scrittura. 0 se non è riuscito, o se `solo_se` non torna."""
    u, k = _api()
    # Una finestra invisibile come proprietaria: con nessuna, dopo
    # EmptyClipboard Windows può rifiutare SetClipboardData.
    finestra = u.CreateWindowExW(0, "STATIC", None, 0, 0, 0, 0, 0, None, None, None, None)
    try:
        # Un altro programma può tenerli aperti per un istante.
        for _ in range(10):
            if u.OpenClipboard(finestra):
                break
            time.sleep(0.02)
        else:
            return 0
        try:
            if solo_se is not None and u.GetClipboardSequenceNumber() != solo_se:
                return 0
            if not u.EmptyClipboard():
                return 0
            if testo is not None:
                dati = [(u.RegisterClipboardFormatW(n), v) for n, v in _ESCLUSI.items()]
                # Il testo per ultimo: chi si sveglia quando compare trova già
                # scritto che non lo deve tenere.
                dati.append((_CF_UNICODETEXT, testo.encode("utf-16-le", "surrogatepass") + b"\0\0"))
                for formato, valore in dati:
                    h = k.GlobalAlloc(_GMEM_MOVEABLE, len(valore))
                    p = k.GlobalLock(h) if h else None
                    if not p:
                        return 0
                    ctypes.memmove(p, valore, len(valore))
                    k.GlobalUnlock(h)
                    if not u.SetClipboardData(formato, h):
                        k.GlobalFree(h)   # non è diventato di Windows: è ancora nostro
                        u.EmptyClipboard()
                        return 0
        finally:
            u.CloseClipboard()
        return u.GetClipboardSequenceNumber()
    finally:
        if finestra:
            u.DestroyWindow(finestra)


def copia(testo: str, svuota_dopo: float = SVUOTA_DOPO_S) -> bool:
    """Copia un segreto e programma lo svuotamento. False se non è riuscito
    (chi chiama ripiega sulla copia della pagina)."""
    global _timer, _numero
    if not disponibile():
        return False
    with _lucchetto:
        try:
            numero = _scrivi(testo)
        except Exception:
            return False
        if not numero:
            return False
        _numero = numero
        if _timer is not None:
            _timer.cancel()
        _timer = threading.Timer(svuota_dopo, svuota)
        _timer.daemon = True
        _timer.start()
        return True


def svuota() -> bool:
    """Via il segreto, se negli appunti c'è ancora il nostro. La chiamano il
    timer e il blocco del vault. Non solleva mai."""
    global _timer, _numero
    with _lucchetto:
        if _timer is not None:
            _timer.cancel()
            _timer = None
        numero, _numero = _numero, 0
        if not numero:
            return False
        try:
            return bool(_scrivi(None, solo_se=numero))
        except Exception:
            return False
