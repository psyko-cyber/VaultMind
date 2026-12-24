/* Il backup dentro una foto: i byte cifrati si scrivono nei colori di una foto
   qualunque, e si rileggono senza avere l'originale.

   Il contratto sta in tests/vettore/LEGGIMI.md («foto»), e mobile/lib/foto.dart
   è lo stesso codice in Dart: si cambiano insieme, o una foto fatta dal
   telefono non si riapre sul PC.

   COME FUNZIONA. La foto si divide in quadretti di 8, 12 o 16 pixel. Di ognuno
   si guarda il colore medio (Y, Cb, Cr) e lo si sposta di pochissimo, al
   multiplo pari o dispari di un passo: pari vuol dire 0, dispari 1. Tre bit per
   quadretto. Si usa la MEDIA e non il singolo pixel perché un JPG i pixel li
   riscrive tutti, le medie quasi per niente.

   Sopra c'è Reed-Solomon: ogni 127 byte ne viaggiano 255, e se ne possono
   sbagliare 64. È quello che lascia ricomprimere la foto (provato fino a
   qualità 60). Quello che NON si può fare è rimpicciolirla: a 1600 pixel, la
   misura di WhatsApp, un quadretto è più piccolo del blocco con cui il JPG
   salva il colore. Chi usa questo file lo deve dire all'utente.

   Qui dentro non c'è niente di segreto e non si cifra niente: arrivano byte già
   cifrati (foto.py). Il file gira in un Worker, perché dodici milioni di pixel
   fermerebbero la finestra per qualche secondo; in Node lo caricano i test. */
