// SOLO DEV. Ensayo PASO A PASO del SQL de la noche 7 (sql/post-junta-6/),
// con el rollback de CADA archivo probado. Va encima del pase 3 completo.
//
//   node scripts/dev/ensayo-post-junta-6.mjs            # ensayo completo
//   node scripts/dev/ensayo-post-junta-6.mjs revertir   # solo deja dev sin el SQL de la noche 7
//
// 1. Revierte la cadena (rollbacks en orden inverso): dev queda como al
//    final del pase 3.
// 2. Para cada archivo: foto → aplicar → foto → rollback → foto (IGUAL a la
//    de antes) → aplicar otra vez → foto (IGUAL a la del primer aplicar).
// Al final dev queda con todo aplicado. Ojo: revertir borra los datos de las
// tablas nuevas de dev (plazos de retención, bajas, pimientas) y la columna
// version_tx de la caja.
import { spawnSync } from "node:child_process";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const RAIZ = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const SOLO_REVERTIR = process.argv[2] === "revertir";
const DIR = path.join(RAIZ, "backups", "ensayo-post-junta-6");
mkdirSync(DIR, { recursive: true });

// Orden y dependencias: docs/pase-4.md.
const PASOS = [
  ["N1", "post-junta-6/10-caja-incremental"],
  ["N2", "post-junta-6/20-mensualidad-hallazgos"],
  ["N3", "post-junta-6/30-hashes-con-sal"],
  ["N4", "post-junta-6/40-retencion"], // después del 30 (usa hash_huellas)
];

const seg = (t0) => (performance.now() - t0) / 1000;
function correr(args) {
  const r = spawnSync(process.execPath, args, { encoding: "utf8", cwd: RAIZ });
  if (r.status !== 0) throw new Error((r.stdout + r.stderr).trim().split("\n").slice(-3).join(" | "));
  return r.stdout;
}
function foto(nombre) {
  const salida = path.join(DIR, `esquema-${nombre}.sql`);
  correr([path.join(RAIZ, "scripts/db/extraer-esquema.mjs"), "--origen=dev", `--salida=${salida}`]);
  return readFileSync(salida, "utf8").replace(/\r/g, "").split("\n").filter((l) => !/^-- (Esquema de AntroApp|Extraído|Fecha|Origen|Generado)/i.test(l));
}
const igual = (a, b) => a.length === b.length && a.every((l, i) => l === b[i]);
const dif = (a, b) => {
  const sa = new Set(a), sb = new Set(b);
  return [...a.filter((l) => !sb.has(l)).slice(0, 4).map((l) => "- " + l), ...b.filter((l) => !sa.has(l)).slice(0, 4).map((l) => "+ " + l)].map((l) => l.slice(0, 150));
};
function aplicar(archivo) {
  const t0 = performance.now();
  correr([path.join(RAIZ, "scripts/db/aplicar-dev.mjs"), path.join(RAIZ, "sql", archivo + ".sql")]);
  return seg(t0);
}

const tInicio = performance.now();
console.log("-- 1. Revertir la cadena de la noche 7 (dev queda como al final del pase 3)");
for (const [, archivo] of [...PASOS].reverse()) aplicar(archivo + "-rollback");
let antes = foto("base");
if (SOLO_REVERTIR) {
  console.log("Listo: dev sin el SQL de la noche 7.");
  process.exit(0);
}

const resultados = [];
console.log("\n-- 2. Paso a paso");
try {
  for (const [clave, archivo] of PASOS) {
    const r = { clave, archivo, ok: false };
    try {
      r.aplicar = aplicar(archivo);
      const despues = foto(clave + "-1");
      r.cambia = !igual(antes, despues);
      r.rollback = aplicar(archivo + "-rollback");
      const tras = foto(clave + "-rb");
      r.rollbackExacto = igual(antes, tras);
      if (!r.rollbackExacto) r.difRollback = dif(antes, tras);
      r.reaplicar = aplicar(archivo);
      const final = foto(clave + "-2");
      r.reaplicaIgual = igual(despues, final);
      if (!r.reaplicaIgual) r.difReaplicar = dif(despues, final);
      r.ok = r.cambia && r.rollbackExacto && r.reaplicaIgual;
      antes = final;
    } catch (e) {
      r.error = e.message.slice(0, 300);
      resultados.push(r);
      console.log(`FALLA ${clave} ${archivo}: ${r.error}`);
      break;
    }
    resultados.push(r);
    console.log(`${r.ok ? "OK   " : "REVISAR"} ${clave} ${archivo.padEnd(40)} aplicar ${r.aplicar.toFixed(1)} s · rollback ${r.rollback.toFixed(1)} s ${r.rollbackExacto ? "exacto" : "NO EXACTO"} · reaplicar ${r.reaplicaIgual ? "igual" : "DISTINTO"}${r.cambia ? "" : " · NO CAMBIÓ NADA"}`);
    for (const l of [...(r.difRollback ?? []), ...(r.difReaplicar ?? [])]) console.log("        " + l);
  }
} finally {
  writeFileSync(path.join(DIR, "resultados.json"), JSON.stringify(resultados, null, 1));
}
const ok = resultados.filter((r) => r.ok).length;
console.log(`\nResultado: ${ok}/${PASOS.length} pasos con rollback exacto y reaplicación igual. Tiempo total: ${(seg(tInicio) / 60).toFixed(1)} min.`);
process.exit(ok === PASOS.length ? 0 : 1);
