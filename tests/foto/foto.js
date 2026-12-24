// Fa girare `app/web/foto.js` in Node per i test Python: i pixel passano per
// file, RGBA. Il perche' del codec sta in foto.js.
const fs = require("fs"), cr = require("crypto"), path = require("path");
const F = require(path.join(__dirname, "../../VaultMind_Windows/app/web/foto.js"));
const caso = a => { for (let i = 0; i < a.length; i += 65536) cr.randomFillSync(a.subarray(i, i + 65536)); };
const d = JSON.parse(fs.readFileSync(0, "utf8"));
const px = d.px && new Uint8ClampedArray(fs.readFileSync(d.px));
const esito = {
  misure: () => F.misure(d.w, d.h, d.byte, d.taglie),
  scrivi: () => { F.scrivi(px, d.w, d.h, d.c, Buffer.from(d.corpo, "base64"), caso); fs.writeFileSync(d.px, px); return true; },
  leggi: () => { const r = F.leggi(px, d.w, d.h, d.taglie); if (r.corpo) r.corpo = Buffer.from(r.corpo).toString("base64"); return r; },
  // Un blocco con `n` byte sbagliati, per ognuno dei numeri chiesti.
  rs: () => d.guasti.map(n => { const dati = cr.randomBytes(F.K), m = F.rsCodifica(dati);
    const posti = [...Array(255).keys()].sort(() => Math.random() - .5).slice(0, n);
    for (const i of posti) m[i] ^= 1 + cr.randomInt(255);
    const r = F.rsCorregge(m); return r ? Buffer.from(r).equals(dati) : null; }),
}[d.op]();
process.stdout.write(JSON.stringify(esito));