"use strict";
(function(fuori){

const PASSI = [4, 6, 6];             // Y, Cb, Cr
const NPAR = 128, K = 255 - NPAR;
const MAGIA = [0x56, 0x4D, 0x46, 0x31];   // "VMF1"
/* Lato lungo e quadretto, dal più robusto al più capiente: si prende il primo
   che basta. Il lato corto è sempre un multiplo di 96, che si divide per 8, 12
   e 16: così chi legge sa rifare la griglia anche da una foto ricompressa a
   un'altra misura, senza che nessuno gli dica quale fosse. */
const TAGLIE = [[4032,16],[4032,12],[4032,8],[5184,8],[6048,8]];

// ------------------------------------------------------------ Reed-Solomon
const E = new Uint8Array(512), L = new Uint8Array(256);
for(let i=0,x=1;i<255;i++){ E[i]=x; L[x]=i; x<<=1; if(x&256) x^=0x11d; }
for(let i=255;i<512;i++) E[i]=E[i-255];
const mul=(a,b)=>a&&b ? E[L[a]+L[b]] : 0;

const GEN=(()=>{ let g=[1];
  for(let i=0;i<NPAR;i++){ const q=new Array(g.length+1).fill(0);
    for(let j=0;j<g.length;j++){ q[j]^=g[j]; q[j+1]^=mul(g[j],E[i]); } g=q; }
  return g; })();

/** 127 byte -> 255 (gli stessi, più 128 di controllo in coda). */
function rsCodifica(dati){
  const r=new Uint8Array(255); r.set(dati);
  for(let i=0;i<K;i++){ const f=r[i]; if(!f) continue;
    for(let j=1;j<=NPAR;j++) r[i+j]^=mul(GEN[j],f); }
  r.set(dati); return r;
}

/** Corregge fino a 64 byte sbagliati. Torna i 127 byte buoni, o null. */
function rsCorregge(m){
  m=Uint8Array.from(m);
  const sindromi=()=>{ const s=new Uint8Array(NPAR); let male=false;
    for(let i=0;i<NPAR;i++){ let v=0; for(let j=0;j<255;j++) v=mul(v,E[i])^m[j]; s[i]=v; if(v) male=true; }
    return male?s:null; };
  const S=sindromi(); if(!S) return m.slice(0,K);
  // Berlekamp-Massey: il polinomio che ha per radici i posti sbagliati.
  let C=[1], B=[1], l=0, passo=1, b=1;
  for(let n=0;n<NPAR;n++){
    let d=S[n]; for(let i=1;i<=l;i++) d^=mul(C[i]||0,S[n-i]);
    if(!d){ passo++; continue; }
    const T=C.slice(), k=mul(d,E[255-L[b]]);
    while(C.length<B.length+passo) C.push(0);
    for(let i=0;i<B.length;i++) C[i+passo]^=mul(k,B[i]);
    if(2*l<=n){ l=n+1-l; B=T; b=d; passo=1; } else passo++;
  }
  while(C.length>1 && !C[C.length-1]) C.pop();
  if(l>NPAR/2 || C.length-1!==l) return null;
  const om=new Uint8Array(NPAR);
  for(let i=0;i<NPAR;i++){ let v=0; for(let j=0;j<=l&&j<=i;j++) v^=mul(C[j],S[i-j]); om[i]=v; }
  let trovati=0;
  for(let p=0;p<255;p++){               // p = potenza della posizione
    const inv=(255-p)%255; let v=0;
    for(let i=0;i<=l;i++) if(C[i]) v^=E[(L[C[i]]+inv*i)%255];
    if(v) continue;
    let num=0, den=0;
    for(let i=0;i<l;i++) if(om[i]) num^=E[(L[om[i]]+inv*i)%255];
    for(let i=1;i<=l;i+=2) if(C[i]) den^=E[(L[C[i]]+inv*(i-1))%255];
    if(!den) return null;
    m[254-p]^=mul(mul(num,E[255-L[den]]),E[p]); trovati++;
  }
  if(trovati!==l || sindromi()) return null;
  return m.slice(0,K);
}

// ------------------------------------------------------------- la griglia
/** Dove va ogni byte. Gli otto bit di un byte stanno in otto quadretti vicini
    (4x2) dello stesso canale, così un guasto locale rovina pochi byte; i byte
    sono mescolati per tutta la foto, così non rovina un blocco solo. */
function mescola(n){
  const p=new Uint32Array(n); for(let i=0;i<n;i++) p[i]=i;
  let x=0x564D4631;
  for(let i=n-1;i>0;i--){
    x^=x<<13; x^=x>>>17; x^=x<<5; x>>>=0;
    const j=x%(i+1), t=p[i]; p[i]=p[j]; p[j]=t;
  }
  return p;
}
/** Chiama f(indice del bit, canale, u, v): u lungo il lato lungo. */
function perOgniBit(nu,nv,nbyte,f){
  const per=nu*nv/8, p=mescola(per*3);
  for(let i=0;i<nbyte;i++){
    const g=p[i], can=(g/per)|0, r=g%per, gv=(r/(nu/4))|0, gu=r%(nu/4);
    for(let b=0;b<8;b++) f(i*8+b,can,gu*4+(b&3),gv*2+(b>>2));
  }
}
const blocchi=(nu,nv)=>Math.floor(nu*nv*3/8/255);

/** Le misure della foto che può portare `byte` byte, a partire da una foto
    w x h: {w, h, c}, o null se il vault è troppo grande. */
function misure(w,h,byte,taglie=TAGLIE){
  // Più lunga del doppio si ritaglia: una panoramica ha un lato corto che non
  // porta niente.
  const r=Math.max(.5,Math.min(w,h)/Math.max(w,h));
  for(const [lato,c] of taglie){
    const corto=Math.max(96,Math.min(lato,Math.round(lato*r/96)*96));
    if(blocchi(lato/c,corto/c)*K>=byte)
      return w>=h ? {w:lato,h:corto,c} : {w:corto,h:lato,c};
  }
  return null;
}

// --------------------------------------------------------------- scrivere
/** Scrive `corpo` (vedi foto.py: comincia con VMF1) dentro `px`, RGBA di
    w x h pixel, sul posto. `caso(array)` riempie di byte a caso. */
function scrivi(px,w,h,c,corpo,caso){
  const nx=w/c, ny=h/c, largo=w>=h, nu=largo?nx:ny, nv=largo?ny:nx, nb=blocchi(nu,nv);
  if(corpo.length>nb*K) throw new Error("troppo grande");
  const pieno=new Uint8Array(nb*K); caso(pieno); pieno.set(corpo);
  const nudi=new Uint8Array(nb*255);
  for(let i=0;i<nb;i++) nudi.set(rsCodifica(pieno.subarray(i*K,(i+1)*K)),i*255);
  // I quadretti che avanzano prendono bit a caso come gli altri: senza, dove
  // finiscono i dati la grana cambierebbe.
  const bit=new Uint8Array(nx*ny*3); caso(bit); for(let i=0;i<bit.length;i++) bit[i]&=1;
  perOgniBit(nu,nv,nudi.length,(i,k,u,v)=>{
    const x=largo?u:v, y=largo?v:u;
    bit[(y*nx+x)*3+k]=(nudi[i>>3]>>(7-(i&7)))&1; });

  // Lo spostamento è più forte al centro del quadretto e sfuma ai bordi: con
  // uno scalino netto, su un cielo liscio si vedrebbe la scacchiera.
  const fin=new Float32Array(c*c); let tot=0;
  for(let y=0;y<c;y++) for(let x=0;x<c;x++)
    tot+=fin[y*c+x]=.4+.6*Math.sin(Math.PI*(x+.5)/c)*Math.sin(Math.PI*(y+.5)/c);
  for(let i=0;i<fin.length;i++) fin[i]*=c*c/tot;

  const base=new Float32Array(c*c*3), D=[0,0,0], meta=[0,0,0], n=c*c;
  for(let cy=0;cy<ny;cy++) for(let cx=0;cx<nx;cx++){
    let mr=0,mg=0,mb=0;
    for(let y=0,q=0;y<c;y++){ let o=((cy*c+y)*w+cx*c)*4;
      for(let x=0;x<c;x++,o+=4){
        const R=px[o],G=px[o+1],B=px[o+2];
        // Il bianco e il nero pieni non hanno spazio per muoversi: si
        // stringono appena, prima. A occhio non cambia niente.
        const Y=8+(.299*R+.587*G+.114*B)*(239/255), U=(-.168736*R-.331264*G+.5*B)*.95, V=(.5*R-.418688*G-.081312*B)*.95;
        const r=Y+1.402*V, g=Y-.344136*U-.714136*V, b=Y+1.772*U;
        base[q++]=r; base[q++]=g; base[q++]=b; mr+=r; mg+=g; mb+=b;
      } }
    mr/=n; mg/=n; mb/=n;
    const m0=[.299*mr+.587*mg+.114*mb, 128-.168736*mr-.331264*mg+.5*mb, 128+.5*mr-.418688*mg-.081312*mb];
    for(let k=0;k<3;k++){
      const s=PASSI[k], b=bit[(cy*nx+cx)*3+k], q=2*s;
      let t=Math.round((m0[k]-b*s)/q)*q+b*s;
      while(t<8) t+=q; while(t>247) t-=q;
      meta[k]=t; D[k]=t-m0[k];
    }
    // L'arrotondamento a 0..255 sposta la media: si misura e si corregge.
    for(let giro=0;giro<5;giro++){
      const dr=D[0]+1.402*D[2], dg=D[0]-.344136*D[1]-.714136*D[2], db=D[0]+1.772*D[1];
      let sr=0,sg=0,sb=0;
      for(let y=0,q=0,f=0;y<c;y++){ let o=((cy*c+y)*w+cx*c)*4;
        for(let x=0;x<c;x++,o+=4,f++){
          let v=base[q++]+dr*fin[f]; v=v<0?0:v>255?255:Math.round(v); px[o]=v; sr+=v;
          v=base[q++]+dg*fin[f]; v=v<0?0:v>255?255:Math.round(v); px[o+1]=v; sg+=v;
          v=base[q++]+db*fin[f]; v=v<0?0:v>255?255:Math.round(v); px[o+2]=v; sb+=v;
          px[o+3]=255;
        } }
      sr/=n; sg/=n; sb/=n;
      const e0=meta[0]-(.299*sr+.587*sg+.114*sb), e1=meta[1]-(128-.168736*sr-.331264*sg+.5*sb), e2=meta[2]-(128+.5*sr-.418688*sg-.081312*sb);
      if(Math.abs(e0)<.3 && Math.abs(e1)<.5 && Math.abs(e2)<.5) break;
      D[0]+=e0; D[1]+=e1; D[2]+=e2;
    }
  }
}

// ---------------------------------------------------------------- leggere
/** Il colore medio di nx x ny quadretti, anche se non cadono sui pixel interi
    (una foto passata per un'altra misura). Torna Y, Cb, Cr. */
function medie(px,w,h,nx,ny){
  const fuori=new Float64Array(nx*ny*3), kx=nx/w, ky=ny/h;
  const cx=new Int32Array(w), fx=new Float64Array(w);   // quadretto e quota
  for(let x=0;x<w;x++){ const a=x*kx, i=Math.min(nx-1,Math.floor(a+1e-9)), lim=i+1; cx[x]=i;
    fx[x]=a+kx<=lim+1e-9 || i===nx-1 ? 1 : (lim-a)/kx; }
  const riga=new Float64Array(nx*3);
  for(let y=0;y<h;y++){
    riga.fill(0);
    for(let x=0,o=y*w*4;x<w;x++,o+=4){
      const i=cx[x]*3, f=fx[x];
      if(f===1){ riga[i]+=px[o]; riga[i+1]+=px[o+1]; riga[i+2]+=px[o+2]; }
      else { const g=1-f;
        riga[i]+=px[o]*f; riga[i+1]+=px[o+1]*f; riga[i+2]+=px[o+2]*f;
        riga[i+3]+=px[o]*g; riga[i+4]+=px[o+1]*g; riga[i+5]+=px[o+2]*g; }
    }
    const a=y*ky, j=Math.min(ny-1,Math.floor(a+1e-9)), f=a+ky<=j+1+1e-9||j===ny-1 ? 1 : (j+1-a)/ky;
    let o=j*nx*3; for(let i=0;i<nx*3;i++) fuori[o+i]+=riga[i]*f;
    if(f<1){ o+=nx*3; for(let i=0;i<nx*3;i++) fuori[o+i]+=riga[i]*(1-f); }
  }
  const area=1/((w/nx)*(h/ny));
  for(let i=0;i<fuori.length;i+=3){
    const r=fuori[i]*area, g=fuori[i+1]*area, b=fuori[i+2]*area;
    fuori[i]=.299*r+.587*g+.114*b; fuori[i+1]=128-.168736*r-.331264*g+.5*b; fuori[i+2]=128+.5*r-.418688*g-.081312*b;
  }
  return fuori;
}

/** Cerca un backup in una foto RGBA. Torna {corpo, corretti} (`corretti`: i
    byte rimessi a posto nel blocco messo peggio, su 64) oppure {errore}:
    "nessuna" = qui non c'è niente che si legga, "rovinata" = c'era un backup
    ma mancano dei pezzi. */
function leggi(px,w,h,taglie=TAGLIE){
  let rovinata=false;
  const lungo=Math.max(w,h), cortoVero=Math.min(w,h);
  for(const [lato,c] of taglie){
    const corto=Math.round(lato*cortoVero/lungo/96)*96;
    if(corto<96 || corto>lato) continue;
    const nu=lato/c, nv=corto/c;
    if(lungo<nu*2) continue;                 // meno di due pixel a quadretto
    for(const largo of w===h?[true,false]:[w>h]){
      const nx=largo?nu:nv, ny=largo?nv:nu, m=medie(px,w,h,nx,ny), nb=blocchi(nu,nv);
      if(!nb) continue;
      const bit=new Uint8Array(m.length);
      for(let i=0;i<m.length;i++) bit[i]=Math.round(m[i]/PASSI[i%3])&1;
      const posti=new Uint32Array(nb*255*8);
      perOgniBit(nu,nv,nb*255,(i,k,u,v)=>{ posti[i]=((u*4096)+v)*3+k; });
      // Una foto girata o specchiata dalla galleria: la griglia è la stessa,
      // letta dall'altro capo.
      for(let verso=0;verso<4;verso++){
        const blocco=(b)=>{ const r=new Uint8Array(255);
          for(let i=0;i<255;i++){ let v=0;
            for(let t=0;t<8;t++){ const q=posti[(b*255+i)*8+t], k=q%3, uv=(q-k)/3;
              let u=(uv/4096)|0, z=uv%4096; if(verso&1) u=nu-1-u; if(verso&2) z=nv-1-z;
              v=v<<1|bit[((largo?z:u)*nx+(largo?u:z))*3+k]; }
            r[i]=v; }
          return r; };
        const grezzo=blocco(0), primo=rsCorregge(grezzo);
        if(!primo || MAGIA.some((x,i)=>primo[i]!==x)) continue;
        const n=8+((primo[4]<<24|primo[5]<<16|primo[6]<<8|primo[7])>>>0);
        if(n>nb*K) continue;
        const quanti=Math.ceil(n/K), corpo=new Uint8Array(quanti*K); let peggio=0, ok=true;
        for(let b=0;b<quanti;b++){
          const g=b?blocco(b):grezzo, d=b?rsCorregge(g):primo;
          if(!d){ ok=false; break; }
          const giusto=rsCodifica(d); let e=0; for(let i=0;i<255;i++) if(giusto[i]!==g[i]) e++;
          peggio=Math.max(peggio,e); corpo.set(d,b*K);
        }
        if(ok) return {corpo:corpo.slice(0,n), corretti:peggio};
        rovinata=true;
      }
    }
  }
  return {errore: rovinata ? "rovinata" : "nessuna"};
}

const api={TAGLIE,K,misure,scrivi,leggi,rsCodifica,rsCorregge,mescola,medie};
if(typeof module==="object" && module.exports) module.exports=api;
else if(typeof WorkerGlobalScope!=="undefined" && fuori instanceof WorkerGlobalScope){
  const caso=a=>{ for(let i=0;i<a.length;i+=65536) crypto.getRandomValues(a.subarray(i,i+65536)); };
  fuori.onmessage=ev=>{
    const d=ev.data;
    try{
      if(d.op==="misure") fuori.postMessage({ok:true,misure:misure(d.w,d.h,d.byte)});
      else if(d.op==="scrivi"){ scrivi(d.px,d.w,d.h,d.c,d.corpo,caso); fuori.postMessage({ok:true,px:d.px},[d.px.buffer]); }
      else if(d.op==="leggi") fuori.postMessage({ok:true,...leggi(d.px,d.w,d.h)});
    }catch(e){ fuori.postMessage({ok:false,messaggio:String(e&&e.message||e)}); }
  };
}
})(typeof self!=="undefined"?self:globalThis);
