// SOLO DEV. Prueba de scripts/pase-verificar.mjs contra esquemas PARCIALES.
//
//   node scripts/dev/probar-pase-verificar.mjs
//
// Todo corre en UNA transacción de dev que al final se deshace (dev no
// cambia). Con los privilegios por defecto de producción simulados, revierte
// la cadena completa (4 → 3 → 2) y arma, con savepoints, estados como los que
// puede dejar una noche de pase:
//   1. la base (producción de hoy): todo FALTA, siguiente pegada B1;
//   2. pase 2 hasta el Q5 (B1–B4 completos): B1–B4 APLICADO, B5 en adelante FALTA;
//   3. bloque a medias (B5 pegado por pasos hasta el Q7): B5 A MEDIAS;
//   4. una política de un paso aplicado borrada a mano: ese paso A MEDIAS;
//   5. una función de un paso aplicado cambiada a mano: «distinto»;
//   6. un permiso de la base cambiado a mano: aviso «la base cambió»;
//   7. pase 2 completo SIN fase 2: variante sin fase 2, B3 NO VA, resto APLICADO;
//   8. pase 2 completo con fase 2 + C1 a medias (solo T1): C1 A MEDIAS;
//   9. los tres pases completos: todo APLICADO;
//  10. el plan de reversa (pase-reversa) de los estados 3 y 7.
// Sin «ignorar»: los permisos de secuencias también cuentan (la simulación
// de privilegios los deja como en producción).
import { readFileSync } from "node:fs";
import { conectarDevEscritura } from "../db/conexion.mjs";
import { PASES, cadenaCompleta, pasosDe } from "../pases/definicion.mjs";
import { huellasCatalogo } from "../pases/huellas.mjs";
import { sinTransaccion } from "../pases/consolidar.mjs";
import { ESPERADO, evaluar, estadoBloques } from "../pase-verificar.mjs";
import { planDesdeEstados, estadosPorFallo } from "../pase-reversa.mjs";
import { leerSql, seg } from "./pases-util.mjs";

const esperado = JSON.parse(readFileSync(ESPERADO, "utf8"));
const t0 = performance.now();
let fallas = 0, total = 0;
const ok = (cond, texto) => { total++; if (!cond) fallas++; console.log(`${cond ? "OK   " : "FALLA"} ${texto}`); return cond; };
const texto = (rel) => sinTransaccion(leerSql(rel), rel);

// Planes de --fallo con y sin fase 2 (puros, sin base). Sin fase 2 el merge
// no debe correrse de bloque ni revertirse el B3 / C4 que no se pegó.
const planFallo = (pase, fallo, fase2) => planDesdeEstados(pase, estadosPorFallo(pase, fallo, { fase2 }), esperado)
  .map((x) => (x.tipo === "codigo" ? "[CODIGO]" : x.unidad)).join(" ");
for (const [pase, fallo, fase2, plan] of [
  [2, "B9", true, "[CODIGO] B8 B7 B6 B5 B4 B3 B2 B1"],
  [2, "B9", false, "[CODIGO] B8 B7 B6 B5 B4 B2 B1"],
  [2, "R1", false, "[CODIGO] B8 B7 B6 B5 B4 B2 B1"],
  [2, "B8", false, "B7 B6 B5 B4 B2 B1"],
  [3, "C5", false, "C3 C2 C1"],
  [3, "C5", true, "C4 C3 C2 C1"],
]) ok(planFallo(pase, fallo, fase2) === plan, `0. --fallo=${fallo} ${fase2 ? "con" : "sin"} fase 2 → ${plan}`);

const db = await conectarDevEscritura();
const aplicar = async (p) => { await db.q(texto(p.archivo)); await db.q("reset role"); };
const estado = async () => evaluar(await huellasCatalogo((s) => db.q(s)), esperado);
const bloques = (r, pase) => Object.fromEntries(estadoBloques(r, pase).map((b) => [b.id, b]));
const resumen = (r, pase) => estadoBloques(r, pase).map((b) => `${b.id}=${b.estado}`).join(" ");
function esperar(r, pase, esperados, que) {
  const b = bloques(r, pase);
  const malos = Object.entries(esperados).filter(([id, e]) => b[id]?.estado !== e);
  ok(!malos.length, `${que}: ${resumen(r, pase)}${malos.length ? `  (esperado ${malos.map(([id, e]) => `${id}=${e}`).join(" ")})` : ""}`);
}
const todos = (pase, est, { fase2 = true } = {}) => Object.fromEntries(PASES[pase].bloques.map((b) => [b.id, !fase2 && b.opcional === "fase2" ? "no_va" : est]));

