// SOLO DEV. Ensayo del rollback de emergencia (scripts/pase-reversa.mjs):
// el pase falla A PROPÓSITO en varios puntos y se revierte con el plan que da
// la reversa, hasta que el esquema vuelve EXACTO al de antes del pase.
//
//   node scripts/dev/ensayo-reversa.mjs
//
// 1. Revierte la cadena completa por pasos (4 → 3 → 2): dev queda como
//    producción. Foto «base» (extraer-esquema + huellas con service_role).
// 2. Para cada punto de falla:
//    a. pega como en la noche del pase lo que va antes del punto (bloques
//       consolidados o archivos por pasos);
//    b. pega lo que falla con un error al final (raise exception antes del
//       commit, o a la mitad de los CONCURRENTLY): no debe quedar nada;
//    c. detecta el estado con pase-reversa (huellas del catálogo de dev) y
//       compara el plan con el de «--fallo=<punto>»;
//    d. pega el plan en orden y revisa que el esquema y las huellas queden
//       IDÉNTICOS a los de antes del pase.
// 3. Deja dev con los tres pases aplicados (bloques consolidados) y lo
//    compara con la foto del principio.
// Ojo: revertir borra los datos de las tablas nuevas de dev.
import path from "node:path";
import { PASES, pasosDe, bloquesDe, archivoBloque } from "../pases/definicion.mjs";
import { diferencias } from "../pases/huellas.mjs";
import { detectar, planDesdeEstados, estadosPorFallo } from "../pase-reversa.mjs";
import { RAIZ, exigirCadenaCompleta, leer, leerSql, sentencias, porSentencias, aplicarTexto, aplicarArchivo, aplicarRuta, fotoEsquema, huellasDev, igual, dif, seg } from "./pases-util.mjs";
import { conectarDevEscritura } from "../db/conexion.mjs";

const DIR = path.join(RAIZ, "backups", "ensayo-reversa");
const t0 = performance.now();
let fallas = 0, total = 0;
const ok = (cond, texto) => { total++; if (!cond) fallas++; console.log(`${cond ? "OK   " : "FALLA"} ${texto}`); return cond; };
const foto = async (nombre) => ({ esquema: fotoEsquema(nombre, DIR), huellas: await huellasDev() });
function misma(a, b, que) {
  const e = igual(a.esquema, b.esquema);
  const dh = diferencias(a.huellas, b.huellas);
  const r = ok(e && !dh.length, `${que}: esquema ${e ? "idéntico" : "DISTINTO"}, huellas ${dh.length ? dh.length + " distintas" : "idénticas"}`);
  if (!r) {
    for (const l of dif(a.esquema, b.esquema)) console.log("      " + l);
    for (const d of dh.slice(0, 8)) console.log(`      ${d.clave}`);
  }
  return r;
}
const porPasos = (p) => p.archivoProd ?? p.archivo; // como en producción: índices con CONCURRENTLY
const FALLA = `do $falla$ begin raise exception 'FALLA A PROPÓSITO (ensayo de reversa)'; end $falla$;\n`;

// Pega un texto que falla. Con commit propio, el error va justo antes del commit.
async function pegarConFalla(texto) {
  const i = texto.lastIndexOf("\ncommit;");
  const roto = i === -1 ? texto + "\n" + FALLA : texto.slice(0, i) + "\n" + FALLA + texto.slice(i);
  try { await aplicarTexto(roto); return false; } catch (e) { return /FALLA A PROPÓSITO/.test(e.message); }
}

