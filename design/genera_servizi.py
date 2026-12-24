"""Le icone dei servizi (Netflix, PayPal, Poste...) dentro le due app.

Stanno DENTRO l'app e non si scaricano mai: chiedere a Internet l'icona di un
servizio direbbe a qualcuno che ce l'hai nel vault. Per questo c'e' un elenco
fisso, e chi non c'e' tiene l'iniziale.

La sorgente e' design/servizi.json. Ogni servizio ha un colore e o un tracciato
`d` (dal progetto Simple Icons, CC0: i marchi restano dei loro proprietari) o
una `sigla`, per chi ha chiesto a Simple Icons di togliere il suo logo (Amazon,
Microsoft...) e per gli italiani che non ci sono mai stati: niente logo, solo le
lettere sul colore giusto.

`nomi` sono le parole che lo fanno riconoscere nel titolo di una voce, `domini`
quelle dell'indirizzo. Un nome con `=` davanti e' una parola comune (Box, Max,
Sky, X): vale solo se il titolo e' tutto li'. Con `esatto` lo e' il nome stesso.

    py -3 design/genera_servizi.py             scrive i due bersagli
    py -3 design/genera_servizi.py --verifica  controlla e basta (1 se cambia)
    py -3 design/genera_servizi.py --importa CARTELLA
        riempie i `d` e i colori mancanti dal pacchetto npm `simple-icons`
        scompattato in CARTELLA

I tracciati si riscrivono in M, L, C e Z assoluti, a due decimali: cosi' la
stessa stringa va nel `<path>` della pagina e al lettore di dieci righe del
telefono, senza archi ne' comandi relativi da capire in Dart.
"""

from __future__ import annotations

import json
import math
import re
import sys
import unicodedata
from pathlib import Path

RADICE = Path(__file__).resolve().parent.parent
SORGENTE = RADICE / "design" / "servizi.json"
PC = RADICE / "VaultMind_Windows" / "app" / "web" / "servizi.json"
TELEFONO = RADICE / "mobile" / "lib" / "servizi_elenco.dart"

_NUM = re.compile(r"\s*,?\s*([-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?)")
_BANDIERA = re.compile(r"\s*,?\s*([01])")   # negli archi «01.5» sono tre numeri


def _leggi(d: str):
    i, cmd = 0, ""
    quanti = {"M": 2, "L": 2, "H": 1, "V": 1, "C": 6, "S": 4, "Q": 4, "T": 2, "A": 7, "Z": 0}
    while True:
        while i < len(d) and d[i] in " ,\n\t":
            i += 1
        if i >= len(d):
            return
        if d[i].isalpha():
            cmd = d[i]
            i += 1
            if cmd in "Zz":
                yield cmd, []
                continue
        a = []
        for k in range(quanti[cmd.upper()]):
            m = (_BANDIERA if cmd in "Aa" and k in (3, 4) else _NUM).match(d, i)
            if not m:
                raise ValueError(f"numero atteso a {i}: {d[i:i + 20]!r}")
            a.append(float(m.group(1)))
            i = m.end()
        yield cmd, a
        if cmd in "Mm":
            cmd = "L" if cmd == "M" else "l"


