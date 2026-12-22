"""
sync_net.py — I byte sulla rete, lato PC. **Il PC chiama, il telefono
risponde**; gemello Dart, il lato che risponde: `mobile/lib/sync_rete_io.dart`.

## Perché il PC non ascolta più

Fino al 25/10/2026 il PC teneva aperte una porta TCP e una UDP, e cercava gli
altri con un broadcast. Due cose lo rompevano, e nessuna era colpa dell'utente:

  - il **firewall di Windows** blocca chi ascolta finché qualcuno non dice di
    sì a una finestra dell'UAC — e l'app doveva spiegarlo;
  - il **broadcast** usciva dalla scheda di rete con la metrica più bassa, che
    sul PC di Luca era quella di VMware (o del tunnel della VPN), non la WiFi:
    il telefono non lo sentiva mai, e l'app dava la colpa al firewall.

Adesso il PC non ascolta niente: un collegamento **in uscita** il firewall lo
lascia passare senza chiedere. Ascolta il telefono, su cui un firewall non c'è.
Per trovarlo il PC si ricorda l'ultimo indirizzo e, se lì non risponde, bussa
alla porta 8732 di ogni indirizzo delle reti a cui è collegato — tutte le
schede, la principale per prima, così non conta quale ha la metrica più bassa.
Si fa con collegamenti TCP brevi, non con un broadcast: passano da qualunque
scheda, e chi non c'è non risponde e basta.

Limite, dichiarato: si bussa sulle reti /24 del PC (`192.168.1.x`), che è
la rete di casa quasi sempre. Fuori casa il sync non c'è, ed è voluto.

«Fuori casa» però il PC non lo sa da solo, e fino alla 7.2 bussava a ogni
rete di ogni scheda, ogni due minuti, per tutto il tempo che un telefono non
rispondeva: anche in ufficio o in albergo, dove 254 collegamenti a una porta
sono una scansione, e la prima riga dice in chiaro l'id di questo PC a
chiunque ascolti sulla 8732. Adesso si bussa solo a reti private (`di_casa`),
e in sottofondo solo a quelle dove il telefono è già stato visto (vedi
`SyncApp._cerca`): la ricerca larga resta a chi la chiede, col QR aperto o
col pulsante.
"""

from __future__ import annotations
import ipaddress
import json
import socket
import time
from concurrent.futures import ThreadPoolExecutor
from typing import List, Optional

from . import sync_protocol as sp

PORTA_SYNC = 8732
#: Per bussare: chi è in casa risponde in pochi millisecondi, e chi non c'è non
#: deve far aspettare. Abbastanza largo per una WiFi affollata.
ATTESA_BUSSA_S = 0.8
#: A collegamento aperto: un vault grande su una WiFi lenta ci mette un po'.
ATTESA_RISPOSTA_S = 20.0
#: Oltre questa misura una riga non è un vault, è qualcuno che ci prova.
MAX_MESSAGGIO = 64 * 1024 * 1024
#: Finché non ha dimostrato di avere la chiave, chi risponde ha diritto a una
#: riga corta e a poco tempo **in tutto**. Il limite di prima valeva per ogni
#: pezzetto ricevuto: uno spazio ogni cinque secondi teneva il PC appeso per
#: ore, e con lui lo sblocco del vault (pentest del 22/12/2026). È la stessa
#: regola del telefono (`Canale.fidati()` in sync_rete_io.dart).
MAX_SENZA_CHIAVE = 64 * 1024
#: Per una riga intera di chi la chiave ce l'ha.
ATTESA_RIGA_S = 120.0


class RifiutoSync(Exception):
    """Il sync con quel dispositivo non si è fatto. Il messaggio è per l'utente."""


class NonRaggiungibile(RifiutoSync):
    """Nessuno risponde a quell'indirizzo, o il collegamento è caduto."""


class Rifiutato(RifiutoSync):
    """Ha risposto, ma non ci riconosce (`motivo`: "pc", "chiave") o ha
    detto qualcosa che non segue il protocollo ("protocollo")."""

    def __init__(self, motivo: str, messaggio: str = ""):
        super().__init__(messaggio or f"rifiutato: {motivo}")
        self.motivo = motivo


