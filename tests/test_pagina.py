r"""
Il JavaScript della finestra e dell'estensione, eseguito con Node.

La pagina non ha build né test suoi, e fino alla 7.4 due errori sono rimasti
lì per mesi: il generatore che ogni tanto faceva password senza cifre, e la
2FA letta da un QR che prendeva il posto di un'altra. Le funzioni si prendono
dai file veri (`pagina.js`). Senza Node i test si dichiarano saltati.

    tests\run.ps1
"""

from __future__ import annotations
import hashlib
import hmac
import json
import os
import shutil
import subprocess
import unittest

_QUI = os.path.dirname(os.path.abspath(__file__))
_NODE = shutil.which("node")


def node(**dati):
    r = subprocess.run([_NODE, os.path.join(_QUI, "pagina.js")],
                       input=json.dumps(dati).encode("utf-8"), capture_output=True, timeout=60)
    if r.returncode:
        raise AssertionError(r.stderr.decode("utf-8", "replace")[-2000:])
    return json.loads(r.stdout.decode("utf-8"))


@unittest.skipUnless(_NODE, "serve Node")
class Pagina(unittest.TestCase):

    def test_la_2fa_va_nella_voce_giusta_o_in_una_nuova(self):
        """Gli stessi casi li esegue `sessione_test.dart`."""
        with open(os.path.join(_QUI, "vettore", "otp_abbina.json"), encoding="utf-8") as f:
            casi = json.load(f)
        for caso, avuto in zip(casi, node(cosa="otp", casi=casi), strict=True):
            with self.subTest(caso["nome"]):
                self.assertEqual(avuto, caso["atteso"])

    def test_ogni_password_ha_tutte_le_classi(self):
        for lunga in (8, 16):
            for pw in node(cosa="password", quante=2000, lunga=lunga):
                self.assertEqual(len(pw), lunga)
                self.assertTrue(any(c.islower() for c in pw) and any(c.isupper() for c in pw)
                                and any(c.isdigit() for c in pw)
                                and any(not c.isalnum() for c in pw), pw)

    def test_estensione_riconosce_l_app(self):
        token = "token-di-prova"
        chiave = hashlib.sha256(token.encode()).hexdigest().encode()
        prova = hmac.new(chiave, b"vaultmind-app:" + b"07" * 32, hashlib.sha256).hexdigest()
        r = node(cosa="prova", token=token, prova=prova)
        self.assertEqual(r["giusta"], "true")
        self.assertEqual(r["inventata"], "NonVaultMind")
        self.assertEqual(r["pagina"], "NonVaultMind")
        self.assertEqual(r["revocata"], "false")


if __name__ == "__main__":
    unittest.main()