def _arco(x1, y1, rx, ry, rot, grande, orario, x2, y2):
    """Un arco SVG in curve di Bezier (specifica SVG, appendice B.2.4)."""
    if (x1, y1) == (x2, y2):
        return []
    rx, ry = abs(rx), abs(ry)
    if not rx or not ry:
        return [(x1, y1, x2, y2, x2, y2)]
    f = math.radians(rot)
    c, s = math.cos(f), math.sin(f)
    dx, dy = (x1 - x2) / 2, (y1 - y2) / 2
    xp, yp = c * dx + s * dy, -s * dx + c * dy
    l = xp * xp / rx / rx + yp * yp / ry / ry
    if l > 1:
        rx *= math.sqrt(l)
        ry *= math.sqrt(l)
    q = rx * rx * yp * yp + ry * ry * xp * xp
    k = math.sqrt(max(0, (rx * rx * ry * ry - q) / q)) * (-1 if grande == orario else 1)
    cxp, cyp = k * rx * yp / ry, -k * ry * xp / rx
    cx, cy = c * cxp - s * cyp + (x1 + x2) / 2, s * cxp + c * cyp + (y1 + y2) / 2
    t1 = math.atan2((yp - cyp) / ry, (xp - cxp) / rx)
    dt = math.atan2((-yp - cyp) / ry, (-xp - cxp) / rx) - t1
    if orario and dt < 0:
        dt += 2 * math.pi
    if not orario and dt > 0:
        dt -= 2 * math.pi
    n = max(1, math.ceil(abs(dt) / (math.pi / 2) - 1e-9))
    p = dt / n
    m = 4 / 3 * math.tan(p / 4)
    fuori = []
    for i in range(n):
        a, b = t1 + i * p, t1 + (i + 1) * p
        def punto(u, v):
            return c * rx * u - s * ry * v + cx, s * rx * u + c * ry * v + cy
        fuori.append((*punto(math.cos(a) - m * math.sin(a), math.sin(a) + m * math.cos(a)),
                      *punto(math.cos(b) + m * math.sin(b), math.sin(b) - m * math.cos(b)),
                      *punto(math.cos(b), math.sin(b))))
    return fuori


def assoluto(d: str) -> str:
    fuori, x, y, sx, sy, ctrl, prima = [], 0.0, 0.0, 0.0, 0.0, None, ""

    def scrivi(lettera, *v):
        fuori.append(lettera + " ".join(f"{round(n, 2) + 0:g}" for n in v))

    for cmd, a in _leggi(d):
        rel, L = cmd.islower(), cmd.upper()
        if L == "Z":
            fuori.append("Z")
            x, y, prima = sx, sy, "Z"
            continue
        if rel:
            if L == "H":
                a = [a[0] + x]
            elif L == "V":
                a = [a[0] + y]
            elif L == "A":
                a = a[:5] + [a[5] + x, a[6] + y]
            else:
                a = [v + (y if k % 2 else x) for k, v in enumerate(a)]
        if L in "ML":
            scrivi(L, *a)
            x, y = a
            if L == "M":
                sx, sy = a
        elif L == "H":
            x = a[0]
            scrivi("L", x, y)
        elif L == "V":
            y = a[0]
            scrivi("L", x, y)
        elif L in "CS":
            if L == "S":
                a = [*((2 * x - ctrl[0], 2 * y - ctrl[1]) if prima in "CS" and ctrl else (x, y)), *a]
            scrivi("C", *a)
            ctrl, (x, y) = a[2:4], a[4:]
        elif L in "QT":
            if L == "T":
                a = [*((2 * x - ctrl[0], 2 * y - ctrl[1]) if prima in "QT" and ctrl else (x, y)), *a]
            qx, qy, nx, ny = a
            scrivi("C", x + (qx - x) * 2 / 3, y + (qy - y) * 2 / 3,
                   nx + (qx - nx) * 2 / 3, ny + (qy - ny) * 2 / 3, nx, ny)
            ctrl, x, y = (qx, qy), nx, ny
        elif L == "A":
            for curva in _arco(x, y, *a):
                scrivi("C", *curva)
            x, y = a[5:]
        prima = L
    return "".join(fuori)


def importa(dati: dict, cartella: Path) -> None:
    pacchetto = cartella / "package" if (cartella / "package").is_dir() else cartella
    colori = {}
    for v in json.loads((pacchetto / "data" / "simple-icons.json").read_text(encoding="utf-8")):
        colori[v["slug"]] = v["hex"]
    for chiave, s in dati["servizi"].items():
        if "sigla" in s or "d" in s:
            continue
        svg = (pacchetto / "icons" / f"{chiave}.svg").read_text(encoding="utf-8")
        s["d"] = assoluto(re.search(r' d="([^"]+)"', svg).group(1))
        s.setdefault("fondo", colori[chiave].upper())
        print("  importato", chiave)


def _lum(h: str) -> float:
    def c(v):
        v /= 255
        return v / 12.92 if v <= .03928 else ((v + .055) / 1.055) ** 2.4
    r, g, b = (int(h[i:i + 2], 16) for i in (0, 2, 4))
    return .2126 * c(r) + .7152 * c(g) + .0722 * c(b)


