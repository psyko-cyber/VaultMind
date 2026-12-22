"""
transcribe.py — Trascrizione vocale locale OPZIONALE (Whisper).

Se è installato `faster-whisper` (vedi requirements-audio.txt), l'audio
registrato dal microfono viene trascritto sul tuo PC: nessun byte lascia il
dispositivo.

Il modello (~150 MB) invece va scaricato una volta, e fino alla 7.4 lo faceva
la libreria per conto suo: senza dirlo, prendendo «l'ultima versione» senza
controllarla, e **ricontattando huggingface.co a ogni sessione** anche col
modello già sul disco — mentre le impostazioni promettevano che l'app non si
collega a Internet (pentest del 22/12/2026). Adesso:
  - la trascrizione legge solo dal disco (`local_files_only`);
  - si scarica solo quando l'utente dice di sì (`scarica_modello`);
  - la revisione è una sola, scritta qui, e i file si confrontano con le loro
    impronte prima di darli a codice nativo dentro il processo che tiene il
    vault aperto.

Se il modulo non è installato, l'app resta perfettamente funzionante: il
pulsante microfono mostra semplicemente un messaggio che spiega come abilitarlo.
"""

from __future__ import annotations
import hashlib
import os
import tempfile
from typing import Optional

_MODEL = None
#: Un altro modello si può mettere a mano (`VAULTMIND_WHISPER_MODEL`), ma dev'
#: essere già sul disco: di quello non conosciamo le impronte, quindi l'app non
#: lo scarica.
MODEL_SIZE = os.environ.get("VAULTMIND_WHISPER_MODEL", "base")
REVISIONE = "ebe41f70d5b6dfa9166e2c581c45c9c0cfc57b66"
IMPRONTE = {
    "config.json": "56a6d8110d311f19c8f0471e562832c7527f146b567275bfca59fcf7c184da9a",
    "tokenizer.json": "fb7b63191e9bb045082c79fd742a3106a12c99513ab30df4a0d47fa6cb6fd0ab",
    "vocabulary.txt": "34ce3fe1c5041027b3f8d42912270993f986dbc4bb34cf27f951e34a1e453913",
    "model.bin": "d01c3014881c9c6f3133c182f3d2887eb6ca1c789a7538c5c007196857a0a6a9",
}


class ModelloMancante(RuntimeError):
    pass


def _backend() -> str | None:
    try:
        import faster_whisper  # noqa: F401
        return "faster-whisper"
    except Exception:
        return None


def available() -> bool:
    return _backend() is not None


def _nostro() -> bool:
    return MODEL_SIZE == "base"


def _cartella_modello() -> Optional[str]:
    """Dove sta il modello sul disco, o None. Non tocca la rete."""
    try:
        from faster_whisper.utils import download_model
        d = download_model(MODEL_SIZE, local_files_only=True,
                           revision=REVISIONE if _nostro() else None)
        # Un download interrotto lascia la cartella con dentro solo qualcosa.
        return d if os.path.isfile(os.path.join(d, "model.bin")) else None
    except Exception:
        return None


def modello_pronto() -> bool:
    return available() and _cartella_modello() is not None


def impronte_giuste(cartella: str, impronte: Optional[dict] = None) -> bool:
    for nome, attesa in (impronte or IMPRONTE).items():
        h = hashlib.sha256()
        try:
            with open(os.path.join(cartella, nome), "rb") as f:
                for blocco in iter(lambda: f.read(1024 * 1024), b""):
                    h.update(blocco)
        except OSError:
            return False
        if h.hexdigest() != attesa:
            return False
    return True


def scarica_modello() -> None:
    """Scarica il modello da huggingface.co. Solo su richiesta dell'utente."""
    if not available():
        raise RuntimeError("Backend di trascrizione non disponibile.")
    if not _nostro():
        raise ModelloMancante(f"Il modello «{MODEL_SIZE}» va messo sul disco a mano.")
    from faster_whisper.utils import download_model
    d = download_model(MODEL_SIZE, revision=REVISIONE)
    if not impronte_giuste(d):
        raise RuntimeError("Il modello scaricato non è quello atteso: non lo uso.")


def _get_model():
    global _MODEL
    if _MODEL is None:
        d = _cartella_modello()
        if d is None:
            raise ModelloMancante("Il modello vocale non è ancora sul disco.")
        if _nostro() and not impronte_giuste(d):
            raise RuntimeError("Il modello vocale sul disco è rovinato o non è quello atteso.")
        from faster_whisper import WhisperModel
        # Un percorso, non un nome: con un nome la libreria richiama Internet.
        _MODEL = WhisperModel(d, device="cpu", compute_type="int8")
    return _MODEL


def transcribe_bytes(data: bytes, suffix: str = ".webm", language: str = "it") -> str:
    """Trascrive i byte audio (formato del MediaRecorder del browser, di norma webm/opus).
    Solleva RuntimeError se nessun backend è disponibile."""
    if not available():
        raise RuntimeError("Backend di trascrizione non disponibile.")
    model = _get_model()
    fd, path = tempfile.mkstemp(suffix=suffix)
    os.close(fd)
    try:
        with open(path, "wb") as f:
            f.write(data)
        # vad_filter richiede l'asset silero_vad, spesso assente nel .exe frozen.
        # Lo disattiviamo: la trascrizione funziona comunque (il VAD serviva solo
        # a tagliare i silenzi). Così evitiamo l'errore ONNX NO_SUCHFILE.
        segments, _info = model.transcribe(path, language=language, vad_filter=False)
        return " ".join(seg.text for seg in segments).strip()
    finally:
        if os.path.exists(path):
            os.remove(path)
