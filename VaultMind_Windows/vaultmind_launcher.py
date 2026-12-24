"""
vaultmind_launcher.py v6.3 — fix windowed stdout/stderr None
"""
import os, sys, socket, threading, time, webbrowser, traceback

if getattr(sys, "frozen", False):
    BASE = getattr(sys, "_MEIPASS", os.path.dirname(sys.executable))
else:
    BASE = os.path.dirname(os.path.abspath(__file__))

sys.path.insert(0, BASE)
# Mai restare DENTRO la cartella temporanea dell'exe: chi lanciamo (il motore
# della finestra, il setup di un aggiornamento) parte dalla cartella in cui
# siamo e la tiene occupata. Alla chiusura l'exe non riusciva a cancellarla e
# apriva «Failed to remove temporary directory», che fermava l'installazione
# finche' qualcuno non premeva OK (segnalato da Luca, 24/12/2026).
os.chdir(os.path.expanduser("~") if getattr(sys, "frozen", False) else BASE)

# FIX: in --windowed stdout/stderr sono None -> uvicorn crasha su isatty().
# Li sostituiamo con un file di log prima di importare qualsiasi cosa.
LOG_DIR = os.path.join(os.path.expanduser("~"), ".vaultmind")
os.makedirs(LOG_DIR, exist_ok=True)
LOG_FILE = os.path.join(LOG_DIR, "vaultmind.log")
_log_fh = open(LOG_FILE, "a", encoding="utf-8", buffering=1)

class _SafeStream:
    """Stream che scrive sul log e non crasha mai su isatty/fileno."""
    def write(self, s):
        try: _log_fh.write(s)
        except Exception: pass
    def flush(self):
        try: _log_fh.flush()
        except Exception: pass
    def isatty(self): return False
    def fileno(self): raise OSError("no fileno")

if sys.stdout is None: sys.stdout = _SafeStream()
if sys.stderr is None: sys.stderr = _SafeStream()

HOST, PORT = "127.0.0.1", 8731
URL = f"http://{HOST}:{PORT}"

def _wait_until_up(timeout=30.0):
    start = time.time()
    while time.time() - start < timeout:
        try:
            with socket.create_connection((HOST, PORT), timeout=0.5):
                return True
        except OSError:
            time.sleep(0.3)
    return False

def _prendi_porta(attesa=6.0):
    """La porta di VaultMind, presa DA NOI prima di aprire qualunque finestra.
    None se la tiene un altro.

    Fino alla 7.4 qui si guardava solo se alla porta rispondeva qualcuno, e
    poi ci si apriva sopra la finestra: un programma partito prima -- anche di
    un altro utente Windows, il loopback e' della macchina -- poteva far
    comparire la SUA pagina dentro la finestra di VaultMind, e chiedere la
    master password (pentest del 22/12/2026). Il socket si passa a uvicorn gia'
    legato, quindi chi risponde siamo noi per forza.

    Si riprova per qualche secondo: dopo un aggiornamento l'app vecchia puo'
    non aver ancora finito di chiudersi."""
    fine = time.time() + attesa
    while True:
        s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        try:
            s.bind((HOST, PORT))
            return s
        except OSError:
            s.close()
            if time.time() > fine:
                return None
            time.sleep(0.3)

def _porta_occupata():
    testo = ("VaultMind non si puo' aprire: il suo posto su questo computer "
             "(porta %d) e' gia' occupato.\n\n"
             "Quasi sempre vuol dire che VaultMind e' gia' aperta: cercala nella "
             "barra delle applicazioni.\n\n"
             "Se non c'e', la sta usando un altro programma. Riavvia il computer "
             "e riprova. Non scrivere la master password in altre finestre." % PORT)
    sys.stderr.write("porta %d occupata: non apro la finestra\n" % PORT)
    try:
        import ctypes
        ctypes.windll.user32.MessageBoxW(None, testo, "VaultMind", 0x30 | 0x10000)
    except Exception:
        pass

def _run_server(sock):
    try:
        import uvicorn
        uvicorn.Server(uvicorn.Config("app.server:app", host=HOST, port=PORT,
                                      log_level="warning")).run(sockets=[sock])
    except Exception:
        sys.stderr.write("ERRORE SERVER:\n" + traceback.format_exc() + "\n")

def _indirizzo():
    """L'indirizzo con cui si apre la finestra: porta un segreto monouso, senza
    il quale il server non consegna la pagina col token (vedi `home()` in
    app/server.py). Uno nuovo a ogni chiamata: quello della finestra nativa
    puo' essere gia' speso quando si ripiega sul browser.

    Lo si chiede al modulo e non lo si passa per variabile d'ambiente o file:
    cosi' non esce mai da questo processo."""
    from app import server
    return f"{URL}/?avvio={server.nuovo_avvio()}"


def main():
    sys.stdout.write(f"[{time.strftime('%H:%M:%S')}] VaultMind avvio\n")
    sock = _prendi_porta()
    if sock is None:
        _porta_occupata()
        return
    threading.Thread(target=_run_server, args=(sock,), daemon=True).start()
    up = _wait_until_up(30)
    sys.stdout.write(f"[{time.strftime('%H:%M:%S')}] server up={up}\n")
    if not up:
        try: os.startfile(LOG_FILE)
        except Exception: pass
        return
    # Il motore della finestra (WebView2 di Windows) a ogni apertura chiamava
    # Microsoft per conto suo: configurazione e componenti aggiornati, con un
    # identificativo. Nessun dato del vault, ma l'app promette di non parlare
    # con nessuno. Con questi due interruttori resta solo 127.0.0.1 (visto nel
    # registro di rete, 22/12/2026). Il motore lo aggiorna comunque Windows.
    os.environ["WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS"] = (
        "--disable-background-networking --disable-component-update")
    try:
        import webview
        webview.create_window("VaultMind", _indirizzo(), width=1100, height=820,
                              min_size=(680, 600), background_color="#0A0E1A")
        webview.start()
    except Exception as e:
        sys.stderr.write("webview fallito: " + str(e) + "\n")
        webbrowser.open(_indirizzo())
        while True: time.sleep(60)

if __name__ == "__main__":
    try:
        main()
    except Exception:
        sys.stderr.write("ERRORE MAIN:\n" + traceback.format_exc() + "\n")
