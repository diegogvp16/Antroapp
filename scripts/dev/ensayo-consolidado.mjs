// SOLO DEV. Ensayo de los pases CONSOLIDADOS (sql/pase-N-consolidado/) contra
// la versión por pasos (un archivo por pegada).
//
//   node scripts/dev/ensayo-consolidado.mjs                # pases 2, 3 y 4
//   node scripts/dev/ensayo-consolidado.mjs --pases=2      # solo el 2 (dev queda sin los pases 3 y 4)
//   node scripts/dev/ensayo-consolidado.mjs --sin-fase2    # sin los bloques/pasos de la fase 2
//
// 1. Foto de dev como está (extraer-esquema + huellas).
// 2. Revierte la cadena completa por pasos (4 → 3 → 2, rollbacks en orden
//    inverso): dev queda con el esquema de producción. Lo compara con el
//    catálogo de producción (solo lectura): esquema y huellas.
// 3. Para cada pase pedido, en orden:
//    a. VERSIÓN POR PASOS: aplica cada archivo como se pegaría (los índices de
//       producción con CONCURRENTLY, una sentencia a la vez). Foto «por pasos».
//    b. La revierte por pasos y revisa que quede igual que antes del pase.
//    c. VERSIÓN CONSOLIDADA, bloque por bloque: aplicar → foto → rollback del
//       bloque (debe quedar IDÉNTICO a antes) → aplicar otra vez (IDÉNTICO a la
//       primera) → pegarlo una tercera vez (la guarda lo rechaza y no cambia
//       nada) → probar el rollback fuera de orden si hay un bloque anterior.
//    d. Compara el final consolidado contra el final por pasos: el texto del
//       esquema (extraer-esquema) y las huellas (funciones con md5, permisos de
//       anon/authenticated/service_role, políticas…) deben ser IDÉNTICOS.
// 4. Al final dev queda con todos los pases aplicados (consolidados), y se
//    compara con la foto del paso 1.
// Ojo: revertir borra los datos de las tablas nuevas de dev.
import { writeFileSync, mkdirSync } from "node:fs";
import path from "node:path";
import { conectarProdLectura } from "../db/conexion.mjs";
import { PASES, pasosDe, bloquesDe, archivoBloque } from "../pases/definicion.mjs";
import { huellasCatalogo, diferencias } from "../pases/huellas.mjs";
import { RAIZ, exigirCadenaCompleta, aplicarArchivo, aplicarRuta, fotoEsquema, huellasDev, igual, dif, seg } from "./pases-util.mjs";

const fase2 = !process.argv.includes("--sin-fase2");
const PEDIDOS = (process.argv.find((a) => a.startsWith("--pases="))?.slice(8) ?? "2,3,4").split(",").map(Number);
const DIR = path.join(RAIZ, "backups", "ensayo-consolidado");
mkdirSync(DIR, { recursive: true });
const tInicio = performance.now();
const resumen = [];
let fallas = 0;
const nota = (ok, texto) => { if (!ok) fallas++; console.log(`${ok ? "OK   " : "FALLA"} ${texto}`); return ok; };
const foto = async (nombre) => ({ esquema: fotoEsquema(nombre, DIR), huellas: await huellasDev() });
function mismaFoto(a, b, que) {
  const e = igual(a.esquema, b.esquema);
  const dh = diferencias(a.huellas, b.huellas);
  const ok = nota(e && dh.length === 0, `${que}: esquema ${e ? "idéntico" : "DISTINTO"}, huellas ${dh.length ? `${dh.length} distintas` : "idénticas"} (${Object.keys(b.huellas).length} objetos)`);
  if (!ok) {
    for (const l of dif(a.esquema, b.esquema)) console.log("      " + l);
    for (const d of dh.slice(0, 8)) console.log(`      ${d.clave}: ${d.antes ?? "(no existe)"} → ${d.despues ?? "(no existe)"}`);
  }
  return ok;
}
// La versión por pasos de producción: los índices con CONCURRENTLY.
const archivoPorPasos = (p) => p.archivoProd ?? p.archivo;

await exigirCadenaCompleta();
const inicial = await foto("inicial");
console.log(`Dev al empezar: ${inicial.esquema.length} líneas de esquema, ${Object.keys(inicial.huellas).length} objetos.`);

// ---- 2. Revertir todo por pasos ----
console.log("\n-- Revertir la cadena completa por pasos (4 → 3 → 2)");
for (const n of [4, 3, 2]) for (const p of [...pasosDe(n, { fase2 })].reverse()) await aplicarArchivo(archivoPorPasos(p) + "-rollback");
const base = await foto("base");
{
  const prod = fotoEsquema("prod", DIR, "prod");
  const sb = new Set(base.esquema), sp = new Set(prod);
  const d = [...base.esquema.filter((l) => !sp.has(l)), ...prod.filter((l) => !sb.has(l))];
  // Privilegios por defecto de cada proyecto: los GRANT a service_role, y
  // «execute … to anon/authenticated» explícito en producción donde dev solo
  // tiene «to public» (mismo efecto: PUBLIC incluye a anon y authenticated;
  // las huellas usan has_function_privilege y salen iguales).
  const publicaEnBase = (l) => {
    const m = l.match(/^grant execute on function (.+) to (anon|authenticated);$/);
    return m && sb.has(`grant execute on function ${m[1]} to public;`) && sp.has(l);
  };
  const otras = d.filter((l) => !/ to service_role;$/.test(l) && !publicaEnBase(l));
  nota(otras.length === 0, `base de dev vs esquema de producción: ${d.length ? `${otras.length ? otras.length + " líneas distintas además de" : "solo difieren"} ${d.length - otras.length} GRANT de privilegios por defecto (service_role, o anon/authenticated explícitos donde dev tiene PUBLIC)` : "idénticos"}`);
  for (const l of otras.slice(0, 10)) console.log("      " + l.slice(0, 160));
  const db = await conectarProdLectura();
  let hp;
  try { hp = await huellasCatalogo((s) => db.q(s)); } finally { await db.fin(); }
  const hb = await huellasDev({ conServiceRole: false });
  const dh = diferencias(hb, hp);
  nota(dh.length === 0, `huellas de la base de dev vs producción (sin service_role): ${dh.length ? dh.length + " distintas" : "idénticas"} (${Object.keys(hp).length} objetos)`);
  for (const x of dh.slice(0, 10)) console.log(`      ${x.clave}: dev ${x.antes ?? "(no existe)"} · prod ${x.despues ?? "(no existe)"}`);
}