try {
  await db.q("begin");
  for (const t of ["execute on functions", "all on tables", "all on sequences"])
    await db.q(`alter default privileges for role postgres in schema public grant ${t} to anon, authenticated, service_role`);
  for (const p of [...cadenaCompleta({ fase2: true })].reverse()) { await db.q(texto(p.archivo + "-rollback")); await db.q("reset role"); }

  // 1. base
  let r = await estado();
  esperar(r, 2, todos(2, "falta"), "1. base, pase 2");
  esperar(r, 3, todos(3, "falta"), "1. base, pase 3");
  esperar(r, 4, todos(4, "falta"), "1. base, pase 4");
  ok(!r.baseCambiada.length && !r.ajenos.length, `1. base: ${r.baseCambiada.length} cambios en la base, ${r.ajenos.length} ajenos`);

  // 2. hasta el Q5
  const p2 = pasosDe(2, { fase2: true });
  const hasta = (clave) => p2.slice(0, p2.findIndex((p) => p.clave === clave) + 1);
  await db.q("savepoint s2");
  for (const p of hasta("Q5")) await aplicar(p);
  r = await estado();
  esperar(r, 2, { B1: "aplicado", B2: "aplicado", B3: "aplicado", B4: "aplicado", B5: "falta", B9: "falta" }, "2. pase 2 hasta el Q5");
  ok(r.variante === "con_fase2", `2. variante elegida: ${r.variante}`);

  // 3. B5 a medias (Q6 y Q7 pegados por pasos)
  await db.q("savepoint s3");
  for (const p of p2.filter((x) => ["Q6", "Q7"].includes(x.clave))) await aplicar(p);
  r = await estado();
  const b5 = bloques(r, 2).B5;
  esperar(r, 2, { B4: "aplicado", B5: "a_medias", B6: "falta" }, "3. B5 a medias");
  ok(b5.pasosEstado.map((e) => `${e.clave}=${e.estado}`).join(" ") === "Q6=aplicado Q7=aplicado Q8=falta Q9=falta Q10=falta Q10b=falta", `3. pasos del B5: ${b5.pasosEstado.map((e) => `${e.clave}=${e.estado}`).join(" ")}`);
  const plan3 = planDesdeEstados(2, estadoBloques(r, 2), esperado);
  const unidades3 = plan3.map((x) => x.unidad).join(" ");
  ok(unidades3 === "Q7 Q6 B4 B3 B2 B1", `10. reversa del estado 3: ${unidades3}`);
  await db.q("rollback to savepoint s3");

  // 4. una política de un paso aplicado, borrada a mano
  const pasoCon = (prefijo, pasos) => {
    for (const p of [...pasos].reverse()) {
      const e = esperado.variantes.con_fase2.find((x) => x.pase === 2 && x.clave === p.clave);
      // un objeto que el paso crea y que ningún paso posterior vuelve a tocar
      const k = Object.keys(e.cambios).find((c) => c.startsWith(prefijo) && e.cambios[c][0] === null
        && !esperado.variantes.con_fase2.some((y) => y !== e && c in y.cambios));
      if (k) return { clave: p.clave, objeto: k };
    }
    return null;
  };
  const pol = pasoCon("politica:public.", hasta("Q5"));
  await db.q("savepoint s4");
  const [, tabla, nombre] = pol.objeto.slice("politica:".length).match(/^public\.([^.]+)\.(.+)$/);
  await db.q(`drop policy "${nombre}" on public."${tabla}"`);
  r = await estado();
  const e4 = r.estados.find((e) => e.pase === 2 && e.clave === pol.clave);
  ok(e4.estado === "a_medias" && e4.objetos.some((o) => o.clave === pol.objeto && o.como === "pre"), `4. política ${pol.objeto} borrada: ${pol.clave}=${e4.estado}`);
  esperar(r, 2, { [PASES[2].bloques.find((b) => b.pasos.includes(pol.clave)).id]: "a_medias" }, "4. su bloque");
  await db.q("rollback to savepoint s4");

  // 5. una función de un paso aplicado, cambiada a mano (otra versión)
  const fn = pasoCon("funcion:", hasta("Q5"));
  await db.q("savepoint s5");
  const firma = fn.objeto.slice("funcion:".length);
  const [{ def }] = await db.q(`select pg_get_functiondef('${firma.replace(/'/g, "''")}'::regprocedure) as def`);
  // Mismo código con un comentario de más: «otra versión» del archivo.
  await db.q(def.replace(/\$function\$/, "$function$\n-- cambiado a mano"));
  r = await estado();
  const e5 = r.estados.find((e) => e.pase === 2 && e.clave === fn.clave);
  ok(e5.estado === "a_medias" && e5.objetos.some((o) => o.clave === fn.objeto && o.como === "distinto"), `5. función ${firma} cambiada: ${fn.clave}=${e5.estado} (${e5.conteo.distinto} distinto)`);
  await db.q("rollback to savepoint s5");

  // 6. un permiso de la base que ningún paso toca, cambiado a mano
  const tocados = new Set(esperado.variantes.con_fase2.flatMap((p) => Object.keys(p.cambios)));
  const kp = Object.keys(esperado.base).find((k) => /^permiso:[^:]+:anon$/.test(k) && !tocados.has(k));
  const tablaP = kp.split(":")[1];
  await db.q("savepoint s6");
  const [{ tiene }] = await db.q(`select has_table_privilege('anon', 'public."${tablaP}"', 'TRUNCATE') as tiene`);
  await db.q(`${tiene ? "revoke" : "grant"} truncate on public."${tablaP}" ${tiene ? "from" : "to"} anon`);
  r = await estado();
  ok(r.baseCambiada.includes(kp), `6. ${kp} cambiado a mano: aviso de base cambiada (${r.baseCambiada.join(", ")})`);
  esperar(r, 2, { B1: "aplicado", B4: "aplicado", B5: "falta" }, "6. los bloques no cambian");
  await db.q("rollback to savepoint s6");
  await db.q("rollback to savepoint s2");

  // 7. pase 2 completo sin fase 2
  await db.q("savepoint s7");
  for (const p of pasosDe(2, { fase2: false })) await aplicar(p);
  r = await estado();
  ok(r.variante === "sin_fase2", `7. variante elegida: ${r.variante}`);
  esperar(r, 2, todos(2, "aplicado", { fase2: false }), "7. pase 2 sin fase 2");
  esperar(r, 3, todos(3, "falta", { fase2: false }), "7. pase 3");
  const plan7 = planDesdeEstados(2, estadoBloques(r, 2), esperado);
  const unidades7 = plan7.map((x) => x.unidad).join(" ");
  ok(unidades7 === "B9 código B8 B7 B6 B5 B4 B2 B1", `10. reversa del estado 7: ${unidades7}`);
  await db.q("rollback to savepoint s7");

  // 8. pase 2 completo + C1 a medias
  for (const p of p2) await aplicar(p); // el savepoint s2 deshizo lo de hasta el Q5
  await db.q("savepoint s8");
  await aplicar(pasosDe(3, { fase2: true })[0]);
  r = await estado();
  esperar(r, 2, todos(2, "aplicado"), "8. pase 2 completo");
  esperar(r, 3, { C1: "a_medias", C2: "falta" }, "8. C1 a medias");
  await db.q("rollback to savepoint s8");

  // 9. todo
  for (const p of [...pasosDe(3, { fase2: true }), ...pasosDe(4, { fase2: true })]) await aplicar(p);
  r = await estado();
  for (const n of [2, 3, 4]) esperar(r, n, todos(n, "aplicado"), `9. todo aplicado, pase ${n}`);
  ok(!r.baseCambiada.length && !r.ajenos.length, `9. todo: ${r.baseCambiada.length} cambios en la base, ${r.ajenos.length} ajenos`);
} finally {
  await db.q("rollback").catch(() => {});
  await db.fin();
}
console.log(`\n${fallas ? `FALLAS: ${fallas} de ${total}` : `Todo en verde: ${total}/${total}`} en ${seg(t0).toFixed(0)} s. (todo se deshizo: dev no cambió)`);
process.exitCode = fallas ? 1 : 0;
