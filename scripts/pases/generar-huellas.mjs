// SOLO DEV. Genera scripts/pases/huellas-esperadas.json: para cada paso de los
// pases 2, 3 y 4, qué objetos del catálogo cambia y con qué huella quedan
// (antes → después). Lo usa scripts/pase-verificar.mjs para decir, contra el
// catálogo de producción, qué pasos están aplicados, cuáles faltan y cuáles
// están a medias.
//
//   node scripts/pases/generar-huellas.mjs
//
// Todo corre en UNA transacción de dev que al final se deshace (dev no
// cambia):
//   1. Copia en la transacción los privilegios por defecto de producción
//      (lo que crea postgres nace con EXECUTE/ALL para anon y authenticated),
//      para que los permisos esperados sean los que quedarían en producción.
//   2. Revierte la cadena completa (4 → 3 → 2) y toma la huella de la base,
//      que debe ser la de producción de hoy (se compara, en solo lectura).
//   3. Con fase 2 y sin fase 2: aplica paso por paso y anota lo que cambia.
// Los índices van en su versión transaccional (mismo catálogo que CONCURRENTLY).
import { writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { conectarDevEscritura, conectarProdLectura } from "../db/conexion.mjs";
import { cadenaCompleta } from "./definicion.mjs";
import { huellasCatalogo, diferencias } from "./huellas.mjs";
import { sinTransaccion } from "./consolidar.mjs";
import { leerSql } from "../dev/pases-util.mjs";

const RAIZ = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const SALIDA = path.join(RAIZ, "scripts/pases/huellas-esperadas.json");
const t0 = performance.now();
const texto = (rel) => sinTransaccion(leerSql(rel), rel);

const db = await conectarDevEscritura();
const huellas = () => huellasCatalogo((s) => db.q(s));
let salida = 1;
try {
  await db.q("begin");
  await db.q(`alter default privileges for role postgres in schema public grant execute on functions to anon, authenticated, service_role`);
  await db.q(`alter default privileges for role postgres in schema public grant all on tables to anon, authenticated, service_role`);
  await db.q(`alter default privileges for role postgres in schema public grant all on sequences to anon, authenticated, service_role`);

  // Dev tiene que traer la cadena completa (con fase 2) para poder revertirla.
  const todos = cadenaCompleta({ fase2: true });
  for (const p of [...todos].reverse()) { await db.q(texto(p.archivo + "-rollback")); await db.q("reset role"); }
  const base = await huellas();
  const prod = await conectarProdLectura();
  let hp;
  try { hp = await huellasCatalogo((s) => prod.q(s)); } finally { await prod.fin(); }
  const dBase = diferencias(base, hp);
  console.log(`Base (dev revertido) vs producción: ${dBase.length ? dBase.length + " objetos distintos" : "idénticas"} (${Object.keys(hp).length} objetos)`);
  for (const d of dBase.slice(0, 10)) console.log(`   ${d.clave}`);
  if (dBase.length) throw new Error("la base de dev no es igual a producción: no se generan huellas");

  const variantes = {};
  for (const [nombre, fase2] of [["con_fase2", true], ["sin_fase2", false]]) {
    await db.q("savepoint variante");
    let antes = base;
    const pasos = [];
    for (const p of cadenaCompleta({ fase2 })) {
      await db.q(texto(p.archivo));
      await db.q("reset role");
      const despues = await huellas();
      const cambios = Object.fromEntries(diferencias(antes, despues).map((d) => [d.clave, [d.antes, d.despues]]));
      // Un paso que solo toca lo que no se mide (p. ej. permisos de
      // service_role) queda sin cambios: el verificador lo marca «no se puede saber».
      if (!Object.keys(cambios).length) console.log(`   aviso: ${p.pase}/${p.clave} no cambia nada medible en el catálogo`);
      pasos.push({ pase: p.pase, clave: p.clave, archivo: p.archivo, cambios });
      antes = despues;
    }
    variantes[nombre] = pasos;
    console.log(`${nombre}: ${pasos.length} pasos, ${pasos.reduce((s, p) => s + Object.keys(p.cambios).length, 0)} cambios de objetos`);
    await db.q("rollback to savepoint variante");
  }
  writeFileSync(SALIDA, JSON.stringify({
    nota: "GENERADO por scripts/pases/generar-huellas.mjs (dev, con los privilegios por defecto de producción). No editar a mano.",
    generado: new Date().toISOString(),
    base,
    variantes,
  }) + "\n");
  console.log(`Escrito ${path.relative(RAIZ, SALIDA)} en ${((performance.now() - t0) / 1000).toFixed(0)} s.`);
  salida = 0;
} finally {
  await db.q("rollback").catch(() => {});
  await db.fin();
}
console.log("(todo se deshizo: dev no cambió)");
process.exitCode = salida;