let antesDelPase = base;
for (const n of [2, 3, 4]) {
  if (!PEDIDOS.includes(n)) break; // los pases van en orden: sin el 2 no hay 3
  const P = PASES[n];
  const r = { pase: n, pasos: pasosDe(n, { fase2 }).length, bloques: bloquesDe(n, { fase2 }).length };
  console.log(`\n==== ${P.nombre}: ${r.pasos} pasos → ${r.bloques} bloques ====`);

  // a. por pasos
  let t0 = performance.now();
  for (const p of pasosDe(n, { fase2 })) {
    try { await aplicarArchivo(archivoPorPasos(p)); } catch (e) { nota(false, `por pasos ${p.clave} (${p.archivo}): ${e.message}`); throw e; }
  }
  r.porPasosSeg = seg(t0);
  const porPasos = await foto(`pase${n}-por-pasos`);
  console.log(`Por pasos: ${r.pasos} archivos en ${r.porPasosSeg.toFixed(1)} s.`);
  // b. revertir por pasos
  for (const p of [...pasosDe(n, { fase2 })].reverse()) await aplicarArchivo(archivoPorPasos(p) + "-rollback");
  mismaFoto(antesDelPase, await foto(`pase${n}-por-pasos-revertido`), "revertir por pasos deja lo de antes del pase");

  // c. consolidado
  r.bloquesDetalle = [];
  let antes = antesDelPase;
  t0 = performance.now();
  for (const [i, b] of bloquesDe(n, { fase2 }).entries()) {
    const d = { id: b.id, pasos: b.pasos.length };
    try {
      d.aplicar = await aplicarRuta(archivoBloque(n, b));
    } catch (e) { nota(false, `${b.id} no se aplicó: ${e.message}`); throw e; }
    const despues = await foto(`${b.id}-1`);
    d.cambia = !igual(antes.esquema, despues.esquema);
    nota(d.cambia, `${b.id} (${b.pasos.join(", ")}) aplicado en ${d.aplicar.toFixed(1)} s`);
    d.rollback = await aplicarRuta(archivoBloque(n, b, true));
    d.rollbackExacto = mismaFoto(antes, await foto(`${b.id}-rb`), `${b.id} rollback (${d.rollback.toFixed(1)} s) deja lo de antes`);
    await aplicarRuta(archivoBloque(n, b));
    const otra = await foto(`${b.id}-2`);
    d.reaplicaIgual = mismaFoto(despues, otra, `${b.id} reaplicado queda igual que la primera vez`);
    // Guarda: pegarlo otra vez no cambia nada.
    try { await aplicarRuta(archivoBloque(n, b)); d.guarda = false; } catch (e) { d.guarda = /ya está aplicado/.test(e.message); }
    d.guarda = nota(d.guarda && igual(otra.esquema, fotoEsquema(`${b.id}-3`, DIR)), `${b.id} pegado dos veces: la guarda lo rechaza y no cambia nada`);
    // Guarda: el rollback de un bloque anterior no corre con este aplicado.
    if (i > 0) {
      const anterior = bloquesDe(n, { fase2 })[i - 1];
      let rechazado = false;
      try { await aplicarRuta(archivoBloque(n, anterior, true)); } catch (e) { rechazado = /Primero se revierte el bloque/.test(e.message); }
      d.guardaRollback = nota(rechazado && igual(otra.esquema, fotoEsquema(`${b.id}-4`, DIR)), `rollback de ${anterior.id} con ${b.id} aplicado: la guarda lo rechaza y no cambia nada`);
    }
    r.bloquesDetalle.push(d);
    antes = otra;
  }
  r.consolidadoSeg = r.bloquesDetalle.reduce((s, d) => s + d.aplicar, 0);
  // d. comparar
  r.identico = mismaFoto(porPasos, antes, `${P.nombre}: consolidado vs por pasos`);
  resumen.push(r);
  antesDelPase = antes;
}
mismaFoto(inicial, antesDelPase, "dev al final vs dev al empezar");
writeFileSync(path.join(DIR, "resumen.json"), JSON.stringify(resumen, null, 1));
console.log(`\nResumen:`);
for (const r of resumen)
  console.log(`  ${PASES[r.pase].nombre}: ${r.pasos} pasos → ${r.bloques} bloques; por pasos ${r.porPasosSeg.toFixed(1)} s, consolidado ${r.consolidadoSeg.toFixed(1)} s; final ${r.identico ? "IDÉNTICO" : "DISTINTO"}`);
console.log(`\n${fallas ? `FALLAS: ${fallas}` : "Todo en verde."} Tiempo total: ${(seg(tInicio) / 60).toFixed(1)} min.`);
process.exitCode = fallas ? 1 : 0;