// Pega el plan de la reversa en orden (el paso de código no se pega).
async function pegarPlan(plan) {
  for (const x of plan) {
    if (x.tipo !== "sql") continue;
    const rel = x.archivo.replace(/^sql\//, "").replace(/\.sql$/, "");
    if (x.archivo.startsWith("sql/pase-")) await aplicarRuta(x.archivo);
    else if (porSentencias(rel)) await aplicarArchivo(rel);
    else await aplicarTexto(leerSql(rel));
  }
}
const unidades = (plan) => plan.map((x) => x.unidad).join(" ");

await exigirCadenaCompleta();
const inicial = await foto("inicial");
console.log("-- Revertir la cadena completa por pasos (4 → 3 → 2)");
for (const n of [4, 3, 2]) for (const p of [...pasosDe(n, { fase2: true })].reverse()) await aplicarArchivo(porPasos(p) + "-rollback");
const base = await foto("base");

async function escenario(pase, nombre, fallo, preparar, antes, ajustar = (u) => u) {
  console.log(`\n== ${PASES[pase].nombre}: ${nombre}`);
  const t = performance.now();
  const fallo2 = await preparar();
  ok(fallo2, `${nombre}: la pegada falló a propósito`);
  const d = await detectar(pase, "dev");
  const plan = planDesdeEstados(pase, d.bloques, d.esperado);
  const supuesto = ajustar(unidades(planDesdeEstados(pase, estadosPorFallo(pase, fallo), d.esperado)));
  console.log(`      detectado: ${d.bloques.map((b) => `${b.id}=${b.estado}`).join(" ")}`);
  console.log(`      plan: ${unidades(plan) || "(nada)"}`);
  ok(unidades(plan) === supuesto, `plan detectado = plan de --fallo=${fallo} (${supuesto || "nada"})`);
  ok(!d.resultado.baseCambiada.length, `sin cambios fuera de los pases (${d.resultado.baseCambiada.length})`);
  await pegarPlan(plan);
  const despues = await detectar(pase, "dev");
  ok(despues.bloques.every((b) => b.estado === "falta" || b.estado === "no_va"), `después del plan: ${despues.bloques.map((b) => `${b.id}=${b.estado}`).join(" ")}`);
  misma(antes, await foto(`${nombre.replace(/\W+/g, "-")}`), `${nombre}: vuelve EXACTO a antes del pase (${seg(t).toFixed(0)} s)`);
}

const b2 = bloquesDe(2, { fase2: true });
const p2 = pasosDe(2, { fase2: true });
const bloquesHasta = async (pase, id) => { for (const b of bloquesDe(pase, { fase2: true })) { if (b.id === id) break; await aplicarRuta(archivoBloque(pase, b)); } };
const pasosHasta = async (clave) => { for (const p of p2) { if (p.clave === clave) break; await aplicarArchivo(porPasos(p)); } };
const bloque = (pase, id) => bloquesDe(pase, { fase2: true }).find((b) => b.id === id);

// 1–4: consolidado, falla un bloque entero (su transacción no deja nada).
for (const id of ["B2", "B5", "B7", "B9"]) {
  await escenario(2, `falla el bloque ${id}`, id, async () => {
    await bloquesHasta(2, id);
    return pegarConFalla(leer(archivoBloque(2, bloque(2, id))));
  }, base);
}
// 5: por pasos, falla el Q8 (el B5 queda a medias: Q6 y Q7 aplicados).
await escenario(2, "por pasos, falla el Q8", "Q8", async () => {
  await pasosHasta("Q8");
  return pegarConFalla(leerSql(porPasos(p2.find((p) => p.clave === "Q8"))));
}, base);
// 6: por pasos, el Q23 (CONCURRENTLY, una sentencia a la vez) se corta a la
// mitad: quedan índices sueltos, sin transacción que los deshaga.
await escenario(2, "por pasos, el Q23 se corta a la mitad", "Q23", async () => {
  await pasosHasta("Q23");
  const ss = sentencias(leerSql(porPasos(p2.find((p) => p.clave === "Q23"))));
  const db = await conectarDevEscritura();
  try { for (const s of ss.slice(0, Math.ceil(ss.length / 2))) await db.q(s); } finally { await db.fin(); }
  console.log(`      Q23: ${Math.ceil(ss.length / 2)} de ${ss.length} sentencias antes del corte`);
  return true;
}, base, (u) => "Q23 " + u); // el Q23 a medias también se revierte (drop … if exists); sin merge: el B8 no se completó
// 7: pase 3 con el pase 2 completo; falla el C3.
for (const b of b2) await aplicarRuta(archivoBloque(2, b));
const conPase2 = await foto("con-pase2");
await escenario(3, "falla el bloque C3", "C3", async () => {
  await bloquesHasta(3, "C3");
  return pegarConFalla(leer(archivoBloque(3, bloque(3, "C3"))));
}, conPase2);

// Dejar dev como estaba: los tres pases, consolidados.
console.log("\n-- Dejar dev con los pases 2, 3 y 4 (bloques consolidados)");
for (const n of [3, 4]) for (const b of bloquesDe(n, { fase2: true })) await aplicarRuta(archivoBloque(n, b));
misma(inicial, await foto("final"), "dev al final vs dev al empezar");
console.log(`\n${fallas ? `FALLAS: ${fallas} de ${total}` : `Todo en verde: ${total}/${total}`} en ${(seg(t0) / 60).toFixed(1)} min.`);
process.exitCode = fallas ? 1 : 0;
