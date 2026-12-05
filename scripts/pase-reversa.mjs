// Rollback de emergencia de un pase. Dice el ORDEN EXACTO de los rollbacks
// desde el punto donde quedó el pase hasta el inicio, con los archivos listos
// para pegar. Solo lee la base (nunca escribe en ella).
//
//   node scripts/pase-reversa.mjs --pase=2                  # detecta en producción qué quedó aplicado
//   node scripts/pase-reversa.mjs --pase=2 --fallo=B6 --con-fase2   # «falló el bloque B6»: revierte B5 … B1
//   node scripts/pase-reversa.mjs --pase=2 --fallo=Q12 --sin-fase2  # «falló el paso Q12» (pase por pasos)
//     (con --fallo, en los pases 2 y 3 hay que decir --con-fase2 o --sin-fase2)
//   node scripts/pase-reversa.mjs --pase=2 --escribir       # además copia los archivos numerados a backups/
//   node scripts/pase-reversa.mjs --pase=2 --origen=dev     # detecta en antroapp-dev (ensayos)
//
// Con --fallo no se lee la base: se supone que todo lo anterior al fallo se
// aplicó completo y que lo que falló no dejó nada (cada bloque y cada archivo
// van en una transacción; la excepción son los índices CONCURRENTLY del Q23 y
// del T12b por pasos, que se revierten con «drop … if exists»: no fallan si
// el índice no llegó a crearse).
// Sin --fallo se detecta con scripts/pase-verificar.mjs (huellas del
// catálogo): un bloque APLICADO se revierte con el rollback del bloque; uno A
// MEDIAS (se pegó por pasos), con los rollbacks de sus pasos aplicados.
import { readFileSync, writeFileSync, mkdirSync, copyFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { conectarProdLectura, conectarDevEscritura } from "./db/conexion.mjs";
import { PASES, archivoBloque, paso as pasoDe } from "./pases/definicion.mjs";
import { huellasCatalogo } from "./pases/huellas.mjs";
import { ESPERADO, evaluar, estadoBloques } from "./pase-verificar.mjs";

const RAIZ = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");

// Tablas que crea un paso (su rollback las borra, con sus datos).
function tablasNuevas(esperado, pase, clave) {
  const pasos = Object.values(esperado.variantes).flat().filter((p) => p.pase === pase && p.clave === clave);
  const t = new Set();
  for (const p of pasos) for (const [k, [pre, post]] of Object.entries(p.cambios))
    if (k.startsWith("relacion:") && pre === null && post !== null && !k.endsWith("_seq")) t.add(k.slice(9)); // las secuencias van con su tabla
  return [...t].sort();
}

// Rollback de un paso suelto: el de producción si tiene variante (índices).
function rollbackDePaso(p) {
  const rel = (p.archivoProd ?? p.archivo) + "-rollback";
  return { archivo: `sql/${rel}.sql`, porSentencias: Boolean(p.archivoProd) };
}

// Plan: lista de { tipo: "sql"|"codigo", archivo, unidad, tablas, nota }.
export function planDesdeEstados(pase, bloques, esperado) {
  const plan = [];
  // El índice del merge se busca por id en la lista que llega (con o sin los
  // bloques de fase 2), no en la definición: si no, sin fase 2 se corre uno.
  const idMerge = PASES[pase].bloques.find((b) => b.despuesDelMerge)?.id;
  const merge = idMerge ? bloques.findIndex((b) => b.id === idMerge) : -1;
  const codigo = { tipo: "codigo", unidad: "código", nota: "SOLO si ya se hizo el merge: Vercel → Deployments → el deploy anterior → Instant Rollback. El SQL de antes del merge es compatible con el código anterior." };
  // El merge se hace con el bloque anterior COMPLETO: si quedó a medias, no hubo merge.
  const completo = (i) => bloques[i]?.estado === "aplicado";
  // Pases 3 y 4: el merge va después de todo el SQL → el código se revierte primero.
  if (merge === -1 && completo(bloques.length - 1)) plan.push(codigo);
  for (let i = bloques.length - 1; i >= 0; i--) {
    const b = bloques[i];
    // Pase 2: el merge va entre el B8 y el B9. Con el B8 aplicado, el código
    // nuevo pudo haberse publicado: se revierte antes del SQL de antes del merge.
    if (i === merge - 1 && (completo(i) || bloques.slice(merge).some((x) => x.estado !== "falta" && x.estado !== "no_va"))) plan.push(codigo);
    if (b.estado === "aplicado") {
      plan.push({ tipo: "sql", unidad: b.id, archivo: archivoBloque(pase, b, true), tablas: b.pasos.flatMap((c) => tablasNuevas(esperado, pase, c)) });
    } else if (b.estado === "a_medias") {
      for (const e of [...b.pasosEstado].reverse()) {
        if (e.estado === "falta") continue;
        const p = pasoDe(pase, e.clave);
        const r = rollbackDePaso(p);
        plan.push({
          tipo: "sql", unidad: e.clave, archivo: r.archivo, tablas: tablasNuevas(esperado, pase, e.clave),
          nota: [r.porSentencias && "una sentencia a la vez (CONCURRENTLY)", e.estado === "a_medias" && !r.porSentencias && "ESTE PASO QUEDÓ A MEDIAS: revisar con pase-verificar --detalle antes de pegarlo"].filter(Boolean).join("; ") || undefined,
        });
      }
    }
  }
  return plan;
}

// Estados supuestos a partir de «falló X»: lo anterior aplicado, X y lo demás no.
// Sin fase 2, sus bloques quedan «no_va» (como los marca la detección).
export function estadosPorFallo(pase, fallo, { fase2 = true } = {}) {
  const P = PASES[pase];
  const bloques = P.bloques.filter((b) => fase2 || b.opcional !== "fase2");
  const noVa = P.bloques.filter((b) => !fase2 && b.opcional === "fase2").map((b) => ({ ...b, estado: "no_va", pasosEstado: [] }));
  const iBloque = bloques.findIndex((b) => b.id === fallo);
  const orden = bloques.flatMap((b) => b.pasos);
  const iPaso = orden.indexOf(fallo);
  if (iBloque === -1 && iPaso === -1) throw new Error(`--fallo=${fallo}: no es un bloque ni un paso del ${P.nombre}`);
  const estados = bloques.map((b, i) => {
    if (iBloque !== -1) return { ...b, estado: i < iBloque ? "aplicado" : "falta", pasosEstado: [] };
    const pasosEstado = b.pasos.map((c) => ({ clave: c, estado: orden.indexOf(c) < iPaso ? "aplicado" : "falta" }));
    const n = pasosEstado.filter((e) => e.estado === "aplicado").length;
    return { ...b, estado: n === 0 ? "falta" : n === b.pasos.length ? "aplicado" : "a_medias", pasosEstado };
  });
  // En el orden de la definición, con los de fase 2 como «no_va» si no van.
  return P.bloques.map((b) => estados.find((x) => x.id === b.id) ?? noVa.find((x) => x.id === b.id));
}

export async function detectar(pase, origen = "prod") {
  const esperado = JSON.parse(readFileSync(ESPERADO, "utf8"));
  const db = origen === "dev" ? await conectarDevEscritura() : await conectarProdLectura();
  let S;
  try {
    if (origen === "dev") await db.q("begin read only");
    S = await huellasCatalogo((s) => db.q(s));
  } finally {
    if (origen === "dev") await db.q("rollback").catch(() => {});
    await db.fin();
  }
  const r = evaluar(S, esperado, { ignorar: origen === "dev" ? ["permiso_secuencia:"] : [] });
  return { esperado, resultado: r, bloques: estadoBloques(r, pase) };
}

async function main() {
  const args = process.argv.slice(2);
  const pase = Number(args.find((a) => a.startsWith("--pase="))?.slice(7) ?? 2);
  const fallo = args.find((a) => a.startsWith("--fallo="))?.slice(8);
  const origen = args.find((a) => a.startsWith("--origen="))?.slice(9) ?? "prod";
  const sinFase2 = args.includes("--sin-fase2");
  const conFase2 = args.includes("--con-fase2");
  if (fallo && PASES[pase]?.bloques.some((b) => b.opcional === "fase2") && sinFase2 === conFase2)
    throw new Error("Con --fallo, di si el pase llevó la fase 2: --con-fase2 o --sin-fase2 (si no, el plan revierte bloques que no se pegaron).");
  if (!PASES[pase]) throw new Error("--pase=2|3|4");
  let bloques, esperado;
  if (fallo) {
    esperado = JSON.parse(readFileSync(ESPERADO, "utf8"));
    bloques = estadosPorFallo(pase, fallo, { fase2: !sinFase2 });
    console.log(`${PASES[pase].nombre}: se supone que falló ${fallo} y que lo anterior quedó completo.`);
  } else {
    const d = await detectar(pase, origen);
    ({ esperado, bloques } = d);
    console.log(`${PASES[pase].nombre}: estado detectado en ${origen === "dev" ? "antroapp-dev" : "PRODUCCIÓN (solo lectura)"}: ${bloques.map((b) => `${b.id}=${b.estado}`).join(" ")}`);
    if (d.resultado.baseCambiada.length) console.log(`AVISO: ${d.resultado.baseCambiada.length} objeto(s) de la base cambiaron fuera de los pases: revisar con pase-verificar antes de revertir.`);
  }
  const plan = planDesdeEstados(pase, bloques, esperado);
  if (!plan.some((x) => x.tipo === "sql")) {
    console.log("No hay nada que revertir: no quedó ningún bloque ni paso aplicado de este pase.");
    return;
  }
  console.log(`\nOrden exacto (uno por pegada en el SQL Editor; cada uno en su transacción):`);
  let n = 0;
  for (const x of plan) {
    n++;
    if (x.tipo === "codigo") { console.log(`  ${String(n).padStart(2)}. [código] ${x.nota}`); continue; }
    console.log(`  ${String(n).padStart(2)}. ${x.unidad.padEnd(5)} ${x.archivo}`);
    if (x.tablas?.length) console.log(`      borra las tablas (y sus datos): ${x.tablas.join(", ")} — exportarlas antes si ya se usaron`);
    if (x.nota) console.log(`      ${x.nota}`);
  }
  console.log("\nDespués de cada pegada: node scripts/pase-verificar.mjs --pase=" + pase + " (el bloque revertido debe salir FALTA).");
  console.log("Si una pegada falla: NO seguir con la siguiente; copiar el mensaje y revisar.");
  if (args.includes("--escribir")) {
    const hora = new Intl.DateTimeFormat("sv-SE", { timeZone: "America/Mexico_City", dateStyle: "short", timeStyle: "short" }).format(new Date()).replace(" ", "-").replace(":", "");
    const dir = path.join(RAIZ, "backups", `reversa-pase${pase}-${hora}`);
    mkdirSync(dir, { recursive: true });
    const leeme = [`Rollback del ${PASES[pase].nombre}, en este orden (generado por scripts/pase-reversa.mjs):`, ""];
    let i = 0;
    for (const x of plan) {
      i++;
      const pre = String(i).padStart(2, "0");
      if (x.tipo === "codigo") { leeme.push(`${pre}. [código] ${x.nota}`); continue; }
      const destino = `${pre}-${x.unidad}-${path.basename(x.archivo)}`;
      copyFileSync(path.join(RAIZ, x.archivo), path.join(dir, destino));
      leeme.push(`${pre}. ${destino}${x.nota ? `  (${x.nota})` : ""}`);
    }
    writeFileSync(path.join(dir, "LEEME.txt"), leeme.join("\n") + "\n");
    console.log(`\nArchivos copiados y numerados en ${path.relative(RAIZ, dir)} (fuera de Git).`);
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) await main();