def segno_su(fondo: str) -> str:
    """Bianco se si legge almeno 3:1 (e' un disegno, non un testo), se no il blu
    notte dell'app. Il bianco per primo: e' come i marchi si presentano."""
    return "FFFFFF" if 1.05 / (_lum(fondo) + .05) >= 3 else "0B0F1E"


def normale(nome: str) -> str:
    """Le parole di un nome come le vede chi cerca: vedi servizi.py."""
    s = unicodedata.normalize("NFD", nome.lower())
    parole = re.findall(r"[a-z0-9]+", "".join(c for c in s if not unicodedata.combining(c)))
    return ("=" if nome.startswith("=") else "") + " ".join(parole)


def costruisci(dati: dict) -> dict:
    """Quello che arriva alle app: controllato, coi colori gia' decisi."""
    fuori, visti = {}, {}
    for chiave, s in sorted(dati["servizi"].items()):
        if ("d" in s) == ("sigla" in s):
            raise SystemExit(f"{chiave}: serve o `d` o `sigla`")
        nomi = [("=" if s.get("esatto") else "") + normale(s["nome"]), *map(normale, s.get("nomi", []))]
        for n in [*(("n", x.lstrip("=")) for x in dict.fromkeys(nomi)), *(("d", x) for x in s.get("domini", []))]:
            if n in visti and visti[n] != chiave:
                raise SystemExit(f"{n[1]!r} e' sia di {visti[n]} sia di {chiave}")
            visti[n] = chiave
        voce = {"nome": s["nome"], "nomi": list(dict.fromkeys(nomi)), "domini": s.get("domini", []),
                "fondo": s["fondo"], "segno": s.get("segno") or segno_su(s["fondo"])}
        voce["d" if "d" in s else "sigla"] = s.get("d") or s["sigla"]
        fuori[chiave] = voce
    return fuori


def in_dart(servizi: dict) -> str:
    def t(s):
        return "'" + s.replace("\\", "\\\\").replace("'", "\\'").replace("$", "\\$") + "'"
    righe = []
    for chiave, s in servizi.items():
        righe.append(
            f"  {t(chiave)}: Servizio(nome: {t(s['nome'])}, nomi: [{', '.join(map(t, s['nomi']))}], "
            f"domini: [{', '.join(map(t, s['domini']))}], fondo: 0xFF{s['fondo']}, segno: 0xFF{s['segno']}"
            + (f",\n      d: {t(s['d'])}" if "d" in s else f", sigla: {t(s['sigla'])}") + "),")
    return ("// GENERATO DA design/genera_servizi.py -- non modificare a mano.\n"
            "// La sorgente e' design/servizi.json.\n"
            "// ignore_for_file: lines_longer_than_80_chars\n"
            "library;\n\nimport 'servizi.dart';\n\n"
            "const elencoServizi = <String, Servizio>{\n" + "\n".join(righe) + "\n};\n")


def main() -> int:
    dati = json.loads(SORGENTE.read_text(encoding="utf-8"))
    if "--importa" in sys.argv:
        importa(dati, Path(sys.argv[sys.argv.index("--importa") + 1]))
        SORGENTE.write_text(json.dumps(dati, ensure_ascii=False, indent=1) + "\n",
                            encoding="utf-8", newline="\n")
    servizi = costruisci(dati)
    cambiato = False
    for dove, testo in ((PC, json.dumps(servizi, ensure_ascii=False, separators=(",", ":")) + "\n"),
                        (TELEFONO, in_dart(servizi))):
        if dove.exists() and dove.read_text(encoding="utf-8") == testo:
            continue
        cambiato = True
        if "--verifica" in sys.argv:
            print("  DIVERSO ", dove.relative_to(RADICE))
        else:
            dove.write_text(testo, encoding="utf-8", newline="\n")
            print("  scritto ", dove.relative_to(RADICE), len(testo) // 1024, "KB")
    print(len(servizi), "servizi")
    return 1 if cambiato and "--verifica" in sys.argv else 0


if __name__ == "__main__":
    raise SystemExit(main())
