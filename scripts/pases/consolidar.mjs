// Genera los bloques consolidados de los pases 2, 3 y 4 en
// sql/pase-N-consolidado/: cada bloque junta varios archivos del pase en UNA
// transacción (una sola pegada en el SQL Editor), con su rollback.
//
//   node scripts/pases/consolidar.mjs              # escribe los archivos
//   node scripts/pases/consolidar.mjs --comprobar  # solo revisa que estén al día (sale con 1 si no)
//
// Qué lleva cada bloque:
//   1. Una guarda (DO) que se niega a correr si falta el bloque anterior o si
//      este ya está aplicado (y, en el rollback, si este no está aplicado o si
//      ya hay un bloque posterior). Si se niega, no cambia nada.
//   2. Los archivos del pase, en su orden, sin sus propios begin/commit.
//   3. Un solo begin … commit alrededor de todo.
// Los índices van en su versión transaccional (sin CONCURRENTLY): mismo
// catálogo, y con las tablas de producción de hoy (cientos de filas) el
// candado dura milisegundos. Ver docs/pase-2-consolidado.md.
import { createHash } from "node:crypto";
import { readFileSync, writeFileSync, mkdirSync, existsSync, readdirSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { PASES, paso, archivoBloque, dirConsolidado } from "./definicion.mjs";

const RAIZ = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const leerSql = (rel) => readFileSync(path.join(RAIZ, "sql", rel + ".sql"), "utf8").replace(/\r\n/g, "\n");
const huella = (texto) => createHash("sha256").update(texto).digest("hex").slice(0, 12);

// Quita el begin/commit propio de un archivo (deben ser 0 o 2 líneas: el
// begin antes de todo y el commit al final). Cualquier otra cosa es un error.
export function sinTransaccion(texto, nombre) {
  const lineas = texto.split("\n");
  const marcas = lineas.map((l, i) => [i, /^\s*(begin|commit)\s*;\s*(--.*)?$/i.exec(l)?.[1]?.toLowerCase()]).filter(([, m]) => m);
  if (marcas.length === 0) return texto;
  if (marcas.length !== 2 || marcas[0][1] !== "begin" || marcas[1][1] !== "commit")
    throw new Error(`${nombre}: begin/commit inesperados (${marcas.map(([i, m]) => `${m}@${i + 1}`).join(", ")})`);
  const [ib, ic] = [marcas[0][0], marcas[1][0]];
  const fuera = [...lineas.slice(0, ib), ...lineas.slice(ic + 1)].filter((l) => l.trim() && !/^\s*--/.test(l));
  if (fuera.length) throw new Error(`${nombre}: hay sentencias fuera del begin/commit: ${fuera[0].slice(0, 80)}`);
  lineas[ib] = `-- (${marcas[0][1]} propio del archivo: lo pone el bloque)`;
  lineas[ic] = `-- (${marcas[1][1]} propio del archivo: lo pone el bloque)`;
  return lineas.join("\n");
}

const esc = (s) => s.replace(/'/g, "''");
const cond = (expr) => `coalesce((${expr}), false)`;

// Bloques en el orden global (pase 2 → 3 → 4), para las guardas del rollback.
const GLOBAL = [2, 3, 4].flatMap((n) => PASES[n].bloques.map((b) => ({ pase: n, ...b })));

function guarda(pase, b, rollback) {
  const lineas = [];
  if (!rollback) {
    for (const [expr, que] of b.requiere ?? [])
      lineas.push(`  if not ${cond(expr)} then raise exception 'Falta ${esc(que)}. No se aplicó nada del bloque ${b.id}.'; end if;`);
    for (const [expr, que] of b.prohibe ?? [])
      lineas.push(`  if ${cond(expr)} then raise exception '${esc(que)}. No se aplicó nada del bloque ${b.id}.'; end if;`);
    lineas.push(`  if ${cond(b.marca)} then raise exception 'El bloque ${b.id} ya está aplicado. No se repite (no cambió nada).'; end if;`);
  } else {
    lineas.push(`  if not ${cond(b.marca)} then raise exception 'El bloque ${b.id} no está aplicado: no hay nada que revertir (no cambió nada).'; end if;`);
    const i = GLOBAL.findIndex((x) => x.pase === pase && x.id === b.id);
    for (const post of GLOBAL.slice(i + 1))
      lineas.push(`  if ${cond(post.marca)} then raise exception 'Primero se revierte el bloque ${post.id} (${PASES[post.pase].nombre}). No cambió nada.'; end if;`);
  }
  return [`do $guarda$`, `begin`, ...lineas, `end`, `$guarda$;`].join("\n");
}

function generarBloque(pase, b, total, rollback) {
  const P = PASES[pase];
  const pasos = b.pasos.map((c) => paso(pase, c));
  const orden = rollback ? [...pasos].reverse() : pasos;
  const archivos = orden.map((p) => p.archivo + (rollback ? "-rollback" : ""));
  const cuerpo = archivos.map((rel, i) => {
    const texto = leerSql(rel);
    return [`-- ===== ${orden[i].clave} · sql/${rel}.sql (sha256 ${huella(texto)}) =====`, sinTransaccion(texto, rel).trimEnd(), ""].join("\n");
  });
  const indice = P.bloques.findIndex((x) => x.id === b.id) + 1;
  const cab = [
    "-- ============================================================================",
    `-- AntroApp — ${P.nombre} consolidado, bloque ${b.id} (${indice} de ${total}): ${b.nombre}${rollback ? " — ROLLBACK" : ""}`,
    "-- GENERADO por scripts/pases/consolidar.mjs. No se edita a mano: si cambia un",
    "-- archivo de abajo, se regenera y se vuelve a ensayar en dev.",
    `-- ${rollback ? "Revierte" : "Contiene"}, en este orden (pasos de ${P.doc}):`,
    ...orden.map((p, i) => `--   ${p.clave.padEnd(5)} sql/${archivos[i]}.sql`),
    ...(b.opcional === "fase2" ? ["-- OPCIONAL: solo si el pase lleva la fase 2 (inventario y propinas)."] : []),
    ...(b.despuesDelMerge && !rollback ? ["-- VA DESPUÉS DEL MERGE del código (ver el documento del pase)."] : []),
    ...(rollback ? [] : pasos.flatMap((p) => [
      ...(p.diagnostico ? [`-- ANTES de pegar (solo lectura): sql/${p.diagnostico}.sql — si devuelve filas, NO seguir.`] : []),
      ...(p.diagnosticoNota ? [`-- ANTES de pegar (solo lectura): ${p.diagnosticoNota}.`] : []),
      ...(p.archivoProd ? [`-- ${p.clave}: índices SIN «concurrently» (las tablas de hoy son chicas: el bloqueo dura`,
        "--   milisegundos). Aun así, pegar fuera del horario de operación del antro."] : []),
    ])),
    ...(rollback
      ? [`-- Bloque que revierte: ${archivoBloque(pase, b)}`, "-- Antes de revertir, la guarda revisa que este bloque esté aplicado y que no haya",
         "-- ninguno posterior aplicado (los rollbacks van en orden inverso)."]
      : [`-- Rollback: ${archivoBloque(pase, b, true)}`,
         "-- Antes de aplicar, la guarda revisa que esté el bloque anterior y que este no",
         "-- se haya aplicado ya."]),
    "-- Todo va en UNA transacción: si algo falla, no queda nada de este bloque.",
    "-- Cómo pegarlo: SQL Editor → New query → pegar TODO el archivo → Run.",
    "-- Esperado: «Success. No rows returned». Verificación (solo lectura):",
    `--   ${dirConsolidado(pase)}/00-estado.sql, o node scripts/pase-verificar.mjs --pase=${pase}`,
    "-- ============================================================================",
  ];
  return [...cab, "", "begin;", "", guarda(pase, b, rollback), "", ...cuerpo, "commit;", ""].join("\n");
}

function generarEstado(pase) {
  const P = PASES[pase];
  const filas = P.bloques.map((b, i) =>
    `select ${i + 1} as orden, '${b.id}' as bloque, '${b.nombre}' as nombre, ${cond(b.marca)} as aplicado${b.opcional ? `, 'opcional (${b.opcional})'` : ", ''"} as nota`);
  return [
    "-- ============================================================================",
    `-- AntroApp — ${P.nombre} consolidado: ¿qué bloques están aplicados? SOLO LECTURA.`,
    "-- GENERADO por scripts/pases/consolidar.mjs. Se puede pegar en el SQL Editor",
    "-- antes y después de cada bloque: no cambia nada. Cada bloque tiene una marca",
    "-- (un objeto que crea o quita); el detalle por paso, con huellas de funciones y",
    `-- permisos, lo da node scripts/pase-verificar.mjs --pase=${pase}.`,
    "-- ============================================================================",
    filas.join("\nunion all\n"),
    "order by orden;",
    "",
  ].join("\n");
}

export function generarTodo() {
  const salida = new Map();
  for (const n of [2, 3, 4]) {
    const P = PASES[n];
    salida.set(`${dirConsolidado(n)}/00-estado.sql`, generarEstado(n));
    for (const b of P.bloques) {
      salida.set(archivoBloque(n, b), generarBloque(n, b, P.bloques.length, false));
      salida.set(archivoBloque(n, b, true), generarBloque(n, b, P.bloques.length, true));
    }
  }
  return salida;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const comprobar = process.argv.includes("--comprobar");
  const salida = generarTodo();
  let distintos = 0;
  for (const [rel, texto] of salida) {
    const ruta = path.join(RAIZ, rel);
    const actual = existsSync(ruta) ? readFileSync(ruta, "utf8").replace(/\r\n/g, "\n") : null;
    if (actual === texto) continue;
    distintos++;
    if (comprobar) console.log(`DESACTUALIZADO: ${rel}`);
    else {
      mkdirSync(path.dirname(ruta), { recursive: true });
      writeFileSync(ruta, texto);
      console.log(`escrito: ${rel} (${texto.split("\n").length} líneas, ${(Buffer.byteLength(texto) / 1024).toFixed(0)} KB)`);
    }
  }
  // Archivos sobrantes en las carpetas generadas (de una definición anterior).
  for (const n of [2, 3, 4]) {
    const dir = path.join(RAIZ, dirConsolidado(n));
    if (!existsSync(dir)) continue;
    for (const f of readdirSync(dir))
      if (!salida.has(`${dirConsolidado(n)}/${f}`)) { distintos++; console.log(`SOBRA (borrar a mano): ${dirConsolidado(n)}/${f}`); }
  }
  if (comprobar) console.log(distintos ? `${distintos} archivo(s) por regenerar.` : "Bloques consolidados al día con sus archivos de origen.");
  else console.log(distintos ? `${distintos} archivo(s) escritos.` : "Nada que escribir: todo al día.");
  if (comprobar && distintos) process.exitCode = 1;
}