class Collegamento:
    """Un collegamento col telefono: righe JSON, ciascuna cifrata con la
    chiave di quel telefono."""

    def __init__(self, sock: socket.socket, chiave: bytes):
        self._s = sock
        self._letti = bytearray()
        self._fidato = False
        self._chiave = chiave

    @classmethod
    def apri(cls, indirizzo: str, porta: int, chiave: bytes,
             attesa: float = ATTESA_BUSSA_S) -> "Collegamento":
        try:
            s = socket.create_connection((indirizzo, porta), timeout=attesa)
        except OSError as exc:
            raise NonRaggiungibile(f"{indirizzo} non risponde.") from exc
        s.settimeout(ATTESA_RISPOSTA_S)
        return cls(s, chiave)

    def manda(self, dati: dict, intestazione: Optional[dict] = None) -> None:
        riga = dict(intestazione or {})
        riga["m"] = sp.cifra(self._chiave, dati)
        try:
            self._s.settimeout(ATTESA_RISPOSTA_S)
            self._s.sendall(json.dumps(riga).encode("ascii") + b"\n")
        except OSError as exc:
            raise NonRaggiungibile("Il collegamento è caduto.") from exc

    def _riga(self) -> bytes:
        """La prossima riga, con un tetto e una scadenza che valgono per
        **tutta** la riga (vedi MAX_SENZA_CHIAVE)."""
        tetto = MAX_MESSAGGIO if self._fidato else MAX_SENZA_CHIAVE
        fine = time.monotonic() + (ATTESA_RIGA_S if self._fidato else ATTESA_RISPOSTA_S)
        guardati = 0
        while True:
            i = self._letti.find(b"\n", guardati)
            if i >= 0:
                riga = bytes(self._letti[:i])
                del self._letti[:i + 1]
                return riga
            guardati = len(self._letti)
            if guardati > tetto:
                raise Rifiutato("protocollo", "Messaggio troppo grande.")
            resta = fine - time.monotonic()
            if resta <= 0:
                raise NonRaggiungibile("Il telefono ci mette troppo a rispondere.")
            try:
                self._s.settimeout(min(resta, ATTESA_RISPOSTA_S))
                pezzo = self._s.recv(256 * 1024)
            except OSError as exc:
                raise NonRaggiungibile("Il telefono ha smesso di rispondere.") from exc
            if not pezzo:
                # Chiuso senza dire niente: è quello che fa un telefono che non
                # riesce a decifrare la prima riga (chiave sbagliata) — o un altro
                # programma che per caso ascolta sulla stessa porta.
                raise Rifiutato("chiuso", "Ha chiuso il collegamento senza rispondere.")
            self._letti += pezzo

    def ricevi(self) -> dict:
        riga = self._riga()
        # Cattura larga: arriva dalla rete, può avere qualunque forma.
        try:
            obj = json.loads(riga.decode("utf-8"))
            if not isinstance(obj, dict):
                raise ValueError("non è un oggetto")
        except Exception as exc:
            raise Rifiutato("protocollo", "Risposta illeggibile.") from exc
        if "no" in obj:
            raise Rifiutato(str(obj.get("no")))
        try:
            dati = sp.decifra(self._chiave, str(obj.get("m") or ""))
        except sp.MessaggioRifiutato as exc:
            raise Rifiutato("chiave", "Risposta cifrata con un'altra chiave.") from exc
        self._fidato = True
        return dati

    def chiudi(self) -> None:
        """Si può chiamare anche da un altro filo: chi sta aspettando una
        risposta si sveglia subito (è a questo che serve `shutdown`)."""
        try:
            self._s.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        try:
            self._s.close()
        except OSError:
            pass

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.chiudi()


# ------------------------------------------------------------- dove cercare

def _principale() -> Optional[str]:
    """L'indirizzo della scheda che porta verso Internet. Un `connect` UDP non
    manda nessun pacchetto: chiede solo al sistema quale scheda userebbe."""
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(("192.0.2.1", 9))   # indirizzo di documentazione, mai usato davvero
            return s.getsockname()[0]
    except OSError:
        return None


def indirizzi_locali() -> List[str]:
    """Gli IPv4 di questo PC, la scheda principale per prima. Loopback e
    169.254 (la scheda senza rete) non servono a trovare nessuno."""
    tutti: List[str] = []
    p = _principale()
    if p:
        tutti.append(p)
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ip = info[4][0]
            if ip not in tutti:
                tutti.append(ip)
    except OSError:
        pass
    return [ip for ip in tutti if di_casa(ip)]


def di_casa(ip: str) -> bool:
    """Un indirizzo da rete privata (192.168.x, 10.x, 172.16-31.x)?

    Solo lì si bussa. Un PC con un indirizzo pubblico sulla scheda (certe
    università, certe connessioni mobili) avrebbe bussato a 254 computer di
    sconosciuti su Internet; e l'intervallo 100.64.x delle VPN come Tailscale
    non è «casa» (pentest del 10/11/2026, M3).
    """
    try:
        a = ipaddress.ip_address(ip)
    except ValueError:
        return False
    return (a.version == 4 and a.is_private and not a.is_loopback
            and not a.is_link_local and not a.is_unspecified)


def prefisso(ip: str) -> str:
    """La rete /24 di un indirizzo: `192.168.1.37` → `192.168.1`."""
    return ip.rsplit(".", 1)[0]


def reti_locali() -> List[List[str]]:
    """Per ogni rete /24 del PC, gli indirizzi a cui bussare. La rete della
    scheda principale per prima: è quasi sempre lì che sta il telefono, e
    trovarlo subito evita di bussare a vuoto sulle reti di VMware."""
    reti: List[List[str]] = []
    viste = set()
    for ip in indirizzi_locali():
        prefisso = ip.rsplit(".", 1)[0]
        if prefisso in viste:
            continue
        viste.add(prefisso)
        reti.append([f"{prefisso}.{n}" for n in range(1, 255)])
    return reti


def bussa(indirizzi: List[str], porta: int,
          attesa: float = ATTESA_BUSSA_S) -> List[str]:
    """Chi, fra `indirizzi`, accetta un collegamento sulla porta. Non dice
    niente e chiude subito: chi è va scoperto dopo, con la chiave."""
    aperti: List[str] = []

    def prova(h: str) -> None:
        try:
            with socket.create_connection((h, porta), timeout=attesa):
                aperti.append(h)
        except OSError:
            pass

    # Tanti in parallelo: quasi tutti gli indirizzi di una rete sono vuoti, e
    # ognuno costa l'attesa intera. 254 in 128 fili sono due attese, non 254.
    with ThreadPoolExecutor(max_workers=128) as ex:
        list(ex.map(prova, indirizzi))
    return [h for h in indirizzi if h in aperti]
