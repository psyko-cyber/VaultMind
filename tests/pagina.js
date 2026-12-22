// Esegue con Node pezzi veri di index.html e di popup.js, presi dal file e non
// ricopiati: una copia qui dentro resterebbe giusta anche con l'originale
// rotto. Lo chiama test_pagina.py; legge un JSON da stdin, scrive un JSON.
const fs = require("fs"), path = require("path");
const { webcrypto } = require("crypto");
const RADICE = path.dirname(__dirname);

function funzione(testo, nome) {
  const i = testo.search(new RegExp("^(async )?function " + nome + "\\(", "m"));
  if (i < 0) throw new Error("manca " + nome);
  return testo.slice(i, testo.indexOf("\n}", i) + 2);
}
const pagina = fs.readFileSync(path.join(RADICE, "VaultMind_Windows/app/web/index.html"), "utf8").replace(/\r/g, "");
const popup = fs.readFileSync(path.join(RADICE, "extension/popup.js"), "utf8").replace(/\r/g, "");

const d = JSON.parse(fs.readFileSync(0, "utf8"));
(async () => {
  let fuori;
  if (d.cosa === "otp") {
    const f = new Function(pagina.match(/^const SEGRETO\s*=.*$/m)[0] + "\n" +
      ["labelLooksOtp", "isSegreto", "vocePerOtp"].map(n => funzione(pagina, n)).join("\n") + "\nreturn vocePerOtp;")();
    fuori = d.casi.map(c => { const r = f(c.voci, c.issuer, c.conto); return r ? c.voci.indexOf(r) : null; });
  } else if (d.cosa === "password") {
    const f = new Function("crypto", ["genPassword", "aCaso"].map(n => funzione(pagina, n)).join("\n") + "\nreturn genPassword;")(webcrypto);
    fuori = Array.from({ length: d.quante }, () => f(d.lunga, true, true, true, true));
  } else if (d.cosa === "prova") {
    // `risposta` è quello che dice chi sta alla porta; «giusta» la calcola il
    // server vero, in Python.
    const sorgente = popup.match(/^const esa =.*$/m)[0] + "\nclass NonVaultMind extends Error {}\n" +
      funzione(popup, "eDavveroLei") + "\nreturn eDavveroLei;";
    const chiama = async (rispondi) => {
      const fetch = async (u, o) => rispondi(JSON.parse(o.body).sfida);
      const crypto = { subtle: webcrypto.subtle, getRandomValues: a => a.fill(7) };
      try { return String(await new Function("crypto", "fetch", "TOKEN", "BASE", sorgente)(crypto, fetch, d.token, "")()); }
      catch (e) { return e.constructor.name; }
    };
    const r = (status, j) => ({ ok: status === 200, status, json: async () => j });
    fuori = {
      sfida: "07".repeat(32),
      giusta: await chiama(() => r(200, { prova: d.prova })),
      inventata: await chiama(() => r(200, { prova: "0".repeat(64) })),
      pagina: await chiama(() => ({ ok: true, status: 200, json: async () => { throw new Error("html"); } })),
      revocata: await chiama(() => r(404, {})),
    };
  }
  process.stdout.write(JSON.stringify(fuori));
})();
